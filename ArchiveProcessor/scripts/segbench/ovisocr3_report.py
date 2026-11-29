#!/usr/bin/env python3
"""Reconcile the November 29 private comparison into aggregate-only bench data."""
import argparse
from collections import Counter
import csv
from hashlib import sha256
import json
from pathlib import Path
from statistics import mean
from zipfile import ZipFile

import ocr_panel_score as score

RESULTS = Path(__file__).resolve().parents[2] / "segbench-results"
OVIS = "ovisocr3"
PADDLE = "paddle-app-crops-bf16"
VISION = "apple-vision-app-crops"


def strict(row):
    return row["nes"] if row["reply"] == "ok" else 0.0


def aggregate(rows):
    answers = [row for row in rows if row["reply"] == "ok" and row["ok"]]
    order = [row for row in rows if row.get("order_edit") is not None]
    return {
        "pages": len(rows),
        "complete": len(answers),
        "replies": dict(sorted(Counter(row["reply"] for row in rows).items())),
        "strict_nes": round(100 * mean(map(strict, rows)), 2),
        "delivered_nes": round(100 * mean(row["nes"] for row in rows), 2),
        "complete_nes": round(100 * mean(row["nes"] for row in answers), 2) if answers else None,
        "words_missed_per_100": round(100 * sum(row["missed"] for row in rows) / sum(row["words"] for row in rows), 2),
        "words_added_per_100": round(100 * sum(row["added"] for row in rows) / sum(row["words"] for row in rows), 2),
        "order_edit_percent": round(100 * mean(row["order_edit"] for row in order), 2) if order else None,
        "order_pages": len(order),
        "order_matched": sum(row["order_matched"] for row in order),
        "order_blocks": sum(row["order_blocks"] for row in order),
    }


def paired(rows, baseline):
    left = [100 * strict(row) for row in rows]
    right = [100 * baseline[row["page"]] for row in rows]
    interval = score.paired(left, right, rounds=1600)
    return {
        "pages": len(left),
        "baseline_nes": round(mean(right), 2),
        **{key: round(interval[key], 2) for key in ("delta", "lo", "hi")},
    }


def verify_archives(private, scored):
    receipt = json.loads((private / "verified-local-receipt.json").read_text())
    for phase in ("ovis-whole", "ovis-newspapers", "paddle-newspapers"):
        name = phase + ".zip"
        blob = (private / name).read_bytes()
        if receipt[name] != {"bytes": len(blob), "sha256": sha256(blob).hexdigest()}:
            raise ValueError(f"Receipt mismatch for {name}")
        with ZipFile(private / name) as archive:
            if archive.testzip() or json.loads(archive.read("status.json")) != scored["status"][phase]:
                raise ValueError(f"Archive status mismatch for {phase}")


def subsets(scored):
    by_route = scored["scores"]
    ovis = by_route[OVIS]
    owner = [row for row in ovis if row["set"] == "owner96"]
    public = [row for row in ovis if row["set"] == "public895"]
    ovis_l9 = [row for row in public if "L9" in row["groups"]]
    groups = {
        "owner96": owner,
        "public895": public,
        "public880": [row for row in public if row["path"] == "public880"],
        "L9": ovis_l9,
    }
    for label, count in (("owner96", 96), ("public895", 895), ("public880", 880), ("L9", 15)):
        if len(groups[label]) != count or len({row["page"] for row in groups[label]}) != count:
            raise ValueError(f"Invalid {label} coverage")
    if {row["page"] for row in public if row["path"] == "public880"} & {row["page"] for row in ovis_l9}:
        raise ValueError("Public whole and newspaper runs overlap")
    for group in ("printed", "typewritten", "handwritten", "mixed", "forms/tables"):
        groups[group] = [row for row in owner if group in row["groups"]]
    return groups, {route: by_route[route] for route in (PADDLE, VISION)}


def report(private):
    scored = json.loads((private / "scored-results.json").read_text())
    verify_archives(private, scored)
    groups, crop_routes = subsets(scored)
    with (RESULTS / "ocr-scorers-pages.csv").open() as source:
        base = {(row["set"], row["route"], row["page"]): float(row["nes"]) for row in csv.DictReader(source)}
    summary = {name: aggregate(rows) for name, rows in groups.items()}
    for name, rows in groups.items():
        dataset = rows[0]["set"]
        if dataset == "owner96":
            candidates = ("apple-vision", "lightonocr-3-4b-mlx8", "qwen3.5-9b-mlx4", "gemini3.7-flash-gw")
        elif name in ("public895", "public880"):
            candidates = ("lightonocr3-4b", "gemini3.7-flash-gw")
        else:
            continue
        baselines = {
            route: {row["page"]: base[dataset, route, row["page"]] for row in rows}
            for route in candidates
        }
        if dataset == "owner96":
            baselines["vision-lighton-by-verified-kind"] = {
                row["page"]: baselines["lightonocr-3-4b-mlx8" if
                    {"handwritten", "mixed"}.intersection(row["groups"]) else "apple-vision"][row["page"]]
                for row in rows
            }
        summary[name]["paired"] = {route: paired(rows, values) for route, values in baselines.items()}
    summary["L9"]["paired"] = {
        route: paired(groups["L9"], {row["page"]: strict(row) for row in rows})
        for route, rows in crop_routes.items()
    }
    return {"groups": summary, "newspaper_comparators": {route: aggregate(rows) for route, rows in crop_routes.items()}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("private", type=Path, help="Private November 29 comparison directory")
    parser.add_argument("output", type=Path, help="Destination for aggregate JSON")
    args = parser.parse_args()
    args.output.write_text(json.dumps(report(args.private), indent=2) + "\n")


if __name__ == "__main__":
    main()
