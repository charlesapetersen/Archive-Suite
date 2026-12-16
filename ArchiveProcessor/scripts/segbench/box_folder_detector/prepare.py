#!/usr/bin/env python3
"""W50.beta2-proc-r5-fast-box-folder-detector — render page 1 of every Phase 1 corpus PDF to a small JPEG.

Labels come from the Phase 1 conversion baseline (`label.kind` box/folder; no label = document). These are training
labels for a router, not benchmark ground truth. Output goes to a `_NoBackup` scratch folder (regenerable).
usage: prepare.py [--out DIR] [--limit N]
"""
import argparse, json, os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

BASELINE = "/Volumes/Archive Test/W49.colab-corpus-convert/stage1/test-corpus-baseline.json"
ROOT = "/Volumes/Archive Test/Phase 1 Archival Photos/"
SIDE = 256  # longest side, px; the classifier resizes to 224x224 (whole page squashed, as at inference)


def render(job):
    rel, dest = job
    if os.path.exists(dest):
        return True
    r = subprocess.run(["pdftoppm", "-f", "1", "-l", "1", "-scale-to", str(SIDE), "-jpeg", "-singlefile",
                        ROOT + rel, dest[:-4]], capture_output=True)
    return r.returncode == 0 and os.path.exists(dest)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.expanduser("~/Library/Caches/ArchiveSuiteRehearsal/box-folder-detector_NoBackup"))
    ap.add_argument("--limit", type=int)
    a = ap.parse_args()
    os.makedirs(a.out + "/img", exist_ok=True)
    items = json.load(open(BASELINE))["items"]
    rows, jobs = [], []
    for n, it in enumerate(items[: a.limit]):
        kind = (it.get("label") or {}).get("kind")
        cls = {"box": "box_label", "folder": "folder_label"}.get(kind, "document")
        rel = it["relativePath"]
        parts = rel.split("/")
        f = f"img/{n:05d}.jpg"
        rows.append({"file": f, "cls": cls, "archive": parts[0], "group": "/".join(parts[:-1]), "rel": rel})
        jobs.append((rel, f"{a.out}/{f}"))
    with ThreadPoolExecutor(6) as ex:
        ok = list(ex.map(render, jobs))
    rows = [r for r, g in zip(rows, ok) if g]
    json.dump(rows, open(a.out + "/index.json", "w"))
    print(f"rendered {len(rows)}/{len(jobs)}", file=sys.stderr)


if __name__ == "__main__":
    main()
