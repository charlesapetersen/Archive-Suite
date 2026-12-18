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

    def test_merge_never_contradicts_one_per_document_facets(self):
        tags, colour, added = P2.merge_tags(["Read", "Q1"], None, ["unread", "P10", "P5", "Silicon Valley", "P5"], "gray")
        self.assertEqual((tags, colour, added), (["Read", "Q1", "P5", "Silicon Valley"], "gray", ["P5", "Silicon Valley"]))
        # The kept copy's date wins whole: no second year, month, decade or uncertainty flag from the copy.
        _, _, added = P2.merge_tags(["1961", "4 April"], None, ["1962", "5 May", "1960s", "Date Uncertain", "Day 3"], None)
        self.assertEqual(added, [])
        # A kept copy with no date takes the copy's whole date; within the copy the first of each facet wins.
        _, _, added = P2.merge_tags(["Admissions"], None, ["1962", "5 May", "1963", "Unread", "Read", "P9", "Q3"], None)
        self.assertEqual(added, ["1962", "5 May", "Unread", "P9"])
        self.assertIsNone(P2.exclusive_group("13 Monkeys"))
        self.assertIsNone(P2.exclusive_group("3 May Day"))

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
                # Byte copies of inline audio/misc under JPEGS/ are skipped (tags merged); a JPEGS-only pair keeps one
                ("Archival Photos JPEGS/USC/interview.mp3", audio_bytes, 0, ["FromJpegsAudio"]),
                ("Archival Photos JPEGS/USC/notes.rtf", misc_bytes, 0, []),
                ("Archival Photos JPEGS/Oral/a part 1.mp3", b"ID3-jpegs-only", 0, []),
                ("Archival Photos JPEGS/Oral/a part 2.mp3", b"ID3-jpegs-only", 0, []),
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
            # orig1 matched, orig1 unmatched, dup heic, dup pdf, JPEGS audio, JPEGS misc, JPEGS-only audio pair
            self.assertEqual(s["skippedDuplicates"], 7)
            self.assertEqual(
                {k: v for k, v in s["skippedDuplicatesByReason"].items() if "audio" in k or "misc" in k},
                {"duplicate-of-ap-audio": 1, "duplicate-of-ap-misc": 1, "duplicate-of-jpegs-audio": 1},
            )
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

            self.assertIn("FromJpegsAudio", by_orig[("Archival Photos", "USC/interview.mp3")]["tags"])
            self.assertIn(("Archival Photos JPEGS", "Oral/a part 1.mp3"), by_orig)
            self.assertNotIn(("Archival Photos JPEGS", "Oral/a part 2.mp3"), by_orig)
            self.assertNotIn(("Archival Photos JPEGS", "USC/interview.mp3"), by_orig)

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

    def test_reocred_dedup_long_runs_and_cold_storage(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "backup"
            root.mkdir()
            cold_parent = Path(tmp) / "cp"
            cold_root = cold_parent / P2.COLD_TREE
            re_dir = "Stanford University Archives/0 — This material, Re-OCRed"
            canon_pdf = b"%PDF canonical"
            canon_jpg = b"\xff\xd8 canonical"
            rg_pdf = b"%PDF rg165"
            mp3 = b"ID3 jerry brown"
            corpus_jpg_dup = b"\xff\xd8 corpus image"
            rows = [
                ("Archival Photos/Stanford University Archives/Col/00005 — Doc.pdf", canon_pdf, 0, ["1970", "Goldmine"]),
                ("Archival Photos JPEGS/Stanford University Archives/Col/00005 — Doc.jpg", canon_jpg, 0, []),
                # Re-OCRed copy of the same photo: dropped and redirected; its blanket tag is kept, not merged.
                (f"Archival Photos/{re_dir}/UA part 1.pdf/00005 — Doc.pdf", b"%PDF reocred dup", 0, ["Admissions"]),
                # Re-OCRed copy that is a Phase 1 item: kept where it is.
                ("Archival Photos/Stanford University Archives/Col/00006 — Doc.pdf", b"%PDF canon6", 0, ["1971"]),
                ("Archival Photos JPEGS/Stanford University Archives/Col/00006 — Doc.jpg", b"\xff\xd8 six", 0, []),
                (f"Archival Photos/{re_dir}/UA part 1.pdf/00006 — Doc.pdf", b"%PDF reocred p1", 0, ["Unread", "P10"]),
                # Re-OCRed page with no canonical sibling: converts under New Conversions To Review/.
                (f"Archival Photos/{re_dir}/UA, part 6.pdf/IMG 02504.pdf", b"%PDF unique", 0, ["Admissions"]),
                ("Archival Photos/NARA/RG 165 — War Department/00001 — RG 165.pdf", rg_pdf, 0, []),
                ("Archival Photos JPEGS/NARA/RG 165 — War Department/00001 — RG 165.jpg", b"\xff\xd8 rg original", 0, []),
                ("Archival Photos/USC/0 Jerry Brown recordings MP3s/0 Gone Through/656 Side 1.mp3", mp3, 0, []),
                ("Archival Photos/USC/0 Jerry Brown recordings MP3s/M0827_12A.mp3", b"ID3 m0827", 0, []),
                ("Archival Photos/Hoover/loose.jpg", corpus_jpg_dup, 0, ["Hoover"]),
            ]
            tsv = self._write_manifest(root, rows)
            baseline_path = Path(tmp) / "baseline.json"
            baseline_path.write_text(json.dumps({"rootGUID": "G", "items": [{
                "relativePath": f"{re_dir}/UA part 1.pdf/00006 — Doc.pdf", "sourceSHA256": sha256_bytes(b"%PDF reocred p1"),
                "documentID": "p1-doc", "fileID": "p1-file", "pdfSHA256": "x", "companionSHA256": "y",
            }]}), encoding="utf-8")

            runs_path = Path(tmp) / "runs.json"
            runs_path.write_text(json.dumps([{
                "id": "run1", "pageCount": "2",
                "previewPages": [
                    {"n": 1, "rel": "Archival Photos/Stanford University Archives/Col/00005 — Doc.pdf"},
                    {"n": 2, "rel": "Archival Photos/Stanford University Archives/Col/00006 — Doc.pdf"},
                ],
            }]), encoding="utf-8")
            decisions_path = Path(tmp) / "decisions.json"
            decisions_path.write_text(json.dumps({"decisions": {"run1": "split", "orphan": "split"}}), encoding="utf-8")

            cold_rows = [
                ("05 Final Tagging/.DS_Store", b"ds", 0, []),
                ("01 Unprocessed (rename)/Apple Videos/clip.mp4", b"video", 0, []),
                ("02 Unrotated/stray.jpg", b"\xff\xd8 stray", 0, []),
                ("0 Jerry Brown Recordings WAV/0 Gone Through/656 Side 1.wav", b"RIFF master", 0, []),
                ("0 Jerry Brown Recordings WAV/0 Gone Through/Transcript 656a Side 1.docx", b"docx", 0, []),
                ("05 Final Tagging/0 Priority 10/dup.jpg", corpus_jpg_dup, 0, ["ColdTag"]),
                ("05 Final Tagging/0 Priority 10/new.pdf", b"%PDF cold new", 0, ["1980"]),
                ("05 Final Tagging/0 Priority 10/zz copy.pdf", b"%PDF cold new", 0, []),
                ("03.5 JPEGs To backup to external drive/RG 165 — War Department/00001 — RG 165.jpg", b"\xff\xd8 rg", 0, []),
                ("03.5 JPEGs To backup to external drive/RG 165 — War Department/00200 — RG 165.jpg", b"\xff\xd8 rg2", 0, []),
                ("01 Unprocessed (rename)/Stewart Brand recordings/tape 1.m4a", b"m4a", 0, []),
                ("01 Unprocessed (rename)/Scans — Silicon Valley/scan.png", b"png", 0, []),
            ]
            cold_tsv = Path(tmp) / "cold.tsv"
            with cold_tsv.open("w", encoding="utf-8", newline="") as fh:
                w = csv.writer(fh, delimiter="\t")
                w.writerow(["relativePath", "bytes", "sha256", "colourLabel", "finderTags"])
                for rel, payload, colour, tags in cold_rows:
                    dest = cold_root / rel
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    dest.write_bytes(payload)
                    w.writerow([rel, len(payload), sha256_bytes(payload), colour, json.dumps(tags)])

            manifest, renames, _ = P2.build_phase2_inventory(
                root, tsv, phase1_baseline_path=baseline_path, count_pages=False,
                cold_root=cold_root, cold_tsv=cold_tsv,
                long_runs_path=runs_path, long_runs_decisions_path=decisions_path,
            )
            s = manifest["summary"]
            by = {(e["sourceTree"], e["relativePath"]): e for e in manifest["entries"]}
            skips = {d["manifestPath"]: d for d in manifest["skippedDuplicates"]}

            # Re-OCRed
            self.assertEqual(s["reocredDuplicatesDropped"], 1)
            self.assertEqual(s["reocredDuplicatesKeptForPhase1"], 1)
            self.assertEqual(s["reocredUniqueToNewConversions"], 1)
            dropped = f"Archival Photos/{re_dir}/UA part 1.pdf/00005 — Doc.pdf"
            self.assertNotIn(("Archival Photos", dropped.split("/", 1)[1]), by)
            self.assertEqual(skips[dropped]["reason"], "reocred-duplicate-of-canonical-pdf")
            self.assertEqual(skips[dropped]["unmergedTags"], ["Admissions"])
            canon = by[("Archival Photos", "Stanford University Archives/Col/00005 — Doc.pdf")]
            self.assertNotIn("Admissions", canon["tags"])
            redirect = renames["byOriginal"][dropped]
            self.assertEqual(redirect["derivedRelativePath"], canon["derivedRelativePath"])
            self.assertEqual(redirect["documentUUID"], canon["documentUUID"])
            kept = by[("Archival Photos", f"{re_dir}/UA part 1.pdf/00006 — Doc.pdf")]
            self.assertEqual(kept["documentUUID"], "p1-doc")
            self.assertEqual(kept["derivedRelativePath"], f"{re_dir}/UA part 1/00006 — Doc.pdf")
            unique = by[("Archival Photos", f"{re_dir}/UA, part 6.pdf/IMG 02504.pdf")]
            self.assertEqual(unique["sourceGroup"], "ap-reocred-unique")
            self.assertEqual(unique["derivedRelativePath"], f"New Conversions To Review/{re_dir}/UA, part 6/IMG 02504.pdf")
            self.assertIn("newMaterial", unique)
            self.assertNotIn("newMaterial", canon)

            # Long runs
            self.assertEqual(canon["logicalRun"]["decision"], "split")
            self.assertEqual(canon["logicalRun"]["index"], 1)
            self.assertEqual(s["longRuns"]["pagesMissingFromManifest"], 0)
            self.assertEqual(s["longRuns"]["orphanDecisions"], 1)

            # Cold Storage
            cs = s["coldStorage"]
            self.assertEqual(cs["hiddenIgnored"], 1)
            self.assertEqual(cs["skipsAndExclusions"]["cold-deferred-video-phase3"], 1)
            self.assertEqual(cs["skipsAndExclusions"]["cold-outside-scoped-folders"], 1)
            mp3_e = by[("Archival Photos", "USC/0 Jerry Brown recordings MP3s/0 Gone Through/656 Side 1.mp3")]
            self.assertEqual(mp3_e["transcription"]["source"], "wav-master")
            self.assertEqual(mp3_e["transcription"]["routes"], [P2.WHISPER_ROUTE, P2.GEMINI_AUDIO_ROUTE])
            m0827 = by[("Archival Photos", "USC/0 Jerry Brown recordings MP3s/M0827_12A.mp3")]
            self.assertEqual(m0827["transcription"]["routes"], [P2.WHISPER_ROUTE, P2.GEMINI_AUDIO_ROUTE])
            wav = by[(P2.COLD_TREE, "0 Jerry Brown Recordings WAV/0 Gone Through/656 Side 1.wav")]
            self.assertEqual(wav["action"], "transcribe-audio-master")
            self.assertIsNone(wav["derivedRelativePath"])
            self.assertEqual(wav["transcriptTarget"]["documentUUID"], mp3_e["documentUUID"])
            self.assertNotEqual(wav["documentUUID"], mp3_e["documentUUID"])
            dup = skips[f"{P2.COLD_TREE}/05 Final Tagging/0 Priority 10/dup.jpg"]
            self.assertEqual(dup["reason"], "cold-duplicate-of-corpus")
            self.assertIn("ColdTag", by[("Archival Photos", "Hoover/loose.jpg")]["tags"])
            self.assertEqual(skips[f"{P2.COLD_TREE}/05 Final Tagging/0 Priority 10/zz copy.pdf"]["reason"],
                             "cold-duplicate-of-cold")
            self.assertEqual(
                skips[f"{P2.COLD_TREE}/03.5 JPEGs To backup to external drive/RG 165 — War Department/00001 — RG 165.jpg"]["reason"],
                "cold-paired-with-corpus-pdf")
            rg2 = by[(P2.COLD_TREE, "03.5 JPEGs To backup to external drive/RG 165 — War Department/00200 — RG 165.jpg")]
            self.assertEqual(rg2["action"], "convert-image")
            self.assertEqual(
                rg2["derivedRelativePath"],
                "New Conversions To Review/Cold Storage/03.5 JPEGs To backup to external drive/RG 165 — War Department/00200 — RG 165.pdf",
            )
            new_pdf = by[(P2.COLD_TREE, "05 Final Tagging/0 Priority 10/new.pdf")]
            self.assertEqual(new_pdf["sourceGroup"], "cold-05-final-tagging-pdf")
            self.assertEqual(new_pdf["newMaterial"]["subjectTagging"], "model-unchecked")
            brand = by[(P2.COLD_TREE, "01 Unprocessed (rename)/Stewart Brand recordings/tape 1.m4a")]
            self.assertEqual(brand["action"], "copy-and-transcribe-audio")
            self.assertEqual(brand["transcription"]["routes"], [P2.WHISPER_ROUTE])
            docx = by[(P2.COLD_TREE, "0 Jerry Brown Recordings WAV/0 Gone Through/Transcript 656a Side 1.docx")]
            self.assertEqual(docx["action"], "copy-misc")
            png = by[(P2.COLD_TREE, "01 Unprocessed (rename)/Scans — Silicon Valley/scan.png")]
            self.assertEqual(png["sourceGroup"], "cold-01-unprocessed-image")
            self.assertEqual(manifest["sourceRootByTree"][P2.COLD_TREE], str(cold_parent))
            # Every Cold Storage row is accounted for exactly once.
            accounted = (cs["hiddenIgnored"] + cs["entries"]
                         + sum(1 for d in manifest["skippedDuplicates"] if d["manifestPath"].startswith(P2.COLD_TREE))
                         + sum(1 for d in manifest["excluded"] if d["manifestPath"].startswith(P2.COLD_TREE)))
            self.assertEqual(accounted, len(cold_rows))

    def test_cold_storage_manifest_is_read_only_and_complete(self):
        import cold_storage_manifest as CSM
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "src"
            (src / "a").mkdir(parents=True)
            (src / "a" / "x.jpg").write_bytes(b"x")
            (src / "l.jpg").symlink_to(src / "a" / "x.jpg")
            before = {p: p.lstat().st_mtime_ns for p in src.rglob("*")}
            out = Path(tmp) / "state" / "m.tsv"
            receipt = CSM.build_cold_manifest(src, out, workers=2)
            self.assertEqual(receipt["files"], 1)
            self.assertEqual(receipt["symlinksNotFollowed"], ["l.jpg"])
            rows = P2.parse_manifest_tsv(out)
            self.assertEqual([r["manifestPath"] for r in rows], ["a/x.jpg"])
            self.assertEqual(rows[0]["sha256"], sha256_bytes(b"x"))
            self.assertTrue(out.with_suffix(".receipt.json").is_file())
            self.assertEqual(before, {p: p.lstat().st_mtime_ns for p in src.rglob("*")})
            with self.assertRaises(FileNotFoundError):
                CSM.build_cold_manifest(Path(tmp) / "missing", out)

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
