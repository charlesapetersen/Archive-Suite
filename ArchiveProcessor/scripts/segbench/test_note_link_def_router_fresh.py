import tempfile
import unittest
from pathlib import Path

from pypdf import PdfWriter
from pypdf.generic import RectangleObject

from note_link_def_router_fresh import split_spreads
from note_link_fresh_ref_builder import load_pdf_geometries


class SplitSpreadTests(unittest.TestCase):
    def test_split_follows_display_order_with_rotated_crop_box(self):
        with tempfile.TemporaryDirectory() as td:
            source, output = Path(td) / "source.pdf", Path(td) / "split.pdf"
            writer = PdfWriter()
            writer.add_blank_page(400, 600)
            spread = writer.add_blank_page(600, 900)
            spread.cropbox = RectangleObject([50, 100, 550, 800])
            spread.rotate(90)
            writer.write(source)
            source_bytes = source.read_bytes()

            with self.assertRaisesRegex(ValueError, "each wide page"):
                split_spreads(source, output, {})
            self.assertFalse(output.exists())

            mapping = split_spreads(source, output, {1: 0.45})
            self.assertEqual([(r["source_page"], r["side"]) for r in mapping],
                             [(0, "whole"), (1, "left"), (1, "right")])
            pages = load_pdf_geometries(output)
            self.assertEqual([(p["bounds"], p["rotation"]) for p in pages], [
                ([0, 0, 400, 600], 0),
                ([50, 100, 550, 415], 90),
                ([50, 415, 550, 800], 90),
            ])
            self.assertEqual(source.read_bytes(), source_bytes)


if __name__ == "__main__":
    unittest.main()
