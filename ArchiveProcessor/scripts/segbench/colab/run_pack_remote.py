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

import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

DRIVE_ROOT = Path(os.environ.get("DRIVE_ROOT", "/content/drive/MyDrive/ArchiveSuite-Colab"))
PACK_NAME = os.environ.get("PACK_NAME", "").strip()
VLLM_VERSION = os.environ.get("VLLM_VERSION", "0.31.0")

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
    need_yolo = False
    need_note_vlm = False
    for pname in selected_packs:
        pdir = DRIVE_ROOT / "packs" / pname
        ptype, meta = pack_type(pdir)
        if ptype in ("vllm-ocr", "vllm-seg"):
            need_vllm = True
            if meta.get("needs_mineru"):
                need_mineru = True
        elif ptype == "yolo-marks":
            need_yolo = True
        elif ptype == "note-link-vlm":
            need_note_vlm = True

    if need_note_vlm:
        subprocess.check_call(
            [sys.executable, "-m", "pip", "install", "-q", "transformers>=4.49", "peft", "accelerate", "qwen-vl-utils", "pillow"]
        )
        print("note-link-vlm deps ready.", flush=True)

    if need_vllm:
        subprocess.check_call(
            [sys.executable, "-m", "pip", "install", "-q", f"vllm=={VLLM_VERSION}", "huggingface_hub", "pillow"]
        )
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


def run_vllm_seg_pack(pack_dir: Path, res_dir: Path) -> None:
    """W47.wh-seg-kit-c3: each candidate's segmentation windows (seg_kit_c3_teacher.py pack) against its own vLLM
    server, sent by the bench's institutional-compute/cluster_seg.py run (resumable: a rerun skips answered windows).
    A candidate whose server will not start or whose run fails is recorded and the next one still runs."""
    cfg = json.loads((pack_dir / "pack-type.json").read_text())
    code = Path("/content/seg_runners") / pack_dir.name
    if code.exists():
        shutil.rmtree(code)
    shutil.copytree(pack_dir / "segbench", code)
    url = "http://127.0.0.1:8000"
    vllm_bin = shutil.which("vllm")
    failed = []
    for c in cfg["candidates"]:
        key, model = c["key"], c["model"]
        print(f"=== Segmentation candidate {key} ({model}) ===", flush=True)
        serve = ([vllm_bin, "serve", model] if vllm_bin else
                 [sys.executable, "-m", "vllm.entrypoints.openai.api_server", "--model", model])
        serve += ["--port", "8000", "--max-model-len", str(c.get("max_model_len", 32768)),
                  "--limit-mm-per-prompt", json.dumps({"image": 8}), *c.get("args", [])]
        with (res_dir / f"{key}-vllm.log").open("a") as log:
            proc = subprocess.Popen(serve, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
            try:
                if not wait_for_server(proc, url, 3600):
                    print(f"!!! {key}: the vLLM server did not come up (see {key}-vllm.log)", flush=True)
                    failed.append(key)
                    continue
                # cluster_seg.py reads <pack>/images: one shared image set, linked beside each candidate's requests
                local = Path("/content/seg_packs") / pack_dir.name / key
                if local.exists():
                    shutil.rmtree(local)
                local.mkdir(parents=True)
                for name in ("windows.jsonl", "pack.json"):
                    shutil.copy2(pack_dir / key / name, local / name)
                (local / "images").symlink_to(pack_dir / "images", target_is_directory=True)
                env = dict(os.environ, IC_SEG_KEY=key, PYTHONPATH=str(code))
                r = subprocess.run([sys.executable, str(code / "institutional-compute" / "cluster_seg.py"), "run",
                                    "--pack", str(local), "--out", str(res_dir), "--label", key,
                                    "--model", model, "--url", url, "--concurrency", str(c.get("concurrency", 8)),
                                    "--warmup"], env=env)
                if r.returncode:
                    failed.append(key)
            finally:
                stop_server(proc)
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
    import hashlib  # noqa: PLC0415

    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def run_seg_train_pack(pack_dir: Path, res_dir: Path) -> None:
    """W47.wh-seg-kit-c3: LoRA-train the Mac 2B (institutional-compute/train_seg.py train --resume) once per seed on
    a frozen pack (freeze.json: every file's SHA-256, checked after the copy to the runtime disk). Adapters only come
    back; the Mac merges and converts. A rerun resumes an unfinished seed from its resume.pt and skips a finished
    one. As run_seg_general.ipynb did for W46.seg-general-train, unattended."""
    freeze = json.loads((pack_dir / "freeze.json").read_text())
    input_id = file_sha256(pack_dir / "freeze.json")
    local = Path("/content") / pack_dir.name
    local.mkdir(parents=True, exist_ok=True)
    for rel, digest in freeze["files"].items():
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
        subprocess.check_call(["tar", "-xf", str(local / "images.tar"), "-C", str(local)])
        (local / "unpacked").touch()
    subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", *cfg["pip"]])
    # Colab base image ships stale torchao 0.10.0 which crashes peft>=0.21.2 (expects >0.16.0 or absent).
    subprocess.run([sys.executable, "-m", "pip", "uninstall", "-y", "-q", "torchao"], check=False)
    from importlib.metadata import version  # noqa: PLC0415

    env = {name.split("=")[0]: version(name.split("=")[0]) for name in ("torch", *cfg["pip"])}
    print("training stack:", env, flush=True)
    t = cfg["train"]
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
        cmd = [sys.executable, "-u", str(local / "train_seg.py"), "train", "--data", str(local / "train"),
               "--images", str(local / "images"), "--model", cfg["model"], "--revision",
               cfg["revision"], "--out", str(out), "--input-id", input_id, "--resume",
               "--save-every", str(t["save_every"]), "--seed", str(seed), "--rank", str(t["rank"]),
               "--lr", str(t["lr"]), "--accum", str(t["accum"]), "--max-len", str(t.get("max_len", 24576)),
               *(["--max-windows", str(t["max_windows"])] if t.get("max_windows") else [])]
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
        elif ptype == "vllm-seg":
            run_vllm_seg_pack(pdir, rdir)
        elif ptype == "seg-train":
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
                for k in ("state", "done", "total", "errors", "capped", "eval_pages", "total_boxes")
                if k in st
            }
            print(" ", rel, "->", summary, flush=True)
    print("ALL SELECTED PACKS FINISHED.", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
