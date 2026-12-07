#!/usr/bin/env python3
"""Qwen2.5-VL smart_resize / image_grid_thw -> PDF-point coordinate round-trip tests.

Verifies that encoding tight 300-DPI glyph boxes into Qwen2.5-VL native processed-pixel
[x0, y0, x1, y1] (xyxy) coordinates and inverting through image_grid_thw -> integer crop
bounds -> scan pixels -> evidence frame -> PDF affine transform stays strictly < 1.0 pt
per edge across single-column, two-up, rotated/offset CropBoxes, 2D native-300-DPI tiles,
EXIF-transposed scans, arbitrary aspect ratios, and real transformers parity when installed.
"""
from __future__ import annotations

import math
from pathlib import Path
import tempfile
import unittest

from PIL import Image, ImageDraw

from note_link_exact_replay import transformed, xywh
from note_link_strip_compare import to_local
from note_link_vlm_common import (
    QWEN25_FACTOR,
    QWEN25_MERGE_SIZE,
    QWEN25_PATCH_SIZE,
    V2_MAX_PIXELS,
    V2_MIN_PIXELS,
    crop_px_to_proc_box,
    load_image_rgb,
    plan_2d_tiles,
    proc_box_to_pdf,
    processor_kwargs,
    smart_resize,
)

PATCH_SIZE = QWEN25_PATCH_SIZE
MERGE_SIZE = QWEN25_MERGE_SIZE
FACTOR = QWEN25_FACTOR
STRIP_MAX_PIXELS = 420_000  # Legacy W52 strip budget kept for backwards-compat checks
FULL_MAX_PIXELS = 1024 * 1024  # 1,048,576


def pdf_to_scan_transform(crop_box: list[float], rotation: int) -> list[float]:
    """Compute reading-normalized [0,1]^2 (top-left origin) -> PDF-point affine [a,b,c,d,tx,ty].

    Matches CoreGraphics CGPDFPage.getDrawingTransform(.cropBox, ...) + PrintedNoteLinks.geometry.
    """
    ox, oy, rx, ty_box = crop_box
    cw, ch = rx - ox, ty_box - oy
    rot = rotation % 360
    if rot == 0:
        return [cw, 0.0, 0.0, -ch, ox, oy + ch]
    if rot == 90:
        return [0.0, ch, cw, 0.0, ox, oy]
    if rot == 180:
        return [-cw, 0.0, 0.0, ch, ox + cw, oy]
    if rot == 270:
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
    min_pixels: int = V2_MIN_PIXELS,
    max_pixels: int = V2_MAX_PIXELS,
    coord_mode: str = "qwen25_abs",
) -> tuple[list[int], tuple[int, int, int]]:
    """Forward path: PDF points -> evidence -> scan px -> crop px -> VLM target xyxy."""
    inv_t = invert_affine(to_pdf)
    ev_box = transformed(pdf_box, inv_t)
    scan_norm = to_local(ev_box, frame)
    sw, sh = scan_size
    cx0, cy0, cx1, cy1 = crop_bounds
    cw, ch = cx1 - cx0, cy1 - cy0

    sx0, sy0, sx1, sy1 = scan_norm[0] * sw, scan_norm[1] * sh, scan_norm[2] * sw, scan_norm[3] * sh
    proc_h, proc_w = smart_resize(ch, cw, min_pixels=min_pixels, max_pixels=max_pixels)
    grid_thw = (1, proc_h // PATCH_SIZE, proc_w // PATCH_SIZE)
    crop_box = [sx0 - cx0, sy0 - cy0, sx1 - cx0, sy1 - cy0]
    proc_box = crop_px_to_proc_box(crop_box, (cw, ch), (proc_w, proc_h), coord_mode=coord_mode)
    return proc_box, grid_thw


def decode_xyxy_processed(
    proc_box: list[int],
    grid_thw: tuple[int, int, int],
    crop_bounds: list[int],
    scan_size: tuple[int, int],
    frame: list[float],
    to_pdf: list[float],
    *,
    coord_mode: str = "qwen25_abs",
) -> list[float]:
    """Inverse path: VLM xyxy + image_grid_thw -> PDF-point xyxy."""
    return proc_box_to_pdf(
        proc_box,
        grid_thw,
        crop_bounds,
        scan_size,
        frame,
        to_pdf,
        coord_mode=coord_mode,
        patch_size=PATCH_SIZE,
    )


def _synthetic_page_evidence(*, two_up: bool = False) -> dict:
    """Build synthetic multi-line page evidence for single-column or two-up facing spreads."""
    lines = []
    if two_up:
        for col_x in (0.06, 0.54):
            for i in range(28):
                y = 0.08 + i * 0.028
                lines.append(
                    {
                        "text": f"Facing spread line number {i + 1} with archival text.",
                        "box": xywh([col_x, y, col_x + 0.38, y + 0.018]),
                    }
                )
    else:
        for i in range(32):
            y = 0.08 + i * 0.025
            lines.append(
                {
                    "text": f"Single column archival monograph body line {i + 1}.",
                    "box": xywh([0.11, y, 0.89, y + 0.016]),
                }
            )
    return {"index": 0, "lines": lines, "markers": [], "raised_labels": [], "rules": []}


class Qwen25VLCoordinateRoundTripTests(unittest.TestCase):
    def _assert_round_trip_under_1pt(
        self,
        *,
        crop_box: list[float],
        rotation: int,
        frame: list[float],
        crop_frac: list[float],
        glyph_ev: list[float],
        min_pixels: int = V2_MIN_PIXELS,
        max_pixels: int = STRIP_MAX_PIXELS,
        max_err_limit: float = 1.0,
    ) -> float:
        to_pdf = pdf_to_scan_transform(crop_box, rotation)
        cw_pt = crop_box[2] - crop_box[0]
        ch_pt = crop_box[3] - crop_box[1]
        read_w_pt, read_h_pt = (ch_pt, cw_pt) if rotation % 180 else (cw_pt, ch_pt)
        sw = round(read_w_pt * 300.0 / 72.0)
        sh = round(read_h_pt * 300.0 / 72.0)

        fx0, fy0, fx1, fy1 = crop_frac
        crop_bounds = [
            max(0, math.floor(fx0 * sw)),
            max(0, math.floor(fy0 * sh)),
            min(sw, math.ceil(fx1 * sw)),
            min(sh, math.ceil(fy1 * sh)),
        ]
        pdf_gt = transformed(glyph_ev, to_pdf)
        proc_box, grid_thw = encode_xyxy_processed(
            pdf_gt,
            to_pdf,
            frame,
            (sw, sh),
            crop_bounds,
            min_pixels=min_pixels,
            max_pixels=max_pixels,
        )
        pdf_rec = decode_xyxy_processed(proc_box, grid_thw, crop_bounds, (sw, sh), frame, to_pdf)
        max_err = max(abs(a - b) for a, b in zip(pdf_gt, pdf_rec))
        self.assertLess(
            max_err,
            max_err_limit,
            f"Round-trip error {max_err:.3f} pt >= {max_err_limit} pt for rot={rotation}, crop={crop_box}, grid={grid_thw}",
        )
        return max_err

    def test_single_column_two_up_rotated_and_offset_cropboxes(self):
        scenarios = [
            ("letter_strip", [0, 0, 612, 792], 0, [0, 0, 1, 1], [0.05, 0.22, 0.95, 0.42], [0.42, 0.30, 0.432, 0.312]),
            ("octavo_full", [0, 0, 396, 612], 0, [0, 0, 1, 1], [0.0, 0.0, 1.0, 1.0], [0.71, 0.55, 0.725, 0.562]),
            ("two_up_left", [0, 0, 864, 612], 0, [0, 0, 1, 1], [0.0, 0.0, 0.52, 1.0], [0.38, 0.44, 0.390, 0.452]),
            ("two_up_right", [0, 0, 864, 612], 0, [0, 0, 1, 1], [0.48, 0.0, 1.0, 1.0], [0.81, 0.62, 0.822, 0.634]),
            ("rot90_offset", [36, 48, 648, 840], 90, [0.08, 0.05, 0.92, 0.95], [0.10, 0.15, 0.55, 0.40], [0.33, 0.27, 0.342, 0.281]),
            ("rot180_offset", [18, 24, 630, 816], 180, [0.04, 0.06, 0.96, 0.94], [0.0, 0.30, 1.0, 0.55], [0.64, 0.42, 0.651, 0.432]),
            ("rot270_neg_origin", [-12, 14, 588, 806], 270, [0.05, 0.05, 0.95, 0.95], [0.45, 0.50, 0.95, 0.80], [0.70, 0.63, 0.712, 0.643]),
        ]
        for name, crop_box, rot, frame, crop_frac, glyph_ev in scenarios:
            with self.subTest(scenario=name):
                cap = FULL_MAX_PIXELS if name == "octavo_full" else STRIP_MAX_PIXELS
                self._assert_round_trip_under_1pt(
                    crop_box=crop_box,
                    rotation=rot,
                    frame=frame,
                    crop_frac=crop_frac,
                    glyph_ev=glyph_ev,
                    max_pixels=cap,
                )

    def test_arbitrary_aspect_ratios_including_anisotropic_factor28_snapping(self):
        for crop_w_pt, crop_h_pt in [
            (180, 720),   # 0.25 narrow column
            (300, 600),   # 0.50 half-page
            (612, 792),   # 0.77 letter
            (500, 500),   # 1.00 square
            (600, 180),   # 3.33 standard horizontal strip
            (600, 80),    # 7.50 tight 3-line strip
            (540, 54),    # 10.0 very thin strip
            (250, 32),    # small thin strip
        ]:
            with self.subTest(size=(crop_w_pt, crop_h_pt)):
                self._assert_round_trip_under_1pt(
                    crop_box=[0, 0, crop_w_pt, crop_h_pt],
                    rotation=0,
                    frame=[0, 0, 1, 1],
                    crop_frac=[0.0, 0.0, 1.0, 1.0],
                    glyph_ev=[0.37, 0.41, 0.395, 0.53],
                )

    def test_2d_tiles_preserve_native_300dpi_and_sub_06pt_round_trip(self):
        """Every 2D tile on US Letter, octavo, and 2-up spreads stays 1:1 300 DPI for factor=28 and factor=32."""
        books = [
            ("us_letter", [0.0, 0.0, 612.0, 792.0], False, [0.44, 0.36, 0.452, 0.370]),
            ("octavo", [0.0, 0.0, 396.0, 612.0], False, [0.68, 0.52, 0.695, 0.532]),
            ("two_up_spread", [0.0, 0.0, 864.0, 612.0], True, [0.35, 0.42, 0.360, 0.432]),
            ("two_up_right_glyph", [0.0, 0.0, 864.0, 612.0], True, [0.76, 0.61, 0.771, 0.623]),
        ]
        for factor, patch_size in ((28, 14), (32, 16)):
            for name, crop_box, two_up, glyph_ev in books:
                with self.subTest(book=name, factor=factor):
                    to_pdf = pdf_to_scan_transform(crop_box, 0)
                    sw = round((crop_box[2] - crop_box[0]) * 300.0 / 72.0)
                    sh = round((crop_box[3] - crop_box[1]) * 300.0 / 72.0)
                    ev = _synthetic_page_evidence(two_up=two_up)
                    tiles = plan_2d_tiles(ev, scan_size=(sw, sh), max_tile_px=V2_MAX_PIXELS, factor=factor)
                    self.assertGreater(len(tiles), 0)

                    gx = 0.5 * (glyph_ev[0] + glyph_ev[2])
                    gy = 0.5 * (glyph_ev[1] + glyph_ev[3])
                    covering = []
                    for tile in tiles:
                        crop_w = tile["pixel_width"]
                        crop_h = tile["pixel_height"]
                        self.assertLessEqual(crop_w * crop_h, V2_MAX_PIXELS)
                        proc_h, proc_w = smart_resize(
                            crop_h, crop_w, factor=factor, min_pixels=V2_MIN_PIXELS, max_pixels=V2_MAX_PIXELS
                        )
                        self.assertGreaterEqual(
                            proc_w,
                            0.95 * crop_w,
                            f"{name} factor={factor} tile {tile['tile_id']} downscaled width {crop_w} -> {proc_w}",
                        )
                        self.assertGreaterEqual(
                            proc_h,
                            0.95 * crop_h,
                            f"{name} factor={factor} tile {tile['tile_id']} downscaled height {crop_h} -> {proc_h}",
                        )
                        bx0, by0, bx1, by1 = tile["box"]
                        if bx0 <= gx <= bx1 and by0 <= gy <= by1:
                            covering.append(tile)

                    self.assertGreater(len(covering), 0, f"Glyph {glyph_ev} not covered by any tile on {name}")
                    pdf_gt = transformed(glyph_ev, to_pdf)
                    inv_t = invert_affine(to_pdf)
                    ev_box = transformed(pdf_gt, inv_t)
                    for tile in covering:
                        cx0, cy0, cx1, cy1 = tile["crop_bounds"]
                        cw, ch = cx1 - cx0, cy1 - cy0
                        proc_h, proc_w = smart_resize(
                            ch, cw, factor=factor, min_pixels=V2_MIN_PIXELS, max_pixels=V2_MAX_PIXELS
                        )
                        grid_thw = (1, proc_h // patch_size, proc_w // patch_size)
                        crop_box_px = [
                            ev_box[0] * sw - cx0,
                            ev_box[1] * sh - cy0,
                            ev_box[2] * sw - cx0,
                            ev_box[3] * sh - cy0,
                        ]
                        proc_box = crop_px_to_proc_box(crop_box_px, (cw, ch), (proc_w, proc_h), coord_mode="qwen25_abs")
                        pdf_rec = proc_box_to_pdf(
                            proc_box,
                            grid_thw,
                            tile["crop_bounds"],
                            (sw, sh),
                            [0.0, 0.0, 1.0, 1.0],
                            to_pdf,
                            coord_mode="qwen25_abs",
                            patch_size=patch_size,
                        )
                        max_err = max(abs(a - b) for a, b in zip(pdf_gt, pdf_rec))
                        self.assertLess(
                            max_err,
                            0.6,
                            f"{name} factor={factor} tile {tile['tile_id']} round-trip error {max_err:.3f} pt >= 0.6 pt",
                        )

    def test_exif_transpose_orientation_round_trip(self):
        """load_image_rgb applies ImageOps.exif_transpose so rotated EXIF JPEGs decode upright."""
        upright_w, upright_h = 200, 100
        upright = Image.new("RGB", (upright_w, upright_h), "white")
        draw = ImageDraw.Draw(upright)
        # Draw a distinctive dark marker patch in the top-left quadrant (upright x=20..40, y=10..25).
        draw.rectangle((20, 10, 40, 25), fill=(0, 0, 0))

        # EXIF orientation tag 274: store the image pre-rotated by the inverse transform so
        # ImageOps.exif_transpose restores the exact upright pixel coordinates.
        orientations = [
            (1, upright),  # normal
            (3, upright.transpose(Image.Transpose.ROTATE_180)),  # 180 deg
            (6, upright.transpose(Image.Transpose.ROTATE_90)),   # stored 90 CCW, EXIF says rotate 90 CW
            (8, upright.transpose(Image.Transpose.ROTATE_270)),  # stored 90 CW, EXIF says rotate 270 CW
        ]
        with tempfile.TemporaryDirectory() as td:
            for tag, stored in orientations:
                with self.subTest(exif_orientation=tag):
                    path = Path(td) / f"orient_{tag}.jpg"
                    exif = stored.getexif()
                    exif[274] = tag
                    stored.save(path, format="JPEG", quality=98, exif=exif)

                    loaded = load_image_rgb(path)
                    self.assertEqual(loaded.mode, "RGB")
                    self.assertEqual(loaded.size, (upright_w, upright_h))
                    # Verify marker sits back at upright center (30, 17) and opposite corner is white.
                    r, g, b = loaded.getpixel((30, 17))
                    self.assertLess((r + g + b) / 3.0, 40.0)
                    wr, wg, wb = loaded.getpixel((170, 82))
                    self.assertGreater((wr + wg + wb) / 3.0, 220.0)

    def test_axis_swap_detection_and_oversized_page_budget_guard(self):
        crop_box = [0, 0, 612, 792]
        to_pdf = pdf_to_scan_transform(crop_box, 0)
        sw, sh = round(612 * 300 / 72), round(792 * 300 / 72)
        crop_bounds = [0, 500, sw, 1100]
        pdf_gt = transformed([0.15, 0.22, 0.162, 0.232], to_pdf)
        proc_box, grid_thw = encode_xyxy_processed(
            pdf_gt, to_pdf, [0, 0, 1, 1], (sw, sh), crop_bounds, max_pixels=STRIP_MAX_PIXELS
        )
        pdf_ok = decode_xyxy_processed(proc_box, grid_thw, crop_bounds, (sw, sh), [0, 0, 1, 1], to_pdf)
        self.assertLess(max(abs(a - b) for a, b in zip(pdf_gt, pdf_ok)), 1.0)

        swapped = [proc_box[1], proc_box[0], proc_box[3], proc_box[2]]
        _, gh, gw = grid_thw
        if swapped[2] <= gw * PATCH_SIZE and swapped[3] <= gh * PATCH_SIZE:
            pdf_bad = decode_xyxy_processed(swapped, grid_thw, crop_bounds, (sw, sh), [0, 0, 1, 1], to_pdf)
            self.assertGreater(max(abs(a - b) for a, b in zip(pdf_gt, pdf_bad)), 25.0)
        else:
            with self.assertRaises(ValueError):
                decode_xyxy_processed(swapped, grid_thw, crop_bounds, (sw, sh), [0, 0, 1, 1], to_pdf)

        proc_h, proc_w = smart_resize(
            round(1600 * 300 / 72), round(2400 * 300 / 72), max_pixels=STRIP_MAX_PIXELS
        )
        worst_case_edge_pt = 0.5 * (2400.0 / proc_w)
        self.assertGreater(worst_case_edge_pt, 1.0)

    def test_transformers_qwen2vl_image_processor_parity(self):
        """Bit-for-bit parity with real transformers Qwen2VLImageProcessor when transformers is installed."""
        try:
            from transformers import Qwen2VLImageProcessor
            from transformers.models.qwen2_vl.image_processing_qwen2_vl import (
                smart_resize as hf_smart_resize,
            )
        except ImportError:
            self.skipTest("transformers not installed in this Python environment")

        kw = processor_kwargs()
        self.assertEqual(kw["min_pixels"], V2_MIN_PIXELS)
        self.assertEqual(kw["max_pixels"], V2_MAX_PIXELS)
        self.assertEqual(kw["size"], {"shortest_edge": V2_MIN_PIXELS, "longest_edge": V2_MAX_PIXELS})
        self.assertFalse(kw["use_fast"])

        proc_init_kw = {k: v for k, v in kw.items() if k != "use_fast"}
        proc = Qwen2VLImageProcessor(**proc_init_kw)

        test_sizes = [
            (28, 28),
            (400, 200),
            (1100, 380),
            (1148, 420),
            (2000, 700),
            (10, 1000),
            (2550, 3300),
        ]
        for w, h in test_sizes:
            with self.subTest(size=(w, h)):
                ours = smart_resize(h, w, min_pixels=V2_MIN_PIXELS, max_pixels=V2_MAX_PIXELS)
                theirs = hf_smart_resize(h, w, factor=FACTOR, min_pixels=V2_MIN_PIXELS, max_pixels=V2_MAX_PIXELS)
                self.assertEqual(ours, theirs)

                img = Image.new("RGB", (w, h), "white")
                out = proc(images=img, return_tensors="pt")
                grid_thw = out["image_grid_thw"].tolist()[0]
                expected_grid = [1, ours[0] // PATCH_SIZE, ours[1] // PATCH_SIZE]
                self.assertEqual(grid_thw, expected_grid)


if __name__ == "__main__":
    unittest.main()
