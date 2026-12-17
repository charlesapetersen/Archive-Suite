"""Unit tests for churro_audit_stream.py on synthetic shards and images (no network)."""
from __future__ import annotations

import gzip
import hashlib
import io
import json
from pathlib import Path
import tempfile
import unittest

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


if __name__ == "__main__":
    unittest.main()
