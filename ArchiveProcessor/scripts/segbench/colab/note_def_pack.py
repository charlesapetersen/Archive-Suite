#!/usr/bin/env python3
"""Freeze and preflight the Priority 1B definition-reader packs without model calls."""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import io
import json
import os
from pathlib import Path
import random
import re
import shutil
import sys
import tarfile
import tempfile

from PIL import Image, ImageDraw, ImageFont, ImageOps

HERE = Path(__file__).resolve().parent
if (HERE.parent / "note_link_vlm_common.py").exists():
    sys.path.insert(0, str(HERE.parent))

import note_def_contract as task
import note_link_split as split

PACK_TYPE = "note-def-reader"
SMOKE_PACK = "w52-1b-0-definition-smoke"
ARCHIVAL_DRY_RUN = "archival-dry-run"
VOLUME = Path("/Volumes/Archive Test")
OFFLOAD = VOLUME / "ArchiveSuiteRehearsal-offload/W52.note-link-def-1b-pack"
HISTORICAL_TRIALS = OFFLOAD.parent / "W52.proc-note-link-vlm-localize"
HISTORICAL_RECOVERY = (Path.home() / "Library/Caches/ArchiveSuiteRehearsal"
                       / "W52.note-link-v3-1a0/candidate")
HISTORICAL_PROOF = "historical-v2-pixels.json"
# Owner call, Dec 16: preserve all eight work identities and compare every recoverable pixel fingerprint.
HISTORICAL_WORK_SHA = "1257937c4b1000441e744042a633841d581873aa58fad5a071505e9f5cb093a2"
HISTORICAL_RECOVERED_SHA = "c6bc89aeef2786f932dfbd52ad165bea0abc00828468b5ca9911c8ce79fc5c30"
SUPPORT = ("note_def_pack.py", "note_def_contract.py", "note_def_train.py",
           "note_link_split.py", "note_link_vlm_common.py", "note_link_vlm_v2_train.py")
# Free space kept on the internal disk while a pack freezes. The pack is staged on Archive Test and only the small
# recovered-crop cache is read internally, so this is a margin, not room the build fills (owner, Dec 16: lowered
# from 45 GB, which had no recorded basis and held the item at 39.9 GB free).
MIN_RESERVE = 10_000_000_000
MODES = {"smoke": (20, 8), ARCHIVAL_DRY_RUN: (20, 8), "standalone": (2000, 250)}
SHIFT_OFFSETS = ((25, -17), (-25, 17))
# The historical crops and reserved source-page sample are distinct proofs.
RESERVED_POOL_NAMES = (
    "v2_val", "prior_diagnostic_5", "w52_sealed8_diagnostic_only",
    "def_router_final_7", "numbered_endnotes_7", "numbered_endnotes_live",
    "permanent_printed_note_holdouts", "permanent_citation_holdouts",
    "v3_sealed_test", "v3_frozen_val", "v3_pilot", "v2_val_full_crops",
    "diagnostic_44_crops", "historical_exclusions",
)
MASTER_POOL_MINIMUMS = {
    "v2_val": 8, "prior_diagnostic_5": 5, "w52_sealed8_diagnostic_only": 8,
    "def_router_final_7": 7, "numbered_endnotes_7": 7, "numbered_endnotes_live": 7,
    "permanent_printed_note_holdouts": 9, "permanent_citation_holdouts": 9,
    "v3_sealed_test": 12,
}


def write_json(path: Path, data) -> None:
    path.write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")


def write_rows(path: Path, rows: list[dict]) -> None:
    path.write_text("".join(json.dumps(row, sort_keys=True) + "\n" for row in rows))


def canonical_sha(data) -> str:
    return hashlib.sha256(json.dumps(data, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def fingerprints(path: Path, image) -> dict:
    return {"image_sha256": task.sha256(path), "decoded_rgb_sha256": task.rgb_sha256(image),
            "dhash": task.common.dhash_image(image)}


def signatures(record: dict) -> tuple[str, str, int]:
    png = record.get("png_sha256") or record["image_sha256"]
    rgb = record["decoded_rgb_sha256"]
    perceptual = record["dhash"]
    if (not re.fullmatch(r"[0-9a-f]{64}", png)
            or not re.fullmatch(r"[0-9a-f]{64}", rgb)
            or not re.fullmatch(r"[0-9a-f]{16}", perceptual)):
        raise ValueError("invalid fingerprint")
    return png, rgb, int(perceptual, 16)


def pixel_overlap(left, right) -> bool:
    return left[0] == right[0] or left[1] == right[1] or (left[2] ^ right[2]).bit_count() <= 6


def make_historical_proof() -> dict:
    recovered = []
    for row in task.load_rows(HISTORICAL_RECOVERY / "historical_val_candidates.jsonl"):
        path = HISTORICAL_RECOVERY / row["image_rel"]
        if path.is_symlink() or path.resolve().parent != (HISTORICAL_RECOVERY / "images").resolve():
            raise ValueError("Invalid recovered historical crop path")
        recovered.append(fingerprints(path, task.common.load_image_rgb(path)))
    trials = []
    for pack in sorted(HISTORICAL_TRIALS.glob("v2-pack-*")):
        archive = pack / "images.tar"
        sha = task.sha256(archive)
        if sha != json.loads((pack / "freeze.json").read_text())["files"]["images.tar"]:
            raise ValueError(f"Historical trial archive differs from its freeze: {pack.name}")
        crops = {}
        with tarfile.open(archive) as tar:
            for member in tar:
                if member.isfile():
                    data = tar.extractfile(member).read()
                    with Image.open(io.BytesIO(data)) as image:
                        rgb = ImageOps.exif_transpose(image).convert("RGB")
                        image_sha = hashlib.sha256(data).hexdigest()
                        crops[image_sha] = {"image_sha256": image_sha,
                                            "decoded_rgb_sha256": task.rgb_sha256(rgb),
                                            "dhash": task.common.dhash_image(rgb)}
        trials.append({"archive_sha256": sha, "crops": [crops[key] for key in sorted(crops)]})
    return {"recovered": sorted(recovered, key=lambda f: f["image_sha256"]), "trials": trials}


def audit_historical_proof(proof: dict, works: list, rows: dict) -> dict:
    identities = sorted(sorted(split.identities(work)) for work in works)
    if len(works) != 8 or canonical_sha(identities) != HISTORICAL_WORK_SHA:
        raise ValueError("UNVERIFIED: historical v2 work roster differs from the eight registered works")
    recovered = proof["recovered"]
    if len(recovered) != 70 or canonical_sha(recovered) != HISTORICAL_RECOVERED_SHA:
        raise ValueError("UNVERIFIED: recovered historical v2 crops differ from the 70 verified crops")
    trials = proof["trials"]
    hashes = {trial["archive_sha256"] for trial in trials}
    if (len(trials) != 2 or len(hashes) != 2 or any(not re.fullmatch(r"[0-9a-f]{64}", sha) for sha in hashes)
            or sorted(len(trial["crops"]) for trial in trials) != [30, 60]):
        raise ValueError("UNVERIFIED: need both frozen v2 trial archives (30 and 60 crops)")
    crops = set(map(signatures, recovered))
    for trial in trials:
        crops.update(map(signatures, trial["crops"]))
    if len(crops) != 100 or len({crop[0] for crop in crops}) != 100:
        raise ValueError("UNVERIFIED: historical v2 crop union differs from the 100 verified fingerprints")
    comparisons = 0
    for role in ("train", "val"):
        for row in rows[role]:
            candidate = signatures(row)
            if any(pixel_overlap(candidate, crop) for crop in crops):
                raise ValueError(f"{role} crop collision with v2 historical crops")
            comparisons += len(crops)
    return {"available_original_crops": 70, "unavailable_original_crops": 107,
            "trial_archives": sorted(hashes), "distinct_crops": len(crops), "comparisons": comparisons}


def dataset_audit(rows: dict, sources: dict, reserved: dict, historical: dict | None = None) -> dict:
    """Whole-book and pixel firewall. Unknown or uncovered pools fail closed."""
    current = {role: list(sources[role].values()) for role in ("train", "val")}
    split.verify_all_pairs_disjoint(current, require_nonempty_pools=current)
    if historical is not None and "v2_val_full_crops" in reserved:
        raise ValueError("Historical crop proof must use either the complete export or the recovered set")
    for name in RESERVED_POOL_NAMES:
        if name == "v2_val_full_crops" and historical is not None:
            continue
        pool = reserved.get(name, {})
        if not pool.get("works") or not pool.get("fingerprints"):
            raise ValueError(f"UNVERIFIED: missing work or pixel coverage for {name}")
        kinds = {f.get("kind") for f in pool["fingerprints"]}
        # The individually frozen crop rosters have no independent page export.
        needed = {"crop"} if name.endswith("_crops") else {"page", "crop"}
        if kinds != needed:
            raise ValueError(f"UNVERIFIED: incomplete pixel domains for {name}")
    counts = {}
    for name, pool in reserved.items():
        identities = {(kind, val) for work in pool["works"] for kind, val in split.identities(work)}
        work_keys = {work.get("work_key", work["attachment_key"]) for work in pool["works"]}
        if len(work_keys) < MASTER_POOL_MINIMUMS.get(name, 1):
            raise ValueError(f"UNVERIFIED: insufficient registered works for {name}")
        covered = {kind: set() for kind in ("page", "crop")}
        by_kind = {kind: [] for kind in covered}
        for fp in pool["fingerprints"]:
            key = fp["work_key"]
            if key not in work_keys:
                raise ValueError(f"Unregistered fingerprint in {name}")
            covered[fp["kind"]].add(key)
            by_kind[fp["kind"]].append(signatures(fp))
        coverage_incomplete = any(keys != work_keys for keys in covered.values() if keys)
        expected_count = {"diagnostic_44_crops": 44, "v2_val_full_crops": 177}.get(name)
        if coverage_incomplete or (expected_count and len(by_kind["crop"]) != expected_count):
            raise ValueError(f"UNVERIFIED: incomplete frozen roster for {name}")
        pairs = Counter()
        for role, works in current.items():
            if any(split.identities(work) & identities for work in works):
                raise ValueError(f"{role} work-family collision with {name}")
            for row in rows[role]:
                for kind, candidate in (("crop", signatures(row)), ("page", signatures(row["parent_fingerprints"]))):
                    pairs[kind] += len(by_kind[kind])
                    if any(pixel_overlap(candidate, fp) for fp in by_kind[kind]):
                        raise ValueError(f"{role} {kind} collision with {name}")
        counts[name] = {"works": len(work_keys), "pages": len(by_kind["page"]),
                        "crops": len(by_kind["crop"]), "comparisons": dict(pairs)}
    train, val = rows["train"], rows["val"]
    for a in train:
        for b in val:
            for name in ("crop", "parent"):
                left, right = (a, b) if name == "crop" else (a["parent_fingerprints"], b["parent_fingerprints"])
                if pixel_overlap(signatures(left), signatures(right)):
                    raise ValueError(f"train/val {name} collision")
    result = {"status": "DISJOINT", "pools": counts, "train_val_pairs_per_domain": len(train) * len(val)}
    if historical is not None:
        page_fingerprints = {signatures(fp) for fp in reserved["v2_val"]["fingerprints"] if fp["kind"] == "page"}
        if len({fp[0] for fp in page_fingerprints}) < 16:
            raise ValueError("UNVERIFIED: incomplete historical v2 parent-page sample")
        result["historical_v2_pixels"] = audit_historical_proof(historical, reserved["v2_val"]["works"], rows)
    return result


def resolve_image(pack: Path, row: dict) -> Path:
    rel = row["image_rel"]
    if rel != f"images/{row['image_sha256']}.png":
        raise ValueError("image filename must be content-addressed")
    path = pack / rel
    if path.is_symlink() or path.resolve().parent != (pack / "images").resolve():
        raise ValueError("invalid image path")
    return path


def verify_shift(pack: Path, row: dict, parent: dict) -> None:
    dx, dy = row["shift"]
    if any(type(n) is not int or n == 0 or abs(n) > 32 for n in (dx, dy)):
        raise ValueError("invalid dry-run shift")
    source = task.common.load_image_rgb(resolve_image(pack, parent))
    shifted = task.common.load_image_rgb(resolve_image(pack, row))
    expected = Image.new("RGB", source.size, "white")
    expected.paste(source, (dx, dy))
    if shifted.size != source.size or shifted.tobytes() != expected.tobytes():
        raise ValueError("shifted pixels differ from the parent translation")
    targets = [{"label": t["label"], "box": [n + d for n, d in zip(t["box"], (dx, dy) * 2)]}
               for t in parent["targets"]]
    if row["targets"] != targets:
        raise ValueError("shifted targets differ from the parent translation")


def preflight(pack: Path) -> dict:
    freeze = json.loads((pack / "freeze.json").read_text())
    files = freeze["files"]
    for name, sha in files.items():
        path = pack / name
        if pack.resolve() not in path.resolve().parents or path.is_symlink() or task.sha256(path) != sha:
            raise ValueError(f"frozen file mismatch: {name}")
    meta = json.loads((pack / "colab-pack.json").read_text())
    mode = meta["mode"]
    expected_meta = recipe(mode, meta["seed"])
    if ("colab-pack.json" not in files or meta != expected_meta
            or set(SUPPORT) - files.keys() or freeze["prompt_sha256"] != task.PROMPT_HASHES):
        raise ValueError("frozen recipe, dependencies or prompts differ")
    report = {"state": "PASS", "mode": mode, "input_id": task.sha256(pack / "freeze.json"), "splits": {}}
    manifests = {name: task.load_rows(pack / f"{name}.jsonl") for name in ("train", "val", "shifted")}
    seen = set()
    for name, rows in manifests.items():
        if f"{name}.jsonl" not in files:
            raise ValueError("unfrozen manifest")
        counts = Counter()
        for row in rows:
            if row["task_id"] != task.TASK or row["split"] != name or row["id"] in seen:
                raise ValueError("wrong task or split, or duplicate row ID")
            if row["prompt_sha256"] != task.PROMPT_HASHES[task.TASK]:
                raise ValueError("row prompt differs")
            if row["id"] != canonical_sha({k: v for k, v in row.items() if k != "id"}):
                raise ValueError("row lineage or label digest differs")
            path = resolve_image(pack, row)
            if row["image_rel"] not in files or row["image_sha256"] != files[row["image_rel"]]:
                raise ValueError("image is missing from freeze")
            image = task.common.load_image_rgb(path)
            target = task.normalized_targets(row["targets"], image.size)
            if any(row[k] != v for k, v in fingerprints(path, image).items()):
                raise ValueError("image fingerprint drift")
            if target and task.parse(json.dumps(target), image)[1] != "accepted":
                raise ValueError("definition target fails line geometry or ink check")
            counts["starts"] += len(target)
            counts["hard_negatives"] += not target
            seen.add(row["id"])
        report["splits"][name] = {"crops": len(rows), **counts}
    train, val, shifted = (manifests[name] for name in ("train", "val", "shifted"))
    train_works, val_works = ({r["work_key"] for r in rows} for rows in (train, val))
    if train_works & val_works:
        raise ValueError("train/val work overlap")
    if any(pixel_overlap(a, b) for a in map(signatures, train) for b in map(signatures, val)):
        raise ValueError("train/val crop overlap")
    min_train, min_val = MODES[mode]
    if not min_train <= len(train) <= 2500 or not min_val <= len(val) <= 275:
        raise ValueError("crop counts outside the recipe")
    for name in ("train", "val"):
        stats = report["splits"][name]
        if not 0.25 <= stats["hard_negatives"] / stats["crops"] <= 0.35:
            raise ValueError("hard negatives must make up roughly 30% of each split")
    if mode in {"smoke", ARCHIVAL_DRY_RUN}:
        parents = {r["id"]: r for r in train}
        if len(shifted) != 12 or not any(r.get("body_empty_control") for r in val):
            raise ValueError("dry run needs 12 shifts and an identical-crop validation control")
        for row in shifted:
            verify_shift(pack, row, parents[row["shift_parent_id"]])
    if mode == "smoke":
        if any(not row["work_key"].startswith("synthetic:") for rows in manifests.values() for row in rows):
            raise ValueError("smoke packs accept generated fixtures only")
    else:
        for name in ("source-registry.json", "reserved.json", "admission.json"):
            if name not in files:
                raise ValueError(f"unfrozen proof: {name}")
        if mode == ARCHIVAL_DRY_RUN:
            if (len(train), len(val)) != MODES[mode]:
                raise ValueError("archival dry run needs exactly 20 train and 8 validation crops")
            if not any(row.get("body_empty_control") and row["targets"] for row in val):
                raise ValueError("archival dry run needs a positive identical-crop validation control")
            by_parent = {}
            for row in shifted:
                parent = parents[row["shift_parent_id"]]
                if not parent["targets"] or row["work_key"] != parent["work_key"]:
                    raise ValueError("dry-run shift parent must be a positive crop from the same work")
                by_parent.setdefault(parent["id"], []).append(tuple(row["shift"]))
            if len(by_parent) != 6 or any(sorted(shifts) != sorted(SHIFT_OFFSETS) for shifts in by_parent.values()):
                raise ValueError("archival dry run needs both fixed offsets for each of six parents")
        elif shifted:
            raise ValueError("shifted rehearsal rows may not enter standalone training")
        sources = json.loads((pack / "source-registry.json").read_text())
        for role in ("train", "val"):
            for row in manifests[role]:
                source = sources[role][row["work_key"]]
                if row["source_pdf_sha256"] != source["sha256"] or row["physical_page"] < 1:
                    raise ValueError("source lineage mismatch")
                if (row["review"] != "independently_pixel_reviewed" or not row["lineage"]
                        or row["work_key"].startswith("synthetic:")):
                    raise ValueError("unreviewed definition crop")
        reserved = json.loads((pack / "reserved.json").read_text())
        historical = json.loads((pack / HISTORICAL_PROOF).read_text()) if HISTORICAL_PROOF in files else None
        audit = dataset_audit(manifests, sources, reserved, historical)
        if json.loads((pack / "admission.json").read_text()) != audit:
            raise ValueError("admission receipt drift")
        report["admission"] = audit
    return report


def recipe(mode: str, seed: int) -> dict:
    if mode not in MODES or type(seed) is not int:
        raise ValueError("invalid recipe")
    return {
        "pack_type": PACK_TYPE, "mode": mode, "model": task.MODEL, "revision": task.REVISION,
        "task_id": task.TASK, "coord_mode": task.COORD_MODE, "min_pixels": task.MIN_PIXELS,
        "max_pixels": task.MAX_PIXELS, "patch_size": task.PATCH_SIZE, "seed": seed,
        "epochs": 2 if mode == "standalone" else 8, "rank": 16, "lora_alpha": 32,
        "grad_accum": 8 if mode == "standalone" else 4, "save_every": 8,
        "learning_rate": 0.0001, "max_new_tokens": 512, "resume": True,
    }


def add_image(pack: Path, image, row: dict) -> dict:
    with tempfile.NamedTemporaryFile(dir=pack, suffix=".png") as tmp:
        image.save(tmp.name, format="PNG")
        path = Path(tmp.name)
        row.update(fingerprints(path, image))
        row["image_rel"] = f"images/{row['image_sha256']}.png"
        shutil.copyfile(path, pack / row["image_rel"])
    row.update(task_id=task.TASK, prompt_sha256=task.PROMPT_HASHES[task.TASK])
    return {**row, "id": canonical_sha(row)}


def make_archival_shifts(pack: Path, train: list[dict]) -> list[dict]:
    """Translate six reviewed training crops while keeping every target fully visible."""
    shifted = []
    for row in train:
        if not row["targets"]:
            continue
        image = task.common.load_image_rgb(resolve_image(pack, row))
        margin_x, margin_y = SHIFT_OFFSETS[0]
        if any(
            x0 < margin_x or y0 < abs(margin_y) or x1 > image.width - margin_x
            or y1 > image.height - abs(margin_y)
            for x0, y0, x1, y1 in (target["box"] for target in row["targets"])
        ):
            continue
        for dx, dy in SHIFT_OFFSETS:
            canvas = Image.new("RGB", image.size, "white")
            canvas.paste(image, (dx, dy))
            targets = [
                {"label": target["label"], "box": [n + d for n, d in zip(target["box"], (dx, dy) * 2)]}
                for target in row["targets"]
            ]
            shifted.append(add_image(pack, canvas, {
                "split": "shifted", "work_key": row["work_key"], "targets": targets,
                "shift_parent_id": row["id"], "shift": [dx, dy],
            }))
        if len(shifted) == 12:
            return shifted
    raise ValueError("fewer than six reviewed positive crops support both translations")


def make_smoke(pack: Path) -> None:
    font = ImageFont.load_default(size=24)
    rng = random.Random(52010)
    rows = {"train": [], "val": [], "shifted": []}
    for name, total, negatives in (("train", 20, 6), ("val", 8, 2)):
        for index in range(total):
            validation = name == "val"
            image = Image.new("RGB", (704, 320) if validation else (640, 224), "white")
            draw = ImageDraw.Draw(image)
            x, y = rng.randrange(62, 240), rng.randrange(45, 153)
            if validation:
                draw.text((460, 17), "NOTES", fill="black", font=font)
                draw.text((110, 225), "continued on the facing page", fill="black", font=font)
                draw.text((560, 270), str(160 + index), fill="black", font=font)
            label = (["*", "†", "‡", "§"][index % 4] if index % 3 == 0
                     else str(rng.randrange(1, 230)))
            targets = []
            if index >= negatives:
                prefix = f"{label}  {rng.choice(['See sample', 'Compare figure', 'Consult record', 'See appendix'])}"
                box = draw.textbbox((x, y), prefix, font=font)
                draw.text((x, y), prefix + " for context.", fill="black", font=font)
                draw.text((x+8, y+30), "Continuation of the note.", fill="black", font=font)
                targets = [{"label": label, "box": list(box)}]
            else:
                draw.text((x, y), f"Table {index+1}.   {rng.randrange(100, 900)}",
                          fill="black", font=font)
            row = add_image(pack, image, {
                "split": name, "work_key": f"synthetic:{name}:{index}", "targets": targets,
                "body_empty_control": bool(targets),
            })
            rows[name].append(row)
            if name == "train" and negatives <= index < negatives + 6:
                for dx, dy in SHIFT_OFFSETS:
                    canvas = Image.new("RGB", image.size, "white")
                    canvas.paste(image, (dx, dy))
                    targets = [{"label": t["label"], "box": [n+d for n, d in zip(t["box"], (dx, dy)*2)]}
                               for t in row["targets"]]
                    rows["shifted"].append(add_image(pack, canvas, {
                        "split": "shifted", "work_key": row["work_key"], "targets": targets,
                        "shift_parent_id": row["id"], "shift": [dx, dy],
                    }))
    for name, data in rows.items():
        write_rows(pack / f"{name}.jsonl", data)


def freeze_pack(root: Path, name: str, mode: str, seed: int, intake: Path | None) -> dict:
    if os.uname().sysname == "Darwin":
        if root.resolve() != OFFLOAD.resolve() or not os.path.ismount(VOLUME):
            raise ValueError("use the mounted external Priority 1B staging root")
        if shutil.disk_usage(Path.home()).free <= MIN_RESERVE:
            raise ValueError(f"internal free space is below the {MIN_RESERVE // 1_000_000_000} GB floor")
        if intake and not intake.resolve().is_relative_to(root.resolve()):
            raise ValueError("private intake must be under the external staging root")
    packs = root / "packs"
    packs.mkdir(mode=0o700, exist_ok=True)
    final = packs / name
    if final.exists():
        result = preflight(final)
        if result["mode"] != mode or json.loads((final / "colab-pack.json").read_text())["seed"] != seed:
            raise ValueError("existing pack has different settings")
        return result
    with tempfile.TemporaryDirectory(dir=packs, prefix=".staging-") as tmp:
        pack = Path(tmp) / name
        (pack / "images").mkdir(parents=True)
        if mode == "smoke":
            make_smoke(pack)
        else:
            if intake is None:
                raise ValueError("archival pack needs a reviewed private intake")
            rows = {role: task.load_rows(intake / f"{role}.jsonl") for role in ("train", "val")}
            sources = json.loads((intake / "source-registry.json").read_text())
            reserved = json.loads((intake / "reserved.json").read_text())
            historical = None
            if "v2_val_full_crops" not in reserved:
                historical = make_historical_proof()
                write_json(pack / HISTORICAL_PROOF, historical)
            write_json(pack / "admission.json", dataset_audit(rows, sources, reserved, historical))
            for name_in in ("train.jsonl", "val.jsonl", "source-registry.json", "reserved.json"):
                shutil.copyfile(intake / name_in, pack / name_in)
            for row in rows["train"] + rows["val"]:
                path = resolve_image(intake, row)
                shutil.copyfile(path, pack / row["image_rel"])
            shifted = make_archival_shifts(pack, rows["train"]) if mode == ARCHIVAL_DRY_RUN else []
            write_rows(pack / "shifted.jsonl", shifted)
        for filename in SUPPORT:
            source = HERE / filename
            shutil.copyfile(source if source.is_file() else HERE.parent / filename, pack / filename)
        write_json(pack / "colab-pack.json", recipe(mode, seed))
        write_json(pack / "freeze.json", {"prompt_sha256": task.PROMPT_HASHES,
                   "files": {p.relative_to(pack).as_posix(): task.sha256(p)
                             for p in sorted(pack.rglob("*")) if p.is_file()}})
        report = preflight(pack)
        pack.rename(final)
    return report


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="command", required=True)
    check = sub.add_parser("preflight")
    check.add_argument("pack", type=Path)
    build = sub.add_parser("build")
    build.add_argument("--root", type=Path, default=OFFLOAD)
    build.add_argument("--mode", choices=MODES, default="smoke")
    build.add_argument("--seed", type=int, default=42)
    build.add_argument("--intake", type=Path)
    a = ap.parse_args()
    os.umask(0o077)
    if a.command == "build":
        names = {
            "smoke": SMOKE_PACK,
            ARCHIVAL_DRY_RUN: f"w52-1b-0-definition-archival-seed-{a.seed}",
            "standalone": f"w52-1b-1-definition-seed-{a.seed}",
        }
        name = names[a.mode]
        report = freeze_pack(a.root, name, a.mode, a.seed, a.intake)
    else:
        report = preflight(a.pack)
    print(json.dumps(report, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
