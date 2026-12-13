"""Offline coverage for the full public subscription collector."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import model_sweep_chatgpt as subscription
import ocr_subscription_gpt as gpt


class FullCollectionTests(unittest.IsolatedAsyncioTestCase):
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
                read_page.assert_called_once_with(data, prompt, {}, included_only=True)

            self.assertEqual(saved.read_bytes(), prior)
            self.assertEqual(gpt.saved_reply(gpt.destination(root, '895', jobs[1]),
                                             gpt.fingerprint(prompt, jobs[1]))['raw'], 'new reply')
            self.assertFalse(gpt.destination(root, '895', jobs[2]).exists())


if __name__ == '__main__':
    unittest.main()
