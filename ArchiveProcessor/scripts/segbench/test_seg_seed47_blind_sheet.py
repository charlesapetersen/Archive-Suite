"""Tests for seg_seed47_blind_sheet.py (W46.seg-seed47-blind-check). Run with the shared env: $(./torch-env.sh)."""
import unittest

import seg_seed47_blind_sheet as S


def row(box, gap, ref, c1, s47, kinds=("document", "document")):
    return {"box": box, "material": "m", "gap": gap, "left": gap, "right": gap + 1, "kinds": list(kinds),
            "reference": ref, "routes": {}, "shipped-c1": c1, "seed-47": s47, "flags": {}}


class Select(unittest.TestCase):
    def rows(self):
        out = [row("b", g, "same", "same", "same") for g in range(1, 30)]
        out += [row("b", g, "new", "new", "new") for g in range(30, 40)]
        out += [row("b", 40, "same", "same", "new"),       # seed-47 extra split
                row("b", 41, "new", "same", "same"),       # both miss
                row("b", 42, "unsure", "new", "same"),     # arms differ, reference unsure
                row("b", 43, "unsure", "new", "new"),      # unsure and arms agree: not asked
                row("b", 44, "new", "same", "same", kinds=("folder", "document"))]  # a divider: never asked
        return out

    def test_disputes_and_seeded_controls(self):
        picked = S.select(self.rows(), seed=1)
        disputed = sorted(r["gap"] for r in picked if r["role"] == "disputed")
        self.assertEqual(disputed, [40, 41, 42])
        controls = [r for r in picked if r["role"] == "control"]
        self.assertEqual(sorted(r["reference"] for r in controls), ["new"] * 3 + ["same"] * 3)
        self.assertEqual([r["id"] for r in picked], [f"G{k:02d}" for k in range(1, 10)])
        self.assertEqual([r["gap"] for r in picked], sorted(r["gap"] for r in picked))

    def test_draw_independent_of_input_order(self):
        a = S.select(self.rows(), seed=3)
        b = S.select(list(reversed(self.rows())), seed=3)
        self.assertEqual([(r["gap"], r["role"]) for r in a], [(r["gap"], r["role"]) for r in b])

    def test_neighbours_hide_asked_gaps_and_name_dividers(self):
        rows = [row("b", 1, "new", "new", "new", kinds=("folder", "document")), row("b", 2, "same", "same", "new"),
                row("b", 3, "new", "same", "same")]
        by_gap = {(r["box"], r["gap"]): r for r in rows}
        item = dict(rows[1], id="G01")
        fields = S.neighbours(item, by_gap, {("b", 2): "G01", ("b", 3): "G02"})
        self.assertIn("folder divider", fields[0])
        self.assertIn("asked separately as G02", fields[1])
        self.assertFalse(any("new document starts" in f for f in fields))


class Score(unittest.TestCase):
    key = {"items": [
        {"id": "G01", "box": "b", "gap": 59, "role": "disputed", "reference": "same", "shipped-c1": "same",
         "seed-47": "new"},
        {"id": "G02", "box": "b", "gap": 40, "role": "disputed", "reference": "new", "shipped-c1": "new",
         "seed-47": "same"},
        {"id": "G03", "box": "b", "gap": 44, "role": "disputed", "reference": "new", "shipped-c1": "same",
         "seed-47": "new"},
        {"id": "G04", "box": "b", "gap": 4, "role": "control", "reference": "same", "shipped-c1": "same",
         "seed-47": "same"}]}

    def test_reference_upheld_keeps_c1(self):
        r = S.score(self.key, {"G01": "same", "G02": "new", "G03": "new", "G04": "same"})
        self.assertEqual(r["tallies"]["seed-47"], {"errors": 2, "false_splits": 1, "missed_starts": 1})
        self.assertEqual(r["tallies"]["shipped-c1"]["errors"], 1)
        self.assertEqual(r["extra_split_confirmed"], ["G01"])
        self.assertTrue(r["verdict"].startswith("keep shipped-c1"))

    def test_reference_wrong_at_extra_split_asks(self):
        r = S.score(self.key, {"G01": "new", "G02": "new", "G03": "new", "G04": "same"}, {"G01": "a new letter"})
        self.assertEqual(r["tallies"]["reference"]["missed_starts"], 1)
        self.assertTrue(r["verdict"].startswith("ask the owner"))
        self.assertEqual(r["notes_first"], {"G01": "a new letter"})

    def test_offset_asks(self):
        r = S.score(self.key, {"G01": "same", "G02": "same", "G03": "new", "G04": "same"})
        self.assertLess(r["tallies"]["seed-47"]["errors"], r["tallies"]["shipped-c1"]["errors"])
        self.assertTrue(r["verdict"].startswith("ask the owner"))

    def test_unsure_disputed_stays_open(self):
        r = S.score(self.key, {"G01": "unsure", "G02": "new", "G03": "new"})
        self.assertEqual(r["open"], ["G01", "G04"])
        self.assertTrue(r["verdict"].startswith("open"))


if __name__ == "__main__":
    unittest.main()
