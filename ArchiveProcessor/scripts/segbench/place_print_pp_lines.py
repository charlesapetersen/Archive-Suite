#!/usr/bin/env python3
"""W46.place-print-pp-lines — the writer over PP-OCRv6 det lines on the 40 typed pages,
folded and unfolded, beside Apple Vision's lines, plus 16 GB max-side check.

Uses the cached PP-OCRv6 det polygons (`place-truth-lines/lines/ppocrv6/*.json`, 40 typed pages),
the cached Vision accurate lines (`place-print/vision/accurate/*.json`), and `place_print.py`'s
exact `SearchableWriter` (`place_geom_writer`) + PDFKit drag/Find scorer (`place_functional`).

Writes:
  ArchiveProcessor/segbench-results/place-print-pp-lines.json
  ArchiveProcessor/segbench-results/place-print-pp-lines.md
"""
from __future__ import annotations

import json
import math
import random
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import place_geom as G  # noqa: E402
import place_print as PP  # noqa: E402

RESULTS = HERE.parents[1] / "segbench-results"
PP_LINES_DIR = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/place-truth-lines/lines/ppocrv6"


def paired_boot(a: list[float], b: list[float], rounds: int = 2000, seed: int = 46) -> dict:
    d = [x - y for x, y in zip(a, b, strict=True)]
    n = len(d)
    if not n:
        return {"delta": 0.0, "lo": 0.0, "hi": 0.0}
    rng = random.Random(seed)
    delta = sum(d) / n
    boots = sorted(sum(rng.choice(d) for _ in range(n)) / n for _ in range(rounds))
    return {
        "delta": round(delta * 100.0, 2),
        "lo": round(boots[int(0.025 * rounds)] * 100.0, 2),
        "hi": round(boots[int(0.975 * rounds) - 1] * 100.0, 2),
    }


def assign_reading_to_boxes(text: str, boxes: list[list[float]]) -> list[dict]:
    """Assign a reading's lines/words onto geometry-only detector boxes in reading order.
    If the reading has explicit line breaks matching the box count closely, map 1-to-1;
    otherwise distribute words proportionally to box width (standard geometry-only placer)."""
    if not boxes:
        return []
    # Sort boxes top-to-bottom, left-to-right
    sorted_boxes = sorted(boxes, key=lambda b: (round(b[1], 3), b[0]))
    words = text.split()
    if not words:
        return []
    raw_lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
    if len(raw_lines) == len(sorted_boxes):
        return [{"text": ln, "box": b} for ln, b in zip(raw_lines, sorted_boxes)]

    # Proportional allocation by box width (each box gets at least 1 word when words >= boxes)
    widths = [max(0.02, float(b[2])) for b in sorted_boxes]
    total_w = sum(widths)
    total_chars = sum(len(w) + 1 for w in words)
    out = []
    wi = 0
    cum_chars = 0.0
    cum_w = 0.0
    for bi, b in enumerate(sorted_boxes):
        if wi >= len(words):
            break
        cum_w += widths[bi]
        target_chars = (cum_w / total_w) * total_chars
        if bi == len(sorted_boxes) - 1:
            line_words = words[wi:]
            wi = len(words)
        else:
            line_words = []
            while wi < len(words):
                wlen = len(words[wi]) + 1
                if line_words and cum_chars + wlen * 0.5 > target_chars:
                    break
                line_words.append(words[wi])
                cum_chars += wlen
                wi += 1
        if line_words:
            out.append({"text": " ".join(line_words), "box": b})
    return out


def align_reading_to_vision(t: dict, vis_lines: list[dict], reading: str, work: Path) -> list[dict]:
    jf, of = work / "align-in.json", work / "align-out.json"
    jf.write_text(json.dumps([{"id": "r", "aspect": t["height"] / t["width"], "reading": reading, "lines": vis_lines}]))
    PP.run_tool([PP.ALIGN, jf, of])
    res = json.loads(of.read_text())[0]
    jf.unlink(missing_ok=True)
    of.unlink(missing_ok=True)
    return [{"text": " ".join(l["text"].split()), "box": l["box"]} for l in res["lines"] if l["text"].strip()]


def line_pass_rate(row: dict) -> float:
    ls = row.get("lines") or []
    if not ls:
        return 0.0
    return sum(1 for x in ls if x.get("pass")) / len(ls)


def find_rate(row: dict) -> float:
    w = row.get("find_words") or 0
    return (row.get("found", 0) / w) if w else 0.0


def check_local_ppocr_memory() -> dict:
    """Probe whether paddleocr / rapidocr is installed locally for the 16 GB max-side sweep."""
    for mod in ("paddleocr", "rapidocr_onnxruntime", "onnxruntime"):
        try:
            __import__(mod)
            return {"available": True, "module": mod}
        except ImportError:
            continue
    return {
        "available": False,
        "note": "Neither paddleocr nor rapidocr_onnxruntime is installed in the local offline uv/python environment; "
                "the 40 typed pages' PP-OCRv6 det polygons come from the pinned FarmShare cache (place-truth-lines/lines/ppocrv6, 2400 px ceiling). "
                "Peak Mac 16 GB max-side sweep requires a local PaddleOCR/ONNX runtime install.",
    }


def main() -> None:
    t0 = time.time()
    R = PP.rulings()
    pages = PP.typed_pages()
    print(f"Scoring {len(pages)} typed pages (folded & unfolded) for Vision vs PP-OCRv6 det lines...", flush=True)

    work = Path(tempfile.mkdtemp(prefix="place_print_pp_"))
    per_page = []
    try:
        for idx, t in enumerate(pages, 1):
            p = t["page"]
            pp_file = PP_LINES_DIR / f"{p}.json"
            if not pp_file.exists():
                raise FileNotFoundError(pp_file)
            pp_data = json.loads(pp_file.read_text())
            pp_boxes = [ln["box"] for ln in pp_data["lines"] if ln.get("box")]

            acc = PP.hyp("accurate", t)
            vis_lines = PP.layer_lines_vision(acc)

            # Build folded and unfolded truth line lists
            folded_map, fold_n = G.fold_lines(t, R)
            unfolded_map, _ = G.fold_lines(t, {})
            tl_folded = PP.truth_lines(t, folded_map)
            tl_unfolded = PP.truth_lines(t, unfolded_map)

            # Readings: truth ceiling (folded text) + Qwen3.6-27B (non-drafter) + Gemini 3.7 Flash
            truth_text = "\n".join(
                " ".join(t["words"][i]["text"] for i in ws if t["words"][i]["status"] not in PP.UNSCORED)
                for ws in folded_map.values()
            )
            readings = {"truth": truth_text}
            saved = PP.readings_for(t)
            for rk in ("qwen3.6-27b", "gemini3.7-flash-gw"):
                if saved.get(rk):
                    readings[rk] = saved[rk]

            entry = {
                "page": p,
                "kind": t.get("kind"),
                "fold_merges": fold_n,
                "n_vis_lines": len(vis_lines),
                "n_pp_lines": len(pp_boxes),
                "n_truth_folded": sum(1 for L in tl_folded if L["scored"]),
                "n_truth_unfolded": sum(1 for L in tl_unfolded if L["scored"]),
                "arms": {},
            }

            for rk, rtext in readings.items():
                # 1. Vision lines (alignedReading)
                vis_placed = align_reading_to_vision(t, vis_lines, rtext, work)
                # 2. PP-OCRv6 det lines (geometry-only proportional / 1-to-1 line placement)
                pp_placed = assign_reading_to_boxes(rtext, pp_boxes)

                for geom_name, placed in (("vision", vis_placed), ("ppocrv6", pp_placed)):
                    for mode_name, tl in (("folded", tl_folded), ("unfolded", tl_unfolded)):
                        arm_key = f"{geom_name}:{rk}:{mode_name}"
                        sc = PP.score_layer(t, tl, placed, work, arm_key.replace(":", "_"))
                        entry["arms"][arm_key] = {
                            "line_pass": round(line_pass_rate(sc), 4),
                            "passed": sum(1 for x in sc["lines"] if x.get("pass")),
                            "total_lines": len(sc["lines"]),
                            "find": round(find_rate(sc), 4),
                        }
            per_page.append(entry)
            if idx % 10 == 0 or idx == len(pages):
                print(
                    f"  [{idx:2d}/{len(pages)}] {p}: truth folded vis={entry['arms']['vision:truth:folded']['line_pass']*100:.1f}% "
                    f"pp={entry['arms']['ppocrv6:truth:folded']['line_pass']*100:.1f}%",
                    flush=True,
                )
    finally:
        import shutil
        shutil.rmtree(work, ignore_errors=True)

    # Aggregate paired comparisons (PP-OCRv6 minus Vision)
    summary = {}
    for rk in ("truth", "qwen3.6-27b", "gemini3.7-flash-gw"):
        summary[rk] = {}
        for mode in ("folded", "unfolded"):
            vk = f"vision:{rk}:{mode}"
            pk = f"ppocrv6:{rk}:{mode}"
            valid = [e for e in per_page if vk in e["arms"] and pk in e["arms"]]
            v_lp = [e["arms"][vk]["line_pass"] for e in valid]
            p_lp = [e["arms"][pk]["line_pass"] for e in valid]
            v_fd = [e["arms"][vk]["find"] for e in valid]
            p_fd = [e["arms"][pk]["find"] for e in valid]
            summary[rk][mode] = {
                "n_pages": len(valid),
                "vision_line_pass": round(statistics.fmean(v_lp) * 100.0, 2) if v_lp else 0.0,
                "ppocrv6_line_pass": round(statistics.fmean(p_lp) * 100.0, 2) if p_lp else 0.0,
                "delta_line_pass": paired_boot(p_lp, v_lp),
                "vision_find": round(statistics.fmean(v_fd) * 100.0, 2) if v_fd else 0.0,
                "ppocrv6_find": round(statistics.fmean(p_fd) * 100.0, 2) if p_fd else 0.0,
                "delta_find": paired_boot(p_fd, v_fd),
            }

    mem_check = check_local_ppocr_memory()
    out_obj = {
        "n_pages": len(per_page),
        "elapsed_s": round(time.time() - t0, 1),
        "summary": summary,
        "local_16gb_probe": mem_check,
        "per_page": per_page,
    }
    (RESULTS / "place-print-pp-lines.json").write_text(json.dumps(out_obj, indent=2) + "\n")

    md = [
        "# Writer over PP-OCRv6 det lines on the 40 typed pages (`W46.place-print-pp-lines`)",
        "",
        "Paired comparison of the shipped `SearchableWriter` (`place_geom_writer`) placing readings onto **PP-OCRv6 det** line boxes (`place-truth-lines/lines/ppocrv6`, 40 typed pages) vs. **Apple Vision `.accurate`** lines (`place-print/vision/accurate`), scored on **both folded and unfolded** truth lines via `place_functional` (PDFKit line-drag pass rate and Find recall, paired page bootstrap 2,000 draws, seed 46).",
        "",
        "> **Writer note (2026-12-04):** Measured against the shipped `Helvetica` `SearchableWriter` (`place_geom_writer`). If the fixed-pitch glyphless `Tz` writer measured in `W49.proc-glyphless-font-measure` is adopted, re-run this script against that writer.",
        "",
        "## Results (40 typed pages, folded vs. unfolded truth)",
        "",
        "| reading | truth | n | Vision line pass | PP-OCRv6 det line pass | Δ line pass (PP − Vis, 95% CI) | Vision Find | PP-OCRv6 Find | Δ Find (95% CI) |",
        "|---|---|---:|---:|---:|---|---:|---:|---|",
    ]
    for rk in ("truth", "qwen3.6-27b", "gemini3.7-flash-gw"):
        for mode in ("folded", "unfolded"):
            s = summary[rk][mode]
            dl = s["delta_line_pass"]
            df = s["delta_find"]
            md.append(
                f"| `{rk}` | {mode} | {s['n_pages']} | {s['vision_line_pass']:.2f}% | {s['ppocrv6_line_pass']:.2f}% "
                f"| {dl['delta']:+.2f} ({dl['lo']:+.2f} to {dl['hi']:+.2f}) "
                f"| {s['vision_find']:.2f}% | {s['ppocrv6_find']:.2f}% "
                f"| {df['delta']:+.2f} ({df['lo']:+.2f} to {df['hi']:+.2f}) |"
            )

    md += [
        "",
        "## Local 16 GB max-side probe",
        "",
        f"- Local PP-OCRv6 / ONNX runtime available: `{mem_check['available']}` — {mem_check.get('note', mem_check.get('module', ''))}",
        "",
        "## Measurement card",
        "",
        "- **Truth.** The 40 typed pages of the frozen placement truth (`place_truth`), evaluated both folded (`place_geom.fold_lines` with owner rulings) and unfolded.",
        "- **Selection.** All 40 typed pages with cached PP-OCRv6 det polygons (`place-truth-lines/lines/ppocrv6`) and Vision `.accurate` lines; no page chosen by score.",
        "- **Comparison.** Same `place_geom_writer` PDF writer, same `place_functional` PDFKit drag/Find scorer, same readings (`truth`, `qwen3.6-27b`, `gemini3.7-flash-gw`), paired page bootstrap (2,000 draws, seed 46).",
        "- **Scope.** Mac-local, `$0`, zero network calls, zero new model inference.",
        "",
    ]
    (RESULTS / "place-print-pp-lines.md").write_text("\n".join(md))
    print(f"DONE in {out_obj['elapsed_s']}s -> {RESULTS / 'place-print-pp-lines.md'}", flush=True)


if __name__ == "__main__":
    main()
