#!/usr/bin/env python3
"""Qwen2.5-VL smart_resize / image_grid_thw -> PDF-point coordinate round-trip tests.

Verifies that encoding tight 300-DPI glyph boxes into Qwen2.5-VL native processed-pixel
[x0, y0, x1, y1] (xyxy) coordinates and inverting through image_grid_thw -> integer crop
bounds -> scan pixels -> evidence frame -> PDF affine transform stays strictly < 1.0 pt
per edge across single-column, two-up, rotated/offset CropBoxes, and arbitrary aspect ratios.
"""
from __future__ import annotations

import math
import unittest

from note_link_exact_replay import transformed, xywh
from note_link_strip_compare import from_local, strip_to_evidence, to_local

PATCH_SIZE = 14
MERGE_SIZE = 2
FACTOR = PATCH_SIZE * MERGE_SIZE  # 28
DEFAULT_MIN_PIXELS = 256 * FACTOR * FACTOR  # 200,704 (Qwen2.5-VL default)
STRIP_MAX_PIXELS = 420_000  # W52 strip budget
FULL_MAX_PIXELS = 1024 * 1024  # 1,048,576


def smart_resize(
    height: int,
    width: int,
    *,
    factor: int = FACTOR,
    min_pixels: int = DEFAULT_MIN_PIXELS,
    max_pixels: int = STRIP_MAX_PIXELS,
) -> tuple[int, int]:
    """Exact replica of transformers' Qwen2VLImageProcessor.smart_resize."""
    if max(height, width) / min(height, width) > 200:
        raise ValueError("Absolute aspect ratio must be <= 200")
    h_bar = max(factor, round(height / factor) * factor)
    w_bar = max(factor, round(width / factor) * factor)
    if h_bar * w_bar > max_pixels:
        beta = math.sqrt((height * width) / max_pixels)
        h_bar = max(factor, math.floor(height / beta / factor) * factor)
        w_bar = max(factor, math.floor(width / beta / factor) * factor)
    elif h_bar * w_bar < min_pixels:
        beta = math.sqrt(min_pixels / (height * width))
        h_bar = math.ceil(height * beta / factor) * factor
        w_bar = math.ceil(width * beta / factor) * factor
    return h_bar, w_bar


def pdf_to_scan_transform(crop_box: list[float], rotation: int) -> list[float]:
    """Compute reading-normalized [0,1]^2 (top-left origin) -> PDF-point affine [a,b,c,d,tx,ty].

    Matches CoreGraphics CGPDFPage.getDrawingTransform(.cropBox, ...) + PrintedNoteLinks.geometry.
    """
    ox, oy, rx, ty_box = crop_box
    cw, ch = rx - ox, ty_box - oy
    rot = rotation % 360
    if rot == 0:
        # (u, v) in [0,1]^2 top-left -> (ox + u*cw, oy + (1-v)*ch)
        return [cw, 0.0, 0.0, -ch, ox, oy + ch]
    if rot == 90:
        # Page rotated 90 deg CW: reading width=ch, reading height=cw
        # u along +PDF_y (bottom->top), v along +PDF_x (left->right)
        return [0.0, ch, cw, 0.0, ox, oy]
    if rot == 180:
        # Reading right is -PDF_x, reading down is +PDF_y
        return [-cw, 0.0, 0.0, ch, ox + cw, oy]
    if rot == 270:
        # Reading right is -PDF_y, reading down is -PDF_x
        return [0.0, -ch, -cw, 0.0, ox + cw, oy + ch]
    raise ValueError(f"Unsupported rotation {rotation}")


def invert_affine(t: list[float]) -> list[float]:
    a, b, c, d, tx, ty = t
    det = a * d - b * c
    ia, ib, ic, id_ = d / det, -b / det, -c / det, a / det
    itx = -(ia * tx + ic * ty)
    ity = -(ib * tx + id_ * ty)
    return [ia, ib, ic, id_, itx, ity]


def encode_xyxy_processed(
    pdf_box: list[float],
    to_pdf: list[float],
    frame: list[float],
    scan_size: tuple[int, int],
    crop_bounds: list[int],
    *,
    min_pixels: int = DEFAULT_MIN_PIXELS,
    max_pixels: int = STRIP_MAX_PIXELS,
) -> tuple[list[int], tuple[int, int, int]]:
    """Forward path: PDF points -> evidence -> scan px -> crop px -> Qwen2.5-VL processed xyxy."""
    inv_t = invert_affine(to_pdf)
    ev_box = transformed(pdf_box, inv_t)
    scan_norm = to_local(ev_box, frame)
    sw, sh = scan_size
    cx0, cy0, cx1, cy1 = crop_bounds
    cw, ch = cx1 - cx0, cy1 - cy0

    sx0, sy0, sx1, sy1 = scan_norm[0] * sw, scan_norm[1] * sh, scan_norm[2] * sw, scan_norm[3] * sh
    proc_h, proc_w = smart_resize(ch, cw, min_pixels=min_pixels, max_pixels=max_pixels)
    grid_thw = (1, proc_h // PATCH_SIZE, proc_w // PATCH_SIZE)

    px0 = max(0, min(proc_w, round((sx0 - cx0) * (proc_w / cw))))
    py0 = max(0, min(proc_h, round((sy0 - cy0) * (proc_h / ch))))
    px1 = max(0, min(proc_w, round((sx1 - cx0) * (proc_w / cw))))
    py1 = max(0, min(proc_h, round((sy1 - cy0) * (proc_h / ch))))
    if px1 <= px0 or py1 <= py0:
        raise ValueError(f"Degenerate encoded box {[px0, py0, px1, py1]}")
    return [px0, py0, px1, py1], grid_thw


def decode_xyxy_processed(
    proc_box: list[int],
    grid_thw: tuple[int, int, int],
    crop_bounds: list[int],
    scan_size: tuple[int, int],
    frame: list[float],
    to_pdf: list[float],
) -> list[float]:
    """Inverse path: Qwen2.5-VL processed xyxy + image_grid_thw -> PDF-point xyxy."""
    _, grid_h, grid_w = grid_thw
    proc_w, proc_h = grid_w * PATCH_SIZE, grid_h * PATCH_SIZE
    px0, py0, px1, py1 = proc_box
    if not (0 <= px0 < px1 <= proc_w and 0 <= py0 < py1 <= proc_h):
        raise ValueError(f"Out-of-range processed box {proc_box} for {(proc_w, proc_h)}")
    crop_norm = [px0 / proc_w, py0 / proc_h, px1 / proc_w, py1 / proc_h]
    strip = {"bounds": xywh(crop_bounds), "scan_width": scan_size[0], "scan_height": scan_size[1]}
    ev_box = strip_to_evidence(crop_norm, strip, frame)
    return transformed(ev_box, to_pdf)


class Qwen25VLCoordinateRoundTripTests(unittest.TestCase):
    def _assert_round_trip_under_1pt(
        self,
        *,
        crop_box: list[float],
        rotation: int,
        frame: list[float],
        crop_frac: list[float],
        glyph_ev: list[float],
        min_pixels: int = DEFAULT_MIN_PIXELS,
        max_pixels: int = STRIP_MAX_PIXELS,
    ) -> float:
        to_pdf = pdf_to_scan_transform(crop_box, rotation)
        cw_pt = crop_box[2] - crop_box[0]
        ch_pt = crop_box[3] - crop_box[1]
        read_w_pt, read_h_pt = (ch_pt, cw_pt) if rotation % 180 else (cw_pt, ch_pt)
        sw = round(read_w_pt * 300.0 / 72.0)
        sh = round(read_h_pt * 300.0 / 72.0)

        # Actual integer crop bounds matching CGRect.integral.intersection(scan)
        fx0, fy0, fx1, fy1 = crop_frac
        crop_bounds = [
            max(0, math.floor(fx0 * sw)),
            max(0, math.floor(fy0 * sh)),
            min(sw, math.ceil(fx1 * sw)),
            min(sh, math.ceil(fy1 * sh)),
        ]
        pdf_gt = transformed(glyph_ev, to_pdf)
        proc_box, grid_thw = encode_xyxy_processed(
            pdf_gt, to_pdf, frame, (sw, sh), crop_bounds,
            min_pixels=min_pixels, max_pixels=max_pixels,
        )
        pdf_rec = decode_xyxy_processed(proc_box, grid_thw, crop_bounds, (sw, sh), frame, to_pdf)
        max_err = max(abs(a - b) for a, b in zip(pdf_gt, pdf_rec))
        self.assertLess(
            max_err,
            1.0,
            f"Round-trip error {max_err:.3f} pt >= 1.0 pt for rot={rotation}, crop={crop_box}, grid={grid_thw}",
        )
        return max_err

    def test_single_column_two_up_rotated_and_offset_cropboxes(self):
        scenarios = [
            # Single-column US Letter, 0 deg, body strip
            ("letter_strip", [0, 0, 612, 792], 0, [0, 0, 1, 1], [0.05, 0.22, 0.95, 0.42], [0.42, 0.30, 0.432, 0.312]),
            # Single-column octavo, full page at 1M cap
            ("octavo_full", [0, 0, 396, 612], 0, [0, 0, 1, 1], [0.0, 0.0, 1.0, 1.0], [0.71, 0.55, 0.725, 0.562]),
            # Two-up facing spread, left half-page & right half-page with 48..52% overlap
            ("two_up_left", [0, 0, 864, 612], 0, [0, 0, 1, 1], [0.0, 0.0, 0.52, 1.0], [0.38, 0.44, 0.390, 0.452]),
            ("two_up_right", [0, 0, 864, 612], 0, [0, 0, 1, 1], [0.48, 0.0, 1.0, 1.0], [0.81, 0.62, 0.822, 0.634]),
            # Rotated 90, 180, 270 with non-zero offset CropBox + paired output frame
            ("rot90_offset", [36, 48, 648, 840], 90, [0.08, 0.05, 0.92, 0.95], [0.10, 0.15, 0.55, 0.40], [0.33, 0.27, 0.342, 0.281]),
            ("rot180_offset", [18, 24, 630, 816], 180, [0.04, 0.06, 0.96, 0.94], [0.0, 0.30, 1.0, 0.55], [0.64, 0.42, 0.651, 0.432]),
            ("rot270_neg_origin", [-12, 14, 588, 806], 270, [0.05, 0.05, 0.95, 0.95], [0.45, 0.50, 0.95, 0.80], [0.70, 0.63, 0.712, 0.643]),
        ]
        for name, crop_box, rot, frame, crop_frac, glyph_ev in scenarios:
            with self.subTest(scenario=name):
                cap = FULL_MAX_PIXELS if name == "octavo_full" else STRIP_MAX_PIXELS
                self._assert_round_trip_under_1pt(
                    crop_box=crop_box, rotation=rot, frame=frame,
                    crop_frac=crop_frac, glyph_ev=glyph_ev, max_pixels=cap,
                )

    def test_arbitrary_aspect_ratios_including_anisotropic_factor28_snapping(self):
        # Sweep aspect ratios from tall/narrow (0.25) to very wide thin strips (10.0)
        for crop_w_pt, crop_h_pt in [
            (180, 720),   # 0.25 narrow column
            (300, 600),   # 0.50 half-page
            (612, 792),   # 0.77 letter
            (500, 500),   # 1.00 square
            (600, 180),   # 3.33 standard horizontal strip
            (600, 80),    # 7.50 tight 3-line strip
            (540, 54),    # 10.0 very thin strip
            (250, 32),    # upscaled by min_pixels
        ]:
            with self.subTest(size=(crop_w_pt, crop_h_pt)):
                self._assert_round_trip_under_1pt(
                    crop_box=[0, 0, crop_w_pt, crop_h_pt],
                    rotation=0,
                    frame=[0, 0, 1, 1],
                    crop_frac=[0.0, 0.0, 1.0, 1.0],
                    glyph_ev=[0.37, 0.41, 0.395, 0.53],
                )

    def test_axis_swap_detection_and_oversized_page_budget_guard(self):
        # 1. Swapping xyxy -> yxyx produces large error on non-square asymmetric positions
        crop_box = [0, 0, 612, 792]
        to_pdf = pdf_to_scan_transform(crop_box, 0)
        sw, sh = round(612 * 300 / 72), round(792 * 300 / 72)
        crop_bounds = [0, 500, sw, 1100]
        pdf_gt = transformed([0.15, 0.22, 0.162, 0.232], to_pdf)
        proc_box, grid_thw = encode_xyxy_processed(pdf_gt, to_pdf, [0, 0, 1, 1], (sw, sh), crop_bounds)
        # Verify xyxy decodes cleanly
        pdf_ok = decode_xyxy_processed(proc_box, grid_thw, crop_bounds, (sw, sh), [0, 0, 1, 1], to_pdf)
        self.assertLess(max(abs(a - b) for a, b in zip(pdf_gt, pdf_ok)), 1.0)
        # Swapped [y0, x0, y1, x1] must either fail bounds or miss badly (> 25 pt, far outside 7x5 pt tolerance)
        swapped = [proc_box[1], proc_box[0], proc_box[3], proc_box[2]]
        _, gh, gw = grid_thw
        if swapped[2] <= gw * PATCH_SIZE and swapped[3] <= gh * PATCH_SIZE:
            pdf_bad = decode_xyxy_processed(swapped, grid_thw, crop_bounds, (sw, sh), [0, 0, 1, 1], to_pdf)
            self.assertGreater(max(abs(a - b) for a, b in zip(pdf_gt, pdf_bad)), 25.0)
        else:
            with self.assertRaises(ValueError):
                decode_xyxy_processed(swapped, grid_thw, crop_bounds, (sw, sh), [0, 0, 1, 1], to_pdf)

        # 2. Quantization bound: if an uncropped huge poster (2400 x 1600 pt) is crammed into
        # 420k processed pixels, 0.5 processed px exceeds 1.0 pt -> cropping is mandatory.
        proc_h, proc_w = smart_resize(round(1600 * 300 / 72), round(2400 * 300 / 72), max_pixels=STRIP_MAX_PIXELS)
        worst_case_edge_pt = 0.5 * (2400.0 / proc_w)
        self.assertGreater(worst_case_edge_pt, 1.0)


if __name__ == "__main__":
    unittest.main()
