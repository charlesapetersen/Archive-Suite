#!/usr/bin/env python3
"""Read the frozen owner photographs and pilot two output budgets on the public set.

Run the collect command under ops/autonomous/heavy-run.py with the pinned MLX
runtime. Arguments name the existing Colab datasets, private score/archive
directory, local model snapshot and private output directory, in that order.
Only run against staged copies. Output contains raw transcriptions.
"""
import argparse
import json
from pathlib import Path
from zipfile import ZipFile

import ocr_mac_local as mac

REVISION = "5b252386ba615bd464a5a26597560eaba87dae5c"
ROUTE = "ovisocr3-bf16"
PUBLIC_BUDGETS = (8192, 16384)


def selected_pages(private):
    scored = json.loads((private / "scored-results.json").read_text())["scores"]["ovisocr3"]
    public = [row for row in scored if row["path"] == "public880"]
    controls = [row for row in public if row["reply"] == "ok"]
    chosen = []
    with ZipFile(private / "ovis-whole.zip") as archive:
        # One repetitive and one other cap in each of two cap-heavy strata.
        for stratum in ("L6", "N4"):
            cases = {}
            for row in sorted(public, key=lambda row: row["page"]):
                if row["reply"] != "cap" or stratum not in row["groups"]:
                    continue
                raw = json.loads(archive.read(f"public880/{row['page']}.json"))["raw"]
                words = raw.casefold().split()
                repeats = any(words[-120:] == words[-120 - offset:-offset]
                              for offset in range(1, 51) if len(words) >= 120 + offset)
                cases.setdefault(repeats, row)
            for repeats in (True, False):
                case = cases[repeats]
                control = min(
                    (row for row in controls if stratum in row["groups"]),
                    key=lambda row: (abs(row["words"] - case["words"]), row["page"]),
                )
                controls.remove(control)
                chosen.extend((
                    {"page": case["page"], "stratum": stratum, "group": "repetitive-cap" if repeats else "other-cap"},
                    {"page": control["page"], "stratum": stratum, "group": "control"},
                ))
    return chosen


def manifest(datasets, name):
    folder = datasets / name
    rows = [json.loads(line) for line in (folder / f"{name}.jsonl").read_text().splitlines()]
    return {row["id"]: row for row in rows}, folder


def staged_image(folder, row):
    return folder / "images" / Path(row["image"]).name


def collect(args):
    if args.snapshot.name != REVISION:
        raise SystemExit("Use the pinned publisher snapshot")
    prompt = (args.snapshot / "prompts/plain_ocr.txt").read_text().strip()
    mac.HW[ROUTE] = {
        "reply": "plain", "prompt": prompt, "max_side": None, "max_tokens": 4096,
        "template": {"enable_thinking": False}, "repo": args.snapshot,
    }
    if args.panel == "owner":
        rows, folder = manifest(args.datasets, "truth99")
        jobs = [row for page, row in sorted(rows.items()) if page not in mac.P.AGREEMENT]
        if len(jobs) != 96:
            raise SystemExit("Expected 96 scored owner photographs")
        mac.collect(limit=args.limit, key=ROUTE, pages=jobs, out=args.out / "owner4096",
                    image_of=lambda row: staged_image(folder, row))
    else:
        rows, folder = manifest(args.datasets, "public895")
        panel = selected_pages(args.private)
        selection = args.out / "recovery-panel.json"
        if selection.exists() and json.loads(selection.read_text()) != panel:
            raise SystemExit("Recovery panel differs from the frozen selection")
        mac.P.save(selection, panel)
        jobs = [rows[row["page"]] for row in panel]
        for budget in PUBLIC_BUDGETS:
            mac.HW[ROUTE]["max_tokens"] = budget
            mac.collect(limit=args.limit, key=ROUTE, pages=jobs, out=args.out / f"public{budget}",
                        image_of=lambda row: staged_image(folder, row))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("datasets", type=Path)
    parser.add_argument("private", type=Path)
    parser.add_argument("snapshot", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--panel", choices=("owner", "public"), required=True)
    parser.add_argument("--limit", type=int)
    collect(parser.parse_args())


if __name__ == "__main__":
    main()
