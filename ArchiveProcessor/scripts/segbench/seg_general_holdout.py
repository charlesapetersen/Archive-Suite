"""Freeze a private, paired segmentation panel from previously reserved photo sequences."""
from __future__ import annotations

import argparse
from collections import defaultdict
import json
from pathlib import Path
import shutil
import tempfile
import unicodedata

import data
from seg_general_eval import checksum, digest, private, write
from seg_general_data import collection_key, eval_inventory

PAGE_COUNT = 72
SHELVES = {"test", "development"}


def rows(path):
    with path.open(encoding="utf-8") as stream:
        for line in stream:
            yield json.loads(line)


def canonical(path):
    return tuple(
        "".join(ch for ch in unicodedata.normalize("NFKC", part).casefold() if ch.isalnum())
        for part in Path(path).parts
    )


def related(left, right):
    length = min(len(left), len(right))
    return left[:length] == right[:length]


def page_sequence(pages, count):
    """First complete consecutive sequence, with no model or label input."""
    for start in sorted(pages):
        indices = range(start, start + count)
        if all(index in pages for index in indices):
            return [pages[index] for index in indices]
    raise ValueError("no complete consecutive sequence of the frozen length")


def frozen_exclusions(recipes, selected, pilot, public_dir):
    aliases = set()
    hashes = set()
    trained = {row["box"] for row in rows(selected)}
    for row in rows(recipes):
        if row["prior_split"] == "holdout" and row["box"] not in trained:
            continue
        for page in row["pages"]:
            aliases.add(canonical(Path(page["jpeg"]).parent))
            hashes.add(page["sha256"])
    if not trained or not aliases:
        raise ValueError("training exclusions are empty")

    inventories = eval_inventory([public_dir / f"{name}.json" for name in ("crest", "lincoln", "lincoln2")])
    screen_aliases = {collection_key(alias) for record in inventories.values() for alias in record["aliases"]}
    hashes.update(value for record in inventories.values() for value in record["sha256"])

    old = json.loads(pilot.read_text())
    aliases.update(canonical(path) for path in old["reserved"])
    for run in old["runs"].values():
        for page in run:
            aliases.add(canonical(Path(page["path"]).parent))
            hashes.add(page["sha256"])
    return trained, aliases, screen_aliases, hashes


def freeze(output, root, recipes, selection, pilot, public_dir, assignments):
    root = root.resolve(strict=True)
    if output.exists():
        raise ValueError("the private panel is already frozen")
    if not 4 <= len(assignments) <= 6 or not 2 <= sum(
        assignment["shelf"] == "test" for assignment in assignments
    ) <= 3:
        raise ValueError("freeze 4–6 boxes, including 2–3 on the sealed test shelf")
    boxes = {assignment["box"] for assignment in assignments}
    if len(boxes) != len(assignments) or any(
        assignment["shelf"] not in SHELVES for assignment in assignments
    ):
        raise ValueError("invalid collection assignment")

    selected = selection / "selected.jsonl"
    holdout = selection / "holdout.jsonl"
    trained, aliases, screen_aliases, excluded = frozen_exclusions(recipes, selected, pilot, public_dir)
    if boxes & trained:
        raise ValueError("an evaluation box was selected for challenger training")
    roster = defaultdict(dict)
    for row in rows(holdout):
        if row["box"] in boxes:
            if row["prior_split"] != "holdout":
                raise ValueError("an evaluation box was outside the reserved split")
            for page in row["pages"]:
                previous = roster[row["box"]].setdefault(page["n"], page)
                if previous != page:
                    raise ValueError("overlapping holdout windows disagree about the source page")

    seen = set()
    roots = set()
    panel = []
    private(output.parent)
    with tempfile.TemporaryDirectory(prefix=".freeze-", dir=output.parent) as temp:
        stage = Path(temp)
        for ordinal, assignment in enumerate(assignments, 1):
            box = roster[assignment["box"]]
            pages = page_sequence(box, PAGE_COUNT)
            directories = {canonical(Path(page["jpeg"]).parent) for page in box.values()}
            if any(alias in "".join(folder) for folder in directories for alias in screen_aliases):
                raise ValueError(f"collection {ordinal} matches a screen alias")
            if any(related(folder, former) for folder in directories for former in aliases | roots):
                raise ValueError(f"collection {ordinal} overlaps a training, pilot or panel directory")
            roots.update(directories)

            label = f"box-{ordinal:02}"
            target = stage / "photos" / label
            target.mkdir(parents=True)
            hashes = []
            for index, page in enumerate(pages, 1):
                source = (root / page["jpeg"]).resolve()
                if not source.is_relative_to(root):
                    raise ValueError("a source page escapes the image archive")
                expected = page["sha256"]
                if expected in excluded or expected in seen:
                    raise ValueError(f"collection {ordinal} shares a photo with an exclusion or another panel page")
                copy = target / f"{index:04}.jpg"
                shutil.copyfile(source, copy)
                if checksum(copy) != expected:
                    raise ValueError(f"collection {ordinal} changed since its holdout inventory")
                hashes.append(expected)
                seen.add(expected)
            panel.append({
                "id": label, "private_box": assignment["box"], "shelf": assignment["shelf"],
                "material": assignment["material"], "pages": hashes,
                "photo_kinds": [page["kind"] for page in pages],
            })
        bundle = {
            "inventory_sha256": {path.name: checksum(path) for path in (recipes, selected, holdout, pilot)},
            "boxes": panel,
        }
        write(stage / "panel.json", bundle)
        stage.rename(output)
    return digest(bundle)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for param in ("output", "source_root", "recipes", "selection", "pilot", "assignments"):
        parser.add_argument(param, type=Path)
    args = parser.parse_args()
    public_dir = data.HERE.parent.parent / "segbench-results" / "public-segmentation"
    panel = freeze(args.output, args.source_root, args.recipes, args.selection,
                   args.pilot, public_dir, json.loads(args.assignments.read_text()))
    print(f"Private holdout panel frozen, digest {panel}")


if __name__ == "__main__":
    main()
