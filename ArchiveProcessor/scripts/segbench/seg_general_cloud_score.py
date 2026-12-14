"""Score paired frozen Mac runs against agreement between two independent reference routes."""
from __future__ import annotations

import argparse
from collections import Counter
import json
import math
from pathlib import Path
import random
from statistics import mean, quantiles

from seg_general_eval import digest, read, sha
from seg_general_eval_score import summarize, tally
from seg_general_replay import LOCAL_ARMS, SHIPPED_DIGEST, window

THRESHOLDS = {"shipped-c1": 0.995, "shipped-c3": 0.995, "seed-47": 0.99593}
VALID_CALIBRATION_METHODS = ("confidence", "logit_mean_disagree")
ARM_SCORING_CONFIGS = {
    "shipped-c1": {
        "prompt_id": "c1",
        "calibration_method": "confidence",
        "threshold": 0.995,
        "quantization_bits": 8,
        "decision_token_ids": None,
    },
    "shipped-c3": {
        "prompt_id": "c3",
        "calibration_method": "confidence",
        "threshold": 0.995,
        "quantization_bits": 8,
        "decision_token_ids": None,
    },
    "seed-47": {
        "prompt_id": "c3",
        "calibration_method": "logit_mean_disagree",
        "threshold": 0.99593,
        "quantization_bits": 8,
        "decision_token_ids": None,
    },
}
ROUTES = ("codex", "gemini")


def window_numbers(count):
    return [list(range(lo + 1, hi + 1)) for lo, hi in window.windows(count)]


def estimates(records, photo_kinds, threshold, *, calibration_method="confidence"):
    """Keep failed observations out of the vote and expose insufficient support.

    `calibration_method` is an explicit independent field (`"confidence"` or
    `"logit_mean_disagree"`): changing `threshold` NEVER flips the scoring algorithm.
    """
    if calibration_method not in VALID_CALIBRATION_METHODS:
        raise ValueError(
            f"Unsupported calibration_method {calibration_method!r}; expected one of {VALID_CALIBRATION_METHODS}"
        )
    logit = calibration_method == "logit_mean_disagree"
    votes = [[] for _ in photo_kinds[1:]]
    missing_logprobs = set()
    failed = 0
    for record in records:
        if record is None:
            failed += 1
            continue
        for gap, vote in record["boundaries"].items():
            exact = record.get("logprobs", {}).get(str(gap))
            weight = exact["logit_diff"] if logit and exact is not None else vote["confidence"]
            if logit and exact is None:
                missing_logprobs.add(int(gap) - 1)
                continue
            if not logit and vote["decision"] == "continue":
                weight = 1 - weight
            votes[int(gap) - 1].append((vote["decision"], weight))
    result = []
    for i, observed in enumerate(votes):
        left, right = photo_kinds[i:i + 2]
        if right in ("box", "folder"):
            result.append((right, False))
            continue
        if left in ("box", "folder"):
            result.append(("new", False))
            continue
        if not observed:
            result.append((None, True))
            continue
        decisions, weights = zip(*observed)
        p = mean(weights)
        if logit:
            p = 1 / (1 + math.exp(-max(-700, min(700, p))))
        confidence = 0 if logit and len(set(decisions)) > 1 else max(p, 1 - p)
        result.append(("new" if p >= 0.5 else "same", confidence <= threshold or i in missing_logprobs))
    return result, failed


def reference(answers_a, answers_b):
    return [a if a is not None and a == b else "unsure"
            for (a, _), (b, _) in zip(answers_a, answers_b, strict=True)]


def assess(truth, estimates, failed):
    proposed, flags = zip(*estimates, strict=True)
    corrected = [
        known if flag and known != "unsure" else guess
        for known, guess, flag in zip(truth, proposed, flags, strict=True)
    ]
    before = tally(truth, proposed)
    after = tally(truth, corrected)
    before["checks"] = sum(flags)
    before["failed_windows"] = failed
    return {"before": before, "after": after}


def pooled(rows, arm):
    totals = {stage: Counter() for stage in ("before", "after")}
    for row in rows:
        for stage, counts in totals.items():
            counts.update(row[arm][stage])
    return totals


def describe(value):
    result = {}
    for stage, counts in value.items():
        row = summarize(counts)
        # This replay simulates corrections and has no observed review time.
        row.pop("minutes_per_1000")
        known = counts["resolved_gaps"]
        row["gap_accuracy"] = ((counts["paired_resolved_gaps"] - counts["false_splits"] - counts["missed_starts"])
                               / known if known else None)
        result[stage] = row
    before = result["before"]
    before["checks_per_100_pages"] = 100 * before["checks"] / before["pages"]
    return result


def difference(rows, incumbent):
    old = describe(pooled(rows, incumbent))
    new = describe(pooled(rows, "seed-47"))
    changes = {
        "checks_saved_per_100": old["before"]["checks_per_100_pages"] - new["before"]["checks_per_100_pages"],
        "missed_starts_change": new["before"]["missed_starts"] - old["before"]["missed_starts"],
        "false_splits_change": new["before"]["false_splits"] - old["before"]["false_splits"],
    }
    for stage in ("before", "after"):
        old_exact, new_exact = old[stage]["exact_grouping"], new[stage]["exact_grouping"]
        changes[f"exact_page_gain_{stage}"] = (
            new_exact - old_exact if old_exact is not None and new_exact is not None else None
        )
    return changes


def comparisons(rows):
    result = {}
    for incumbent in LOCAL_ARMS[:-1]:
        rng = random.Random(47)
        draws = [difference(rng.choices(rows, k=len(rows)), incumbent) for _ in range(2000)]
        change = difference(rows, incumbent)
        intervals = {}
        for key in change:
            values = [draw[key] for draw in draws]
            intervals[key] = (None if None in values
                              else [quantiles(values, n=40, method="inclusive")[i] for i in (0, 38)])
        result[incumbent] = {
            "difference": change,
            "paired_95_percent_bootstrap": intervals,
            "leave_one_collection_out": [difference(rows[:i] + rows[i + 1:], incumbent)
                                         for i in range(len(rows))],
        }
    return result


def cloud_records(panel, box, route):
    for nums in window_numbers(len(box["pages"])):
        receipt = read(panel / "cloud" / route / box["id"] / f"{nums[0]:04}-{nums[-1]:04}.json")
        if receipt["window"] != nums:
            raise ValueError("cloud receipt covers another window")
        yield receipt["answer"]


def local_records(panel, arm):
    indexed = {}
    for line in (panel / f"{arm}.jsonl").read_text().splitlines():
        row = json.loads(line)
        key = row["collection"], tuple(row["window"])
        if row["model"] != arm or key in indexed:
            raise ValueError("local receipt is duplicated or belongs to a different arm")
        indexed[key] = row if row["status"] == "ok" else None
    return indexed


def score(panel):
    frozen = read(panel / "panel.json")
    weights = {arm: read(panel / f"{arm}-weights.json")["weights_sha256"] for arm in LOCAL_ARMS}
    if any(weights[arm] != SHIPPED_DIGEST for arm in LOCAL_ARMS[:-1]) or not sha(weights["seed-47"]):
        raise ValueError("weight receipts do not identify the frozen comparison")
    boxes = frozen["boxes"]
    locals_by_arm = {arm: local_records(panel, arm) for arm in LOCAL_ARMS}
    sealed = []
    all_rows = []
    for box in boxes:
        count = len(box["pages"])
        photo_kinds = box["photo_kinds"]
        if len(photo_kinds) != count or set(photo_kinds) - {"box", "folder", "document"}:
            raise ValueError("frozen divider inventory does not match the panel")
        clouds = {route: estimates(cloud_records(panel, box, route), photo_kinds, 0) for route in ROUTES}
        truth = reference(*(answers for answers, _ in clouds.values()))
        window_keys = [(box["id"], tuple(nums)) for nums in window_numbers(count)]
        paired = {}
        for arm, rows in locals_by_arm.items():
            arm_cfg = ARM_SCORING_CONFIGS[arm]
            predictions, failed = estimates(
                [rows[key] for key in window_keys],
                photo_kinds,
                arm_cfg["threshold"],
                calibration_method=arm_cfg["calibration_method"],
            )
            paired[arm] = assess(truth, predictions, failed)
        if box["shelf"] == "test":
            sealed.append(paired)
        all_rows.append({"id": box["id"], "material": box["material"], "shelf": box["shelf"],
                         "reference_known_gaps": sum(value != "unsure" for value in truth),
                         "reference_fixed_divider_gaps": sum(
                             left != "document" or right != "document"
                             for left, right in zip(photo_kinds, photo_kinds[1:])
                         ),
                         "reference_failed_windows": {route: failed for route, (_, failed) in clouds.items()},
                         "arms": {arm: describe(counts) for arm, counts in paired.items()}})
    return {"panel_sha256": digest(frozen), "weights_sha256": weights, "thresholds": THRESHOLDS,
            "two_cloud_families": ROUTES, "collections": all_rows,
            "sealed_totals": {arm: describe(pooled(sealed, arm)) for arm in LOCAL_ARMS},
            "sealed_comparisons": comparisons(sealed)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("panel", type=Path)
    args = parser.parse_args()
    print(json.dumps(score(args.panel), indent=2, allow_nan=False))
