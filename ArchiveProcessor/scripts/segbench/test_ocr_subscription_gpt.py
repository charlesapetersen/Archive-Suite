"""Offline coverage for the full public subscription collector."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import AsyncMock, Mock, patch

import model_sweep_chatgpt as subscription
import ocr_subscription_gpt as gpt


class FullCollectionTests(unittest.IsolatedAsyncioTestCase):
    async def test_shuts_down_usage_guard_even_when_server_ignores_eof(self):
        client = subscription.Codex()
        client.scratch = Mock()
        client.process = Mock(returncode=None, wait=AsyncMock(return_value=0))

        async def expire(wait, timeout):
            await wait
            self.assertEqual(timeout, 5)
            raise TimeoutError

        with patch.object(subscription.asyncio, 'wait_for', side_effect=expire):
            await client.__aexit__()
        client.process.stdin.close.assert_called_once()
        client.process.kill.assert_called_once()
        self.assertEqual(client.process.wait.await_count, 2)
        client.scratch.cleanup.assert_called_once()

    async def test_resumes_verified_receipts_and_checks_included_usage_before_each_wave(self):
        data = b'frozen JPEG fixture'
        prompt = 'Frozen prompt'
        jobs = [{'id': str(i), 'sha256': hashlib.sha256(data).hexdigest()} for i in range(3)]

        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'images').mkdir()
            for job in jobs:
                (root / 'images' / (job['id'] + '.jpg')).write_bytes(data)
            saved = gpt.destination(root, '895', jobs[0])
            saved.parent.mkdir()
            saved.write_text(json.dumps({**gpt.fingerprint(prompt, jobs[0]), 'raw': 'saved'}))
            prior = saved.read_bytes()

            with (patch.object(gpt, 'inputs', return_value=(prompt, [(job, root) for job in jobs])),
                  patch.object(gpt, 'subscribe', return_value={}),
                  patch.object(gpt, 'read_page', return_value=('new reply', 1.0, {})) as read_page,
                  patch.object(subscription, 'Codex') as codex):
                guard = codex.return_value.__aenter__.return_value
                guard.check_usage.side_effect = [None, None, subscription.CollectionStopped('Usage stopped')]
                with self.assertRaisesRegex(subscription.CollectionStopped, 'Usage stopped'):
                    await gpt.collect_full(root, limit=3, batches=1, workers=1)
                guard.verify_models.assert_awaited_once_with((gpt.MODEL,))
                self.assertEqual(guard.check_usage.await_count, 3)
                for check in guard.check_usage.await_args_list:
                    self.assertEqual(check.kwargs, {'included_only': True})
                read_page.assert_called_once_with(data, prompt, {}, included_only=True, scratch=None, suffix='.jpg')

            self.assertEqual(saved.read_bytes(), prior)
            self.assertEqual(gpt.saved_reply(gpt.destination(root, '895', jobs[1]),
                                             gpt.fingerprint(prompt, jobs[1]))['raw'], 'new reply')
            self.assertFalse(gpt.destination(root, '895', jobs[2]).exists())


class FullReportTests(unittest.TestCase):
    def test_pairs_use_the_comparators_coverage_and_preserve_failed_reads(self):
        from ocr_subscription_gpt_full_report import group_result

        result = group_result([
            {'gpt': (0.9, 2), 'gemini': (0.8, 3), 'qwen3-vl-235b': (0.6, 4)},
            {'gpt': (None, 4), 'gemini': (0.7, 3), 'qwen3-vl-235b': (None, 5)},
            {'gpt': (0.6, 3), 'gemini': (None, 7)},
        ])
        self.assertEqual(result['routes']['gpt']['attempted'], 3)
        self.assertEqual(result['routes']['gpt']['answered'], 2)
        self.assertAlmostEqual(result['routes']['gpt']['strict_nes'], 0.5)
        self.assertAlmostEqual(result['routes']['gpt']['answered_nes'], 0.75)
        self.assertEqual(result['pairs']['gemini']['strict']['n'], 3)
        self.assertEqual(result['pairs']['qwen3-vl-235b']['strict']['n'], 2)
        self.assertEqual(result['pairs']['qwen3-vl-235b']['both_answered']['n'], 1)
        self.assertAlmostEqual(result['pairs']['qwen3-vl-235b']['strict']['delta'], 0.15)


if __name__ == '__main__':
    unittest.main()
