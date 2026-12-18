#!/usr/bin/env python3
"""W46.p23-box-folder-turned-photos — score the router policies for turned photos.

Reads `turned_photos_app.swift`'s output ({file: {turn: [LCNet correction, document as stored, after]}}) and the
labels in `coreml_parity.py`'s JSON, and prints, per split, turn, policy and threshold, the containers kept and the
documents flagged (each flagged document is one extra Gemma call). Policies:
  stored    the router on the photo as stored (the app before this item)
  upright   the router after PP-LCNet's correction
  either    flag when either reading is at or above the threshold (a second read only when PP-LCNet turns the photo)
  max4      the highest non-document score over the four turns (the same at every turn)
usage: turned_photos.py <coreml-parity.json> <turned-photos-app.json> [threshold ...]
"""
import json
import sys

TURNS = ("0", "90", "180", "270")


def main():
    parity, got = json.load(open(sys.argv[1])), json.load(open(sys.argv[2]))
    thresholds = [float(t) for t in sys.argv[3:]] or [0.03, 0.04]
    for split, photos in parity["photos"].items():
        missing = [p["file"] for p in photos if p["file"] not in got]
        if missing:
            sys.exit(f"{split}: no reading for {len(missing)} photos, e.g. {missing[:3]}")
        cont = [p for p in photos if p["cls"] != "document"]
        docs = [p for p in photos if p["cls"] == "document"]
        print(f"== {split}: {len(cont)} containers, {len(docs)} documents")
        for turn in TURNS:
            wrong = sum(1 for p in photos if (int(turn) + got[p["file"]][turn][0]) % 360 != 0)
            wrong_c = sum(1 for p in cont if (int(turn) + got[p["file"]][turn][0]) % 360 != 0)
            print(f"  turn {turn}: PP-LCNet leaves {wrong} photos turned ({wrong_c} containers); "
                  f"turns {sum(1 for p in photos if got[p['file']][turn][0] != 0)} photos")
        policies = {
            "stored": lambda r, t: 1 - r[t][1],
            "upright": lambda r, t: 1 - r[t][2],
            "either": lambda r, t: max(1 - r[t][1], 1 - r[t][2]),
            "max4": lambda r, t: max(1 - r[u][1] for u in TURNS),
        }
        for th in thresholds:
            for name, score in policies.items():
                cells = []
                for turn in TURNS:
                    kept = sum(score(got[p["file"]], turn) >= th for p in cont)
                    flagged = sum(score(got[p["file"]], turn) >= th for p in docs)
                    cells.append(f"{turn}: {kept}/{len(cont)} kept, {flagged} docs")
                print(f"  {th:.2f} {name:8s} " + " | ".join(cells))
        for name in ("stored", "upright", "either"):
            low = sorted((round(policies[name](got[p["file"]], t), 4), t, p["file"]) for p in cont for t in TURNS)[:3]
            print(f"  lowest container scores ({name}): {low}")


if __name__ == "__main__":
    main()
