#!/usr/bin/env python3
"""Build a fresh, empty Archive Notes library from private DEVONthink tag exports."""
from __future__ import annotations

import argparse
import json
import shutil
import time
import unicodedata
import uuid
from pathlib import Path

from devonthink_to_notes import EXCERPT_CONTROL_TAGS

SEED_FILE = "tag-seed.json"
MARKER = ".archive-suite-root.json"


def tag_key(tag: str) -> str:
    return unicodedata.normalize("NFC", tag.strip()).casefold()


def tag_list(metadata: dict, field: str) -> dict[str, str]:
    tags = metadata.get(field)
    if not isinstance(tags, list) or not all(isinstance(tag, str) for tag in tags):
        raise ValueError(f"Missing or invalid {field} in a tag export.")
    return {tag_key(tag): tag.strip() for tag in reversed(tags) if tag.strip()}


def read_seed(exports: list[Path]) -> list[str]:
    """Keep active tags and unused catalogue tags, dropping tags found only in Trash."""
    excluded = {tag_key(tag) for tag in EXCERPT_CONTROL_TAGS}
    active: dict[str, str] = {}
    unused: dict[str, str] = {}
    for path in exports:
        metadata = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(metadata, dict):
            raise ValueError("Expected a DEVONthink tag metadata export.")
        active.update(tag_list(metadata, "activeTags"))
        catalog = tag_list(metadata, "catalogTags")
        trashed = tag_list(metadata, "trashedTags")
        unused.update({key: tag for key, tag in catalog.items() if key not in trashed})
    combined = unused | active
    return [combined[key] for key in sorted(combined.keys() - excluded)]


def create_library(out: Path, tags: list[str]) -> None:
    if out.suffix.lower() != ".archivenotes":
        raise ValueError("The destination must end in .archivenotes.")
    destination_parent = out.parent.resolve()
    if any((parent / MARKER).exists() or parent.suffix.lower() in {".archivenotes", ".dtbase2"}
           for parent in (destination_parent, *destination_parent.parents)):
        raise ValueError("Choose a destination outside any archive, notes library, or DEVONthink database.")
    out.mkdir(mode=0o700)  # Exclusive; an existing library or symlink is never touched.
    try:
        (out / "items").mkdir()
        (out / SEED_FILE).write_text(json.dumps(tags, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        marker = {
            "createdAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "guid": str(uuid.uuid4()),
            "kind": "notes",
            "name": out.name,
        }
        (out / MARKER).write_text(json.dumps(marker, indent=2) + "\n", encoding="utf-8")
    except BaseException:
        shutil.rmtree(out)
        raise


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", required=True, type=Path, help="New private .archivenotes library")
    parser.add_argument("exports", nargs="+", type=Path, help="Private exports from extract_tag_metadata.js")
    args = parser.parse_args()
    try:
        tags = read_seed(args.exports)
        create_library(args.out, tags)
    except (OSError, ValueError) as error:
        parser.exit(1, f"Tag seeding failed: {error}\n")
    print(f"Prepared an empty Archive Notes library with {len(tags)} tags.")


if __name__ == "__main__":
    main()
