#!/usr/bin/env python3
"""W52.proc-note-link-def-and-router: choose the fresh untouched books for the final check.

Selection never looks at a matcher, Vision or VLM output and never at a reference: it ranks the scouted
candidates of each stratum by `sha256(seed:work_key)` and takes the first books under the page cap, skipping
every work that any earlier note-link set used. Excluded, by attachment key, alias, title, DOI or ISBN: the V2
training and validation works, the reserved holdouts, the sealed fresh test, the W49 diagnostic books and every
key in the other note-link registries under `.maintenance/`. (The first selection, 2026-12-10, skipped only the
sealed panel and drew six training or validation books; it was discarded before anything ran on it.)

Two candidate pools: the W52.proc-note-link-vlm-localize scout (its note-style and layout labels came from
contact sheets made for stratum choice), and `scout`, which classifies further Zotero attachments the same way
with Claude Sonnet 5.5 (`claude -p`, the owner's subscription, $0, Read tool only) for the strata the first pool
can no longer fill. Disjointness is then proven by `note_link_fresh_ref_builder.py verify-disjoint`.

Usage: note_link_def_router_panel.py scout --out EXTRA.json [--max-candidates N]
       note_link_def_router_panel.py select --out PANEL.json [--extra EXTRA.json] [--seed S]
The panel and scout files hold work keys and metadata only; they stay in the private cache.
"""
from __future__ import annotations

import argparse
from collections.abc import Sequence
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import note_link_split as nls  # noqa: E402

PRIOR = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-vlm-localize"
ITEM = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-def-and-router"
SCOUT = PRIOR / "scout-classified.json"
SEALED = PRIOR / "sealed-fresh-ref/sealed_fresh_panel_refs.json"
SPLIT_MANIFEST = PRIOR / "v2-pack-gate2-dryrun/split_manifest.json"
MAINT = Path(__file__).resolve().parents[3] / ".maintenance"
PRIMARY_MAINT = Path("/Users/cp1/Claude/Archive Suite/.maintenance")
ZOTERO_DB = ITEM / "_zotero_ro.sqlite"  # read-only copy of the owner's catalog
ZOTERO_STORAGE = Path.home() / "Zotero/storage"
CLAUDE = shutil.which("claude") or "/opt/homebrew/bin/claude"
SCOUT_MODEL = "claude-sonnet-5-5"  # model ceiling (owner, 2026-12-10): below Opus
STYLES = ("numeric_footnotes", "symbol_footnotes", "backmatter_endnotes", "mixed_notes", "no_notes_control",
          "unclear")
# (stratum label used in the report, scout note styles, scout layouts, books)
QUOTAS = (
    ("backmatter_endnotes", "backmatter_endnotes", "1col", 4),
    ("backmatter_2up", "backmatter_endnotes", "2up", 2),
    ("no_notes_control", "no_notes_control", "1col", 1),
)


def rank(seed: str, key: str) -> str:
    return hashlib.sha256(f"{seed}:{key}".encode()).hexdigest()


def _maint() -> Path:
    return MAINT if (MAINT / "zotero-note-link-w52-v2-splits.json").is_file() else PRIMARY_MAINT


def _keys_in(obj, out: set[str]) -> None:
    """Every attachment key or alias anywhere in a registry document."""
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k in ("attachment_key", "work_key") and isinstance(v, str):
                out.add(v)
            elif k in ("attachment_aliases", "other_attachment_keys_for_work",
                       "other_attachment_keys_in_same_work_family", "work_keys") and isinstance(v, list):
                out.update(x for x in v if isinstance(x, str))
            else:
                _keys_in(v, out)
    elif isinstance(obj, list):
        for v in obj:
            _keys_in(v, out)


def exclusions(library: nls.Library | None, extra_manifests: Sequence[Path] = ()) -> tuple[set[str], set]:
    """(keys, bibliographic identities) of every work an earlier note-link set used."""
    maint = _maint()
    keys: set[str] = set()
    for path in [*sorted(maint.glob("zotero-*note*.json")), *extra_manifests]:
        _keys_in(json.loads(path.read_text()), keys)
    _keys_in(json.loads(SPLIT_MANIFEST.read_text())["splits"], keys)
    _keys_in(json.loads(SEALED.read_text()), keys)
    idents: set = set()
    splits = json.loads((maint / "zotero-note-link-w52-v2-splits.json").read_text())
    for w in splits["train_works"] + splits["val_works"]:
        idents |= nls.identities(w)
    if library is not None:
        idents |= nls.reserved_identities(maint, library)
        for k in sorted(keys):
            if len(library.attachments.get(k, [])) == 1:
                try:
                    idents |= nls.identities(library.resolve(k)[1])
                except ValueError:
                    pass
    return keys, idents


def open_library() -> nls.Library:
    lib = nls.Library(ZOTERO_DB)
    lib.storage = ZOTERO_STORAGE
    return lib


def excluded(key: str, keys: set[str], idents: set, library: nls.Library | None) -> bool:
    if key in keys:
        return True
    if library is None or len(library.attachments.get(key, [])) != 1:
        return library is not None
    try:
        _, meta = library.resolve(key)
    except ValueError:
        return True
    return bool(nls.identities(meta) & idents) or bool(set(meta["attachment_aliases"]) & keys)


def select(pools: list[list[dict]], keys: set[str], idents: set, library, *, seed: str, max_pages: int,
           min_pages: int) -> tuple[list[dict], list[str]]:
    seen: set[str] = set()
    scout: list[dict] = []
    for pool in pools:  # the first pool's label wins for a key both pools hold
        for x in pool:
            if x.get("ok") and x["key"] not in seen:
                seen.add(x["key"])
                scout.append(x)
    chosen: list[dict] = []
    short: list[str] = []
    taken_keys = set(keys)
    taken_idents = set(idents)
    for stratum, style, layout, count in QUOTAS:
        pool = [x for x in scout if x["meta"].get("kind") == "book"
                and x["cls"].get("note_style") == style and x["cls"].get("layout") == layout
                and min_pages <= int(x["meta"].get("pages") or 0) <= max_pages]
        picked = 0
        for x in sorted(pool, key=lambda x: rank(seed, x["key"])):
            if excluded(x["key"], taken_keys, taken_idents, library):
                continue
            chosen.append({"work_key": x["key"], "stratum": stratum, "layout": x["cls"]["layout"],
                           "note_style": style, "pdf_pages": int(x["meta"]["pages"]), "bucket": x["meta"].get("bucket"),
                           "kind": x["meta"].get("kind"), "year": x["meta"].get("year"),
                           "pool": x.get("pool", "vlm-localize scout")})
            taken_keys.add(x["key"])
            if library is not None:
                taken_idents.update(nls.identities(library.resolve(x["key"])[1]))
            picked += 1
            if picked == count:
                break
        if picked < count:
            short.append(f"{stratum}: {picked} of {count}")
    return chosen, short


# ---- the extra scout -------------------------------------------------------------------------------------------

SCOUT_PROMPT = """You are classifying a scanned book or article for a footnote study. Read these {n} page images
(evenly spread through the PDF, plus its last pages), using the Read tool on each path:
{paths}

Answer with ONE JSON object and nothing else:
{{"note_style": one of "numeric_footnotes" (notes at the foot of the page keyed by numbers), "symbol_footnotes"
(foot-of-page notes keyed by * † ‡ § or similar symbols), "backmatter_endnotes" (numbered notes collected in a Notes
section at the end of the book or chapter, none at the page foot), "mixed_notes" (more than one of these systems),
"no_notes_control" (no notes keyed from the text at all), "unclear";
 "layout": "1col" (one page per image, one text column), "2col" (one page per image, two text columns), or "2up"
(each image shows two facing book pages side by side);
 "symbols_seen": the note symbols you saw, e.g. ["*", "†"]}}"""


def _pdf_info(pdf: Path) -> tuple[int, float, float]:
    out = subprocess.run(["pdfinfo", str(pdf)], capture_output=True, text=True, timeout=60).stdout
    pages = int(re.search(r"^Pages:\s+(\d+)", out, re.M).group(1))
    m = re.search(r"^Page size:\s+([\d.]+) x ([\d.]+)", out, re.M)
    return pages, float(m.group(1)), float(m.group(2))


def _year(meta: dict) -> int | None:
    m = re.search(r"\b(1[5-9]\d\d|20\d\d)\b", str(meta.get("date", "")))
    return int(m.group(1)) if m else None


def _classify(pdf: Path, pages: int, workdir: Path) -> dict:
    fracs = (0.12, 0.25, 0.38, 0.5, 0.62, 0.75)
    idx = sorted({min(pages, max(1, round(pages * f))) for f in fracs} | {max(1, pages - 4), max(1, pages - 1)})
    paths = []
    for p in idx:
        stem = workdir / f"p{p:04d}"
        subprocess.run(["pdftoppm", "-f", str(p), "-l", str(p), "-r", "90", "-gray", "-png", "-singlefile",
                        str(pdf), str(stem)], check=True, capture_output=True, timeout=120)
        paths.append(str(stem.with_suffix(".png")))
    prompt = SCOUT_PROMPT.format(n=len(paths), paths="\n".join(paths))
    env = {k: v for k, v in os.environ.items()
           if k not in {"OPENAI_API_KEY", "ANTHROPIC_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY",
                        "OPENROUTER_API_KEY", "HF_TOKEN"}}
    cmd = [CLAUDE, "-p", "--model", SCOUT_MODEL, "--output-format", "text", "--restricted",
           "--strict-mcp-config", "--no-session-persistence", "--tools", "Read", "--allowedTools", "Read"]
    proc = subprocess.run(cmd, input=prompt, cwd=str(workdir), env=env, capture_output=True, text=True,
                          timeout=600)
    m = re.search(r"\{.*\}", proc.stdout or "", re.S)
    cls = json.loads(m.group(0)) if m else {}
    if cls.get("note_style") not in STYLES or cls.get("layout") not in ("1col", "2col", "2up"):
        raise ValueError(f"unusable reply: {(proc.stdout or proc.stderr)[-200:]}")
    return {"note_style": cls["note_style"], "layout": cls["layout"],
            "symbols_seen": [str(s) for s in cls.get("symbols_seen") or []], "scout_pages": idx}


def scout(out: Path, *, seed: str, max_candidates: int, min_pages: int, max_pages: int,
          extra_manifests: list[Path]) -> int:
    library = open_library()
    keys, idents = exclusions(library, extra_manifests)
    done = json.loads(out.read_text()) if out.is_file() else []
    have = {x["key"] for x in done}
    first_pool = {x["key"] for x in json.loads(SCOUT.read_text())}
    # Strata the first pool cannot fill decide what is worth scouting; it is re-read after each answer.
    def short_strata(pool):
        _, short = select([json.loads(SCOUT.read_text()), pool], keys, idents, library, seed=seed,
                          max_pages=max_pages, min_pages=min_pages)
        return short
    order = sorted((k for k, rows in library.attachments.items()
                    if len(rows) == 1 and re.fullmatch(r"[A-Z0-9]{8}", k) and k not in first_pool),
                   key=lambda k: rank(seed + ":scout", k))
    tried = len(done)
    for key in order:
        short = short_strata(done)
        if not short or tried >= max_candidates:
            break
        if key in have or excluded(key, keys, idents, library):
            continue
        try:
            pdf, meta = library.resolve(key)
        except ValueError:
            continue
        if meta["kind"] != "book" or not pdf.is_file():
            continue
        try:
            pages, w, h = _pdf_info(pdf)
        except Exception:  # noqa: BLE001 - an unreadable PDF is simply not a candidate
            continue
        if not min_pages <= pages <= max_pages:
            continue
        parent = library.attachments[key][0][2]
        year = _year(library.metadata.get(parent, {}))
        want_2up = any(s.startswith("backmatter_2up") for s in short)
        want_1col = any(s.startswith(("backmatter_endnotes", "no_notes_control")) for s in short)
        if not (want_2up if w > h * 1.15 else want_1col):
            continue
        tried += 1
        with tempfile.TemporaryDirectory(prefix="w52-scout-") as td:
            try:
                cls = _classify(pdf, pages, Path(td))
                row = {"ok": True, "key": key, "pool": "def-router scout (Claude Sonnet 5.5)",
                       "meta": {"key": key, "kind": meta["kind"], "year": year, "pages": pages, "w": w, "h": h,
                                "two_up": w > h * 1.15, "bucket": None}, "cls": cls}
            except Exception as exc:  # noqa: BLE001 - recorded and skipped
                row = {"ok": False, "key": key, "error": str(exc)[:300]}
        done.append(row)
        have.add(key)
        out.write_text(json.dumps(done, indent=1) + "\n")
        print(f"{key} {row.get('cls', row.get('error'))}  short={short}", flush=True)
    print("still short:", short_strata(done) or "none", f"(scouted {tried})")
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("select", "scout"):
        p = sub.add_parser(name)
        p.add_argument("--out", type=Path, required=True)
        p.add_argument("--seed", default="w52-numbered-endnotes-v1")
        p.add_argument("--exclude-manifest", type=Path, action="append", default=[],
                       help="Earlier private panels outside the committed exclusion registries.")
        p.add_argument("--max-pages", type=int, default=450)
        p.add_argument("--min-pages", type=int, default=30,
                       help="whole-book note structure needs more than an offprint")
        if name == "select":
            p.add_argument("--extra", type=Path, default=None, help="pool written by `scout`")
        else:
            p.add_argument("--max-candidates", type=int, default=40)
    args = ap.parse_args(argv)
    if args.cmd == "scout":
        return scout(args.out, seed=args.seed, max_candidates=args.max_candidates, min_pages=args.min_pages,
                     max_pages=args.max_pages, extra_manifests=args.exclude_manifest)
    library = open_library()
    keys, idents = exclusions(library, args.exclude_manifest)
    pools = [json.loads(SCOUT.read_text())]
    if args.extra and args.extra.is_file():
        pools.append(json.loads(args.extra.read_text()))
    works, short = select(pools, keys, idents, library, seed=args.seed, max_pages=args.max_pages,
                          min_pages=args.min_pages)
    for w in works:  # bibliographic identity, so verify-disjoint can check titles and identifiers too
        _, meta = library.resolve(w["work_key"])
        w.update({k: meta[k] for k in ("attachment_key", "attachment_aliases", "title", "parent_title", "doi",
                                       "isbn")})
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps({"seed": args.seed, "max_pages": args.max_pages, "min_pages": args.min_pages,
                                    "excluded_keys": len(keys), "short_strata": short,
                                    "works": works}, indent=1) + "\n")
    for stratum, _, _, _ in QUOTAS:
        print(f"{stratum}: {sum(w['stratum'] == stratum for w in works)} shortlisted books")
    print("short:", short or "none")
    return 1 if short else 0


if __name__ == "__main__":
    raise SystemExit(main())
