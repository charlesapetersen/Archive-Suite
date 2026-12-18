"""Phase 2 full-corpus read-only Stage 1 inventory, dedup, name sanitization, and carry-forward linkage.

Reads the Dec 16 Archive Test backup manifest (corpus-manifest-2026-12-16.tsv) strictly read-only,
covers every §8/§9 group (Archival Photos PDFs, loose JPEGs/JP2/PNG, audio, misc docs; JPEGS/
partly-converted originals, unmatched collections, HEIC, TIF, unique PDFs, audio, misc docs, aliases),
skips exact SHA-256 duplicates while auto-merging extra Finder tags from tagged copies (e.g. original1.),
sanitizes .pdf-named folders / space-named files / OneDrive-unsafe names, emits path-renames.json for
W49.notes-devonthink-import, and links all 13,791 Phase 1 test-corpus-baseline.json items so Stage 4
preserves 100% of Reader root GUID, document/file UUIDs, and user edits.
"""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import unicodedata
import uuid

import pymupdf

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from corpus_pairs import Index, JPEG_EXT
from inventory import COLOURS, atomic_json, label_kind, private_destination

DEFAULT_BACKUP_ROOT = Path("/Volumes/Archive Test/CP /Corpus backup Dec 16")
DEFAULT_MANIFEST_TSV = DEFAULT_BACKUP_ROOT / "corpus-manifest-2026-12-16.tsv"
DEFAULT_PHASE1_BASELINE = Path("/Volumes/Archive Test/W49.colab-corpus-convert/stage1/test-corpus-baseline.json")
DEFAULT_STATE = Path("/Volumes/Archive Test/W49.colab-corpus-convert-full/stage1")
DEFAULT_COLD_ROOT = Path("/Volumes/Archive Test/CP /To Process : Cold Storage Backup")
DEFAULT_LONG_RUNS = Path("/Volumes/Archive Test/W49.colab-corpus-convert-full/w49-long-runs-runs-2026-12-16.json")
DEFAULT_LONG_RUNS_DECISIONS = Path(
    "/Volumes/Archive Test/W49.colab-corpus-convert-full/w49-long-runs-review-FINAL-2026-12-16.json"
)

PHASE2_NAMESPACE = uuid.UUID("a4b3c2d1-e5f6-4a7b-8c9d-0e1f2a3b4c5d")
NEW_CONVERSIONS_DIR = "New Conversions To Review"

AP_TREE = "Archival Photos"
JPEGS_TREE = "Archival Photos JPEGS"

IMAGE_EXTS = {".jpg", ".jpeg", ".jp2", ".png", ".heic", ".tif", ".tiff"}
AUDIO_EXTS = {".mp3", ".m4a", ".wav", ".aac", ".flac", ".ogg"}
PDF_EXT = ".pdf"
ALIAS_SUFFIX = " alias"

# §9.15: `0 — This material, Re-OCRed/` PDFs that share their original JPEG with a canonical PDF are dropped.
REOCRED_MARK = "This material, Re-OCRed"

# §9.13: local Cold Storage copy. Manifest paths are relative to the Cold Storage root's parent, so they start
# with this folder name, the same way corpus manifest paths start with their tree name.
COLD_TREE = "To Process : Cold Storage Backup"
COLD_TARGET_DIR = "Cold Storage"
COLD_SCOPE = {
    "0 Jerry Brown Recordings WAV": "jerry-brown-wav",
    "01 Unprocessed (rename)": "01-unprocessed",
    "03 Unconverted (ocr, save jpgs to backup drive)": "03-unconverted",
    "03.5 JPEGs To backup to external drive": "03.5-rg165",
    "05 Final Tagging": "05-final-tagging",
}
COLD_IMAGE_EXTS = IMAGE_EXTS | {".bmp", ".cr2"}
VIDEO_EXTS = {".mp4", ".mov", ".m4v", ".avi"}
# §9.13: RG 165 JPEGs pair with the corpus PDFs of the same name; only unmatched ones convert.
COLD_PAIRED_FOLDERS = {
    "03.5 JPEGs To backup to external drive/RG 165 — War Department": "NARA/RG 165 — War Department",
}
JERRY_BROWN_WAV_DIR = "0 Jerry Brown Recordings WAV"
JERRY_BROWN_MP3_DIR = "USC/0 Jerry Brown recordings MP3s"
WHISPER_ROUTE = "whisper-large-v3"
GEMINI_AUDIO_ROUTE = "gemini-audio"

WORKING_NOTE_RE = re.compile(
    r"(fucked|rearrang|needs? to be|wrong|mess|fix|check|bad|corrupt|broken|duplicate|upside|order)",
    re.IGNORECASE,
)


def is_hidden_or_system(rel_posix: str) -> bool:
    parts = Path(rel_posix).parts
    for part in parts:
        if part.startswith(".") or part.startswith("original1.."):
            return True
    return False


def parse_manifest_tsv(tsv_path: Path) -> list[dict]:
    rows: list[dict] = []
    with tsv_path.open("r", encoding="utf-8", newline="") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for raw in reader:
            rel = raw["relativePath"]
            size = int(raw["bytes"])
            sha = raw["sha256"]
            colour_idx = int(raw["colourLabel"])
            colour = COLOURS[colour_idx] if 0 <= colour_idx < len(COLOURS) else None
            tags = json.loads(raw["finderTags"]) if raw["finderTags"] else []
            if not isinstance(tags, list) or any(not isinstance(t, str) for t in tags):
                raise ValueError(f"invalid finderTags in manifest for {rel!r}")
            rows.append({
                "manifestPath": rel,
                "bytes": size,
                "sha256": sha,
                "colour": colour,
                "tags": tags,
            })
    return rows


def verify_backup_against_manifest(
    backup_root: Path,
    tsv_path: Path,
    *,
    workers: int = 8,
    ignore_hidden: bool = True,
) -> dict:
    """Verify every non-hidden file in corpus-manifest-2026-12-16.tsv against disk (bytes + SHA-256)."""
    rows = parse_manifest_tsv(tsv_path)
    targets = [r for r in rows if not (ignore_hidden and is_hidden_or_system(r["manifestPath"]))]

    def check_one(row: dict) -> dict | None:
        rel = row["manifestPath"]
        path = backup_root / rel
        try:
            st = path.lstat()
        except FileNotFoundError:
            return {"kind": "missing", "relativePath": rel, "expectedBytes": row["bytes"]}
        if st.st_size != row["bytes"]:
            return {"kind": "size_mismatch", "relativePath": rel, "expectedBytes": row["bytes"], "actualBytes": st.st_size}
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW), "rb") as fh:
            got = hashlib.file_digest(fh, "sha256").hexdigest()
        if got != row["sha256"]:
            return {"kind": "sha_mismatch", "relativePath": rel, "expectedSHA256": row["sha256"], "actualSHA256": got}
        return None

    mismatches: list[dict] = []
    with ThreadPoolExecutor(max_workers=workers) as ex:
        for res in ex.map(check_one, targets, chunksize=64):
            if res is not None:
                mismatches.append(res)
    return {
        "manifest": str(tsv_path),
        "backupRoot": str(backup_root),
        "totalRows": len(rows),
        "checked": len(targets),
        "skippedHidden": len(rows) - len(targets),
        "mismatches": len(mismatches),
        "mismatchSamples": mismatches[:50],
        "ok": len(mismatches) == 0,
    }


def sanitize_segment(segment: str, *, is_dir: bool) -> tuple[str, list[str]]:
    """Sanitize a single path segment per §9.12 rules."""
    reasons: list[str] = []
    out = segment
    if is_dir and out.lower().endswith(".pdf"):
        out = out[:-4]
        reasons.append("strip-folder-pdf")
    if ":" in out:
        out = out.replace(":", "-")
        reasons.append("onedrive-unsafe-colon")
    stripped = out.strip()
    if stripped != out:
        out = stripped
        reasons.append("onedrive-unsafe-space")
    if is_dir:
        no_dot = out.rstrip(".")
        if no_dot != out:
            out = no_dot.strip()
            reasons.append("onedrive-unsafe-period")
        if not out:
            out = "untitled-folder"
            reasons.append("empty-folder-name")
    return out, reasons


def sanitize_relative_path(
    rel_posix: str,
    *,
    force_pdf_ext: bool = False,
    prefix_dir: str | None = None,
) -> tuple[str, list[str]]:
    """Sanitize a relative POSIX path, optionally changing extension to .pdf and/or prefixing a root dir."""
    parts = list(Path(rel_posix).parts)
    if not parts:
        raise ValueError("empty relative path")
    dirs = parts[:-1]
    filename = parts[-1]
    reasons: list[str] = []

    clean_dirs: list[str] = []
    if prefix_dir:
        clean_dirs.append(prefix_dir)
        reasons.append("new-conversions-prefix")

    for d in dirs:
        cd, dreasons = sanitize_segment(d, is_dir=True)
        clean_dirs.append(cd)
        reasons.extend(dreasons)

    # Split stem and suffix carefully (handle e.g. " .pdf" -> stem=" ", suffix=".pdf")
    dot_idx = filename.rfind(".")
    if dot_idx > 0 or (dot_idx == 0 and len(filename) > 1):
        stem = filename[:dot_idx]
        suffix = filename[dot_idx:]
    else:
        stem = filename
        suffix = ""

    # Note: for " .pdf", dot_idx is 1, stem is " ", suffix is ".pdf".
    orig_stem = stem
    if ":" in stem:
        stem = stem.replace(":", "-")
        reasons.append("onedrive-unsafe-colon")
    stripped_stem = stem.strip()
    if stripped_stem != stem:
        stem = stripped_stem
        reasons.append("onedrive-unsafe-space")
    no_dot_stem = stem.rstrip(".")
    if no_dot_stem != stem:
        stem = no_dot_stem.strip()
        reasons.append("onedrive-unsafe-period")

    if not stem:
        stem = "untitled-1"
        reasons.append("space-filename")

    out_suffix = ".pdf" if force_pdf_ext else suffix
    if force_pdf_ext and suffix.lower() != ".pdf":
        reasons.append("image-to-pdf")

    clean_name = f"{stem}{out_suffix}"
    derived = "/".join([*clean_dirs, clean_name]) if clean_dirs else clean_name
    # Deduplicate reasons preserving order
    dedup_reasons = list(dict.fromkeys(reasons))
    return derived, dedup_reasons


def fold_path_key(rel_posix: str) -> str:
    return unicodedata.normalize("NFD", rel_posix).casefold()


def disambiguate_path(derived: str, used_keys: set[str], reasons: list[str]) -> tuple[str, list[str]]:
    key = fold_path_key(derived)
    if key not in used_keys:
        used_keys.add(key)
        return derived, reasons
    p = Path(derived)
    parent = p.parent.as_posix()
    stem = p.stem
    suffix = p.suffix
    # If stem ends with -1 (like untitled-1), increment from 2
    base_stem = stem[:-2] if stem == "untitled-1" else stem
    n = 2
    while True:
        cand_name = f"{base_stem}-{n}{suffix}"
        cand = f"{parent}/{cand_name}" if parent and parent != "." else cand_name
        ckey = fold_path_key(cand)
        if ckey not in used_keys:
            used_keys.add(ckey)
            new_reasons = list(dict.fromkeys([*reasons, "collision-disambiguated"]))
            return cand, new_reasons
        n += 1


MONTH_NAMES = ("january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
               "november", "december")


def exclusive_group(tag: str) -> tuple[str, str] | None:
    """(group, facet) for tags of which a document carries at most one per facet (SPEC/tag-format.md), else None.

    Read state; Quality with its legacy Priority alias (`P8`-`P10` read as `Q1`-`Q3`, `P7` as unrated); and the own date,
    whose facets (Year, Decade, Historical date, Month, Day, `Date Uncertain`) form one group so that a duplicate's date
    is never cross-paired with the kept copy's. `Sent With` is its own group.
    """
    low = tag.strip().lower()
    if low in ("read", "unread"):
        return "read-state", "read-state"
    if re.fullmatch(r"Q[1-3]|P(?:7|8|9|10)", tag):
        return "quality", "quality"
    if re.fullmatch(r"\d{3,4}", tag):
        return "date", "year"
    if re.fullmatch(r"\d{2,3}0s", tag):
        return "date", "decade"
    if tag.startswith("Date ") and low != "date uncertain":
        return "date", "historical"
    if low == "date uncertain":
        return "date", "uncertain"
    month = re.fullmatch(r"(\d{1,2}) (\w+)", tag)
    if month and 1 <= int(month[1]) <= 12 and month[2].lower() == MONTH_NAMES[int(month[1]) - 1]:
        return "date", "month"
    if re.fullmatch(r"Day \d{1,2}", tag) and 1 <= int(tag[4:]) <= 31:
        return "date", "day"
    if tag.startswith("Sent With "):
        return "sent-with", "sent-with"
    return None


def merge_tags(primary_tags: list[str], primary_colour: str | None, extra_tags: list[str], extra_colour: str | None) -> tuple[list[str], str | None, list[str]]:
    """Add a duplicate's tags to the primary's. A duplicate never adds to a group the primary already has a tag in (a
    copy's `Unread` stamp must not contradict the kept copy's `Read`, nor its year the kept copy's date); within the
    duplicate, the first tag of each facet wins."""
    seen = {t.lower() for t in primary_tags}
    held = {g[0] for g in map(exclusive_group, primary_tags) if g}
    facets: set[str] = set()
    added = []
    for t in extra_tags:
        group = exclusive_group(t)
        if t.lower() in seen or (group and (group[0] in held or group[1] in facets)):
            continue
        added.append(t)
        seen.add(t.lower())
        if group:
            facets.add(group[1])
    merged_tags = [*primary_tags, *added]
    merged_colour = primary_colour if primary_colour is not None else extra_colour
    return merged_tags, merged_colour, added


def count_pdf_pages_map(
    backup_root: Path, manifest_paths: list[str], *, workers: int = 8, tolerant: bool = False
) -> dict[str, int]:
    """Read PyMuPDF page counts for a list of manifest-relative PDF paths.

    With tolerant=True an unreadable, locked or empty PDF maps to 0 instead of stopping the run (Cold Storage
    has no prior verification); the caller records it.
    """
    def one(mpath: str) -> tuple[str, int]:
        full = backup_root / mpath
        if tolerant:
            full.lstat()  # a missing or unreadable file stops the run; only a bad PDF maps to 0
        try:
            with pymupdf.open(full) as doc:
                if doc.needs_pass or not doc.page_count:
                    raise ValueError(f"locked or empty PDF: {mpath}")
                return mpath, doc.page_count
        except (OSError, MemoryError):
            raise
        except Exception:
            if tolerant:
                return mpath, 0
            raise

    out: dict[str, int] = {}
    with ThreadPoolExecutor(max_workers=workers) as ex:
        for mpath, pages in ex.map(one, manifest_paths, chunksize=32):
            out[mpath] = pages
    return out


def deterministic_doc_uuid(source_tree: str, rel_posix: str) -> str:
    return str(uuid.uuid5(PHASE2_NAMESPACE, f"document:{source_tree}/{rel_posix}"))


def add_cold_storage(
    cold_root: Path,
    cold_tsv: Path,
    *,
    entries: list[dict],
    skipped_duplicates: list[dict],
    excluded: list[dict],
    finder_aliases: list[dict],
    ap_rel_to_idx: dict[str, int],
    register_entry,
    record_duplicate,
    jpegs_sort_key,
    count_pages: bool,
    workers: int,
) -> dict:
    """Add the §9.13 Cold Storage groups to the manifest (in place) and return their summary.

    Order of tests for each file: hidden or system -> ignored; video -> deferred (Phase 3); outside the five
    scoped folders -> excluded and listed; Finder alias -> listed; a Jerry Brown WAV master -> transcription
    source for its main-corpus MP3; exact SHA-256 copy of a corpus or earlier Cold Storage file -> skipped (tags
    merged as for §9.8); an RG 165 JPEG named like a corpus PDF -> paired, skipped; everything else converts or
    is copied under New Conversions To Review/Cold Storage/.
    """
    cold_root = Path(cold_root)
    if not cold_root.is_dir():
        raise ValueError(f"Cold Storage root is not a directory: {cold_root}")
    if cold_root.name != COLD_TREE:
        raise ValueError(f"Cold Storage root must be named {COLD_TREE!r}")
    rows = parse_manifest_tsv(cold_tsv)
    for row in rows:
        row["relativePath"] = row["manifestPath"]
        row["manifestPath"] = f"{COLD_TREE}/{row['relativePath']}"

    sha_to_idx: dict[str, int] = {}
    for i, e in enumerate(entries):
        sha_to_idx.setdefault(e["sha256"], i)
        if "jpeg" in e:
            sha_to_idx.setdefault(e["jpeg"]["sha256"], i)
    mpath_to_idx = {e["manifestPath"]: i for i, e in enumerate(entries)}
    # A copy of a dropped Re-OCRed PDF is skipped without merging its tags (§9.15), like the PDF itself.
    reocred_sha_to_idx: dict[str, int] = {}
    for d in skipped_duplicates:
        if d["primaryManifestPath"] in mpath_to_idx:
            target = reocred_sha_to_idx if d["reason"] == "reocred-duplicate-of-canonical-pdf" else sha_to_idx
            target.setdefault(d["sha256"], mpath_to_idx[d["primaryManifestPath"]])

    hidden = 0
    first_cold_idx = len(entries)
    pdf_rels = [r["relativePath"] for r in rows
                if not is_hidden_or_system(r["relativePath"]) and Path(r["relativePath"]).suffix.lower() == PDF_EXT
                and len(Path(r["relativePath"]).parts) > 1 and Path(r["relativePath"]).parts[0] in COLD_SCOPE]
    page_counts = count_pdf_pages_map(cold_root, pdf_rels, workers=workers, tolerant=True) if count_pages else {}
    unreadable_pdfs: list[str] = []
    cold_kept_sha: dict[str, int] = {}
    reason_counts: Counter[str] = Counter()

    # The curated folders win as dedup primary over the unprocessed ones.
    priority = {top: i for i, top in enumerate((
        "05 Final Tagging", "03.5 JPEGs To backup to external drive",
        "03 Unconverted (ocr, save jpgs to backup drive)", JERRY_BROWN_WAV_DIR, "01 Unprocessed (rename)",
    ))}

    def cold_sort_key(row: dict) -> tuple:
        return (priority.get(Path(row["relativePath"]).parts[0], len(priority)), *jpegs_sort_key(row))

    for row in sorted(rows, key=cold_sort_key):
        rel = row["relativePath"]
        if is_hidden_or_system(rel):
            hidden += 1
            continue
        parts = Path(rel).parts
        top = parts[0] if len(parts) > 1 else ""
        ext = Path(rel).suffix.lower()
        base = {"manifestPath": row["manifestPath"], "bytes": row["bytes"], "sha256": row["sha256"]}
        if ext in VIDEO_EXTS or "Apple Videos" in parts[:-1]:
            excluded.append({**base, "reason": "cold-deferred-video-phase3"})
            reason_counts["cold-deferred-video-phase3"] += 1
            continue
        if top not in COLD_SCOPE:
            excluded.append({**base, "reason": "cold-outside-scoped-folders"})
            reason_counts["cold-outside-scoped-folders"] += 1
            continue
        if rel.lower().endswith(ALIAS_SUFFIX):
            finder_aliases.append({**base, "relativePath": rel, "tags": row["tags"], "colour": row["colour"]})
            continue
        inner = "/".join(parts[1:])

        if top == JERRY_BROWN_WAV_DIR and ext == ".wav":
            mp3_rel = f"{JERRY_BROWN_MP3_DIR}/{Path(inner).with_suffix('.mp3').as_posix()}"
            mp3_idx = ap_rel_to_idx.get(mp3_rel)
            if mp3_idx is not None:
                mp3 = entries[mp3_idx]
                mp3["transcription"] = {
                    "routes": [WHISPER_ROUTE, GEMINI_AUDIO_ROUTE],
                    "source": "wav-master",
                    "masterManifestPath": row["manifestPath"],
                    "masterSHA256": row["sha256"],
                }
                entries.append({
                    "sourceTree": COLD_TREE,
                    "sourceGroup": "cold-jerry-brown-wav-master",
                    "action": "transcribe-audio-master",
                    "relativePath": rel,
                    "manifestPath": row["manifestPath"],
                    "bytes": row["bytes"],
                    "sha256": row["sha256"],
                    "tags": list(row["tags"]),
                    "colour": row["colour"],
                    "itemType": "audio",
                    "pageCount": 0,
                    "documentUUID": deterministic_doc_uuid(COLD_TREE, rel),
                    "derivedRelativePath": None,
                    "transcriptTarget": {
                        "documentUUID": mp3["documentUUID"],
                        "manifestPath": mp3["manifestPath"],
                        "derivedRelativePath": mp3["derivedRelativePath"],
                    },
                    "transcription": {"routes": [WHISPER_ROUTE, GEMINI_AUDIO_ROUTE], "source": "self"},
                })
                cold_kept_sha.setdefault(row["sha256"], len(entries) - 1)
                reason_counts["cold-wav-master-linked"] += 1
                continue

        sha = row["sha256"]
        if sha in reocred_sha_to_idx:
            primary = entries[reocred_sha_to_idx[sha]]
            skipped_duplicates.append({
                "manifestPath": row["manifestPath"],
                "relativePath": rel,
                "sha256": sha,
                "bytes": row["bytes"],
                "reason": "cold-duplicate-of-dropped-reocred",
                "primaryManifestPath": primary["manifestPath"],
                "mergedTags": [],
                "unmergedTags": [t for t in row["tags"] if t not in primary["tags"]],
                "colour": row["colour"],
            })
            reason_counts["cold-duplicate-of-dropped-reocred"] += 1
            continue
        if sha in sha_to_idx:
            record_duplicate(row, sha_to_idx[sha], "cold-duplicate-of-corpus")
            reason_counts["cold-duplicate-of-corpus"] += 1
            continue
        if sha in cold_kept_sha:
            record_duplicate(row, cold_kept_sha[sha], "cold-duplicate-of-cold")
            reason_counts["cold-duplicate-of-cold"] += 1
            continue

        paired_dir = COLD_PAIRED_FOLDERS.get(str(Path(rel).parent))
        if paired_dir is not None and ext in COLD_IMAGE_EXTS:
            pdf_idx = ap_rel_to_idx.get(f"{paired_dir}/{Path(rel).stem}.pdf")
            # Only a one-page PDF that already reads from its own JPEG original counts as paired; otherwise
            # this image converts, so a better original is never discarded.
            if pdf_idx is not None and entries[pdf_idx]["pageCount"] == 1 and "jpeg" in entries[pdf_idx]:
                cold_kept_sha.setdefault(sha, pdf_idx)
                record_duplicate(row, pdf_idx, "cold-paired-with-corpus-pdf")
                reason_counts["cold-paired-with-corpus-pdf"] += 1
                continue

        slug = COLD_SCOPE[top]
        if ext == PDF_EXT:
            kind, action, item_type, pcount = "pdf", "convert-pdf", label_kind(set(row["tags"]), row["colour"]), 1
            if count_pages:
                pcount = page_counts[rel]
                if pcount == 0:
                    # Kept (nothing is left behind) but not converted: the owner sees it in the summary.
                    unreadable_pdfs.append(row["manifestPath"])
                    action = "review-unreadable-pdf"
        elif ext in COLD_IMAGE_EXTS:
            kind, action, item_type, pcount = "image", "convert-image", label_kind(set(row["tags"]), row["colour"]), 1
        elif ext in AUDIO_EXTS:
            kind, action, item_type, pcount = "audio", "copy-and-transcribe-audio", "audio", 0
        else:
            kind, action, item_type, pcount = "misc", "copy-misc", "misc", 0
        derived, reasons = sanitize_relative_path(
            f"{COLD_TARGET_DIR}/{rel}", force_pdf_ext=(kind == "image"), prefix_dir=NEW_CONVERSIONS_DIR
        )
        entry = {
            "sourceTree": COLD_TREE,
            "sourceGroup": f"cold-{slug}-{kind}",
            "action": action,
            "relativePath": rel,
            "manifestPath": row["manifestPath"],
            "bytes": row["bytes"],
            "sha256": sha,
            "tags": list(row["tags"]),
            "colour": row["colour"],
            "itemType": item_type,
            "pageCount": pcount,
            "documentUUID": deterministic_doc_uuid(COLD_TREE, rel),
        }
        if kind == "pdf":
            entry["pairing"] = "multi-page-pdf" if pcount > 1 else "cold-pdf"
        elif kind == "image":
            entry["pairing"] = "cold-image"
        elif kind == "audio":
            entry["transcription"] = {"routes": [WHISPER_ROUTE], "source": "self"}
        idx = register_entry(entry, rel, derived, reasons)
        cold_kept_sha[sha] = idx

    cold_entries = entries[first_cold_idx:]
    cold_convert = [e for e in cold_entries if e["action"] in {"convert-pdf", "convert-image"}]
    return {
        "manifestRows": len(rows),
        "hiddenIgnored": hidden,
        "entries": len(cold_entries),
        "convertItems": len(cold_convert),
        "pages": sum(e["pageCount"] for e in cold_convert),
        "byTopFolder": dict(Counter(Path(e["relativePath"]).parts[0] for e in cold_entries)),
        "bySourceGroup": dict(Counter(e["sourceGroup"] for e in cold_entries)),
        "skipsAndExclusions": dict(reason_counts),
        "unreadablePDFs": len(unreadable_pdfs),
        "unreadablePDFSamples": unreadable_pdfs[:20],
    }


def build_phase2_inventory(
    backup_root: Path,
    tsv_path: Path,
    *,
    phase1_baseline_path: Path | None = None,
    count_pages: bool = True,
    workers: int = 8,
    cold_root: Path | None = None,
    cold_tsv: Path | None = None,
    long_runs_path: Path | None = None,
    long_runs_decisions_path: Path | None = None,
) -> tuple[dict, dict, dict]:
    """Build the complete Phase 2 Stage 1 manifest, path-renames map, and .pdf-folder review list."""
    rows = parse_manifest_tsv(tsv_path)
    if (cold_root is None) != (cold_tsv is None):
        raise ValueError("cold_root and cold_tsv go together")
    if (long_runs_path is None) != (long_runs_decisions_path is None):
        raise ValueError("long_runs_path and long_runs_decisions_path go together")

    # Load Phase 1 baseline if provided
    phase1_root_guid: str | None = None
    phase1_by_rel: dict[str, dict] = {}
    if phase1_baseline_path is not None:
        if not Path(phase1_baseline_path).is_file():
            raise ValueError(f"Phase 1 baseline not found: {phase1_baseline_path}")
        baseline = json.loads(phase1_baseline_path.read_text(encoding="utf-8"))
        phase1_root_guid = baseline.get("rootGUID")
        for item in baseline.get("items", []):
            phase1_by_rel[item["relativePath"]] = item

    ap_rows: list[dict] = []
    jpegs_rows: list[dict] = []
    excluded: list[dict] = []
    pdf_folder_counts: Counter[str] = Counter()

    for row in rows:
        mpath = row["manifestPath"]
        if is_hidden_or_system(mpath):
            continue
        parts = Path(mpath).parts
        top = parts[0]
        rel = "/".join(parts[1:]) if len(parts) > 1 else ""
        if top == AP_TREE and rel:
            row["sourceTree"] = AP_TREE
            row["relativePath"] = rel
            ap_rows.append(row)
            for idx, seg in enumerate(Path(rel).parts[:-1]):
                if seg.lower().endswith(".pdf"):
                    pdf_folder_counts["/".join(Path(rel).parts[: idx + 1])] += 1
        elif top == JPEGS_TREE and rel:
            row["sourceTree"] = JPEGS_TREE
            row["relativePath"] = rel
            jpegs_rows.append(row)
        else:
            excluded.append({"manifestPath": mpath, "bytes": row["bytes"], "sha256": row["sha256"], "reason": "outside-corpus-trees"})

    # Partition Archival Photos/ by type
    ap_pdfs: list[dict] = []
    ap_loose_images: list[dict] = []
    ap_audio: list[dict] = []
    ap_misc: list[dict] = []
    for row in sorted(ap_rows, key=lambda r: r["relativePath"]):
        ext = Path(row["relativePath"]).suffix.lower()
        if ext == PDF_EXT:
            ap_pdfs.append(row)
        elif ext in IMAGE_EXTS:
            ap_loose_images.append(row)
        elif ext in AUDIO_EXTS:
            ap_audio.append(row)
        else:
            ap_misc.append(row)

    # Partition Archival Photos JPEGS/ by type
    jpegs_by_rel: dict[str, dict] = {}
    jpegs_pairable: list[str] = []
    jpegs_images: list[dict] = []
    jpegs_pdfs: list[dict] = []
    jpegs_audio: list[dict] = []
    jpegs_misc: list[dict] = []
    finder_aliases: list[dict] = []

    for row in sorted(jpegs_rows, key=lambda r: r["relativePath"]):
        rel = row["relativePath"]
        low = rel.lower()
        ext = Path(rel).suffix.lower()
        if low.endswith(ALIAS_SUFFIX):
            finder_aliases.append({
                "relativePath": rel,
                "manifestPath": row["manifestPath"],
                "bytes": row["bytes"],
                "sha256": row["sha256"],
                "tags": row["tags"],
                "colour": row["colour"],
            })
        elif ext in IMAGE_EXTS:
            jpegs_images.append(row)
            if ext in JPEG_EXT:
                jpegs_pairable.append(rel)
                jpegs_by_rel[rel] = row
        elif ext == PDF_EXT:
            jpegs_pdfs.append(row)
        elif ext in AUDIO_EXTS:
            jpegs_audio.append(row)
        else:
            jpegs_misc.append(row)

    # Count PDF pages (Archival Photos PDFs + JPEGS PDFs)
    pdf_page_counts: dict[str, int] = {}
    if count_pages:
        all_pdf_mpaths = [r["manifestPath"] for r in ap_pdfs] + [r["manifestPath"] for r in jpegs_pdfs]
        pdf_page_counts = count_pdf_pages_map(backup_root, all_pdf_mpaths, workers=workers)

    # Build corpus_pairs.Index over JPEGS/ .jpg/.jpeg files
    pair_index = Index(jpegs_pairable)

    entries: list[dict] = []
    used_derived_keys: set[str] = set()
    renames: list[dict] = []
    skipped_duplicates: list[dict] = []
    tag_merges: list[dict] = []

    # Track matched JPEGs & SHA-256 -> primary entry index
    matched_jpeg_rels: set[str] = set()
    matched_jpeg_sha_to_entry_idx: dict[str, int] = {}
    ap_pdf_sha_to_entry_idx: dict[str, int] = {}
    # Map JPEGS/ parent dir -> most common matched Archival Photos/ parent dir (for §9.7 partly-converted folders)
    jpegs_dir_to_ap_dirs: dict[str, Counter[str]] = defaultdict(Counter)

    phase1_matched = 0
    phase1_sha_mismatches = 0

    # §9.15 pre-pass: a Re-OCRed one-page PDF whose original JPEG is also the original of a canonical
    # (non-Re-OCRed) one-page PDF is dropped in favour of that richly tagged canonical copy. A Phase 1 item is
    # never dropped, so its UUIDs and user edits carry forward.
    ap_pairs = {row["relativePath"]: pair_index.pair(row["relativePath"]) for row in ap_pdfs}
    ap_tags = {row["relativePath"]: row["tags"] for row in ap_pdfs}
    jpeg_to_canonical: dict[str, list[str]] = defaultdict(list)
    for row in ap_pdfs:
        rel = row["relativePath"]
        jrel = ap_pairs[rel][0]
        if jrel and REOCRED_MARK not in rel and pdf_page_counts.get(row["manifestPath"], 1) == 1:
            jpeg_to_canonical[jrel].append(rel)
    reocred_drop: dict[str, str] = {}
    reocred_phase1_kept: list[str] = []
    for row in ap_pdfs:
        rel = row["relativePath"]
        jrel = ap_pairs[rel][0]
        if (REOCRED_MARK in rel and jrel in jpeg_to_canonical
                and pdf_page_counts.get(row["manifestPath"], 1) == 1):
            if rel in phase1_by_rel:
                reocred_phase1_kept.append(rel)
            else:
                reocred_drop[rel] = min(
                    jpeg_to_canonical[jrel],
                    key=lambda c: (c not in phase1_by_rel, -len(ap_tags[c]), c),
                )
    ap_rel_to_idx: dict[str, int] = {}
    reocred_dropped_rows: list[dict] = []

    def register_entry(entry: dict, orig_rel: str, derived_rel: str, reasons: list[str]) -> int:
        final_derived, final_reasons = disambiguate_path(derived_rel, used_derived_keys, reasons)
        entry["derivedRelativePath"] = final_derived
        idx = len(entries)
        entries.append(entry)
        if final_derived != orig_rel or final_reasons:
            renames.append({
                "originalRelativePath": orig_rel,
                "derivedRelativePath": final_derived,
                "sourceTree": entry["sourceTree"],
                "documentUUID": entry["documentUUID"],
                "reasons": final_reasons,
            })
        return idx

    # 1. Group A: Archival Photos/ PDFs (inline)
    for row in ap_pdfs:
        rel = row["relativePath"]
        if rel in reocred_drop:
            reocred_dropped_rows.append(row)
            continue
        pcount = pdf_page_counts.get(row["manifestPath"], 1)
        jpeg_rel, method, _ = ap_pairs[rel]
        p1 = phase1_by_rel.get(rel)
        p1_link = None
        if p1 is not None:
            phase1_matched += 1
            if p1.get("sourceSHA256") and p1["sourceSHA256"] != row["sha256"]:
                phase1_sha_mismatches += 1
            doc_uuid = p1["documentID"]
            p1_link = {
                "documentID": p1["documentID"],
                "fileID": p1["fileID"],
                "pdfSHA256": p1["pdfSHA256"],
                "companionSHA256": p1["companionSHA256"],
                "baselineRelativePath": p1["relativePath"],
            }
        else:
            doc_uuid = deterministic_doc_uuid(AP_TREE, rel)

        reocred_unique = REOCRED_MARK in rel and p1_link is None
        derived, reasons = sanitize_relative_path(
            rel, force_pdf_ext=False, prefix_dir=NEW_CONVERSIONS_DIR if reocred_unique else None
        )
        entry: dict = {
            "sourceTree": AP_TREE,
            "sourceGroup": "ap-reocred-unique" if reocred_unique else "ap-pdf",
            "action": "convert-pdf",
            "relativePath": rel,
            "manifestPath": row["manifestPath"],
            "bytes": row["bytes"],
            "sha256": row["sha256"],
            "tags": list(row["tags"]),
            "colour": row["colour"],
            "itemType": label_kind(set(row["tags"]), row["colour"]),
            "pageCount": pcount,
            "documentUUID": doc_uuid,
        }
        if p1_link is not None:
            entry["phase1"] = p1_link
        if rel in reocred_phase1_kept:
            entry["reocredDuplicateKeptForPhase1"] = sorted(jpeg_to_canonical[jpeg_rel])

        if jpeg_rel and pcount == 1:
            jrow = jpegs_by_rel[jpeg_rel]
            entry["jpeg"] = {
                "relativePath": jpeg_rel,
                "manifestPath": jrow["manifestPath"],
                "bytes": jrow["bytes"],
                "sha256": jrow["sha256"],
            }
            entry["pairing"] = method
            matched_jpeg_rels.add(jpeg_rel)
            jpegs_dir_to_ap_dirs[str(Path(jpeg_rel).parent)][str(Path(rel).parent)] += 1
        else:
            entry["pairing"] = "multi-page-pdf" if pcount > 1 else method

        idx = register_entry(entry, rel, derived, reasons)
        ap_rel_to_idx[rel] = idx
        ap_pdf_sha_to_entry_idx.setdefault(row["sha256"], idx)
        if "jpeg" in entry:
            matched_jpeg_sha_to_entry_idx.setdefault(entry["jpeg"]["sha256"], idx)

    # §9.15: record each dropped Re-OCRed PDF and redirect its path to the canonical copy for DEVONthink.
    # Its tags are kept in the record but not merged: the canonical copy is the richly tagged one, and the
    # Re-OCRed batch carries mostly a blanket folder tag.
    for row in reocred_dropped_rows:
        rel = row["relativePath"]
        primary = entries[ap_rel_to_idx[reocred_drop[rel]]]
        skipped_duplicates.append({
            "manifestPath": row["manifestPath"],
            "relativePath": rel,
            "sha256": row["sha256"],
            "bytes": row["bytes"],
            "reason": "reocred-duplicate-of-canonical-pdf",
            "primaryManifestPath": primary["manifestPath"],
            "mergedTags": [],
            "unmergedTags": [t for t in row["tags"] if t not in primary["tags"]],
            "colour": row["colour"],
        })
        renames.append({
            "originalRelativePath": rel,
            "derivedRelativePath": primary["derivedRelativePath"],
            "sourceTree": AP_TREE,
            "documentUUID": primary["documentUUID"],
            "reasons": ["reocred-redirect-to-canonical"],
        })

    # §9.14: attach the owner's 734 long-run decisions (runs of more than 20 same-tag pages) to their pages.
    long_runs_summary: dict | None = None
    if long_runs_path is not None:
        runs = json.loads(Path(long_runs_path).read_text(encoding="utf-8"))
        decisions = json.loads(Path(long_runs_decisions_path).read_text(encoding="utf-8"))["decisions"]
        run_ids = set()
        missing_pages: list[str] = []
        by_decision: Counter[str] = Counter()
        pages_by_decision: Counter[str] = Counter()
        for run in runs:
            rid = run["id"]
            if rid in run_ids:
                raise ValueError(f"long run {rid} listed twice")
            decision = decisions.get(rid)
            if decision not in ("single", "split"):
                raise ValueError(f"long run {rid} has no single/split decision")
            pages = run["previewPages"]
            if len(pages) != int(run["pageCount"]):
                raise ValueError(f"long run {rid} lists {len(pages)} pages, expected {run['pageCount']}")
            run_ids.add(rid)
            by_decision[decision] += 1
            pages_by_decision[decision] += len(pages)
            for i, page in enumerate(pages):
                tree, _, prel = page["rel"].partition("/")
                idx = ap_rel_to_idx.get(prel) if tree == AP_TREE else None
                if idx is None:
                    missing_pages.append(page["rel"])
                    continue
                if "logicalRun" in entries[idx]:
                    raise ValueError(f"page {page['rel']} is in two long runs")
                entries[idx]["logicalRun"] = {
                    "id": rid,
                    "decision": decision,
                    "segmentation": "single-document" if decision == "single" else "frontier-split",
                    "index": i + 1,
                    "pageCount": len(pages),
                }
        if missing_pages:
            raise ValueError(f"{len(missing_pages)} long-run pages are not in the manifest, e.g. {missing_pages[:3]}")
        orphans = sorted(set(decisions) - run_ids)
        long_runs_summary = {
            "runs": len(runs),
            "byDecision": dict(by_decision),
            "pagesByDecision": dict(pages_by_decision),
            "pagesMissingFromManifest": len(missing_pages),
            "pagesMissingSamples": missing_pages[:20],
            "orphanDecisions": len(orphans),
            "orphanDecisionsByValue": dict(Counter(decisions[o] for o in orphans)),
        }

    # 2. Group B: Archival Photos/ Loose Images (inline -> 2-page PDF/A-2b)
    ap_image_sha_to_entry_idx: dict[str, int] = {}
    for row in ap_loose_images:
        rel = row["relativePath"]
        doc_uuid = deterministic_doc_uuid(AP_TREE, rel)
        derived, reasons = sanitize_relative_path(rel, force_pdf_ext=True)
        entry = {
            "sourceTree": AP_TREE,
            "sourceGroup": "ap-loose-image",
            "action": "convert-image",
            "relativePath": rel,
            "manifestPath": row["manifestPath"],
            "bytes": row["bytes"],
            "sha256": row["sha256"],
            "tags": list(row["tags"]),
            "colour": row["colour"],
            "itemType": label_kind(set(row["tags"]), row["colour"]),
            "pageCount": 1,
            "pairing": "loose-image",
            "documentUUID": doc_uuid,
        }
        idx = register_entry(entry, rel, derived, reasons)
        ap_image_sha_to_entry_idx.setdefault(row["sha256"], idx)

    # Audio and misc files copied inline, by SHA-256: an exact copy under JPEGS/ is skipped like any other duplicate.
    ap_inline_sha_to_idx: dict[str, int] = {}
    jpegs_inline_sha_to_idx: dict[str, int] = {}

    # 3. Group C: Archival Photos/ Audio (inline copy + Whisper transcription + metadata)
    for row in ap_audio:
        rel = row["relativePath"]
        doc_uuid = deterministic_doc_uuid(AP_TREE, rel)
        derived, reasons = sanitize_relative_path(rel, force_pdf_ext=False)
        entry = {
            "sourceTree": AP_TREE,
            "sourceGroup": "ap-audio",
            "action": "copy-and-transcribe-audio",
            "relativePath": rel,
            "manifestPath": row["manifestPath"],
            "bytes": row["bytes"],
            "sha256": row["sha256"],
            "tags": list(row["tags"]),
            "colour": row["colour"],
            "itemType": "audio",
            "pageCount": 0,
            "documentUUID": doc_uuid,
            "transcription": (
                {"routes": [WHISPER_ROUTE, GEMINI_AUDIO_ROUTE], "source": "mp3"}
                if rel.startswith(JERRY_BROWN_MP3_DIR + "/") else {"routes": [WHISPER_ROUTE], "source": "self"}
            ),
        }
        ap_rel_to_idx[rel] = register_entry(entry, rel, derived, reasons)
        ap_inline_sha_to_idx.setdefault(row["sha256"], ap_rel_to_idx[rel])

    # 4. Group D: Archival Photos/ Misc Docs (inline copy + sidecar metadata)
    for row in ap_misc:
        rel = row["relativePath"]
        doc_uuid = deterministic_doc_uuid(AP_TREE, rel)
        derived, reasons = sanitize_relative_path(rel, force_pdf_ext=False)
        entry = {
            "sourceTree": AP_TREE,
            "sourceGroup": "ap-misc",
            "action": "copy-misc",
            "relativePath": rel,
            "manifestPath": row["manifestPath"],
            "bytes": row["bytes"],
            "sha256": row["sha256"],
            "tags": list(row["tags"]),
            "colour": row["colour"],
            "itemType": "misc",
            "pageCount": 0,
            "documentUUID": doc_uuid,
        }
        ap_inline_sha_to_idx.setdefault(row["sha256"], register_entry(entry, rel, derived, reasons))

    # Helper to compute target relative path under New Conversions To Review/
    def jpegs_target_rel(jrel: str) -> tuple[str, bool]:
        jparent = str(Path(jrel).parent)
        ap_counts = jpegs_dir_to_ap_dirs.get(jparent)
        if ap_counts:
            ap_dir = ap_counts.most_common(1)[0][0]
            name = Path(jrel).name
            return (f"{ap_dir}/{name}" if ap_dir and ap_dir != "." else name), True
        return jrel, False

    def record_duplicate(row: dict, primary_idx: int, reason: str) -> None:
        primary = entries[primary_idx]
        merged_tags, merged_colour, added = merge_tags(
            primary["tags"], primary["colour"], row["tags"], row["colour"]
        )
        colour_adopted = primary["colour"] is None and merged_colour is not None
        if added or colour_adopted:
            primary["tags"] = merged_tags
            primary["colour"] = merged_colour
            if primary["action"].startswith("convert"):
                primary["itemType"] = label_kind(set(merged_tags), merged_colour)
            tag_merges.append({
                "duplicatePath": row["manifestPath"],
                "primaryPath": primary["manifestPath"],
                "primaryDerivedPath": primary["derivedRelativePath"],
                "addedTags": added,
                "adoptedColour": merged_colour if colour_adopted else None,
                "reason": reason,
            })
        skipped_duplicates.append({
            "manifestPath": row["manifestPath"],
            "relativePath": row["relativePath"],
            "sha256": row["sha256"],
            "bytes": row["bytes"],
            "reason": reason,
            "primaryManifestPath": primary["manifestPath"],
            "mergedTags": added,
        })

    # 5. Group E & F: Archival Photos JPEGS/ Images (skip matched & exact SHA-256 duplicates; convert unique)
    # Sort so non-original1. files come BEFORE original1. copies when choosing canonical unmatched primary.
    def jpegs_sort_key(row: dict) -> tuple[int, str]:
        name = Path(row["relativePath"]).name.lower()
        is_orig1 = 1 if name.startswith("original1.") else 0
        return (is_orig1, row["relativePath"])

    kept_unmatched_img_sha_to_idx: dict[str, int] = {}
    for row in sorted(jpegs_images, key=jpegs_sort_key):
        rel = row["relativePath"]
        if rel in matched_jpeg_rels:
            # Already used as image source for its paired Archival Photos PDF (§9.11: read-only)
            continue
        sha = row["sha256"]
        if sha in matched_jpeg_sha_to_entry_idx:
            record_duplicate(row, matched_jpeg_sha_to_entry_idx[sha], "duplicate-of-matched-jpeg")
            continue
        if sha in ap_image_sha_to_entry_idx:
            record_duplicate(row, ap_image_sha_to_entry_idx[sha], "duplicate-of-ap-loose-image")
            continue
        if sha in kept_unmatched_img_sha_to_idx:
            record_duplicate(row, kept_unmatched_img_sha_to_idx[sha], "duplicate-of-unmatched-image")
            continue

        ext = Path(rel).suffix.lower()
        target_rel, is_partly = jpegs_target_rel(rel)
        if ext == ".heic":
            sgroup = "jpegs-heic"
        elif ext in {".tif", ".tiff"}:
            sgroup = "jpegs-tif"
        elif is_partly:
            sgroup = "jpegs-partly-converted"
        else:
            sgroup = "jpegs-unmatched-collection"

        doc_uuid = deterministic_doc_uuid(JPEGS_TREE, rel)
        derived, reasons = sanitize_relative_path(target_rel, force_pdf_ext=True, prefix_dir=NEW_CONVERSIONS_DIR)
        entry = {
            "sourceTree": JPEGS_TREE,
            "sourceGroup": sgroup,
            "action": "convert-image",
            "relativePath": rel,
            "manifestPath": row["manifestPath"],
            "bytes": row["bytes"],
            "sha256": sha,
            "tags": list(row["tags"]),
            "colour": row["colour"],
            "itemType": label_kind(set(row["tags"]), row["colour"]),
            "pageCount": 1,
            "pairing": "jpegs-unmatched",
            "documentUUID": doc_uuid,
        }
        idx = register_entry(entry, rel, derived, reasons)
        kept_unmatched_img_sha_to_idx[sha] = idx

    # 6. Archival Photos JPEGS/ PDFs (skip exact SHA-256 duplicates; convert unique under New Conversions To Review/)
    kept_jpegs_pdf_sha_to_idx: dict[str, int] = {}
    for row in sorted(jpegs_pdfs, key=jpegs_sort_key):
        rel = row["relativePath"]
        sha = row["sha256"]
        if sha in ap_pdf_sha_to_entry_idx:
            record_duplicate(row, ap_pdf_sha_to_entry_idx[sha], "duplicate-of-ap-pdf")
            continue
        if sha in kept_jpegs_pdf_sha_to_idx:
            record_duplicate(row, kept_jpegs_pdf_sha_to_idx[sha], "duplicate-of-jpegs-pdf")
            continue

        target_rel, _ = jpegs_target_rel(rel)
        pcount = pdf_page_counts.get(row["manifestPath"], 1)
        doc_uuid = deterministic_doc_uuid(JPEGS_TREE, rel)
        derived, reasons = sanitize_relative_path(target_rel, force_pdf_ext=False, prefix_dir=NEW_CONVERSIONS_DIR)
        entry = {
            "sourceTree": JPEGS_TREE,
            "sourceGroup": "jpegs-unique-pdf",
            "action": "convert-pdf",
            "relativePath": rel,
            "manifestPath": row["manifestPath"],
            "bytes": row["bytes"],
            "sha256": sha,
            "tags": list(row["tags"]),
            "colour": row["colour"],
            "itemType": label_kind(set(row["tags"]), row["colour"]),
            "pageCount": pcount,
            "pairing": "multi-page-pdf" if pcount > 1 else "jpegs-pdf",
            "documentUUID": doc_uuid,
        }
        idx = register_entry(entry, rel, derived, reasons)
        kept_jpegs_pdf_sha_to_idx[sha] = idx

    # 7. Archival Photos JPEGS/ Audio & Misc Docs (under New Conversions To Review/)
    for row in sorted(jpegs_audio, key=lambda r: r["relativePath"]):
        rel = row["relativePath"]
        if row["sha256"] in ap_inline_sha_to_idx:
            record_duplicate(row, ap_inline_sha_to_idx[row["sha256"]], "duplicate-of-ap-audio")
            continue
        if row["sha256"] in jpegs_inline_sha_to_idx:
            record_duplicate(row, jpegs_inline_sha_to_idx[row["sha256"]], "duplicate-of-jpegs-audio")
            continue
        target_rel, _ = jpegs_target_rel(rel)
        doc_uuid = deterministic_doc_uuid(JPEGS_TREE, rel)
        derived, reasons = sanitize_relative_path(target_rel, force_pdf_ext=False, prefix_dir=NEW_CONVERSIONS_DIR)
        entry = {
            "sourceTree": JPEGS_TREE,
            "sourceGroup": "jpegs-audio",
            "action": "copy-and-transcribe-audio",
            "relativePath": rel,
            "manifestPath": row["manifestPath"],
            "bytes": row["bytes"],
            "sha256": row["sha256"],
            "tags": list(row["tags"]),
            "colour": row["colour"],
            "itemType": "audio",
            "pageCount": 0,
            "documentUUID": doc_uuid,
            "transcription": {"routes": [WHISPER_ROUTE], "source": "self"},
        }
        jpegs_inline_sha_to_idx.setdefault(row["sha256"], register_entry(entry, rel, derived, reasons))

    for row in sorted(jpegs_misc, key=lambda r: r["relativePath"]):
        rel = row["relativePath"]
        if row["sha256"] in ap_inline_sha_to_idx:
            record_duplicate(row, ap_inline_sha_to_idx[row["sha256"]], "duplicate-of-ap-misc")
            continue
        if row["sha256"] in jpegs_inline_sha_to_idx:
            record_duplicate(row, jpegs_inline_sha_to_idx[row["sha256"]], "duplicate-of-jpegs-misc")
            continue
        target_rel, _ = jpegs_target_rel(rel)
        doc_uuid = deterministic_doc_uuid(JPEGS_TREE, rel)
        derived, reasons = sanitize_relative_path(target_rel, force_pdf_ext=False, prefix_dir=NEW_CONVERSIONS_DIR)
        entry = {
            "sourceTree": JPEGS_TREE,
            "sourceGroup": "jpegs-misc",
            "action": "copy-misc",
            "relativePath": rel,
            "manifestPath": row["manifestPath"],
            "bytes": row["bytes"],
            "sha256": row["sha256"],
            "tags": list(row["tags"]),
            "colour": row["colour"],
            "itemType": "misc",
            "pageCount": 0,
            "documentUUID": doc_uuid,
        }
        jpegs_inline_sha_to_idx.setdefault(row["sha256"], register_entry(entry, rel, derived, reasons))

    # 8. §9.13 local Cold Storage, deduplicated by SHA-256 against everything above, into
    # New Conversions To Review/Cold Storage/.
    cold_summary: dict | None = None
    if cold_root is not None:
        cold_summary = add_cold_storage(
            cold_root, cold_tsv, entries=entries, skipped_duplicates=skipped_duplicates,
            excluded=excluded, finder_aliases=finder_aliases, ap_rel_to_idx=ap_rel_to_idx,
            register_entry=register_entry, record_duplicate=record_duplicate,
            jpegs_sort_key=jpegs_sort_key, count_pages=count_pages, workers=workers,
        )

    # §9.14: untagged new material gets frontier segmentation and unchecked model subject tags.
    for e in entries:
        if (e["action"].startswith("convert") and e.get("derivedRelativePath")
                and e["derivedRelativePath"].startswith(NEW_CONVERSIONS_DIR + "/")):
            # An owner long-run decision already segments the page.
            e["newMaterial"] = {"frontierSegmentation": "logicalRun" not in e, "subjectTagging": "model-unchecked"}

    # Build .pdf-named folder review list (§9.12)
    pdf_folders_review = []
    for folder, count in sorted(pdf_folder_counts.items()):
        leaf = Path(folder).name
        sanitized_folder, _ = sanitize_relative_path(f"{folder}/placeholder.pdf")
        derived_folder = str(Path(sanitized_folder).parent)
        pdf_folders_review.append({
            "originalFolder": folder,
            "derivedFolder": derived_folder,
            "fileCount": count,
            "workingNoteFlagged": bool(WORKING_NOTE_RE.search(leaf)),
        })

    convert_entries = [e for e in entries if e["action"] in {"convert-pdf", "convert-image"}]
    summary = {
        "schema": 2,
        "totalEntries": len(entries),
        "convertItems": len(convert_entries),
        "totalPages": sum(e["pageCount"] for e in convert_entries),
        "multiPagePDFs": sum(1 for e in convert_entries if e["pageCount"] > 1),
        "byAction": dict(Counter(e["action"] for e in entries)),
        "bySourceGroup": dict(Counter(e["sourceGroup"] for e in entries)),
        "byItemType": dict(Counter(e["itemType"] for e in entries)),
        "byPairing": dict(Counter(e.get("pairing", "none") for e in convert_entries)),
        "matchedJPEGs": len(matched_jpeg_rels),
        "skippedDuplicates": len(skipped_duplicates),
        "skippedDuplicatesByReason": dict(Counter(d["reason"] for d in skipped_duplicates)),
        "tagMerges": len(tag_merges),
        "finderAliases": len(finder_aliases),
        "excluded": len(excluded),
        "pathRenames": len(renames),
        "pdfNamedFolders": len(pdf_folders_review),
        "pdfNamedFoldersFlagged": sum(1 for f in pdf_folders_review if f["workingNoteFlagged"]),
        "phase1Linked": phase1_matched,
        "phase1BaselineTotal": len(phase1_by_rel),
        "phase1SHAMismatches": phase1_sha_mismatches,
        "sourceBytes": sum(e["bytes"] for e in entries),
        "matchedJPEGBytes": sum(e.get("jpeg", {}).get("bytes", 0) for e in entries),
        "bySourceTree": dict(Counter(e["sourceTree"] for e in entries)),
        "reocredDuplicatesDropped": len(reocred_dropped_rows),
        "reocredUniqueToNewConversions": sum(1 for e in entries if e["sourceGroup"] == "ap-reocred-unique"),
        "reocredDuplicatesKeptForPhase1": len(reocred_phase1_kept),
        "newMaterialConvertItems": sum(1 for e in entries if "newMaterial" in e),
        "longRuns": long_runs_summary,
        "coldStorage": cold_summary,
    }

    manifest = {
        "schema": 2,
        "backupRoot": str(backup_root),
        "manifestTSV": str(tsv_path),
        "phase1RootGUID": phase1_root_guid,
        "coldRoot": str(cold_root) if cold_root is not None else None,
        "coldManifestTSV": str(cold_tsv) if cold_tsv is not None else None,
        "sourceRootByTree": {
            AP_TREE: str(backup_root),
            JPEGS_TREE: str(backup_root),
            **({COLD_TREE: str(Path(cold_root).parent)} if cold_root is not None else {}),
        },
        "longRunsFile": str(long_runs_path) if long_runs_path is not None else None,
        "longRunsDecisionsFile": str(long_runs_decisions_path) if long_runs_decisions_path is not None else None,
        "summary": summary,
        "entries": entries,
        "skippedDuplicates": skipped_duplicates,
        "tagMerges": tag_merges,
        "finderAliases": finder_aliases,
        "excluded": excluded,
        "pdfFoldersReview": pdf_folders_review,
    }
    path_renames = {
        "schema": 1,
        "count": len(renames),
        "renames": renames,
        "byOriginal": {
            f"{r['sourceTree']}/{r['originalRelativePath']}": {
                "derivedRelativePath": r["derivedRelativePath"],
                "documentUUID": r["documentUUID"],
                "reasons": r["reasons"],
            }
            for r in renames
        },
    }
    folders_report = {
        "schema": 1,
        "count": len(pdf_folders_review),
        "flaggedCount": sum(1 for f in pdf_folders_review if f["workingNoteFlagged"]),
        "folders": pdf_folders_review,
    }
    return manifest, path_renames, folders_report


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--backup-root", type=Path, default=DEFAULT_BACKUP_ROOT)
    cli.add_argument("--manifest-tsv", type=Path, default=DEFAULT_MANIFEST_TSV)
    cli.add_argument("--phase1-baseline", type=Path, default=DEFAULT_PHASE1_BASELINE)
    cli.add_argument("--state", type=Path, default=DEFAULT_STATE)
    cli.add_argument("--verify", action="store_true", help="Verify all files on disk against manifest TSV first")
    cli.add_argument("--skip-page-counts", action="store_true", help="Skip PyMuPDF page counting (fast dry-run)")
    cli.add_argument("--workers", type=int, default=8)
    cli.add_argument("--cold-root", type=Path, default=DEFAULT_COLD_ROOT)
    cli.add_argument("--cold-tsv", type=Path, default=None,
                     help="Cold Storage hash manifest (default: STATE/cold-storage-manifest.tsv from cold_storage_manifest.py)")
    cli.add_argument("--skip-cold", action="store_true", help="Leave Cold Storage out (dry runs only)")
    cli.add_argument("--long-runs", type=Path, default=DEFAULT_LONG_RUNS)
    cli.add_argument("--long-runs-decisions", type=Path, default=DEFAULT_LONG_RUNS_DECISIONS)
    cli.add_argument("--skip-long-runs", action="store_true", help="Leave the long-run decisions out (dry runs only)")
    args = cli.parse_args()

    os.umask(0o077)
    state = private_destination(
        args.state,
        args.backup_root / AP_TREE,
        args.backup_root / JPEGS_TREE,
        *(() if args.skip_cold else (args.cold_root,)),
    )
    state.mkdir(mode=0o700, parents=True, exist_ok=True)
    if state.stat().st_uid != os.getuid() or state.stat().st_mode & 0o077:
        raise ValueError("Phase 2 state requires a private directory (0700)")

    if args.verify:
        receipt = verify_backup_against_manifest(args.backup_root, args.manifest_tsv, workers=args.workers)
        atomic_json(state / "manifest-verify.json", receipt)
        if not receipt["ok"]:
            print(json.dumps(receipt, sort_keys=True), file=sys.stderr)
            raise SystemExit(1)

    manifest, path_renames, folders_report = build_phase2_inventory(
        args.backup_root,
        args.manifest_tsv,
        phase1_baseline_path=args.phase1_baseline,
        count_pages=not args.skip_page_counts,
        workers=args.workers,
        cold_root=None if args.skip_cold else args.cold_root,
        cold_tsv=None if args.skip_cold else (args.cold_tsv or state / "cold-storage-manifest.tsv"),
        long_runs_path=None if args.skip_long_runs else args.long_runs,
        long_runs_decisions_path=None if args.skip_long_runs else args.long_runs_decisions,
    )
    atomic_json(state / "phase2-manifest.json", manifest)
    atomic_json(state / "path-renames.json", path_renames)
    atomic_json(state / "pdf-folders-review.json", folders_report)
    atomic_json(state / "phase2-summary.json", manifest["summary"])
    print(json.dumps(manifest["summary"], sort_keys=True, indent=2))


if __name__ == "__main__":
    main()
