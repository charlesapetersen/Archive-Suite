#!/usr/bin/env python3
"""Exact printed-note scoring on private, whole-book evidence.

All serialized page records use zero-based physical PDF indices. References
use PDF-point xyxy boxes (glyph and note start), plus a page, target and label.
The input book's page boxes and occupied rectangles come from the base PDF.
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import hashlib
import json
import math
from pathlib import Path
import re
import subprocess
import tempfile
import unicodedata

from note_link_vlm_pilot import REPO, build_replay_bin

MATCHER = "55edf6f250c3b33f5d70c5b4bbf5920a503c7b82"
OBJECT_REF = re.compile(r"\d+ \d+ R")
NOTE_PREFIX = "u:archivesuite-note-"


def build_exact_bin(scratch):
    path = Path("ArchiveProcessor/ProcessorCore/Sources/ProcessorCore/PrintedNoteLinks.swift")
    actual = subprocess.check_output(["git", "hash-object", str(path)], cwd=REPO, text=True)
    pinned = subprocess.check_output(["git", "rev-parse", f"{MATCHER}:{path}"], cwd=REPO, text=True)
    if actual != pinned:
        raise ValueError(f"Replay expects the matcher from {MATCHER}")
    return build_replay_bin(scratch)


def xyxy(box):
    return [box["x"], box["y"], box["x"] + box["w"], box["y"] + box["h"]]


def xywh(box):
    x0, y0, x1, y1 = box
    return {"x": x0, "y": y0, "w": x1 - x0, "h": y1 - y0}


def transformed(box, t):
    a, b, c, d, tx, ty = t
    corners = [(a*x + c*y + tx, b*x + d*y + ty)
               for x in (box[0], box[2]) for y in (box[1], box[3])]
    xs, ys = zip(*corners)
    return [min(xs), min(ys), max(xs), max(ys)]


def center(box):
    return (box[0] + box[2]) / 2, (box[1] + box[3]) / 2


def intersection(a, b):
    return [max(a[0], b[0]), max(a[1], b[1]), min(a[2], b[2]), min(a[3], b[3])]


def has_area(r):
    return all(map(math.isfinite, r)) and r[0] < r[2] and r[1] < r[3]


def touches(a, b):
    x0, y0, x1, y1 = intersection(a, b)
    return x0 <= x1 and y0 <= y1


def clickable(rect, area):
    if not has_area(rect) or intersection(rect, area) != rect:
        return None
    dx, dy = max(1, (10 - rect[2] + rect[0]) / 2), max(1, (10 - rect[3] + rect[1]) / 2)
    return intersection([rect[0] - dx, rect[1] - dy, rect[2] + dx, rect[3] + dy], area)


def destination_anchor(note, rotation):
    left, bottom, right, top = note
    return {0: (left, top), 90: (left, bottom), 180: (right, bottom), 270: (right, top)}[rotation]


def destination_offset(rotation):
    return {0: (-3, 12), 90: (-12, -3), 180: (3, -12), 270: (12, 3)}[rotation]


def destination(note, page):
    x, y = destination_anchor(note, page["rotation"])
    dx, dy = destination_offset(page["rotation"])
    l, b, r, t = page["bounds"]
    return [min(r, max(l, x + dx)), min(t, max(b, y + dy))]


class PDF:
    """Read the page geometry and annotation objects using qpdf."""
    def __init__(self, path):
        self.path = path
        source = json.loads(subprocess.check_output(
            ["qpdf", "--json=2", "--json-key=pages", "--json-key=qpdf", str(path)]))
        self.meta, self.objects = source["qpdf"]
        self.refs = [page["object"] for page in source["pages"]]
        self.pages = []
        for ref in self.refs:
            attrs = self.resolve(ref)
            inherited = {}
            node = attrs
            while node is not None:
                for field in ("/CropBox", "/MediaBox", "/Rotate"):
                    if field in node and field not in inherited:
                        inherited[field] = self.resolve(node[field])
                node = self.resolve(node.get("/Parent"))
            media = inherited["/MediaBox"]
            bounds = intersection(inherited.get("/CropBox", media), media)
            rotation = int(inherited.get("/Rotate", 0)) % 360
            if not has_area(bounds) or rotation % 90:
                raise ValueError("Invalid PDF page geometry")
            entries = self.resolve(attrs.get("/Annots", []))
            self.pages.append({"bounds": bounds, "rotation": rotation, "entries": entries,
                               "occupied": [sorted_rect(self.resolve(self.resolve(a)["/Rect"])) for a in entries]})

    def resolve(self, value):
        if isinstance(value, str) and OBJECT_REF.fullmatch(value):
            return self.objects["obj:" + value]["value"]
        return value

    def links(self):
        indices = {ref: i for i, ref in enumerate(self.refs)}
        links = []
        names = set()
        for page, (ref, geometry) in enumerate(zip(self.refs, self.pages)):
            for entry in geometry["entries"]:
                ann = self.resolve(entry)
                name = ann.get("/NM", "")
                if not name.startswith(NOTE_PREFIX):
                    continue
                r = self.resolve(ann["/Rect"])
                dest = self.resolve(ann["/Dest"])
                if (name in names or ann["/Subtype"] != "/Link" or ann["/Border"] != [0, 0, 0]
                        or ann["/F"] != 4 or ann.get("/P") != ref or "/A" in ann or "/AP" in ann
                        or len(dest) != 5 or dest[1] != "/XYZ" or dest[4] is not None
                        or not has_area(r) or intersection(r, geometry["bounds"]) != r):
                    raise ValueError("Invalid printed-note annotation")
                names.add(name)
                links.append({"page": page, "target": indices[dest[0]], "rect": r, "point": dest[2:4]})
        return links

    def write_scratch(self, links, path):
        if path.resolve() == self.path.resolve() or path.exists():
            raise ValueError("Replay requires a new scratch PDF path")
        changes = {}
        by_page = defaultdict(list)
        next_id = self.meta["maxobjectid"] + 1
        for link in links:
            src, target = self.refs[link["page"]], self.refs[link["target"]]
            ann_ref = f"{next_id} 0 R"
            changes["obj:" + ann_ref] = {"value": {
                "/Type": "/Annot", "/Subtype": "/Link", "/F": 4, "/Rect": link["rect"],
                "/Border": [0, 0, 0], "/P": src, "/NM": f"{NOTE_PREFIX}{next_id}",
                "/Dest": [target, "/XYZ", *link["point"], None]}}
            by_page[link["page"]].append(ann_ref)
            next_id += 1
        for page, refs in by_page.items():
            ref = self.refs[page]
            changes["obj:" + ref] = {"value": self.resolve(ref) | {
                "/Annots": self.pages[page]["entries"] + refs}}
        patch = {"qpdf": [self.meta | {"maxobjectid": next_id - 1}, changes]}
        with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, suffix=".json") as update:
            json.dump(patch, update)
            update.flush()
            subprocess.run(["qpdf", str(self.path), f"--update-from-json={update.name}", str(path)],
                           check=True, stdout=subprocess.DEVNULL)
        reopened = PDF(path).links()
        check_annotations(links, reopened)
        return reopened


def sorted_rect(rect):
    x, y, xx, yy = rect
    return [min(x, xx), min(y, yy), max(x, xx), max(y, yy)]


def annotation_key(link):
    return link["page"], link["target"], *link["rect"], *link["point"]


def check_annotations(expected, actual):
    left, right = sorted(map(annotation_key, expected)), sorted(map(annotation_key, actual))
    if len(left) != len(right) or any(
        a[:2] != b[:2] or max(abs(x-y) for x, y in zip(a[2:], b[2:])) >= 0.001
        for a, b in zip(left, right)
    ):
        raise ValueError("Reopened annotation count, click geometry or destination differs")


def annotations(matches, pages, preserved=()):
    """Apply writer geometry. Preserve existing emitted baseline annotations if supplied."""
    by_page = defaultdict(list)
    occupied = defaultdict(list)
    for link in preserved:
        occupied[link["page"]].append(link["rect"])
    seen = {annotation_key(link) for link in preserved}
    emitted = list(preserved)
    for row in matches:
        src, target = row["source"], row["target"]
        if not (0 <= src < len(pages) and 0 <= target < len(pages)):
            raise ValueError("Matcher returned a non-existent page")
        raw_rect = xyxy(row["marker_pdf"])
        hit = clickable(raw_rect, pages[src]["bounds"])
        if hit is not None:
            by_page[src].append((hit, target, xyxy(row["note_pdf"]), raw_rect))
    for src, rows in by_page.items():
        for i, (hit, target, note, raw_rect) in enumerate(rows):
            dest = pages[target]
            if not has_area(note) or not touches(note, dest["bounds"]):
                continue
            row = {
                "page": src,
                "target": target,
                "rect": hit,
                "point": destination(note, dest),
                "source_rect": raw_rect,
            }
            if annotation_key(row) in seen:
                continue
            if any(touches(hit, taken) for taken in (*pages[src]["occupied"], *occupied[src])):
                continue
            if any(i != j and touches(hit, other) for j, (other, _, _, _) in enumerate(rows)):
                continue
            emitted.append(row)
    return emitted


def _count_unique(options):
    """Maximum one-to-one matching so repeated labels cannot reuse a prediction."""
    owner = {}
    def assign(i, visited):
        for j in options[i]:
            if j in visited:
                continue
            visited.add(j)
            if j not in owner or assign(owner[j], visited):
                owner[j] = i
                return True
        return False
    return sum(assign(i, set()) for i in range(len(options)))


def marker_scores(evidence, refs):
    markers = {p["index"]: [(unicodedata.normalize("NFKC", m["label"]),
                            center(transformed(xyxy(m["box"]), p["transform"]))) for m in p["markers"]]
               for p in evidence["pages"]}
    by_page = defaultdict(list)
    for row in refs:
        by_page[row["page"]].append(row)
    scores = Counter()
    for page, rows in by_page.items():
        candidates = markers.get(page, [])
        labels, centers = [], []
        for row in rows:
            x, y = center(row["glyph"])
            ref_label = unicodedata.normalize("NFKC", row["label"])
            matching = [j for j, (label, _) in enumerate(candidates) if label == ref_label]
            labels.append(matching)
            centers.append([j for j in matching if abs(candidates[j][1][0]-x) <= 7
                            and abs(candidates[j][1][1]-y) <= 5])
        scores["label_recalled"] += _count_unique(labels)
        scores["center_recalled"] += _count_unique(centers)
    return dict(scores)


def score(links, reference, pages, strict_box: bool = False):
    refs = reference["references"]
    sampled = set(reference["scored_pages"])
    if any(not 0 <= page < len(pages) for page in sampled):
        raise ValueError("Invalid scored page")
    by_page = defaultdict(list)
    for i, ref in enumerate(refs):
        if ref["page"] not in sampled or not 0 <= ref["target"] < len(pages):
            raise ValueError("Reference is outside the frozen page inventory")
        if not has_area(ref["glyph"]) or not has_area(ref["note"]):
            raise ValueError("Reference glyph or note has invalid geometry")
        by_page[ref["page"]].append(i)
    counters = Counter(reference=len(refs), scored_pages=len(sampled),
                       controls=len(sampled - by_page.keys()), whole_book_emitted=len(links),
                       scored_emitted=0, exact=0, wrong=0, source_miss=0, source_ambiguity=0,
                       wrong_scan=0, wrong_note=0, duplicates=0)
    if strict_box:
        counters["source_oversized"] = 0
    exact = set()
    hits = Counter()
    details = []
    for link in links:
        src, target, r = link["page"], link["target"], link["rect"]
        if src not in sampled:
            continue
        counters["scored_emitted"] += 1
        choices = []
        for i in by_page[src]:
            cx, cy = center(refs[i]["glyph"])
            if r[0] <= cx <= r[2] and r[1] <= cy <= r[3]:
                choices.append(i)
        index = choices[0] if len(choices) == 1 else None
        if index is None:
            outcome = "source_ambiguity" if choices else "source_miss"
        else:
            hits[index] += 1
            ref = refs[index]
            gcx, gcy = center(ref["glyph"])
            rcx, rcy = center(r)
            click_w, click_h = r[2] - r[0], r[3] - r[1]
            src_r = link.get("source_rect")
            src_oversized = False
            if src_r is not None:
                sw, sh = src_r[2] - src_r[0], src_r[3] - src_r[1]
                scx, scy = center(src_r)
                src_oversized = (
                    sw > 18.0
                    or sh > 14.0
                    or abs(scx - gcx) > 7.0
                    or abs(scy - gcy) > 5.0
                )
            elif strict_box:
                # Reopened preserved links lack pre-padding source_rect: derive tight edge-aware cap
                # (1 pt padding per unclipped interior edge; 0 pt on clipped page borders).
                pl, pb, pr, pt = pages[src]["bounds"]
                max_click_w = 18.0 + (0.0 if r[0] <= pl + 1e-6 else 1.0) + (0.0 if r[2] >= pr - 1e-6 else 1.0)
                max_click_h = 14.0 + (0.0 if r[1] <= pb + 1e-6 else 1.0) + (0.0 if r[3] >= pt - 1e-6 else 1.0)
                src_oversized = click_w > max_click_w + 1e-6 or click_h > max_click_h + 1e-6
            if strict_box and (
                src_oversized
                or click_w > 20.0
                or click_h > 16.0
                or abs(rcx - gcx) > 7.0
                or abs(rcy - gcy) > 5.0
            ):
                outcome = "source_oversized"
            else:
                rotation = pages[target]["rotation"]
                x, y = destination(ref["note"], pages[target])
                lx, ly = link["point"]
                across, along = abs(lx-x), abs(ly-y)
                if rotation in (90, 270):
                    across, along = along, across
                if target != ref["target"]:
                    outcome = "wrong_scan"
                elif across > 13 or along > 5:
                    outcome = "wrong_note"
                elif index in exact:
                    outcome = "exact_duplicate"
                else:
                    outcome = "exact"
                    exact.add(index)
        counters[outcome] += 1
        details.append({"outcome": outcome, "reference": index, "annotation": link})
    counters["duplicates"] = sum(n-1 for n in hits.values())
    counters["wrong"] = sum(
        counters[k] for k in ("source_miss", "source_ambiguity", "source_oversized", "wrong_scan", "wrong_note")
    )
    counters["missing_exact"] = len(refs) - len(exact)
    return {"strict_box": bool(strict_box), "counts": dict(counters), "exact": sorted(exact), "details": details}


def captured_evidence(raw):
    """Convert the W52 capture schema, preserving scan transforms and unread indices."""
    def position(row):
        x, y, w, h = row["rect"]
        return {k: v for k, v in row.items() if k != "rect"} | {
            "box": dict(zip(("x", "y", "w", "h"), (x, y, w, h)))}
    return {"pages": [{"index": p["index"], "transform": p["transform"], "rules": p["rules"],
                       "lines": list(map(position, p["lines"])), "markers": list(map(position, p["markers"])),
                       "raised_labels": list(map(position, p["raised"]))} for p in raw["pages"]],
            "unread": raw["unread"]}


def replay(binary, evidence, scratch, pdf, reference, preserved=(), *, reopen=False, strict_box: bool = False):
    scratch.mkdir(parents=True, exist_ok=True)
    source, output = scratch / "evidence.json", scratch / "matches.json"
    source.write_text(json.dumps(evidence))
    subprocess.run([str(binary), str(source), str(output)], check=True)
    report = json.loads(output.read_text())
    if report["coordinate_space"] != "pdf_points":
        raise ValueError("Exact replay requires PDF-point geometry")
    links = annotations(report["links"], pdf.pages, preserved)
    if reopen:
        reopened = pdf.write_scratch(links, scratch / "reopen.pdf")
        # Preserve pre-padding source_rect metadata across the PDF round-trip (already
        # verified 1-to-1 by check_annotations inside write_scratch) without altering PDF bytes.
        ordered_orig = sorted(links, key=annotation_key)
        ordered_reopen = sorted(reopened, key=annotation_key)
        links = [
            (r | {"source_rect": o["source_rect"]}) if "source_rect" in o else r
            for o, r in zip(ordered_orig, ordered_reopen)
        ]
    report = score(links, reference, pdf.pages, strict_box=strict_box)
    report["counts"].update(marker_scores(evidence, reference["references"]))
    report["links"] = links
    (scratch / "score.json").write_text(json.dumps(report))
    return report


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base_pdf", type=Path)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("reference", type=Path)
    parser.add_argument("scratch", type=Path)
    parser.add_argument("--reference-sha256", required=True)
    parser.add_argument("--strict-box", action="store_true",
                        help="Enforce <=20x16 pt click box and <=7x5 pt center offset against reference glyphs")
    args = parser.parse_args(argv)
    raw = args.reference.read_bytes()
    if hashlib.sha256(raw).hexdigest() != args.reference_sha256:
        parser.error("Frozen reference checksum differs")
    if args.scratch.exists():
        parser.error("Use a new private scratch directory")
    args.scratch.mkdir(mode=0o700, parents=True)
    report = replay(build_exact_bin(args.scratch), json.loads(args.evidence.read_text()),
                    args.scratch, PDF(args.base_pdf), json.loads(raw),
                    reopen=True, strict_box=args.strict_box)
    print(json.dumps({"strict_box": report["strict_box"], "counts": report["counts"]}, indent=2))


if __name__ == "__main__":
    main()
