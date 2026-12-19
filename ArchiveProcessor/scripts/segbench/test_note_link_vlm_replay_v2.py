#!/usr/bin/env python3
"""Offline unit tests for W52 whole-book V2 MLX replay & panel acceptance aggregator.

Runs with 0 GPU, 0 model weights, 0 real PDFs, and 0 heavy-lock.
"""
from __future__ import annotations

import contextlib
import io
import json
from pathlib import Path
import stat
import sys
import tempfile
import unittest

from PIL import Image, ImageDraw

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

import note_link_exact_replay as exact_replay
import note_link_vlm_common as common
import note_link_vlm_mlx_eval as mlx_eval
import note_link_vlm_replay_v2 as replay_v2


VALID_SHA256_A = "a" * 64
VALID_SHA256_B = "b" * 64
VALID_REVISION = "66285546d2b821cf421d4f5eb2576359d3770cd3"


def _write_valid_manifest(model_dir: Path, **overrides) -> dict:
    manifest = {
        "model_id": common.QWEN25_MODEL_ID,
        "revision": VALID_REVISION,
        "coord_mode": "qwen25_abs",
        "patch_size": common.QWEN25_PATCH_SIZE,
        "min_pixels": common.V2_MIN_PIXELS,
        "max_pixels": common.V2_MAX_PIXELS,
        "enable_thinking": False,
        "lora_scope": "llm_plus_merger",
        "adapter_sha256": {
            "adapter_config.json": VALID_SHA256_A,
            "adapter_model.safetensors": VALID_SHA256_B,
        },
    }
    manifest.update(overrides)
    model_dir.mkdir(parents=True, exist_ok=True)
    (model_dir / "adapter_manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    return manifest


def _make_memory(
    *,
    peak_gb: float = 5.2,
    mlx_gb: float = 4.6,
    rss_gb: float = 2.8,
    swap_start: int = 100 * 1024**2,
    swap_delta: int = 16 * 1024**2,
    swap_end: int | None = None,
) -> dict:
    peak_b = int(round(peak_gb * 1e9))
    mlx_b = int(round(mlx_gb * 1e9))
    rss_b = int(round(rss_gb * 1e9))
    s_max = swap_start + swap_delta
    s_end = swap_start if swap_end is None else swap_end
    return mlx_eval.format_memory_metrics(
        peak_mlx_bytes=mlx_b,
        peak_rss_bytes=rss_b,
        phys_footprint_bytes=peak_b,
        lifetime_max_phys_footprint_bytes=peak_b,
        vm_swap_bytes=s_end,
        vm_swap_start_bytes=swap_start,
        vm_swap_max_bytes=s_max,
    )


def _make_book_report(
    book_id: str,
    *,
    strata: list[str],
    refs: int,
    scored_pages: int = 10,
    controls: int = 2,
    base_exact: int,
    vs_exact: int | None,
    pri_exact: int,
    pri_wrong: int = 0,
    pri_emitted: int | None = None,
    pri_dups: int = 0,
    base_lost: int = 0,
    vlm_added_wrong: int = 0,
    vlm_added_emitted: int | None = None,
    control_fp: int = 0,
    tp_exact: int | None = None,
    tp_base_lost: int = 0,
    memory: dict | None = None,
) -> dict:
    pri_em = pri_exact + pri_wrong + pri_dups if pri_emitted is None else pri_emitted
    base_pres = max(0, base_exact - base_lost)
    vlm_add_exact = max(0, pri_exact - base_pres)
    vlm_add_em = vlm_add_exact + vlm_added_wrong if vlm_added_emitted is None else vlm_added_emitted
    tp_ex = pri_exact if tp_exact is None else tp_exact
    return {
        "schema_version": replay_v2.SCHEMA_VERSION,
        "book_id": book_id,
        "strata": strata,
        "routing": {
            "total_pages": 100,
            "routed_pages_count": 30,
            "routed_page_fraction": 0.30,
        },
        "tiling": {"total_tiles": 90},
        "latency": {"whole_book_wall_s": 42.5},
        "baseline": {
            "counts": {
                "reference": refs,
                "scored_pages": scored_pages,
                "controls": controls,
                "exact": base_exact,
                "wrong": 0,
                "scored_emitted": base_exact,
                "duplicates": 0,
            },
            "exact": list(range(base_exact)),
        },
        "vision_strips": (
            {
                "counts": {
                    "reference": refs,
                    "scored_pages": scored_pages,
                    "controls": controls,
                    "exact": vs_exact,
                    "wrong": 0,
                    "scored_emitted": vs_exact,
                    "duplicates": 0,
                }
            }
            if vs_exact is not None
            else None
        ),
        "primary_single_pass": {
            "mode": "single_pass",
            "is_primary_gate": True,
            "preserved": False,
            "strict_box": True,
            "counts": {
                "reference": refs,
                "scored_pages": scored_pages,
                "controls": controls,
                "exact": pri_exact,
                "wrong": pri_wrong,
                "scored_emitted": pri_em,
                "duplicates": pri_dups,
            },
            "attribution": {
                "baseline_exact_count": base_exact,
                "baseline_preserved_count": base_pres,
                "baseline_lost_count": base_lost,
                "vlm_added_exact": vlm_add_exact,
                "vlm_added_emitted": vlm_add_em,
                "vlm_added_wrong": vlm_added_wrong,
                "vlm_added_wrong_rate": round(vlm_added_wrong / vlm_add_em, 6) if vlm_add_em > 0 else 0.0,
                "control_page_fp_count": control_fp,
            },
        },
        "two_pass_diagnostic": {
            "mode": "two_pass_diagnostic",
            "is_primary_gate": False,
            "preserved": True,
            "strict_box": True,
            "counts": {
                "reference": refs,
                "scored_pages": scored_pages,
                "controls": controls,
                "exact": tp_ex,
                "wrong": pri_wrong,
                "scored_emitted": tp_ex + pri_wrong,
                "duplicates": 0,
            },
            "attribution": {
                "baseline_exact_count": base_exact,
                "baseline_preserved_count": base_exact - tp_base_lost,
                "baseline_lost_count": tp_base_lost,
                "vlm_added_exact": max(0, tp_ex - (base_exact - tp_base_lost)),
                "vlm_added_emitted": max(0, tp_ex - (base_exact - tp_base_lost)) + vlm_added_wrong,
                "vlm_added_wrong": vlm_added_wrong,
                "vlm_added_wrong_rate": 0.0,
                "control_page_fp_count": control_fp,
            },
        },
        "memory": _make_memory() if memory is None else memory,
    }


def _passing_panel() -> list[dict]:
    # Total refs = 200 across 6 books (symbol, backmatter, numeric, 2-up/2-col, controls):
    #   Baseline exact = 100/200 (50.0%)
    #   Vision strips  = 134/200 (67.0%)
    #   Primary VLM    = 166/200 (83.0%) -> +33.0 pp vs Vision (>= +15), +16.0 pp vs Vision-strips (>= +5)
    #   Wrong overall  = 1/167 (0.60% <= 2%), VLM-added wrong = 1/67 (1.49% <= 2%), dups = 0, base_lost = 0
    return [
        _make_book_report(
            "sym_1", strata=["symbol"], refs=40, base_exact=10, vs_exact=20, pri_exact=34,
            pri_wrong=0, vlm_added_wrong=0,
        ),
        _make_book_report(
            "sym_2", strata=["symbol", "2-up/2-col"], refs=30, base_exact=12, vs_exact=18, pri_exact=25,
            pri_wrong=0, vlm_added_wrong=0,
        ),
        _make_book_report(
            "bm_1", strata=["backmatter"], refs=45, base_exact=24, vs_exact=30, pri_exact=37,
            pri_wrong=1, vlm_added_wrong=1,
        ),
        _make_book_report(
            "bm_2", strata=["backmatter", "2-up/2-col"], refs=35, base_exact=20, vs_exact=26, pri_exact=30,
            pri_wrong=0, vlm_added_wrong=0,
        ),
        _make_book_report(
            "num_1", strata=["numeric"], refs=50, base_exact=34, vs_exact=40, pri_exact=40,
            pri_wrong=0, vlm_added_wrong=0,
        ),
        _make_book_report(
            "ctrl_1", strata=["controls"], refs=0, scored_pages=10, controls=10,
            base_exact=0, vs_exact=0, pri_exact=0, pri_wrong=0, pri_emitted=0,
            vlm_added_wrong=0, vlm_added_emitted=0, control_fp=0,
        ),
    ]


class ManifestValidationTests(unittest.TestCase):
    def test_valid_manifest_and_rejection_of_tampered_fields(self):
        with tempfile.TemporaryDirectory() as td:
            mdir = Path(td) / "mlx-4bit"
            m = _write_valid_manifest(mdir)
            loaded = replay_v2.load_v2_model_manifest(mdir)
            self.assertEqual(loaded["revision"], m["revision"])
            self.assertEqual(loaded["coord_mode"], "qwen25_abs")
            self.assertEqual(loaded["patch_size"], 14)

            # Missing manifest
            with self.assertRaises(FileNotFoundError):
                replay_v2.load_v2_model_manifest(Path(td) / "missing")

            # Unpinned revision
            bad_rev = Path(td) / "bad_rev"
            _write_valid_manifest(bad_rev, revision="main")
            with self.assertRaises(ValueError):
                replay_v2.load_v2_model_manifest(bad_rev)

            # Invalid coord_mode
            bad_mode = Path(td) / "bad_mode"
            _write_valid_manifest(bad_mode, coord_mode="legacy_norm1000")
            with self.assertRaises(ValueError):
                replay_v2.load_v2_model_manifest(bad_mode)

            # Non-bool enable_thinking
            bad_think = Path(td) / "bad_think"
            _write_valid_manifest(bad_think, enable_thinking="false")
            with self.assertRaises(ValueError):
                replay_v2.load_v2_model_manifest(bad_think)

            # Mismatched expected setting
            with self.assertRaises(ValueError):
                replay_v2.load_v2_model_manifest(mdir, expected={"max_pixels": 420_000})

    def test_conversion_meta_and_preprocessor_config_cross_verification(self):
        with tempfile.TemporaryDirectory() as td:
            mdir = Path(td) / "qwen3-mlx-8bit"
            _write_valid_manifest(
                mdir,
                model_id="Qwen/Qwen3-VL-4B-Instruct",
                revision="ebb281ec70b05090aa6165b016eac8ec08e71b17",
                coord_mode="qwen3_norm1000",
                patch_size=16,
                lora_scope="llm_only",
                mlx_bits=8,
            )
            conv_meta = {
                "merge_mode": "direct_mlx",
                "base_model": "Qwen/Qwen3-VL-4B-Instruct",
                "revision": "ebb281ec70b05090aa6165b016eac8ec08e71b17",
                "bits": 8,
                "q_group_size": 64,
                "q_mode": "affine",
                "merged_lora_tensors": 252,
                "coord_mode": "qwen3_norm1000",
                "patch_size": 16,
                "min_pixels": common.V2_MIN_PIXELS,
                "max_pixels": common.V2_MAX_PIXELS,
                "enable_thinking": False,
                "disk_bytes": 5_119_219_748,
                "disk_gb": 5.1192,
                "disk_gib": 4.7676,
            }
            (mdir / "conversion_meta.json").write_text(json.dumps(conv_meta), encoding="utf-8")
            (mdir / "preprocessor_config.json").write_text(
                json.dumps(
                    {
                        "patch_size": 16,
                        "min_pixels": common.V2_MIN_PIXELS,
                        "max_pixels": common.V2_MAX_PIXELS,
                        "size": {"shortest_edge": common.V2_MIN_PIXELS, "longest_edge": common.V2_MAX_PIXELS},
                    }
                ),
                encoding="utf-8",
            )
            loaded = replay_v2.load_v2_model_manifest(mdir)
            self.assertEqual(loaded["coord_mode"], "qwen3_norm1000")
            self.assertEqual(loaded["patch_size"], 16)
            self.assertEqual(loaded["mlx_bits"], 8)
            self.assertEqual(loaded["conversion_meta"]["merge_mode"], "direct_mlx")
            self.assertEqual(loaded["conversion_meta"]["disk_bytes"], 5_119_219_748)

            # Tampered conversion_meta.json patch_size must fail loudly.
            (mdir / "conversion_meta.json").write_text(json.dumps(conv_meta | {"patch_size": 14}), encoding="utf-8")
            with self.assertRaises(ValueError):
                replay_v2.load_v2_model_manifest(mdir)

            # Restore conversion_meta, tamper preprocessor_config.json patch_size -> must fail loudly.
            (mdir / "conversion_meta.json").write_text(json.dumps(conv_meta), encoding="utf-8")
            (mdir / "preprocessor_config.json").write_text(
                json.dumps({"patch_size": 14, "min_pixels": common.V2_MIN_PIXELS, "max_pixels": common.V2_MAX_PIXELS}),
                encoding="utf-8",
            )
            with self.assertRaises(ValueError):
                replay_v2.load_v2_model_manifest(mdir)


class MlxTileRunnerQwen3Tests(unittest.TestCase):
    def test_qwen3_runner_cache_scope_image_token_id_and_clear_cache(self):
        import types
        from unittest import mock

        cache_limit_calls: list[int] = []
        clear_cache_calls = {"n": 0}
        prepare_kwargs_seen: list[dict] = []

        fake_mx = types.ModuleType("mlx.core")

        def _set_cache_limit(val):
            prev = cache_limit_calls[-1] if cache_limit_calls else 999_999_999
            cache_limit_calls.append(int(val))
            return prev

        fake_mx.set_cache_limit = _set_cache_limit
        fake_mx.get_peak_memory = lambda: 6_250_000_000
        fake_mx.synchronize = lambda: None
        fake_mx.clear_cache = lambda: clear_cache_calls.__setitem__("n", clear_cache_calls["n"] + 1)

        fake_mlx = types.ModuleType("mlx")
        fake_mlx.core = fake_mx

        class _FakeTok:
            all_special_tokens = ("<|im_end|>",)

            def decode(self, ids, skip_special_tokens=True):
                return "[]" if skip_special_tokens else "[]<|im_end|>"

        class _FakeIP:
            min_pixels = 0
            max_pixels = 0
            size = {"shortest_edge": 0, "longest_edge": 0}

        class _FakeProc:
            tokenizer = _FakeTok()
            image_processor = _FakeIP()

        class _FakeVcfg:
            patch_size = 16

        class _FakeCfg:
            model_type = "qwen3_vl"
            vision_config = _FakeVcfg()
            image_token_index = None
            image_token_id = 151655

        class _FakeModel:
            config = _FakeCfg()

        class _FakeIds:
            size = 420

        class _FakePart:
            is_draft = False
            text = "[]"
            finish_reason = "stop"
            generation_tokens = 2
            token_ids = [10, 20]

        fake_mlx_vlm = types.ModuleType("mlx_vlm")
        fake_mlx_vlm.load = lambda *_a, **_kw: (_FakeModel(), _FakeProc())
        fake_mlx_vlm.stream_generate = lambda *_a, **_kw: iter([_FakePart()])

        fake_utils = types.ModuleType("mlx_vlm.utils")

        def _fake_prepare_inputs(_proc, **kw):
            prepare_kwargs_seen.append(dict(kw))
            return {
                "input_ids": _FakeIds(),
                "attention_mask": None,
                "image_grid_thw": [[1, 20, 40]],
            }

        fake_utils.prepare_inputs = _fake_prepare_inputs

        fake_prompt = types.ModuleType("mlx_vlm.prompt_utils")
        fake_prompt.apply_chat_template = lambda *_a, **_kw: "qwen3-prompt"

        fake_store = types.ModuleType("model_store")
        fake_store.use = lambda: None

        with tempfile.TemporaryDirectory() as td:
            mdir = Path(td) / "q3-8bit"
            manifest = _write_valid_manifest(
                mdir,
                model_id="Qwen/Qwen3-VL-4B-Instruct",
                revision="ebb281ec70b05090aa6165b016eac8ec08e71b17",
                coord_mode="qwen3_norm1000",
                patch_size=16,
                lora_scope="llm_only",
            )
            fake_modules = {
                "mlx": fake_mlx,
                "mlx.core": fake_mx,
                "mlx_vlm": fake_mlx_vlm,
                "mlx_vlm.utils": fake_utils,
                "mlx_vlm.prompt_utils": fake_prompt,
                "model_store": fake_store,
            }
            with mock.patch.dict(sys.modules, fake_modules):
                img = Image.new("RGB", (640, 320), color=(255, 255, 255))
                with replay_v2.MlxTileRunner(mdir, manifest, clear_cache_interval=2) as runner:
                    out1 = runner.infer_tile(img)
                    out2 = runner.infer_tile(img)
                    self.assertEqual(out1["image_grid_thw"], [1, 20, 40])
                    self.assertEqual(out1["proc_size"], [640, 320])
                    self.assertEqual(out1["raw_text"], "[]")
                    self.assertEqual(out1["raw_with_special_tokens"], "[]<|im_end|>")
                    self.assertEqual(out2["peak_mlx_bytes"], 6_250_000_000)
                    # Qwen3-VL image_token_id fallback must be forwarded to prepare_inputs
                    self.assertEqual(prepare_kwargs_seen[0]["image_token_index"], 151655)
                    # Periodic clear_cache fired on tile 2
                    self.assertEqual(clear_cache_calls["n"], 1)
                    self.assertEqual(cache_limit_calls[0], mlx_eval.MLX_CACHE_LIMIT_BYTES)
                # Context manager exit restores original cache limit and clears cache once more!
                self.assertEqual(cache_limit_calls[-1], 999_999_999)
                self.assertEqual(clear_cache_calls["n"], 2)


class MergeVlmMarkersTests(unittest.TestCase):
    def test_evidence_inversion_across_rotations_and_offset_cropboxes(self):
        # Test 0, 90, 180, 270 degree rotations with non-zero (and negative) CropBox origins!
        transforms = [
            ("rot0_offset", [400.0, 0.0, 0.0, -600.0, 15.0, 625.0]),
            ("rot90_offset", [0.0, 620.0, 410.0, 0.0, 13.0, 21.0]),
            ("rot180_neg", [-450.0, 0.0, 0.0, 650.0, 440.0, -20.0]),
            ("rot270_offset", [0.0, -580.0, -390.0, 0.0, 410.0, 600.0]),
        ]
        ev_true = [0.42, 0.31, 0.44, 0.325]
        for name, to_pdf in transforms:
            with self.subTest(transform=name):
                pdf_box = exact_replay.transformed(ev_true, to_pdf)
                evidence = {
                    "pages": [
                        {
                            "index": 0,
                            "transform": to_pdf,
                            "rules": [],
                            "lines": [{"text": "Body line", "box": {"x": 0.1, "y": 0.30, "w": 0.8, "h": 0.03}}],
                            "markers": [],
                            "raised_labels": [],
                        }
                    ],
                    "unread": [],
                }
                merged, rep = replay_v2.merge_vlm_markers_with_report(
                    evidence, {0: [{"label": "14", "pdf_box": pdf_box}]}
                )
                self.assertEqual(rep["counts"]["added"], 1)
                self.assertEqual(len(evidence["pages"][0]["markers"]), 0)  # original not mutated
                added = merged["pages"][0]["markers"][0]
                self.assertEqual(added["label"], "14")
                got_ev = exact_replay.xyxy(added["box"])
                for a, b in zip(got_ev, ev_true):
                    self.assertAlmostEqual(a, b, places=9)
                reprojected_pdf = exact_replay.transformed(got_ev, to_pdf)
                for a, b in zip(reprojected_pdf, pdf_box):
                    self.assertAlmostEqual(a, b, places=9)

    def test_scan_box_through_non_unit_frame(self):
        to_pdf = [500.0, 0.0, 0.0, -700.0, 0.0, 700.0]
        frame = [0.1, 0.05, 0.9, 0.95]
        scan_box = [0.50, 0.30, 0.515, 0.312]
        expected_ev = [
            0.1 + 0.50 * 0.8,
            0.05 + 0.30 * 0.9,
            0.1 + 0.515 * 0.8,
            0.05 + 0.312 * 0.9,
        ]
        evidence = {
            "pages": [
                {
                    "index": 0,
                    "transform": to_pdf,
                    "rules": [],
                    "lines": [{"text": "Body text", "box": {"x": 0.1, "y": 0.30, "w": 0.8, "h": 0.04}}],
                    "markers": [],
                    "raised_labels": [],
                }
            ],
            "unread": [],
        }
        merged = replay_v2.merge_vlm_markers_into_evidence(
            evidence,
            {0: [{"label": "*", "scan_box": scan_box}]},
            frames={0: (frame, 0)},
        )
        got_ev = exact_replay.xyxy(merged["pages"][0]["markers"][0]["box"])
        for a, b in zip(got_ev, expected_ev):
            self.assertAlmostEqual(a, b, places=9)

    def test_non_overlap_with_baseline_and_conflicting_label_abstention(self):
        to_pdf = [500.0, 0.0, 0.0, -700.0, 0.0, 700.0]
        base_marker = {"label": "1", "box": {"x": 0.20, "y": 0.20, "w": 0.015, "h": 0.012}}
        evidence = {
            "pages": [
                {
                    "index": 0,
                    "transform": to_pdf,
                    "rules": [],
                    "lines": [
                        {"text": "First body line with markers.", "box": {"x": 0.10, "y": 0.20, "w": 0.80, "h": 0.02}},
                        {"text": "Second body line with markers.", "box": {"x": 0.10, "y": 0.30, "w": 0.80, "h": 0.02}},
                    ],
                    "markers": [base_marker],
                    "raised_labels": [],
                }
            ],
            "unread": [],
        }
        cands = [
            # Overlaps baseline marker with same label -> skipped_baseline_overlap
            {"label": "1", "box": {"x": 0.205, "y": 0.20, "w": 0.015, "h": 0.012}},
            # Overlaps baseline marker with DIFFERENT label -> skipped_baseline_conflict (baseline kept!)
            {"label": "7", "box": {"x": 0.202, "y": 0.201, "w": 0.015, "h": 0.012}},
            # Two VLM candidates overlapping with CONFLICTING labels ("3" vs "8") -> BOTH abstained!
            {"label": "3", "box": {"x": 0.40, "y": 0.20, "w": 0.015, "h": 0.012}},
            {"label": "8", "box": {"x": 0.405, "y": 0.20, "w": 0.015, "h": 0.012}},
            # Two VLM candidates overlapping with SAME label ("2") -> keep one, skip duplicate
            {"label": "2", "box": {"x": 0.60, "y": 0.20, "w": 0.015, "h": 0.012}},
            {"label": "2", "box": {"x": 0.604, "y": 0.20, "w": 0.015, "h": 0.012}},
            # Oversized candidate (25x10 pt > 18x14 pt) -> skipped_oversized
            {"label": "4", "box": {"x": 0.20, "y": 0.30, "w": 0.05, "h": 0.014}},
            # Off-line margin noise -> skipped_off_host_line
            {"label": "5", "box": {"x": 0.50, "y": 0.80, "w": 0.015, "h": 0.012}},
            # Clean valid new marker on line 2 -> accepted!
            {"label": "†", "box": {"x": 0.30, "y": 0.30, "w": 0.014, "h": 0.012}},
        ]
        merged, rep = replay_v2.merge_vlm_markers_with_report(evidence, {0: cands})
        labels = [m["label"] for m in merged["pages"][0]["markers"]]
        self.assertEqual(labels, ["1", "2", "†"])
        self.assertEqual(rep["counts"]["added"], 2)
        self.assertEqual(rep["counts"]["skipped_baseline_overlap"], 1)
        self.assertEqual(rep["counts"]["skipped_baseline_conflict"], 1)
        self.assertEqual(rep["counts"]["skipped_vlm_conflict"], 2)
        self.assertEqual(rep["counts"]["skipped_vlm_overlap"], 1)
        self.assertEqual(rep["counts"]["skipped_oversized"], 1)
        self.assertEqual(rep["counts"]["skipped_off_host_line"], 1)

    def test_baseline_links_protects_linked_markers_while_replacing_unlinked_misreads(self):
        to_pdf = [500.0, 0.0, 0.0, -700.0, 0.0, 700.0]
        # 3 baseline markers on page 0:
        #   m0: "1" (LINKED in baseline!) -> MUST stay protected even when VLM proposes "7" there.
        #   m1: "41" (UNLINKED Vision misread of "43"!) -> VLM proposes "43" -> REPLACED cleanly!
        #   m2: "9" (UNLINKED Vision misread!) -> TWO conflicting VLM cands ("59" vs "69") -> BOTH abstain, m2 kept!
        m0 = {"label": "1", "box": {"x": 0.20, "y": 0.20, "w": 0.015, "h": 0.012}}
        m1 = {"label": "41", "box": {"x": 0.45, "y": 0.20, "w": 0.015, "h": 0.012}}
        m2 = {"label": "9", "box": {"x": 0.70, "y": 0.20, "w": 0.015, "h": 0.012}}
        evidence = {
            "pages": [
                {
                    "index": 0,
                    "transform": to_pdf,
                    "rules": [],
                    "lines": [{"text": "Body line with three markers.", "box": {"x": 0.10, "y": 0.20, "w": 0.80, "h": 0.02}}],
                    "markers": [m0, m1, m2],
                    "raised_labels": [],
                }
            ],
            "unread": [],
        }
        linked_rect_pdf = exact_replay.transformed(exact_replay.xyxy(m0["box"]), to_pdf)
        baseline_links = [{"page": 0, "target": 2, "rect": linked_rect_pdf, "point": [10.0, 100.0]}]
        cands = [
            {"label": "7", "box": {"x": 0.202, "y": 0.20, "w": 0.015, "h": 0.012}},   # collides with LINKED m0 -> skip!
            {"label": "43", "box": {"x": 0.451, "y": 0.20, "w": 0.015, "h": 0.012}},  # replaces UNLINKED m1!
            {"label": "59", "box": {"x": 0.701, "y": 0.20, "w": 0.015, "h": 0.012}},  # conflicts with "69" -> abstain!
            {"label": "69", "box": {"x": 0.702, "y": 0.20, "w": 0.015, "h": 0.012}},  # conflicts with "59" -> abstain!
        ]
        merged, rep = replay_v2.merge_vlm_markers_with_report(
            evidence, {0: cands}, baseline_links=baseline_links
        )
        self.assertEqual([m["label"] for m in merged["pages"][0]["markers"]], ["1", "43", "9"])
        self.assertEqual(rep["counts"]["skipped_baseline_conflict"], 1)
        self.assertEqual(rep["counts"]["replaced_unlinked_baseline_conflict"], 1)
        self.assertEqual(rep["counts"]["skipped_vlm_conflict"], 2)
        self.assertEqual(rep["counts"]["added"], 1)

    def test_deterministic_reading_order_single_and_two_column(self):
        to_pdf = [500.0, 0.0, 0.0, -700.0, 0.0, 700.0]
        # 2-column layout (gutter around x=0.5): left col x in [0.05, 0.42], right col x in [0.58, 0.95]
        lines = [
            {"text": "Left column line one text", "box": {"x": 0.05, "y": 0.20, "w": 0.37, "h": 0.02}},
            {"text": "Left column line two text", "box": {"x": 0.05, "y": 0.26, "w": 0.37, "h": 0.02}},
            {"text": "Left column line three text", "box": {"x": 0.05, "y": 0.32, "w": 0.37, "h": 0.02}},
            {"text": "Right column line one text", "box": {"x": 0.58, "y": 0.20, "w": 0.37, "h": 0.02}},
            {"text": "Right column line two text", "box": {"x": 0.58, "y": 0.26, "w": 0.37, "h": 0.02}},
            {"text": "Right column line three text", "box": {"x": 0.58, "y": 0.32, "w": 0.37, "h": 0.02}},
        ]
        evidence = {
            "pages": [
                {
                    "index": 0,
                    "transform": to_pdf,
                    "rules": [],
                    "lines": lines,
                    "markers": [
                        # Baseline has marker "2" on left col line 1 right side (slightly higher y than "1")
                        {"label": "2", "box": {"x": 0.35, "y": 0.194, "w": 0.012, "h": 0.010}},
                    ],
                    "raised_labels": [],
                }
            ],
            "unread": [],
        }
        cands_fwd = [
            {"label": "5", "box": {"x": 0.70, "y": 0.26, "w": 0.012, "h": 0.010}},  # right col line 2
            {"label": "4", "box": {"x": 0.65, "y": 0.20, "w": 0.012, "h": 0.010}},  # right col line 1
            {"label": "3", "box": {"x": 0.15, "y": 0.26, "w": 0.012, "h": 0.010}},  # left col line 2
            # Left col line 1 left side (slightly LOWER y than baseline "2", MUST still precede "2"!)
            {"label": "1", "box": {"x": 0.12, "y": 0.202, "w": 0.012, "h": 0.010}},
        ]
        merged_fwd = replay_v2.merge_vlm_markers_into_evidence(evidence, {0: cands_fwd})
        merged_rev = replay_v2.merge_vlm_markers_into_evidence(evidence, {0: list(reversed(cands_fwd))})
        self.assertEqual([m["label"] for m in merged_fwd["pages"][0]["markers"]], ["1", "2", "3", "4", "5"])
        self.assertEqual(merged_fwd["pages"][0]["markers"], merged_rev["pages"][0]["markers"])


class SinglePassVsTwoPassAttributionTests(unittest.TestCase):
    pages = [{"bounds": [0, 0, 300, 400], "rotation": 0, "occupied": []} for _ in range(3)]
    ref0 = {"page": 0, "label": "1", "glyph": [56, 230, 60, 234], "target": 2, "note": [16, 145, 22, 152]}
    ref1 = {"page": 0, "label": "2", "glyph": [156, 230, 160, 234], "target": 2, "note": [16, 120, 22, 127]}
    reference = {"scored_pages": [0, 1], "references": [ref0, ref1]}

    def _make_fake_pdf(self):
        pages = self.pages

        class _FakePDF:
            def __init__(self):
                self.pages = pages

            def write_scratch(self, links, path):
                path.write_bytes(b"%PDF-1.4\n")
                return [
                    {
                        "page": l["page"],
                        "target": l["target"],
                        "rect": list(l["rect"]),
                        "point": list(l["point"]),
                    }
                    for l in links
                ]

        return _FakePDF()

    def _make_stub_matcher(self, directory: Path) -> Path:
        """Executable stub matcher emitting links directly from evidence markers for testing replay()."""
        script = directory / "stub_matcher.py"
        script.write_text(
            "#!/usr/bin/env python3\n"
            "import json, sys\n"
            "ev = json.loads(open(sys.argv[1]).read())\n"
            "note_by_label = {\n"
            "  '1': {'x': 16.0, 'y': 145.0, 'w': 6.0, 'h': 7.0},\n"
            "  '2': {'x': 16.0, 'y': 120.0, 'w': 6.0, 'h': 7.0},\n"
            "  '9': {'x': 16.0, 'y': 145.0, 'w': 6.0, 'h': 7.0},\n"
            "}\n"
            "links = []\n"
            "for p in ev['pages']:\n"
            "  a, b, c, d, tx, ty = p['transform']\n"
            "  for m in p['markers']:\n"
            "    lbl = m['label']\n"
            "    if lbl not in note_by_label: continue\n"
            "    bx = m['box']\n"
            "    x0, y0, x1, y1 = bx['x'], bx['y'], bx['x'] + bx['w'], bx['y'] + bx['h']\n"
            "    pts = [(a*x + c*y + tx, b*x + d*y + ty) for x in (x0, x1) for y in (y0, y1)]\n"
            "    xs, ys = [q[0] for q in pts], [q[1] for q in pts]\n"
            "    links.append({\n"
            "      'source': p['index'], 'target': 2,\n"
            "      'marker_pdf': {'x': min(xs), 'y': min(ys), 'w': max(xs)-min(xs), 'h': max(ys)-min(ys)},\n"
            "      'note_pdf': note_by_label[lbl],\n"
            "    })\n"
            "open(sys.argv[2], 'w').write(json.dumps({'coordinate_space': 'pdf_points', 'links': links}))\n",
            encoding="utf-8",
        )
        script.chmod(script.stat().st_mode | stat.S_IEXEC)
        return script

    def test_single_pass_exposes_baseline_regression_while_two_pass_masks_it(self):
        to_pdf = [300.0, 0.0, 0.0, -400.0, 0.0, 400.0]
        base_m = {"label": "1", "box": exact_replay.xywh(replay_v2.pdf_box_to_evidence(self.ref0["glyph"], to_pdf))}
        # VLM adds: (1) noisy FP "9" 1 pt beside ref0 (touches ref0's padded 10x10 clickable box -> mutual veto!)
        #           (2) valid new marker "2" on ref1
        #           (3) false positive "9" on control page 1 (source_miss -> vlm_added_wrong!)
        colliding_fp_pdf = [61.0, 230.0, 65.0, 234.0]
        ctrl_fp_pdf = [100.0, 200.0, 104.0, 204.0]

        base_ev = {
            "pages": [
                {"index": 0, "transform": to_pdf, "rules": [], "lines": [], "markers": [base_m], "raised_labels": []},
                {"index": 1, "transform": to_pdf, "rules": [], "lines": [], "markers": [], "raised_labels": []},
                {"index": 2, "transform": to_pdf, "rules": [], "lines": [], "markers": [], "raised_labels": []},
            ],
            "unread": [],
        }
        merged_ev = replay_v2.merge_vlm_markers_into_evidence(
            base_ev,
            {
                0: [
                    {"label": "9", "pdf_box": colliding_fp_pdf},
                    {"label": "2", "pdf_box": self.ref1["glyph"]},
                ],
                1: [{"label": "9", "pdf_box": ctrl_fp_pdf}],
            },
            require_host_line=False,
        )

        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            matcher = self._make_stub_matcher(td_p)
            pdf = self._make_fake_pdf()

            base_rep = exact_replay.replay(
                matcher, base_ev, td_p / "base", pdf, self.reference, preserved=(), reopen=True, strict_box=True
            )
            single_rep = exact_replay.replay(
                matcher, merged_ev, td_p / "single", pdf, self.reference, preserved=(), reopen=True, strict_box=True
            )
            two_rep = exact_replay.replay(
                matcher,
                merged_ev,
                td_p / "two",
                pdf,
                self.reference,
                preserved=base_rep["links"],
                reopen=True,
                strict_box=True,
            )

            single_attr = replay_v2.compute_replay_attribution(base_rep, single_rep, reference=self.reference)
            two_attr = replay_v2.compute_replay_attribution(base_rep, two_rep, reference=self.reference)

            # Baseline got ref 0 exact.
            self.assertEqual(base_rep["counts"]["exact"], 1)
            # Single-pass EXPOSED the mutual-veto collision on ref 0!
            self.assertEqual(single_rep["counts"]["exact"], 1)  # only ref1 survived
            self.assertEqual(single_attr["baseline_preserved_count"], 0)
            self.assertEqual(single_attr["baseline_lost_count"], 1)
            self.assertEqual(single_attr["baseline_lost_ref_indices"], [0])
            self.assertEqual(single_attr["vlm_added_exact"], 1)
            self.assertEqual(single_attr["vlm_added_emitted"], 2)  # ref1 exact + control-page FP
            self.assertEqual(single_attr["vlm_added_wrong"], 1)
            self.assertAlmostEqual(single_attr["vlm_added_wrong_rate"], 0.5)
            self.assertEqual(single_attr["control_page_fp_count"], 1)

            # Two-pass diagnostic masked the baseline collision (preserved ref 0 -> exact=2, lost=0).
            self.assertEqual(two_rep["counts"]["exact"], 2)
            self.assertEqual(two_attr["baseline_preserved_count"], 1)
            self.assertEqual(two_attr["baseline_lost_count"], 0)
            self.assertEqual(two_attr["vlm_added_exact"], 1)
            self.assertEqual(two_attr["vlm_added_wrong"], 1)


class AggregatePanelReplayTests(unittest.TestCase):
    def test_passing_panel_meets_all_acceptance_gates(self):
        panel = _passing_panel()
        summary = replay_v2.aggregate_panel_replay(panel, bootstrap_iters=200)
        self.assertTrue(summary["acceptance_passed"], msg=f"Unexpected failures: {summary['failure_reasons']}")
        self.assertEqual(summary["failure_reasons"], [])
        self.assertEqual(summary["total_books"], 6)
        self.assertEqual(summary["total_references"], 200)
        self.assertAlmostEqual(summary["primary_single_pass"]["micro_exact_rate"], 166 / 200, places=6)
        self.assertAlmostEqual(summary["baseline"]["micro_exact_rate"], 100 / 200, places=6)
        self.assertAlmostEqual(summary["vision_strips"]["micro_exact_rate"], 134 / 200, places=6)
        self.assertAlmostEqual(summary["primary_single_pass"]["gain_vs_vision_pp"], 33.0, places=3)
        self.assertAlmostEqual(summary["primary_single_pass"]["gain_vs_vision_strips_pp"], 16.0, places=3)
        self.assertIsNotNone(summary["primary_single_pass"]["macro_exact_rate"])
        self.assertEqual(summary["primary_single_pass"]["duplicates"], 0)
        self.assertEqual(summary["primary_single_pass"]["baseline_lost_count"], 0)
        self.assertIsNotNone(summary["diagnostic_two_pass"])
        self.assertFalse(summary["diagnostic_two_pass"]["is_primary_gate"])
        # Stratum breakdown covers all 5 canonical buckets
        for st in replay_v2.CANONICAL_STRATA:
            self.assertIn(st, summary["strata"])
        self.assertGreater(summary["strata"]["symbol"]["gain_vs_vision_pp"], 0.0)
        self.assertGreater(summary["strata"]["backmatter"]["gain_vs_vision_pp"], 0.0)
        self.assertIsNotNone(summary["bootstrap_95ci"]["primary_exact_rate_ci95"])
        self.assertIsNotNone(summary["bootstrap_95ci"]["gain_vs_vision_pp_ci95"])
        self.assertIsNotNone(summary["bootstrap_95ci"]["gain_vs_vision_strips_pp_ci95"])

    def test_fails_on_every_single_acceptance_gate_violation(self):
        def _mutated_panel(mutator):
            books = _passing_panel()
            mutator(books)
            return replay_v2.aggregate_panel_replay(books, bootstrap_iters=50)

        cases = [
            (
                "exact_coverage_ge_75",
                lambda bs: (
                    bs[0]["primary_single_pass"]["counts"].update(exact=15, scored_emitted=15),
                    bs[2]["primary_single_pass"]["counts"].update(exact=25, scored_emitted=26),
                    bs[4]["primary_single_pass"]["counts"].update(exact=35, scored_emitted=35),
                ),
            ),
            (
                "gain_vs_vision_ge_15pp",
                lambda bs: (
                    bs[0]["baseline"]["counts"].update(exact=30),
                    bs[1]["baseline"]["counts"].update(exact=22),
                    bs[2]["baseline"]["counts"].update(exact=34),
                    bs[3]["baseline"]["counts"].update(exact=28),
                    bs[4]["baseline"]["counts"].update(exact=38),
                ),
            ),
            (
                "gain_vs_vision_strips_ge_5pp",
                lambda bs: (
                    bs[0]["vision_strips"]["counts"].update(exact=33),
                    bs[1]["vision_strips"]["counts"].update(exact=25),
                    bs[2]["vision_strips"]["counts"].update(exact=35),
                    bs[3]["vision_strips"]["counts"].update(exact=29),
                    bs[4]["vision_strips"]["counts"].update(exact=39),
                ),
            ),
            (
                "zero_duplicates",
                lambda bs: bs[0]["primary_single_pass"]["counts"].update(duplicates=1),
            ),
            (
                "overall_wrong_rate_le_2pct",
                lambda bs: (
                    # 4 wrong out of 170 emitted = 2.35% > 2.0%
                    bs[5]["primary_single_pass"]["counts"].update(wrong=3, scored_emitted=3),
                    bs[5]["primary_single_pass"]["attribution"].update(
                        vlm_added_emitted=3, vlm_added_wrong=3, control_page_fp_count=3
                    ),
                ),
            ),
            (
                "vlm_added_wrong_rate_le_2pct",
                lambda bs: (
                    # Overall wrong = 2/168 = 1.19% (<= 2%), BUT VLM-added wrong = 2/68 = 2.94% (> 2%)!
                    bs[2]["primary_single_pass"]["counts"].update(wrong=2, scored_emitted=39),
                    bs[2]["primary_single_pass"]["attribution"].update(vlm_added_wrong=2, vlm_added_emitted=15),
                ),
            ),
            (
                "baseline_exact_preserved",
                lambda bs: (
                    # Single-pass lost 1 baseline link even though two_pass_diagnostic has lost=0!
                    bs[0]["primary_single_pass"]["attribution"].update(
                        baseline_preserved_count=9, baseline_lost_count=1
                    ),
                ),
            ),
            (
                "symbol_stratum_gain",
                lambda bs: (
                    # Symbol stratum has 0 gain over Vision (primary == baseline on both symbol books)
                    bs[0]["baseline"]["counts"].update(exact=34),
                    bs[1]["baseline"]["counts"].update(exact=25),
                ),
            ),
            (
                "backmatter_stratum_gain",
                lambda bs: (
                    # Backmatter stratum has 0 gain over Vision
                    bs[2]["baseline"]["counts"].update(exact=37),
                    bs[3]["baseline"]["counts"].update(exact=30),
                ),
            ),
            (
                "memory_within_10gb",
                lambda bs: bs[0].update(memory=_make_memory(peak_gb=10.2)),
            ),
            (
                "no_sustained_swap_growth",
                lambda bs: bs[0].update(memory=_make_memory(swap_delta=400 * 1024**2)),
            ),
        ]

        for expected_gate, mutator in cases:
            with self.subTest(violated_gate=expected_gate):
                res = _mutated_panel(mutator)
                self.assertFalse(res["acceptance_passed"], msg=f"Gate {expected_gate} unexpectedly passed!")
                self.assertFalse(res["gates"][expected_gate]["passed"])
                self.assertTrue(
                    any(r.startswith(expected_gate + ":") for r in res["failure_reasons"]),
                    msg=f"Missing failure reason for {expected_gate}: {res['failure_reasons']}",
                )

        # Also verify gradual multi-book sustained swap growth fails even if each book's local delta is 100 MiB.
        books = _passing_panel()
        base_sw = 100 * 1024**2
        for i, b in enumerate(books):
            b["memory"] = _make_memory(
                swap_start=base_sw + i * 100 * 1024**2,
                swap_delta=100 * 1024**2,
                swap_end=base_sw + (i + 1) * 100 * 1024**2,
            )
        grad = replay_v2.aggregate_panel_replay(books, bootstrap_iters=20)
        self.assertFalse(grad["acceptance_passed"])
        self.assertFalse(grad["gates"]["no_sustained_swap_growth"]["passed"])

        # Missing vision_strips fails by default when require_vision_strips=True.
        no_vs = _passing_panel()
        no_vs[0]["vision_strips"] = None
        res_no_vs = replay_v2.aggregate_panel_replay(no_vs, bootstrap_iters=20)
        self.assertFalse(res_no_vs["acceptance_passed"])
        self.assertFalse(res_no_vs["gates"]["gain_vs_vision_strips_ge_5pp"]["passed"])

        # Empty panel fails cleanly.
        empty = replay_v2.aggregate_panel_replay([])
        self.assertFalse(empty["acceptance_passed"])


class EndToEndStubbedWholeBookV2Tests(unittest.TestCase):
    def test_end_to_end_stage1_tiling_crop_mlx_ink_dedupe_and_exact_replay(self):
        # Synthetic 4-page book (360 x 540 pt -> 1500 x 2250 px at 300 DPI):
        #   Page 0: footnote page (has footnote rule + lower anchor) -> routed by Stage-1!
        #           Baseline has marker "1"; VLM recovers symbol "*" on body line 2!
        #   Page 1: clean control page (no cues) -> NOT routed by Stage-1 (0 tiles)!
        #   Page 2: footnote page (has footnote rule + lower anchor) -> routed by Stage-1!
        #           VLM finds marker "2" in an overlap region seen by TWO tiles (tests dedupe_tile_predictions!),
        #           PLUS hallucinates "9" on blank white paper (dropped by verify_and_tighten_ink_box -> ink_missing),
        #           PLUS hallucinates oversized "8" (dropped -> oversized)!
        #   Page 3: backmatter / destination page with note anchors.
        w_pt, h_pt = 360.0, 540.0
        to_pdf = [w_pt, 0.0, 0.0, -h_pt, 0.0, h_pt]
        scan_w, scan_h = int(round(w_pt * 300.0 / 72.0)), int(round(h_pt * 300.0 / 72.0))  # 1500 x 2250

        def _make_body_lines(n_lines: int = 18) -> list[dict]:
            lines = []
            for k in range(n_lines):
                y0 = 0.08 + k * 0.035
                lines.append(
                    {
                        "text": f"Sample archival body line number {k + 1} with prose.",
                        "box": {"x": 0.10, "y": y0, "w": 0.80, "h": 0.020},
                    }
                )
            return lines

        # Ground-truth markers in scan pixel coords (drawn as dark ink glyphs ~18x22 px = 4.3x5.3 pt at 300 DPI):
        # Page 0:
        #   "1" (already in baseline): scan px [400, 260, 418, 282] (on body line 1, y ~ 0.115)
        #   "*" (missed by baseline, recovered by VLM): scan px [700, 340, 718, 362] (on body line 2, y ~ 0.151)
        # Page 2:
        #   "2" (missed by baseline, placed inside vertical overlap between tile 0 and tile 1!):
        #       We'll inspect plan_2d_tiles dynamically in the stub renderer to draw real ink at the exact overlap!
        p0_m1_scan = [400.0, 260.0, 418.0, 282.0]
        p0_star_scan = [700.0, 340.0, 718.0, 362.0]

        def _scan_px_to_ev(sbox):
            return [sbox[0] / scan_w, sbox[1] / scan_h, sbox[2] / scan_w, sbox[3] / scan_h]

        def _scan_px_to_pdf(sbox):
            return exact_replay.transformed(_scan_px_to_ev(sbox), to_pdf)

        p0_lines = _make_body_lines(18) + [
            {"text": "1 First footnote entry on page zero.", "box": {"x": 0.10, "y": 0.78, "w": 0.75, "h": 0.014}},
            {"text": "* Symbol footnote entry on page zero.", "box": {"x": 0.10, "y": 0.82, "w": 0.75, "h": 0.014}},
        ]
        p1_lines = _make_body_lines(12)  # clean control page, NO footnote cues!
        p2_lines = _make_body_lines(18) + [
            {"text": "2 Second footnote entry on page two.", "box": {"x": 0.10, "y": 0.78, "w": 0.75, "h": 0.014}},
        ]
        p3_lines = [
            {"text": "Destination notes anchor page.", "box": {"x": 0.10, "y": 0.20, "w": 0.75, "h": 0.020}},
        ]

        evidence = {
            "pages": [
                {
                    "index": 0,
                    "transform": to_pdf,
                    "rules": [0.75],
                    "lines": p0_lines,
                    "markers": [{"label": "1", "box": exact_replay.xywh(_scan_px_to_ev(p0_m1_scan))}],
                    "raised_labels": [],
                },
                {
                    "index": 1,
                    "transform": to_pdf,
                    "rules": [],
                    "lines": p1_lines,
                    "markers": [],
                    "raised_labels": [],
                },
                {
                    "index": 2,
                    "transform": to_pdf,
                    "rules": [0.75],
                    "lines": p2_lines,
                    "markers": [],
                    "raised_labels": [],
                },
                {
                    "index": 3,
                    "transform": to_pdf,
                    "rules": [],
                    "lines": p3_lines,
                    "markers": [],
                    "raised_labels": [],
                },
            ],
            "unread": [],
        }

        # Find an actual vertical overlap coordinate on Page 2 using plan_2d_tiles so marker "2" lands
        # in TWO overlapping tiles (exercising cross-tile deduplication end-to-end!).
        p2_tiles = common.plan_2d_tiles(
            evidence["pages"][2],
            scan_size=(scan_w, scan_h),
            max_tile_px=common.V2_MAX_PIXELS,
            factor=common.QWEN25_FACTOR,
        )
        overlap_tiles = [
            (a, b)
            for i, a in enumerate(p2_tiles)
            for b in p2_tiles[i + 1 :]
            if a["col_index"] == b["col_index"]
            and a["h_index"] == b["h_index"]
            and exact_replay.has_area(exact_replay.intersection(a["crop_bounds"], b["crop_bounds"]))
        ]
        self.assertTrue(overlap_tiles, "Expected at least one overlapping tile pair on 18-line page 2")
        ta, tb = overlap_tiles[0]
        ov = exact_replay.intersection(ta["crop_bounds"], tb["crop_bounds"])
        # Pick a body line inside the vertical overlap [ov[1], ov[3]]!
        ov_y_mid = 0.5 * (ov[1] + ov[3])
        # Snap to nearest body line center on page 2 inside overlap so host-line check also passes cleanly.
        best_line = min(
            p2_lines[:18],
            key=lambda l: abs((l["box"]["y"] + 0.5 * l["box"]["h"]) * scan_h - ov_y_mid),
        )
        ly_px = (best_line["box"]["y"] + 0.35 * best_line["box"]["h"]) * scan_h
        ly_px = max(ov[1] + 25.0, min(ov[3] - 25.0, ly_px))
        lx_px = max(ov[0] + 40.0, min(ov[2] - 60.0, 0.5 * (ov[0] + ov[2])))
        p2_m2_scan = [lx_px - 9.0, ly_px - 11.0, lx_px + 9.0, ly_px + 11.0]

        # Known ink glyphs per page (drawn onto rendered strip PNGs):
        drawn_glyphs_by_page = {
            0: [("1", p0_m1_scan), ("*", p0_star_scan)],
            2: [("2", p2_m2_scan)],
        }

        note_p0_1 = [36.0, 100.0, 42.0, 108.0]
        note_p0_star = [36.0, 80.0, 42.0, 88.0]
        note_p2_2 = [36.0, 100.0, 42.0, 108.0]
        reference = {
            "scored_pages": [0, 1, 2],
            "references": [
                {"page": 0, "label": "1", "glyph": _scan_px_to_pdf(p0_m1_scan), "target": 0, "note": note_p0_1},
                {"page": 0, "label": "*", "glyph": _scan_px_to_pdf(p0_star_scan), "target": 0, "note": note_p0_star},
                {"page": 2, "label": "2", "glyph": _scan_px_to_pdf(p2_m2_scan), "target": 2, "note": note_p2_2},
            ],
        }

        pdf_pages = [{"bounds": [0.0, 0.0, w_pt, h_pt], "rotation": 0, "occupied": []} for _ in range(4)]

        class _FakePDF:
            pages = pdf_pages

            def write_scratch(self, links, path):
                path.write_bytes(b"%PDF-1.4\n")
                return [
                    {
                        "page": l["page"],
                        "target": l["target"],
                        "rect": list(l["rect"]),
                        "point": list(l["point"]),
                    }
                    for l in links
                ]

        # Track what predictions the stub VLM should return per rendered strip image path!
        strip_truth_map: dict[tuple[int, int, int], list[dict]] = {}
        hallucinated_blank_once = {"done": False}
        hallucinated_oversized_once = {"done": False}

        def _stub_strip_crop(_strip_bin, mode, _scan_pdf, folder, jobs):
            self.assertEqual(mode, "crop")
            folder = Path(folder)
            folder.mkdir(parents=True, exist_ok=True)
            results = []
            for job in jobs:
                jid = int(job["id"])
                pidx = int(job["index"])
                b = job["box"]
                cx0 = max(0, int(round(b["x"] * scan_w)))
                cy0 = max(0, int(round(b["y"] * scan_h)))
                cx1 = min(scan_w, int(round((b["x"] + b["w"]) * scan_w)))
                cy1 = min(scan_h, int(round((b["y"] + b["h"]) * scan_h)))
                cw, ch = cx1 - cx0, cy1 - cy0

                # Render clean 300-DPI 8-bit grayscale strip with crisp ink for glyphs inside this crop!
                img = Image.new("L", (cw, ch), color=250)
                draw = ImageDraw.Draw(img)
                proc_h, proc_w = common.smart_resize(
                    ch, cw, factor=common.QWEN25_FACTOR, min_pixels=common.V2_MIN_PIXELS, max_pixels=common.V2_MAX_PIXELS
                )
                grid_thw = [1, proc_h // common.QWEN25_PATCH_SIZE, proc_w // common.QWEN25_PATCH_SIZE]

                vlm_preds = []
                for lbl, gbox in drawn_glyphs_by_page.get(pidx, []):
                    # Only emit if entire glyph lies inside this tile crop
                    if cx0 + 4 <= gbox[0] and gbox[2] <= cx1 - 4 and cy0 + 4 <= gbox[1] and gbox[3] <= cy1 - 4:
                        gx0, gy0 = gbox[0] - cx0, gbox[1] - cy0
                        gx1, gy1 = gbox[2] - cx0, gbox[3] - cy0
                        # Draw crisp stroke-like glyph (hollow / cross shape so ink fraction ~ 0.35, not solid!)
                        draw.rectangle([gx0, gy0, gx1 - 1, gy1 - 1], outline=20, width=3)
                        draw.line([gx0 + 2, 0.5 * (gy0 + gy1), gx1 - 2, 0.5 * (gy0 + gy1)], fill=20, width=2)
                        # Only predict non-baseline markers ("*" on p0, "2" on p2) with slight 2px jitter
                        # to verify verify_and_tighten_ink_box tightens cleanly onto real ink!
                        if lbl != "1":
                            jitter_crop = [max(0.0, gx0 - 2.0), max(0.0, gy0 - 1.5), min(float(cw), gx1 + 2.0), min(float(ch), gy1 + 1.5)]
                            pbox = common.crop_px_to_proc_box(
                                jitter_crop, (cw, ch), (proc_w, proc_h), coord_mode="qwen25_abs"
                            )
                            vlm_preds.append({"bbox_2d": pbox, "label": lbl})

                # Inject one blank-paper hallucination ("9") and one oversized hallucination ("8") on Page 2
                # to prove verify_and_tighten_ink_box drops both cleanly!
                if pidx == 2 and not hallucinated_blank_once["done"] and cw > 150 and ch > 100:
                    hallucinated_blank_once["done"] = True
                    blank_pbox = common.crop_px_to_proc_box(
                        [20.0, 20.0, 38.0, 42.0], (cw, ch), (proc_w, proc_h), coord_mode="qwen25_abs"
                    )
                    vlm_preds.append({"bbox_2d": blank_pbox, "label": "9"})
                if pidx == 2 and not hallucinated_oversized_once["done"] and cw > 260 and ch > 120:
                    hallucinated_oversized_once["done"] = True
                    # Draw dark blob 120x80 px (28.8x19.2 pt > 18x14 pt) -> dropped as oversized!
                    draw.rectangle([cw - 140, 15, cw - 20, 95], outline=15, width=4)
                    over_pbox = common.crop_px_to_proc_box(
                        [float(cw - 140), 15.0, float(cw - 20), 95.0],
                        (cw, ch),
                        (proc_w, proc_h),
                        coord_mode="qwen25_abs",
                    )
                    vlm_preds.append({"bbox_2d": over_pbox, "label": "8"})

                # Tag strip pixel (0, 0) uniquely with job id? Better: key by (cw, ch, call_order) via runner list.
                img_path = folder / f"strip-{jid}.png"
                img.save(img_path)
                strip_truth_map[jid] = (grid_thw, vlm_preds)
                results.append(
                    {
                        "id": jid,
                        "page": int(job["page"]),
                        "bounds": {"x": cx0, "y": cy0, "w": cw, "h": ch},
                        "width": cw,
                        "height": ch,
                        "scan_width": scan_w,
                        "scan_height": scan_h,
                        "lines": [],
                        "markers": [],
                        "elapsed_ms": 1.2,
                    }
                )
            return results

        class _StubVlmRunner:
            def __init__(self):
                self.cold_load_s = 1.25
                self.peak_mlx_bytes = 4_200_000_000
                self.calls = 0

            def infer_tile(self, image_rgb: Image.Image) -> dict:
                jid = self.calls
                self.calls += 1
                grid_thw, preds = strip_truth_map[jid]
                raw = common.format_target_json(preds) if preds else "[]"
                return {
                    "raw_text": raw,
                    "raw_with_special_tokens": raw + "<|im_end|>",
                    "generated_token_ids": [1, 2, 3],
                    "image_grid_thw": grid_thw,
                    "input_tokens": 512,
                    "generation_tokens": 3,
                    "max_tokens": 512,
                    "finish_reason": "stop",
                    "capped": False,
                    "elapsed_s": 0.12,
                    "peak_mlx_bytes": self.peak_mlx_bytes,
                }

        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            model_dir = td_p / "mlx-4bit"
            _write_valid_manifest(model_dir)

            # Build stub matcher executable for real exact_replay.replay()
            matcher = td_p / "stub_matcher.py"
            matcher.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys\n"
                "ev = json.loads(open(sys.argv[1]).read())\n"
                "notes = {\n"
                f"  (0, '1'): {{'x': {note_p0_1[0]}, 'y': {note_p0_1[1]}, 'w': {note_p0_1[2]-note_p0_1[0]}, 'h': {note_p0_1[3]-note_p0_1[1]}}},\n"
                f"  (0, '*'): {{'x': {note_p0_star[0]}, 'y': {note_p0_star[1]}, 'w': {note_p0_star[2]-note_p0_star[0]}, 'h': {note_p0_star[3]-note_p0_star[1]}}},\n"
                f"  (2, '2'): {{'x': {note_p2_2[0]}, 'y': {note_p2_2[1]}, 'w': {note_p2_2[2]-note_p2_2[0]}, 'h': {note_p2_2[3]-note_p2_2[1]}}},\n"
                "}\n"
                "links = []\n"
                "for p in ev['pages']:\n"
                "  a, b, c, d, tx, ty = p['transform']\n"
                "  for m in p['markers']:\n"
                "    key = (p['index'], m['label'])\n"
                "    if key not in notes: continue\n"
                "    bx = m['box']\n"
                "    x0, y0, x1, y1 = bx['x'], bx['y'], bx['x'] + bx['w'], bx['y'] + bx['h']\n"
                "    pts = [(a*x + c*y + tx, b*x + d*y + ty) for x in (x0, x1) for y in (y0, y1)]\n"
                "    xs, ys = [q[0] for q in pts], [q[1] for q in pts]\n"
                "    links.append({\n"
                "      'source': p['index'], 'target': p['index'],\n"
                "      'marker_pdf': {'x': min(xs), 'y': min(ys), 'w': max(xs)-min(xs), 'h': max(ys)-min(ys)},\n"
                "      'note_pdf': notes[key],\n"
                "    })\n"
                "open(sys.argv[2], 'w').write(json.dumps({'coordinate_space': 'pdf_points', 'links': links}))\n",
                encoding="utf-8",
            )
            matcher.chmod(matcher.stat().st_mode | stat.S_IEXEC)

            out_json = td_p / "out" / "book_v2_report.json"
            runner = _StubVlmRunner()
            report = replay_v2.run_whole_book_v2(
                book_pdf=td_p / "synthetic_book.pdf",
                reference=reference,
                model_dir=model_dir,
                scratch=td_p / "scratch",
                evidence=evidence,
                book_id="SYNTH_BOOK_1",
                strata=["symbol", "numeric"],
                out_path=out_json,
                exact_bin=matcher,
                pdf=_FakePDF(),
                vlm_runner=runner,
                strip_crop_fn=_stub_strip_crop,
            )

            # 1. Stage-1 routed pages 0 and 2 ONLY (skipped clean control page 1 and destination page 3!)
            self.assertEqual(report["routing"]["routed_page_indices"], [0, 2])
            self.assertEqual(report["routing"]["routed_pages_count"], 2)
            self.assertAlmostEqual(report["routing"]["routed_page_fraction"], 0.5)
            self.assertIn("footnote_rule", report["routing"]["trigger_reason_histogram"])

            # 2. Ink verifier dropped blank hallucination ("9") and oversized hallucination ("8")!
            ink_counts = report["tiling"]["ink_status_counts"]
            self.assertEqual(ink_counts.get("ink_missing", 0), 1)
            self.assertEqual(ink_counts.get("oversized", 0), 1)
            self.assertGreaterEqual(ink_counts.get("accepted", 0), 3)  # "*" + 2 overlapping tiles of "2"

            # 3. Cross-tile deduplication collapsed the two overlapping detections of "2" into 1!
            self.assertGreater(report["tiling"]["pre_dedupe_markers"], report["tiling"]["post_dedupe_markers"])
            self.assertEqual(report["tiling"]["post_dedupe_markers"], 2)  # "*" on p0, "2" on p2

            # 4. Exact-click replay jumped from 1/3 baseline -> 3/3 exact with 0 wrong and 0 duplicates!
            self.assertEqual(report["baseline"]["counts"]["exact"], 1)
            self.assertEqual(report["primary_single_pass"]["counts"]["exact"], 3)
            self.assertEqual(report["primary_single_pass"]["counts"]["wrong"], 0)
            self.assertEqual(report["primary_single_pass"]["counts"]["duplicates"], 0)
            self.assertTrue(report["primary_single_pass"]["strict_box"])
            attr = report["primary_single_pass"]["attribution"]
            self.assertEqual(attr["baseline_preserved_count"], 1)
            self.assertEqual(attr["baseline_lost_count"], 0)
            self.assertEqual(attr["vlm_added_exact"], 2)
            self.assertEqual(attr["vlm_added_emitted"], 2)
            self.assertEqual(attr["vlm_added_wrong"], 0)
            self.assertEqual(attr["vlm_added_wrong_rate"], 0.0)
            self.assertEqual(report["two_pass_diagnostic"]["counts"]["exact"], 3)
            self.assertFalse(report["two_pass_diagnostic"]["is_primary_gate"])

            # 5. Telemetry, memory units, and atomic output files verified!
            self.assertEqual(report["memory"]["peak_mlx_bytes"], 4_200_000_000)
            self.assertAlmostEqual(report["memory"]["peak_mlx_gb"], 4.2, places=3)
            self.assertIsNotNone(report["latency"]["cold_load_s"])
            self.assertIsNotNone(report["latency"]["median_tile_s"])
            self.assertIsNotNone(report["latency"]["p90_tile_s"])
            self.assertIsNotNone(report["latency"]["median_page_s"])
            self.assertTrue(out_json.is_file())
            summary_json = out_json.with_name("book_v2_report_summary.json")
            self.assertTrue(summary_json.is_file())
            summary_data = json.loads(summary_json.read_text(encoding="utf-8"))
            self.assertNotIn("tile_receipts", summary_data)
            full_data = json.loads(out_json.read_text(encoding="utf-8"))
            self.assertEqual(len(full_data["tile_receipts"]), runner.calls)

    def test_zero_routed_pages_control_book_runs_cleanly_without_calling_vlm(self):
        to_pdf = [360.0, 0.0, 0.0, -540.0, 0.0, 540.0]
        evidence = {
            "pages": [
                {
                    "index": 0,
                    "transform": to_pdf,
                    "rules": [],
                    "lines": [
                        {"text": "Plain prose line without notes.", "box": {"x": 0.1, "y": 0.2, "w": 0.8, "h": 0.02}},
                        {"text": "Another clean prose line here.", "box": {"x": 0.1, "y": 0.25, "w": 0.8, "h": 0.02}},
                    ],
                    "markers": [],
                    "raised_labels": [],
                }
            ],
            "unread": [],
        }
        reference = {"scored_pages": [0], "references": []}

        class _NeverCalledRunner:
            cold_load_s = None
            peak_mlx_bytes = None

            def infer_tile(self, _img):
                raise AssertionError("VLM should not be called when Stage-1 routes 0 pages")

        def _never_crop(*_a, **_kw):
            raise AssertionError("strip_crop should not be called when 0 tiles are planned")

        def _stub_replay(_bin, _ev, _scratch, _pdf, ref, preserved=(), *, reopen=False, strict_box=False):
            return exact_replay.score([], ref, [{"bounds": [0, 0, 360, 540], "rotation": 0, "occupied": []}], strict_box=strict_box) | {"links": []}

        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            mdir = td_p / "mlx-4bit"
            _write_valid_manifest(mdir)
            rep = replay_v2.run_whole_book_v2(
                book_pdf=td_p / "ctrl.pdf",
                reference=reference,
                model_dir=mdir,
                scratch=td_p / "scratch",
                evidence=evidence,
                strata=["controls"],
                pdf=type("_P", (), {"pages": [{"bounds": [0, 0, 360, 540], "rotation": 0, "occupied": []}]})(),
                vlm_runner=_NeverCalledRunner(),
                replay_fn=_stub_replay,
                strip_crop_fn=_never_crop,
            )
            self.assertEqual(rep["routing"]["routed_pages_count"], 0)
            self.assertEqual(rep["tiling"]["total_tiles"], 0)
            self.assertIsNone(rep["latency"]["median_tile_s"])
            self.assertEqual(rep["primary_single_pass"]["counts"]["wrong"], 0)

    def test_qwen3_norm1000_capped_and_malformed_statuses_and_strip_id_guard(self):
        w_pt, h_pt = 360.0, 540.0
        to_pdf = [w_pt, 0.0, 0.0, -h_pt, 0.0, h_pt]
        scan_w, scan_h = int(round(w_pt * 300.0 / 72.0)), int(round(h_pt * 300.0 / 72.0))
        lines = [
            {"text": f"Norm1000 body line {k} with enough text.", "box": {"x": 0.1, "y": 0.10 + k * 0.04, "w": 0.8, "h": 0.02}}
            for k in range(12)
        ] + [{"text": "1 Footnote at bottom.", "box": {"x": 0.1, "y": 0.78, "w": 0.7, "h": 0.014}}]
        evidence = {
            "pages": [
                {
                    "index": 0,
                    "transform": to_pdf,
                    "rules": [0.75],
                    "lines": lines,
                    "markers": [],
                    "raised_labels": [],
                }
            ],
            "unread": [],
        }

        def _crop_ok(_bin, _mode, _pdf, folder, jobs):
            folder = Path(folder)
            folder.mkdir(parents=True, exist_ok=True)
            out = []
            for job in jobs:
                b = job["box"]
                cx0 = max(0, int(round(b["x"] * scan_w)))
                cy0 = max(0, int(round(b["y"] * scan_h)))
                cx1 = min(scan_w, int(round((b["x"] + b["w"]) * scan_w)))
                cy1 = min(scan_h, int(round((b["y"] + b["h"]) * scan_h)))
                cw, ch = cx1 - cx0, cy1 - cy0
                img = Image.new("L", (cw, ch), color=250)
                draw = ImageDraw.Draw(img)
                # Draw real ink glyph near center of tile 0
                if int(job["id"]) == 0:
                    draw.rectangle([cw // 2 - 9, ch // 2 - 11, cw // 2 + 8, ch // 2 + 10], outline=20, width=3)
                img.save(folder / f"strip-{job['id']}.png")
                out.append(
                    {
                        "id": int(job["id"]),
                        "page": int(job["page"]),
                        "bounds": {"x": cx0, "y": cy0, "w": cw, "h": ch},
                        "width": cw,
                        "height": ch,
                        "scan_width": scan_w,
                        "scan_height": scan_h,
                        "lines": [],
                        "markers": [],
                        "elapsed_ms": 1.0,
                    }
                )
            return out

        class _Norm1000Runner:
            cold_load_s = 0.5
            peak_mlx_bytes = 5_000_000_000

            def __init__(self):
                self.i = 0

            def infer_tile(self, img: Image.Image) -> dict:
                idx = self.i
                self.i += 1
                cw, ch = img.size
                if idx == 0:
                    pbox = common.crop_px_to_proc_box(
                        [cw / 2 - 9, ch / 2 - 11, cw / 2 + 9, ch / 2 + 11],
                        (cw, ch),
                        (1000, 1000),
                        coord_mode="qwen3_norm1000",
                    )
                    raw = common.format_target_json([{"bbox_2d": pbox, "label": "1"}])
                    return {"raw_text": raw, "image_grid_thw": None, "capped": False, "elapsed_s": 0.1}
                if idx == 1:
                    # Simulate token-cap truncation -> MUST be classified as token_budget, emitting 0 markers!
                    return {"raw_text": '[{"bbox_2d":[10,10,20,20],"label":"2"}]', "image_grid_thw": None, "capped": True, "elapsed_s": 0.1}
                return {"raw_text": "not valid json {{{", "image_grid_thw": None, "capped": False, "elapsed_s": 0.1}

        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            mdir = td_p / "qwen3-mlx"
            manifest = _write_valid_manifest(mdir, coord_mode="qwen3_norm1000", patch_size=16)

            merged, tele = replay_v2.run_truth_free_vlm_stage(
                evidence,
                [],
                manifest=manifest,
                scan_pdf=td_p / "s.pdf",
                frames={0: ([0.0, 0.0, 1.0, 1.0], 0)},
                scan_pdf_pages=None,
                scratch=td_p / "sc1",
                strip_bin=None,
                strip_crop_fn=_crop_ok,
                vlm_runner=_Norm1000Runner(),
            )
            self.assertEqual(tele["tiling"]["factor"], 32)
            self.assertEqual(tele["tiling"]["parse_status_counts"].get("accepted", 0), 1)
            if tele["tiling"]["total_tiles"] >= 2:
                self.assertEqual(tele["tiling"]["parse_status_counts"].get("token_budget", 0), 1)
            if tele["tiling"]["total_tiles"] >= 3:
                self.assertGreaterEqual(tele["tiling"]["parse_status_counts"].get("malformed", 0), 1)
            self.assertEqual(len(merged["pages"][0]["markers"]), 1)
            self.assertEqual(merged["pages"][0]["markers"][0]["label"], "1")
            self.assertIn("ink_verify_s", tele["latency"])
            self.assertIn("dedupe_merge_s", tele["latency"])

            # Verify thin superscript "1" (6x18 px = 1.44x4.32 pt) & tiny symbols ('*', '†', '‡', '§') pass
            # V2_MIN_INK_W_PT=1.2 while 4x4 px dust specks are still rejected as undersized!
            thin_img = Image.new("L", (200, 100), color=250)
            tdraw = ImageDraw.Draw(thin_img)
            # Thin serif superscript "1": 6 px wide x 18 px tall (1.44 x 4.32 pt, ~42% ink fill)
            tdraw.line([43, 30, 43, 47], fill=20, width=2)   # vertical stem
            tdraw.line([40, 32, 43, 30], fill=20, width=2)   # top serif flag
            tdraw.line([40, 47, 45, 47], fill=20, width=2)   # bottom serif
            # Tiny 4x4 px dust speck (0.96 x 0.96 pt)
            tdraw.rectangle([120, 35, 123, 38], fill=20)
            tight_one, st_one = common.verify_and_tighten_ink_box(
                [38.0, 28.0, 48.0, 49.0], thin_img, dpi=300.0, min_w_pt=replay_v2.V2_MIN_INK_W_PT
            )
            self.assertEqual(st_one, "accepted")
            self.assertIsNotNone(tight_one)
            # Confirm default MIN_GLYPH_W_PT=2.0 would have dropped this thin "1"!
            _t_def, st_def = common.verify_and_tighten_ink_box(
                [38.0, 28.0, 48.0, 49.0], thin_img, dpi=300.0, min_w_pt=common.MIN_GLYPH_W_PT
            )
            self.assertEqual(st_def, "undersized")
            tight_dust, st_dust = common.verify_and_tighten_ink_box(
                [118.0, 33.0, 126.0, 41.0], thin_img, dpi=300.0, min_w_pt=replay_v2.V2_MIN_INK_W_PT
            )
            self.assertIsNone(tight_dust)
            self.assertEqual(st_dust, "undersized")

            # Strip crop driver returning truncated strip list must raise ValueError!
            with self.assertRaises(ValueError):
                replay_v2.run_truth_free_vlm_stage(
                    evidence,
                    [],
                    manifest=manifest,
                    scan_pdf=td_p / "s.pdf",
                    frames={0: ([0.0, 0.0, 1.0, 1.0], 0)},
                    scan_pdf_pages=None,
                    scratch=td_p / "sc2",
                    strip_bin=None,
                    strip_crop_fn=lambda *a: [],
                    vlm_runner=_Norm1000Runner(),
                )

    def test_end_to_end_qwen3_vl_4b_norm1000_patch16_whole_book_v2(self):
        w_pt, h_pt = 360.0, 540.0
        to_pdf = [w_pt, 0.0, 0.0, -h_pt, 0.0, h_pt]
        scan_w, scan_h = int(round(w_pt * 300.0 / 72.0)), int(round(h_pt * 300.0 / 72.0))
        lines = [
            {"text": f"Qwen3 body text line {k + 1} with archival content.", "box": {"x": 0.10, "y": 0.08 + k * 0.04, "w": 0.80, "h": 0.020}}
            for k in range(14)
        ] + [
            {"text": "1 First note anchor.", "box": {"x": 0.10, "y": 0.78, "w": 0.70, "h": 0.014}},
            {"text": "43 Second note anchor.", "box": {"x": 0.10, "y": 0.82, "w": 0.70, "h": 0.014}},
        ]

        # Thin superscript "1" (6x18 px = 1.44x4.32 pt!) and misread "43" (Vision had unlinked "41")
        g_one_scan = [500.0, 270.0, 507.0, 288.0]
        g_43_scan = [900.0, 360.0, 922.0, 380.0]

        def _s2e(b):
            return [b[0] / scan_w, b[1] / scan_h, b[2] / scan_w, b[3] / scan_h]

        def _s2p(b):
            return exact_replay.transformed(_s2e(b), to_pdf)

        evidence = {
            "pages": [
                {
                    "index": 0,
                    "transform": to_pdf,
                    "rules": [0.75],
                    "lines": lines,
                    # Baseline only has UNLINKED Vision misread "41" on the "43" glyph!
                    "markers": [{"label": "41", "box": exact_replay.xywh(_s2e(g_43_scan))}],
                    "raised_labels": [],
                }
            ],
            "unread": [],
        }
        note_1 = [36.0, 100.0, 42.0, 108.0]
        note_43 = [36.0, 80.0, 42.0, 88.0]
        reference = {
            "scored_pages": [0],
            "references": [
                {"page": 0, "label": "1", "glyph": _s2p(g_one_scan), "target": 0, "note": note_1},
                {"page": 0, "label": "43", "glyph": _s2p(g_43_scan), "target": 0, "note": note_43},
            ],
        }
        pdf_pages = [{"bounds": [0.0, 0.0, w_pt, h_pt], "rotation": 0, "occupied": []}]

        class _FakePDF:
            pages = pdf_pages

            def write_scratch(self, links, path):
                path.write_bytes(b"%PDF-1.4\n")
                return [{"page": l["page"], "target": l["target"], "rect": list(l["rect"]), "point": list(l["point"])} for l in links]

        strip_preds: dict[int, tuple[list[int], list[dict]]] = {}

        def _crop_q3(_bin, _mode, _pdf, folder, jobs):
            folder = Path(folder)
            folder.mkdir(parents=True, exist_ok=True)
            out = []
            for job in jobs:
                jid = int(job["id"])
                b = job["box"]
                cx0 = max(0, int(round(b["x"] * scan_w)))
                cy0 = max(0, int(round(b["y"] * scan_h)))
                cx1 = min(scan_w, int(round((b["x"] + b["w"]) * scan_w)))
                cy1 = min(scan_h, int(round((b["y"] + b["h"]) * scan_h)))
                cw, ch = cx1 - cx0, cy1 - cy0
                img = Image.new("L", (cw, ch), color=250)
                draw = ImageDraw.Draw(img)
                proc_h, proc_w = common.smart_resize(
                    ch, cw, factor=32, min_pixels=common.V2_MIN_PIXELS, max_pixels=common.V2_MAX_PIXELS
                )
                grid_thw = [1, proc_h // 16, proc_w // 16]
                preds = []
                for lbl, gbox in (("1", g_one_scan), ("43", g_43_scan)):
                    if cx0 + 2 <= gbox[0] and gbox[2] <= cx1 - 2 and cy0 + 2 <= gbox[1] and gbox[3] <= cy1 - 2:
                        gx0, gy0, gx1, gy1 = gbox[0] - cx0, gbox[1] - cy0, gbox[2] - cx0, gbox[3] - cy0
                        if lbl == "1":
                            # Draw thin serif "1" (6 px wide x 18 px tall = 1.44 x 4.32 pt)
                            draw.line([gx0 + 3, gy0, gx0 + 3, gy1 - 1], fill=20, width=2)
                            draw.line([gx0, gy0 + 2, gx0 + 3, gy0], fill=20, width=2)
                            draw.line([gx0, gy1 - 1, gx0 + 5, gy1 - 1], fill=20, width=2)
                        else:
                            draw.rectangle([gx0, gy0, gx1 - 1, gy1 - 1], outline=20, width=3)
                        pbox = common.crop_px_to_proc_box(
                            [gx0, gy0, gx1, gy1], (cw, ch), (1000, 1000), coord_mode="qwen3_norm1000"
                        )
                        preds.append({"bbox_2d": pbox, "label": lbl})
                img.save(folder / f"strip-{jid}.png")
                strip_preds[jid] = (grid_thw, preds)
                out.append(
                    {
                        "id": jid,
                        "page": 0,
                        "bounds": {"x": cx0, "y": cy0, "w": cw, "h": ch},
                        "width": cw,
                        "height": ch,
                        "scan_width": scan_w,
                        "scan_height": scan_h,
                        "lines": [],
                        "markers": [],
                        "elapsed_ms": 1.0,
                    }
                )
            return out

        class _Q3StubRunner:
            def __init__(self):
                self.cold_load_s = None
                self.peak_mlx_bytes = 6_250_000_000
                self.calls = 0
                self.loaded = False

            def ensure_loaded(self):
                if not self.loaded:
                    self.loaded = True
                    self.cold_load_s = 5.25

            def infer_tile(self, _img):
                self.ensure_loaded()
                jid = self.calls
                self.calls += 1
                grid_thw, preds = strip_preds[jid]
                raw = common.format_target_json(preds) if preds else "[]"
                return {
                    "raw_text": raw,
                    "raw_with_special_tokens": raw + "<|im_end|>",
                    "generated_token_ids": [1, 2],
                    "image_grid_thw": grid_thw,
                    "input_tokens": 300,
                    "generation_tokens": 2,
                    "max_tokens": 512,
                    "finish_reason": "stop",
                    "capped": False,
                    "elapsed_s": 0.05,
                    "peak_mlx_bytes": self.peak_mlx_bytes,
                }

        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            mdir = td_p / "gate2-q3-v2" / "mlx-8bit"
            _write_valid_manifest(
                mdir,
                model_id="Qwen/Qwen3-VL-4B-Instruct",
                revision="ebb281ec70b05090aa6165b016eac8ec08e71b17",
                coord_mode="qwen3_norm1000",
                patch_size=16,
                lora_scope="llm_only",
                mlx_bits=8,
            )
            (mdir / "conversion_meta.json").write_text(
                json.dumps(
                    {
                        "merge_mode": "direct_mlx",
                        "base_model": "Qwen/Qwen3-VL-4B-Instruct",
                        "revision": "ebb281ec70b05090aa6165b016eac8ec08e71b17",
                        "bits": 8,
                        "q_group_size": 64,
                        "q_mode": "affine",
                        "merged_lora_tensors": 252,
                        "coord_mode": "qwen3_norm1000",
                        "patch_size": 16,
                        "min_pixels": common.V2_MIN_PIXELS,
                        "max_pixels": common.V2_MAX_PIXELS,
                        "enable_thinking": False,
                        "disk_bytes": 5_119_219_748,
                        "disk_gb": 5.1192,
                        "disk_gib": 4.7676,
                    }
                ),
                encoding="utf-8",
            )
            (mdir / "preprocessor_config.json").write_text(
                json.dumps({"patch_size": 16, "min_pixels": common.V2_MIN_PIXELS, "max_pixels": common.V2_MAX_PIXELS}),
                encoding="utf-8",
            )

            matcher = td_p / "q3_matcher.py"
            matcher.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys\n"
                "ev = json.loads(open(sys.argv[1]).read())\n"
                "notes = {\n"
                f"  '1': {{'x': {note_1[0]}, 'y': {note_1[1]}, 'w': 6.0, 'h': 8.0}},\n"
                f"  '43': {{'x': {note_43[0]}, 'y': {note_43[1]}, 'w': 6.0, 'h': 8.0}},\n"
                "}\n"
                "links = []\n"
                "for p in ev['pages']:\n"
                "  a, b, c, d, tx, ty = p['transform']\n"
                "  for m in p['markers']:\n"
                "    if m['label'] not in notes: continue\n"
                "    bx = m['box']\n"
                "    x0, y0, x1, y1 = bx['x'], bx['y'], bx['x'] + bx['w'], bx['y'] + bx['h']\n"
                "    pts = [(a*x + c*y + tx, b*x + d*y + ty) for x in (x0, x1) for y in (y0, y1)]\n"
                "    xs, ys = [q[0] for q in pts], [q[1] for q in pts]\n"
                "    links.append({\n"
                "      'source': p['index'], 'target': p['index'],\n"
                "      'marker_pdf': {'x': min(xs), 'y': min(ys), 'w': max(xs)-min(xs), 'h': max(ys)-min(ys)},\n"
                "      'note_pdf': notes[m['label']],\n"
                "    })\n"
                "open(sys.argv[2], 'w').write(json.dumps({'coordinate_space': 'pdf_points', 'links': links}))\n",
                encoding="utf-8",
            )
            matcher.chmod(matcher.stat().st_mode | stat.S_IEXEC)

            runner = _Q3StubRunner()
            rep = replay_v2.run_whole_book_v2(
                book_pdf=td_p / "q3_book.pdf",
                reference=reference,
                model_dir=mdir,
                scratch=td_p / "scratch",
                evidence=evidence,
                book_id="Q3_TEST",
                strata=["numeric"],
                exact_bin=matcher,
                pdf=_FakePDF(),
                vlm_runner=runner,
                strip_crop_fn=_crop_q3,
            )
            self.assertEqual(rep["model"]["coord_mode"], "qwen3_norm1000")
            self.assertEqual(rep["model"]["patch_size"], 16)
            self.assertEqual(rep["model"]["mlx_bits"], 8)
            self.assertEqual(rep["model"]["merge_mode"], "direct_mlx")
            self.assertEqual(rep["model"]["disk_bytes"], 5_119_219_748)
            self.assertEqual(rep["tiling"]["factor"], 32)
            # Both thin "1" AND unlinked-misread-replaced "43" must succeed!
            self.assertEqual(rep["baseline"]["counts"]["exact"], 0)
            self.assertEqual(rep["primary_single_pass"]["counts"]["exact"], 2)
            self.assertEqual(rep["primary_single_pass"]["counts"]["wrong"], 0)
            self.assertEqual(rep["primary_single_pass"]["counts"]["duplicates"], 0)
            self.assertEqual(rep["merge"]["counts"].get("replaced_unlinked_baseline_conflict"), 1)
            # Verify non-overlapping latency accounting (cold_load_s=5.25 NOT included in vlm_infer_total_s!)
            self.assertEqual(rep["latency"]["cold_load_s"], 5.25)
            self.assertAlmostEqual(rep["latency"]["vlm_infer_total_s"], round(runner.calls * 0.05, 4), places=4)
            self.assertLess(rep["latency"]["vlm_infer_total_s"], rep["latency"]["cold_load_s"])
            self.assertGreaterEqual(rep["latency"]["ink_verify_s"], 0.0)
            self.assertGreaterEqual(rep["latency"]["dedupe_merge_s"], 0.0)
            self.assertIn("ri_lifetime_max_phys_footprint", rep["memory"])
            self.assertIn("vm_swap_delta_bytes", rep["memory"])


class CliAggregateAndHelpTests(unittest.TestCase):
    def test_cli_help_and_aggregate_check_gates_exit_codes(self):
        for argv in (["--help"], ["book", "--help"], ["panel", "--help"], ["aggregate", "--help"]):
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                with self.assertRaises(SystemExit) as ctx:
                    replay_v2.main(argv)
            self.assertEqual(ctx.exception.code, 0)

        with tempfile.TemporaryDirectory() as td:
            td_p = Path(td)
            pass_dir = td_p / "pass_reports"
            pass_dir.mkdir()
            for b in _passing_panel():
                (pass_dir / f"{b['book_id']}_v2_report.json").write_text(json.dumps(b), encoding="utf-8")
            out_pass = td_p / "pass_summary.json"
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = replay_v2.main(["aggregate", "--reports-dir", str(pass_dir), "--out", str(out_pass), "--check-gates"])
            self.assertEqual(rc, 0)
            self.assertTrue(json.loads(out_pass.read_text(encoding="utf-8"))["acceptance_passed"])

            # Break duplicates on one book -> --check-gates must exit 1!
            fail_books = _passing_panel()
            fail_books[0]["primary_single_pass"]["counts"]["duplicates"] = 1
            fail_paths = []
            for b in fail_books:
                p = td_p / f"fail_{b['book_id']}.json"
                p.write_text(json.dumps(b), encoding="utf-8")
                fail_paths.append(str(p))
            buf_out, buf_err = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(buf_out), contextlib.redirect_stderr(buf_err):
                rc_fail = replay_v2.main(["aggregate", "--reports", *fail_paths, "--check-gates"])
            self.assertEqual(rc_fail, 1)
            self.assertIn("zero_duplicates", buf_err.getvalue())


class TierA1PruningAndConfigurableTilingTests(unittest.TestCase):
    @staticmethod
    def _body_lines(n: int = 24, y0: float = 0.08, dy: float = 0.032, extra: dict[int, str] | None = None) -> list[dict]:
        out = []
        for i in range(n):
            y = y0 + i * dy
            txt = (extra or {}).get(i, f"Body prose line number {i:02d} in standard scholarly monograph text.")
            out.append({"text": txt, "box": {"x": 0.10, "y": y, "w": 0.80, "h": 0.018}})
        return out

    @staticmethod
    def _make_page(
        idx: int,
        lines: list[dict],
        markers: list[dict] | None = None,
    ) -> dict:
        return {
            "index": idx,
            "transform": [400.0, 0.0, 0.0, -600.0, 0.0, 600.0],
            "rules": [],
            "lines": lines,
            "markers": markers or [],
            "raised_labels": [],
        }

    def test_tier_a1_preserves_trailing_chapter_notes_zero_link_chapters_and_non_monotonic_pairs(self):
        # Chapter 1 (pages 0..1): zero baseline links -> MUST NEVER be pruned.
        p0 = self._make_page(
            0,
            [{"text": "Chapter 1", "box": {"x": 0.35, "y": 0.14, "w": 0.30, "h": 0.025}}]
            + self._body_lines(18, y0=0.24),
        )
        p1 = self._make_page(1, self._body_lines(22))

        # Chapter 2 (pages 2..5): consecutive baseline links 1 (p2), 2 (p3), 3 (p4),
        # plus trailing unlinked page p5.
        # p2 & p3 are strictly enclosed before last_linked_pos=p4 with zero open gaps -> safe_closed!
        # p4 (last linked page, trailing region below y(3)) and p5 (trailing page) -> MUST stay open!
        p2 = self._make_page(
            2,
            [{"text": "Chapter 2", "box": {"x": 0.35, "y": 0.14, "w": 0.30, "h": 0.025}}]
            + self._body_lines(18, y0=0.24),
            markers=[{"label": "1", "box": {"x": 0.60, "y": 0.40, "w": 0.015, "h": 0.012}}],
        )
        p3 = self._make_page(
            3,
            self._body_lines(22),
            markers=[{"label": "2", "box": {"x": 0.50, "y": 0.50, "w": 0.015, "h": 0.012}}],
        )
        p4 = self._make_page(
            4,
            self._body_lines(22),
            markers=[{"label": "3", "box": {"x": 0.55, "y": 0.30, "w": 0.015, "h": 0.012}}],
        )
        p5 = self._make_page(5, self._body_lines(22))

        # Chapter 3 (pages 6..7): non-monotonic pair 2 (p6) -> 1 (p7) -> MUST stay fully open!
        p6 = self._make_page(
            6,
            [{"text": "Chapter 3", "box": {"x": 0.35, "y": 0.14, "w": 0.30, "h": 0.025}}]
            + self._body_lines(18, y0=0.24),
            markers=[{"label": "2", "box": {"x": 0.50, "y": 0.45, "w": 0.015, "h": 0.012}}],
        )
        p7 = self._make_page(
            7,
            self._body_lines(22),
            markers=[{"label": "1", "box": {"x": 0.50, "y": 0.45, "w": 0.015, "h": 0.012}}],
        )

        # Backmatter Notes section starting on page 10.
        p10 = self._make_page(
            10,
            [
                {"text": "Notes", "box": {"x": 0.42, "y": 0.12, "w": 0.16, "h": 0.024}},
                {"text": "1. First backmatter endnote.", "box": {"x": 0.10, "y": 0.22, "w": 0.70, "h": 0.018}},
                {"text": "2. Second backmatter endnote.", "box": {"x": 0.10, "y": 0.27, "w": 0.70, "h": 0.018}},
                {"text": "3. Third backmatter endnote.", "box": {"x": 0.10, "y": 0.32, "w": 0.70, "h": 0.018}},
                {"text": "4. Fourth trailing endnote.", "box": {"x": 0.10, "y": 0.37, "w": 0.70, "h": 0.018}},
            ],
        )
        evidence = {"pages": [p0, p1, p2, p3, p4, p5, p6, p7, p10], "unread": []}
        t_mat = p2["transform"]

        def _mk_link(src_page: dict, marker_idx: int) -> dict:
            mb = common._line_xyxy(src_page["markers"][marker_idx])
            pdf_b = common._transformed(mb, t_mat)
            return {
                "source": src_page["index"],
                "target": 10,
                "marker_pdf": {"x": pdf_b[0], "y": pdf_b[1], "w": pdf_b[2] - pdf_b[0], "h": pdf_b[3] - pdf_b[1]},
            }

        baseline_links = [
            _mk_link(p2, 0),
            _mk_link(p3, 0),
            _mk_link(p4, 0),
            _mk_link(p6, 0),
            _mk_link(p7, 0),
        ]

        open_boxes, safe_closed = replay_v2.compute_safe_backmatter_gap_windows(evidence, baseline_links)
        # Strictly enclosed pages p2 & p3 are safely closed.
        self.assertIn(2, safe_closed)
        self.assertIn(3, safe_closed)
        # Zero-link chapter (p0, p1), trailing chapter pages (p4, p5), and non-monotonic (p6, p7) are NEVER closed!
        for must_stay_open in (0, 1, 4, 5, 6, 7):
            self.assertNotIn(must_stay_open, safe_closed)
            self.assertTrue(open_boxes.get(must_stay_open), f"Page {must_stay_open} must stay open")

        # Verify prune_routed_page_tiles honors safe_closed ONLY for non-gap BM-only cues,
        # never pruning trailing p4/p5 or zero-link chapter p0/p1!
        frames = replay_v2.normalize_frames(None, evidence)
        routed = {
            0: ["backmatter_active_chapter"],
            1: ["backmatter_folio_range"],
            2: ["backmatter_folio_range"],
            3: ["backmatter_folio_range", "backmatter_active_chapter"],
            4: ["backmatter_folio_range"],
            5: ["backmatter_active_chapter"],
            6: ["backmatter_folio_range"],
            7: ["backmatter_folio_range"],
        }
        raw_tiles = {
            p["index"]: common.plan_2d_tiles(p, scan_size=(1700, 2600), frame=[0.0, 0.0, 1.0, 1.0], factor=32)
            for p in evidence["pages"]
            if p["index"] in routed
        }
        pruned, stats = replay_v2.prune_routed_page_tiles(evidence, baseline_links, routed, raw_tiles, frames=frames)
        self.assertEqual(pruned[2], [])
        self.assertEqual(pruned[3], [])
        self.assertEqual(len(pruned[0]), len(raw_tiles[0]))
        self.assertEqual(len(pruned[1]), len(raw_tiles[1]))
        self.assertEqual(len(pruned[4]), len(raw_tiles[4]))
        self.assertEqual(len(pruned[5]), len(raw_tiles[5]))
        self.assertEqual(len(pruned[6]), len(raw_tiles[6]))
        self.assertEqual(len(pruned[7]), len(raw_tiles[7]))
        self.assertEqual(stats["pages_fully_pruned"], 2)
        self.assertEqual(stats["tiles_pruned_by_reason"].get("safe_closed_bm_page"), len(raw_tiles[2]) + len(raw_tiles[3]))

    def test_tier_a1_gap_y_window_unions_unlinked_body_labels_and_zero_body_pruning(self):
        # Page 0: linked notes 1 (y=0.14), 2 (y=0.34), 4 (y=0.78) -> closed top [0.14..0.34],
        # open gap [0.34..0.78] + trailing [0.78..1.0], PLUS an uncovered unlinked_body_label on line 4 (y=0.208)!
        lines_p0 = self._body_lines(
            24,
            y0=0.08,
            dy=0.032,
            extra={4: "Uncovered citation sitting inside upper paragraph.5 Next sentence begins."},
        )
        p0 = self._make_page(
            0,
            lines_p0,
            markers=[
                {"label": "1", "box": {"x": 0.40, "y": 0.14, "w": 0.015, "h": 0.012}},
                {"label": "2", "box": {"x": 0.45, "y": 0.34, "w": 0.015, "h": 0.012}},
                {"label": "4", "box": {"x": 0.50, "y": 0.78, "w": 0.015, "h": 0.012}},
            ],
        )
        # Page 1: routed ONLY by unlinked_body_label on line 18 (y=0.656).
        lines_p1 = self._body_lines(
            24,
            y0=0.08,
            dy=0.032,
            extra={18: "Single uncovered marker near bottom of page.7 Continues here."},
        )
        p1 = self._make_page(1, lines_p1)
        p10 = self._make_page(
            10,
            [
                {"text": "Notes", "box": {"x": 0.42, "y": 0.12, "w": 0.16, "h": 0.024}},
                {"text": "1. Note one.", "box": {"x": 0.10, "y": 0.22, "w": 0.70, "h": 0.018}},
                {"text": "2. Note two.", "box": {"x": 0.10, "y": 0.27, "w": 0.70, "h": 0.018}},
                {"text": "3. Note three.", "box": {"x": 0.10, "y": 0.32, "w": 0.70, "h": 0.018}},
                {"text": "4. Note four.", "box": {"x": 0.10, "y": 0.37, "w": 0.70, "h": 0.018}},
            ],
        )
        evidence = {"pages": [p0, p1, p10], "unread": []}
        t_mat = p0["transform"]
        baseline_links = []
        for mi in range(3):
            mb = common._line_xyxy(p0["markers"][mi])
            pdf_b = common._transformed(mb, t_mat)
            baseline_links.append(
                {
                    "source": 0,
                    "target": 10,
                    "marker_pdf": {"x": pdf_b[0], "y": pdf_b[1], "w": pdf_b[2] - pdf_b[0], "h": pdf_b[3] - pdf_b[1]},
                }
            )
        frames = replay_v2.normalize_frames(None, evidence)
        tiles_p0 = common.plan_2d_tiles(p0, scan_size=(1700, 2600), frame=[0.0, 0.0, 1.0, 1.0], factor=32)
        tiles_p1 = common.plan_2d_tiles(p1, scan_size=(1700, 2600), frame=[0.0, 0.0, 1.0, 1.0], factor=32)
        # Inject one synthetic zero-body-line margin tile at very top y=[0.0, 0.02] on p1.
        tiles_p1_with_blank = tiles_p1 + [
            {
                "tile_id": 999,
                "col_index": 0,
                "row_index": 99,
                "h_index": 0,
                "box": [0.10, 0.0, 0.50, 0.02],
                "owner_box": [0.10, 0.0, 0.50, 0.02],
                "crop_bounds": [170, 0, 850, 52],
                "pixel_width": 680,
                "pixel_height": 52,
                "pixels": 35360,
            }
        ]

        # Case A: p0 has ONLY backmatter_seq_gap -> top closed band [0.08..0.28] is pruned.
        pruned_a, stats_a = replay_v2.prune_routed_page_tiles(
            evidence,
            baseline_links,
            {0: ["backmatter_seq_gap"]},
            {0: tiles_p0},
            frames=frames,
        )
        self.assertLess(len(pruned_a[0]), len(tiles_p0))
        self.assertGreater(stats_a["tiles_pruned_by_reason"].get("bm_gap_y_window", 0), 0)
        # Gap target y=0.55 MUST remain covered!
        self.assertTrue(any(t["box"][1] <= 0.55 <= t["box"][3] for t in pruned_a[0]))

        # Case B: p0 has BOTH backmatter_seq_gap + unlinked_body_label -> union keeps y=0.208 AND y=0.55!
        pruned_b, _ = replay_v2.prune_routed_page_tiles(
            evidence,
            baseline_links,
            {0: ["backmatter_seq_gap", "unlinked_body_label"], 1: ["unlinked_body_label"]},
            {0: tiles_p0, 1: tiles_p1_with_blank},
            frames=frames,
        )
        self.assertTrue(any(t["box"][1] <= 0.208 <= t["box"][3] for t in pruned_b[0]))
        self.assertTrue(any(t["box"][1] <= 0.55 <= t["box"][3] for t in pruned_b[0]))
        # On p1 (unlinked_body_label-only): blank tile 999 dropped AND far-top tiles dropped, while y=0.656 kept!
        self.assertNotIn(999, [t["tile_id"] for t in pruned_b[1]])
        self.assertLess(len(pruned_b[1]), len(tiles_p1))
        self.assertTrue(any(t["box"][1] <= 0.656 <= t["box"][3] for t in pruned_b[1]))

    def test_configurable_tiling_defaults_match_common_bit_for_bit_and_cli_flags_parse(self):
        # Dense monograph (~1400 px col width, ~57 px pitch) so 1150 < col_w < 1550 and 5.5*pitch < 320 < 384.
        p = self._make_page(0, self._body_lines(38, y0=0.07, dy=0.021))
        ss = (1721, 2721)
        fr = [0.0, 0.0, 1.0, 1.0]

        base = common.plan_2d_tiles(p, scan_size=ss, frame=fr, max_tile_px=common.V2_MAX_PIXELS, factor=32)
        default_cfg = replay_v2.plan_2d_tiles_configurable(
            p, scan_size=ss, frame=fr, max_tile_px=common.V2_MAX_PIXELS, factor=32
        )
        self.assertEqual(default_cfg, base)

        # Tier B1 (overlap=1.0), Tier B3 (overlap=0.75, min_h=384), Tier C1 (h_thresh=1550) each reduce tiles cleanly
        # while honoring max_tile_px and full vertical owner coverage.
        t_ov = replay_v2.plan_2d_tiles_configurable(
            p, scan_size=ss, frame=fr, max_tile_px=common.V2_MAX_PIXELS, factor=32, tile_overlap_lines=0.75
        )
        t_h384 = replay_v2.plan_2d_tiles_configurable(
            p,
            scan_size=ss,
            frame=fr,
            max_tile_px=common.V2_MAX_PIXELS,
            factor=32,
            tile_overlap_lines=0.75,
            tile_min_height=384,
        )
        t_wide = replay_v2.plan_2d_tiles_configurable(
            p, scan_size=ss, frame=fr, max_tile_px=common.V2_MAX_PIXELS, factor=32, tile_h_thresh=1550.0
        )
        self.assertLess(len(t_ov), len(base))
        self.assertLess(len(t_h384), len(t_ov))
        self.assertLess(len(t_wide), len(base))
        for variant in (t_ov, t_h384, t_wide):
            for tile in variant:
                self.assertLessEqual(tile["pixels"], common.V2_MAX_PIXELS)
                self.assertGreater(tile["pixel_width"], 0)
                self.assertGreater(tile["pixel_height"], 0)

        # Invalid knob values must raise ValueError.
        with self.assertRaises(ValueError):
            replay_v2.plan_2d_tiles_configurable(p, scan_size=ss, factor=32, tile_overlap_lines=-0.1)
        with self.assertRaises(ValueError):
            replay_v2.plan_2d_tiles_configurable(p, scan_size=ss, factor=32, tile_min_height=16)
        with self.assertRaises(ValueError):
            replay_v2.plan_2d_tiles_configurable(p, scan_size=ss, factor=32, tile_h_thresh=0.0)

        # CLI parser defaults & overrides on both `book` and `panel`.
        ap = replay_v2.build_arg_parser()
        a_def = ap.parse_args(["book", "--model", "/m", "--scratch", "/s", "--out", "/o.json"])
        self.assertTrue(a_def.prune_tiles)
        self.assertIsNone(a_def.tile_overlap_lines)
        self.assertIsNone(a_def.tile_min_height)
        self.assertIsNone(a_def.tile_h_thresh)

        a_custom = ap.parse_args(
            [
                "panel",
                "--panel-manifest",
                "/p.json",
                "--model",
                "/m",
                "--scratch",
                "/s",
                "--out-dir",
                "/o",
                "--no-prune-tiles",
                "--tile-overlap-lines",
                "0.75",
                "--tile-min-height",
                "384",
                "--tile-h-thresh",
                "1550",
            ]
        )
        self.assertFalse(a_custom.prune_tiles)
        self.assertAlmostEqual(a_custom.tile_overlap_lines, 0.75)
        self.assertEqual(a_custom.tile_min_height, 384)
        self.assertAlmostEqual(a_custom.tile_h_thresh, 1550.0)

    def test_tier_a1_preserves_diagnostic_87_of_98_oracle_when_cache_present(self):
        cache = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-vlm-localize/diag-v2-smoke"
        m1_p = cache / "manifests/manifest-1.json"
        m2_p = cache / "manifests/manifest-2.json"
        if not (m1_p.is_file() and m2_p.is_file()):
            self.skipTest("Private diagnostic rehearsal cache not present")

        from collections import Counter, defaultdict

        pooled_oracle = 0
        pooled_refs = 0
        pooled_missed_cov = 0
        pooled_missed_tot = 0
        pooled_missed_pages_cov = 0
        pooled_missed_pages_tot = 0

        for idx, m_path in ((1, m1_p), (2, m2_p)):
            m = json.loads(m_path.read_text(encoding="utf-8"))
            bl_p = cache / f"oracle-audit/diag-{idx}/baseline/matches.json"
            om_p = cache / f"oracle-audit/diag-{idx}/oracle_v2_sp_j0/matches.json"
            so_p = cache / f"oracle-audit/diag-{idx}/strips/output.json"
            if not (bl_p.is_file() and om_p.is_file() and so_p.is_file()):
                self.skipTest(f"Diagnostic-{idx} oracle-audit files not present")

            ev = json.loads(Path(m["evidence"]).read_text(encoding="utf-8"))
            ref = json.loads(Path(m["reference"]).read_text(encoding="utf-8"))
            bl = json.loads(bl_p.read_text(encoding="utf-8"))["links"]
            om = json.loads(om_p.read_text(encoding="utf-8"))["links"]
            so = json.loads(so_p.read_text(encoding="utf-8"))
            sss = {int(x["page"]): (int(x["scan_width"]), int(x["scan_height"])) for x in so}
            mss = Counter(sss.values()).most_common(1)[0][0]
            pages = {int(p["index"]): p for p in ev["pages"]}
            frames = replay_v2.normalize_frames(m.get("frames"), ev)
            routed = common.select_stage1_pages(ev, bl)

            raw_tiles = {
                pidx: replay_v2.plan_2d_tiles_configurable(
                    pages[pidx],
                    scan_size=sss.get(frames[pidx][1], mss),
                    frame=frames[pidx][0],
                    max_tile_px=common.V2_MAX_PIXELS,
                    factor=32,
                )
                for pidx in sorted(routed)
            }
            pruned, stats = replay_v2.prune_routed_page_tiles(ev, bl, routed, raw_tiles, frames=frames)
            self.assertGreater(stats["tiles_pruned_total"], 0)

            lbp: dict[int, list[dict]] = defaultdict(list)
            for l in bl:
                lbp[int(l["source"])].append(l)
            obp: dict[int, list[dict]] = defaultdict(list)
            for l in om:
                obp[int(l["source"])].append(l)

            missed = []
            ora_gained = set()
            for ri, r in enumerate(ref["references"]):
                pidx = int(r["page"])
                rb = list(r["glyph"])
                bh = any(
                    (lb := common._link_rect_pdf(l)) is not None
                    and replay_v2._boxes_overlap(lb, rb)
                    and int(l["target"]) == int(r["target"])
                    for l in lbp.get(pidx, [])
                )
                if not bh:
                    fr, _ = frames[pidx]
                    evb = replay_v2.pdf_box_to_evidence(rb, pages[pidx]["transform"])
                    scb = common._to_local(evb, fr)
                    missed.append((ri, pidx, scb))
                    if any(
                        (lb := common._link_rect_pdf(l)) is not None
                        and replay_v2._boxes_overlap(lb, rb)
                        and int(l["target"]) == int(r["target"])
                        for l in obp.get(pidx, [])
                    ):
                        ora_gained.add(ri)

            cov = {
                ri
                for ri, pidx, scb in missed
                if any(
                    t["box"][0] <= common._box_center(scb)[0] <= t["box"][2]
                    and t["box"][1] <= common._box_center(scb)[1] <= t["box"][3]
                    for t in pruned.get(pidx, [])
                )
            }
            base_ex = len(ref["references"]) - len(missed)
            pooled_oracle += base_ex + len(ora_gained & cov)
            pooled_refs += len(ref["references"])
            pooled_missed_cov += len(cov)
            pooled_missed_tot += len(missed)
            pooled_missed_pages_cov += len({pidx for ri, pidx, _ in missed if ri in cov})
            pooled_missed_pages_tot += len({pidx for _, pidx, _ in missed})

        self.assertEqual(pooled_refs, 98)
        self.assertEqual(pooled_oracle, 87)
        self.assertEqual(pooled_missed_cov, pooled_missed_tot)
        self.assertEqual(pooled_missed_pages_cov, pooled_missed_pages_tot)
        self.assertEqual(pooled_missed_pages_tot, 29)


class TargetGatedRoutingTests(unittest.TestCase):
    """W52.proc-note-link-def-and-router: Stage-1 routes only pages with unlinked parsed targets."""

    EVIDENCE = {"pages": [{"index": i, "lines": [], "markers": [], "raised_labels": [], "rules": []} for i in range(5)]}

    def test_targets_mode_routes_only_pages_with_unlinked_or_label_less_notes(self):
        routed = replay_v2.route_stage1_pages(self.EVIDENCE, [], mode="targets",
                                              targets={3: ["4"], 1: ["2", "3"], 2: [], 9: ["1"]})
        self.assertEqual(routed, {1: ["unlinked_target"], 2: ["label_less_note_block"], 3: ["unlinked_target"]})

    def test_targets_mode_without_targets_routes_nothing(self):
        self.assertEqual(replay_v2.route_stage1_pages(self.EVIDENCE, [], mode="targets", targets=None), {})

    def test_endnote_targets_skip_label_less_and_unread_pages(self):
        routed = replay_v2.route_stage1_pages(self.EVIDENCE, [], mode="endnote-targets",
                                              targets={2: ["2"], 3: [], 9: ["4"]})
        self.assertEqual(routed, {2: ["unlinked_target"]})

    def test_endnote_targets_route_shared_body_and_notes_opener_only_when_targeted(self):
        six_page_evidence = {
            "pages": [{"index": i, "lines": [], "markers": [], "raised_labels": [], "rules": []} for i in range(6)]
        }
        routed_shared = replay_v2.route_stage1_pages(
            six_page_evidence, [], mode="endnote-targets",
            targets={1: ["3"], 2: ["3"], 3: ["3"], 4: ["3"], 5: ["3"]},
        )
        self.assertEqual(sorted(routed_shared), [1, 2, 3, 4, 5])
        routed_notes_only = replay_v2.route_stage1_pages(
            six_page_evidence, [], mode="endnote-targets",
            targets={1: ["3"], 2: ["3"], 3: ["3"], 4: ["3"]},
        )
        self.assertEqual(sorted(routed_notes_only), [1, 2, 3, 4])

    def test_all_mode_is_the_opt_in_whole_book_pass_and_respects_the_cap(self):
        routed = replay_v2.route_stage1_pages(self.EVIDENCE, [], mode="all", max_pages=2)
        self.assertEqual(routed, {0: ["opt_in_all_pages"], 1: ["opt_in_all_pages"]})

    def test_unknown_mode_is_refused(self):
        with self.assertRaises(ValueError):
            replay_v2.route_stage1_pages(self.EVIDENCE, [], mode="loose")


if __name__ == "__main__":
    unittest.main()
