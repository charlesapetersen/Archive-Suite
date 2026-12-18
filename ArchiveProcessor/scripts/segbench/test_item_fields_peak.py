#!/usr/bin/env python3
"""W52.proc-mac-item-fields-peak-tradeoff: the arms change only what they name, and a document an arm leaves
unchanged takes the shipped reading.

    python3 -m unittest test_item_fields_peak
"""
import json
import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import item_fields_mac as M  # noqa: E402
import item_fields_peak as P  # noqa: E402
import item_fields_retruth as IR  # noqa: E402


def doc(n):
    return {"id": f"d{n}", "part": "base", "pages": [f"p{i}.pdf" for i in range(n)]}


class Arms(unittest.TestCase):
    def test_which_documents_change(self):
        self.assertTrue(P.changes(doc(1), "side1024"))
        self.assertFalse(P.changes(doc(6), "pages6"))
        self.assertTrue(P.changes(doc(7), "pages6"))

    def test_caps(self):
        self.assertEqual(P.capped(list(range(11)), 4, 2), [0, 1, 2, 3, 9, 10])
        self.assertEqual(P.capped(list(range(11)), 8, 2), IR.capped(list(range(11))))

    def test_side1024_keeps_the_shipped_prompt(self):
        d = doc(3)
        with mock.patch.object(IR, "doc_text", return_value="TEXT"):
            self.assertEqual(P.prompt_of(d, "side1024"), M.prompt_of(d, "image"))

    def test_pages6_prompt_names_its_cap_and_carries_six_pages(self):
        d = doc(11)
        with mock.patch.object(IR, "page_text", side_effect=lambda p: p):
            s = P.prompt_of(d, "pages6")
        self.assertIn("the first 4 and the last 2", s)
        self.assertNotIn("the first 8 and the last 2", s)
        self.assertEqual(s.count("[page "), 6)
        self.assertIn("[page 11 of 11]\np10.pdf", s)
        self.assertNotIn("[page 5 of 11]", s)
        opening = M.IMAGE_OPENING.replace("first 8", "first 4")
        self.assertEqual(s.split("{")[0], IR.PROMPT.replace(M.IMAGE_OPENING, opening).split("{")[0])


class Readings(unittest.TestCase):
    def test_unchanged_document_takes_the_shipped_reading(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(P, "OUT", tmp), \
                mock.patch.object(M, "reading", return_value={"kind": "letter"}) as shipped:
            os.makedirs(os.path.join(tmp, "pages6"))
            with open(os.path.join(tmp, "pages6", "a.json"), "w") as fh:
                json.dump({"raw": '{"kind": "memo"}'}, fh)
            got = P.arm_readings("pages6", ["a", "b"])
        self.assertEqual(got["a"]["kind"], "memo")
        self.assertEqual(got["b"], {"kind": "letter"})
        shipped.assert_called_once_with(P.MODEL, "image", "b")


if __name__ == "__main__":
    unittest.main()
