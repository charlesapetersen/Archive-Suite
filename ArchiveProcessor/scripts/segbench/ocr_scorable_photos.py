#!/usr/bin/env python3
"""Re-score the saved owner OCR comparisons without the uncorrectable print reference."""
import argparse
import csv
import json
from pathlib import Path
from statistics import mean

import ocr_panel
import ocr_subscription_gpt as gpt
from ocr_pair_matrix import UNCORRECTABLE, interval, load_owner
from ocr_panel_score import score
from ovisocr3_report import OVIS, RESULTS, score_local, subsets


def read_json(path):
    return json.loads(path.read_text())


def cached_scores(rows):
    scores = {row["page"]: row["nes"] if row["ok"] else None for row in rows}
    if len(scores) != len(rows):
        raise ValueError("Duplicate saved score for an owner photograph.")
    return scores


def gpt_scores(root):
    prompt, jobs = gpt.inputs("96")
    gemini = gpt.gateway.G
    gemini.MODEL = gpt.gateway.GEMINI_MODEL
    rows = {}
    for job, source in jobs:
        page = job["page"]
        truth = (ocr_panel.TRUTH / "truth" / f"{page}.txt").read_text()
        replies = (gpt.saved_reply(gpt.destination(root, "96", job), gpt.fingerprint(prompt, job)),
                   gpt.baseline_reply("96", job, source, prompt))
        if page in rows:
            raise ValueError("Duplicate GPT photograph in the frozen manifest.")
        rows[page] = tuple(score(truth, reading["text"], "S0")["nes"] if reading else None
                           for reading in map(gemini.parsed, replies))
    return ({page: v[0] for page, v in rows.items()}, {page: v[1] for page, v in rows.items()})


def comparison(left, right, pages, both_answered=False):
    pairs = [(left[page], right[page]) for page in sorted(pages)]
    if both_answered:
        pairs = [(a, b) for a, b in pairs if a is not None and b is not None]
    if not pairs:
        return ("0", "—", "—", "—")
    a, b = zip(*[(a or 0.0, b or 0.0) for a, b in pairs])
    n, delta, lo, hi = interval([x - y for x, y in zip(a, b, strict=True)], 10_000)
    return (str(n), f"{mean(a):.2%}", f"{mean(b):.2%}", f"{delta:+.2f} [{lo:+.2f}, {hi:+.2f}]")


def table(artifacts):
    colab = artifacts / "colab-ocr-comparison-20261128"
    groups, _ = subsets(read_json(colab / "scored-results.json"))
    owner = {row["page"] for row in groups["owner96"]}
    prints = {row["page"] for row in groups["printed"]}
    _, kinds = load_owner()
    if owner != kinds.keys() or prints != {p for p, k in kinds.items() if k == "printed"}:
        raise ValueError("Owner panel membership differs from the frozen kind table.")
    if len(prints) != 28 or UNCORRECTABLE not in prints:
        raise ValueError("Expected the uncorrectable print in the original 28-print group.")
    baseline_names = {"apple-vision": "Apple Vision", "lightonocr-3-4b-mlx8": "Mac LightOnOCR-3 8-bit",
                      "qwen3.5-9b-mlx4": "Mac Qwen3.5 9B 4-bit",
                      "gemini3.7-flash-gw": "Gemini 3.7 Flash (gateway)"}
    with (RESULTS / "ocr-scorers-pages.csv").open(newline="") as source:
        cached = [row for row in csv.DictReader(source) if row["set"] == "owner96"
                  and row["route"] in baseline_names]
    routes = {name: cached_scores([dict(row, ok=row["ok"] == "True", nes=float(row["nes"]))
                                  for row in cached if row["route"] == key])
              for key, name in baseline_names.items()}
    vision, light, qwen, gemini = baseline_names.values()
    proxy = "Vision / LightOnOCR by verified kind"
    routes[proxy] = {p: routes[light if kinds[p] in {"handwritten", "mixed"} else vision][p] for p in owner}
    gpt_name = "GPT-6.2 Sol (low)"
    routes[gpt_name], gpt_gemini = gpt_scores(artifacts / "gpt-subscription-ocr")
    if gpt_gemini.keys() != routes[gemini].keys() or any(
        (gpt_gemini[p] is None) != (routes[gemini][p] is None) or
        abs((gpt_gemini[p] or 0) - (routes[gemini][p] or 0)) > 0.00000051 for p in owner
    ):
        raise ValueError("The saved gateway Gemini replies differ from the panel scores.")
    routes[gemini] = gpt_gemini
    ovis_colab, ovis_mac, ocria = "Colab OvisOCR3 BF16", "Mac OvisOCR3 BF16", "Colab OCRia-nano-1 CPU"
    routes[ovis_colab] = cached_scores(groups["owner96"])
    mac = artifacts / "w46-ovis-mac" / "evidence" / "owner4096"
    routes[ovis_mac] = cached_scores([
        score_local(mac / f"{p}.json", (ocr_panel.TRUTH / "truth" / f"{p}.txt").read_text(), "S0", p)
        for p in sorted(owner)
    ])
    ocria_result = read_json(colab / "ocria" / "extension-scored-results.json")
    routes[ocria] = cached_scores([r for r in ocria_result["scores"]["ocria-nano-1"] if r["set"] == "owner96"])
    printed_result = read_json(RESULTS / "bench-corpus" / "printed-panel-results.json")
    raw, contrast = "Tesseract 5.5.3", "Tesseract 5.5.3 with contrast"
    for name, key in ((raw, "owner-tess-raw"), (contrast, "owner-tess-contrast")):
        routes[name] = cached_scores(printed_result["owner_tesseract"][key]["pages"])
    if any(values.keys() != owner for values in routes.values()):
        raise ValueError("A comparison route does not cover the frozen 96 attempts.")

    header = ["Set", "Reader", "Comparator", "Strict pairs", "Reader NES", "Comparator NES",
              "Strict gap [95% interval]", "Both answered", "Reader NES", "Comparator NES",
              "Answered gap [95% interval]"]
    print("| " + " | ".join(header) + " |")
    print("| " + " | ".join(["---"] * 3 + ["---:"] * 8) + " |")
    shared = [(gpt_name, gemini), (ovis_mac, vision), (ovis_mac, light), (ovis_mac, qwen),
              (ocria, vision), (raw, vision), (contrast, raw), (light, vision)]
    for label, original, ovis_baselines in [
        ("All scorable photos", owner, (proxy, vision, light, qwen, gemini)),
        ("Scorable print", prints, (vision,)),
    ]:
        pages = original - {UNCORRECTABLE}
        for left, right in [*shared, *((ovis_colab, base) for base in ovis_baselines)]:
            strict = comparison(routes[left], routes[right], pages)
            answered = comparison(routes[left], routes[right], pages, both_answered=True)
            print("| " + " | ".join((label, left, right, *strict, *answered)) + " |")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifacts", type=Path, help="Private Archive Suite artifact root")
    table(parser.parse_args().artifacts)
