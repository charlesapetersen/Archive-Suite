import json
from pathlib import Path
import shutil
import tempfile
import unittest

from note_link_pack import build, inventory_hashes, validate_labels, write_json
from note_link_split import HOLDOUTS, REGISTRY, checked_sources, digest, identities


def write_pdf(path):
    """One synthetic page. PDF readers use the cross-reference byte offsets."""
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>",
    ]
    document = bytearray(b"%PDF-1.7\n")
    offsets = []
    for number, body in enumerate(objects, 1):
        offsets.append(len(document))
        document.extend(f"{number} 0 obj\n".encode() + body + b"\nendobj\n")
    xref = len(document)
    document.extend(b"xref\n0 4\n0000000000 65535 f \n")
    for offset in offsets:
        document.extend(f"{offset:010} 00000 n \n".encode())
    document.extend(f"trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode())
    path.write_bytes(document)


class StubLibrary:
    def __init__(self, pdf, metadata):
        self.pdf = pdf
        self.metadata = metadata

    def resolve(self, key):
        return self.pdf, self.metadata


@unittest.skipUnless(shutil.which("pdftoppm"), "Poppler renderer unavailable")
class PrivatePackTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name).resolve()
        self.source = self.directory / "new-name.pdf"
        write_pdf(self.source)
        self.metadata = {"attachment_key": "TRAIN001", "title": "Garden notes"}
        self.row = {
            **self.metadata, "sha256": digest(self.source), "split": "train",
            "family_review": "Fixture identity checked",
        }
        self.library = StubLibrary(self.source, self.metadata)
        self.reserved = {"attachment_key": "RESERVE1", "title": "Reserved volume"}
        self.checked = checked_sources([self.row], self.library, identities(self.reserved))
        self.page = {"attachment_key": "TRAIN001", "source_sha256": self.row["sha256"],
                     "pdf_page": 1}
        self.request = {"version": 1, "pages": [self.page]}
        self.marker = {
            "source_box": [10, 10, 20, 20], "task": "footnote",
            "scope": "left column", "status": "link",
            "target": {"page": self.page, "entry_box": [8, 190, 200, 220], "scope": "left column"},
            "independent_review": {"reviewer": "second reviewer", "outcome": "agreed"},
        }
        for name in (*HOLDOUTS, REGISTRY):
            write_json(self.directory / name, {})
        self.inventories = inventory_hashes(self.directory)

    def test_export_only_checked_render_and_matching_label_frame(self):
        workspace = self.directory / "work"
        build(self.directory, self.request, workspace, self.checked,
              training=False, inventories=self.inventories)
        manifest = json.loads((workspace / "manifest.json").read_text())
        self.request["labeled_frames"] = [{
            "page": frame["page"], "sha256": frame["sha256"],
        } for frame in manifest["frames"]]
        self.request["labels"] = [{
            "page": self.page, "complete": True, "layout": "two columns",
            "annotator": "first annotator", "markers": [self.marker], "tasks": ["footnote"],
        }]
        export = self.directory / "export"
        build(self.directory, self.request, export, self.checked,
              training=True, inventories=self.inventories)
        self.assertEqual(len(list(export.glob("*.png"))), 1)
        result = json.loads((export / "manifest.json").read_text())
        self.assertEqual(result["counts"], {"footnote.link": 1})
        self.assertEqual(result["labels_sha256"], digest(export / "labels.json"))
        self.assertEqual(result["frames"][0]["sha256"], digest(export / "page-0001.png"))
        self.assertEqual((export / "manifest.sha256").read_text().split()[0],
                         digest(export / "manifest.json"))

        self.marker["target"]["page"] = {**self.page, "attachment_key": "RESERVE1"}
        with self.assertRaisesRegex(ValueError, "unregistered"):
            build(self.directory, self.request, self.directory / "rejected",
                  self.checked, training=True, inventories=self.inventories)
        self.assertFalse((self.directory / "rejected").exists())

    def test_actual_renamed_duplicate_and_chapter_are_rejected(self):
        reserved_pdf = self.directory / "reserved-name.pdf"
        shutil.copyfile(self.source, reserved_pdf)
        with self.assertRaisesRegex(ValueError, "sha256"):
            checked_sources([self.row], self.library,
                            identities({**self.reserved, "sha256": digest(reserved_pdf)}))
        self.library.metadata = {**self.metadata, "parent_title": self.reserved["title"]}
        with self.assertRaisesRegex(ValueError, "title"):
            checked_sources([self.row], self.library, identities(self.reserved))

    def test_annotator_cannot_claim_independent_review(self):
        self.marker["independent_review"]["reviewer"] = "first annotator"
        with self.assertRaisesRegex(ValueError, "independent review"):
            validate_labels([{
                "page": self.page, "complete": True, "layout": "two columns",
                "annotator": "first annotator", "markers": [self.marker], "tasks": ["footnote"],
            }], {("TRAIN001", 1): (250, 250)}, self.checked)

    def test_numeric_comparators_are_only_exportable_in_their_own_pack(self):
        self.marker["task"] = "numbered_comparator"
        windows = [{
            "page": self.page, "complete": True, "layout": "two columns",
            "annotator": "first annotator", "markers": [self.marker],
            "tasks": ["numbered_comparator"],
        }]
        frames = {("TRAIN001", 1): (250, 250)}
        with self.assertRaisesRegex(ValueError, "task scopes"):
            validate_labels(windows, frames, self.checked)
        self.assertEqual(validate_labels(windows, frames, self.checked, numeric_only=True),
                         {("numbered_comparator", "link"): 1})

    def test_wrapped_citation_and_negative_stay_inside_complete_window(self):
        self.marker["task"] = "author_date"
        self.marker["continuation_boxes"] = [[5, 25, 11, 32]]
        windows = [{
            "page": self.page, "complete": True, "layout": "two columns",
            "annotator": "first annotator", "tasks": ["author_date"],
            "window_box": [4, 5, 90, 40],
            "markers": [self.marker, {
                "task": "author_date", "scope": "left column", "status": "no_link",
                "reason": "Sample size", "source_box": [40, 10, 70, 20],
            }],
        }]
        frames = {("TRAIN001", 1): (250, 250)}
        self.assertEqual(validate_labels(windows, frames, self.checked),
                         {("author_date", "link"): 1, ("author_date", "no_link"): 1})
        self.marker["continuation_boxes"][0][0] = 2
        with self.assertRaisesRegex(ValueError, "source box"):
            validate_labels(windows, frames, self.checked)

    def test_independent_sample_covers_distinct_layouts(self):
        second = {**self.marker, "source_box": [40, 40, 60, 60]}
        second.pop("independent_review")
        windows = [
            {"page": self.page, "complete": True, "layout": "two columns",
             "annotator": "first annotator", "tasks": ["footnote"], "markers": [self.marker]},
            {"page": self.page, "complete": True, "layout": "margin",
             "annotator": "first annotator", "tasks": ["footnote"], "markers": [second],
             "window_box": [35, 35, 65, 65]},
        ]
        frames = {("TRAIN001", 1): (250, 250)}
        with self.assertRaisesRegex(ValueError, "layout coverage"):
            validate_labels(windows, frames, self.checked)
        second["independent_review"] = {"reviewer": "second reviewer", "outcome": "agreed"}
        self.assertEqual(validate_labels(windows, frames, self.checked), {("footnote", "link"): 2})


if __name__ == "__main__":
    unittest.main()
