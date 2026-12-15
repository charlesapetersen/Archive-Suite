"""Keep the public world-era map tied to an auditable, export-safe registry."""

import json
from pathlib import Path
import unittest

import public_export


HERE = Path(__file__).resolve().parent
PANEL = HERE / "data" / "panel-data.json"
REGISTRY = HERE / "data" / "world_era_provenance.json"
PRECISIONS = {"provenance", "regional_anchor", "planned_anchor"}


class WorldEraProvenance(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.panel = json.loads(PANEL.read_text())
        cls.registry_doc = json.loads(REGISTRY.read_text())
        cls.world_era = (cls.panel.get("public") or {}).get("world_era")
        cls.registry = cls.registry_doc.get("strata")

    def test_panel_and_registry_have_exactly_the_same_strata(self):
        self.assertIsInstance(self.world_era, dict, "panel-data.json has no built world_era object")
        self.assertIsInstance(self.registry, dict, "world_era_provenance.json has no strata object")
        panel_ids = {item["id"] for item in self.world_era.get("items", [])}
        registry_ids = set(self.registry)
        self.assertEqual(panel_ids, registry_ids,
                         f"missing={sorted(panel_ids - registry_ids)}, orphaned={sorted(registry_ids - panel_ids)}")

    def test_registry_fields_and_public_safety(self):
        self.assertIn("schema_version", self.registry_doc)
        for sid, entry in self.registry.items():
            with self.subTest(stratum=sid):
                self.assertIsInstance(entry.get("lon"), (int, float))
                self.assertNotIsInstance(entry.get("lon"), bool)
                self.assertGreaterEqual(entry["lon"], -180)
                self.assertLessEqual(entry["lon"], 180)
                self.assertIsInstance(entry.get("lat"), (int, float))
                self.assertNotIsInstance(entry.get("lat"), bool)
                self.assertGreaterEqual(entry["lat"], -60)
                self.assertLessEqual(entry["lat"], 85)
                self.assertTrue(isinstance(entry.get("place"), str) and entry["place"].strip())
                self.assertIn(entry.get("precision"), PRECISIONS)
                self.assertTrue(isinstance(entry.get("basis"), str) and entry["basis"].strip())
                for field in ("place", "basis"):
                    value = entry[field]
                    self.assertIsNone(public_export.WAVE_TAG.search(value), f"{sid} {field} contains a wave tag")
                    self.assertIsNone(public_export.PRIVATE_TEXT.search(value), f"{sid} {field} contains private text")
                    self.assertEqual(public_export.sanitize_text(value), value,
                                     f"{sid} {field} would be changed by public export sanitization")

    def test_captured_strata_cannot_use_planned_anchors(self):
        for item in self.world_era.get("items", []):
            if item.get("pages", 0) > 0:
                with self.subTest(stratum=item["id"]):
                    self.assertNotEqual(self.registry[item["id"]]["precision"], "planned_anchor")

    def test_composite_strata_are_split_into_audited_loci(self):
        expected = {"L2a": 60, "L2b": 20, "L3a": 78, "L5a": 51, "L5b": 26,
                    "E4a": 20, "E4b": 20}
        items = {row["id"]: row for row in self.world_era["items"]}
        self.assertEqual({sid: items[sid]["pages"] for sid in expected}, expected)
        self.assertNotIn("L2", items)
        self.assertNotIn("L3", items)
        self.assertNotIn("L5", items)
        self.assertNotIn("E2a", items)
        self.assertNotIn("E2b", items)
        self.assertNotIn("E4", items)
        self.assertNotIn("L3b", items)
        self.assertNotIn("L5c", items)
        for sid in expected:
            self.assertEqual(items[sid]["parent_stratum"], sid[:2])
            self.assertIn(items[sid]["place_precision"], PRECISIONS - {"planned_anchor"})
            self.assertTrue(items[sid]["place_basis"])


if __name__ == "__main__":
    unittest.main()
