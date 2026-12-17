#!/usr/bin/env python3
"""Offline unit tests for `note_link_vlm_v2_dataset.py` (W52.proc-note-link-vlm-localize).

Zero GPU, zero Zotero PDFs, zero network calls: exercises split & holdout leakage
refusal, cross-split dHash near-duplicate refusal, pixel-ruler generation, dual-teacher
positive/negative consensus + adaptive Otsu ink tightening + strict 18x14 pt caps,
shifted strip translation-equivariance rendering, audit contact sheets, CLI flags &
subscription-only env stripping, and frozen pack round-trip staging for all 3 modes
(`zero_shot_probe`, `dry_run_overfit`, `train_full`).
"""
from __future__ import annotations

import hashlib
import json
import os
import py_compile
import random
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from PIL import Image, ImageDraw

HERE = Path(__file__).resolve().parent
COLAB_DIR = HERE / "colab"
for _p in (str(HERE), str(COLAB_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import note_link_split as nls
import note_link_vlm_common as common
import note_link_vlm_v2_dataset as ds
import note_link_vlm_v2_train as v2_train
import run_pack_remote as pack_remote


DEFAULT_TO_PDF = [612.0, 0.0, 0.0, -792.0, 0.0, 792.0]
DEFAULT_SCAN_SIZE = [2550, 3300]  # exact 300 DPI for 612 x 792 pt letter page


def _distinct_synthetic_strip(
    size: tuple[int, int],
    *,
    seed: int,
    ink_boxes: list[tuple[int, int, int, int]] | None = None,
) -> Image.Image:
    """Create a deterministic grayscale strip with unique visual structure (distinct dHash)."""
    w, h = size
    img = Image.new("L", (w, h), 248)
    draw = ImageDraw.Draw(img)
    rng = random.Random(seed)
    # Paint varied geometric bands & text-like strokes so every seed has a distinct dHash.
    for _ in range(18):
        x0 = rng.randint(0, max(1, w - 40))
        y0 = rng.randint(0, max(1, h - 20))
        bw = rng.randint(24, min(140, w - x0))
        bh = rng.randint(6, min(36, h - y0))
        shade = rng.randint(90, 225)
        draw.rectangle([x0, y0, x0 + bw, y0 + bh], fill=shade)
    # Clear around requested superscript ink boxes and paint crisp dark ink glyphs.
    for x0, y0, x1, y1 in (ink_boxes or []):
        pad = 10
        draw.rectangle([max(0, x0 - pad), max(0, y0 - pad), min(w, x1 + pad), min(h, y1 + pad)], fill=250)
        # Draw a crisp vertical + horizontal glyph stroke inside [x0, y0, x1, y1].
        draw.rectangle([x0, y0, x0 + max(3, (x1 - x0) // 3), y1 - 1], fill=20)
        draw.rectangle([x0, y0, x1 - 1, y0 + max(3, (y1 - y0) // 4)], fill=20)
        draw.rectangle([max(x0, x1 - max(3, (x1 - x0) // 3)), y0, x1 - 1, y1 - 1], fill=20)
    return img


def _make_strip_row(
    base_dir: Path,
    *,
    strip_id: str,
    work_key: str,
    page_index: int,
    crop_bounds: list[int],
    seed: int,
    crop_px_markers: list[dict] | None = None,
    include_targets: bool = True,
    split: str = "train",
) -> dict:
    w = crop_bounds[2] - crop_bounds[0]
    h = crop_bounds[3] - crop_bounds[1]
    ink_boxes = [
        (int(m["bbox_2d"][0]), int(m["bbox_2d"][1]), int(m["bbox_2d"][2]), int(m["bbox_2d"][3]))
        for m in (crop_px_markers or [])
    ]
    img = _distinct_synthetic_strip((w, h), seed=seed, ink_boxes=ink_boxes)
    img_dir = base_dir / "images"
    img_dir.mkdir(parents=True, exist_ok=True)
    img_path = img_dir / f"{strip_id}.png"
    img.save(img_path, format="PNG")

    gt_pdf = [
        {
            "label": m["label"],
            "bbox_2d": [
                round(v, 4)
                for v in ds.crop_px_to_pdf(
                    m["bbox_2d"], crop_bounds, DEFAULT_SCAN_SIZE, [0.0, 0.0, 1.0, 1.0], DEFAULT_TO_PDF
                )
            ],
        }
        for m in (crop_px_markers or [])
    ]
    row = {
        "strip_id": strip_id,
        "work_key": work_key,
        "key": work_key,
        "page_index": page_index,
        "image_rel": f"images/{strip_id}.png",
        "crop_bounds": list(crop_bounds),
        "scan_size": list(DEFAULT_SCAN_SIZE),
        "frame": [0.0, 0.0, 1.0, 1.0],
        "to_pdf": list(DEFAULT_TO_PDF),
        "gt_pdf_markers": gt_pdf,
        "image_sha256": ds.file_sha256(img_path),
        "dhash": common.dhash_image(img),
        "note_style": "numeric_footnotes",
        "layout": "1col",
        "split": split,
    }
    if include_targets:
        row["crop_px_markers"] = [dict(m) for m in (crop_px_markers or [])]
    return row


def _make_valid_gate_receipts(
    pack_parity_path: Path,
    *,
    model_id: str = v2_train.DEFAULT_MODEL_ID,
    revision: str = v2_train.DEFAULT_REVISION,
    coord_mode: str = "qwen25_abs",
) -> dict:
    parity_rows = v2_train.load_jsonl(pack_parity_path)
    parity_sha = v2_train.file_sha256(pack_parity_path)
    train_receipts = []
    for i in range(12):
        lbl = str(i + 1)
        train_receipts.append(
            {
                "strip_id": f"dr-pos-{i}",
                "status": "accepted",
                "capped": False,
                "pdf_markers": [{"label": lbl, "bbox_2d": [100.5, 200.4, 107.5, 207.4]}],
                "gt_pdf_markers": [{"label": lbl, "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
                "elapsed_s": 0.2,
            }
        )
    for j in range(4):
        train_receipts.append(
            {
                "strip_id": f"dr-neg-{j}",
                "status": "none",
                "capped": False,
                "pdf_markers": [],
                "gt_pdf_markers": [],
                "elapsed_s": 0.2,
            }
        )
    shifted_receipts = [
        {
            "strip_id": f"dr-sh-{i}",
            "status": "accepted",
            "capped": False,
            "pdf_markers": [{"label": str(i + 1), "bbox_2d": [101.2, 201.0, 108.2, 208.0]}],
            "gt_pdf_markers": [{"label": str(i + 1), "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
            "elapsed_s": 0.2,
        }
        for i in range(4)
    ]
    unseen_receipts = [
        {
            "strip_id": f"dr-un-{i}",
            "status": "accepted",
            "capped": False,
            "pdf_markers": [{"label": str(i + 1), "bbox_2d": [101.5, 201.0, 108.5, 208.0]}],
            "gt_pdf_markers": [{"label": str(i + 1), "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
            "elapsed_s": 0.2,
        }
        for i in range(4)
    ]
    train_m = v2_train.aggregate_receipt_metrics(train_receipts)
    shifted_m = v2_train.aggregate_receipt_metrics(shifted_receipts)
    shifted_m.update({"shift_verified": True, "verified_shifted_rows": 4, "unshifted_rows": 0, "min_shift_px": 24})
    unseen_m = v2_train.aggregate_receipt_metrics(unseen_receipts)
    gate = v2_train.evaluate_dry_run_gate(0.03, train_m, shifted_metrics=shifted_m, unseen_metrics=unseen_m)
    assert gate["passed"] is True, gate

    cfg = {
        "model_id": model_id,
        "revision": revision,
        "coord_mode": coord_mode,
        "min_pixels": common.V2_MIN_PIXELS,
        "max_pixels": common.V2_MAX_PIXELS,
        "enable_thinking": False,
        "input_id": "a" * 64,
        "adapter_sha256": {
            "adapter_config.json": "b" * 64,
            "adapter_model.safetensors": "c" * 64,
        },
    }
    return {
        "dry_run": {
            **cfg,
            "passed": True,
            "final_loss": 0.03,
            "train_metrics": train_m,
            "shifted_metrics": shifted_m,
            "unseen_metrics": unseen_m,
            "gate": gate,
        },
        "mlx_parity": {
            **cfg,
            "parity_passed": True,
            "compared_strips": len(parity_rows),
            "matched_gt_tp_boxes": 20,
            "unmatched_mlx_boxes": 0,
            "unmatched_torch_boxes": 0,
            "grid_match_rate": 1.0,
            "max_box_delta_pt": 0.35,
            "parity_tol_pt": 2.0,
            "parity_jsonl_sha256": parity_sha,
        },
    }


class _FakeLibrary:
    def __init__(self, records: dict[str, dict]):
        self._records = records
        self.attachments = {k: [(1, f"storage:{k}.pdf", 1, "book")] for k in records}

    def resolve(self, key: str):
        rec = self._records[key]
        return Path(f"{key}.pdf"), {
            "attachment_key": key,
            "attachment_aliases": list(rec.get("attachment_aliases", [])),
            "title": rec["title"],
            "parent_title": rec.get("parent_title", ""),
            "doi": rec.get("doi", ""),
            "isbn": rec.get("isbn", ""),
            "kind": rec.get("kind", "book"),
        }


class SplitHygieneAndPrivacyTests(unittest.TestCase):
    def _build_fixture(self, maint: Path):
        records: dict[str, dict] = {}

        def _reg(key: str, title: str, sha_char: str, **extra):
            row = {
                "attachment_key": key,
                "title": title,
                "sha256": sha_char * 64,
                "doi": extra.get("doi", ""),
                "isbn": extra.get("isbn", ""),
                "parent_title": extra.get("parent_title", ""),
                "attachment_aliases": extra.get("attachment_aliases", []),
                "kind": "book",
                **extra,
            }
            records[key] = row
            return row

        h_printed = [
            _reg("HP000001", "Printed Holdout Val", "1", role="validation"),
            _reg("HP000002", "Printed Holdout Pilot", "2", role="pilot_test"),
            _reg("HP000003", "Printed Holdout Final", "3", role="final_joint_test"),
        ]
        h_cite = [
            _reg("HC000001", "Citation Holdout Val", "4", role="validation"),
            _reg("HC000002", "Citation Holdout Pilot", "5", role="pilot_test"),
            _reg("HC000003", "Citation Holdout Final", "6", role="final_joint_test"),
        ]
        h_fresh = [
            _reg("HF000001", "Sealed Fresh Test One", "7", role="w52_fresh_test"),
            _reg("HF000002", "Sealed Fresh Test Two", "8", role="w52_fresh_test"),
        ]
        (maint / nls.HOLDOUTS[0]).write_text(json.dumps({"titles": h_printed}))
        (maint / nls.HOLDOUTS[1]).write_text(json.dumps({"titles": h_cite}))
        fresh_path = maint / ds.DEFAULT_FRESH_TEST_FILENAME
        fresh_path.write_text(json.dumps({"titles": h_fresh}))

        train_works = [
            _reg(
                "TR000001",
                "Train History One",
                "a",
                split="train",
                family_review="Verified independent work.",
                note_style="numeric_footnotes",
                layout="1col",
            ),
            _reg(
                "TR000002",
                "Train History Two",
                "b",
                split="train",
                family_review="Verified independent work.",
                note_style="backmatter_endnotes",
                layout="2up",
            ),
        ]
        val_works = [
            _reg(
                "VA000001",
                "Validation Monograph One",
                "c",
                split="val",
                family_review="Verified independent work.",
                note_style="symbol_footnotes",
                layout="1col",
            ),
        ]
        splits_doc = {
            "version": 1,
            "fresh_test_file": ds.DEFAULT_FRESH_TEST_FILENAME,
            "fresh_test_sha256": ds.file_sha256(fresh_path),
            "train_works": train_works,
            "val_works": val_works,
        }
        (maint / ds.DEFAULT_SPLITS_FILENAME).write_text(json.dumps(splits_doc))
        return splits_doc, _FakeLibrary(records)

    def test_clean_splits_pass_and_overlaps_are_hard_refused(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            maint = Path(tmp)
            splits_doc, lib = self._build_fixture(maint)

            res = ds.load_and_verify_v2_splits(maint, library=lib)
            self.assertEqual(res["train_keys"], ["TR000001", "TR000002"])
            self.assertEqual(res["val_keys"], ["VA000001"])
            self.assertEqual(res["sealed_fresh_test_keys"], ["HF000001", "HF000002"])

            # 1. Train/val overlap (by key, sha256, or title) refused
            for mut_name, mut_val in (
                ("attachment_key", "TR000001"),
                ("sha256", "a" * 64),
                ("title", "Train History One: Revised Edition"),
            ):
                with self.subTest(overlap=f"train_val_{mut_name}"):
                    bad = json.loads(json.dumps(splits_doc))
                    bad["val_works"][0][mut_name] = mut_val
                    (maint / ds.DEFAULT_SPLITS_FILENAME).write_text(json.dumps(bad))
                    with self.assertRaisesRegex(ValueError, "train_works and val_works"):
                        ds.load_and_verify_v2_splits(maint, library=lib)

            # 2. Reserved holdout overlap refused (train & val)
            for target_split in ("train_works", "val_works"):
                for mut_name, mut_val in (
                    ("attachment_key", "HP000002"),
                    ("sha256", "5" * 64),
                    ("title", "Printed Holdout Final"),
                ):
                    with self.subTest(overlap=f"{target_split}_holdout_{mut_name}"):
                        bad = json.loads(json.dumps(splits_doc))
                        bad[target_split][0][mut_name] = mut_val
                        (maint / ds.DEFAULT_SPLITS_FILENAME).write_text(json.dumps(bad))
                        with self.assertRaisesRegex(ValueError, "reserved holdout"):
                            ds.load_and_verify_v2_splits(maint, library=lib)

            # 3. Sealed fresh test overlap refused (train & val)
            for target_split in ("train_works", "val_works"):
                for mut_name, mut_val in (
                    ("attachment_key", "HF000001"),
                    ("sha256", "8" * 64),
                    ("title", "Sealed Fresh Test One"),
                ):
                    with self.subTest(overlap=f"{target_split}_fresh_{mut_name}"):
                        bad = json.loads(json.dumps(splits_doc))
                        bad[target_split][0][mut_name] = mut_val
                        (maint / ds.DEFAULT_SPLITS_FILENAME).write_text(json.dumps(bad))
                        with self.assertRaisesRegex(ValueError, "reserved holdout / sealed fresh test"):
                            ds.load_and_verify_v2_splits(maint, library=lib)

            # 4. Tampered fresh test digest refused
            (maint / ds.DEFAULT_SPLITS_FILENAME).write_text(json.dumps(splits_doc))
            (maint / ds.DEFAULT_FRESH_TEST_FILENAME).write_text(json.dumps({"titles": []}))
            with self.assertRaisesRegex(ValueError, "sha256 mismatch"):
                ds.load_and_verify_v2_splits(maint, library=lib)

    def test_cross_split_dhash_near_duplicate_and_privacy_sanitization(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            img_a = _distinct_synthetic_strip((400, 180), seed=101)
            # Modify a single tiny pixel on a copy -> different sha256, nearly identical dHash (hamming <= 6)!
            img_near = img_a.copy()
            img_near.putpixel((5, 5), 0)
            img_far = _distinct_synthetic_strip((400, 180), seed=999)

            (root / "images").mkdir()
            img_a.save(root / "images" / "tr1.png")
            img_near.save(root / "images" / "va_near.png")
            img_far.save(root / "images" / "va_far.png")

            self.assertNotEqual(ds.file_sha256(root / "images" / "tr1.png"), ds.file_sha256(root / "images" / "va_near.png"))
            self.assertLessEqual(common.hamming_hex(common.dhash_image(img_a), common.dhash_image(img_near)), 6)
            self.assertGreater(common.hamming_hex(common.dhash_image(img_a), common.dhash_image(img_far)), 6)

            # Near-duplicate across splits MUST be rejected!
            with self.assertRaisesRegex(ValueError, "dHash near-duplicate"):
                ds.check_cross_split_overlaps(
                    {
                        "train": [{"strip_id": "tr1", "work_key": "WK_TR1", "image_rel": "images/tr1.png"}],
                        "val": [{"strip_id": "va1", "work_key": "WK_VA1", "image_rel": "images/va_near.png"}],
                    },
                    {"train": root, "val": root},
                    dhash_threshold=6,
                )

            # Distinct image across disjoint works passes cleanly
            ov = ds.check_cross_split_overlaps(
                {
                    "train": [{"strip_id": "tr1", "work_key": "WK_TR1", "image_rel": "images/tr1.png"}],
                    "val": [{"strip_id": "va1", "work_key": "WK_VA1", "image_rel": "images/va_far.png"}],
                },
                {"train": root, "val": root},
                dhash_threshold=6,
            )
            self.assertEqual(
            ov["overlaps"],
            {"work_keys": 0, "image_sha256": 0, "decoded_rgb_sha256": 0, "dhash_near_dups": 0},
        )

            # Privacy sanitizer removes private metadata
            san = ds.sanitize_row_privacy(
                {
                    "strip_id": "s1",
                    "work_key": "WK_TR1",
                    "title": "Secret Book Title",
                    "parent_title": "Secret Series",
                    "doi": "10.1234/secret",
                    "isbn": "9780000000000",
                    "family_review": "private note",
                }
            )
            self.assertEqual(san, {"strip_id": "s1", "work_key": "WK_TR1"})

    def test_resolve_work_pdf_enforces_sha256(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            storage = Path(tmp) / "storage"
            (storage / "WORK1234").mkdir(parents=True)
            pdf = storage / "WORK1234" / "book.pdf"
            pdf.write_bytes(b"%PDF-1.4 synthetic bytes")
            good_sha = hashlib.sha256(pdf.read_bytes()).hexdigest()

            self.assertEqual(
                ds.resolve_work_pdf({"attachment_key": "WORK1234", "sha256": good_sha}, zotero_storage=storage),
                pdf,
            )
            with self.assertRaisesRegex(ValueError, "sha256 mismatch"):
                ds.resolve_work_pdf({"attachment_key": "WORK1234", "sha256": "0" * 64}, zotero_storage=storage)


class GeometryAndShiftedStripTests(unittest.TestCase):
    def test_crop_px_to_pdf_and_inverse_roundtrip_including_rotated_and_offset(self) -> None:
        transforms = [
            ("upright", [612.0, 0.0, 0.0, -792.0, 0.0, 792.0]),
            ("offset_cropbox", [500.0, 0.0, 0.0, -700.0, 36.0, 748.0]),
            ("rotated_90", [0.0, 612.0, 792.0, 0.0, 12.0, 18.0]),
            ("rotated_270", [0.0, -612.0, -792.0, 0.0, 810.0, 630.0]),
        ]
        crop_bounds = [120, 440, 1080, 760]
        box_px = [142.5, 68.25, 166.75, 96.5]
        for name, to_pdf in transforms:
            with self.subTest(transform=name):
                pdf_box = ds.crop_px_to_pdf(box_px, crop_bounds, DEFAULT_SCAN_SIZE, [0.0, 0.0, 1.0, 1.0], to_pdf)
                recovered = ds.pdf_to_crop_px(pdf_box, crop_bounds, DEFAULT_SCAN_SIZE, [0.0, 0.0, 1.0, 1.0], to_pdf)
                for a, b in zip(box_px, recovered):
                    self.assertAlmostEqual(a, b, places=5)

    def test_render_strips_and_render_shifted_strips_with_mocked_driver(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            # Full synthetic 300-DPI scan canvas (2550 x 3300) with crisp superscript ink at scan (420, 620)-(440, 646)
            scan_w, scan_h = DEFAULT_SCAN_SIZE
            full_page = _distinct_synthetic_strip(
                (scan_w, scan_h),
                seed=77,
                ink_boxes=[(420, 620, 440, 646)],
            )

            def fake_runner(_bin, mode, _pdf, folder, jobs=None):
                folder.mkdir(parents=True, exist_ok=True)
                if mode == "capture-pages":
                    return {
                        "pages": [
                            {
                                "index": p_idx,
                                "transform": list(DEFAULT_TO_PDF),
                                "lines": [
                                    {
                                        "text": f"Body line number {i} with archival prose",
                                        "box": {"x": 0.12, "y": 0.14 + i * 0.028, "w": 0.65, "h": 0.018},
                                    }
                                    for i in range(18)
                                ],
                                "markers": [{"label": "14", "box": {"x": 420 / scan_w, "y": 620 / scan_h, "w": 20 / scan_w, "h": 26 / scan_h}}],
                                "raised_labels": [],
                                "rules": [],
                            }
                            for p_idx in (jobs or [])
                        ],
                        "unread": [],
                    }
                if mode == "crop":
                    out = []
                    for job in (jobs or []):
                        b = job["box"]
                        x0 = max(0, int(round(b["x"] * scan_w)))
                        y0 = max(0, int(round(b["y"] * scan_h)))
                        x1 = min(scan_w, int(round((b["x"] + b["w"]) * scan_w)))
                        y1 = min(scan_h, int(round((b["y"] + b["h"]) * scan_h)))
                        crop_img = full_page.crop((x0, y0, x1, y1))
                        if job.get("image"):
                            crop_img.save(folder / f"strip-{job['id']}.png", format="PNG")
                        out.append(
                            {
                                "id": job["id"],
                                "page": job["page"],
                                "bounds": {"x": x0, "y": y0, "w": x1 - x0, "h": y1 - y0},
                                "width": x1 - x0,
                                "height": y1 - y0,
                                "scan_width": scan_w,
                                "scan_height": scan_h,
                                "lines": [],
                                "markers": [],
                                "elapsed_ms": 1.0,
                                "transform": list(DEFAULT_TO_PDF),
                            }
                        )
                    return out
                raise AssertionError(f"Unexpected mode: {mode}")

            work = {
                "attachment_key": "WK000001",
                "title": "Private Book Should Never Leak",
                "note_style": "numeric_footnotes",
                "layout": "1col",
                "pdf_pages": 20,
            }
            out_dir = root / "rendered"
            rendered = ds.render_strips_for_works(
                [work],
                split="train",
                out_dir=out_dir,
                pages_per_work=1,
                pdf_map={"WK000001": root / "dummy.pdf"},
                strip_runner=fake_runner,
            )
            self.assertGreaterEqual(len(rendered), 1)
            for row in rendered:
                self.assertNotIn("title", row)
                self.assertEqual(row["work_key"], "WK000001")
                self.assertEqual(row["key"], "WK000001")
                self.assertEqual(len(row["to_pdf"]), 6)
                self.assertLessEqual(
                    (row["crop_bounds"][2] - row["crop_bounds"][0]) * (row["crop_bounds"][3] - row["crop_bounds"][1]),
                    common.V2_MAX_PIXELS,
                )

            # Now build 4 synthetic source rows covering the ink box at (420, 620, 440, 646) and shift them!
            src_dir = root / "src_train"
            (src_dir / "images").mkdir(parents=True)
            src_rows = []
            for idx in range(4):
                cb = [280 + idx * 10, 520 + idx * 6, 840 + idx * 10, 800 + idx * 6]
                crop_img = full_page.crop(tuple(cb))
                sid = f"WK000001_p000{idx}_t00"
                crop_img.save(src_dir / "images" / f"{sid}.png", format="PNG")
                cbox = [420 - cb[0], 620 - cb[1], 440 - cb[0], 646 - cb[1]]
                gpdf = ds.crop_px_to_pdf(cbox, cb, DEFAULT_SCAN_SIZE, [0.0, 0.0, 1.0, 1.0], DEFAULT_TO_PDF)
                src_rows.append(
                    {
                        "strip_id": sid,
                        "work_key": "WK000001",
                        "key": "WK000001",
                        "page_index": idx,
                        "image_rel": f"images/{sid}.png",
                        "crop_bounds": cb,
                        "scan_size": list(DEFAULT_SCAN_SIZE),
                        "frame": [0.0, 0.0, 1.0, 1.0],
                        "to_pdf": list(DEFAULT_TO_PDF),
                        "crop_px_markers": [{"label": "14", "bbox_2d": cbox}],
                        "gt_pdf_markers": [{"label": "14", "bbox_2d": gpdf}],
                    }
                )

            shifted_dir = root / "shifted"
            shifted_rows = ds.render_shifted_strips(
                src_rows,
                pdf_map={"WK000001": root / "dummy.pdf"},
                strip_bin=None,
                out_dir=shifted_dir,
                shift_px=(24, 20),
                min_shift_px=16,
                marker_margin_px=12,
                all_train_rows=src_rows,
                source_pack_dir=src_dir,
                strip_runner=fake_runner,
            )
            self.assertEqual(len(shifted_rows), 4)
            # Combine images into one dir so verify_shifted_split checks decoded RGB hashes too!
            combined = root / "combined"
            (combined / "images").mkdir(parents=True)
            for p in (src_dir / "images").glob("*.png"):
                (combined / "images" / p.name).write_bytes(p.read_bytes())
            for p in (shifted_dir / "images").glob("*.png"):
                (combined / "images" / p.name).write_bytes(p.read_bytes())

            sv = v2_train.verify_shifted_split(src_rows, shifted_rows, combined, min_shift_px=16)
            self.assertTrue(sv["shift_verified"])
            self.assertEqual(sv["verified_shifted_rows"], 4)
            self.assertGreaterEqual(sv["min_shift_px"], 16)
            for sr in shifted_rows:
                self.assertIn("source_strip_id", sr)
                self.assertEqual(len(sr["crop_px_markers"]), 1)
                self.assertEqual(sr["crop_px_markers"][0]["label"], "14")

    def test_generate_jittered_train_copies_pos_symbol_multi_neg_and_border_guard(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            scan_w, scan_h = DEFAULT_SCAN_SIZE
            # Page 0: single numeric ink at (420, 620)-(440, 646)
            # Page 1: symbol '*' ink at (420, 620)-(436, 638)
            # Page 2: two markers at (380, 620)-(400, 646) and (540, 620)-(560, 646)
            # Page 3: clean negative page (no markers)
            pages = {
                0: _distinct_synthetic_strip((scan_w, scan_h), seed=501, ink_boxes=[(420, 620, 440, 646)]),
                1: _distinct_synthetic_strip((scan_w, scan_h), seed=502, ink_boxes=[(420, 620, 436, 638)]),
                2: _distinct_synthetic_strip((scan_w, scan_h), seed=503, ink_boxes=[(380, 620, 400, 646), (540, 620, 560, 646)]),
                3: _distinct_synthetic_strip((scan_w, scan_h), seed=504, ink_boxes=[]),
            }
            inject_unexpected_on_page: set[int] = set()

            def fake_crop_runner(_bin, mode, _pdf, folder, jobs=None):
                assert mode == "crop"
                folder.mkdir(parents=True, exist_ok=True)
                out = []
                for job in (jobs or []):
                    b = job["box"]
                    x0 = max(0, int(round(b["x"] * scan_w)))
                    y0 = max(0, int(round(b["y"] * scan_h)))
                    x1 = min(scan_w, int(round((b["x"] + b["w"]) * scan_w)))
                    y1 = min(scan_h, int(round((b["y"] + b["h"]) * scan_h)))
                    crop_img = pages[job["page"]].crop((x0, y0, x1, y1))
                    if job.get("image"):
                        crop_img.save(folder / f"strip-{job['id']}.png", format="PNG")
                    vis_markers = []
                    if job["page"] in inject_unexpected_on_page:
                        vis_markers = [{"label": "99", "box": {"x": 0.90, "y": 0.90, "w": 0.04, "h": 0.06}}]
                    out.append(
                        {
                            "id": job["id"],
                            "page": job["page"],
                            "bounds": {"x": x0, "y": y0, "w": x1 - x0, "h": y1 - y0},
                            "width": x1 - x0,
                            "height": y1 - y0,
                            "scan_width": scan_w,
                            "scan_height": scan_h,
                            "lines": [],
                            "markers": vis_markers,
                            "elapsed_ms": 1.0,
                            "transform": list(DEFAULT_TO_PDF),
                        }
                    )
                return out

            src_dir = root / "src"
            (src_dir / "images").mkdir(parents=True)
            cb = [260, 500, 820, 780]  # 560x280

            def _mk_src(sid: str, page_idx: int, markers_scan: list[tuple[str, list[int]]], style: str):
                crop_img = pages[page_idx].crop(tuple(cb))
                p = src_dir / "images" / f"{sid}.png"
                crop_img.save(p, format="PNG")
                cpx = [
                    {"label": lbl, "bbox_2d": [b[0] - cb[0], b[1] - cb[1], b[2] - cb[0], b[3] - cb[1]]}
                    for lbl, b in markers_scan
                ]
                gpdf = [
                    {"label": m["label"], "bbox_2d": ds.crop_px_to_pdf(m["bbox_2d"], cb, DEFAULT_SCAN_SIZE, [0.0, 0.0, 1.0, 1.0], DEFAULT_TO_PDF)}
                    for m in cpx
                ]
                return {
                    "strip_id": sid,
                    "work_key": "WKJIT1",
                    "key": "WKJIT1",
                    "page_index": page_idx,
                    "image_rel": f"images/{sid}.png",
                    "crop_bounds": list(cb),
                    "scan_size": list(DEFAULT_SCAN_SIZE),
                    "frame": [0.0, 0.0, 1.0, 1.0],
                    "to_pdf": list(DEFAULT_TO_PDF),
                    "crop_px_markers": cpx,
                    "gt_pdf_markers": gpdf,
                    "note_style": style,
                    "layout": "1col",
                    "split": "train",
                    "consensus_status": "agreed_pos" if cpx else "agreed_neg",
                }

            agreed_rows = [
                _mk_src("s_num", 0, [("14", [420, 620, 440, 646])], "numeric_footnotes"),
                _mk_src("s_sym", 1, [("*", [420, 620, 436, 638])], "symbol_footnotes"),
                _mk_src("s_mul", 2, [("1", [380, 620, 400, 646]), ("2", [540, 620, 560, 646])], "numeric_footnotes"),
                _mk_src("s_neg", 3, [], "no_notes_control"),
            ]

            out_dir = root / "jit"
            jits = ds.generate_jittered_train_copies(
                agreed_rows,
                pdf_map={"WKJIT1": root / "dummy.pdf"},
                strip_bin=None,
                out_dir=out_dir,
                copies_per_pos=2,
                copies_per_neg=1,
                copies_per_symbol=3,
                copies_per_multi=3,
                min_shift_px=14,
                max_shift_px=42,
                seed=42,
                source_pack_dir=src_dir,
                strip_runner=fake_crop_runner,
            )
            by_src = {}
            for r in jits:
                by_src.setdefault(r["source_strip_id"], []).append(r)
                self.assertTrue(r["augmented"])
                self.assertGreaterEqual(max(abs(r["shift_px"][0]), abs(r["shift_px"][1])), 14)
                self.assertTrue((out_dir / r["image_rel"]).is_file())
            self.assertEqual(len(by_src["s_num"]), 2)
            self.assertEqual(len(by_src["s_sym"]), 3)
            self.assertEqual(len(by_src["s_mul"]), 3)
            self.assertEqual(len(by_src["s_neg"]), 1)
            # Distinct RGB pixels across sibling jitter copies
            self.assertEqual(len({r["decoded_rgb_sha256"] for r in by_src["s_sym"]}), 3)

            # Border guard: unexpected Vision marker sliding into positive (page 0) or negative (page 3) rejects those copies!
            inject_unexpected_on_page.update({0, 3})
            jits_guarded = ds.generate_jittered_train_copies(
                [agreed_rows[0], agreed_rows[3]],
                pdf_map={"WKJIT1": root / "dummy.pdf"},
                strip_bin=None,
                out_dir=root / "jit_guard",
                copies_per_pos=2,
                copies_per_neg=1,
                seed=42,
                source_pack_dir=src_dir,
                strip_runner=fake_crop_runner,
            )
            self.assertEqual(jits_guarded, [])


class LabelingAndAuditTests(unittest.TestCase):
    def test_component_snap_uses_ink_edges_and_exact_three_point_gate(self) -> None:
        img = Image.new("L", (160, 110), 235)
        draw = ImageDraw.Draw(img)
        draw.rectangle((70, 38, 76, 59), fill=155)
        draw.rectangle((81, 39, 91, 59), fill=155)
        draw.rectangle((97, 55, 120, 85), fill=30)
        draw.point((80, 36), fill=20)
        a = {"label": "14", "bbox_2d": [59, 26, 91, 72]}
        b = {"label": "14", "bbox_2d": [79, 37, 96, 61]}
        for left, right in ((a, b), (b, a)):
            with self.subTest(first=left):
                result = ds.reconcile_teacher_boxes(img, [left], [right], snap_to_component=True, min_w_pt=1.2)
                self.assertTrue(result["accepted"], result)
                self.assertEqual(result["crop_px_markers"], [{"label": "14", "bbox_2d": [70, 38, 92, 60]}])
        outside = dict(b, bbox_2d=[80, 37, 97, 61])
        result = ds.reconcile_teacher_boxes(img, [a], [outside], snap_to_component=True, min_w_pt=1.2)
        self.assertFalse(result["accepted"])
        self.assertEqual(result["reason"], "unmatched_or_label_conflict")

    def test_component_snap_rejects_ambiguous_and_clipped_ink(self) -> None:
        img = Image.new("L", (120, 95), 252)
        draw = ImageDraw.Draw(img)
        draw.rectangle((39, 34, 48, 51), fill=35)
        draw.rectangle((57, 34, 66, 51), fill=35)
        near_both = [43, 32, 63, 54]
        self.assertEqual(ds.snap_consensus_ink_box(img, "1", near_both, near_both), (None, "ambiguous_components"))
        draw.rectangle((0, 34, 8, 52), fill=35)
        clipped = [0, 32, 12, 54]
        self.assertEqual(ds.snap_consensus_ink_box(img, "1", clipped, clipped),
                         (None, "no_complete_component_near_center"))

    def test_draw_pixel_ruler_copy_preserves_clean_source_untouched(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            clean_png = root / "clean.png"
            ruler_png = root / "ruler.png"
            _distinct_synthetic_strip((560, 280), seed=11, ink_boxes=[(120, 80, 140, 106)]).save(clean_png)
            before_bytes = clean_png.read_bytes()
            before_sha = ds.file_sha256(clean_png)

            meta = ds.draw_pixel_ruler_copy(clean_png, ruler_png)
            self.assertEqual(clean_png.read_bytes(), before_bytes)
            self.assertEqual(ds.file_sha256(clean_png), before_sha)
            self.assertTrue(ruler_png.is_file())
            self.assertEqual(meta["clean_size"], [560, 280])
            with Image.open(ruler_png) as rimg:
                self.assertEqual(rimg.mode, "RGB")
                self.assertEqual(list(rimg.size), meta["ruler_size"])
                self.assertGreater(rimg.width, 560)
                self.assertGreater(rimg.height, 280)

            with self.assertRaisesRegex(ValueError, "must be distinct"):
                ds.draw_pixel_ruler_copy(clean_png, clean_png)

    def test_reconcile_teacher_boxes_positive_disagree_hard_neg_and_size_caps(self) -> None:
        crop_bounds = [100, 200, 660, 480]  # 560 x 280 px at 300 DPI
        # Synthetic clean strip with 1 crisp superscript glyph at [120, 80, 140, 106] (~4.8 x 6.2 pt)
        # and 1 huge oversized dark block at [300, 80, 400, 160] (~24.0 x 19.2 pt)
        img = Image.new("L", (560, 280), 252)
        draw = ImageDraw.Draw(img)
        draw.rectangle([120, 80, 125, 105], fill=25)
        draw.rectangle([130, 80, 139, 105], fill=25)
        draw.rectangle([120, 80, 139, 85], fill=25)
        # Huge block (> 18 x 14 pt)
        draw.rectangle([300, 80, 395, 155], fill=30)

        # 1. Dual-teacher positive consensus + NFKC label normalization + ink tightening
        rec_ok = ds.reconcile_teacher_boxes(
            img,
            [{"label": "¹⁴", "bbox_2d": [117, 78, 143, 108]}],
            [{"label": "14", "bbox_2d": [121, 80, 141, 106]}],
            vision_boxes=[],
            center_tol_px=14.0,
            to_pdf=DEFAULT_TO_PDF,
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_ok["status"], "agreed_pos")
        self.assertTrue(rec_ok["accepted"])
        self.assertEqual(len(rec_ok["crop_px_markers"]), 1)
        self.assertEqual(rec_ok["crop_px_markers"][0]["label"], "14")
        tbox = rec_ok["crop_px_markers"][0]["bbox_2d"]
        self.assertLessEqual(abs(tbox[0] - 120.0), 1.0)
        self.assertLessEqual(abs(tbox[1] - 80.0), 1.0)
        self.assertLessEqual(abs(tbox[2] - 140.0), 1.0)
        self.assertLessEqual(abs(tbox[3] - 106.0), 1.0)
        self.assertEqual(len(rec_ok["gt_pdf_markers"]), 1)

        # 2. Label conflict -> disagreed
        rec_lbl = ds.reconcile_teacher_boxes(
            img,
            [{"label": "14", "bbox_2d": [118, 79, 141, 107]}],
            [{"label": "15", "bbox_2d": [119, 79, 141, 107]}],
            to_pdf=DEFAULT_TO_PDF,
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_lbl["status"], "disagreed")
        self.assertFalse(rec_lbl["accepted"])

        # 3. Center distance > center_tol_px -> disagreed
        rec_far = ds.reconcile_teacher_boxes(
            img,
            [{"label": "14", "bbox_2d": [118, 79, 141, 107]}],
            [{"label": "14", "bbox_2d": [140, 79, 163, 107]}],
            center_tol_px=14.0,
            to_pdf=DEFAULT_TO_PDF,
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_far["status"], "disagreed")

        # 4. Count mismatch (one teacher detects, other returns []) -> disagreed
        rec_one = ds.reconcile_teacher_boxes(
            img,
            [{"label": "14", "bbox_2d": [118, 79, 141, 107]}],
            [],
            to_pdf=DEFAULT_TO_PDF,
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_one["status"], "disagreed")

        # 5. 3-way hard-negative consensus: both teachers [] AND vision [] -> agreed_neg
        rec_neg_ok = ds.reconcile_teacher_boxes(
            img,
            [],
            [],
            vision_boxes=[],
            to_pdf=DEFAULT_TO_PDF,
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_neg_ok["status"], "agreed_neg")
        self.assertTrue(rec_neg_ok["accepted"])
        self.assertEqual(rec_neg_ok["crop_px_markers"], [])
        self.assertEqual(rec_neg_ok["gt_pdf_markers"], [])

        # 6. Hard-negative rejected if Vision detected a marker!
        rec_neg_vis = ds.reconcile_teacher_boxes(
            img,
            [],
            [],
            vision_boxes=[{"label": "14", "bbox_2d": [120, 80, 140, 106]}],
            to_pdf=DEFAULT_TO_PDF,
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_neg_vis["status"], "disagreed")
        self.assertFalse(rec_neg_vis["accepted"])

        # 7. Blank paper box -> ink_rejected
        rec_blank = ds.reconcile_teacher_boxes(
            img,
            [{"label": "1", "bbox_2d": [10, 10, 30, 34]}],
            [{"label": "1", "bbox_2d": [11, 10, 31, 34]}],
            to_pdf=DEFAULT_TO_PDF,
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_blank["status"], "ink_rejected")

        # 8. Oversized glyph (> 18 x 14 pt) -> ink_rejected
        rec_big = ds.reconcile_teacher_boxes(
            img,
            [{"label": "1", "bbox_2d": [298, 78, 397, 157]}],
            [{"label": "1", "bbox_2d": [300, 80, 395, 155]}],
            to_pdf=DEFAULT_TO_PDF,
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_big["status"], "ink_rejected")

        # 9. Borderline-wide box (78 px = 18.72 pt > 18.0 pt) strictly rejected by 18x14 pt cap
        img_wide = Image.new("L", (560, 280), 252)
        wdraw = ImageDraw.Draw(img_wide)
        wdraw.rectangle([100, 100, 178, 124], outline=20, width=3)
        rec_wide = ds.reconcile_teacher_boxes(
            img_wide,
            [{"label": "123", "bbox_2d": [100, 100, 178, 124]}],
            [{"label": "123", "bbox_2d": [100, 100, 178, 124]}],
            to_pdf=DEFAULT_TO_PDF,
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_wide["status"], "ink_rejected")

        # 10. Rotated 90-deg PDF transform still accepts a valid 16x10 pt reading-order marker
        img_rot = Image.new("L", (560, 280), 252)
        rdraw = ImageDraw.Draw(img_rot)
        rdraw.rectangle([100, 100, 162, 136], outline=20, width=3)  # 62x36 px = 14.9 x 8.6 pt
        rec_rot = ds.reconcile_teacher_boxes(
            img_rot,
            [{"label": "12", "bbox_2d": [100, 100, 162, 136]}],
            [{"label": "12", "bbox_2d": [100, 100, 162, 136]}],
            to_pdf=[0.0, 612.0, 792.0, 0.0, 0.0, 0.0],
            crop_bounds=crop_bounds,
            scan_size=DEFAULT_SCAN_SIZE,
        )
        self.assertEqual(rec_rot["status"], "agreed_pos")

    def test_audit_contact_sheet_and_resumable_label_strips(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            pack_dir = root / "raw"
            r_pos = _make_strip_row(
                pack_dir,
                strip_id="WK1_p0001_t00",
                work_key="WK1",
                page_index=1,
                crop_bounds=[100, 200, 660, 480],
                seed=21,
                crop_px_markers=[{"label": "7", "bbox_2d": [120, 80, 140, 104]}],
                include_targets=False,
            )
            r_pos["vision_crop_markers"] = []
            r_neg = _make_strip_row(
                pack_dir,
                strip_id="WK1_p0002_t00",
                work_key="WK1",
                page_index=2,
                crop_bounds=[100, 200, 660, 480],
                seed=22,
                crop_px_markers=[],
                include_targets=False,
            )
            r_neg["vision_crop_markers"] = []

            calls = {"a": 0, "b": 0}

            def fake_a(ruler_png: Path, _sz):
                calls["a"] += 1
                boxes = [{"label": "7", "bbox_2d": [119, 79, 141, 105]}] if "p0001" in ruler_png.name else []
                return {"teacher": "agy", "model": ds.TEACHER_AGY_MODEL, "ok": True, "boxes": boxes, "raw_text": json.dumps(boxes)}

            def fake_b(ruler_png: Path, _sz):
                calls["b"] += 1
                boxes = [{"label": "7", "bbox_2d": [121, 80, 140, 104]}] if "p0001" in ruler_png.name else []
                return {"teacher": "codex", "model": ds.TEACHER_CODEX_MODEL, "ok": True, "boxes": boxes, "raw_text": json.dumps(boxes)}

            out_dir = root / "labeled"
            summary1 = ds.label_strips(
                [r_pos, r_neg],
                pack_dir=pack_dir,
                out_dir=out_dir,
                workers=2,
                teacher_a_runner=fake_a,
                teacher_b_runner=fake_b,
            )
            self.assertEqual(summary1["accepted"], 2)
            self.assertEqual(summary1["rejected"], 0)
            self.assertEqual(summary1["status_counts"], {"agreed_neg": 1, "agreed_pos": 1})
            self.assertEqual(calls, {"a": 2, "b": 2})
            self.assertEqual(len(summary1["audit_sheets"]), 1)
            sheet_png = Path(summary1["audit_sheets"][0])
            self.assertTrue(sheet_png.is_file())
            with Image.open(sheet_png) as simg:
                self.assertEqual(simg.mode, "RGB")
                self.assertGreater(simg.width, 400)
                self.assertGreater(simg.height, 200)

            # Re-run MUST reuse teacher_cache with ZERO duplicate teacher calls!
            summary2 = ds.label_strips(
                [r_pos, r_neg],
                pack_dir=pack_dir,
                out_dir=out_dir,
                workers=2,
                teacher_a_runner=fake_a,
                teacher_b_runner=fake_b,
            )
            self.assertEqual(summary2["accepted"], 2)
            self.assertEqual(calls, {"a": 2, "b": 2})

            # Direct render_audit_contact_sheet call produces valid PNG
            direct_sheet = root / "direct_audit.png"
            accepted_rows = ds.load_jsonl(out_dir / "accepted.jsonl")
            ds.render_audit_contact_sheet(accepted_rows, pack_dir, direct_sheet, max_per_sheet=12)
            self.assertTrue(direct_sheet.is_file())
            with Image.open(direct_sheet) as dimg:
                self.assertEqual(dimg.format, "PNG")

    def test_teacher_cli_runners_strip_api_keys_and_use_exact_flags(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ruler = root / "s1_ruler.png"
            Image.new("RGB", (200, 120), "white").save(ruler)

            captured_agy: list[tuple[list[str], dict]] = []

            def fake_subproc_agy(cmd, **kw):
                captured_agy.append((list(cmd), dict(kw["env"])))
                return SimpleNamespace(returncode=0, stdout='[{"bbox_2d":[10,12,24,30],"label":"3"}]', stderr="")

            with patch.dict(
                os.environ,
                {
                    "OPENAI_API_KEY": "sk-test",
                    "ANTHROPIC_API_KEY": "ak-test",
                    "GEMINI_API_KEY": "gk-test",
                    "GOOGLE_API_KEY": "goog-test",
                },
            ):
                with patch.object(ds.subprocess, "run", side_effect=fake_subproc_agy):
                    res_a = ds.run_teacher_agy(ruler, (120, 60), retries=0)
                self.assertTrue(res_a["ok"])
                self.assertEqual(res_a["boxes"], [{"label": "3", "bbox_2d": [10.0, 12.0, 24.0, 30.0]}])
                cmd_a, env_a = captured_agy[0]
                self.assertTrue(any(arg.startswith("-p=") for arg in cmd_a))
                self.assertIn("gemini-4-neon-medium", cmd_a)
                self.assertIn("--add-dir", cmd_a)
                self.assertIn("--output-format", cmd_a)
                self.assertIn("text", cmd_a)
                self.assertIn("--disable-slash-commands", cmd_a)
                for var in ds.STRIPPED_API_ENV_VARS:
                    self.assertNotIn(var, env_a)

                captured_codex: list[tuple[list[str], dict]] = []

                def fake_subproc_codex(cmd, **kw):
                    captured_codex.append((list(cmd), dict(kw["env"])))
                    out_idx = cmd.index("-o") + 1
                    Path(cmd[out_idx]).write_text("[]", encoding="utf-8")
                    return SimpleNamespace(returncode=0, stdout="", stderr="")

                with patch.object(ds.subprocess, "run", side_effect=fake_subproc_codex):
                    res_b = ds.run_teacher_codex(ruler, (120, 60), retries=0)
                self.assertTrue(res_b["ok"])
                self.assertEqual(res_b["boxes"], [])
                cmd_b, env_b = captured_codex[0]
                self.assertEqual(cmd_b[0], ds.CODEX_BIN)
                self.assertEqual(cmd_b[1], "exec")
                self.assertIn("gpt-6.2-astra", cmd_b)
                self.assertIn("--ephemeral", cmd_b)
                self.assertIn("--sandbox", cmd_b)
                self.assertIn("read-only", cmd_b)
                self.assertIn("--skip-git-repo-check", cmd_b)
                self.assertIn("-i", cmd_b)
                self.assertIn("-o", cmd_b)
                for var in ds.STRIPPED_API_ENV_VARS:
                    self.assertNotIn(var, env_b)

    def test_hybrid_vision_tier1_behavior_and_safeguards(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            pack = root / "raw"
            # 1. Eligible numeric train strip where Vision & agy agree <= 10 px -> skips Codex!
            r_t1_ok = _make_strip_row(
                pack,
                strip_id="TR_num_agree",
                work_key="TR1",
                page_index=1,
                crop_bounds=[100, 200, 660, 480],
                seed=701,
                crop_px_markers=[{"label": "14", "bbox_2d": [120, 80, 140, 104]}],
                include_targets=False,
                split="train",
            )
            r_t1_ok["note_style"] = "numeric_footnotes"
            r_t1_ok["vision_crop_markers"] = [{"label": "14", "bbox_2d": [123, 82, 142, 105]}]  # ~2.5 px away

            # 2. Eligible numeric train strip where Vision & agy DISAGREE -> falls back to Codex!
            r_t1_disagree = _make_strip_row(
                pack,
                strip_id="TR_num_disagree",
                work_key="TR1",
                page_index=2,
                crop_bounds=[100, 200, 660, 480],
                seed=702,
                crop_px_markers=[{"label": "18", "bbox_2d": [120, 80, 140, 104]}],
                include_targets=False,
                split="train",
            )
            r_t1_disagree["note_style"] = "numeric_footnotes"
            r_t1_disagree["vision_crop_markers"] = [{"label": "13", "bbox_2d": [120, 80, 140, 104]}]  # wrong label!

            # 3. Hard negative (empty Vision) -> ALWAYS calls Codex for 3-way negative consensus!
            r_neg = _make_strip_row(
                pack,
                strip_id="TR_neg_empty_vis",
                work_key="TR1",
                page_index=3,
                crop_bounds=[100, 200, 660, 480],
                seed=703,
                crop_px_markers=[],
                include_targets=False,
                split="train",
            )
            r_neg["note_style"] = "no_notes_control"
            r_neg["vision_crop_markers"] = []

            # 4. Symbol work -> NEVER uses Tier-1 even when Vision & agy match!
            r_sym = _make_strip_row(
                pack,
                strip_id="TR_sym_force_codex",
                work_key="TR2",
                page_index=4,
                crop_bounds=[100, 200, 660, 480],
                seed=704,
                crop_px_markers=[{"label": "*", "bbox_2d": [120, 80, 136, 98]}],
                include_targets=False,
                split="train",
            )
            r_sym["note_style"] = "symbol_footnotes"
            r_sym["vision_crop_markers"] = [{"label": "*", "bbox_2d": [120, 80, 136, 98]}]

            # 5. Val strip -> NEVER uses Tier-1 even when Vision & agy match!
            r_val = _make_strip_row(
                pack,
                strip_id="VA_force_codex",
                work_key="VA1",
                page_index=5,
                crop_bounds=[100, 200, 660, 480],
                seed=705,
                crop_px_markers=[{"label": "22", "bbox_2d": [120, 80, 140, 104]}],
                include_targets=False,
                split="val",
            )
            r_val["note_style"] = "numeric_footnotes"
            r_val["vision_crop_markers"] = [{"label": "22", "bbox_2d": [120, 80, 140, 104]}]

            codex_seen: list[str] = []
            answers = {
                "TR_num_agree": [{"label": "14", "bbox_2d": [120, 80, 140, 104]}],
                "TR_num_disagree": [{"label": "18", "bbox_2d": [120, 80, 140, 104]}],
                "TR_neg_empty_vis": [],
                "TR_sym_force_codex": [{"label": "*", "bbox_2d": [120, 80, 136, 98]}],
                "VA_force_codex": [{"label": "22", "bbox_2d": [120, 80, 140, 104]}],
            }

            def fake_a(rpng: Path, _sz):
                sid = rpng.name.removesuffix("_ruler.png")
                return {"teacher": "agy", "model": ds.TEACHER_AGY_MODEL, "ok": True, "boxes": answers[sid], "raw_text": "[]"}

            def fake_b(rpng: Path, _sz):
                sid = rpng.name.removesuffix("_ruler.png")
                codex_seen.append(sid)
                return {"teacher": "codex", "model": ds.TEACHER_CODEX_MODEL, "ok": True, "boxes": answers[sid], "raw_text": "[]"}

            summary = ds.label_strips(
                [r_t1_ok, r_t1_disagree, r_neg, r_sym, r_val],
                pack_dir=pack,
                out_dir=root / "out_hybrid",
                workers=1,
                hybrid_vision_tier1=True,
                render_sheets=False,
                teacher_a_runner=fake_a,
                teacher_b_runner=fake_b,
            )
            self.assertEqual(summary["accepted"], 5)
            self.assertEqual(summary["tier1_shortcuts"], 1)
            self.assertEqual(summary["codex_invoked"], 4)
            self.assertNotIn("TR_num_agree", codex_seen)
            self.assertEqual(
                set(codex_seen),
                {"TR_num_disagree", "TR_neg_empty_vis", "TR_sym_force_codex", "VA_force_codex"},
            )
            accepted = {r["strip_id"]: r for r in ds.load_jsonl(root / "out_hybrid/accepted.jsonl")}
            self.assertEqual(accepted["TR_num_agree"]["consensus_status"], "agreed_pos_tier1_vision_agy")
            self.assertEqual(accepted["TR_num_disagree"]["consensus_status"], "agreed_pos")
            self.assertEqual(accepted["TR_neg_empty_vis"]["consensus_status"], "agreed_neg")
            self.assertEqual(accepted["TR_sym_force_codex"]["consensus_status"], "agreed_pos")
            self.assertEqual(accepted["VA_force_codex"]["consensus_status"], "agreed_pos")

            # Verify CLI flag default OFF and optional ON
            ap = ds.build_arg_parser()
            ns_def = ap.parse_args(["label-strips", "--strips-jsonl", "a.jsonl", "--out", "o"])
            self.assertFalse(ns_def.hybrid_vision_tier1)
            ns_on = ap.parse_args(["label-strips", "--strips-jsonl", "a.jsonl", "--out", "o", "--hybrid-vision-tier1"])
            self.assertTrue(ns_on.hybrid_vision_tier1)


class BuildPackRoundTripTests(unittest.TestCase):
    def test_scripts_compile_cleanly(self) -> None:
        for script in (
            HERE / "note_link_vlm_v2_dataset.py",
            HERE / "test_note_link_vlm_v2_dataset.py",
        ):
            with self.subTest(script=script.name):
                py_compile.compile(str(script), doraise=True)

    def test_zero_shot_probe_pack_roundtrip_and_pinned_models(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "src"
            probe_rows = [
                _make_strip_row(
                    src,
                    strip_id=f"VA1_p000{i}_t00",
                    work_key="VA1",
                    page_index=i,
                    crop_bounds=[100, 200, 660, 480],
                    seed=100 + i,
                    crop_px_markers=[{"label": str(i + 1), "bbox_2d": [120, 80, 140, 104]}],
                    include_targets=False,
                    split="val",
                )
                for i in range(4)
            ]
            pack_dir = root / "pack_probe"
            receipt = ds.build_pack(
                mode="zero_shot_probe",
                out_dir=pack_dir,
                probe_rows=probe_rows,
                probe_base_dir=src,
                sealed_fresh_test_keys=["FRESH001"],
            )
            self.assertEqual(receipt["mode"], "zero_shot_probe")

            # Verify exact 3 pinned 40-char HF SHAs in probe_models.json
            pm = json.loads((pack_dir / "probe_models.json").read_text())
            self.assertEqual(len(pm), 3)
            by_k = {m["key"]: m for m in pm}
            self.assertEqual(
                by_k["qwen25_3b"]["revision"], "66285546d2b821cf421d4f5eb2576359d3770cd3"
            )
            self.assertEqual(by_k["qwen25_3b"]["coord_mode"], "qwen25_abs")
            self.assertEqual(by_k["qwen25_3b"]["patch_size"], 14)
            self.assertFalse(by_k["qwen25_3b"]["enable_thinking"])
            self.assertEqual(
                by_k["qwen3_vl_4b"]["revision"], "ebb281ec70b05090aa6165b016eac8ec08e71b17"
            )
            self.assertEqual(by_k["qwen3_vl_4b"]["coord_mode"], "qwen3_norm1000")
            self.assertEqual(by_k["qwen3_vl_4b"]["patch_size"], 16)
            self.assertEqual(
                by_k["qwen35_4b"]["revision"], "851bf6e806efd8d0a36b00ddf55e13ccb7b8cd0a"
            )
            self.assertEqual(by_k["qwen35_4b"]["coord_mode"], "qwen3_norm1000")
            self.assertEqual(by_k["qwen35_4b"]["patch_size"], 16)

            # Verify images.tar members live strictly under images/
            with tarfile.open(pack_dir / "images.tar", "r") as tf:
                names = [m.name for m in tf.getmembers()]
                self.assertEqual(len(names), 4)
                self.assertTrue(all(n.startswith("images/") for n in names))

            # Round-trip stage through run_pack_remote.stage_note_link_vlm_v2_local
            staged, meta, input_id = pack_remote.stage_note_link_vlm_v2_local(pack_dir, root / "staged")
            self.assertEqual(input_id, receipt["input_id"])
            self.assertEqual(meta["pack_type"], "note-link-vlm-v2")
            self.assertEqual(meta["mode"], "zero_shot_probe")
            self.assertNotIn("probe_models", meta)  # let run_zero_shot_probe resolve pack_dir/probe_models.json
            pf = v2_train.preflight_dataset_rows(
                v2_train.load_jsonl(staged / "probe.jsonl"), staged, split_name="probe", require_geometry=True
            )
            self.assertEqual(pf["rows"], 4)

    def test_dry_run_overfit_pack_roundtrip_and_leakage_rejection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "src"
            # 6 positive + 4 hard-negative train strips
            train_rows = []
            for i in range(6):
                train_rows.append(
                    _make_strip_row(
                        src,
                        strip_id=f"TR1_p000{i}_t00",
                        work_key="TR1",
                        page_index=i,
                        crop_bounds=[200, 300, 760, 580],
                        seed=200 + i,
                        crop_px_markers=[{"label": str(i + 1), "bbox_2d": [140, 90, 160, 114]}],
                        include_targets=True,
                        split="train",
                    )
                )
            for j in range(4):
                train_rows.append(
                    _make_strip_row(
                        src,
                        strip_id=f"TR1_p001{j}_t00",
                        work_key="TR1",
                        page_index=10 + j,
                        crop_bounds=[200, 300, 760, 580],
                        seed=250 + j,
                        crop_px_markers=[],
                        include_targets=True,
                        split="train",
                    )
                )
            # 4 real shifted positive views of train_rows[0..3] (shifted by +24, +20 px)
            shifted_rows = []
            for i in range(4):
                parent = train_rows[i]
                pcb = parent["crop_bounds"]
                scb = [pcb[0] + 24, pcb[1] + 20, pcb[2] + 24, pcb[3] + 20]
                s_cbox = [140 - 24, 90 - 20, 160 - 24, 114 - 20]
                sr = _make_strip_row(
                    src,
                    strip_id=f"TR1_p000{i}_t00_shift",
                    work_key="TR1",
                    page_index=i,
                    crop_bounds=scb,
                    seed=300 + i,
                    crop_px_markers=[{"label": str(i + 1), "bbox_2d": s_cbox}],
                    include_targets=True,
                    split="dry_run_shifted",
                )
                sr["source_strip_id"] = parent["strip_id"]
                sr["gt_pdf_markers"] = parent["gt_pdf_markers"]
                shifted_rows.append(sr)

            # 4 disjoint unseen strips from work UN1
            unseen_rows = [
                _make_strip_row(
                    src,
                    strip_id=f"UN1_p000{i}_t00",
                    work_key="UN1",
                    page_index=i,
                    crop_bounds=[200, 300, 760, 580],
                    seed=400 + i,
                    crop_px_markers=[{"label": str(i + 1), "bbox_2d": [130, 85, 150, 110]}],
                    include_targets=False,
                    split="val",
                )
                for i in range(4)
            ]

            pack_dir = root / "pack_dry"
            receipt = ds.build_pack(
                mode="dry_run_overfit",
                out_dir=pack_dir,
                train_rows=train_rows,
                train_base_dir=src,
                shifted_rows=shifted_rows,
                shifted_base_dir=src,
                unseen_rows=unseen_rows,
                unseen_base_dir=src,
                sealed_fresh_test_keys=["FRESH001"],
            )
            self.assertEqual(receipt["mode"], "dry_run_overfit")
            self.assertTrue(receipt["preflight"]["shift_verification"]["shift_verified"])
            self.assertTrue(receipt["preflight"]["unseen_verification"]["unseen_disjoint_verified"])

            staged, meta, _ = pack_remote.stage_note_link_vlm_v2_local(pack_dir, root / "staged_dry")
            self.assertEqual(meta["mode"], "dry_run_overfit")
            tr_loaded = v2_train.load_jsonl(staged / "dry_run_train.jsonl")
            sh_loaded = v2_train.load_jsonl(staged / "dry_run_shifted.jsonl")
            un_loaded = v2_train.load_jsonl(staged / "dry_run_unseen.jsonl")
            self.assertTrue(v2_train.verify_shifted_split(tr_loaded, sh_loaded, staged)["shift_verified"])
            self.assertTrue(v2_train.verify_disjoint_unseen_split(tr_loaded, un_loaded, staged)["unseen_disjoint_verified"])

            # Leakage: unseen sharing a work_key with train MUST fail and leave no pack at bad_pack!
            bad_unseen = [dict(unseen_rows[0], work_key="TR1", key="TR1")]
            bad_pack = root / "bad_dry"
            with self.assertRaisesRegex(ValueError, "work_key overlap"):
                ds.build_pack(
                    mode="dry_run_overfit",
                    out_dir=bad_pack,
                    train_rows=train_rows,
                    train_base_dir=src,
                    shifted_rows=shifted_rows,
                    shifted_base_dir=src,
                    unseen_rows=bad_unseen,
                    unseen_base_dir=src,
                    sealed_fresh_test_keys=["FRESH001"],
                )
            self.assertFalse(bad_pack.exists())

    def test_train_full_pack_roundtrip_with_manifest_and_gate_receipts(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "src"
            train_rows = [
                _make_strip_row(
                    src,
                    strip_id=f"TR1_p{i:04d}_t00",
                    work_key="TR1",
                    page_index=i,
                    crop_bounds=[100, 200, 660, 480],
                    seed=1000 + i,
                    crop_px_markers=[{"label": str((i % 9) + 1), "bbox_2d": [120, 80, 140, 104]}] if i % 4 != 0 else [],
                    include_targets=True,
                    split="train",
                )
                for i in range(12)
            ]
            # 32 val strips (covers >= 30 parity.jsonl requirement with both positives and negatives)
            val_rows = [
                _make_strip_row(
                    src,
                    strip_id=f"VA1_p{i:04d}_t00",
                    work_key="VA1",
                    page_index=i,
                    crop_bounds=[100, 200, 660, 480],
                    seed=2000 + i,
                    crop_px_markers=[{"label": str((i % 9) + 1), "bbox_2d": [120, 80, 140, 104]}] if i < 24 else [],
                    include_targets=False,
                    split="val",
                )
                for i in range(32)
            ]
            # Select exact 30-strip parity.jsonl upfront (simulating Gate-2 MLX parity artifact)
            parity_rows = ds._select_parity_subset(val_rows, count=30)
            parity_jsonl = root / "parity.jsonl"
            ds.write_jsonl_atomic(parity_jsonl, parity_rows)

            gate_path = root / "gate_receipts.json"
            gate_path.write_text(json.dumps(_make_valid_gate_receipts(parity_jsonl), indent=2))

            pack_dir = root / "pack_full"
            receipt = ds.build_pack(
                mode="train_full",
                out_dir=pack_dir,
                train_rows=train_rows,
                train_base_dir=src,
                val_rows=val_rows,
                val_base_dir=src,
                parity_rows=parity_rows,
                parity_base_dir=src,
                diagnostic_work_keys=("DIAG0001", "DIAG0002"),
                sealed_fresh_test_keys=["FRESH001", "FRESH002"],
                reserved_holdout_keys=["HOLD001", "HOLD002"],
                gate_receipts_path=gate_path,
            )
            self.assertEqual(receipt["mode"], "train_full")
            self.assertEqual(receipt["preflight"]["train"]["rows"], 12)
            self.assertEqual(receipt["preflight"]["val"]["rows"], 32)
            self.assertEqual(receipt["preflight"]["parity"]["rows"], 30)

            # Full round-trip via stage_note_link_vlm_v2_local + v2_train validators
            staged, meta, input_id = pack_remote.stage_note_link_vlm_v2_local(pack_dir, root / "staged_full")
            self.assertEqual(meta["mode"], "train_full")
            cmd = pack_remote.build_note_link_vlm_v2_cmd(staged, root / "res", meta, input_id=input_id)
            self.assertIn("--mode", cmd)
            self.assertIn("train_full", cmd)
            self.assertIn("--resume", cmd)

            v2_train.validate_split_manifest(
                staged,
                train_rows=v2_train.load_jsonl(staged / "train.jsonl"),
                val_rows=v2_train.load_jsonl(staged / "val.jsonl"),
                parity_rows=v2_train.load_jsonl(staged / "parity.jsonl"),
            )
            v2_train.validate_gate_receipts(
                staged,
                model_id=v2_train.DEFAULT_MODEL_ID,
                revision=v2_train.DEFAULT_REVISION,
                coord_mode="qwen25_abs",
                min_pixels=common.V2_MIN_PIXELS,
                max_pixels=common.V2_MAX_PIXELS,
                enable_thinking=False,
            )

            # Missing gate_receipts.json MUST fail by default for train_full
            with self.assertRaisesRegex(ValueError, "requires --gate-receipts"):
                ds.build_pack(
                    mode="train_full",
                    out_dir=root / "pack_nogate",
                    train_rows=train_rows,
                    train_base_dir=src,
                    val_rows=val_rows,
                    val_base_dir=src,
                    parity_rows=parity_rows,
                    parity_base_dir=src,
                    diagnostic_work_keys=("DIAG0001", "DIAG0002"),
                    sealed_fresh_test_keys=["FRESH001"],
                )

            # Reserved fresh-test work leaking into train MUST fail!
            bad_train = [dict(train_rows[0], work_key="FRESH001", key="FRESH001")] + train_rows[1:]
            with self.assertRaisesRegex(ValueError, "reserved/holdout/fresh-test"):
                ds.build_pack(
                    mode="train_full",
                    out_dir=root / "pack_leak_fresh",
                    train_rows=bad_train,
                    train_base_dir=src,
                    val_rows=val_rows,
                    val_base_dir=src,
                    parity_rows=parity_rows,
                    parity_base_dir=src,
                    diagnostic_work_keys=("DIAG0001", "DIAG0002"),
                    sealed_fresh_test_keys=["FRESH001"],
                    gate_receipts_path=gate_path,
                )

    def test_pack_images_tar_rejects_tampered_png_sha256_mismatch(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "src"
            row = _make_strip_row(
                src,
                strip_id="TR1_p0001_t00",
                work_key="TR1",
                page_index=1,
                crop_bounds=[200, 300, 760, 580],
                seed=701,
                crop_px_markers=[{"label": "1", "bbox_2d": [140, 90, 160, 114]}],
                include_targets=True,
                split="train",
            )
            declared_sha = row["image_sha256"]
            self.assertTrue(declared_sha)

            # Packing untouched PNG succeeds
            tar_ok = root / "ok.tar"
            rel_map, rewritten = ds._pack_images_tar([([row], src)], tar_ok)
            self.assertEqual(rel_map[rewritten[0][0]["image_rel"]], declared_sha)

            # Tamper with the PNG bytes on disk without updating row["image_sha256"]
            img_path = src / row["image_rel"]
            tampered = Image.new("RGB", (64, 64), color=(10, 20, 30))
            tampered.save(img_path)
            self.assertNotEqual(ds.file_sha256(img_path), declared_sha)

            # _pack_images_tar MUST fail loudly with ValueError instead of silently overwriting
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                ds._pack_images_tar([([row], src)], root / "bad.tar")

            # Omitting/clearing image_sha256 still populates actual SHA-256 cleanly
            row_no_sha = dict(row)
            row_no_sha.pop("image_sha256", None)
            rel_map2, rewritten2 = ds._pack_images_tar([([row_no_sha], src)], root / "nosha.tar")
            self.assertEqual(rewritten2[0][0]["image_sha256"], ds.file_sha256(img_path))
            self.assertEqual(rel_map2[rewritten2[0][0]["image_rel"]], ds.file_sha256(img_path))


SERIF_FONT = "/System/Library/Fonts/Supplemental/Times New Roman.ttf"


def _text_strip_row(base_dir: Path, *, strip_id: str, work_key: str, seed: int, split: str = "train") -> dict:
    """A real-text train strip (rendered serif prose) so word ends and x-height are measurable."""
    from PIL import ImageFont

    rng = random.Random(seed)
    words = ["the", "amount", "of", "surplus", "labour", "was", "equal", "to", "profit", "and", "wages"]
    font = ImageFont.truetype(SERIF_FONT, 36)
    img = Image.new("RGB", (760, 380), (246, 242, 235))
    draw = ImageDraw.Draw(img)
    for line in range(5):
        draw.text((14, 30 + line * 68), " ".join(rng.choice(words) for _ in range(6)), font=font, fill=(30, 28, 26))
    img_dir = base_dir / "images"
    img_dir.mkdir(parents=True, exist_ok=True)
    path = img_dir / f"{strip_id}.png"
    img.save(path, format="PNG")
    return {
        "strip_id": strip_id, "work_key": work_key, "key": work_key, "page_index": seed,
        "image_rel": f"images/{strip_id}.png", "crop_bounds": [100, 200, 860, 580],
        "scan_size": list(DEFAULT_SCAN_SIZE), "frame": [0.0, 0.0, 1.0, 1.0], "to_pdf": list(DEFAULT_TO_PDF),
        "crop_px_markers": [], "gt_pdf_markers": [], "image_sha256": ds.file_sha256(path),
        "dhash": common.dhash_image(img), "split": split, "stratum": "footnote",
        "parent_transformation_lineage": [{"physical_page": seed + 1, "augmentation": None}],
    }


@unittest.skipUnless(Path(SERIF_FONT).is_file(), "needs an installed serif font")
class SyntheticRareSymbolTests(unittest.TestCase):
    def _synth(self, root: Path, n_bg: int = 16, per_glyph: int = 1):
        src = root / "src"
        bgs = [_text_strip_row(src, strip_id=f"{i:064x}", work_key=f"TR{i % 2}", seed=i) for i in range(n_bg)]
        rows = ds.synthesize_rare_symbol_strips(bgs, src, src, [(SERIF_FONT, 0)], per_glyph=per_glyph, seed=3)
        return src, bgs, rows

    def test_synthesis_labels_placed_ink_and_records_full_lineage(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            src, bgs, rows = self._synth(Path(tmp))
            self.assertEqual([r["sample_bucket"] for r in rows], list(common.VALID_SYMBOLS))
            by_id = {b["strip_id"]: b for b in bgs}
            for row in rows:
                (aug,) = ds.row_augmentations(row)
                bg = by_id[aug["background"]["strip_id"]]
                self.assertEqual(aug["background"]["image_sha256"], bg["image_sha256"])
                self.assertEqual(aug["donor"]["font_sha256"], ds.file_sha256(Path(SERIF_FONT)))
                self.assertEqual(row["work_key"], bg["work_key"])
                self.assertNotEqual(row["image_sha256"], bg["image_sha256"])
                self.assertEqual(row["image_sha256"], ds.file_sha256(src / row["image_rel"]))
                self.assertTrue(aug["placements"])
                gray = Image.open(src / row["image_rel"]).convert("L")
                clean = Image.open(src / bg["image_rel"]).convert("L")
                for p in aug["placements"]:
                    self.assertEqual(p["label"], aug["donor"]["glyph"])
                    self.assertIn({"label": p["label"], "bbox_2d": p["bbox_2d"]}, row["crop_px_markers"])
                    box = tuple(int(v) for v in p["bbox_2d"])
                    self.assertLess(gray.crop(box).getextrema()[0], 140)  # the mark is inked
                    self.assertGreater(clean.crop(box).getextrema()[0], 200)  # on clear paper
                for m, g in zip(row["crop_px_markers"], row["gt_pdf_markers"]):
                    back = ds.crop_px_to_pdf(m["bbox_2d"], row["crop_bounds"], row["scan_size"], row["frame"], row["to_pdf"])
                    self.assertTrue(all(abs(a - b) < 0.01 for a, b in zip(back, g["bbox_2d"])))
            summary = ds.validate_synthetic_glyph_rows({"train": bgs * 10 + rows})
            self.assertEqual(summary["synthetic_train_rows"], 4)

    def test_synthetic_rows_refused_outside_train_over_cap_and_without_lineage(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            _src, bgs, rows = self._synth(Path(tmp))
            train = bgs * 10 + rows
            with self.assertRaisesRegex(ValueError, "train-only"):
                ds.validate_synthetic_glyph_rows({"train": train, "val": rows[:1]})
            with self.assertRaisesRegex(ValueError, "train-only"):
                ds.validate_synthetic_glyph_rows({"train": train, "parity": rows[:1]})
            with self.assertRaisesRegex(ValueError, "train cap"):
                ds.validate_synthetic_glyph_rows({"train": bgs + rows})
            with self.assertRaisesRegex(ValueError, "not a real train row"):
                ds.validate_synthetic_glyph_rows({"train": rows * 30, "val": bgs})

            def tampered(mutate):
                row = json.loads(json.dumps(rows[0]))
                mutate(row["parent_transformation_lineage"][0]["augmentation"], row)
                return {"train": bgs * 10 + [row]}

            with self.assertRaisesRegex(ValueError, "font path and its sha256"):
                ds.validate_synthetic_glyph_rows(tampered(lambda a, r: a["donor"].pop("font_sha256")))
            with self.assertRaisesRegex(ValueError, "integer seed"):
                ds.validate_synthetic_glyph_rows(tampered(lambda a, r: a.update(seed="7")))
            with self.assertRaisesRegex(ValueError, "is not a"):
                ds.validate_synthetic_glyph_rows(tampered(lambda a, r: r.update(crop_px_markers=[])))
            with self.assertRaisesRegex(ValueError, "background's work_key"):
                ds.validate_synthetic_glyph_rows(tampered(lambda a, r: r.update(work_key="OTHER", key="OTHER")))
            with self.assertRaisesRegex(ValueError, "unsupported augmentation"):
                ds.validate_synthetic_glyph_rows(tampered(lambda a, r: a.update(kind="degraded")))

    def test_mark_after_hyphen_or_dash_is_detected(self) -> None:
        import numpy as np

        mask = np.zeros((80, 200), dtype=bool)
        mask[40:56, 20:60] = True  # an x-height word block
        mask[46:49, 62:72] = True  # a line-break hyphen right after it
        self.assertTrue(ds.synthetic_mark_follows_dash(mask, (76, 24, 86, 40), 16.0))
        mask[46:49, 62:72] = False
        self.assertFalse(ds.synthetic_mark_follows_dash(mask, (64, 24, 74, 40), 16.0))  # follows the word
        mask[53:56, 62:65] = True  # a full stop
        self.assertFalse(ds.synthetic_mark_follows_dash(mask, (68, 24, 78, 40), 16.0))

    def test_build_pack_refuses_synthetic_rows_in_val_and_outside_train_full(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            src, bgs, rows = self._synth(Path(tmp))
            for mode, kwargs in (
                ("train_full", {"train_rows": bgs * 10, "train_base_dir": src, "val_rows": rows, "val_base_dir": src}),
                ("dry_run_overfit", {"train_rows": bgs * 10 + rows, "train_base_dir": src}),
            ):
                with self.assertRaisesRegex(ValueError, "train-only"):
                    ds.build_pack(mode=mode, out_dir=Path(tmp) / f"pack-{mode}", **kwargs)


if __name__ == "__main__":
    unittest.main()
