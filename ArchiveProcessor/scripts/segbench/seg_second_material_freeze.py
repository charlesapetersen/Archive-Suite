#!/usr/bin/env python3
"""W46.seg-adapt-second-material-colab-pilot: freeze the non-Lincoln Box A / Box B pair and prove its exclusion.

    python3 seg_second_material_freeze.py --folder DIR --out FREEZE.json [--box-a 1,2] [--box-b 3] [--gap-s 600]

THE MATERIAL (owner, 2026-12-17). The owner designated the untagged phone photos under
`/Volumes/Archive Test/CP /To Process : Cold Storage Backup/01 Unprocessed (rename)/` as unused in training. The
pilot takes the Eisenhower Library trip (White House Central Files, July 2026). Its photos were taken in sittings
separated by breaks; each archival box there holds only a few dozen photographed pages, so a "box" in this pilot is a
run of consecutive sittings of one material, not one archival box. Box A is the first sittings (training plus its
untrained tail), Box B the next sitting (held out). Sittings split at a gap of more than --gap-s seconds between the
capture times in the Pixel file names (PXL_YYYYMMDD_HHMMSSmmm).

THE EXCLUSION CHECK. Every photo's SHA-256 is compared with the bench's evaluation inventory (the dev, test and locked
boxes' page fingerprints, Lincoln, Lincoln 2 and CREST; seg_general_data.eval_inventory), with every page of the
general-data recipes (train and holdout, W46.seg-general-data/recipes.jsonl), and the folder's path with every alias
of those sets. Any hit refuses the freeze.

No calls, no money; reads the folder, writes only --out.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal"
RECIPES = CACHE / "W46.seg-general-data/recipes.jsonl"
PUBLIC = HERE.parent.parent / "segbench-results/public-segmentation"
NAME = re.compile(r"PXL_(\d{8})_(\d{6})(\d{3})")


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def sittings(folder, gap_s):
    photos = []
    for p in folder.iterdir():
        m = NAME.match(p.name)
        if m and p.suffix.lower() == ".jpg":
            t = dt.datetime.strptime(m[1] + m[2], "%Y%m%d%H%M%S") + dt.timedelta(milliseconds=int(m[3]))
            photos.append((t, p))
    photos.sort()
    runs = [[photos[0]]]
    for a, b in zip(photos, photos[1:]):
        if (b[0] - a[0]).total_seconds() > gap_s:
            runs.append([])
        runs[-1].append(b)
    return runs


def exclusion_sets():
    import seg_general_data as G
    inv = G.eval_inventory([PUBLIC / f"{n}.json" for n in ("crest", "lincoln", "lincoln2")])
    hashes = {d: f"eval:{name}" for name, rec in inv.items() for d in rec["sha256"]}
    aliases = {str(a).lower() for rec in inv.values() for a in rec["aliases"]}
    n_recipe = 0
    with open(RECIPES) as f:
        for line in f:
            row = json.loads(line)
            for page in row["pages"]:
                hashes.setdefault(page["sha256"], f"recipes:{row.get('prior_split')}")
                aliases.add(str(Path(page["jpeg"]).parent).lower())
                n_recipe += 1
    return hashes, aliases, {"evaluation_boxes": sorted(inv), "recipe_pages": n_recipe,
                             "recipes_sha256": sha256(RECIPES), "hashes": len(hashes), "aliases": len(aliases)}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--folder", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--box-a", default="1,2", help="1-based sitting numbers for Box A")
    ap.add_argument("--box-b", default="3", help="1-based sitting numbers for Box B")
    ap.add_argument("--gap-s", type=float, default=600)
    a = ap.parse_args(argv)

    runs = sittings(a.folder, a.gap_s)
    hashes, aliases, about = exclusion_sets()
    folder_l = str(a.folder).lower()
    alias_hits = sorted(x for x in aliases if x and (x in folder_l or folder_l in x))
    boxes = {}
    hits = []
    for label, spec in (("A", a.box_a), ("B", a.box_b)):
        pages = []
        for k in (int(s) for s in spec.split(",")):
            for t, p in runs[k - 1]:
                d = sha256(p)
                if d in hashes:
                    hits.append({"box": label, "name": p.name, "sha256": d, "in": hashes[d]})
                pages.append({"name": p.name, "sha256": d, "taken": t.isoformat(timespec="milliseconds"),
                              "sitting": k})
        boxes[label] = {"sittings": [int(s) for s in spec.split(",")], "photos": len(pages), "pages": pages}
    overlap = {p["sha256"] for p in boxes["A"]["pages"]} & {p["sha256"] for p in boxes["B"]["pages"]}
    rec = {"item": "W46.seg-adapt-second-material-colab-pilot", "folder": str(a.folder), "gap_s": a.gap_s,
           "sittings": [{"n": i + 1, "photos": len(r), "first": r[0][1].name, "last": r[-1][1].name}
                        for i, r in enumerate(runs)],
           "exclusion": {**about, "hash_hits": hits, "alias_hits": alias_hits, "a_b_overlap": len(overlap),
                         "passed": not hits and not alias_hits and not overlap},
           "boxes": boxes}
    a.out.parent.mkdir(parents=True, exist_ok=True)
    a.out.write_text(json.dumps(rec, indent=1) + "\n")
    print(json.dumps({k: v for k, v in rec["exclusion"].items() if k != "hash_hits"} |
                     {"hash_hits": len(hits), "A": boxes["A"]["photos"], "B": boxes["B"]["photos"]}))
    return 0 if rec["exclusion"]["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
