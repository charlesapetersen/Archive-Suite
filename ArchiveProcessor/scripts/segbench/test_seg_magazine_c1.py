"""W47.wh-seg-magazine: release-budget frees only refusals made before inference, on a scratch ledger.

    /usr/local/bin/python3 -m unittest test_seg_magazine_c1
"""
import json
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import seg_magazine_c1 as M  # noqa: E402


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.prev = M.STORE
        M.STORE = Path(self.tmp.name)
        (M.STORE / "replies").mkdir()

    def tearDown(self):
        M.STORE = self.prev
        self.tmp.cleanup()

    def _failed(self, rid, http, error):
        sha = rid * 4
        rec = {"id": rid, "event": "settle", "charge": 0.02, "route": "glm-c1", "valid": False, "usage": {},
               "http": http, "request_sha256": sha}
        with (M.STORE / "calls.jsonl").open("a") as f:
            f.write(json.dumps({**rec, "event": "reserve"}) + "\n" + json.dumps(rec) + "\n")
        (M.STORE / "replies" / f"{sha}.json").write_text(json.dumps(
            {"valid": False, "raw": "", "response": {"error": error}, "request": {"id": rid}}))

    def _ledger(self):
        latest = {}
        for line in (M.STORE / "calls.jsonl").read_text().splitlines():
            r = json.loads(line)
            latest[r["id"]] = r
        return latest

    def test_invalid_model_name_and_budget_refusals_are_released(self):
        self._failed("a", 400, {"type": "invalid_request_error",
                                "message": "/chat/completions: Invalid model name passed in model=GLM 5.3 Flash."})
        self._failed("b", 422, {"type": "budget_exceeded", "message": "Budget has been exceeded!"})
        M.cmd_release_budget(SimpleNamespace())
        led = self._ledger()
        for rid in ("a", "b"):
            self.assertEqual(led[rid]["event"], "retry-approved")
            self.assertEqual(led[rid]["charge"], 0)
            self.assertTrue((M.STORE / "failed-replies" / f"{rid}.json").exists())
        self.assertIn("no deployment", led["a"]["reason"])
        self.assertFalse(list((M.STORE / "replies").iterdir()))

    def test_openrouter_provider_refusal_is_released_only_for_glm(self):
        self._failed("d", 405, {"message": "Provider returned error", "code": 405, "metadata": {"raw": "<html>"}})
        M.cmd_release_budget(SimpleNamespace())
        self.assertEqual(self._ledger()["d"]["event"], "retry-approved")
        self.assertIn("pinned provider", self._ledger()["d"]["reason"])
        self._failed("e", 405, {"message": "Provider returned error", "code": 405})
        with (M.STORE / "calls.jsonl").open("a") as f:   # the same refusal on a Luna (gateway) route stays held
            f.write(json.dumps({**self._ledger()["e"], "route": "luna-c1"}) + "\n")
        with self.assertRaisesRegex(RuntimeError, "unrecognized 405"):
            M.cmd_release_budget(SimpleNamespace())

    def test_other_400_keeps_its_reservation(self):
        self._failed("c", 400, {"type": "invalid_request_error", "message": "image too large"})
        with self.assertRaisesRegex(RuntimeError, "unrecognized 400"):
            M.cmd_release_budget(SimpleNamespace())
        self.assertEqual(self._ledger()["c"]["charge"], 0.02)
        self.assertTrue((M.STORE / "replies" / "cccc.json").exists())


class OpenRouterTest(unittest.TestCase):
    """W47.wh-seg-magazine-glm: a frozen GLM body reaches OpenRouter changed only in the provider's names."""
    FROZEN = {"model": "GLM 5.3 Flash", "temperature": 0, "max_tokens": 32768,
              "messages": [{"role": "user", "content": [{"type": "text", "text": "Page 1:"}]}],
              "response_format": {"type": "json_object"}, "reasoning_effort": "low"}

    def test_body_keeps_everything_but_the_provider_names(self):
        out = M.openrouter_body(self.FROZEN)
        for k in ("temperature", "max_tokens", "messages", "response_format"):
            self.assertEqual(out[k], self.FROZEN[k])
        self.assertEqual(out["model"], "z-ai/glm-5.3-flash")
        self.assertEqual(out["reasoning"], {"effort": "low", "exclude": True})
        self.assertNotIn("reasoning_effort", out)
        self.assertEqual(out["provider"], {"order": ["z-ai"], "allow_fallbacks": False, "quantizations": ["fp8"]})
        with self.assertRaises(AssertionError):
            M.openrouter_body({**self.FROZEN, "model": "gpt-5.6-luna"})

    def test_transport_routes_glm_to_openrouter_and_luna_to_the_gateway(self):
        from unittest import mock
        import method_openrouter as R
        gw = mock.Mock()
        t = M.Transport(gw)
        resp = mock.Mock(url=R.API + "/chat/completions")
        resp.json.return_value = {"usage": {"cost": 0.0012}}
        with mock.patch("requests.post", return_value=resp) as post, mock.patch.object(R, "_key", "k"):
            self.assertIs(t.request("/chat/completions", self.FROZEN), resp)
            self.assertEqual(post.call_args.args[0], R.API + "/chat/completions")
            self.assertEqual(post.call_args.kwargs["json"]["model"], "z-ai/glm-5.3-flash")
        self.assertEqual(t.gateway_cost(resp), 0.0012)
        luna = {**self.FROZEN, "model": "gpt-5.6-luna"}
        t.request("/chat/completions", luna)
        gw.request.assert_called_once_with("/chat/completions", luna, 300)
        other = mock.Mock(url="https://aiapi-prod.stanford.edu/v1/chat/completions")
        t.gateway_cost(other)
        gw.gateway_cost.assert_called_once_with(other)


if __name__ == "__main__":
    unittest.main()
