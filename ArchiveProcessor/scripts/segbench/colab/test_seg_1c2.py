#!/usr/bin/env python3
"""Fixtures for the 1C-2 pack builder (seg_1c2_pack.py). No calls, no GPU."""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import sys
import tarfile
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import seg_1c2_pack as P  # noqa: E402


def sha(b):
    return hashlib.sha256(b).hexdigest()


class Seg1c2Pack(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        rows = self.tmp / "rows"
        (rows / "images" / "boxA").mkdir(parents=True)
        for n in range(1, 6):
            (rows / "images" / "boxA" / f"{n}.jpg").write_bytes(b"jpg%d" % n)
        lines = [{"box": "boxA", "window": [1, 2, 3], "prompt": "p", "target": "t"},
                 {"box": "boxA", "window": [3, 4, 5], "prompt": "p", "target": "t"}]
        (rows / "train.jsonl").write_text("".join(json.dumps(x) + "\n" for x in lines))
        self.data = {"rule": "corrections only", "replay": 0, "windows": 2, "ruled_gaps_trained": 4,
                     "train_sha256": "x"}
        (rows / "data.json").write_text(json.dumps(self.data))
        parent = self.tmp / "parent"
        (parent / "adapter").mkdir(parents=True)
        files = {"adapter_model.safetensors": b"weights", "adapter_config.json": b"{}"}
        for k, v in files.items():
            (parent / "adapter" / k).write_bytes(v)
        (parent / "train.json").write_text(json.dumps({"model": "Qwen/Qwen3.5-2B"}))
        receipt = {"base_revision": "rev", "train_json": {"model": "Qwen/Qwen3.5-2B"},
                   "adapter_files": {k: sha(v) for k, v in files.items()},
                   "merged_files": {"model.safetensors": "m"}}
        (parent / "merge-2b-51209102.json").write_text(json.dumps(receipt))
        self.rows, self.parent, self.dest = rows, parent, self.tmp / "packs"

    def test_build_freezes_every_file(self):
        out = P.build(self.rows, self.parent, 41, self.dest)
        freeze = json.loads((out / "freeze.json").read_text())
        for rel, want in freeze["files"].items():
            self.assertEqual(sha((out / rel).read_bytes()), want)
        cfg = json.loads((out / "colab-pack.json").read_text())
        self.assertEqual((cfg["pack_type"], cfg["seed"], cfg["train"]["epochs"], cfg["train"]["max_len"]),
                         ("seg-1c2", 41, 2, 20480))
        with tarfile.open(out / "images.tar") as tar:
            self.assertEqual(sorted(tar.getnames()), [f"boxA/{n}.jpg" for n in range(1, 6)])
        self.assertIn("s41", out.name)

    def test_unique_dir_per_seed(self):
        a = P.build(self.rows, self.parent, 41, self.dest)
        b = P.build(self.rows, self.parent, 47, self.dest)
        self.assertNotEqual(a, b)
        with self.assertRaises(ValueError):
            P.build(self.rows, self.parent, 41, self.dest)

    def test_refuses_other_seed_replay_and_changed_adapter(self):
        with self.assertRaises(ValueError):
            P.build(self.rows, self.parent, 42, self.dest)
        (self.rows / "data.json").write_text(json.dumps({**self.data, "rule": "corrections+replay", "replay": 6}))
        with self.assertRaises(ValueError):
            P.build(self.rows, self.parent, 41, self.dest)
        (self.rows / "data.json").write_text(json.dumps(self.data))
        (self.parent / "adapter" / "adapter_model.safetensors").write_bytes(b"other")
        with self.assertRaises(ValueError):
            P.build(self.rows, self.parent, 41, self.dest)


if __name__ == "__main__":
    unittest.main()
