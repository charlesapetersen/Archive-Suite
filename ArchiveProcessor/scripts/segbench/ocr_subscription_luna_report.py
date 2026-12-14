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
from ocr_panel_score import normal, score, STRATA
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


def normalized_length(text, stratum):
    options = STRATA[stratum]
    return len(normal(text, options.get("keep", frozenset()), options.get("hyphens", False)))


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
    short_replies = defaultdict(lambda: dict.fromkeys(NAMES, 0))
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
        attempts = {
            "gpt": (reply, reply["seconds"]),
            "sol": (sol, sol["seconds"]),
            "gemini": (gemini, gemini["meta"]["wall_s"]),
        }
        public_length = normalized_length(truth, page.stratum) if page.set_name == "895" else 0
        row = {}
        for key, (attempt, elapsed) in attempts.items():
            parsed = luna.sol.gateway.G.parsed(attempt)
            nes = None
            if parsed is not None:
                text = parsed["text"]
                nes = scorer(truth, text, page.stratum)["nes"]
                if public_length and 2 * normalized_length(text, page.stratum) < public_length:
                    short_replies[group][key] += 1
            row[key] = (nes, elapsed)
        cohorts[page.set_name].append(row)
        strata[page.set_name][group].append(row)

    sets = {
        key: {**summarize(rows), "groups": {name: summarize(group) for name, group in sorted(strata[key].items())}}
        for key, rows in cohorts.items()
    }
    sol_results = json.loads((RESULTS / "gpt-subscription-ocr-full.json").read_text())
    public = sol_results["public"]
    for key, baseline in (("gpt", "sol"), ("gemini", "gemini")):
        for actual, expected in (
            (sets["96"]["routes"][baseline], sol_results["owner"][key]),
            (sets["895"]["routes"][baseline], public["routes"][key]),
            *((group["routes"][baseline], public["strata"][name]["routes"][key])
              for name, group in sets["895"]["groups"].items()),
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
        "public_replies_below_half_reference_length": {
            name: short_replies[name] for name in sets["895"]["groups"]
        },
        "timing": {"batches_logged": len(batch_times), "batch_wall_seconds": round(sum(batch_times), 1)},
    }


def markdown(result):
    timing = result["timing"]
    short = result["public_replies_below_half_reference_length"]
    short_total = {key: sum(group[key] for group in short.values()) for key in NAMES}
    lines = [
        "# GPT-6 Luna OCR through the ChatGPT subscription",
        "",
        "GPT-6 Luna attempted all 895 frozen public pages and all 96 scored owner pages at low effort. "
        "The comparison pairs each page with the saved GPT-6.2 Sol and Gemini 3.7 Flash reads. "
        "Codex used included subscription usage with $0 in additional charges.",
        "",
        "Strict normalized edit similarity (NES) gives unparseable replies zero. Answered NES averages "
        "the replies that passed the transcription parser. NES measures character-level similarity to the reference. "
        "The paired answered gaps use only pages where both routes answered.",
        "",
        f"Of the parseable public replies, {short_total['gpt']} from Luna, {short_total['sol']} from Sol and "
        f"{short_total['gemini']} from Gemini contained fewer than half as many normalized characters as "
        f"their references. Luna produced {short['N4']['gpt']} such replies on the 40 Hebrew book-hand pages alone.",
        "",
        f"The {timing['batches_logged']} logged Luna batches took {timing['batch_wall_seconds'] / 60:.1f} minutes. "
        "Elapsed batch time includes subscription checks and overlapping page reads. Attempt time for Luna "
        "starts before the ephemeral thread is created. Sol’s attempt time includes launching a CLI process. "
        "Gemini’s time is the saved gateway attempt. The paired time gap is the median of the page-by-page "
        "time differences.",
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
        "- **Truth.** The public references are the source datasets’ frozen published transcriptions, scored "
        "as in the full Sol comparison. Claude Opus 5.5 and Gemini 3.8 Flash drafted the owner references "
        "and the owner adjudicated their disagreements. The 96 use the historical references and scorer at "
        "`3c29710ab` to reproduce both baselines on the same footing. Gemini 3.7 Flash shares a model family "
        "with a drafter. The historical cohort includes a print with a reference the later "
        "[scorable-photo review](ocr-scorable-photos.md) found uncorrectable. "
        "See [the original measurement card](gpt-subscription-ocr.md).",
        "- **Selection.** All 895 public pages across 15 strata and all 96 scored owner pages. The owner "
        "selection replaced 19 pages on which Vision found fewer than 20 words, including four tagged handwritten. "
        "Public pooled scores weight each page equally. See [the frozen corpus and stratum names](bench-corpus/README.md#what-is-frozen).",
        "- **Comparison.** Codex confirmed the exact Luna model, image support and low effort. Luna used a "
        "fresh ephemeral Codex thread and the same local JPEG attachment and user prompt as the Sol CLI. "
        "Sol receipts verify against the frozen JPEG and benchmark prompt hashes. Luna’s cache key "
        "also hashes the shared transcription instruction. Codex and the Gemini gateway have their own "
        "system instructions and generation limits. Tool overhead differs between the timing routes.",
        "- **Noise.** The intervals use 10,000 paired bootstrap resamples. Treat owner-panel differences "
        "inside the 0.49-point rerun floor or with a 95% interval spanning zero as ties. The public corpus "
        "has no measured rerun floor for Luna. The stratum intervals are descriptive and use no correction for "
        "multiple comparisons.",
        "- **Scope.** These scores describe one saved reply on each frozen page under its configured route. "
        "The timing compares these end-to-end routes under their recorded conditions.",
        "",
        "## Reproducing the comparison",
        "",
        "With the private reply and reference caches available, extract "
        "`ArchiveProcessor/scripts/segbench/ocr_panel_score.py` from `3c29710ab` into a private scratch folder. "
        "Run `ArchiveProcessor/scripts/segbench/ocr_subscription_luna_report.py --historical-scorer <path>` "
        "with the scoring dependencies installed. The offline reporter verifies both published baselines and "
        "writes the aggregate JSON and this card. If the derived JPEGs are missing, restore them first with "
        "`ocr_subscription_luna.py prepare` under the suite's heavy-work lock.",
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
