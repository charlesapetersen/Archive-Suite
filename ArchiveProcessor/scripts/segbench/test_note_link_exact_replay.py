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


if __name__ == "__main__":
    unittest.main()
