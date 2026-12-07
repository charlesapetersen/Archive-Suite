#!/usr/bin/env python3
"""Pure-Python offline unit & adversarial regression tests for Track 1B (W52.proc-note-link-vlm-localize).

Zero GPU, zero model downloads, zero heavy-lock: exercises LoRA scope matching,
training math, dry-run overfit & equivariance gates, strict Torch-vs-MLX parity,
explicit mode / split_manifest / gate_receipts enforcement, transformers==5.24.0 +
torchao uninstall verification, probe model preflight, Swift {x,y,w,h} crop bounds +
upfront row preflight, explicit target annotation validation, Torch/MLX greedy decode
& special-token parity, digest-keyed staging, unified adapter_manifest.json, resume
signature/loss accounting, and byte/GB/GiB Mac memory reporting.
"""
from __future__ import annotations

import hashlib
import inspect
import json
import py_compile
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from PIL import Image

HERE = Path(__file__).resolve().parent
COLAB_DIR = HERE / "colab"
for _p in (str(HERE), str(COLAB_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import note_link_vlm_common as common
import note_link_vlm_mlx_eval as mlx_eval
import note_link_vlm_v2_train as v2
import run_pack_remote as remote


def _qwen25_state_dict_names(*, refactored_prefix: bool = True) -> list[str]:
    lm_pre = "model.language_model" if refactored_prefix else "model"
    vis_pre = "model.visual" if refactored_prefix else "visual"
    names = [
        f"{vis_pre}.patch_embed.proj.weight",
        f"{vis_pre}.merger.ln_q.weight",
        f"{vis_pre}.merger.mlp.0.weight",
        f"{vis_pre}.merger.mlp.0.bias",
        f"{vis_pre}.merger.mlp.1",
        f"{vis_pre}.merger.mlp.2.weight",
        f"{vis_pre}.merger.mlp.2.bias",
        f"{lm_pre}.embed_tokens.weight",
        f"{lm_pre}.norm.weight",
        "lm_head.weight",
    ]
    for blk in range(4):
        names.extend(
            [
                f"{vis_pre}.blocks.{blk}.attn.qkv.weight",
                f"{vis_pre}.blocks.{blk}.attn.proj.weight",
                f"{vis_pre}.blocks.{blk}.mlp.gate_proj.weight",
                f"{vis_pre}.blocks.{blk}.mlp.up_proj.weight",
                f"{vis_pre}.blocks.{blk}.mlp.down_proj.weight",
            ]
        )
    for layer in range(4):
        for p in ("q_proj", "k_proj", "v_proj", "o_proj"):
            names.append(f"{lm_pre}.layers.{layer}.self_attn.{p}.weight")
            names.append(f"{lm_pre}.layers.{layer}.self_attn.{p}.bias")
        for p in ("gate_proj", "up_proj", "down_proj"):
            names.append(f"{lm_pre}.layers.{layer}.mlp.{p}.weight")
    return names


def _qwen3_vl_state_dict_names() -> list[str]:
    names = [
        "model.visual.patch_embed.proj.weight",
        "model.visual.merger.norm.weight",
        "model.visual.merger.linear_fc1.weight",
        "model.visual.merger.linear_fc2.weight",
        "model.visual.deepstack_merger_list.0.linear_fc1.weight",
        "model.visual.deepstack_merger_list.0.linear_fc2.weight",
        "model.language_model.embed_tokens.weight",
        "lm_head.weight",
    ]
    for blk in range(3):
        names.extend(
            [
                f"model.visual.blocks.{blk}.attn.qkv.weight",
                f"model.visual.blocks.{blk}.attn.proj.weight",
                f"model.visual.blocks.{blk}.mlp.linear_fc1.weight",
                f"model.visual.blocks.{blk}.mlp.linear_fc2.weight",
            ]
        )
    for layer in range(4):
        for p in ("q_proj", "k_proj", "v_proj", "o_proj"):
            names.append(f"model.language_model.layers.{layer}.self_attn.{p}.weight")
        for p in ("gate_proj", "up_proj", "down_proj"):
            names.append(f"model.language_model.layers.{layer}.mlp.{p}.weight")
    return names


def _qwen35_state_dict_names() -> list[str]:
    names = [
        "model.visual.patch_embed.proj.weight",
        "model.visual.merger.linear_fc1.weight",
        "model.visual.merger.linear_fc2.weight",
        "model.language_model.embed_tokens.weight",
        "lm_head.weight",
    ]
    for blk in range(2):
        names.extend(
            [
                f"model.visual.blocks.{blk}.attn.qkv.weight",
                f"model.visual.blocks.{blk}.mlp.linear_fc1.weight",
                f"model.visual.blocks.{blk}.mlp.linear_fc2.weight",
            ]
        )
    for layer in (0, 1, 2):
        for p in ("in_proj_qkv", "in_proj_z", "in_proj_a", "in_proj_b", "out_proj"):
            names.append(f"model.language_model.layers.{layer}.linear_attn.{p}.weight")
        for p in ("gate_proj", "up_proj", "down_proj"):
            names.append(f"model.language_model.layers.{layer}.mlp.{p}.weight")
    for p in ("q_proj", "k_proj", "v_proj", "o_proj"):
        names.append(f"model.language_model.layers.3.self_attn.{p}.weight")
    for p in ("gate_proj", "up_proj", "down_proj"):
        names.append(f"model.language_model.layers.3.mlp.{p}.weight")
    return names


def _make_receipt(
    strip_id: str,
    *,
    pred_boxes: list[dict] | None = None,
    gt_boxes: list[dict] | None = None,
    grid: list[int] | None = None,
    status: str | None = None,
    capped: bool = False,
    crop_bounds: list[int] | dict | None = None,
    scan_size: list[int] | None = None,
    raw_text: str | None = None,
) -> dict:
    pboxes = [] if pred_boxes is None else pred_boxes
    st = status if status is not None else ("accepted" if pboxes else "none")
    return {
        "strip_id": strip_id,
        "image_grid_thw": [1, 20, 40] if grid is None else grid,
        "crop_bounds": [0, 0, 560, 280] if crop_bounds is None else crop_bounds,
        "scan_size": [2550, 3300] if scan_size is None else scan_size,
        "raw_text": raw_text if raw_text is not None else ("[]" if not pboxes else '[{"bbox_2d":[10,10,20,20],"label":"1"}]'),
        "status": st,
        "capped": capped,
        "pdf_markers": pboxes,
        "gt_pdf_markers": gt_boxes,
        "elapsed_s": 0.25,
    }


def _good_train_receipts(n_pos: int = 16, n_neg: int = 4) -> list[dict]:
    out = []
    for i in range(n_pos):
        lbl = str(i + 1)
        out.append(
            _make_receipt(
                f"train-pos-{i}",
                pred_boxes=[{"label": lbl, "bbox_2d": [100.8, 200.4, 107.8, 207.4]}],
                gt_boxes=[{"label": lbl, "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
            )
        )
    for j in range(n_neg):
        out.append(_make_receipt(f"train-neg-{j}", pred_boxes=[], gt_boxes=[]))
    return out


def _good_shifted_receipts(n: int = 4) -> list[dict]:
    return [
        _make_receipt(
            f"shift-{i}",
            pred_boxes=[{"label": str(i + 1), "bbox_2d": [101.5, 201.0, 108.5, 208.0]}],
            gt_boxes=[{"label": str(i + 1), "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
        )
        for i in range(n)
    ]


def _good_unseen_receipts(n: int = 4) -> list[dict]:
    return [
        _make_receipt(
            f"unseen-{i}",
            pred_boxes=[{"label": str(i + 1), "bbox_2d": [102.0, 201.0, 109.0, 208.0]}],
            gt_boxes=[{"label": str(i + 1), "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
        )
        for i in range(n)
    ]


class LoraScopeMatchingTests(unittest.TestCase):
    def test_qwen25_llm_only_excludes_all_visual_blocks_and_merger(self) -> None:
        for refactored in (True, False):
            with self.subTest(refactored=refactored):
                names = _qwen25_state_dict_names(refactored_prefix=refactored)
                matched = v2.matched_lora_modules(names, "llm_only")
                summary = v2.assert_lora_scope(names, "llm_only")
                self.assertEqual(len(matched), 4 * 7)
                self.assertEqual(summary["visual_count"], 0)
                self.assertEqual(summary["visual_blocks_count"], 0)
                self.assertEqual(summary["visual_merger_count"], 0)
                self.assertEqual(summary["llm_self_attn_count"], 16)
                self.assertEqual(summary["llm_mlp_count"], 12)
                self.assertFalse(any("visual" in m for m in matched))
                self.assertFalse(any(m.endswith(".bias") for m in matched))
                self.assertNotIn("lm_head", matched)

    def test_qwen25_llm_merger_includes_merger_only_not_visual_blocks(self) -> None:
        for refactored in (True, False):
            with self.subTest(refactored=refactored):
                names = _qwen25_state_dict_names(refactored_prefix=refactored)
                matched = v2.matched_lora_modules(names, "llm_merger")
                summary = v2.assert_lora_scope(names, "llm_merger")
                self.assertEqual(len(matched), 4 * 7 + 2)
                self.assertEqual(summary["visual_blocks_count"], 0)
                self.assertEqual(summary["visual_merger_count"], 2)
                self.assertTrue(any(m.endswith("visual.merger.mlp.0") for m in matched))
                self.assertTrue(any(m.endswith("visual.merger.mlp.2") for m in matched))
                self.assertFalse(any("visual.merger.mlp.1" in m for m in matched))
                self.assertFalse(any("visual.blocks" in m for m in matched))

    def test_qwen3_vl_scopes(self) -> None:
        names = _qwen3_vl_state_dict_names()
        s_llm = v2.assert_lora_scope(names, "llm_only")
        self.assertEqual(s_llm["total_matched"], 4 * 7)
        self.assertEqual(s_llm["visual_count"], 0)

        s_merger = v2.assert_lora_scope(names, "llm_merger")
        self.assertEqual(s_merger["visual_blocks_count"], 0)
        self.assertEqual(s_merger["visual_merger_count"], 4)
        self.assertEqual(s_merger["total_matched"], 4 * 7 + 4)

    def test_qwen35_llm_only_matches_hybrid_linear_and_self_attn_plus_mlp(self) -> None:
        names = _qwen35_state_dict_names()
        matched = v2.matched_lora_modules(names, "qwen35_llm_only")
        summary = v2.assert_lora_scope(names, "qwen35_llm_only")
        self.assertEqual(summary["visual_count"], 0)
        self.assertEqual(summary["llm_linear_attn_count"], 3 * 5)
        self.assertEqual(summary["llm_self_attn_count"], 4)
        self.assertEqual(summary["llm_mlp_count"], 4 * 3)
        self.assertEqual(len(matched), 3 * 5 + 4 + 4 * 3)
        self.assertFalse(any("visual" in m for m in matched))

    def test_unknown_scope_and_empty_match_rejected(self) -> None:
        with self.assertRaises(ValueError):
            v2.matched_lora_modules([], "invalid_scope")
        with self.assertRaises(AssertionError):
            v2.assert_lora_scope(["visual.blocks.0.mlp.gate_proj.weight"], "llm_only")


class TrainingMathTests(unittest.TestCase):
    def test_grad_accum_divisor_exact_and_tail(self) -> None:
        self.assertEqual([v2.grad_accum_divisor(i, 18, 8) for i in range(18)], [8] * 8 + [8] * 8 + [2] * 2)
        self.assertEqual([v2.grad_accum_divisor(i, 16, 8) for i in range(16)], [8] * 16)
        self.assertEqual([v2.grad_accum_divisor(i, 3, 8) for i in range(3)], [3, 3, 3])
        self.assertEqual([v2.grad_accum_divisor(i, 5, 1) for i in range(5)], [1] * 5)
        with self.assertRaises(ValueError):
            v2.grad_accum_divisor(-1, 10, 4)
        with self.assertRaises(ValueError):
            v2.grad_accum_divisor(10, 10, 4)
        with self.assertRaises(ValueError):
            v2.grad_accum_divisor(0, 10, 0)

    def test_token_prefix_equality_assertion(self) -> None:
        class _FakeTensor:
            def __init__(self, data):
                self._data = data

            def tolist(self):
                return self._data

        self.assertEqual(v2.assert_token_prefix_equal([10, 20, 30, 40, 50], [10, 20, 30]), 3)
        self.assertEqual(v2.assert_token_prefix_equal([[1, 2, 3, 4]], [[1, 2]]), 2)
        self.assertEqual(v2.assert_token_prefix_equal(_FakeTensor([[5, 6, 7, 8]]), _FakeTensor([[5, 6, 7]])), 3)
        with self.assertRaisesRegex(ValueError, "index 2"):
            v2.assert_token_prefix_equal([10, 20, 999, 40], [10, 20, 30])
        with self.assertRaisesRegex(ValueError, "must exceed"):
            v2.assert_token_prefix_equal([10, 20, 30], [10, 20, 30])
        with self.assertRaisesRegex(ValueError, "empty"):
            v2.assert_token_prefix_equal([10, 20], [])

    def test_cosine_with_warmup_lr_schedule(self) -> None:
        total = 100
        mults = [v2.cosine_warmup_lr_multiplier(s, total, warmup_ratio=0.08, min_lr_ratio=0.1) for s in range(total)]
        self.assertAlmostEqual(mults[0], 1.0 / 8.0, places=6)
        self.assertAlmostEqual(mults[7], 1.0, places=6)
        for i in range(7):
            self.assertLess(mults[i], mults[i + 1])
        self.assertAlmostEqual(mults[8], 1.0, places=6)
        self.assertAlmostEqual(mults[-1], 0.1, places=6)
        for i in range(8, total - 1):
            self.assertGreaterEqual(mults[i], mults[i + 1])
        self.assertEqual(v2.cosine_warmup_lr_multiplier(0, 1), 1.0)
        self.assertAlmostEqual(v2.cosine_warmup_lr_multiplier(1, 2, warmup_ratio=0.5, min_lr_ratio=0.1), 0.1, places=6)

    def test_example_loss_weight(self) -> None:
        self.assertAlmostEqual(v2.example_loss_weight(0, neg_weight=0.35), 0.35)
        self.assertAlmostEqual(v2.example_loss_weight(1, neg_weight=0.35), 1.0)
        with self.assertRaises(ValueError):
            v2.example_loss_weight(0, neg_weight=-0.1)


def _good_shifted_metrics(n: int = 4) -> dict:
    m = v2.aggregate_receipt_metrics(_good_shifted_receipts(n))
    m.update({"shift_verified": True, "verified_shifted_rows": n, "unshifted_rows": 0, "min_shift_px": 25})
    return m


class Blocker1DryRunGateTests(unittest.TestCase):
    def test_full_passing_dry_run_gate(self) -> None:
        train_m = v2.aggregate_receipt_metrics(_good_train_receipts(16, 4))
        shift_m = _good_shifted_metrics(4)
        unseen_m = v2.aggregate_receipt_metrics(_good_unseen_receipts(4))
        gate = v2.evaluate_dry_run_gate(0.04, train_m, shifted_metrics=shift_m, unseen_metrics=unseen_m)
        self.assertTrue(gate["passed"], gate)

    def test_partial_unscored_rows_unverified_shift_and_missing_unseen_fail_dry_run_gate(self) -> None:
        # Astra re-check blocker 1: 20 strips with only 5 scored (15 missing GT) MUST fail!
        partial_receipts = (
            [_make_receipt("pos-0", pred_boxes=[{"label": "1", "bbox_2d": [100.2, 200.2, 107.2, 207.2]}], gt_boxes=[{"label": "1", "bbox_2d": [100.0, 200.0, 107.0, 207.0]}])]
            + [_make_receipt(f"neg-{j}", pred_boxes=[], gt_boxes=[]) for j in range(4)]
            + [_make_receipt(f"unscored-{k}", pred_boxes=[], gt_boxes=None) for k in range(15)]
        )
        train_partial = v2.aggregate_receipt_metrics(partial_receipts)
        self.assertEqual(train_partial["rows"], 20)
        self.assertEqual(train_partial["scored_rows"], 5)
        shift_ok = _good_shifted_metrics(4)
        unseen_ok = v2.aggregate_receipt_metrics(_good_unseen_receipts(4))
        g_partial = v2.evaluate_dry_run_gate(0.02, train_partial, shifted_metrics=shift_ok, unseen_metrics=unseen_ok)
        self.assertFalse(g_partial["passed"])
        self.assertFalse(g_partial["checks"]["train_all_rows_scored"]["passed"])

        # Unverified shift (without verified crop offset) MUST fail!
        train_ok = v2.aggregate_receipt_metrics(_good_train_receipts(16, 4))
        unverified_shift = v2.aggregate_receipt_metrics(_good_shifted_receipts(4))
        g_unver = v2.evaluate_dry_run_gate(0.02, train_ok, shifted_metrics=unverified_shift, unseen_metrics=unseen_ok)
        self.assertFalse(g_unver["passed"])
        self.assertFalse(g_unver["checks"]["shifted_crop_verified"]["passed"])

        # Missing unseen split MUST fail by default!
        g_no_unseen = v2.evaluate_dry_run_gate(0.02, train_ok, shifted_metrics=shift_ok, unseen_metrics=None)
        self.assertFalse(g_no_unseen["passed"])
        self.assertFalse(g_no_unseen["checks"]["unseen_present"]["passed"])

    def test_verify_shifted_split_rejects_unchanged_training_crops_and_accepts_real_shifts(self) -> None:
        base_row = lambda sid, x0, y0, lbl: {
            "strip_id": sid,
            "key": "BOOK1",
            "page_index": 3,
            "crop_bounds": [x0, y0, x0 + 560, y0 + 280],
            "scan_size": [2550, 3300],
            "frame": [0.0, 0.0, 1.0, 1.0],
            "to_pdf": [612.0, 0.0, 0.0, -792.0, 0.0, 792.0],
            "gt_pdf_markers": [{"label": lbl, "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
        }
        train_rows = [base_row(f"tr-{i}", 100, 100 + i * 350, str(i + 1)) for i in range(4)]

        # Unchanged crop_bounds (0 px shift) MUST raise ValueError!
        unchanged = [base_row(f"sh-{i}", 100, 100 + i * 350, str(i + 1)) for i in range(4)]
        with self.assertRaisesRegex(ValueError, "shifted by only 0 px"):
            v2.verify_shifted_split(train_rows, unchanged)

        # Real 25 px crop shift PASSES and records shift_verified=True!
        shifted = [
            dict(base_row(f"sh-{i}", 125, 120 + i * 350, str(i + 1)), source_strip_id=f"tr-{i}")
            for i in range(4)
        ]
        sv = v2.verify_shifted_split(train_rows, shifted)
        self.assertTrue(sv["shift_verified"])
        self.assertEqual(sv["verified_shifted_rows"], 4)
        self.assertEqual(sv["unshifted_rows"], 0)
        self.assertGreaterEqual(sv["min_shift_px"], 25)

        # Re-encoded PNG with identical decoded RGB pixels MUST be rejected even when file SHA-256 differs!
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            (p / "images").mkdir()
            img = Image.new("RGB", (560, 280), (240, 240, 240))
            tr_img = p / "images" / "tr0.png"
            sh_img = p / "images" / "sh0.png"
            img.save(tr_img, compress_level=1)
            img.save(sh_img, compress_level=9)
            tr_pix = [dict(r, image_rel="images/tr0.png") for r in train_rows]
            sh_pix = [dict(r, image_rel="images/sh0.png") for r in shifted]
            with self.assertRaisesRegex(ValueError, "pixels are identical"):
                v2.verify_shifted_split(tr_pix, sh_pix, p)

    def test_astra_counterexample_1_of_20_localized_19_displaced_100pt_fails(self) -> None:
        # 1 localized marker + 19 same-label markers displaced by 100 pt + 4 clean hard negatives.
        receipts = [
            _make_receipt(
                "ok-0",
                pred_boxes=[{"label": "1", "bbox_2d": [100.5, 200.5, 107.5, 207.5]}],
                gt_boxes=[{"label": "1", "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
            )
        ]
        for i in range(1, 20):
            lbl = str(i + 1)
            receipts.append(
                _make_receipt(
                    f"displaced-{i}",
                    pred_boxes=[{"label": lbl, "bbox_2d": [200.0, 300.0, 207.0, 307.0]}],
                    gt_boxes=[{"label": lbl, "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
                )
            )
        for j in range(4):
            receipts.append(_make_receipt(f"neg-{j}", pred_boxes=[], gt_boxes=[]))

        train_m = v2.aggregate_receipt_metrics(receipts)
        self.assertAlmostEqual(train_m["label_recall"], 1.0)
        self.assertAlmostEqual(train_m["center_recall"], 0.05)
        self.assertGreaterEqual(train_m["median_dx_pt"], 99.0)
        self.assertGreaterEqual(train_m["max_dx_pt"], 99.0)

        shift_m = _good_shifted_metrics(4)
        unseen_m = v2.aggregate_receipt_metrics(_good_unseen_receipts(4))
        gate = v2.evaluate_dry_run_gate(0.02, train_m, shifted_metrics=shift_m, unseen_metrics=unseen_m)
        self.assertFalse(gate["passed"])
        self.assertFalse(gate["checks"]["center_recall"]["passed"])
        self.assertFalse(gate["checks"]["beyond_tolerance_gt"]["passed"])
        self.assertFalse(gate["checks"]["median_dx_pt"]["passed"])
        self.assertFalse(gate["checks"]["max_dx_pt"]["passed"])

    def test_zero_hard_negatives_and_missing_or_failing_shifted_and_unseen_schema_fail(self) -> None:
        shift_m = _good_shifted_metrics(4)
        unseen_m = v2.aggregate_receipt_metrics(_good_unseen_receipts(4))

        # 0 hard negatives MUST fail
        train_no_neg = v2.aggregate_receipt_metrics(_good_train_receipts(16, 0))
        g_no_neg = v2.evaluate_dry_run_gate(0.03, train_no_neg, shifted_metrics=shift_m, unseen_metrics=unseen_m)
        self.assertFalse(g_no_neg["passed"])
        self.assertFalse(g_no_neg["checks"]["hard_negative_strips"]["passed"])

        # Missing shifted_metrics MUST fail by default
        train_ok = v2.aggregate_receipt_metrics(_good_train_receipts(16, 4))
        g_no_shift = v2.evaluate_dry_run_gate(0.03, train_ok, shifted_metrics=None, unseen_metrics=unseen_m)
        self.assertFalse(g_no_shift["passed"])
        self.assertFalse(g_no_shift["checks"]["shifted_present"]["passed"])

        # Shifted with too few strips or low center_recall or high median error MUST fail
        bad_shift = v2.aggregate_receipt_metrics(
            [
                _make_receipt(
                    f"s-{i}",
                    pred_boxes=[{"label": "1", "bbox_2d": [105.0, 200.0, 112.0, 207.0]}],
                    gt_boxes=[{"label": "1", "bbox_2d": [100.0, 200.0, 107.0, 207.0]}],
                )
                for i in range(4)
            ]
        )
        bad_shift.update({"shift_verified": True, "verified_shifted_rows": 4, "unshifted_rows": 0})
        g_bad_shift = v2.evaluate_dry_run_gate(0.03, train_ok, shifted_metrics=bad_shift, unseen_metrics=unseen_m)
        self.assertFalse(g_bad_shift["passed"])
        self.assertFalse(g_bad_shift["checks"]["shifted_median_dx_pt"]["passed"])

        # Unseen with a malformed strip MUST fail
        bad_unseen = v2.aggregate_receipt_metrics(
            [_make_receipt("u-bad", pred_boxes=[], gt_boxes=[], status="malformed", raw_text="{bad")]
        )
        g_bad_unseen = v2.evaluate_dry_run_gate(0.03, train_ok, shifted_metrics=shift_m, unseen_metrics=bad_unseen)
        self.assertFalse(g_bad_unseen["passed"])
        self.assertFalse(g_bad_unseen["checks"]["unseen_valid_schema"]["passed"])

    def test_dry_run_cli_returns_nonzero_exit_code_on_gate_failure(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(v2, "run_dry_run_overfit", return_value={"passed": False}):
                rc = v2.main(["--pack", tmp, "--out", tmp, "--mode", "dry_run_overfit"])
                self.assertEqual(rc, 1)
            with patch.object(v2, "run_dry_run_overfit", return_value={"passed": True}):
                rc_ok = v2.main(["--pack", tmp, "--out", tmp, "--mode", "dry_run_overfit"])
                self.assertEqual(rc_ok, 0)

    def test_best_checkpoint_selection_and_tie_breakers_and_rejects_unscored_val(self) -> None:
        # Astra re-check blocker 4: nonempty val with 0 scored rows MUST NOT be selected as best_adapter!
        unscored = {"rows": 10, "scored_rows": 0, "gt_total": 0, "center_f1": 0.0, "fp": 0, "median_center_err_pt": None}
        self.assertFalse(v2.is_better_checkpoint(unscored, None))
        partial = {"rows": 10, "scored_rows": 5, "gt_total": 5, "center_f1": 1.0, "fp": 0, "median_center_err_pt": 0.1}
        self.assertFalse(v2.is_better_checkpoint(partial, None))

        base_meta = {"rows": 10, "scored_rows": 10, "gt_total": 10}
        m_base = {**base_meta, "center_f1": 0.80, "fp": 5, "median_center_err_pt": 2.0}
        self.assertTrue(v2.is_better_checkpoint(m_base, None))
        m_higher_f1 = {**base_meta, "center_f1": 0.85, "fp": 6, "median_center_err_pt": 2.5}
        self.assertTrue(v2.is_better_checkpoint(m_higher_f1, m_base))
        m_lower_fp = {**base_meta, "center_f1": 0.85, "fp": 4, "median_center_err_pt": 3.0}
        self.assertTrue(v2.is_better_checkpoint(m_lower_fp, m_higher_f1))
        m_lower_err = {**base_meta, "center_f1": 0.85, "fp": 4, "median_center_err_pt": 1.2}
        self.assertTrue(v2.is_better_checkpoint(m_lower_err, m_lower_fp))
        m_none_err = {**base_meta, "center_f1": 0.85, "fp": 4, "median_center_err_pt": None}
        self.assertTrue(v2.is_better_checkpoint(m_lower_err, m_none_err))


class Blocker2MlxParityTests(unittest.TestCase):
    def _pair_strips(self, n: int = 30, *, delta_pt: float = 0.5) -> tuple[list[dict], list[dict]]:
        torch_list, mlx_list = [], []
        for i in range(n):
            sid = f"dev-{i:02d}"
            if i % 5 == 0:
                torch_list.append(_make_receipt(sid, pred_boxes=[], gt_boxes=[]))
                mlx_list.append(_make_receipt(sid, pred_boxes=[], gt_boxes=[]))
            else:
                lbl = str((i % 9) + 1)
                gt = [{"label": lbl, "bbox_2d": [100.0, 200.0, 107.0, 207.0]}]
                tb = [{"label": lbl, "bbox_2d": [100.0, 200.0, 107.0, 207.0]}]
                mb = [{"label": lbl, "bbox_2d": [100.0 + delta_pt, 200.0, 107.0 + delta_pt, 207.0]}]
                torch_list.append(_make_receipt(sid, pred_boxes=tb, gt_boxes=gt))
                mlx_list.append(_make_receipt(sid, pred_boxes=mb, gt_boxes=gt))
        return mlx_list, torch_list

    def test_30_strip_exact_parity_passes_default_floor(self) -> None:
        mlx_list, torch_list = self._pair_strips(30, delta_pt=0.6)
        parity = mlx_eval.compare_receipts({"receipts": mlx_list}, {"receipts": torch_list})
        self.assertTrue(parity["parity_passed"], parity)
        self.assertEqual(parity["compared_strips"], 30)
        self.assertEqual(parity["grid_match_rate"], 1.0)
        self.assertGreaterEqual(parity["compared_boxes"], 1)
        self.assertAlmostEqual(parity["max_box_delta_pt"], 0.6, places=6)
        self.assertEqual(parity["center_f1_delta"], 0.0)

    def test_zero_boxes_compared_and_shared_fp_only_and_shared_omission_fail_parity(self) -> None:
        torch_empty = [_make_receipt(f"neg-{i}", pred_boxes=[], gt_boxes=[]) for i in range(30)]
        mlx_empty = [_make_receipt(f"neg-{i}", pred_boxes=[], gt_boxes=[]) for i in range(30)]
        parity = mlx_eval.compare_receipts(mlx_empty, torch_empty)
        self.assertFalse(parity["parity_passed"])
        self.assertEqual(parity["compared_boxes"], 0)
        self.assertIsNone(parity["max_box_delta_pt"])
        self.assertTrue(any("compared_boxes == 0" in r for r in parity["failure_reasons"]))

        # Astra re-check blocker 2a: both backends miss ALL 29 positives and share 1 FP on the 1 negative control!
        fp_box = [{"label": "9", "bbox_2d": [50.0, 50.0, 57.0, 57.0]}]
        torch_bad = [_make_receipt("neg-0", pred_boxes=fp_box, gt_boxes=[])] + [
            _make_receipt(f"pos-{i}", pred_boxes=[], gt_boxes=[{"label": "1", "bbox_2d": [100.0, 200.0, 107.0, 207.0]}])
            for i in range(29)
        ]
        mlx_bad = [_make_receipt("neg-0", pred_boxes=fp_box, gt_boxes=[])] + [
            _make_receipt(f"pos-{i}", pred_boxes=[], gt_boxes=[{"label": "1", "bbox_2d": [100.0, 200.0, 107.0, 207.0]}])
            for i in range(29)
        ]
        p_fp_only = mlx_eval.compare_receipts(mlx_bad, torch_bad)
        self.assertFalse(p_fp_only["parity_passed"])
        self.assertEqual(p_fp_only["compared_boxes"], 1)
        self.assertEqual(p_fp_only["matched_gt_tp_boxes"], 0)
        self.assertTrue(any("matched_gt_tp_boxes == 0" in r for r in p_fp_only["failure_reasons"]))

        # Astra re-check blocker 2b: both backends omit the same frozen strip!
        mlx_30, torch_30 = self._pair_strips(30, delta_pt=0.2)
        expected_31 = [r["strip_id"] for r in torch_30] + ["dev-30-omitted"]
        p_omit = mlx_eval.compare_receipts(mlx_30, torch_30, expected_strip_ids=expected_31)
        self.assertFalse(p_omit["parity_passed"])
        self.assertEqual(p_omit["missing_from_expected_mlx"], ["dev-30-omitted"])
        self.assertEqual(p_omit["missing_from_expected_torch"], ["dev-30-omitted"])

    def test_collect_mlx_stream_output_deduplicates_final_summary_token_on_length_cap(self) -> None:
        # Mirrors mlx_vlm/generate/dispatch.py:1098-1150 on finish_reason='length'.
        stream_length = [
            SimpleNamespace(text="[", token=1, generation_tokens=1, is_draft=False),
            SimpleNamespace(text='{"bbox_2d":', token=2, generation_tokens=2, is_draft=False),
            SimpleNamespace(text="[10,20", token=3, generation_tokens=3, is_draft=False),
            # Final summary chunk repeats token=3 and generation_tokens=3, and provides full token_ids.
            SimpleNamespace(
                text="",
                token=3,
                generation_tokens=3,
                finish_reason="length",
                token_ids=[1, 2, 3],
                is_draft=False,
            ),
        ]
        ids, text, gtoks, capped, fr = mlx_eval.collect_mlx_stream_output(stream_length, max_tokens=3)
        self.assertEqual(ids, [1, 2, 3])
        self.assertEqual(text, '[{"bbox_2d":[10,20')
        self.assertEqual(gtoks, 3)
        self.assertTrue(capped)
        self.assertEqual(fr, "length")

        # Even if a chunk omits token_ids, duplicate generation_tokens=3 MUST NOT append token=3 twice.
        stream_no_ids = [
            SimpleNamespace(text="[", token=1, generation_tokens=1, is_draft=False),
            SimpleNamespace(text="]", token=2, generation_tokens=2, is_draft=False),
            SimpleNamespace(text="", token=2, generation_tokens=2, finish_reason="length", is_draft=False),
        ]
        ids2, _, gtoks2, capped2, _ = mlx_eval.collect_mlx_stream_output(stream_no_ids, max_tokens=2)
        self.assertEqual(ids2, [1, 2])
        self.assertEqual(gtoks2, 2)
        self.assertTrue(capped2)

        # Normal EOS stop: summary chunk carries EOS token (generation_tokens advances from 2 -> 3).
        stream_stop = [
            SimpleNamespace(text="[", token=1, generation_tokens=1, is_draft=False),
            SimpleNamespace(text="]", token=2, generation_tokens=2, is_draft=False),
            SimpleNamespace(
                text="",
                token=99,
                generation_tokens=3,
                finish_reason="stop",
                token_ids=[1, 2, 99],
                is_draft=False,
            ),
        ]
        ids3, _, gtoks3, capped3, fr3 = mlx_eval.collect_mlx_stream_output(stream_stop, max_tokens=3)
        self.assertEqual(ids3, [1, 2, 99])
        self.assertEqual(gtoks3, 3)
        self.assertFalse(capped3)
        self.assertEqual(fr3, "stop")

    def test_missing_strip_duplicate_ids_malformed_and_min_strips_fail_parity(self) -> None:
        mlx_list, torch_list = self._pair_strips(30, delta_pt=0.4)

        # Missing strip in MLX
        p_missing = mlx_eval.compare_receipts(mlx_list[:-1], torch_list)
        self.assertFalse(p_missing["parity_passed"])
        self.assertEqual(len(p_missing["missing_in_mlx"]), 1)

        # Duplicate strip ID in MLX
        p_dup = mlx_eval.compare_receipts(mlx_list + [mlx_list[0]], torch_list)
        self.assertFalse(p_dup["parity_passed"])
        self.assertEqual(p_dup["duplicate_mlx_ids"], [mlx_list[0]["strip_id"]])

        # Malformed strip status
        mlx_bad = [dict(r) for r in mlx_list]
        mlx_bad[0]["status"] = "malformed"
        p_mal = mlx_eval.compare_receipts(mlx_bad, torch_list)
        self.assertFalse(p_mal["parity_passed"])
        self.assertEqual(len(p_mal["mlx_invalid_statuses"]), 1)

        # Below default min_strips=30
        mlx_4, torch_4 = self._pair_strips(4, delta_pt=0.4)
        p_small = mlx_eval.compare_receipts(mlx_4, torch_4)
        self.assertFalse(p_small["parity_passed"])
        self.assertTrue(any("min_strips=30" in r for r in p_small["failure_reasons"]))

    def test_unrounded_tolerance_and_invalid_geometry_enforced(self) -> None:
        # Unrounded delta = 2.00001 must NOT round down to 2.0 or pass `< 2.0`
        mlx_edge, torch_edge = self._pair_strips(4, delta_pt=2.00001)
        p_edge = mlx_eval.compare_receipts(mlx_edge, torch_edge, parity_tol_pt=2.0, min_strips=4)
        self.assertFalse(p_edge["parity_passed"])
        self.assertGreater(p_edge["max_box_delta_pt"], 2.0)

        # Invalid geometry (pdf_markers=None) fails parity
        mlx_nogeom, torch_nogeom = self._pair_strips(4, delta_pt=0.2)
        mlx_nogeom[0]["pdf_markers"] = None
        p_nogeom = mlx_eval.compare_receipts(mlx_nogeom, torch_nogeom, parity_tol_pt=2.0, min_strips=4)
        self.assertFalse(p_nogeom["parity_passed"])
        self.assertEqual(len(p_nogeom["invalid_geometry_strips"]), 1)

    def test_eval_cli_behavioral_exit_code_and_receipt_fields(self) -> None:
        """Execute `mlx_eval.main(['eval', ...])` end-to-end with stubbed mlx/mlx_vlm (zero GPU/weights)."""
        import types

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            pack = root / "pack"
            (pack / "images").mkdir(parents=True)
            Image.new("RGB", (560, 280), "white").save(pack / "images" / "s1.png")
            row = {
                "strip_id": "s1",
                "image_rel": "images/s1.png",
                "bounds": {"x": 100, "y": 200, "w": 560, "h": 280},
                "scan_width": 2550,
                "scan_height": 3300,
                "frame": [0.0, 0.0, 1.0, 1.0],
                "to_pdf": [612.0, 0.0, 0.0, -792.0, 0.0, 792.0],
                "gt_pdf_markers": [{"label": "1", "bbox_2d": [36.0, 725.0, 42.0, 732.0]}],
            }
            # Align GT with the actual projected PDF box for [50,50,75,78] on [1,20,40] so it is a true positive!
            proj_gt = common.proc_box_to_pdf(
                [50, 50, 75, 78],
                (1, 20, 40),
                [100, 200, 660, 480],
                (2550, 3300),
                [0.0, 0.0, 1.0, 1.0],
                [612.0, 0.0, 0.0, -792.0, 0.0, 792.0],
                coord_mode="qwen25_abs",
                patch_size=14,
            )
            row["gt_pdf_markers"] = [{"label": "1", "bbox_2d": proj_gt}]
            (pack / "val.jsonl").write_text(json.dumps(row) + "\n")

            model_dir = root / "mlx-8bit"
            model_dir.mkdir()
            (model_dir / "adapter_manifest.json").write_text(
                json.dumps(
                    {
                        "model_id": v2.DEFAULT_MODEL_ID,
                        "revision": v2.DEFAULT_REVISION,
                        "coord_mode": "qwen25_abs",
                        "patch_size": 14,
                        "min_pixels": common.V2_MIN_PIXELS,
                        "max_pixels": common.V2_MAX_PIXELS,
                        "enable_thinking": False,
                        "lora_scope": "llm_only",
                        "adapter_sha256": {
                            "adapter_config.json": "1" * 64,
                            "adapter_model.safetensors": "2" * 64,
                        },
                    }
                )
            )

            class _FakeArr:
                def __init__(self, val, size=10):
                    self._val = val
                    self.size = size

                def tolist(self):
                    return self._val

            class _FakeTok:
                all_special_tokens = ["<|im_end|>"]

                def decode(self, ids, skip_special_tokens=False):
                    body = '[{"bbox_2d":[50,50,75,78],"label":"1"}]'
                    return body if skip_special_tokens else body + "<|im_end|>"

            fake_model = SimpleNamespace(
                config=SimpleNamespace(vision_config=SimpleNamespace(patch_size=14), image_token_index=151655)
            )
            fake_proc = SimpleNamespace(
                tokenizer=_FakeTok(),
                image_processor=SimpleNamespace(min_pixels=0, max_pixels=0, size={}),
            )

            captured_gen_kw: dict = {}

            def _fake_stream_generate(*_a, **kw):
                captured_gen_kw.update(kw)
                yield SimpleNamespace(text='[{"bbox_2d":[50,50,75,78],"label":"1"}]', token=10, generation_tokens=1, is_draft=False)
                yield SimpleNamespace(text="<|im_end|>", token=99, generation_tokens=2, is_draft=False)

            mlx_mod = types.ModuleType("mlx")
            mx_mod = types.ModuleType("mlx.core")
            mx_mod.set_cache_limit = lambda _n: None
            mx_mod.synchronize = lambda: None
            mx_mod.get_peak_memory = lambda: 4 * (1024**3)
            mlx_mod.core = mx_mod

            mlx_vlm_mod = types.ModuleType("mlx_vlm")
            mlx_vlm_mod.load = lambda *_a, **_kw: (fake_model, fake_proc)
            mlx_vlm_mod.stream_generate = _fake_stream_generate
            mlx_vlm_utils = types.ModuleType("mlx_vlm.utils")
            mlx_vlm_utils.prepare_inputs = lambda *_a, **_kw: {
                "input_ids": _FakeArr([[1, 2, 3]], size=3),
                "attention_mask": _FakeArr([[1, 1, 1]], size=3),
                "image_grid_thw": _FakeArr([[1, 20, 40]]),
            }
            mlx_vlm_prompt = types.ModuleType("mlx_vlm.prompt_utils")
            mlx_vlm_prompt.apply_chat_template = lambda *_a, **_kw: "chat-prompt"
            ms_mod = types.ModuleType("model_store")
            ms_mod.use = lambda: None

            # Torch receipt with mismatched grid -> parity MUST fail and CLI MUST exit 1!
            torch_bad = root / "torch_bad.json"
            torch_bad.write_text(
                json.dumps(
                    {
                        "receipts": [
                            _make_receipt(
                                "s1",
                                grid=[1, 18, 40],  # mismatch vs [1, 20, 40]
                                crop_bounds=[100, 200, 660, 480],
                                scan_size=[2550, 3300],
                                pred_boxes=[{"label": "1", "bbox_2d": [36.0, 725.0, 42.0, 732.0]}],
                                gt_boxes=row["gt_pdf_markers"],
                            )
                        ]
                    }
                )
            )

            stub_mods = {
                "mlx": mlx_mod,
                "mlx.core": mx_mod,
                "mlx_vlm": mlx_vlm_mod,
                "mlx_vlm.utils": mlx_vlm_utils,
                "mlx_vlm.prompt_utils": mlx_vlm_prompt,
                "model_store": ms_mod,
            }
            out_bad = root / "out_bad.json"
            with patch.dict(sys.modules, stub_mods):
                rc_fail = mlx_eval.main(
                    [
                        "eval",
                        "--model",
                        str(model_dir),
                        "--pack",
                        str(pack),
                        "--out",
                        str(out_bad),
                        "--compare-torch",
                        str(torch_bad),
                        "--min-parity-strips",
                        "1",
                    ]
                )
            self.assertEqual(rc_fail, 1)
            self.assertEqual(captured_gen_kw["temperature"], 0.0)
            self.assertIsNone(captured_gen_kw["repetition_penalty"])
            rep = json.loads(out_bad.read_text())
            self.assertFalse(rep["parity_passed"])
            self.assertEqual(rep["receipts"][0]["raw_text"], '[{"bbox_2d":[50,50,75,78],"label":"1"}]')
            self.assertEqual(rep["receipts"][0]["raw_with_special_tokens"], '[{"bbox_2d":[50,50,75,78],"label":"1"}]<|im_end|>')
            self.assertEqual(rep["receipts"][0]["generated_token_ids"], [10, 99])
            self.assertEqual(rep["memory"]["peak_mlx_bytes"], 4 * (1024**3))
            self.assertAlmostEqual(rep["memory"]["peak_mlx_gib"], 4.0, places=4)

            # Matching Torch receipt -> parity passes and CLI returns 0!
            torch_ok = root / "torch_ok.json"
            torch_ok.write_text(json.dumps({"receipts": rep["receipts"]}))
            out_ok = root / "out_ok.json"
            with patch.dict(sys.modules, stub_mods):
                rc_ok = mlx_eval.main(
                    [
                        "eval",
                        "--model",
                        str(model_dir),
                        "--pack",
                        str(pack),
                        "--out",
                        str(out_ok),
                        "--compare-torch",
                        str(torch_ok),
                        "--min-parity-strips",
                        "1",
                    ]
                )
            self.assertEqual(rc_ok, 0)

            # Manifest mismatch fails BEFORE loading model
            with patch.dict(sys.modules, stub_mods):
                with self.assertRaisesRegex(ValueError, "adapter_manifest.json mismatch"):
                    mlx_eval.main(
                        [
                            "eval",
                            "--model",
                            str(model_dir),
                            "--pack",
                            str(pack),
                            "--out",
                            str(root / "out_mm.json"),
                            "--coord-mode",
                            "qwen3_norm1000",
                        ]
                    )

            # Empty adapter_sha256 with --require-manifest MUST fail!
            bad_manifest_dir = root / "mlx-empty-sha"
            bad_manifest_dir.mkdir()
            bad_m = json.loads((model_dir / "adapter_manifest.json").read_text())
            bad_m["adapter_sha256"] = {}
            (bad_manifest_dir / "adapter_manifest.json").write_text(json.dumps(bad_m))
            with patch.dict(sys.modules, stub_mods):
                with self.assertRaisesRegex(ValueError, "missing non-empty adapter_sha256"):
                    mlx_eval.main(
                        [
                            "eval",
                            "--model",
                            str(bad_manifest_dir),
                            "--pack",
                            str(pack),
                            "--out",
                            str(root / "out_empty_sha.json"),
                            "--require-manifest",
                        ]
                    )

            # --limit 1 on a 2-row frozen file MUST fail parity because expected_strip_ids comes from full file!
            row2 = dict(row, strip_id="s2")
            (pack / "val.jsonl").write_text(json.dumps(row) + "\n" + json.dumps(row2) + "\n")
            with patch.dict(sys.modules, stub_mods):
                rc_lim = mlx_eval.main(
                    [
                        "eval",
                        "--model",
                        str(model_dir),
                        "--pack",
                        str(pack),
                        "--out",
                        str(root / "out_lim.json"),
                        "--compare-torch",
                        str(torch_ok),
                        "--limit",
                        "1",
                        "--min-parity-strips",
                        "1",
                    ]
                )
            self.assertEqual(rc_lim, 1)
            lim_rep = json.loads((root / "out_lim.json").read_text())
            self.assertEqual(lim_rep["parity"]["missing_from_expected_mlx"], ["s2"])

        ap = mlx_eval.build_arg_parser()
        ns = ap.parse_args(["eval", "--model", "m", "--pack", "p", "--out", "o", "--compare-torch", "t.json"])
        self.assertEqual(ns.min_parity_strips, 30)


class Blocker3GateAndSplitEnforcementTests(unittest.TestCase):
    def _write_valid_manifest_and_gates(self, pack_dir: Path) -> None:
        (pack_dir / "split_manifest.json").write_text(
            json.dumps(
                {
                    "split_verified": True,
                    "dhash_checked": True,
                    "overlaps": {"work_keys": 0, "dhash": 0},
                    "splits": {
                        "train": {"work_keys": ["W_TR1", "W_TR2"]},
                        "val": {"work_keys": ["W_VAL1"]},
                        "diagnostic": {"work_keys": ["W_DIAG1", "W_DIAG2"]},
                        "sealed_fresh_test": {"work_keys": ["W_TEST1", "W_TEST2"]},
                    },
                }
            )
        )
        parity_path = pack_dir / "parity.jsonl"
        if not parity_path.is_file():
            parity_path.write_text("\n".join(json.dumps({"strip_id": f"p{i}", "key": "W_VAL1"}) for i in range(30)) + "\n")
        parity_sha = v2.file_sha256(parity_path)
        parity_n = len(v2.load_jsonl(parity_path))
        dry_input_id = "a" * 64
        adapter_sha = {
            "adapter_config.json": "b" * 64,
            "adapter_model.safetensors": "c" * 64,
        }
        cfg = {
            "model_id": v2.DEFAULT_MODEL_ID,
            "revision": v2.DEFAULT_REVISION,
            "coord_mode": "qwen25_abs",
            "min_pixels": common.V2_MIN_PIXELS,
            "max_pixels": common.V2_MAX_PIXELS,
            "enable_thinking": False,
            "input_id": dry_input_id,
            "adapter_sha256": adapter_sha,
        }
        train_m = v2.aggregate_receipt_metrics(_good_train_receipts(16, 4))
        shift_m = _good_shifted_metrics(4)
        unseen_m = v2.aggregate_receipt_metrics(_good_unseen_receipts(4))
        (pack_dir / "gate_receipts.json").write_text(
            json.dumps(
                {
                    "dry_run": {
                        **cfg,
                        "passed": True,
                        "final_loss": 0.03,
                        "train_metrics": train_m,
                        "shifted_metrics": shift_m,
                        "unseen_metrics": unseen_m,
                        "gate": {"passed": True, "failures": []},
                    },
                    "mlx_parity": {
                        **cfg,
                        "parity_passed": True,
                        "compared_strips": parity_n,
                        "matched_gt_tp_boxes": 12,
                        "unmatched_mlx_boxes": 0,
                        "unmatched_torch_boxes": 0,
                        "grid_match_rate": 1.0,
                        "max_box_delta_pt": 0.4,
                        "parity_tol_pt": 2.0,
                        "parity_jsonl_sha256": parity_sha,
                    },
                }
            )
        )

    def test_remote_cmd_requires_explicit_mode_and_never_forwards_bypass_flags(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            with self.assertRaisesRegex(ValueError, "explicitly set 'mode'"):
                remote.build_note_link_vlm_v2_cmd(d, d, {"pack_type": "note-link-vlm-v2"})
            with self.assertRaisesRegex(ValueError, "explicitly set 'mode'"):
                remote.build_note_link_vlm_v2_cmd(d, d, {"pack_type": "note-link-vlm-v2", "mode": "bogus"})
            cmd = remote.build_note_link_vlm_v2_cmd(
                d,
                d,
                {
                    "pack_type": "note-link-vlm-v2",
                    "mode": "train_full",
                    "skip_gate_check": True,
                    "allow_no_shifted": True,
                    "allow_no_unseen": True,
                    "allow_no_parity": True,
                },
            )
            for forbidden in ("--skip-gate-check", "--allow-no-shifted", "--allow-no-unseen", "--allow-no-parity"):
                self.assertNotIn(forbidden, cmd)

    def test_split_manifest_and_gate_receipts_validation(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            with self.assertRaisesRegex(ValueError, "split_manifest.json"):
                v2.validate_split_manifest(p)
            with self.assertRaisesRegex(ValueError, "gate_receipts.json"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision=v2.DEFAULT_REVISION,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )

            self._write_valid_manifest_and_gates(p)
            v2.validate_split_manifest(
                p,
                train_rows=[{"strip_id": "t1", "key": "W_TR1"}],
                val_rows=[{"strip_id": "v1", "key": "W_VAL1"}],
                parity_rows=[{"strip_id": "p1", "key": "W_VAL1"}],
            )
            v2.validate_gate_receipts(
                p,
                model_id=v2.DEFAULT_MODEL_ID,
                revision=v2.DEFAULT_REVISION,
                coord_mode="qwen25_abs",
                min_pixels=common.V2_MIN_PIXELS,
                max_pixels=common.V2_MAX_PIXELS,
                enable_thinking=False,
            )

            # Astra re-check blocker 3a: same book in all 4 splits under DIFFERENT field names MUST fail!
            (p / "split_manifest.json").write_text(
                json.dumps(
                    {
                        "split_verified": True,
                        "dhash_checked": True,
                        "splits": {
                            "train": {"works": ["SAME_BOOK"]},
                            "val": {"work_keys": ["SAME_BOOK"]},
                            "diagnostic": {"keys": ["SAME_BOOK"]},
                            "sealed_fresh_test": ["SAME_BOOK"],
                        },
                    }
                )
            )
            with self.assertRaisesRegex(ValueError, "overlap"):
                v2.validate_split_manifest(p)

            # Astra re-check blocker 3b: row reconciliation catches leaking train row, contradictory key/work_key, and undeclared image hash!
            self._write_valid_manifest_and_gates(p)
            with self.assertRaisesRegex(ValueError, "non-train split"):
                v2.validate_split_manifest(p, train_rows=[{"strip_id": "t_leak", "key": "W_VAL1"}])
            with self.assertRaisesRegex(ValueError, "not declared"):
                v2.validate_split_manifest(p, train_rows=[{"strip_id": "t_rogue", "key": "W_ROGUE"}])
            with self.assertRaisesRegex(ValueError, "contradictory"):
                v2.validate_split_manifest(p, train_rows=[{"strip_id": "t_contra", "work_key": "W_TR1", "key": "W_VAL1"}])

            (p / "images").mkdir(exist_ok=True)
            Image.new("RGB", (64, 64), "white").save(p / "images" / "unlisted.png")
            sm_h = json.loads((p / "split_manifest.json").read_text())
            sm_h["splits"]["train"]["image_sha256"] = ["0" * 64]
            (p / "split_manifest.json").write_text(json.dumps(sm_h))
            with self.assertRaisesRegex(ValueError, "not in declared"):
                v2.validate_split_manifest(p, train_rows=[{"strip_id": "t_uh", "key": "W_TR1", "image_rel": "images/unlisted.png"}])

            # Float compared_strips (30.5), empty image_sha256: [], omitted capped_count, and partial shift verify (4/5) MUST fail!
            self._write_valid_manifest_and_gates(p)
            sm_empty_h = json.loads((p / "split_manifest.json").read_text())
            sm_empty_h["splits"]["train"]["image_sha256"] = []
            (p / "split_manifest.json").write_text(json.dumps(sm_empty_h))
            with self.assertRaisesRegex(ValueError, "not in declared"):
                v2.validate_split_manifest(p, train_rows=[{"strip_id": "t_eh", "key": "W_TR1", "image_rel": "images/unlisted.png"}])

            self._write_valid_manifest_and_gates(p)
            gr_flt = json.loads((p / "gate_receipts.json").read_text())
            gr_flt["mlx_parity"]["compared_strips"] = 30.5
            (p / "gate_receipts.json").write_text(json.dumps(gr_flt))
            with self.assertRaisesRegex(ValueError, "strict int"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision=v2.DEFAULT_REVISION,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )

            self._write_valid_manifest_and_gates(p)
            gr_part_sh = json.loads((p / "gate_receipts.json").read_text())
            gr_part_sh["dry_run"]["shifted_metrics"]["rows"] = 5
            gr_part_sh["dry_run"]["shifted_metrics"]["scored_rows"] = 5
            gr_part_sh["dry_run"]["shifted_metrics"]["verified_shifted_rows"] = 4
            (p / "gate_receipts.json").write_text(json.dumps(gr_part_sh))
            with self.assertRaisesRegex(ValueError, "shifted_crop_verified"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision=v2.DEFAULT_REVISION,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )

            self._write_valid_manifest_and_gates(p)
            gr_nocap = json.loads((p / "gate_receipts.json").read_text())
            gr_nocap["dry_run"]["unseen_metrics"].pop("capped_count")
            (p / "gate_receipts.json").write_text(json.dumps(gr_nocap))
            with self.assertRaisesRegex(ValueError, "unseen_valid_schema"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision=v2.DEFAULT_REVISION,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )

            # Astra re-check blocker 3c: bare dry_run passed=True without metrics, relaxed tolerance (>2pt), or 30/31 compared_strips MUST fail!
            self._write_valid_manifest_and_gates(p)
            gr_no_metrics = json.loads((p / "gate_receipts.json").read_text())
            gr_no_metrics["dry_run"].pop("shifted_metrics")
            (p / "gate_receipts.json").write_text(json.dumps(gr_no_metrics))
            with self.assertRaisesRegex(ValueError, "independent gate re-verification"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision=v2.DEFAULT_REVISION,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )

            self._write_valid_manifest_and_gates(p)
            gr_tol = json.loads((p / "gate_receipts.json").read_text())
            gr_tol["mlx_parity"]["max_box_delta_pt"] = 3.0
            gr_tol["mlx_parity"]["parity_tol_pt"] = 4.0
            (p / "gate_receipts.json").write_text(json.dumps(gr_tol))
            with self.assertRaisesRegex(ValueError, "max_box_delta_pt < 2.0"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision=v2.DEFAULT_REVISION,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )

            self._write_valid_manifest_and_gates(p)
            (p / "parity.jsonl").write_text("\n".join(json.dumps({"strip_id": f"p{i}", "key": "W_VAL1"}) for i in range(31)) + "\n")
            gr_30 = json.loads((p / "gate_receipts.json").read_text())
            gr_30["mlx_parity"]["parity_jsonl_sha256"] = v2.file_sha256(p / "parity.jsonl")
            gr_30["mlx_parity"]["compared_strips"] = 30
            (p / "gate_receipts.json").write_text(json.dumps(gr_30))
            with self.assertRaisesRegex(ValueError, "compared_strips=30 != pack parity.jsonl rows=31"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision=v2.DEFAULT_REVISION,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )
            (p / "parity.jsonl").unlink()

            # Astra re-check blocker 3c: unrelated input_id / parity_jsonl_sha256 / adapter_sha256 MUST fail!
            gr = json.loads((p / "gate_receipts.json").read_text())
            gr["mlx_parity"]["input_id"] = "f" * 64
            (p / "gate_receipts.json").write_text(json.dumps(gr))
            with self.assertRaisesRegex(ValueError, "input_id mismatch"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision=v2.DEFAULT_REVISION,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )

            self._write_valid_manifest_and_gates(p)
            gr2 = json.loads((p / "gate_receipts.json").read_text())
            gr2["mlx_parity"]["parity_jsonl_sha256"] = "e" * 64
            (p / "gate_receipts.json").write_text(json.dumps(gr2))
            with self.assertRaisesRegex(ValueError, "parity_jsonl_sha256"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision=v2.DEFAULT_REVISION,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )

            # Revision mismatch or unpinned revision fails
            self._write_valid_manifest_and_gates(p)
            with self.assertRaisesRegex(ValueError, "pinned 40-char"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision="main",
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )
            with self.assertRaisesRegex(ValueError, "config mismatch"):
                v2.validate_gate_receipts(
                    p,
                    model_id=v2.DEFAULT_MODEL_ID,
                    revision="0" * 40,
                    coord_mode="qwen25_abs",
                    min_pixels=common.V2_MIN_PIXELS,
                    max_pixels=common.V2_MAX_PIXELS,
                )

    def test_train_full_rejects_empty_val_missing_parity_and_missing_val_gt_before_loading_model(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            (p / "images").mkdir()
            Image.new("RGB", (560, 280), "white").save(p / "images" / "t1.png")
            Image.new("RGB", (560, 280), "gray").save(p / "images" / "v1.png")
            (p / "train.jsonl").write_text('{"strip_id":"s1","key":"W_TR1"}\n')
            (p / "val.jsonl").write_text("")  # empty!
            args = v2.build_arg_parser().parse_args(["--pack", str(p), "--out", str(p / "out"), "--mode", "train_full"])
            with patch.object(v2, "_setup_lora_model", side_effect=AssertionError("must not load model")):
                with self.assertRaisesRegex(ValueError, "non-empty validation split"):
                    v2.run_train_full(args, p, p / "out")

            # Missing parity.jsonl MUST fail upfront before loading model!
            val_no_gt = {
                "strip_id": "v1",
                "key": "W_VAL1",
                "image_rel": "images/v1.png",
                "crop_bounds": [0, 0, 560, 280],
                "scan_size": [2550, 3300],
                "frame": [0.0, 0.0, 1.0, 1.0],
                "to_pdf": [612.0, 0.0, 0.0, -792.0, 0.0, 792.0],
            }
            (p / "val.jsonl").write_text(json.dumps(val_no_gt) + "\n")
            with patch.object(v2, "_setup_lora_model", side_effect=AssertionError("must not load model")):
                with self.assertRaisesRegex(ValueError, "requires non-empty .*parity.jsonl"):
                    v2.run_train_full(args, p, p / "out")

            # Nonempty val.jsonl missing gt_pdf_markers MUST fail upfront even with --allow-no-parity!
            self._write_valid_manifest_and_gates(p)
            train_row = dict(val_no_gt, strip_id="t1", key="W_TR1", image_rel="images/t1.png", crop_px_markers=[])
            (p / "train.jsonl").write_text(json.dumps(train_row) + "\n")
            args_np = v2.build_arg_parser().parse_args(
                ["--pack", str(p), "--out", str(p / "out"), "--mode", "train_full", "--allow-no-parity", "--skip-gate-check"]
            )
            with patch.object(v2, "_setup_lora_model", side_effect=AssertionError("must not load model")):
                with self.assertRaisesRegex(ValueError, "missing required gt_pdf_markers"):
                    v2.run_train_full(args_np, p, p / "out")

        # Verify no fallback promotion of final weights to best_adapter
        src = inspect.getsource(v2.run_train_full)
        self.assertIn("refusing to fall back to unvalidated final weights", src)


class Blocker4EnvPinAndProbePreflightTests(unittest.TestCase):
    def test_unified_transformers_5240_pin_and_torchao_verification(self) -> None:
        self.assertEqual(
            remote.DEFAULT_NOTE_LINK_VLM_V2_PIP,
            (
                "transformers==5.24.0",
                "peft==0.21.2",
                "accelerate==1.16.0",
                "qwen-vl-utils==0.0.14",
                "pillow",
            ),
        )
        src = inspect.getsource(remote.run_note_link_vlm_v2_pack)
        self.assertIn('subprocess.check_call([sys.executable, "-m", "pip", "uninstall", "-y", "-q", "torchao"])', src)
        self.assertIn("verify_note_link_vlm_v2_env()", src)

        # Verify child check fails loudly when torchao is reported present or import fails.
        with patch.object(
            remote.subprocess,
            "run",
            return_value=SimpleNamespace(returncode=1, stdout="", stderr="torchao is still importable after uninstall"),
        ):
            with self.assertRaisesRegex(RuntimeError, "torchao is still importable"):
                remote.verify_note_link_vlm_v2_env()

    def test_probe_preflight_validates_all_models_before_generation(self) -> None:
        calls: list[str] = []

        def fake_cfg(model_id: str, revision: str | None):
            calls.append(f"cfg:{model_id}")
            if "bad" in model_id:
                raise ValueError("Unrecognized model_type 'qwen99'")
            return SimpleNamespace(model_type="qwen2_5_vl", vision_config=SimpleNamespace(patch_size=14))

        def fake_proc(model_id: str, *, revision: str | None, min_pixels: int, max_pixels: int):
            calls.append(f"proc:{model_id}")
            return SimpleNamespace(
                tokenizer=object(),
                image_processor=SimpleNamespace(patch_size=14),
                apply_chat_template=lambda msgs, **kw: "prompt",
            )

        specs_bad = [
            {"key": "q25", "model_id": "Qwen/Qwen2.5-VL-3B-Instruct", "revision": v2.DEFAULT_REVISION, "coord_mode": "qwen25_abs"},
            {"key": "bad", "model_id": "Qwen/bad-model", "revision": "1" * 40, "coord_mode": "qwen3_norm1000"},
        ]
        with self.assertRaisesRegex(ValueError, "qwen99"):
            v2.preflight_probe_models(
                specs_bad,
                default_coord_mode="qwen25_abs",
                default_min_pixels=common.V2_MIN_PIXELS,
                default_max_pixels=common.V2_MAX_PIXELS,
                config_loader=fake_cfg,
                processor_loader=fake_proc,
            )
        self.assertIn("cfg:Qwen/bad-model", calls)

        # Floating revisions (None or 'main') MUST be rejected before model download!
        for bad_rev in (None, "", "main"):
            with self.assertRaisesRegex(ValueError, "pinned 40-char"):
                v2.preflight_probe_models(
                    [{"key": "q25", "model_id": "Qwen/Qwen2.5-VL-3B-Instruct", "revision": bad_rev}],
                    default_coord_mode="qwen25_abs",
                    default_min_pixels=common.V2_MIN_PIXELS,
                    default_max_pixels=common.V2_MAX_PIXELS,
                    config_loader=fake_cfg,
                    processor_loader=fake_proc,
                )

        # Declared patch_size=14 conflicting with model config/processor patch_size=16, or float 14.5, MUST fail!
        with self.assertRaisesRegex(ValueError, "strict int"):
            v2.preflight_probe_models(
                [{"key": "q25", "model_id": v2.DEFAULT_MODEL_ID, "revision": v2.DEFAULT_REVISION, "patch_size": 14.5}],
                default_coord_mode="qwen25_abs",
                default_min_pixels=common.V2_MIN_PIXELS,
                default_max_pixels=common.V2_MAX_PIXELS,
                config_loader=fake_cfg,
                processor_loader=fake_proc,
            )
        with self.assertRaisesRegex(ValueError, "declared patch_size=14 != model patch_size=16"):
            v2.preflight_probe_models(
                [
                    {
                        "key": "q3",
                        "model_id": "Qwen/Qwen3-VL-4B-Instruct",
                        "revision": "1" * 40,
                        "coord_mode": "qwen3_norm1000",
                        "patch_size": 14,
                    }
                ],
                default_coord_mode="qwen3_norm1000",
                default_min_pixels=common.V2_MIN_PIXELS,
                default_max_pixels=common.V2_MAX_PIXELS,
                config_loader=lambda _m, _r: SimpleNamespace(model_type="qwen3_vl", vision_config=SimpleNamespace(patch_size=16)),
                processor_loader=lambda _m, **_kw: SimpleNamespace(
                    tokenizer=object(),
                    image_processor=SimpleNamespace(patch_size=16),
                    apply_chat_template=lambda msgs, **kw: "prompt",
                ),
            )


class Blocker5And6GeometryAndTargetTests(unittest.TestCase):
    def test_swift_xywh_bounds_supported_in_both_torch_and_mlx(self) -> None:
        row_swift = {
            "bounds": {"x": 100, "y": 200, "w": 560, "h": 280},
            "scan_width": 2550,
            "scan_height": 3300,
            "frame": [0.0, 0.0, 1.0, 1.0],
            "to_pdf": [612.0, 0.0, 0.0, -792.0, 0.0, 792.0],
        }
        cb_v2, sz_v2, _, _ = v2.extract_geometry(row_swift)
        cb_mlx, sz_mlx, _, _ = mlx_eval._extract_geometry(row_swift)
        self.assertEqual(cb_v2, [100, 200, 660, 480])
        self.assertEqual(cb_mlx, [100, 200, 660, 480])
        self.assertEqual(sz_v2, (2550, 3300))
        self.assertEqual(sz_mlx, (2550, 3300))

    def test_preflight_dataset_rows_catches_dimension_mismatch_and_missing_targets(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "images").mkdir()
            Image.new("RGB", (560, 280), "white").save(root / "images" / "s1.png")

            good_row = {
                "strip_id": "s1",
                "image_rel": "images/s1.png",
                "bounds": {"x": 100, "y": 200, "w": 560, "h": 280},
                "scan_width": 2550,
                "scan_height": 3300,
                "frame": [0.0, 0.0, 1.0, 1.0],
                "to_pdf": [612.0, 0.0, 0.0, -792.0, 0.0, 792.0],
                "crop_px_markers": [{"label": "14", "bbox_2d": [100, 80, 125, 108]}],
            }
            pf = v2.preflight_dataset_rows([good_row], root, require_geometry=True, require_targets=True)
            self.assertEqual(pf["rows"], 1)
            self.assertEqual(pf["total_target_boxes"], 1)

            # Wrong crop_bounds size vs actual oriented image size fails upfront!
            bad_dim = dict(good_row, bounds={"x": 100, "y": 200, "w": 500, "h": 280})
            with self.assertRaisesRegex(ValueError, "oriented image size"):
                v2.preflight_dataset_rows([bad_dim], root, require_geometry=True, require_targets=True)

            # Missing explicit crop_px_markers / markers MUST NOT default to []!
            missing_target = {k: v for k, v in good_row.items() if k != "crop_px_markers"}
            with self.assertRaisesRegex(ValueError, "missing explicit"):
                v2.preflight_dataset_rows([missing_target], root, require_geometry=True, require_targets=True)

            # Qwen3 512x256 strip with grid [1,16,32] passes preflight when coord_mode='qwen3_norm1000' (patch_size=16)!
            Image.new("RGB", (512, 256), "white").save(root / "images" / "q3.png")
            q3_row = {
                "strip_id": "q3-1",
                "image_rel": "images/q3.png",
                "crop_bounds": [0, 0, 512, 256],
                "scan_size": [2550, 3300],
                "frame": [0.0, 0.0, 1.0, 1.0],
                "to_pdf": [612.0, 0.0, 0.0, -792.0, 0.0, 792.0],
                "coord_mode": "qwen3_norm1000",
                "patch_size": 16,
                "expected_grid_thw": [1, 16, 32],
                "markers": [{"label": "1", "bbox_2d": [100, 100, 140, 180]}],
            }
            pf_q3 = v2.preflight_dataset_rows(
                [q3_row], root, require_geometry=True, require_targets=True, coord_mode="qwen3_norm1000"
            )
            self.assertEqual(pf_q3["patch_size"], 16)
            self.assertEqual(pf_q3["total_target_boxes"], 1)

    def test_resolve_training_markers_crop_px_and_preencoded_validation(self) -> None:
        # crop_px_markers derives processed boxes from actual grid_thw
        row_crop = {"crop_px_markers": [{"label": "14", "bbox_2d": [56, 28, 84, 56]}]}
        res_abs = v2.resolve_training_markers(
            row_crop, img_size=(560, 280), grid_thw=[1, 20, 40], coord_mode="qwen25_abs", patch_size=14
        )
        self.assertEqual(res_abs, [{"bbox_2d": [56, 28, 84, 56], "label": "14"}])

        res_norm = v2.resolve_training_markers(
            row_crop, img_size=(560, 280), grid_thw=[1, 20, 40], coord_mode="qwen3_norm1000", patch_size=14
        )
        self.assertEqual(res_norm, [{"bbox_2d": [100, 100, 150, 200], "label": "14"}])

        # Pre-encoded markers require matching coord_mode, patch_size, expected_grid_thw, and in-range boxes
        pre_ok = {
            "markers": [{"label": "*", "bbox_2d": [10, 10, 25, 25]}],
            "coord_mode": "qwen25_abs",
            "patch_size": 14,
            "expected_grid_thw": [1, 20, 40],
        }
        self.assertEqual(
            v2.resolve_training_markers(
                pre_ok, img_size=(560, 280), grid_thw=[1, 20, 40], coord_mode="qwen25_abs", patch_size=14
            ),
            [{"bbox_2d": [10, 10, 25, 25], "label": "*"}],
        )

        # Grid mismatch fails
        with self.assertRaisesRegex(ValueError, "Grid mismatch"):
            v2.resolve_training_markers(
                pre_ok, img_size=(560, 280), grid_thw=[1, 18, 40], coord_mode="qwen25_abs", patch_size=14
            )
        # Missing coord_mode fails
        pre_no_cm = {k: v for k, v in pre_ok.items() if k != "coord_mode"}
        with self.assertRaisesRegex(ValueError, "coord_mode"):
            v2.resolve_training_markers(
                pre_no_cm, img_size=(560, 280), grid_thw=[1, 20, 40], coord_mode="qwen25_abs", patch_size=14
            )
        # Out-of-bounds pre-encoded box fails
        pre_oob = dict(pre_ok, markers=[{"label": "1", "bbox_2d": [10, 10, 600, 25]}])
        with self.assertRaisesRegex(ValueError, "out of bounds"):
            v2.resolve_training_markers(
                pre_oob, img_size=(560, 280), grid_thw=[1, 20, 40], coord_mode="qwen25_abs", patch_size=14
            )
        # Non-int (float/bool) pre-encoded coords MUST fail strictly (no rounding coercion)!
        pre_float_bool = dict(pre_ok, markers=[{"label": "1", "bbox_2d": [-0.4, False, 2.1, 4]}])
        with self.assertRaisesRegex(ValueError, "strict ints"):
            v2.resolve_training_markers(
                pre_float_bool, img_size=(560, 280), grid_thw=[1, 20, 40], coord_mode="qwen25_abs", patch_size=14
            )


class Blocker7AndImportantFixesTests(unittest.TestCase):
    def test_torch_greedy_decode_overrides_repetition_penalty_and_sampling(self) -> None:
        orig_gcfg = SimpleNamespace(do_sample=True, repetition_penalty=1.05, temperature=0.01, top_p=0.001, top_k=1)
        fake_model = SimpleNamespace(generation_config=orig_gcfg)
        kw = v2.build_torch_greedy_gen_kwargs(fake_model, max_new_tokens=256)
        self.assertFalse(kw["do_sample"])
        self.assertEqual(kw["repetition_penalty"], 1.0)
        self.assertFalse(kw["generation_config"].do_sample)
        self.assertEqual(kw["generation_config"].repetition_penalty, 1.0)
        self.assertIsNone(kw["generation_config"].temperature)
        self.assertIsNone(kw["generation_config"].top_p)
        self.assertIsNone(kw["generation_config"].top_k)
        # Original generation_config is never mutated
        self.assertEqual(orig_gcfg.repetition_penalty, 1.05)

    def test_mlx_decode_special_tokens_parity_and_repetition_penalty_none(self) -> None:
        class _FakeTok:
            all_special_tokens = ["<|im_end|>", "<|endoftext|>"]

            def decode(self, ids, skip_special_tokens=False):
                mapping = {1: "[", 2: "]", 99: "<|im_end|>"}
                if skip_special_tokens:
                    return "".join(mapping[i] for i in ids if i != 99)
                return "".join(mapping[i] for i in ids)

        clean, full = mlx_eval.decode_generated_tokens(_FakeTok(), [1, 2, 99], "")
        self.assertEqual(clean, "[]")
        self.assertEqual(full, "[]<|im_end|>")
        # Fallback when token_ids is empty
        clean_fb, full_fb = mlx_eval.decode_generated_tokens(_FakeTok(), [], "[]<|im_end|>")
        self.assertEqual(clean_fb, "[]")
        self.assertEqual(full_fb, "[]<|im_end|>")
        # Confirm cmd_eval sets repetition_penalty=None and temperature=0.0
        src = inspect.getsource(mlx_eval.cmd_eval)
        self.assertIn("temperature=0.0", src)
        self.assertIn("repetition_penalty=None", src)

    def test_unified_adapter_manifest_write_verify_and_tamper_detection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            ad = Path(tmp) / "best_adapter"
            ad.mkdir()
            (ad / "adapter_config.json").write_text('{"r": 32}\n')
            (ad / "adapter_model.safetensors").write_bytes(b"fake-adapter-weights")

            v2.write_adapter_manifest(
                ad,
                model_id=v2.DEFAULT_MODEL_ID,
                revision=v2.DEFAULT_REVISION,
                coord_mode="qwen25_abs",
                patch_size=14,
                min_pixels=common.V2_MIN_PIXELS,
                max_pixels=common.V2_MAX_PIXELS,
                enable_thinking=False,
                lora_scope="llm_only",
            )
            verified = mlx_eval.load_and_verify_adapter_manifest(
                ad,
                require_adapter_hashes=True,
                expected={"coord_mode": "qwen25_abs", "max_pixels": common.V2_MAX_PIXELS},
            )
            self.assertEqual(verified["lora_scope"], "llm_only")

            # Mismatched coord_mode rejected
            with self.assertRaisesRegex(ValueError, "mismatch"):
                mlx_eval.load_and_verify_adapter_manifest(
                    ad, require_adapter_hashes=True, expected={"coord_mode": "qwen3_norm1000"}
                )

            # Tampered adapter weights rejected
            (ad / "adapter_model.safetensors").write_bytes(b"corrupted-weights")
            with self.assertRaisesRegex(ValueError, "digest mismatch"):
                mlx_eval.load_and_verify_adapter_manifest(ad, require_adapter_hashes=True)

            # Manifest omitting adapter_model.safetensors digest or using floating revision MUST fail!
            m_data = json.loads((ad / "adapter_manifest.json").read_text())
            m_no_weights = dict(m_data, adapter_sha256={"adapter_config.json": m_data["adapter_sha256"]["adapter_config.json"]})
            (ad / "adapter_manifest.json").write_text(json.dumps(m_no_weights))
            with self.assertRaisesRegex(ValueError, "missing required files"):
                mlx_eval.load_and_verify_adapter_manifest(ad, require_adapter_hashes=True)

            m_float_rev = dict(m_data, revision="main")
            (ad / "adapter_manifest.json").write_text(json.dumps(m_float_rev))
            with self.assertRaisesRegex(ValueError, "pinned 40-char"):
                mlx_eval.load_and_verify_adapter_manifest(ad, require_adapter_hashes=False)

    def test_consistent_memory_units_bytes_gb_and_gib(self) -> None:
        nbytes = 4 * (1024**3)  # exactly 4.0 GiB = 4.294967296 GB
        mem = mlx_eval.format_memory_metrics(
            peak_mlx_bytes=nbytes,
            peak_rss_bytes=2 * (1024**3),
            phys_footprint_bytes=3 * (1024**3),
            lifetime_max_phys_footprint_bytes=nbytes,
            vm_swap_bytes=150 * 1024 * 1024,
            vm_swap_start_bytes=100 * 1024 * 1024,
            vm_swap_max_bytes=150 * 1024 * 1024,
        )
        self.assertEqual(mem["peak_mlx_bytes"], nbytes)
        self.assertAlmostEqual(mem["peak_mlx_gib"], 4.0, places=4)
        self.assertAlmostEqual(mem["peak_mlx_gb"], 4.295, places=3)
        self.assertEqual(mem["vm_swap_delta_bytes"], 50 * 1024 * 1024)
        self.assertEqual(mem["ri_lifetime_max_phys_footprint"], nbytes)

    def test_resume_signature_and_mid_epoch_loss_accounting_present(self) -> None:
        src = inspect.getsource(v2.run_train_full)
        self.assertIn('"enable_thinking": bool(args.enable_thinking)', src)
        self.assertIn('"max_new_tokens": int(args.max_new_tokens)', src)
        self.assertIn('"epoch_raw_ce_sum": ep_raw_ce_sum', src)
        self.assertIn('"epoch_loss_sum": ep_loss_sum', src)
        self.assertIn('"epoch_rows_seen": ep_rows_seen', src)

    def test_patch_preprocessor_config_parse_swap_and_percentile(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            (d / "preprocessor_config.json").write_text(json.dumps({"min_pixels": 200704, "max_pixels": 1000000}))
            patched = mlx_eval.patch_preprocessor_config(d, min_pixels=common.V2_MIN_PIXELS, max_pixels=common.V2_MAX_PIXELS)
            self.assertEqual(patched["min_pixels"], common.V2_MIN_PIXELS)
            self.assertEqual(patched["max_pixels"], common.V2_MAX_PIXELS)
            self.assertEqual(patched["size"]["shortest_edge"], common.V2_MIN_PIXELS)
            self.assertEqual(patched["size"]["longest_edge"], common.V2_MAX_PIXELS)

        s = "total = 6144.00M  used = 4691.44M  free = 1452.56M  (encrypted)"
        self.assertEqual(mlx_eval.parse_vm_swap_bytes(s), round(4691.44 * 1024 * 1024))
        self.assertAlmostEqual(mlx_eval.percentile([1.0, 2.0, 3.0, 4.0, 5.0], 90.0), 4.6)


class RunPackRemoteTests(unittest.TestCase):
    def test_scripts_compile_cleanly(self) -> None:
        for script in (
            COLAB_DIR / "run_pack_remote.py",
            COLAB_DIR / "note_link_vlm_v2_train.py",
            HERE / "note_link_vlm_mlx_eval.py",
        ):
            with self.subTest(script=script.name):
                py_compile.compile(str(script), doraise=True)

    def test_pack_type_detection_for_note_link_vlm_v2_and_existing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            p_v2 = root / "pack-v2"
            p_v2.mkdir()
            (p_v2 / "colab-pack.json").write_text(json.dumps({"pack_type": "note-link-vlm-v2", "mode": "dry_run_overfit"}))
            self.assertEqual(remote.pack_type(p_v2)[0], "note-link-vlm-v2")

            p_v1 = root / "pack-v1"
            p_v1.mkdir()
            (p_v1 / "colab-pack.json").write_text(json.dumps({"pack_type": "note-link-vlm", "mode": "pilot"}))
            self.assertEqual(remote.pack_type(p_v1)[0], "note-link-vlm")

            p_ocr = root / "pack-ocr"
            p_ocr.mkdir()
            (p_ocr / "candidates.json").write_text("[]")
            self.assertEqual(remote.pack_type(p_ocr)[0], "vllm-ocr")

    def test_digest_keyed_clean_staging_requires_freeze_and_prevents_revision_mixing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "my-v2-pack"
            local_root = root / "content"
            src.mkdir()

            # Missing freeze.json must fail loudly
            (src / "colab-pack.json").write_text(json.dumps({"pack_type": "note-link-vlm-v2", "mode": "dry_run_overfit"}))
            with self.assertRaisesRegex(RuntimeError, "missing required freeze.json"):
                remote.stage_note_link_vlm_v2_local(src, local_root)

            def _build_pack(img_name: str, payload: bytes) -> None:
                img_staging = root / f"stage_{img_name}"
                (img_staging / "images").mkdir(parents=True, exist_ok=True)
                (img_staging / "images" / img_name).write_bytes(payload)
                with tarfile.open(src / "images.tar", "w") as tf:
                    tf.add(img_staging / "images" / img_name, arcname=f"images/{img_name}")
                (src / "note_link_vlm_v2_train.py").write_text("# stub\n")
                files_digests = {
                    rel: hashlib.sha256((src / rel).read_bytes()).hexdigest()
                    for rel in ("colab-pack.json", "note_link_vlm_v2_train.py", "images.tar")
                }
                (src / "freeze.json").write_text(json.dumps({"files": files_digests}))

            _build_pack("rev1.png", b"rev1-bytes")
            dir1, meta1, id1 = remote.stage_note_link_vlm_v2_local(src, local_root)
            self.assertEqual(dir1.name, f"my-v2-pack-{id1[:12]}")
            self.assertTrue((dir1 / "images" / "rev1.png").is_file())
            self.assertEqual(meta1["mode"], "dry_run_overfit")

            # Revision 2 gets a distinct digest-keyed folder with zero rev1 leakage!
            _build_pack("rev2.png", b"rev2-bytes")
            dir2, _, id2 = remote.stage_note_link_vlm_v2_local(src, local_root)
            self.assertNotEqual(id1, id2)
            self.assertEqual(dir2.name, f"my-v2-pack-{id2[:12]}")
            self.assertTrue((dir2 / "images" / "rev2.png").is_file())
            self.assertFalse((dir2 / "images" / "rev1.png").exists())

            # Tampered frozen file rejected
            (src / "colab-pack.json").write_text('{"pack_type": "note-link-vlm-v2", "mode": "dry_run_overfit", "x": 1}')
            with self.assertRaisesRegex(RuntimeError, "pack digest mismatch"):
                remote.stage_note_link_vlm_v2_local(src, root / "content_tamper")

            # Mispacked images.tar trying to overwrite a verified top-level file MUST fail!
            src_evil = root / "evil-pack"
            src_evil.mkdir()
            (src_evil / "colab-pack.json").write_text(json.dumps({"pack_type": "note-link-vlm-v2", "mode": "dry_run_overfit"}))
            evil_override = root / "override.json"
            evil_override.write_text('{"pack_type": "note-link-vlm-v2", "mode": "train_full"}')
            with tarfile.open(src_evil / "images.tar", "w") as tf:
                tf.add(evil_override, arcname="colab-pack.json")
            evil_digests = {
                rel: hashlib.sha256((src_evil / rel).read_bytes()).hexdigest()
                for rel in ("colab-pack.json", "images.tar")
            }
            (src_evil / "freeze.json").write_text(json.dumps({"files": evil_digests}))
            with self.assertRaisesRegex(RuntimeError, "strictly under 'images/'"):
                remote.stage_note_link_vlm_v2_local(src_evil, root / "content_evil")


class DirectMlxMergeTests(unittest.TestCase):
    def test_merge_peft_lora_numerical_parity_prefix_mapping_and_rslora(self) -> None:
        import math
        import numpy as np

        rng = np.random.default_rng(1234)
        base_weights = {
            "language_model.model.layers.0.self_attn.q_proj.weight": rng.standard_normal((16, 12)).astype(np.float32),
            "language_model.model.layers.0.mlp.down_proj.weight": rng.standard_normal((12, 16)).astype(np.float32),
            "language_model.model.layers.0.linear_attn.in_proj_qkv.weight": rng.standard_normal((18, 12)).astype(np.float32),
            "vision_tower.merger.mlp.0.weight": rng.standard_normal((10, 8)).astype(np.float32),
            "vision_tower.merger.linear_fc1.weight": rng.standard_normal((14, 10)).astype(np.float32),
            "vision_tower.blocks.0.attn.qkv.weight": rng.standard_normal((8, 8)).astype(np.float32),
        }

        # Mix transformers 5.x (`model.language_model.`, `model.visual.`),
        # transformers 4.x (`model.`, `visual.`), and `.default.weight` suffixes.
        specs = [
            (
                "base_model.model.model.language_model.layers.0.self_attn.q_proj",
                "language_model.model.layers.0.self_attn.q_proj.weight",
                4,
                8.0,
            ),
            (
                "base_model.model.model.layers.0.mlp.down_proj",
                "language_model.model.layers.0.mlp.down_proj.weight",
                8,  # overridden via rank_pattern
                24.0,  # overridden via alpha_pattern
            ),
            (
                "base_model.model.model.language_model.layers.0.linear_attn.in_proj_qkv",
                "language_model.model.layers.0.linear_attn.in_proj_qkv.weight",
                4,
                8.0,
            ),
            (
                "base_model.model.visual.merger.mlp.0",
                "vision_tower.merger.mlp.0.weight",
                4,
                8.0,
            ),
            (
                "base_model.model.model.visual.merger.linear_fc1",
                "vision_tower.merger.linear_fc1.weight",
                4,
                8.0,
            ),
        ]

        adapter_weights: dict[str, np.ndarray] = {}
        expected_std: dict[str, np.ndarray] = {}
        expected_rs: dict[str, np.ndarray] = {}
        for peft_prefix, mlx_key, r_eff, alpha_eff in specs:
            out_f, in_f = base_weights[mlx_key].shape
            a = rng.standard_normal((r_eff, in_f)).astype(np.float32) * 0.1
            b = rng.standard_normal((out_f, r_eff)).astype(np.float32) * 0.1
            adapter_weights[f"{peft_prefix}.lora_A.weight"] = a
            adapter_weights[f"{peft_prefix}.lora_B.weight"] = b
            delta = b @ a
            expected_std[mlx_key] = base_weights[mlx_key] + (alpha_eff / r_eff) * delta
            expected_rs[mlx_key] = base_weights[mlx_key] + (alpha_eff / math.sqrt(r_eff)) * delta

        cfg_base = {
            "peft_type": "LORA",
            "r": 4,
            "lora_alpha": 8,
            "use_rslora": False,
            "rank_pattern": {"down_proj": 8},
            "alpha_pattern": {".*down_proj$": 24},
        }
        stats: dict = {}
        merged_std = mlx_eval.merge_peft_lora_into_weights(
            base_weights, adapter_weights, cfg_base, stats_out=stats
        )
        self.assertEqual(stats["merged_tensors"], len(specs))
        for _, mlx_key, _, _ in specs:
            max_diff = float(np.max(np.abs(merged_std[mlx_key] - expected_std[mlx_key])))
            self.assertLess(max_diff, 1e-6, f"{mlx_key} max_diff={max_diff}")
        # Untouched tensor remains identical
        np.testing.assert_array_equal(
            merged_std["vision_tower.blocks.0.attn.qkv.weight"],
            base_weights["vision_tower.blocks.0.attn.qkv.weight"],
        )

        # rsLoRA scaling: alpha / sqrt(r)
        cfg_rs = dict(cfg_base, use_rslora=True)
        merged_rs = mlx_eval.merge_peft_lora_into_weights(base_weights, adapter_weights, cfg_rs)
        for _, mlx_key, _, _ in specs:
            max_diff = float(np.max(np.abs(merged_rs[mlx_key] - expected_rs[mlx_key])))
            self.assertLess(max_diff, 1e-6, f"rsLoRA {mlx_key} max_diff={max_diff}")

        # .lora_A.default.weight / .lora_B.default.weight naming + float16 dtype preservation
        base_f16 = {"language_model.model.layers.0.self_attn.q_proj.weight": base_weights["language_model.model.layers.0.self_attn.q_proj.weight"].astype(np.float16)}
        a0 = adapter_weights["base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight"]
        b0 = adapter_weights["base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.weight"]
        merged_f16 = mlx_eval.merge_peft_lora_into_weights(
            base_f16,
            {
                "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.default.weight": a0,
                "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.default.weight": b0,
            },
            {"peft_type": "LORA", "r": 4, "lora_alpha": 8},
        )
        self.assertEqual(merged_f16["language_model.model.layers.0.self_attn.q_proj.weight"].dtype, np.float16)

    def test_merge_peft_lora_strict_error_rejections(self) -> None:
        import numpy as np

        w = np.zeros((8, 6), dtype=np.float32)
        a = np.ones((4, 6), dtype=np.float32)
        b = np.ones((8, 4), dtype=np.float32)
        base = {"language_model.model.layers.0.self_attn.q_proj.weight": w}
        ok_cfg = {"peft_type": "LORA", "r": 4, "lora_alpha": 8}

        # 1. Unmatched LoRA target key
        with self.assertRaisesRegex(ValueError, "did not match any base weight"):
            mlx_eval.merge_peft_lora_into_weights(
                base,
                {
                    "base_model.model.model.language_model.layers.99.self_attn.q_proj.lora_A.weight": a,
                    "base_model.model.model.language_model.layers.99.self_attn.q_proj.lora_B.weight": b,
                },
                ok_cfg,
            )

        # 2. Missing lora_B (unpaired lora_A)
        with self.assertRaisesRegex(ValueError, "Unpaired LoRA tensors"):
            mlx_eval.merge_peft_lora_into_weights(
                base,
                {"base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight": a},
                ok_cfg,
            )

        # 3. Rank mismatch
        with self.assertRaisesRegex(ValueError, "rank mismatch"):
            mlx_eval.merge_peft_lora_into_weights(
                base,
                {
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight": np.ones((2, 6), dtype=np.float32),
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.weight": np.ones((8, 2), dtype=np.float32),
                },
                ok_cfg,
            )

        # 4. Shape mismatch
        with self.assertRaisesRegex(ValueError, "shape mismatch"):
            mlx_eval.merge_peft_lora_into_weights(
                base,
                {
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight": np.ones((4, 5), dtype=np.float32),
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.weight": b,
                },
                ok_cfg,
            )

        # 5. Unsupported DoRA (lora_magnitude_vector tensor AND use_dora=True config)
        with self.assertRaisesRegex(ValueError, "DoRA"):
            mlx_eval.merge_peft_lora_into_weights(
                base,
                {
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight": a,
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.weight": b,
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_magnitude_vector": np.ones((8,), dtype=np.float32),
                },
                ok_cfg,
            )
        with self.assertRaisesRegex(ValueError, "DoRA"):
            mlx_eval.merge_peft_lora_into_weights(
                base,
                {
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight": a,
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.weight": b,
                },
                dict(ok_cfg, use_dora=True),
            )

        # 6. Unsupported modules_to_save (config AND tensor key)
        with self.assertRaisesRegex(ValueError, "modules_to_save"):
            mlx_eval.merge_peft_lora_into_weights(
                base,
                {
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight": a,
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.weight": b,
                },
                dict(ok_cfg, modules_to_save=["lm_head"]),
            )
        with self.assertRaisesRegex(ValueError, "modules_to_save"):
            mlx_eval.merge_peft_lora_into_weights(
                base,
                {
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight": a,
                    "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.weight": b,
                    "base_model.model.lm_head.modules_to_save.default.weight": w,
                },
                ok_cfg,
            )

    def test_disk_preflight_and_direct_mlx_merge_cli_flag_and_flow(self) -> None:
        import types
        import numpy as np

        parser = mlx_eval.build_arg_parser()
        parsed_default = parser.parse_args(["merge-convert", "--adapter", "/tmp/a", "--out", "/tmp/o"])
        self.assertFalse(parsed_default.direct_mlx_merge)
        parsed_direct = parser.parse_args(
            ["merge-convert", "--adapter", "/tmp/a", "--out", "/tmp/o", "--direct-mlx-merge", "--bits", "4", "8"]
        )
        self.assertTrue(parsed_direct.direct_mlx_merge)
        self.assertEqual(parsed_direct.bits, [4, 8])

        # Disk guard: 14 GiB free rejects non-direct HF merge for [4, 8], but accepts --direct-mlx-merge!
        with tempfile.TemporaryDirectory() as tmp:
            out_dir = Path(tmp) / "out"
            out_dir.mkdir()
            with self.assertRaisesRegex(RuntimeError, "--direct-mlx-merge"):
                mlx_eval.check_merge_convert_disk_space(
                    out_dir, bits_list=[4, 8], direct_mlx_merge=False, free_bytes=14 * (1024**3)
                )
            ok_info = mlx_eval.check_merge_convert_disk_space(
                out_dir, bits_list=[4, 8], direct_mlx_merge=True, free_bytes=14 * (1024**3)
            )
            self.assertTrue(ok_info["ok"])
            self.assertTrue(ok_info["direct_mlx_merge"])

            # End-to-end stubbed --direct-mlx-merge writes mlx-8bit/ with ZERO merged/ dir on disk.
            base_dir = Path(tmp) / "base_snap"
            base_dir.mkdir()
            (base_dir / "config.json").write_text(json.dumps({"model_type": "qwen2_5_vl", "torch_dtype": "bfloat16"}))
            (base_dir / "tokenizer_config.json").write_text(json.dumps({"model_max_length": 32768}))
            (base_dir / "preprocessor_config.json").write_text(json.dumps({"min_pixels": 3136, "max_pixels": 1000000}))

            adapter_dir = Path(tmp) / "adapter"
            adapter_dir.mkdir()
            (adapter_dir / "adapter_config.json").write_text(json.dumps({"peft_type": "LORA", "r": 2, "lora_alpha": 4}))
            (adapter_dir / "adapter_model.safetensors").write_bytes(b"stub-safetensors")
            manifest = {
                "model_id": str(base_dir),
                "revision": "local",
                "coord_mode": "qwen25_abs",
                "patch_size": 14,
                "min_pixels": common.V2_MIN_PIXELS,
                "max_pixels": common.V2_MAX_PIXELS,
                "enable_thinking": False,
                "lora_scope": "llm_only",
                "adapter_sha256": {
                    "adapter_config.json": hashlib.sha256((adapter_dir / "adapter_config.json").read_bytes()).hexdigest(),
                    "adapter_model.safetensors": hashlib.sha256((adapter_dir / "adapter_model.safetensors").read_bytes()).hexdigest(),
                },
            }
            (adapter_dir / "adapter_manifest.json").write_text(json.dumps(manifest))

            w_init = np.zeros((4, 4), dtype=np.float32)
            a_wt = np.ones((2, 4), dtype=np.float32)
            b_wt = np.ones((4, 2), dtype=np.float32)

            class _FakeModel:
                def __init__(self):
                    self._params = {"language_model.model.layers.0.self_attn.q_proj.weight": w_init.copy()}

                def parameters(self):
                    return dict(self._params)

                def update(self, new_params):
                    self._params.update(new_params)

            class _FakeProc:
                def save_pretrained(self, path):
                    (Path(path) / "tokenizer.json").write_text("{}")

            captured_quant: dict = {}

            def _fake_quantize(model, config, group_size, bits, mode="affine", quant_predicate=None):
                captured_quant["bits"] = bits
                captured_quant["group_size"] = group_size
                captured_quant["mode"] = mode
                captured_quant["skip_vision"] = not quant_predicate("vision_tower.blocks.0.attn.qkv", object())
                captured_quant["quant_llm"] = bool(quant_predicate("language_model.model.layers.0.self_attn.q_proj", object()))
                captured_quant["merged_w"] = model._params["language_model.model.layers.0.self_attn.q_proj.weight"].copy()
                out_cfg = dict(config)
                out_cfg["quantization"] = {"group_size": group_size, "bits": bits, "mode": mode}
                out_cfg["quantization_config"] = out_cfg["quantization"]
                return model, out_cfg

            def _fake_save_weights(path, model, donate_weights=True):
                Path(path).mkdir(parents=True, exist_ok=True)
                (Path(path) / "model.safetensors").write_bytes(b"mlx-quant-weights")

            def _fake_save_config(cfg, config_path):
                Path(config_path).write_text(json.dumps(cfg, indent=2))

            mlx_mod = types.ModuleType("mlx")
            mx_mod = types.ModuleType("mlx.core")
            mx_mod.set_cache_limit = lambda _n: None
            mx_mod.clear_cache = lambda: None
            mx_mod.bfloat16 = np.float32
            mx_mod.floating = np.floating
            mx_mod.issubdtype = np.issubdtype
            mx_mod.load = lambda _p: {
                "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_A.weight": a_wt,
                "base_model.model.model.language_model.layers.0.self_attn.q_proj.lora_B.weight": b_wt,
            }
            mlx_utils = types.ModuleType("mlx.utils")
            mlx_utils.tree_flatten = lambda d: list(d.items())
            mlx_utils.tree_unflatten = lambda pairs: dict(pairs)
            mlx_utils.tree_map_with_path = lambda fn, d: {k: fn(k, v) for k, v in d.items()}
            mlx_mod.core = mx_mod
            mlx_mod.utils = mlx_utils

            mlx_vlm_mod = types.ModuleType("mlx_vlm")
            mlx_vlm_qu = types.ModuleType("mlx_vlm.quant_utils")
            mlx_vlm_qu.quantize_model = _fake_quantize
            mlx_vlm_u = types.ModuleType("mlx_vlm.utils")
            mlx_vlm_u.MODEL_CONVERSION_DTYPES = ["float16", "bfloat16", "float32"]
            mlx_vlm_u.fetch_from_hub = lambda p, lazy=True, trust_remote_code=False: (
                _FakeModel(),
                json.loads((Path(p) / "config.json").read_text()),
                _FakeProc(),
            )
            mlx_vlm_u.save_weights = _fake_save_weights
            mlx_vlm_u.save_config = _fake_save_config
            mlx_vlm_u.skip_multimodal_module = lambda path: "vision" in path
            ms_mod = types.ModuleType("model_store")
            ms_mod.use = lambda: None
            ms_mod.snapshot = lambda repo, rev: Path(repo)

            stub_mods = {
                "mlx": mlx_mod,
                "mlx.core": mx_mod,
                "mlx.utils": mlx_utils,
                "mlx_vlm": mlx_vlm_mod,
                "mlx_vlm.quant_utils": mlx_vlm_qu,
                "mlx_vlm.utils": mlx_vlm_u,
                "model_store": ms_mod,
            }
            with patch.dict(sys.modules, stub_mods):
                rc = mlx_eval.main(
                    [
                        "merge-convert",
                        "--adapter",
                        str(adapter_dir),
                        "--out",
                        str(out_dir),
                        "--bits",
                        "8",
                        "--direct-mlx-merge",
                    ]
                )
            self.assertEqual(rc, 0)
            # Zero intermediate merged/ BF16 directory created!
            self.assertFalse((out_dir / "merged").exists())
            target_8 = out_dir / "mlx-8bit"
            self.assertTrue((target_8 / "model.safetensors").is_file())
            self.assertEqual(captured_quant["bits"], 8)
            self.assertEqual(captured_quant["group_size"], 64)
            self.assertEqual(captured_quant["mode"], "affine")
            self.assertTrue(captured_quant["skip_vision"])
            self.assertTrue(captured_quant["quant_llm"])
            # Merged weight = 0 + (4/2) * (ones(4,2) @ ones(2,4)) = 2 * 2 = 4.0 everywhere
            np.testing.assert_allclose(captured_quant["merged_w"], np.full((4, 4), 4.0, dtype=np.float32), atol=1e-6)

            meta = json.loads((target_8 / "conversion_meta.json").read_text())
            self.assertEqual(meta["merge_mode"], "direct_mlx")
            self.assertEqual(meta["merged_lora_tensors"], 1)
            cfg_out = json.loads((target_8 / "config.json").read_text())
            self.assertEqual(cfg_out["quantization"], {"group_size": 64, "bits": 8, "mode": "affine"})
            preproc = json.loads((target_8 / "preprocessor_config.json").read_text())
            self.assertEqual(preproc["min_pixels"], common.V2_MIN_PIXELS)
            self.assertEqual(preproc["max_pixels"], common.V2_MAX_PIXELS)
            summary = json.loads((out_dir / "merge_convert_summary.json").read_text())
            self.assertEqual(summary["merge_mode"], "direct_mlx")
            self.assertIsNone(summary["merged_dir"])


if __name__ == "__main__":
    unittest.main()
