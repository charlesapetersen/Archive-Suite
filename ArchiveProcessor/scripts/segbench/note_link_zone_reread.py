#!/usr/bin/env python3
"""W52.proc-note-link-def-and-router: does a 300-DPI re-read of the footnote zone recover note numbers?

Apple Vision's whole-page read dropped or garbled most leading footnote numbers on two diagnostic books
(fresh-sym-2: worn superscripts read as "#"; fresh-2up-1: "6" for 26). This re-reads the lower part of each
scored page (`--zone-top`, full width) with the same Vision reader on a 300-DPI crop (`note_link_strip crop`),
replaces the page's zone lines with the crop's, and measures
  * note-start label recall: references whose note's first line, as read, starts with the reference label;
  * exact links after replaying the current matcher on the frozen VLM evidence with the re-read zone.
The scored-page list selects the crops (as the Vision-strip arm did); labels are used only for scoring.
DIAGNOSTIC books only. Usage: note_link_zone_reread.py --books fresh-sym-2,fresh-2up-1 [--zone-top 0.55]
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import note_link_def_router_replay as harness  # noqa: E402
import note_link_exact_replay as exact_replay  # noqa: E402
import note_link_strip_compare as strip_compare  # noqa: E402
from note_link_vlm_pilot import build_replay_bin  # noqa: E402

STRIP_BIN = harness.EVAL / "bins/strip-bin/note_link_strip"
START = re.compile(r"^\s*([1-9][0-9]{0,2}|[*†‡§])(?:[.):]|\s)")


def to_norm(box_pdf, t):
    """PDF-point xyxy -> scan-normalized xyxy for an axis-aligned transform (a, 0, 0, d, tx, ty)."""
    a, b, c, d, tx, ty = t
    xs = sorted(((box_pdf[0] - tx) / a, (box_pdf[2] - tx) / a))
    ys = sorted(((box_pdf[1] - ty) / d, (box_pdf[3] - ty) / d))
    return [xs[0], ys[0], xs[1], ys[1]]


def starts_with_label(lines, note_norm, label):
    """Is there a read line at the note's first line whose text begins with this label?"""
    x0, y0, x1, y1 = note_norm
    h = max(y1 - y0, 0.006)
    for line in lines:
        b = line["box"]
        if abs(b["y"] - y0) <= h and b["x"] <= x0 + 0.03 and b["x"] + b["w"] >= x0:
            m = START.match(line["text"])
            if m and m.group(1) == label:
                return True
    return False


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--books", default="fresh-sym-2,fresh-2up-1")
    ap.add_argument("--zone-top", type=float, default=0.55)
    ap.add_argument("--out", type=Path, default=harness.CACHE / "zone-reread.json")
    args = ap.parse_args(argv)
    wanted = set(args.books.split(","))
    panel = json.loads(harness.PANEL.read_text())
    binary = build_replay_bin(harness.CACHE)
    rows = []
    for w in panel["works"]:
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
                 "image": False, "ocr": True} for i, p in enumerate(scored)]
        folder = harness.CACHE / "zone" / key
        if folder.exists():
            shutil.rmtree(folder)
        strips = strip_compare.run_strip(STRIP_BIN, "crop", pdf_path, folder, jobs)
        reread = {}
        for strip in strips:
            lines = []
            for line in strip["lines"]:
                x0, y0, x1, y1 = strip_compare.strip_to_evidence(
                    strip_compare.xyxy(line["box"]), strip, strip_compare.PAGE)
                lines.append({"text": line["text"], "box": {"x": x0, "y": y0, "w": x1 - x0, "h": y1 - y0}})
            reread[strip["page"]] = lines
        merged_pages = []
        for p in evidence["pages"]:
            if p["index"] in reread:
                kept = [l for l in p["lines"] if l["box"]["y"] + l["box"]["h"] / 2 < args.zone_top]
                p = dict(p, lines=sorted(kept + reread[p["index"]], key=lambda l: (l["box"]["y"], l["box"]["x"])))
            merged_pages.append(p)
        merged = {"pages": merged_pages, "unread": evidence["unread"]}
        recall = {"whole_page": 0, "zone_reread": 0, "same_page_refs": 0}
        for r in reference["references"]:
            if r["target"] != r["page"] or r["page"] not in reread:
                continue
            recall["same_page_refs"] += 1
            note = to_norm(r["note"], pages[r["page"]]["transform"])
            recall["whole_page"] += starts_with_label(pages[r["page"]]["lines"], note, r["label"])
            recall["zone_reread"] += starts_with_label(reread[r["page"]], note, r["label"])
        pdf = exact_replay.PDF(pdf_path)
        out = {}
        for arm, ev in (("v2", evidence), ("v2_zone_reread", merged)):
            scratch = harness.CACHE / "replay" / f"{key}_{arm}_zone"
            if scratch.exists():
                shutil.rmtree(scratch)
            rep = exact_replay.replay(binary, ev, scratch, pdf, reference, preserved=(), strict_box=True, reopen=True)
            out[arm] = {k: rep["counts"].get(k, 0) for k in ("exact", "wrong", "duplicates", "scored_emitted")}
            out[arm]["exact_refs"] = sorted(rep["exact"])
        lost = len(set(out["v2"]["exact_refs"]) - set(out["v2_zone_reread"]["exact_refs"]))
        crop_ms = round(sum(s["elapsed_ms"] for s in strips))
        row = {"book": harness.ANON[key], "crops": len(strips), "crop_ms": crop_ms, "note_start_label_recall": recall,
               "v2": out["v2"], "v2_zone_reread": out["v2_zone_reread"], "lost": lost}
        rows.append(row)
        print(f"{row['book']}: crops={len(strips)} ({crop_ms} ms) note-start label recall "
              f"{recall['whole_page']}/{recall['same_page_refs']} -> {recall['zone_reread']}/{recall['same_page_refs']}; "
              f"exact {out['v2']['exact']} -> {out['v2_zone_reread']['exact']} "
              f"(wrong {out['v2']['wrong']} -> {out['v2_zone_reread']['wrong']}, lost {lost})", flush=True)
    args.out.write_text(json.dumps({"zone_top": args.zone_top, "rows": [
        {k: v for k, v in r.items()} for r in rows]}, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
