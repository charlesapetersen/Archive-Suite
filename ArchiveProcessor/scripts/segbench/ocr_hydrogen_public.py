#!/usr/bin/env python3
"""W46.ocr-hydrogen-complete: Gemini 4 Hydrogen on the complete OCR test set (96 owner + 895 public pages)
via Antigravity subscription (`agy`, $0 real money).

The 96 owner pages (+ 3 agreement pages) are already cached in `gemini4-hydrogen-96/low` (W46.gemini4-hydrogen-96).
This script collects the 895 frozen public pages from `gemini37-public/manifest.json` (SHA-256 verified against the
exact 2,400 px reference/new JPEGs) using `agy --model "Gemini 4 Hydrogen (Low)"` and scores the full 96 + 895
set against Gemini 3.8 Flash and Gemini 3.7 Flash.

    python3 ocr_hydrogen_public.py collect [--limit N] [--workers K]
    python3 ocr_hydrogen_public.py report
"""
from __future__ import annotations

import argparse
import collections
import concurrent.futures as CF
import fcntl
import hashlib
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "corpus")]
import gateway_gemini as G  # noqa: E402
import ocr_panel as P       # noqa: E402
import routes as R          # noqa: E402

REHEARSAL = Path.home() / "Library/Caches/ArchiveSuiteRehearsal"
PUB_SRC = REHEARSAL / "gemini37-public"
REF = R.RUN
CACHE = REHEARSAL / "gemini4-hydrogen-public"
OWNER96 = REHEARSAL / "gemini4-hydrogen-96" / "low"
RESULTS = HERE.parents[1] / "segbench-results"
MODEL = "Gemini 4 Hydrogen (Low)"
TIMEOUT = 600
LIMIT = re.compile(r"usage limit|session limit|rate.limit|out of credits|insufficient.quota|\b429\b|limit reached", re.I)
_FROZEN = None


def frozen_by_id():
    global _FROZEN
    if _FROZEN is None:
        R.MANIFEST = R.RESULTS / "manifest.jsonl"
        _FROZEN = {R.job_id(r): r for r in R.frozen()}
    return _FROZEN


def child_env():
    drop = ("GEMINI_API_KEY", "GOOGLE_API_KEY", "ANTHROPIC_API_KEY", "OPENAI_API_KEY")
    return {k: v for k, v in os.environ.items() if k not in drop}


def load_manifest():
    m = json.loads((PUB_SRC / "manifest.json").read_text())
    if m["prompt"] != P.PROMPT:
        raise SystemExit("prompt mismatch against ocr_panel.PROMPT")
    return m


def image_bytes(j):
    f = (REF if j["images"] == "reference" else PUB_SRC) / "images" / (j["id"] + ".jpg")
    if f.exists():
        b = f.read_bytes()
        if hashlib.sha256(b).hexdigest() != j["sha256"]:
            raise SystemExit("cached image hash mismatch: " + j["id"])
        return b
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    r = frozen_by_id()[j["id"]]
    src_bytes = Path(r["image"]).read_bytes()
    if r.get("image_sha256") and hashlib.sha256(src_bytes).hexdigest() != r["image_sha256"]:
        raise SystemExit("frozen source image hash mismatch: " + j["id"])
    with Image.open(io.BytesIO(src_bytes)) as im:
        im = im.convert("RGB")
        im.thumbnail((P.SIDE, P.SIDE), Image.Resampling.LANCZOS)
        buf = io.BytesIO()
        im.save(buf, "JPEG", quality=90)
        return buf.getvalue()


def reply_path(jid):
    return CACHE / "responses" / (jid + ".json")


def ask_agy(jpg_bytes: bytes, prompt: str):
    with tempfile.TemporaryDirectory(prefix="ocr-h2-") as folder:
        img_path = Path(folder, "page.jpg")
        img_path.write_bytes(jpg_bytes)
        full_prompt = (
            f"First call `read_file` on the page image at {img_path} so you can transcribe it, "
            "then follow the OCR instructions below exactly. Do not call any other tools and do not add "
            "any commentary outside the requested output format.\n\n"
            + prompt
        )
        cmd = [
            "agy", "--model", MODEL, "--output-format", "json", "--disable-slash-commands",
            "--dangerously-skip-permissions", "--add-dir", folder, f"-p={full_prompt}",
        ]
        r = subprocess.run(cmd, cwd=folder, env=child_env(), capture_output=True, text=True, timeout=TIMEOUT)
        raw_out = (r.stdout or "").strip()
        if r.returncode != 0 or not raw_out:
            text = (r.stdout[-2000:] + r.stderr[-2000:])
            if LIMIT.search(text):
                raise RuntimeError("limit")
            raise RuntimeError(f"agy exit {r.returncode}: {text[:200]}")
        try:
            js = json.loads(raw_out)
        except ValueError:
            lines = [ln for ln in raw_out.splitlines() if ln.strip().startswith("{")]
            js = json.loads(lines[-1]) if lines else None
        if not isinstance(js, dict) or js.get("status") != "SUCCESS":
            text = raw_out[-2000:] + (r.stderr or "")[-2000:]
            if LIMIT.search(text):
                raise RuntimeError("limit")
            raise RuntimeError(f"agy status={(js or {}).get('status')!r}")
        return js.get("response") or "", js.get("usage")


def cmd_collect(a):
    m = load_manifest()
    jobs = m["jobs"][: a.limit] if a.limit else m["jobs"]
    (CACHE / "responses").mkdir(parents=True, exist_ok=True)
    lock = open(CACHE / ".collect.lock", "a+")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit("ocr_hydrogen_public: collector already running")
    todo = [j for j in jobs if not reply_path(j["id"]).exists()]
    print(f"ocr-hydrogen-public: {len(jobs) - len(todo)} saved, {len(todo)} to ask", flush=True)
    stop = threading.Event()
    log = CACHE / "calls.jsonl"
    log_lock = threading.Lock()

    def one(j):
        if stop.is_set():
            return None
        jid = j["id"]
        jpg = image_bytes(j)
        t0 = time.monotonic()
        try:
            raw, usage = ask_agy(jpg, m["prompt"])
        except RuntimeError as e:
            if str(e) == "limit":
                stop.set()
            with log_lock, open(log, "a") as fh:
                fh.write(json.dumps({"id": jid, "error": str(e), "at": time.time()}) + "\n")
            return f"{jid}: {e}"
        except subprocess.TimeoutExpired:
            return f"{jid}: timeout"
        wall = round(time.monotonic() - t0, 2)
        parsed = P.T.parse_draft(raw)
        rec = {
            "meta": {
                "id": jid, "model": MODEL, "route": "agy-subscription",
                "image_sha256": j["sha256"], "finish": "stop", "wall_s": wall,
                "usage": usage, "parsed": parsed is not None,
            },
            "raw": raw,
        }
        tmp = reply_path(jid).with_suffix(".tmp")
        tmp.write_text(json.dumps(rec, ensure_ascii=False, indent=1))
        tmp.replace(reply_path(jid))
        with log_lock, open(log, "a") as fh:
            fh.write(json.dumps({"id": jid, "wall_s": wall, "parsed": parsed is not None, "at": time.time()}) + "\n")
        return None

    failures = []
    with CF.ThreadPoolExecutor(a.workers) as pool:
        for n, err in enumerate(pool.map(one, todo), 1):
            if err:
                failures.append(err)
            if n % 25 == 0:
                print(f"ocr-hydrogen-public: {n}/{len(todo)}", flush=True)
    done = sum(1 for j in jobs if reply_path(j["id"]).exists())
    print(f"ocr-hydrogen-public: {done}/{len(jobs)} saved; {len(failures)} failed"
          f"{'; usage limit reached' if stop.is_set() else ''}", flush=True)
    for f in failures[:5]:
        print("  ", f)
    if stop.is_set():
        sys.exit(3)


def reading(jid):
    f = reply_path(jid)
    if not f.exists():
        return None
    rec = json.loads(f.read_text())
    p = G.parsed(rec)
    return p["text"] if p else None


def cmd_report(a):
    import ocr_rescore as O
    import ocr_panel_score as S
    m = load_manifest()
    truth = frozen_by_id()
    ref38 = REF / "responses" / "gemini3.8-flash"
    ref37 = PUB_SRC / "responses"
    rows = []
    for j in m["jobs"]:
        jid = j["id"]
        t = Path(truth[jid]["truth"]).read_text()
        h2 = reading(jid)
        f38 = ref38 / f"{jid}.json"
        r38 = O._parsed(f38) if j["images"] == "reference" and f38.exists() else None
        f37 = ref37 / f"{jid}.json"
        p37 = G.parsed(json.loads(f37.read_text())) if f37.exists() else None
        r37 = p37["text"] if p37 else None
        rows.append({
            "id": jid, "stratum": j["stratum"], "set": "440" if j["images"] == "reference" else "455",
            "ok_h2": h2 is not None, "nes_h2": S.score(t, h2)["nes"] if h2 else 0.0,
            "ok_38": bool(r38), "nes_38": S.score(t, r38)["nes"] if r38 else 0.0,
            "ok_37": bool(r37), "nes_37": S.score(t, r37)["nes"] if r37 else 0.0,
        })
    mean = lambda xs: sum(xs) / len(xs) if xs else float("nan")  # noqa: E731
    ref = [r for r in rows if r["set"] == "440"]
    both38 = [r for r in ref if r["ok_h2"] and r["ok_38"]]
    both37 = [r for r in rows if r["ok_h2"] and r["ok_37"]]
    diff38 = S.paired([r["nes_h2"] for r in both38], [r["nes_38"] for r in both38])
    diff37 = S.paired([r["nes_h2"] for r in both37], [r["nes_37"] for r in both37])
    strata = sorted({r["stratum"] for r in rows})
    by_stratum = {}
    for st in strata:
        sub = [r for r in rows if r["stratum"] == st]
        by_stratum[st] = {
            "n": len(sub), "read": sum(r["ok_h2"] for r in sub),
            "strict_h2": mean([r["nes_h2"] for r in sub]),
            "answered_h2": mean([r["nes_h2"] for r in sub if r["ok_h2"]]),
            "strict_37": mean([r["nes_37"] for r in sub]),
        }
    out = {
        "model": f"{MODEL} (Antigravity subscription, $0 real money)",
        "public_895": {
            "pages": len(rows), "read": sum(r["ok_h2"] for r in rows),
            "strict_nes": mean([r["nes_h2"] for r in rows]),
            "answered_nes": mean([r["nes_h2"] for r in rows if r["ok_h2"]]),
            "strict_37_nes": mean([r["nes_37"] for r in rows]),
            "paired_vs_38_on_440": {"n": len(both38), **diff38},
            "paired_vs_37_on_895": {"n": len(both37), **diff37},
            "by_stratum": by_stratum,
        },
    }
    (RESULTS / "ocr-hydrogen-complete.json").write_text(json.dumps(out, indent=2) + "\n")
    lines = [
        "# W46.ocr-hydrogen-complete — Gemini 4 Hydrogen on the complete OCR test set (96 owner + 895 public)",
        "",
        f"Collected via Antigravity subscription (`{MODEL}`, `$0` real money) on the 895 frozen public pages (`gemini37-public/manifest.json`), paired with the 96 owner pages from `W46.gemini4-hydrogen-96` (`segbench-results/ocr-hydrogen-96.md`).",
        "",
        "## Public 895 pages",
        f"- **Read / parsed:** {out['public_895']['read']} / {out['public_895']['pages']}",
        f"- **Strict NES:** {out['public_895']['strict_nes']:.4f} (Gemini 3.7 Flash: {out['public_895']['strict_37_nes']:.4f})",
        f"- **Answered-only NES:** {out['public_895']['answered_nes']:.4f}",
        f"- **Paired vs Gemini 3.8 Flash (440 ref, n={len(both38)}):** delta {diff38['delta']:+.4f} (95% CI {diff38['lo']:+.4f} to {diff38['hi']:+.4f}, p={diff38['p']:.4f})",
        f"- **Paired vs Gemini 3.7 Flash (895 all, n={len(both37)}):** delta {diff37['delta']:+.4f} (95% CI {diff37['lo']:+.4f} to {diff37['hi']:+.4f}, p={diff37['p']:.4f})",
        "",
        "| Stratum | Pages | Read | Hydrogen strict NES | Hydrogen answered NES | Gemini 3.7 strict NES |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for st, v in by_stratum.items():
        lines.append(f"| {st} | {v['n']} | {v['read']} | {v['strict_h2']:.4f} | {v['answered_h2']:.4f} | {v['strict_37']:.4f} |")
    md = "\n".join(lines) + "\n"
    (RESULTS / "ocr-hydrogen-complete.md").write_text(md)
    print(md)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("collect")
    c.add_argument("--limit", type=int, default=None)
    c.add_argument("--workers", type=int, default=6)
    sub.add_parser("report")
    a = ap.parse_args()
    {"collect": cmd_collect, "report": cmd_report}[a.cmd](a)


if __name__ == "__main__":
    main()
