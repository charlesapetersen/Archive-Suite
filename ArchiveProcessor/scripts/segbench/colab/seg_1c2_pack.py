#!/usr/bin/env python3
"""W46.seg-adapt-second-material-colab-pilot (1C-2): stage one seed's Colab pack from a kit_continuation.py `rows` dir.

    python3 seg_1c2_pack.py build ROWS --parent ~/Models/archive-suite/seg-2b-shipped-c1-adapter --seed 41 \
        --dest "$HOME/Library/Application Support/Archive Suite/ArchiveSuite-Colab/packs" [--name seg-1c2-s41-<id>]

THE PACK (one seed per pack, so every (parent, arm, seed, input) has its own result dir):
  colab-pack.json   pack_type seg-1c2, base Qwen/Qwen3.5-2B at the receipt's revision, pinned pip, seed, recipe
                    (2 epochs, rank 16, lr 1e-4, accum 8, max length 20,480: kit_continuation.py THE ROWS)
  train/            the rows' train.jsonl and data.json
  images.tar        <box>/<n>.jpg for every page the rows name, read through the rows' image links
  parent/           the recovered seg-2b adapter, its train.json and the 2026-11-05 merge receipt
  train_seg.py, seg_1c2_remote.py   copies of the scripts the VM runs
  freeze.json       SHA-256 of every file above and the pack's input_id (the digest of that file list)

The adapter's files are checked against the receipt before staging. Uploading the 55 MB adapter instead of the 4.4 GB
merged parent is deliberate: the VM rebuilds the parent and refuses to train unless its model.safetensors equals the
receipt's digest. Writes only under --dest; no calls, no money.
"""
from __future__ import annotations

import argparse
import hashlib
import io
import json
from pathlib import Path
import shutil
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
TRAIN_SEG = HERE.parent / "institutional-compute" / "train_seg.py"
REMOTE = HERE / "seg_1c2_remote.py"
PIP = ["transformers==5.24.0", "peft==0.21.2", "accelerate==1.16.0", "qwen-vl-utils==0.0.14", "pillow==13.0.0"]
RECIPE = {"epochs": 2, "rank": 16, "lr": 1e-4, "accum": 8, "max_len": 20480}
SEEDS = (41, 47)


def digest(path):
    with open(path, "rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def build(rows, parent, seed, dest, name=None):
    rows, parent = Path(rows).resolve(), Path(parent).resolve()
    if seed not in SEEDS:
        raise ValueError(f"seed {seed} is not one of the frozen seeds {SEEDS}")
    data = json.loads((rows / "data.json").read_text())
    if data.get("rule") != "corrections only" or data.get("replay"):
        raise ValueError("1C-2 trains on the corrections alone")
    receipt = json.loads((parent / "merge-2b-51209102.json").read_text())
    for fname, want in receipt["adapter_files"].items():
        if digest(parent / "adapter" / fname) != want:
            raise ValueError(f"adapter file {fname} differs from the merge receipt")
    body = (rows / "train.jsonl").read_bytes()
    wanted = sorted({(r["box"], n) for r in map(json.loads, body.decode().splitlines()) for n in r["window"]})
    dest = Path(dest)
    input_id = hashlib.sha256(body + json.dumps(receipt["adapter_files"], sort_keys=True).encode()).hexdigest()
    name = name or f"seg-1c2-s{seed}-{input_id[:10]}"
    if (dest / name).exists():
        raise ValueError(f"pack already exists: {dest / name}")
    dest.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest, prefix=".build-") as temp:
        out = Path(temp) / name
        (out / "train").mkdir(parents=True)
        (out / "train" / "train.jsonl").write_bytes(body)
        shutil.copy2(rows / "data.json", out / "train" / "data.json")
        with tarfile.open(out / "images.tar", "w") as tar:
            for box, n in wanted:
                src = rows / "images" / box / f"{n}.jpg"
                raw = src.read_bytes()
                info = tarfile.TarInfo(f"{box}/{n}.jpg")
                info.size, info.mode = len(raw), 0o644
                tar.addfile(info, io.BytesIO(raw))
        shutil.copytree(parent / "adapter", out / "parent" / "adapter")
        shutil.copy2(parent / "train.json", out / "parent" / "train.json")
        shutil.copy2(parent / "merge-2b-51209102.json", out / "parent" / "merge-receipt.json")
        shutil.copy2(TRAIN_SEG, out / "train_seg.py")
        shutil.copy2(REMOTE, out / "seg_1c2_remote.py")
        cfg = {"pack_type": "seg-1c2", "tag": "W46.seg-adapt-second-material-colab-pilot", "gpu": "L4",
               "model": receipt["train_json"]["model"], "revision": receipt["base_revision"], "pip": PIP,
               "seed": seed, "train": RECIPE, "rows": str(rows), "rows_train_sha256": data.get("train_sha256"),
               "windows": data.get("windows"), "ruled_gaps_trained": data.get("ruled_gaps_trained")}
        (out / "colab-pack.json").write_text(json.dumps(cfg, indent=1) + "\n")
        files = {p.relative_to(out).as_posix(): digest(p) for p in sorted(out.rglob("*")) if p.is_file()}
        (out / "freeze.json").write_text(json.dumps({"input_id": input_id, "files": files}, indent=1) + "\n")
        out.rename(dest / name)
    print(json.dumps({"pack": str(dest / name), "input_id": input_id, "windows": cfg["windows"],
                      "pages": len(wanted), "seed": seed}))
    return dest / name


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("build")
    p.add_argument("rows")
    p.add_argument("--parent", required=True)
    p.add_argument("--seed", type=int, required=True)
    p.add_argument("--dest", required=True)
    p.add_argument("--name")
    a = ap.parse_args(argv)
    build(a.rows, a.parent, a.seed, a.dest, a.name)


if __name__ == "__main__":
    main()
