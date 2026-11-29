#!/usr/bin/env python3
"""Reconcile the November 29 private comparison into aggregate-only bench data."""
import argparse
from collections import Counter
import csv
from hashlib import sha256
import json
from pathlib import Path
from statistics import mean, median
from zipfile import ZipFile

import ocr_panel_score as score

RESULTS = Path(__file__).resolve().parents[2] / "segbench-results"
OVIS = "ovisocr3"
PADDLE = "paddle-app-crops-bf16"
VISION = "apple-vision-app-crops"
MAC_TIMING_PAGES = frozenset(
    "p019 p028 p036 p064 p066 p065 p080 p018 p034 p015 p022 p045 p048 p055 p009 p031".split()
)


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


def score_local(path, truth, stratum, page, order_scoring=None):
    row = json.loads(path.read_text())
    if "meta" in row:
        meta = row["meta"]
        if meta["job"] != page:
            raise ValueError("Mac result does not match its staged page")
        parsed = row.get("parsed") or {}
        finish, text = meta["finish"], parsed.get("text", "")
    else:
        meta = row
        finish, text = row["finish"], row["text"]
    ok = finish == "stop" and bool(text.strip())
    result = score.score(truth, text if ok else "", stratum)
    order = order_scoring(truth, text) if ok and order_scoring else None
    if order:
        result.update(order_edit=order["edit"], order_matched=order["matched"], order_blocks=order["blocks"])
    return {
        **result, "ok": ok, "page": page,
        "reply": "ok" if ok else ("empty" if finish == "stop" else finish),
        "wall_s": meta["wall_s"], "mlx_peak_gb": meta.get("mlx_peak_gb"), "load_s": meta.get("load_s"),
        "transcription_sha256": sha256(text.strip().encode()).hexdigest() if ok else None,
    }


def with_time(rows):
    times = sorted(row["wall_s"] for row in rows)
    return {
        **aggregate(rows), "wall_s": round(sum(times), 2), "median_s": round(median(times), 2),
        "p95_s": times[round(0.95 * (len(times) - 1))],
        "mlx_peak_gib": max((row["mlx_peak_gb"] for row in rows if row["mlx_peak_gb"] is not None), default=None),
        "load_s": max((row["load_s"] for row in rows if row["load_s"] is not None), default=None),
    }


def peak_footprint(log, label):
    samples = [int(line.split()[0]) for line in log.read_text().splitlines() if line.strip().endswith(label)]
    if not samples:
        raise ValueError(f"No completed process measurement in {log.name}")
    return round(max(samples) / 2**30, 2)


def mac_report(mac, app, private):
    import ocr_rescore as rescoring
    from ovisocr3_mac import PUBLIC_BUDGETS

    rescoring.R.MANIFEST = RESULTS / "bench-corpus/manifest.jsonl"
    refs = {rescoring.R.job_id(row): row for row in rescoring.R.frozen()}
    scored = json.loads((private / "scored-results.json").read_text())
    groups, _ = subsets(scored)
    mac_rows = {}
    app_rows = []
    cap_probe = None
    for reference in groups["owner96"]:
        page = reference["page"]
        truth = (rescoring.P.TRUTH / "truth" / f"{page}.txt").read_text()
        mac_rows[page] = score_local(mac / "owner4096" / f"{page}.json", truth, "S0", page)
        if page in MAC_TIMING_PAGES:
            app_rows.append(score_local(app / f"{page}.json", truth, "S0", page))
        if reference["reply"] == "cap":
            cap_probe = score_local(app / f"{page}.json", truth, "S0", page)
    with (RESULTS / "ocr-scorers-pages.csv").open() as source:
        baseline = {(row["route"], row["page"]): float(row["nes"]) for row in csv.DictReader(source)
                    if row["set"] == "owner96"}
    owner = {}
    for group in ("owner96", "printed", "typewritten", "handwritten", "mixed", "forms/tables"):
        rows = [mac_rows[ref["page"]] for ref in groups[group]]
        owner[group] = {
            **with_time(rows),
            "paired": {
                route: paired(rows, {row["page"]: baseline[route, row["page"]] for row in rows})
                for route in ("apple-vision", "lightonocr-3-4b-mlx8", "qwen3.5-9b-mlx4")
            },
        }
    owner["owner96"]["peak_process_gib"] = peak_footprint(mac / "owner.log", "peak memory footprint")
    standalone_timed = [mac_rows[row["page"]] for row in app_rows]
    owner["timing_panel"] = {
        "standalone": with_time(standalone_timed), "processor": with_time(app_rows),
        "processor_delta": paired(app_rows, {row["page"]: strict(row) for row in standalone_timed}),
        "identical_transcriptions": sum(app_row["ok"] and
            app_row["transcription_sha256"] == standalone["transcription_sha256"]
            for app_row, standalone in zip(app_rows, standalone_timed, strict=True)),
        "processor_worker": json.loads((app / "metrics.json").read_text()),
    }
    if cap_probe:
        owner["processor_cap_probe"] = with_time([cap_probe])

    selection = json.loads((mac / "recovery-panel.json").read_text())
    recovery = {}
    budget_rows = {}
    for budget in PUBLIC_BUDGETS:
        groups = {"repetitive-cap": [], "other-cap": [], "control": []}
        for item in selection:
            page = item["page"]
            reference = refs[page]
            if reference["stratum"] != item["stratum"]:
                raise ValueError("Recovery panel differs from the reference")
            row = score_local(mac / f"public{budget}" / f"{page}.json", Path(reference["truth"]).read_text(),
                              item["stratum"], page, rescoring.Z.reading_order_edit)
            groups[item["group"]].append(row)
        budget_rows[budget] = groups
        recovery[str(budget)] = {group: with_time(rows) for group, rows in groups.items()}
    normal, extended = (budget_rows[budget] for budget in PUBLIC_BUDGETS)
    contrast = {
        group: paired(rows, {row["page"]: strict(row) for row in normal[group]})
        for group, rows in extended.items()
    }
    return {
        "owner_photographs": owner, "public_recovery": recovery, "public_recovery_comparison": contrast,
        "public_recovery_peak_process_gib": peak_footprint(mac / "public.log", "peak memory footprint"),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("private", type=Path, help="Private November 29 comparison directory")
    parser.add_argument("output", type=Path, help="Destination for aggregate JSON")
    parser.add_argument("--mac", type=Path, help="Private standalone Mac run directory")
    parser.add_argument("--app", type=Path, help="Private Processor coexistence results for the timing panel")
    args = parser.parse_args()
    if bool(args.mac) != bool(args.app):
        parser.error("--mac and --app must be supplied together")
    result = report(args.private)
    if args.mac:
        result["mac"] = mac_report(args.mac, args.app, args.private)
    args.output.write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    main()
