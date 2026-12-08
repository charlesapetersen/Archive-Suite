"""Scope, destination refusal and estimate tests using synthetic data only."""

from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from assemble import preflight_output
from convert import estimate, estimate_vision_fallback, measured_projection, pilot_scope
import rolling
from inventory import label_kind, private_destination


class ScopeTest(unittest.TestCase):
    def test_labels_require_reserved_names_or_a_finder_label(self):
        self.assertEqual(label_kind({"folder"}, None), "item")
        self.assertEqual(label_kind({"Box", "Folder"}, None), "ambiguous-label")
        self.assertEqual(label_kind({"Purple"}, None), "folder")
        self.assertEqual(label_kind(set(), "red"), "box")

    def test_state_never_resolves_through_a_source_alias(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            source = root / "OriginalSources"
            source.mkdir()
            alias = root / "Alias"
            alias.symlink_to(source, target_is_directory=True)
            for destination in (source, source / "state", root, alias / "state", root / "oRIGINALsOURCES/state"):
                with self.subTest(destination=destination), self.assertRaises(ValueError):
                    private_destination(destination, source)
            self.assertEqual(private_destination(root / "state", source), root / "state")

    def test_projected_bill_and_clock_distinguish_the_two_metadata_routes(self):
        projection = estimate({"routes": {"routine": 1800, "hard": 500, "broadsheet": 500},
                               "classifiedPages": 2800, "inventoryPages": 2800}, 1200)
        self.assertTrue(projection["complete"])
        self.assertAlmostEqual(projection["ocrCU"], 10.7)
        self.assertAlmostEqual(projection["cpuMetadataTotalHours"], 4.0)
        self.assertGreater(projection["l4MetadataTotalCU"], projection["cpuMetadataTotalCU"])

    def test_vision_fallback_saves_only_the_projected_eligible_routine_reads(self):
        summary = {"routes": {"routine": 80, "hard": 20}, "classifiedPages": 100, "inventoryPages": 10000}
        observed = {"candidatePages": 50, "sampledPages": 40, "eligiblePages": 10}
        result = estimate_vision_fallback(summary, 7000, observed)
        estimate_without_vision = estimate(summary, 7000)
        self.assertEqual(result["projectedLocalPages"], 1250)
        self.assertEqual(result["nominalSavedCU"], 1.11)
        self.assertAlmostEqual(
            result["nominalCPUFallbackTotalCU"], estimate_without_vision["cpuMetadataTotalCU"] - 1.11)
        self.assertAlmostEqual(
            result["nominalL4FallbackTotalCU"], estimate_without_vision["l4MetadataTotalCU"] - 1.11)

    def test_pilot_keeps_whole_pdfs_and_rare_route(self):
        entries = [{"relativePath": f"{i:03}.pdf", "pageCount": 3 if i == 0 else 1,
                    "itemType": "item", "colour": None, "tags": ["Unread", "P10"]} for i in range(120)]
        def calls(_state, row):
            route, kind = ("broadsheet", "newspapers") if row["pageCount"] > 1 else ("routine", "printed")
            return [dict(route=route, kind=kind)] * row["pageCount"]
        with patch("convert.page_calls", side_effect=calls):
            scope = pilot_scope({"entries": entries}, None, 100)
        self.assertEqual(len(scope["entries"]), 100)
        self.assertEqual(sum(row["pageCount"] for row in scope["entries"]), 102)
        self.assertIn(entries[0], scope["entries"])


    def test_destination_is_refused_before_assembly_for_a_new_nonempty_output(self):
        with tempfile.TemporaryDirectory(dir="/tmp") as directory:
            root = Path(directory).resolve()
            output = root / "output"
            output.mkdir()
            (output / "existing").touch()
            manifest = {"pdfRoot": str(root / "source"), "jpegRoot": str(root / "jpeg"), "entries": [{}]}
            with self.assertRaisesRegex(ValueError, "empty dedicated output"):
                preflight_output(manifest, root / "state", output, scratch=True)

    def test_pilot_projection_credits_verified_reads_and_projects_all_full_metadata(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory).resolve()
            with rolling.private_file(state / "usage.jsonl") as ledger:
                for index, (route, charge) in enumerate((("routine", 2), ("routine", 1), ("metadata-l4", 3))):
                    session = f"as-w49-{index:016x}"
                    rolling.append_row(ledger, {"session": session, "route": route, "count": 20})
                    rolling.append_row(ledger, {"session": session, "charge": charge, "elapsedSeconds": 3600})
            transcripts = {str(i): {"route": "routine"} for i in range(2)}
            model_fields = {str(i): {"route": rolling.RUNTIME_ROUTES["metadata-l4"].model} for i in range(4)}
            metrics = measured_projection(state, {"routes": {"routine": 10}}, 5, "metadata-l4",
                                          transcripts, model_fields)
            self.assertEqual(metrics["sampleCounts"], {"routine": 2, "metadata-l4": 4})
            self.assertAlmostEqual(metrics["projectedTotalCU"], 21.75)
