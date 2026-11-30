"""Matched 8-bit Mac screen of a general training candidate on six frozen boxes."""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
from itertools import combinations
import json
from pathlib import Path
import re
import sys

import data
import method_local as local
import method_window as window
import public_segmentation as public
from score import PHOTO, derived, doc_unsure, score_labels

BENCH = Path(__file__).resolve().parent
DEFAULT_CACHE = data.CACHE_DIR
PUBLIC_ROOT = Path.home() / "Claude/Long term storage/FarmShare-20261018/public-segmentation"
LINCOLN2_ROOT = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/seg-adapt-lora/public"
ARMS = ("strict-old", "strict-all", "masked-all", "permissive-all")
KEYS = ("shipped", *ARMS)


def boxes(public_root, lincoln2_root):
    owner = [(data.load(name, with_exif=False), DEFAULT_CACHE) for name in ("Stanton", "RG165", "Sasha")]
    sources = owner + [(public.load(name, root)[0], root / "cache") for name, root in
                       (("crest", public_root), ("lincoln", public_root), ("lincoln2", lincoln2_root))]
    for col, cache in sources:
        for page in col.pages:
            path = cache / "ocr" / col.name / f"{page.n}.txt"
            if not path.is_file():
                raise FileNotFoundError(f"missing frozen Vision OCR for {col.name} page {page.n}")
            page._text = path.read_text(encoding="utf-8")
        yield col


def signatures(collections):
    """Pin original images, exact request text and thumbs, and truth before any answers."""
    out = {}
    for col in collections:
        source = hashlib.sha256()
        for p in col.pages:
            source.update(json.dumps([p.n, p.label, data.file_hash(p.path)]).encode())
        source.update(json.dumps(col.unsure).encode())
        requests = hashlib.sha256()
        for a, b in window.windows(len(col.pages)):
            prompt, thumbs, nums = local.request(col, a, b)
            requests.update(json.dumps([nums, prompt, [data.file_hash(t) for t in thumbs]]).encode())
        out[col.name] = {"pages": len(col.pages), "source_sha256": source.hexdigest(),
                         "requests_sha256": requests.hexdigest()}
    return out


def screen_box(col, answers, *, outcomes_by_box=None):
    """Omit failed votes and count known gaps with no valid vote separately."""
    gaps = {n for answer in answers.values() if answer for n in answer["boundaries"]}

    def judge(c, a, b, allow_call=False):
        ans = answers[a, b]
        if ans is not None:
            return ans
        neutral = local.neutral([p.n for p in c.pages[a:b]])
        neutral["boundaries"] = {n: bound for n, bound in neutral["boundaries"].items() if n not in gaps}
        return neutral

    truth = col.labels
    pred = window.assemble(col, window.combine(col, judge), truth_photos=True).labels
    unsure = doc_unsure(truth)
    outcomes = {}
    for i, (left, right) in enumerate(zip(truth, truth[1:])):
        if left in PHOTO or right in PHOTO or i + 1 in unsure:
            continue
        n = col.pages[i].n
        if n not in gaps:
            outcomes[n] = "unanswered_gaps"
        elif right == pred[i + 1]:
            outcomes[n] = "correct"
        else:
            outcomes[n] = "missed_starts" if right == "New" else "false_splits"
    if outcomes_by_box is not None:
        outcomes_by_box[col.name] = outcomes
    tally = Counter(outcomes.values())
    known = len(outcomes)
    answered = known - tally["unanswered_gaps"]
    counts = score_labels(truth, pred)
    counted = derived(counts)
    return {"pages": len(truth), "known_gaps": known, "answered_gaps": answered,
            "unanswered_gaps": tally["unanswered_gaps"], "false_splits": tally["false_splits"],
            "missed_starts": tally["missed_starts"],
            "failed_windows": sum(ans is None for ans in answers.values()),
            "doc_pages": counts.doc_pages, "resolved_doc_pages": counts.resolved_doc_pages,
            "exact_doc_pages": counts.pages_exact if answered == known else None,
            "exact_resolved_doc_pages": counts.pages_exact_low if answered == known else None,
            "pages_in_exact_doc": counted["pages_in_exact_doc"] if answered == known else None,
            "pages_in_exact_doc_resolved": counted["pages_in_exact_doc_resolved"] if answered == known else None}


def paired_gaps(first, second):
    if first.keys() != second.keys():
        raise ValueError("paired outcomes differ in known gap identity")
    common = [n for n in first if "unanswered_gaps" not in (first[n], second[n])]
    return {"known_gaps": len(first), "common_gaps": len(common),
            "first": {err: sum(first[n] == err for n in common) for err in ("false_splits", "missed_starts")},
            "second": {err: sum(second[n] == err for n in common) for err in ("false_splits", "missed_starts")}}


def cached_answers(key, col):
    result = {}
    cache = local.cache(key)
    for a, b in window.windows(len(col.pages)):
        prompt, thumbs, nums = local.request(col, a, b)
        hit = cache.get(local.cache_key(key, prompt, thumbs))
        if hit is None:
            raise ValueError(f"{key} has no answer for a frozen {col.name} window")
        result[a, b] = window.parse_answer(hit["result"], nums) if hit["status"] == "ok" else None
    return result


def write_json(out, value):
    temp = out.with_suffix(".tmp")
    temp.write_text(json.dumps(value, indent=2) + "\n")
    temp.replace(out)
    print(out)


def compare(work, cols, inputs):
    """Replay completed arms and count errors on the same answered gaps for each pair."""
    models, outcomes = {}, {}
    for arm in KEYS:
        matches = [path for path in work.glob(f"{arm}-*.json")
                   if re.fullmatch(r"[0-9a-f]{16}", path.stem.removeprefix(f"{arm}-"))]
        if len(matches) != 1:
            raise ValueError(f"{arm}: expected one completed screen, found {len(matches)}")
        meta = json.loads(matches[0].read_text())
        key = f"general-{arm}-{meta['weights_sha256'][:16]}"
        if meta["arm"] != arm or meta["inputs"] != inputs or matches[0].stem != key.removeprefix("general-"):
            raise ValueError(f"{arm}: completed screen does not match the frozen inputs or build")
        if not meta.get("build"):
            raise ValueError(f"{arm}: rerun collect with the original build to refresh its cached score")
        local.MODELS[key] = (meta["build"], arm)
        outcomes[arm] = {}
        boxes = {col.name: screen_box(col, cached_answers(key, col), outcomes_by_box=outcomes[arm]) for col in cols}
        models[arm] = {"weights_sha256": meta["weights_sha256"], "boxes": boxes}
    pairs = [{"first": a, "second": b,
              "boxes": {col.name: paired_gaps(outcomes[a][col.name], outcomes[b][col.name]) for col in cols}}
             for a, b in combinations(KEYS, 2)]
    write_json(work / "screen-comparison.json", {"inputs": inputs, "models": models, "pairs": pairs})


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("work", type=Path, help="local scratch directory for frozen inventory and responses")
    cli.add_argument("--public-root", type=Path, default=PUBLIC_ROOT)
    cli.add_argument("--lincoln2-root", type=Path, default=LINCOLN2_ROOT)
    action = cli.add_subparsers(dest="command", required=True)
    action.add_parser("prepare")
    action.add_parser("compare")
    collect = action.add_parser("collect")
    collect.add_argument("arm", choices=KEYS)
    collect.add_argument("build", type=Path, help="the corresponding 8-bit MLX build")
    args = cli.parse_args()
    work = args.work.resolve()
    for protected in (data.DATA_DIR, args.public_root, args.lincoln2_root):
        if work.is_relative_to(protected.resolve()):
            raise ValueError("screen output must be outside the source sets")
    data.CACHE_DIR = work / "cache"
    cols = list(boxes(args.public_root, args.lincoln2_root))
    freeze = work / "screen-inputs.json"
    now = signatures(cols)
    if args.command == "prepare":
        with freeze.open("x") as handle:
            json.dump(now, handle, indent=2)
        print(json.dumps(now, indent=2))
        return
    if now != json.loads(freeze.read_text()):
        raise ValueError("screen inputs differ from the frozen inventory")
    if args.command == "compare":
        compare(work, cols, now)
        return

    sys.path.insert(0, str(BENCH / "institutional-compute"))
    from train_seg import sha256_of
    build = args.build.resolve(strict=True)
    config = json.loads((build / "config.json").read_text())
    if config.get("quantization", {}).get("bits") != 8:
        raise ValueError("screen requires an 8-bit MLX model")
    weights = sha256_of(build)
    if args.arm == "shipped":
        manifest = BENCH.parents[1] / "segbench-results/seg-kit-manifest-shipped.json"
        if weights != json.loads(manifest.read_text())["weights_sha256"]:
            raise ValueError("the shipped build does not match its frozen weights")
    key = f"general-{args.arm}-{weights[:16]}"
    local.MODELS[key] = (str(build), args.arm)
    local.collect(key, [], frozen_collections=cols)
    score = {"arm": args.arm, "build": str(build), "weights_sha256": weights, "inputs": now,
             "boxes": {col.name: screen_box(col, cached_answers(key, col)) for col in cols}}
    write_json(work / f"{args.arm}-{weights[:16]}.json", score)


if __name__ == "__main__":
    main()
