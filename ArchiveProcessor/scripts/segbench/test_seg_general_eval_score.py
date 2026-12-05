from collections import Counter
import unittest

from seg_general_eval_score import bootstrap, change, tally


class ScoringTest(unittest.TestCase):
    def test_only_complete_documents_are_on_common_support(self):
        truth = ["same", "new", "same", "new", "unsure", "new", "new", "same"]
        self.assertEqual(tally(truth, truth)["eligible_pages"], 3)
        self.assertEqual(tally(truth, truth)["eligible_documents"], 2)
        changed = truth[:]
        changed[2] = "new"  # False split on a two-page document.
        changed[6] = None   # Missing end of a one-page document.
        result = tally(truth, changed)
        self.assertEqual(result["exact_pages"], 0)
        self.assertEqual(result["false_splits"], 1)
        self.assertEqual(result["unresolved_outputs"], 2)
        self.assertEqual(result["eligible_pages"], 3)

    def test_dividers_are_their_own_groups(self):
        truth = ["new", "box", "new", "same", "folder", "new"]
        exact = tally(truth, truth)
        self.assertEqual(exact["eligible_pages"], 3)
        self.assertEqual(exact["exact_pages"], 3)
        predicted = ["new", "box", "same", "box", "folder", "new"]
        wrong = tally(truth, predicted)
        self.assertEqual(wrong["exact_pages"], 1)
        self.assertEqual(wrong["false_splits"], 1)
        self.assertEqual(wrong["missed_starts"], 0)

    def test_unsure_photo_after_divider_does_not_assume_page_type(self):
        truth = ["box", "unsure", "new", "new"]
        counts = tally(truth, ["box", "new", "new", "new"])
        self.assertEqual(counts["eligible_pages"], 1)
        self.assertEqual(counts["exact_pages"], 1)

    def test_bootstrap_resamples_whole_collections_and_keeps_pairing(self):
        def row(pages, before, after):
            return {arm: {"before": Counter(exact_pages=matches, eligible_pages=pages),
                          "after": Counter(pages=pages, active_ms=ms)}
                    for arm, matches, ms in [("incumbent", before, 14000), ("challenger", after, 9000)]}
        first, second = row(20, 10, 15), row(30, 13, 21)
        self.assertAlmostEqual(change([first, second])["exact_gain"], 13 / 50)
        result = bootstrap([first, second], 13, repeats=500)
        self.assertGreater(result["minutes_saved_per_1000"][0], 0)
        self.assertGreaterEqual(result["exact_gain"][0], 0.249)
        self.assertLessEqual(result["exact_gain"][1], 0.268)
        self.assertIsNone(bootstrap([first], 13)["exact_gain"])
