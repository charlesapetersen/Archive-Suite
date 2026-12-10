#!/usr/bin/env python3
"""W52.proc-note-link-def-and-router: choose the fresh untouched books for the final check.

Selection never looks at a matcher, Vision or VLM output and never at a reference: it ranks the scouted
candidates of each stratum by `sha256(seed:work_key)` (the scout's note-style and layout labels came from
contact sheets made for stratum choice in W52.proc-note-link-vlm-localize) and takes the first books under the
page cap, skipping every work an earlier panel used. Disjointness against the training, validation,
diagnostic and reserved pools is then proven by `note_link_fresh_ref_builder.py verify-disjoint`.

Usage: note_link_def_router_panel.py select --out PANEL.json [--seed S] [--min-pages N] [--max-pages N]
The panel holds work keys and metadata only; it stays in the private cache.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

PRIOR = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-vlm-localize"
SCOUT = PRIOR / "scout-classified.json"
SEALED = PRIOR / "sealed-fresh-ref/sealed_fresh_panel_refs.json"
# (stratum label used in the report, scout note styles, scout layouts, books)
QUOTAS = (
    ("numeric_footnotes", {"numeric_footnotes"}, {"1col"}, 2),
    ("2col_2up_footnotes", {"numeric_footnotes", "symbol_footnotes"}, {"2col", "2up"}, 1),
    ("symbol_footnotes", {"symbol_footnotes"}, {"1col"}, 1),
    ("backmatter_endnotes", {"backmatter_endnotes"}, {"1col"}, 1),
    ("backmatter_2up", {"backmatter_endnotes"}, {"2up", "2col"}, 1),
    ("mixed_notes", {"mixed_notes"}, {"1col", "2up", "2col"}, 1),
    ("no_notes_control", {"no_notes_control"}, {"1col", "2col", "2up"}, 1),
)


def rank(seed: str, key: str) -> str:
    return hashlib.sha256(f"{seed}:{key}".encode()).hexdigest()


def select(scout: list[dict], used: set[str], *, seed: str, max_pages: int, min_pages: int) -> list[dict]:
    chosen: list[dict] = []
    taken = set(used)
    for stratum, styles, layouts, count in QUOTAS:
        pool = [x for x in scout if x.get("ok") and x["key"] not in taken
                and x["cls"].get("note_style") in styles and x["cls"].get("layout") in layouts
                and min_pages <= int(x["meta"].get("pages") or 0) <= max_pages]
        for x in sorted(pool, key=lambda x: rank(seed, x["key"]))[:count]:
            chosen.append({"work_key": x["key"], "stratum": stratum, "layout": x["cls"]["layout"],
                           "pdf_pages": int(x["meta"]["pages"]), "bucket": x["meta"].get("bucket"),
                           "kind": x["meta"].get("kind"), "year": x["meta"].get("year")})
            taken.add(x["key"])
    return chosen


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("select")
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--seed", default="w52-def-router-final-v1")
    p.add_argument("--max-pages", type=int, default=450)
    p.add_argument("--min-pages", type=int, default=30, help="whole-book note structure needs more than an offprint")
    args = ap.parse_args(argv)
    used = {w["work_key"] for w in json.loads(SEALED.read_text())["works"]}
    works = select(json.loads(SCOUT.read_text()), used, seed=args.seed, max_pages=args.max_pages,
                   min_pages=args.min_pages)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps({"seed": args.seed, "max_pages": args.max_pages, "min_pages": args.min_pages,
                                    "excluded_sealed": sorted(used),
                                    "works": works}, indent=1) + "\n")
    for w in works:
        print(f"{w['stratum']:20s} {w['layout']:4s} pages={w['pdf_pages']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
