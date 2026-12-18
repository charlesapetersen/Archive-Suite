"""Unit tests for coverage-aware Colab batch planning in ext_colab_batch.py."""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ext_colab_batch as ecb  # noqa: E402


class ExtColabBatchPlanTests(unittest.TestCase):
    def test_rank_ordering_zero_specialist_one_two_and_inflight_dedup(self):
        manifest = [
            {'stratum': 'N41', 'language': 'Amharic', 'script': 'Ethi', 'kind': 'print'},
            {'stratum': 'L20', 'language': 'Mauritian Creole', 'script': 'Latn', 'kind': 'print'},
            {'stratum': 'N11', 'language': 'Bengali', 'script': 'Beng', 'kind': 'print'},
            {'stratum': 'L16', 'language': 'Nahuatl', 'script': 'Latn', 'kind': 'manuscript'},
            {'stratum': 'N10', 'language': 'Urdu', 'script': 'Aran', 'kind': 'print'},
            {'stratum': 'E1', 'language': 'English', 'script': 'Latn', 'kind': 'print'},
        ]
        scores = [
            # N11 already has 1 core local read and 1 specialist
            {'stratum': 'N11', 'reader': 'PaddleOCR-VL-1.6 (Cloud GPU T4)', 'nes': 0.85},
            {'stratum': 'N11', 'reader': 'Indic-OCR-0.9B (Cloud GPU T4)', 'nes': 0.90},
            # L16 has 1 core local read
            {'stratum': 'L16', 'reader': 'PaddleOCR-VL-1.6 (Cloud GPU T4)', 'nes': 0.60},
            # N10 has 2 core local reads, no specialist
            {'stratum': 'N10', 'reader': 'PaddleOCR-VL-1.6 (Cloud GPU T4)', 'nes': 0.28},
            {'stratum': 'N10', 'reader': 'OvisOCR3 (Cloud GPU T4)', 'nes': 0.35},
            # Cloud reads do not count as local reads
            {'stratum': 'L20', 'reader': 'Gemini 4 Hydrogen (Cloud)', 'nes': 0.95},
        ]
        # E1 already has 1 core job in flight -> should not get a 0-local rank-100 slot
        inflight = {('E1', 'lightonocr3-4b')}

        summary, items = ecb.compute_plan(manifest, scores, inflight)
        self.assertEqual(summary['active_strata'], 6)
        self.assertEqual(summary['zero_local'], 3)  # E1, L20, N41 (scored only)
        self.assertEqual(summary['one_local'], 1)   # L16
        self.assertEqual(summary['two_local'], 2)   # N10, N11

        by_key = {(it['stratum'], it['rank']): it for it in items}
        # L20 and N41 get rank 100 (0 local, none inflight); E1 gets rank 300 (1 inflight)
        self.assertIn(('L20', ecb.RANK_ZERO_LOCAL), by_key)
        self.assertIn(('N41', ecb.RANK_ZERO_LOCAL), by_key)
        self.assertNotIn(('E1', ecb.RANK_ZERO_LOCAL), by_key)
        self.assertIn(('E1', ecb.RANK_ONE_LOCAL), by_key)
        # N41 (Ethi) and N10 (Aran) get rank 200 specialist; N11 already has one
        self.assertIn(('N41', ecb.RANK_SPECIALIST), by_key)
        self.assertIn(('N10', ecb.RANK_SPECIALIST), by_key)
        self.assertNotIn(('N11', ecb.RANK_SPECIALIST), by_key)
        # L16 gets rank 300 (2nd read, different from paddle-vl16)
        self.assertIn(('L16', ecb.RANK_ONE_LOCAL), by_key)
        self.assertNotEqual(by_key[('L16', ecb.RANK_ONE_LOCAL)]['reader'], 'paddle-vl16')
        # N10 gets rank 400 (3rd read -> lightonocr3-4b)
        self.assertIn(('N10', ecb.RANK_TWO_LOCAL), by_key)
        self.assertEqual(by_key[('N10', ecb.RANK_TWO_LOCAL)]['reader'], 'lightonocr3-4b')
        # Items are strictly ordered by rank
        ranks = [it['rank'] for it in items]
        self.assertEqual(ranks, sorted(ranks))


if __name__ == '__main__':
    unittest.main()
