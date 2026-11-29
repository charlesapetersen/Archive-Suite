"""Build the local W46.seg-general-data comparison manifest from W41's frozen records."""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from contextlib import nullcontext
import hashlib
import io
import json
from pathlib import Path
import random
import re
import shutil
import tarfile
import unicodedata

import corpus_pairs as corpus
import data

CACHE = Path(corpus.CACHE)
ANSWERS = Path.home() / "Library/Application Support/ArchiveSuiteRehearsal/label-clean/clean-all/answers.jsonl"
PUBLIC = data.HERE.parent.parent / "segbench-results/public-segmentation"
ARMS = ("strict-old", "strict-all", "masked-all", "permissive-all")
PHOTO_KINDS = {"Box": "box", "Folder": "folder"}


def read_rows(path):
    with path.open(encoding="utf-8") as handle:
        return [json.loads(line) for line in handle]


def write_rows(path, rows):
    with path.open("x", encoding="utf-8") as handle:
        for row in rows:
            handle.write(json.dumps(row, ensure_ascii=False) + "\n")


def write_json(path, obj):
    with path.open("x", encoding="utf-8") as handle:
        json.dump(obj, handle, indent=2, sort_keys=True)
        handle.write("\n")


def sha256(path):
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def collection_key(path):
    return re.sub(r"[^a-z0-9]", "", unicodedata.normalize("NFKD", path).casefold())


def window_key(window):
    return window["folder_id"], tuple(p["n"] for p in window["pages"])


def unique_index(rows, key):
    index = {}
    for row in rows:
        name = key(row)
        if name in index:
            raise ValueError(f"duplicate record in frozen inputs: {name}")
        index[name] = row
    return index


def eval_inventory(public_manifests):
    """Use fixed bench truth, its frozen fingerprints, and aliases for historic unlabeled paths."""
    from seg_boxes import BOXES

    inventory = {}
    for name in (*data.DEV, *data.TEST, *data.LOCKED):
        coll = data.load(name, with_exif=False)
        lock_path = coll.directory / "lock.json"
        lock = json.loads(lock_path.read_text()) if lock_path.exists() else {}
        locked = {p["n"]: p["sha256"] for p in lock.get("pages", [])}
        for box in BOXES.values():
            if box["locked"][0] == name and lock.get("corpus_folder") != box["folder"]:
                raise ValueError(f"evaluation collection provenance differs for {name}")
        pages = [sha256(p.path) for p in coll.pages]
        if locked and locked != {p.n: digest for p, digest in zip(coll.pages, pages)}:
            raise ValueError(f"frozen page fingerprints differ for {name}")
        aliases = [data.COLLECTIONS[name]] if name in data.COLLECTIONS else [lock["corpus_folder"]]
        # Treat broad aliases as folder-name matches, as with the original exclusion rule.
        inventory[name] = {"aliases": aliases, "sha256": pages,
                           "shipped_trained_on": bool(coll.trained_on),
                           "role": "development" if name in data.DEV else "screen"}
    for path in public_manifests:
        rec = json.loads(path.read_text())
        name = rec["box"]
        if name in inventory:
            raise ValueError(f"duplicate evaluation box: {name}")
        pages = [p["sha256"] for p in rec["pages"]]
        inventory[name] = {"aliases": [], "sha256": pages, "manifest_sha256": sha256(path),
                           "shipped_trained_on": False, "role": "screen"}
    return inventory


def screen(windows, fingerprints, evaluation):
    """Reserve whole named collections and remove any window exposing an exact evaluation duplicate."""
    observed = defaultdict(set)
    duplicates = defaultdict(set)
    for name, rec in evaluation.items():
        for digest in rec["sha256"]:
            duplicates[digest].add(name)

    blocked = {}
    for w in windows:
        pages = w["pages"]
        folder = pages[0]["pdf"].rsplit("/", 1)[0]
        folder_key = collection_key(folder)
        by_collection = {name for name, rec in evaluation.items()
                         if any(collection_key(alias) in folder_key for alias in rec["aliases"])}
        by_image = set()
        for p in pages:
            source = p["jpeg"]
            for name in duplicates.get(fingerprints[source], ()):
                observed[name].add(source)
                by_image.add(name)
        if by_collection or by_image:
            blocked[window_key(w)] = by_collection, by_image
    counts = Counter(fingerprints.values())
    report = {
        "source_jpegs": len(fingerprints),
        "duplicate_source_groups": sum(n > 1 for n in counts.values()),
        "duplicate_source_copies": sum(n - 1 for n in counts.values()),
        "evaluation": {
            name: {"pages": len(rec["sha256"]), "role": rec["role"],
                   "shipped_trained_on": rec["shipped_trained_on"],
                   "primary_screen": rec["role"] == "screen" and not rec["shipped_trained_on"],
                   "identical_source_jpegs": len(observed[name]),
                   "windows_with_identical_jpeg": sum(name in images for _, images in blocked.values()),
                   "windows_in_named_collection": sum(name in collections for collections, _ in blocked.values())}
            for name, rec in evaluation.items()},
        "excluded_windows": len(blocked),
    }
    return blocked, report


def build_rows(windows, labels, answers, holdout, blocked, fingerprints):
    from method_window import ParseError, parse_answer

    counts = defaultdict(Counter)
    gap_ids = defaultdict(set)
    former = set()
    former_by_arm = defaultdict(set)
    rows = []
    windows = unique_index(windows, window_key)
    labels = unique_index(labels, lambda g: (g["folder_id"], g["n"]))
    answers = unique_index(answers, lambda r: (r["collection"], tuple(r["window"])))
    if windows.keys() != answers.keys():
        raise ValueError("teacher record coverage differs from the window manifest")
    holdout = set(holdout)
    for key, w in windows.items():
        folder, nums = key
        pages = w["pages"]
        collection = corpus.collection_of(pages[0]["pdf"])
        split = w["split"]
        if (split == "holdout") != (collection in holdout):
            raise ValueError(f"inconsistent historical split for {folder}")
        if split == "holdout":
            former.add(collection)
        gaps = [(folder, n) for n in nums[:-1]]
        if len(nums) < 2 or any(y != x + 1 for x, y in zip(nums, nums[1:])):
            raise ValueError(f"non-consecutive context in {key}")
        records = [labels[gap] for gap in gaps]
        for g, left, right in zip(records, pages, pages[1:]):
            if (g["left"], g["right"], g["split"]) != (left["pdf"], right["pdf"], split):
                raise ValueError(f"gap manifest differs from window in {key}")
            if g["keep"] != (g["label_agree"] is not None):
                raise ValueError(f"agreement flags differ in {key}")
        agree = [g["label_agree"] for g in records]
        permissive = [g["label_start-trust"] for g in records]
        for rule, decisions in (("agree", agree), ("start-trust", permissive)):
            bucket = "whole" if all(decisions) else "partial" if any(decisions) else "empty"
            counts[f"all records {rule}"][bucket] += 1
        answer = answers[key]
        if answer["status"] != "ok":
            counts["teacher"]["failed"] += 1
            continue
        try:
            parse_answer(answer["result"], list(nums))
        except (ParseError, ValueError, TypeError, KeyError):
            # Targets come from the frozen gap manifest and tagged page kinds. A malformed
            # status-ok reply cannot leak into the target. Its other covering windows supplied votes.
            counts["teacher"]["malformed_status_ok"] += 1
        counts["teacher"]["usable"] += 1

        for rule, decisions in (("agree", agree), ("start-trust", permissive)):
            bucket = "whole" if all(decisions) else "partial" if any(decisions) else "empty"
            counts[f"{split} {rule}"][bucket] += 1
            gap_ids[rule].update(gap for gap, decision in zip(gaps, decisions) if decision)
        if key in blocked:
            continue

        eligible = []
        if all(agree):
            if split == "train":
                eligible.append("strict-old")
            eligible.append("strict-all")
        if any(agree):
            eligible.append("masked-all")
        if all(permissive):
            eligible.append("permissive-all")
        if not eligible:
            continue

        for arm in eligible:
            decisions = permissive if arm == "permissive-all" else agree
            counts[arm]["windows"] += 1
            counts[arm]["former_holdout_windows"] += int(split == "holdout")
            if split == "holdout":
                former_by_arm[arm].add(collection)
            counts[arm]["supervised_gap_occurrences"] += sum(d is not None for d in decisions)
            counts[arm]["masked_gap_occurrences"] += sum(d is None for d in decisions)
            gap_ids[arm].update(gap for gap, d in zip(gaps, decisions) if d)
        text_mode = w["text"]
        if split == "holdout" and random.Random(answer["cache_key"]).random() < corpus.NO_TEXT_SHARE:
            text_mode = "none"
        rows.append({"box": folder, "window": list(nums), "prior_split": split, "text": text_mode,
                     "teacher_key": answer["cache_key"],
                     "arms": eligible, "pages": [{"n": p["n"], "pdf": p["pdf"], "jpeg": p["jpeg"],
                                                   "sha256": fingerprints[p["jpeg"]],
                                                   "kind": PHOTO_KINDS.get(p["label"], "document")}
                                                  for p in pages],
                     "agree": agree, "start-trust": permissive,
                     "p_new": [g["p_new"] for g in records]})
    random.Random(corpus.SEED).shuffle(rows)
    report = {"counts": counts, "distinct_gaps": {key: len(gaps) for key, gaps in gap_ids.items()},
              "former_holdout_collections": len(holdout), "former_holdout_with_windows": len(former),
              "former_holdout_collections_by_arm": {arm: len(former_by_arm[arm]) for arm in ARMS}}
    return rows, report


def build(args):
    windows = read_rows(args.windows)
    sources = sorted({p["jpeg"] for w in windows for p in w["pages"]})
    evaluation = eval_inventory(args.public)
    with ThreadPoolExecutor(max_workers=4) as pool:
        fingerprints = dict(zip(sources, pool.map(sha256, (args.jpeg_root / source for source in sources))))
    blocked, audit = screen(windows, fingerprints, evaluation)
    rows, report = build_rows(windows, read_rows(args.labels), read_rows(args.answers),
                              json.loads(args.holdout.read_text()), blocked, fingerprints)
    report["duplicate_audit"] = audit
    report["input_sha256"] = {key: sha256(getattr(args, key)) for key in ("windows", "labels", "answers", "holdout")}
    report["evaluation_sha256"] = hashlib.sha256(json.dumps(evaluation, sort_keys=True).encode()).hexdigest()
    report["source_index_sha256"] = hashlib.sha256(json.dumps(fingerprints, sort_keys=True).encode()).hexdigest()
    args.out.mkdir(mode=0o700, parents=True)
    recipe = args.out / "recipes.jsonl"
    write_rows(recipe, rows)
    report["recipe_sha256"] = sha256(recipe)
    write_json(args.out / "summary.json", report)
    print(json.dumps(report, indent=2, sort_keys=True))


def target(row, arm):
    """Use the same reply format in all recipes. A disputed gap supplies no teacher answer or loss."""
    decisions = row["start-trust" if arm == "permissive-all" else "agree"]
    reply = '{"pages":' + json.dumps([{"page": p["n"], "kind": p["kind"]} for p in row["pages"]])
    reply += ',"boundaries":[\n'
    mask = []
    for i, (n, decision, prob) in enumerate(zip(row["window"], decisions, row["p_new"])):
        if i:
            reply += ',\n'
        if decision is None:
            mask.append([len(reply), len(reply) + len("null")])
            reply += "null"
        else:
            confidence = max(0.5, prob if decision == "new" else 1 - prob)
            reply += json.dumps({"between": [n, n + 1], "decision": "new" if decision == "new" else "continue",
                                 "confidence": round(confidence, 4), "cue": ""})
    return reply + "\n]}", mask


def materialize(args, *, image_only=False, archive_images=False, min_free_bytes=0, workers=1):
    from method_openrouter import image_jpeg

    recipe = args.pack / "recipes.jsonl"
    expected = json.loads((args.pack / "summary.json").read_text())["recipe_sha256"]
    if sha256(recipe) != expected:
        raise ValueError("comparison manifest differs from its recorded digest")
    recipes = read_rows(recipe)
    selected = {arm: [row for row in recipes if arm in row["arms"]][:args.limit] for arm in args.arm}
    if any(not rows for rows in selected.values()):
        raise ValueError("no training rows selected for at least one arm")
    args.out.mkdir(mode=0o700, parents=True)
    images = args.out / "images"
    sources = {}
    for rows in selected.values():
        for row in rows:
            for page in row["pages"]:
                dest = images / row["box"] / f"{page['n']}.jpg"
                rel = dest.relative_to(args.out)
                if ".." in rel.parts:
                    raise ValueError("image path escapes the training pack")
                src = args.jpeg_root / page["jpeg"]
                pinned = sources.setdefault(dest, (src, page["sha256"]))
                if pinned[1] != page["sha256"]:
                    raise ValueError(f"conflicting source JPEG for {dest.name}")

    def resized(item):
        dest, (src, digest) = item
        if sha256(src) != digest:
            raise ValueError(f"source JPEG changed for {dest.relative_to(images)}")
        return dest, image_jpeg(src, side=1024)

    def training_rows(rows, arm):
        for row in rows:
            nums = row["window"]
            text = "none" if image_only else row["text"]
            texts = [corpus.page_text_of(p["pdf"]) for p in row["pages"]] if text == "abbyy" else [None] * len(nums)
            prompt = corpus.window_prompt(nums, texts)
            if text == "abbyy":
                key = hashlib.sha256(json.dumps([row["box"], nums, prompt]).encode()).hexdigest()
                if key != row["teacher_key"]:
                    raise ValueError(f"cached OCR context changed for {row['box']} pages {nums}")
            reply, mask = target(row, arm)
            yield {"box": row["box"], "window": row["window"], "text": text,
                   "prompt": prompt, "target": reply, "target_mask": mask}

    output = tarfile.open(args.out / "images.tar", "x") if archive_images else nullcontext()
    with output as archive, ThreadPoolExecutor(max_workers=workers) as pool:
        items = list(sources.items())
        for start in range(0, len(items), 128):
            if min_free_bytes and shutil.disk_usage(args.out).free < min_free_bytes:
                raise OSError("stopped materialization at the requested free-disk floor")
            for dest, blob in pool.map(resized, items[start:start + 128]):
                if archive is None:
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    dest.write_bytes(blob)
                else:
                    info = tarfile.TarInfo(dest.relative_to(args.out).as_posix())
                    info.size = len(blob)
                    archive.addfile(info, io.BytesIO(blob))
            if workers > 1 and start % 2048 == 0:
                print(f"staged {min(start + 128, len(items))}/{len(items)} JPEGs", flush=True)
    for arm, rows in selected.items():
        out = args.out / arm
        out.mkdir()
        write_rows(out / "train.jsonl", training_rows(rows, arm))
        write_json(out / "data.json", {"images": "../images" if archive_images else str(images.resolve()),
                                     "arm": arm, "windows": len(rows), "source_recipe_sha256": expected})


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    sub = cli.add_subparsers(required=True)
    p = sub.add_parser("build")
    for option, default in (("windows", CACHE / "windows.jsonl"), ("labels", CACHE / "labels.jsonl"),
                            ("holdout", CACHE / "holdout.json"), ("answers", ANSWERS)):
        p.add_argument(f"--{option}", type=Path, default=default)
    p.add_argument("--public", nargs="+", type=Path, default=[PUBLIC / f"{name}.json" for name in
                                                            ("crest", "lincoln", "lincoln2")])
    p.set_defaults(command=build)
    q = sub.add_parser("materialize")
    q.add_argument("--pack", type=Path, required=True)
    q.add_argument("--arm", choices=ARMS, action="append", required=True)
    q.add_argument("--limit", type=int)
    q.add_argument("--image-only", action="store_true", help="exclude historical ABBYY text from every new row")
    q.add_argument("--archive-images", action="store_true", help="write one shared images.tar without a second image copy")
    q.add_argument("--min-free-gib", type=int, default=0, help="stop staging if free disk falls below this floor")
    q.add_argument("--workers", type=int, default=1, choices=range(1, 9))
    q.set_defaults(command=lambda a: materialize(a, image_only=a.image_only, archive_images=a.archive_images,
                                                 min_free_bytes=a.min_free_gib * 2**30, workers=a.workers))
    for cmd in (p, q):
        cmd.add_argument("--jpeg-root", type=Path, default=Path(corpus.JPEGS))
        cmd.add_argument("--out", type=Path, required=True)
    args = cli.parse_args()
    if getattr(args, "limit", None) is not None and args.limit < 1:
        cli.error("--limit must be positive")
    if getattr(args, "min_free_gib", 0) < 0:
        cli.error("--min-free-gib must be nonnegative")
    for root in (corpus.CS.CORPUS, corpus.JPEGS, args.jpeg_root, data.DATA_DIR, CACHE):
        if args.out.resolve().is_relative_to(Path(root).resolve()):
            cli.error("output must be outside source and frozen cache directories")
    args.command(args)


if __name__ == "__main__":
    main()
