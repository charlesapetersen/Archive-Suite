import tempfile
import unittest
from pathlib import Path
import cv2
import numpy as np
import enh_power_run as E


class EnhPowerRunTests(unittest.TestCase):
    def test_glare_signal_distinguishes_localized_glare_from_white_paper(self):
        with tempfile.TemporaryDirectory() as td:
            tdp = Path(td)
            # 1. Uniform bright white paper -> score 0.0
            white = np.full((400, 400, 3), 245, dtype=np.uint8)
            p_white = tdp / "white.jpg"
            cv2.imwrite(str(p_white), white)
            g_white = E.glare_signal(p_white)
            self.assertEqual(g_white["score"], 0.0)

            # 2. Toned archival photo with localized bright low-sat specular patch -> positive score
            toned = np.full((400, 400, 3), (120, 145, 165), dtype=np.uint8)
            toned[120:220, 120:220] = (240, 240, 240)
            p_glare = tdp / "glare.jpg"
            cv2.imwrite(str(p_glare), toned)
            g_glare = E.glare_signal(p_glare)
            self.assertGreater(g_glare["score"], 0.5)

    def test_paired_stats_deterministic_and_accurate(self):
        diffs = [2.0, 2.5, 1.5, 2.0, 2.0, 2.2, 1.8, 2.0]
        s1 = E.paired_stats(diffs, rounds=2000, seed=0)
        s2 = E.paired_stats(diffs, rounds=2000, seed=0)
        self.assertEqual(s1, s2)
        self.assertAlmostEqual(s1["delta"], 2.0, places=2)
        self.assertGreater(s1["lo"], 1.5)
        self.assertLess(s1["p"], 0.02)

    def test_salted_key_stable(self):
        self.assertEqual(E.salted_key("btp:1"), E.salted_key("btp:1"))
        self.assertNotEqual(E.salted_key("btp:1"), E.salted_key("btp:2"))


if __name__ == "__main__":
    unittest.main()
