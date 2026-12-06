#!/usr/bin/env python3
"""Prepare and fold private, offline document-boundary assignments. See general_eval/README.md."""
from __future__ import annotations

import argparse
from collections import defaultdict
from contextlib import contextmanager
import hashlib
import io
import json
import os
from pathlib import Path
import random
import re
import secrets
import shutil
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

from PIL import Image, ImageOps

HERE = Path(__file__).resolve().parent / "general_eval"
ARMS = ("incumbent", "challenger")
CHOICES = ("new", "same", "box", "folder", "unsure")
DIVIDERS = ("box", "folder")
REVIEW_MODES = ("browser", "processor")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(path):
    def unique(pairs):
        result = dict(pairs)
        require(len(result) == len(pairs), "Duplicate key in input")
        return result

    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)


def encoded(value):
    return json.dumps(value, ensure_ascii=True, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()


def digest(value):
    return hashlib.sha256(encoded(value)).hexdigest()


def checksum(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def sha(value):
    return isinstance(value, str) and re.fullmatch("[0-9a-f]{64}", value) is not None


def private(path):
    path = path.resolve()
    require(not any((parent / ".git").exists() for parent in (path, *path.parents)),
            "Use a private working folder outside Git")
    # The inputs, packet names, keys and returns all live below this directory.
    require(path.is_dir() and path.stat().st_mode & 0o077 == 0,
            "Use an existing private working folder (permissions 700)")
    return path


def write(path, value):
    require(not path.exists(), f"{path.name} already exists")
    with path.open("xb") as out:
        out.write(encoded(value) + b"\n")


@contextmanager
def publish(parent, name):
    final = parent / name
    require(not final.exists(), f"{name} already exists")
    staging = Path(tempfile.mkdtemp(prefix=".stage-", dir=parent))
    try:
        yield staging
        # A completed destination is nonempty. rename refuses to replace it.
        staging.rename(final)
    finally:
        if staging.exists():
            shutil.rmtree(staging)


def roster_key(value):
    return "".join(ch for ch in value.casefold() if ch.isalnum())


def overlap(strata, rng):
    """One fifth overall, proportionate by collection and material (largest remainders)."""
    target = (sum(map(len, strata.values())) + 2) // 5
    counts = {key: len(gaps) // 5 for key, gaps in strata.items()}
    ties = sorted(strata)
    rng.shuffle(ties)
    order = sorted(ties, key=lambda key: -(len(strata[key]) % 5))
    for key in order[:target - sum(counts.values())]:
        counts[key] += 1
    return set().union(*(rng.sample(strata[key], counts[key]) for key in sorted(strata)))


def assign_roles(runs, readers, rng):
    """Rotate roles at every run, interleaving collections so the panel balances as well."""
    by_collection = defaultdict(list)
    for run in runs:
        by_collection[run["collection"]].append(run)
    collections = list(by_collection.values())
    rng.shuffle(collections)
    for group in collections:
        rng.shuffle(group)
    order = readers[:]
    rng.shuffle(order)
    # Contiguous slots within each collection keep per-role counts within one.
    for offset, run in enumerate(run for group in collections for run in group):
        run["roles"] = dict(zip(("first", "second", *ARMS),
                                (order[(offset + n) % len(order)] for n in range(4))))


def prepare_photo(source, destination, turn):
    with Image.open(io.BytesIO(source)) as image:
        require(getattr(image, "n_frames", 1) == 1, "Each source file must contain one photograph")
        oriented = ImageOps.exif_transpose(image).rotate(-turn, expand=True).convert("RGB")
        # Copy pixels alone. The browser must never receive original tags, metadata or filenames.
        clean = Image.new("RGB", oriented.size)
        clean.paste(oriented)
        clean.save(destination, "JPEG", quality=92)


def freeze(work, config, rehearsal=False):
    rng = random.Random(config["seed"])
    require(type(config["seed"]) is int, "Seed must be an integer")
    readers = config["readers"]
    adjudicator = config["adjudicator"]
    require(isinstance(readers, list) and len(readers) >= 4 and
            all(isinstance(name, str) and name.strip() for name in [*readers, adjudicator]) and
            len({roster_key(name) for name in [*readers, adjudicator]}) == len(readers) + 1,
            "Provide at least four distinct readers and a separate adjudicator")
    builds = config["builds"]
    require(builds.keys() == set(ARMS) and all(map(sha, builds.values())) and
            len(set(builds.values())) == 2, "Provide the two distinct verified build digests")
    require(sha(config["review_protocol"]), "Freeze a review protocol digest")
    inventories = config["exclusions"]
    require({"training", "screen", "pilot"} <= inventories.keys(), "Freeze training, screen and pilot exclusions")
    for inventory in inventories.values():
        require(all(isinstance(item, str) and item.strip() for item in inventory["aliases"]) and
                all(map(sha, inventory["hashes"])), "Exclusion inventory has invalid aliases or image digests")
    excluded_aliases = {roster_key(alias) for inventory in inventories.values() for alias in inventory["aliases"]}
    excluded_hashes = {value for inventory in inventories.values() for value in inventory["hashes"]}
    require(isinstance(config["near_duplicate_check"], str) and config["near_duplicate_check"].strip(),
            "Record the check for re-encoded or cropped overlaps")

    source_root = (work / "sources").resolve()
    require(source_root == work / "sources" and source_root.is_dir(), "Place scratch copies in sources/")
    collection_aliases = {}
    run_ids, source_positions, paths = set(), set(), set()
    runs, strata = [], defaultdict(list)
    with publish(work, "frozen") as staging:
        photo_dir = staging / "photos"
        photo_dir.mkdir()
        hashes = set()
        for entry in config["runs"]:
            run_id, collection, material = (entry[key] for key in ("run", "collection", "material"))
            require(all(isinstance(name, str) and name.strip() for name in (run_id, collection, material)),
                    "Every run needs a distinct name, collection and material")
            require(run_id not in run_ids, "Duplicate run name")
            run_ids.add(run_id)
            aliases = {roster_key(alias) for alias in [collection, *entry.get("aliases", [])]}
            require("" not in aliases and not aliases & excluded_aliases, "Excluded collection or alias")
            collection_aliases.setdefault(collection, set()).update(aliases)
            crop = entry["pages"]
            require(type(entry["first"]) is int and entry["first"] >= 1, "Source order starts at a positive integer")
            take = entry.get("take", len(crop))
            require(type(take) is int and 2 <= take <= len(crop), "A run must contain at least two consecutive photos")
            offset = rng.randrange(len(crop) - take + 1) if take < len(crop) else 0
            pages = []
            for position, page in enumerate(crop[offset:offset + take], entry["first"] + offset):
                relative = Path(page["file"])
                source = (source_root / relative).resolve()
                turn = page["turn"]
                require(not relative.is_absolute() and source.is_relative_to(source_root) and source.is_file() and
                        type(turn) is int and turn in (0, 90, 180, 270), "Invalid scratch photo or verified rotation")
                require(source not in paths and (collection, position) not in source_positions,
                        "Runs or their source positions overlap")
                paths.add(source)
                source_positions.add((collection, position))
                source_bytes = source.read_bytes()
                value = hashlib.sha256(source_bytes).hexdigest()
                require(value not in excluded_hashes, "A photo matches an exclusion inventory")
                # Identical photos within a run can be retakes; distinct runs must never share a photo.
                require(value not in hashes, "Identical photo in different runs")
                name = f"{len(paths):06}.jpg"
                prepare_photo(source_bytes, photo_dir / name, turn)
                pages.append({"photo": name, "source": str(source.relative_to(source_root)), "position": position,
                              "turn": turn, "source_sha256": value, "image_sha256": checksum(photo_dir / name)})
            hashes.update(page["source_sha256"] for page in pages)
            start = sum(len(run["gaps"]) for run in runs)
            gaps = list(range(start, start + len(pages) - 1))
            strata[collection, material].extend(gaps)
            runs.append({"id": run_id, "collection": collection, "material": material, "pages": pages, "gaps": gaps})

        all_aliases = [alias for aliases in collection_aliases.values() for alias in aliases]
        require(len(set(all_aliases)) == len(all_aliases), "Different collections share an alias")
        require(runs and (rehearsal or (8 <= len(collection_aliases) <= 10 and
                                      1000 <= sum(map(len, strata.values())) <= 1500)),
                "Use 1,000–1,500 within-run gaps from 8–10 distinct collections")
        double = overlap(strata, rng)
        assign_roles(runs, readers, rng)
        # Freeze the actual order ahead of inference, with both arms interleaved per reader.
        correction_order = {}
        for reader in readers:
            lists = [[index for index, run in enumerate(runs) if run["roles"][arm] == reader] for arm in ARMS]
            for indices in lists:
                rng.shuffle(indices)
            rng.shuffle(lists)
            correction_order[reader] = [indices[i] for i in range(max(map(len, lists)))
                                        for indices in lists if i < len(indices)]
        panel = {"config": config, "runs": runs, "double": sorted(double), "rehearsal": rehearsal,
                 "correction_order": correction_order, "salt": secrets.token_hex(32)}
        write(staging / "panel.json", panel)
    return panel


def jobs(panel, phase, selected=()):
    """Return the private mapping from opaque packet tokens to ordered assigned gaps."""
    config = panel["config"]
    mapping = {}
    double = set(panel["double"])
    selected = set(selected)
    for reader in ([config["adjudicator"]] if phase == "adjudication" else config["readers"]):
        indices = (panel["correction_order"][reader] if phase == "timed" else range(len(panel["runs"])))
        assignments = []
        for index in indices:
            run = panel["runs"][index]
            if phase == "reference":
                if run["roles"]["first"] == reader:
                    gaps = run["gaps"]
                elif run["roles"]["second"] == reader:
                    gaps = [gap for gap in run["gaps"] if gap in double]
                else:
                    continue
            elif phase == "adjudication":
                gaps = [gap for gap in run["gaps"] if gap in selected]
            else:
                gaps = run["gaps"]
            if gaps:
                assignments.append({"run": index, "gaps": gaps})
        if assignments:
            token = digest([panel["salt"], phase, reader, assignments])[:24]
            mapping[token] = {"reader": reader, "runs": assignments}
    return mapping


def text_asset(name):
    return (HERE / name).read_text(encoding="utf-8")


def packet(root, panel, phase, token, assignment, evidence):
    """Project an allowlist into the archive. Never serialize the private panel to the browser."""
    images, runs = {}, []
    for group in assignment["runs"]:
        run = panel["runs"][group["run"]]
        items = []
        # Include adjacent context for each judgment; the packet never crosses a run edge.
        for gap in group["gaps"]:
            offset = gap - run["gaps"][0]
            photos = []
            lower, upper = max(0, offset - 1), min(len(run["pages"]), offset + 3)
            for page in run["pages"][lower:upper]:
                name = f"support_files/photos/{len(images) + 1:04}.jpg"
                photos.append(images.setdefault(page["photo"], name))
            item = {"photos": photos, "left": offset - lower}
            if phase == "adjudication":
                item["readings"] = evidence[str(gap)]["original_choices"]
            if phase == "timed":
                arm = next(arm for arm in ARMS if assignment["reader"] == run["roles"][arm])
                result = evidence["arms"][arm]["gaps"][gap]
                item.update(suggestion=result["choice"], check=result["check"])
            items.append(item)
        runs.append(items)
    filename = f"document-review-{token}-answers.json"
    public = {"packet": token, "phase": phase, "filename": filename, "runs": runs}
    replacements = {"@@WHY@@": text_asset("why.html"), "@@HOW@@": text_asset(f"{phase}.html"),
                    "@@RULES@@": text_asset("rules.html"), "@@FILE@@": filename}
    with ZipFile(root / f"document-review-{token}.zip", "x", ZIP_DEFLATED) as archive:
        for source, target in (("guide.html", "00_READ_ME_FIRST.html"), ("sheet.html", "START_HERE.html")):
            html = text_asset(source)
            for placeholder, text in replacements.items():
                html = html.replace(placeholder, text)
            archive.writestr(target, html)
        for asset in ("review.css", "viewer.js", "review.js"):
            archive.writestr(f"support_files/{asset}", text_asset(asset))
        archive.writestr("support_files/assignment.js", b"window.assignment = " + encoded(public) + b";\n")
        for original, relative in images.items():
            archive.write(root.parent / "frozen" / "photos" / original, relative)
        require(archive.testzip() is None, "Packet failed the ZIP integrity check")


def stage(work, panel, phase, mapping, evidence=None, reference=None, truth_digest=None):
    for run in panel["runs"]:
        for page in run["pages"]:
            require(checksum(work / "frozen" / "photos" / page["photo"]) == page["image_sha256"],
                    "Frozen photo changed")
    with publish(work, phase) as staging:
        record = {"panel": digest(panel), "packets": mapping}
        if truth_digest is not None:
            record["truth_digest"] = truth_digest
        write(staging / "assignments.json", record)
        if evidence is not None:
            write(staging / "evidence.json", evidence)
        if reference is not None:
            write(staging / "reference-returns.json", reference)
        for token, assignment in mapping.items():
            packet(staging, panel, phase, token, assignment, evidence)


def validate_return(value, token, assignment, mode="browser", phase="reference"):
    require(isinstance(value, dict) and value.keys() ==
            {"packet", "mode", "runs", "position", "turns", "updated"}, "Unexpected fields in the answers file")
    require(value["packet"] == token and value["mode"] == mode, "Answers belong to a different packet or review mode")
    require(isinstance(value["runs"], list) and len(value["runs"]) == len(assignment["runs"]),
            "Answers must cover every assigned set")
    require(type(value["position"]) is int and 0 <= value["position"] < sum(
            len(group["gaps"]) for group in assignment["runs"]) and
            type(value["updated"]) is int and 0 <= value["updated"] < 2**53 and
            isinstance(value["turns"], dict) and all(
                re.fullmatch(r"support_files/photos/[0-9]{4}\.jpg", key) and
                type(turn) is int and turn in (0, 90, 180, 270) for key, turn in value["turns"].items()),
            "Invalid saved position or photo rotation")
    min_ms = 1 if phase == "timed" else 0
    for submitted, group in zip(value["runs"], assignment["runs"], strict=True):
        require(isinstance(submitted, dict) and submitted.keys() == {"active_ms", "answers"} and
                type(submitted["active_ms"]) is int and min_ms <= submitted["active_ms"] < 2**53,
                "Record valid active time for each set")
        require(isinstance(submitted["answers"], list) and len(submitted["answers"]) == len(group["gaps"]),
                "Answers must cover every assigned pair")
        for item in submitted["answers"]:
            require(isinstance(item, dict) and item.keys() == {"choice", "note"} and item["choice"] in CHOICES and
                    isinstance(item["note"], str) and len(item["note"].encode("utf-16-le")) <= 4000,
                    "Each pair needs a choice and an optional note")


def fold(work, panel, phase, returns, mode="browser"):
    record = read(work / phase / "assignments.json")
    require(record["panel"] == digest(panel), "Assignments belong to another frozen panel")
    files = {path.name: path for path in returns.glob("*.json")}
    expected = {f"document-review-{token}-answers.json": token for token in record["packets"]}
    require(files.keys() == expected.keys(), "Answers folder must contain exactly the assigned answer files")
    rows, times = defaultdict(list), []
    for name, token in expected.items():
        assignment = record["packets"][token]
        result = read(files[name])
        validate_return(result, token, assignment, mode, phase)
        for submitted, group in zip(result["runs"], assignment["runs"], strict=True):
            run = panel["runs"][group["run"]]
            reader = assignment["reader"]
            times.append({"run": group["run"], "reader": reader, "active_ms": submitted["active_ms"]})
            if phase == "timed":
                times[-1]["arm"] = next(arm for arm in ARMS if run["roles"][arm] == reader)
            for gap, answer in zip(group["gaps"], submitted["answers"], strict=True):
                rows[str(gap)].append({"reader": reader, **answer})
    return dict(rows), times


def adjudicate(work, panel, returns):
    rows, times = fold(work, panel, "reference", returns)
    pending = {}
    for gap, originals in rows.items():
        choices = [item["choice"] for item in originals]
        if len(set(choices)) != 1 or "unsure" in choices:
            pending[gap] = {"original_choices": sorted(choices)}
    reference = {"panel": digest(panel), "rows": rows, "times": times}
    stage(work, panel, "adjudication", jobs(panel, "adjudication", map(int, pending)), pending, reference)


def lock(work, panel, reference, returns):
    require(reference["panel"] == digest(panel), "Reference returns belong to another frozen panel")
    todo = read(work / "adjudication" / "evidence.json")
    if todo:
        require(returns is not None, "Adjudicator answers are required")
        rulings, times = fold(work, panel, "adjudication", returns)
        require(rulings.keys() == todo.keys(), "Adjudicator decisions do not match the disputed pairs")
    else:
        require(returns is None, "No adjudicator returns were assigned")
        rulings, times = {}, []
    overlap_rows = [items for items in reference["rows"].values() if len(items) == 2]
    matched = sum(items[0]["choice"] == items[1]["choice"] for items in overlap_rows)
    resolved = [items for items in overlap_rows if all(item["choice"] != "unsure" for item in items)]
    truth = {gap: rulings.get(gap, originals)[0]["choice"] for gap, originals in reference["rows"].items()}
    return {"panel": digest(panel), "truth": truth, "originals": reference["rows"], "rulings": rulings,
            "agreement": {"overlap": len(overlap_rows), "identical_including_unsure": matched,
                          "both_resolved": len(resolved),
                          "identical_resolved": sum(a["choice"] == b["choice"] for a, b in resolved)},
            "reference_time": reference["times"], "adjudication_time": times}


def validate_predictions(panel, evidence):
    require(evidence["panel"] == digest(panel) and evidence["arms"].keys() == set(ARMS),
            "Predictions must match the frozen panel and both assigned arms")
    gap_count = sum(len(run["gaps"]) for run in panel["runs"])
    for arm, report in evidence["arms"].items():
        require(report["build"] == panel["config"]["builds"][arm], "Prediction build differs from the frozen build")
        require(report["review_protocol"] == panel["config"]["review_protocol"] and sha(report["requests"]),
                "Predictions must use the frozen review protocol and matched requests")
        require(len(report["gaps"]) == gap_count and all(
            item.keys() == {"choice", "check"} and (item["choice"] is None or item["choice"] in CHOICES[:-1]) and
            type(item["check"]) is bool and (item["choice"] is not None or item["check"])
            for item in report["gaps"]), "Provide a suggestion or failure and check flag for every frozen pair")
        require(len(report["failed_windows"]) == len(panel["runs"]) and
                all(type(n) is int and n >= 0 for n in report["failed_windows"]), "Record failed windows per run")
    require(len({report["requests"] for report in evidence["arms"].values()}) == 1,
            "Both arms must use identical windows, request settings and text")


def timed(work, panel, evidence):
    locked = read(work / "locked.json")
    require(locked["panel"] == digest(panel), "Lock the reference before staging the timed part")
    validate_predictions(panel, evidence)
    stage(work, panel, "timed", jobs(panel, "timed"), evidence, truth_digest=digest(locked))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work", type=Path, required=True)
    commands = parser.add_subparsers(dest="command", required=True)
    freezing = commands.add_parser("freeze")
    freezing.add_argument("--rehearsal", action="store_true")
    commands.add_parser("reference")
    for command in ("adjudicate", "lock", "timed", "score"):
        subparser = commands.add_parser(command)
        if command == "lock":
            subparser.add_argument("returns", nargs="?", type=Path)
        elif command != "timed":
            subparser.add_argument("returns", type=Path)
        if command == "score":
            subparser.add_argument("--mode", choices=REVIEW_MODES, default="browser")
    args = parser.parse_args()
    os.umask(0o077)
    try:
        work = private(args.work)
        if args.command == "freeze":
            freeze(work, read(work / "inputs.json"), args.rehearsal)
            return
        panel = read(work / "frozen" / "panel.json")
        if args.command == "reference":
            stage(work, panel, "reference", jobs(panel, "reference"))
        elif args.command == "adjudicate":
            adjudicate(work, panel, args.returns)
        elif args.command == "lock":
            reference = read(work / "adjudication" / "reference-returns.json")
            write(work / "locked.json", lock(work, panel, reference, args.returns))
        elif args.command == "timed":
            timed(work, panel, read(work / "predictions.json"))
        else:
            from seg_general_eval_score import comparison
            write(work / f"score-{args.mode}.json", comparison(work, panel, args.returns, args.mode))
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
