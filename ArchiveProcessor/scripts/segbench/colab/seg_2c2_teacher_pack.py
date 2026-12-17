"""W52.colab-jan15-p2-surplus (2C-2): Quarantined 2.0 segmentation teacher cache (Qwen3.6 27B FP8 c1+c3).

Strictly non-holdout, deduplicated training windows disjoint from:
  - all 21 permanent kit holdout collections (prior_split == "holdout") and every held-out page SHA-256,
  - all evaluation boxes (DEV, TEST, LOCKED, CREST, Lincoln, Lincoln2),
  - all 6,000 windows already labeled in W47.wh-seg-kit-c3.

Records full ancestry at (collection, box, window, source_page_sha256, overlapping_window) granularity
in selection/quarantine_manifest.json and stages a standard `vllm-seg` Colab pack (3,600 requests = 1,800
windows x {c1, c3}, <= 30.00 CU even at A100 ceiling rate).

Usage:
  python3 ArchiveProcessor/scripts/segbench/colab/seg_2c2_teacher_pack.py select --out <SEL_DIR> [--windows 1800]
  heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/colab/seg_2c2_teacher_pack.py ocr --selection <SEL_DIR> --vision-out <VIS_DIR>
  python3 ArchiveProcessor/scripts/segbench/colab/seg_2c2_teacher_pack.py pack --selection <SEL_DIR> --vision-out <VIS_DIR> --out <PACK_DIR>
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import time

HERE = Path(__file__).resolve().parent
SEGBENCH = HERE.parent
if str(SEGBENCH) not in sys.path:
    sys.path.insert(0, str(SEGBENCH))

import corpus_pairs as corpus
import seg_kit_c3_data as sk

ITEM_TAG = "W52.colab-jan15-p2-surplus"
TEACHER_KEY = "colab-qwen3.6-27b-c3"
DEFAULT_WINDOWS = 1800
DEFAULT_VISION_SHARE = 0.75
SEED_TAG = "W52.colab-jan15-p2-surplus:2c2"
W46_RECIPES = Path(corpus.CACHE).parent / "W46.seg-general-data" / "recipes.jsonl"
W47_SELECTED = Path(corpus.CACHE).parent / "W47.wh-seg-kit-c3" / "selection" / "selected.jsonl"
W47_VISION = Path(corpus.CACHE).parent / "W47.wh-seg-kit-c3" / "vision"
PUBLIC_SEG_DIR = SEGBENCH.parent.parent / "segbench-results" / "public-segmentation"


def unit_2c2(*parts) -> float:
    return int(hashlib.sha256(json.dumps([SEED_TAG, *parts]).encode()).hexdigest()[:12], 16) / 16 ** 12


def select_quarantined_windows(
    recipes: list[dict],
    w47_selected: list[dict],
    eval_page_hashes: set[str] | None = None,
    eval_aliases: set[str] | None = None,
    windows: int = DEFAULT_WINDOWS,
    vision_share: float = DEFAULT_VISION_SHARE,
) -> tuple[list[dict], dict, dict]:
    """Select strictly non-holdout, deduplicated, uncached training windows with full ancestry manifest."""
    holdout = [r for r in recipes if r["prior_split"] == "holdout"]
    pool = [r for r in recipes if r["prior_split"] == "train"]
    held_colls = {sk.collection(r) for r in holdout}
    if held_colls & {sk.collection(r) for r in pool}:
        raise ValueError("Quarantine violation: a held-out collection appears in train split")

    held_pages = {p["sha256"] for r in holdout for p in r["pages"]}
    eval_hashes = set(eval_page_hashes or ())
    eval_alias_keys = set(eval_aliases or ())

    # Filter out any page overlapping holdout or eval inventory
    clean: list[dict] = []
    dropped_quarantine = Counter()
    for r in pool:
        p_hashes = {p["sha256"] for p in r["pages"]}
        if p_hashes & held_pages:
            dropped_quarantine["copy_of_held_out_page"] += 1
            continue
        if eval_hashes and (p_hashes & eval_hashes):
            dropped_quarantine["eval_page_hash"] += 1
            continue
        if eval_alias_keys:
            from seg_general_data import collection_key
            folder_key = collection_key(r["pages"][0]["pdf"].rsplit("/", 1)[0])
            if any(alias in folder_key for alias in eval_alias_keys):
                dropped_quarantine["eval_alias"] += 1
                continue
        clean.append(r)

    kept, dropped_dedup = sk.dedup(clean)

    w47_keys = {(r["box"], tuple(r["window"])) for r in w47_selected}
    w47_by_page: dict[str, list[str]] = defaultdict(list)
    for r in w47_selected:
        wk = f"{r['box']}:{r['window'][0]}-{r['window'][-1]}"
        for p in r["pages"]:
            w47_by_page[p["sha256"]].append(wk)

    remaining = [r for r in kept if (r["box"], tuple(r["window"])) not in w47_keys]
    by_coll: dict[str, list[dict]] = defaultdict(list)
    for r in remaining:
        by_coll[sk.collection(r)].append(r)

    quotas = sk.quotas({c: len(v) for c, v in by_coll.items()}, windows)
    selected: list[dict] = []
    for c in sorted(by_coll):
        for r in sk.spread(by_coll[c], quotas[c]):
            text = "vision" if unit_2c2(r["box"], r["window"]) < vision_share else "none"
            selected.append({
                "box": r["box"],
                "window": r["window"],
                "collection": c,
                "text": text,
                "pages": [{k: p[k] for k in ("n", "pdf", "jpeg", "sha256", "kind")} for p in r["pages"]],
            })
    selected.sort(key=lambda r: unit_2c2("order", r["box"], r["window"]))

    # Final mechanical quarantine assertions
    sel_colls = {r["collection"] for r in selected}
    sel_pages = {p["sha256"] for r in selected for p in r["pages"]}
    sel_keys = {(r["box"], tuple(r["window"])) for r in selected}
    assert not (sel_colls & held_colls), "Holdout collection leaked into selection"
    assert not (sel_pages & held_pages), "Holdout page SHA-256 leaked into selection"
    assert not (sel_pages & eval_hashes), "Eval page SHA-256 leaked into selection"
    assert not (sel_keys & w47_keys), "W47 already-cached window leaked into selection"

    # Build granular ancestry map
    sel_by_page: dict[str, list[str]] = defaultdict(list)
    for r in selected:
        wk = f"{r['box']}:{r['window'][0]}-{r['window'][-1]}"
        for p in r["pages"]:
            sel_by_page[p["sha256"]].append(wk)

    ancestry = []
    for r in selected:
        wk = f"{r['box']}:{r['window'][0]}-{r['window'][-1]}"
        p_shas = [p["sha256"] for p in r["pages"]]
        ov_w47 = sorted({x for d in p_shas for x in w47_by_page.get(d, ())})
        ov_2c2 = sorted({x for d in p_shas for x in sel_by_page.get(d, ()) if x != wk})
        ancestry.append({
            "window_id": wk,
            "collection": r["collection"],
            "box": r["box"],
            "window": r["window"],
            "text": r["text"],
            "page_sha256s": p_shas,
            "overlapping_w47_train_windows": ov_w47,
            "overlapping_2c2_windows": ov_2c2,
        })

    after_counts = Counter(r["collection"] for r in selected)
    summary = {
        "tag": ITEM_TAG,
        "quarantine_status": "NON_HOLDOUT_TRAIN_ONLY_VERIFIED",
        "holdout_collections_excluded": len(held_colls),
        "holdout_windows_excluded": len(holdout),
        "holdout_collection_overlap": 0,
        "holdout_page_sha256_overlap": 0,
        "eval_page_sha256_overlap": 0,
        "w47_window_overlap": 0,
        "train_pool_windows": len(pool),
        "dropped_quarantine": dict(dropped_quarantine),
        "dropped_dedup": dropped_dedup,
        "w47_already_cached_excluded": len(w47_keys),
        "eligible_remaining_windows": len(remaining),
        "selected_windows": len(selected),
        "requests_c1_c3": len(selected) * 2,
        "collections": len(after_counts),
        "top3_share": sk.top_share(after_counts),
        "text": dict(Counter(r["text"] for r in selected)),
        "unique_pages": len(sel_pages),
        "unique_vision_pages": len({p["sha256"] for r in selected if r["text"] == "vision" for p in r["pages"]}),
        "seed_tag": SEED_TAG,
    }
    quarantine_manifest = {
        "tag": ITEM_TAG,
        "quarantine_status": "NON_HOLDOUT_TRAIN_ONLY_VERIFIED",
        "purpose": "Offline teacher distillation cache (Qwen3.6 27B FP8 c1+c3) for 2B laptop segmenter; strictly non-holdout",
        "excluded_holdout_collections": sorted(held_colls),
        "summary": summary,
        "ancestry": ancestry,
    }
    return selected, summary, quarantine_manifest


def load_eval_exclusions() -> tuple[set[str], set[str]]:
    """Load all eval inventory page SHA-256s and folder aliases from seg_general_data."""
    from seg_general_data import collection_key, eval_inventory
    inv = eval_inventory([PUBLIC_SEG_DIR / f"{n}.json" for n in ("crest", "lincoln", "lincoln2")])
    hashes = {d for rec in inv.values() for d in rec["sha256"]}
    aliases = {collection_key(a) for rec in inv.values() for a in rec["aliases"]}
    return hashes, aliases


def resolve_vision_text(digest: str, vision_out: Path | None) -> str | None:
    for d in (vision_out, W47_VISION):
        if d is not None:
            p = d / f"{digest}.txt"
            if p.is_file():
                t = p.read_text(encoding="utf-8").strip()
                return t or None
    raise FileNotFoundError(f"Missing cached Vision text for {digest}")


def both_prompts_2c2(row: dict, vision_out: Path | None) -> tuple[str, str]:
    from seg_magazine_c3_refit import c3_prompt
    nums = row["window"]
    texts = [resolve_vision_text(p["sha256"], vision_out) for p in row["pages"]] if row["text"] == "vision" else [None] * len(nums)
    c1 = corpus.window_prompt(nums, texts)
    return c1, c3_prompt(c1)


def cmd_select(args: argparse.Namespace) -> int:
    if args.out.exists():
        raise SystemExit(f"Selection directory already exists: {args.out}")
    recipes = sk.read_rows(args.recipes)
    w47_sel = sk.read_rows(args.w47_selected)
    eval_hashes, eval_aliases = load_eval_exclusions()
    selected, summary, qmanifest = select_quarantined_windows(
        recipes,
        w47_sel,
        eval_page_hashes=eval_hashes,
        eval_aliases=eval_aliases,
        windows=args.windows,
        vision_share=args.vision_share,
    )
    args.out.mkdir(parents=True, mode=0o700)
    sk.write_rows(args.out / "selected.jsonl", selected)
    summary["selected_sha256"] = sk.sha256(args.out / "selected.jsonl")
    summary["recipes_sha256"] = sk.sha256(args.recipes)
    summary["w47_selected_sha256"] = sk.sha256(args.w47_selected)
    (args.out / "summary.json").write_text(json.dumps(summary, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    (args.out / "quarantine_manifest.json").write_text(json.dumps(qmanifest, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(summary, indent=2, sort_keys=True))
    return 0


def cmd_ocr(args: argparse.Namespace) -> int:
    """Run Apple Vision OCR (ocr.swift) only for unread vision-mode pages not already in W47_VISION."""
    rows = sk.read_rows(args.selection / "selected.jsonl")
    args.vision_out.mkdir(parents=True, exist_ok=True)
    todo: dict[str, Path] = {}
    root = Path(corpus.JPEGS)
    for r in rows:
        if r["text"] != "vision":
            continue
        for p in r["pages"]:
            d = p["sha256"]
            if (W47_VISION / f"{d}.txt").is_file() or (args.vision_out / f"{d}.txt").is_file():
                continue
            todo.setdefault(d, root / p["jpeg"])
    print(f"Unread Vision pages to OCR: {len(todo)}", flush=True)
    if not todo:
        return 0

    ocr_bin = SEGBENCH / "ocr"
    if not ocr_bin.is_file():
        subprocess.check_call(["swiftc", "-O", str(SEGBENCH / "ocr.swift"), "-o", str(ocr_bin)])

    items = sorted(todo.items())
    batch_size = args.batch_size
    done = 0
    for i in range(0, len(items), batch_size):
        batch = items[i : i + batch_size]
        paths = [str(p) for _, p in batch]
        proc = subprocess.run(
            [str(ocr_bin), *paths],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode != 0:
            raise RuntimeError(f"ocr.swift failed on batch {i}: {proc.stderr[:400]}")
        out_lines = proc.stdout.splitlines()
        if len(out_lines) != len(batch):
            # Fall back to one-by-one if ocr.swift output is JSONL or multi-line
            for d, img_p in batch:
                p1 = subprocess.run([str(ocr_bin), str(img_p)], capture_output=True, text=True, check=True)
                (args.vision_out / f"{d}.txt").write_text(p1.stdout, encoding="utf-8")
                done += 1
        else:
            for (d, _), line in zip(batch, out_lines):
                try:
                    obj = json.loads(line)
                    txt = obj.get("text", "") if isinstance(obj, dict) else str(obj)
                except json.JSONDecodeError:
                    txt = line
                (args.vision_out / f"{d}.txt").write_text(txt, encoding="utf-8")
                done += 1
        if done % 300 == 0 or done == len(items):
            print(f"[2c2-ocr] {done}/{len(items)} pages done", flush=True)
    return 0


def cmd_pack(args: argparse.Namespace) -> int:
    """Stage the vllm-seg Colab pack for Qwen3.6 27B FP8 c1+c3 teacher caching."""
    import method_openrouter as R
    import seg_kit_c3_teacher as T

    rows = sk.read_rows(args.selection / "selected.jsonl")
    missing = [
        p["sha256"]
        for r in rows
        if r["text"] == "vision"
        for p in r["pages"]
        if not (W47_VISION / f"{p['sha256']}.txt").is_file()
        and not (args.vision_out / f"{p['sha256']}.txt").is_file()
    ]
    if missing:
        raise SystemExit(f"{len(set(missing))} Vision pages are still unread; run `ocr` first.")
    tmp = args.out.with_name(args.out.name + ".tmp")
    if args.out.exists() or tmp.exists():
        raise SystemExit(f"{args.out} (or .tmp) already exists")

    root = Path(corpus.JPEGS)
    pages: dict[tuple[str, int], tuple[str, str]] = {}
    for r in rows:
        for p in r["pages"]:
            pages.setdefault((r["box"], p["n"]), (p["jpeg"], p["sha256"]))

    def write_img(item):
        (box, n), (jpeg, digest) = item
        src = root / jpeg
        if sk.sha256(src) != digest:
            raise ValueError(f"Source JPEG SHA-256 changed: {jpeg}")
        dst = tmp / "images" / box / f"{n}.jpg"
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(R.image_jpeg(src, 1024))

    with ThreadPoolExecutor(4) as pool:
        list(pool.map(write_img, sorted(pages.items())))

    reqs = []
    for r in rows:
        c1, c3 = both_prompts_2c2(r, args.vision_out)
        for pid, prompt in (("c1", c1), ("c3", c3)):
            reqs.append({
                "box": r["box"],
                "window": r["window"],
                "prompt_id": pid,
                "cache_key": sk.request_key(pid, r, prompt),
                "prompt": prompt,
            })

    d = tmp / TEACHER_KEY
    d.mkdir(parents=True)
    sk.write_rows(d / "windows.jsonl", reqs)
    (d / "pack.json").write_text(json.dumps({
        "key": TEACHER_KEY,
        "model": R.entry(TEACHER_KEY)[0],
        "side": 1024,
        "max_tokens": R.MAX_TOKENS,
        "prompt_ids": ["c1", "c3"],
        "selected_sha256": sk.sha256(args.selection / "selected.jsonl"),
        "quarantine_manifest_sha256": sk.sha256(args.selection / "quarantine_manifest.json"),
        "pages": len(pages),
        "windows": len(reqs),
        "made": time.strftime("%Y-%m-%dT%H:%M:%S"),
    }, indent=2) + "\n", encoding="utf-8")

    for rel in T.support_modules():
        dst = tmp / "segbench" / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(T.HERE / rel, dst)

    (tmp / "pack-type.json").write_text(json.dumps({
        "pack_type": "vllm-seg",
        "tag": ITEM_TAG,
        "quarantine_status": "NON_HOLDOUT_TRAIN_ONLY_VERIFIED",
        "candidates": [{"key": TEACHER_KEY, "model": R.entry(TEACHER_KEY)[0], **T.VLLM[TEACHER_KEY]}],
    }, indent=2) + "\n", encoding="utf-8")
    tmp.rename(args.out)
    print(f"{len(reqs)} requests ({len(rows)} windows x c1, c3), {len(pages)} images -> {args.out}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_sel = sub.add_parser("select")
    p_sel.add_argument("--out", type=Path, required=True)
    p_sel.add_argument("--recipes", type=Path, default=W46_RECIPES)
    p_sel.add_argument("--w47-selected", type=Path, default=W47_SELECTED)
    p_sel.add_argument("--windows", type=int, default=DEFAULT_WINDOWS)
    p_sel.add_argument("--vision-share", type=float, default=DEFAULT_VISION_SHARE)

    p_ocr = sub.add_parser("ocr")
    p_ocr.add_argument("--selection", type=Path, required=True)
    p_ocr.add_argument("--vision-out", type=Path, required=True)
    p_ocr.add_argument("--batch-size", type=int, default=150)

    p_pack = sub.add_parser("pack")
    p_pack.add_argument("--selection", type=Path, required=True)
    p_pack.add_argument("--vision-out", type=Path, required=True)
    p_pack.add_argument("--out", type=Path, required=True)

    args = parser.parse_args()
    if args.cmd == "select":
        return cmd_select(args)
    if args.cmd == "ocr":
        return cmd_ocr(args)
    return cmd_pack(args)


if __name__ == "__main__":
    raise SystemExit(main())
