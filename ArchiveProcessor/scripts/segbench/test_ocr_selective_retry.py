"""Synthetic replay tests. Run with the segbench OCR panel dependencies."""
import unittest
from dataclasses import replace

import ocr_selective_retry as replay


class SelectiveRetryTests(unittest.TestCase):
    def page(self, truth="abc def", vision="abc def", lighton="abd xyz", ovis="abc def", confidence=None):
        return replay.make_page("collection", "printed", {
            replay.V: replay.reading(truth, vision, 1, confidence),
            replay.L: replay.reading(truth, lighton, 10),
            replay.O: replay.reading(truth, ovis, 20),
        })

    def test_failed_retry_keeps_answer_but_charges_for_work(self):
        page = self.page(ovis="")
        arm = replay.ARMS["vision-first"]
        choice = replay.decide(page, *arm, "disagreement", 0.1)
        self.assertIs(choice.result, page.reads[replay.V])
        totals = replay.summarize([page], arm, "disagreement", 0.1)
        self.assertEqual(totals["retry_attempts"], 1)
        self.assertEqual(totals["retry_failed"], 1)
        self.assertEqual(totals["failed_pages"], 0)
        self.assertEqual(totals["extra_read_minutes_per_1000_vs_first"], 500)

    def test_failure_retries_without_checker_and_without_confidence(self):
        page = self.page(vision="")
        choice = replay.decide(page, *replay.ARMS["vision-first"], "vision-confidence", 0.1)
        self.assertIs(choice.result, page.reads[replay.O])
        self.assertIsNone(choice.check)
        self.assertIs(choice.retry, page.reads[replay.O])

    def test_missing_confidence_or_blank_checker_is_no_vote(self):
        page = self.page(lighton="")
        arm = replay.ARMS["vision-first"]
        for signal in ("vision-confidence", "disagreement", "word-count"):
            with self.subTest(signal=signal):
                choice = replay.decide(page, *arm, signal, 0.1)
                self.assertIs(choice.result, page.reads[replay.V])
                self.assertIsNone(choice.retry)

    def test_word_ratio_uses_raw_whitespace_counts_and_strict_comparison(self):
        arm = replay.ARMS["lighton-first"]
        exactly = self.page(vision="abc", lighton="abc |def")
        self.assertIsNone(replay.decide(exactly, *arm, "word-count", 1.5).retry)
        over = self.page(vision="abc", lighton="abc def |ghi")
        self.assertIsNotNone(replay.decide(over, *arm, "word-count", 1.5).retry)

    def test_no_work_wins_a_tie_and_fit_budget_is_optional_attempts(self):
        first_good = self.page(lighton="abc def", confidence=1)
        needs_retry = self.page(vision="bad", confidence=0.7)
        arm = replay.ARMS["vision-first"]
        self.assertIsNone(replay.fit([first_good] * 4, arm, "vision-confidence"))
        self.assertIsNone(replay.fit([first_good] * 2 + [needs_retry] * 2, arm, "vision-confidence"))
        self.assertIsNotNone(replay.fit([first_good] * 3 + [needs_retry], arm, "vision-confidence"))

    def test_transfer_does_not_refit_or_ratchet_the_cut(self):
        first_good = self.page(lighton="abc def", confidence=1)
        needs_retry = self.page(vision="bad", confidence=0.7)
        arm = replay.ARMS["vision-first"]
        cut = replay.fit([first_good] * 3 + [needs_retry], arm, "vision-confidence")
        totals = replay.summarize([needs_retry] * 2, arm, "vision-confidence", cut)
        self.assertEqual(totals["optional_attempts"], 2)
        self.assertEqual(totals["poor_to_good"], 2)
        self.assertEqual(totals["checker_calls"], 0)

    def test_pilot_caps_attempts_even_when_the_first_reread_fails(self):
        low = self.page(vision="bad", confidence=0.995)
        failure = self.page(vision="bad", confidence=0.9, ovis="")
        unread = self.page(vision="", confidence=0.9)
        high = self.page(vision="bad", confidence=0.99501)
        pages = [unread, high, failure] + [low] * 6
        decisions = list(replay.pilot_decisions(pages))
        self.assertEqual([d.retry is not None for d in decisions],
                         [False, False, True, True, True, True, True, False, False])
        self.assertIs(decisions[2].result, failure.reads[replay.V])
        self.assertIs(decisions[-1].result, low.reads[replay.V])

    def test_holdout_keeps_collections_intact(self):
        good = self.page()
        pages = [replay.Page(f"group {g}", good.kind, good.reads, good.disagreement) for g in range(33)] * 2
        pages += pages[:30]
        dev, held = replay.split_owner(pages)
        dev_groups, held_groups = {p.group for p in dev}, {p.group for p in held}
        self.assertFalse(dev_groups & held_groups)
        self.assertEqual((len(dev_groups), len(held_groups)), (22, 11))
        self.assertEqual(len(dev) + len(held), len(pages))

    def test_managed_probe_replaces_selected_failure_and_its_time(self):
        failed = replace(self.page(ovis="", confidence=0.9), identity="probe")
        managed = replay.reading("abc def", "worse", 6)
        pages = [failed]
        replaced = replay.replace_capped_attempt(pages, ("probe", managed))
        arm = replay.ARMS["vision-first"]
        before = replay.summarize(pages, arm, "capped-pilot", baseline="first")
        after = replay.summarize(replaced, arm, "capped-pilot", baseline="first")
        self.assertEqual((before["retry_failed"], after["retry_failed"]), (1, 0))
        self.assertEqual((before["retry_read_minutes_per_1000"], after["retry_read_minutes_per_1000"]),
                         (333.3, 100.0))
        self.assertEqual(after["accepted_lower_quality"], 1)
        self.assertEqual(after["degraded_at_least_5_points"], 1)
        with self.assertRaises(ValueError):
            replay.replace_capped_attempt([self.page(confidence=0.9)] * 5 + pages, ("probe", managed))


if __name__ == "__main__":
    unittest.main()
