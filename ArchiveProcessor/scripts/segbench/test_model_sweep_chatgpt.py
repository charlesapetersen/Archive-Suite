import asyncio
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import AsyncMock, patch

import model_sweep_chatgpt as run
import model_sweep_chatgpt_score as score


def rotation_request():
    return {"arm": "rotation", "identity": "request", "job": ["page", 90, 0],
            "body": {"messages": [{"role": "user", "content": [
                {"type": "text", "text": "prompt"},
                {"type": "text", "text": "\nImage A:"},
                {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,AAAA"}},
                {"type": "text", "text": "\nImage B:"},
                {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,BBBB"}},
            ]}]}}


class FrozenRequests(unittest.TestCase):
    def test_codex_input_preserves_labels_image_bytes_and_order(self):
        self.assertEqual(run.codex_input(rotation_request()), [
            {"type": "text", "text": "prompt"},
            {"type": "text", "text": "\nImage A:"},
            {"type": "image", "url": "data:image/jpeg;base64,AAAA"},
            {"type": "text", "text": "\nImage B:"},
            {"type": "image", "url": "data:image/jpeg;base64,BBBB"},
        ])

    def test_reply_is_keyed_by_model_effort_and_frozen_body(self):
        row = rotation_request()
        astra, terra = run.MODELS
        with TemporaryDirectory() as temp:
            root = Path(temp)
            run.save(root, row, astra, {"text": "A", "seconds": 1})
            self.assertEqual(run.cached(root, row, astra)["text"], "A")
            self.assertIsNone(run.cached(root, row, terra))
            with patch.object(run, "EFFORT", "high"), self.assertRaisesRegex(ValueError, "frozen request"):
                run.cached(root, row, astra)
            row["body"]["messages"][0]["content"][0]["text"] += "!"
            with self.assertRaisesRegex(ValueError, "frozen request"):
                run.cached(root, row, astra)

    def test_frozen_body_changes_are_rejected_before_collection(self):
        row = rotation_request()
        with TemporaryDirectory() as temp:
            baseline = Path(temp) / row["arm"]
            baseline.mkdir()
            (baseline / "request.json").write_text(json.dumps({"identity": row["identity"], "body_sha256": "wrong"}))
            with patch.object(run.frozen, "build_rows", return_value=[row]), patch.object(run.frozen, "check_rows"), \
                 patch.object(run, "REFERENCE", Path(temp)), self.assertRaisesRegex(ValueError, "frozen Gemini run"):
                run.build_requests()

    def test_child_environment_drops_billed_keys_and_provider_overrides(self):
        with patch.dict(os.environ, {"OPENAI_API_KEY": "test", "CODEX_API_KEY": "test",
                                     "OPENAI_BASE_URL": "test", "CHATGPT_BASE_URL": "test",
                                     "CODEX_HOME": "/local/auth"}, clear=True):
            self.assertEqual(run.child_environment(), {"CODEX_HOME": "/local/auth"})

    def test_checks_account_usage_before_continuing(self):
        client = run.Codex()
        snapshot = {"ordinaryUsageAllowed": True, "rateLimits": {"primary": {"resetsAt": 500, "usedPercent": 100}}}
        client.rpc = AsyncMock(return_value=snapshot)
        with patch.object(run.time, "time", return_value=400), self.assertRaisesRegex(run.CollectionStopped, "Reset"):
            asyncio.run(client.check_usage())
        with patch.object(run.time, "time", return_value=600):
            asyncio.run(client.check_usage())

    def test_model_fallback_is_rejected_before_sending_owner_input(self):
        client = run.Codex()
        client.rpc = AsyncMock(return_value={"model": "fallback", "reasoningEffort": "low", "modelProvider": "openai"})
        client.send = AsyncMock()
        with self.assertRaisesRegex(run.CollectionStopped, "did not acknowledge"):
            asyncio.run(client.read(rotation_request(), "gpt-6.2-astra"))
        client.send.assert_not_called()

    def test_server_model_reroute_does_not_count_as_a_reply(self):
        client = run.Codex()
        model = "gpt-6.2-astra"
        client.rpc = AsyncMock(return_value={"model": model, "reasoningEffort": "low", "modelProvider": "openai",
                                             "thread": {"id": "thread"}})
        client.send = AsyncMock()
        client.receive = AsyncMock(return_value={"method": "model/rerouted", "params": {"threadId": "thread"}})
        with self.assertRaisesRegex(run.CollectionStopped, "rerouted"):
            asyncio.run(client.read(rotation_request(), model))


class PairedScoring(unittest.TestCase):
    def test_date_same_documents_and_discordant_cases(self):
        r = score.paired_dating([True, False, False, True], [False, True, False, True])
        self.assertEqual((r["n"], r["new"], r["old"], r["new_only"], r["old_only"], r["sign_p"]),
                         (4, 2, 2, 1, 1, 1))
        self.assertLess(r["delta_pp_ci"][0], 0)
        self.assertGreater(r["delta_pp_ci"][1], 0)

    def test_rotation_preserves_page_clusters(self):
        new = {("one", t): True for t in (0, 90, 180, 270)}
        old = {k: False for k in new}
        new["two", 0] = old["two", 0] = True
        r = score.paired_rotation(new, old, lambda k: k[0])
        self.assertEqual((r["n"], r["new_only"], r["old_only"]), (5, 4, 0))
        self.assertEqual(r["delta_pp_ci"], [0, 100])
        self.assertNotIn("sign_p", r)

    def test_excludes_partial_support_from_reports(self):
        with TemporaryDirectory() as folder, self.assertRaisesRegex(ValueError, "collect all 1 replies"):
            score.load_replies(Path(folder), [rotation_request()], ["gpt-6.2-astra"])

    def test_rotation_uses_existing_label_parser_and_keeps_abstention(self):
        row = rotation_request()
        with TemporaryDirectory() as temp:
            root = Path(temp)
            run.save(root, row, "gpt-6.2-astra", {"text": "?", "seconds": 1})
            run.save(root, row, "gpt-6.1-terra", {"text": "B", "seconds": 2})
            _, rot, stats = score.load_replies(root, [row], run.MODELS)
        self.assertIsNone(rot["gpt-6.2-astra"]["page", 90]["found"])
        self.assertEqual(rot["gpt-6.1-terra"]["page", 90]["found"], 90)
        self.assertEqual(stats["gpt-6.1-terra"]["median_seconds"]["rotation"], 2)
