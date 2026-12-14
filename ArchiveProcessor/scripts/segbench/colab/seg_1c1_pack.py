"""Build and verify the two local 1C-1 segmentation packs. No runtime or OCR calls."""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import hashlib
import io
import json
from pathlib import Path
import shutil
import sys
import tarfile
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import seg_general_data as general
import seg_kit_c3_data as kit
from method_openrouter import image_jpeg
from method_window import parse_answer

CACHE = general.CACHE.parent
PILOT = Path.home() / "Library/Application Support/Archive Suite/ArchiveSuite-Colab/packs/p02-seg-probe-16"
DEST = CACHE / "W46.seg-general-label-expand-gpu-20261213"
BENCH = "seg-1c1-kernel-bench-20261213"
ARM = "seg-1c1-arm-a-20261213"
TAG = "W46.seg-general-label-expand-gpu"
PINNED_PILOT = "876f7fb3ab71403bde020020daf3d4487fadb8ba8000f3d2b714d80893984348"


def page_hashes(rows):
    return {p["sha256"] for r in rows for p in r["pages"]}


def clean_pool(recipes, holdout, evaluation, panel):
    reserved = [r for r in recipes if r["prior_split"] == "holdout"]
    held_collections = {kit.collection(r) for r in [*reserved, *holdout]}
    held_keys = {(r["box"], tuple(r["window"])) for r in holdout}
    blocked_hashes = page_hashes([*reserved, *holdout])
    blocked_hashes.update(d for r in evaluation.values() for d in r["sha256"])
    blocked_hashes.update(d for r in panel for d in r["pages"])
    blocked_boxes = {r["private_box"] for r in panel}
    aliases = [general.collection_key(a) for r in evaluation.values() for a in r["aliases"]]
    return [
        r for r in recipes
        if "strict-old" in r["arms"] and r["prior_split"] == "train"
        and r["box"] not in blocked_boxes and kit.collection(r) not in held_collections
        and (r["box"], tuple(r["window"])) not in held_keys
        and not any(
            p["sha256"] in blocked_hashes or any(a in general.collection_key(str(Path(p["pdf"]).parent))
                                                for a in aliases)
            for p in r["pages"]
        )
    ]


def agreed_target(row, answer):
    """Preserve frozen labels and photo kinds. Require a matching, non-empty teacher cue per gap."""
    nums = row["window"]
    parsed = parse_answer(answer, nums)
    reply, mask = general.target(row, "strict-old")
    if mask:
        raise ValueError("masked strict-old target")
    target = json.loads(reply)
    for gap in target["boundaries"]:
        teacher = parsed["boundaries"][gap["between"][0]]
        cue = " ".join(teacher["cue"].split())
        if not cue or gap["decision"] != teacher["decision"]:
            raise ValueError("teacher cue missing or incompatible with agreed decision")
        gap["cue"] = cue
    return json.dumps(target, ensure_ascii=False)


def pick(rows, count, salt):
    """Spread a quota across collections and through each collection's page order."""
    by = defaultdict(list)
    for r in rows:
        by[kit.collection(r)].append(r)
    if len(rows) < count:
        raise ValueError(f"{salt}: only {len(rows)} windows for {count} slots")
    quota = kit.quotas({c: len(v) for c, v in by.items()}, count)
    # Square-root quotas can tie at the cutoff. Fill remaining slots in fixed hash order.
    remainder = count - sum(quota.values())
    for group in sorted(by, key=lambda c: kit.unit(salt, c)):
        if remainder and quota[group] < len(by[group]):
            quota[group] += 1
            remainder -= 1
    if remainder:
        raise ValueError("quota fill failed")
    return [r for c in sorted(by) for r in kit.spread(
        sorted(by[c], key=lambda r: (r["box"], r["window"])), quota[c])]


def balanced_split(rows, vision_dir):
    collections = sorted({kit.collection(r) for r in rows}, key=lambda c: kit.unit("1c1-validation", c))
    validation = set(collections[:len(collections) // 5])
    splits = {}
    for name, size, reserve in (("train", 1000, False), ("val", 100, True)):
        source = [r for r in rows if (kit.collection(r) in validation) == reserve]
        result = []
        for has_start, vision_count in ((True, (3 * size + 4) // 8), (False, 3 * size // 8)):
            candidates = [r for r in source if ("new" in r["agree"]) == has_start]
            ready = [r for r in candidates if all((vision_dir / f"{p['sha256']}.txt").is_file()
                                                     for p in r["pages"])]
            salt = (name, has_start)
            vision = pick(ready, vision_count, salt)
            picked = {r["teacher_key"] for r in vision}
            images = pick([r for r in candidates if r["teacher_key"] not in picked],
                          size // 2 - vision_count, (salt, "images"))
            result.extend((r, "vision") for r in vision)
            result.extend((r, "none") for r in images)
        splits[name] = sorted(result, key=lambda item: kit.unit("1c1-order", item[0]["teacher_key"]))
    train, val = ([r for r, _ in part] for part in splits.values())
    if page_hashes(train) & page_hashes(val) or {kit.collection(r) for r in train} & {kit.collection(r) for r in val}:
        raise ValueError("training and validation overlap")
    return splits


def prepare_arm(out, *, image_archive=None):
    root = CACHE / "W46.seg-general-data"
    recipe = root / "recipes.jsonl"
    summary = json.loads((root / "summary.json").read_text())
    holdout = kit.CACHE / "selection/holdout.jsonl"
    shelf = CACHE / "W46.seg-general-eval-ship/panel/panel.json"
    panel = json.loads(shelf.read_text())
    expected = {recipe: summary["recipe_sha256"], holdout: panel["inventory_sha256"][holdout.name],
                general.ANSWERS: summary["input_sha256"]["answers"]}
    for path, digest in expected.items():
        if general.sha256(path) != digest:
            raise ValueError(f"changed frozen input: {path.name}")
    evaluation = general.eval_inventory([general.PUBLIC / f"{n}.json" for n in ("crest", "lincoln", "lincoln2")])
    eval_digest = hashlib.sha256(json.dumps(evaluation, sort_keys=True).encode()).hexdigest()
    if eval_digest != summary["evaluation_sha256"]:
        raise ValueError("frozen Mac screen or development boxes changed")
    if [(r["id"], len(r["pages"])) for r in panel["boxes"]] != [(f"box-{n:02}", 72) for n in range(1, 6)]:
        raise ValueError("expected five frozen 72-page boxes")
    pool = clean_pool(general.read_rows(recipe), general.read_rows(holdout), evaluation, panel["boxes"])
    if len(pool) != 5850:
        raise ValueError(f"Action 3 audit expected 5,850 clean strict-old windows, found {len(pool)}")
    pool, dropped = kit.dedup(pool)
    answers = {r["cache_key"]: r["result"] for r in general.read_rows(general.ANSWERS) if r["status"] == "ok"}
    targets = {}
    for r in pool:
        try:
            targets[r["teacher_key"]] = agreed_target(r, answers[r["teacher_key"]])
        except (ValueError, TypeError, KeyError):
            continue
    usable = [r for r in pool if r["teacher_key"] in targets]
    splits = balanced_split(usable, kit.VISION)

    sources = {}
    stats = {"audited_windows": 5850, "deduplicated": dropped, "cue_compatible_windows": len(usable),
             "evaluation_sha256": eval_digest, "panel_sha256": general.sha256(shelf),
             "input_sha256": {p.name: d for p, d in expected.items()}, "splits": {}}
    for name, selected in splits.items():
        rows = []
        collections = Counter()
        for r, modality in selected:
            texts = [kit.vision_text(p["sha256"]) for p in r["pages"]] if modality == "vision" else [None] * len(r["pages"])
            if modality == "vision" and not any(texts):
                raise ValueError("Vision assignment has no OCR text")
            rows.append({"box": r["box"], "window": r["window"], "text": modality,
                         "prompt": general.corpus.window_prompt(r["window"], texts), "target": targets[r["teacher_key"]]})
            collections[kit.collection(r)] += 1
            for p in r["pages"]:
                rel = f"images/{r['box']}/{p['n']}.jpg"
                previous = sources.setdefault(rel, (p["jpeg"], p["sha256"]))
                if previous[1] != p["sha256"]:
                    raise ValueError("conflicting image fingerprints")
        general.write_rows(out / "train" / f"{name}.jsonl", rows)
        stats["splits"][name] = {**counts(rows), "collections": len(collections),
                                "top3_share": kit.top_share(collections)}
    print(json.dumps(stats, indent=2), flush=True)
    if image_archive is not None:
        for name in splits:
            if general.sha256(out / "train" / f"{name}.jsonl") != general.sha256(
                image_archive.parent / "train" / f"{name}.jsonl"
            ):
                raise ValueError("pre-rendered images belong to different selection rows")
        shutil.copyfile(image_archive, out / "images.tar")
        return stats
    with tarfile.open(out / "images.tar", "x") as archive:
        root = Path(general.corpus.JPEGS).resolve(strict=True)
        for relative, (source, digest) in sorted(sources.items()):
            path = (root / source).resolve(strict=True)
            if not path.is_relative_to(root) or general.sha256(path) != digest:
                raise ValueError(f"changed source image: {relative}")
            blob = image_jpeg(path, side=1024)
            info = tarfile.TarInfo(relative)
            info.size = len(blob)
            archive.addfile(info, io.BytesIO(blob))
    return stats


def counts(rows):
    targets = [json.loads(r["target"]) for r in rows]
    labels = [t["boundaries"] for t in targets]
    return {
        "windows": len(rows), "modality": dict(Counter(r["text"] for r in rows)),
        "window_class": dict(Counter("has_start" if any(g["decision"] == "new" for g in b)
                                     else "continue_only" for b in labels)),
        "boundary_class": dict(Counter(g["decision"] for b in labels for g in b)),
        "page_kind": dict(Counter(p["kind"] for t in targets for p in t["pages"])),
        "masked_gap_occurrences": sum(len(r.get("target_mask", [])) for r in rows),
    }


def verify(out):
    from PIL import Image

    freeze = json.loads((out / "freeze.json").read_text())
    files = {"images.tar", "pack-type.json", "train/train.jsonl", "train/data.json",
             "train_seg.py", "seg_1c1_runtime.py", "run_pack_remote.py", "run_pack.ipynb"}
    if out.name == ARM:
        files.add("train/val.jsonl")
    elif out.name != BENCH:
        raise ValueError("unknown 1C-1 pack name")
    if set(freeze["files"]) != files:
        raise ValueError("unexpected 1C-1 payload roster")
    for rel, digest in freeze["files"].items():
        candidate = out / rel
        if candidate.is_symlink() or not candidate.resolve().is_relative_to(out.resolve()) or general.sha256(candidate) != digest:
            raise ValueError(f"pack digest mismatch: {rel}")
    cfg = json.loads((out / "pack-type.json").read_text())
    sets = {}
    for name in cfg["splits"]:
        rows = general.read_rows(out / "train" / f"{name}.jsonl")
        if len(rows) != cfg["splits"][name] or len({(r["box"], tuple(r["window"])) for r in rows}) != len(rows):
            raise ValueError(f"wrong {name} count or duplicate windows")
        for r in rows:
            parse_answer(r["target"], r["window"])
            if not r["box"].isascii() or not r["box"].isalnum():
                raise ValueError("unsafe image key")
        expected_mix = {"vision": len(rows) * 3 // 4, "none": len(rows) // 4}
        stats = counts(rows)
        if stats["modality"] != expected_mix or (
            out.name == ARM and (stats["window_class"] != {"has_start": len(rows) // 2, "continue_only": len(rows) // 2}
                                 or stats["masked_gap_occurrences"])
        ):
            raise ValueError(f"wrong {name} class or modality balance")
        sets[name] = {f"images/{r['box']}/{n}.jpg" for r in rows for n in r["window"]}
    if sets["train"] & sets.get("val", set()):
        raise ValueError("image path overlap across train and validation")
    with tarfile.open(out / "images.tar") as archive:
        members = archive.getmembers()
        if any(not m.isfile() for m in members) or len(members) != len(set().union(*sets.values())) or (
            {m.name for m in members} != set().union(*sets.values())
        ):
            raise ValueError("archive and row image rosters differ")
        for member in members:
            with Image.open(archive.extractfile(member)) as image:
                if image.format != "JPEG" or max(image.size) > 1024:
                    raise ValueError(f"wrong image format or size: {member.name}")
                image.load()
    return freeze


def build(name, dest, *, image_archive=None):
    pilot = json.loads((PILOT / "freeze.json").read_text())
    if general.sha256(PILOT / "freeze.json") != PINNED_PILOT:
        raise ValueError("unexpected P0-2 input ID")
    for rel, digest in pilot["files"].items():
        if general.sha256(PILOT / rel) != digest:
            raise ValueError(f"changed P0-2 input: {rel}")
    cfg = json.loads((PILOT / "pack-type.json").read_text())
    cfg.update(pack_type="seg-1c1", tag=TAG)
    cfg["pip"] = ["pillow==13.0.0" if spec == "pillow" else spec for spec in cfg["pip"]]
    dest.mkdir(parents=True, exist_ok=True, mode=0o700)
    if (dest / name).exists():
        raise ValueError(f"pack already exists: {dest / name}")
    with TemporaryDirectory(dir=dest, prefix=".build-") as temp:
        out = Path(temp) / name
        (out / "train").mkdir(parents=True, mode=0o700)
        out.chmod(0o700)
        if name == BENCH:
            for rel in ("images.tar", "train/train.jsonl"):
                shutil.copyfile(PILOT / rel, out / rel)
            cfg.update(mode="kernel-bench", splits={"train": 16}, baseline_s_per_window=27.79,
                       kernels=["causal-conv1d==1.7.0", "flash-linear-attention==0.6.1", "einops==0.8.1"])
            stats = {"p02_input_id": PINNED_PILOT, "splits": {"train": counts(general.read_rows(out / "train/train.jsonl"))}}
        else:
            cfg.update(mode="arm-a", splits={"train": 1000, "val": 100}, seeds=[41, 47],
                       merged_dtype="float32")
            cfg["train"]["save_every"] = 25
            stats = prepare_arm(out, image_archive=image_archive)
        general.write_json(out / "train/data.json", stats)
        general.write_json(out / "pack-type.json", cfg)
        for src in (HERE / "seg_1c1_runtime.py", HERE / "run_pack_remote.py",
                    HERE.parent / "institutional-compute/train_seg.py"):
            shutil.copyfile(src, out / src.name)
        browser_notebook(out)
        general.write_json(out / "freeze.json", {"files": {
            p.relative_to(out).as_posix(): general.sha256(p) for p in sorted(out.rglob("*")) if p.is_file()
        }})
        verify(out)
        out.rename(dest / name)
    print(f"Verified {dest / name}", flush=True)


def browser_notebook(out):
    source = f"""import os
from pathlib import Path
import subprocess
import sys
from google.colab import drive

drive.mount('/content/drive')
root = Path('/content/drive/MyDrive/ArchiveSuite-Colab')
pack = {out.name!r}
seed = 41  # For Arm A, run seed 47 in a second L4 session.
runner = root / 'packs' / pack / 'run_pack_remote.py'
subprocess.run([sys.executable, '-u', str(runner)],
               env={{**os.environ, 'DRIVE_ROOT': str(root), 'PACK_NAME': pack, 'SEG_1C1_SEED': str(seed)}},
               timeout={2160 if out.name == BENCH else 34800}, check=True)
"""
    general.write_json(out / "run_pack.ipynb", {
        "nbformat": 4, "nbformat_minor": 5,
        "metadata": {"kernelspec": {"display_name": "Python 3", "language": "python", "name": "python3"},
                     "accelerator": "GPU", "colab": {"gpuType": "L4"}},
        "cells": [{"cell_type": "code", "id": "run-pack", "metadata": {}, "execution_count": None,
                   "outputs": [], "source": source.splitlines(keepends=True)}],
    })


def stage_cli(source, dest):
    """Retain the original pack and reuse its frozen data with the sliced runner."""
    original = verify(source)
    scripts = {path.name: path for path in (
        HERE / "seg_1c1_runtime.py", HERE / "run_pack_remote.py",
        HERE.parent / "institutional-compute/train_seg.py",
    )}
    dest.mkdir(parents=True, exist_ok=True, mode=0o700)
    with TemporaryDirectory(dir=dest, prefix=".stage-") as temp:
        out = Path(temp) / ARM
        out.mkdir(mode=0o700)
        files = {}
        for rel, sha in original["files"].items():
            target = out / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            if rel in scripts:
                shutil.copyfile(scripts[rel], target)
                sha = general.sha256(target)
            else:
                target.hardlink_to(source / rel)
            files[rel] = sha
        general.write_json(out / "freeze.json", {"files": files})
        target = dest / ARM
        if target.exists():
            if verify(target) != {"files": files}:
                raise ValueError(f"Different CLI freeze already staged at {target}")
        else:
            verify(out)
            out.rename(target)
    print(f"Verified CLI pack {target} (freeze {general.sha256(target / 'freeze.json')})", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("build", "verify", "stage-cli"))
    parser.add_argument("name", choices=(BENCH, ARM))
    parser.add_argument("--dest", type=Path)
    args = parser.parse_args()
    if args.command == "build":
        build(args.name, args.dest or DEST / "packs")
    elif args.command == "stage-cli":
        if args.name != ARM:
            parser.error("stage-cli only applies to Arm A")
        stage_cli(DEST / "packs" / ARM, args.dest or DEST / "cli" / "packs")
    else:
        print(json.dumps(verify((args.dest or DEST / "packs") / args.name), indent=2))


if __name__ == "__main__":
    main()
