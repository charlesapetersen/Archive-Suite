"""Offline checks for the exact wire settings and cap on a resumable paid replay."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import metadata_gateway_replay as replay
from metadata_gateway_score import pair


class GatewayReplayTests(unittest.TestCase):
    def test_wire_parameters_match_production(self):
        app = replay.SWIFT_APP
        route = (app / "Tagging/DateRoute+Run.swift").read_text()
        unified = (app / "Tagging/UnifiedMetadata+Run.swift").read_text()
        core = (replay.PROCESSOR / "ProcessorCore/Sources/ProcessorCore/DateRoute.swift").read_text()
        self.assertIn(f'static let gatewayModel = "{replay.G.MODEL}"', core)
        self.assertIn(f'static let maxTokens = {replay.CAPS["unified"]}', unified)
        for stage in ("trace", "dateImage"):
            self.assertIn(f'static let maxTokens = {replay.CAPS[stage]}', core)
        self.assertIn('"temperature": 0, "max_tokens": maxTokens, "reasoning_effort": "low"', route)
        self.assertEqual(replay.body("unified", "test", [])["messages"], [{"role": "user", "content": "test"}])

    def test_earlier_unsettled_attempt_prevents_any_new_request(self):
        prior = {"stage": "unified", "id": "prior", "reserved": 40_000_000}
        self.assertEqual(replay.charged(prior), prior["reserved"])
        with patch.object(replay, "prior_attempts", return_value=iter([prior])), patch.object(replay, "send") as send:
            with self.assertRaisesRegex(SystemExit, "unsettled"):
                replay.run(["unified"], None, 1)
        send.assert_not_called()

    def test_batch_cannot_consume_remaining_cap(self):
        job = ("unified", "synthetic", "test", [], replay.CAP)
        with tempfile.TemporaryDirectory() as tmp, patch.object(replay, "ROOT", Path(tmp)), \
                patch.object(replay, "jobs", return_value=iter([job])), patch.object(replay, "route", return_value={}), \
                patch.object(replay.G, "api_key", return_value="test"), patch.object(replay, "send") as send:
            with self.assertRaisesRegex(SystemExit, "Cap reached"):
                replay.run(["unified"], None, 1)
            self.assertEqual(list(replay.prior_attempts()), [])
        send.assert_not_called()

    def test_paired_interval_and_discordance(self):
        self.assertIsNone(pair([]))
        stable = pair([(False, False), (True, True)])
        self.assertEqual((stable["delta"], stable["lo"], stable["hi"]), (0, 0, 0))
        change = pair([(False, True), (False, True)])
        self.assertEqual((change["delta"], change["lo"], change["hi"]), (1, 1, 1))
        self.assertEqual((change["only_separate"], change["only_combined"]), (0, 2))


if __name__ == "__main__":
    unittest.main()
