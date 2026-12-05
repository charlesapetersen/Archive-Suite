"""Score the W52 subscription reads against the matching W46 attempts."""
from __future__ import annotations

from collections import defaultdict
from itertools import combinations
import json
from pathlib import Path
from statistics import median

import ocr_panel
from ocr_pair_matrix import FLOOR, RESULTS, UNCORRECTABLE, load_owner
from ocr_panel_score import paired, score
from ocr_subscription_compare import EFFORT, MODELS, cached, comparator_replies, original, subscription


STEM = "gpt-ocr-astra-terra"
ROUTES = {model: subscription.MODELS[model] for model in MODELS}
ROUTES.update({original.MODEL: "GPT-6.2 Sol", "gemini-3.7-flash": "Gemini 3.7 Flash"})
COHORTS = {"96": "Owner panel (96 attempts)", "owner95": "Scorable owner pages", "895": "Balanced public sample"}


def stats(rows, route):
    readings = [scores[route] for scores, _ in rows]
    durations = [times[route] for _, times in rows if route in times]
    return {**original.summary(readings), "median_seconds": median(durations) if durations else None,
            "max_seconds": max(durations, default=None)}


def pair_result(rows, left, right):
    pairs = [(scores[left], scores[right]) for scores, _ in rows]
    a, b = zip(*[(a or 0.0, b or 0.0) for a, b in pairs], strict=True)
    answered = [(a, b) for a, b in pairs if a is not None and b is not None]
    strict = paired(a, b)
    if answered:
        a, b = zip(*answered, strict=True)
        both = paired(a, b)
    else:
        both = None
    times = [t[left] - t[right] for _, t in rows if left in t and right in t] if left in MODELS and right in MODELS else []
    return {"left": left, "right": right, "strict": strict, "both_answered": both,
            "median_paired_seconds": median(times) if times else None}


def score_reading(truth, reply, stratum):
    reading = original.gateway.G.parsed(reply)
    return score(truth, reading["text"], stratum)["nes"] if reading else None


def results(root, sol_root, pages):
    missing = sum(cached(root, page, model) is None for page in pages for model in MODELS)
    if missing:
        raise SystemExit(f"{missing} new replies are pending. Complete both sets before publishing.")
    _, kinds = load_owner()
    public_reference = original.gateway.public_reference()
    groups = defaultdict(list)
    subgroups = defaultdict(lambda: defaultdict(list))
    for page in pages:
        sol, gemini = comparator_replies(page, sol_root)
        replies = {model: cached(root, page, model) for model in MODELS}
        replies.update({original.MODEL: sol, "gemini-3.7-flash": gemini})
        if page.set_name == "96":
            owner_id = page.job["page"]
            path = ocr_panel.TRUTH / "truth" / f"{owner_id}.txt"
        else:
            path = Path(public_reference[page.job["id"]]["truth"])
        truth = path.read_text()
        row = ({route: score_reading(truth, reply, page.stratum) for route, reply in replies.items()},
               {route: reply["seconds"] for route, reply in replies.items() if route != "gemini-3.7-flash"})
        groups[page.set_name].append(row)
        if page.set_name == "895":
            subgroups["895"][page.stratum].append(row)
        elif owner_id != UNCORRECTABLE:
            groups["owner95"].append(row)
            subgroups["owner95"][kinds[owner_id]].append(row)
    if {name: len(rows) for name, rows in groups.items()} != {"96": 96, "owner95": 95, "895": 150}:
        raise ValueError("The completed comparison has unexpected cohort sizes.")

    return {
        "models": ROUTES,
        "effort": EFFORT,
        "additional_charges_usd": 0,
        "owner_practical_floor_points": FLOOR,
        "sets": {name: {
            "routes": {route: stats(rows, route) for route in ROUTES},
            "pairs": [pair_result(rows, left, right) for left, right in combinations(ROUTES, 2) if left in MODELS],
            "groups": {group: {route: stats(group_rows, route) for route in ROUTES}
                       for group, group_rows in sorted(subgroups[name].items())},
        } for name, rows in ((name, groups[name]) for name in COHORTS)},
    }


def percent(value):
    return f"{value:.2%}" if value is not None else "—"


def seconds(value):
    return f"{value:.1f}" if value is not None else "—"


def gap(pair):
    if pair is None:
        return "—"
    return f"{100 * pair['delta']:+.2f} ({100 * pair['lo']:+.2f} to {100 * pair['hi']:+.2f})"


def table_row(*cells):
    return "| " + " | ".join(str(cell) for cell in cells) + " |"


def markdown(report):
    tables = [
        "| Cohort | Reader | Answered / attempts | Strict NES | Answered NES | Median seconds | Longest seconds |",
        "|---|---|---:|---:|---:|---:|---:|",
    ]
    for name, cohort in COHORTS.items():
        for route, row in report["sets"][name]["routes"].items():
            tables.append(table_row(cohort, ROUTES[route], f"{row['answered']} / {row['attempted']}",
                                    percent(row["strict_nes"]), percent(row["answered_nes"]),
                                    seconds(row["median_seconds"]), seconds(row["max_seconds"])))
    tables.extend(["", "## Paired differences", "",
                   "Each difference subtracts the second reader from the first. Scores and paired 95% intervals are in",
                   "percentage points. The time column gives the median of within-page differences for Astra and Terra,",
                   "which used the same timing method.", "",
                   "| Cohort | Readers | Strict pages | Strict gap (95% interval) | Both answered | Answered gap (95% interval) | Paired seconds |",
                   "|---|---|---:|---:|---:|---:|---:|"])
    for name, cohort in COHORTS.items():
        for pair in report["sets"][name]["pairs"]:
            answer = pair["both_answered"]
            tables.append(table_row(cohort, f"{ROUTES[pair['left']]} vs {ROUTES[pair['right']]}",
                                    pair["strict"]["n"], gap(pair["strict"]), answer["n"] if answer else 0,
                                    gap(answer), seconds(pair["median_paired_seconds"])))
    for name in ("owner95", "895"):
        title = "Scorable owner pages by kind" if name == "owner95" else "Public sample by stratum"
        tables.extend(["", f"## {title}", "", "Each reader column gives strict NES and usable replies.", "",
                       table_row("Group", "Pages", *ROUTES.values()), table_row("---", "---:", *(["---:"] * len(ROUTES)))])
        for group, rows in report["sets"][name]["groups"].items():
            tables.append(table_row(group, next(iter(rows.values()))["attempted"],
                                    *(f"{percent(r['strict_nes'])} ({r['answered']})" for r in rows.values())))
    return """# GPT-6.2 Astra and GPT-6.1 Terra OCR through the ChatGPT subscription

Both models read the frozen 96 owner images and the same sample of 150 public images at low effort.
The comparison reuses GPT-6.2 Sol and Gemini 3.7 Flash replies from [W46](gpt-subscription-ocr.md).
The new runs incurred $0 in additional charges. NES measures character edit similarity. Strict NES gives
failed reads zero. Answered NES averages the usable replies for each reader.

""" + "\n".join(tables) + """

## Measurement card

- **Truth.** Claude Opus 5.5 and Gemini 3.8 Flash drafted the owner references and the owner adjudicated their
  disagreements. The blind check found four truth errors among 59 disagreements raised by Qwen3.6-27B.
  The handwriting review corrected 12 places and left 10 unresolved. Gemini 3.7 Flash shares a family
  with a drafter. Public references come from the source datasets' published transcriptions.
  [Adjudication](ocr-truth.md) · [Blind bias check](ocr-truth-bias-score.md) · [Handwriting review](ocr-hands-rescore.md)
- **Selection.** All 96 W46 owner attempts, drawn after replacing the 19 pages where Apple Vision read
  fewer than 20 words. The 95-page accuracy view excludes the print with an uncorrectable reference.
  The public sample selects the first ten job IDs per stratum in the frozen seeded hash order.
  [Owner draw](ocr-vision-unfiltered.md) · [Scorable-photo policy](ocr-scorable-photos.md)
- **Comparison.** All four routes used the frozen JPEG bytes and benchmark transcription prompt. Codex
  received the W46 transcription-only instruction in the prompt and as a developer instruction. The
  signed-in Codex app server (CLI 0.171.0-alpha.13.2) listed both new
  models with image input and low effort, acknowledged the model and effort on each ephemeral thread,
  and each transcribed a synthetic image exactly before collection. The collector checked included
  usage and the absence of paid credits before each wave. The new times cover ephemeral thread creation
  and reply delivery with up to four reads in flight. Sol's historical times include a fresh CLI process per
  page. Codex controls its system instructions and generation limits. Gemini 3.7 Flash used low
  reasoning, temperature zero and an 8,192-token gateway cap.
  All replies use the same W46 benchmark parser and per-stratum scorer.
- **Noise.** The paired intervals bootstrap pages within each cohort (10,000 draws). They show page-to-page
  variation for one saved reply per route and page. The settings comparison uses a practical floor of
  0.5 NES points. The public sample has no measured repeat-run threshold. The intervals do not estimate
  how much an individual model's answer might vary if asked again.
  [Repeat-run measurements](ocr-rerun-noise.md)
- **Scope.** These scores describe the Codex subscription configuration and two historical comparators.
  They cover 150 of the 895 public pages. API-key accuracy, per-page billing and comparable single-worker
  timings for all readers remain unmeasured.

The collection command was `ocr_subscription_compare.py collect --workers 4 --limit 48 --batches 11`.
Rebuild the aggregates from the private caches with `ocr_subscription_compare.py score` in the
segbench scoring environment (RapidFuzz, SacreBLEU 2.5.1, regex and NumPy).
"""


def publish(root, sol_root, pages):
    report = results(root, sol_root, pages)
    (RESULTS / f"{STEM}.json").write_text(json.dumps(report, indent=2) + "\n")
    (RESULTS / f"{STEM}.md").write_text(markdown(report))
