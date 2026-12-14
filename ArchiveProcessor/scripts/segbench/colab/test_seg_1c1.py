"""Local regression checks for the 1C-1 packs. No Colab program is invoked."""
import json
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest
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
                with self.assertRaisesRegex(ValueError, "requires a mounted Drive root"):
                    remote.run_seg_train_pack(self.pack_dir, self.results)
                self.assertFalse(self.content.exists())
        self.load_runtime.assert_not_called()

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


if __name__ == "__main__":
    unittest.main()
