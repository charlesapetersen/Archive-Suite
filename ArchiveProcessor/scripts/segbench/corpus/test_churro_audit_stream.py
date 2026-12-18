"""Unit tests for churro_audit_stream.py on synthetic shards and images (no network)."""
from __future__ import annotations

import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest import mock

from PIL import Image, ImageDraw

import churro_audit_stream as cas


def _make_jpeg(seed: int) -> bytes:
    im = Image.new("RGB", (240, 320), (242, 236, 224))
    draw = ImageDraw.Draw(im)
    for idx in range(14):
        y = 20 + idx * 20
        x0 = 20 + ((seed * 19 + idx * 11) % 35)
        x1 = 210 - ((seed * 13 + idx * 7) % 35)
        draw.rectangle([x0, y, x1, y + 6], fill=(30 + (seed * 7) % 40, 25, 20))
    buf = io.BytesIO()
    im.save(buf, format="JPEG", quality=92)
    return buf.getvalue()


def _build_synthetic_inventory(
    root: Path,
    churro_records: list[dict],
    churro_shas: list[str],
    shard_oid: str = "a" * 64,
) -> Path:
    meta_root = root / cas.DEFAULT_META_DIRNAME
    meta_dir = meta_root / "churro-metadata"
    sha_dir = root / cas.DEFAULT_SHA_DIRNAME / "churro-image-sha256"
    meta_dir.mkdir(parents=True, exist_ok=True)
    sha_dir.mkdir(parents=True, exist_ok=True)

    tree = [{"path": "data/train-00000-of-00001.parquet", "lfs": {"oid": shard_oid}}]
    (meta_root / "churro-tree.json").write_text(json.dumps(tree), encoding="utf-8")

    with gzip.open(meta_dir / "train-00000-of-00001.jsonl.gz", "wt", encoding="utf-8") as fh:
        for rec in churro_records:
            fh.write(json.dumps(rec, ensure_ascii=False) + "\n")

    receipt = {
        "release": cas.PINNED_RELEASE,
        "shard_sha256": shard_oid,
        "image_sha256": churro_shas,
    }
    (sha_dir / "train-00000-of-00001.json").write_text(json.dumps(receipt), encoding="utf-8")
    return root


def _build_synthetic_local_index(
    root: Path,
    churro_records: list[dict],
    churro_shas: list[str],
    shard_oid: str = "a" * 64,
) -> Path:
    meta_dir = root / "churro-metadata"
    sha_dir = root / "churro-image-sha256"
    meta_dir.mkdir(parents=True, exist_ok=True)
    sha_dir.mkdir(parents=True, exist_ok=True)

    tree = [{"path": "data/train-00000-of-00001.parquet", "lfs": {"oid": shard_oid}}]
    (root / "churro-tree.json").write_text(json.dumps(tree), encoding="utf-8")

    with gzip.open(meta_dir / "train-00000-of-00001.jsonl.gz", "wt", encoding="utf-8") as fh:
        for rec in churro_records:
            fh.write(json.dumps(rec, ensure_ascii=False) + "\n")

    receipt = {
        "release": cas.PINNED_RELEASE,
        "shard_sha256": shard_oid,
        "image_sha256": churro_shas,
    }
    (sha_dir / "train-00000-of-00001.json").write_text(json.dumps(receipt), encoding="utf-8")
    return root


def _make_minimal_stage(root: Path, seed: int = 11, text: str = "Chronicle of the archival guild.") -> tuple[Path, str]:
    stage = root / "stage"
    pages = stage / "pages"
    pages.mkdir(parents=True, exist_ok=True)
    img = _make_jpeg(seed)
    sha = hashlib.sha256(img).hexdigest()
    tsha = hashlib.sha256(text.encode("utf-8")).hexdigest()
    (pages / "src__p1.jpg").write_bytes(img)
    (pages / "src__p1.txt").write_text(text, encoding="utf-8")
    (stage / "source-pairs.jsonl").write_text(
        json.dumps({"source": "src", "page_id": "p1", "image_sha256": sha, "truth_sha256": tsha}) + "\n",
        encoding="utf-8",
    )
    return stage, sha


class ChurroAuditStreamTests(unittest.TestCase):
    def test_anchor_stride_auto_widens_under_cap(self):
        long_text = " ".join(f"word{i:04d}alpha" for i in range(600))
        anchors, stride = cas.build_passage_anchors([long_text], anchor_len=48, stride=4, max_anchors=150)
        self.assertLessEqual(len(anchors), 150)
        self.assertGreater(stride, 4)

    def test_streaming_audit_detects_clean_and_overlapping_cases(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stage = tmp_path / "stage"
            pages = stage / "pages"
            pages.mkdir(parents=True)

            img1 = _make_jpeg(1)
            img2 = _make_jpeg(2)
            sha1 = hashlib.sha256(img1).hexdigest()
            sha2 = hashlib.sha256(img2).hexdigest()
            txt1 = "Chronicle of the coastal caravan trade written at Constantine in eighteen hundred ninety."
            txt2 = "Another independent archival folio describing regional irrigation customs and harvest taxes."
            tsha1 = hashlib.sha256(txt1.encode("utf-8")).hexdigest()
            tsha2 = hashlib.sha256(txt2.encode("utf-8")).hexdigest()

            (pages / "src__p1.jpg").write_bytes(img1)
            (pages / "src__p1.txt").write_text(txt1, encoding="utf-8")
            (pages / "src__p2.jpg").write_bytes(img2)
            (pages / "src__p2.txt").write_text(txt2, encoding="utf-8")

            rows = [
                {"source": "src", "page_id": "p1", "image_sha256": sha1, "truth_sha256": tsha1},
                {"source": "src", "page_id": "p2", "image_sha256": sha2, "truth_sha256": tsha2},
            ]
            (stage / "source-pairs.jsonl").write_text(
                "\n".join(json.dumps(r) for r in rows) + "\n", encoding="utf-8"
            )

            # Build synthetic CHURRO-DS inventory with 1 image match, 1 passage match, 1 metadata ID hit.
            archive_root = _build_synthetic_inventory(
                tmp_path / "archive",
                churro_records=[
                    {
                        "dataset_id": "tarima_bulac",
                        "example_id": "ex_001",
                        "image": "ms410_001.jpg",
                        "main_language": "Arabic",
                        "cleaned_transcription": "Unrelated medieval Arabic deed without matching text.",
                    },
                    {
                        "dataset_id": "other_ds",
                        "example_id": "ex_002",
                        "image": "other.jpg",
                        "main_language": "French",
                        "cleaned_transcription": txt1,
                    },
                ],
                churro_shas=[sha1, "0" * 64],
            )

            manifest = tmp_path / "manifest-ext-v1.jsonl"
            manifest.write_text(
                json.dumps({"stratum": "OLD1", "source": "other", "page_id": "x1", "image_sha256": sha2, "truth_sha256": "f" * 64})
                + "\n",
                encoding="utf-8",
            )

            res = cas.run_local_audit(
                stage,
                stratum="N99",
                identifiers_pattern=r"tarima|bulac",
                language_name="Arabic",
                archive_root=archive_root,
                skip_heldout_perceptual=True,
                manifests=[manifest],
            )
            self.assertEqual(res["shards"], 1)
            self.assertEqual(res["split_rows"], {"train": 2})
            self.assertEqual(res["arabic_language_records"], 1)
            self.assertEqual(len(res["metadata_identifier_hits"]), 1)
            self.assertGreater(res["passage_hit_count"], 0)
            self.assertEqual(len(res["image_byte_sha256_hits"]), 1)
            self.assertEqual(res["image_byte_sha256_hits"][0]["candidate_page_id"], "p1")
            self.assertEqual(res["intradraw_pairs"], 1)
            self.assertEqual(res["intradraw_matches"], [])
            self.assertEqual(len(res["manifest_duplicates"]["image"]), 1)
            self.assertGreater(res["peak_rss_mb"], 0)

    def test_intradraw_exact_duplicate_detected(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stage = tmp_path / "stage"
            pages = stage / "pages"
            pages.mkdir(parents=True)

            img1 = _make_jpeg(7)
            sha1 = hashlib.sha256(img1).hexdigest()
            txt = "Short archival line."
            tsha = hashlib.sha256(txt.encode("utf-8")).hexdigest()
            for pid in ("p1", "p2"):
                (pages / f"src__{pid}.jpg").write_bytes(img1)
                (pages / f"src__{pid}.txt").write_text(txt, encoding="utf-8")

            rows = [
                {"source": "src", "page_id": "p1", "image_sha256": sha1, "truth_sha256": tsha},
                {"source": "src", "page_id": "p2", "image_sha256": sha1, "truth_sha256": tsha},
            ]
            (stage / "source-pairs.jsonl").write_text(
                "\n".join(json.dumps(r) for r in rows) + "\n", encoding="utf-8"
            )
            archive_root = _build_synthetic_inventory(
                tmp_path / "archive",
                churro_records=[{"dataset_id": "none", "example_id": "1", "image": "a.jpg", "main_language": "Latin", "cleaned_transcription": "abc"}],
                churro_shas=["1" * 64],
            )
            res = cas.run_local_audit(
                stage,
                stratum="N98",
                archive_root=archive_root,
                skip_heldout_perceptual=True,
                manifests=[],
            )
            self.assertEqual(len(res["intradraw_matches"]), 1)
            self.assertEqual(res["intradraw_matches"][0][2], "exact_bytes")

    def test_release_mismatch_raises(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stage = tmp_path / "stage"
            pages = stage / "pages"
            pages.mkdir(parents=True)
            img1 = _make_jpeg(3)
            (pages / "src__p1.jpg").write_bytes(img1)
            (pages / "src__p1.txt").write_text("Some text", encoding="utf-8")
            (stage / "source-pairs.jsonl").write_text(
                json.dumps({"source": "src", "page_id": "p1", "image_sha256": hashlib.sha256(img1).hexdigest(), "truth_sha256": "0" * 64}) + "\n",
                encoding="utf-8",
            )
            archive_root = _build_synthetic_inventory(
                tmp_path / "archive",
                churro_records=[{"dataset_id": "x", "example_id": "1", "image": "a.jpg", "main_language": "Latin", "cleaned_transcription": "abc"}],
                churro_shas=["1" * 64],
            )
            rec_path = archive_root / cas.DEFAULT_SHA_DIRNAME / "churro-image-sha256" / "train-00000-of-00001.json"
            rec = json.loads(rec_path.read_text(encoding="utf-8"))
            rec["release"] = "deadbeef"
            rec_path.write_text(json.dumps(rec), encoding="utf-8")
            with self.assertRaises(ValueError):
                cas.run_local_audit(stage, archive_root=archive_root, skip_heldout_perceptual=True, manifests=[])

    def test_local_index_preferred_over_offline_archive_root(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stage, sha1 = _make_minimal_stage(
                tmp_path,
                text="Chronicle of the coastal caravan trade written at Constantine in eighteen hundred ninety.",
            )
            local_idx = _build_synthetic_local_index(
                tmp_path / "local-index",
                churro_records=[
                    {
                        "dataset_id": "local_ds",
                        "example_id": "ex_1",
                        "image": "a.jpg",
                        "main_language": "Arabic",
                        "cleaned_transcription": "Unrelated archival deed.",
                    }
                ],
                churro_shas=[sha1],
            )
            missing_archive = tmp_path / "offline-archive-root"

            inv = cas.resolve_inventory_paths(
                local_index_root=local_idx,
                archive_root=missing_archive,
                meta_dirname=cas.DEFAULT_META_DIRNAME,
                sha_dirname=cas.DEFAULT_SHA_DIRNAME,
                expected_shards=1,
            )
            self.assertEqual(inv["inventory_source"], "local_index")
            self.assertEqual(inv["inventory_root"], local_idx)
            self.assertIsNone(inv["dev_test_dir"])

            res = cas.run_local_audit(
                stage,
                stratum="N97",
                local_index_root=local_idx,
                archive_root=missing_archive,
                expected_shards=1,
                skip_heldout_perceptual=True,
                manifests=[],
            )
            self.assertEqual(res["inventory_source"], "local_index")
            self.assertEqual(res["inventory_root"], str(local_idx))
            self.assertEqual(res["shards"], 1)
            self.assertEqual(len(res["image_byte_sha256_hits"]), 1)

    def test_fallback_to_archive_root_when_local_index_missing_or_incomplete(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stage, _ = _make_minimal_stage(tmp_path)
            archive_root = _build_synthetic_inventory(
                tmp_path / "archive",
                churro_records=[
                    {
                        "dataset_id": "arch_ds",
                        "example_id": "ex_1",
                        "image": "a.jpg",
                        "main_language": "Latin",
                        "cleaned_transcription": "Unrelated text.",
                    }
                ],
                churro_shas=["2" * 64],
            )

            # Case 1: local_index_root does not exist at all.
            missing_local = tmp_path / "no-such-local-index"
            inv_missing = cas.resolve_inventory_paths(
                local_index_root=missing_local,
                archive_root=archive_root,
                meta_dirname=cas.DEFAULT_META_DIRNAME,
                sha_dirname=cas.DEFAULT_SHA_DIRNAME,
                expected_shards=1,
            )
            self.assertEqual(inv_missing["inventory_source"], "archive_root")
            self.assertEqual(inv_missing["inventory_root"], archive_root)

            # Case 2: local_index_root exists with 1 shard, but expected_shards=2 (incomplete).
            incomplete_local = _build_synthetic_local_index(
                tmp_path / "incomplete-local-index",
                churro_records=[{"dataset_id": "x", "example_id": "1", "image": "a.jpg", "main_language": "Latin", "cleaned_transcription": "abc"}],
                churro_shas=["3" * 64],
            )
            res = cas.run_local_audit(
                stage,
                stratum="N96",
                local_index_root=incomplete_local,
                archive_root=archive_root,
                expected_shards=2,
                skip_heldout_perceptual=True,
                manifests=[],
            )
            self.assertEqual(res["inventory_source"], "archive_root")
            self.assertEqual(res["inventory_root"], str(archive_root))
            self.assertEqual(res["shards"], 1)

    def test_heldout_perceptual_graceful_skip_vs_require(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stage, sha1 = _make_minimal_stage(tmp_path)
            local_idx = _build_synthetic_local_index(
                tmp_path / "local-index",
                churro_records=[
                    {
                        "dataset_id": "local_ds",
                        "example_id": "ex_1",
                        "image": "a.jpg",
                        "main_language": "French",
                        "cleaned_transcription": "Unrelated archival folio.",
                    }
                ],
                churro_shas=[sha1],
            )
            missing_archive = tmp_path / "offline-archive"

            # Graceful skip when churro-dev-test/ is absent and require_heldout_perceptual is False.
            res = cas.run_local_audit(
                stage,
                stratum="N95",
                local_index_root=local_idx,
                archive_root=missing_archive,
                expected_shards=1,
                skip_heldout_perceptual=False,
                require_heldout_perceptual=False,
                manifests=[],
            )
            self.assertTrue(res["heldout_perceptual_skipped"])
            self.assertEqual(
                res["heldout_perceptual"],
                {
                    "checked": False,
                    "skipped": True,
                    "reason": "churro-dev-test unavailable (Archive Test offline)",
                },
            )
            # Metadata, text, and exact image-SHA-256 checks still ran.
            self.assertEqual(res["split_rows"], {"train": 1})
            self.assertEqual(res["image_byte_sha256_checked"], 1)
            self.assertEqual(len(res["image_byte_sha256_hits"]), 1)

            # Raises FileNotFoundError when require_heldout_perceptual=True.
            with self.assertRaises(FileNotFoundError):
                cas.run_local_audit(
                    stage,
                    stratum="N95",
                    local_index_root=local_idx,
                    archive_root=missing_archive,
                    expected_shards=1,
                    skip_heldout_perceptual=False,
                    require_heldout_perceptual=True,
                    manifests=[],
                )

    def test_sync_local_index_copies_and_validates(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stage, sha1 = _make_minimal_stage(tmp_path)
            archive_root = _build_synthetic_inventory(
                tmp_path / "archive",
                churro_records=[
                    {
                        "dataset_id": "sync_ds",
                        "example_id": "ex_1",
                        "image": "a.jpg",
                        "main_language": "Arabic",
                        "cleaned_transcription": "Archival deed from Fez.",
                    }
                ],
                churro_shas=[sha1],
            )
            local_idx = tmp_path / "fresh-local-index"

            summary = cas.sync_local_index(
                archive_root=archive_root,
                local_index_root=local_idx,
                meta_dirname=cas.DEFAULT_META_DIRNAME,
                sha_dirname=cas.DEFAULT_SHA_DIRNAME,
            )
            self.assertEqual(summary["status"], "ok")
            self.assertEqual(summary["release"], cas.PINNED_RELEASE)
            self.assertEqual(summary["shards"], 1)
            self.assertEqual(summary["metadata_files"], 1)
            self.assertEqual(summary["sha256_files"], 1)
            self.assertEqual(summary["total_images"], 1)
            self.assertGreater(summary["bytes_copied"], 0)
            self.assertTrue((local_idx / "churro-tree.json").is_file())
            self.assertTrue((local_idx / "churro-metadata" / "train-00000-of-00001.jsonl.gz").is_file())
            self.assertTrue((local_idx / "churro-image-sha256" / "train-00000-of-00001.json").is_file())

            # Audit works against the synced local index even with archive_root offline.
            res = cas.run_local_audit(
                stage,
                stratum="N94",
                local_index_root=local_idx,
                archive_root=tmp_path / "now-offline-archive",
                expected_shards=1,
                skip_heldout_perceptual=False,
                manifests=[],
            )
            self.assertEqual(res["inventory_source"], "local_index")
            self.assertEqual(len(res["image_byte_sha256_hits"]), 1)

            # CLI --sync-index mode returns 0 without requiring --stage/--out.
            cli_dest = tmp_path / "cli-local-index"
            rc = cas.main(["--sync-index", "--archive-root", str(archive_root), "--local-index-root", str(cli_dest)])
            self.assertEqual(rc, 0)
            self.assertTrue((cli_dest / "churro-tree.json").is_file())

    def test_ds_store_only_dev_test_dir_gracefully_skips(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            stage, sha1 = _make_minimal_stage(tmp_path)
            local_idx = _build_synthetic_local_index(
                tmp_path / "local-index",
                churro_records=[{"dataset_id": "ds", "example_id": "1", "image": "a.jpg", "main_language": "Latin", "cleaned_transcription": "abc"}],
                churro_shas=[sha1],
            )
            # Create churro-dev-test/ containing only .DS_Store (no .parquet shards).
            dev_test = local_idx / "churro-dev-test"
            dev_test.mkdir()
            (dev_test / ".DS_Store").write_bytes(b"macOS Finder metadata")

            inv = cas.resolve_inventory_paths(
                local_index_root=local_idx,
                archive_root=tmp_path / "offline-archive",
                expected_shards=1,
            )
            self.assertIsNone(inv["dev_test_dir"])

            res = cas.run_local_audit(
                stage,
                stratum="N93",
                local_index_root=local_idx,
                archive_root=tmp_path / "offline-archive",
                expected_shards=1,
                skip_heldout_perceptual=False,
                require_heldout_perceptual=False,
                manifests=[],
            )
            self.assertTrue(res["heldout_perceptual_skipped"])
            self.assertEqual(res["heldout_perceptual"]["reason"], "churro-dev-test unavailable (Archive Test offline)")

    def test_corrupt_local_tree_json_falls_back_to_archive_root(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            archive_root = _build_synthetic_inventory(
                tmp_path / "archive",
                churro_records=[{"dataset_id": "arch", "example_id": "1", "image": "a.jpg", "main_language": "Latin", "cleaned_transcription": "abc"}],
                churro_shas=["4" * 64],
            )
            corrupt_local = _build_synthetic_local_index(
                tmp_path / "corrupt-local",
                churro_records=[{"dataset_id": "loc", "example_id": "1", "image": "a.jpg", "main_language": "Latin", "cleaned_transcription": "abc"}],
                churro_shas=["5" * 64],
            )
            # Truncate/corrupt churro-tree.json in local_index_root.
            (corrupt_local / "churro-tree.json").write_text("{not valid json", encoding="utf-8")

            inv = cas.resolve_inventory_paths(
                local_index_root=corrupt_local,
                archive_root=archive_root,
                expected_shards=1,
            )
            self.assertEqual(inv["inventory_source"], "archive_root")
            self.assertEqual(inv["inventory_root"], archive_root)

            # Empty list JSON also falls back.
            (corrupt_local / "churro-tree.json").write_text("[]", encoding="utf-8")
            inv_empty = cas.resolve_inventory_paths(
                local_index_root=corrupt_local,
                archive_root=archive_root,
                expected_shards=1,
            )
            self.assertEqual(inv_empty["inventory_source"], "archive_root")

    def test_mutually_exclusive_heldout_cli_flags_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            with self.assertRaises(SystemExit) as ctx:
                cas.main([
                    "--stage", str(tmp_path / "stage"),
                    "--out", str(tmp_path / "out.json"),
                    "--skip-heldout-perceptual",
                    "--require-heldout-perceptual",
                ])
            self.assertEqual(ctx.exception.code, 2)

    def test_sync_local_index_rolls_back_on_mid_swap_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            archive_root = _build_synthetic_inventory(
                tmp_path / "archive",
                churro_records=[{"dataset_id": "new", "example_id": "1", "image": "a.jpg", "main_language": "Latin", "cleaned_transcription": "new"}],
                churro_shas=["a" * 64],
                shard_oid="b" * 64,
            )
            local_idx = _build_synthetic_local_index(
                tmp_path / "local-index",
                churro_records=[{"dataset_id": "old", "example_id": "1", "image": "a.jpg", "main_language": "Latin", "cleaned_transcription": "old"}],
                churro_shas=["1" * 64],
                shard_oid="c" * 64,
            )
            orig_tree = (local_idx / "churro-tree.json").read_text(encoding="utf-8")
            orig_receipt = (local_idx / "churro-image-sha256" / "train-00000-of-00001.json").read_text(encoding="utf-8")

            real_replace = os.replace
            calls = {"n": 0}

            def flaky_replace(src, dst):
                calls["n"] += 1
                # Fail on the 3rd replace (after churro-metadata was backed up & swapped, and churro-image-sha256 backed up).
                if calls["n"] == 4:
                    raise OSError("simulated mid-swap I/O failure")
                return real_replace(src, dst)

            with mock.patch("churro_audit_stream.os.replace", side_effect=flaky_replace):
                with self.assertRaises(OSError):
                    cas.sync_local_index(archive_root=archive_root, local_index_root=local_idx)

            # Verify previous local index was restored intact.
            self.assertEqual((local_idx / "churro-tree.json").read_text(encoding="utf-8"), orig_tree)
            self.assertEqual(
                (local_idx / "churro-image-sha256" / "train-00000-of-00001.json").read_text(encoding="utf-8"),
                orig_receipt,
            )
            self.assertTrue((local_idx / "churro-metadata" / "train-00000-of-00001.jsonl.gz").is_file())


if __name__ == "__main__":
    unittest.main()
