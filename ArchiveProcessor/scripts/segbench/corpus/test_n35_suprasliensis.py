"""Protect the folio mapping and spelling used by the frozen N35 reference."""
from pathlib import Path
import tempfile
import unittest

import n35_suprasliensis as source


class SuprasliensisTests(unittest.TestCase):
    def test_folio_38_uses_pdf_order_when_the_edition_moves_it_after_88(self):
        reading_order = [folio for folio in range(1, 119) if folio != 38]
        reading_order.insert(reading_order.index(88) + 1, 38)
        with tempfile.TemporaryDirectory() as tmp:
            reference = Path(tmp) / "reference.txt"
            reference.write_text("".join(
                f"1{folio:03d}{side}01 {'slovo' if folio == 38 else 'glas'}\n"
                for folio in reading_order for side in (1, 2)
            ))
            self.assertEqual(list(source.selected_pages(reference, [75, 76, 177])), [
                (75, "038r", "слово\n"),
                (76, "038v", "слово\n"),
                (177, "089r", "глас\n"),
            ])

    def test_keeps_early_letters_and_rejoins_a_split_word(self):
        self.assertEqual(
            source.unicode_body(["*ja !g$ . mO-", 'drosti "I U u jE jO']),
            "ꙗ гь · мѫдрости і ꙋ оу ѩ ѭ\n",
        )
