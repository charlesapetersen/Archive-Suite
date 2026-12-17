"""Unit tests for Phase 2 Stage 1 inventory, dedup/tag-merge, odd-name sanitization, and Phase 1 linkage."""

import csv
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import phase2_inventory as P2


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


class Phase2InventoryTest(unittest.TestCase):
    def _write_manifest(self, root: Path, rows: list[tuple[str, bytes, int, list[str]]]) -> Path:
        tsv = root / "corpus-manifest-2026-12-16.tsv"
        with tsv.open("w", encoding="utf-8", newline="") as fh:
            w = csv.writer(fh, delimiter="\t")
            w.writerow(["relativePath", "bytes", "sha256", "colourLabel", "finderTags"])
            for rel, payload, colour, tags in rows:
                dest = root / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_bytes(payload)
                w.writerow([rel, len(payload), sha256_bytes(payload), colour, json.dumps(tags)])
        return tsv

    def test_sanitize_all_odd_names(self):
        # .pdf-named folder + space-named file
        d1, r1 = P2.sanitize_relative_path("Stanford/0 — Re-OCRed/UA part 1.pdf/ .pdf")
        self.assertEqual(d1, "Stanford/0 — Re-OCRed/UA part 1/untitled-1.pdf")
        self.assertIn("strip-folder-pdf", r1)
        self.assertIn("space-filename", r1)

        # Leading space in filename
        d2, r2 = P2.sanitize_relative_path("Complete Journals/Wescon/ Profile of aMaturing Industry.pdf")
        self.assertEqual(d2, "Complete Journals/Wescon/Profile of aMaturing Industry.pdf")
        self.assertIn("onedrive-unsafe-space", r2)

        # Trailing period in folder
        d3, r3 = P2.sanitize_relative_path("Rutgers/Susman papers/R-MC 118, Box 6, Folder 2./Doc.pdf")
        self.assertEqual(d3, "Rutgers/Susman papers/R-MC 118, Box 6, Folder 2/Doc.pdf")
        self.assertIn("onedrive-unsafe-period", r3)

        # Colon + trailing space in folder + image-to-pdf + New Conversions prefix
        d4, r4 = P2.sanitize_relative_path(
            "Stanford/0 Tech/Fairchild : Intel Related/Grove unprocessed / .jpg",
            force_pdf_ext=True,
            prefix_dir=P2.NEW_CONVERSIONS_DIR,
        )
        self.assertEqual(
            d4,
            "New Conversions To Review/Stanford/0 Tech/Fairchild - Intel Related/Grove unprocessed/untitled-1.pdf",
        )
        self.assertIn("onedrive-unsafe-colon", r4)
        self.assertIn("onedrive-unsafe-space", r4)
        self.assertIn("space-filename", r4)
        self.assertIn("image-to-pdf", r4)
        self.assertIn("new-conversions-prefix", r4)

    def test_full_routing_dedup_tag_merge_and_phase1_link(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            pdf1_bytes = b"%PDF-1.4 matched-pdf"
            jpg1_bytes = b"\xff\xd8\xff matched-jpeg"
            loose_jpg_bytes = b"\xff\xd8\xff loose-ap-jpeg"
            unmatched_partly_bytes = b"\xff\xd8\xff partly-converted-unique"
            unmatched_coll_bytes = b"\xff\xd8\xff rawls-unique"
            heic_bytes = b"heic-unique-payload"
            tif_bytes = b"tif-unique-payload"
            jpegs_unique_pdf_bytes = b"%PDF-1.4 zschau-unique"
            audio_bytes = b"ID3-audio-recording"
            misc_bytes = b"rtf-notes"
            alias_bytes = b"book-alias"

            rows = [
                # Hidden file (ignored)
                ("Archival Photos/.DS_Store", b"ds", 0, []),
                # Root dmg (excluded)
                ("0 General Info.dmg", b"dmg", 0, []),
                # AP PDF (Phase 1 linked) + matched JPEG in JPEGS under different folder name
                ("Archival Photos/Cambridge/Young, Michael/00001 — Young.pdf", pdf1_bytes, 6, ["Unread", "P10", "Red"]),
                ("Archival Photos JPEGS/Churchill/Young, Michael/00001 — Young.jpg", jpg1_bytes, 0, []),
                # Exact duplicate of matched JPEG with original1. prefix AND extra Finder tag!
                ("Archival Photos JPEGS/Churchill/Young, Michael/original1.00001 — Young.jpg", jpg1_bytes, 0, ["ExtraTag", "Unread"]),
                # Unique JPEG in partly-converted folder -> New Conversions To Review/Cambridge/Young, Michael/
                ("Archival Photos JPEGS/Churchill/Young, Michael/00002 — Young.jpg", unmatched_partly_bytes, 0, ["Goldmine"]),
                # Duplicate of that unmatched JPEG with original1. prefix (must be skipped, non-original1 wins)
                ("Archival Photos JPEGS/Churchill/Young, Michael/original1.00002 — Young.jpg", unmatched_partly_bytes, 0, ["MergedFromDup"]),
                # Loose JPEG inline in Archival Photos
                ("Archival Photos/Cambridge/Young, Michael/00003 — Loose.jpg", loose_jpg_bytes, 0, ["LooseTag"]),
                # Audio & misc inline in Archival Photos
                ("Archival Photos/USC/interview.mp3", audio_bytes, 0, ["OralHistory"]),
                ("Archival Photos/USC/notes.rtf", misc_bytes, 0, []),
                # Unmatched collection in JPEGS/
                ("Archival Photos JPEGS/Harvard/Rawls/00010 — Rawls.jpg", unmatched_coll_bytes, 0, []),
                # HEIC + duplicate HEIC
                ("Archival Photos JPEGS/UIUC/0001.heic", heic_bytes, 0, []),
                ("Archival Photos JPEGS/UIUC/0002.heic", heic_bytes, 0, []),
                # TIF
                ("Archival Photos JPEGS/Stanford Observer/0001.tif", tif_bytes, 0, []),
                # JPEGS PDF duplicate of AP PDF + unique JPEGS PDF
                ("Archival Photos JPEGS/Hoover/dup.pdf", pdf1_bytes, 0, ["FromJpegsPdfDup"]),
                ("Archival Photos JPEGS/Hoover/Ed Zschau/0001.pdf", jpegs_unique_pdf_bytes, 0, ["Zschau"]),
                # Finder alias in JPEGS
                ("Archival Photos JPEGS/Hoover/shortcut.jpg alias", alias_bytes, 0, []),
                # .pdf-named folder with working note + space-named file
                ("Archival Photos/Stanford/UA, part 2 — fucked up.pdf/ .pdf", b"%PDF-1.4 space", 0, []),
            ]
            tsv = self._write_manifest(root, rows)

            # Write synthetic Phase 1 baseline linking pdf1
            baseline_path = root / "test-corpus-baseline.json"
            baseline = {
                "schema": 1,
                "rootGUID": "71E90835-82AB-4E6B-8F1D-67C251D46814",
                "containers": {},
                "items": [{
                    "relativePath": "Cambridge/Young, Michael/00001 — Young.pdf",
                    "sourceSHA256": sha256_bytes(pdf1_bytes),
                    "documentID": "phase1-doc-uuid-0001",
                    "fileID": "phase1-file-uuid-0001",
                    "pdfSHA256": "abc",
                    "companionSHA256": "def",
                }],
            }
            baseline_path.write_text(json.dumps(baseline), encoding="utf-8")

            manifest, path_renames, folders_report = P2.build_phase2_inventory(
                root,
                tsv,
                phase1_baseline_path=baseline_path,
                count_pages=False,
            )

            s = manifest["summary"]
            self.assertEqual(manifest["phase1RootGUID"], "71E90835-82AB-4E6B-8F1D-67C251D46814")
            self.assertEqual(s["phase1Linked"], 1)
            self.assertEqual(s["phase1SHAMismatches"], 0)
            self.assertEqual(s["matchedJPEGs"], 1)
            self.assertEqual(s["skippedDuplicates"], 4)  # orig1 matched, orig1 unmatched, dup heic, dup pdf
            self.assertEqual(s["finderAliases"], 1)
            self.assertEqual(s["excluded"], 1)
            self.assertEqual(s["pdfNamedFolders"], 1)
            self.assertEqual(s["pdfNamedFoldersFlagged"], 1)
            self.assertTrue(folders_report["folders"][0]["workingNoteFlagged"])

            by_orig = {(e["sourceTree"], e["relativePath"]): e for e in manifest["entries"]}

            # Verify Phase 1 PDF preserved UUID and merged tags from BOTH original1. jpeg dup AND jpegs pdf dup!
            e_p1 = by_orig[("Archival Photos", "Cambridge/Young, Michael/00001 — Young.pdf")]
            self.assertEqual(e_p1["documentUUID"], "phase1-doc-uuid-0001")
            self.assertEqual(e_p1["phase1"]["fileID"], "phase1-file-uuid-0001")
            self.assertIn("ExtraTag", e_p1["tags"])
            self.assertIn("FromJpegsPdfDup", e_p1["tags"])
            self.assertEqual(e_p1["tags"].count("Unread"), 1)

            # Verify partly-converted JPEG routed to New Conversions To Review/Cambridge/Young, Michael/
            e_partly = by_orig[("Archival Photos JPEGS", "Churchill/Young, Michael/00002 — Young.jpg")]
            self.assertEqual(e_partly["sourceGroup"], "jpegs-partly-converted")
            self.assertEqual(
                e_partly["derivedRelativePath"],
                "New Conversions To Review/Cambridge/Young, Michael/00002 — Young.pdf",
            )
            self.assertIn("MergedFromDup", e_partly["tags"])

            # Verify unmatched collection routed to New Conversions To Review/Harvard/Rawls/
            e_rawls = by_orig[("Archival Photos JPEGS", "Harvard/Rawls/00010 — Rawls.jpg")]
            self.assertEqual(e_rawls["sourceGroup"], "jpegs-unmatched-collection")
            self.assertEqual(
                e_rawls["derivedRelativePath"],
                "New Conversions To Review/Harvard/Rawls/00010 — Rawls.pdf",
            )

            # Verify space-named file in .pdf folder recorded in path-renames.json
            key = "Archival Photos/Stanford/UA, part 2 — fucked up.pdf/ .pdf"
            self.assertIn(key, path_renames["byOriginal"])
            self.assertEqual(
                path_renames["byOriginal"][key]["derivedRelativePath"],
                "Stanford/UA, part 2 — fucked up/untitled-1.pdf",
            )

    def test_verify_backup_against_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            tsv = self._write_manifest(root, [
                ("Archival Photos/.DS_Store", b"ds1", 0, []),
                ("Archival Photos/a.pdf", b"hello", 0, []),
            ])
            # Mutate .DS_Store (hidden, ignored) -> still OK
            (root / "Archival Photos/.DS_Store").write_bytes(b"ds2-changed")
            res_ok = P2.verify_backup_against_manifest(root, tsv, workers=2)
            self.assertTrue(res_ok["ok"])
            self.assertEqual(res_ok["checked"], 1)
            self.assertEqual(res_ok["skippedHidden"], 1)

            # Mutate a.pdf -> fails with sha_mismatch
            (root / "Archival Photos/a.pdf").write_bytes(b"HELLO")
            res_bad = P2.verify_backup_against_manifest(root, tsv, workers=2)
            self.assertFalse(res_bad["ok"])
            self.assertEqual(res_bad["mismatches"], 1)
            self.assertEqual(res_bad["mismatchSamples"][0]["kind"], "sha_mismatch")


if __name__ == "__main__":
    unittest.main()
