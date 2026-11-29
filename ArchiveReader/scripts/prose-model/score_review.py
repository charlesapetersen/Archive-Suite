#!/usr/bin/env python3
"""Measure one frozen split against adjudicated W40.reader-prose-more rows.

A candidate refusal falls back to the Reader rules. A rules fallback whose
structure cannot be aligned to the frozen rows is reported outside coverage.
Results describe this stratified sample, not prevalence in the corpus.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import random

from review_sheet import EXCLUDED_SOURCE_TYPES
from select_review import frozen_input, read_jsonl
from truth_draft import LABELS

SEED = 401104
REVIEWED_COHORTS = {
    "handwriting-candidate": {"handwritten": "handwritten", "typed": "tagged-typed", "mixed": "mixed-writing"},
    "columns-candidate": {"multiple": "multiple-columns", "single": "single-column", "other": "form-or-other"},
}


def records_by_id(records):
    by_id = {record["id"]: record for record in records}
    if len(by_id) != len(records):
        raise ValueError("duplicate page IDs")
    return by_id


def labels_for(record, row_count, *, unknown=False):
    labels = record["labels"]
    if len(labels) != row_count or any(label not in LABELS and (label is not None or not unknown) for label in labels):
        raise ValueError("labels do not match the frozen rows")
    # The first line of an isolated selection starts a unit either way.
    return ["P", *labels[1:]] if labels[0] == "C" else labels


def tally(expected, predicted):
    count = Counter()
    for index, (ref, got) in enumerate(zip(expected, predicted, strict=True)):
        if ref is None:
            continue
        count["rows"] += 1
        count["exact"] += ref == got
        for feature, ref_hit, got_hit in (
            ("break", index > 0 and ref != "C", index > 0 and got != "C"),
            ("heading", ref == "H", got == "H"),
            ("item", ref.startswith("I"), got.startswith("I")),
        ):
            count[feature + "-ref"] += ref_hit
            count[feature + "-got"] += got_hit
            count[feature + "-hit"] += ref_hit and got_hit
    return count


def ratio(n, d):
    return n / d if d else None


def metrics(count):
    values = {"exact": ratio(count["exact"], count["rows"])}
    for feature in ("break", "heading", "item"):
        hit = count[feature + "-hit"]
        ref, got = count[feature + "-ref"], count[feature + "-got"]
        values[feature + "-p"] = ratio(hit, got)
        values[feature + "-r"] = ratio(hit, ref)
        values[feature + "-f1"] = ratio(2 * hit, ref + got)
    return values


def interval(reference, candidate, ids, metric):
    if len(ids) < 2:
        return None
    rng = random.Random(SEED)
    differences = []
    for _ in range(2000):
        sample = rng.choices(ids, k=len(ids))
        a = metrics(sum((reference[i] for i in sample), Counter()))[metric]
        b = metrics(sum((candidate[i] for i in sample), Counter()))[metric]
        if a is not None and b is not None:
            differences.append(b - a)
    if not differences:
        return None
    differences.sort()
    return differences[round((len(differences) - 1) * .025)], differences[round((len(differences) - 1) * .975)]


def score(cache, split, candidates, only_owner, resolved_truth=None, rule_predictions=None, selection=None):
    pages = records_by_id(read_jsonl(cache / "review-pages.jsonl"))
    truth = records_by_id(read_jsonl(resolved_truth or cache / "owner-truth.jsonl"))
    review = json.loads((cache / "review-key.json").read_text(encoding="utf-8"))
    key = records_by_id(review["pages"])
    digest, _ = frozen_input(cache, list(pages.values()))
    if review["manifest"] != digest or any(record["review"] != review["review"] for record in truth.values()):
        raise ValueError("truth belongs to a different review packet")
    if truth.keys() != pages.keys() or key.keys() != pages.keys():
        raise ValueError("truth and review-key IDs must match the frozen manifest")
    if len({p["path"] for p in pages.values()}) != len(pages):
        raise ValueError("a document occurs more than once in the review manifest")
    selected = records_by_id(read_jsonl(selection)) if selection else pages
    if any(pages.get(i) != page for i, page in selected.items()):
        raise ValueError("selection must contain unchanged pages from the frozen manifest")
    rules = records_by_id(read_jsonl(rule_predictions)) if rule_predictions else pages
    candidate_records = {path.stem: records_by_id(read_jsonl(path)) for path in candidates}
    if len(candidate_records) != len(candidates) or "rules" in candidate_records:
        raise ValueError("candidate filenames must have unique stems other than rules")
    if any(records.keys() - pages.keys() for records in candidate_records.values()):
        raise ValueError("candidate has page IDs outside the review manifest")
    arms = {"rules": {}, **{name: {} for name in candidate_records}}
    fallbacks = Counter()
    coverage = Counter()
    by_cohort = {}
    for i, page in pages.items():
        if page["split"] != split:
            continue
        cohort = page["cohort"]
        cohort = REVIEWED_COHORTS.get(cohort, {}).get(truth[i].get("layout"), cohort)
        screening = key[i].get("screen")
        if screening in EXCLUDED_SOURCE_TYPES:
            coverage["screen-excluded " + screening] += 1
            continue
        if screening:
            coverage["screen-retained " + screening] += 1
        if truth[i].get("excluded"):
            coverage["owner-excluded"] += 1
            continue
        if i not in selected:
            coverage["outside validation selection"] += 1
            continue
        rows = len(page["rows"])
        expected = labels_for(truth[i], rows, unknown=True)
        statuses = key[i]["rows"]
        if len(statuses) != rows:
            raise ValueError("review key does not match frozen rows")
        known_notes = truth[i].get("_notes", {})
        coverage["notes"] += len(known_notes)
        coverage["pages"] += 1
        if only_owner:
            expected = [label if r["status"] != "unasked" else None
                        for label, r in zip(expected, statuses, strict=True)]
        usable = sum(label is not None for label in expected)
        coverage[cohort + " rows with truth"] += usable
        if not usable:
            continue
        if not page["guardOK"]:
            coverage["unmappable rules fallbacks"] += 1
            continue
        rule_page = rules.get(i)
        if not rule_page or not rule_page["guardOK"]:
            raise ValueError("baseline predictions are missing or failed the word guard on a scorable page")
        if (rule_page["raw"], rule_page["rows"]) != (page["raw"], page["rows"]):
            raise ValueError("baseline predictions do not align to the frozen rows")
        baseline = labels_for(rule_page, rows)
        arms["rules"][i] = tally(expected, baseline)
        by_cohort[i] = cohort
        for name, records in candidate_records.items():
            result = records.get(i)
            if result and result.get("guardOK"):
                guess = labels_for(result, rows)
            else:
                fallbacks[name] += 1
                guess = baseline
            arms[name][i] = tally(expected, guess)

    print(f"Split: {split}; owner-ruled rows only: {only_owner}")
    print(f"Coverage: {dict(coverage)}")
    if coverage["notes"] and not resolved_truth:
        print("Answer notes present. Use --resolved-truth after reviewing and applying their corrections.")
    ids = sorted(arms["rules"])
    if not ids:
        raise ValueError("no alignable labels for this split")
    headings = ("exact", "break-p", "break-r", "break-f1", "heading-p", "heading-r", "item-p", "item-r")
    print("| cohort | arm | pages | rows | " + " | ".join(headings) + " |")
    print("|" + "|".join(["---"] * (len(headings) + 4)) + "|")
    groups = {"all": ids}
    groups.update({cohort: [i for i in ids if by_cohort[i] == cohort] for cohort in sorted(set(by_cohort.values()))})
    for cohort, group in groups.items():
        for name, results in arms.items():
            counts = sum((results[i] for i in group), Counter())
            scores = metrics(counts)
            fmt = [f"{scores[h]:.3f}" if scores[h] is not None else "—" for h in headings]
            print(f"| {cohort} | {name} | {len(group)} | {counts['rows']} | " + " | ".join(fmt) + " |")
    for name, results in arms.items():
        if name == "rules":
            continue
        print(f"{name}: {fallbacks[name]} of {len(ids)} pages fell back to rules")
        for metric in ("exact", "break-f1"):
            bounds = interval(arms["rules"], results, ids, metric)
            if bounds:
                print(f"{name} minus rules, {metric}: 95% paired document interval [{bounds[0]:+.3f}, {bounds[1]:+.3f}]")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path)
    parser.add_argument("--split", required=True, choices=["tune", "held-out"])
    parser.add_argument("--candidate", type=Path, action="append", default=[])
    parser.add_argument("--only-owner", action="store_true", help="use explicitly adjudicated rows only")
    parser.add_argument("--resolved-truth", type=Path, help="private copy of the fold with reviewed notes applied")
    parser.add_argument("--baseline", type=Path, help="rechecked rules predictions for the selected split")
    parser.add_argument("--selection", type=Path, help="unchanged manifest pages with eligible source text provenance")
    args = parser.parse_args()
    score(args.cache, args.split, args.candidate, args.only_owner, args.resolved_truth, args.baseline, args.selection)


if __name__ == "__main__":
    main()
