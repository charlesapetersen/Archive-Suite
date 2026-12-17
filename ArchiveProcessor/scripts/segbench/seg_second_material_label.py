#!/usr/bin/env python3
"""W46.seg-adapt-second-material-colab-pilot: provisional two-family truth for the frozen Box A / Box B photos.

    python3 seg_second_material_label.py panel   --freeze FREEZE.json --work DIR
    python3 seg_second_material_label.py collect --work DIR --route codex|gemini [--box A|B] [--first N] [--skip N] [--workers 3]
    python3 seg_second_material_label.py truth   --work DIR --out TRUTH.json
    python3 seg_second_material_label.py records --work DIR --truth TRUTH.json --box A [--gaps 200] [--from-photo P] --out RECDIR

THE ROUTES are W46.seg-general-eval's frozen cloud pair, called the same way (seg_general_replay.request_cloud):
Codex (`method_window_cues.CODEX_MODEL`, gpt-6.1-sol, low; the replay labels it gpt-6.2-sol in its receipt identity) and Gemini 4 Hydrogen (low) through `agy`, both on the owner's subscriptions ($0 real
money), each over the bench's 7-photo windows (stride 3, 1,600 px thumbnails, no OCR text) with the c3 prompt. Every
reply is a receipt under DIR/cloud/<route>/<box>/, so a stopped run resumes where it left off.

THE TRUTH is provisional model consensus (owner, 2026-12-17: provisional model-consensus labels permitted for this
pre-study): a gap is known when both routes answered it the same way in every window that holds it, and unsure
otherwise. A photo both routes call a document is a page; one either calls a box or folder shot is not, and splits
the run. A known "new" right after a box or folder shot is a catalogue start; any other known "new" is an internal
start. This measures a different intervention from person-reviewed corrections (kit_continuation.py, THE TRIGGER).

The source photos are read in place (symlinked) and never written; everything else stays under DIR (mode 700).
"""
from __future__ import annotations

import argparse
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

PREFIX = "eis1c2-"   # collection names, so the bench's thumbnail cache keeps these apart from every other box


def panel(a):
    rec = json.loads(a.freeze.read_text())
    if not rec["exclusion"]["passed"]:
        raise SystemExit("the freeze did not pass its exclusion check")
    a.work.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(a.work, 0o700)
    folder = Path(rec["folder"])
    boxes = []
    for label in ("A", "B"):
        root = a.work / "photos" / (PREFIX + label)
        root.mkdir(parents=True, exist_ok=True)
        for i, page in enumerate(rec["boxes"][label]["pages"], 1):
            link = root / f"{i:04}.jpg"
            if not link.is_symlink():
                link.symlink_to(folder / page["name"])
        boxes.append({"id": PREFIX + label, "pages": [p["sha256"] for p in rec["boxes"][label]["pages"]],
                      "names": [p["name"] for p in rec["boxes"][label]["pages"]]})
    out = a.work / "panel.json"
    value = {"freeze_sha256": __import__("hashlib").sha256(a.freeze.read_bytes()).hexdigest(), "boxes": boxes}
    out.write_text(json.dumps(value) + "\n")
    print(f"panel: A {len(boxes[0]['pages'])} photos, B {len(boxes[1]['pages'])} photos -> {out}")


def _collections(work):
    import seg_general_replay as R
    return {c.name: c for c in R.collections(work)}


def request_claude(work, col, start, end):
    """Claude Sonnet 5.5 (`claude -p`, subscription) on the same window, prompt and image bytes as the cloud pair
    (seg_general_replay.request_cloud's Gemini branch: the images are files the model reads), the receipt in the same
    form. Used where Codex's weekly window ran out (2026-12-17, resets 2026-12-19)."""
    import tempfile
    from PIL import Image
    import method_window as window
    import method_window_cues as cues
    import seg_general_replay as R
    from seg_general_eval import checksum, encoded, read
    with R.THUMBNAIL_LOCK:
        prompt, thumbs, nums = cues.build_request("claude", col, start, end)
    prompt = R.c3_prompt(prompt) + "\nUse only the listed files."
    receipt = work / "cloud" / "claude" / col.name / f"{nums[0]:04}-{nums[-1]:04}.json"
    with tempfile.TemporaryDirectory(prefix="cloud-window-", dir=work) as temp:
        directory = Path(temp)
        files = []
        for thumb, num in zip(thumbs, nums, strict=True):
            path = directory / window.fname(num)
            with Image.open(thumb) as original:
                Image.frombytes("RGB", original.size, original.convert("RGB").tobytes()).save(path, "JPEG", quality=92)
            files.append(path)
        identity = __import__("data").response_cache_key("claude", window.MODEL, prompt, [checksum(f) for f in files])
        if receipt.exists():
            if read(receipt)["identity"] != identity:
                raise ValueError(f"changed claude request {col.name} {nums}")
            return False
        import time
        then = time.monotonic()
        raw = window.call_claude(prompt, directory)["result"]
    try:
        answer = window.parse_answer(raw, nums)
    except (KeyError, TypeError, ValueError):
        answer = None
    receipt.parent.mkdir(parents=True, exist_ok=True)
    record = {"identity": identity, "window": nums, "answer": answer, "model": window.MODEL,
              "wall_seconds": time.monotonic() - then}
    pending = receipt.with_suffix(".tmp")
    pending.write_bytes(encoded(record) + b"\n")
    pending.replace(receipt)
    return True


def collect(a):
    import method_window as window
    import seg_general_replay as R
    cols = _collections(a.work)
    jobs = []
    for label in (a.box,) if a.box else ("A", "B"):
        col = cols[PREFIX + label]
        wins = window.windows(len(col.pages))
        if a.first:
            wins = wins[:a.first]
        wins = wins[a.skip:]      # --skip N: leave the first N windows out (Box A's trained head)
        jobs += [(col, s, e) for s, e in wins]
    done = failed = 0

    def one(job):
        col, s, e = job
        try:
            if a.route == "claude":
                return request_claude(a.work, col, s, e)
            return R.request_cloud(a.work, a.route, col, s, e)
        except Exception as exc:   # one window's transport failure must not stop the others; rerun resumes it
            print(f"{a.route} {col.name} {s}-{e}: {type(exc).__name__}: {str(exc)[:160]}", flush=True)
            if "UsageLimit" in type(exc).__name__:
                raise
            return None

    with ThreadPoolExecutor(a.workers) as pool:
        for made in pool.map(one, jobs):
            done += made is True
            failed += made is None
    print(f"{a.route}: {len(jobs)} windows, {done} new, {failed} failed", flush=True)


def truth(a):
    import method_window as window
    from seg_general_eval import read
    cols = _collections(a.work)
    second = {PREFIX + "A": a.second_a, PREFIX + "B": a.second_b}
    out = {"routes": {name: ["gemini", r] for name, r in second.items()}, "boxes": {}}
    for name, col in cols.items():
        pair = ("gemini", second[name])
        n = len(col.pages)
        kinds = defaultdict(lambda: defaultdict(set))     # page -> route -> kinds
        calls = defaultdict(lambda: defaultdict(set))     # gap x (between x, x+1) -> route -> decisions
        covered = defaultdict(set)
        missing = 0
        for route in pair:
            for s, e in window.windows(n):
                nums = [col.pages[i].n for i in range(s, e)]
                path = a.work / "cloud" / route / name / f"{nums[0]:04}-{nums[-1]:04}.json"
                ans = read(path)["answer"] if path.exists() else None
                if ans is None:
                    missing += 1
                    continue
                for k, kind in ans["pages"].items():          # window.parse_answer: page -> kind
                    kinds[int(k)][route].add(kind)
                for k, b in ans["boundaries"].items():        # gap x (between x and x+1) -> decision
                    calls[int(k)][route].add(b["decision"])
                    covered[int(k)].add(route)
        page_kind = {}
        for k in range(1, n + 1):
            seen = kinds[k]
            x, y = seen[pair[0]], seen[pair[1]]
            if x == {"document"} and y == {"document"}:
                page_kind[k] = "document"
            elif x and y:
                page_kind[k] = "not-page" if not (x | y) <= {"document"} else "unsure"
            else:
                page_kind[k] = "unanswered"
        gaps = []
        for x in range(1, n):
            left, right = page_kind[x], page_kind[x + 1]
            c, g = calls[x][pair[1]], calls[x][pair[0]]
            if left != "document" or right != "document":
                state = "split"
            elif covered[x] != set(pair):
                state = "unanswered"
            elif len(c) == 1 and c == g:
                state = next(iter(c))
            else:
                state = "unsure"
            kind = None
            if state == "new":
                prev = page_kind.get(x - 1)
                kind = "catalogue" if x == 1 or prev == "not-page" else "internal"
            gaps.append({"gap": x, "left": x, "right": x + 1, "truth": state, "start": kind,
                         pair[1]: sorted(c), "gemini": sorted(g)})
        tally = defaultdict(int)
        for gp in gaps:
            tally[gp["truth"]] += 1
        out["boxes"][name] = {"photos": n, "missing_windows": missing, "page_kind": page_kind, "gaps": gaps,
                              "tally": dict(tally),
                              "starts": {s: sum(1 for gp in gaps if gp["start"] == s) for s in ("internal", "catalogue")}}
        print(name, dict(tally), out["boxes"][name]["starts"], f"missing windows {missing}")
    a.out.write_text(json.dumps(out, indent=1) + "\n")


def records(a):
    """Synthetic review records (kit_corrections.py's format) from the consensus truth, in a scratch folder per box:
    every known gap is `checked` with the consensus call; unsure and split gaps are left out, so they split the run as
    a page the records do not name does. --gaps N keeps only the first N known gaps of the box (Box A's k=200); the
    rest is the untrained tail. --from-photo P keeps only gaps whose left photo is P or later (the tail's records,
    which may hold no trained page)."""
    import datetime as dt
    t = json.loads(a.truth.read_text())
    panel_rec = json.loads((a.work / "panel.json").read_text())
    names = {b["id"]: list(zip(b["names"], b["pages"])) for b in panel_rec["boxes"]}
    name = PREFIX + a.box
    pages = names[name]
    known = [g for g in t["boxes"][name]["gaps"] if g["truth"] in ("new", "continue") and g["left"] >= a.from_photo]
    kept = known[:a.gaps] if a.gaps else known
    folder = a.out / name
    cdir = folder / ".archivesuite" / "corrections"
    cdir.mkdir(parents=True, exist_ok=True)
    gaps = [{"gap": g["gap"] - 1,          # kit_corrections: gap g lies between run pages g+1 and g+2
             "left": {"name": pages[g["left"] - 1][0], "sha256": pages[g["left"] - 1][1]},
             "right": {"name": pages[g["right"] - 1][0], "sha256": pages[g["right"] - 1][1]},
             "proposed": None, "final": g["truth"], "ruling": "checked"} for g in kept]
    rec = {"schemaVersion": 1, "kind": "gaps", "recordedAt": dt.datetime.now().isoformat(timespec="seconds"),
           "runID": f"consensus-{name}", "owner": {"collectionID": "eisenhower-whcf-1957",
                                                    "collectionName": "Eisenhower WHCF (1C-2 pilot)"},
           "provenance": "provisional two-family consensus (" + " + ".join(t.get("routes", {}).get(name, ["codex", "gemini"])) + ")",
           "gaps": gaps}
    (cdir / f"gaps-{name}.json").write_text(json.dumps(rec, indent=1) + "\n")
    last = kept[-1]["right"] if kept else 0
    print(f"{name}: {len(gaps)} known gaps written ({len(known)} known in the box); last photo used {last} of "
          f"{len(pages)} -> {cdir}")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("panel")
    p.add_argument("--freeze", type=Path, required=True)
    p.add_argument("--work", type=Path, required=True)
    p = sub.add_parser("collect")
    p.add_argument("--work", type=Path, required=True)
    p.add_argument("--route", choices=("codex", "gemini", "claude"), required=True)
    p.add_argument("--box", choices=("A", "B"))
    p.add_argument("--first", type=int, default=0)
    p.add_argument("--skip", type=int, default=0)
    p.add_argument("--workers", type=int, default=3)
    p = sub.add_parser("truth")
    p.add_argument("--work", type=Path, required=True)
    p.add_argument("--second-a", choices=("codex", "claude"), default="codex")
    p.add_argument("--second-b", choices=("codex", "claude"), default="codex")
    p.add_argument("--out", type=Path, required=True)
    p = sub.add_parser("records")
    p.add_argument("--work", type=Path, required=True)
    p.add_argument("--truth", type=Path, required=True)
    p.add_argument("--box", choices=("A", "B"), required=True)
    p.add_argument("--gaps", type=int, default=0)
    p.add_argument("--from-photo", type=int, default=1)
    p.add_argument("--out", type=Path, required=True)
    a = ap.parse_args(argv)
    {"panel": panel, "collect": collect, "truth": truth, "records": records}[a.cmd](a)


if __name__ == "__main__":
    main()
