"""W49.colab-corpus-convert-full Stage 3: Whisper large-v3 on a Colab GPU (runs inside the pack, not on the Mac).

Reads `jobs.jsonl` from the pack (one row per recording: `target`, `audio` relative to the pack, `audioSHA256`) and
writes `<out>/<target>.whisper-large-v3.json` per recording, plus `status.json`. A finished recording is never redone,
so a rerun after a timeout resumes. One bad recording does not stop the rest.

The reader is faster-whisper (`large-v3`, float16 on CUDA). If faster-whisper cannot load on the runtime (a CUDA or
cuDNN mismatch), the run switches once to openai-whisper (`large-v3`, torch), which is the same model and returns the
same segment shape. Both are called with `condition_on_previous_text=False`, as the Mac route was.

    python whisper_audio_remote.py --pack PACK_DIR --out RESULTS_DIR
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time

ROUTE = "whisper-large-v3"


def pip(*pkgs: str) -> None:
    subprocess.check_call([sys.executable, "-m", "pip", "install", "-q", *pkgs])


def version(name: str) -> str | None:
    try:
        from importlib.metadata import version as v
        return v(name)
    except Exception:
        return None


def preload_cuda_libs() -> None:
    """faster-whisper's CTranslate2 wheels need cuBLAS 12 and cuDNN 9; when the runtime's torch ships others, load the
    pip-supplied ones globally first (the faster-whisper README's fix, without restarting for LD_LIBRARY_PATH)."""
    import ctypes
    import glob
    import site

    pip("nvidia-cublas-cu12", "nvidia-cudnn-cu12==9.*")
    for pattern in ("nvidia/cublas/lib/libcublasLt.so.12", "nvidia/cublas/lib/libcublas.so.12",
                    "nvidia/cudnn/lib/libcudnn*.so.9"):
        for root in site.getsitepackages():
            for lib in sorted(glob.glob(os.path.join(root, pattern))):
                try:
                    ctypes.CDLL(lib, mode=ctypes.RTLD_GLOBAL)
                except OSError as error:
                    print(f"preload {lib}: {error}", flush=True)


def load_faster():
    pip("faster-whisper", "soundfile")
    try:
        preload_cuda_libs()
    except Exception as error:  # the warm-up below decides whether faster-whisper works
        print(f"CUDA library preload skipped ({type(error).__name__}: {error})", flush=True)
    import numpy as np
    import soundfile
    from faster_whisper import WhisperModel

    model = WhisperModel("large-v3", device="cuda", compute_type="float16")
    list(model.transcribe(np.zeros(16000, dtype=np.float32))[0])  # a CUDA library mismatch fails here, not mid-run

    def transcribe(path: str) -> dict:
        # The pack is 16 kHz mono FLAC, so decode it here and pass samples: faster-whisper's own decoder calls
        # `av.open(..., metadata_errors=...)`, which Colab's newer PyAV rejects (2026-12-18, pack w49-whisper-20261217b).
        audio, rate = soundfile.read(path, dtype="float32", always_2d=True)
        if rate != 16000:
            raise ValueError(f"{path}: {rate} Hz, expected the pack's 16 kHz")
        segments, info = model.transcribe(audio.mean(axis=1), beam_size=5, condition_on_previous_text=False)
        segs = [{"start": s.start, "end": s.end, "text": s.text} for s in segments]
        return {"language": info.language, "segments": segs, "text": "".join(s["text"] for s in segs)}

    return transcribe, "Systran/faster-whisper-large-v3", f"faster-whisper {version('faster-whisper')}"


def load_openai():
    pip("openai-whisper")
    import whisper

    model = whisper.load_model("large-v3", device="cuda")

    def transcribe(path: str) -> dict:
        return model.transcribe(path, condition_on_previous_text=False, fp16=True)

    return transcribe, "openai/whisper-large-v3", f"openai-whisper {version('openai-whisper')}"


def write_json(path: Path, data: dict) -> None:
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def main() -> int:
    cli = argparse.ArgumentParser()
    cli.add_argument("--pack", type=Path, required=True)
    cli.add_argument("--out", type=Path, required=True)
    args = cli.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    jobs = [json.loads(line) for line in (args.pack / "jobs.jsonl").read_text().splitlines() if line.strip()]
    status = {"state": "running", "total": len(jobs), "done": 0, "errors": 0, "failures": []}
    todo = [j for j in jobs if not (args.out / f"{j['target']}.{ROUTE}.json").is_file()]
    status["done"] = len(jobs) - len(todo)
    write_json(args.out / "status.json", status)
    if not todo:
        status["state"] = "done"
        write_json(args.out / "status.json", status)
        return 0
    try:
        transcribe, model_id, package = load_faster()
        transcribe_probe = True
    except Exception as error:
        print(f"faster-whisper unavailable ({type(error).__name__}: {error}); using openai-whisper", flush=True)
        status["fallbackReason"] = f"{type(error).__name__}: {error}"[:500]
        transcribe, model_id, package = load_openai()
        transcribe_probe = False
    readings = {}  # audioSHA256 -> a finished result, so a recording shared by several documents is read once
    for done_file in args.out.glob(f"*.{ROUTE}.json"):
        prior = json.loads(done_file.read_text())
        readings.setdefault(prior.get("audioSHA256"), prior)
    for job in todo:
        if job["audioSHA256"] in readings:
            first = readings[job["audioSHA256"]]
            record = dict(first, target=job["target"], readFor=first.get("readFor", first["target"]))
            write_json(args.out / f"{job['target']}.{ROUTE}.json", record)
            status["done"] += 1
            write_json(args.out / "status.json", status)
            continue
        audio = args.pack / job["audio"]
        with open(audio, "rb") as fh:
            if hashlib.file_digest(fh, "sha256").hexdigest() != job["audioSHA256"]:
                status["errors"] += 1
                status["failures"].append({"target": job["target"], "error": "audio SHA-256 mismatch after upload"})
                write_json(args.out / "status.json", status)
                continue
        started = time.time()
        try:
            result = transcribe(str(audio))
        except Exception as error:
            if transcribe_probe:
                # A CUDA library mismatch in faster-whisper surfaces on the first call, not at load.
                print(f"faster-whisper failed ({type(error).__name__}: {error}); switching to openai-whisper",
                      flush=True)
                status["fallbackReason"] = f"{type(error).__name__}: {error}"[:500]
                transcribe, model_id, package = load_openai()
                transcribe_probe = False
                try:
                    result = transcribe(str(audio))
                except Exception as error2:
                    error = error2
                    result = None
            else:
                result = None
            if result is None:
                status["errors"] += 1
                status["failures"].append({"target": job["target"], "error": f"{type(error).__name__}: {error}"[:300]})
                write_json(args.out / "status.json", status)
                continue
        transcribe_probe = False
        record = {
            "target": job["target"],
            "audioSHA256": job["audioSHA256"],
            "route": ROUTE,
            "model": model_id,
            "package": package,
            "language": result.get("language"),
            "text": result.get("text", "").strip(),
            "segments": [{"start": round(float(s["start"]), 2), "end": round(float(s["end"]), 2),
                          "text": s["text"].strip()} for s in result.get("segments", [])],
            "seconds": round(time.time() - started, 1),
            "at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        }
        write_json(args.out / f"{job['target']}.{ROUTE}.json", record)
        readings[job["audioSHA256"]] = record
        status["done"] += 1
        write_json(args.out / "status.json", status)
        print(json.dumps({"done": job["target"], "seconds": record["seconds"], "language": record["language"]}),
              flush=True)
    status["state"] = "done" if status["done"] == status["total"] else "partial"
    write_json(args.out / "status.json", status)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
