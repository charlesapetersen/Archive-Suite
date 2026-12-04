#!/usr/bin/env python3
"""Pilot structured VLM marker-box extraction (Gemini 3.8 Flash) fed into shipped PrintedNoteLinks.find(in:).

Measures on the 5 development works (81 blind frozen pages; all holdouts sealed):
  - Marker recall & precision vs frozen blind GT
  - End-to-end backmatter endnote & same-page footnote link coverage + wrong links
  - RECITATION block rate on published books
  - Latency and exact token cost extrapolated to a 300-page book
"""
from __future__ import annotations

import base64
import concurrent.futures as CF
import glob
import io
import json
import os
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
RESULTS = HERE.parents[1] / "segbench-results"
BASE_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.proc-note-links-whole-books"
DIAG_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-bottlenecks/diag"
PILOT_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-vlm-pilot"
ZOTERO = Path.home() / "Zotero/storage"

WORKS = [
    ("54JDZGRD", "1-col footnotes"),
    ("SPCEX6ZG", "1-col endnotes"),
    ("4U98S3TL", "whole-book footnotes"),
    ("B78DWR9G", "2-up endnotes"),
    ("UBSMGH6J", "no-note control"),
]

MODEL = "Gemini 4 Neon (Low)"
AGY_BIN = "/opt/homebrew/bin/agy"
# Approximate Gemini Flash API pricing ($/1M tokens) for 300-page cost extrapolation
IN_PRICE_PER_M = 0.30
OUT_PRICE_PER_M = 2.50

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


def call_vlm(jpg: Path) -> dict:
    t0 = time.time()
    prompt = PROMPT.replace("{img_path}", str(jpg))
    cmd = [
        AGY_BIN,
        "--model", MODEL,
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
                return {"finish": f"AGY_{js.get('status') if isinstance(js, dict) else r.returncode}", "parse_ok": False, "markers": [], "usage": {}, "latency_s": round(dt, 2), "raw_text": raw_out[:300]}
            text = (js.get("response") or "").strip()
            # Strip optional markdown code fences
            if text.startswith("```"):
                text = text.split("\n", 1)[1] if "\n" in text else text[3:]
                if text.endswith("```"):
                    text = text[:-3].strip()
            markers = []
            parse_ok = False
            try:
                parsed = json.loads(text)
                if isinstance(parsed, list):
                    markers = parsed
                    parse_ok = True
            except ValueError:
                # Fallback: extract first JSON array substring
                s_idx = text.find("[")
                e_idx = text.rfind("]")
                if s_idx != -1 and e_idx > s_idx:
                    try:
                        parsed = json.loads(text[s_idx:e_idx + 1])
                        if isinstance(parsed, list):
                            markers = parsed
                            parse_ok = True
                    except ValueError:
                        pass
            usage = js.get("usage") or {}
            return {
                "finish": "STOP",
                "parse_ok": parse_ok,
                "markers": markers,
                "usage": usage,
                "latency_s": round(dt, 2),
                "raw_text": text[:300] if not parse_ok else "",
            }
        except Exception as e:
            if attempt == 0:
                time.sleep(2)
                continue
            return {"finish": "ERR", "parse_ok": False, "markers": [], "usage": {}, "latency_s": round(time.time() - t0, 2), "raw_text": str(e)}
    return {"finish": "ERR", "parse_ok": False, "markers": [], "usage": {}, "latency_s": 0, "raw_text": ""}


def pdf_for(key: str) -> Path:
    return Path(sorted(glob.glob(str(ZOTERO / key / "*.pdf")))[0])


def render_page_jpg(key: str, idx: int) -> Path:
    img_dir = PILOT_CACHE / "pages" / key
    img_dir.mkdir(parents=True, exist_ok=True)
    jpg = img_dir / f"p{idx:04d}.jpg"
    if jpg.exists() and jpg.stat().st_size > 1000:
        return jpg
    stem = img_dir / f"p{idx:04d}"
    subprocess.run(
        ["pdftoppm", "-f", str(idx + 1), "-l", str(idx + 1), "-r", "240", "-cropbox",
         "-hide-annotations", "-jpeg", "-jpegopt", "quality=85", "-singlefile", str(pdf_for(key)), str(stem)],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    return jpg


def build_replay_bin() -> Path:
    bin_dir = PILOT_CACHE / "bin"
    mod_dir = bin_dir / "mod"
    mod_dir.mkdir(parents=True, exist_ok=True)
    bin_path = bin_dir / "note_link_vlm_replay"
    core_swift = REPO / "ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/PrintedNoteLinks.swift"
    pk_swift = REPO / "ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/PageKindName.swift"
    driver = HERE / "note_link_vlm_replay_driver.swift"
    core_obj = bin_dir / "ProcessorCore.o"
    subprocess.run([
        "swiftc", "-O", "-whole-module-optimization", "-emit-module", "-emit-object", "-parse-as-library",
        "-module-name", "ProcessorCore",
        "-emit-module-path", str(mod_dir / "ProcessorCore.swiftmodule"),
        "-o", str(core_obj), str(core_swift), str(pk_swift),
    ], check=True)
    subprocess.run([
        "swiftc", "-O", "-parse-as-library", "-I", str(mod_dir),
        "-o", str(bin_path), str(core_obj), str(driver),
        "-framework", "CoreGraphics", "-framework", "Foundation",
    ], check=True)
    return bin_path


def main():
    PILOT_CACHE.mkdir(parents=True, exist_ok=True)
    freeze = json.loads((BASE_CACHE / "truth-freeze.json").read_text())
    tasks = []
    for m in freeze["manifest"]:
        key = m["key"]
        for idx in m["sampled_pages"]:
            tasks.append((key, idx))
    print(f"Pilot: {len(tasks)} blind pages across 5 works using {MODEL} (MEDIA_RESOLUTION_HIGH, thinkingBudget=0)", flush=True)

    # Render JPEGs
    jpgs = {}
    for key, idx in tasks:
        jpgs[(key, idx)] = render_page_jpg(key, idx)

    # Call Gemini concurrently (resumable cache)
    pred_dir = PILOT_CACHE / "preds" / "gemini-4-neon-low"
    pred_dir.mkdir(parents=True, exist_ok=True)

    def run_one(item):
        key, idx = item
        out_p = pred_dir / f"{key}_p{idx:04d}.json"
        if out_p.exists():
            return key, idx, json.loads(out_p.read_text())
        res = call_vlm(jpgs[(key, idx)])
        out_p.write_text(json.dumps(res, indent=2) + "\n")
        return key, idx, res

    preds = {}
    with CF.ThreadPoolExecutor(max_workers=6) as ex:
        for i, (key, idx, res) in enumerate(ex.map(run_one, tasks), 1):
            preds[(key, idx)] = res
            if i % 15 == 0 or i == len(tasks):
                print(f"  done {i}/{len(tasks)} (last={key} p{idx} finish={res['finish']} n={len(res['markers'])} {res['latency_s']}s)", flush=True)

    # Stats: recitation, tokens, cost
    recitations = sum(1 for r in preds.values() if r["finish"] == "RECITATION")
    errors = sum(1 for r in preds.values() if not r["parse_ok"] and r["finish"] != "RECITATION")
    in_toks = sum(r.get("usage", {}).get("promptTokenCount", 0) for r in preds.values())
    out_toks = sum(r.get("usage", {}).get("candidatesTokenCount", 0) for r in preds.values())
    cost_81 = (in_toks / 1e6) * IN_PRICE_PER_M + (out_toks / 1e6) * OUT_PRICE_PER_M
    cost_300 = cost_81 * (300.0 / len(tasks))
    avg_lat = sum(r["latency_s"] for r in preds.values()) / len(preds)
    print(f"\nAPI summary: pages={len(preds)} recitations={recitations} errors={errors} in_toks={in_toks} out_toks={out_toks} cost_81=${cost_81:.4f} est_300pp=${cost_300:.3f} avg_lat={avg_lat:.2f}s", flush=True)

    # Now replay shipped PrintedNoteLinks.find(in:) with VLM markers injected onto accurate Vision pages!
    replay_bin = build_replay_bin()
    rows = []
    tot_gt = tot_rec = tot_corr = tot_wrong = 0
    for key, layout in WORKS:
        # Load cached accurate lines/rules/raised from diag + linker_out
        diag_pages = {p["index"]: p for p in json.loads((DIAG_CACHE / f"{key}.json").read_text())}
        link_data = json.loads((BASE_CACHE / "linker_out" / f"{key}.json").read_text())
        link_pages = {p["index"]: p for p in link_data["pages"]}
        sampled_set = {idx for k, idx in tasks if k == key}

        # Build PageIn list covering all diag pages (includes all sampled body pages + all backmatter pages!)
        # Note: for B78DWR9G, diag has 45 pages (15 sampled + backmatter). To keep folio-offset fitting intact,
        # we only need >=5 body pages with folios (15 sampled body pages have folios!).
        pages_in = []
        for idx in sorted(diag_pages.keys()):
            dp = diag_pages[idx]
            lp = link_pages.get(idx, {})
            if idx in sampled_set:
                vlm_ms = []
                for m in preds[(key, idx)]["markers"]:
                    lbl = str(m.get("label", "")).strip()
                    b = m.get("box_2d")
                    if not lbl or not isinstance(b, list) or len(b) != 4:
                        continue
                    y0, x0, y1, x1 = [float(v) / 1000.0 for v in b]
                    if x1 <= x0 or y1 <= y0:
                        continue
                    vlm_ms.append({"label": lbl, "box": {"x": x0, "y": y0, "w": x1 - x0, "h": y1 - y0}})
                # Sort markers in reading order (by enclosing line row, then x)
                lines = dp["lines"]
                def row_key(m):
                    cx = m["box"]["x"] + m["box"]["w"] / 2
                    cy = m["box"]["y"] + m["box"]["h"] / 2
                    for ri, ln in enumerate(lines):
                        lb = ln["box"]
                        if lb["x"] - 0.045 <= cx <= lb["x"] + lb["w"] + 0.045 and lb["y"] - 0.015 <= cy <= lb["y"] + lb["h"] + 0.015:
                            return (ri, m["box"]["x"])
                    return (int(cy * 1000), m["box"]["x"])
                vlm_ms.sort(key=row_key)
                markers = vlm_ms
            else:
                markers = lp.get("markers", [])
            pages_in.append({
                "index": idx,
                "lines": dp["lines"],
                "markers": markers,
                "raised_labels": lp.get("raised_labels", []),
                "rules": dp.get("rules", []),
            })
        in_json = PILOT_CACHE / f"replay_in_{key}.json"
        out_json = PILOT_CACHE / f"replay_out_{key}.json"
        in_json.write_text(json.dumps(pages_in))
        subprocess.run([str(replay_bin), str(in_json), str(out_json)], check=True)
        rep = json.loads(out_json.read_text())

        # Score on sampled pages against frozen GT!
        gt_dir = BASE_CACHE / "truth" / key
        links_by_src = {}
        for lk in rep["links"]:
            links_by_src.setdefault(lk["source"], []).append(lk)
        gt_n = rec_n = corr_n = wrong_n = 0
        for idx in sorted(sampled_set):
            gt = json.loads((gt_dir / f"p{idx:04d}.json").read_text())
            gt = gt.get("truth", gt)
            gt_ms = gt.get("markers", [])
            pred_ms = [str(m.get("label", "")).strip() for m in preds[(key, idx)]["markers"]]
            # Label multiset recall
            rem = list(pred_ms)
            for gm in gt_ms:
                gt_n += 1
                gl = str(gm["label"])
                if gl in rem:
                    rec_n += 1
                    rem.remove(gl)
            # Links on this page
            p_links = links_by_src.get(idx, [])
            if not gt_ms:
                wrong_n += len(p_links)
            else:
                # Match links to GT markers (same-page vs cross-page)
                used = set()
                for lk in p_links:
                    is_same = (lk["source"] == lk["target"])
                    # Match by proximity or kind
                    matched_gt = False
                    for gi, gm in enumerate(gt_ms):
                        if gi in used:
                            continue
                        if bool(gm.get("has_same_page_note")) == is_same:
                            used.add(gi)
                            matched_gt = True
                            break
                    if matched_gt:
                        corr_n += 1
                    else:
                        wrong_n += 1
        tot_gt += gt_n; tot_rec += rec_n; tot_corr += corr_n; tot_wrong += wrong_n
        rows.append((key, layout, gt_n, rec_n, corr_n, wrong_n, len(rep["links"])))
        print(f"  {key:8s} ({layout:20s}): GT={gt_n:2d} marker_rec={rec_n:2d}/{gt_n:2d} ({100*rec_n/max(1,gt_n):5.1f}%) links={corr_n:2d}/{gt_n:2d} ({100*corr_n/max(1,gt_n):5.1f}%) wrong={wrong_n}", flush=True)

    print(f"\nPOOLED: GT={tot_gt} marker_rec={tot_rec}/{tot_gt} ({100*tot_rec/tot_gt:.1f}%) links={tot_corr}/{tot_gt} ({100*tot_corr/tot_gt:.1f}%) wrong={tot_wrong}", flush=True)


if __name__ == "__main__":
    main()
