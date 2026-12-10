#!/usr/bin/env python3
"""W52.proc-note-link-def-and-router: replay the CURRENT worktree matcher on cached whole-book evidence.

Reuses the W52.proc-note-link-vlm-localize sealed-panel captures (Apple Vision baseline evidence and the
frozen 4-bit VLM single-pass merged evidence) so a `PrintedNoteLinks.swift` change is scored on both arms
with zero VLM inference. Scoring is `note_link_exact_replay.score(strict_box=True)` after a scratch-PDF
readback, exactly as the sealed run. These 8 books were inspected for tuning, so every number this script
prints on them is DIAGNOSTIC; final figures come from fresh untouched books.

Usage: note_link_def_router_replay.py [--books KEY,...] [--arms baseline,v2] [--out report.json]
Only aggregate counts are printed; evidence, PDFs and references stay in the private cache.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import sqlite3
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import note_link_exact_replay as exact_replay  # noqa: E402
from note_link_vlm_pilot import build_replay_bin  # noqa: E402

PRIOR = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-vlm-localize"
CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-def-and-router"
PANEL = PRIOR / "sealed-fresh-ref/sealed_fresh_panel_refs.json"
EVAL = PRIOR / "sealed-fresh-eval"
ZOTERO_DB = Path.home() / "Zotero/zotero.sqlite"
ZOTERO_STORAGE = Path.home() / "Zotero/storage"
ARMS = {"baseline": "baseline", "v2": "v2_single_pass"}
ANON = {"TGBQ8R69": "fresh-sym-1", "U8TZZ53U": "fresh-sym-2", "EN2ZHR25": "fresh-sym-3",
        "FA43793C": "fresh-bm-1", "QFD5SPQE": "fresh-bm-2", "CRK75EWT": "fresh-bm-3",
        "3RWFMFUU": "fresh-2up-1", "BQ3FE564": "fresh-ctrl-1"}


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def resolve_pdf(work_key: str, want: str) -> Path:
    """Find the Zotero attachment with this SHA-256 (read-only copy of the database)."""
    db = CACHE / "_zotero_ro.sqlite"
    if not db.is_file():
        db.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ZOTERO_DB, db)
    con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    try:
        keys = [work_key] + [r[0] for r in con.execute(
            "SELECT child.key FROM items parent JOIN itemAttachments ia ON ia.parentItemID = parent.itemID "
            "JOIN items child ON child.itemID = ia.itemID WHERE parent.key = ?", (work_key,))]
    finally:
        con.close()
    for key in keys:
        for pdf in sorted((ZOTERO_STORAGE / key).glob("*.pdf")):
            if sha256(pdf) == want:
                return pdf
    raise FileNotFoundError(f"{work_key}: no PDF with sha {want[:12]}")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--books", default="")
    ap.add_argument("--arms", default="baseline,v2")
    ap.add_argument("--out", type=Path)
    ap.add_argument("--details", action="store_true", help="keep per-link outcomes in --out (private)")
    ap.add_argument("--compare", type=Path, help="an earlier --details report: count its exact links now lost")
    args = ap.parse_args(argv)
    panel = json.loads(PANEL.read_text())
    wanted = {b for b in args.books.split(",") if b}
    arms = [a for a in args.arms.split(",") if a]
    binary = build_replay_bin(CACHE)
    before = {}
    if args.compare:
        before = {r["book"]: r for r in json.loads(args.compare.read_text())["rows"]}
    rows = []
    for w in panel["works"]:
        key = w["work_key"]
        if wanted and key not in wanted and ANON[key] not in wanted:
            continue
        ref_raw = Path(w["reference_path"]).read_bytes()
        if hashlib.sha256(ref_raw).hexdigest() != w["reference_sha256"]:
            raise RuntimeError(f"{key}: frozen reference changed")
        reference = json.loads(ref_raw)
        pdf = exact_replay.PDF(resolve_pdf(key, w["pdf_sha256"]))
        row = {"book": ANON[key], "refs": len(reference["references"])}
        exact_sets = {}
        for arm in arms:
            evidence = json.loads((EVAL / f"scratch/v2_{key}/{ARMS[arm]}/evidence.json").read_text())
            scratch = CACHE / "replay" / f"{key}_{arm}"
            if scratch.exists():
                shutil.rmtree(scratch)
            rep = exact_replay.replay(binary, evidence, scratch, pdf, reference, preserved=(),
                                      strict_box=True, reopen=True)
            c = rep["counts"]
            exact_sets[arm] = set(rep["exact"])
            controls = set(reference["scored_pages"]) - {r["page"] for r in reference["references"]}
            ctrl_fp = sum(1 for d in rep["details"] if d["annotation"]["page"] in controls)
            row[arm] = {k: c.get(k, 0) for k in ("exact", "wrong", "duplicates", "scored_emitted",
                                                 "whole_book_emitted", "label_recalled", "center_recalled",
                                                 "source_miss", "wrong_note", "wrong_scan", "source_oversized")}
            row[arm]["control_fp"] = ctrl_fp
            if row["book"] in before and arm in before[row["book"]]:
                row[arm]["lost_vs_compare"] = len(set(before[row["book"]][arm]["exact_refs"]) - set(rep["exact"]))
            if args.details:
                row[arm]["details"] = [{"outcome": d["outcome"], "reference": d["reference"]}
                                       for d in rep["details"]]
                row[arm]["exact_refs"] = sorted(rep["exact"])
        rows.append(row)
        line = f"{row['book']:13s} refs={row['refs']:3d}"
        for arm in arms:
            a = row[arm]
            line += (f" | {arm}: exact={a['exact']:3d} wrong={a['wrong']} dup={a['duplicates']} "
                     f"ctrlFP={a['control_fp']} lost={a.get('lost_vs_compare', '-')} ctr={a['center_recalled']} "
                     f"links={a['whole_book_emitted']}")
        print(line, flush=True)
    total = {arm: {k: sum(r[arm][k] for r in rows) for k in ("exact", "wrong", "duplicates", "scored_emitted",
                                                              "control_fp", "whole_book_emitted")}
             | {"lost_vs_compare": sum(r[arm].get("lost_vs_compare", 0) for r in rows)}
             for arm in arms}
    refs = sum(r["refs"] for r in rows)
    print(f"TOTAL refs={refs} " + " | ".join(f"{a}: {json.dumps(t)}" for a, t in total.items()), flush=True)
    if args.out:
        args.out.write_text(json.dumps({"rows": rows, "total": total, "refs": refs}, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
