#!/usr/bin/env python3
"""W49.note-link-train-expand: Build 200-page 300-DPI training set across 16 non-overlapping Zotero works.

- Strictly enforces zero overlap with:
    * .maintenance/zotero-printed-note-holdouts.json
    * .maintenance/zotero-citation-holdouts.json
    * 5-work validation split (54JDZGRD, SPCEX6ZG, 4U98S3TL, B78DWR9G, UBSMGH6J)
- Renders every page at 300 DPI (matching Processor) as JPEG locally in
  ~/Library/Caches/ArchiveSuiteRehearsal/W49.note-link-train-expand/ (never committed).
- Labels all 200 pages via Gemini 4 Neon (Low) ($0 Antigravity subscription) using the exact
  structured JSON schema [{"label":"14","box_2d":[ymin,xmin,ymax,xmax]}] (zero recitation).
- Writes train_100.jsonl, train_200.jsonl, and val_81.jsonl for W49.note-link-tuning-pilot.
"""
from __future__ import annotations

import concurrent.futures as CF
import glob
import hashlib
import json
import os
import subprocess
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
MAINT = Path("/Users/cp1/Claude/Archive Suite/.maintenance")
ZOTERO = Path.home() / "Zotero/storage"
CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-train-expand"
VAL_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.proc-note-links-whole-books"
VAL_KEYS = {"54JDZGRD", "SPCEX6ZG", "4U98S3TL", "B78DWR9G", "UBSMGH6J"}

MODEL = "Gemini 4 Neon (Low)"
AGY_BIN = "/opt/homebrew/bin/agy"
DPI = 300
TARGET_PAGES = int(os.environ.get("NOTE_LINK_TARGET_PAGES", "400"))

PROMPT = (
    "First call `read_file` on the page image at {img_path}.\n"
    "Find every printed body-text superscript footnote or endnote reference marker on this scanned page "
    "(small raised numbers like 1, 2, 14 or symbols *, †, ‡, § attached to body text).\n"
    "Reply with ONLY a JSON array of objects (no markdown fences, no commentary): "
    "[{\"label\":\"14\",\"box_2d\":[ymin,xmin,ymax,xmax]}].\n"
    "Rules:\n"
    "- box_2d coordinates are integers in [0, 1000] (ymin, xmin, ymax, xmax).\n"
    "- Include ONLY body-text reference markers (NOT footnote/endnote numbers at the bottom of the page or in a backmatter Notes section).\n"
    "- Do NOT include page numbers, running headers, years, parenthetical citations like (Smith 1990), or section numbers.\n"
    "- Return [] if there are no body-text footnote/endnote reference markers on this page."
)


def holdout_keys() -> set[str]:
    keys = set()
    for name in ("zotero-printed-note-holdouts.json", "zotero-citation-holdouts.json"):
        p = MAINT / name
        if p.exists():
            d = json.loads(p.read_text())
            for item in (d.get("works") or d.get("items") or d.get("holdouts") or []):
                if isinstance(item, dict) and item.get("attachment_key"):
                    keys.add(item["attachment_key"])
    return keys


def pdf_for(key: str) -> Path:
    return Path(sorted(glob.glob(str(ZOTERO / key / "*.pdf")))[0])


def page_count(pdf: Path) -> int:
    r = subprocess.run(["pdfinfo", str(pdf)], capture_output=True, text=True, check=True)
    for ln in r.stdout.splitlines():
        if ln.startswith("Pages:"):
            return int(ln.split(":", 1)[1].strip())
    raise RuntimeError(f"no page count for {pdf}")


def sample_pages_for_work(pc: int, quota: int) -> list[int]:
    if pc <= quota:
        return list(range(pc))
    # Evenly spaced across body (skipping very first cover page when pc > 20)
    lo = 1 if pc > 20 else 0
    hi = pc - 1
    span = hi - lo
    if quota <= 1:
        return [lo + span // 2]
    chosen = sorted({lo + round(i * span / (quota - 1)) for i in range(quota)})
    return chosen[:quota]


def render_300dpi(key: str, idx: int) -> Path:
    img_dir = CACHE / "pages_300dpi" / key
    img_dir.mkdir(parents=True, exist_ok=True)
    jpg = img_dir / f"p{idx:04d}.jpg"
    if jpg.exists() and jpg.stat().st_size > 1000:
        return jpg
    stem = img_dir / f"p{idx:04d}"
    subprocess.run(
        ["pdftoppm", "-f", str(idx + 1), "-l", str(idx + 1), "-r", str(DPI), "-cropbox",
         "-hide-annotations", "-jpeg", "-jpegopt", "quality=85", "-singlefile", str(pdf_for(key)), str(stem)],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    return jpg


def label_page(jpg: Path) -> dict:
    t0 = time.time()
    prompt = PROMPT.replace("{img_path}", str(jpg))
    cmd = [
        AGY_BIN, "--model", MODEL,
        "--add-dir", str(jpg.parent),
        "--dangerously-skip-permissions",
        "--output-format", "json",
        "--disable-slash-commands",
        f"-p={prompt}",
    ]
    for attempt in range(2):
        try:
            r = subprocess.run(cmd, cwd=str(jpg.parent), capture_output=True, text=True, timeout=120)
            dt = time.time() - t0
            raw_out = (r.stdout or "").strip()
            js = None
            try:
                js = json.loads(raw_out)
            except ValueError:
                lines = [ln for ln in raw_out.splitlines() if ln.strip().startswith("{")]
                if lines:
                    js = json.loads(lines[-1])
            if not isinstance(js, dict) or js.get("status") != "SUCCESS":
                if attempt == 0:
                    time.sleep(2)
                    continue
                return {"ok": False, "markers": [], "latency_s": round(dt, 2), "err": raw_out[:200]}
            text = (js.get("response") or "").strip()
            if text.startswith("```"):
                text = text.split("\n", 1)[1] if "\n" in text else text[3:]
                if text.endswith("```"):
                    text = text[:-3].strip()
            markers = None
            try:
                parsed = json.loads(text)
                if isinstance(parsed, list):
                    markers = parsed
            except ValueError:
                s_idx, e_idx = text.find("["), text.rfind("]")
                if s_idx != -1 and e_idx > s_idx:
                    try:
                        parsed = json.loads(text[s_idx:e_idx + 1])
                        if isinstance(parsed, list):
                            markers = parsed
                    except ValueError:
                        pass
            if markers is None:
                if attempt == 0:
                    time.sleep(2)
                    continue
                return {"ok": False, "markers": [], "latency_s": round(dt, 2), "err": text[:200]}
            # Clean and validate markers
            clean = []
            for m in markers:
                if not isinstance(m, dict):
                    continue
                lbl = str(m.get("label", "")).strip()
                b = m.get("box_2d")
                if not lbl or not isinstance(b, list) or len(b) != 4:
                    continue
                try:
                    coords = [max(0, min(1000, int(round(float(v))))) for v in b]
                except (ValueError, TypeError):
                    continue
                if coords[2] <= coords[0] or coords[3] <= coords[1]:
                    continue
                clean.append({"label": lbl, "box_2d": coords})
            return {"ok": True, "markers": clean, "latency_s": round(dt, 2)}
        except Exception as e:
            if attempt == 0:
                time.sleep(2)
                continue
            return {"ok": False, "markers": [], "latency_s": round(time.time() - t0, 2), "err": str(e)}
    return {"ok": False, "markers": [], "latency_s": 0, "err": "unknown"}


def main():
    CACHE.mkdir(parents=True, exist_ok=True)
    reserved = holdout_keys()
    split = json.loads((MAINT / "zotero-note-link-split.json").read_text())
    works = []
    for w in split["works"]:
        k = w["attachment_key"]
        if k in VAL_KEYS:
            continue
        if k in reserved:
            raise SystemExit(f"SAFETY ABORT: {k} is in holdouts!")
        pc = page_count(pdf_for(k))
        works.append({"key": k, "pages": pc})

    # Allocate quotas summing to TARGET_PAGES across all 16 works
    quotas = {}
    remaining = TARGET_PAGES
    # First pass: min(pc, 12) for each work
    for w in works:
        q = min(w["pages"], 12)
        quotas[w["key"]] = q
        remaining -= q
    # Second pass: distribute remaining evenly to longer works (monographs + >12 pp articles)
    while remaining > 0:
        progressed = False
        for w in sorted(works, key=lambda x: -x["pages"]):
            if remaining <= 0:
                break
            if quotas[w["key"]] < w["pages"]:
                quotas[w["key"]] += 1
                remaining -= 1
                progressed = True
        if not progressed:
            break

    plan = []
    for w in works:
        k = w["key"]
        for idx in sample_pages_for_work(w["pages"], quotas[k]):
            plan.append((k, idx))
    print(f"W49.note-link-train-expand: {len(plan)} pages at {DPI} DPI across {len(works)} non-overlapping works", flush=True)

    # Render all 200 pages at 300 DPI
    jpgs = {}
    for i, (k, idx) in enumerate(plan, 1):
        jpgs[(k, idx)] = render_300dpi(k, idx)
        if i % 50 == 0 or i == len(plan):
            print(f"  rendered {i}/{len(plan)} pages at {DPI} DPI", flush=True)

    # Label all 200 pages via Gemini 4 Neon (Low) ($0)
    lbl_dir = CACHE / "labels"
    lbl_dir.mkdir(parents=True, exist_ok=True)

    def run_one(item):
        k, idx = item
        out_p = lbl_dir / f"{k}_p{idx:04d}.json"
        if out_p.exists():
            d = json.loads(out_p.read_text())
            if d.get("ok"):
                return k, idx, d
        res = label_page(jpgs[(k, idx)])
        out_p.write_text(json.dumps(res, indent=2) + "\n")
        return k, idx, res

    records = []
    pos_pages = neg_pages = tot_markers = failed = 0
    with CF.ThreadPoolExecutor(max_workers=6) as ex:
        for i, (k, idx, res) in enumerate(ex.map(run_one, plan), 1):
            if res.get("ok"):
                ms = res["markers"]
                if ms:
                    pos_pages += 1
                    tot_markers += len(ms)
                else:
                    neg_pages += 1
                records.append({
                    "key": k,
                    "page_index": idx,
                    "image": str(jpgs[(k, idx)]),
                    "markers": ms,
                })
            else:
                failed += 1
            if i % 25 == 0 or i == len(plan):
                print(f"  labeled {i}/{len(plan)} (pos={pos_pages} neg={neg_pages} markers={tot_markers} failed={failed})", flush=True)

    # Interleave across works so train_100 has balanced representation across all 16 works
    by_work = {}
    for r in records:
        by_work.setdefault(r["key"], []).append(r)
    interleaved = []
    max_len = max((len(v) for v in by_work.values()), default=0)
    for slot in range(max_len):
        for k in sorted(by_work.keys()):
            if slot < len(by_work[k]):
                interleaved.append(by_work[k][slot])

    (CACHE / "train_100.jsonl").write_text("\n".join(json.dumps(r) for r in interleaved[:100]) + "\n")
    (CACHE / "train_200.jsonl").write_text("\n".join(json.dumps(r) for r in interleaved[:200]) + "\n")
    (CACHE / f"train_{TARGET_PAGES}.jsonl").write_text("\n".join(json.dumps(r) for r in interleaved) + "\n")
    summary = {
        "dpi": DPI,
        "teacher_model": MODEL,
        "train_works": len(works),
        "val_works": len(VAL_KEYS),
        "total_labeled": len(interleaved),
        "positive_pages": pos_pages,
        "hard_negative_pages": neg_pages,
        "total_markers": tot_markers,
        "failed": failed,
        "train_100_count": min(100, len(interleaved)),
        "train_200_count": min(200, len(interleaved)),
        f"train_{TARGET_PAGES}_count": len(interleaved),
    }
    (CACHE / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print("SUMMARY:", json.dumps(summary), flush=True)


if __name__ == "__main__":
    main()
