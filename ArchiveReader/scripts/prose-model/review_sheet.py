#!/usr/bin/env python3
"""Build and fold the private, browser-local prose structure review.

Each manifest row retains its PDFKit position. Select disputes without using the
rules' output. A separate, simple random set of agreements checks the draft
truth. Unasked disagreements stay unscored.
"""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import random

from select_review import frozen_input, read_jsonl, write_jsonl
from truth_draft import LABELS, MODELS

SEED = 401103
UNKNOWN = "?"
LAYOUT_ANSWERS = {
    "handwriting-candidate": {"handwritten", "mixed", "typed", UNKNOWN},
    "columns-candidate": {"multiple", "single", "other", UNKNOWN},
}


def drafts(cache, pages, digest):
    aligned = []
    for name in MODELS:
        records = read_jsonl(cache / f"draft-{name}.jsonl")
        by_id = {r["id"]: r for r in records}
        if len(by_id) != len(records) or set(by_id) != {p["id"] for p in pages}:
            raise ValueError(f"{name} draft has missing, duplicate, or unexpected pages")
        result = []
        for p in pages:
            record = by_id[p["id"]]
            labels = record["labels"]
            if record.get("manifest") != digest:
                raise ValueError(f"{name} drafted a different manifest")
            if labels is None:
                labels = [None] * len(p["rows"])
            if len(labels) != len(p["rows"]) or any(x is not None and x not in LABELS for x in labels):
                raise ValueError(f"{name} draft cannot be aligned")
            if labels[0] == "C":
                labels = ["P", *labels[1:]]
            result.append(labels)
        aligned.append(result)
    return aligned


def choose(pages, labels, dispute_limit):
    agreed = []
    disputes = defaultdict(list)
    for n, page in enumerate(pages):
        for i, (a, b) in enumerate(zip(labels[0][n], labels[1][n], strict=True)):
            if a is not None and a == b:
                agreed.append((n, i))
            else:
                # Spread the disputes over cohorts and across the features the
                # drafters see. A complete refusal counts as an unknown.
                feature = ("heading" if "H" in (a, b) else
                           "item" if any(x and x.startswith("I") for x in (a, b)) else "paragraph")
                disputes[page["cohort"], page["split"], feature].append((n, i))
    rng = random.Random(SEED)
    controls = set(rng.sample(agreed, min(20, len(agreed))))
    groups = [disputes[k] for k in sorted(disputes)]
    rng.shuffle(groups)
    for group in groups:
        rng.shuffle(group)
    selected = []
    while groups and len(selected) < dispute_limit:
        for group in groups[:dispute_limit - len(selected)]:
            selected.append(group.pop())
        groups = [group for group in groups if group]

    return controls, set(selected)


def build(cache, dispute_limit):
    manifest = cache / "review-pages.jsonl"
    pages = read_jsonl(manifest)
    digest, turns = frozen_input(cache, pages)
    labels = drafts(cache, pages, digest)
    controls, disputed = choose(pages, labels, dispute_limit)
    asked = controls | disputed
    sheet = {"manifest": digest, "pages": []}
    key = []
    for n, page in enumerate(pages):
        if len(page["boxes"]) != len(page["rows"]):
            raise ValueError("selection boxes do not match the manifest rows")
        prompt_rows = []
        default = []
        for i, (a, b) in enumerate(zip(labels[0][n], labels[1][n], strict=True)):
            if (n, i) in asked:
                status = "control" if (n, i) in controls else "disputed"
                prompt_rows.append(i)
            else:
                status = "unasked"
            default.append({"status": status, "label": a if a == b else None})
        layout = page["cohort"] if page["cohort"] in LAYOUT_ANSWERS else None
        key.append({"id": page["id"], "rows": default, "layout": layout})
        if not prompt_rows and layout is None:
            continue
        image = f"{n}.png"
        source = f"{n}-source.png"
        sheet["pages"].append({
            "n": n, "pane": page["pane"], "image": image, "turn": turns[image], "layout": layout,
            "source": source if source in turns else None, "sourceTurn": turns.get(source),
            "rows": [{"text": r["t"].strip(), "box": box}
                     for r, box in zip(page["rows"], page["boxes"], strict=True)],
            "asked": prompt_rows,
            "unasked": [{"row": i, "label": r["label"]} for i, r in enumerate(default) if r["status"] == "unasked"],
        })
    # Bind answers to the exact reviewed rows, page numbers, and image orientations.
    sheet["review"] = hashlib.sha256(json.dumps([sheet, key], sort_keys=True).encode()).hexdigest()
    template = Path(__file__).with_suffix(".html").read_text(encoding="utf-8")
    embedded = json.dumps(sheet, ensure_ascii=False).replace("<", "\\u003c")
    (cache / "index.html").write_text(template.replace("__REVIEW_DATA__", embedded), encoding="utf-8")
    (cache / "review-key.json").write_text(json.dumps({"review": sheet["review"], "manifest": digest, "pages": key}), encoding="utf-8")
    print(f"{len(asked)} lines on {len(sheet['pages'])} pages, {len(disputed)} disputes and {len(controls)} controls")
    print(f"{sum(t != 0 for t in turns.values())} of {len(turns)} renders turned")


def fold(cache, answers_path):
    key = json.loads((cache / "review-key.json").read_text(encoding="utf-8"))
    answers = json.loads(answers_path.read_text(encoding="utf-8"))
    if answers.get("review") != key["review"]:
        raise ValueError("answers are for a different sheet")
    choices = answers["labels"]
    excluded = answers.get("exclude", {})
    notes = answers.get("_notes", {})
    layouts = answers.get("_layout", {})
    counts = Counter()
    records = []
    for n, page in enumerate(key["pages"]):
        labels = []
        page_notes = {}
        omitted = excluded.get(str(n), False)
        if type(omitted) is not bool:
            raise ValueError(f"Invalid exclusion on page {n + 1}")
        for i, row in enumerate(page["rows"]):
            row_id = f"{n}/{i}"
            if omitted:
                label = None
            elif row["status"] == "unasked":
                label = row["label"]
            else:
                label = choices.get(row_id)
                if label not in LABELS and label != UNKNOWN:
                    raise ValueError(f"Answer missing or invalid for page {n + 1}, line {i + 1}")
                if row["status"] == "control":
                    if label == UNKNOWN:
                        counts["controls unclear"] += 1
                    else:
                        counts["controls decided"] += 1
                        counts["controls changed"] += label != row["label"]
            labels.append(None if label == UNKNOWN else label)
            if note := notes.get(row_id):
                page_notes[str(i + 1)] = note
        if note := notes.get(str(n)):
            page_notes["_page"] = note
        layout = layouts.get(str(n)) if page.get("layout") and not omitted else None
        if layout is not None:
            if layout not in LAYOUT_ANSWERS[page["layout"]]:
                raise ValueError(f"Invalid layout answer on page {n + 1}")
            counts[f"layout {layout}"] += 1
        records.append({"id": page["id"], "review": key["review"], "labels": labels,
                        "_notes": page_notes, "excluded": omitted, "layout": layout})
    write_jsonl(cache / "owner-truth.jsonl", records)
    print(dict(counts))
    print("Read _notes before scoring. Apply corrections or exclude ambiguous rows explicitly.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    sub = parser.add_subparsers(dest="command", required=True)
    create = sub.add_parser("build")
    create.add_argument("--disputes", type=int, default=60)
    collect = sub.add_parser("fold")
    collect.add_argument("answers", type=Path)
    args = parser.parse_args()
    if args.command == "build":
        if args.disputes < 1:
            parser.error("--disputes must be positive")
        build(args.cache, args.disputes)
    else:
        fold(args.cache, args.answers)


if __name__ == "__main__":
    main()
