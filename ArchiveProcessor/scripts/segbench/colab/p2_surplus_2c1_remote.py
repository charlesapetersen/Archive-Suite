"""Remote Colab L4 runner for W52.colab-jan15-p2-surplus (2C-1 / 2B-1 remainder: Unlimited-OCR-2 & Surya OCR 2.5).

Runs inside the staged pack directory via run_pack_remote.py (`pack_type == "p2-surplus-2c1"`).
Each candidate executes in its own isolated virtual environment (`--system-site-packages` to reuse Colab's
CUDA PyTorch) so pinned Transformers versions never collide. Per-page results flush immediately to
`<out>/<candidate>/{pilot,screen}.jsonl` for interrupt-safe resume.
"""
from __future__ import annotations

import argparse
from html.parser import HTMLParser
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time
import urllib.request

STOP_REQUESTED = False


def _handle_stop(signum, _frame):
    global STOP_REQUESTED
    STOP_REQUESTED = True
    print(f"[p2-2c1] received signal {signum}; stopping cleanly after current page", flush=True)


def read_jsonl(path: Path) -> list[dict]:
    if not path.is_file():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def write_json(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(obj, indent=2) + "\n", encoding="utf-8")
    tmp.replace(path)


class _HTMLTextExtractor(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts: list[str] = []

    def handle_starttag(self, tag, attrs):
        if tag in ("p", "div", "br", "tr", "li", "h1", "h2", "h3", "h4", "h5", "h6"):
            self.parts.append("\n")
        elif tag in ("td", "th"):
            self.parts.append(" ")

    def handle_data(self, data):
        self.parts.append(data)

    def text(self) -> str:
        raw = "".join(self.parts)
        raw = re.sub(r"[ \t]+", " ", raw)
        raw = re.sub(r"\n{3,}", "\n\n", raw)
        return raw.strip()


def html_to_plain_text(html_str: str) -> str:
    parser = _HTMLTextExtractor()
    parser.feed(html_str or "")
    return parser.text()


def ensure_venv(venv_dir: Path, packages: list[str]) -> Path:
    py = venv_dir / "bin/python"
    if not py.is_file():
        # Colab's system Python has no ensurepip, so a plain `venv` fails (rc=1, first 2C-1 run).
        # Fall back to a pip-less venv: with --system-site-packages the system pip stays importable
        # and installs into the venv's own site-packages.
        rc = subprocess.call([sys.executable, "-m", "venv", "--system-site-packages", str(venv_dir)])
        if rc != 0 or not py.is_file():
            subprocess.check_call(
                [sys.executable, "-m", "venv", "--clear", "--system-site-packages", "--without-pip", str(venv_dir)]
            )
    subprocess.check_call([str(py), "-m", "pip", "install", "-q", "--upgrade-strategy", "only-if-needed", *packages])
    return py


UOCR2_WORKER = r'''
import json, os, sys, tempfile, time
from pathlib import Path
import torch
from transformers import AutoModel, AutoTokenizer

cfg = json.loads(Path(sys.argv[1]).read_text())
pack_dir = Path(cfg["pack_dir"])
out_dir = Path(cfg["out_dir"])
repo = cfg["repo"]
rev = cfg["revision"]
max_new = int(cfg.get("max_new_tokens", 8192))

t0 = time.time()
tokenizer = AutoTokenizer.from_pretrained(repo, revision=rev, trust_remote_code=True)
model = AutoModel.from_pretrained(
    repo, revision=rev, trust_remote_code=True, use_safetensors=True, torch_dtype=torch.bfloat16
).eval().cuda()
load_s = round(time.time() - t0, 2)
print(f"[uocr2] loaded {repo}@{rev[:12]} in {load_s}s", flush=True)

pages = [json.loads(l) for l in (pack_dir / "pages.jsonl").read_text().splitlines() if l.strip()]
for split in ("pilot", "screen"):
    split_pages = [p for p in pages if p["split"] == split]
    jpath = out_dir / f"{split}.jsonl"
    done = set()
    if jpath.is_file():
        for l in jpath.read_text().splitlines():
            if l.strip():
                done.add(json.loads(l)["id"])
    with jpath.open("a", encoding="utf-8") as fh:
        for p in split_pages:
            if p["id"] in done:
                continue
            img_path = str(pack_dir / p["image_rel"])
            torch.cuda.reset_peak_memory_stats()
            t1 = time.time()
            status = "ok"
            text = ""
            gen_tokens = None
            err = None
            try:
                with tempfile.TemporaryDirectory() as td:
                    res = model.infer(
                        tokenizer,
                        image_file=img_path,
                        output_path=td,
                        save_results=False,
                        max_new_tokens=max_new,
                        temperature=0.0,
                        return_dict=True,
                    )
                if isinstance(res, dict):
                    text = res.get("text") or res.get("output") or res.get("content") or ""
                    gen_tokens = res.get("gen_tokens") or res.get("num_tokens") or res.get("output_tokens")
                elif isinstance(res, (tuple, list)):
                    text = str(res[0] or "")
                    if len(res) > 1 and isinstance(res[1], int):
                        gen_tokens = res[1]
                else:
                    text = str(res or "")
                if gen_tokens is None and text:
                    gen_tokens = len(tokenizer.encode(text, add_special_tokens=False))
                if gen_tokens is not None and gen_tokens >= max_new:
                    status = "capped"
                elif not text.strip():
                    status = "empty"
            except Exception as exc:
                status = "error"
                err = f"{type(exc).__name__}: {exc}"
            elapsed = round(time.time() - t1, 3)
            peak_gib = round(torch.cuda.max_memory_allocated() / (1024 ** 3), 3)
            rec = {
                "id": p["id"],
                "split": split,
                "stratum": p["stratum"],
                "image_sha256": p["image_sha256"],
                "status": status,
                "text": text,
                "seconds": elapsed,
                "gen_tokens": gen_tokens,
                "peak_gib": peak_gib,
                "error": err,
            }
            fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
            fh.flush()
            print(f"[uocr2] {split} {p['id']} ({p['stratum']}): {status} {elapsed:.1f}s tok={gen_tokens} peak={peak_gib}G", flush=True)
    # Pilot executability check before screen
    if split == "pilot":
        pilot_recs = [json.loads(l) for l in jpath.read_text().splitlines() if l.strip()]
        ok_n = sum(1 for r in pilot_recs if r["status"] == "ok")
        if ok_n == 0:
            print("[uocr2] 0/6 pilot pages succeeded; skipping screen.", flush=True)
            break

(out_dir / "worker_done.json").write_text(json.dumps({"load_s": load_s, "ok": True}, indent=2) + "\n")
'''


SURYA25_WORKER = r'''
import json, os, re, subprocess, sys, time, urllib.request
from html.parser import HTMLParser
from pathlib import Path
from PIL import Image

class _HTMLText(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts = []
    def handle_starttag(self, tag, attrs):
        if tag in ("p", "div", "br", "tr", "li", "h1", "h2", "h3", "h4", "h5", "h6"):
            self.parts.append("\n")
        elif tag in ("td", "th"):
            self.parts.append(" ")
    def handle_data(self, data):
        self.parts.append(data)
    def text(self):
        s = "".join(self.parts)
        s = re.sub(r"[ \t]+", " ", s)
        s = re.sub(r"\n{3,}", "\n\n", s)
        return s.strip()

def html_to_text(h):
    p = _HTMLText()
    p.feed(h or "")
    return p.text()

cfg = json.loads(Path(sys.argv[1]).read_text())
pack_dir = Path(cfg["pack_dir"])
out_dir = Path(cfg["out_dir"])
repo = cfg["repo"]
rev = cfg["revision"]
port = 8125

vllm_log = (out_dir / "vllm_surya25.log").open("w", encoding="utf-8")
t0 = time.time()
srv = subprocess.Popen(
    [
        sys.executable, "-m", "vllm.entrypoints.openai.api_server",
        "--model", repo,
        "--revision", rev,
        "--port", str(port),
        "--dtype", "bfloat16",
        "--gpu-memory-utilization", "0.85",
        "--max-model-len", "24576",
        "--served-model-name", repo,
        "--mm-processor-kwargs", json.dumps({"min_pixels": 3136, "max_pixels": 6291456}),
    ],
    stdout=vllm_log,
    stderr=subprocess.STDOUT,
)
try:
    deadline = time.time() + 600
    ready = False
    while time.time() < deadline:
        if srv.poll() is not None:
            raise RuntimeError(f"vLLM exited early with rc={srv.returncode}")
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=3) as r:
                if r.status == 200:
                    ready = True
                    break
        except Exception:
            time.sleep(3)
    if not ready:
        raise RuntimeError("vLLM server failed to become healthy within 600s")
    load_s = round(time.time() - t0, 2)
    print(f"[surya25] vLLM ready for {repo}@{rev[:12]} in {load_s}s", flush=True)

    os.environ["SURYA_INFERENCE_URL"] = f"http://127.0.0.1:{port}/v1"
    from surya.inference import SuryaInferenceManager
    from surya.recognition import RecognitionPredictor
    manager = SuryaInferenceManager()
    rec_pred = RecognitionPredictor(manager)

    pages = [json.loads(l) for l in (pack_dir / "pages.jsonl").read_text().splitlines() if l.strip()]
    for split in ("pilot", "screen"):
        split_pages = [p for p in pages if p["split"] == split]
        jpath = out_dir / f"{split}.jsonl"
        done = set()
        if jpath.is_file():
            for l in jpath.read_text().splitlines():
                if l.strip():
                    done.add(json.loads(l)["id"])
        with jpath.open("a", encoding="utf-8") as fh:
            for p in split_pages:
                if p["id"] in done:
                    continue
                t1 = time.time()
                status = "ok"
                text = ""
                blocks_n = 0
                err = None
                try:
                    with Image.open(pack_dir / p["image_rel"]) as im:
                        rgb = im.convert("RGB")
                        preds = rec_pred([rgb])
                    pred = preds[0]
                    blocks = getattr(pred, "blocks", None) or getattr(pred, "text_lines", None) or []
                    blocks = [b for b in blocks if not getattr(b, "skipped", False)]
                    blocks.sort(key=lambda b: getattr(b, "reading_order", 0))
                    blocks_n = len(blocks)
                    chunks = []
                    for blk in blocks:
                        h = getattr(blk, "html", None)
                        t = getattr(blk, "text", None)
                        if h:
                            chunks.append(html_to_text(h))
                        elif t:
                            chunks.append(str(t).strip())
                    text = "\n".join(c for c in chunks if c).strip()
                    if not text:
                        status = "empty"
                except Exception as exc:
                    status = "error"
                    err = f"{type(exc).__name__}: {exc}"
                elapsed = round(time.time() - t1, 3)
                rec = {
                    "id": p["id"],
                    "split": split,
                    "stratum": p["stratum"],
                    "image_sha256": p["image_sha256"],
                    "status": status,
                    "text": text,
                    "seconds": elapsed,
                    "blocks": blocks_n,
                    "error": err,
                }
                fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
                fh.flush()
                print(f"[surya25] {split} {p['id']} ({p['stratum']}): {status} {elapsed:.1f}s blocks={blocks_n}", flush=True)
        if split == "pilot":
            pilot_recs = [json.loads(l) for l in jpath.read_text().splitlines() if l.strip()]
            ok_n = sum(1 for r in pilot_recs if r["status"] == "ok")
            if ok_n == 0:
                print("[surya25] 0/6 pilot pages succeeded; skipping screen.", flush=True)
                break
    (out_dir / "worker_done.json").write_text(json.dumps({"load_s": load_s, "ok": True}, indent=2) + "\n")
finally:
    srv.terminate()
    try:
        srv.wait(timeout=20)
    except subprocess.TimeoutExpired:
        srv.kill()
    vllm_log.close()
'''


def run_candidate(cand: dict, pack_dir: Path, out_dir: Path) -> dict:
    key = cand["slug"]
    cdir = out_dir / key
    cdir.mkdir(parents=True, exist_ok=True)
    status_path = cdir / "status.json"
    if (cdir / "worker_done.json").is_file():
        st = json.loads(status_path.read_text()) if status_path.is_file() else {"state": "COMPLETED"}
        print(f"[p2-2c1] {key} already completed; skipping.", flush=True)
        return st

    t0 = time.time()
    write_json(status_path, {"state": "RUNNING", "candidate": key, "started_at": time.strftime("%Y-%m-%dT%H:%M:%S")})
    runtime = cand["runtime"]
    try:
        if runtime == "transformers-uocr2":
            py = ensure_venv(
                Path("/content/venv-uocr2"),
                [
                    "transformers==4.52.1",
                    "huggingface-hub==0.36.0",
                    "tokenizers==0.21.4",
                    "addict==2.4.0",
                    "einops==0.8.2",
                    "easydict==1.13",
                    "pillow",
                    "safetensors",
                    "accelerate",
                ],
            )
            worker_src = UOCR2_WORKER
        elif runtime == "vllm-surya25":
            py = ensure_venv(
                Path("/content/venv-surya25"),
                ["vllm==0.31.0", "surya-ocr", "pillow", "huggingface_hub"],
            )
            worker_src = SURYA25_WORKER
        else:
            raise ValueError(f"Unsupported runtime: {runtime}")

        with tempfile.TemporaryDirectory() as td:
            wpy = Path(td) / "worker.py"
            wcfg = Path(td) / "cfg.json"
            wpy.write_text(worker_src, encoding="utf-8")
            wcfg.write_text(json.dumps({**cand, "pack_dir": str(pack_dir), "out_dir": str(cdir)}), encoding="utf-8")
            env = dict(os.environ)
            env.setdefault("HF_HOME", "/content/hf")
            env.setdefault("XDG_CACHE_HOME", "/content/hf")
            rc = subprocess.call([str(py), "-u", str(wpy), str(wcfg)], env=env)
        if rc != 0:
            raise RuntimeError(f"worker exited with rc={rc}")
        pilot_n = len(read_jsonl(cdir / "pilot.jsonl"))
        screen_n = len(read_jsonl(cdir / "screen.jsonl"))
        st = {
            "state": "COMPLETED",
            "candidate": key,
            "done": pilot_n + screen_n,
            "pilot_done": pilot_n,
            "screen_done": screen_n,
            "wall_s": round(time.time() - t0, 2),
        }
    except Exception as exc:
        st = {
            "state": "FAILED",
            "candidate": key,
            "error": f"{type(exc).__name__}: {exc}",
            "wall_s": round(time.time() - t0, 2),
        }
        print(f"[p2-2c1] {key} FAILED: {st['error']}", flush=True)
    write_json(status_path, st)
    return st


def main() -> int:
    signal.signal(signal.SIGTERM, _handle_stop)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pack", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()

    meta = json.loads((args.pack / "pack-type.json").read_text(encoding="utf-8"))
    summary = {}
    for cand in meta["candidates"]:
        if STOP_REQUESTED:
            break
        summary[cand["slug"]] = run_candidate(cand, args.pack, args.out)
    write_json(args.out / "run_status.json", {
        "state": "PAUSED_SLICE" if STOP_REQUESTED else "COMPLETED",
        "candidates": summary,
    })
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
