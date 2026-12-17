#!/usr/bin/env python3
"""W46.seg-adapt-second-material-colab-pilot (1C-2) on the Colab VM: rebuild the merged shipped-c1 parent from the
pinned base and the recovered adapter, prove it byte-identical to the 2026-11-05 merge receipt, then train ONE seed of
the corrections-only continuation onto it. Run by run_pack_remote.py for a `seg-1c2` pack; never run on the Mac.

    python3 seg_1c2_remote.py --pack PACK --out RESULTS

Every input is checked against PACK/freeze.json before use. The parent's model.safetensors must equal the receipt's
digest (the Mac rebuild with the same libraries matched it exactly), or the run stops before training. Results land in
RESULTS/seed-<N>/ (adapter/, train.json, train-log.jsonl, parent.json, run_status.json); run_status.json says
COMPLETED only when training wrote its adapter.
"""
from __future__ import annotations

import argparse
import hashlib
from importlib.metadata import version
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import time


def digest(path):
    with open(path, "rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def drop_torchao(log):
    """Colab's image ships torchao 0.10.0, and peft 0.21.2 refuses any torchao at or below 0.16.0 when it builds a LoRA
    layer (seed 41's first run died in the merge on 2026-12-17). Nothing here uses torchao, so uninstall it and prove
    a fresh interpreter can no longer import it, as run_pack_remote.py does for note-link-vlm-v2."""
    run([sys.executable, "-m", "pip", "uninstall", "-y", "-q", "torchao"], log)
    probe = subprocess.run([sys.executable, "-c", "import importlib.util, sys; "
                            "sys.exit(1 if importlib.util.find_spec('torchao') else 0)"],
                           capture_output=True, text=True)
    if probe.returncode:
        raise RuntimeError("torchao is still importable after uninstall")


def write(path, record):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
    tmp.replace(path)


def run(cmd, log, env=None):
    t0 = time.monotonic()
    with open(log, "a") as out:
        rc = subprocess.call(cmd, stdout=out, stderr=subprocess.STDOUT, env=env)
    if rc:
        tail = Path(log).read_text()[-2000:]
        raise RuntimeError(f"{cmd[2] if len(cmd) > 2 else cmd[0]} failed rc={rc}\n{tail}")
    return round(time.monotonic() - t0, 1)


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--pack", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    a = ap.parse_args(argv)
    pack = a.pack
    cfg = json.loads((pack / "colab-pack.json").read_text())
    if cfg.get("pack_type") != "seg-1c2":
        raise SystemExit("not a seg-1c2 pack")
    freeze = json.loads((pack / "freeze.json").read_text())
    for rel, want in freeze["files"].items():
        if digest(pack / rel) != want:
            raise SystemExit(f"changed pack input: {rel}")
    seed = int(cfg["seed"])
    out = a.out / f"seed-{seed}"
    out.mkdir(parents=True, exist_ok=True)
    status = {"state": "STARTED", "seed": seed, "input_id": freeze["input_id"], "t0": time.time()}
    write(out / "run_status.json", status)
    log = out / "setup.log"
    try:
        status["pip_s"] = run([sys.executable, "-m", "pip", "install", "-q", *cfg["pip"]], log)
        drop_torchao(log)
        status["env"] = {n: version(n) for n in ("torch", "transformers", "peft", "accelerate")}
        gpu = subprocess.run(["nvidia-smi", "--query-gpu=name,driver_version", "--format=csv,noheader"],
                             capture_output=True, text=True).stdout.strip()
        status["gpu"] = gpu
        if "L4" not in gpu:
            raise RuntimeError(f"1C-2 is L4-only; got {gpu!r}")
        local = Path("/content/seg-1c2")
        shutil.rmtree(local, ignore_errors=True)
        (local / "images").mkdir(parents=True)
        with tarfile.open(pack / "images.tar") as tar:
            tar.extractall(local / "images", filter="data")
        shutil.copytree(pack / "train", local / "train")
        # train_seg.py merge reads the base id and revision from the adapter's sibling train.json; pin the revision there.
        shutil.copytree(pack / "parent", local / "parent")
        receipt = json.loads((pack / "parent" / "merge-receipt.json").read_text())
        if receipt["base_revision"] != cfg["revision"]:
            raise RuntimeError("the receipt's base revision differs from the pack's")
        tj = json.loads((local / "parent" / "train.json").read_text())
        tj["revision"] = cfg["revision"]
        (local / "parent" / "train.json").write_text(json.dumps(tj))
        merged = local / "merged"
        status["merge_s"] = run([sys.executable, str(pack / "train_seg.py"), "merge", "--adapter",
                                 str(local / "parent" / "adapter"), "--out", str(merged)], log)
        got = digest(merged / "model.safetensors")
        status["parent_sha256"] = got
        write(out / "parent.json", {"model.safetensors": got, "receipt": receipt["merged_files"]["model.safetensors"],
                                    "files": {p.name: digest(p) for p in sorted(merged.iterdir()) if p.is_file()}})
        if got != receipt["merged_files"]["model.safetensors"]:
            raise RuntimeError(f"merged parent {got[:12]} differs from the receipt; not training on it")
        write(out / "run_status.json", {**status, "state": "TRAINING"})
        t = cfg["train"]
        cmd = [sys.executable, str(pack / "train_seg.py"), "train", "--data", str(local / "train"),
               "--images", str(local / "images"), "--model", str(merged), "--out", str(out),
               "--epochs", str(t["epochs"]), "--rank", str(t["rank"]), "--lr", str(t["lr"]),
               "--accum", str(t["accum"]), "--max-len", str(t["max_len"]), "--seed", str(seed),
               "--input-id", freeze["input_id"], "--gdn-backend", "pytorch"]
        status["train_s"] = run(cmd, out / "train.log")
        if not (out / "adapter" / "adapter_model.safetensors").is_file():
            raise RuntimeError("training wrote no adapter")
        status["adapter_sha256"] = digest(out / "adapter" / "adapter_model.safetensors")
        status["state"] = "COMPLETED"
    except Exception as exc:
        status.update(state="FAILED", error=str(exc)[-3000:])
        write(out / "run_status.json", {**status, "t1": time.time()})
        print(f"seg-1c2 seed {seed} FAILED: {str(exc)[:400]}", flush=True)
        return 1
    write(out / "run_status.json", {**status, "t1": time.time()})
    print(f"seg-1c2 seed {seed} COMPLETED parent {status['parent_sha256'][:12]} adapter {status['adapter_sha256'][:12]} "
          f"train {status['train_s']} s", flush=True)
    return 0


if __name__ == "__main__":
    os.environ.setdefault("HF_HOME", "/content/hf")
    raise SystemExit(main())
