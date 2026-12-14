"""Local regression checks for the 1C-1 packs. No Colab program is invoked."""
import json
import importlib.util
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from types import SimpleNamespace
from unittest.mock import patch

import run_pack_remote as remote
import seg_1c1_pack as pack
import seg_1c1_runtime as runtime


def row(box, digest, collection, split="train"):
    return {"box": box, "window": [1, 2], "prior_split": split, "arms": ["strict-old"],
            "agree": ["new"], "p_new": [0.9],
            "pages": [{"pdf": f"Repo/{collection}/{n}.pdf", "sha256": d, "n": n, "kind": "document"}
                      for n, d in enumerate((digest, f"{box}-second"), 1)]}


class PackTest(unittest.TestCase):
    def test_filter_blocks_collection_box_and_single_page_overlap(self):
        holdout = row("held", "holdout-page", "Held", split="holdout")
        source = [holdout, row("crosscopy", "holdout-page", "Allowed"),
                  row("held-alias", "other", "Held"), row("sealed", "new", "Allowed"),
                  row("eval-copy", "eval-page", "Allowed"), row("dev", "new-dev", "Dev box"),
                  row("good", "clean", "Allowed")]
        clean = pack.clean_pool(source, [holdout], {"dev": {"sha256": ["eval-page"], "aliases": ["Dev box"]}},
                                [{"private_box": "sealed", "pages": ["sealed-page"]}])
        self.assertEqual([r["box"] for r in clean], ["good"])

    def test_require_matching_teacher_cues(self):
        r = row("a", "b", "Allowed")
        answer = {"pages": [{"page": n, "kind": "document"} for n in (1, 2)],
                  "boundaries": [{"between": [1, 2], "decision": "new", "cue": "New letterhead", "confidence": 0.9}]}
        target = json.loads(pack.agreed_target(r, json.dumps(answer)))
        self.assertEqual(target["boundaries"][0]["cue"], "New letterhead")
        answer["boundaries"][0]["decision"] = "continue"
        with self.assertRaisesRegex(ValueError, "incompatible"):
            pack.agreed_target(r, json.dumps(answer))

    def test_exact_quota_and_input_order_independent(self):
        rows = [row(str(i), f"digest-{i}", f"Collection {i % 6}") for i in range(35)]
        got = pack.pick(rows, 19, "sample")
        self.assertEqual(len(got), 19)
        self.assertEqual(got, pack.pick(list(reversed(rows)), 19, "sample"))


class RemoteRunnerTest(unittest.TestCase):
    def setUp(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.pack_dir = root / "pack"
        self.pack_dir.mkdir()
        self.results = root / "results"
        self.content = root / "content"
        self.enterContext(patch.object(remote, "Path", side_effect=self.runtime_path))
        self.enterContext(patch.object(remote, "DRIVE_ROOT", Path("/content/ArchiveSuite-Colab")))
        self.load_runtime = self.enterContext(patch.object(remote.runpy, "run_path"))
        self.run_runtime = self.load_runtime.return_value["run"]

    def runtime_path(self, path):
        return self.content if path == "/content" else Path(path)

    def freeze_pack(self, cfg):
        (self.pack_dir / "pack-type.json").write_text(json.dumps(cfg))
        (self.pack_dir / "seg_1c1_runtime.py").touch()
        with tarfile.open(self.pack_dir / "images.tar", "w"):
            pass
        files = {name: remote.file_sha256(self.pack_dir / name)
                 for name in ("pack-type.json", "seg_1c1_runtime.py", "images.tar")}
        freeze = self.pack_dir / "freeze.json"
        freeze.write_text(json.dumps({"files": files}))
        return remote.file_sha256(freeze)

    def assert_dispatched(self, cfg, input_id):
        local = self.content / self.pack_dir.name / input_id
        self.load_runtime.assert_called_once_with(str(local / "seg_1c1_runtime.py"))
        self.run_runtime.assert_called_once_with(local, self.results, cfg, input_id, remote.seg_train_command)

    def test_kernel_bench_can_use_cli_local_root(self):
        cfg = {"pack_type": "seg-1c1", "mode": "kernel-bench"}
        input_id = self.freeze_pack(cfg)
        remote.run_seg_train_pack(self.pack_dir, self.results)
        self.assert_dispatched(cfg, input_id)

    def test_training_requires_drive(self):
        for mode in ("arm-a", "future-training-mode", None):
            with self.subTest(mode=mode):
                cfg = {"pack_type": "seg-1c1"}
                if mode is not None:
                    cfg["mode"] = mode
                self.freeze_pack(cfg)
                with self.assertRaisesRegex(ValueError, "requires a bounded Arm A slice"):
                    remote.run_seg_train_pack(self.pack_dir, self.results)
                self.assertFalse(self.content.exists())
        self.load_runtime.assert_not_called()

    def test_bounded_arm_can_use_cli_local_root(self):
        cfg = {"pack_type": "seg-1c1", "mode": "arm-a"}
        input_id = self.freeze_pack(cfg)
        with patch.dict(remote.os.environ, {runtime.SLICE_ENV: "7800"}):
            remote.run_seg_train_pack(self.pack_dir, self.results)
        self.assert_dispatched(cfg, input_id)

    def test_training_can_still_use_drive(self):
        cfg = {"pack_type": "seg-1c1", "mode": "arm-a"}
        input_id = self.freeze_pack(cfg)
        with patch.object(remote, "DRIVE_ROOT", Path("/content/drive/MyDrive/ArchiveSuite-Colab")):
            remote.run_seg_train_pack(self.pack_dir, self.results)
        self.assert_dispatched(cfg, input_id)

    def test_unverified_mode_cannot_bypass_drive_guard(self):
        cfg = {"pack_type": "seg-1c1", "mode": "arm-a"}
        self.freeze_pack(cfg)
        cfg["mode"] = "kernel-bench"
        (self.pack_dir / "pack-type.json").write_text(json.dumps(cfg))
        with self.assertRaisesRegex(RuntimeError, "pack digest mismatch: pack-type.json"):
            remote.run_seg_train_pack(self.pack_dir, self.results)
        self.assertFalse(self.content.exists())
        self.load_runtime.assert_not_called()


class RuntimeTest(unittest.TestCase):
    def test_arm_slice_reports_exact_optimizer_boundary_and_skips_remote_merge(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            results = root / "results"
            cfg = {"mode": "arm-a", "pip": [], "seeds": [41, 47], "train": {"accum": 8},
                   "splits": {"train": 1000}}
            out = results / "freeze" / "seed-41"

            def command(cmd, _log, timeout):
                if cmd[0] == "trainer":
                    self.assertEqual(cmd[-2:], ["--slice-seconds", "7800"])
                    self.assertEqual(timeout, 8520)
                    checkpoint = out / "resume.pt"
                    checkpoint.write_bytes(b"optimizer+adapter+scheduler+rng")
                    runtime.write(out / "checkpoint.json", {
                        "seed": 41, "input_id": "freeze", "windows_seen": 8, "step": 1,
                        "sha256": runtime.digest(checkpoint),
                    })

            with (patch.dict(runtime.os.environ, {runtime.SLICE_ENV: "7800"}),
                  patch.object(runtime.subprocess, "check_output", return_value="NVIDIA L4, 580.82.07"),
                  patch.object(runtime, "version", return_value="same-version"),
                  patch.object(runtime, "command", side_effect=command),
                  patch.object(runtime, "merged_parent") as merge):
                runtime.run(root, results, cfg, "freeze", lambda *a: ["trainer"])
                merge.assert_not_called()
            self.assertEqual(runtime.read(results / "run_status.json"),
                             {"seed": 41, "input_id": "freeze", "windows_seen": 8,
                              "completed_seeds": [], "state": "PAUSED_SLICE"})

    def test_timed_out_build_kills_compiler_subprocess(self):
        with tempfile.TemporaryDirectory() as temp:
            log = Path(temp) / "build.log"
            with self.assertRaises(subprocess.TimeoutExpired):
                runtime.command(["/bin/sh", "-c", "sleep 5 & wait"], log, 0.1)

    def test_timed_out_install_falls_back_without_kernel_environment(self):
        with tempfile.TemporaryDirectory() as temp:
            out = Path(temp)
            attempts = []

            def command(argv, log, seconds, *, env=None):
                attempts.append((argv, env))
                if log.name == "kernel-install.log":
                    raise subprocess.TimeoutExpired(argv, seconds)
                log.write_text("".join(json.dumps({"win_idx": i, "win_s": 28}) + "\n" for i in range(1, 17)))

            cfg = {"baseline_s_per_window": 27.79, "kernels": ["causal-conv1d", "flash-linear-attention"]}
            with (patch.object(runtime, "command", side_effect=command),
                  patch.object(runtime, "completed_training", return_value={"windows_seen": 16})):
                runtime.benchmark(out, out, cfg, "frozen", lambda *a: ["test-trainer"], {"torch": "2.14.1+cu130"})
            result = runtime.read(out / "kernel-benchmark.json")
            self.assertEqual(result["backend"], "pytorch")
            self.assertEqual(result["mean_s_per_window"], 28)
            self.assertNotIn("speedup_vs_p02", result)
            self.assertEqual(attempts[1], (["test-trainer", "--gdn-backend", "pytorch", "--window-telemetry"], None))

    def test_parent_receipt_requires_verified_drive_copy(self):
        with tempfile.TemporaryDirectory() as temp:
            out = Path(temp)
            receipt = {"model": "pinned", "revision": "revision", "seed": 41,
                       "input_id": "frozen", "adapter_sha256": {"adapter_model.safetensors": "hash"}}

            def command(argv, *args, **kwargs):
                if "merge" in argv:
                    parent = Path(argv[argv.index("--out") + 1])
                    parent.mkdir()
                    (parent / "model.safetensors").write_bytes(b"fake standalone model")
                else:
                    self.assertEqual(kwargs["env"]["HF_HUB_OFFLINE"], "1")

            def corrupt_copy(src, dst):
                shutil.copytree(src, dst)
                (dst / "model.safetensors").write_bytes(b"corrupt")

            with patch.object(runtime, "command", side_effect=command):
                with patch.object(runtime, "shutil", wraps=shutil) as fake_shutil:
                    fake_shutil.copytree.side_effect = corrupt_copy
                    with self.assertRaisesRegex(ValueError, "differs"):
                        runtime.merged_parent(out, out, receipt, "float32")
                self.assertFalse((out / "merged-parent.json").exists())
                runtime.merged_parent(out, out, receipt, "float32")
            saved = runtime.read(out / "merged-parent.json")
            self.assertEqual(saved["dtype"], "float32")
            self.assertEqual(saved["files"], runtime.inventory(out / "merged-parent"))
            runtime.merged_parent(out, out, receipt, "float32")
            (out / "merged-parent/model.safetensors").write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "differs"):
                runtime.merged_parent(out, out, receipt, "float32")


class TrainerSliceTest(unittest.TestCase):
    def test_resumed_training_matches_uninterrupted_optimizer_and_rng(self):
        try:
            import torch
        except ImportError:
            self.skipTest("PyTorch is unavailable")

        source = Path(runtime.__file__).resolve().parents[1] / "institutional-compute/train_seg.py"
        spec = importlib.util.spec_from_file_location("train_seg_slice_test", source)
        trainer = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(trainer)
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (root / "train.jsonl").write_text("".join(json.dumps({"id": i}) + "\n" for i in range(10)))

        class Model(torch.nn.Module):
            def __init__(self):
                super().__init__()
                self.weight = torch.nn.Parameter(torch.randn(3))

            def to(self, _device):
                return self

            def gradient_checkpointing_enable(self):
                pass

            enable_input_require_grads = print_trainable_parameters = gradient_checkpointing_enable

            def save_pretrained(self, directory):
                directory.mkdir(exist_ok=True)
                (directory / "adapter_config.json").write_text("{}")
                torch.save(self.state_dict(), directory / "adapter_model.safetensors")

        processor = SimpleNamespace(save_pretrained=lambda _: None)
        transformers = SimpleNamespace(
            AutoModelForImageTextToText=SimpleNamespace(from_pretrained=lambda *a, **kw: Model()),
            AutoProcessor=SimpleNamespace(from_pretrained=lambda *a, **kw: processor),
        )
        peft = SimpleNamespace(
            LoraConfig=lambda **kw: kw, get_peft_model=lambda model, _config: model,
            get_peft_model_state_dict=lambda model: model.state_dict(),
            set_peft_model_state_dict=lambda model, weights: model.load_state_dict(weights),
        )
        visited = []
        tick = [0]

        def encode(_processor, row, _images):
            visited.append(row["id"])
            tick[0] += 1
            value = SimpleNamespace(shape=(1, 1), to=lambda _: value)
            return {"input_ids": value}

        def loss(model, _encoding):
            return (model.weight * torch.rand(3)).square().sum()

        def train(out, seconds):
            tick[0] = 0
            trainer.cmd_train(SimpleNamespace(
                data=str(root), images="unused", out=str(out), model="tiny", revision="rev", input_id="freeze",
                epochs=1, accum=4, lr=0.01, seed=41, resume=True, rank=2, max_windows=None, max_len=4,
                save_every=25, slice_seconds=seconds,
            ))

        sliced, control = root / "sliced", root / "control"
        with (patch.dict(sys.modules, {"transformers": transformers, "peft": peft}),
              patch.object(torch.cuda, "is_available", return_value=True),
              patch.object(torch.cuda, "is_current_stream_capturing", return_value=False),
              patch.object(torch.cuda, "get_rng_state_all", return_value=[torch.zeros(1, dtype=torch.uint8)]),
              patch.object(torch.cuda, "set_rng_state_all"),
              patch.object(torch.cuda, "max_memory_allocated", return_value=123),
              patch.object(trainer, "time", SimpleNamespace(monotonic=lambda: tick[0])),
              patch.object(trainer, "encode", side_effect=encode),
              patch.object(trainer, "reply_loss", side_effect=loss)):
            train(sliced, 1)
            self.assertEqual(runtime.read(sliced / "checkpoint.json")["windows_seen"], 4)
            self.assertFalse((sliced / "train.json").exists())
            train(sliced, 100)
            resumed_order = visited[:]
            visited.clear()
            train(control, 100)

        self.assertEqual(resumed_order, visited)
        self.assertEqual(sorted(visited), list(range(10)))
        weights = []
        for out in (sliced, control):
            with (out / "adapter/adapter_model.safetensors").open("rb") as handle:
                weights.append(torch.load(handle, weights_only=True)["weight"])
        self.assertTrue(torch.equal(*weights))
        for out in (sliced, control):
            receipt = runtime.read(out / "train.json")
            self.assertEqual((receipt["steps"], receipt["windows_seen"]), (3, 10))
        self.assertEqual(runtime.read(sliced / "train-log.jsonl")["loss"],
                         runtime.read(control / "train-log.jsonl")["loss"])


if __name__ == "__main__":
    unittest.main()
