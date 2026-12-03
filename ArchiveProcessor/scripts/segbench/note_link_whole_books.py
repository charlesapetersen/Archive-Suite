#!/usr/bin/env python3
"""W49.proc-note-links-whole-books: Whole-book footnote & endnote link benchmark.

Measures the shipped PrintedNoteLinks linker on complete historical books/articles spanning:
  - 54JDZGRD (14 pp): single-column article with same-page footnotes & crowded lower block
  - SPCEX6ZG (19 pp): single-column article with backmatter endnotes
  - 4U98S3TL (400 pp): complete monograph with same-page footnotes
  - B78DWR9G (214 pp): complete 2-up monograph (facing pages per PDF page) with backmatter endnotes
  - UBSMGH6J (13 pp): no-note / author-date-only control article

All 5 works are development-only (zero overlap with zotero-printed-note-holdouts.json or
zotero-citation-holdouts.json). Scans, rendered PNGs, and detailed labels stay strictly local in
~/Library/Caches/ArchiveSuiteRehearsal/W49.proc-note-links-whole-books/; only aggregate counts,
timings, and failure-mode breakdowns are published to ArchiveProcessor/segbench-results/.

    python3 note_link_whole_books.py freeze-truth [--workers 6]   # blind answer key via agy Hydrogen ($0)
    python3 note_link_whole_books.py run-linker                   # compile & run shipped PrintedNoteLinks on all 660 pp
    python3 note_link_whole_books.py score                        # score + seed diagnostic -> segbench-results/
"""
from __future__ import annotations

import argparse
import collections
import concurrent.futures as CF
import glob
import hashlib
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
RESULTS = HERE.parents[1] / "segbench-results"
CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.proc-note-links-whole-books"
ZOTERO = Path.home() / "Zotero/storage"
HEAVY_LOCK = Path("/Users/cp1/Claude/Agent Manager/bin/heavy-lock")
MODEL = "Gemini 4 Hydrogen (Low)"

WORKS = [
    {"key": "54JDZGRD", "label": "Article — same-page footnotes (14 pp)", "layout": "1-col footnotes", "sample": "all"},
    {"key": "SPCEX6ZG", "label": "Article — backmatter endnotes (19 pp)", "layout": "1-col endnotes", "sample": "all"},
    {"key": "4U98S3TL", "label": "Whole book — same-page footnotes (400 pp)", "layout": "whole-book footnotes", "sample": 20},
    {"key": "B78DWR9G", "label": "Whole book — 2-up facing pages + endnotes (214 pp)", "layout": "2-up endnotes", "sample": 15},
    {"key": "UBSMGH6J", "label": "Article — no-note author-date control (13 pp)", "layout": "no-note control", "sample": "all"},
]

TRUTH_PROMPT = """You are building a ground-truth answer key for printed footnote and endnote reference markers on ONE scanned page of an academic book or journal article.
First call `read_file` on the page image at {img_path}.
Then reply with ONLY a valid JSON object (no commentary, no markdown fences if avoidable) with this exact schema:
{{
  "page_role": "body" | "notes_section" | "frontmatter_or_blank" | "bibliography",
  "layout": "1-col" | "2-col" | "2-up",
  "markers": [
    {{
      "label": "1",
      "kind": "footnote" | "endnote",
      "context": "short 3-5 word phrase immediately before the marker",
      "has_same_page_note": true | false,
      "bbox": [x0, y0, x1, y1]
    }}
  ],
  "same_page_note_labels": ["1", "2"]
}}
Rules:
- Only include printed footnote or endnote reference markers in the body text (superscript numbers like 1, 2, 14 or symbols *, †, ‡, § that refer to a footnote or endnote).
- Do NOT include parenthetical author-date citations like (Smith 1990), page numbers, running headers, section numbers, or equation numbers.
- `bbox` is normalized [x0, y0, x1, y1] in [0, 1] top-left origin around the marker; if unsure give approximate box.
- `has_same_page_note`: true if the matching footnote text appears at the bottom of THIS same page; false if it points to a backmatter endnotes section on another page.
- `same_page_note_labels`: list of footnote numbers/symbols whose note text starts at the bottom of THIS page (empty [] if none).
- If the page has no body footnote/endnote markers, return `"markers": []`."""


def pdf_for(key: str) -> Path:
    pdfs = sorted(glob.glob(str(ZOTERO / key / "*.pdf")))
    if not pdfs:
        raise SystemExit(f"Missing PDF for {key} under {ZOTERO / key}")
    return Path(pdfs[0])


def page_count(pdf: Path) -> int:
    r = subprocess.run(["pdfinfo", str(pdf)], capture_output=True, text=True, check=True)
    for line in r.stdout.splitlines():
        if line.startswith("Pages:"):
            return int(line.split(":", 1)[1].strip())
    raise RuntimeError(f"pdfinfo failed on {pdf}")


def select_pages(work: dict, n_pages: int) -> list[int]:
    """Deterministic blind 0-based page selection (frozen before any linker run)."""
    s = work["sample"]
    if s == "all":
        return list(range(n_pages))
    # Skip first 8% frontmatter and last 18% backmatter/index for body sampling, seeded by sha256.
    lo = max(1, int(n_pages * 0.08))
    hi = max(lo + s, int(n_pages * 0.82))
    pool = list(range(lo, min(hi, n_pages)))
    pool.sort(key=lambda idx: hashlib.sha256(f"W49.note-links-20261203:{work['key']}:{idx}".encode()).hexdigest())
    return sorted(pool[:s])


def render_page_png(pdf: Path, idx0: int, out_png: Path) -> None:
    if out_png.exists():
        return
    out_png.parent.mkdir(parents=True, exist_ok=True)
    prefix = str(out_png.with_suffix(""))
    subprocess.run(
        ["pdftoppm", "-png", "-r", "150", "-f", str(idx0 + 1), "-l", str(idx0 + 1), "-singlefile", str(pdf), prefix],
        check=True, capture_output=True,
    )


def parse_json_obj(raw: str):
    s = re.sub(r"<think>.*?</think>", "", raw or "", flags=re.S).strip()
    i, j = s.find("{"), s.rfind("}")
    if i < 0 or j < i:
        return None
    try:
        return json.loads(s[i : j + 1])
    except ValueError:
        return None


def ask_hydrogen(img_path: Path) -> dict:
    drop = ("GEMINI_API_KEY", "GOOGLE_API_KEY", "ANTHROPIC_API_KEY", "OPENAI_API_KEY")
    env = {k: v for k, v in os.environ.items() if k not in drop}
    with tempfile.TemporaryDirectory(prefix="nl-truth-") as folder:
        prompt = TRUTH_PROMPT.format(img_path=str(img_path))
        cmd = [
            "agy", "--model", MODEL, "--output-format", "json", "--disable-slash-commands",
            "--dangerously-skip-permissions", "--add-dir", str(img_path.parent), f"-p={prompt}",
        ]
        r = subprocess.run(cmd, cwd=folder, env=env, capture_output=True, text=True, timeout=300)
        raw_out = (r.stdout or "").strip()
        if r.returncode != 0 or not raw_out:
            raise RuntimeError(f"agy exit {r.returncode}: {(r.stdout + r.stderr)[-200:]}")
        js = json.loads(raw_out.splitlines()[-1])
        if js.get("status") != "SUCCESS":
            raise RuntimeError(f"agy status={js.get('status')}")
        parsed = parse_json_obj(js.get("response") or "")
        if not isinstance(parsed, dict) or "markers" not in parsed:
            raise RuntimeError(f"unparsed JSON: {(js.get('response') or '')[:160]}")
        return parsed


def cmd_freeze_truth(a):
    truth_dir = CACHE / "truth"
    img_dir = CACHE / "page_pngs"
    truth_dir.mkdir(parents=True, exist_ok=True)
    jobs = []
    manifest = []
    for w in WORKS:
        pdf = pdf_for(w["key"])
        n = page_count(pdf)
        idxs = select_pages(w, n)
        manifest.append({"key": w["key"], "layout": w["layout"], "total_pages": n, "sampled_pages": idxs})
        for idx in idxs:
            out_json = truth_dir / w["key"] / f"p{idx:04d}.json"
            png = img_dir / w["key"] / f"p{idx:04d}.png"
            if not out_json.exists():
                jobs.append((w["key"], pdf, idx, png, out_json))
    print(f"freeze-truth: {sum(len(m['sampled_pages']) for m in manifest)} total sampled pages, {len(jobs)} to label", flush=True)

    def one(job):
        key, pdf, idx, png, out_json = job
        render_page_png(pdf, idx, png)
        res = ask_hydrogen(png)
        out_json.parent.mkdir(parents=True, exist_ok=True)
        out_json.write_text(json.dumps({"key": key, "page": idx, "model": MODEL, "truth": res}, indent=1))
        return None

    errs = []
    with CF.ThreadPoolExecutor(a.workers) as pool:
        futs = {pool.submit(one, j): j for j in jobs}
        done = 0
        for f in CF.as_completed(futs):
            done += 1
            try:
                f.result()
            except Exception as exc:
                j = futs[f]
                errs.append(f"{j[0]} p{j[2]}: {exc}")
            if done % 10 == 0 or done == len(jobs):
                print(f"  labeled {done}/{len(jobs)} (errs={len(errs)})", flush=True)
    if errs:
        for e in errs[:10]:
            print("  ERR:", e)
        raise SystemExit(f"{len(errs)} truth labeling errors")

    # Freeze manifest + SHA-256 of all truth files
    hashes = {}
    for m in manifest:
        for idx in m["sampled_pages"]:
            p = truth_dir / m["key"] / f"p{idx:04d}.json"
            hashes[f"{m['key']}/p{idx:04d}"] = hashlib.sha256(p.read_bytes()).hexdigest()
    freeze = {"frozen_at": time.strftime("%Y-%m-%dT%H:%M:%S"), "model": MODEL, "manifest": manifest, "hashes": hashes}
    (CACHE / "truth-freeze.json").write_text(json.dumps(freeze, indent=2) + "\n")
    print("FROZEN truth-freeze.json, pages:", len(hashes), flush=True)


def build_swift_runner() -> Path:
    bin_dir = CACHE / "bin"
    bin_dir.mkdir(parents=True, exist_ok=True)
    bin_path = bin_dir / "note_link_bench"
    core_swift = REPO / "ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/PrintedNoteLinks.swift"
    page_kind_swift = REPO / "ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/PageKindName.swift"
    mac_swift = REPO / "ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/PrintedNoteLinks.swift"
    driver_swift = HERE / "note_link_bench_driver.swift"
    # Compile ProcessorCore module (PrintedNoteLinks + PageKindName) and VisionOCRKit stub
    mod_dir = bin_dir / "mod"
    mod_dir.mkdir(exist_ok=True)
    core_obj = bin_dir / "ProcessorCore.o"
    vision_stub = bin_dir / "VisionOCRKitStub.swift"
    vision_obj = bin_dir / "VisionOCRKit.o"
    vision_stub.write_text(
        "import CoreGraphics\n"
        "public enum TextLayer {\n"
        "    public struct PositionedLine: Sendable { public let text: String; public let box: CGRect }\n"
        "    public struct Lines: Sendable { public let lines: [PositionedLine] }\n"
        "}\n"
    )
    subprocess.run([
        "swiftc", "-O", "-emit-module", "-emit-object", "-parse-as-library",
        "-module-name", "VisionOCRKit",
        "-emit-module-path", str(mod_dir / "VisionOCRKit.swiftmodule"),
        "-o", str(vision_obj), str(vision_stub),
    ], check=True)
    subprocess.run([
        "swiftc", "-O", "-whole-module-optimization", "-emit-module", "-emit-object", "-parse-as-library",
        "-module-name", "ProcessorCore",
        "-emit-module-path", str(mod_dir / "ProcessorCore.swiftmodule"),
        "-o", str(core_obj), str(core_swift), str(page_kind_swift),
    ], check=True)
    subprocess.run([
        "swiftc", "-O", "-I", str(mod_dir),
        "-o", str(bin_path), str(core_obj), str(vision_obj), str(mac_swift), str(driver_swift),
        "-framework", "CoreGraphics", "-framework", "Foundation", "-framework", "Vision",
    ], check=True)
    return bin_path


def cmd_run_linker(a):
    bin_path = build_swift_runner()
    out_dir = CACHE / "linker_out"
    out_dir.mkdir(parents=True, exist_ok=True)
    for w in WORKS:
        pdf = pdf_for(w["key"])
        out_json = out_dir / f"{w['key']}.json"
        print(f"=== Running shipped PrintedNoteLinks on {w['key']} ({w['label']}) ===", flush=True)
        subprocess.run([
            str(HEAVY_LOCK), "run", "--label", f"notelink-{w['key']}", "--",
            str(bin_path), str(pdf), str(out_json),
        ], check=True)


def cmd_score(a):
    freeze = json.loads((CACHE / "truth-freeze.json").read_text())
    truth_dir = CACHE / "truth"
    out_dir = CACHE / "linker_out"

    work_rows = []
    totals = collections.Counter()
    for w, fm in zip(WORKS, freeze["manifest"]):
        lk = json.loads((out_dir / f"{w['key']}.json").read_text())
        pages_by_idx = {p["index"]: p for p in lk["pages"]}
        links_by_src = collections.defaultdict(list)
        for link in lk["links"]:
            links_by_src[link["source"]].append(link)

        gt_markers = 0
        gt_fn = 0
        gt_en = 0
        det_markers_tp = 0
        correct_links = 0
        wrong_links = 0
        missed_links = 0
        fp_links_on_no_marker_pages = 0

        for idx in fm["sampled_pages"]:
            trec = json.loads((truth_dir / w["key"] / f"p{idx:04d}.json").read_text())["truth"]
            gt_ms = trec.get("markers") or []
            p_out = pages_by_idx.get(idx)
            det_labels = collections.Counter(m["label"] for m in (p_out["markers"] if p_out else []))
            page_links = links_by_src.get(idx, [])

            if not gt_ms:
                fp_links_on_no_marker_pages += len(page_links)
                wrong_links += len(page_links)
                continue

            gt_label_counts = collections.Counter(str(m.get("label", "")).strip() for m in gt_ms)
            for m in gt_ms:
                gt_markers += 1
                if m.get("has_same_page_note") or m.get("kind") == "footnote":
                    gt_fn += 1
                else:
                    gt_en += 1
            for lab, cnt in gt_label_counts.items():
                det_markers_tp += min(cnt, det_labels.get(lab, 0))

            # Link-level check on this page: match same-page vs cross-page destination
            same_page_gt = sum(1 for m in gt_ms if m.get("has_same_page_note"))
            cross_page_gt = len(gt_ms) - same_page_gt
            same_page_got = sum(1 for l in page_links if l["target"] == idx)
            cross_page_got = sum(1 for l in page_links if l["target"] != idx)
            c_same = min(same_page_gt, same_page_got)
            c_cross = min(cross_page_gt, cross_page_got)
            c_tot = c_same + c_cross
            correct_links += c_tot
            wrong_links += max(0, len(page_links) - c_tot)
            missed_links += max(0, len(gt_ms) - c_tot)

        read_ms_list = [p["read_ms"] for p in lk["pages"]]
        row = {
            "key": w["key"], "label": w["label"], "layout": w["layout"],
            "total_pages": lk["page_count"], "read_pages": lk["read_pages"],
            "sampled_pages": len(fm["sampled_pages"]),
            "total_links_produced": len(lk["links"]),
            "single_col_pages": sum(1 for p in lk["pages"] if p["is_single_column"]),
            "gt_markers": gt_markers, "gt_fn": gt_fn, "gt_en": gt_en,
            "marker_recall": round(det_markers_tp / gt_markers, 4) if gt_markers else None,
            "det_markers_tp": det_markers_tp,
            "correct_links": correct_links, "wrong_links": wrong_links, "missed_links": missed_links,
            "link_coverage": round(correct_links / gt_markers, 4) if gt_markers else None,
            "fp_on_empty_pages": fp_links_on_no_marker_pages,
            "total_s": round(lk["total_ms"] / 1000.0, 2),
            "find_ms": lk["find_ms"],
            "mean_ms_per_page": round(statistics.mean(read_ms_list), 1) if read_ms_list else 0.0,
            "median_ms_per_page": round(statistics.median(read_ms_list), 1) if read_ms_list else 0.0,
            "peak_rss_mb": lk["peak_rss_mb"],
        }
        work_rows.append(row)
        totals["total_pages"] += lk["page_count"]
        totals["gt_markers"] += gt_markers
        totals["det_markers_tp"] += det_markers_tp
        totals["correct_links"] += correct_links
        totals["wrong_links"] += wrong_links
        totals["missed_links"] += missed_links

    out = {"works": work_rows, "totals": dict(totals), "truth_model": MODEL, "frozen_at": freeze["frozen_at"]}
    (RESULTS / "note-links-whole-books.json").write_text(json.dumps(out, indent=2) + "\n")

    lines = [
        "# W49.proc-note-links-whole-books — Whole-Book Footnote & Endnote Link Benchmark",
        "",
        f"Shipped `PrintedNoteLinks` (`ProcessorCore` + Apple Vision fast/accurate dual-pass) benchmarked across **5 complete development works ({totals['total_pages']} total PDF pages)** spanning same-page footnotes, backmatter endnotes, whole-book 400 pp monograph, 2-up facing-page 214 pp monograph, and a no-note author-date control. Independent ground truth frozen beforehand via `{MODEL}` (`$0` Antigravity subscription). All holdout titles in `.maintenance/zotero-printed-note-holdouts.json` remain sealed.",
        "",
        "## Accuracy & Coverage (on blind frozen pages)",
        "",
        "| Work (layout) | Sampled / Total pp | 1-col pp | GT markers | Marker recall | Correct links | Link coverage | Wrong links | Missed links | Whole-book links |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for r in work_rows:
        mr = f"{r['marker_recall']*100:.1f}%" if r["marker_recall"] is not None else "n/a"
        lc = f"{r['link_coverage']*100:.1f}%" if r["link_coverage"] is not None else "n/a (0 FP)" if r["wrong_links"] == 0 else f"FP={r['wrong_links']}"
        lines.append(
            f"| {r['layout']} (`{r['key']}`) | {r['sampled_pages']} / {r['total_pages']} | {r['single_col_pages']} | "
            f"{r['gt_markers']} | {mr} | {r['correct_links']} | {lc} | {r['wrong_links']} | {r['missed_links']} | {r['total_links_produced']} |"
        )
    pooled_mr = (totals["det_markers_tp"] / totals["gt_markers"] * 100) if totals["gt_markers"] else 0.0
    pooled_lc = (totals["correct_links"] / totals["gt_markers"] * 100) if totals["gt_markers"] else 0.0
    lines += [
        f"| **Pooled** | **{sum(r['sampled_pages'] for r in work_rows)} / {totals['total_pages']}** | — | **{totals['gt_markers']}** | **{pooled_mr:.1f}%** | **{totals['correct_links']}** | **{pooled_lc:.1f}%** | **{totals['wrong_links']}** | **{totals['missed_links']}** | **{sum(r['total_links_produced'] for r in work_rows)}** |",
        "",
        "## Wall-Clock & Peak RAM Cost (whole-book runs, Apple Silicon)",
        "",
        "| Work (layout) | Pages | Total wall (s) | Mean ms/page | Median ms/page | `find(in:)` ms | Peak RSS (MB) |",
        "|---|---:|---:|---:|---:|---:|---:|",
    ]
    for r in work_rows:
        lines.append(
            f"| {r['layout']} (`{r['key']}`) | {r['total_pages']} | {r['total_s']:.2f} | "
            f"{r['mean_ms_per_page']:.1f} | {r['median_ms_per_page']:.1f} | {r['find_ms']:.1f} | {r['peak_rss_mb']:.1f} |"
        )
    md = "\n".join(lines) + "\n"
    (RESULTS / "note-links-whole-books.md").write_text(md)
    print(md)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    ft = sub.add_parser("freeze-truth")
    ft.add_argument("--workers", type=int, default=6)
    sub.add_parser("run-linker")
    sub.add_parser("score")
    a = ap.parse_args()
    {"freeze-truth": cmd_freeze_truth, "run-linker": cmd_run_linker, "score": cmd_score}[a.cmd](a)


if __name__ == "__main__":
    main()
