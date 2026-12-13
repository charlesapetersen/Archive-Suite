#!/usr/bin/env python3
"""Publish aggregate-only Luna OCR comparisons from the completed private cache."""
from __future__ import annotations

import argparse
from collections import defaultdict
import importlib.util
import json
import math
from pathlib import Path
import re
from statistics import median

import ocr_panel
from ocr_pair_matrix import load_owner
from ocr_panel_score import score
from ocr_subscription_compare import comparator_replies
from ocr_subscription_compare_report import gap, percent, seconds, table_row
from ocr_subscription_gpt_full_report import group_result, RESULTS
import ocr_subscription_luna as luna


STEM = "gpt-6-luna-subscription-ocr"
NAMES = {"gpt": "GPT-6 Luna (low)", "sol": "GPT-6.2 Sol (low)", "gemini": "Gemini 3.7 Flash"}
OWNER_TRUTH = ocr_panel.TRUTH / "truth-before-20261205-durable-errors"
SETS = {"96": "Owner panel", "895": "Public corpus"}


def load_historical_score(path):
    spec = importlib.util.spec_from_file_location("historical_owner_scorer", path)
    scorer = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(scorer)
    return scorer.score


def reading(scorer, truth, stratum, reply):
    parsed = luna.sol.gateway.G.parsed(reply)
    return scorer(truth, parsed["text"], stratum)["nes"] if parsed else None


def summarize(rows):
    result = group_result(rows)
    for key, pairs in result["pairs"].items():
        pairs["median_attempt_difference_seconds"] = median(row["gpt"][1] - row[key][1] for row in rows)
    return result


def report(frozen, historical_score):
    pending = sum(luna.cached(page) is None for page in frozen)
    if pending:
        raise SystemExit(f"{pending} frozen pages remain pending.")
    _, owner_kinds = load_owner()
    public_truth = luna.sol.gateway.public_reference()
    cohorts = {key: [] for key in SETS}
    strata = {key: defaultdict(list) for key in SETS}
    for page in frozen:
        sol, gemini = comparator_replies(page, luna.sol.ROOT)
        reply = luna.cached(page)
        if page.set_name == "96":
            owner_id = page.job["page"]
            path = OWNER_TRUTH / f"{owner_id}.txt"
            scorer, group = historical_score, owner_kinds[owner_id]
        else:
            path = Path(public_truth[page.job["id"]]["truth"])
            scorer, group = score, page.stratum
        truth = path.read_text()
        row = {
            "gpt": (reading(scorer, truth, page.stratum, reply), reply["seconds"]),
            "sol": (reading(scorer, truth, page.stratum, sol), sol["seconds"]),
            "gemini": (reading(scorer, truth, page.stratum, gemini), gemini["meta"]["wall_s"]),
        }
        cohorts[page.set_name].append(row)
        strata[page.set_name][group].append(row)

    sets = {
        key: {**summarize(rows), "groups": {name: summarize(group) for name, group in sorted(strata[key].items())}}
        for key, rows in cohorts.items()
    }
    sol_results = json.loads((RESULTS / "gpt-subscription-ocr-full.json").read_text())
    for key, baseline in (("gpt", "sol"), ("gemini", "gemini")):
        for actual, expected in (
            (sets["96"]["routes"][baseline], sol_results["owner"][key]),
            (sets["895"]["routes"][baseline], sol_results["public"]["routes"][key]),
        ):
            for field in ("attempted", "answered", "strict_nes", "answered_nes"):
                if not math.isclose(actual[field], expected[field], rel_tol=0, abs_tol=1e-12):
                    raise SystemExit(f"Replayed {baseline} baseline differs from the published {field}.")

    batch_log = (luna.ROOT / "collection.log").read_text()
    batch_times = [float(value) for value in re.findall(r"^Batch wall seconds ([\d.]+)$", batch_log, re.M)]
    return {
        "model": luna.MODEL,
        "effort": luna.sol.EFFORT,
        "models": NAMES,
        "additional_charges_usd": 0,
        "sets": sets,
        "timing": {"batches_logged": len(batch_times), "batch_wall_seconds": round(sum(batch_times), 1)},
    }


def markdown(result):
    timing = result["timing"]
    lines = [
        "# GPT-6 Luna OCR through the ChatGPT subscription",
        "",
        "GPT-6 Luna attempted all 895 frozen public pages and all 96 scored owner pages at low effort. "
        "The comparison pairs each page with the saved GPT-6.2 Sol and Gemini 3.7 Flash reads. "
        "Codex used included subscription usage with $0 in additional charges.",
        "",
        "Strict normalized edit similarity (NES) gives unparseable replies zero. Answered NES averages "
        "the usable replies. The paired answered gaps use only pages where both routes answered.",
        "",
        f"The {timing['batches_logged']} logged Luna batches took {timing['batch_wall_seconds'] / 60:.1f} minutes. "
        "Elapsed batch time includes subscription checks and overlapping page reads. Attempt time for Luna "
        "starts before the ephemeral thread is created. Sol’s attempt time includes launching a CLI process.",
    ]
    for key, label in SETS.items():
        cohort = result["sets"][key]
        groups = [("All pages", cohort), *cohort["groups"].items()]
        lines += [
            "", f"## {label}", "",
            "| Group | Reader | Usable / attempted | Strict NES | Answered NES | Median seconds |",
            "|---|---|---:|---:|---:|---:|",
        ]
        for group, values in groups:
            for route, stats in values["routes"].items():
                lines.append(table_row(group, NAMES[route], f"{stats['answered']} / {stats['attempted']}",
                                       percent(stats["strict_nes"]), percent(stats["answered_nes"]),
                                       seconds(stats["median_seconds"])))
        lines += [
            "", "Gaps are Luna minus the comparator in percentage points, with paired 95% intervals.", "",
            "| Group | Comparator | Strict pairs | Strict gap | Both answered | Answered gap | Median seconds difference |",
            "|---|---|---:|---:|---:|---:|---:|",
        ]
        for group, values in groups:
            for route, pairs in values["pairs"].items():
                strict, both = pairs["strict"], pairs["both_answered"]
                lines.append(table_row(group, NAMES[route], strict["n"], gap(strict), both["n"] if both else 0,
                                       gap(both), f"{pairs['median_attempt_difference_seconds']:+.1f}"))
    lines += [
        "", "## Measurement card", "",
        "- **Truth.** The public transcriptions use the frozen source references and the public Sol scorer. "
        "The 96 use the historical owner references and scorer at `3c29710ab`. The baseline scores were "
        "replayed to verify both choices. Gemini shares a model family with a drafter of the owner truth. "
        "See [the original measurement card](gpt-subscription-ocr.md).",
        "- **Selection.** All 895 public pages across 15 strata and all 96 scored owner pages. The owner "
        "selection replaced pages on which Vision found fewer than 20 words. Public pooled scores weight each page equally.",
        "- **Comparison.** Codex confirmed the exact Luna model, image support and low effort. Luna used a "
        "fresh ephemeral Codex thread and the same local JPEG attachment and user prompt as the Sol CLI. "
        "Sol receipts verify against the frozen JPEG and benchmark prompt hashes. Luna’s cache key "
        "also hashes the shared transcription instruction. Codex and the Gemini gateway have their own "
        "system instructions and generation limits. Tool overhead differs between the timing routes.",
        "- **Noise.** The intervals use 10,000 paired bootstrap resamples. Interpret a difference whose "
        "interval crosses zero cautiously. The owner panel’s measured rerun floor is 0.49 points. "
        "The public corpus has no measured rerun floor for Luna.",
        "- **Scope.** These scores describe one completed attempt on each frozen page under its configured route.",
        "",
    ]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--historical-scorer", type=Path, required=True)
    args = parser.parse_args()
    result = report(luna.pages(), load_historical_score(args.historical_scorer))
    (RESULTS / f"{STEM}.json").write_text(json.dumps(result, indent=2) + "\n")
    (RESULTS / f"{STEM}.md").write_text(markdown(result))


if __name__ == "__main__":
    main()
