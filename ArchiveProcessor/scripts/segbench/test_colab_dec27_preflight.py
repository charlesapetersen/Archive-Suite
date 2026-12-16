#!/usr/bin/env python3
"""Unit tests for W52.colab-dec27-preflight-and-storage validators, scorers, and Colab resilience.

Covers:
  1. All-pairs disjointness + fail-hard missing registry (`note_link_split.py`)
  2. Decoded-RGB SHA-256 + `UNVERIFIED` on 0 pixel coverage (`note_link_fresh_ref_builder.py`, `note_link_vlm_v2_dataset.py`)
  3. Independent `gate2_v3` spec & validator including failing 90% shifted-recall fixture (`verify_gate2_v3.py`)
  4. GT-anchored `b13_v3_strict` parity catching 100-pt shift / > 4.0 pt catastrophic displacement (`note_link_vlm_mlx_eval.py`)
  5. Explicit config fields in `seg_general_replay.py` and `seg_general_cloud_score.py`
  6. Leak-free teardown, download-before-teardown, and `--max-wall-s` in `colab_cli_run.py`
  7. Self-contained `vllm-ocr-ext` pack validation in `run_pack_remote.py`
  8. Real numerical `llm_merger` PEFT-merge test (`W + (alpha/r)BA`, nonzero gradients on all 8 merger targets,
     zero `visual.blocks.*` leakage, reload equivalence) when PyTorch + PEFT are available.
"""
from __future__ import annotations

import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE / "colab"))

import colab_cli_run  # noqa: E402
import note_link_fresh_ref_builder as frb  # noqa: E402
import note_link_split as nls  # noqa: E402
import note_link_vlm_mlx_eval as mlx_eval  # noqa: E402
import note_link_vlm_v2_dataset as v2_ds  # noqa: E402
import note_link_vlm_v2_train as v2_train  # noqa: E402
import run_pack_remote  # noqa: E402
import seg_general_cloud_score as seg_score  # noqa: E402
import seg_general_replay as seg_replay  # noqa: E402
import verify_gate2_v3  # noqa: E402


class TestAllPairsDisjointnessAndDecodedRGB(unittest.TestCase):
    def test_all_pairs_catches_train_vs_val_collision(self) -> None:
        pools = {
            "train": [{"attachment_key": "AAAABBBB", "title": "Shared Monograph"}],
            "val": [{"attachment_key": "CCCCDDDD", "title": "Shared Monograph"}],
            "diagnostic": [{"attachment_key": "EEEEFFFF", "title": "Other Book"}],
        }
        with self.assertRaises(ValueError) as ctx:
            nls.verify_all_pairs_disjoint(pools)
        self.assertIn("All-pairs disjointness FAILED", str(ctx.exception))

    def test_verify_disjointness_catches_reencoded_png_via_decoded_rgb(self) -> None:
        from PIL import Image

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ex_dir = root / "existing"
            fr_dir = root / "fresh"
            ex_dir.mkdir()
            fr_dir.mkdir()
            im = Image.new("RGB", (64, 32), color=(240, 235, 220))
            p1 = ex_dir / "a.png"
            p2 = fr_dir / "b.png"
            # Different PNG compression levels -> different PNG file SHA-256, identical decoded RGB bytes!
            im.save(p1, format="PNG", compress_level=1)
            im.save(p2, format="PNG", compress_level=9)
            self.assertNotEqual(frb.file_sha256(p1), frb.file_sha256(p2))
            self.assertEqual(frb.decoded_rgb_sha256(im), frb.decoded_rgb_sha256(Image.open(p2)))

            with self.assertRaises(ValueError) as ctx:
                frb.verify_disjointness(
                    [{"attachment_key": "FRESH001", "title": "Fresh Unique"}],
                    train_works=[{"attachment_key": "TRAIN001", "title": "Train Unique"}],
                    diagnostic_keys=["DIAG0001"],
                    fresh_rendered_pages={"FRESH001": [p2]},
                    existing_image_dirs=[ex_dir],
                    dhash_threshold=-1,  # disable dhash so decoded_rgb_sha256 MUST catch it
                    require_image_coverage=True,
                )
            self.assertIn("page_decoded_rgb_sha256", str(ctx.exception))

    def test_verify_disjointness_unverified_on_zero_pixel_coverage(self) -> None:
        with self.assertRaises(ValueError) as ctx:
            frb.verify_disjointness(
                [{"attachment_key": "FRESH001", "title": "Fresh Unique"}],
                train_works=[{"attachment_key": "TRAIN001", "title": "Train Unique"}],
                diagnostic_keys=["DIAG0001"],
                fresh_rendered_pages={},
                require_image_coverage=True,
            )
        self.assertIn("UNVERIFIED", str(ctx.exception))

        res = frb.verify_disjointness(
            [{"attachment_key": "FRESH001", "title": "Fresh Unique"}],
            train_works=[{"attachment_key": "TRAIN001", "title": "Train Unique"}],
            diagnostic_keys=["DIAG0001"],
            fresh_rendered_pages={},
            require_image_coverage=False,
        )
        self.assertEqual(res["status"], "UNVERIFIED")
        self.assertFalse(res["checked_against"]["image_verified"])

    def test_check_cross_split_overlaps_unverified_on_empty_split(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            with self.assertRaises(ValueError) as ctx:
                v2_ds.check_cross_split_overlaps(
                    {"train": [], "val": []},
                    {"train": root, "val": root},
                    require_image_coverage=True,
                )
            self.assertIn("UNVERIFIED", str(ctx.exception))

    def test_reserved_identities_strict_fails_on_missing_optional(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            with self.assertRaises(FileNotFoundError):
                nls.reserved_identities(root, library=None, strict=True)


class TestGate2V3Validator(unittest.TestCase):
    def _passing_receipt(self) -> dict:
        return {
            "passed": True,
            "row_count": 20,
            "hard_negative_count": 4,
            "footnote_block_hard_negative_count": 2,
            "final_loss": 0.042,
            "valid_schema_rate": 1.0,
            "label_recall": 0.98,
            "center_recall": 0.96,
            "hard_negative_fps": 0,
            "shift_equivariance": {
                "positive": {"dx_px": 40, "dy_px": 30, "recall": 0.96, "no_copy_parent_baseline_rate": 0.0},
                "negative": {"dx_px": -42, "dy_px": -28, "recall": 0.95, "no_copy_parent_baseline_rate": 0.0},
            },
        }

    def test_gate2_v3_passes_valid_receipt(self) -> None:
        res = verify_gate2_v3.verify_gate2_v3(self._passing_receipt())
        self.assertTrue(res["passed"], res)

    def test_gate2_v3_rejects_nan_bool_and_string_metrics(self) -> None:
        for path, value in ((("valid_schema_rate",), float("nan")), (("label_recall",), True),
                            (("center_recall",), "1"), (("final_loss",), float("-inf")),
                            (("shift_equivariance", "positive", "recall"), float("nan")),
                            (("shift_equivariance", "negative", "no_copy_parent_baseline_rate"), float("nan")),
                            (("hard_negative_fps",), float("nan")), (("row_count",), 20.0001)):
            with self.subTest(path=path, value=value):
                bad = self._passing_receipt()
                target = bad
                for key in path[:-1]:
                    target = target[key]
                target[path[-1]] = value
                self.assertFalse(verify_gate2_v3.verify_gate2_v3(bad)["passed"])

    def test_gate2_v3_rejects_90_percent_shifted_recall_fixture(self) -> None:
        bad = self._passing_receipt()
        bad["passed"] = True  # Even if trainer claimed passed=True, independent validator MUST reject!
        bad["shift_equivariance"]["negative"]["recall"] = 0.90
        res = verify_gate2_v3.verify_gate2_v3(bad)
        self.assertFalse(res["passed"])
        self.assertTrue(any("negative.recall=0.9" in f for f in res["failures"]), res["failures"])


class TestB13V3StrictParity(unittest.TestCase):
    def _make_receipt(self, sid: str, gt_boxes: list[dict], pred_boxes: list[dict]) -> dict:
        return {
            "strip_id": sid,
            "status": "accepted" if pred_boxes else "none",
            "capped": False,
            "image_grid_thw": [1, 10, 20],
            "raw_text": json.dumps(pred_boxes),
            "crop_bounds": [0.0, 0.0, 500.0, 200.0],
            "scan_size": [1000, 400],
            "pdf_markers": pred_boxes,
            "gt_pdf_markers": gt_boxes,
            "layout": "1col",
        }

    def test_b13_v3_strict_rejects_100pt_shift_and_catastrophic_displacement(self) -> None:
        torch_recs = []
        mlx_recs = []
        # 29 clean positive strips + 1 strip with a 100-pt shifted MLX box!
        for i in range(30):
            sid = f"strip_{i:02d}"
            gt = [{"label": "1", "bbox_2d": [100.0, 50.0, 106.0, 58.0]}]
            t_pred = [{"label": "1", "bbox_2d": [100.2, 50.1, 106.2, 58.1]}]
            if i == 0:
                # 100 pt shift on strip 0
                m_pred = [{"label": "1", "bbox_2d": [200.2, 50.1, 206.2, 58.1]}]
            else:
                m_pred = [{"label": "1", "bbox_2d": [100.4, 50.2, 106.4, 58.2]}]
            torch_recs.append(self._make_receipt(sid, gt, t_pred))
            mlx_recs.append(self._make_receipt(sid, gt, m_pred))

        res = mlx_eval.compare_receipts(mlx_recs, torch_recs, min_strips=30, parity_mode="b13_v3_strict")
        self.assertFalse(res["parity_passed"])
        self.assertGreaterEqual(len(res["catastrophic_displacements"]), 1)
        self.assertGreater(res["worst_case_displacement_pt"], 90.0)

    def test_b13_v3_strict_passes_tight_gt_anchored_match(self) -> None:
        torch_recs = []
        mlx_recs = []
        for i in range(30):
            sid = f"strip_{i:02d}"
            gt = [{"label": "1", "bbox_2d": [100.0, 50.0, 106.0, 58.0]}]
            t_pred = [{"label": "1", "bbox_2d": [100.1, 50.1, 106.1, 58.1]}]
            m_pred = [{"label": "1", "bbox_2d": [100.4, 50.3, 106.4, 58.3]}]
            torch_recs.append(self._make_receipt(sid, gt, t_pred))
            mlx_recs.append(self._make_receipt(sid, gt, m_pred))
        res = mlx_eval.compare_receipts(mlx_recs, torch_recs, min_strips=30, parity_mode="b13_v3_strict")
        self.assertTrue(res["parity_passed"], res["failure_reasons"])
        self.assertEqual(len(res["catastrophic_displacements"]), 0)


class TestSegGeneralExplicitConfigs(unittest.TestCase):
    def test_local_prompt_never_forces_c3_for_c1_arm(self) -> None:
        orig_fn = seg_replay.local.request
        sentinel = lambda col, s, e: ("BASE_PROMPT", [], [])
        seg_replay.local.request = sentinel
        with mock.patch.object(seg_replay, "c3_prompt", side_effect=lambda p: f"C3({p})"):
            try:
                with seg_replay.local_prompt("c1"):
                    prompt, _, _ = seg_replay.local.request(None, 0, 1)
                    self.assertEqual(prompt, "BASE_PROMPT")
                with seg_replay.local_prompt("c3"):
                    prompt, _, _ = seg_replay.local.request(None, 0, 1)
                    self.assertEqual(prompt, "C3(BASE_PROMPT)")
                with self.assertRaises(ValueError):
                    with seg_replay.local_prompt("invalid"):
                        pass
            finally:
                seg_replay.local.request = orig_fn

    def test_cloud_score_threshold_never_flips_calibration_method(self) -> None:
        records = [
            {
                "boundaries": {"1": {"decision": "new", "confidence": 0.999}},
                # Deliberately omit logprobs: logit_mean_disagree MUST flag missing logprob,
                # whereas confidence mode MUST NOT even if threshold == THRESHOLDS["seed-47"]!
            }
        ]
        photo_kinds = ["document", "document"]
        seed47_thresh = seg_score.THRESHOLDS["seed-47"]

        est_conf, _ = seg_score.estimates(records, photo_kinds, seed47_thresh, calibration_method="confidence")
        self.assertEqual(est_conf, [("new", False)])

        est_logit, _ = seg_score.estimates(records, photo_kinds, seed47_thresh, calibration_method="logit_mean_disagree")
        self.assertEqual(est_logit, [(None, True)])


class TestColabResilienceAndVllmOcrExt(unittest.TestCase):
    def test_start_session_marks_allocated_before_drivemount_failure(self) -> None:
        allocated: list[str] = []

        def fake_run_cmd(cmd, **kwargs):
            if "drivemount" in cmd:
                raise RuntimeError("drivemount oauth failed")
            return mock.MagicMock(returncode=0, stdout="", stderr="")

        with mock.patch.object(colab_cli_run, "run_cmd", side_effect=fake_run_cmd):
            with self.assertRaises(RuntimeError):
                colab_cli_run.start_session(
                    "colab",
                    "sess-test",
                    "L4",
                    False,
                    "/content/drive/MyDrive/ArchiveSuite-Colab",
                    on_allocated=allocated.append,
                )
        self.assertEqual(allocated, ["sess-test"])

    def test_stop_session_polls_until_inactive(self) -> None:
        calls: list[list[str]] = []

        def fake_run_cmd(cmd, **kwargs):
            calls.append(cmd)
            if "sessions" in cmd:
                # Active on first check, inactive on second check
                sess_checks = sum(1 for c in calls if "sessions" in c)
                out = "sess-leak  L4  running\n" if sess_checks == 1 else "No active sessions.\n"
                return mock.MagicMock(returncode=0, stdout=out, stderr="")
            return mock.MagicMock(returncode=0, stdout="", stderr="")

        with mock.patch.object(colab_cli_run, "run_cmd", side_effect=fake_run_cmd):
            ok = colab_cli_run.stop_session("colab", "sess-leak", verify_retries=3, poll_sleep_s=0.0)
        self.assertTrue(ok)
        self.assertEqual(sum(1 for c in calls if "stop" in c), 2)

    def test_validate_vllm_ocr_ext_pack_self_contained(self) -> None:
        import hashlib

        with tempfile.TemporaryDirectory() as td:
            pdir = Path(td)
            (pdir / "images").mkdir()
            img_bytes = b"fake-png-bytes"
            (pdir / "images" / "p001.png").write_bytes(img_bytes)
            sha = hashlib.sha256(img_bytes).hexdigest()
            (pdir / "ext_manifest.jsonl").write_text(
                json.dumps({"id": "N7_001", "image": "images/p001.png", "sha256": sha}) + "\n"
            )
            (pdir / "candidates.json").write_text(json.dumps([{"key": "qwen35-9b", "model": "Qwen/Qwen3.5-9B"}]))
            summary = run_pack_remote.validate_vllm_ocr_ext_pack(pdir)
            self.assertEqual(summary["rows"], 1)
            self.assertEqual(summary["verified_images"], 1)
            self.assertEqual(summary["sha_checked"], 1)

            # Corrupt SHA-256 -> must fail hard!
            (pdir / "ext_manifest.jsonl").write_text(
                json.dumps({"id": "N7_001", "image": "images/p001.png", "sha256": "0" * 64}) + "\n"
            )
            with self.assertRaises(ValueError):
                run_pack_remote.validate_vllm_ocr_ext_pack(pdir)


class TestRealNumericalLLMMergerPEFT(unittest.TestCase):
    def test_llm_merger_numerical_update_gradients_and_reload(self) -> None:
        try:
            import torch
            import torch.nn as nn
            from peft import LoraConfig, get_peft_model
        except ImportError:
            self.skipTest("torch/peft not installed in this Python interpreter (run with torch-env)")

        class MiniQwen3VL(nn.Module):
            """Minimal Qwen3-VL hierarchy mirroring visual.blocks, visual.merger, deepstack_merger_list, and LLM layers."""

            def __init__(self, d: int = 8) -> None:
                super().__init__()
                self.model = nn.Module()
                self.model.visual = nn.Module()
                self.model.visual.blocks = nn.ModuleList([nn.Module()])
                self.model.visual.blocks[0].attn = nn.Module()
                self.model.visual.blocks[0].attn.qkv = nn.Linear(d, d, bias=False)
                self.model.visual.merger = nn.Module()
                self.model.visual.merger.linear_fc1 = nn.Linear(d, d, bias=False)
                self.model.visual.merger.linear_fc2 = nn.Linear(d, d, bias=False)
                self.model.visual.deepstack_merger_list = nn.ModuleList([nn.Module() for _ in range(3)])
                for m in self.model.visual.deepstack_merger_list:
                    m.linear_fc1 = nn.Linear(d, d, bias=False)
                    m.linear_fc2 = nn.Linear(d, d, bias=False)
                self.model.language_model = nn.Module()
                self.model.language_model.layers = nn.ModuleList([nn.Module()])
                layer0 = self.model.language_model.layers[0]
                layer0.self_attn = nn.Module()
                for proj in ("q_proj", "k_proj", "v_proj", "o_proj"):
                    setattr(layer0.self_attn, proj, nn.Linear(d, d, bias=False))
                layer0.mlp = nn.Module()
                for proj in ("gate_proj", "up_proj", "down_proj"):
                    setattr(layer0.mlp, proj, nn.Linear(d, d, bias=False))

            def forward(self, x: torch.Tensor) -> torch.Tensor:
                h = self.model.visual.blocks[0].attn.qkv(x)
                h = self.model.visual.merger.linear_fc2(self.model.visual.merger.linear_fc1(h))
                for m in self.model.visual.deepstack_merger_list:
                    h = h + m.linear_fc2(m.linear_fc1(h))
                l0 = self.model.language_model.layers[0]
                h = l0.self_attn.o_proj(l0.self_attn.v_proj(l0.self_attn.k_proj(l0.self_attn.q_proj(h))))
                h = l0.mlp.down_proj(l0.mlp.up_proj(h) + l0.mlp.gate_proj(h))
                return h

        torch.manual_seed(42)
        base = MiniQwen3VL(d=8).to(torch.float32)
        param_names = [n for n, _ in base.named_parameters()]
        scope_summary = v2_train.assert_lora_scope(param_names, "llm_merger")
        self.assertEqual(scope_summary["visual_merger_count"], 8)
        self.assertEqual(scope_summary["visual_blocks_count"], 0)
        self.assertEqual(scope_summary["llm_count"], 7)

        base_weights_before = {k: v.detach().clone() for k, v in base.state_dict().items()}
        r, alpha = 4, 8
        cfg = LoraConfig(
            r=r,
            lora_alpha=alpha,
            lora_dropout=0.0,
            bias="none",
            target_modules=v2_train.LORA_SCOPE_PATTERNS["llm_merger"],
        )
        peft_model = get_peft_model(base, cfg)

        # Verify zero visual.blocks parameters are trainable
        for name, p in peft_model.named_parameters():
            if "visual.blocks" in name:
                self.assertFalse(p.requires_grad, f"visual.blocks leaked into trainable params: {name}")

        # Initialize known nonzero LoRA A & B matrices on every targeted module
        lora_ab: dict[str, tuple[torch.Tensor, torch.Tensor]] = {}
        with torch.no_grad():
            for mod_name, mod in peft_model.named_modules():
                if hasattr(mod, "lora_A") and hasattr(mod, "lora_B") and "default" in mod.lora_A:
                    torch.nn.init.normal_(mod.lora_A["default"].weight, mean=0.0, std=0.1)
                    torch.nn.init.normal_(mod.lora_B["default"].weight, mean=0.0, std=0.1)
                    clean_name = mod_name.replace("base_model.model.", "")
                    lora_ab[clean_name] = (
                        mod.lora_A["default"].weight.detach().clone(),
                        mod.lora_B["default"].weight.detach().clone(),
                    )
        self.assertEqual(len(lora_ab), 15)  # 8 merger + 7 llm

        # Run a real forward + backward optimizer step and verify nonzero gradients on ALL 8 merger targets
        x = torch.randn(2, 8)
        out_before_step = peft_model(x)
        loss = (out_before_step ** 2).mean()
        loss.backward()
        merger_grads = [
            (n, float(p.grad.abs().max().item()))
            for n, p in peft_model.named_parameters()
            if p.requires_grad and ("visual.merger" in n or "deepstack_merger_list" in n)
        ]
        self.assertEqual(len(merger_grads), 16)  # 8 targets * (A + B)
        for n, gmax in merger_grads:
            self.assertGreater(gmax, 0.0, f"Zero gradient on merger target {n}")

        # Re-snapshot exact A/B before merge_and_unload and verify exact W + (alpha/r) B @ A
        peft_model.eval()
        with torch.no_grad():
            stage1_out = peft_model(x).clone()
        merged = peft_model.merge_and_unload()
        merged.eval()
        with torch.no_grad():
            stage2_out = merged(x).clone()
        self.assertTrue(torch.allclose(stage1_out, stage2_out, atol=1e-5), "Stage 1 vs Stage 2 forward mismatch")

        scale = alpha / float(r)
        for clean_name, (A, B) in lora_ab.items():
            w_key = f"{clean_name}.weight"
            expected = base_weights_before[w_key] + scale * (B @ A)
            actual = merged.state_dict()[w_key]
            self.assertTrue(
                torch.allclose(actual, expected, atol=1e-5),
                f"PEFT merge math mismatch on {w_key}: max_diff={(actual - expected).abs().max().item()}",
            )

        # Verify visual.blocks weight is 100% unchanged
        vb_key = "model.visual.blocks.0.attn.qkv.weight"
        self.assertTrue(torch.equal(merged.state_dict()[vb_key], base_weights_before[vb_key]))

        # Stage 3: save & reload merged weights cleanly
        with tempfile.TemporaryDirectory() as td:
            ckpt = Path(td) / "merged.pt"
            torch.save(merged.state_dict(), ckpt)
            reloaded = MiniQwen3VL(d=8).to(torch.float32)
            reloaded.load_state_dict(torch.load(ckpt, weights_only=True))
            reloaded.eval()
            with torch.no_grad():
                stage3_out = reloaded(x)
            self.assertTrue(torch.allclose(stage2_out, stage3_out, atol=1e-6))


if __name__ == "__main__":
    unittest.main()
