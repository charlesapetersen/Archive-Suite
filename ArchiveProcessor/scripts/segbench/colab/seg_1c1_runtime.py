"""Remote-only 1C-1 runtime. Importing this module does not allocate a GPU."""
from __future__ import annotations

import hashlib
from importlib.metadata import version
import json
import math
import os
from pathlib import Path
import shutil
import signal
import statistics
import subprocess
import sys
from tempfile import TemporaryDirectory
import time


PIP = [sys.executable, "-m", "pip", "--disable-pip-version-check"]
SLICE_ENV = "SEG_1C1_MAX_SLICE_SECONDS"
TRAIN_DRAIN_S = 720  # finish one accumulation group, persist its checkpoint and verify the write
SETUP_MARGIN_S = 480  # stage inputs, install packages and leave room before colab exec times out


def read(path):
    return json.loads(path.read_text())


def write(path, record):
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n")
    temp.replace(path)


def digest(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def inventory(root):
    return {p.relative_to(root).as_posix(): digest(p) for p in sorted(root.rglob("*")) if p.is_file()}


def command(cmd, log, seconds, *, env=None):
    """Bound the subprocess and its build/compiler children together."""
    started = time.monotonic()
    with log.open("a") as output:
        with subprocess.Popen(cmd, stdout=output, stderr=subprocess.STDOUT, env=env,
                              start_new_session=True) as proc:
            try:
                rc = proc.wait(timeout=seconds)
            except BaseException:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                proc.wait()
                raise
    if rc:
        raise subprocess.CalledProcessError(rc, cmd)
    return round(time.monotonic() - started, 2)


def completed_training(out, cfg, seed, input_id):
    receipt = read(out / "train.json")
    expected = {"seed": seed, "model": cfg["model"], "revision": cfg["revision"], "input_id": input_id,
                "windows": cfg["splits"]["train"], "windows_seen": cfg["splits"]["train"], "device": "cuda",
                "epochs": 1, "rank": cfg["train"]["rank"], "lr": cfg["train"]["lr"], "accum": cfg["train"]["accum"]}
    adapter = receipt.get("adapter_sha256") or {}
    if (any(receipt.get(k) != v for k, v in expected.items())
            or set(adapter) != {"adapter_config.json", "adapter_model.safetensors"}
            or any(digest(out / "adapter" / name) != sha for name, sha in adapter.items())):
        raise ValueError(f"invalid training or adapter receipt in {out}")
    if not all(math.isfinite(row["loss"]) for row in map(json.loads, (out / "train-log.jsonl").read_text().splitlines())):
        raise ValueError(f"non-finite training loss in {out}")
    return receipt


def checkpoint_progress(out, cfg, seed, input_id):
    receipt = read(out / "checkpoint.json")
    seen = receipt["windows_seen"]
    accum, windows = cfg["train"]["accum"], cfg["splits"]["train"]
    if (receipt["input_id"] != input_id or receipt["seed"] != seed
            or type(seen) is not int or not 0 < seen <= windows
            or (seen != windows and seen % accum)
            or receipt["step"] != math.ceil(seen / accum)
            or receipt["sha256"] != digest(out / "resume.pt")):
        raise ValueError(f"invalid checkpoint receipt in {out}")
    return seen


def timings(log):
    records = []
    for line in log.read_text().splitlines():
        if line.startswith('{"win_idx":'):
            records.append(json.loads(line))
    if [r["win_idx"] for r in records] != list(range(1, 17)) or any(
        not math.isfinite(r["win_s"]) or r["win_s"] <= 0 for r in records
    ):
        raise ValueError("expected all 16 ordered, positive per-window timings")
    return records


def benchmark(local, out, cfg, input_id, train_command, environment):
    started = time.monotonic()
    result = {"input_id": input_id, "historical_s_per_window": cfg["baseline_s_per_window"],
              "environment": environment}
    previous = out / "kernel-benchmark.json"
    if previous.exists():
        if read(previous)["input_id"] != input_id:
            raise ValueError("existing kernel benchmark has a different input ID")
        return
    # Every attempt is isolated, including partial installs and failures after training starts.
    with TemporaryDirectory(prefix="kernels-", dir=local) as temp:
        target = Path(temp) / "packages"
        attempt = Path(temp) / "training"
        build_env = {**os.environ, "MAX_JOBS": "2", "TORCH_CUDA_ARCH_LIST": "8.9"}
        log = out / "fused-training.log"
        try:
            command([*PIP, "install", "wheel", "ninja"], out / "kernel-install.log", 60)
            result["install_seconds"] = command(
                [*PIP, "install", "--target", str(target), "--no-deps", "--no-build-isolation",
                 "--prefer-binary", *cfg["kernels"]], out / "kernel-install.log", 360, env=build_env)
            env = {**os.environ, "PYTHONPATH": str(target) + os.pathsep + os.environ.get("PYTHONPATH", "")}
            log.unlink(missing_ok=True)
            command([*train_command(local, attempt, cfg, 41, input_id),
                     "--gdn-backend", "fused", "--window-telemetry"], log, 600, env=env)
            receipt = completed_training(attempt, cfg, 41, input_id)
            records = timings(log)
            result["backend"] = "fused"
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired, OSError, ValueError) as error:
            result["fallback_reason"] = type(error).__name__
            print(f"Kernel attempt failed ({type(error).__name__}). Starting a fresh PyTorch probe.", flush=True)
            attempt = Path(temp) / "fallback"
            log = out / "pytorch-training.log"
            log.unlink(missing_ok=True)
            command([*train_command(local, attempt, cfg, 41, input_id),
                     "--gdn-backend", "pytorch", "--window-telemetry"], log, 720)
            receipt = completed_training(attempt, cfg, 41, input_id)
            records = timings(log)
            result["backend"] = "pytorch"
        mean = statistics.mean(r["win_s"] for r in records)
        result.update(mean_s_per_window=mean, first_window_s=records[0]["win_s"],
                      steady_mean_s_per_window=statistics.mean(r["win_s"] for r in records[1:]),
                      wall_seconds=round(time.monotonic() - started, 2), train=receipt, windows=records,
                      matched_p02_torch=(environment["torch"] == "2.14.1+cu130"))
        if result["backend"] == "fused":
            result["speedup_vs_p02"] = cfg["baseline_s_per_window"] / mean
        write(previous, result)
        print(f'{result["backend"]}: {mean:.2f} s/window vs P0-2 {cfg["baseline_s_per_window"]:.2f}', flush=True)


def offline_reload(parent):
    """Verify on-disk precision and load the complete model and processor without the Hub."""
    import torch
    from safetensors import safe_open
    from transformers import AutoModelForImageTextToText, AutoProcessor

    weights = list(parent.glob("*.safetensors"))
    if not weights or (parent / "adapter_config.json").exists():
        raise ValueError("expected standalone merged safetensors")
    dtypes = set()
    for shard in weights:
        with safe_open(str(shard), framework="pt", device="cpu") as handle:
            dtypes.update(handle.get_slice(key).get_dtype() for key in handle.keys())
    if {dtype for dtype in dtypes if dtype.startswith(("F", "BF"))} != {"F32"}:
        raise ValueError(f"unexpected merged tensor dtypes: {sorted(dtypes)}")
    model, info = AutoModelForImageTextToText.from_pretrained(
        parent, local_files_only=True, dtype=torch.float32, output_loading_info=True)
    if any(info.values()) or any(p.is_meta or p.dtype != torch.float32 for p in model.parameters()):
        raise ValueError(f"incomplete FP32 reload: {info}")
    AutoProcessor.from_pretrained(parent, local_files_only=True)
    return sorted(dtypes)


def merged_parent(local, out, receipt, dtype, *, export=None):
    scratch_root = local if export is None else export
    export = out if export is None else export
    export.mkdir(parents=True, exist_ok=True)
    parent = export / "merged-parent"
    marker = export / "merged-parent.json"
    lineage = {key: receipt[key] for key in ("model", "revision", "seed", "input_id", "adapter_sha256")}
    lineage.update(dtype=dtype, offline_model_and_processor_reload=True)
    if marker.exists():
        saved = read(marker)
        files = inventory(parent)
        if files and saved == {**lineage, "files": files}:
            return
        raise ValueError("existing merged parent differs from its lineage or file hashes")
    # Only paths dedicated to this seed are replaced. An unreceipted parent from a
    # disconnect is rebuilt, so no partially copied checkpoint can be marked complete.
    partial = export / ".merged-parent-partial"
    with TemporaryDirectory(prefix="merged-", dir=scratch_root) as temp:
        scratch = Path(temp) / "parent"
        command([sys.executable, "-u", str(local / "train_seg.py"), "merge", "--adapter", str(out / "adapter"),
                 "--out", str(scratch), "--dtype", dtype], export / "merge.log", 900)
        empty_hf = Path(temp) / "empty-hf"
        command([sys.executable, str(local / "seg_1c1_runtime.py"), str(scratch)], export / "merge.log", 600,
                env={**os.environ, "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1",
                     "HF_HOME": str(empty_hf), "HF_HUB_CACHE": str(empty_hf / "hub"),
                     "HUGGINGFACE_HUB_CACHE": str(empty_hf / "hub")})
        expected = inventory(scratch)
        if partial.exists():
            shutil.rmtree(partial)
        shutil.copytree(scratch, partial)
        if inventory(partial) != expected:
            raise ValueError("Saved merged parent differs from the offline-verified files")
        if parent.exists():
            shutil.rmtree(parent)
        partial.rename(parent)
        write(marker, {**lineage, "files": expected})


def run(local, results, cfg, input_id, train_command):
    slice_seconds = int(os.environ[SLICE_ENV]) if SLICE_ENV in os.environ else None
    is_bench = cfg["mode"] == "kernel-bench"
    if slice_seconds is not None and (slice_seconds <= 0 or is_bench):
        raise ValueError("A positive slice length is only supported for Arm A")
    gpu = subprocess.check_output(
        ["nvidia-smi", "--query-gpu=name,driver_version", "--format=csv,noheader"], text=True).strip()
    if len(gpu.splitlines()) != 1 or gpu.split(",")[0].strip().split()[-1] != "L4":
        raise RuntimeError(f"Expected one NVIDIA L4, got {gpu!r}")
    seed = 41 if is_bench else int(os.environ.get("SEG_1C1_SEED", "41"))
    if seed not in cfg["seeds"]:
        raise ValueError("seed must be one of the frozen pack seeds")
    # The input ID and seed partition finished artifacts and resume state.
    out = results / input_id / f"seed-{seed}"
    out.mkdir(parents=True, exist_ok=True)
    status = results / "run_status.json"
    write(status, {"state": "RUNNING", "input_id": input_id, "seed": seed})
    windows_seen = None
    try:
        command([*PIP, "uninstall", "-y", "torchao"], out / "setup.log", 60)
        command([*PIP, "install", *cfg["pip"]], out / "setup.log", 180)
        env = {name: version(name) for name in ("torch", "triton", *(p.split("==")[0] for p in cfg["pip"]))}
        env["gpu"] = gpu
        if is_bench:
            benchmark(local, out, cfg, input_id, train_command, env)
        else:
            setting = out / "run-environment.json"
            if setting.exists() and read(setting) != env:
                raise ValueError("seed was started with different package versions or GPU")
            write(setting, env)
            if not (out / "train.json").exists():
                cmd = [*train_command(local, out, cfg, seed, input_id), "--gdn-backend", "pytorch"]
                if slice_seconds is not None:
                    cmd += ["--slice-seconds", str(slice_seconds)]
                command(cmd, out / "training.log",
                        32400 if slice_seconds is None else slice_seconds + TRAIN_DRAIN_S)
            if (out / "train.json").exists():
                receipt = completed_training(out, cfg, seed, input_id)
                windows_seen = receipt["windows_seen"]
                if slice_seconds is None:
                    merged_parent(local, out, receipt, cfg["merged_dtype"])
                else:
                    (out / "resume.pt").unlink(missing_ok=True)
                    (out / "checkpoint.json").unlink(missing_ok=True)
            elif slice_seconds is not None:
                windows_seen = checkpoint_progress(out, cfg, seed, input_id)
            else:
                raise RuntimeError("Trainer exited without a training receipt")
    except BaseException:
        write(status, {"state": "FAILED", "input_id": input_id, "seed": seed})
        raise
    marker = "kernel-benchmark.json" if is_bench else "merged-parent.json"
    if slice_seconds is not None:
        marker = "train.json"
    complete = [s for s in cfg["seeds"] if (results / input_id / f"seed-{s}" / marker).is_file()]
    state = "COMPLETED" if complete == cfg["seeds"] else "PAUSED_SLICE"
    write(status, {"state": state, "input_id": input_id, "seed": seed, "completed_seeds": complete,
                   **({"windows_seen": windows_seen} if slice_seconds is not None else {})})


if __name__ == "__main__":
    if len(sys.argv) == 2:
        print("Offline reload verified. Tensor dtypes:", offline_reload(Path(sys.argv[1])))
    else:
        import argparse

        parser = argparse.ArgumentParser(description="Merge a verified downloaded Arm A adapter locally")
        parser.add_argument("command", choices=("merge-downloaded",))
        parser.add_argument("pack", type=Path)
        parser.add_argument("results", type=Path)
        parser.add_argument("seed", type=int)
        parser.add_argument("export", type=Path)
        args = parser.parse_args()
        manifest = args.pack / "freeze.json"
        files = read(manifest)["files"]
        for name in ("pack-type.json", "train_seg.py", "seg_1c1_runtime.py"):
            if digest(args.pack / name) != files[name]:
                raise ValueError(f"Pack digest mismatch: {name}")
        cfg = read(args.pack / "pack-type.json")
        if cfg["mode"] != "arm-a" or args.seed not in cfg["seeds"]:
            raise ValueError("Select a frozen Arm A seed")
        if args.export.resolve().is_relative_to(args.results.resolve()):
            raise ValueError("Keep merged model weights outside the CLI sync folder")
        input_id = digest(manifest)
        out = args.results / input_id / f"seed-{args.seed}"
        receipt = completed_training(out, cfg, args.seed, input_id)
        merged_parent(args.pack, out, receipt, cfg["merged_dtype"], export=args.export)
        print(f"Verified FP32 merged parent at {args.export}")
