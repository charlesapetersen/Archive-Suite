#!/usr/bin/env python3
"""Register, render and export private training windows for printed links."""

import argparse
from collections import Counter, defaultdict
from difflib import SequenceMatcher
import fcntl
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from note_link_split import (
    HOLDOUTS, REGISTRY, Library, checked_sources, digest, identities, load,
    page_source, require_train, reserved_identities,
)


TASKS = {"footnote", "endnote", "author_date", "numbered_comparator"}
DPI = 180
SCHEMA = 1


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True) + "\n")


def private_directory(directory):
    expected = Path(os.environ.get("AGENT_REPO", Path(__file__).resolve().parents[3]))
    # Explicit sibling paths for a worktree and its primary checkout are supported.
    if directory.name != ".maintenance" or not directory.is_dir():
        raise ValueError("Use the project's existing private .maintenance directory")
    git = subprocess.run(["git", "-C", str(directory.parent), "rev-parse", "--git-common-dir"],
                         capture_output=True, text=True, check=True)
    here = subprocess.run(["git", "-C", str(expected), "rev-parse", "--git-common-dir"],
                          capture_output=True, text=True, check=True)
    if (directory.parent / git.stdout.strip()).resolve() != (expected / here.stdout.strip()).resolve():
        raise ValueError("Private inventory must belong to this repository")


def inventory(directory):
    path = directory / REGISTRY
    if not path.exists():
        return []
    if path.is_symlink():
        raise ValueError("Split inventory must not be a symlink")
    document = load(path)
    if document["version"] != SCHEMA:
        raise ValueError("Unsupported split inventory version")
    return document["works"]


def register(directory, request, library, reserved, holdout_hashes):
    # Require an append of explicit reviewed records. Store the source identity
    # from the catalog and actual PDF, never from a user-entered file path.
    existing = inventory(directory)
    checked = checked_sources(existing, library, reserved) if existing else {}
    new = []
    for proposed in request:
        key = proposed["attachment_key"]
        if key in checked or any(row["attachment_key"] == key for row in new):
            raise ValueError("Attachment is already registered")
        pdf, metadata = library.resolve(key)
        record = {**metadata, "split": "train", "family_review": proposed["family_review"]}
        if reserved & identities(record):
            raise ValueError("Candidate catalog metadata overlaps reserved work")
        similar = any(
            min(len(title), len(holdout_title)) >= 18
            and SequenceMatcher(None, title, holdout_title).ratio() >= 0.86
            for kind, title in identities(record) if kind == "title"
            for holdout_kind, holdout_title in reserved if holdout_kind == "title"
        )
        if similar and not str(proposed.get("similarity_resolution", "")).strip():
            raise ValueError("Similar reserved title requires explicit family resolution")
        if similar:
            record["similarity_resolution"] = proposed["similarity_resolution"]
        record["sha256"] = digest(pdf)
        if proposed.get("expected_sha256", record["sha256"]) != record["sha256"]:
            raise ValueError("Development pointer digest differs from the attachment")
        require_train(record, reserved)
        new.append(record)
    if not new:
        raise ValueError("No registration candidates")
    if holdout_hashes != {name: digest(directory / name) for name in HOLDOUTS}:
        raise ValueError("Reserved inventory changed during registration")
    destination = directory / REGISTRY
    with tempfile.TemporaryDirectory(dir=directory) as tmp:
        staged = Path(tmp) / REGISTRY
        write_json(staged, {"version": SCHEMA, "works": existing + new})
        staged.replace(destination)
    print(f"Registered {len(new)} train attachments.")


def page_key(ref):
    return ref["attachment_key"], ref["pdf_page"]


def render(ref, checked, destination):
    pdf = page_source(ref, checked)
    stem = destination.with_suffix("")
    page = str(ref["pdf_page"])
    subprocess.run(["pdftoppm", "-f", page, "-l", page, "-r", str(DPI), "-cropbox",
                    "-hide-annotations",
                    "-png", "-singlefile", str(pdf), str(stem)],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    with destination.open("rb") as image:
        header = image.read(24)
    if header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        raise ValueError("Renderer did not produce a PNG page")
    return struct.unpack(">II", header[16:24])


def clean_pages(windows, checked):
    pages = {}
    for ref in windows:
        page_source(ref, checked)
        key = page_key(ref)
        if key in pages:
            raise ValueError("Duplicate page window")
        pages[key] = ref
    if not pages:
        raise ValueError("No page windows")
    return pages


def box_ok(box, frame):
    return (isinstance(box, list) and len(box) == 4
            and all(type(value) is int for value in box)
            and 0 <= box[0] < box[2] <= frame[0]
            and 0 <= box[1] < box[3] <= frame[1])


def contains(outer, inner):
    return (outer[0] <= inner[0] < inner[2] <= outer[2]
            and outer[1] <= inner[1] < inner[3] <= outer[3])


def validate_labels(labels, frames, checked, *, numeric_only=False, require_review=True):
    counts = Counter()
    layouts = defaultdict(set)
    reviewed = defaultdict(set)
    seen_windows = set()
    sources = set()
    allowed_label = {"source_box", "continuation_boxes", "scope", "task", "status", "target",
                     "reason", "independent_review"}
    required_window = {"page", "complete", "markers", "layout", "annotator", "tasks"}
    allowed_tasks = {"numbered_comparator"} if numeric_only else TASKS - {"numbered_comparator"}
    for window in labels:
        if (set(window) - {"window_box"} != required_window
                or window["complete"] is not True or not window["layout"].strip()
                or not window["annotator"].strip()):
            raise ValueError("Training labels require complete source windows")
        tasks = set(window["tasks"])
        if not tasks or tasks - allowed_tasks or len(tasks) != len(window["tasks"]):
            raise ValueError("Window must name its complete task scopes")
        page_source(window["page"], checked)
        key = page_key(window["page"])
        if key not in frames:
            raise ValueError("Labeled window has no verified frame")
        frame = frames[key]
        box = window.get("window_box", [0, 0, *frame])
        if not box_ok(box, frame):
            raise ValueError("Labeled window falls outside its verified frame")
        window_id = (key, tuple(box), tuple(sorted(tasks)))
        if window_id in seen_windows:
            raise ValueError("Repeated labeled window")
        seen_windows.add(window_id)
        for marker in window["markers"]:
            task = marker["task"]
            status = marker["status"]
            parts = [marker["source_box"], *marker.get("continuation_boxes", [])]
            if (not set(marker) <= allowed_label or task not in tasks
                    or not str(marker.get("scope", "")).strip()
                    or any(not box_ok(part, frame) or not contains(box, part) for part in parts)):
                raise ValueError("Invalid marker label or source box")
            for part in parts:
                instance = (key, tuple(part))
                if instance in sources:
                    raise ValueError("Each marker needs its own distinct source boxes")
                sources.add(instance)
            if status == "link":
                target = marker["target"]
                if set(target) != {"page", "entry_box", "scope"}:
                    raise ValueError("Invalid target fields")
                page_source(target["page"], checked)
                target_key = page_key(target["page"])
                if (target_key[0] != key[0] or target_key not in frames
                        or not box_ok(target["entry_box"], frames[target_key])
                        or not str(target["scope"]).strip()):
                    raise ValueError("Link target must be an exact entry in the same train PDF")
            elif (status not in {"no_link", "ambiguous"} or marker.get("target") is not None
                    or not str(marker.get("reason", "")).strip()):
                raise ValueError("Unlinked cases need a reason and no target")
            if (review := marker.get("independent_review")) is not None:
                if (set(review) != {"reviewer", "outcome"}
                        or not review["reviewer"].strip()
                        or review["reviewer"] == window["annotator"]
                        or review["outcome"] not in {"agreed", "adjudicated"}):
                    raise ValueError("Invalid independent review record")
                reviewed[task].add(window["layout"])
            layouts[task].add(window["layout"])
            counts[task, status] += 1
    if not seen_windows:
        raise ValueError("No complete labeled windows")
    if require_review and any(len(reviewed[task]) < min(2, len(covered))
                              for task, covered in layouts.items()):
        raise ValueError("Every exported task needs independently checked layout coverage")
    return counts


def inventory_hashes(directory):
    return {name: digest(directory / name) for name in (*HOLDOUTS, REGISTRY)}


def build(directory, request, output, checked, *, training, inventories):
    if output.exists() or output.is_symlink() or output.parent.resolve() != directory:
        raise ValueError("Choose an unused output folder directly inside .maintenance")
    if request["version"] != SCHEMA:
        raise ValueError("Unsupported page plan version")
    pages = clean_pages(request["pages"], checked)
    if training:
        purpose = request.get("purpose", "note_and_author_date")
        if purpose not in {"note_and_author_date", "numbered_comparator"}:
            raise ValueError("Unknown pack purpose")
        # Do not render any page outside the actual supervised example set.
        # Validate all references before opening a PDF.
        used = set()
        for window in request["labels"]:
            refs = [window["page"]] + [
                marker["target"]["page"] for marker in window["markers"]
                if marker.get("target") is not None
            ]
            for ref in refs:
                page_source(ref, checked)
                used.add(page_key(ref))
        if used != pages.keys():
            raise ValueError("Export pages must equal the labeled sources and targets")
        labeled_frames = {
            page_key(item["page"]): item["sha256"]
            for item in request["labeled_frames"]
        }
        for item in request["labeled_frames"]:
            page_source(item["page"], checked)
        if labeled_frames.keys() != pages.keys() or len(labeled_frames) != len(request["labeled_frames"]):
            raise ValueError("Each exported page needs one labeled image digest")
    with tempfile.TemporaryDirectory(dir=directory) as tmp:
        result = Path(tmp) / "result"
        result.mkdir()
        frames = {}
        files = []
        for i, (key, ref) in enumerate(sorted(pages.items()), 1):
            filename = f"page-{i:04d}.png"
            frame = render(ref, checked, result / filename)
            frames[key] = frame
            image_sha = digest(result / filename)
            if training and image_sha != labeled_frames[key]:
                raise ValueError("Rendered page differs from the labeled image")
            files.append({"page": ref, "image": filename, "pixels": frame, "sha256": image_sha})
        for key in {key for key, _ in pages}:
            pdf, row = checked[key]
            if digest(pdf) != row["sha256"]:
                raise ValueError("Train source changed while rendering")
        if inventories != inventory_hashes(directory):
            raise ValueError("Split inventory changed while rendering")
        manifest = {
            "version": SCHEMA, "dpi": DPI, "frames": files,
            "coordinates": "Rendered CropBox, intrinsic PDF rotation, pixel xyxy, top-left origin",
            "pdf_annotations": "hidden",
            "split": "train" if training else "train_labeling_workspace",
            "renderer": subprocess.run(["pdftoppm", "-v"], capture_output=True, text=True,
                                       check=True).stderr.splitlines()[0],
            "inventory_sha256": inventories,
        }
        if training:
            counts = validate_labels(request["labels"], frames, checked,
                                     numeric_only=purpose == "numbered_comparator")
            write_json(result / "labels.json", request["labels"])
            manifest["purpose"] = purpose
            manifest["labels_sha256"] = digest(result / "labels.json")
            manifest["counts"] = {f"{task}.{status}": n for (task, status), n in counts.items()}
        write_json(result / "manifest.json", manifest)
        (result / "manifest.sha256").write_text(digest(result / "manifest.json") + "  manifest.json\n")
        result.rename(output)
    print(f"Wrote {len(pages)} checked pages.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--private", type=Path, required=True)
    parser.add_argument("--database", type=Path, default=Path.home() / "Zotero/zotero.sqlite")
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("register", "render", "export"):
        sub = commands.add_parser(command)
        sub.add_argument("request", type=Path)
        if command != "register":
            sub.add_argument("output", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    try:
        directory = args.private.resolve()
        private_directory(directory)
        if args.request.resolve().parent != directory:
            raise ValueError("Keep request data inside the private .maintenance directory")
        request = load(args.request)
        lock_path = directory / (REGISTRY + ".lock")
        flags = os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW
        with os.fdopen(os.open(lock_path, flags, 0o600), "a+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX if args.command == "register" else fcntl.LOCK_SH)
            library = Library(args.database.resolve())
            if args.command == "register":
                holdout_hashes = {name: digest(directory / name) for name in HOLDOUTS}
                reserved = reserved_identities(directory, library)
                register(directory, request, library, reserved, holdout_hashes)
            else:
                inventories = inventory_hashes(directory)
                reserved = reserved_identities(directory, library)
                checked = checked_sources(inventory(directory), library, reserved)
                build(directory, request, args.output.absolute(), checked,
                      training=args.command == "export", inventories=inventories)
    except (OSError, ValueError, TypeError, KeyError, AttributeError, IndexError,
            subprocess.CalledProcessError) as error:
        # Never surface paths, catalog entries or label text from underlying errors.
        print(f"Private pack refused ({type(error).__name__}).", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
