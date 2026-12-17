"""Unit tests for seg_scale_96win.py (2B-only selection, overlap vote combination, and paired diff)."""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import seg_scale_96win as S


class TestSegScale96Win(unittest.TestCase):
    def test_select_windows_2b_only_flags_disagreements_and_adds_controls(self):
        # Two boxes, 6 windows each (12 windows total), target 8
        box_windows = {
            "BoxA": [(0, 7), (3, 10), (6, 13), (9, 16), (12, 19), (15, 22)],
            "BoxB": [(0, 7), (3, 10), (6, 13), (9, 16), (12, 19), (15, 22)],
        }
        # Disagreement on gap 4 in BoxA between windows (0, 7) and (3, 10)
        box_answers = {
            "BoxA": {
                (0, 7): {"boundaries": {4: {"decision": "new", "confidence": 0.9}}},
                (3, 10): {"boundaries": {4: {"decision": "cont", "confidence": 0.8}}},
                (6, 13): {"boundaries": {7: {"decision": "cont", "confidence": 0.9}}},
                (9, 16): {"boundaries": {7: {"decision": "cont", "confidence": 0.9}}},
                (12, 19): {"boundaries": {13: {"decision": "new", "confidence": 0.9}}},
                (15, 22): {"boundaries": {13: {"decision": "new", "confidence": 0.9}}},
            },
            "BoxB": {
                w: {"boundaries": {w[0] + 1: {"decision": "cont", "confidence": 0.9}}}
                for w in box_windows["BoxB"]
            },
        }
        selected, fg = S.select_windows_2b_only(box_windows, box_answers, target_windows=8)
        self.assertEqual(len(selected), 8)
        self.assertEqual(fg["BoxA"], [4])
        self.assertEqual(fg["BoxB"], [])
        flagged = [w for w in selected if w["role"] == "flagged"]
        controls = [w for w in selected if w["role"] == "control"]
        self.assertEqual(len(flagged), 2)
        self.assertEqual(len(controls), 6)
        self.assertEqual({(w["lo"], w["hi"]) for w in flagged}, {(0, 7), (3, 10)})

    def test_combine_subset_votes_confidence_weighted(self):
        answers = {
            (0, 7): {"boundaries": {4: {"decision": "new", "confidence": 0.9}, 5: {"decision": "cont", "confidence": 0.9}}},
            (3, 10): {"boundaries": {4: {"decision": "cont", "confidence": 0.2}, 5: {"decision": "cont", "confidence": 0.8}}},
        }
        comb = S.combine_subset_votes(answers)
        self.assertEqual(comb[4]["pred"], "New")
        self.assertEqual(comb[4]["votes"], 2)
        self.assertEqual(comb[5]["pred"], "Cont")

    def test_paired_diff_counts_fixes_and_regressions(self):
        ref = {("A", 1): "false_split", ("A", 2): "correct", ("A", 3): "correct", ("A", 4): "unanswered"}
        cand = {("A", 1): "correct", ("A", 2): "missed_start", ("A", 3): "correct", ("A", 4): "correct"}
        d = S._paired_diff(ref, cand)
        self.assertEqual(d["common_gaps"], 3)
        self.assertEqual(d["fixed"], 1)
        self.assertEqual(d["regressed"], 1)
        self.assertEqual(d["net"], 0)
        self.assertEqual(d["delta_pp"], 0.0)


if __name__ == "__main__":
    unittest.main()
