import math
import unittest

import seg_local_logprob_cal as cal


class TestSegLocalLogprobCal(unittest.TestCase):
    def test_extract_decision_logprobs_maps_boundary_spans(self):
        text = '{"boundaries":[{"between":[1,2],"decision":"new","confidence":0.99},{"between":[2,3],"decision":"continue","confidence":0.95}]}'
        i_new = text.index('"new"') + 1
        i_cont = text.index('"continue"') + 1
        spans = [
            (0, i_new, 0, text[:i_new], -5.0, -5.0),
            (i_new, i_new + 3, 902, "new", -0.1, -2.1),
            (i_new + 3, i_cont, 0, text[i_new + 3:i_cont], -5.0, -5.0),
            (i_cont, i_cont + 8, 9252, "continue", -3.0, -0.2),
        ]
        got = cal.extract_decision_logprobs(text, spans, [1, 2, 3])
        self.assertEqual(set(got.keys()), {1, 2})
        self.assertEqual(got[1]["decision"], "new")
        self.assertAlmostEqual(got[1]["logit_diff"], 2.0, places=5)
        self.assertGreater(got[1]["p_new"], 0.88)
        self.assertEqual(got[2]["decision"], "continue")
        self.assertAlmostEqual(got[2]["logit_diff"], -2.8, places=5)
        self.assertLess(got[2]["p_new"], 0.06)

    def test_auroc_perfect_and_random(self):
        self.assertAlmostEqual(cal.auroc([0.1, 0.2, 0.8, 0.9], [1, 1, 0, 0]), 1.0)
        self.assertAlmostEqual(cal.auroc([0.9, 0.8, 0.2, 0.1], [1, 1, 0, 0]), 0.0)
        self.assertTrue(math.isnan(cal.auroc([0.5, 0.6], [0, 0])))


if __name__ == "__main__":
    unittest.main()
