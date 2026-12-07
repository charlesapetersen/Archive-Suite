#!/usr/bin/env python3
"""Truth-free 300 DPI strip selection and Vision replay for printed note links."""
from __future__ import annotations

import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
import statistics
import subprocess

from note_link_exact_replay import PDF, build_exact_bin, center, intersection, has_area, replay, transformed, xywh, xyxy
from note_link_vlm_pilot import HERE, REPO

PAGE = [0, 0, 1, 1]
LABEL = re.compile(r"[¹²³⁴⁵⁶⁷⁸⁹⁰*†‡§]|[.,;:?!’”)]\s*[1-9]\d{0,2}(?!\w)")
LEADING = re.compile(r"^\s*(?:[1-9]\d{0,2}[.)]?|[*†‡§])\s+\S")
BODY_CUES = ("*", "†", "‡", "§")


def build_strip_bin(scratch):
    build = scratch / "strip-bin"
    build.mkdir(parents=True, exist_ok=True)
    core = REPO / "ArchiveProcessor/ProcessorCore/Sources/ProcessorCore"
    reader = REPO / "ArchiveProcessor/macOS/Sources/ArchiveProcessor/OCR/PrintedNoteLinks.swift"
    stub = build / "VisionOCRKitStub.swift"
    stub.write_text(
        "import CoreGraphics\n"
        "public enum TextLayer {\n"
        "    public struct PositionedLine { public let text: String; public let box: CGRect }\n"
        "    public struct Lines { public let lines: [PositionedLine] }\n"
        "}\n")
    cc = ["swiftc", "-module-cache-path", str(build / "ModuleCache"), "-O", "-parse-as-library"]
    vision = build / "VisionOCRKit.o"
    core_obj = build / "ProcessorCore.o"
    for module, obj, sources in (
        ("VisionOCRKit", vision, [stub]),
        ("ProcessorCore", core_obj, [core / name for name in (
            "PrintedNoteLinks.swift", "PrintedNoteLinks+ReadRules.swift", "PageKindName.swift",
            "PrintedNavigation.swift", "PrintedNavigation+Detection.swift", "PrintedFolios.swift")]),
    ):
        subprocess.run([*cc, "-whole-module-optimization", "-emit-module", "-emit-object",
                        "-module-name", module, "-emit-module-path", build / f"{module}.swiftmodule",
                        "-o", obj, *sources], check=True)
    binary = build / "note_link_strip"
    subprocess.run([*cc, "-I", build, "-o", binary, core_obj, vision, reader,
                    HERE / "note_link_replay_geometry.swift", HERE / "note_link_strip_driver.swift"], check=True)
    return binary


def run_strip(binary, mode, pdf, folder, jobs=None):
    folder.mkdir(parents=True, exist_ok=True)
    request, output = folder / "requests.json", folder / "output.json"
    if jobs is not None:
        request.write_text(json.dumps(jobs))
    subprocess.run([binary, mode, pdf, request if jobs is not None else "-", output], check=True)
    return json.loads(output.read_text())


def col_regions(lines):
    """Require recurring separated lines before splitting a scan at its gutter."""
    wide = [r for r in lines if r[2] - r[0] >= 0.16]
    for gutter in sorted((i / 100 for i in range(37, 64)), key=lambda x: abs(x - 0.5)):
        left = sum(r[2] <= gutter - 0.012 for r in wide)
        right = sum(r[0] >= gutter + 0.012 for r in wide)
        if min(left, right) >= 3 and 5 * (left + right) >= 4 * len(wide):
            return [(0, gutter - 0.009), (gutter + 0.009, 1)]
    return [(0, 1)]


def to_local(box, frame):
    x, y, right, bottom = frame
    w, h = right-x, bottom-y
    return [(box[0]-x)/w, (box[1]-y)/h, (box[2]-x)/w, (box[3]-y)/h]


def from_local(box, frame):
    x, y, right, bottom = frame
    return [x+box[0]*(right-x), y+box[1]*(bottom-y),
            x+box[2]*(right-x), y+box[3]*(bottom-y)]


def any_overlap(rect, others):
    return any(has_area(intersection(rect, other)) for other in others)


def select_strips(evidence, baseline, scanned, hints, frames, *, mode):
    """Use scan layout, note starts or LoRA hints, without labels from the reference."""
    by_source = defaultdict(list)
    for link in baseline:
        by_source[link["page"]].append(link)
    jobs = []
    for p in evidence["pages"]:
        index = p["index"]
        if index not in scanned:
            continue
        frame, source_index = frames[index]
        lines = [(line["text"], xyxy(line["box"])) for line in p["lines"] if len(line["text"]) >= 4]
        if not lines:
            continue
        t = p["transform"]
        page_height = (t[2] ** 2 + t[3] ** 2) ** 0.5
        linked = by_source[index]
        covered = [r for r in p["markers"] if any_overlap(
            transformed(xyxy(r["box"]), t), [link["rect"] for link in linked])]
        clusters = []
        for left, right in col_regions([rect for _, rect in lines]):
            column = [(text, box) for text, box in lines if left <= center(box)[0] < right
                      and box[0] >= left-0.01 and box[2] <= right+0.01]
            if not column:
                continue
            # Restrict bands to body lines, before a lower note block if one is visible.
            typical = statistics.median(box[3]-box[1] for text, box in column)
            note_starts = [box[1] for text, box in column if box[1] > 0.66 and LEADING.match(text)
                           and (box[3]-box[1] < 0.95*typical or text[0] in BODY_CUES)]
            for raised in p["raised_labels"]:
                x, y = center(xyxy(raised["box"]))
                if left <= x < right and y > 0.66:
                    note_starts.append(y)
            stop = min(note_starts, default=0.94)
            body = [(text, b) for text, b in column if 0.045 < b[1] < stop and b[3]-b[1] < 1.6*typical]
            if not body:
                continue
            top = max(0, min(b[1] for _, b in body)-typical)
            bottom = min(1, max(b[3] for _, b in body)+0.8*typical, stop)
            intervals = []
            if mode == "vision":
                for text, box in body:
                    if LABEL.search(text) and not any(
                            has_area(intersection(box, xyxy(site["box"]))) for site in covered):
                        intervals.append((box[1]-1.7*typical, box[3]+1.7*typical, None))
                # A lower note start or an already matched reference warrants searching the
                # surrounding body even when full-page OCR omitted the marker entirely.
                if note_starts or linked:
                    for _, box in body:
                        intervals.append((box[1]-typical, box[3]+typical, None))
            elif mode == "hint":
                window = 50/page_height
                for hint in hints.get(index, []):
                    x, y = center(xyxy(hint["box"]))
                    if not left <= x < right or not top-window <= y < bottom+window:
                        continue
                    if sum(m["label"] == hint["label"] and abs(center(xyxy(m["box"]))[1]-y) <= window
                           and left <= center(xyxy(m["box"]))[0] < right for m in covered) == 1:
                        continue
                    intervals.append((y-window-typical, y+window+typical, hint["label"]))
            else:
                raise ValueError(mode)
            for y0, y1, label in sorted(intervals):
                y0, y1 = max(top, y0), min(bottom, y1)
                if y1 <= y0:
                    continue
                if clusters and clusters[-1][0] == left and y0 <= clusters[-1][3]:
                    l, t0, r, t1, labels, height = clusters[-1]
                    clusters[-1] = (l, t0, r, max(t1, y1), labels | {label}, height)
                else:
                    clusters.append((left, y0, right, y1, {label}, typical))
        for l, start, r, end, labels, height in clusters:
            # Split connected intervals into horizontal strips, adding one shared body line.
            step = max(8*height, 44/page_height)
            y = start
            while y < end - 0.5*height:
                b = intersection(to_local([l, max(start, y-height), r, min(end, y+step+height)], frame), PAGE)
                if has_area(b):
                    jobs.append({"id": len(jobs), "page": source_index, "index": index,
                                 "box": xywh(b), "image": mode == "hint", "labels": sorted(x for x in labels if x)})
                y += step
    return jobs


def strip_to_evidence(box, strip, frame):
    """Invert the actual integer raster bounds, then the source scan placement."""
    crop = xyxy(strip["bounds"])
    x0, y0, x1, y1 = from_local(box, crop)
    return from_local([x0/strip["scan_width"], y0/strip["scan_height"],
                       x1/strip["scan_width"], y1/strip["scan_height"]], frame)


def proposals(strips, jobs, frames, *, label_cue):
    by_page = defaultdict(list)
    for strip in strips:
        job = jobs[strip["id"]]
        index = job["index"]
        frame = frames[index][0]
        for marker in strip["markers"]:
            if not label_cue or marker["label"] in job["labels"]:
                box = strip_to_evidence(xyxy(marker["box"]), strip, frame)
                by_page[index].append({"label": marker["label"], "box": xywh(box)})
    return by_page


def augmented(evidence, candidates):
    pages = []
    for p in evidence["pages"]:
        markers = p["markers"]
        added = []
        t = p["transform"]
        offered = candidates.get(p["index"], [])
        for site in offered:
            box = xyxy(site["box"])
            if any_overlap(box, [xyxy(m["box"]) for m in markers]):
                continue
            if any_overlap(box, [xyxy(m["box"]) for m in offered if m["label"] != site["label"]]):
                continue
            if any_overlap(box, [xyxy(m["box"]) for m in added]):
                continue
            x, y = center(box)
            if not any(line["box"]["x"] - 0.012 <= x <= line["box"]["x"] + line["box"]["w"] + 0.024
                       and line["box"]["y"] - 0.008 <= y <= line["box"]["y"] + 0.7*line["box"]["h"]
                       for line in p["lines"]):
                continue
            if not has_area(transformed(box, t)):
                continue
            added.append(site)
        combined = markers + added

        def order(site):
            x, y = center(xyxy(site["box"]))
            row = next((i for i, l in enumerate(p["lines"]) if
                        l["box"]["x"] - 0.045 <= x <= l["box"]["x"] + l["box"]["w"] + 0.045
                        and l["box"]["y"] - 0.01 <= y <= l["box"]["y"] + l["box"]["h"] + 0.01), len(p["lines"]))
            return row, x

        pages.append(p | {"markers": sorted(combined, key=order) if added else markers})
    return evidence | {"pages": pages}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path, help="Private book and scoring paths")
    parser.add_argument("scratch", type=Path, help="New directory for crops and exact replay")
    args = parser.parse_args()
    manifest = json.loads(args.manifest.read_text())
    raw = Path(manifest["reference"]).read_bytes()
    if hashlib.sha256(raw).hexdigest() != manifest["reference_sha256"]:
        parser.error("Frozen reference checksum differs")
    reference = json.loads(raw)
    evidence = json.loads(Path(manifest["evidence"]).read_text())
    hints = {int(p): sites for p, sites in json.loads(Path(manifest["hints"]).read_text()).items()}
    frames = {int(p): v for p, v in manifest.get("frames", {}).items()}
    if not frames:
        frames = {p["index"]: (PAGE, p["index"]) for p in evidence["pages"]}
    args.scratch.mkdir(mode=0o700, parents=True)
    pdf = PDF(Path(manifest["book_pdf"]))
    binary, strip_binary = build_exact_bin(args.scratch), build_strip_bin(args.scratch)
    base = replay(binary, evidence, args.scratch / "baseline", pdf, reference)
    print("baseline", json.dumps(base["counts"]), flush=True)
    for mode in ("vision", "hint"):
        folder = args.scratch / mode
        jobs = select_strips(evidence, base["links"], set(reference["scored_pages"]), hints, frames, mode=mode)
        strips = run_strip(strip_binary, "crop", Path(manifest["scan_pdf"]), folder, jobs)
        for cue in ((False, True) if mode == "hint" else (False,)):
            arm = "hint-label" if cue else mode
            modified = augmented(evidence, proposals(strips, jobs, frames, label_cue=cue))
            scored = replay(binary, modified, args.scratch / arm / "replay", pdf, reference, base["links"])
            print(arm, json.dumps(scored["counts"]), flush=True)


if __name__ == "__main__":
    main()
