"""Offline contracts for the frozen teacher check and its resumable receipts."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock, patch

import data
import method_window
import seg_kit_c3_chatgpt as bench


SOL, ASTRA = bench.MODELS
REQUEST = bench.Request("Sasha", (1, 2), "Frozen c3 prompt", (b"first JPEG", b"second JPEG"))
VALID = json.dumps({
    "pages": [{"page": n, "kind": "document"} for n in (1, 2)],
    "boundaries": [{"between": [1, 2], "decision": "continue", "confidence": 0.95}],
})


def returned(raw):
    return {"result": raw, "_wall_s": 1, "_usage": None}


class C3ChatGPT(unittest.TestCase):
    def test_request_identity_changes_with_model_effort_prompt_or_ordered_image_bytes(self):
        key = REQUEST.key(SOL)
        self.assertNotEqual(key, REQUEST.key(ASTRA))
        with patch.object(bench, "EFFORT", "medium"):
            self.assertNotEqual(key, REQUEST.key(SOL))
        self.assertNotEqual(key, bench.Request("Sasha", REQUEST.pages, "other", REQUEST.images).key(SOL))
        self.assertNotEqual(key, bench.Request("Sasha", REQUEST.pages, REQUEST.prompt, REQUEST.images[::-1]).key(SOL))

    def test_caches_the_unchanged_request_and_replays_without_a_call(self):
        def call(prompt, scratch, files, *, subscription_only):
            self.assertEqual(prompt, REQUEST.prompt)
            self.assertTrue(subscription_only)
            self.assertEqual(tuple(f.read_bytes() for f in files), REQUEST.images)
            self.assertEqual([f.name for f in files], [method_window.fname(n) for n in REQUEST.pages])
            self.assertTrue(all(f.parent == scratch for f in files))
            return returned(VALID)

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            bench.collect_window(root, SOL, REQUEST, call)
            offline = Mock(side_effect=AssertionError("replay tried to call Codex"))
            bench.collect_window(root, SOL, REQUEST, offline)
            offline.assert_not_called()
            path = bench.receipt(root, SOL, REQUEST)
            self.assertEqual(bench.answer(bench.read(path), REQUEST.pages)["boundaries"][1]["decision"], "continue")
            self.assertFalse(bench.receipt(root, ASTRA, REQUEST).exists())

    def test_usage_limit_preserves_invalid_receipt_and_resume_spends_only_remaining_attempt(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            call = Mock(side_effect=[returned('{"pages":[{}]}'), method_window.UsageLimit("reset")])
            with self.assertRaises(method_window.UsageLimit):
                bench.collect_window(root, SOL, REQUEST, call)
            path = bench.receipt(root, SOL, REQUEST)
            self.assertFalse(bench.complete(bench.read(path)))
            with self.assertRaisesRegex(ValueError, "no completed reply"):
                bench.answer(bench.read(path), REQUEST.pages)

            resumed = Mock(return_value=returned(VALID))
            bench.collect_window(root, SOL, REQUEST, resumed)
            resumed.assert_called_once()
            self.assertEqual([r["valid"] for r in bench.read(path)], [False, True])

    def test_two_invalid_replies_are_a_neutral_vote_under_the_original_scorer(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            call = Mock(return_value=returned("invalid"))
            bench.collect_window(root, SOL, REQUEST, call)
            self.assertEqual(call.call_count, 2)
            records = bench.read(bench.receipt(root, SOL, REQUEST))
            self.assertEqual(bench.answer(records, REQUEST.pages)["boundaries"][1],
                             {"decision": "new", "confidence": 0.5, "cue": "(window failed)"})

            col = data.Collection("Sasha", root, [data.Page(1, "New", None), data.Page(2, "Cont", None)])
            judges = {SOL: lambda *_, allow_call=False: bench.answer(records, REQUEST.pages),
                      ASTRA: lambda *_, allow_call=False: method_window.parse_answer(VALID, [1, 2])}
            rows, docs = bench.teacher.score_box(col, judges)
            self.assertEqual([(r["right"], r["false splits"], r["pages exact"], r["failed windows"]) for r in rows],
                             [(0, 1, 0, 1), (1, 0, 1, 0)])
            self.assertEqual(len(docs), 1)

    def test_incomplete_model_has_no_score(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(bench.teacher, "score_box") as score:
            with self.assertRaisesRegex(ValueError, "1 windows still pending"):
                bench.summarize(Path(folder), [], [REQUEST])
            score.assert_not_called()


if __name__ == "__main__":
    unittest.main()
