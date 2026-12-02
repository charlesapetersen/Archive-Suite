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

    def test_other_400_keeps_its_reservation(self):
        self._failed("c", 400, {"type": "invalid_request_error", "message": "image too large"})
        with self.assertRaisesRegex(RuntimeError, "unrecognized 400"):
            M.cmd_release_budget(SimpleNamespace())
        self.assertEqual(self._ledger()["c"]["charge"], 0.02)
        self.assertTrue((M.STORE / "replies" / "cccc.json").exists())


if __name__ == "__main__":
    unittest.main()
