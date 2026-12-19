#!/usr/bin/env python3
"""Remote Google Colab pack runner executed via `google-colab-cli` (`colab exec`).

Mirrors `run_pack.ipynb` cell-for-cell without requiring an interactive browser or
`google.colab.drive.mount()` OAuth popup (Drive is mounted first by `colab drivemount`).

Environment variables:
  PACK_NAME     Exact pack folder name under `MyDrive/ArchiveSuite-Colab/packs/`,
                or `ALL` when explicitly requested. Required.
  DRIVE_ROOT    Override Drive root (default: `/content/drive/MyDrive/ArchiveSuite-Colab`).
  VLLM_VERSION  Pinned vLLM version (default: `0.31.0`).
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import runpy
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any

DRIVE_ROOT = Path(os.environ.get("DRIVE_ROOT", "/content/drive/MyDrive/ArchiveSuite-Colab"))
PACK_NAME = os.environ.get("PACK_NAME", "").strip()
VLLM_VERSION = os.environ.get("VLLM_VERSION", "0.31.0")
DEFAULT_NOTE_LINK_VLM_V2_PIP = (
    "transformers==5.24.0",
    "peft==0.21.2",
    "accelerate==1.16.0",
    "qwen-vl-utils==0.0.14",
    "pillow",
)
VALID_NOTE_LINK_VLM_V2_MODES = ("zero_shot_probe", "dry_run_overfit", "train_full")

# Keep Hugging Face weights & caches on fast local Colab NVMe (never slow Drive).
os.environ["HF_HOME"] = "/content/hf"
os.environ["XDG_CACHE_HOME"] = "/content/cache"
os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"


def log_gpu() -> None:
    try:
        out = subprocess.check_output(
            ["nvidia-smi", "--query-gpu=name,memory.total", "--format=csv,noheader"],
            text=True,
        ).strip()
        print(f"GPU: {out}", flush=True)
    except Exception as exc:
        print(f"GPU check skipped/unavailable ({exc})", flush=True)


def pack_type(pdir: Path) -> tuple[str, dict]:
    meta_path = pdir / "colab-pack.json"
    if not meta_path.is_file():
        meta_path = pdir / "pack-type.json"
    meta = json.loads(meta_path.read_text()) if meta_path.is_file() else {}
    ptype = meta.get("pack_type") or ("vllm-ocr" if (pdir / "candidates.json").is_file() else "generic")
    return ptype, meta


def install_deps(selected_packs: list[str]) -> None:
    need_vllm = False
    need_mineru = False
    need_peft = False
    need_yolo = False
    need_note_vlm = False
    for pname in selected_packs:
        pdir = DRIVE_ROOT / "packs" / pname
        ptype, meta = pack_type(pdir)
        if ptype in ("vllm-ocr", "vllm-ocr-ext", "vllm-seg"):
            need_vllm = True
            if meta.get("needs_mineru"):
                need_mineru = True
            if ptype == "vllm-seg" and any(c.get("adapter_rel") for c in meta.get("candidates", [])):
                need_peft = True
        elif ptype == "yolo-marks":
            need_yolo = True
        elif ptype == "note-link-vlm":
            need_note_vlm = True
        elif ptype == "note-link-vlm-v2":
            # Installed per-pack inside run_note_link_vlm_v2_pack() with pinned versions + torchao uninstall.
            pass

    if need_note_vlm:
        subprocess.check_call(
            [sys.executable, "-m", "pip", "install", "-q", "transformers>=4.49", "peft", "accelerate", "qwen-vl-utils", "pillow"]
        )
        print("note-link-vlm deps ready.", flush=True)

    if need_vllm:
        subprocess.check_call(
            [sys.executable, "-m", "pip", "install", "-q", f"vllm=={VLLM_VERSION}", "huggingface_hub", "pillow"]
        )
        if need_peft:
            subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", "peft", "accelerate"])
        if need_mineru:
            subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", "mineru-vl-utils"])
        import torch  # noqa: PLC0415
        import vllm  # noqa: PLC0415

        print("vLLM ready:", vllm.__version__, "torch:", torch.__version__, "cuda:", torch.cuda.is_available(), flush=True)

    if need_yolo:
        subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", "ultralytics", "pillow"])
        import ultralytics  # noqa: PLC0415

        print("Ultralytics ready:", ultralytics.__version__, flush=True)


def run_vllm_ocr_pack(pack_dir: Path, res_dir: Path) -> None:
    runners = Path("/content/runners") / pack_dir.name
    if runners.exists():
        shutil.rmtree(runners)
    shutil.copytree(pack_dir / "colab_support", runners)

    cands_path = pack_dir / "candidates.json"
    cands = json.loads(cands_path.read_text())
    root895 = res_dir / "895"
    root96 = res_dir / "96"
    root895.mkdir(parents=True, exist_ok=True)
    root96.mkdir(parents=True, exist_ok=True)

    selection = pack_dir / "pilot-public.json"
    public_dataset = DRIVE_ROOT / "datasets" / "public895"
    if selection.is_file():
        subprocess.check_call(
            [
                sys.executable,
                str(runners / "colab_prepare.py"),
                "public-pilot",
                str(selection),
                str(public_dataset / "public895.jsonl"),
                str(root895 / "pilot-public.jsonl"),
            ]
        )
    else:
        for split_root, ds_dir, manifest in [
            (root895, public_dataset, "public895.jsonl"),
            (root96, DRIVE_ROOT / "datasets" / "truth99", "truth99.jsonl"),
        ]:
            for mf in ("pilot3.jsonl", manifest):
                dst = split_root / mf
                if not dst.exists():
                    shutil.copy2(ds_dir / mf, dst)

    env = os.environ.copy()
    env["PYTHONPATH"] = str(runners) + (":" + env["PYTHONPATH"] if env.get("PYTHONPATH") else "")

    subprocess.check_call(
        [sys.executable, str(runners / "colab_prepare.py"), str(cands_path), str(root895), str(root96)],
        env=env,
    )

    failed = []
    for entry in cands:
        key = entry["key"]
        print(f"=== Running OCR candidate {key} ({entry.get('model')}) ===", flush=True)
        runs = (
            [("895", root895, "pilot-public.jsonl")]
            if selection.is_file()
            else [("895", root895, "public895.jsonl"), ("96", root96, "truth99.jsonl")]
        )
        for split, split_root, manifest in runs:
            if split not in entry.get("sets", ["895", "96"]):
                continue
            sess = split_root / key
            run_env = dict(env, SESSION_ROOT=str(sess))
            if selection.is_file():
                result = subprocess.run([sys.executable, str(runners / "family_run.py"), manifest], env=run_env)
                if result.returncode:
                    failed.append(key)
            else:
                subprocess.check_call([sys.executable, str(runners / "family_run.py"), manifest], env=run_env)
    if failed:
        raise RuntimeError(f"Pilot candidates needing inspection: {', '.join(failed)}")


def validate_vllm_ocr_ext_pack(pack_dir: Path) -> dict[str, Any]:
    """Validate a self-contained `vllm-ocr-ext` pack for empty-runtime execution (no Drive dataset tree).

    Verifies `ext_manifest.jsonl`, `candidates.json`, and every relative image path + optional SHA-256
    strictly inside `pack_dir`.
    """
    import hashlib  # noqa: PLC0415

    manifest_path = pack_dir / "ext_manifest.jsonl"
    cands_path = pack_dir / "candidates.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"vllm-ocr-ext pack missing ext_manifest.jsonl: {manifest_path}")
    if not cands_path.is_file():
        raise FileNotFoundError(f"vllm-ocr-ext pack missing candidates.json: {cands_path}")

    pack_resolved = pack_dir.resolve()
    rows = [json.loads(line) for line in manifest_path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not rows:
        raise ValueError(f"vllm-ocr-ext ext_manifest.jsonl is empty: {manifest_path}")

    verified_images = 0
    sha_checked = 0
    for idx, row in enumerate(rows):
        rel = str(row.get("image") or row.get("image_rel") or "").strip()
        if not rel:
            raise ValueError(f"ext_manifest.jsonl[{idx}] missing image/image_rel field")
        rel_path = Path(rel)
        if rel_path.is_absolute():
            raise ValueError(f"ext_manifest.jsonl[{idx}] image path must be relative, got {rel!r}")
        img_path = (pack_dir / rel_path).resolve()
        if not str(img_path).startswith(str(pack_resolved) + os.sep):
            raise ValueError(f"ext_manifest.jsonl[{idx}] image path escapes pack_dir: {rel!r}")
        if not img_path.is_file():
            raise FileNotFoundError(f"ext_manifest.jsonl[{idx}] missing bundled image: {img_path}")
        expected_sha = str(row.get("sha256") or row.get("image_sha256") or "").strip().lower()
        if expected_sha:
            actual_sha = hashlib.sha256(img_path.read_bytes()).hexdigest().lower()
            if actual_sha != expected_sha:
                raise ValueError(
                    f"ext_manifest.jsonl[{idx}] image SHA-256 mismatch for {rel}: "
                    f"expected={expected_sha}, actual={actual_sha}"
                )
            sha_checked += 1
        verified_images += 1

    cands = json.loads(cands_path.read_text(encoding="utf-8"))
    if not isinstance(cands, list) or not cands:
        raise ValueError(f"vllm-ocr-ext candidates.json must be a non-empty list: {cands_path}")

    return {
        "rows": len(rows),
        "verified_images": verified_images,
        "sha_checked": sha_checked,
        "candidates": [c.get("key") for c in cands],
    }


def run_vllm_ocr_ext_pack(pack_dir: Path, res_dir: Path) -> None:
    """Self-contained extension-strata OCR runner (`vllm-ocr-ext`) for empty Colab `/content` runtimes."""
    summary = validate_vllm_ocr_ext_pack(pack_dir)
    print(f"Validated vllm-ocr-ext pack: {summary}", flush=True)

    meta = json.loads((pack_dir / "pack-type.json").read_text(encoding="utf-8")) if (pack_dir / "pack-type.json").is_file() else {}
    for pkg in meta.get("extra_pip") or []:
        subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", str(pkg)])

    runners = Path("/content/runners") / pack_dir.name
    if runners.exists():
        shutil.rmtree(runners)
    shutil.copytree(pack_dir / "colab_support", runners)

    ext_root = res_dir / "ext"
    ext_root.mkdir(parents=True, exist_ok=True)
    # Materialize ext_manifest.jsonl + pilot3.jsonl in ext_root with absolute resolved pack image paths
    # (boxes_run.py resolves relative paths under SESSION_ROOT/ocr/, whereas absolute paths resolve directly
    # without creating symlinks inside res_dir).
    raw_manifest_rows = [
        json.loads(line) for line in (pack_dir / "ext_manifest.jsonl").read_text(encoding="utf-8").splitlines() if line.strip()
    ]
    mat_manifest_rows = []
    for row in raw_manifest_rows:
        r = dict(row)
        rel = str(r.get("image") or r.get("image_rel") or "").strip()
        r["image"] = str((pack_dir / rel).resolve())
        mat_manifest_rows.append(r)
    (ext_root / "ext_manifest.jsonl").write_text(
        "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in mat_manifest_rows),
        encoding="utf-8",
    )
    pilot3_src = pack_dir / "pilot3.jsonl"
    pilot3_dst = ext_root / "pilot3.jsonl"
    if pilot3_src.is_file():
        raw_p3 = [json.loads(line) for line in pilot3_src.read_text(encoding="utf-8").splitlines() if line.strip()]
        mat_p3 = []
        for row in raw_p3:
            r = dict(row)
            rel = str(r.get("image") or r.get("image_rel") or "").strip()
            r["image"] = str((pack_dir / rel).resolve())
            mat_p3.append(r)
        pilot3_dst.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in mat_p3), encoding="utf-8")
    else:
        pilot3_dst.write_text(
            "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in mat_manifest_rows[:3]),
            encoding="utf-8",
        )
    dst_images = ext_root / "images"

    cands_path = pack_dir / "candidates.json"
    cands = json.loads(cands_path.read_text(encoding="utf-8"))

    env = os.environ.copy()
    env["PYTHONPATH"] = str(runners) + (":" + env["PYTHONPATH"] if env.get("PYTHONPATH") else "")

    status_path = res_dir / "run_status.json"
    status_path.write_text(json.dumps({"state": "RUNNING", "mode": "vllm-ocr-ext", "total_candidates": len(cands)}, indent=2) + "\n")

    def _stream_cmd(cmd: list[str], *, cwd: str | None = None, cmd_env: dict[str, str] | None = None) -> int:
        import selectors  # noqa: PLC0415
        import signal  # noqa: PLC0415

        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            cwd=cwd,
            env=cmd_env,
            start_new_session=True,
        )
        assert proc.stdout is not None
        sel = selectors.DefaultSelector()
        sel.register(proc.stdout, selectors.EVENT_READ)
        try:
            while True:
                ready = sel.select(timeout=1.0)
                if ready:
                    line = proc.stdout.readline()
                    if line:
                        print(line, end="", flush=True)
                        continue
                    if proc.poll() is not None:
                        break
                elif proc.poll() is not None:
                    # Parent exited; drain briefly then kill any orphaned vLLM worker holding stdout open.
                    break
            rc = proc.wait(timeout=10)
        finally:
            sel.close()
            try:
                os.killpg(proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
        return rc

    failed: list[str] = []
    try:
        rc_prep = _stream_cmd(
            [sys.executable, "-u", str(runners / "colab_prepare.py"), str(cands_path), str(ext_root)],
            cmd_env=env,
        )
        if rc_prep != 0:
            raise RuntimeError(f"colab_prepare.py failed with rc={rc_prep}")

        for entry in cands:
            key = entry["key"]
            print(f"=== Running vllm-ocr-ext candidate {key} ({entry.get('model')}) ===", flush=True)
            sess = ext_root / key
            run_env = dict(env, SESSION_ROOT=str(sess))
            if entry.get("disable_v2_runner") or entry.get("logits_processor"):
                run_env["VLLM_USE_V2_MODEL_RUNNER"] = "0"
            rc = _stream_cmd(
                [sys.executable, "-u", str(runners / "family_run.py"), "ext_manifest.jsonl"],
                cmd_env=run_env,
                cwd=str(ext_root),
            )
            if rc != 0:
                failed.append(key)
    finally:
        # Remove symlink before results tar so download never ships absolute symlinks.
        if dst_images.is_symlink():
            dst_images.unlink()

    final_state = "FAILED" if failed else "COMPLETED"
    status_path.write_text(
        json.dumps(
            {
                "state": final_state,
                "mode": "vllm-ocr-ext",
                "total_candidates": len(cands),
                "failed_candidates": failed,
                "verified_images": summary["verified_images"],
            },
            indent=2,
        )
        + "\n"
    )
    if failed:
        raise RuntimeError(f"vllm-ocr-ext candidates failed: {', '.join(failed)}")


def wait_for_server(proc: subprocess.Popen, url: str, timeout_s: int) -> bool:
    import urllib.request  # noqa: PLC0415

    t0 = time.time()
    while time.time() - t0 < timeout_s:
        if proc.poll() is not None:
            return False
        try:
            with urllib.request.urlopen(url + "/health", timeout=10) as r:
                if r.status == 200:
                    return True
        except OSError:
            pass
        time.sleep(10)
    return False


def _merge_vllm_seg_adapter(base_model: str, base_revision: str | None, adapter_dir: Path, out_dir: Path) -> float:
    """Merge a PEFT LoRA adapter onto its pinned base model on Colab local NVMe in bf16 for vllm serve."""
    import gc  # noqa: PLC0415
    import torch  # noqa: PLC0415
    from peft import PeftModel  # noqa: PLC0415
    from transformers import AutoModelForImageTextToText, AutoProcessor  # noqa: PLC0415

    t0 = time.time()
    if out_dir.exists():
        shutil.rmtree(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    base = AutoModelForImageTextToText.from_pretrained(base_model, revision=base_revision, dtype=torch.bfloat16)
    peft_model = PeftModel.from_pretrained(base, str(adapter_dir))
    merged = peft_model.merge_and_unload()
    merged.save_pretrained(str(out_dir), safe_serialization=True)
    AutoProcessor.from_pretrained(base_model, revision=base_revision).save_pretrained(str(out_dir))
    del merged, peft_model, base
    gc.collect()
    if torch.cuda.is_available():
        torch.cuda.empty_cache()
    return round(time.time() - t0, 2)


def _gpu_info() -> dict[str, Any]:
    try:
        out = subprocess.check_output(
            ["nvidia-smi", "--query-gpu=name,memory.total", "--format=csv,noheader,nounits"],
            text=True,
        ).strip().splitlines()[0]
        name, mem = [x.strip() for x in out.split(",", 1)]
        return {"gpu_name": name, "gpu_mem_total_mib": int(mem)}
    except Exception:
        return {"gpu_name": "unknown", "gpu_mem_total_mib": None}


def run_vllm_seg_pack(pack_dir: Path, res_dir: Path) -> None:
    """W47.wh-seg-kit-c3 / W46.seg-scale-96win-probe: each candidate's segmentation windows against its own vLLM
    server, sent by the bench's institutional-compute/cluster_seg.py run (resumable: a rerun skips answered windows).
    Supports optional PEFT LoRA adapter merge (adapter_rel + base_model + base_revision) and records per-candidate
    load time, GPU memory, and wall time in <key>-metrics.json."""
    cfg = json.loads((pack_dir / "pack-type.json").read_text())
    code = Path("/content/seg_runners") / pack_dir.name
    if code.exists():
        shutil.rmtree(code)
    shutil.copytree(pack_dir / "segbench", code)
    url = "http://127.0.0.1:8000"
    vllm_bin = shutil.which("vllm")
    gpu_meta = _gpu_info()
    failed = []
    for c in cfg["candidates"]:
        key, model = c["key"], c["model"]
        print(f"=== Segmentation candidate {key} ({model}) ===", flush=True)
        merge_s = 0.0
        served_path = model
        extra_serve: list[str] = []
        if c.get("adapter_rel"):
            merged_dir = Path("/content/seg_merged") / pack_dir.name / key
            print(f"Merging adapter {c['adapter_rel']} onto {c['base_model']}@{c.get('base_revision')} -> {merged_dir}", flush=True)
            merge_s = _merge_vllm_seg_adapter(
                c["base_model"], c.get("base_revision"), pack_dir / c["adapter_rel"], merged_dir
            )
            served_path = str(merged_dir)
            extra_serve = ["--served-model-name", model]
            print(f"Merged {key} in {merge_s}s", flush=True)
        serve = ([vllm_bin, "serve", served_path] if vllm_bin else
                 [sys.executable, "-m", "vllm.entrypoints.openai.api_server", "--model", served_path])
        serve += ["--port", "8000", "--max-model-len", str(c.get("max_model_len", 32768)),
                  "--limit-mm-per-prompt", json.dumps({"image": 8}), *extra_serve, *c.get("args", [])]
        metrics: dict[str, Any] = {
            "key": key,
            "model": model,
            "served_path": served_path,
            "merge_s": merge_s,
            **gpu_meta,
        }
        with (res_dir / f"{key}-vllm.log").open("a") as log:
            t_load = time.time()
            proc = subprocess.Popen(serve, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
            try:
                if not wait_for_server(proc, url, 3600):
                    metrics["load_s"] = round(time.time() - t_load, 2)
                    metrics["status"] = "server_failed"
                    (res_dir / f"{key}-metrics.json").write_text(json.dumps(metrics, indent=2) + "\n")
                    print(f"!!! {key}: the vLLM server did not come up (see {key}-vllm.log)", flush=True)
                    failed.append(key)
                    continue
                metrics["load_s"] = round(time.time() - t_load, 2)
                metrics["gpu_mem_after_load_mib"] = gpu_used_mib()
                # cluster_seg.py reads <pack>/images: one shared image set, linked beside each candidate's requests
                local = Path("/content/seg_packs") / pack_dir.name / key
                if local.exists():
                    shutil.rmtree(local)
                local.mkdir(parents=True)
                for name in ("windows.jsonl", "pack.json"):
                    shutil.copy2(pack_dir / key / name, local / name)
                (local / "images").symlink_to(pack_dir / "images", target_is_directory=True)
                env = dict(os.environ, IC_SEG_KEY=key, PYTHONPATH=str(code))
                t_run = time.time()
                r = subprocess.run([sys.executable, str(code / "institutional-compute" / "cluster_seg.py"), "run",
                                    "--pack", str(local), "--out", str(res_dir), "--label", key,
                                    "--model", model, "--url", url, "--concurrency", str(c.get("concurrency", 8)),
                                    "--warmup"], env=env)
                metrics["run_s"] = round(time.time() - t_run, 2)
                metrics["gpu_mem_after_run_mib"] = gpu_used_mib()
                metrics["rc"] = r.returncode
                metrics["status"] = "ok" if r.returncode == 0 else "run_failed"
                (res_dir / f"{key}-metrics.json").write_text(json.dumps(metrics, indent=2) + "\n")
                if r.returncode:
                    failed.append(key)
            finally:
                stop_server(proc)
                if c.get("adapter_rel"):
                    merged_dir = Path("/content/seg_merged") / pack_dir.name / key
                    if merged_dir.exists():
                        shutil.rmtree(merged_dir, ignore_errors=True)
    if failed:
        raise RuntimeError(f"Segmentation candidates needing inspection: {', '.join(failed)}")


def gpu_used_mib() -> int:
    out = subprocess.check_output(["nvidia-smi", "--query-gpu=memory.used", "--format=csv,noheader,nounits"], text=True)
    return max(int(x) for x in out.split())


def stop_server(proc: subprocess.Popen) -> None:
    """Stop a vLLM server and its engine processes (its own session), then wait for the GPU memory to come back
    before the next candidate's server claims 90% of it."""
    import signal  # noqa: PLC0415

    for sig, wait in ((signal.SIGTERM, 120), (signal.SIGKILL, 30)):
        try:
            os.killpg(proc.pid, sig)
        except ProcessLookupError:
            break
        try:
            proc.wait(timeout=wait)
            break
        except subprocess.TimeoutExpired:
            continue
    try:
        os.killpg(proc.pid, signal.SIGKILL)   # any engine child left behind
    except ProcessLookupError:
        pass
    t0 = time.time()
    while time.time() - t0 < 300 and gpu_used_mib() > 2048:
        time.sleep(5)
    print(f"GPU memory in use after the server stopped: {gpu_used_mib()} MiB", flush=True)


def file_sha256(path: Path) -> str:
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def seg_train_command(local: Path, out: Path, cfg: dict, seed: int, input_id: str) -> list[str]:
    t = cfg["train"]
    return [sys.executable, "-u", str(local / "train_seg.py"), "train", "--data", str(local / "train"),
            "--images", str(local / "images"), "--model", cfg["model"], "--revision",
            cfg["revision"], "--out", str(out), "--input-id", input_id, "--resume",
            "--save-every", str(t["save_every"]), "--seed", str(seed), "--rank", str(t["rank"]),
            "--lr", str(t["lr"]), "--accum", str(t["accum"]), "--max-len", str(t.get("max_len", 24576)),
            *(["--max-windows", str(t["max_windows"])] if t.get("max_windows") else [])]


def run_seg_train_pack(pack_dir: Path, res_dir: Path) -> None:
    """Verify the frozen inputs on runtime disk, then run the selected resumable LoRA recipe."""
    freeze = json.loads((pack_dir / "freeze.json").read_text())
    input_id = file_sha256(pack_dir / "freeze.json")
    local = Path("/content") / pack_dir.name
    is_1c1 = "seg_1c1_runtime.py" in freeze["files"]
    if is_1c1:
        if not DRIVE_ROOT.is_relative_to(Path("/content/drive")):
            # CLI results only survive teardown if the runner stops for collection.
            # Verify the mode before staging anything onto ephemeral storage.
            config_bytes = (pack_dir / "pack-type.json").read_bytes()
            if hashlib.sha256(config_bytes).hexdigest() != freeze["files"].get("pack-type.json"):
                raise RuntimeError("pack digest mismatch: pack-type.json")
            config = json.loads(config_bytes)
            bounded_arm = (config.get("mode") == "arm-a"
                           and int(os.environ.get("SEG_1C1_MAX_SLICE_SECONDS", "0")) > 0)
            if config.get("pack_type") != "seg-1c1" or not (config.get("mode") == "kernel-bench" or bounded_arm):
                raise ValueError("1C-1 local training requires a bounded Arm A slice")
        local /= input_id
    local.mkdir(parents=True, exist_ok=True)
    for rel, digest in freeze["files"].items():
        if Path(rel).is_absolute() or ".." in Path(rel).parts:
            raise ValueError(f"unsafe path in pack freeze manifest: {rel}")
        dst = local / rel
        if not dst.exists() or file_sha256(dst) != digest:
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(pack_dir / rel, dst)
            if file_sha256(dst) != digest:
                raise RuntimeError(f"pack digest mismatch: {rel}")
            if rel == "images.tar":
                (local / "unpacked").unlink(missing_ok=True)
    cfg = json.loads((local / "pack-type.json").read_text())   # the verified copy
    if not (local / "unpacked").exists():
        import tarfile

        with tarfile.open(local / "images.tar") as archive:
            archive.extractall(local, filter="data")
        (local / "unpacked").touch()
    if cfg["pack_type"] == "seg-1c1":
        runtime = runpy.run_path(str(local / "seg_1c1_runtime.py"))
        runtime["run"](local, res_dir, cfg, input_id, seg_train_command)
        return
    subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", *cfg["pip"]])
    # Colab base image ships stale torchao 0.10.0 which crashes peft>=0.21.2 (expects >0.16.0 or absent).
    subprocess.run([sys.executable, "-m", "pip", "uninstall", "-y", "-q", "torchao"], check=False)
    from importlib.metadata import version  # noqa: PLC0415

    env = {name.split("=")[0]: version(name.split("=")[0]) for name in ("torch", *cfg["pip"])}
    print("training stack:", env, flush=True)
    for seed in cfg["seeds"]:
        out = res_dir / f"seed-{seed}"
        out.mkdir(parents=True, exist_ok=True)
        if (out / "train.json").exists():
            print(f"seed {seed}: already trained", flush=True)
            continue
        setting = out / "run-environment.json"
        if setting.exists() and json.loads(setting.read_text()) != env:
            raise RuntimeError(f"seed {seed}: resuming under different training packages")
        setting.write_text(json.dumps(env, indent=2))
        print(f"=== seed {seed} ===", flush=True)
        cmd = seg_train_command(local, out, cfg, seed, input_id)
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
        assert proc.stdout is not None
        for line in proc.stdout:
            print(line, end="", flush=True)
        rc = proc.wait()
        if rc != 0:
            raise RuntimeError(f"train_seg.py seed {seed} failed with rc={rc}")


def run_yolo_marks_pack(pack_dir: Path, res_dir: Path) -> None:
    cfg = json.loads((pack_dir / "pack-type.json").read_text())
    local_pack = Path("/content/yolo_packs") / pack_dir.name
    if local_pack.exists():
        shutil.rmtree(local_pack)
    shutil.copytree(pack_dir, local_pack)
    script = local_pack / cfg.get("script", "marks_detect_own_cluster.py")
    local_out = Path("/content/yolo_out") / pack_dir.name
    local_out.mkdir(parents=True, exist_ok=True)

    subprocess.check_call([sys.executable, str(script), "check", "--pack", str(local_pack)])
    subprocess.check_call(
        [
            sys.executable,
            str(script),
            "train",
            "--pack",
            str(local_pack),
            "--out",
            str(local_out),
            "--epochs",
            str(cfg.get("pilot_epochs", 1)),
            "--name",
            "pilot",
            "--lr0",
            str(cfg.get("lr0", 0.001)),
            "--batch",
            str(cfg.get("batch", 16)),
            "--imgsz",
            str(cfg.get("imgsz", 1024)),
        ]
    )
    subprocess.check_call(
        [sys.executable, str(script), "predict", "--pack", str(local_pack), "--out", str(local_out), "--name", "pilot"]
    )
    run_name = cfg.get("run_name", "own")
    subprocess.check_call(
        [
            sys.executable,
            str(script),
            "train",
            "--pack",
            str(local_pack),
            "--out",
            str(local_out),
            "--epochs",
            str(cfg.get("train_epochs", 40)),
            "--name",
            run_name,
            "--lr0",
            str(cfg.get("lr0", 0.001)),
            "--batch",
            str(cfg.get("batch", 16)),
            "--imgsz",
            str(cfg.get("imgsz", 1024)),
        ]
    )
    subprocess.check_call(
        [sys.executable, str(script), "predict", "--pack", str(local_pack), "--out", str(local_out), "--name", run_name]
    )
    shutil.copytree(local_out / "out", res_dir / "out", dirs_exist_ok=True)
    for rel in (f"runs/{run_name}/weights/best.pt", f"runs/{run_name}/results.csv", f"runs/{run_name}/args.yaml"):
        src = local_out / rel
        if src.is_file():
            dst = res_dir / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)


def _pip_pkg_name(spec: str) -> str:
    return re.split(r"[=<>!~;\[\s]", spec.strip(), maxsplit=1)[0].strip()


def stage_note_link_vlm_v2_local(
    pack_dir: Path, local_root: Path = Path("/content")
) -> tuple[Path, dict, str]:
    """Verify `freeze.json` SHA-256 digests and stage into a clean digest-keyed local dir."""
    freeze_path = pack_dir / "freeze.json"
    if not freeze_path.is_file():
        raise RuntimeError(f"note-link-vlm-v2 pack missing required freeze.json: {pack_dir}")
    freeze = json.loads(freeze_path.read_text())
    files_map = freeze.get("files")
    if not isinstance(files_map, dict) or not files_map:
        raise RuntimeError(f"freeze.json missing non-empty 'files' digest map: {freeze_path}")
    input_id = file_sha256(freeze_path)
    local_dir = local_root / f"{pack_dir.name}-{input_id[:12]}"

    # Never mix two pack revisions: if an existing dir has a different freeze digest, wipe it.
    existing_freeze = local_dir / "freeze.json"
    if local_dir.exists() and (not existing_freeze.is_file() or file_sha256(existing_freeze) != input_id):
        shutil.rmtree(local_dir)
    local_dir.mkdir(parents=True, exist_ok=True)

    resolved_local = local_dir.resolve()
    images_tar_refreshed = False
    for rel, digest in files_map.items():
        dst = (local_dir / rel).resolve()
        if resolved_local not in dst.parents:
            raise RuntimeError(f"freeze.json path escapes pack directory: {rel!r}")
        if not dst.exists() or file_sha256(dst) != digest:
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(pack_dir / rel, dst)
            if file_sha256(dst) != digest:
                raise RuntimeError(f"pack digest mismatch: {rel}")
            if rel == "images.tar":
                images_tar_refreshed = True
                (local_dir / "unpacked").unlink(missing_ok=True)
    if pack_dir.resolve() != resolved_local:
        shutil.copyfile(freeze_path, existing_freeze)

    images_tar = local_dir / "images.tar"
    if images_tar.is_file() and (images_tar_refreshed or not (local_dir / "unpacked").exists()):
        # Extract strictly into `images/` with tar-member validation so an archive can never
        # overwrite verified frozen metadata/splits or escape `local_dir/images`.
        import tarfile
        from pathlib import PurePosixPath

        protected_rel = {PurePosixPath(rel).as_posix().lstrip("./") for rel in files_map}
        protected_rel.update({"freeze.json", "colab-pack.json", "unpacked"})

        stale_images = local_dir / "images"
        if stale_images.exists():
            shutil.rmtree(stale_images)
        tmp_extract = local_dir / ".extract_tmp"
        if tmp_extract.exists():
            shutil.rmtree(tmp_extract)
        tmp_extract.mkdir(parents=True, exist_ok=True)
        resolved_tmp = tmp_extract.resolve()
        try:
            with tarfile.open(images_tar, "r:*") as tf:
                members = tf.getmembers()
                for m in members:
                    if not (m.isfile() or m.isdir()):
                        raise RuntimeError(f"images.tar contains disallowed non-regular member: {m.name!r}")
                    norm = PurePosixPath(m.name)
                    parts = [p for p in norm.parts if p not in ("", ".")]
                    if norm.is_absolute() or not parts or any(p == ".." for p in parts):
                        raise RuntimeError(f"images.tar contains unsafe path: {m.name!r}")
                    if parts[0] != "images":
                        raise RuntimeError(
                            f"images.tar member {m.name!r} must live strictly under 'images/' "
                            "(refusing to overwrite top-level verified files)"
                        )
                    rel_posix = "/".join(parts)
                    if rel_posix in protected_rel:
                        raise RuntimeError(
                            f"images.tar member {m.name!r} collides with verified frozen file {rel_posix!r}"
                        )
                    target_tmp = (tmp_extract / Path(*parts)).resolve()
                    if resolved_tmp != target_tmp and resolved_tmp not in target_tmp.parents:
                        raise RuntimeError(f"images.tar member escapes extraction root: {m.name!r}")
                    if m.isdir():
                        target_tmp.mkdir(parents=True, exist_ok=True)
                    else:
                        target_tmp.parent.mkdir(parents=True, exist_ok=True)
                        src_fh = tf.extractfile(m)
                        if src_fh is None:
                            raise RuntimeError(f"images.tar failed reading member: {m.name!r}")
                        with src_fh, target_tmp.open("wb") as out_fh:
                            shutil.copyfileobj(src_fh, out_fh)
            extracted_images = tmp_extract / "images"
            if extracted_images.exists():
                shutil.move(str(extracted_images), str(local_dir / "images"))
            else:
                (local_dir / "images").mkdir(parents=True, exist_ok=True)
        finally:
            if tmp_extract.exists():
                shutil.rmtree(tmp_extract)
        (local_dir / "unpacked").touch()

    _, meta = pack_type(local_dir)
    return local_dir, meta, input_id


def verify_note_link_vlm_v2_env(python_exe: str | None = None) -> dict:
    """Verify in a fresh child Python that `torchao` is absent and core ML packages import."""
    check_code = (
        "import importlib.util, json\n"
        "if importlib.util.find_spec('torchao') is not None:\n"
        "    raise SystemExit('torchao is still importable after uninstall')\n"
        "import transformers, peft, accelerate\n"
        "print(json.dumps({\n"
        "    'torchao': 'absent',\n"
        "    'transformers': transformers.__version__,\n"
        "    'peft': peft.__version__,\n"
        "    'accelerate': accelerate.__version__,\n"
        "}))\n"
    )
    proc = subprocess.run(
        [python_exe or sys.executable, "-c", check_code],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise RuntimeError(f"note-link-vlm-v2 environment preflight failed: {detail}")
    return json.loads(proc.stdout.strip().splitlines()[-1])


def collect_run_environment(pip_pkgs: list[str] | tuple[str, ...]) -> dict:
    from importlib.metadata import PackageNotFoundError, version  # noqa: PLC0415

    names: list[str] = ["torch", "torchao"]
    for spec in pip_pkgs:
        pkg = _pip_pkg_name(spec)
        if pkg and pkg not in names:
            names.append(pkg)
    packages: dict[str, str] = {}
    for name in names:
        try:
            packages[name] = version(name)
        except PackageNotFoundError:
            packages[name] = "absent"
    return {
        "python": sys.version.split()[0],
        "pip_spec": list(pip_pkgs),
        "packages": packages,
    }


def build_note_link_vlm_v2_cmd(
    local_dir: Path, res_dir: Path, meta: dict, input_id: str | None = None
) -> list[str]:
    mode = meta.get("mode")
    if mode not in VALID_NOTE_LINK_VLM_V2_MODES:
        raise ValueError(
            f"colab-pack.json must explicitly set 'mode' to one of {VALID_NOTE_LINK_VLM_V2_MODES}, got {mode!r}"
        )
    script = local_dir / str(meta.get("script", "note_link_vlm_v2_train.py"))
    cmd = [
        sys.executable,
        "-u",
        str(script),
        "--pack",
        str(local_dir),
        "--out",
        str(res_dir),
        "--mode",
        str(mode),
    ]
    key_to_flag = [
        (("model", "model_id"), "--model"),
        (("revision",), "--revision"),
        (("coord_mode",), "--coord-mode"),
        (("patch_size",), "--patch-size"),
        (("lora_scope",), "--lora-scope"),
        (("epochs",), "--epochs"),
        (("rank", "r"), "--rank"),
        (("lora_alpha",), "--lora-alpha"),
        (("lora_dropout",), "--lora-dropout"),
        (("lr",), "--lr"),
        (("weight_decay",), "--weight-decay"),
        (("grad_accum",), "--grad-accum"),
        (("warmup_ratio",), "--warmup-ratio"),
        (("min_lr_ratio",), "--min-lr-ratio"),
        (("neg_weight",), "--neg-weight"),
        (("min_pixels",), "--min-pixels"),
        (("max_pixels",), "--max-pixels"),
        (("max_new_tokens",), "--max-new-tokens"),
        (("seed",), "--seed"),
        (("save_every",), "--save-every"),
        (("probe_models",), "--probe-models"),
        (("probe_jsonl",), "--probe-jsonl"),
    ]
    for keys, flag in key_to_flag:
        for k in keys:
            if k in meta and meta[k] is not None:
                cmd.extend([flag, str(meta[k])])
                break
    resolved_input_id = input_id or meta.get("input_id")
    if resolved_input_id:
        cmd.extend(["--input-id", str(resolved_input_id)])
    if meta.get("resume"):
        cmd.append("--resume")
    if meta.get("enable_thinking"):
        cmd.append("--enable-thinking")
    # Never forward --skip-gate-check from remote Colab packs.
    return cmd


def run_note_link_vlm_v2_pack(pack_dir: Path, res_dir: Path, *, definition_reader: bool = False) -> None:
    """W52.proc-note-link-vlm-localize: pinned LoRA-v2 trainer/probe/dry-run runner."""
    local, meta, input_id = stage_note_link_vlm_v2_local(pack_dir, Path("/content"))
    # Validate explicit mode before spending time installing packages.
    if definition_reader:
        script = local / "note_def_train.py"
        cmd = [sys.executable, "-u", str(script), "--pack", str(local), "--out", str(res_dir),
               "--input-id", input_id]
    else:
        cmd = build_note_link_vlm_v2_cmd(local, res_dir, meta, input_id=input_id)
    pip_pkgs = list(meta.get("pip") or DEFAULT_NOTE_LINK_VLM_V2_PIP)
    subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", *pip_pkgs])
    # Colab base image ships stale torchao 0.10.0 which crashes peft (expects >0.16.0 or absent).
    subprocess.check_call([sys.executable, "-m", "pip", "uninstall", "-y", "-q", "torchao"])
    verified_imports = verify_note_link_vlm_v2_env()

    env_info = collect_run_environment(pip_pkgs)
    env_info["verified_imports"] = verified_imports
    print("note-link-vlm-v2 stack:", json.dumps(env_info), flush=True)
    env_path = res_dir / "run-environment.json"
    if meta.get("resume") and env_path.is_file():
        prior = json.loads(env_path.read_text())
        if prior.get("packages") != env_info["packages"]:
            raise RuntimeError(
                f"resuming note-link-vlm-v2 under different training packages: "
                f"{prior.get('packages')} != {env_info['packages']}"
            )
    env_path.write_text(json.dumps(env_info, indent=2) + "\n")

    run_env = os.environ.copy()
    run_env["PYTHONPATH"] = str(local) + (":" + run_env["PYTHONPATH"] if run_env.get("PYTHONPATH") else "")
    proc = subprocess.Popen(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
        env=run_env,
    )
    started_at = time.monotonic()
    last_output = [started_at]
    stop_heartbeat = threading.Event()
    status_path = res_dir / "run_status.json"

    def _heartbeat() -> None:
        while not stop_heartbeat.wait(60.0):
            now = time.monotonic()
            if now - last_output[0] < 55.0:
                continue
            detail = ""
            if status_path.is_file():
                try:
                    detail = f" status={status_path.read_text().strip()}"
                except OSError:
                    detail = ""
            print(f"[heartbeat] elapsed={now - started_at:.0f}s{detail}", flush=True)
            last_output[0] = now

    hb_thread = threading.Thread(target=_heartbeat, name="note-link-heartbeat", daemon=True)
    hb_thread.start()
    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            last_output[0] = time.monotonic()
            print(line, end="", flush=True)
        rc = proc.wait()
    finally:
        stop_heartbeat.set()
        hb_thread.join(timeout=5.0)
    if rc != 0:
        raise RuntimeError(f"{Path(cmd[2]).name} failed with rc={rc}")


def main() -> int:
    if not PACK_NAME:
        raise SystemExit("ERROR: PACK_NAME environment variable is required.")
    log_gpu()
    if not DRIVE_ROOT.is_dir():
        raise SystemExit(f"ERROR: Missing {DRIVE_ROOT} — run `colab drivemount` and verify ArchiveSuite-Colab exists.")

    all_packs = sorted(p.name for p in (DRIVE_ROOT / "packs").iterdir() if p.is_dir())
    selected_packs = all_packs if PACK_NAME == "ALL" else [PACK_NAME]
    for pname in selected_packs:
        if not (DRIVE_ROOT / "packs" / pname).is_dir():
            raise SystemExit(f"ERROR: Pack {pname!r} not found in {DRIVE_ROOT / 'packs'} (available: {all_packs})")
    print("Available packs:", all_packs, flush=True)
    print("Selected packs:", selected_packs, flush=True)

    install_deps(selected_packs)

    for pname in selected_packs:
        pdir = DRIVE_ROOT / "packs" / pname
        rdir = DRIVE_ROOT / "results" / pname
        rdir.mkdir(parents=True, exist_ok=True)
        ptype, _ = pack_type(pdir)
        print(f">>> Starting pack {pname} (type={ptype}) -> {rdir}", flush=True)
        if ptype == "vllm-ocr":
            run_vllm_ocr_pack(pdir, rdir)
        elif ptype == "vllm-ocr-ext":
            run_vllm_ocr_ext_pack(pdir, rdir)
        elif ptype == "vllm-seg":
            run_vllm_seg_pack(pdir, rdir)
        elif ptype in ("seg-train", "seg-1c1"):
            run_seg_train_pack(pdir, rdir)
        elif ptype == "yolo-marks":
            run_yolo_marks_pack(pdir, rdir)
        elif ptype == "note-link-vlm":
            meta = json.loads((pdir / "colab-pack.json").read_text())
            proc = subprocess.Popen(
                [
                    sys.executable, "-u", str(pdir / "note_link_vlm_train.py"),
                    "--pack", str(pdir), "--out", str(rdir),
                    "--epochs", str(meta.get("epochs", 3)),
                    "--mode", str(meta.get("mode", "pilot")),
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                bufsize=1,
            )
            assert proc.stdout is not None
            for line in proc.stdout:
                print(line, end="", flush=True)
            rc = proc.wait()
            if rc != 0:
                raise RuntimeError(f"note_link_vlm_train.py failed with rc={rc}")
        elif ptype == "seg-1c2":
            # W46.seg-adapt-second-material-colab-pilot: the pack carries its own checked runner and pip pins
            rc = subprocess.call([sys.executable, "-u", str(pdir / "seg_1c2_remote.py"), "--pack", str(pdir),
                                  "--out", str(rdir)])
            if rc != 0:
                raise RuntimeError(f"seg_1c2_remote.py failed with rc={rc}")
        elif ptype == "p2-surplus-2c1":
            # W52.colab-jan15-p2-surplus: isolated per-candidate venvs for Unlimited-OCR-2 & Surya 2.5
            rc = subprocess.call([sys.executable, "-u", str(pdir / "p2_surplus_2c1_remote.py"), "--pack", str(pdir),
                                  "--out", str(rdir)])
            if rc != 0:
                raise RuntimeError(f"p2_surplus_2c1_remote.py failed with rc={rc}")
        elif ptype == "whisper-audio":
            # W49.colab-corpus-convert-full Stage 3: the pack carries its own Whisper runner (phase2_audio_colab.py)
            rc = subprocess.call([sys.executable, "-u", str(pdir / "whisper_audio_remote.py"), "--pack", str(pdir),
                                  "--out", str(rdir)])
            if rc != 0:
                raise RuntimeError(f"whisper_audio_remote.py failed with rc={rc}")
        elif ptype == "note-link-vlm-v2":
            run_note_link_vlm_v2_pack(pdir, rdir)
        elif ptype == "note-def-reader":
            run_note_link_vlm_v2_pack(pdir, rdir, definition_reader=True)
        else:
            raise RuntimeError(f"Unsupported pack_type {ptype} in {pdir}")
        print(f"<<< Finished pack {pname}", flush=True)

    print("=== Completion summary ===", flush=True)
    for pname in selected_packs:
        rdir = DRIVE_ROOT / "results" / pname
        print(f"=== {pname} ===", flush=True)
        for status_file in sorted(rdir.rglob("*status.json")):
            rel = status_file.relative_to(rdir)
            st = json.loads(status_file.read_text())
            summary = {
                k: st.get(k)
                for k in (
                    "state",
                    "mode",
                    "done",
                    "total",
                    "errors",
                    "capped",
                    "eval_pages",
                    "total_boxes",
                    "gate_passed",
                    "best_epoch",
                )
                if k in st
            }
            print(" ", rel, "->", summary, flush=True)
    print("ALL SELECTED PACKS FINISHED.", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
