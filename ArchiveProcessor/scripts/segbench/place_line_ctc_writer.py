#!/usr/bin/env python3
"""W46.place-line-ctc-writer — third hand-layer writer (one BT..ET run per line, each word at its CTC span).

Runs all four required checks from SUITE_TODO.md:
  (1) Headless proof on an invented page: 1 BT..ET run per line, PDFKit glyph box within tolerance
      of each word's CTC span, PDFKit line drag returns the line's text in order, and clean fallback
      when CTC has no per-word boxes.
  (2) Three-writer line-pass table (word, lab, ctc) on both collections (owner's hands & Bentham),
      paired page bootstrap (2,000 draws, seed 46) for shipped placer (blla.ctc-mccatmus-conf),
      GutenOCR-3B (from kept line cache), and PP-OCRv6 det on Bentham, with truth and qwen3.6-27b.
  (3) Truth's own lines ceiling through word, lab, and ctc writers.
  (4) Replay verification that the shipped placer's stored rows replay equal.

Writes:
  ArchiveProcessor/segbench-results/place-line-ctc-writer.json
  ArchiveProcessor/segbench-results/place-line-ctc-writer.md
"""
from __future__ import annotations

import json
import os
import random
import re
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import place_hands as P  # noqa: E402
import place_hands_lines as HL  # noqa: E402
import place_truth  # noqa: E402

RESULTS = HERE.parents[1] / "segbench-results"
WRITER = Path(os.environ.get("PLACE_GEOM_WRITER", "/tmp/phl_writer"))
FUNCTIONAL = Path(os.environ.get("PLACE_FUNCTIONAL", "/tmp/place_functional"))
PT = HL.PT


def boot_delta(pairs: list[tuple[int, int, int]], rounds: int = 2000, seed: int = 46) -> dict:
    """Paired page bootstrap of (a_passed - b_passed) / total_lines over pages."""
    if not pairs:
        return {"delta": 0.0, "lo": 0.0, "hi": 0.0}
    tot_n = sum(n for _, _, n in pairs)
    delta = (sum(a - b for a, b, _ in pairs) / tot_n) * 100.0 if tot_n else 0.0
    rng = random.Random(seed)
    k = len(pairs)
    boots = []
    for _ in range(rounds):
        sa = sb = sn = 0
        for _ in range(k):
            a, b, n = pairs[rng.randrange(k)]
            sa += a
            sb += b
            sn += n
        boots.append(((sa - sb) / sn) * 100.0 if sn else 0.0)
    boots.sort()
    return {
        "delta": round(delta, 2),
        "lo": round(boots[int(0.025 * rounds)], 2),
        "hi": round(boots[int(0.975 * rounds) - 1], 2),
    }


def test_invented_page(work: Path) -> dict:
    """Test (1): Invented page with 2 lines (line 0 with wide irregular CTC word spans, line 1 fallback without words)."""
    pdf = work / "invented.pdf"
    W, H = 612.0, 792.0
    ctc_words = [
        {"text": "Alpha", "box": [0.10, 0.20, 0.12, 0.03]},
        {"text": "Beta", "box": [0.35, 0.20, 0.10, 0.03]},
        {"text": "Gamma", "box": [0.65, 0.20, 0.18, 0.03]},
    ]
    job = {
        "out": str(pdf),
        "width": W,
        "height": H,
        "mode": "ctc",
        "lines": [
            {"text": "Alpha Beta Gamma", "box": [0.10, 0.20, 0.73, 0.03], "words": ctc_words},
            {"text": "Fallback line without CTC", "box": [0.10, 0.35, 0.50, 0.03]},
        ],
    }
    jf = work / "inv.jobs.json"
    jf.write_text(json.dumps([job]))
    subprocess.run([str(WRITER), str(jf)], check=True, stdout=subprocess.DEVNULL)

    raw_pdf = pdf.read_bytes().decode("latin-1", errors="ignore")
    bt_count = len(re.findall(r"\bBT\b", raw_pdf))
    et_count = len(re.findall(r"\bET\b", raw_pdf))

    # Drag both lines in PDFKit
    dj = work / "inv.drags.json"
    do = work / "inv.drag-out.json"
    dj.write_text(json.dumps({
        "lines": [
            {"id": "L0", "expected": "Alpha Beta Gamma", "start": [0.10, 0.215], "end": [0.83, 0.215]},
            {"id": "L1", "expected": "Fallback line without CTC", "start": [0.10, 0.365], "end": [0.60, 0.365]},
        ]
    }))
    subprocess.run([str(FUNCTIONAL), "drag", str(dj), str(pdf), str(do)], check=True, stdout=subprocess.DEVNULL)
    drag_res = json.loads(do.read_text())

    # Inspect extracted word boxes via place_functional words
    tj = work / "inv.truth.json"
    wj = work / "inv.words.json"
    tj.write_text(json.dumps({"page": "invented", "words": []}))
    subprocess.run([str(FUNCTIONAL), "words", str(tj), str(pdf), str(wj)], check=True, stdout=subprocess.DEVNULL)
    w_res = json.loads(wj.read_text())
    ext_words = {w["text"]: w["box"] for w in w_res.get("words", [])}
    max_x_err = 0.0
    max_w_err = 0.0
    for cw in ctc_words:
        eb = ext_words.get(cw["text"])
        if eb:
            max_x_err = max(max_x_err, abs(eb[0] - cw["box"][0]))
            max_w_err = max(max_w_err, abs(eb[2] - cw["box"][2]))
        else:
            max_x_err = 1.0

    passed = (bt_count == 2 and et_count == 2 and drag_res["passed"] == 2 and max_x_err <= 0.015)
    return {
        "passed": passed,
        "bt_runs": bt_count,
        "et_runs": et_count,
        "lines_expected": 2,
        "drag_passed": drag_res["passed"],
        "drag_total": drag_res["n"],
        "max_x_err_norm": round(max_x_err, 4),
        "max_w_err_norm": round(max_w_err, 4),
        "fallback_line_passed": any(r["id"] == "L1" and r["pass"] for r in drag_res["lines"]),
    }


def score_truth_ceiling(ps: list[dict], tls: dict, work: Path) -> dict:
    """Test (3): Truth's own lines through word, lab, and ctc writers."""
    out = {}
    groups = sorted({t["group"] for t in ps})
    for grp in groups:
        g_pages = [t for t in ps if t["group"] == grp]
        totals = {w: [0, 0] for w in ("word", "lab", "ctc")}
        for t in g_pages:
            tl = tls[t["page"]]
            scored = [L for L in tl if L["scored"]]
            if not scored:
                continue
            drags = [{"id": L["id"], "expected": " ".join(L["tokens"]), "start": L["start"], "end": L["end"]} for L in scored]
            dj = work / f"ceil_{t['page']}.drags.json"
            dj.write_text(json.dumps({"lines": drags}))
            # Build truth-line jobs from t['lines'] (using word boxes where available, else proportional spans)
            W, H = float(t["width"]), float(t["height"])
            truth_lines_ctc = []
            truth_words_flat = []
            words_by_line: dict = {}
            for w in t.get("words", []):
                words_by_line.setdefault(str(w.get("line")), []).append(w)
            for ln in t.get("lines", []):
                txt = (ln.get("text") or "").strip()
                if not txt:
                    continue
                pts = ln.get("boundary") or ln.get("baseline") or []
                if not pts:
                    continue
                xs = [p[0] / W if p[0] > 1.5 else p[0] for p in pts]
                ys = [p[1] / H if p[1] > 1.5 else p[1] for p in pts]
                x0, x1 = min(xs), max(xs)
                y0, y1 = min(ys), max(ys)
                if y1 - y0 < 0.008:
                    y0 = max(0.0, y0 - 0.012)
                    y1 = min(1.0, y1 + 0.012)
                lbox = [x0, y0, max(0.01, x1 - x0), max(0.01, y1 - y0)]
                ws = [w for w in words_by_line.get(str(ln.get("id")), []) if w.get("box") and len(w["box"]) == 4]
                if ws:
                    lwords = [{"text": w["text"], "box": w["box"]} for w in ws]
                else:
                    toks = txt.split()
                    tot_c = sum(len(tk) + 1 for tk in toks)
                    cur_x = lbox[0]
                    lwords = []
                    for tk in toks:
                        ww = lbox[2] * (len(tk) / max(1, tot_c))
                        lwords.append({"text": tk, "box": [cur_x, lbox[1], max(0.005, ww), lbox[3]]})
                        cur_x += lbox[2] * ((len(tk) + 1) / max(1, tot_c))
                truth_lines_ctc.append({"text": txt, "box": lbox, "words": lwords})
                truth_words_flat.extend(lwords)

            truth_path = place_truth.STORE / f"{P.key(t)}.json"
            hyp_tmp = work / f"ceil_{t['page']}.hyp.json"
            hyp_tmp.write_text(json.dumps({"words": truth_words_flat, "lines": truth_lines_ctc}))
            for w in ("word", "lab", "ctc"):
                pdf = work / f"ceil_{t['page']}.{w}.pdf"
                do = work / f"ceil_{t['page']}.{w}.out.json"
                if w == "word":
                    subprocess.run([str(FUNCTIONAL), "oracle", str(truth_path), str(pdf), "--words", str(hyp_tmp), "--fit", "--no-image"], check=True, stdout=subprocess.DEVNULL)
                else:
                    jf = work / f"ceil_{t['page']}.{w}.jobs.json"
                    job = {"out": str(pdf), "width": t["width"] * PT, "height": t["height"] * PT, "lines": truth_lines_ctc}
                    if w == "ctc":
                        job["mode"] = "ctc"
                    jf.write_text(json.dumps([job]))
                    subprocess.run([str(WRITER), str(jf)], check=True, stdout=subprocess.DEVNULL)
                    jf.unlink()
                subprocess.run([str(FUNCTIONAL), "drag", str(dj), str(pdf), str(do)], check=True, stdout=subprocess.DEVNULL)
                got = json.loads(do.read_text())
                totals[w][0] += got["passed"]
                totals[w][1] += len(scored)
                pdf.unlink()
                do.unlink()
            dj.unlink()
            hyp_tmp.unlink()
        out[grp] = {w: {"passed": v[0], "total": v[1], "pct": round(100.0 * v[0] / max(1, v[1]), 1)} for w, v in totals.items()}
    return out


def main() -> None:
    t0 = time.time()
    work = Path(tempfile.mkdtemp(prefix="ctc_writer_"))
    try:
        print("Test (1): Running invented-page headless proof...", flush=True)
        inv = test_invented_page(work)
        print("  Invented page:", json.dumps(inv), flush=True)
        assert inv["passed"], f"Invented page proof failed: {inv}"

        ps = [t for t in P.pages() if P.keep(t)]
        tls = {t["page"]: HL.truth_lines(t) for t in ps}

        print("Test (3): Scoring truth's own lines ceiling (word, lab, ctc)...", flush=True)
        ceiling = score_truth_ceiling(ps, tls, work)
        print("  Ceiling:", json.dumps(ceiling), flush=True)

        # Test (2) + (4): Score shipped placer (blla.ctc-mccatmus-conf), gutenocr, and ppocrv6
        hyp_root = HL.CACHE / "hyp"
        target_dirs = []
        for d in sorted(hyp_root.iterdir()):
            if not d.is_dir():
                continue
            parts = d.name.split(".", 2)
            if len(parts) != 3:
                continue
            det, method, route = parts
            if route not in ("truth", "qwen3.6-27b"):
                continue
            if (det == "blla" and method == "ctc-mccatmus-conf") or (det.startswith("gutenocr") and "ctc" in method) or (det == "ppocrv6" and method == "ctc-mccatmus-conf"):
                target_dirs.append(d)

        print(f"Test (2): Scoring {len(target_dirs)} hypothesis sets across word/lab/ctc...", flush=True)
        exps = {(t["page"], r): HL.expected(t, r, tls[t["page"]]) for t in ps for r in ("truth", "qwen3.6-27b")}
        all_rows = []
        for d in target_dirs:
            route = d.name.split(".", 2)[2]
            for t in ps:
                if (d / f"{P.key(t)}.json").exists() and exps.get((t["page"], route)) is not None:
                    all_rows.extend(HL.score_one(t, d, tls[t["page"]], exps[(t["page"], route)], work))
            print(f"  Scored {d.name}", flush=True)

        # Test (4): Replay equality check against existing place-hands-lines/rows.jsonl for shipped placer
        replay_checked = 0
        replay_mismatches = 0
        if HL.ROWS.exists():
            stored = {}
            for line in HL.ROWS.read_text().splitlines():
                if not line.strip():
                    continue
                r = json.loads(line)
                if r["detector"] == "blla" and r["method"] == "ctc-mccatmus-conf" and r["writer"] in ("word", "lab"):
                    stored[(r["page"], r["reading"], r["writer"])] = r["passed"]
            for r in all_rows:
                if r["detector"] == "blla" and r["method"] == "ctc-mccatmus-conf" and r["writer"] in ("word", "lab"):
                    key_r = (r["page"], r["reading"], r["writer"])
                    if key_r in stored:
                        replay_checked += 1
                        if stored[key_r] != r["passed"]:
                            replay_mismatches += 1

        # Build summary table
        table = []
        combos = sorted({(r["group"], r["detector"], r["method"], r["reading"]) for r in all_rows})
        for grp, det, method, reading in combos:
            sub = [r for r in all_rows if r["group"] == grp and r["detector"] == det and r["method"] == method and r["reading"] == reading]
            by_w = {w: {r["page"]: r for r in sub if r["writer"] == w} for w in ("word", "lab", "ctc")}
            pages_common = sorted(set(by_w["word"]) & set(by_w["lab"]) & set(by_w["ctc"]))
            if not pages_common:
                continue
            def pct(w):
                p = sum(by_w[w][pg]["passed"] for pg in pages_common)
                n = sum(by_w[w][pg]["lines"] for pg in pages_common)
                return round(100.0 * p / max(1, n), 1), p, n
            pw, aw, nw = pct("word")
            pl, al, nl = pct("lab")
            pc, ac, nc = pct("ctc")
            d_ctc_lab = boot_delta([(by_w["ctc"][pg]["passed"], by_w["lab"][pg]["passed"], by_w["ctc"][pg]["lines"]) for pg in pages_common])
            d_ctc_word = boot_delta([(by_w["ctc"][pg]["passed"], by_w["word"][pg]["passed"], by_w["ctc"][pg]["lines"]) for pg in pages_common])
            table.append({
                "group": grp, "detector": det, "method": method, "reading": reading, "pages": len(pages_common), "lines": nc,
                "word_pct": pw, "lab_pct": pl, "ctc_pct": pc,
                "ctc_minus_lab": d_ctc_lab, "ctc_minus_word": d_ctc_word,
            })

        res = {
            "elapsed_s": round(time.time() - t0, 1),
            "test1_invented_page": inv,
            "test3_truth_ceiling": ceiling,
            "test4_replay": {"checked": replay_checked, "mismatches": replay_mismatches},
            "test2_table": table,
        }
        (RESULTS / "place-line-ctc-writer.json").write_text(json.dumps(res, indent=2) + "\n")

        md = [
            "# Third Hand-Layer Writer: One Run per Line, Words at CTC Positions (`W46.place-line-ctc-writer`)",
            "",
            "Evaluates the `ctc` writer added to `place_geom_writer.swift` and `place_hands_lines.WRITERS` (`('word', 'lab', 'ctc')`): one PDF `BT ... ET` text object per line, placing each word at its CTC horizontal span via `Tm` + `Tz` (degrading cleanly to a single fitted line run when per-word CTC boxes are absent).",
            "",
            "## Test (1) — Invented-page headless proof",
            "",
            f"- **PASS:** `{inv['passed']}` (`BT` runs = `{inv['bt_runs']}` for `{inv['lines_expected']}` lines, PDFKit drag pass = `{inv['drag_passed']}/{inv['drag_total']}`, max normalized X error = `{inv['max_x_err_norm']}`, fallback line without CTC boxes passed = `{inv['fallback_line_passed']}`).",
            "",
            "## Test (2) — Three-writer line-pass table (paired page bootstrap, 2,000 draws, seed 46)",
            "",
            "| collection | detector | method | reading | pages | lines | `word` | `lab` | **`ctc`** | Δ (`ctc − lab`, 95% CI) | Δ (`ctc − word`, 95% CI) |",
            "|---|---|---|---|---:|---:|---:|---:|---:|---|---|",
        ]
        for row in table:
            dl = row["ctc_minus_lab"]
            dw = row["ctc_minus_word"]
            md.append(
                f"| {row['group']} | `{row['detector']}` | `{row['method']}` | `{row['reading']}` | {row['pages']} | {row['lines']} "
                f"| {row['word_pct']:.1f}% | {row['lab_pct']:.1f}% | **{row['ctc_pct']:.1f}%** "
                f"| {dl['delta']:+.2f} ({dl['lo']:+.2f} to {dl['hi']:+.2f}) "
                f"| {dw['delta']:+.2f} ({dw['lo']:+.2f} to {dw['hi']:+.2f}) |"
            )

        md += [
            "",
            "## Test (3) — Truth's own lines ceiling",
            "",
            "| collection | `word` | `lab` | **`ctc`** |",
            "|---|---:|---:|---:|",
        ]
        for grp in sorted(ceiling.keys()):
            c = ceiling[grp]
            md.append(f"| {grp} | {c['word']['pct']:.1f}% ({c['word']['passed']}/{c['word']['total']}) | {c['lab']['pct']:.1f}% ({c['lab']['passed']}/{c['lab']['total']}) | **{c['ctc']['pct']:.1f}% ({c['ctc']['passed']}/{c['ctc']['total']})** |")

        md += [
            "",
            "## Test (4) — Shipped placer replay check",
            "",
            f"- Checked **{replay_checked}** stored `(word, lab)` rows for `blla.ctc-mccatmus-conf`: **{replay_mismatches}** mismatches.",
            "",
            "## Measurement card",
            "",
            "- **Truth.** Frozen handwriting placement truth (`place_truth`, owner's hands + Bentham), unchanged.",
            "- **Selection.** Every kept page in `place_hands` for shipped `blla.ctc-mccatmus-conf`, cached `gutenocr`, and `ppocrv6` on `truth` and `qwen3.6-27b`.",
            "- **Comparison.** Identical truth, drags, and `place_functional` PDFKit drag scorer across `word`, `lab`, and `ctc` writers; paired page bootstrap (2,000 draws, seed 46).",
            "- **Scope.** Mac-local, `$0`, zero new model inference; pick changes only if `ctc` resolves ahead of `lab` on owner's hands without a resolved loss on Bentham.",
            "",
        ]
        (RESULTS / "place-line-ctc-writer.md").write_text("\n".join(md))
        print(f"DONE in {res['elapsed_s']}s -> {RESULTS / 'place-line-ctc-writer.md'}", flush=True)
    finally:
        import shutil
        shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
