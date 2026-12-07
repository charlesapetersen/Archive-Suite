#!/usr/bin/env python3
import unittest

from note_link_exact_replay import annotations, destination, marker_scores, score
from note_link_vlm_score_colab import screening_link_counts


class ExactClickFixture(unittest.TestCase):
    pages = [{"bounds": [0, 0, 300, 400], "rotation": 0, "occupied": []} for _ in range(3)]
    entry = {"page": 0, "label": "1", "glyph": [56, 230, 60, 234],
             "target": 2, "note": [16, 145, 22, 152]}
    reference = {"scored_pages": [0, 1], "references": [entry]}

    def test_same_destination_type_can_hide_both_exact_click_errors(self):
        click = {"page": 0, "target": 2, "rect": [54, 228, 62, 236], "point": [13, 164]}
        self.assertEqual(score([click], self.reference, self.pages)["counts"]["exact"], 1)
        cases = [
            ("source_miss", click | {"rect": [75, 228, 85, 238]}),
            ("wrong_note", click | {"point": [13, 184]}),
        ]
        for expected, link in cases:
            with self.subTest(expected=expected):
                proxy = {"source": link["page"], "target": link["target"]}
                self.assertEqual(screening_link_counts([proxy], [{"has_same_page_note": False}]), (1, 0))
                counts = score([link], self.reference, self.pages)["counts"]
                self.assertEqual((counts["exact"], counts["wrong"], counts[expected]), (0, 1, 1))

    def test_controls_overlap_wrong_scan_and_duplicate(self):
        click = {"page": 0, "target": 2, "rect": [54, 228, 62, 236], "point": [13, 164]}
        other_glyph = self.entry | {"glyph": [62, 230, 64, 234]}
        ref = self.reference | {"references": [self.entry, other_glyph]}
        result = score([click, click, click | {"page": 1}, click | {"target": 1},
                        click | {"rect": [54, 228, 65, 236]}], ref, self.pages)["counts"]
        self.assertEqual({key: result[key] for key in
                          ("exact", "source_miss", "source_ambiguity", "wrong_scan", "wrong", "duplicates")},
                         {"exact": 1, "source_miss": 1, "source_ambiguity": 1,
                          "wrong_scan": 1, "wrong": 3, "duplicates": 2})

    def test_rotation_offsets_and_occupied_area(self):
        rotated = {"bounds": [7, 11, 307, 411], "rotation": 90, "occupied": []}
        pages = [self.pages[0], self.pages[1], rotated]
        self.assertEqual(destination(self.entry["note"], rotated), [7, 142])
        match = {"source": 0, "target": 2, "marker_pdf": {"x": 56, "y": 230, "w": 4, "h": 4},
                 "note_pdf": {"x": 30, "y": 145, "w": 6, "h": 7}}
        baseline = annotations([match], pages)
        self.assertEqual(baseline[0]["point"], [18, 142])
        competing = match | {"marker_pdf": match["marker_pdf"] | {"x": 60}}
        self.assertEqual(annotations([match, competing], pages, baseline), baseline)
        edge = baseline[0] | {"point": [7, 142]}
        self.assertEqual(score([edge], self.reference, pages)["counts"]["exact"], 1)

    def test_repeated_labels_require_distinct_predictions(self):
        ref = self.entry | {"glyph": [60, 230, 64, 234]}
        site = {"label": "¹", "box": {"x": 56, "y": 230, "w": 4, "h": 4}}
        evidence = {"pages": [{"index": 0, "transform": [1, 0, 0, 1, 0, 0], "markers": [site]}]}
        self.assertEqual(marker_scores(evidence, [self.entry, ref]),
                         {"label_recalled": 1, "center_recalled": 1})

    def test_control_page_false_positive_and_rotated_destination_tolerances(self):
        # Control page (page 1 has no references) must count as source_miss and wrong.
        control_fp = {"page": 1, "target": 2, "rect": [54, 228, 62, 236], "point": [13, 164]}
        counts = score([control_fp], self.reference, self.pages)["counts"]
        self.assertEqual((counts["exact"], counts["wrong"], counts["source_miss"], counts["scored_emitted"]),
                         (0, 1, 1, 1))

        # On a 90-deg rotated target page, along-line (13 pt) is vertical (y) and perpendicular (5 pt) is horizontal (x).
        rotated = {"bounds": [0, 0, 300, 400], "rotation": 90, "occupied": []}
        pages = [self.pages[0], self.pages[1], rotated]
        dest_x, dest_y = destination(self.entry["note"], rotated)
        # 10 pt vertical drift is within 13 pt along-line tolerance -> exact
        ok_rot = {"page": 0, "target": 2, "rect": [54, 228, 62, 236], "point": [dest_x + 4, dest_y + 10]}
        self.assertEqual(score([ok_rot], self.reference, pages)["counts"]["exact"], 1)
        # 10 pt horizontal drift exceeds 5 pt perpendicular tolerance -> wrong_note
        bad_rot = {"page": 0, "target": 2, "rect": [54, 228, 62, 236], "point": [dest_x + 10, dest_y]}
        bad_counts = score([bad_rot], self.reference, pages)["counts"]
        self.assertEqual((bad_counts["exact"], bad_counts["wrong"], bad_counts["wrong_note"]), (0, 1, 1))

    def test_overlapping_new_candidates_mutually_veto_and_exact_duplicate_is_counted(self):
        # Two overlapping new candidates in annotations() mutually veto so neither emits a duplicate click.
        m1 = {"source": 0, "target": 2, "marker_pdf": {"x": 56, "y": 230, "w": 4, "h": 4},
              "note_pdf": {"x": 16, "y": 145, "w": 6, "h": 7}}
        m2 = m1 | {"marker_pdf": {"x": 58, "y": 230, "w": 4, "h": 4}}
        self.assertEqual(annotations([m1, m2], self.pages), [])

        # Audit finding: direct score() counts exact_duplicate in duplicates & scored_emitted, not wrong.
        click = {"page": 0, "target": 2, "rect": [54, 228, 62, 236], "point": [13, 164]}
        dup = score([click, click], self.reference, self.pages)["counts"]
        self.assertEqual((dup["exact"], dup["exact_duplicate"], dup["duplicates"], dup["wrong"], dup["scored_emitted"]),
                         (1, 1, 1, 0, 2))

    def test_nfkc_reference_labels_match_ascii_and_unicode_markers(self):
        unicode_ref = self.entry | {"label": "¹⁴"}
        ascii_site = {"label": "14", "box": {"x": 56, "y": 230, "w": 4, "h": 4}}
        evidence = {"pages": [{"index": 0, "transform": [1, 0, 0, 1, 0, 0], "markers": [ascii_site]}]}
        self.assertEqual(marker_scores(evidence, [unicode_ref]), {"label_recalled": 1, "center_recalled": 1})

        fullwidth_ref = self.entry | {"label": "＊"}
        symbol_site = {"label": "*", "box": {"x": 56, "y": 230, "w": 4, "h": 4}}
        sym_ev = {"pages": [{"index": 0, "transform": [1, 0, 0, 1, 0, 0], "markers": [symbol_site]}]}
        self.assertEqual(marker_scores(sym_ev, [fullwidth_ref]), {"label_recalled": 1, "center_recalled": 1})

    def test_strict_box_catches_oversized_and_off_center_clicks_on_single_ref_page(self):
        # Reference glyph is [56, 230, 60, 234] (gw=4, gh=4, center=(58, 232)).
        tight = {"page": 0, "target": 2, "rect": [54, 228, 62, 236], "point": [13, 164]}
        tight_report = score([tight], self.reference, self.pages, strict_box=True)
        self.assertTrue(tight_report["strict_box"])
        tight_strict = tight_report["counts"]
        self.assertEqual((tight_strict["exact"], tight_strict["wrong"], tight_strict["source_oversized"]), (1, 0, 0))

        # Full-line click box exploits the Step 1-3 loophole when strict_box=False, but fails strict_box=True.
        full_line = tight | {"rect": [10, 225, 290, 240]}
        legacy_report = score([full_line], self.reference, self.pages)
        self.assertFalse(legacy_report["strict_box"])
        legacy = legacy_report["counts"]
        self.assertEqual((legacy["exact"], legacy["wrong"]), (1, 0))
        self.assertNotIn("source_oversized", legacy)

        # Boundary: exact 20x16 pt padded box centered on glyph passes strict_box=True.
        exact_cap = tight | {"rect": [48, 224, 68, 240]}
        cap_counts = score([exact_cap], self.reference, self.pages, strict_box=True)["counts"]
        self.assertEqual((cap_counts["exact"], cap_counts["wrong"], cap_counts["source_oversized"]), (1, 0, 0))

        # Even on a 10x10 pt reference glyph, click_w > 20.0 (21x10 pt) must fail strict_box=True.
        big_ref = self.reference | {"references": [self.entry | {"glyph": [53, 227, 63, 237]}]}
        over_20 = tight | {"rect": [47.5, 227, 68.5, 237]}  # rw=21 > 20
        big_counts = score([over_20], big_ref, self.pages, strict_box=True)["counts"]
        self.assertEqual((big_counts["exact"], big_counts["wrong"], big_counts["source_oversized"]), (0, 1, 1))

        cases = [
            ("full_line", [10, 225, 290, 240]),
            ("wide_centered", [44, 228, 72, 236]),       # rw=28 > 20
            ("tall_centered", [54, 222, 62, 242]),       # rh=20 > 16
            ("off_center_x", [57, 228, 75, 236]),        # rw=18 <= 20, contains (58,232), |cx-58|=8 > 7
            ("off_center_y", [54, 231, 62, 245]),        # rh=14 <= 16, contains (58,232), |cy-232|=6 > 5
        ]
        for label, rect in cases:
            with self.subTest(case=label):
                counts = score([tight | {"rect": rect}], self.reference, self.pages, strict_box=True)["counts"]
                self.assertEqual(
                    (counts["exact"], counts["wrong"], counts["source_oversized"], counts["missing_exact"]),
                    (0, 1, 1, 1),
                )

        # Two oversized clicks covering the same reference must ALSO increment duplicates!
        dup_over = score([full_line, tight | {"rect": [44, 228, 72, 236]}], self.reference, self.pages, strict_box=True)["counts"]
        self.assertEqual(
            (dup_over["exact"], dup_over["wrong"], dup_over["source_oversized"], dup_over["duplicates"]),
            (0, 2, 2, 1),
        )

    def test_cli_exposes_strict_box_flag(self):
        import io
        import contextlib
        import note_link_exact_replay as mod

        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            with self.assertRaises(SystemExit) as ctx:
                mod.main(["--help"])
        self.assertEqual(ctx.exception.code, 0)
        self.assertIn("--strict-box", buf.getvalue())

    def test_strict_box_catches_19pt_edge_clipped_source_including_across_reopen(self):
        import json
        from pathlib import Path
        import stat
        import tempfile
        import note_link_exact_replay as mod

        # Left-edge 19-pt source box: clickable() pads [-1,227,20,237] then clips to [0,227,20,237] (w=20 <= 20!).
        # Pre-padding source_rect (w=19 > 18) MUST still reject as source_oversized under strict_box=True.
        edge_ref = {
            "scored_pages": [0, 1],
            "references": [{
                "page": 0, "label": "1", "glyph": [7, 230, 11, 234],
                "target": 2, "note": [16, 145, 22, 152],
            }],
        }
        edge_match = {
            "source": 0, "target": 2,
            "marker_pdf": {"x": 0, "y": 230, "w": 19, "h": 4},
            "note_pdf": {"x": 16, "y": 145, "w": 6, "h": 7},
        }
        emitted = annotations([edge_match], self.pages)
        self.assertEqual(len(emitted), 1)
        self.assertEqual(emitted[0]["rect"][2] - emitted[0]["rect"][0], 20.0)
        self.assertEqual(emitted[0]["source_rect"], [0, 230, 19, 234])

        # Legacy strict_box=False keeps Step 1-3 behavior; strict_box=True rejects pre-padding w=19 > 18.
        self.assertEqual(score(emitted, edge_ref, self.pages, strict_box=False)["counts"]["exact"], 1)
        strict_counts = score(emitted, edge_ref, self.pages, strict_box=True)["counts"]
        self.assertEqual(
            (strict_counts["exact"], strict_counts["wrong"], strict_counts["source_oversized"]),
            (0, 1, 1),
        )

        # Right-edge 19-pt source box (x=281..300) and bottom-edge 15-pt-tall source box (y=0..15) also rejected.
        right_ref = {
            "scored_pages": [0],
            "references": [{
                "page": 0, "label": "1", "glyph": [288, 230, 292, 234],
                "target": 2, "note": [16, 145, 22, 152],
            }],
        }
        right_emitted = annotations([edge_match | {"marker_pdf": {"x": 281, "y": 230, "w": 19, "h": 4}}], self.pages)
        self.assertEqual(right_emitted[0]["rect"][2] - right_emitted[0]["rect"][0], 20.0)
        r_counts = score(right_emitted, right_ref, self.pages, strict_box=True)["counts"]
        self.assertEqual((r_counts["exact"], r_counts["wrong"], r_counts["source_oversized"]), (0, 1, 1))

        # Legitimate 18x14 pt edge source box passes strict_box=True.
        ok_emitted = annotations([edge_match | {"marker_pdf": {"x": 0, "y": 225, "w": 18, "h": 14}}], self.pages)
        ok_counts = score(ok_emitted, edge_ref, self.pages, strict_box=True)["counts"]
        self.assertEqual((ok_counts["exact"], ok_counts["wrong"], ok_counts["source_oversized"]), (1, 0, 0))

        # Verify replay(..., reopen=True, strict_box=True) preserves source_rect across PDF round-trip!
        class _FakePDF:
            pages = self.pages

            def write_scratch(self, links, path):
                # Simulate qpdf reopen stripping non-PDF metadata keys like source_rect.
                return [
                    {"page": l["page"], "target": l["target"], "rect": list(l["rect"]), "point": list(l["point"])}
                    for l in links
                ]

        with tempfile.TemporaryDirectory() as td:
            td_path = Path(td)
            fake_bin = td_path / "fake_matcher.py"
            payload = {"coordinate_space": "pdf_points", "links": [edge_match]}
            fake_bin.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys\n"
                f"open(sys.argv[2], 'w').write({json.dumps(json.dumps(payload))})\n"
            )
            fake_bin.chmod(fake_bin.stat().st_mode | stat.S_IEXEC)
            ev = {"pages": [{"index": 0, "transform": [1, 0, 0, 1, 0, 0], "markers": []}]}
            rep = mod.replay(fake_bin, ev, td_path / "scratch", _FakePDF(), edge_ref, reopen=True, strict_box=True)
            self.assertTrue(rep["strict_box"])
            self.assertEqual(
                (rep["counts"]["exact"], rep["counts"]["wrong"], rep["counts"]["source_oversized"]),
                (0, 1, 1),
            )

            # Same reopened annotation supplied as a preserved link (no source_rect!) MUST STILL fail strict_box!
            reopened_preserved = [{"page": 0, "target": 2, "rect": [0, 227, 20, 237], "point": [13, 164]}]
            pres_counts = score(reopened_preserved, edge_ref, self.pages, strict_box=True)["counts"]
            self.assertEqual((pres_counts["exact"], pres_counts["wrong"], pres_counts["source_oversized"]), (0, 1, 1))

    def test_single_pass_without_preserved_exposes_baseline_regression(self):
        # Baseline emits one clean exact match on page 0.
        base_match = {
            "source": 0, "target": 2,
            "marker_pdf": {"x": 56, "y": 230, "w": 4, "h": 4},
            "note_pdf": {"x": 16, "y": 145, "w": 6, "h": 7},
        }
        baseline = annotations([base_match], self.pages)
        self.assertEqual(score(baseline, self.reference, self.pages, strict_box=True)["counts"]["exact"], 1)

        # Suppose a noisy VLM FP collides with the baseline click rectangle so the matcher emits both.
        fp_match = base_match | {"marker_pdf": {"x": 58, "y": 230, "w": 4, "h": 4}}

        # Two-pass preserved=baseline masks the mutual-veto regression (exact stays 1).
        masked = annotations([base_match, fp_match], self.pages, preserved=baseline)
        self.assertEqual(score(masked, self.reference, self.pages, strict_box=True)["counts"]["exact"], 1)

        # Single-pass preserved=() exposes the regression (both mutually veto -> exact drops to 0).
        single_pass = annotations([base_match, fp_match], self.pages, preserved=())
        counts = score(single_pass, self.reference, self.pages, strict_box=True)["counts"]
        self.assertEqual((counts["exact"], counts["missing_exact"]), (0, 1))


if __name__ == "__main__":
    unittest.main()
