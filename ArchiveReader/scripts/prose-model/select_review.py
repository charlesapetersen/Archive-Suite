#!/usr/bin/env python3
"""Choose W40.reader-prose-more pages without reading any scored method's labels.

The output is private. Review column candidates visually before claiming column coverage.
For older PDFs without Kind metadata, supply exact page IDs visually confirmed as handwriting.
"""
import argparse
import hashlib
from collections import Counter
import json
import math
from pathlib import Path
import random
import statistics

SEED = 401102
TURN_RATIO = 2
TURN_MIN = 20


def read_jsonl(path):
    with path.open(encoding="utf-8") as file:
        return [json.loads(line) for line in file]


def write_jsonl(path, records):
    with path.open("w", encoding="utf-8") as file:
        for record in records:
            file.write(json.dumps(record, ensure_ascii=False) + "\n")


def checked_turns(cache, image_names):
    rows = (cache / "orientation.tsv").read_text(encoding="utf-8").splitlines()
    scores = {}
    for row in rows:
        path, *values = row.split("\t")
        if len(values) != 4:
            raise ValueError("each orientation result must have four scores")
        name = Path(path).name
        if name in scores:
            raise ValueError("duplicate orientation result")
        parsed = list(map(float, values))
        if any(not math.isfinite(value) or value < 0 for value in parsed):
            raise ValueError("orientation scores must be finite and nonnegative")
        scores[name] = parsed
    if set(scores) != image_names:
        raise ValueError("orientation results do not cover the manifest images")
    turns = {}
    close = set()
    for name, values in scores.items():
        best, second = sorted(range(4), key=values.__getitem__, reverse=True)[:2]
        if values[best] - values[second] >= TURN_MIN and values[best] >= TURN_RATIO * values[second]:
            turns[name] = best
        else:
            close.add(name)
    eye_file = cache / "orientation-checked.json"
    eye = json.loads(eye_file.read_text(encoding="utf-8")) if eye_file.exists() else {}
    if close - eye.keys():
        raise ValueError(f"eye-check the close orientations in {eye_file.name}: {', '.join(sorted(close - eye.keys()))}")
    if eye.keys() - image_names or any(type(t) is not int or not 0 <= t <= 3 for t in eye.values()):
        raise ValueError("eye checks must map known image names to clockwise quarter turns, 0–3")
    return {**turns, **eye}


def frozen_input(cache, pages):
    """Bind draft and answer files to the exact numbered rows, images and turns."""
    image_paths = sorted((cache / "img").glob("*.png"))
    names = {path.name for path in image_paths}
    expected = {f"{n}.png" for n in range(len(pages))}
    expected |= {f"{n}-source.png" for n, p in enumerate(pages) if p["sourceIndex"] != p["pageIndex"]}
    if names != expected:
        raise ValueError("review image names do not match the manifest")
    turns = checked_turns(cache, names)
    digest = hashlib.sha256((cache / "review-pages.jsonl").read_bytes())
    for path in image_paths:
        digest.update(f"{path.name}:{turns[path.name]}:".encode())
        with path.open("rb") as file:
            digest.update(hashlib.file_digest(file, "sha256").digest())
    return digest.hexdigest(), turns


def has_column_bands(rows):
    left = min(r["x"] for r in rows)
    right = max(r["x"] + r["w"] for r in rows)
    split = (left + right) / 2
    margin = statistics.median(r["h"] for r in rows) / 2
    bands = ([r for r in rows if r["x"] + r["w"] <= split + margin],
             [r for r in rows if r["x"] >= split - margin])
    if min(map(len, bands)) < 5:
        return False
    bounds = [(min(r["y"] for r in band), max(r["y"] + r["h"] for r in band)) for band in bands]
    overlap = min(hi for _, hi in bounds) - max(lo for lo, _ in bounds)
    return overlap >= min(hi - lo for lo, hi in bounds) / 2


def cohort(page, handwritten, handwriting_candidates):
    if page.get("kind") == "handwritten" or page["id"] in handwritten:
        return "handwritten"
    if page["id"] in handwriting_candidates:
        return "handwriting-candidate"
    if page["pane"] != "text" and has_column_bands(page["rows"]):
        return "columns-candidate"
    if page["pane"] == "text":
        return "ocr-pane"
    if page["sourceNumber"] > 1:
        return "later-source"
    return "first-source"


def eligible(page):
    rows = page["rows"]
    return (8 <= len(rows) <= 70 and sum(len(r["t"].split()) for r in rows) >= 40
            and page["geometry"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("survey", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--confirmed-handwriting", type=Path)
    parser.add_argument("--handwriting-candidates", type=Path, help="page IDs from legacy metadata or a preliminary screen")
    parser.add_argument("--exclude-paths", type=Path, help="previously scored PDF paths")
    parser.add_argument("--per-cohort", type=int, default=10)
    args = parser.parse_args()
    if args.per_cohort < 2:
        parser.error("--per-cohort needs at least 2 for a held-out page")
    confirmed = set(args.confirmed_handwriting.read_text(encoding="utf-8").splitlines()
                    if args.confirmed_handwriting else [])
    candidates = set(args.handwriting_candidates.read_text(encoding="utf-8").splitlines()
                     if args.handwriting_candidates else [])
    pages = read_jsonl(args.survey)
    if len({p["id"] for p in pages}) != len(pages):
        parser.error("duplicate survey page IDs")
    if missing := (confirmed | candidates) - {p["id"] for p in pages}:
        parser.error(f"{len(missing)} handwriting IDs absent from the survey")

    counts = Counter((p["pane"], p["sourceNumber"] > 1, p["geometry"], p["guardOK"]) for p in pages)
    for (pane, later, geometry, guard), n in sorted(counts.items()):
        print(f"{pane:10} later={str(later):5} geometry={str(geometry):5} word_guard={str(guard):5} {n:5}")
    excluded = set(args.exclude_paths.read_text(encoding="utf-8").splitlines() if args.exclude_paths else [])
    pool = sorted((p for p in pages if eligible(p) and p["path"] not in excluded), key=lambda p: p["id"])
    rng = random.Random(SEED)
    rng.shuffle(pool)
    used_paths = set()
    picked = []
    for group in ("handwritten", "handwriting-candidate", "columns-candidate", "later-source", "ocr-pane", "first-source"):
        group_pages = [p for p in pool if cohort(p, confirmed, candidates) == group]
        if group == "later-source":
            # Legacy two-page PDFs may have a synthetic OCR leaf that
            # ArchiveCore cannot pair. Prefer later physical pages, then
            # verify the source images before counting this cohort.
            group_pages.sort(key=lambda p: p["pageIndex"] == 1)
        selected = []
        for page in group_pages:
            path = page["path"]
            if path in used_paths:
                continue
            used_paths.add(path)
            selected.append(page)
            if len(selected) >= args.per_cohort:
                break
        # A single PDF cannot fall on both sides, even if it has several eligible pages or panes.
        test_count = max(1, len(selected) // 3) if len(selected) >= 2 else 0
        for i, page in enumerate(selected):
            picked.append({**page, "cohort": group, "split": "held-out" if i < test_count else "tune"})
        print(f"{group}: {len(group_pages)} eligible, {len(selected)} picked, {test_count} held out")
    for (group, pane, split), n in sorted(Counter((p["cohort"], p["pane"], p["split"]) for p in picked).items()):
        print(f"{group}, {pane}, {split}: {n}")
    if not picked:
        parser.error("no eligible pages")
    write_jsonl(args.output, picked)


if __name__ == "__main__":
    main()
