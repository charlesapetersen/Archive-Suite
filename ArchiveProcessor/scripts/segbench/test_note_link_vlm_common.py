#!/usr/bin/env python3
"""Unit tests for note_link_vlm_common.py (B2, B5, B6, B8, B9, B10, B11, B14, B15)."""
from __future__ import annotations

import io
import json
import random
import unittest

import numpy as np
from PIL import Image, ImageDraw

from note_link_vlm_common import (
    MAX_GLYPH_H_PT,
    MAX_GLYPH_W_PT,
    MIN_GLYPH_H_PT,
    MIN_GLYPH_W_PT,
    QWEN25_DEFAULT_REVISION,
    QWEN25_FACTOR,
    QWEN25_MERGE_SIZE,
    QWEN25_MODEL_ID,
    QWEN25_PATCH_SIZE,
    V2_MAX_PIXELS,
    V2_MIN_PIXELS,
    VALID_SYMBOLS,
    build_prompt,
    crop_px_to_proc_box,
    dedupe_tile_predictions,
    dhash_image,
    format_target_json,
    hamming_hex,
    normalize_label,
    parse_crop_bounds,
    parse_vlm_markers,
    plan_2d_tiles,
    proc_box_to_crop_norm,
    proc_box_to_pdf,
    processor_kwargs,
    score_box_localization,
    select_stage1_pages,
    smart_resize,
    sort_markers_canonical,
    verify_and_tighten_ink_box,
)


def _xywh(x0: float, y0: float, x1: float, y1: float) -> dict[str, float]:
    return {"x": x0, "y": y0, "w": x1 - x0, "h": y1 - y0}


class ConstantsAndPromptsTests(unittest.TestCase):
    def test_canonical_constants_and_processor_kwargs(self):
        self.assertEqual(QWEN25_MODEL_ID, "Qwen/Qwen2.5-VL-3B-Instruct")
        self.assertEqual(len(QWEN25_DEFAULT_REVISION), 40)
        self.assertEqual((QWEN25_PATCH_SIZE, QWEN25_MERGE_SIZE, QWEN25_FACTOR), (14, 2, 28))
        self.assertEqual(V2_MIN_PIXELS, 3136)
        self.assertEqual(V2_MAX_PIXELS, 500_192)
        self.assertEqual((MAX_GLYPH_W_PT, MAX_GLYPH_H_PT), (18.0, 14.0))
        self.assertEqual((MIN_GLYPH_W_PT, MIN_GLYPH_H_PT), (2.0, 2.5))
        self.assertEqual(VALID_SYMBOLS, ("*", "†", "‡", "§"))

        kw = processor_kwargs()
        self.assertEqual(
            kw,
            {
                "min_pixels": 3136,
                "max_pixels": 500_192,
                "size": {"shortest_edge": 3136, "longest_edge": 500_192},
                "use_fast": False,
            },
        )

    def test_normalize_label_cases(self):
        for raw, expected in [
            ("1", "1"),
            ("14", "14"),
            ("999", "999"),
            ("¹⁴", "14"),
            ("²", "2"),
            (" 7 ", "7"),
            ("*", "*"),
            ("＊", "*"),
            ("†", "†"),
            ("‡", "‡"),
            ("§", "§"),
            ("0", None),
            ("01", None),
            ("007", None),
            ("1000", None),
            ("-1", None),
            ("+1", None),
            ("14.", None),
            ("**", None),
            ("•", None),
            ("", None),
            ("   ", None),
            ("abc", None),
        ]:
            with self.subTest(raw=raw):
                self.assertEqual(normalize_label(raw), expected)
        self.assertIsNone(normalize_label(14))  # type: ignore[arg-type]

    def test_build_prompt_modes(self):
        p_abs = build_prompt("qwen25_abs")
        self.assertIn("bbox_2d", p_abs)
        self.assertNotIn("box_2d", p_abs.replace("bbox_2d", ""))
        self.assertIn("absolute pixel", p_abs.lower())
        self.assertIn("[]", p_abs)

        p_norm = build_prompt("qwen3_norm1000")
        self.assertIn("bbox_2d", p_norm)
        self.assertIn("[0, 1000]", p_norm)
        self.assertIn("[]", p_norm)

        with self.assertRaises(ValueError):
            build_prompt("bogus_mode")


class ParserAndCanonicalFormatTests(unittest.TestCase):
    def test_parse_vlm_markers_every_status_both_coord_modes(self):
        # Accepted: plain JSON, NFKC label, symbols, and whole-reply fenced JSON.
        raw_ok = '[{"bbox_2d":[10,20,30,40],"label":"¹⁴"},{"bbox_2d":[100,20,115,38],"label":"‡"}]'
        parsed, status, diag = parse_vlm_markers(raw_ok, coord_mode="qwen25_abs", proc_size=(1120, 392))
        self.assertEqual(status, "accepted")
        self.assertFalse(diag["fenced"])
        self.assertEqual(
            parsed,
            [
                {"bbox_2d": [10, 20, 30, 40], "label": "14"},
                {"bbox_2d": [100, 20, 115, 38], "label": "‡"},
            ],
        )

        fenced_ok = f"```json\n{raw_ok}\n```"
        parsed_f, status_f, diag_f = parse_vlm_markers(fenced_ok, coord_mode="qwen25_abs", proc_size=(1120, 392))
        self.assertEqual(status_f, "accepted")
        self.assertTrue(diag_f["fenced"])
        self.assertEqual(parsed_f, parsed)

        # Valid empty array -> "none" (plain & fenced)
        for empty_raw in ("[]", "```json\n[]\n```", "```\n[]\n```"):
            m, st, _ = parse_vlm_markers(empty_raw, coord_mode="qwen25_abs", proc_size=(1120, 392))
            self.assertEqual((m, st), ([], "none"))

        # qwen3_norm1000 accepted at [0, 1000] boundary
        m_q3, st_q3, _ = parse_vlm_markers(
            '[{"bbox_2d":[0,0,1000,1000],"label":"*"}]',
            coord_mode="qwen3_norm1000",
            proc_size=(500, 300),
        )
        self.assertEqual(st_q3, "accepted")
        self.assertEqual(m_q3, [{"bbox_2d": [0, 0, 1000, 1000], "label": "*"}])

        # token_budget takes precedence whenever capped=True
        m_cap, st_cap, _ = parse_vlm_markers(raw_ok, coord_mode="qwen25_abs", proc_size=(1120, 392), capped=True)
        self.assertEqual((m_cap, st_cap), ([], "token_budget"))

        # malformed (never silently hunts inside prose/garbage or collapses to "none")
        for bad_json in (
            "",
            "   ",
            "not json at all",
            '[{"bbox_2d":[10,20,30,40],"label":"1"}',
            'Here are the markers:\n```json\n[{"bbox_2d":[10,20,30,40],"label":"1"}]\n```',
            '```json\n[]\n```\nextra trailing text\n```',
            '[{"bbox_2d":[10,NaN,30,40],"label":"1"}]',
        ):
            with self.subTest(malformed=bad_json):
                m, st, d = parse_vlm_markers(bad_json, coord_mode="qwen25_abs", proc_size=(1120, 392))
                self.assertEqual((m, st), ([], "malformed"))
                self.assertIsNotNone(d["error"])

        # schema rejections (including explicit forbidden "box_2d" check!)
        m_box2d, st_box2d, d_box2d = parse_vlm_markers(
            '[{"box_2d":[10,20,30,40],"label":"1"}]',
            coord_mode="qwen25_abs",
            proc_size=(1120, 392),
        )
        self.assertEqual((m_box2d, st_box2d), ([], "schema"))
        self.assertEqual(d_box2d.get("wrong_key"), "box_2d")

        for bad_schema in (
            '{"bbox_2d":[10,20,30,40],"label":"1"}',
            '[[10,20,30,40]]',
            '[{"bbox_2d":[10,20,30,40]}]',
            '[{"bbox_2d":[10,20,30,40],"label":"1","extra":true}]',
            '[{"bbox_2d":[10,20,30,40],"label":1}]',
            '[{"bbox_2d":[10,20,30,40],"label":"01"}]',
            '[{"bbox_2d":[10,20,30,40],"label":"0"}]',
            '[{"bbox_2d":[10,20,30,40],"label":"1000"}]',
            '[{"bbox_2d":[10,20,30,40],"label":"•"}]',
            '[{"bbox_2d":[true,20,30,40],"label":"1"}]',
            '[{"bbox_2d":[10,false,30,40],"label":"1"}]',
            '[{"bbox_2d":[10.5,20,30,40],"label":"1"}]',
            '[{"bbox_2d":[10.0,20,30,40],"label":"1"}]',
            '[{"bbox_2d":["10",20,30,40],"label":"1"}]',
            '[{"bbox_2d":[10,20,30],"label":"1"}]',
            '[{"bbox_2d":[10,20,30,40],"bbox_2d":[1,2,3,4],"label":"1"}]',
        ):
            with self.subTest(schema=bad_schema):
                m, st, d = parse_vlm_markers(bad_schema, coord_mode="qwen25_abs", proc_size=(1120, 392))
                self.assertEqual((m, st), ([], "schema"))
                self.assertIsNotNone(d["error"])

        # inverted
        for inv_raw in (
            '[{"bbox_2d":[30,20,10,40],"label":"1"}]',
            '[{"bbox_2d":[10,40,30,20],"label":"1"}]',
            '[{"bbox_2d":[10,20,10,40],"label":"1"}]',
            '[{"bbox_2d":[10,20,30,20],"label":"1"}]',
        ):
            with self.subTest(inverted=inv_raw):
                m, st, _ = parse_vlm_markers(inv_raw, coord_mode="qwen25_abs", proc_size=(1120, 392))
                self.assertEqual((m, st), ([], "inverted"))

        # out_of_range for both qwen25_abs and qwen3_norm1000, including 310-digit huge integer (no OverflowError!)
        huge_int = "1" + ("0" * 310)
        for oor_raw, mode, psize in (
            ('[{"bbox_2d":[-1,20,30,40],"label":"1"}]', "qwen25_abs", (1120, 392)),
            ('[{"bbox_2d":[10,20,1121,40],"label":"1"}]', "qwen25_abs", (1120, 392)),
            ('[{"bbox_2d":[10,20,30,393],"label":"1"}]', "qwen25_abs", (1120, 392)),
            (f'[{{"bbox_2d":[10,20,{huge_int},40],"label":"1"}}]', "qwen25_abs", (1120, 392)),
            ('[{"bbox_2d":[10,20,1001,40],"label":"1"}]', "qwen3_norm1000", (1120, 392)),
            ('[{"bbox_2d":[10,-2,30,40],"label":"1"}]', "qwen3_norm1000", (1120, 392)),
        ):
            with self.subTest(oor=oor_raw[:40], mode=mode):
                m, st, _ = parse_vlm_markers(oor_raw, coord_mode=mode, proc_size=psize)
                self.assertEqual((m, st), ([], "out_of_range"))

    def test_sort_markers_canonical_and_format_target_json_determinism(self):
        # Row 1 around y=40..56 (slightly jittered +/-3 px), Row 2 around y=110..126, plus same-x0 label tie.
        markers = [
            {"label": "3", "bbox_2d": [500, 112, 518, 128]},
            {"label": "†", "bbox_2d": [220, 42, 234, 58]},
            {"label": "1", "bbox_2d": [80, 44, 94, 60]},
            {"label": "2", "bbox_2d": [80, 108, 94, 124]},
            {"label": "14", "bbox_2d": [410, 39, 434, 55]},
            {"label": "*", "bbox_2d": [80, 43, 94, 59]},
        ]
        expected_json = (
            '[{"bbox_2d":[80,43,94,59],"label":"*"},'
            '{"bbox_2d":[80,44,94,60],"label":"1"},'
            '{"bbox_2d":[220,42,234,58],"label":"†"},'
            '{"bbox_2d":[410,39,434,55],"label":"14"},'
            '{"bbox_2d":[80,108,94,124],"label":"2"},'
            '{"bbox_2d":[500,112,518,128],"label":"3"}]'
        )
        rng = random.Random(42)
        for _ in range(15):
            shuffled = list(markers)
            rng.shuffle(shuffled)
            self.assertEqual(format_target_json(shuffled), expected_json)
            ordered = sort_markers_canonical(shuffled)
            self.assertEqual([m["label"] for m in ordered], ["*", "1", "†", "14", "2", "3"])

        self.assertEqual(format_target_json([]), "[]")

    def test_coord_helpers_norm1000_and_abs_round_trip(self):
        proc_box = crop_px_to_proc_box([100.0, 50.0, 124.0, 74.0], (1000, 400), (1008, 392), coord_mode="qwen3_norm1000")
        self.assertEqual(proc_box, [100, 125, 124, 185])
        norm = proc_box_to_crop_norm(proc_box, (1008, 392), coord_mode="qwen3_norm1000")
        self.assertEqual(norm, [0.1, 0.125, 0.124, 0.185])
        pdf_box = proc_box_to_pdf(
            proc_box,
            None,
            [0, 0, 1000, 400],
            (1000, 400),
            [0.0, 0.0, 1.0, 1.0],
            [240.0, 0.0, 0.0, -96.0, 0.0, 96.0],
            coord_mode="qwen3_norm1000",
        )
        for got, exp in zip(pdf_box, [24.0, 78.24, 29.76, 84.0]):
            self.assertAlmostEqual(got, exp, places=4)

        # Swift RectIn dict accepted directly by proc_box_to_pdf via parse_crop_bounds.
        pdf_from_dict = proc_box_to_pdf(
            proc_box,
            None,
            {"x": 0, "y": 0, "w": 1000, "h": 400},
            (1000, 400),
            [0.0, 0.0, 1.0, 1.0],
            [240.0, 0.0, 0.0, -96.0, 0.0, 96.0],
            coord_mode="qwen3_norm1000",
        )
        self.assertEqual(pdf_from_dict, pdf_box)

    def test_parse_crop_bounds_variants_and_rejections(self):
        self.assertEqual(parse_crop_bounds([10, 20, 110, 220]), [10, 20, 110, 220])
        self.assertEqual(parse_crop_bounds((10.0, 20.0, 110.0, 220.0)), [10, 20, 110, 220])
        self.assertEqual(parse_crop_bounds({"x": 10, "y": 20, "w": 100, "h": 200}), [10, 20, 110, 220])
        self.assertEqual(parse_crop_bounds({"x": 10.0, "y": 20.0, "width": 100.0, "height": 200.0}), [10, 20, 110, 220])

        for bad in (
            [-1, 0, 10, 10],
            [10, 10, 10, 20],
            [10, 10, 5, 20],
            [10.5, 0, 20, 20],
            [True, 0, 20, 20],
            {"x": 0, "y": 0, "w": 0, "h": 10},
            {"x": 0, "y": 0, "w": 10, "height": 10},
            {"x": 0, "y": 0, "w": 10},
            [1, 2, 3],
            "0,0,10,10",
        ):
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError):
                    parse_crop_bounds(bad)


class InkVerifierTests(unittest.TestCase):
    def test_multidigit_14_accepted_and_tightened(self):
        img = Image.new("L", (200, 120), color=250)
        draw = ImageDraw.Draw(img)
        # Two disconnected digits "1" and "4" at 300 DPI (~26x22 px = 6.2x5.3 pt).
        draw.rectangle((82, 42, 86, 62), fill=25)          # "1" stem
        draw.rectangle((80, 44, 83, 47), fill=25)          # "1" serif
        draw.rectangle((94, 42, 97, 54), fill=25)          # "4" left bar
        draw.rectangle((94, 52, 106, 55), fill=25)         # "4" crossbar
        draw.rectangle((101, 42, 104, 62), fill=25)        # "4" right stem

        tight, reason = verify_and_tighten_ink_box([77.0, 39.0, 109.0, 65.0], img, dpi=300.0)
        self.assertEqual(reason, "accepted")
        self.assertIsNotNone(tight)
        assert tight is not None
        # Tightened onto union of both digits [80, 42, 107, 63] within +/-4 px shift.
        self.assertAlmostEqual(tight[0], 80.0)
        self.assertAlmostEqual(tight[1], 42.0)
        self.assertAlmostEqual(tight[2], 107.0)
        self.assertAlmostEqual(tight[3], 63.0)

    def test_fragmented_double_dagger_accepted(self):
        img = Image.new("L", (160, 120), color=248)
        draw = ImageDraw.Draw(img)
        # Disconnected fragments mimicking broken archival "‡" (~13x24 px = 3.1x5.8 pt).
        draw.rectangle((70, 40, 73, 45), fill=35)
        draw.rectangle((65, 47, 78, 49), fill=35)
        draw.rectangle((70, 51, 73, 55), fill=35)
        draw.rectangle((65, 57, 78, 59), fill=35)
        draw.rectangle((70, 61, 73, 64), fill=35)

        tight, reason = verify_and_tighten_ink_box([63.0, 38.0, 80.0, 66.0], img, dpi=300.0)
        self.assertEqual(reason, "accepted")
        self.assertEqual(tight, [65.0, 40.0, 79.0, 65.0])

    def test_faded_low_contrast_asterisk_beats_legacy_167_threshold(self):
        # Faded gray=200 asterisk on gray=250 paper (contrast 50, completely invisible to <167!).
        img = Image.new("L", (160, 120), color=250)
        draw = ImageDraw.Draw(img)
        draw.line((75, 42, 75, 58), fill=200, width=2)
        draw.line((68, 46, 82, 54), fill=200, width=2)
        draw.line((68, 54, 82, 46), fill=200, width=2)

        tight, reason = verify_and_tighten_ink_box([66.0, 40.0, 84.0, 60.0], img, dpi=300.0)
        self.assertEqual(reason, "accepted")
        self.assertIsNotNone(tight)

    def test_faded_asterisk_beside_dark_body_text_still_accepted(self):
        # Astra counterexample: dark black body text (gray=10) inside [pred +/- 24 px]
        # biases wider-window Otsu down to ~130, yet a faded gray=200 asterisk inside pred must pass!
        img = Image.new("L", (200, 140), color=250)
        draw = ImageDraw.Draw(img)
        # Bold black body letters sitting 6 px left of pred box.
        draw.rectangle((42, 42, 60, 84), fill=10)
        draw.rectangle((42, 90, 95, 108), fill=10)
        # Faded asterisk (gray=200) inside pred [66, 40, 86, 60].
        draw.line((76, 42, 76, 58), fill=200, width=2)
        draw.line((69, 46, 83, 54), fill=200, width=2)
        draw.line((69, 54, 83, 46), fill=200, width=2)

        tight, reason = verify_and_tighten_ink_box([66.0, 40.0, 86.0, 60.0], img, dpi=300.0)
        self.assertEqual(reason, "accepted")
        self.assertIsNotNone(tight)

    def test_snap_pad_recovers_clipped_edge_without_pulling_disconnected_neighbor(self):
        img = Image.new("L", (180, 120), color=252)
        draw = ImageDraw.Draw(img)
        # Disconnected body letter sitting 2 px left of predicted box (must NOT be pulled in).
        draw.rectangle((50, 44, 65, 76), fill=20)
        # Superscript glyph at [70..82, 40..58], slightly clipped on top by pred [68, 42, 84, 60].
        draw.rectangle((70, 40, 82, 43), fill=20)
        draw.rectangle((75, 40, 78, 58), fill=20)

        tight, reason = verify_and_tighten_ink_box([68.0, 42.0, 84.0, 60.0], img, dpi=300.0)
        self.assertEqual(reason, "accepted")
        self.assertEqual(tight, [70.0, 40.0, 83.0, 59.0])

    def test_blank_noisy_solid_oversized_and_undersized_rejected(self):
        # Clean blank paper
        blank = Image.new("L", (200, 120), color=255)
        self.assertEqual(verify_and_tighten_ink_box([60.0, 40.0, 80.0, 60.0], blank), (None, "ink_missing"))

        # Noisy white paper (240..255, no real ink)
        rng = np.random.default_rng(7)
        noisy = Image.fromarray(rng.integers(240, 256, size=(120, 200), dtype=np.uint8), mode="L")
        self.assertEqual(verify_and_tighten_ink_box([60.0, 40.0, 80.0, 60.0], noisy), (None, "ink_missing"))

        # Solid black square inside white paper
        solid = Image.new("L", (200, 120), color=255)
        ImageDraw.Draw(solid).rectangle((60, 40, 85, 65), fill=10)
        self.assertEqual(verify_and_tighten_ink_box([62.0, 42.0, 83.0, 63.0], solid), (None, "ink_solid"))

        # Oversized box (100x70 px = 24x16.8 pt > 18x14 pt)
        wide = Image.new("L", (300, 160), color=255)
        ImageDraw.Draw(wide).text((40, 40), "Whole word", fill=0)
        self.assertEqual(verify_and_tighten_ink_box([35.0, 35.0, 135.0, 105.0], wide), (None, "oversized"))

        # Undersized tiny 4x4 px speck (~0.96 pt) — both tight pred AND loose 24x24 pred (Astra counterexample!)
        tiny = Image.new("L", (160, 120), color=255)
        ImageDraw.Draw(tiny).rectangle((70, 50, 73, 53), fill=0)
        self.assertEqual(verify_and_tighten_ink_box([69.0, 49.0, 75.0, 55.0], tiny), (None, "undersized"))
        self.assertEqual(verify_and_tighten_ink_box([60.0, 40.0, 84.0, 64.0], tiny), (None, "undersized"))


class TilesAndStage1RoutingTests(unittest.TestCase):
    def _make_body_page(self, index: int, *, two_up: bool = False, extra_lines: list[dict] | None = None, **kw) -> dict:
        lines = []
        if two_up:
            for col_x in (0.06, 0.54):
                for i in range(24):
                    y = 0.08 + i * 0.030
                    lines.append({"text": f"Ordinary monograph line {i + 1} without notes.", "box": _xywh(col_x, y, col_x + 0.38, y + 0.018)})
        else:
            for i in range(24):
                y = 0.08 + i * 0.030
                lines.append({"text": f"Ordinary monograph line {i + 1} without notes.", "box": _xywh(0.11, y, 0.89, y + 0.018)})
        if extra_lines:
            lines.extend(extra_lines)
        base = {
            "index": index,
            "transform": [612.0, 0.0, 0.0, -792.0, 0.0, 792.0],
            "lines": lines,
            "markers": [],
            "raised_labels": [],
            "rules": [],
        }
        base.update(kw)
        return base

    def test_plan_2d_tiles_pixel_invariant_overlap_and_owner_seam_dedup(self):
        # US Letter single-column page (wide column > 1150 px -> 2 overlapping horizontal halves).
        page = self._make_body_page(0)
        sw, sh = 2550, 3300
        tiles = plan_2d_tiles(page, scan_size=(sw, sh), max_tile_px=V2_MAX_PIXELS)
        self.assertGreater(len(tiles), 4)
        self.assertEqual({t["h_index"] for t in tiles}, {0, 1})

        for t in tiles:
            self.assertLessEqual(t["pixels"], V2_MAX_PIXELS)
            ph, pw = smart_resize(t["pixel_height"], t["pixel_width"], min_pixels=V2_MIN_PIXELS, max_pixels=V2_MAX_PIXELS)
            self.assertGreaterEqual(pw, 0.95 * t["pixel_width"])
            self.assertGreaterEqual(ph, 0.95 * t["pixel_height"])
            # owner_box must sit inside tile box.
            bx0, by0, bx1, by1 = t["box"]
            ox0, oy0, ox1, oy1 = t["owner_box"]
            self.assertGreaterEqual(ox0, bx0 - 1e-6)
            self.assertGreaterEqual(oy0, by0 - 1e-6)
            self.assertLessEqual(ox1, bx1 + 1e-6)
            self.assertLessEqual(oy1, by1 + 1e-6)

        # Horizontal overlap & clean seam deduplication between h_index 0 and h_index 1 of row 0.
        left_t = next(t for t in tiles if t["row_index"] == 0 and t["h_index"] == 0)
        right_t = next(t for t in tiles if t["row_index"] == 0 and t["h_index"] == 1)
        self.assertGreater(left_t["box"][2], right_t["box"][0])
        self.assertAlmostEqual(left_t["owner_box"][2], right_t["owner_box"][0], places=6)

        seam_x = left_t["owner_box"][2]
        mid_y = 0.5 * (left_t["owner_box"][1] + left_t["owner_box"][3])
        # Marker at seam_x - 0.01 sits in BOTH tile boxes, but only inside left_t's owner_box.
        dup_preds = [
            {
                "label": "14",
                "pdf_box": [300.0, 500.0, 308.0, 508.0],
                "scan_center": [seam_x - 0.01, mid_y],
                "owner_box": left_t["owner_box"],
            },
            {
                "label": "14",
                "pdf_box": [300.5, 500.2, 308.5, 508.2],
                "scan_center": [seam_x - 0.01, mid_y],
                "owner_box": right_t["owner_box"],
            },
            # Exact-boundary duplicate (both inside inclusive seam -> NMS collapses to 1).
            {
                "label": "15",
                "pdf_box": [306.0, 480.0, 314.0, 488.0],
                "scan_center": [seam_x, mid_y],
                "owner_box": left_t["owner_box"],
            },
            {
                "label": "15",
                "pdf_box": [306.8, 480.3, 314.8, 488.3],
                "scan_center": [seam_x, mid_y],
                "owner_box": right_t["owner_box"],
            },
        ]
        deduped = dedupe_tile_predictions(dup_preds)
        self.assertEqual([d["label"] for d in deduped], ["15", "14"])

        # Two-up facing spread splits both columns independently and stays <= V2_MAX_PIXELS.
        spread_tiles = plan_2d_tiles(self._make_body_page(1, two_up=True), scan_size=(3600, 2550))
        self.assertEqual({t["col_index"] for t in spread_tiles}, {0, 1})
        self.assertTrue(all(t["pixels"] <= V2_MAX_PIXELS for t in spread_tiles))

    def test_dedupe_tile_predictions_owner_abstain_conflict_abstain_and_adjacent_preservation(self):
        # 1. Owner tile abstained, non-owner tile detected -> non-owner survives!
        non_owner_only = [
            {
                "tile_id": 1,
                "label": "14",
                "pdf_box": [300.0, 500.0, 308.0, 508.0],
                "bbox_2d": [10, 20, 26, 36],
                "scan_center": [0.49, 0.30],
                "owner_box": [0.50, 0.0, 1.0, 1.0],
            }
        ]
        self.assertEqual([d["label"] for d in dedupe_tile_predictions(non_owner_only)], ["14"])

        # 2. Both tiles agree on same label -> owner tile wins over non-owner.
        agree = [
            {
                "tile_id": 1,
                "label": "14",
                "pdf_box": [300.5, 500.5, 308.5, 508.5],
                "bbox_2d": [10, 20, 26, 36],
                "scan_center": [0.49, 0.30],
                "owner_box": [0.50, 0.0, 1.0, 1.0],
            },
            {
                "tile_id": 0,
                "label": "14",
                "pdf_box": [300.0, 500.0, 308.0, 508.0],
                "bbox_2d": [900, 20, 916, 36],
                "scan_center": [0.49, 0.30],
                "owner_box": [0.0, 0.0, 0.50, 1.0],
            },
        ]
        winner = dedupe_tile_predictions(agree)
        self.assertEqual(len(winner), 1)
        self.assertEqual(winner[0]["tile_id"], 0)

        # 3. Conflicting labels overlapping the same spot -> abstain (drop both as ambiguous!).
        conflict = [
            {"tile_id": 0, "label": "14", "pdf_box": [300.0, 500.0, 308.0, 508.0]},
            {"tile_id": 1, "label": "11", "pdf_box": [301.0, 500.5, 309.0, 508.5]},
        ]
        self.assertEqual(dedupe_tile_predictions(conflict), [])

        # 4. Distinct non-overlapping markers centered 5 pt apart -> BOTH kept (different labels AND same label!).
        adjacent = [
            {"tile_id": 0, "label": "1", "pdf_box": [100.0, 200.0, 104.0, 206.0]},
            {"tile_id": 1, "label": "2", "pdf_box": [105.0, 200.0, 109.0, 206.0]},
        ]
        self.assertEqual([d["label"] for d in dedupe_tile_predictions(adjacent)], ["1", "2"])

        # Astra re-check counterexample: two DISJOINT same-label markers 5 pt apart across different tiles -> BOTH kept,
        # even when an intermediate cross-tile prediction sits between them (no transitive chaining)!
        disjoint_same_label = [
            {"tile_id": 0, "label": "*", "pdf_box": [100.0, 200.0, 104.0, 206.0]},
            {"tile_id": 1, "label": "*", "pdf_box": [105.0, 200.0, 109.0, 206.0]},
        ]
        self.assertEqual(len(dedupe_tile_predictions(disjoint_same_label)), 2)
        self.assertEqual(len(dedupe_tile_predictions(disjoint_same_label, center_tol_pt=6.0)), 2)

        chained_three = [
            {"tile_id": 0, "label": "*", "pdf_box": [100.0, 200.0, 104.0, 206.0], "score": 0.8},
            {"tile_id": 2, "label": "*", "pdf_box": [102.5, 200.0, 106.5, 206.0], "score": 0.99},
            {"tile_id": 1, "label": "*", "pdf_box": [105.0, 200.0, 109.0, 206.0], "score": 0.8},
        ]
        self.assertEqual(len(dedupe_tile_predictions(chained_three)), 2)

        # Same-tile non-overlapping same-label markers even 2.5 pt apart -> BOTH kept!
        same_tile_close = [
            {"tile_id": 0, "label": "1", "pdf_box": [100.0, 200.0, 102.0, 206.0]},
            {"tile_id": 0, "label": "1", "pdf_box": [102.5, 200.0, 104.5, 206.0]},
        ]
        self.assertEqual(len(dedupe_tile_predictions(same_tile_close)), 2)

        # Cross-tile seam duplicate: disjoint same-label within <= 3.0 pt OR overlapping (IoU > 0) -> merged (owner wins)!
        seam_jitter = [
            {
                "tile_id": 1, "label": "1", "pdf_box": [102.5, 200.0, 104.5, 206.0],
                "scan_center": [0.49, 0.30], "owner_box": [0.50, 0.0, 1.0, 1.0],
            },
            {
                "tile_id": 0, "label": "1", "pdf_box": [100.0, 200.0, 102.0, 206.0],
                "scan_center": [0.49, 0.30], "owner_box": [0.0, 0.0, 0.50, 1.0],
            },
        ]
        jitter_winner = dedupe_tile_predictions(seam_jitter)
        self.assertEqual(len(jitter_winner), 1)
        self.assertEqual(jitter_winner[0]["tile_id"], 0)

        cross_overlap = [
            {
                "tile_id": 1, "label": "14", "pdf_box": [306.0, 500.0, 314.0, 508.0],
                "scan_center": [0.49, 0.30], "owner_box": [0.50, 0.0, 1.0, 1.0],
            },
            {
                "tile_id": 0, "label": "14", "pdf_box": [300.0, 500.0, 308.0, 508.0],
                "scan_center": [0.49, 0.30], "owner_box": [0.0, 0.0, 0.50, 1.0],
            },
        ]
        ov_winner = dedupe_tile_predictions(cross_overlap)
        self.assertEqual(len(ov_winner), 1)
        self.assertEqual(ov_winner[0]["tile_id"], 0)

        # 5. Identical crop-local bbox_2d across distant tiles must compare in pdf_box, never bbox_2d!
        far_same_crop_px = [
            {"tile_id": 0, "label": "1", "bbox_2d": [10, 20, 26, 36], "pdf_box": [100.0, 500.0, 106.0, 506.0]},
            {"tile_id": 1, "label": "1", "bbox_2d": [10, 20, 26, 36], "pdf_box": [400.0, 500.0, 406.0, 506.0]},
        ]
        self.assertEqual(len(dedupe_tile_predictions(far_same_crop_px)), 2)

        # Crop-local bbox_2d alone without page-space box is explicitly rejected.
        with self.assertRaises(KeyError):
            dedupe_tile_predictions([{"tile_id": 0, "label": "1", "bbox_2d": [10, 20, 26, 36]}])

    def test_select_stage1_pages_control_book_returns_zero_triggers(self):
        # Pure control book: ordinary prose, legal § 12 / §§ 12–15, mid-paragraph "notes to pages 12-15",
        # dates, decimals, abbreviations, scene break ***, bottom folio numbers.
        pages = []
        for idx in range(10):
            lines = [
                {"text": "In 1945 the output reached 3.14 million tons, or 1,250 units.", "box": _xywh(0.11, 0.10, 0.88, 0.118)},
                {"text": "Compare vol. 2 and p. 14 with ch. 3 and fig. 5 in this survey.", "box": _xywh(0.11, 0.14, 0.88, 0.158)},
                {"text": "Under § 12, §14, and §§ 12–15 of the act, tariffs remained fixed.", "box": _xywh(0.11, 0.18, 0.88, 0.198)},
                {"text": "***", "box": _xywh(0.46, 0.42, 0.54, 0.435)},
                {"text": "As explained in the notes to pages 12-15 of the first edition, drafts varied.", "box": _xywh(0.11, 0.48, 0.88, 0.498)},
                {"text": "The remaining archival folders show steady growth across districts.", "box": _xywh(0.11, 0.51, 0.88, 0.528)},
                {"text": str(idx + 11), "box": _xywh(0.48, 0.92, 0.52, 0.932)},  # smaller bottom folio
            ]
            pages.append({"index": idx, "transform": [612, 0, 0, -792, 0, 792], "lines": lines, "markers": [], "raised_labels": [], "rules": []})
        self.assertEqual(select_stage1_pages({"pages": pages, "unread": []}, []), {})

    def test_select_stage1_pages_per_site_line_coverage_and_legal_section_vs_footnote_section(self):
        # Line with TWO markers where only marker "1" is linked -> must STILL trigger for unresolved "2"!
        p_two = self._make_body_page(
            0,
            extra_lines=[{"text": "The treaty held.1 and later expanded.2", "box": _xywh(0.11, 0.45, 0.85, 0.468)}],
            markers=[{"label": "1", "box": _xywh(0.38, 0.452, 0.39, 0.462)}],
        )
        link_1 = {"page": 0, "target": 0, "rect": [230.0, 424.0, 240.0, 436.0], "point": [20.0, 100.0]}
        sel_one_linked = select_stage1_pages({"pages": [p_two], "unread": []}, [link_1])
        self.assertIn("unlinked_body_label", sel_one_linked[0])

        # Once BOTH "1" and "2" are linked on that line, no unlinked_body_label cue fires.
        p_both = self._make_body_page(
            0,
            extra_lines=[{"text": "The treaty held.1 and later expanded.2", "box": _xywh(0.11, 0.45, 0.85, 0.468)}],
            markers=[
                {"label": "1", "box": _xywh(0.38, 0.452, 0.39, 0.462)},
                {"label": "2", "box": _xywh(0.83, 0.452, 0.84, 0.462)},
            ],
        )
        link_2 = {"page": 0, "target": 0, "rect": [506.0, 424.0, 516.0, 436.0], "point": [20.0, 80.0]}
        self.assertEqual(select_stage1_pages({"pages": [p_both], "unread": []}, [link_1, link_2]), {})

        # Real footnote marker § (not followed by digits, not §§) STILL triggers.
        p_sec = self._make_body_page(
            1,
            extra_lines=[{"text": "This claim was disputed in parliament.§", "box": _xywh(0.11, 0.45, 0.85, 0.468)}],
        )
        self.assertIn("unlinked_body_label", select_stage1_pages({"pages": [p_sec], "unread": []}, [])[1])

        # Astra re-check counterexample: one linked '*' on line i must NEVER also suppress an unlinked '*' on line i+1!
        p_adj = {
            "index": 2,
            "transform": [612.0, 0.0, 0.0, -792.0, 0.0, 792.0],
            "lines": [
                {"text": "Ordinary opening archival paragraph line one.", "box": _xywh(0.11, 0.10, 0.88, 0.118)},
                {"text": "The charter was signed in Paris.*", "box": _xywh(0.11, 0.300, 0.70, 0.318)},
                {"text": "The charter was ratified in Lyon.*", "box": _xywh(0.11, 0.324, 0.70, 0.342)},
                {"text": "Ordinary closing archival paragraph line four.", "box": _xywh(0.11, 0.50, 0.88, 0.518)},
            ],
            # Single linked '*' near bottom of line 1 (y=0.310..0.320, overlapping padded line 2's y=0.316..0.350!).
            "markers": [{"label": "*", "box": _xywh(0.68, 0.310, 0.69, 0.320)}],
            "raised_labels": [],
            "rules": [],
        }
        # Map [0.68, 0.310, 0.69, 0.320] through [612, 0, 0, -792, 0, 792] -> [416.16, 538.56, 422.28, 546.48].
        adj_link_1 = {"page": 2, "target": 2, "rect": [414.0, 536.0, 424.0, 548.0], "point": [20.0, 100.0]}
        adj_sel = select_stage1_pages({"pages": [p_adj], "unread": []}, [adj_link_1])
        self.assertIn("unlinked_body_label", adj_sel[2])

        # Once line 2's '*' is ALSO linked, neither line is uncovered -> returns {}.
        p_adj_both = dict(p_adj)
        p_adj_both["markers"] = [
            {"label": "*", "box": _xywh(0.68, 0.310, 0.69, 0.320)},
            {"label": "*", "box": _xywh(0.68, 0.326, 0.69, 0.336)},
        ]
        # Map [0.68, 0.326, 0.69, 0.336] -> [416.16, 525.888, 422.28, 533.808].
        adj_link_2 = {"page": 2, "target": 2, "rect": [414.0, 524.0, 424.0, 536.0], "point": [20.0, 80.0]}
        self.assertEqual(select_stage1_pages({"pages": [p_adj_both], "unread": []}, [adj_link_1, adj_link_2]), {})

    def test_select_stage1_pages_two_up_endnote_folios_and_zero_match_range_fallback(self):
        # Two-up facing-spread book: each scan has TWO folios (left & right half-page).
        body = []
        for idx in range(4):
            extras = []
            if idx != 1:  # Leave spread 1 missing OCR folios to test 2-up interpolation too!
                extras.append({"text": str(10 + 2 * idx), "box": _xywh(0.05, 0.04, 0.09, 0.055)})
                extras.append({"text": str(11 + 2 * idx), "box": _xywh(0.90, 0.04, 0.94, 0.055)})
            body.append(self._make_body_page(idx, two_up=True, extra_lines=extras))
        bm4 = {
            "index": 4,
            "transform": [864, 0, 0, -612, 0, 612],
            "lines": [
                {"text": "NOTES", "box": _xywh(0.20, 0.14, 0.32, 0.17)},
                {"text": "Notes to pp. 10-13", "box": _xywh(0.06, 0.24, 0.30, 0.258)},
                {"text": "1. First spread note.", "box": _xywh(0.06, 0.32, 0.40, 0.336)},
                {"text": "2. Second spread note.", "box": _xywh(0.06, 0.36, 0.40, 0.376)},
            ],
            "markers": [],
            "raised_labels": [],
            "rules": [],
        }
        bm5 = {
            "index": 5,
            "transform": [864, 0, 0, -612, 0, 612],
            "lines": [{"text": "3. Third spread note.", "box": _xywh(0.06, 0.20, 0.40, 0.216)}],
            "markers": [],
            "raised_labels": [],
            "rules": [],
        }
        selected = select_stage1_pages({"pages": body + [bm4, bm5], "unread": []}, [])
        # Spread 0 (folios 10-11) and interpolated Spread 1 (folios 12-13) match "Notes to pp. 10-13"!
        self.assertIn("backmatter_folio_range", selected[0])
        self.assertIn("backmatter_folio_range", selected[1])
        self.assertNotIn(4, selected)
        self.assertNotIn(5, selected)

        # When a detected backmatter range maps to 0 body scans (e.g. pp. 900-920), bounded fallback runs!
        bm_unmapped = dict(bm4)
        bm_unmapped["lines"] = [
            {"text": "NOTES", "box": _xywh(0.20, 0.14, 0.32, 0.17)},
            {"text": "Notes to pp. 900-920", "box": _xywh(0.06, 0.24, 0.30, 0.258)},
            {"text": "1. Unmapped folio note.", "box": _xywh(0.06, 0.32, 0.40, 0.336)},
            {"text": "2. Second unmapped note.", "box": _xywh(0.06, 0.36, 0.40, 0.376)},
        ]
        fallback_sel = select_stage1_pages({"pages": body + [bm_unmapped, bm5], "unread": []}, [])
        self.assertEqual(sorted(fallback_sel.keys()), [0, 1, 2, 3])
        for idx in range(4):
            self.assertIn("backmatter_active_chapter", fallback_sel[idx])

    def test_select_stage1_pages_footnote_cues(self):
        # Page 0: footnote rule
        p0 = self._make_body_page(0, rules=[0.74])
        # Page 1: bottom smaller-font block (symbol footnote where Vision missed '*' entirely)
        p1 = self._make_body_page(
            1,
            extra_lines=[
                {"text": "See also archival correspondence in folder twelve.", "box": _xywh(0.11, 0.84, 0.85, 0.853)},
            ],
        )
        # Page 2: raised footer label at y > 0.62
        p2 = self._make_body_page(2, raised_labels=[{"label": "†", "box": _xywh(0.11, 0.78, 0.12, 0.79)}])
        # Page 3: unlinked body LABEL hit
        p3 = self._make_body_page(
            3,
            extra_lines=[{"text": "This claim was disputed in parliament.14", "box": _xywh(0.11, 0.45, 0.85, 0.468)}],
        )
        # Page 4: clean body page
        p4 = self._make_body_page(4)

        selected = select_stage1_pages({"pages": [p0, p1, p2, p3, p4], "unread": []}, [])
        self.assertIn("footnote_rule", selected[0])
        self.assertIn("footnote_small_bottom_block", selected[1])
        self.assertIn("footnote_raised_footer", selected[2])
        self.assertIn("unlinked_body_label", selected[3])
        self.assertNotIn(4, selected)

        capped = select_stage1_pages({"pages": [p0, p1, p2, p3, p4], "unread": []}, [], max_pages=2)
        self.assertEqual(len(capped), 2)

    def test_select_stage1_pages_backmatter_sequence_gap_and_folio_range(self):
        # 10-page book: pages 0..5 body, pages 6..9 backmatter Notes (never triggered themselves).
        body = []
        for idx in range(6):
            p = self._make_body_page(
                idx,
                extra_lines=[{"text": str(10 + idx), "box": _xywh(0.88, 0.04, 0.92, 0.055)}],
            )
            body.append(p)
        # Vision linked note 14 on page 1 and note 17 on page 4 -> pages 1..4 sit in sequence gap!
        body[1]["markers"] = [{"label": "14", "box": _xywh(0.50, 0.30, 0.51, 0.31)}]
        body[4]["markers"] = [{"label": "17", "box": _xywh(0.50, 0.30, 0.51, 0.31)}]
        baseline = [
            {"page": 1, "target": 7, "rect": [304.0, 544.0, 314.0, 556.0], "point": [20.0, 600.0]},
            {"page": 4, "target": 8, "rect": [304.0, 544.0, 314.0, 556.0], "point": [20.0, 500.0]},
        ]
        bm6 = {
            "index": 6,
            "transform": [612, 0, 0, -792, 0, 792],
            "lines": [
                {"text": "NOTES", "box": _xywh(0.42, 0.14, 0.58, 0.17)},
                {"text": "Notes to pp. 10-12", "box": _xywh(0.11, 0.24, 0.40, 0.258)},
                {"text": "14. Primary ledger entry.", "box": _xywh(0.11, 0.30, 0.70, 0.316)},
                {"text": "15. Secondary ledger entry.", "box": _xywh(0.11, 0.35, 0.70, 0.366)},
            ],
            "markers": [],
            "raised_labels": [],
            "rules": [],
        }
        bm7 = {
            "index": 7,
            "transform": [612, 0, 0, -792, 0, 792],
            "lines": [
                {"text": "16. Third note entry.", "box": _xywh(0.11, 0.72, 0.70, 0.735)},
                {"text": "17. Fourth note entry.", "box": _xywh(0.11, 0.78, 0.70, 0.795)},
            ],
            "markers": [],
            "raised_labels": [],
            "rules": [],
        }
        selected = select_stage1_pages({"pages": body + [bm6, bm7], "unread": []}, baseline)
        # Pages 1, 2, 3, 4 must carry backmatter_seq_gap (between note 14 on p1 and note 17 on p4).
        for p_idx in (1, 2, 3, 4):
            self.assertIn("backmatter_seq_gap", selected[p_idx])
        # Folio 10 (page 0) lies in "Notes to pp. 10-12".
        self.assertIn("backmatter_folio_range", selected[0])
        # Backmatter pages themselves must NOT be triggered.
        self.assertNotIn(6, selected)
        self.assertNotIn(7, selected)

    def test_single_padded_baseline_link_intersecting_two_adjacent_markers_still_triggers_page(self):
        # One padded baseline link rect touching BOTH adjacent '*' markers must only cover 1 marker (1-to-1),
        # leaving the second line uncovered and triggering unlinked_body_label!
        p = self._make_body_page(
            0,
            extra_lines=[
                {"text": "First cited statement.*", "box": _xywh(0.11, 0.450, 0.60, 0.465)},
                {"text": "Second cited statement.*", "box": _xywh(0.11, 0.468, 0.60, 0.483)},
            ],
            markers=[
                {"label": "*", "box": _xywh(0.59, 0.450, 0.60, 0.460)},
                {"label": "*", "box": _xywh(0.59, 0.468, 0.60, 0.478)},
            ],
        )
        # Single baseline link rect spanning y in [412, 438] PDF pts -> intersects BOTH markers!
        one_link = [{"page": 0, "target": 0, "rect": [360.0, 412.0, 370.0, 438.0], "point": [20.0, 100.0]}]
        selected = select_stage1_pages({"pages": [p], "unread": []}, one_link)
        self.assertIn("unlinked_body_label", selected.get(0, []))

        # Backmatter 1-to-1 link-to-marker matching: two unlabeled links overlapping marker 1 and marker 3
        # MUST match (1, 3) 1-to-1 and detect the missing note 2 sequence gap!
        p_bm = self._make_body_page(
            0,
            markers=[
                {"label": "1", "box": _xywh(0.098, 0.30, 0.110, 0.31)},
                {"label": "3", "box": _xywh(0.111, 0.30, 0.117, 0.31)},
            ],
        )
        p_bm["transform"] = [1000.0, 0.0, 0.0, 1000.0, 0.0, 0.0]
        bm_page = {
            "index": 1,
            "transform": p_bm["transform"],
            "lines": [
                {"text": "NOTES", "box": _xywh(0.42, 0.14, 0.58, 0.17)},
                {"text": "1. Primary ledger entry.", "box": _xywh(0.11, 0.30, 0.70, 0.316)},
                {"text": "3. Secondary ledger entry.", "box": _xywh(0.11, 0.35, 0.70, 0.366)},
            ],
            "markers": [],
            "raised_labels": [],
            "rules": [],
        }
        two_links = [
            {"page": 0, "target": 1, "rect": [99.0, 300.0, 105.0, 310.0], "point": [10.0, 300.0]},
            {"page": 0, "target": 1, "rect": [106.0, 300.0, 112.0, 310.0], "point": [10.0, 350.0]},
        ]
        sel_bm = select_stage1_pages({"pages": [p_bm, bm_page], "unread": []}, two_links)
        self.assertIn("backmatter_seq_gap", sel_bm.get(0, []))


class LocalizationScorerAndDHashTests(unittest.TestCase):
    def test_score_box_localization_exact_bipartite_and_edge_cases(self):
        # Augmenting-path bipartite case where greedy fails:
        # GT0 at (100, 100), GT1 at (106, 100) both label "1".
        # Pred0 at (105, 100) matches BOTH GT0 (dx=5) and GT1 (dx=1).
        # Pred1 at (95, 100) matches ONLY GT0 (dx=5; dx to GT1 is 11 > 7).
        # Greedy matching GT0->Pred0 leaves GT1 unmatched (1 match); exact bipartite finds 2 matches!
        gts = [
            {"label": "¹", "pdf_box": [98.0, 98.0, 102.0, 102.0]},
            {"label": "1", "pdf_box": [104.0, 98.0, 108.0, 102.0]},
            {"label": "‡", "pdf_box": [200.0, 200.0, 206.0, 206.0]},
        ]
        preds = [
            {"label": "1", "pdf_box": [103.0, 98.0, 107.0, 102.0]},
            {"label": "1", "pdf_box": [93.0, 98.0, 97.0, 102.0]},
            {"label": "‡", "pdf_box": [240.0, 200.0, 246.0, 206.0]},  # label right, center off by 40 pt
        ]
        res = score_box_localization(preds, gts, tol_x_pt=7.0, tol_y_pt=5.0)
        self.assertEqual(res["gt"], 3)
        self.assertEqual(res["pred"], 3)
        self.assertEqual(res["label_recalled"], 3)
        self.assertEqual(res["center_recalled"], 2)
        self.assertEqual(res["fp"], 1)
        self.assertEqual(res["fn"], 1)
        self.assertEqual(res["unmatched_gt"], 0)
        self.assertEqual(res["unmatched_pred"], 0)
        self.assertAlmostEqual(res["label_recall"], 1.0)
        self.assertAlmostEqual(res["center_recall"], 2.0 / 3.0)
        self.assertAlmostEqual(res["precision"], 2.0 / 3.0)
        self.assertAlmostEqual(res["center_f1"], 2.0 / 3.0)
        # Unfiltered same-label error stats include the 40 pt displaced "‡" match!
        self.assertAlmostEqual(res["median_dx_pt"], 5.0)
        self.assertAlmostEqual(res["max_dx_pt"], 40.0)
        self.assertAlmostEqual(res["median_dy_pt"], 0.0)
        self.assertAlmostEqual(res["max_dy_pt"], 0.0)
        # In-tolerance error stats remain separately available.
        self.assertAlmostEqual(res["in_tol_median_dx_pt"], 3.0)
        self.assertAlmostEqual(res["in_tol_max_dx_pt"], 5.0)

        # Astra BLOCKER 1 counterexample: 1 exact marker + 19 markers displaced by 100 pt MUST NOT report max_dx_pt=0.0!
        gt20 = [{"label": str(i), "pdf_box": [10.0, float(i * 20), 16.0, float(i * 20 + 6)]} for i in range(1, 21)]
        pred20 = [
            {
                "label": str(i),
                "pdf_box": [10.0 if i == 1 else 110.0, float(i * 20), 16.0 if i == 1 else 116.0, float(i * 20 + 6)],
            }
            for i in range(1, 21)
        ]
        drift = score_box_localization(pred20, gt20, tol_x_pt=7.0, tol_y_pt=5.0)
        self.assertEqual(drift["label_recalled"], 20)
        self.assertEqual(drift["center_recalled"], 1)
        self.assertEqual(drift["fp"], 19)
        self.assertEqual(drift["fn"], 19)
        self.assertEqual(drift["unmatched_gt"], 0)
        self.assertEqual(drift["unmatched_pred"], 0)
        self.assertAlmostEqual(drift["median_dx_pt"], 100.0)
        self.assertAlmostEqual(drift["max_dx_pt"], 100.0)
        self.assertAlmostEqual(drift["in_tol_median_dx_pt"], 0.0)
        self.assertAlmostEqual(drift["in_tol_max_dx_pt"], 0.0)

        # Empty edge cases
        both_empty = score_box_localization([], [])
        self.assertEqual((both_empty["center_f1"], both_empty["fp"], both_empty["fn"]), (1.0, 0, 0))
        self.assertIsNone(both_empty["median_dx_pt"])

        fp_only = score_box_localization([{"label": "1", "pdf_box": [1, 1, 5, 5]}], [])
        self.assertEqual((fp_only["fp"], fp_only["precision"], fp_only["center_f1"], fp_only["unmatched_pred"]), (1, 0.0, 0.0, 1))

    def test_dhash_image_and_hamming_hex(self):
        # Structured archival-like gradient + bars page A vs JPEG re-encode vs very different page B.
        img_a = Image.new("RGB", (400, 520), "white")
        da = ImageDraw.Draw(img_a)
        for y in range(40, 480, 28):
            da.rectangle((40, y, 340 if y % 56 == 0 else 280, y + 10), fill=(30, 30, 30))

        # Re-encode through JPEG at quality 65
        buf = io.BytesIO()
        img_a.save(buf, format="JPEG", quality=65)
        buf.seek(0)
        img_a_jpg = Image.open(buf).convert("RGB")

        # Structurally different page B (vertical columns + inverted dark header/footer)
        img_b = Image.new("RGB", (400, 520), "white")
        db = ImageDraw.Draw(img_b)
        db.rectangle((0, 0, 400, 140), fill=(25, 25, 25))
        db.rectangle((210, 160, 390, 500), fill=(40, 40, 40))

        ha = dhash_image(img_a)
        ha_jpg = dhash_image(img_a_jpg)
        hb = dhash_image(img_b)

        self.assertEqual(len(ha), 16)
        self.assertEqual(hamming_hex(ha, ha), 0)
        self.assertLessEqual(hamming_hex(ha, ha_jpg), 4)
        self.assertGreaterEqual(hamming_hex(ha, hb), 12)

        with self.assertRaises(ValueError):
            hamming_hex(ha, ha[:-2])


if __name__ == "__main__":
    unittest.main()
