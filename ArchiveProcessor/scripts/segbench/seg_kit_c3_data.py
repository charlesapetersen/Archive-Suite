"""W47.wh-seg-kit-c3: the Mac 2B's c3 training windows — balanced, deduplicated, Vision-read, with an untouched holdout.

  seg_kit_c3_data.py select  --out DIR [--windows 6000] [--vision-share 0.75]   # pick the windows (no corpus write)
  heavy-run.py run -- python3 seg_kit_c3_data.py ocr --selection DIR            # Apple Vision text for their pages
  seg_kit_c3_data.py prompts --selection DIR                                    # the c3 request of every window

The pool is W46.seg-general-data's frozen recipes (`recipes.jsonl`, digest-checked against its summary): every corpus
window the c1 teacher answered, already screened of the evaluation boxes' collections and exact page copies. Their c1
labels are NOT the c3 targets (they keep a whole magazine as one document); the targets come from the verified c3
teacher's replies to the prompts written here (`target`), which is why selection does not filter on c1 agreement.

The four rules the audit asked for (2026-12-02):
  * Holdout. The 22 collections the W41 split held out (`prior_split == "holdout"`) are never selected; the shipped 2B
    never trained on them either, so `train_seg.py check` can score both on them. Their windows are listed in
    `holdout.jsonl`.
  * Duplicates. A window whose page SHA-256 run repeats an earlier window's is dropped, and so is a window in a folder
    that is a copy: each page fingerprint belongs to the first folder (sorted) holding it, and a window with a page
    owned by another folder goes.
  * Balance. Collection c keeps min(n_c, ceil(K * sqrt(n_c))) windows, K the largest that keeps the total within
    `--windows`; the kept windows are spread evenly through the collection's windows (sorted), so one long box does not
    dominate (strict-all's top three collections were 51.7% of its windows).
  * Text. A window goes with Apple Vision text (the app's reader and settings, `ocr.swift`) with probability
    `--vision-share` by a hash of its key, otherwise image-only ("(no text found)", the app's no-OCR prompt). ABBYY text
    is never used (owner, 2026-10-30).
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import hashlib
import json
import math
from pathlib import Path

import corpus_pairs as corpus

CACHE = Path(corpus.CACHE).parent / "W47.wh-seg-kit-c3"
RECIPES = Path(corpus.CACHE).parent / "W46.seg-general-data"
VISION = CACHE / "vision"
SEED = 47


def read_rows(path):
    with Path(path).open(encoding="utf-8") as handle:
        return [json.loads(line) for line in handle]


def write_rows(path, rows):
    with Path(path).open("x", encoding="utf-8") as handle:
        for row in rows:
            handle.write(json.dumps(row, ensure_ascii=False) + "\n")


def sha256(path):
    with Path(path).open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def unit(*parts):
    """A stable number in [0, 1) for a key."""
    return int(hashlib.sha256(json.dumps([SEED, *parts]).encode()).hexdigest()[:12], 16) / 16 ** 12


def collection(row):
    return corpus.collection_of(row["pages"][0]["pdf"])


def dedup(rows):
    """(kept, {"repeated run": n, "copied folder": n}). Rows are taken in (box, window) order."""
    rows = sorted(rows, key=lambda r: (r["box"], r["window"]))
    owner = {}
    for r in rows:
        for p in r["pages"]:
            owner.setdefault(p["sha256"], r["box"])
    seen, kept, why = set(), [], Counter()
    for r in rows:
        run = tuple(p["sha256"] for p in r["pages"])
        if run in seen:
            why["repeated run"] += 1
            continue
        seen.add(run)
        if any(owner[d] != r["box"] for d in run):
            why["copied folder"] += 1
            continue
        kept.append(r)
    return kept, dict(why)


def quotas(counts, total):
    """{collection: windows kept}: min(n, ceil(K * sqrt(n))), K the largest giving at most `total`."""
    def at(k):
        return {c: min(n, math.ceil(k * math.sqrt(n))) for c, n in counts.items()}
    if sum(counts.values()) <= total:
        return dict(counts)
    lo, hi = 0.0, float(max(counts.values()))
    for _ in range(60):
        mid = (lo + hi) / 2
        lo, hi = (mid, hi) if sum(at(mid).values()) <= total else (lo, mid)
    return at(lo)


def spread(rows, k):
    """k of the rows, evenly spaced through them."""
    if k >= len(rows):
        return list(rows)
    return [rows[int((i + 0.5) * len(rows) / k)] for i in range(k)]


def top_share(counter, k=3):
    total = sum(counter.values())
    return round(sum(n for _, n in counter.most_common(k)) / total, 4) if total else 0.0


def select(rows, windows, vision_share):
    """(selected, holdout, report) from recipe rows."""
    holdout = [r for r in rows if r["prior_split"] == "holdout"]
    pool = [r for r in rows if r["prior_split"] == "train"]
    held = {collection(r) for r in holdout}
    if held & {collection(r) for r in pool}:
        raise ValueError("a held-out collection has training windows")
    kept, dropped = dedup(pool)
    by = defaultdict(list)
    for r in kept:
        by[collection(r)].append(r)
    q = quotas({c: len(v) for c, v in by.items()}, windows)
    selected = []
    for c in sorted(by):
        for r in spread(by[c], q[c]):
            text = "vision" if unit(r["box"], r["window"]) < vision_share else "none"
            selected.append({"box": r["box"], "window": r["window"], "collection": c, "text": text,
                             "pages": [{k: p[k] for k in ("n", "pdf", "jpeg", "sha256", "kind")} for p in r["pages"]]})
    selected.sort(key=lambda r: unit("order", r["box"], r["window"]))
    before = Counter(collection(r) for r in pool)
    after = Counter(r["collection"] for r in selected)
    report = {"pool_windows": len(pool), "deduplicated": dropped, "after_dedup": len(kept),
              "selected": len(selected), "collections": len(after),
              "top3_share_before": top_share(before), "top3_share_after": top_share(after),
              "largest_after": after.most_common(1)[0][1] if after else 0,
              "text": dict(Counter(r["text"] for r in selected)),
              "pages": len({p["sha256"] for r in selected for p in r["pages"]}),
              "vision_pages": len({p["sha256"] for r in selected if r["text"] == "vision" for p in r["pages"]}),
              "holdout_collections": len(held), "holdout_windows": len(holdout)}
    return selected, holdout, report


def vision_text(digest):
    """The cached Apple Vision text of a page, None when Vision found none."""
    t = (VISION / f"{digest}.txt").read_text(encoding="utf-8").strip()
    return t or None


def prompt_of(row, texts=None):
    """The c3 request the app sends for this window: c1's text with rule 10 swapped (seg_magazine_c3_refit.c3_prompt)."""
    from seg_magazine_c3_refit import c3_prompt
    nums = row["window"]
    if texts is None:
        texts = [vision_text(p["sha256"]) for p in row["pages"]] if row["text"] == "vision" else [None] * len(nums)
    return c3_prompt(corpus.window_prompt(nums, texts))


def target(reply, nums):
    """The teacher's reply re-emitted in the prompt's key order (page, kind; between, decision, cue, confidence) with
    its own cues. Raises ValueError on a reply that does not answer every page and gap of the window, or has an empty
    cue: a cue is never blanked or invented."""
    from method_window import parse_answer
    nums = list(nums)
    got = parse_answer(reply, nums)          # ParseError (a ValueError) on a reply that misses a page or gap
    out = []
    for x in nums[:-1]:
        g = got["boundaries"][x]
        cue = " ".join(g["cue"].split())
        if not cue:
            raise ValueError(f"boundary {x} has no cue")
        out.append({"between": [x, x + 1], "decision": g["decision"], "cue": cue, "confidence": g["confidence"]})
    return json.dumps({"pages": [{"page": n, "kind": got["pages"][n]} for n in nums], "boundaries": out},
                      ensure_ascii=False)


def cmd_select(a):
    summary = json.loads((a.recipes / "summary.json").read_text())
    if sha256(a.recipes / "recipes.jsonl") != summary["recipe_sha256"]:
        raise ValueError("recipes.jsonl differs from its recorded digest")
    selected, holdout, report = select(read_rows(a.recipes / "recipes.jsonl"), a.windows, a.vision_share)
    report.update({"recipe_sha256": summary["recipe_sha256"], "windows_asked": a.windows,
                   "vision_share": a.vision_share, "seed": SEED})
    a.out.mkdir(mode=0o700, parents=True)
    write_rows(a.out / "selected.jsonl", selected)
    write_rows(a.out / "holdout.jsonl", holdout)
    report["selected_sha256"] = sha256(a.out / "selected.jsonl")
    (a.out / "summary.json").write_text(json.dumps(report, indent=1, sort_keys=True) + "\n")
    print(json.dumps(report, indent=1, sort_keys=True))


def cmd_ocr(a):
    import data
    import vision_guard
    rows = read_rows(a.selection / "selected.jsonl")
    pages = {}
    for r in rows:
        if r["text"] == "vision":
            for p in r["pages"]:
                pages.setdefault(p["sha256"], p["jpeg"])
    todo = sorted(d for d in pages if not (VISION / f"{d}.txt").exists())[:a.limit]
    print(f"{len(pages)} Vision pages, {len(pages) - len(todo) if a.limit is None else len(pages)} cached or later; "
          f"reading {len(todo)}", flush=True)
    if not todo:
        return
    tool = data.build_ocr_tool()
    if tool is None:
        raise SystemExit("ocr.swift did not compile")
    VISION.mkdir(parents=True, exist_ok=True)
    root = Path(corpus.JPEGS)
    for start in range(0, len(todo), a.batch):
        batch = todo[start:start + a.batch]
        for d in batch:
            if sha256(root / pages[d]) != d:
                raise ValueError(f"source JPEG changed: {pages[d]}")
        jobs = CACHE / "ocr-jobs.tsv"
        jobs.write_text("".join(f"{root / pages[d]}\t{VISION / (d + '.txt')}\n" for d in batch), encoding="utf-8")
        vision_guard.run(tool, jobs)
        print(f"read {min(start + a.batch, len(todo))}/{len(todo)}", flush=True)


def cmd_prompts(a):
    rows = read_rows(a.selection / "selected.jsonl")
    out = a.out or a.selection / "prompts.jsonl"
    write_rows(out, ({"box": r["box"], "window": r["window"], "text": r["text"], "prompt": prompt_of(r)} for r in rows))
    print(f"{len(rows)} c3 prompts -> {out}")


def main():
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(required=True)
    p = sub.add_parser("select")
    p.add_argument("--recipes", type=Path, default=RECIPES)
    p.add_argument("--out", type=Path, default=CACHE / "selection")
    p.add_argument("--windows", type=int, default=6000)
    p.add_argument("--vision-share", type=float, default=0.75)
    p.set_defaults(command=cmd_select)
    q = sub.add_parser("ocr")
    q.add_argument("--selection", type=Path, default=CACHE / "selection")
    q.add_argument("--limit", type=int)
    q.add_argument("--batch", type=int, default=500)
    q.set_defaults(command=cmd_ocr)
    r = sub.add_parser("prompts")
    r.add_argument("--selection", type=Path, default=CACHE / "selection")
    r.add_argument("--out", type=Path)
    r.set_defaults(command=cmd_prompts)
    args = cli.parse_args()
    out = getattr(args, "out", None)
    for root in (corpus.CS.CORPUS, corpus.JPEGS):
        if out is not None and out.resolve().is_relative_to(Path(root).resolve()):
            cli.error("output must be outside the corpus")
    args.command(args)


if __name__ == "__main__":
    main()
