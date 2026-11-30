from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import model_sweep_relay as sweep


class RelayPreflightTests(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.replies = Path(scratch.name)

    def test_request_identity_binds_endpoint_arm_job_model_and_settings(self):
        body = {"model": "gemini-3.8-flash", "max_tokens": 4096}
        original = sweep.request_identity("dating", ["image", "sample"], body)
        self.assertNotEqual(original, sweep.request_identity("rotation", ["image", "sample"], body))
        self.assertNotEqual(original, sweep.request_identity("dating", ["image", "another"], body))
        self.assertNotEqual(original, sweep.request_identity("dating", ["image", "sample"],
                                                            {**body, "model": "gemini-3.7-flash"}))
        self.assertNotEqual(original, sweep.request_identity("dating", ["image", "sample"],
                                                            {**body, "max_tokens": 2048}))
        with patch.object(sweep, "ENDPOINT", "https://example.invalid"):
            self.assertNotEqual(original, sweep.request_identity("dating", ["image", "sample"], body))

    def test_resume_skips_attempted_rows_and_retains_unsettled_reservation(self):
        complete = {"model": sweep.ARMS["dating"][0], "request_sha256": "a",
                    "status": "ok", "reserved": "0.08", "cost": "0.02"}
        uncertain = {**complete, "request_sha256": "b", "status": "reserved", "cost": None}
        ledger = {"small/prior": {**complete, "cost": "0.020"},
                  "mini/prior": {**complete, "status": "length", "cost": "0.00620542"},
                  "relay/dating/a": complete, "relay/dating/b": uncertain}
        plan = {"a": "dating", "b": "dating", "c": "dating", "d": "rotation"}
        with self.assertRaisesRegex(ValueError, "lacks a matching saved reply"):
            sweep.reconcile(ledger, plan, self.replies)
        reply = self.replies / "dating/a.json"
        reply.parent.mkdir()
        reply.write_text('{"request_sha256": "a"}')
        result = sweep.reconcile(ledger, plan, self.replies)
        self.assertEqual(result["earlier_usd"], "0.02620542")
        self.assertEqual(result["shared_remaining_usd"], "6.87379458")
        self.assertEqual(result["arms"]["dating"],
                         {"cap_usd": "1.50", "remaining_usd": "1.40", "needs_reconciliation": True,
                          "ok": 1, "reserved": 1, "pending": 1})
        self.assertEqual(result["arms"]["rotation"]["pending"], 1)
        self.assertFalse(result["arms"]["rotation"]["needs_reconciliation"])
        with self.assertRaisesRegex(ValueError, "does not match"):
            sweep.reconcile(ledger, {**plan, "a": "rotation"}, self.replies)

    def test_refuses_arm_overrun_and_shared_allocation_overrun(self):
        entry = {"model": sweep.ARMS["dating"][0], "request_sha256": "a",
                 "status": "uncertain", "reserved": "1.10", "cost": "1.51"}
        with self.assertRaisesRegex(ValueError, "allocation exceeded"):
            sweep.reconcile({"relay/dating/a": entry}, {"a": "dating"}, self.replies)
        with self.assertRaisesRegex(ValueError, "allocation exceeded"):
            sweep.reconcile({"small/prior": {**entry, "status": "ok", "cost": "0.26"}}, {}, self.replies)


if __name__ == "__main__":
    unittest.main()
