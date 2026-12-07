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


if __name__ == "__main__":
    unittest.main()
