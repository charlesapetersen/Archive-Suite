"""Checks for the general Mac paired replay on invented page and terminal-answer records."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from seg_general_cloud_score import assess, describe, difference, estimates, pooled, reference
from seg_general_eval import checksum, read
from seg_general_holdout import freeze


class HoldoutTest(unittest.TestCase):
    def test_freeze_copies_only_frozen_bytes_and_refuses_overlap(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            root = work / "source"
            root.mkdir()
            (work / "selected.jsonl").touch()
            (work / "pilot.json").touch()
            (work / "recipes.jsonl").touch()
            rows = []
            for box in range(4):
                folder = root / f"source-{box}"
                folder.mkdir()
                photos = []
                for page in range(1, 4):
                    image = folder / f"{page}.jpg"
                    image.write_bytes(f"photo {box}, {page}".encode())
                    photos.append({"n": page, "jpeg": str(image.relative_to(root)), "kind": "document",
                                   "sha256": checksum(image)})
                rows.append({"box": str(box), "prior_split": "holdout", "pages": photos})
            (work / "holdout.jsonl").write_text("".join(json.dumps(row) + "\n" for row in rows))
            assignments = [
                {"box": str(box), "shelf": "test" if box < 2 else "development", "material": "invented"}
                for box in range(4)
            ]
            inputs = (root, work / "recipes.jsonl", work, work / "pilot.json", work, assignments)
            with patch("seg_general_holdout.PAGE_COUNT", 3), patch(
                "seg_general_holdout.frozen_exclusions", return_value=(set(), set(), set(), set())
            ):
                freeze(work / "panel", *inputs)
                self.assertEqual(read(work / "panel/panel.json")["boxes"][0]["pages"],
                                 [photo["sha256"] for photo in rows[0]["pages"]])
                self.assertEqual((work / "panel/photos/box-01/0001.jpg").read_bytes(), b"photo 0, 1")
                with self.assertRaisesRegex(ValueError, "already frozen"):
                    freeze(work / "panel", *inputs)

            with patch("seg_general_holdout.PAGE_COUNT", 3), patch(
                "seg_general_holdout.frozen_exclusions",
                return_value=(set(), set(), set(), {rows[-1]["pages"][-1]["sha256"]}),
            ):
                with self.assertRaisesRegex(ValueError, "shares a photo"):
                    freeze(work / "overlap", *inputs)
                self.assertFalse((work / "overlap").exists())


class CloudScoreTest(unittest.TestCase):
    def test_pool_retains_zero_counts_and_only_reports_measured_metrics(self):
        truth = ["new", "same", "new"]
        perfect = assess(truth, [(decision, False) for decision in truth], 0)
        reviewed = assess(truth, [("new", False), ("same", False), ("same", True)], 0)
        rows = [{"shipped-c1": perfect, "seed-47": reviewed}]
        before = describe(pooled(rows, "shipped-c1"))["before"]
        self.assertEqual(before["checks_per_100_pages"], 0)
        self.assertEqual(before["false_splits"], 0)
        self.assertNotIn("minutes_per_1000", before)
        self.assertEqual(difference(rows, "shipped-c1"), {
            "checks_saved_per_100": -25,
            "missed_starts_change": 1,
            "false_splits_change": 0,
            "exact_page_gain_before": -1,
            "exact_page_gain_after": 0,
        })

    def test_cloud_disagreement_and_incomplete_windows_cannot_create_truth(self):
        first = [("new", False), ("same", False), (None, True), ("new", True)]
        second = [("new", False), ("new", False), (None, True), ("new", False)]
        self.assertEqual(reference(first, second), ["new", "unsure", "unsure", "new"])
        result = assess(reference(first, second), second, 1)
        self.assertEqual(result["before"]["checks"], 1)
        self.assertEqual(result["before"]["failed_windows"], 1)
        self.assertEqual(result["before"]["resolved_gaps"], 2)

    def test_missing_exact_logprob_flags_the_gap(self):
        records = [{
            "pages": {"1": "document", "2": "document"},
            "boundaries": {"1": {"decision": "new", "confidence": 1}},
            "logprobs": {},
        }]
        kinds = ["document", "document"]
        self.assertEqual(estimates(records, kinds, 0.99593), ([(None, True)], 0))
        self.assertEqual(estimates(records, kinds, 0.995), ([("new", False)], 0))
        self.assertEqual(estimates([None], kinds, 0), ([(None, True)], 1))
        self.assertEqual(estimates([None], ["document", "folder"], 0), ([("folder", False)], 1))


if __name__ == "__main__":
    unittest.main()
