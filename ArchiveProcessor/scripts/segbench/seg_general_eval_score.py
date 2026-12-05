"""Matched collection scoring for the frozen blind evaluation."""
from __future__ import annotations

from collections import Counter, defaultdict
import random
from statistics import quantiles

from score import Truth, resolved_documents
from seg_general_eval import ARMS, DIVIDERS, digest, fold, read, require, validate_predictions

LABELS = {"new": "New", "same": "Cont", "box": "Box", "folder": "Folder", "unsure": "Cont"}
METRICS = ("exact_gain", "minutes_saved_per_1000")


def ratio(num, den):
    return num / den if den else None


def boundaries(choices):
    """A divider stands alone. A proposed continuation just after it still opens a document."""
    previous = [None, *choices[:-1]]
    return [None if choice in (None, "unsure") else choice != "same" or left in DIVIDERS
            for left, choice in zip(previous, choices, strict=True)]


def tally(truth, predicted):
    """Exact means the full page set, supported by both edges and every internal decision."""
    support = Truth(["New", *(LABELS[choice] for choice in truth)],
                    [i for i, choice in enumerate(truth, 1) if choice == "unsure"])
    # With a cropped run, the first and last document have an unobserved edge.
    documents = [sorted(doc) for doc in resolved_documents(support)
                 if 0 not in doc and len(truth) not in doc
                 # An unsure page next to a divider might itself be a divider.
                 and "unsure" not in truth[min(doc) - 1:max(doc) + 1]]
    cut = boundaries(predicted)
    truth_cut = boundaries(truth)
    exact = [len(doc) for doc in documents
             if cut[doc[0] - 1] is True and cut[doc[-1]] is True
             and all(cut[i] is False for i in doc[:-1])
             and all(predicted[i - 1] not in DIVIDERS for i in doc)]
    return Counter(pages=len(truth) + 1, gaps=len(truth), resolved_gaps=sum(x is not None for x in truth_cut),
                   predicted_gaps=sum(x is not None for x in cut),
                   unresolved_outputs=sum(x is None for x in cut),
                   paired_resolved_gaps=sum(t is not None and p is not None for t, p in zip(truth_cut, cut)),
                   missed_starts=sum(t is True and p is False for t, p in zip(truth_cut, cut)),
                   false_splits=sum(t is False and p is True for t, p in zip(truth_cut, cut)),
                   exact_pages=sum(exact), eligible_pages=sum(map(len, documents)),
                   exact_documents=len(exact), eligible_documents=len(documents))


def summarize(counts):
    return {**counts, "exact_grouping": ratio(counts["exact_pages"], counts["eligible_pages"]),
            "coverage": ratio(counts["predicted_gaps"], counts["gaps"]),
            "minutes_per_1000": ratio(counts["active_ms"] / 60, counts["pages"])}


def pooled(collections):
    return {arm: {stage: sum((row[arm][stage] for row in collections), Counter())
                  for stage in ("before", "after")} for arm in ARMS}


def change(collections):
    sums = pooled(collections)
    old, new = (summarize(sums[arm]["before"]) for arm in ARMS)
    old_time, new_time = (summarize(sums[arm]["after"])["minutes_per_1000"] for arm in ARMS)
    return {"exact_gain": (new["exact_grouping"] - old["exact_grouping"]
                           if new["exact_grouping"] is not None and old["exact_grouping"] is not None else None),
            "minutes_saved_per_1000": old_time - new_time if old_time is not None and new_time is not None else None}


def bootstrap(collections, seed, repeats=10000):
    rows = list(collections)
    rng = random.Random(seed)
    trials = [change(rng.choices(rows, k=len(rows))) for _ in range(repeats)] if len(rows) >= 2 else []
    intervals = {}
    for metric in METRICS:
        # No denominator in a resample means the interval cannot be used for promotion.
        values = [trial[metric] for trial in trials]
        intervals[metric] = ([quantiles(values, n=40, method="inclusive")[i] for i in (0, 38)]
                             if values and None not in values else None)
    return intervals


def comparison(work, panel, returns, mode):
    locked = read(work / "locked.json")
    require(locked["panel"] == digest(panel), "Truth belongs to another panel")
    require(read(work / "timed" / "assignments.json")["truth_digest"] == digest(locked),
            "The locked truth has changed since timed packets were staged")
    evidence = read(work / "timed" / "evidence.json")
    validate_predictions(panel, evidence)
    corrected, times = fold(work, panel, "timed", returns, mode)
    by_run = {(item["run"], item["arm"]): item["active_ms"] for item in times}
    by_collection = defaultdict(lambda: {arm: {"before": Counter(), "after": Counter()} for arm in ARMS})
    for index, run in enumerate(panel["runs"]):
        truth = [locked["truth"][str(gap)] for gap in run["gaps"]]
        for arm in ARMS:
            raw = evidence["arms"][arm]
            before = tally(truth, [raw["gaps"][gap]["choice"] for gap in run["gaps"]])
            before["asked_to_check"] = sum(raw["gaps"][gap]["check"] for gap in run["gaps"])
            before["failed_windows"] = raw["failed_windows"][index]
            reader = run["roles"][arm]
            answers = [next(item["choice"] for item in corrected[str(gap)] if item["reader"] == reader)
                       for gap in run["gaps"]]
            after = tally(truth, answers)
            after["active_ms"] = by_run[index, arm]
            by_collection[run["collection"]][arm]["before"].update(before)
            by_collection[run["collection"]][arm]["after"].update(after)

    totals = pooled(by_collection.values())
    changes = change(by_collection.values())
    intervals = bootstrap(by_collection.values(), panel["config"]["seed"])
    repeats = []
    for name, row in by_collection.items():
        exact_gain = change([row])["exact_gain"]
        if (row["challenger"]["before"]["missed_starts"] > row["incumbent"]["before"]["missed_starts"]
                or (exact_gain is not None and exact_gain < -0.032)):
            repeats.append(name)
    old, new = (totals[arm]["before"] for arm in ARMS)
    quality = [summarize(totals[arm]["after"])["exact_grouping"] for arm in ARMS]
    criteria = {
        "processor_timing": mode == "processor",
        "final_panel": not panel["rehearsal"],
        "both_improvements_clear_zero": all(changes[key] is not None and changes[key] > 0
                                            and intervals[key] is not None and intervals[key][0] > 0
                                            for key in METRICS),
        "both_corrected_reach_98_percent": all(value is not None and value >= 0.98 for value in quality),
        "no_overall_error_increase": all(new[key] <= old[key]
                                         for key in ("missed_starts", "false_splits", "unresolved_outputs")),
        "no_collection_repeat_needed": not repeats,
    }

    def summary(arms):
        return {arm: {stage: summarize(data) for stage, data in stages.items()} for arm, stages in arms.items()}

    return {"panel": digest(panel), "timing_mode": mode, "total": summary(totals),
            "collections": {name: summary(row) for name, row in by_collection.items()}, "changes": changes,
            "paired_95_percent_intervals": intervals, "recheck_collections": repeats,
            "leave_one_collection_out": {name: change([row for key, row in by_collection.items() if key != name])
                                          for name in by_collection},
            "agreement": locked["agreement"], "criteria": criteria,
            "reference_resolution": {"adjudicated": len(locked["rulings"]),
                                     "still_unsure": sum(choice == "unsure" for choice in locked["truth"].values())},
            "active_minutes": {role: sum(item["active_ms"] for item in entries) / 60000
                               for role, entries in (("reference", locked["reference_time"]),
                                                     ("adjudication", locked["adjudication_time"]),
                                                     ("correction", times))}}
