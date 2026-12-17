"""Unit tests for W52.colab-jan15-p2-surplus (2C-2) quarantined teacher selection and ancestry."""
from __future__ import annotations

from pathlib import Path
import sys
import unittest

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import seg_2c2_teacher_pack as m


def _row(box: str, start: int, split: str, coll: str, sha_prefix: str) -> dict:
    pages = [
        {"n": start + i, "pdf": f"{coll}/f.pdf", "jpeg": f"{coll}/p{start+i}.jpg",
         "sha256": f"{sha_prefix}-{start+i}", "kind": "doc"}
        for i in range(4)
    ]
    return {"box": box, "window": [start + i for i in range(4)], "prior_split": split, "pages": pages}


class Seg2C2QuarantineTests(unittest.TestCase):
    def test_excludes_holdouts_held_pages_eval_hashes_and_w47(self):
        recipes = [
            _row("hold-b1", 1, "holdout", "Arch/HoldColl", "h"),
            # Train window sharing a page hash with holdout -> MUST be dropped
            {
                "box": "train-b1", "window": [1, 2, 3, 4], "prior_split": "train",
                "pages": [
                    {"n": 1, "pdf": "Arch/TrainA/f.pdf", "jpeg": "Arch/TrainA/p1.jpg", "sha256": "h-2", "kind": "doc"},
                    {"n": 2, "pdf": "Arch/TrainA/f.pdf", "jpeg": "Arch/TrainA/p2.jpg", "sha256": "t1-2", "kind": "doc"},
                    {"n": 3, "pdf": "Arch/TrainA/f.pdf", "jpeg": "Arch/TrainA/p3.jpg", "sha256": "t1-3", "kind": "doc"},
                    {"n": 4, "pdf": "Arch/TrainA/f.pdf", "jpeg": "Arch/TrainA/p4.jpg", "sha256": "t1-4", "kind": "doc"},
                ],
            },
            # Train window sharing a page hash with eval inventory -> MUST be dropped
            {
                "box": "train-b2", "window": [1, 2, 3, 4], "prior_split": "train",
                "pages": [
                    {"n": 1, "pdf": "Arch/TrainB/f.pdf", "jpeg": "Arch/TrainB/p1.jpg", "sha256": "eval-99", "kind": "doc"},
                    {"n": 2, "pdf": "Arch/TrainB/f.pdf", "jpeg": "Arch/TrainB/p2.jpg", "sha256": "t2-2", "kind": "doc"},
                    {"n": 3, "pdf": "Arch/TrainB/f.pdf", "jpeg": "Arch/TrainB/p3.jpg", "sha256": "t2-3", "kind": "doc"},
                    {"n": 4, "pdf": "Arch/TrainB/f.pdf", "jpeg": "Arch/TrainB/p4.jpg", "sha256": "t2-4", "kind": "doc"},
                ],
            },
            # Train window already in W47 -> MUST be excluded
            _row("train-b3", 1, "train", "Arch/TrainC", "c"),
            # Clean uncached train windows (overlapping page c-3 with W47 is tracked in ancestry)
            _row("train-b3", 3, "train", "Arch/TrainC", "c"),
            _row("train-b4", 1, "train", "Arch/TrainD", "d"),
        ]
        w47_sel = [_row("train-b3", 1, "train", "Arch/TrainC", "c")]
        sel, summary, qm = m.select_quarantined_windows(
            recipes, w47_sel, eval_page_hashes={"eval-99"}, windows=10, vision_share=0.75
        )
        self.assertEqual(summary["quarantine_status"], "NON_HOLDOUT_TRAIN_ONLY_VERIFIED")
        self.assertEqual(summary["holdout_collection_overlap"], 0)
        self.assertEqual(summary["holdout_page_sha256_overlap"], 0)
        self.assertEqual(summary["eval_page_sha256_overlap"], 0)
        self.assertEqual(summary["w47_window_overlap"], 0)
        self.assertEqual(len(sel), 2)
        got_boxes = {(r["box"], tuple(r["window"])) for r in sel}
        self.assertEqual(got_boxes, {("train-b3", (3, 4, 5, 6)), ("train-b4", (1, 2, 3, 4))})
        by_id = {a["window_id"]: a for a in qm["ancestry"]}
        self.assertEqual(by_id["train-b3:3-6"]["overlapping_w47_train_windows"], ["train-b3:1-4"])
        self.assertEqual(by_id["train-b4:1-4"]["overlapping_w47_train_windows"], [])


if __name__ == "__main__":
    unittest.main()
