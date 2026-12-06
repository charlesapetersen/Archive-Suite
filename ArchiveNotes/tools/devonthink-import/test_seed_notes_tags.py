import json
import tempfile
import unittest
from pathlib import Path

from seed_notes_tags import MARKER, SEED_FILE, create_library, read_seed


class SeedNotesTagsTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)

    def export(self, name, active, catalog, trashed):
        path = self.root / name
        path.write_text(json.dumps({
            "activeTags": active, "catalogTags": catalog, "trashedTags": trashed,
        }), encoding="utf-8")
        return path

    def test_merges_live_and_unused_tags_and_excludes_controls_and_trash_only_tags(self):
        one = self.export("one.json",
                          [" 20 Draft Letters ", "Shared", "10 Good Note Excerpts", "0 Note Excerpts", "Écriture"],
                          ["Unused", "Shared", "Trash Only", "12 Best Note Excerpts", "Another Database"],
                          ["Trash Only", "Shared", "From Other Database"])
        two = self.export("two.json",
                          ["shared", "From Other Database", "E\u0301criture", "12 Ordinary"],
                          ["From Other Database"], ["Another Database"])
        tags = read_seed([one, two])
        self.assertEqual(tags, ["12 Ordinary", "20 Draft Letters", "Another Database", "From Other Database",
                                "shared", "Unused", "E\u0301criture"])

    def test_invalid_export_fails_instead_of_shipping_an_incomplete_seed(self):
        path = self.export("invalid.json", ["Valid", 42], [], [])
        with self.assertRaisesRegex(ValueError, "activeTags"):
            read_seed([path])

    def test_fresh_library_has_only_the_empty_items_folder_marker_and_seed(self):
        root = self.root / "Phase 1.archivenotes"
        create_library(root, ["20 Draft Letters"])
        self.assertEqual({path.name for path in root.iterdir()}, {"items", SEED_FILE, MARKER})
        self.assertEqual(list((root / "items").iterdir()), [])
        self.assertEqual(json.loads((root / SEED_FILE).read_text()), ["20 Draft Letters"])
        self.assertEqual(json.loads((root / MARKER).read_text())["kind"], "notes")
        with self.assertRaises(FileExistsError):
            create_library(root, ["Different"])
        self.assertEqual(json.loads((root / SEED_FILE).read_text()), ["20 Draft Letters"])

    def test_refuses_a_destination_inside_another_archive(self):
        (self.root / MARKER).touch()
        with self.assertRaisesRegex(ValueError, "outside"):
            create_library(self.root / "Seeded.archivenotes", [])
        self.assertEqual(list(self.root.iterdir()), [self.root / MARKER])


if __name__ == "__main__":
    unittest.main()
