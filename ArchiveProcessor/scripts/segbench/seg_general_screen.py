"""Matched 8-bit Mac screen of a general training candidate on six frozen boxes."""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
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


def screen_box(col, answers):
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
    pred = window.assemble(col, window.combine(col, judge), truth_photos=True)
    unsure = doc_unsure(truth)
    tally = Counter()
    for i, (left, right) in enumerate(zip(truth, truth[1:])):
        if left in PHOTO or right in PHOTO or i + 1 in unsure:
            continue
        tally["known_gaps"] += 1
        if col.pages[i].n not in gaps:
            tally["unanswered_gaps"] += 1
        elif right == "New" and pred.labels[i + 1] == "Cont":
            tally["missed_starts"] += 1
        elif right == "Cont" and pred.labels[i + 1] == "New":
            tally["false_splits"] += 1
    known = tally["known_gaps"]
    answered = known - tally["unanswered_gaps"]
    counted = derived(score_labels(truth, pred.labels))
    return {"pages": len(truth), "known_gaps": known, "answered_gaps": answered,
            "unanswered_gaps": tally["unanswered_gaps"], "false_splits": tally["false_splits"],
            "missed_starts": tally["missed_starts"],
            "failed_windows": sum(ans is None for ans in answers.values()),
            "pages_in_exact_doc": counted["pages_in_exact_doc"] if answered == known else None,
            "pages_in_exact_doc_resolved": counted["pages_in_exact_doc_resolved"] if answered == known else None}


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


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("work", type=Path, help="local scratch directory for frozen inventory and responses")
    cli.add_argument("--public-root", type=Path, default=PUBLIC_ROOT)
    cli.add_argument("--lincoln2-root", type=Path, default=LINCOLN2_ROOT)
    action = cli.add_subparsers(dest="command", required=True)
    action.add_parser("prepare")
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
    score = {"arm": args.arm, "weights_sha256": weights, "inputs": now,
             "boxes": {col.name: screen_box(col, cached_answers(key, col)) for col in cols}}
    out = work / f"{args.arm}-{weights[:16]}.json"
    temp = out.with_suffix(".tmp")
    temp.write_text(json.dumps(score, indent=2) + "\n")
    temp.replace(out)
    print(out)


if __name__ == "__main__":
    main()
