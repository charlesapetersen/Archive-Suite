#!/usr/bin/env python3
"""Peak memory of Archive Processor's local model worker for one item-field image request
(W50.beta2-proc-r5-interactive-memory-followup).

Starts the app's own LocalModelWorker.py (`serve`) with the app's installed interpreter, as LocalModelSupervisor
does, sends one /v1/chat/completions request of N synthetic 1280 px page JPEGs and a marked-text prompt of
the app's size, and prints the worker's ri_lifetime_max_phys_footprint (the figure StageMetrics records) in
decimal MB, the request time and the system swap before and after. Each condition is a fresh worker, since
the lifetime peak cannot be reset.

Variants patch mlx_vlm.stream_generate's defaults before the worker imports it (`--kv-bits`,
`--prefill-step`), or set the worker's own ARCHIVE_MODEL_* knobs (`--env K=V`); `--side` sets the pages' long edge.

Run it through the heavy lock: python3 ops/autonomous/heavy-run.py run -- python3 <this> --pages 1 4 10
"""
import argparse
import base64
import ctypes
import io
import json
import os
import random
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

ROOT = Path.home() / "Library/Application Support/ArchiveProcessor/Local Models/v1"
WORKER = Path(__file__).resolve().parents[2] / "macOS/Sources/ArchiveProcessor/LocalModels/LocalModelWorker.py"
REPO = "mlx-community/Qwen3-VL-8B-Instruct-4bit"


def lifetime_peak(pid):
    """ri_lifetime_max_phys_footprint of a live child (rusage_info_v4, field 28 after the 16-byte uuid)."""
    buf = (ctypes.c_uint64 * 64)()
    libc = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
    if libc.proc_pid_rusage(pid, 4, ctypes.byref(buf)) != 0:
        return None
    return buf[2 + 28]


def swap_mb():
    out = subprocess.run(["sysctl", "-n", "vm.swapusage"], capture_output=True, text=True).stdout
    return float(out.split("used = ")[1].split("M")[0])


def page_jpeg(seed, long_side=1280):
    """A typewritten-looking page: lines of dark word blocks on off-white, at the app's 1280 px long edge."""
    from PIL import Image, ImageDraw

    rng = random.Random(seed)
    w, h = long_side * 3 // 4, long_side
    img = Image.new("RGB", (w, h), (236, 230, 214))
    d = ImageDraw.Draw(img)
    y = 80
    while y < h - 80:
        x = 70
        while x < w - 120:
            ww = rng.randint(20, 90)
            d.rectangle([x, y, x + ww, y + 14], fill=(rng.randint(20, 60),) * 3)
            x += ww + rng.randint(8, 14)
        y += rng.randint(24, 30)
    out = io.BytesIO()
    img.save(out, "JPEG", quality=85)
    return out.getvalue()


def prompt_text(pages):
    """A marked-text prompt about the size the app sends: each page's Vision text under a page mark."""
    rng = random.Random(7)
    words = "the of and to committee letter treasury dear sir report enclosed meeting account bank".split()
    body = []
    for p in range(1, pages + 1):
        body.append(f"[Page {p}]\n" + " ".join(rng.choice(words) for _ in range(260)))
    return ("Read these pages of one archival document and return its item fields as JSON.\n\n"
            + "\n\n".join(body))


SHIM = r"""
import json, os, runpy, sys
over = json.loads(os.environ.pop("W50_STREAM_DEFAULTS", "{}"))
if over:
    import mlx_vlm
    original = mlx_vlm.stream_generate
    def patched(*a, **k):
        for key, value in over.items():
            k.setdefault(key, value)
        return original(*a, **k)
    mlx_vlm.stream_generate = patched
if os.environ.pop("W50_PROBE", ""):
    # Print MLX's own peak at the vision tower's boundary, and optionally encode one image at a time.
    import mlx.core as mx
    from mlx_vlm.models.qwen3_vl import vision
    per_image = os.environ.pop("W50_VISION_PER_IMAGE", "") == "1"
    plain = vision.VisionModel.__call__
    def probed(self, pixels, grid, **k):
        mx.eval(pixels)
        before = mx.get_peak_memory(); mx.reset_peak_memory()
        if per_image and grid.shape[0] > 1:
            feats, decks, start = [], None, 0
            for row in grid.tolist():
                n = row[0] * row[1] * row[2]
                f, d = plain(self, pixels[start:start + n], mx.array([row]), **k)
                mx.eval(f, d)
                feats.append(f); start += n
                decks = [[x] for x in d] if decks is None else [a + [x] for a, x in zip(decks, d)]
            out = (mx.concatenate(feats), [mx.concatenate(x) for x in decks])
        else:
            out = plain(self, pixels, grid, **k)
        mx.eval(out)
        print(f"W50 vision images={grid.shape[0]} before_peak_MB={before/1e6:.0f} vision_peak_MB={mx.get_peak_memory()/1e6:.0f}", file=sys.stderr, flush=True)
        mx.reset_peak_memory()
        return out
    vision.VisionModel.__call__ = probed
    import mlx_vlm
    streamer = mlx_vlm.stream_generate
    def counted(*a, **k):
        yield from streamer(*a, **k)
        print(f"W50 after_vision_peak_MB={mx.get_peak_memory()/1e6:.0f}", file=sys.stderr, flush=True)
    mlx_vlm.stream_generate = counted
sys.argv = [sys.argv[1], "serve"]
runpy.run_path(sys.argv[0], run_name="__main__")
"""


def run(pages, stream_defaults, extra_env, revision, max_tokens, side=1280):
    secret = secrets.token_hex(16)
    env = {"HOME": str(Path.home()), "PATH": "/usr/bin:/bin", "LC_CTYPE": "UTF-8",
           "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
           "ARCHIVE_MODEL_REPO": REPO, "ARCHIVE_MODEL_REVISION": revision,
           "ARCHIVE_MODEL_SECRET": secret, "W50_STREAM_DEFAULTS": json.dumps(stream_defaults)}
    env.update(extra_env)
    with tempfile.NamedTemporaryFile("w", suffix=".py", delete=False) as shim:
        shim.write(SHIM)
    swap0 = swap_mb()
    log = tempfile.TemporaryFile()
    child = subprocess.Popen([str(ROOT / "env/bin/python"), shim.name, str(WORKER)], env=env,
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log)
    try:
        t0 = time.time()
        line = child.stdout.readline().decode()
        if not line.startswith("ARCHIVE_MODEL_PORT"):
            log.seek(0)
            raise SystemExit("worker failed: " + log.read().decode(errors="replace")[-2000:])
        port = int(line.split()[1])
        loaded = lifetime_peak(child.pid)
        load_s = time.time() - t0
        content = [{"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,"
                                                       + base64.b64encode(page_jpeg(i, side)).decode()}}
                   for i in range(pages)]
        content.append({"type": "text", "text": prompt_text(pages)})
        body = json.dumps({"model": REPO, "temperature": 0, "max_tokens": max_tokens, "enable_thinking": False,
                           "messages": [{"role": "user", "content": content}]}).encode()
        req = urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions", data=body,
                                     headers={"Authorization": secret, "Content-Type": "application/json"})
        t1 = time.time()
        with urllib.request.urlopen(req, timeout=900) as resp:
            reply = json.loads(resp.read())
        req_s = time.time() - t1
        peak = lifetime_peak(child.pid)
        log.seek(0)
        probe = [l for l in log.read().decode(errors="replace").splitlines() if l.startswith("W50 ")]
        return {"pages": pages, "side": side, "variant": {**stream_defaults, **extra_env} or "baseline",
                "loaded_MB": round(loaded / 1e6), "peak_MB": round(peak / 1e6), "peak_GiB": round(peak / 2**30, 2),
                "load_s": round(load_s, 1), "request_s": round(req_s, 1),
                "tokens": reply.get("usage", {}).get("completion_tokens"),
                "swap_before_MB": round(swap0), "swap_after_MB": round(swap_mb()), "probe": probe}
    finally:
        child.stdin.close()
        try:
            child.wait(10)
        except subprocess.TimeoutExpired:
            child.kill()
        os.unlink(shim.name)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pages", type=int, nargs="+", default=[1, 4, 10])
    ap.add_argument("--kv-bits", type=float)
    ap.add_argument("--prefill-step", type=int)
    ap.add_argument("--kv-start", type=int, help="quantized_kv_start (with --kv-bits)")
    ap.add_argument("--env", action="append", default=[])
    ap.add_argument("--max-tokens", type=int, default=1024)
    ap.add_argument("--side", type=int, default=1280, help="page long edge in px (W52.proc-mac-item-fields-peak-tradeoff)")
    ap.add_argument("--revision", default="defcdea7cc7a4b0858fea563cbbce171d328e457")
    args = ap.parse_args()
    defaults = {}
    if args.kv_bits:
        defaults["kv_bits"] = args.kv_bits
    if args.kv_start is not None:
        defaults["quantized_kv_start"] = args.kv_start
    if args.prefill_step:
        defaults["prefill_step_size"] = args.prefill_step
    extra = dict(e.split("=", 1) for e in args.env)
    for n in args.pages:
        print(json.dumps(run(n, defaults, extra, args.revision, args.max_tokens, args.side)), flush=True)


if __name__ == "__main__":
    sys.exit(main())
