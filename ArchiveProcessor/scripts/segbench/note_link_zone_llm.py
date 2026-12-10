#!/usr/bin/env python3
"""W52.proc-note-link-def-and-router: can a stronger reader recover the footnote numbers Vision lost?

Apple Vision, whole page or on a 300-DPI crop, reads almost none of the leading footnote numbers on two
diagnostic books (`note_link_zone_reread.py`). This asks a stronger reader — Claude through `claude -p` on the
owner's subscription ($0, Read tool only, API keys stripped; the Processor's Local Agent route) — for the
printed number and first-line box of every footnote that begins in the lower-page crop. Each number it
returns repairs the Vision line at that place when Vision's text lacks a readable label (the Vision geometry
is kept). Measured: note-start label recall and exact links after replaying the current matcher on the frozen
VLM evidence. The scored-page list selects the crops; references are used only for scoring. DIAGNOSTIC.

Usage: note_link_zone_llm.py [--books fresh-sym-2,fresh-2up-1] [--model claude-sonnet-5-5] [--workers 4]
"""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import note_link_def_router_replay as harness  # noqa: E402
import note_link_exact_replay as exact_replay  # noqa: E402
import note_link_strip_compare as strip_compare  # noqa: E402
from note_link_vlm_pilot import build_replay_bin  # noqa: E402
from note_link_zone_reread import START, STRIP_BIN, starts_with_label, to_norm  # noqa: E402

CLAUDE = shutil.which("claude") or "/opt/homebrew/bin/claude"
PROMPT = (
    "Open the image file {png} with your Read tool. It is the lower part of one scanned printed book page "
    "({w} x {h} pixels), where footnotes are printed; a 2-up scan shows two book pages side by side.\n"
    "For EVERY footnote whose first line begins inside this image, report the note number or symbol printed "
    "at its start (it may be a small raised digit, worn or faint) and the pixel box of that first line.\n"
    "Do not report continuation lines, running text above the footnotes, or page numbers.\n"
    'Reply with ONLY a JSON array: [{{"label": "26", "first_line_box": [x0, y0, x1, y1]}}, ...] using image '
    "pixel coordinates (origin top-left). Use [] if no footnote begins here."
)


def ask(png: Path, size: tuple[int, int], model: str) -> list[dict]:
    env = {k: v for k, v in os.environ.items() if k not in harness_strip()}
    cmd = [CLAUDE, "-p", "--model", model, "--output-format", "text", "--allowedTools", "Read",
           "--disallowedTools", "Bash,Edit,Write,WebFetch,WebSearch", "--add-dir", str(png.parent)]
    for _ in range(3):
        proc = subprocess.run(cmd, input=PROMPT.format(png=png, w=size[0], h=size[1]), cwd=str(png.parent),
                              env=env, capture_output=True, text=True, timeout=300)
        text = proc.stdout.strip()
        m = re.search(r"\[.*\]", text, re.S)
        if proc.returncode == 0 and m:
            try:
                rows = json.loads(m.group(0))
                return [r for r in rows if isinstance(r, dict) and len(r.get("first_line_box") or []) == 4]
            except ValueError:
                pass
    return []


def harness_strip() -> set[str]:
    return {"OPENAI_API_KEY", "ANTHROPIC_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY", "OPENROUTER_API_KEY", "HF_TOKEN"}


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--books", default="fresh-sym-2,fresh-2up-1")
    ap.add_argument("--zone-top", type=float, default=0.55)
    ap.add_argument("--model", default="claude-sonnet-5-5")
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--out", type=Path, default=harness.CACHE / "zone-llm.json")
    args = ap.parse_args(argv)
    wanted = set(args.books.split(","))
    binary = build_replay_bin(harness.CACHE)
    rows = []
    for w in json.loads(harness.PANEL.read_text())["works"]:
        key = w["work_key"]
        if harness.ANON[key] not in wanted:
            continue
        ref_raw = Path(w["reference_path"]).read_bytes()
        if hashlib.sha256(ref_raw).hexdigest() != w["reference_sha256"]:
            raise RuntimeError(f"{key}: frozen reference changed")
        reference = json.loads(ref_raw)
        pdf_path = harness.resolve_pdf(key, w["pdf_sha256"])
        evidence = json.loads((harness.EVAL / f"scratch/v2_{key}/v2_single_pass/evidence.json").read_text())
        pages = {p["index"]: p for p in evidence["pages"]}
        scored = sorted(set(reference["scored_pages"]) & set(pages))
        jobs = [{"id": i, "page": p, "box": {"x": 0.0, "y": args.zone_top, "w": 1.0, "h": 1.0 - args.zone_top},
                 "image": True, "ocr": False} for i, p in enumerate(scored)]
        folder = harness.CACHE / "zone-llm" / key
        if folder.exists():
            shutil.rmtree(folder)
        strips = strip_compare.run_strip(STRIP_BIN, "crop", pdf_path, folder, jobs)
        cache = harness.CACHE / "zone-llm-replies" / f"{key}_{args.model}.json"
        if cache.is_file():
            replies = json.loads(cache.read_text())
        else:
            with ThreadPoolExecutor(max_workers=args.workers) as pool:
                replies = list(pool.map(lambda s: ask(folder / f"strip-{s['id']}.png", (s["width"], s["height"]),
                                                      args.model), strips))
            cache.parent.mkdir(parents=True, exist_ok=True)
            cache.write_text(json.dumps(replies))
        starts = {}
        for strip, reply in zip(strips, replies):
            found = []
            for r in reply:
                label = str(r.get("label", "")).strip()
                try:
                    bx = [float(v) for v in r["first_line_box"]]
                except (TypeError, ValueError):
                    continue
                local = [bx[0] / strip["width"], bx[1] / strip["height"], bx[2] / strip["width"], bx[3] / strip["height"]]
                found.append((label, strip_compare.strip_to_evidence(local, strip, strip_compare.PAGE)))
            starts[strip["page"]] = found
        repaired_pages, repairs = [], 0
        for p in evidence["pages"]:
            if p["index"] in starts:
                lines = [dict(l) for l in p["lines"]]
                for label, (x0, y0, x1, y1) in starts[p["index"]]:
                    # The Vision line whose top is nearest the reader's first line, within half a line, that
                    # starts where the reader's line starts.
                    best, gap = None, None
                    for line in lines:
                        b = line["box"]
                        if b["y"] + b["h"] / 2 < args.zone_top or abs(b["x"] - x0) > 0.03:
                            continue
                        d = abs(b["y"] - y0)
                        if d <= b["h"] * 0.5 and (gap is None or d < gap):
                            best, gap = line, d
                    if best is not None and not START.match(best["text"]):
                        best["text"] = f"{label} " + re.sub(r"^[^\w(\"'“‘\[]+", "", best["text"]).lstrip()
                        repairs += 1
                p = dict(p, lines=lines)
            repaired_pages.append(p)
        repaired = {"pages": repaired_pages, "unread": evidence["unread"]}
        recall = {"vision": 0, "reader": 0, "same_page_refs": 0}
        for r in reference["references"]:
            if r["target"] != r["page"] or r["page"] not in starts:
                continue
            recall["same_page_refs"] += 1
            note = to_norm(r["note"], pages[r["page"]]["transform"])
            recall["vision"] += starts_with_label(pages[r["page"]]["lines"], note, r["label"])
            h = max(note[3] - note[1], 0.006)
            recall["reader"] += any(lbl == r["label"] and abs(y0 - note[1]) <= h and x0 <= note[0] + 0.03
                                    for lbl, (x0, y0, x1, y1) in starts[r["page"]])
        pdf = exact_replay.PDF(pdf_path)
        out = {}
        for arm, ev in (("v2", evidence), ("v2_reader_labels", repaired)):
            scratch = harness.CACHE / "replay" / f"{key}_{arm}_llm"
            if scratch.exists():
                shutil.rmtree(scratch)
            rep = exact_replay.replay(binary, ev, scratch, pdf, reference, preserved=(), strict_box=True, reopen=True)
            out[arm] = {k: rep["counts"].get(k, 0) for k in ("exact", "wrong", "duplicates", "scored_emitted")}
            out[arm]["exact_refs"] = sorted(rep["exact"])
        lost = len(set(out["v2"]["exact_refs"]) - set(out["v2_reader_labels"]["exact_refs"]))
        row = {"book": harness.ANON[key], "model": args.model, "crops": len(strips), "repairs": repairs,
               "note_start_label_recall": recall, "v2": out["v2"], "v2_reader_labels": out["v2_reader_labels"],
               "lost": lost, "empty_replies": sum(1 for r in replies if not r)}
        rows.append(row)
        print(f"{row['book']}: {args.model} crops={len(strips)} empty={row['empty_replies']} repairs={repairs} "
              f"note-start label recall vision {recall['vision']}/{recall['same_page_refs']} vs reader "
              f"{recall['reader']}/{recall['same_page_refs']}; exact {out['v2']['exact']} -> "
              f"{out['v2_reader_labels']['exact']} (wrong {out['v2']['wrong']} -> {out['v2_reader_labels']['wrong']}, "
              f"lost {lost})", flush=True)
    args.out.write_text(json.dumps({"zone_top": args.zone_top, "rows": rows}, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
