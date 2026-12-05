"""Offline tests of frozen OCR pairing, subscription gating and resumption."""
import base64
from dataclasses import replace
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import ocr_subscription_compare as runner


class FakeCodex:
    def __init__(self, *, included=True, fail_model=None):
        self.included = included
        self.fail_model = fail_model
        self.reads = []
        self.checks = 0
        self.verified = ()

    async def __aenter__(self):
        return self

    async def __aexit__(self, *_):
        pass

    async def verify_models(self, models):
        self.verified = models

    async def check_usage(self, *, included_only=False):
        if not included_only:
            raise AssertionError("Collector allowed paid credits.")
        self.checks += 1
        if not self.included:
            raise runner.subscription.CollectionStopped("Included usage unavailable.")

    async def read_inputs(self, inputs, model, instructions):
        self.reads.append((inputs, model, instructions))
        if model == self.fail_model:
            raise runner.subscription.CollectionStopped("Model was rerouted.")
        return {"text": "KIND: printed\nTABLE: no\nTEXT:\ntext", "seconds": 1, "finish": "completed", "usage": None}


class CollectionTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.source = Path(self.tmp.name)
        self.root = self.source / "replies"
        self.image = self.source / "images" / "sample.jpg"
        self.image.parent.mkdir()
        self.image.write_bytes(b"frozen JPEG fixture")
        self.page = runner.Page("96", "Frozen prompt", {"id": "sample",
            "sha256": hashlib.sha256(self.image.read_bytes()).hexdigest()}, self.source)

    async def test_checked_subscription_uses_frozen_input_and_resumes(self):
        codex = FakeCodex()
        with patch.object(runner.subscription, "Codex", return_value=codex):
            self.assertEqual(await runner.collect(self.root, [self.page], 1, 1), 1)
            self.assertEqual(await runner.collect(self.root, [self.page], 1, 1), 0)
            self.assertEqual(await runner.collect(self.root, [self.page], 1, 1), 0)
        self.assertEqual(codex.verified, runner.MODELS)
        self.assertEqual(codex.checks, 2)
        self.assertEqual([m for _, m, _ in codex.reads], list(runner.MODELS))
        inputs, _, instructions = codex.reads[0]
        self.assertTrue(inputs[0]["text"].startswith(instructions + "\n\n"))
        self.assertTrue(inputs[0]["text"].endswith(self.page.prompt))
        self.assertEqual(base64.b64decode(inputs[1]["url"].split(",", 1)[1]), self.image.read_bytes())
        for model in runner.MODELS:
            self.assertIsNotNone(runner.cached(self.root, self.page, model))

    async def test_missing_included_usage_blocks_dispatch(self):
        codex = FakeCodex(included=False)
        with patch.object(runner.subscription, "Codex", return_value=codex):
            with self.assertRaisesRegex(runner.subscription.CollectionStopped, "Included usage unavailable"):
                await runner.collect(self.root, [self.page], 2, 1)
        self.assertEqual(codex.reads, [])
        self.assertEqual(len(runner.pending_work(self.root, [self.page])), 2)

    async def test_failed_page_stays_pending_and_partner_is_saved(self):
        first, second = runner.MODELS
        codex = FakeCodex(fail_model=first)
        with patch.object(runner.subscription, "Codex", return_value=codex):
            with self.assertRaisesRegex(runner.subscription.CollectionStopped, "rerouted"):
                await runner.collect(self.root, [self.page], 2, 2)
        self.assertIsNotNone(runner.cached(self.root, self.page, second))
        self.assertEqual(runner.pending_work(self.root, [self.page]), [(self.page, first)])

    async def test_changed_image_is_rejected_before_dispatch(self):
        self.image.write_bytes(b"changed")
        codex = FakeCodex()
        with patch.object(runner.subscription, "Codex", return_value=codex):
            with self.assertRaisesRegex(ValueError, "image has changed"):
                await runner.collect(self.root, [self.page], 1, 1)
        self.assertEqual(codex.reads, [])

    async def test_mismatched_prompt_or_model_is_not_reused(self):
        model, other = runner.MODELS
        codex = FakeCodex()
        with patch.object(runner.subscription, "Codex", return_value=codex):
            await runner.collect(self.root, [self.page], 1, 1)
        with self.assertRaisesRegex(SystemExit, "different model, prompt or input"):
            runner.cached(self.root, replace(self.page, prompt="Changed"), model)
        dest = runner.receipt(self.root, self.page, model)
        record = json.loads(dest.read_text())
        dest.write_text(json.dumps({**record, "model": other}))
        with self.assertRaisesRegex(SystemExit, "different model, prompt or input"):
            runner.cached(self.root, self.page, model)


class ScoreTests(unittest.TestCase):
    def test_matched_strict_and_answered_subsets(self):
        from ocr_subscription_compare_report import pair_result, stats

        a, b = runner.MODELS
        rows = [({a: .9, b: .8}, {a: 5, b: 2}), ({a: None, b: .5}, {a: 7, b: 4}),
                ({a: .4, b: .8}, {a: 6, b: 5})]
        pair = pair_result(rows, a, b)
        self.assertEqual(pair["strict"]["n"], 3)
        self.assertAlmostEqual(pair["strict"]["delta"], -.8 / 3)
        self.assertEqual(pair["both_answered"]["n"], 2)
        self.assertAlmostEqual(pair["both_answered"]["delta"], -.15)
        self.assertEqual(pair["median_paired_seconds"], 3)
        self.assertEqual(stats(rows, a)["answered"], 2)
        self.assertAlmostEqual(stats(rows, a)["strict_nes"], 1.3 / 3)
        self.assertEqual(stats(rows, a)["median_seconds"], 6)
        self.assertEqual(stats(rows, a)["max_seconds"], 7)

    def test_incomplete_comparison_refuses_to_publish(self):
        from ocr_subscription_compare_report import results

        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            page = runner.Page("96", "Prompt", {"id": "missing"}, root)
            with self.assertRaisesRegex(SystemExit, "2 new replies are pending"):
                results(root, root, [page])


if __name__ == "__main__":
    unittest.main()
