#!/usr/bin/env python3
"""Audited dataset pipeline for W52.proc-note-link-vlm-localize (LoRA-v2).

Provides an importable library and CLI for:
  - Strict split & privacy hygiene against `.maintenance/zotero-note-link-w52-v2-splits.json`
    and all reserved holdouts via `note_link_split.reserved_identities()`.
  - Native 300-DPI 2D tile strip rendering (`render-strips`) via `note_link_strip capture-pages`
    and `note_link_strip crop`, plus translation-equivariance shifted strip generation
    (`render_shifted_strips`).
  - Dual-teacher labeling (`label-strips`) using teacher-only pixel ruler copies,
    bounded-parallel `$0` subscription CLIs (`agy` Gemini 4 Neon Medium + `codex` GPT-6.2 Astra),
    resumable raw caches, strict dual-teacher consensus + 3-way hard-negative consensus +
    adaptive Otsu ink tightening (`note_link_vlm_common.verify_and_tighten_ink_box`), and
    visual inspection contact sheets (`render_audit_contact_sheet`).
  - Frozen Colab pack assembly & round-trip verification (`build-pack`) for
    `zero_shot_probe`, `dry_run_overfit`, and `train_full`.

Privacy & corpus rules:
  - Never reads ABBYY text.
  - Never opens or touches any reserved/holdout/fresh-test PDF.
  - Never writes book titles, Zotero bibliographic metadata, or private text into strip
    JSONL rows, split manifests, or tracked repo files.
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor, as_completed
import hashlib
import json
import math
import os
from pathlib import Path
import random
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
from typing import Any, Callable, Iterable, Sequence

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
COLAB_DIR = HERE / "colab"
REPO = HERE.parents[2]
for _p in (str(HERE), str(COLAB_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import note_link_split as nls
import note_link_strip_compare as strip_compare
import note_link_vlm_common as common
import note_link_vlm_v2_train as v2_train
import run_pack_remote as pack_remote


# ---------------------------------------------------------------------------
# Canonical constants
# ---------------------------------------------------------------------------

DEFAULT_SPLITS_FILENAME = "zotero-note-link-w52-v2-splits.json"
DEFAULT_FRESH_TEST_FILENAME = "zotero-note-link-w52-fresh-test.json"
DEFAULT_CACHE_ROOT = (
    Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-vlm-localize/v2-data"
)
DEFAULT_ZOTERO_ROOT = Path.home() / "Zotero"
DEFAULT_ZOTERO_STORAGE = DEFAULT_ZOTERO_ROOT / "storage"
DEFAULT_ZOTERO_DB = DEFAULT_ZOTERO_ROOT / "zotero.sqlite"

# Optional caller/manifest-supplied W49 diagnostic development keys (never hardcoded in Git).
W49_DIAGNOSTIC_KEYS: tuple[str, ...] = ()

# 450k px with factor=32 guarantees 1:1 native 300 DPI without downscaling on both
# Qwen2.5 (factor=28, max_pixels=500,192) and Qwen3/3.5 (factor=32, max_pixels=500,192).
DEFAULT_MAX_TILE_PX = 450_000
DEFAULT_TILE_FACTOR = 32
DEFAULT_DHASH_THRESHOLD = 6

AGY_BIN = "/opt/homebrew/bin/agy"
CODEX_BIN = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
TEACHER_AGY_MODEL = "gemini-4-neon-medium"
TEACHER_CODEX_MODEL = "gpt-6.2-astra"
STRIPPED_API_ENV_VARS: tuple[str, ...] = (
    "OPENAI_API_KEY",
    "ANTHROPIC_API_KEY",
    "GEMINI_API_KEY",
    "GOOGLE_API_KEY",
)

PRIVATE_METADATA_FIELDS: frozenset[str] = frozenset(
    {
        "title",
        "parent_title",
        "normalized_work_title",
        "normalized_parent_title",
        "doi",
        "isbn",
        "family_review",
        "pdf_path",
        "source_pdf",
    }
)

# Exact pinned 40-char Hugging Face commit SHAs for Gate-0 zero-shot probe.
PROBE_MODELS: list[dict[str, Any]] = [
    {
        "key": "qwen25_3b",
        "model_id": "Qwen/Qwen2.5-VL-3B-Instruct",
        "revision": "66285546d2b821cf421d4f5eb2576359d3770cd3",
        "coord_mode": "qwen25_abs",
        "patch_size": 14,
        "min_pixels": common.V2_MIN_PIXELS,
        "max_pixels": common.V2_MAX_PIXELS,
        "enable_thinking": False,
    },
    {
        "key": "qwen3_vl_4b",
        "model_id": "Qwen/Qwen3-VL-4B-Instruct",
        "revision": "ebb281ec70b05090aa6165b016eac8ec08e71b17",
        "coord_mode": "qwen3_norm1000",
        "patch_size": 16,
        "min_pixels": common.V2_MIN_PIXELS,
        "max_pixels": common.V2_MAX_PIXELS,
        "enable_thinking": False,
    },
    {
        "key": "qwen35_4b",
        "model_id": "Qwen/Qwen3.5-4B",
        "revision": "851bf6e806efd8d0a36b00ddf55e13ccb7b8cd0a",
        "coord_mode": "qwen3_norm1000",
        "patch_size": 16,
        "min_pixels": common.V2_MIN_PIXELS,
        "max_pixels": common.V2_MAX_PIXELS,
        "enable_thinking": False,
    },
]

_MODEL_PRESETS: dict[str, dict[str, Any]] = {
    spec["key"]: dict(spec) for spec in PROBE_MODELS
}

_FENCE_RE = re.compile(r"```(?:json)?[ \t]*(?:\r?\n)?(.*?)(?:\r?\n)?```", re.DOTALL)


# ---------------------------------------------------------------------------
# Low-level file & hashing helpers
# ---------------------------------------------------------------------------

def file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def decoded_rgb_sha256(path: Path) -> str:
    img = common.load_image_rgb(path)
    h = hashlib.sha256()
    h.update(f"{img.width}x{img.height}:".encode("ascii"))
    h.update(img.tobytes())
    return h.hexdigest()


def write_json_atomic(path: Path, payload: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
    tmp = Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(json.dumps(payload, indent=2, ensure_ascii=False) + "\n")
        os.replace(tmp, path)
    except Exception:
        tmp.unlink(missing_ok=True)
        raise


def write_jsonl_atomic(path: Path, rows: Sequence[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
    tmp = Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            for row in rows:
                fh.write(json.dumps(row, ensure_ascii=False) + "\n")
        os.replace(tmp, path)
    except Exception:
        tmp.unlink(missing_ok=True)
        raise


def load_jsonl(path: Path) -> list[dict[str, Any]]:
    return [json.loads(ln) for ln in path.read_text(encoding="utf-8").splitlines() if ln.strip()]


def sanitize_row_privacy(row: dict[str, Any]) -> dict[str, Any]:
    """Return a shallow copy stripped of any bibliographic/private metadata keys."""
    return {k: v for k, v in row.items() if k not in PRIVATE_METADATA_FIELDS}


def default_maintenance_dir() -> Path:
    """Locate `.maintenance/` in this checkout or its primary git repository root."""
    local = REPO / ".maintenance"
    if local.is_dir():
        return local
    try:
        proc = subprocess.run(
            ["git", "-C", str(REPO), "rev-parse", "--git-common-dir"],
            capture_output=True,
            text=True,
            check=True,
        )
        common_git = Path(proc.stdout.strip())
        if not common_git.is_absolute():
            common_git = (REPO / common_git).resolve()
        primary_maint = common_git.parent / ".maintenance"
        if primary_maint.is_dir():
            return primary_maint
    except Exception:
        pass
    return local


# ---------------------------------------------------------------------------
# Coordinate geometry helpers (crop pixels <-> PDF points)
# ---------------------------------------------------------------------------

def _from_local(box: Sequence[float], frame: Sequence[float]) -> list[float]:
    fx0, fy0, fx1, fy1 = float(frame[0]), float(frame[1]), float(frame[2]), float(frame[3])
    fw, fh = fx1 - fx0, fy1 - fy0
    return [
        fx0 + float(box[0]) * fw,
        fy0 + float(box[1]) * fh,
        fx0 + float(box[2]) * fw,
        fy0 + float(box[3]) * fh,
    ]


def _to_local(box: Sequence[float], frame: Sequence[float]) -> list[float]:
    fx0, fy0, fx1, fy1 = float(frame[0]), float(frame[1]), float(frame[2]), float(frame[3])
    fw, fh = fx1 - fx0, fy1 - fy0
    if fw <= 0 or fh <= 0:
        raise ValueError(f"Invalid frame: {frame!r}")
    return [
        (float(box[0]) - fx0) / fw,
        (float(box[1]) - fy0) / fh,
        (float(box[2]) - fx0) / fw,
        (float(box[3]) - fy0) / fh,
    ]


def apply_affine(box: Sequence[float], t: Sequence[float]) -> list[float]:
    """Transform an axis-aligned box [x0,y0,x1,y1] through affine [a,b,c,d,tx,ty]."""
    if len(t) != 6 or not all(math.isfinite(float(v)) for v in t):
        raise ValueError(f"Invalid affine transform: {t!r}")
    a, b, c, d, tx, ty = [float(v) for v in t]
    corners = [
        (a * x + c * y + tx, b * x + d * y + ty)
        for x in (float(box[0]), float(box[2]))
        for y in (float(box[1]), float(box[3]))
    ]
    xs = [p[0] for p in corners]
    ys = [p[1] for p in corners]
    return [min(xs), min(ys), max(xs), max(ys)]


def invert_affine(t: Sequence[float]) -> list[float]:
    """Return exact inverse of 2D affine transform [a,b,c,d,tx,ty]."""
    if len(t) != 6 or not all(math.isfinite(float(v)) for v in t):
        raise ValueError(f"Invalid affine transform: {t!r}")
    a, b, c, d, tx, ty = [float(v) for v in t]
    det = a * d - b * c
    if abs(det) <= 1e-12:
        raise ValueError(f"Singular affine transform (det={det}): {t!r}")
    ia = d / det
    ib = -b / det
    ic = -c / det
    id_ = a / det
    itx = -(ia * tx + ic * ty)
    ity = -(ib * tx + id_ * ty)
    return [ia, ib, ic, id_, itx, ity]


def crop_px_to_pdf(
    crop_box_px: Sequence[float],
    crop_bounds: list[int] | dict[str, Any],
    scan_size: tuple[int, int] | Sequence[int],
    frame: Sequence[float],
    to_pdf: Sequence[float],
) -> list[float]:
    """Convert crop-local pixel xyxy [x0,y0,x1,y1] to PDF-point xyxy."""
    x0, y0, x1, y1 = [float(v) for v in crop_box_px]
    if not all(math.isfinite(v) for v in (x0, y0, x1, y1)) or x1 <= x0 or y1 <= y0:
        raise ValueError(f"Invalid crop_box_px: {crop_box_px!r}")
    cx0, cy0, _cx1, _cy1 = [float(v) for v in common.parse_crop_bounds(crop_bounds)]
    sw, sh = float(scan_size[0]), float(scan_size[1])
    if sw <= 0 or sh <= 0:
        raise ValueError(f"Invalid scan_size: {scan_size!r}")
    scan_norm = [
        (cx0 + x0) / sw,
        (cy0 + y0) / sh,
        (cx0 + x1) / sw,
        (cy0 + y1) / sh,
    ]
    ev_box = _from_local(scan_norm, frame)
    return apply_affine(ev_box, to_pdf)


def pdf_to_crop_px(
    pdf_box: Sequence[float],
    crop_bounds: list[int] | dict[str, Any],
    scan_size: tuple[int, int] | Sequence[int],
    frame: Sequence[float],
    to_pdf: Sequence[float],
) -> list[float]:
    """Exact inverse of `crop_px_to_pdf`: map PDF-point xyxy to crop-local pixel xyxy."""
    px0, py0, px1, py1 = [float(v) for v in pdf_box]
    if not all(math.isfinite(v) for v in (px0, py0, px1, py1)) or px1 <= px0 or py1 <= py0:
        raise ValueError(f"Invalid pdf_box: {pdf_box!r}")
    inv = invert_affine(to_pdf)
    ev_box = apply_affine([px0, py0, px1, py1], inv)
    scan_norm = _to_local(ev_box, frame)
    cx0, cy0, _cx1, _cy1 = [float(v) for v in common.parse_crop_bounds(crop_bounds)]
    sw, sh = float(scan_size[0]), float(scan_size[1])
    if sw <= 0 or sh <= 0:
        raise ValueError(f"Invalid scan_size: {scan_size!r}")
    return [
        scan_norm[0] * sw - cx0,
        scan_norm[1] * sh - cy0,
        scan_norm[2] * sw - cx0,
        scan_norm[3] * sh - cy0,
    ]


def pdf_reading_dims_pt(
    crop_box_px: Sequence[float],
    scan_size: tuple[int, int] | Sequence[int],
    frame: Sequence[float],
    to_pdf: Sequence[float],
) -> tuple[float, float]:
    """Reading-orientation (width_pt, height_pt) of a crop-pixel box in PDF points (rotation-safe)."""
    x0, y0, x1, y1 = [float(v) for v in crop_box_px]
    sw, sh = float(scan_size[0]), float(scan_size[1])
    fw = float(frame[2]) - float(frame[0])
    fh = float(frame[3]) - float(frame[1])
    page_w_pt = math.hypot(float(to_pdf[0]), float(to_pdf[1]))
    page_h_pt = math.hypot(float(to_pdf[2]), float(to_pdf[3]))
    w_pt = ((x1 - x0) / sw) * fw * page_w_pt
    h_pt = ((y1 - y0) / sh) * fh * page_h_pt
    return float(w_pt), float(h_pt)


def vision_markers_to_crop_px(
    vision_markers: Sequence[dict[str, Any]],
    crop_size: tuple[int, int],
) -> list[dict[str, Any]]:
    """Convert StripResult Vision markers (normalized [0,1] RectIn) into crop-pixel markers."""
    cw, ch = float(crop_size[0]), float(crop_size[1])
    if cw <= 0 or ch <= 0:
        raise ValueError(f"Invalid crop_size: {crop_size!r}")
    out: list[dict[str, Any]] = []
    for m in vision_markers:
        norm = common.normalize_label(str(m.get("label", "")))
        if norm is None:
            continue
        raw_box = m.get("box")
        if raw_box is None:
            raw_box = m.get("bbox_2d")
        if isinstance(raw_box, dict):
            x0 = float(raw_box["x"]) * cw
            y0 = float(raw_box["y"]) * ch
            x1 = (float(raw_box["x"]) + float(raw_box["w"])) * cw
            y1 = (float(raw_box["y"]) + float(raw_box["h"])) * ch
        elif isinstance(raw_box, (list, tuple)) and len(raw_box) == 4:
            x0, y0, x1, y1 = [float(v) for v in raw_box]
            if max(abs(x0), abs(y0), abs(x1), abs(y1)) <= 1.0001:
                x0, y0, x1, y1 = x0 * cw, y0 * ch, x1 * cw, y1 * ch
        else:
            continue
        x0 = max(0.0, min(cw, x0))
        y0 = max(0.0, min(ch, y0))
        x1 = max(0.0, min(cw, x1))
        y1 = max(0.0, min(ch, y1))
        if x1 <= x0 or y1 <= y0:
            continue
        out.append({"bbox_2d": [round(x0, 2), round(y0, 2), round(x1, 2), round(y1, 2)], "label": norm})
    return common.sort_markers_canonical(out)


# ---------------------------------------------------------------------------
# Split & privacy hygiene (hard-refusing any holdout / cross-split overlap)
# ---------------------------------------------------------------------------

def _validate_work_identity(row: dict[str, Any], *, expected_splits: tuple[str, ...], role_label: str) -> None:
    if not isinstance(row, dict):
        raise ValueError(f"{role_label} entry must be a JSON object")
    key = row.get("attachment_key")
    if not isinstance(key, str) or not key.strip():
        raise ValueError(f"{role_label} entry missing attachment_key")
    split = row.get("split")
    if split not in expected_splits:
        raise ValueError(
            f"{role_label} work {key!r} has split={split!r}, expected one of {expected_splits}"
        )
    if not str(row.get("family_review", "")).strip():
        raise ValueError(f"{role_label} work {key!r} lacks non-empty family_review")
    if not str(row.get("title", "")).strip():
        raise ValueError(f"{role_label} work {key!r} lacks bibliographic title for identity check")
    sha = str(row.get("sha256", "")).strip().lower()
    if not re.fullmatch(r"[a-f0-9]{64}", sha):
        raise ValueError(f"{role_label} work {key!r} has invalid sha256")


def load_and_verify_v2_splits(
    maintenance_dir: Path | None = None,
    *,
    splits_path: Path | None = None,
    library: Any | None = None,
    zotero_db: Path | None = None,
    require_fresh_test: bool = True,
    diagnostic_keys: Iterable[str] = W49_DIAGNOSTIC_KEYS,
) -> dict[str, Any]:
    """Load V2 train/val splits and hard-refuse any overlap with reserved holdouts or each other."""
    maint = Path(maintenance_dir) if maintenance_dir is not None else default_maintenance_dir()
    if not maint.is_dir():
        raise FileNotFoundError(f"Maintenance directory does not exist: {maint}")

    sp = Path(splits_path) if splits_path is not None else (maint / DEFAULT_SPLITS_FILENAME)
    if not sp.is_file():
        raise FileNotFoundError(f"Missing V2 splits file: {sp}")
    splits_doc = json.loads(sp.read_text(encoding="utf-8"))
    if not isinstance(splits_doc, dict):
        raise ValueError(f"V2 splits file must be a JSON object: {sp}")
    if not diagnostic_keys and isinstance(splits_doc.get("diagnostic_keys"), list):
        diagnostic_keys = [str(k) for k in splits_doc["diagnostic_keys"] if str(k).strip()]

    fresh_name = str(splits_doc.get("fresh_test_file") or DEFAULT_FRESH_TEST_FILENAME)
    fresh_path = maint / fresh_name
    if require_fresh_test:
        if not fresh_path.is_file():
            raise FileNotFoundError(
                f"Sealed fresh test inventory missing (refusing to skip fresh-test check): {fresh_path}"
            )
        expected_fresh_sha = splits_doc.get("fresh_test_sha256")
        if expected_fresh_sha:
            actual_fresh_sha = file_sha256(fresh_path)
            if actual_fresh_sha.lower() != str(expected_fresh_sha).lower():
                raise ValueError(
                    f"Fresh test inventory sha256 mismatch: {actual_fresh_sha} != {expected_fresh_sha}"
                )

    if library is None:
        db_path = Path(zotero_db) if zotero_db is not None else DEFAULT_ZOTERO_DB
        if not db_path.is_file():
            raise FileNotFoundError(f"Zotero catalog not found for reserved_identities check: {db_path}")
        library = nls.Library(db_path)

    # Canonical reserved identity set covering printed-note holdouts, citation holdouts,
    # AND optional sealed w52 fresh test (metadata-only; never opens reserved PDFs).
    reserved = nls.reserved_identities(maint, library)

    # Collect anonymous reserved/fresh keys for split_manifest construction (metadata-only).
    sealed_fresh_keys: set[str] = set()
    if fresh_path.is_file():
        for item in json.loads(fresh_path.read_text(encoding="utf-8")).get("titles", []):
            if item.get("attachment_key"):
                sealed_fresh_keys.add(str(item["attachment_key"]))
                reserved.update(nls.identities(item))

    reserved_holdout_keys: set[str] = set()
    for name in nls.HOLDOUTS:
        hp = maint / name
        if hp.is_file():
            for item in json.loads(hp.read_text(encoding="utf-8")).get("titles", []):
                if item.get("attachment_key"):
                    reserved_holdout_keys.add(str(item["attachment_key"]))

    train_works = splits_doc.get("train_works")
    val_works = splits_doc.get("val_works")
    if not isinstance(train_works, list) or not train_works:
        raise ValueError(f"V2 splits file missing non-empty train_works: {sp}")
    if not isinstance(val_works, list) or not val_works:
        raise ValueError(f"V2 splits file missing non-empty val_works: {sp}")

    diag_set = {str(k).strip() for k in diagnostic_keys if str(k).strip()}

    def _screen_split(
        works: list[dict[str, Any]], *, expected_splits: tuple[str, ...], role_label: str
    ) -> tuple[set[tuple[str, str]], set[str]]:
        seen_keys: set[str] = set()
        seen_shas: set[str] = set()
        split_ids: set[tuple[str, str]] = set()
        for row in works:
            _validate_work_identity(row, expected_splits=expected_splits, role_label=role_label)
            key = str(row["attachment_key"])
            sha = str(row["sha256"]).lower()
            if key in seen_keys:
                raise ValueError(f"Duplicate attachment_key {key!r} inside {role_label}")
            if sha in seen_shas:
                raise ValueError(f"Duplicate sha256 inside {role_label} (key={key!r})")
            seen_keys.add(key)
            seen_shas.add(sha)

            if key in diag_set:
                raise ValueError(f"{role_label} work {key!r} overlaps W49 diagnostic set")

            row_ids = nls.identities(row)
            # Also screen live catalog identities when present in library (catches aliases/renamed titles).
            if hasattr(library, "attachments") and key in library.attachments:
                _, current = library.resolve(key)
                row_ids = row_ids | nls.identities(current)

            overlap_reserved = reserved & row_ids
            if overlap_reserved:
                fields = ", ".join(sorted({f for f, _ in overlap_reserved}))
                raise ValueError(
                    f"{role_label} work {key!r} overlaps a reserved holdout / sealed fresh test work ({fields})"
                )
            split_ids.update(row_ids)
        return split_ids, seen_keys

    train_ids, train_keys = _screen_split(train_works, expected_splits=("train",), role_label="train_works")
    val_ids, val_keys = _screen_split(val_works, expected_splits=("val", "validation"), role_label="val_works")

    cross = train_ids & val_ids
    if cross:
        fields = ", ".join(sorted({f for f, _ in cross}))
        raise ValueError(f"Overlap detected between train_works and val_works ({fields})")

    return {
        "splits_path": str(sp),
        "train_works": train_works,
        "val_works": val_works,
        "train_keys": sorted(train_keys),
        "val_keys": sorted(val_keys),
        "diagnostic_keys": sorted(diag_set),
        "sealed_fresh_test_keys": sorted(sealed_fresh_keys),
        "reserved_holdout_keys": sorted(reserved_holdout_keys - sealed_fresh_keys - diag_set),
        "reserved_identities": reserved,
    }


def resolve_work_pdf(
    work_row: dict[str, Any],
    *,
    zotero_storage: Path | None = None,
    verify_sha256: bool = True,
) -> Path:
    """Resolve a verified work's PDF from Zotero storage (`~/Zotero/storage/<key>/*.pdf`)."""
    storage = Path(zotero_storage) if zotero_storage is not None else DEFAULT_ZOTERO_STORAGE
    key = str(work_row["attachment_key"]).strip()
    if not key or "/" in key or "\\" in key or key in (".", ".."):
        raise ValueError(f"Unsafe attachment_key: {key!r}")
    key_dir = storage / key
    if not key_dir.is_dir():
        raise FileNotFoundError(f"Missing Zotero storage folder for attachment {key!r}: {key_dir}")
    pdfs = sorted(p for p in key_dir.iterdir() if p.is_file() and p.suffix.lower() == ".pdf")
    if not pdfs:
        raise FileNotFoundError(f"No PDF found in Zotero storage for attachment {key!r}: {key_dir}")

    expected_sha = str(work_row.get("sha256") or "").strip().lower()
    if len(pdfs) == 1:
        chosen = pdfs[0]
        if verify_sha256 and expected_sha:
            actual_sha = nls.digest(chosen).lower()
            if actual_sha != expected_sha:
                raise ValueError(
                    f"PDF sha256 mismatch for {key!r}: got {actual_sha}, expected {expected_sha}"
                )
        return chosen

    if expected_sha:
        matches = [p for p in pdfs if nls.digest(p).lower() == expected_sha]
        if len(matches) == 1:
            return matches[0]
        raise ValueError(
            f"Multiple PDFs in Zotero storage for {key!r} and {len(matches)} matched expected sha256"
        )
    raise ValueError(f"Ambiguous multiple PDFs in Zotero storage for {key!r}: {[p.name for p in pdfs]}")


# ---------------------------------------------------------------------------
# Strip rendering & shifted translation-equivariance generation
# ---------------------------------------------------------------------------

def pdf_page_count(pdf_path: Path) -> int:
    """Read physical PDF page count via `pdfinfo` (trailer-only; never reads ABBYY text)."""
    proc = subprocess.run(["pdfinfo", str(pdf_path)], capture_output=True, text=True, check=True)
    for ln in proc.stdout.splitlines():
        if ln.startswith("Pages:"):
            return int(ln.split(":", 1)[1].strip())
    raise RuntimeError(f"Could not determine page count via pdfinfo for {pdf_path}")


def sample_interior_pages(
    total_pages: int,
    count: int,
    *,
    seed: int = 42,
    note_style: str = "",
) -> list[int]:
    """Deterministically sample 0-based interior body page indices, skipping front/backmatter."""
    if total_pages <= 0 or count <= 0:
        return []
    if total_pages <= count:
        return list(range(total_pages))

    if total_pages <= 12:
        lo = 1 if total_pages >= 4 else 0
        hi = total_pages - 2 if total_pages >= 5 else total_pages - 1
    else:
        front_frac = 0.08 if total_pages >= 40 else 0.10
        back_frac = 0.25 if note_style in ("backmatter_endnotes", "mixed_notes") else 0.12
        lo = max(2, int(round(total_pages * front_frac)))
        hi = min(total_pages - 2, total_pages - 1 - max(2, int(round(total_pages * back_frac))))
        if hi - lo + 1 < count:
            lo = 1
            hi = total_pages - 2

    span = hi - lo
    if count == 1:
        return [lo + span // 2]

    rng = random.Random(seed)
    step = span / float(count)
    chosen: list[int] = []
    used: set[int] = set()
    for i in range(count):
        bucket_lo = lo + int(math.floor(i * step))
        bucket_hi = lo + int(math.floor((i + 1) * step)) - 1
        bucket_hi = max(bucket_lo, min(hi, bucket_hi))
        cand = rng.randint(bucket_lo, bucket_hi)
        if cand in used:
            for offset in range(1, span + 1):
                if cand + offset <= hi and (cand + offset) not in used:
                    cand = cand + offset
                    break
                if cand - offset >= lo and (cand - offset) not in used:
                    cand = cand - offset
                    break
        used.add(cand)
        chosen.append(cand)
    return sorted(chosen)


def select_works(
    works: Sequence[dict[str, Any]],
    *,
    work_keys: Sequence[str] | None = None,
    stratum_quotas: dict[str, int] | None = None,
    max_works: int | None = None,
    seed: int = 42,
) -> list[dict[str, Any]]:
    """Select works by explicit keys, stratum quotas (note_style or layout), or stratified cap."""
    by_key = {str(w["attachment_key"]): w for w in works}
    if work_keys:
        out: list[dict[str, Any]] = []
        seen: set[str] = set()
        for raw_k in work_keys:
            k = str(raw_k).strip()
            if not k or k in seen:
                continue
            if k not in by_key:
                raise ValueError(f"Requested work_key {k!r} not found in verified split works")
            seen.add(k)
            out.append(by_key[k])
        return out

    if stratum_quotas:
        rng = random.Random(seed)
        selected: list[dict[str, Any]] = []
        selected_keys: set[str] = set()
        for stratum, quota in stratum_quotas.items():
            q = int(quota)
            if q <= 0:
                continue
            pool = [
                w
                for w in works
                if str(w["attachment_key"]) not in selected_keys
                and (w.get("note_style") == stratum or w.get("layout") == stratum)
            ]
            pool_sorted = sorted(pool, key=lambda w: str(w["attachment_key"]))
            rng.shuffle(pool_sorted)
            for w in pool_sorted[:q]:
                selected.append(w)
                selected_keys.add(str(w["attachment_key"]))
        return selected

    ordered = sorted(works, key=lambda w: str(w["attachment_key"]))
    if max_works is None or max_works >= len(ordered):
        return ordered

    # Round-robin stratified selection across (note_style, layout) buckets.
    buckets: dict[tuple[str, str], list[dict[str, Any]]] = defaultdict(list)
    for w in ordered:
        buckets[(str(w.get("note_style", "")), str(w.get("layout", "")))].append(w)
    rng = random.Random(seed)
    for b in buckets.values():
        rng.shuffle(b)
    selected = []
    bucket_keys = sorted(buckets.keys())
    while len(selected) < max_works:
        progressed = False
        for bk in bucket_keys:
            if buckets[bk] and len(selected) < max_works:
                selected.append(buckets[bk].pop(0))
                progressed = True
        if not progressed:
            break
    return selected


def _scan_size_from_transform(transform: Sequence[float], *, dpi: float = 300.0) -> tuple[int, int]:
    """Compute exact 300-DPI scan (width, height) matching `note_link_strip_driver.swift`."""
    page_w_pt = math.hypot(float(transform[0]), float(transform[1]))
    page_h_pt = math.hypot(float(transform[2]), float(transform[3]))
    scale = float(dpi) / 72.0
    return max(1, int(round(page_w_pt * scale))), max(1, int(round(page_h_pt * scale)))


def _select_page_tiles(
    tiles: list[dict[str, Any]],
    page_ev: dict[str, Any],
    *,
    max_strips_per_page: int | None = None,
    note_style: str = "",
    seed: int = 42,
) -> list[dict[str, Any]]:
    """Optionally subsample planned 2D tiles on a page, preserving marker-bearing and control mix."""
    if not tiles or max_strips_per_page is None or len(tiles) <= max_strips_per_page:
        return list(tiles)

    markers = page_ev.get("markers", [])
    marker_centers: list[tuple[float, float]] = []
    for m in markers:
        b = m.get("box")
        if isinstance(b, dict):
            marker_centers.append((float(b["x"]) + 0.5 * float(b["w"]), float(b["y"]) + 0.5 * float(b["h"])))
        elif isinstance(b, (list, tuple)) and len(b) == 4:
            marker_centers.append((0.5 * (float(b[0]) + float(b[2])), 0.5 * (float(b[1]) + float(b[3]))))

    pos_tiles: list[dict[str, Any]] = []
    neg_tiles: list[dict[str, Any]] = []
    for t in tiles:
        bx0, by0, bx1, by1 = t["box"]
        has_m = any(bx0 <= cx <= bx1 and by0 <= cy <= by1 for cx, cy in marker_centers)
        if has_m:
            pos_tiles.append(t)
        else:
            neg_tiles.append(t)

    rng = random.Random(seed)
    if note_style == "no_notes_control" or not pos_tiles:
        pool = list(tiles)
        rng.shuffle(pool)
        return sorted(pool[:max_strips_per_page], key=lambda t: t["tile_id"])

    rng.shuffle(pos_tiles)
    rng.shuffle(neg_tiles)
    keep_neg = 1 if (max_strips_per_page >= 3 and neg_tiles) else 0
    keep_pos = min(len(pos_tiles), max_strips_per_page - keep_neg)
    chosen = pos_tiles[:keep_pos] + neg_tiles[: max_strips_per_page - keep_pos]
    return sorted(chosen, key=lambda t: t["tile_id"])


def render_strips_for_works(
    works: Sequence[dict[str, Any]],
    *,
    split: str,
    out_dir: Path,
    pages_per_work: int = 4,
    max_strips_per_page: int | None = None,
    max_tile_px: int = DEFAULT_MAX_TILE_PX,
    tile_factor: int = DEFAULT_TILE_FACTOR,
    zotero_storage: Path | None = None,
    strip_bin: Path | None = None,
    seed: int = 42,
    verify_sha256: bool = True,
    pdf_map: dict[str, Path] | None = None,
    page_counter: Callable[[Path], int] | None = None,
    strip_runner: Callable[..., Any] | None = None,
) -> list[dict[str, Any]]:
    """Render native 300-DPI 2D tile strips for verified works via `capture-pages` + `crop`."""
    if split not in ("train", "val"):
        raise ValueError(f"split must be 'train' or 'val', got {split!r}")
    out_dir = Path(out_dir)
    images_dir = out_dir / "images"
    images_dir.mkdir(parents=True, exist_ok=True)

    runner = strip_runner or strip_compare.run_strip
    counter = page_counter or pdf_page_count
    if strip_bin is None and strip_runner is None:
        strip_bin = strip_compare.build_strip_bin(out_dir / "_strip_bin_cache")

    rows: list[dict[str, Any]] = []
    for w_idx, work in enumerate(works):
        work_key = str(work["attachment_key"])
        note_style = str(work.get("note_style", ""))
        layout = str(work.get("layout", ""))
        pdf = pdf_map[work_key] if (pdf_map and work_key in pdf_map) else resolve_work_pdf(
            work, zotero_storage=zotero_storage, verify_sha256=verify_sha256
        )

        total_pages = int(work["pdf_pages"]) if work.get("pdf_pages") else int(counter(pdf))
        sampled_pages = sample_interior_pages(
            total_pages, pages_per_work, seed=seed + w_idx * 97, note_style=note_style
        )
        if not sampled_pages:
            continue

        with tempfile.TemporaryDirectory(prefix=f"v2-strip-{work_key}-") as tmp_s:
            tmp = Path(tmp_s)
            cap = runner(strip_bin, "capture-pages", pdf, tmp / "cap", jobs=sampled_pages)
            captured_pages = cap.get("pages", [])

            crop_jobs: list[dict[str, Any]] = []
            job_meta: list[tuple[int, dict[str, Any]]] = []
            for p_ev in captured_pages:
                p_idx = int(p_ev["index"])
                t_mat = p_ev.get("transform")
                if not t_mat or len(t_mat) != 6:
                    continue
                sw_est, sh_est = _scan_size_from_transform(t_mat, dpi=300.0)
                tiles = common.plan_2d_tiles(
                    p_ev,
                    scan_size=(sw_est, sh_est),
                    frame=(0.0, 0.0, 1.0, 1.0),
                    max_tile_px=max_tile_px,
                    factor=tile_factor,
                )
                chosen_tiles = _select_page_tiles(
                    tiles,
                    p_ev,
                    max_strips_per_page=max_strips_per_page,
                    note_style=note_style,
                    seed=seed + w_idx * 1009 + p_idx,
                )
                for t_info in chosen_tiles:
                    bx0, by0, bx1, by1 = t_info["box"]
                    jid = len(crop_jobs)
                    crop_jobs.append(
                        {
                            "id": jid,
                            "page": p_idx,
                            "box": {
                                "x": float(bx0),
                                "y": float(by0),
                                "w": float(bx1 - bx0),
                                "h": float(by1 - by0),
                            },
                            "image": True,
                        }
                    )
                    job_meta.append((p_idx, t_info))

            if not crop_jobs:
                continue

            crop_dir = tmp / "crop"
            crop_results = runner(strip_bin, "crop", pdf, crop_dir, jobs=crop_jobs)
            by_id = {int(r["id"]): r for r in crop_results}

            for jid, (p_idx, t_info) in enumerate(job_meta):
                res = by_id.get(jid)
                if res is None:
                    continue
                src_png = crop_dir / f"strip-{jid}.png"
                if not src_png.is_file():
                    raise FileNotFoundError(f"note_link_strip crop did not emit {src_png}")
                to_pdf = res.get("transform")
                if not isinstance(to_pdf, list) or len(to_pdf) != 6:
                    raise ValueError(
                        f"StripResult missing 6-float transform for {work_key} p{p_idx} tile {jid}; "
                        "rebuild note_link_strip_driver.swift"
                    )

                bounds_xyxy = common.parse_crop_bounds(res["bounds"])
                scan_size = [int(res["scan_width"]), int(res["scan_height"])]
                strip_id = f"{work_key}_p{p_idx:04d}_t{int(t_info['tile_id']):02d}"
                dst_png = images_dir / f"{strip_id}.png"
                shutil.copyfile(src_png, dst_png)

                img = common.load_image_rgb(dst_png)
                if (bounds_xyxy[2] - bounds_xyxy[0]) != img.width or (bounds_xyxy[3] - bounds_xyxy[1]) != img.height:
                    raise ValueError(
                        f"Rendered strip {strip_id} image size {img.size} != crop_bounds {bounds_xyxy}"
                    )

                # Verify 1:1 native resolution headroom on both Qwen2.5 (factor=28) and Qwen3 (factor=32).
                for check_factor in (common.QWEN25_FACTOR, 32):
                    ph, pw = common.smart_resize(
                        img.height,
                        img.width,
                        factor=check_factor,
                        min_pixels=common.V2_MIN_PIXELS,
                        max_pixels=common.V2_MAX_PIXELS,
                    )
                    if pw * ph > common.V2_MAX_PIXELS:
                        raise ValueError(
                            f"Rendered strip {strip_id} ({img.width}x{img.height}) exceeds V2_MAX_PIXELS under factor={check_factor}"
                        )

                vision_crop_markers = vision_markers_to_crop_px(
                    res.get("markers", []), (img.width, img.height)
                )
                row = sanitize_row_privacy(
                    {
                        "strip_id": strip_id,
                        "work_key": work_key,
                        "key": work_key,
                        "page_index": p_idx,
                        "image_rel": f"images/{strip_id}.png",
                        "crop_bounds": bounds_xyxy,
                        "scan_size": scan_size,
                        "frame": [0.0, 0.0, 1.0, 1.0],
                        "to_pdf": [float(v) for v in to_pdf],
                        "vision_crop_markers": vision_crop_markers,
                        "image_sha256": file_sha256(dst_png),
                        "dhash": common.dhash_image(img),
                        "note_style": note_style,
                        "layout": layout,
                        "split": split,
                        "tile_id": int(t_info["tile_id"]),
                        "col_index": int(t_info.get("col_index", 0)),
                        "row_index": int(t_info.get("row_index", 0)),
                        "h_index": int(t_info.get("h_index", 0)),
                    }
                )
                rows.append(row)

    return rows


def compute_shifted_crop_bounds(
    orig_bounds: Sequence[int],
    scan_size: tuple[int, int] | Sequence[int],
    gt_scan_boxes: Sequence[Sequence[float]],
    same_page_train_bounds: Sequence[Sequence[int]],
    *,
    shift_px: tuple[int, int] = (24, 20),
    min_shift_px: int = 16,
    marker_margin_px: int = 12,
) -> list[int]:
    """Compute a shifted crop strictly inside `scan_size`, >= `min_shift_px` from all train crops on the page,
    and keeping every GT marker box inside with >= `marker_margin_px` margin on all 4 sides.
    """
    ox0, oy0, ox1, oy1 = [int(v) for v in orig_bounds]
    w, h = ox1 - ox0, oy1 - oy0
    sw, sh = int(scan_size[0]), int(scan_size[1])
    if w <= 0 or h <= 0 or sw < w or sh < h:
        raise ValueError(f"Invalid bounds {orig_bounds} for scan_size {scan_size}")
    if not gt_scan_boxes:
        raise ValueError("Shifted strip requires >= 1 positive GT marker box")

    dx0, dy0 = int(abs(shift_px[0])), int(abs(shift_px[1]))
    base_dx = max(dx0, min_shift_px)
    base_dy = max(dy0, min_shift_px)

    # Candidate shift vectors ordered from preferred (shift_px) outward.
    candidates: list[tuple[int, int]] = [
        (shift_px[0], shift_px[1]),
        (-shift_px[0], shift_px[1]),
        (shift_px[0], -shift_px[1]),
        (-shift_px[0], -shift_px[1]),
    ]
    for mult in (1.0, 1.5, 2.0, 3.0):
        mdx = int(round(base_dx * mult))
        mdy = int(round(base_dy * mult))
        candidates.extend(
            [
                (mdx, mdy),
                (-mdx, mdy),
                (mdx, -mdy),
                (-mdx, -mdy),
                (mdx, 0),
                (-mdx, 0),
                (0, mdy),
                (0, -mdy),
            ]
        )

    train_list = [list(b) for b in same_page_train_bounds] or [[ox0, oy0, ox1, oy1]]
    seen: set[tuple[int, int]] = set()
    for dx, dy in candidates:
        nx0 = max(0, min(sw - w, ox0 + int(dx)))
        ny0 = max(0, min(sh - h, oy0 + int(dy)))
        if (nx0, ny0) in seen:
            continue
        seen.add((nx0, ny0))
        nx1, ny1 = nx0 + w, ny0 + h

        nearest = min(max(abs(nx0 - tb[0]), abs(ny0 - tb[1])) for tb in train_list)
        if nearest < min_shift_px:
            continue

        all_inside = True
        for gb in gt_scan_boxes:
            gx0, gy0, gx1, gy1 = [float(v) for v in gb]
            if not (
                gx0 >= nx0 + marker_margin_px
                and gx1 <= nx1 - marker_margin_px
                and gy0 >= ny0 + marker_margin_px
                and gy1 <= ny1 - marker_margin_px
            ):
                all_inside = False
                break
        if all_inside:
            return [nx0, ny0, nx1, ny1]

    raise ValueError(
        f"Could not find a shifted crop for {orig_bounds} in {scan_size} satisfying "
        f"min_shift_px={min_shift_px} and marker_margin_px={marker_margin_px}"
    )


def render_shifted_strips(
    source_rows: Sequence[dict[str, Any]],
    pdf_map: dict[str, Path],
    strip_bin: Path | None,
    out_dir: Path,
    *,
    shift_px: tuple[int, int] = (24, 20),
    min_shift_px: int = 16,
    marker_margin_px: int = 12,
    all_train_rows: Sequence[dict[str, Any]] | None = None,
    source_pack_dir: Path | None = None,
    strip_runner: Callable[..., Any] | None = None,
    dpi: float = 300.0,
) -> list[dict[str, Any]]:
    """Re-render real shifted 300-DPI strips for translation-equivariance verification."""
    out_dir = Path(out_dir)
    images_dir = out_dir / "images"
    images_dir.mkdir(parents=True, exist_ok=True)
    runner = strip_runner or strip_compare.run_strip

    ref_rows = list(all_train_rows) if all_train_rows is not None else list(source_rows)
    train_bounds_by_page: dict[tuple[str, int], list[list[int]]] = defaultdict(list)
    train_rgb_hashes: set[str] = set()
    for tr in ref_rows:
        wk = str(tr.get("work_key") or tr.get("key"))
        pi = int(tr["page_index"])
        train_bounds_by_page[(wk, pi)].append(common.parse_crop_bounds(tr["crop_bounds"]))
        if source_pack_dir is not None and (tr.get("image_rel") or tr.get("image")):
            p = v2_train.resolve_image_path(source_pack_dir, tr)
            if p.is_file():
                train_rgb_hashes.add(decoded_rgb_sha256(p))

    shifted_rows: list[dict[str, Any]] = []
    for idx, src in enumerate(source_rows):
        src_id = v2_train.row_strip_id(src, idx)
        gt_pdf = src.get("gt_pdf_markers")
        if not isinstance(gt_pdf, list) or not gt_pdf:
            raise ValueError(f"Source row {src_id!r} must carry >= 1 positive gt_pdf_markers to shift")

        wk = str(src.get("work_key") or src.get("key"))
        if wk not in pdf_map:
            raise KeyError(f"pdf_map missing work_key {wk!r} for source row {src_id!r}")
        pdf = pdf_map[wk]
        p_idx = int(src["page_index"])

        orig_cb = common.parse_crop_bounds(src["crop_bounds"])
        sw, sh = int(src["scan_size"][0]), int(src["scan_size"][1])
        frame = [float(v) for v in (src.get("frame") or [0.0, 0.0, 1.0, 1.0])]
        orig_to_pdf = [float(v) for v in (src.get("to_pdf") or src["transform"])]

        # Convert every GT marker to full-scan pixel coordinates to check shift margin.
        gt_scan_boxes: list[list[float]] = []
        for gm in gt_pdf:
            cbox = pdf_to_crop_px(gm["bbox_2d"], orig_cb, (sw, sh), frame, orig_to_pdf)
            gt_scan_boxes.append(
                [orig_cb[0] + cbox[0], orig_cb[1] + cbox[1], orig_cb[0] + cbox[2], orig_cb[1] + cbox[3]]
            )

        page_train_bounds = train_bounds_by_page.get((wk, p_idx), [orig_cb])
        # +1 px buffer so CGRect.integral rounding in CoreGraphics still preserves >= marker_margin_px.
        planned_cb = compute_shifted_crop_bounds(
            orig_cb,
            (sw, sh),
            gt_scan_boxes,
            page_train_bounds,
            shift_px=shift_px,
            min_shift_px=min_shift_px,
            marker_margin_px=marker_margin_px + 1,
        )

        shifted_id = f"{src_id}_shift"
        with tempfile.TemporaryDirectory(prefix=f"v2-shift-{src_id}-") as tmp_s:
            crop_dir = Path(tmp_s)
            job = {
                "id": 0,
                "page": p_idx,
                "box": {
                    "x": planned_cb[0] / float(sw),
                    "y": planned_cb[1] / float(sh),
                    "w": (planned_cb[2] - planned_cb[0]) / float(sw),
                    "h": (planned_cb[3] - planned_cb[1]) / float(sh),
                },
                "image": True,
            }
            res_list = runner(strip_bin, "crop", pdf, crop_dir, jobs=[job])
            if not res_list:
                raise RuntimeError(f"note_link_strip crop returned empty result for shifted {src_id!r}")
            res = res_list[0]
            rendered_png = crop_dir / "strip-0.png"
            if not rendered_png.is_file():
                raise FileNotFoundError(f"Missing rendered shifted strip PNG: {rendered_png}")
            dst_png = images_dir / f"{shifted_id}.png"
            shutil.copyfile(rendered_png, dst_png)

        scb = common.parse_crop_bounds(res["bounds"])
        actual_sw, actual_sh = int(res["scan_width"]), int(res["scan_height"])
        actual_to_pdf = [float(v) for v in (res.get("transform") or orig_to_pdf)]

        nearest_actual = min(max(abs(scb[0] - tb[0]), abs(scb[1] - tb[1])) for tb in page_train_bounds)
        if nearest_actual < min_shift_px:
            raise ValueError(
                f"Rendered shifted crop {shifted_id!r} bounds {scb} only shifted by {nearest_actual} px "
                f"(need >= {min_shift_px} px)"
            )

        shifted_img = common.load_image_rgb(dst_png)
        if (scb[2] - scb[0]) != shifted_img.width or (scb[3] - scb[1]) != shifted_img.height:
            raise ValueError(
                f"Rendered shifted strip {shifted_id!r} image size {shifted_img.size} != crop_bounds {scb}"
            )

        shifted_rgb_sha = decoded_rgb_sha256(dst_png)
        if source_pack_dir is not None and (src.get("image_rel") or src.get("image")):
            src_png = v2_train.resolve_image_path(source_pack_dir, src)
            if src_png.is_file() and shifted_rgb_sha == decoded_rgb_sha256(src_png):
                raise ValueError(f"Shifted strip {shifted_id!r} has identical decoded RGB pixels to source {src_id!r}")
        if shifted_rgb_sha in train_rgb_hashes:
            raise ValueError(f"Shifted strip {shifted_id!r} collides with a training strip's decoded RGB pixels")

        gray = shifted_img.convert("L")
        shifted_crop_markers: list[dict[str, Any]] = []
        shifted_gt_pdf: list[dict[str, Any]] = []
        for gm in gt_pdf:
            lbl = common.normalize_label(str(gm["label"]))
            if lbl is None:
                raise ValueError(f"Invalid label in parent gt_pdf_markers: {gm!r}")
            proj = pdf_to_crop_px(gm["bbox_2d"], scb, (actual_sw, actual_sh), frame, actual_to_pdf)
            if not (
                proj[0] >= marker_margin_px
                and proj[2] <= shifted_img.width - marker_margin_px
                and proj[1] >= marker_margin_px
                and proj[3] <= shifted_img.height - marker_margin_px
            ):
                raise ValueError(
                    f"Shifted strip {shifted_id!r} projected marker {proj} violates {marker_margin_px} px margin "
                    f"inside {(shifted_img.width, shifted_img.height)}"
                )
            tight, reason = common.verify_and_tighten_ink_box(proj, gray, dpi=dpi)
            if tight is None:
                raise ValueError(
                    f"Shifted strip {shifted_id!r} ink tightening failed ({reason}) for marker {lbl!r} at {proj}"
                )
            tight_clean = [round(v, 2) for v in tight]
            tight_pdf = crop_px_to_pdf(tight_clean, scb, (actual_sw, actual_sh), frame, actual_to_pdf)
            # Sanity check: tightened marker stays anchored on the physical PDF glyph.
            orig_c = (0.5 * (gm["bbox_2d"][0] + gm["bbox_2d"][2]), 0.5 * (gm["bbox_2d"][1] + gm["bbox_2d"][3]))
            new_c = (0.5 * (tight_pdf[0] + tight_pdf[2]), 0.5 * (tight_pdf[1] + tight_pdf[3]))
            if abs(orig_c[0] - new_c[0]) > 1.8 or abs(orig_c[1] - new_c[1]) > 1.8:
                raise ValueError(
                    f"Shifted strip {shifted_id!r} tightened marker drifted from parent PDF center: {orig_c} -> {new_c}"
                )
            shifted_crop_markers.append({"bbox_2d": tight_clean, "label": lbl})
            shifted_gt_pdf.append({"bbox_2d": [round(v, 4) for v in gm["bbox_2d"]], "label": lbl})

        shifted_rows.append(
            sanitize_row_privacy(
                {
                    "strip_id": shifted_id,
                    "source_strip_id": src_id,
                    "work_key": wk,
                    "key": wk,
                    "page_index": p_idx,
                    "image_rel": f"images/{shifted_id}.png",
                    "crop_bounds": scb,
                    "scan_size": [actual_sw, actual_sh],
                    "frame": frame,
                    "to_pdf": actual_to_pdf,
                    "crop_px_markers": common.sort_markers_canonical(shifted_crop_markers),
                    "gt_pdf_markers": common.sort_markers_canonical(shifted_gt_pdf),
                    "shift_px": [scb[0] - orig_cb[0], scb[1] - orig_cb[1]],
                    "image_sha256": file_sha256(dst_png),
                    "decoded_rgb_sha256": shifted_rgb_sha,
                    "dhash": common.dhash_image(shifted_img),
                    "note_style": str(src.get("note_style", "")),
                    "layout": str(src.get("layout", "")),
                    "split": "dry_run_shifted",
                }
            )
        )

    return shifted_rows


def _box_intersects_rect(box: Sequence[float], rect: Sequence[float], pad: float = 0.0) -> bool:
    return not (
        box[2] < rect[0] - pad
        or box[0] > rect[2] + pad
        or box[3] < rect[1] - pad
        or box[1] > rect[3] + pad
    )


def generate_jittered_train_copies(
    agreed_rows: Sequence[dict[str, Any]],
    pdf_map: dict[str, Path],
    strip_bin: Path | None,
    out_dir: Path,
    *,
    copies_per_pos: int = 2,
    copies_per_neg: int = 1,
    copies_per_symbol: int | None = None,
    copies_per_multi: int | None = None,
    min_shift_px: int = 14,
    max_shift_px: int = 42,
    marker_margin_px: int = 12,
    seed: int = 42,
    source_pack_dir: Path | None = None,
    strip_runner: Callable[..., Any] | None = None,
    dpi: float = 300.0,
) -> list[dict[str, Any]]:
    """Expand verified positive & hard-negative train strips with real CoreGraphics 300-DPI jitter crops.

    Batches `note_link_strip crop` calls per PDF work, keeps all positive GT markers inside with
    >= `marker_margin_px`, rejects any crop where 300-DPI Vision spots an unexpected marker sliding
    in across the shifted border, and guarantees distinct decoded RGB pixels from source & siblings.
    """
    out_root = Path(out_dir)
    images_dir = out_root / "images"
    images_dir.mkdir(parents=True, exist_ok=True)
    runner = strip_runner or strip_compare.run_strip

    # Collect known positive scan-pixel GT boxes per (work_key, page_index) so jittered crops
    # never accidentally pull an unannotated sibling marker from the same page into view.
    page_known_gt_scan: dict[tuple[str, int], list[tuple[str, list[float]]]] = defaultdict(list)
    row_gt_scan_map: dict[str, list[list[float]]] = {}
    for idx, row in enumerate(agreed_rows):
        sid = v2_train.row_strip_id(row, idx)
        gt_pdf = row.get("gt_pdf_markers") or []
        if not gt_pdf:
            row_gt_scan_map[sid] = []
            continue
        wk = str(row.get("work_key") or row.get("key"))
        pi = int(row["page_index"])
        orig_cb = common.parse_crop_bounds(row["crop_bounds"])
        sw, sh = int(row["scan_size"][0]), int(row["scan_size"][1])
        frame = [float(v) for v in (row.get("frame") or [0.0, 0.0, 1.0, 1.0])]
        to_pdf = [float(v) for v in (row.get("to_pdf") or row["transform"])]
        sboxes: list[list[float]] = []
        for gm in gt_pdf:
            cbox = pdf_to_crop_px(gm["bbox_2d"], orig_cb, (sw, sh), frame, to_pdf)
            sbox = [orig_cb[0] + cbox[0], orig_cb[1] + cbox[1], orig_cb[0] + cbox[2], orig_cb[1] + cbox[3]]
            sboxes.append(sbox)
            page_known_gt_scan[(wk, pi)].append((sid, sbox))
        row_gt_scan_map[sid] = sboxes

    # Plan randomized shifted crops grouped by work_key so each PDF runs a single batched `crop` call.
    jobs_by_work: dict[str, list[dict[str, Any]]] = defaultdict(list)
    meta_by_work: dict[str, list[dict[str, Any]]] = defaultdict(list)
    src_rgb_hashes: dict[str, str] = {}

    for idx, row in enumerate(agreed_rows):
        sid = v2_train.row_strip_id(row, idx)
        wk = str(row.get("work_key") or row.get("key"))
        if wk not in pdf_map:
            raise KeyError(f"pdf_map missing work_key {wk!r} for strip {sid!r}")
        pi = int(row["page_index"])
        orig_cb = common.parse_crop_bounds(row["crop_bounds"])
        ox0, oy0, ox1, oy1 = orig_cb
        w, h = ox1 - ox0, oy1 - oy0
        sw, sh = int(row["scan_size"][0]), int(row["scan_size"][1])
        gt_pdf = row.get("gt_pdf_markers") or []
        is_pos = len(gt_pdf) > 0

        if is_pos:
            n_copies = int(copies_per_pos)
            has_sym = any(str(m.get("label", "")) in common.VALID_SYMBOLS for m in gt_pdf)
            if copies_per_symbol is not None and has_sym:
                n_copies = max(n_copies, int(copies_per_symbol))
            if copies_per_multi is not None and len(gt_pdf) >= 2:
                n_copies = max(n_copies, int(copies_per_multi))
        else:
            n_copies = int(copies_per_neg)
        if n_copies <= 0:
            continue

        if source_pack_dir is not None and (row.get("image_rel") or row.get("image")):
            sp = v2_train.resolve_image_path(source_pack_dir, row)
            if sp.is_file():
                src_rgb_hashes[sid] = decoded_rgb_sha256(sp)

        own_sboxes = row_gt_scan_map.get(sid, [])
        other_sboxes = [
            sb for other_sid, sb in page_known_gt_scan.get((wk, pi), [])
            if other_sid != sid
            and not any(
                abs(0.5 * (sb[0] + sb[2]) - 0.5 * (ob[0] + ob[2])) <= 6.0
                and abs(0.5 * (sb[1] + sb[3]) - 0.5 * (ob[1] + ob[3])) <= 6.0
                for ob in own_sboxes
            )
        ]

        rng = random.Random(int(seed) + idx * 1009)
        planned_for_strip: list[list[int]] = [orig_cb]
        copy_k = 0
        for _attempt in range(max(48, n_copies * 32)):
            if copy_k >= n_copies:
                break
            dx = rng.randint(min_shift_px, max_shift_px) * rng.choice((-1, 1))
            dy = rng.randint(min_shift_px, max_shift_px) * rng.choice((-1, 1))
            nx0 = max(0, min(sw - w, ox0 + dx))
            ny0 = max(0, min(sh - h, oy0 + dy))
            nx1, ny1 = nx0 + w, ny0 + h
            if min(max(abs(nx0 - pb[0]), abs(ny0 - pb[1])) for pb in planned_for_strip) < min_shift_px:
                continue
            cand_rect = [nx0, ny0, nx1, ny1]

            if is_pos:
                margin_buf = marker_margin_px + 1
                if not all(
                    gb[0] >= nx0 + margin_buf
                    and gb[2] <= nx1 - margin_buf
                    and gb[1] >= ny0 + margin_buf
                    and gb[3] <= ny1 - margin_buf
                    for gb in own_sboxes
                ):
                    continue
                if any(_box_intersects_rect(ob, cand_rect, pad=4.0) for ob in other_sboxes):
                    continue
            else:
                if any(_box_intersects_rect(ob, cand_rect, pad=8.0) for ob in other_sboxes):
                    continue

            copy_k += 1
            planned_for_strip.append(cand_rect)
            jid = len(jobs_by_work[wk])
            jobs_by_work[wk].append(
                {
                    "id": jid,
                    "page": pi,
                    "box": {
                        "x": nx0 / float(sw),
                        "y": ny0 / float(sh),
                        "w": (nx1 - nx0) / float(sw),
                        "h": (ny1 - ny0) / float(sh),
                    },
                    "image": True,
                }
            )
            meta_by_work[wk].append(
                {
                    "jid": jid,
                    "copy_k": copy_k,
                    "src_id": sid,
                    "src_row": row,
                    "orig_cb": orig_cb,
                    "is_pos": is_pos,
                }
            )

    augmented_rows: list[dict[str, Any]] = []
    seen_rgb_by_src: dict[str, set[str]] = defaultdict(set)
    for sid, h in src_rgb_hashes.items():
        seen_rgb_by_src[sid].add(h)

    for wk in sorted(jobs_by_work.keys()):
        pdf = pdf_map[wk]
        work_jobs = jobs_by_work[wk]
        work_meta = meta_by_work[wk]
        with tempfile.TemporaryDirectory(prefix=f"v2-jitter-{wk}-") as tmp_s:
            crop_dir = Path(tmp_s)
            res_list = runner(strip_bin, "crop", pdf, crop_dir, jobs=work_jobs)
            by_id = {int(r["id"]): r for r in res_list}

            for meta in work_meta:
                jid = meta["jid"]
                res = by_id.get(jid)
                if res is None:
                    continue
                rendered_png = crop_dir / f"strip-{jid}.png"
                if not rendered_png.is_file():
                    continue
                src_row = meta["src_row"]
                src_id = meta["src_id"]
                orig_cb = meta["orig_cb"]
                is_pos = meta["is_pos"]
                jit_id = f"{src_id}_jit{meta['copy_k']}"

                scb = common.parse_crop_bounds(res["bounds"])
                actual_sw, actual_sh = int(res["scan_width"]), int(res["scan_height"])
                frame = [float(v) for v in (src_row.get("frame") or [0.0, 0.0, 1.0, 1.0])]
                actual_to_pdf = [float(v) for v in (res.get("transform") or src_row.get("to_pdf") or src_row["transform"])]

                if max(abs(scb[0] - orig_cb[0]), abs(scb[1] - orig_cb[1])) < min_shift_px:
                    continue

                jit_img = common.load_image_rgb(rendered_png)
                if (scb[2] - scb[0]) != jit_img.width or (scb[3] - scb[1]) != jit_img.height:
                    continue
                # Ensure 1:1 non-downscaling on both factor=28 and factor=32.
                oversize = False
                for cf in (common.QWEN25_FACTOR, 32):
                    ph, pw = common.smart_resize(
                        jit_img.height, jit_img.width, factor=cf, min_pixels=common.V2_MIN_PIXELS, max_pixels=common.V2_MAX_PIXELS
                    )
                    if pw * ph > common.V2_MAX_PIXELS:
                        oversize = True
                        break
                if oversize:
                    continue

                rgb_sha = decoded_rgb_sha256(rendered_png)
                if rgb_sha in seen_rgb_by_src[src_id]:
                    continue

                vis_crop = vision_markers_to_crop_px(res.get("markers", []), (jit_img.width, jit_img.height))
                if not is_pos:
                    # Reject any hard-negative jitter copy where 300-DPI Vision detects a marker!
                    if vis_crop:
                        continue
                    jit_crop_markers: list[dict[str, Any]] = []
                    jit_gt_pdf: list[dict[str, Any]] = []
                else:
                    gray = jit_img.convert("L")
                    jit_crop_markers = []
                    jit_gt_pdf = []
                    ok_all = True
                    for gm in src_row.get("gt_pdf_markers", []):
                        lbl = common.normalize_label(str(gm["label"]))
                        if lbl is None:
                            ok_all = False
                            break
                        proj = pdf_to_crop_px(gm["bbox_2d"], scb, (actual_sw, actual_sh), frame, actual_to_pdf)
                        if not (
                            proj[0] >= marker_margin_px
                            and proj[2] <= jit_img.width - marker_margin_px
                            and proj[1] >= marker_margin_px
                            and proj[3] <= jit_img.height - marker_margin_px
                        ):
                            ok_all = False
                            break
                        tight, _reason = common.verify_and_tighten_ink_box(proj, gray, dpi=dpi)
                        if tight is None:
                            ok_all = False
                            break
                        tight_clean = [round(v, 2) for v in tight]
                        tight_pdf = crop_px_to_pdf(tight_clean, scb, (actual_sw, actual_sh), frame, actual_to_pdf)
                        orig_c = (0.5 * (gm["bbox_2d"][0] + gm["bbox_2d"][2]), 0.5 * (gm["bbox_2d"][1] + gm["bbox_2d"][3]))
                        new_c = (0.5 * (tight_pdf[0] + tight_pdf[2]), 0.5 * (tight_pdf[1] + tight_pdf[3]))
                        if abs(orig_c[0] - new_c[0]) > 1.8 or abs(orig_c[1] - new_c[1]) > 1.8:
                            ok_all = False
                            break
                        jit_crop_markers.append({"bbox_2d": tight_clean, "label": lbl})
                        jit_gt_pdf.append({"bbox_2d": [round(v, 4) for v in gm["bbox_2d"]], "label": lbl})
                    if not ok_all or not jit_crop_markers:
                        continue
                    # Reject if 300-DPI Vision detects an unexpected marker far from all known GT boxes
                    # (guards against sliding a neighboring footnote marker across the border).
                    unexpected_vis = False
                    for vm in vis_crop:
                        vb = vm["bbox_2d"]
                        vcx, vcy = 0.5 * (vb[0] + vb[2]), 0.5 * (vb[1] + vb[3])
                        if not any(
                            math.hypot(vcx - 0.5 * (km["bbox_2d"][0] + km["bbox_2d"][2]),
                                       vcy - 0.5 * (km["bbox_2d"][1] + km["bbox_2d"][3])) <= 18.0
                            for km in jit_crop_markers
                        ):
                            unexpected_vis = True
                            break
                    if unexpected_vis:
                        continue

                dst_png = images_dir / f"{jit_id}.png"
                shutil.copyfile(rendered_png, dst_png)
                seen_rgb_by_src[src_id].add(rgb_sha)

                src_status = str(src_row.get("consensus_status") or ("agreed_pos" if is_pos else "agreed_neg"))
                augmented_rows.append(
                    sanitize_row_privacy(
                        {
                            "strip_id": jit_id,
                            "source_strip_id": src_id,
                            "augmented": True,
                            "work_key": wk,
                            "key": wk,
                            "page_index": int(src_row["page_index"]),
                            "image_rel": f"images/{jit_id}.png",
                            "crop_bounds": scb,
                            "scan_size": [actual_sw, actual_sh],
                            "frame": frame,
                            "to_pdf": actual_to_pdf,
                            "crop_px_markers": common.sort_markers_canonical(jit_crop_markers),
                            "gt_pdf_markers": common.sort_markers_canonical(jit_gt_pdf),
                            "vision_crop_markers": vis_crop,
                            "shift_px": [scb[0] - orig_cb[0], scb[1] - orig_cb[1]],
                            "image_sha256": file_sha256(dst_png),
                            "decoded_rgb_sha256": rgb_sha,
                            "dhash": common.dhash_image(jit_img),
                            "note_style": str(src_row.get("note_style", "")),
                            "layout": str(src_row.get("layout", "")),
                            "split": "train",
                            "consensus_status": f"{src_status}_jitter",
                        }
                    )
                )

    return augmented_rows


# ---------------------------------------------------------------------------
# Train-only synthetic rare-symbol strips (plan §3.3: <= 10% audited synthetic
# dense-table strips when real scans under-supply, never in val/test, full lineage)
# ---------------------------------------------------------------------------

SYNTHETIC_GLYPH_KIND = "synthetic_glyph"
SYNTHETIC_GLYPH_MAX_TRAIN_FRACTION = 0.10
_SYNTHETIC_MIN_INK_W_PT = 1.2  # plan §3.3 MIN_INK_W_PT; narrow superscript daggers are ~1.5-2 pt wide


def row_augmentations(row: dict[str, Any]) -> list[Any]:
    """Return every non-null `augmentation` recorded in a row's parent transformation lineage."""
    lineage = row.get("parent_transformation_lineage") or ()
    if not isinstance(lineage, (list, tuple)):
        return ["<malformed lineage>"]
    return [entry.get("augmentation") if isinstance(entry, dict) else "<malformed entry>"
            for entry in lineage
            if not isinstance(entry, dict) or entry.get("augmentation") is not None]


def _validate_synthetic_glyph_lineage(row: dict[str, Any], aug: dict[str, Any], where: str) -> None:
    donor, background = aug.get("donor"), aug.get("background")
    if not isinstance(donor, dict) or not isinstance(background, dict):
        raise ValueError(f"{where}: synthetic_glyph lineage needs donor and background records")
    glyph = donor.get("glyph")
    if glyph not in common.VALID_SYMBOLS:
        raise ValueError(f"{where}: synthetic_glyph donor glyph {glyph!r} is not a valid symbol")
    if not str(donor.get("font") or "").strip() or not re.fullmatch(r"[0-9a-f]{64}", str(donor.get("font_sha256", ""))):
        raise ValueError(f"{where}: synthetic_glyph donor needs a font path and its sha256")
    if not str(background.get("strip_id") or "").strip() or \
            not re.fullmatch(r"[0-9a-f]{64}", str(background.get("image_sha256", ""))):
        raise ValueError(f"{where}: synthetic_glyph background needs strip_id and image_sha256")
    if not isinstance(aug.get("seed"), int) or isinstance(aug.get("seed"), bool):
        raise ValueError(f"{where}: synthetic_glyph lineage needs an integer seed")
    placements = aug.get("placements")
    if not isinstance(placements, list) or not placements:
        raise ValueError(f"{where}: synthetic_glyph lineage needs at least one placement")
    labelled = {(str(m.get("label")), tuple(float(v) for v in m.get("bbox_2d", ()))) for m in row.get("crop_px_markers") or ()}
    for p in placements:
        key = (str(p.get("label")), tuple(float(v) for v in p.get("bbox_2d", ())))
        if key[0] != glyph or key not in labelled:
            raise ValueError(f"{where}: synthetic_glyph placement {p!r} is not a {glyph!r} marker of the row")


def validate_synthetic_glyph_rows(
    split_rows: dict[str, Sequence[dict[str, Any]]],
    *,
    max_train_fraction: float = SYNTHETIC_GLYPH_MAX_TRAIN_FRACTION,
) -> dict[str, Any]:
    """Refuse synthetic glyph rows outside train, over the train cap, or without full lineage.

    Every synthetic row's background must be a real (non-synthetic) train row of the same work, so no
    validation, parity or test pixels can reach training through a background. Unknown augmentation
    kinds are refused rather than passed through unchecked.
    """
    train = list(split_rows.get("train") or ())
    real_train = {str(r.get("image_sha256", "")).lower(): r for r in train if not row_augmentations(r)}
    synthetic = 0
    for split, rows in split_rows.items():
        for idx, row in enumerate(rows or ()):
            where = f"{split}[{idx}] ({v2_train.row_strip_id(row, idx)})"
            augs = row_augmentations(row)
            for aug in augs:
                kind = aug.get("kind") if isinstance(aug, dict) else None
                if kind != SYNTHETIC_GLYPH_KIND:
                    raise ValueError(f"{where}: unsupported augmentation {aug!r}")
                if split != "train":
                    raise ValueError(f"{where}: synthetic_glyph rows are train-only, found in {split!r}")
                _validate_synthetic_glyph_lineage(row, aug, where)
                bg = real_train.get(str(aug["background"]["image_sha256"]).lower())
                if bg is None or str(bg.get("strip_id")) != str(aug["background"]["strip_id"]):
                    raise ValueError(f"{where}: synthetic_glyph background is not a real train row of this pack")
                if str(bg.get("work_key") or bg.get("key")) != str(row.get("work_key") or row.get("key")):
                    raise ValueError(f"{where}: synthetic_glyph row must keep its background's work_key")
            if split == "train" and augs:
                synthetic += 1
    if train and synthetic > max_train_fraction * len(train) + 1e-9:
        raise ValueError(
            f"synthetic_glyph rows {synthetic}/{len(train)} exceed the {max_train_fraction:.0%} train cap"
        )
    return {
        "kind": SYNTHETIC_GLYPH_KIND,
        "train_rows": len(train),
        "synthetic_train_rows": synthetic,
        "fraction": round(synthetic / len(train), 6) if train else 0.0,
        "max_train_fraction": float(max_train_fraction),
    }


def _font_has_glyph(font: ImageFont.FreeTypeFont, glyph: str) -> bool:
    mask = font.getmask(glyph)
    if mask.getbbox() is None:
        return False
    tofu = font.getmask("\U0010fffd")
    return not (mask.size == tofu.size and bytes(mask) == bytes(tofu))


def _render_glyph_alpha(font_path: str, font_index: int, glyph: str, height_px: int,
                        blur: float) -> np.ndarray | None:
    """Render `glyph` large, crop to ink, downsample to `height_px` rows; return coverage 0..1."""
    from PIL import ImageFilter

    font = ImageFont.truetype(font_path, size=max(8, height_px * 8), index=font_index)
    if not _font_has_glyph(font, glyph):
        return None
    l, t, r, b = font.getbbox(glyph)
    canvas = Image.new("L", (r - l + 8, b - t + 8), 0)
    ImageDraw.Draw(canvas).text((4 - l, 4 - t), glyph, font=font, fill=255)
    bbox = canvas.getbbox()
    if bbox is None:
        return None
    big = canvas.crop(bbox)
    width = max(1, round(big.width * height_px / big.height))
    small = big.resize((width, height_px), Image.Resampling.LANCZOS)
    if blur > 0:
        small = small.filter(ImageFilter.GaussianBlur(blur))
    return np.asarray(small, dtype=np.float32) / 255.0


def _strip_text_lines(gray: np.ndarray, threshold: float) -> tuple[list[list[tuple[int, int, int, int]]], float]:
    """Group plausible letter components into text lines; return (lines sorted by x, x-height px)."""
    comps = [(x0, y0, x1, y1) for x0, y0, x1, y1, n in _ink_components(gray <= threshold)
             if 5 <= y1 - y0 <= 70 and x1 - x0 <= 90 and n >= 8]
    if len(comps) < 12:
        return [], 0.0
    xh = float(np.clip(np.percentile([c[3] - c[1] for c in comps], 40), 8, 40))
    lines: list[list[tuple[int, int, int, int]]] = []
    centers: list[float] = []
    for c in sorted(comps, key=lambda c: (c[1] + c[3]) / 2):
        cy = (c[1] + c[3]) / 2
        if centers and abs(cy - centers[-1]) <= 0.6 * xh:
            lines[-1].append(c)
            centers[-1] = float(np.median([(d[1] + d[3]) / 2 for d in lines[-1]]))
        else:
            lines.append([c])
            centers.append(cy)
    return [sorted(line) for line in lines if len(line) >= 3], xh


def _word_end_slots(line: list[tuple[int, int, int, int]], xh: float) -> list[tuple[int, int, int, int]]:
    """Return (word_right, word_top, word_baseline, next_left) for each word end on a line.

    The baseline is the word's own (median bottom of its x-height letters), so a mis-clustered line
    cannot drop a mark between lines; words with no x-height letters are skipped.
    """
    slots, word = [], []
    for i, c in enumerate(line):
        word.append(c)
        nxt = line[i + 1][0] if i + 1 < len(line) else 10**9
        if nxt - c[2] > 0.5 * xh:
            small = [d[3] for d in word if 0.6 * xh <= d[3] - d[1] <= 1.3 * xh]
            if small:
                slots.append((c[2], min(d[1] for d in word), int(np.median(small)), nxt))
            word = []
    return slots


def synthetic_mark_follows_dash(ink_mask: np.ndarray, box: Sequence[float], xh: float) -> bool:
    """True if the glyph immediately left of `box` is a hyphen or dash (wide, flat, short ink).

    Print never sets a reference mark after a line-break hyphen ("com-†"), so such placements are
    refused. `ink_mask` is the background's ink before the mark was added.
    """
    x0, y0 = int(box[0]), int(box[1])
    left = max(0, x0 - int(round(0.9 * xh)))
    rows = slice(max(0, y0), min(ink_mask.shape[0], y0 + int(round(2.4 * xh))))
    window = ink_mask[rows, left:x0]
    if not window.any():
        return False
    nearest = max((c for c in _ink_components(window) if c[4] >= 3), key=lambda c: c[2], default=None)
    if nearest is None:
        return False
    w, h = nearest[2] - nearest[0], nearest[3] - nearest[1]
    return h <= 0.4 * xh and w >= 1.3 * h


def synthesize_rare_symbol_strips(
    background_rows: Sequence[dict[str, Any]],
    base_dir: Path,
    out_dir: Path,
    fonts: Sequence[tuple[str, int]],
    *,
    glyphs: Sequence[str] = common.VALID_SYMBOLS,
    per_glyph: int = 90,
    max_per_strip: int = 3,
    seed: int = 52_013,
    dpi: float = 300.0,
) -> list[dict[str, Any]]:
    """Composite rendered `*`, `†`, `‡`, `§` marks after word ends on real train strips.

    Backgrounds are real train rows (each used at most once); donors are installed fonts, never cut
    from validation or parity crops. A placement needs clear paper around it, must snap back to a lone
    ink component (`snap_consensus_ink_box`, MIN_INK_W 1.2 pt) and keeps the background's existing
    markers. Labels are the snapped boxes, converted to PDF points with `crop_px_to_pdf`. Each row
    carries `augmentation={kind:'synthetic_glyph', donor, background, seed, placements}`.
    """
    out_root = Path(out_dir)
    (out_root / "images").mkdir(parents=True, exist_ok=True)
    font_records = [{"font": str(path), "font_index": int(index), "font_sha256": file_sha256(Path(path))}
                    for path, index in fonts]
    if not font_records:
        raise ValueError("synthesize_rare_symbol_strips needs at least one font")
    for g in glyphs:
        if g not in common.VALID_SYMBOLS:
            raise ValueError(f"Unsupported glyph {g!r}")
    rng = random.Random(seed)
    pool = [r for r in background_rows if str(r.get("split", "train")) == "train" and not row_augmentations(r)]
    rng.shuffle(pool)
    pool_iter = iter(pool)
    out_rows: list[dict[str, Any]] = []
    for glyph in [g for g in glyphs for _ in range(per_glyph)]:
        while True:
            bg_row = next(pool_iter, None)
            if bg_row is None:
                raise ValueError(f"ran out of background strips after {len(out_rows)} synthetic rows")
            made = _compose_synthetic_row(bg_row, Path(base_dir), out_root, glyph, rng.choice(font_records),
                                          rng.randrange(2**31), max_per_strip=max_per_strip, dpi=dpi)
            if made is not None:
                out_rows.append(made)
                break
    return out_rows


def _compose_synthetic_row(
    bg_row: dict[str, Any], base_dir: Path, out_root: Path, glyph: str, font: dict[str, Any], row_seed: int,
    *, max_per_strip: int, dpi: float,
) -> dict[str, Any] | None:
    rng = random.Random(row_seed)
    src = v2_train.resolve_image_path(base_dir, bg_row)
    if file_sha256(src) != str(bg_row.get("image_sha256")):
        raise ValueError(f"background hash drift: {bg_row.get('strip_id')}")
    with Image.open(src) as im:
        rgb = np.asarray(im.convert("RGB"), dtype=np.float32)
    gray = rgb.mean(axis=2)
    paper = float(np.percentile(gray, 90))
    threshold = min(common._otsu_threshold(gray.astype(np.uint8)), paper - 30)
    lines, xh = _strip_text_lines(gray, threshold)
    if not lines:
        return None
    ink_mask = gray <= threshold
    ink_rgb = np.median(rgb[ink_mask & (gray <= np.percentile(gray[ink_mask], 30))], axis=0)
    paper_sigma = float(np.clip(np.std(gray[gray > threshold]), 1.0, 6.0))
    taken = [list(m["bbox_2d"]) for m in bg_row.get("crop_px_markers") or ()]
    slots = [(li, s) for li, line in enumerate(lines) for s in _word_end_slots(line, xh)]
    rng.shuffle(slots)
    want = rng.randint(1, max_per_strip)
    superscript = rng.random() < 0.85
    blur = rng.uniform(0.2, 0.6)
    # Full-size marks (tables) stay near cap height; larger ones read as headings, not references.
    lo, hi = {("*", True): (0.6, 0.85), ("*", False): (0.8, 1.0)}.get(
        (glyph, superscript), (0.8, 1.15) if superscript else (1.1, 1.35))
    height = int(round(rng.uniform(lo, hi) * xh))
    alpha = _render_glyph_alpha(font["font"], font["font_index"], glyph, height, blur)
    if alpha is None or alpha.max() < 0.5:
        return None
    gh, gw = alpha.shape
    out = rgb.copy()
    placements: list[dict[str, Any]] = []
    used_lines: set[int] = set()
    first_x: int | None = None
    remaining = list(slots)
    while remaining and len(placements) < want:
        # Repeated identical marks in adjacent rows/columns: later marks prefer the first mark's column.
        if first_x is not None:
            remaining.sort(key=lambda s: abs(s[1][0] - first_x))
        li, (right, top, baseline, nxt) = remaining.pop(0)
        if li in used_lines:
            continue
        # Step past trailing punctuation (too small to be a letter component) so a mark follows it.
        band_bottom = baseline + int(round(0.3 * xh))
        start = right
        while start < right + 0.8 * xh and start < gray.shape[1] and ink_mask[max(0, top):band_bottom, start].any():
            start += 1
        x0 = start + rng.randint(2, max(3, int(0.2 * xh)))
        # Superscripts hang from the ascender line (about 1.45 x-heights above the baseline), not
        # from the word's own top, which is the x-height for words without ascenders.
        ascender = min(top, baseline - int(round(1.45 * xh)))
        y0 = (ascender + rng.randint(-2, 1)) if (superscript or glyph == "*") else baseline - gh
        x1, y1 = x0 + gw, y0 + gh
        if x0 < 4 or y0 < 4 or x1 > gray.shape[1] - 10 or max(y1, band_bottom) > gray.shape[0] - 4 \
                or x1 + 0.35 * xh > nxt:
            continue
        # Clear paper around the mark and down to below the baseline (no punctuation underneath).
        if ink_mask[y0 - 3 : max(y1, band_bottom) + 3, x0 - 3 : x1 + 4].any():
            continue
        # The word's own x-height ink must sit immediately left, so the mark cannot float.
        if not ink_mask[baseline - int(round(xh)) : baseline, max(0, x0 - int(round(0.9 * xh))) : x0].any():
            continue
        if synthetic_mark_follows_dash(ink_mask, (x0, y0, x1, y1), xh):
            continue
        if any(_box_intersects_rect((x0, y0, x1, y1), b, pad=4.0) for b in taken):
            continue
        noise = np.random.default_rng(row_seed + len(placements)).normal(0, paper_sigma, alpha.shape)
        patch = out[y0:y1, x0:x1].copy()
        a = alpha[..., None]
        out[y0:y1, x0:x1] = np.clip(patch * (1 - a) + ink_rgb * a + (noise * (alpha > 0.05))[..., None], 0, 255)
        ys, xs = np.nonzero(alpha > 0.35)
        placed = [x0 + int(xs.min()), y0 + int(ys.min()), x0 + int(xs.max()) + 1, y0 + int(ys.max()) + 1]
        snapped, _why = snap_consensus_ink_box(
            Image.fromarray(np.rint(out.mean(axis=2)).astype(np.uint8)), glyph, placed, placed, dpi=dpi,
            min_w_pt=_SYNTHETIC_MIN_INK_W_PT,
        )
        # A snapped box is the real-label convention. A thin ‡ or § can break into several ink pieces
        # that no single component covers; the clear-paper check above already isolates the mark, so
        # the placed coverage box is exact. A snap that latches onto other ink undoes the placement.
        if snapped is not None and _iou(snapped, placed) >= 0.6:
            box, source = [float(v) for v in snapped], "snap"
        elif snapped is None and _why == "no_complete_component_near_center":
            box, source = [float(v) for v in placed], "placed"
        else:
            out[y0:y1, x0:x1] = patch  # undo this placement
            continue
        placements.append({"label": glyph, "bbox_2d": box, "mode": "superscript" if superscript else "full",
                           "label_source": source})
        taken.append(box)
        used_lines.add(li)
        first_x = x0 if first_x is None else first_x
    if not placements:
        return None
    img = Image.fromarray(np.rint(out).astype(np.uint8), "RGB")
    strip_id = hashlib.sha256(
        f"{SYNTHETIC_GLYPH_KIND}:{bg_row['strip_id']}:{glyph}:{font['font_sha256']}:{row_seed}".encode()).hexdigest()
    rel = f"images/{strip_id}.png"
    img.save(out_root / rel, format="PNG")
    markers = common.sort_markers_canonical(
        [dict(m) for m in bg_row.get("crop_px_markers") or ()]
        + [{"label": p["label"], "bbox_2d": p["bbox_2d"]} for p in placements])
    geometry = (bg_row["crop_bounds"], bg_row["scan_size"], bg_row["frame"], bg_row["to_pdf"])
    gt = [{"label": m["label"], "bbox_2d": [round(v, 4) for v in crop_px_to_pdf(m["bbox_2d"], *geometry)]}
          for m in markers]
    augmentation = {
        "kind": SYNTHETIC_GLYPH_KIND,
        "donor": {"font": font["font"], "font_index": font["font_index"], "font_sha256": font["font_sha256"],
                  "glyph": glyph, "size_px": int(height), "size_pt": round(height * 72.0 / dpi, 3),
                  "blur_px": round(blur, 4), "ink_rgb": [round(float(v), 2) for v in ink_rgb],
                  "noise_sigma": round(paper_sigma, 4)},
        "background": {"strip_id": str(bg_row["strip_id"]), "image_sha256": str(bg_row["image_sha256"]),
                       "stratum": bg_row.get("stratum"), "x_height_px": round(xh, 2)},
        "seed": int(row_seed),
        "placements": placements,
    }
    lineage = [dict(entry, augmentation=augmentation) for entry in (bg_row.get("parent_transformation_lineage") or [{}])]
    row = {k: v for k, v in bg_row.items() if k not in ("pixel_review", "consensus_status", "consensus_reason")}
    row.update(
        strip_id=strip_id, source_strip_id=str(bg_row["strip_id"]), augmented=True, image_rel=rel,
        image_sha256=file_sha256(out_root / rel), decoded_rgb_sha256=decoded_rgb_sha256(out_root / rel),
        dhash=common.dhash_image(img), parent_transformation_lineage=lineage, crop_px_markers=markers,
        gt_pdf_markers=gt, sample_mode=SYNTHETIC_GLYPH_KIND, sample_bucket=glyph,
        consensus_status=SYNTHETIC_GLYPH_KIND, consensus_reason="placed_glyph_snapped_to_ink", split="train",
    )
    return sanitize_row_privacy(row)


def _iou(a: Sequence[float], b: Sequence[float]) -> float:
    ix = max(0.0, min(a[2], b[2]) - max(a[0], b[0]))
    iy = max(0.0, min(a[3], b[3]) - max(a[1], b[1]))
    inter = ix * iy
    union = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter
    return inter / union if union > 0 else 0.0


# ---------------------------------------------------------------------------
# Teacher-only pixel ruler copy, dual-teacher reconciliation, audit sheets
# ---------------------------------------------------------------------------

def _load_font(size: int = 12) -> ImageFont.ImageFont:
    for candidate in (
        "/System/Library/Fonts/Menlo.ttc",
        "/System/Library/Fonts/Helvetica.ttc",
        "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf",
    ):
        if Path(candidate).is_file():
            try:
                return ImageFont.truetype(candidate, size=size)
            except Exception:
                pass
    return ImageFont.load_default()


def draw_pixel_ruler_copy(clean_png: Path | str, out_png: Path | str) -> dict[str, Any]:
    """Create a teacher-only inspection PNG with outer 50-px rulers, faint 100-px dashed grid,
    and `(W x H)` header, leaving `clean_png` 100% untouched.
    """
    src_path = Path(clean_png)
    dst_path = Path(out_png)
    if src_path.resolve() == dst_path.resolve():
        raise ValueError("out_png must be distinct from clean_png so training images stay untouched")

    clean_rgb = common.load_image_rgb(src_path)
    w, h = clean_rgb.size

    left_margin = 54
    top_margin = 46
    right_margin = 20
    bottom_margin = 20
    canvas_w = left_margin + w + right_margin
    canvas_h = top_margin + h + bottom_margin

    canvas = Image.new("RGBA", (canvas_w, canvas_h), (245, 245, 248, 255))
    canvas.paste(clean_rgb.convert("RGBA"), (left_margin, top_margin))

    overlay = Image.new("RGBA", (canvas_w, canvas_h), (0, 0, 0, 0))
    odraw = ImageDraw.Draw(overlay)

    # Faint 100-px dashed gridlines across the image interior (preserves ink visibility).
    grid_color = (0, 130, 210, 72)
    dash_on = 6
    dash_step = 12
    for gx in range(100, w, 100):
        cx = left_margin + gx
        for y in range(top_margin, top_margin + h, dash_step):
            odraw.line([(cx, y), (cx, min(top_margin + h - 1, y + dash_on))], fill=grid_color, width=1)
    for gy in range(100, h, 100):
        cy = top_margin + gy
        for x in range(left_margin, left_margin + w, dash_step):
            odraw.line([(x, cy), (min(left_margin + w - 1, x + dash_on), cy)], fill=grid_color, width=1)

    canvas = Image.alpha_composite(canvas, overlay).convert("RGB")
    draw = ImageDraw.Draw(canvas)
    font_hdr = _load_font(12)
    font_tick = _load_font(10)

    # Header bar showing clean image dimensions.
    header = f"CLEAN IMAGE: {w} x {h} px | Origin (0,0) = top-left of inner frame | Report [x1,y1,x2,y2] in 0..{w}, 0..{h}"
    draw.text((8, 4), header, fill=(20, 20, 30), font=font_hdr)

    # Crisp 1-px outer frame around the clean strip (outside the image area).
    draw.rectangle(
        [left_margin - 1, top_margin - 1, left_margin + w, top_margin + h],
        outline=(40, 80, 140),
        width=1,
    )

    # Top horizontal ruler ticks every 50 px.
    for x in range(0, w + 1, 50):
        cx = left_margin + x
        tick_h = 8 if x % 100 == 0 else 5
        draw.line([(cx, top_margin - 1), (cx, top_margin - 1 - tick_h)], fill=(30, 30, 40), width=1)
        label = str(x)
        draw.text((max(0, cx - 8), top_margin - 22), label, fill=(20, 20, 30), font=font_tick)

    # Left vertical ruler ticks every 50 px.
    for y in range(0, h + 1, 50):
        cy = top_margin + y
        tick_w = 8 if y % 100 == 0 else 5
        draw.line([(left_margin - 1, cy), (left_margin - 1 - tick_w, cy)], fill=(30, 30, 40), width=1)
        label = str(y)
        draw.text((4, max(top_margin - 6, cy - 6)), label, fill=(20, 20, 30), font=font_tick)

    dst_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(dst_path, format="PNG")
    return {
        "clean_size": [w, h],
        "ruler_size": [canvas_w, canvas_h],
        "offset": [left_margin, top_margin],
    }


def _extract_box_xyxy(item: dict[str, Any]) -> list[float] | None:
    raw = item.get("bbox_2d")
    if raw is None:
        raw = item.get("box")
    if raw is None:
        raw = item.get("box_2d")
    if isinstance(raw, dict):
        if {"x", "y", "w", "h"} <= set(raw.keys()):
            x, y, w, h = float(raw["x"]), float(raw["y"]), float(raw["w"]), float(raw["h"])
            vals = [x, y, x + w, y + h]
        else:
            return None
    elif isinstance(raw, (list, tuple)) and len(raw) == 4:
        try:
            vals = [float(v) for v in raw]
        except (TypeError, ValueError):
            return None
    else:
        return None
    if not all(math.isfinite(v) for v in vals):
        return None
    if vals[2] <= vals[0] or vals[3] <= vals[1]:
        return None
    return vals


def _normalize_teacher_list(
    raw_boxes: Sequence[dict[str, Any]],
    img_size: tuple[int, int],
) -> tuple[list[dict[str, Any]], list[str]]:
    """Normalize teacher boxes, returning (valid_items, error_reasons)."""
    iw, ih = float(img_size[0]), float(img_size[1])
    out: list[dict[str, Any]] = []
    errors: list[str] = []
    for idx, item in enumerate(raw_boxes):
        if not isinstance(item, dict):
            errors.append(f"item[{idx}] is not a dict")
            continue
        lbl = common.normalize_label(str(item.get("label", "")))
        if lbl is None:
            errors.append(f"item[{idx}] invalid label {item.get('label')!r}")
            continue
        box = _extract_box_xyxy(item)
        if box is None:
            errors.append(f"item[{idx}] invalid box {item!r}")
            continue
        x0, y0, x1, y1 = box
        # Allow tiny <= 4 px ruler-reading overshoot and clamp cleanly inside [0, iw]x[0, ih].
        if x0 < -4.0 or y0 < -4.0 or x1 > iw + 4.0 or y1 > ih + 4.0:
            errors.append(f"item[{idx}] box {box} out of image bounds {(iw, ih)}")
            continue
        x0 = max(0.0, min(iw, x0))
        y0 = max(0.0, min(ih, y0))
        x1 = max(0.0, min(iw, x1))
        y1 = max(0.0, min(ih, y1))
        if x1 <= x0 or y1 <= y0:
            errors.append(f"item[{idx}] degenerate box after clamping")
            continue
        out.append({"label": lbl, "bbox_2d": [x0, y0, x1, y1]})
    return out, errors


def _bipartite_min_cost_match(
    n_left: int,
    n_right: int,
    edges: list[tuple[int, int, float]],
) -> list[tuple[int, int, float]]:
    """Exact maximum-cardinality minimum-cost bipartite matching (successive shortest paths)."""
    if n_left == 0 or n_right == 0 or not edges:
        return []
    src = 0
    left_off = 1
    right_off = 1 + n_left
    sink = 1 + n_left + n_right
    n_nodes = sink + 1
    graph: list[list[list[Any]]] = [[] for _ in range(n_nodes)]

    def add_edge(u: int, v: int, cap: int, cost: float) -> None:
        graph[u].append([v, len(graph[v]), cap, cost])
        graph[v].append([u, len(graph[u]) - 1, 0, -cost])

    for i in range(n_left):
        add_edge(src, left_off + i, 1, 0.0)
    for j in range(n_right):
        add_edge(right_off + j, sink, 1, 0.0)
    edge_cost: dict[tuple[int, int], float] = {}
    for i, j, cost in edges:
        add_edge(left_off + i, right_off + j, 1, cost)
        edge_cost[(i, j)] = cost

    inf = float("inf")
    eps = 1e-12
    while True:
        dist = [inf] * n_nodes
        p_node = [-1] * n_nodes
        p_edge = [-1] * n_nodes
        in_q = [False] * n_nodes
        dist[src] = 0.0
        q = [src]
        in_q[src] = True
        head = 0
        while head < len(q):
            u = q[head]
            head += 1
            in_q[u] = False
            du = dist[u]
            for ei, e in enumerate(graph[u]):
                v, _, cap, cost = e
                if cap > 0 and du + cost + eps < dist[v]:
                    dist[v] = du + cost
                    p_node[v] = u
                    p_edge[v] = ei
                    if not in_q[v]:
                        q.append(v)
                        in_q[v] = True
        if p_node[sink] == -1:
            break
        cur = sink
        while cur != src:
            pu = p_node[cur]
            pe = p_edge[cur]
            rev = graph[pu][pe][1]
            graph[pu][pe][2] -= 1
            graph[cur][rev][2] += 1
            cur = pu

    matched: list[tuple[int, int, float]] = []
    for i in range(n_left):
        for v, _, cap, _ in graph[left_off + i]:
            if right_off <= v < sink and cap == 0:
                j = v - right_off
                matched.append((i, j, edge_cost[(i, j)]))
    return matched


def _box_center(box: Sequence[float]) -> tuple[float, float]:
    return ((box[0] + box[2]) / 2, (box[1] + box[3]) / 2)


def _ink_components(mask: np.ndarray) -> Iterable[tuple[int, int, int, int, int]]:
    """Yield exclusive bounds and pixel count for each 8-connected foreground component."""
    remaining = set(zip(*np.nonzero(mask)))
    while remaining:
        seed = remaining.pop()
        stack = [seed]
        top = bottom = seed[0]
        left = right = seed[1]
        count = 0
        while stack:
            y, x = stack.pop()
            top, bottom = min(top, y), max(bottom, y)
            left, right = min(left, x), max(right, x)
            count += 1
            for dy, dx in ((-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)):
                neighbor = (y + dy, x + dx)
                if neighbor in remaining:
                    remaining.remove(neighbor)
                    stack.append(neighbor)
        yield int(left), int(top), int(right) + 1, int(bottom) + 1, count


def snap_consensus_ink_box(
    gray: Image.Image,
    label: str,
    box_a: Sequence[float],
    box_b: Sequence[float],
    *,
    dpi: float = 300.0,
    max_w_pt: float = common.MAX_GLYPH_W_PT,
    max_h_pt: float = common.MAX_GLYPH_H_PT,
    min_w_pt: float = common.MIN_GLYPH_W_PT,
    min_h_pt: float = common.MIN_GLYPH_H_PT,
) -> tuple[list[int] | None, str]:
    """Find a tight ink component near a same-label, at-most-3-pt teacher pair.

    Teacher widths do not define the search area. Multi-digit numbers require
    one aligned component per digit. Ambiguous and clipped ink is left for review.
    """
    if not math.isfinite(dpi) or dpi <= 0:
        raise ValueError("dpi must be finite and positive")
    pixels_per_pt = dpi / 72.0
    radius = 3.0 * pixels_per_pt
    a, b = _box_center(box_a), _box_center(box_b)
    if math.dist(a, b) > radius:
        return None, "centers_over_3pt"
    center = ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
    cx, cy = center
    pad_x = (max_w_pt / 2 + 4) * pixels_per_pt
    pad_y = (max_h_pt / 2 + 4) * pixels_per_pt
    left, top = max(0, math.floor(cx - pad_x)), max(0, math.floor(cy - pad_y))
    right = min(gray.width, math.ceil(cx + pad_x))
    bottom = min(gray.height, math.ceil(cy + pad_y))
    window = np.asarray(gray.crop((left, top, right, bottom)).convert("L"))
    if not window.size:
        return None, "ink_missing"
    bg = float(np.percentile(window, 90))
    probe = window[max(0, math.floor(cy - top - radius)) : math.ceil(cy - top + radius),
                   max(0, math.floor(cx - left - radius)) : math.ceil(cx - left + radius)]
    if probe.size < 3 or bg - float(np.partition(probe.ravel(), 2)[2]) < 22:
        return None, "ink_missing"
    threshold = max(min(common._otsu_threshold(window), bg - 18),
                    min(common._otsu_threshold(probe), bg - max(24, 0.14 * bg)))
    min_w = min_w_pt * pixels_per_pt
    min_h = min_h_pt * pixels_per_pt
    max_w = max_w_pt * pixels_per_pt
    max_h = max_h_pt * pixels_per_pt
    digits = len(label) if label.isascii() and label.isdecimal() else 1
    components = sorted(
        (x0 + left, y0 + top, x1 + left, y1 + top)
        for x0, y0, x1, y1, count in _ink_components(window <= threshold)
        if 0 < x0 < x1 < window.shape[1] and 0 < y0 < y1 < window.shape[0]
        and min_w <= x1 - x0 <= max_w and min_h <= y1 - y0 <= max_h and count >= 6
    )
    groups = {(component,) for component in components}
    for _ in range(1, digits):
        groups = {
            (*group, other)
            for group in groups for other in components
            if 0 <= other[0] - group[-1][2] <= 1.7 * pixels_per_pt
            and abs(other[3] - group[0][3]) <= 1.4 * pixels_per_pt
            and 0.65 <= (other[3] - other[1]) / (group[0][3] - group[0][1]) <= 1.55
            and other[2] - group[0][0] <= max_w
        }
    candidates = set()
    for group in groups:
        box = (group[0][0], min(c[1] for c in group), group[-1][2], max(c[3] for c in group))
        distance = math.dist(center, _box_center(box))
        if distance <= radius and box[3] - box[1] <= max_h:
            candidates.add((distance, box))
    ranked = sorted(candidates)
    if not ranked:
        return None, "no_complete_component_near_center"
    if len(ranked) > 1 and ranked[1][0] - ranked[0][0] <= 0.35 * pixels_per_pt:
        return None, "ambiguous_components"
    return list(ranked[0][1]), "ink_component"


def reconcile_teacher_boxes(
    img: Image.Image,
    teacher_a_boxes: Sequence[dict[str, Any]],
    teacher_b_boxes: Sequence[dict[str, Any]] | None,
    vision_boxes: Sequence[dict[str, Any]] | None = None,
    *,
    center_tol_px: float = 14.0,
    require_dual_teacher: bool = True,
    to_pdf: Sequence[float] | None = None,
    crop_bounds: list[int] | dict[str, Any] | None = None,
    scan_size: tuple[int, int] | Sequence[int] | None = None,
    frame: Sequence[float] = (0.0, 0.0, 1.0, 1.0),
    dpi: float = 300.0,
    max_w_pt: float = common.MAX_GLYPH_W_PT,
    max_h_pt: float = common.MAX_GLYPH_H_PT,
    min_w_pt: float = common.MIN_GLYPH_W_PT,
    min_h_pt: float = common.MIN_GLYPH_H_PT,
    snap_to_component: bool = False,
) -> dict[str, Any]:
    """Reconcile dual-teacher boxes, enforce 3-way hard-negative consensus, tighten onto printed ink,
    convert to PDF points, and enforce strict glyph size bounds (`<= 18.0 x 14.0 pt`).
    """
    if snap_to_component and not require_dual_teacher:
        raise ValueError("Component snapping requires two independent teachers")
    gray = img if img.mode == "L" else img.convert("L")
    img_size = gray.size
    has_geom = to_pdf is not None and crop_bounds is not None and scan_size is not None

    if require_dual_teacher and teacher_b_boxes is None:
        return {
            "status": "disagreed",
            "accepted": False,
            "crop_px_markers": [],
            "gt_pdf_markers": [],
            "reason": "missing_teacher_b",
            "details": {},
        }

    norm_a, err_a = _normalize_teacher_list(teacher_a_boxes, img_size)
    if err_a:
        return {
            "status": "disagreed",
            "accepted": False,
            "crop_px_markers": [],
            "gt_pdf_markers": [],
            "reason": "invalid_teacher_a_box",
            "details": {"errors_a": err_a},
        }

    if require_dual_teacher:
        assert teacher_b_boxes is not None
        norm_b, err_b = _normalize_teacher_list(teacher_b_boxes, img_size)
        if err_b:
            return {
                "status": "disagreed",
                "accepted": False,
                "crop_px_markers": [],
                "gt_pdf_markers": [],
                "reason": "invalid_teacher_b_box",
                "details": {"errors_b": err_b},
            }
    else:
        norm_b = list(norm_a)

    # Hard-negative consensus: BOTH teachers must return [] AND (if supplied) vision_boxes == [].
    if len(norm_a) == 0 and len(norm_b) == 0:
        if vision_boxes is not None and len(vision_boxes) > 0:
            return {
                "status": "disagreed",
                "accepted": False,
                "crop_px_markers": [],
                "gt_pdf_markers": [],
                "reason": "vision_detected_marker_on_empty_teachers",
                "details": {"vision_count": len(vision_boxes)},
            }
        return {
            "status": "agreed_neg",
            "accepted": True,
            "crop_px_markers": [],
            "gt_pdf_markers": [],
            "reason": "consensus_negative",
            "details": {"vision_checked": vision_boxes is not None},
        }

    # Positive consensus: require exact 1-to-1 match of all teacher boxes by label & center distance.
    if len(norm_a) != len(norm_b):
        return {
            "status": "disagreed",
            "accepted": False,
            "crop_px_markers": [],
            "gt_pdf_markers": [],
            "reason": "teacher_count_mismatch",
            "details": {"count_a": len(norm_a), "count_b": len(norm_b)},
        }

    # Crop geometry gives the effective DPI when the parent raster was rounded or split.
    eff_dpi = float(dpi)
    if has_geom:
        assert to_pdf is not None and scan_size is not None
        page_w_pt = math.hypot(float(to_pdf[0]), float(to_pdf[1]))
        page_h_pt = math.hypot(float(to_pdf[2]), float(to_pdf[3]))
        fw = float(frame[2]) - float(frame[0])
        fh = float(frame[3]) - float(frame[1])
        if page_w_pt > 0 and page_h_pt > 0 and fw > 0 and fh > 0:
            dpi_x = (float(scan_size[0]) / fw) * 72.0 / page_w_pt
            dpi_y = (float(scan_size[1]) / fh) * 72.0 / page_h_pt
            eff_dpi = 0.5 * (dpi_x + dpi_y)

    pair_limit = float(center_tol_px)
    if snap_to_component:
        pair_limit = min(pair_limit, 3.0 * eff_dpi / 72.0)
    edges: list[tuple[int, int, float]] = []
    for i, ma in enumerate(norm_a):
        ba = ma["bbox_2d"]
        cxa, cya = 0.5 * (ba[0] + ba[2]), 0.5 * (ba[1] + ba[3])
        for j, mb in enumerate(norm_b):
            if ma["label"] != mb["label"]:
                continue
            bb = mb["bbox_2d"]
            cxb, cyb = 0.5 * (bb[0] + bb[2]), 0.5 * (bb[1] + bb[3])
            dist = math.hypot(cxa - cxb, cya - cyb)
            if dist <= pair_limit:
                edges.append((i, j, dist))

    matched = _bipartite_min_cost_match(len(norm_a), len(norm_b), edges)
    if len(matched) != len(norm_a):
        return {
            "status": "disagreed",
            "accepted": False,
            "crop_px_markers": [],
            "gt_pdf_markers": [],
            "reason": "unmatched_or_label_conflict",
            "details": {
                "matched": len(matched),
                "count_a": len(norm_a),
                "count_b": len(norm_b),
            },
        }

    agreed_crop: list[dict[str, Any]] = []
    agreed_pdf: list[dict[str, Any]] = []
    pair_dists: list[float] = []
    size_limits = dict(max_w_pt=max_w_pt, max_h_pt=max_h_pt,
                       min_w_pt=min_w_pt, min_h_pt=min_h_pt)

    for i, j, dist in matched:
        lbl = norm_a[i]["label"]
        ba = norm_a[i]["bbox_2d"]
        bb = norm_b[j]["bbox_2d"]
        avg_box = [0.5 * (ba[k] + bb[k]) for k in range(4)]

        if snap_to_component:
            tight, reason = snap_consensus_ink_box(gray, lbl, ba, bb, dpi=eff_dpi, **size_limits)
        else:
            tight, reason = common.verify_and_tighten_ink_box(avg_box, gray, dpi=eff_dpi, **size_limits)
        if tight is None:
            return {
                "status": "ink_rejected",
                "accepted": False,
                "crop_px_markers": [],
                "gt_pdf_markers": [],
                "reason": f"ink_verification_failed:{reason}",
                "details": {"label": lbl, "avg_box": avg_box, "ink_reason": reason},
            }

        tight_clean = [round(float(v), 2) for v in tight]
        if has_geom:
            assert to_pdf is not None and crop_bounds is not None and scan_size is not None
            pdf_box = crop_px_to_pdf(tight_clean, crop_bounds, scan_size, frame, to_pdf)
            pdf_w_raw = pdf_box[2] - pdf_box[0]
            pdf_h_raw = pdf_box[3] - pdf_box[1]
            read_w_pt, read_h_pt = pdf_reading_dims_pt(tight_clean, scan_size, frame, to_pdf)
            if (
                pdf_w_raw <= 0.0
                or pdf_h_raw <= 0.0
                or read_w_pt > max_w_pt
                or read_h_pt > max_h_pt
                or read_w_pt < min_w_pt
                or read_h_pt < min_h_pt
            ):
                return {
                    "status": "ink_rejected",
                    "accepted": False,
                    "crop_px_markers": [],
                    "gt_pdf_markers": [],
                    "reason": "pdf_glyph_bounds_exceeded",
                    "details": {
                        "label": lbl,
                        "read_w_pt": round(read_w_pt, 3),
                        "read_h_pt": round(read_h_pt, 3),
                        "max_w_pt": max_w_pt,
                        "max_h_pt": max_h_pt,
                    },
                }
            agreed_pdf.append({"bbox_2d": [round(v, 4) for v in pdf_box], "label": lbl})
        agreed_crop.append({"bbox_2d": tight_clean, "label": lbl})
        pair_dists.append(round(dist, 3))

    # Guard against duplicate / colliding agreed boxes within the same strip.
    for i in range(len(agreed_crop)):
        bi = agreed_crop[i]["bbox_2d"]
        ai = max(0.0, bi[2] - bi[0]) * max(0.0, bi[3] - bi[1])
        for j in range(i + 1, len(agreed_crop)):
            bj = agreed_crop[j]["bbox_2d"]
            ix0, iy0 = max(bi[0], bj[0]), max(bi[1], bj[1])
            ix1, iy1 = min(bi[2], bj[2]), min(bi[3], bj[3])
            if ix1 > ix0 and iy1 > iy0:
                inter = (ix1 - ix0) * (iy1 - iy0)
                aj = max(0.0, bj[2] - bj[0]) * max(0.0, bj[3] - bj[1])
                denom = ai + aj - inter
                if denom > 0 and (inter / denom) >= 0.30:
                    return {
                        "status": "disagreed",
                        "accepted": False,
                        "crop_px_markers": [],
                        "gt_pdf_markers": [],
                        "reason": "duplicate_or_overlapping_agreed_boxes",
                        "details": {"box_i": agreed_crop[i], "box_j": agreed_crop[j]},
                    }

    return {
        "status": "agreed_pos",
        "accepted": True,
        "crop_px_markers": common.sort_markers_canonical(agreed_crop),
        "gt_pdf_markers": common.sort_markers_canonical(agreed_pdf) if has_geom else [],
        "reason": "consensus_positive",
        "details": {"matched": len(matched), "center_dists_px": pair_dists},
    }


def render_audit_contact_sheet(
    rows: Sequence[dict[str, Any]],
    pack_dir: Path | str,
    out_png: Path | str,
    max_per_sheet: int = 12,
) -> Path:
    """Render up to `max_per_sheet` annotated strips onto a single readable PNG audit sheet."""
    pack_root = Path(pack_dir)
    out_path = Path(out_png)
    batch = list(rows[: max(1, int(max_per_sheet))])
    if not batch:
        raise ValueError("render_audit_contact_sheet requires at least 1 row")

    font_hdr = _load_font(12)
    font_lbl = _load_font(11)
    header_h = 26
    pad = 14
    max_card_img_w = 880

    cards: list[Image.Image] = []
    for idx, row in enumerate(batch):
        sid = v2_train.row_strip_id(row, idx)
        img_path = v2_train.resolve_image_path(pack_root, row)
        rgb = common.load_image_rgb(img_path)
        orig_w, orig_h = rgb.size
        scale = min(1.0, max_card_img_w / float(orig_w)) if orig_w > 0 else 1.0
        disp_w = max(1, int(round(orig_w * scale)))
        disp_h = max(1, int(round(orig_h * scale)))
        disp = rgb.resize((disp_w, disp_h), Image.Resampling.LANCZOS) if scale < 1.0 else rgb.copy()

        markers = row.get("crop_px_markers")
        if markers is None:
            markers = []
        gt_pdfs = row.get("gt_pdf_markers") or []
        status = str(row.get("consensus_status") or ("neg" if len(markers) == 0 else "pos"))
        wk = str(row.get("work_key") or row.get("key") or "?")
        pi = row.get("page_index", "?")
        style = str(row.get("note_style", ""))

        card = Image.new("RGB", (disp_w + 4, header_h + disp_h + 4), (255, 255, 255))
        cdraw = ImageDraw.Draw(card)
        hdr_bg = (224, 240, 255) if len(markers) == 0 else (232, 246, 232)
        cdraw.rectangle([0, 0, card.width - 1, header_h], fill=hdr_bg)
        hdr_txt = f"{sid} | {status} | n={len(markers)} | {wk} p{pi}" + (f" ({style})" if style else "")
        cdraw.text((6, 5), hdr_txt, fill=(15, 20, 30), font=font_hdr)

        card.paste(disp, (2, header_h + 2))
        cdraw.rectangle([1, header_h + 1, disp_w + 2, header_h + disp_h + 2], outline=(160, 160, 170), width=1)

        geom = v2_train.extract_geometry(row)
        for mi, m in enumerate(markers):
            box = _extract_box_xyxy(m)
            if box is None:
                continue
            x0 = 2 + box[0] * scale
            y0 = header_h + 2 + box[1] * scale
            x1 = 2 + box[2] * scale
            y1 = header_h + 2 + box[3] * scale
            cdraw.rectangle([x0 - 1, y0 - 1, x1 + 1, y1 + 1], outline=(0, 185, 0), width=2)

            dim_str = ""
            if geom is not None:
                rw, rh = pdf_reading_dims_pt(box, geom[1], geom[2], geom[3])
                dim_str = f" {rw:.1f}x{rh:.1f}pt"
            elif mi < len(gt_pdfs):
                gb = _extract_box_xyxy(gt_pdfs[mi])
                if gb is not None:
                    dim_str = f" {gb[2] - gb[0]:.1f}x{gb[3] - gb[1]:.1f}pt"

            tag = f"{m.get('label', '?')}{dim_str}"
            ty = max(header_h + 2, int(y0) - 16)
            tx = max(2, min(card.width - 96, int(x0)))
            tw = max(24, len(tag) * 7 + 6)
            cdraw.rectangle([tx, ty, min(card.width - 2, tx + tw), ty + 14], fill=(255, 248, 210), outline=(180, 40, 40))
            cdraw.text((tx + 3, ty + 1), tag, fill=(170, 0, 0), font=font_lbl)

        cards.append(card)

    cols = 2 if len(cards) >= 2 else 1
    col_w = max(c.width for c in cards)
    n_rows = math.ceil(len(cards) / cols)
    row_heights = [
        max(cards[r * cols + c].height for c in range(cols) if r * cols + c < len(cards))
        for r in range(n_rows)
    ]
    sheet_w = pad + cols * (col_w + pad)
    sheet_h = pad + sum(rh + pad for rh in row_heights)
    sheet = Image.new("RGB", (sheet_w, sheet_h), (235, 235, 240))

    y_cursor = pad
    for r in range(n_rows):
        for c in range(cols):
            idx = r * cols + c
            if idx >= len(cards):
                break
            x_cursor = pad + c * (col_w + pad)
            sheet.paste(cards[idx], (x_cursor, y_cursor))
        y_cursor += row_heights[r] + pad

    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path, format="PNG")
    return out_path


def render_audit_contact_sheets(
    rows: Sequence[dict[str, Any]],
    pack_dir: Path | str,
    out_dir: Path | str,
    *,
    prefix: str = "audit_sheet",
    max_per_sheet: int = 12,
) -> list[Path]:
    """Render all `rows` into paginated PNG contact sheets of at most `max_per_sheet` strips each."""
    out_root = Path(out_dir)
    out_root.mkdir(parents=True, exist_ok=True)
    step = max(1, int(max_per_sheet))
    paths: list[Path] = []
    for sheet_idx, start in enumerate(range(0, len(rows), step), start=1):
        out_png = out_root / f"{prefix}_{sheet_idx:03d}.png"
        paths.append(render_audit_contact_sheet(rows[start : start + step], pack_dir, out_png, max_per_sheet=step))
    return paths


# ---------------------------------------------------------------------------
# Dual-teacher CLI runners (`agy` + `codex`, $0 subscriptions, resumable cache)
# ---------------------------------------------------------------------------

def _subscription_env() -> dict[str, str]:
    """Environment stripped of paid API keys so teachers strictly use signed-in subscriptions."""
    env = os.environ.copy()
    for var in STRIPPED_API_ENV_VARS:
        env.pop(var, None)
    return env


def build_teacher_prompt(
    ruler_png: Path,
    clean_size: tuple[int, int],
    *,
    use_read_file: bool,
) -> str:
    w, h = int(clean_size[0]), int(clean_size[1])
    lead = (
        f"First call `read_file` on the image at {ruler_png}.\n"
        if use_read_file
        else "Use no tools. Inspect the attached pixel-ruler image.\n"
    )
    return (
        f"{lead}"
        f"The inner framed scan strip has exact clean pixel dimensions {w} x {h} "
        f"(x in [0, {w}], y in [0, {h}]). The outer ruler ticks (every 50 px) and faint 100 px dashed "
        f"gridlines mark exact clean-strip pixel coordinates with (0, 0) at the top-left corner of the inner frame.\n"
        "Locate EVERY printed body-text superscript footnote or endnote reference marker in the inner strip "
        "(small raised numbers 1-999 or symbols *, †, ‡, § attached to body text).\n"
        'Return ONLY a JSON array in the exact format [{"bbox_2d":[x1,y1,x2,y2],"label":"14"}] '
        "using integer clean-strip pixel coordinates [x1,y1,x2,y2] tightly bounding each marker glyph.\n"
        "Exclude bottom footnote or endnote blocks, page numbers, running headers, years, inline numbers, "
        "parenthetical citations, and mathematical exponents.\n"
        "Return [] if there are no body-text footnote or endnote reference markers. No markdown fences, no commentary."
    )


def parse_teacher_reply(
    raw_text: str,
    clean_size: tuple[int, int],
) -> tuple[list[dict[str, Any]], bool, str | None]:
    """Parse raw teacher text into clean-image pixel marker dicts."""
    if not isinstance(raw_text, str) or not raw_text.strip():
        return [], False, "empty_reply"
    text = raw_text.strip()
    m_fence = _FENCE_RE.search(text)
    if m_fence is not None:
        text = m_fence.group(1).strip()

    parsed: Any = None
    try:
        parsed = json.loads(text)
    except ValueError:
        s_idx = text.find("[")
        e_idx = text.rfind("]")
        if s_idx != -1 and e_idx > s_idx:
            try:
                parsed = json.loads(text[s_idx : e_idx + 1])
            except ValueError as exc:
                return [], False, f"json_error:{exc}"
        else:
            return [], False, "no_json_array_found"

    if not isinstance(parsed, list):
        return [], False, f"expected_list_got_{type(parsed).__name__}"

    valid, errors = _normalize_teacher_list(parsed, clean_size)
    if errors:
        return [], False, "; ".join(errors)
    return valid, True, None


def run_teacher_agy(
    ruler_png: Path | str,
    clean_size: tuple[int, int],
    *,
    model: str = TEACHER_AGY_MODEL,
    agy_bin: str = AGY_BIN,
    timeout_s: int = 180,
    retries: int = 2,
) -> dict[str, Any]:
    """Run Gemini teacher via Antigravity CLI (`agy -p`) on a ruler copy ($0 subscription)."""
    rpath = Path(ruler_png).resolve()
    prompt = build_teacher_prompt(rpath, clean_size, use_read_file=True)
    cmd = [
        agy_bin,
        "--model",
        model,
        "--add-dir",
        str(rpath.parent),
        "--output-format",
        "text",
        "--disable-slash-commands",
        f"-p={prompt}",
    ]
    env = _subscription_env()
    last_err = ""
    t0 = time.monotonic()
    for attempt in range(max(1, int(retries) + 1)):
        try:
            proc = subprocess.run(
                cmd,
                cwd=str(rpath.parent),
                env=env,
                capture_output=True,
                text=True,
                timeout=timeout_s,
            )
            raw = (proc.stdout or "").strip()
            if proc.returncode != 0 or not raw:
                last_err = f"agy exit={proc.returncode}: {(proc.stderr or proc.stdout or '')[-300:]}"
                if attempt < retries:
                    time.sleep(2 * (attempt + 1))
                    continue
                return {
                    "teacher": "agy",
                    "model": model,
                    "ok": False,
                    "boxes": [],
                    "raw_text": raw,
                    "error": last_err,
                    "latency_s": round(time.monotonic() - t0, 3),
                }
            boxes, ok, parse_err = parse_teacher_reply(raw, clean_size)
            if ok:
                return {
                    "teacher": "agy",
                    "model": model,
                    "ok": True,
                    "boxes": boxes,
                    "raw_text": raw,
                    "error": None,
                    "latency_s": round(time.monotonic() - t0, 3),
                }
            last_err = str(parse_err)
            if attempt < retries:
                time.sleep(2 * (attempt + 1))
        except Exception as exc:
            last_err = f"exception:{exc}"
            if attempt < retries:
                time.sleep(2 * (attempt + 1))
    return {
        "teacher": "agy",
        "model": model,
        "ok": False,
        "boxes": [],
        "raw_text": "",
        "error": last_err,
        "latency_s": round(time.monotonic() - t0, 3),
    }


def run_teacher_codex(
    ruler_png: Path | str,
    clean_size: tuple[int, int],
    *,
    model: str = TEACHER_CODEX_MODEL,
    codex_bin: str = CODEX_BIN,
    timeout_s: int = 180,
    retries: int = 2,
) -> dict[str, Any]:
    """Run Codex teacher via `codex exec` with `-i <ruler_png> -o <out>` ($0 subscription)."""
    rpath = Path(ruler_png).resolve()
    prompt = build_teacher_prompt(rpath, clean_size, use_read_file=False)
    env = _subscription_env()
    last_err = ""
    t0 = time.monotonic()
    for attempt in range(max(1, int(retries) + 1)):
        try:
            with tempfile.TemporaryDirectory(prefix="v2-codex-teacher-") as tmp_s:
                out_txt = Path(tmp_s) / "out.txt"
                cmd = [
                    codex_bin,
                    "exec",
                    "-m",
                    model,
                    "--ephemeral",
                    "--sandbox",
                    "read-only",
                    "--skip-git-repo-check",
                    "-i",
                    str(rpath),
                    "-o",
                    str(out_txt),
                    "-",
                ]
                proc = subprocess.run(
                    cmd,
                    input=prompt,
                    cwd=str(rpath.parent),
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=timeout_s,
                )
                raw = out_txt.read_text(encoding="utf-8").strip() if out_txt.is_file() else (proc.stdout or "").strip()
                if proc.returncode != 0 or not raw:
                    last_err = f"codex exit={proc.returncode}: {(proc.stderr or proc.stdout or '')[-300:]}"
                    if attempt < retries:
                        time.sleep(2 * (attempt + 1))
                        continue
                    return {
                        "teacher": "codex",
                        "model": model,
                        "ok": False,
                        "boxes": [],
                        "raw_text": raw,
                        "error": last_err,
                        "latency_s": round(time.monotonic() - t0, 3),
                    }
                boxes, ok, parse_err = parse_teacher_reply(raw, clean_size)
                if ok:
                    return {
                        "teacher": "codex",
                        "model": model,
                        "ok": True,
                        "boxes": boxes,
                        "raw_text": raw,
                        "error": None,
                        "latency_s": round(time.monotonic() - t0, 3),
                    }
                last_err = str(parse_err)
                if attempt < retries:
                    time.sleep(2 * (attempt + 1))
        except Exception as exc:
            last_err = f"exception:{exc}"
            if attempt < retries:
                time.sleep(2 * (attempt + 1))
    return {
        "teacher": "codex",
        "model": model,
        "ok": False,
        "boxes": [],
        "raw_text": "",
        "error": last_err,
        "latency_s": round(time.monotonic() - t0, 3),
    }


def _load_or_run_teacher_cached(
    cache_path: Path,
    *,
    image_sha256: str,
    model: str,
    runner_fn: Callable[[], dict[str, Any]],
) -> dict[str, Any]:
    if cache_path.is_file():
        try:
            cached = json.loads(cache_path.read_text(encoding="utf-8"))
            if (
                isinstance(cached, dict)
                and cached.get("ok") is True
                and cached.get("image_sha256") == image_sha256
                and cached.get("model") == model
            ):
                return cached
        except Exception:
            pass
    result = runner_fn()
    result["image_sha256"] = image_sha256
    write_json_atomic(cache_path, result)
    return result


_HYBRID_EXCLUDED_STYLES: frozenset[str] = frozenset({"symbol_footnotes", "mixed_notes"})
_LIMIT_ERROR_RE = re.compile(r"(?:usage limit|rate limit|quota|limit reached|too many requests|\b429\b)", re.IGNORECASE)


def _eligible_for_hybrid_tier1(row: dict[str, Any]) -> bool:
    """Return True only when a train strip is eligible for Tier-1 (Vision + agy) 2-way agreement."""
    if str(row.get("split", "")).strip().lower() == "val":
        return False
    if str(row.get("note_style", "")).strip().lower() in _HYBRID_EXCLUDED_STYLES:
        return False
    vis = row.get("vision_crop_markers")
    if not isinstance(vis, list) or len(vis) == 0:
        return False
    for m in vis:
        lbl = common.normalize_label(str(m.get("label", ""))) if isinstance(m, dict) else None
        if lbl is None or lbl in common.VALID_SYMBOLS:
            return False
    return True


def reconcile_tier1_vision_agy(
    img: Image.Image,
    agy_boxes: Sequence[dict[str, Any]],
    vision_boxes: Sequence[dict[str, Any]],
    *,
    center_tol_px: float = 10.0,
    to_pdf: Sequence[float] | None = None,
    crop_bounds: list[int] | dict[str, Any] | None = None,
    scan_size: tuple[int, int] | Sequence[int] | None = None,
    frame: Sequence[float] = (0.0, 0.0, 1.0, 1.0),
    dpi: float = 300.0,
    max_w_pt: float = common.MAX_GLYPH_W_PT,
    max_h_pt: float = common.MAX_GLYPH_H_PT,
    min_w_pt: float = common.MIN_GLYPH_W_PT,
    min_h_pt: float = common.MIN_GLYPH_H_PT,
) -> dict[str, Any]:
    """Tier-1 2-way positive consensus between Teacher A (`agy`) and 300-DPI Apple Vision.

    Requires non-empty Vision markers, exact 1-to-1 match on ALL normalized labels with center
    distance <= `center_tol_px` (10 px), and adaptive Otsu ink tightening + strict <= 18x14 pt
    PDF bounds on every matched box. Any mismatch falls back to full Codex dual-teacher labeling.
    """
    gray = img if img.mode == "L" else img.convert("L")
    img_size = gray.size
    has_geom = to_pdf is not None and crop_bounds is not None and scan_size is not None

    norm_a, err_a = _normalize_teacher_list(agy_boxes, img_size)
    norm_v, err_v = _normalize_teacher_list(vision_boxes, img_size)
    if err_a or err_v or not norm_a or not norm_v or len(norm_a) != len(norm_v):
        return {"status": "tier1_fallback", "accepted": False, "reason": "count_or_parse_mismatch"}

    if any(m["label"] in common.VALID_SYMBOLS for m in norm_a) or any(m["label"] in common.VALID_SYMBOLS for m in norm_v):
        return {"status": "tier1_fallback", "accepted": False, "reason": "symbol_requires_dual_teacher"}

    edges: list[tuple[int, int, float]] = []
    for i, ma in enumerate(norm_a):
        ba = ma["bbox_2d"]
        cxa, cya = 0.5 * (ba[0] + ba[2]), 0.5 * (ba[1] + ba[3])
        for j, mv in enumerate(norm_v):
            if ma["label"] != mv["label"]:
                continue
            bv = mv["bbox_2d"]
            cxv, cyv = 0.5 * (bv[0] + bv[2]), 0.5 * (bv[1] + bv[3])
            dist = math.hypot(cxa - cxv, cya - cyv)
            if dist <= float(center_tol_px):
                edges.append((i, j, dist))

    matched = _bipartite_min_cost_match(len(norm_a), len(norm_v), edges)
    if len(matched) != len(norm_a):
        return {"status": "tier1_fallback", "accepted": False, "reason": "vision_agy_disagreed"}

    eff_dpi = float(dpi)
    if has_geom:
        assert to_pdf is not None and scan_size is not None
        page_w_pt = math.hypot(float(to_pdf[0]), float(to_pdf[1]))
        page_h_pt = math.hypot(float(to_pdf[2]), float(to_pdf[3]))
        fw = float(frame[2]) - float(frame[0])
        fh = float(frame[3]) - float(frame[1])
        if page_w_pt > 0 and page_h_pt > 0 and fw > 0 and fh > 0:
            eff_dpi = 0.5 * (
                (float(scan_size[0]) / fw) * 72.0 / page_w_pt
                + (float(scan_size[1]) / fh) * 72.0 / page_h_pt
            )

    agreed_crop: list[dict[str, Any]] = []
    agreed_pdf: list[dict[str, Any]] = []
    pair_dists: list[float] = []
    for i, _j, dist in matched:
        lbl = norm_a[i]["label"]
        # Use Teacher A's ruler-calibrated pixel box as the tightening seed once Vision confirms 1-to-1 agreement.
        seed_box = norm_a[i]["bbox_2d"]
        tight, reason = common.verify_and_tighten_ink_box(
            seed_box,
            gray,
            dpi=eff_dpi,
            max_w_pt=max_w_pt,
            max_h_pt=max_h_pt,
            min_w_pt=min_w_pt,
            min_h_pt=min_h_pt,
        )
        if tight is None:
            return {"status": "tier1_fallback", "accepted": False, "reason": f"tier1_ink_failed:{reason}"}
        tight_clean = [round(float(v), 2) for v in tight]
        if has_geom:
            assert to_pdf is not None and crop_bounds is not None and scan_size is not None
            pdf_box = crop_px_to_pdf(tight_clean, crop_bounds, scan_size, frame, to_pdf)
            pdf_w_raw = pdf_box[2] - pdf_box[0]
            pdf_h_raw = pdf_box[3] - pdf_box[1]
            read_w_pt, read_h_pt = pdf_reading_dims_pt(tight_clean, scan_size, frame, to_pdf)
            if (
                pdf_w_raw <= 0.0
                or pdf_h_raw <= 0.0
                or read_w_pt > max_w_pt
                or read_h_pt > max_h_pt
                or read_w_pt < min_w_pt
                or read_h_pt < min_h_pt
            ):
                return {"status": "tier1_fallback", "accepted": False, "reason": "tier1_pdf_bounds_exceeded"}
            agreed_pdf.append({"bbox_2d": [round(v, 4) for v in pdf_box], "label": lbl})
        agreed_crop.append({"bbox_2d": tight_clean, "label": lbl})
        pair_dists.append(round(dist, 3))

    for i in range(len(agreed_crop)):
        bi = agreed_crop[i]["bbox_2d"]
        ai = max(0.0, bi[2] - bi[0]) * max(0.0, bi[3] - bi[1])
        for j in range(i + 1, len(agreed_crop)):
            bj = agreed_crop[j]["bbox_2d"]
            ix0, iy0 = max(bi[0], bj[0]), max(bi[1], bj[1])
            ix1, iy1 = min(bi[2], bj[2]), min(bi[3], bj[3])
            if ix1 > ix0 and iy1 > iy0:
                inter = (ix1 - ix0) * (iy1 - iy0)
                aj = max(0.0, bj[2] - bj[0]) * max(0.0, bj[3] - bj[1])
                denom = ai + aj - inter
                if denom > 0 and (inter / denom) >= 0.30:
                    return {"status": "tier1_fallback", "accepted": False, "reason": "tier1_overlapping_boxes"}

    return {
        "status": "agreed_pos_tier1_vision_agy",
        "accepted": True,
        "crop_px_markers": common.sort_markers_canonical(agreed_crop),
        "gt_pdf_markers": common.sort_markers_canonical(agreed_pdf) if has_geom else [],
        "reason": "tier1_vision_agy_consensus",
        "details": {"matched": len(matched), "center_dists_px": pair_dists},
    }


def label_strips(
    rows: Sequence[dict[str, Any]],
    *,
    pack_dir: Path,
    out_dir: Path,
    workers: int = 4,
    center_tol_px: float = 14.0,
    snap_to_component: bool = False,
    hybrid_vision_tier1: bool = False,
    tier1_center_tol_px: float = 10.0,
    agy_model: str = TEACHER_AGY_MODEL,
    codex_model: str = TEACHER_CODEX_MODEL,
    teacher_a_runner: Callable[[Path, tuple[int, int]], dict[str, Any]] | None = None,
    teacher_b_runner: Callable[[Path, tuple[int, int]], dict[str, Any]] | None = None,
    render_sheets: bool = True,
    max_per_sheet: int = 12,
) -> dict[str, Any]:
    """Run dual-teacher consensus labeling with resumable per-strip caches and visual audit sheets.

    When `hybrid_vision_tier1=True` (train splits only; never `val`, never symbol/mixed works,
    never empty-Vision hard negatives): strips where 300-DPI Apple Vision and Teacher A (`agy`)
    agree 1-to-1 on ALL normalized labels within `<= tier1_center_tol_px` (10 px) and pass Otsu
    ink + `<= 18x14 pt` PDF bounds are accepted as `agreed_pos_tier1_vision_agy` without calling
    Teacher B (`codex`). All other strips run full dual-teacher (`agy` + `codex`) or 3-way
    (`vision` + `agy` + `codex`) hard-negative consensus.
    """
    if snap_to_component and hybrid_vision_tier1:
        raise ValueError("Component snapping requires two independent teachers on every strip")
    pack_root = Path(pack_dir)
    out_root = Path(out_dir)
    ruler_dir = out_root / "ruler_copies"
    cache_a_dir = out_root / "teacher_cache" / "agy"
    cache_b_dir = out_root / "teacher_cache" / "codex"
    ruler_dir.mkdir(parents=True, exist_ok=True)
    cache_a_dir.mkdir(parents=True, exist_ok=True)
    cache_b_dir.mkdir(parents=True, exist_ok=True)

    run_a = teacher_a_runner or (lambda rpng, sz: run_teacher_agy(rpng, sz, model=agy_model))
    run_b = teacher_b_runner or (lambda rpng, sz: run_teacher_codex(rpng, sz, model=codex_model))

    def _process_one(idx: int, row: dict[str, Any]) -> tuple[int, dict[str, Any], dict[str, Any], dict[str, Any]]:
        sid = v2_train.row_strip_id(row, idx)
        clean_png = v2_train.resolve_image_path(pack_root, row)
        img = common.load_image_rgb(clean_png)
        img_sha = file_sha256(clean_png)
        ruler_png = ruler_dir / f"{sid}_ruler.png"
        if not ruler_png.is_file():
            draw_pixel_ruler_copy(clean_png, ruler_png)

        call_stats = {"codex_invoked": False, "tier1_shortcut": False, "codex_limit_error": False}

        res_a = _load_or_run_teacher_cached(
            cache_a_dir / f"{sid}.json",
            image_sha256=img_sha,
            model=agy_model,
            runner_fn=lambda: run_a(ruler_png, img.size),
        )
        geom = v2_train.extract_geometry(row)

        if hybrid_vision_tier1 and res_a.get("ok") and _eligible_for_hybrid_tier1(row):
            t1 = reconcile_tier1_vision_agy(
                img,
                res_a["boxes"],
                row["vision_crop_markers"],
                center_tol_px=tier1_center_tol_px,
                to_pdf=geom[3] if geom is not None else None,
                crop_bounds=geom[0] if geom is not None else None,
                scan_size=geom[1] if geom is not None else None,
                frame=geom[2] if geom is not None else (0.0, 0.0, 1.0, 1.0),
            )
            if t1["accepted"]:
                call_stats["tier1_shortcut"] = True
                return idx, row, t1, call_stats

        call_stats["codex_invoked"] = True
        res_b = _load_or_run_teacher_cached(
            cache_b_dir / f"{sid}.json",
            image_sha256=img_sha,
            model=codex_model,
            runner_fn=lambda: run_b(ruler_png, img.size),
        )
        if not res_b.get("ok") and _LIMIT_ERROR_RE.search(str(res_b.get("error") or "")):
            call_stats["codex_limit_error"] = True

        if not res_a.get("ok") or not res_b.get("ok"):
            rec = {
                "status": "disagreed",
                "accepted": False,
                "crop_px_markers": [],
                "gt_pdf_markers": [],
                "reason": "teacher_call_failed",
                "details": {"err_a": res_a.get("error"), "err_b": res_b.get("error")},
            }
        else:
            rec = reconcile_teacher_boxes(
                img,
                res_a["boxes"],
                res_b["boxes"],
                vision_boxes=row.get("vision_crop_markers"),
                center_tol_px=center_tol_px,
                require_dual_teacher=True,
                snap_to_component=snap_to_component,
                min_w_pt=common.V2_MIN_INK_W_PT if snap_to_component else common.MIN_GLYPH_W_PT,
                to_pdf=geom[3] if geom is not None else None,
                crop_bounds=geom[0] if geom is not None else None,
                scan_size=geom[1] if geom is not None else None,
                frame=geom[2] if geom is not None else (0.0, 0.0, 1.0, 1.0),
            )
        return idx, row, rec, call_stats

    ordered_results: list[tuple[int, dict[str, Any], dict[str, Any], dict[str, Any]]] = []
    with ThreadPoolExecutor(max_workers=max(1, int(workers))) as pool:
        futs = [pool.submit(_process_one, idx, row) for idx, row in enumerate(rows)]
        for fut in as_completed(futs):
            ordered_results.append(fut.result())
    ordered_results.sort(key=lambda item: item[0])

    accepted_rows: list[dict[str, Any]] = []
    rejected_rows: list[dict[str, Any]] = []
    status_counts: Counter[str] = Counter()
    codex_invoked = 0
    tier1_shortcuts = 0
    codex_limit_errors = 0

    for _idx, row, rec, cstats in ordered_results:
        status_counts[rec["status"]] += 1
        if cstats["codex_invoked"]:
            codex_invoked += 1
        if cstats["tier1_shortcut"]:
            tier1_shortcuts += 1
        if cstats["codex_limit_error"]:
            codex_limit_errors += 1
        annotated = sanitize_row_privacy(dict(row))
        annotated["consensus_status"] = rec["status"]
        annotated["consensus_reason"] = rec["reason"]
        if rec["accepted"]:
            annotated["crop_px_markers"] = rec["crop_px_markers"]
            annotated["gt_pdf_markers"] = rec["gt_pdf_markers"]
            accepted_rows.append(annotated)
        else:
            annotated["consensus_details"] = rec.get("details", {})
            rejected_rows.append(annotated)

    write_jsonl_atomic(out_root / "accepted.jsonl", accepted_rows)
    write_jsonl_atomic(out_root / "rejected.jsonl", rejected_rows)

    audit_sheets: list[str] = []
    if render_sheets and accepted_rows:
        sheet_paths = render_audit_contact_sheets(
            accepted_rows, pack_root, out_root / "audit_sheets", max_per_sheet=max_per_sheet
        )
        audit_sheets = [str(p) for p in sheet_paths]

    summary = {
        "total": len(rows),
        "accepted": len(accepted_rows),
        "rejected": len(rejected_rows),
        "hybrid_vision_tier1": bool(hybrid_vision_tier1),
        "tier1_shortcuts": tier1_shortcuts,
        "codex_invoked": codex_invoked,
        "codex_limit_errors": codex_limit_errors,
        "status_counts": dict(sorted(status_counts.items())),
        "audit_sheets": audit_sheets,
    }
    write_json_atomic(out_root / "label_summary.json", summary)
    return summary


# ---------------------------------------------------------------------------
# Cross-split overlap/dHash checks & frozen Colab pack builder
# ---------------------------------------------------------------------------

def check_cross_split_overlaps(
    split_rows: dict[str, Sequence[dict[str, Any]]],
    pack_dirs: dict[str, Path],
    *,
    dhash_threshold: int = DEFAULT_DHASH_THRESHOLD,
    reserved_work_keys: Iterable[str] = (),
    require_image_coverage: bool = True,
) -> dict[str, Any]:
    """Enforce zero work_key, PNG SHA-256, decoded-RGB SHA-256, and dHash overlaps across splits.

    Fails with `UNVERIFIED` when `require_image_coverage=True` and any split has 0 checked images.
    """
    reserved_set = {str(k).strip() for k in reserved_work_keys if str(k).strip()}
    per_split: dict[str, dict[str, Any]] = {}
    total_crops_checked = 0

    for split_name, rows in split_rows.items():
        base = pack_dirs[split_name]
        wkeys: set[str] = set()
        shas: set[str] = set()
        rgb_shas: set[str] = set()
        dhashes: dict[str, str] = {}  # strip_id -> dhash
        crops_checked = 0
        for idx, row in enumerate(rows):
            sid = v2_train.row_strip_id(row, idx)
            wk = str(row.get("work_key") or row.get("key") or "").strip()
            if not wk:
                raise ValueError(f"{split_name}[{idx}] ({sid}): missing work_key/key")
            if wk in reserved_set:
                raise ValueError(
                    f"{split_name}[{idx}] ({sid}): work_key {wk!r} belongs to a reserved/holdout/fresh-test split"
                )
            wkeys.add(wk)

            img_path = v2_train.resolve_image_path(base, row)
            if not img_path.is_file():
                raise FileNotFoundError(f"{split_name}[{idx}] ({sid}): missing image {img_path}")
            sha = file_sha256(img_path).lower()
            shas.add(sha)
            img = common.load_image_rgb(img_path)
            rgb_shas.add(decoded_rgb_sha256(img_path))
            dhashes[sid] = common.dhash_image(img).lower()
            crops_checked += 1
            total_crops_checked += 1

        if require_image_coverage and crops_checked == 0:
            raise ValueError(
                f"UNVERIFIED: split {split_name!r} has 0 checked images (refusing 0-coverage overlap pass)"
            )

        per_split[split_name] = {
            "work_keys": sorted(wkeys),
            "image_sha256": sorted(shas),
            "decoded_rgb_sha256": sorted(rgb_shas),
            "dhashes": sorted(set(dhashes.values())),
            "crops_image_checked": crops_checked,
            "_dhash_by_sid": dhashes,
        }

    names = list(split_rows.keys())
    for i, s1 in enumerate(names):
        for s2 in names[i + 1 :]:
            wk_ov = set(per_split[s1]["work_keys"]) & set(per_split[s2]["work_keys"])
            if wk_ov:
                raise ValueError(
                    f"Cross-split work_key overlap between {s1!r} and {s2!r}: {sorted(wk_ov)[:5]}"
                )
            sha_ov = set(per_split[s1]["image_sha256"]) & set(per_split[s2]["image_sha256"])
            if sha_ov:
                raise ValueError(
                    f"Cross-split image_sha256 overlap between {s1!r} and {s2!r}: {sorted(sha_ov)[:5]}"
                )
            rgb_ov = set(per_split[s1]["decoded_rgb_sha256"]) & set(per_split[s2]["decoded_rgb_sha256"])
            if rgb_ov:
                raise ValueError(
                    f"Cross-split decoded_rgb_sha256 overlap between {s1!r} and {s2!r}: {sorted(rgb_ov)[:5]}"
                )
            # Pairwise dHash near-duplicate check (<= dhash_threshold).
            d1 = per_split[s1]["_dhash_by_sid"]
            d2 = per_split[s2]["_dhash_by_sid"]
            for sid1, h1 in d1.items():
                for sid2, h2 in d2.items():
                    dist = common.hamming_hex(h1, h2)
                    if dist <= int(dhash_threshold):
                        raise ValueError(
                            f"Cross-split dHash near-duplicate (hamming={dist} <= {dhash_threshold}) "
                            f"between {s1}:{sid1} ({h1}) and {s2}:{sid2} ({h2})"
                        )

    cleaned = {
        s: {
            "work_keys": data["work_keys"],
            "image_sha256": data["image_sha256"],
            "decoded_rgb_sha256": data["decoded_rgb_sha256"],
            "dhashes": data["dhashes"],
            "crops_image_checked": data["crops_image_checked"],
        }
        for s, data in per_split.items()
    }
    return {
        "status": "DISJOINT_OK" if total_crops_checked > 0 else "UNVERIFIED",
        "per_split": cleaned,
        "crops_image_checked": total_crops_checked,
        "dhash_threshold": int(dhash_threshold),
        "overlaps": {
            "work_keys": 0,
            "image_sha256": 0,
            "decoded_rgb_sha256": 0,
            "dhash_near_dups": 0,
        },
    }


def _pack_images_tar(
    row_groups: Sequence[tuple[Sequence[dict[str, Any]], Path]],
    tar_path: Path,
) -> tuple[dict[str, str], list[list[dict[str, Any]]]]:
    """Pack all referenced strip PNGs strictly under `images/<name>` into `images.tar`.

    Returns `(rel_to_sha256, rewritten_row_groups)` where every row's `image_rel` is normalized
    to `images/<filename>` and stripped of private metadata.
    """
    staged_files: dict[str, tuple[Path, str]] = {}  # arcname -> (src_path, sha256)
    rewritten_groups: list[list[dict[str, Any]]] = []

    for rows, base_dir in row_groups:
        rewritten: list[dict[str, Any]] = []
        for idx, raw_row in enumerate(rows):
            sid = v2_train.row_strip_id(raw_row, idx)
            src_path = v2_train.resolve_image_path(base_dir, raw_row)
            if not src_path.is_file():
                raise FileNotFoundError(f"Cannot pack missing image for {sid!r}: {src_path}")
            sha = file_sha256(src_path).lower()
            declared_sha = str(raw_row.get("image_sha256") or "").strip().lower()
            if declared_sha and declared_sha != sha:
                raise ValueError(
                    f"Image SHA-256 mismatch for {sid!r} ({src_path}): "
                    f"row declares {declared_sha}, actual file hashes to {sha}"
                )
            name = src_path.name
            if not name or "/" in name or "\\" in name or name in (".", ".."):
                raise ValueError(f"Unsafe image filename for {sid!r}: {name!r}")
            arcname = f"images/{name}"
            if arcname in staged_files:
                prev_path, prev_sha = staged_files[arcname]
                if prev_sha != sha:
                    raise ValueError(
                        f"Duplicate image basename {arcname!r} with differing bytes: {prev_path} vs {src_path}"
                    )
            else:
                staged_files[arcname] = (src_path, sha)
            clean_row = sanitize_row_privacy(dict(raw_row))
            clean_row["image_rel"] = arcname
            clean_row.pop("image", None)
            clean_row["image_sha256"] = sha
            rewritten.append(clean_row)
        rewritten_groups.append(rewritten)

    tar_path.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(tar_path, "w") as tf:
        for arcname in sorted(staged_files.keys()):
            src_path, _ = staged_files[arcname]
            tinfo = tf.gettarinfo(str(src_path), arcname=arcname)
            tinfo.uid = 0
            tinfo.gid = 0
            tinfo.uname = "root"
            tinfo.gname = "root"
            with src_path.open("rb") as fh:
                tf.addfile(tinfo, fh)

    return {k: v[1] for k, v in staged_files.items()}, rewritten_groups


def _select_parity_subset(val_rows: Sequence[dict[str, Any]], count: int = v2_train.MIN_PARITY_STRIPS) -> list[dict[str, Any]]:
    """Deterministically select >= `count` validation strips covering positive markers and hard negatives."""
    if len(val_rows) < count:
        raise ValueError(f"val.jsonl has only {len(val_rows)} rows; need >= {count} strips for parity.jsonl")
    pos = [r for r in val_rows if isinstance(r.get("gt_pdf_markers"), list) and len(r["gt_pdf_markers"]) > 0]
    neg = [r for r in val_rows if not (isinstance(r.get("gt_pdf_markers"), list) and len(r["gt_pdf_markers"]) > 0)]
    if not pos:
        raise ValueError("Cannot select parity.jsonl: val.jsonl has 0 positive GT strips")
    if len(val_rows) == count:
        return list(val_rows)
    n_neg = min(len(neg), max(2, count // 5))
    n_pos = min(len(pos), count - n_neg)
    if n_pos + n_neg < count:
        n_neg = min(len(neg), count - n_pos)
    chosen = pos[:n_pos] + neg[:n_neg]
    return chosen[:count]


def build_pack(
    *,
    mode: str,
    out_dir: Path,
    model_id: str = v2_train.DEFAULT_MODEL_ID,
    revision: str = v2_train.DEFAULT_REVISION,
    coord_mode: str = "qwen25_abs",
    patch_size: int | None = None,
    lora_scope: str = "llm_only",
    min_pixels: int = common.V2_MIN_PIXELS,
    max_pixels: int = common.V2_MAX_PIXELS,
    enable_thinking: bool = False,
    epochs: int | None = None,
    rank: int = 32,
    lora_alpha: int = 64,
    lora_dropout: float = 0.05,
    lr: float = 1e-4,
    weight_decay: float = 0.01,
    grad_accum: int | None = None,
    warmup_ratio: float = 0.08,
    min_lr_ratio: float = 0.1,
    neg_weight: float = 0.35,
    seed: int = 42,
    save_every: int = 25,
    max_new_tokens: int = 512,
    # Dataset inputs by mode:
    probe_rows: Sequence[dict[str, Any]] | None = None,
    probe_base_dir: Path | None = None,
    probe_models: Sequence[dict[str, Any]] | None = None,
    train_rows: Sequence[dict[str, Any]] | None = None,
    train_base_dir: Path | None = None,
    shifted_rows: Sequence[dict[str, Any]] | None = None,
    shifted_base_dir: Path | None = None,
    unseen_rows: Sequence[dict[str, Any]] | None = None,
    unseen_base_dir: Path | None = None,
    val_rows: Sequence[dict[str, Any]] | None = None,
    val_base_dir: Path | None = None,
    parity_rows: Sequence[dict[str, Any]] | None = None,
    parity_base_dir: Path | None = None,
    # Split & gate hygiene inputs:
    diagnostic_work_keys: Iterable[str] = W49_DIAGNOSTIC_KEYS,
    sealed_fresh_test_keys: Iterable[str] = (),
    reserved_holdout_keys: Iterable[str] = (),
    gate_receipts_path: Path | None = None,
    allow_missing_gate_receipts: bool = False,
    dhash_threshold: int = DEFAULT_DHASH_THRESHOLD,
    keep_images_dir: bool = False,
) -> dict[str, Any]:
    """Assemble, validate, freeze, and round-trip verify a `note-link-vlm-v2` Colab pack."""
    if mode not in pack_remote.VALID_NOTE_LINK_VLM_V2_MODES:
        raise ValueError(
            f"Unsupported pack mode {mode!r}; expected one of {pack_remote.VALID_NOTE_LINK_VLM_V2_MODES}"
        )
    pinned_rev = v2_train.require_pinned_revision(model_id, revision)
    resolved_patch = (
        int(patch_size) if patch_size is not None else v2_train.default_patch_size_for_coord_mode(coord_mode)
    )

    out_root = Path(out_dir)
    out_root.parent.mkdir(parents=True, exist_ok=True)
    stage_parent = Path(tempfile.mkdtemp(dir=out_root.parent, prefix=f".{out_root.name}.build-"))
    build_root = stage_parent / out_root.name
    build_root.mkdir(parents=True, exist_ok=True)

    try:
        # Copy canonical runtime modules into the frozen pack.
        shutil.copy2(HERE / "note_link_vlm_common.py", build_root / "note_link_vlm_common.py")
        shutil.copy2(COLAB_DIR / "note_link_vlm_v2_train.py", build_root / "note_link_vlm_v2_train.py")
        # The trainer re-runs the independent Gate-2 v3 verifier from inside the pack (gate_receipts gate2_v3).
        shutil.copy2(HERE / "verify_gate2_v3.py", build_root / "verify_gate2_v3.py")
        shutil.copy2(HERE / "gate2_v3_spec.json", build_root / "gate2_v3_spec.json")

        diag_keys = sorted({str(k).strip() for k in diagnostic_work_keys if str(k).strip()})
        fresh_keys = sorted({str(k).strip() for k in sealed_fresh_test_keys if str(k).strip()})
        holdout_keys = sorted(
            {str(k).strip() for k in reserved_holdout_keys if str(k).strip()} - set(fresh_keys) - set(diag_keys)
        )
        all_forbidden_for_data = set(fresh_keys) | set(holdout_keys)
        # Synthetic glyph rows may enter only train_full's train split (plan §3.3).
        synthetic_summary = validate_synthetic_glyph_rows({
            ("train" if mode == "train_full" else f"{mode}_train"): train_rows or (),
            "shifted": shifted_rows or (),
            "unseen": unseen_rows or (),
            "val": val_rows or (),
            "parity": parity_rows or (),
            "probe": probe_rows or (),
        })

        pack_meta: dict[str, Any] = {
            "pack_type": "note-link-vlm-v2",
            "mode": mode,
            "script": "note_link_vlm_v2_train.py",
            "pip": list(pack_remote.DEFAULT_NOTE_LINK_VLM_V2_PIP),
            "model": str(model_id),
            "model_id": str(model_id),
            "revision": pinned_rev,
            "coord_mode": str(coord_mode),
            "patch_size": resolved_patch,
            "min_pixels": int(min_pixels),
            "max_pixels": int(max_pixels),
            "enable_thinking": bool(enable_thinking),
            "max_new_tokens": int(max_new_tokens),
        }

        frozen_top_files: list[str] = [
            "colab-pack.json",
            "note_link_vlm_common.py",
            "note_link_vlm_v2_train.py",
            "verify_gate2_v3.py",
            "gate2_v3_spec.json",
            "split_manifest.json",
            "images.tar",
        ]

        if mode == "zero_shot_probe":
            if not probe_rows or probe_base_dir is None:
                raise ValueError("zero_shot_probe requires non-empty probe_rows and probe_base_dir")
            models_list = [dict(m) for m in (probe_models if probe_models is not None else PROBE_MODELS)]
            if not models_list:
                raise ValueError("probe_models must be non-empty")
            seen_mk: set[str] = set()
            for spec in models_list:
                mk = str(spec.get("key") or "").strip()
                if not mk or mk in seen_mk:
                    raise ValueError(f"Invalid or duplicate probe model key: {mk!r}")
                seen_mk.add(mk)
                v2_train.require_pinned_revision(str(spec.get("model_id", "")), spec.get("revision"))
                if spec.get("coord_mode") not in v2_train.VALID_COORD_MODES:
                    raise ValueError(f"Invalid coord_mode in probe_models[{mk!r}]: {spec.get('coord_mode')!r}")

            ov = check_cross_split_overlaps(
                {"probe": probe_rows},
                {"probe": Path(probe_base_dir)},
                dhash_threshold=dhash_threshold,
                reserved_work_keys=all_forbidden_for_data,
            )
            _, (rewritten_probe,) = _pack_images_tar([(probe_rows, Path(probe_base_dir))], build_root / "images.tar")
            write_jsonl_atomic(build_root / "probe.jsonl", rewritten_probe)
            write_json_atomic(build_root / "probe_models.json", models_list)
            frozen_top_files.extend(["probe.jsonl", "probe_models.json"])

            split_manifest = {
                "split_verified": True,
                "dhash_checked": True,
                "dhash_threshold": int(dhash_threshold),
                "overlaps": ov["overlaps"],
                "splits": {
                    "probe": ov["per_split"]["probe"],
                    "diagnostic": {"work_keys": diag_keys},
                    "sealed_fresh_test": {"work_keys": fresh_keys},
                    **({"reserved_holdouts": {"work_keys": holdout_keys}} if holdout_keys else {}),
                },
            }
            write_json_atomic(build_root / "split_manifest.json", split_manifest)

        elif mode == "dry_run_overfit":
            if not train_rows or train_base_dir is None:
                raise ValueError("dry_run_overfit requires non-empty train_rows and train_base_dir")
            if not shifted_rows or shifted_base_dir is None:
                raise ValueError("dry_run_overfit requires non-empty shifted_rows and shifted_base_dir")
            if not unseen_rows or unseen_base_dir is None:
                raise ValueError("dry_run_overfit requires non-empty unseen_rows and unseen_base_dir")

            # Cross-split check between train and unseen (shifted intentionally shares pages with train).
            ov_tu = check_cross_split_overlaps(
                {"train": train_rows, "unseen": unseen_rows},
                {"train": Path(train_base_dir), "unseen": Path(unseen_base_dir)},
                dhash_threshold=dhash_threshold,
                reserved_work_keys=all_forbidden_for_data | set(diag_keys),
            )
            # Ensure shifted rows also never come from forbidden holdouts.
            for idx, sr in enumerate(shifted_rows):
                wk = str(sr.get("work_key") or sr.get("key") or "").strip()
                if wk in (all_forbidden_for_data | set(diag_keys)):
                    raise ValueError(f"dry_run_shifted[{idx}] work_key {wk!r} overlaps reserved holdout/fresh test/diagnostic")

            _, (rewritten_train, rewritten_shifted, rewritten_unseen) = _pack_images_tar(
                [
                    (train_rows, Path(train_base_dir)),
                    (shifted_rows, Path(shifted_base_dir)),
                    (unseen_rows, Path(unseen_base_dir)),
                ],
                build_root / "images.tar",
            )
            write_jsonl_atomic(build_root / "dry_run_train.jsonl", rewritten_train)
            write_jsonl_atomic(build_root / "dry_run_shifted.jsonl", rewritten_shifted)
            write_jsonl_atomic(build_root / "dry_run_unseen.jsonl", rewritten_unseen)
            frozen_top_files.extend(["dry_run_train.jsonl", "dry_run_shifted.jsonl", "dry_run_unseen.jsonl"])

            pack_meta.update(
                {
                    "lora_scope": str(lora_scope),
                    "epochs": int(epochs if epochs is not None else 20),
                    "rank": int(rank),
                    "lora_alpha": int(lora_alpha),
                    "lora_dropout": float(lora_dropout),
                    "lr": float(lr),
                    "weight_decay": float(weight_decay),
                    "grad_accum": int(grad_accum if grad_accum is not None else 4),
                    "warmup_ratio": float(warmup_ratio),
                    "min_lr_ratio": float(min_lr_ratio),
                    "neg_weight": float(neg_weight),
                    "seed": int(seed),
                }
            )
            split_manifest = {
                "split_verified": True,
                "dhash_checked": True,
                "dhash_threshold": int(dhash_threshold),
                "overlaps": ov_tu["overlaps"],
                "splits": {
                    "train": ov_tu["per_split"]["train"],
                    "val": ov_tu["per_split"]["unseen"],
                    "diagnostic": {"work_keys": diag_keys},
                    "sealed_fresh_test": {"work_keys": fresh_keys},
                    **({"reserved_holdouts": {"work_keys": holdout_keys}} if holdout_keys else {}),
                },
            }
            write_json_atomic(build_root / "split_manifest.json", split_manifest)

        elif mode == "train_full":
            if not train_rows or train_base_dir is None:
                raise ValueError("train_full requires non-empty train_rows and train_base_dir")
            if not val_rows or val_base_dir is None:
                raise ValueError("train_full requires non-empty val_rows and val_base_dir")
            if not diag_keys:
                raise ValueError("train_full requires non-empty diagnostic_work_keys for split_manifest.json")
            if not fresh_keys:
                raise ValueError("train_full requires non-empty sealed_fresh_test_keys for split_manifest.json")

            resolved_parity_rows = (
                list(parity_rows) if parity_rows is not None else _select_parity_subset(val_rows)
            )
            resolved_parity_base = Path(parity_base_dir) if parity_base_dir is not None else Path(val_base_dir)
            if len(resolved_parity_rows) < v2_train.MIN_PARITY_STRIPS:
                raise ValueError(
                    f"train_full requires parity.jsonl with >= {v2_train.MIN_PARITY_STRIPS} strips, "
                    f"got {len(resolved_parity_rows)}"
                )

            ov_tv = check_cross_split_overlaps(
                {"train": train_rows, "val": val_rows},
                {"train": Path(train_base_dir), "val": Path(val_base_dir)},
                dhash_threshold=dhash_threshold,
                reserved_work_keys=all_forbidden_for_data | set(diag_keys),
            )
            ov_tp = check_cross_split_overlaps(
                {"train": train_rows, "parity": resolved_parity_rows},
                {"train": Path(train_base_dir), "parity": resolved_parity_base},
                dhash_threshold=dhash_threshold,
                reserved_work_keys=all_forbidden_for_data | set(diag_keys),
            )
            merged_val_split = {
                "work_keys": sorted(
                    set(ov_tv["per_split"]["val"]["work_keys"]) | set(ov_tp["per_split"]["parity"]["work_keys"])
                ),
                "image_sha256": sorted(
                    set(ov_tv["per_split"]["val"]["image_sha256"]) | set(ov_tp["per_split"]["parity"]["image_sha256"])
                ),
                "dhashes": sorted(
                    set(ov_tv["per_split"]["val"]["dhashes"]) | set(ov_tp["per_split"]["parity"]["dhashes"])
                ),
            }

            _, (rewritten_train, rewritten_val, rewritten_parity) = _pack_images_tar(
                [
                    (train_rows, Path(train_base_dir)),
                    (val_rows, Path(val_base_dir)),
                    (resolved_parity_rows, resolved_parity_base),
                ],
                build_root / "images.tar",
            )
            write_jsonl_atomic(build_root / "train.jsonl", rewritten_train)
            write_jsonl_atomic(build_root / "val.jsonl", rewritten_val)
            write_jsonl_atomic(build_root / "parity.jsonl", rewritten_parity)
            frozen_top_files.extend(["train.jsonl", "val.jsonl", "parity.jsonl"])

            pack_meta.update(
                {
                    "lora_scope": str(lora_scope),
                    "epochs": int(epochs if epochs is not None else 3),
                    "rank": int(rank),
                    "lora_alpha": int(lora_alpha),
                    "lora_dropout": float(lora_dropout),
                    "lr": float(lr),
                    "weight_decay": float(weight_decay),
                    "grad_accum": int(grad_accum if grad_accum is not None else 8),
                    "warmup_ratio": float(warmup_ratio),
                    "min_lr_ratio": float(min_lr_ratio),
                    "neg_weight": float(neg_weight),
                    "seed": int(seed),
                    "save_every": int(save_every),
                    "resume": True,
                }
            )
            split_manifest = {
                "split_verified": True,
                "dhash_checked": True,
                "dhash_threshold": int(dhash_threshold),
                "overlaps": ov_tv["overlaps"],
                "synthetic_glyph": synthetic_summary,
                "splits": {
                    "train": ov_tv["per_split"]["train"],
                    "val": merged_val_split,
                    "diagnostic": {"work_keys": diag_keys},
                    "sealed_fresh_test": {"work_keys": fresh_keys},
                    **({"reserved_holdouts": {"work_keys": holdout_keys}} if holdout_keys else {}),
                },
            }
            write_json_atomic(build_root / "split_manifest.json", split_manifest)

            if gate_receipts_path is not None:
                gp = Path(gate_receipts_path)
                if not gp.is_file():
                    raise FileNotFoundError(f"Missing gate_receipts.json: {gp}")
                shutil.copy2(gp, build_root / "gate_receipts.json")
                frozen_top_files.append("gate_receipts.json")
            elif not allow_missing_gate_receipts:
                raise ValueError(
                    "train_full requires --gate-receipts (verified Gate-1 dry_run + Gate-2 mlx_parity receipts)"
                )

        write_json_atomic(build_root / "colab-pack.json", pack_meta)

        # Write freeze.json covering every verified top-level file + images.tar.
        unique_frozen = sorted(set(frozen_top_files))
        freeze_files = {rel: file_sha256(build_root / rel) for rel in unique_frozen}
        write_json_atomic(build_root / "freeze.json", {"files": freeze_files})

        # Round-trip verification through `run_pack_remote.stage_note_link_vlm_v2_local` + `v2_train` validators!
        preflight_report: dict[str, Any] = {}
        with tempfile.TemporaryDirectory(prefix="v2-pack-roundtrip-") as tmp_s:
            tmp_stage_root = Path(tmp_s) / "stage"
            tmp_res = Path(tmp_s) / "results"
            staged_dir, staged_meta, input_id = pack_remote.stage_note_link_vlm_v2_local(
                build_root, tmp_stage_root
            )
            # Ensure Colab command builder accepts the staged metadata cleanly.
            cmd = pack_remote.build_note_link_vlm_v2_cmd(staged_dir, tmp_res, staged_meta, input_id=input_id)
            preflight_report["colab_cmd_preview"] = cmd[:8]

            if mode == "zero_shot_probe":
                p_rows = v2_train.load_jsonl(staged_dir / "probe.jsonl")
                preflight_report["probe"] = v2_train.preflight_dataset_rows(
                    p_rows,
                    staged_dir,
                    split_name="probe",
                    require_geometry=True,
                    require_targets=False,
                    require_gt=False,
                    coord_mode=coord_mode,
                    patch_size=resolved_patch,
                    min_pixels=min_pixels,
                    max_pixels=max_pixels,
                )
            elif mode == "dry_run_overfit":
                tr_rows = v2_train.load_jsonl(staged_dir / "dry_run_train.jsonl")
                sh_rows = v2_train.load_jsonl(staged_dir / "dry_run_shifted.jsonl")
                un_rows = v2_train.load_jsonl(staged_dir / "dry_run_unseen.jsonl")
                tr_pf = v2_train.preflight_dataset_rows(
                    tr_rows,
                    staged_dir,
                    split_name="dry_run_train",
                    require_geometry=True,
                    require_targets=True,
                    require_gt=True,
                    coord_mode=coord_mode,
                    patch_size=resolved_patch,
                    min_pixels=min_pixels,
                    max_pixels=max_pixels,
                )
                if tr_pf["hard_negative_targets"] < 4:
                    raise ValueError(
                        f"dry_run_train requires >= 4 hard-negative [] strips, got {tr_pf['hard_negative_targets']}"
                    )
                if tr_pf["total_gt_boxes"] < 1:
                    raise ValueError("dry_run_train requires >= 1 positive gt_pdf_markers box")
                preflight_report["train"] = tr_pf
                preflight_report["shifted"] = v2_train.preflight_dataset_rows(
                    sh_rows,
                    staged_dir,
                    split_name="dry_run_shifted",
                    require_geometry=True,
                    require_targets=False,
                    require_gt=True,
                    coord_mode=coord_mode,
                    patch_size=resolved_patch,
                )
                preflight_report["shift_verification"] = v2_train.verify_shifted_split(
                    tr_rows, sh_rows, staged_dir
                )
                preflight_report["unseen"] = v2_train.preflight_dataset_rows(
                    un_rows,
                    staged_dir,
                    split_name="dry_run_unseen",
                    require_geometry=True,
                    require_targets=False,
                    require_gt=True,
                    coord_mode=coord_mode,
                    patch_size=resolved_patch,
                )
                preflight_report["unseen_verification"] = v2_train.verify_disjoint_unseen_split(
                    tr_rows, un_rows, staged_dir
                )
            elif mode == "train_full":
                tr_rows = v2_train.load_jsonl(staged_dir / "train.jsonl")
                va_rows = v2_train.load_jsonl(staged_dir / "val.jsonl")
                pa_rows = v2_train.load_jsonl(staged_dir / "parity.jsonl")
                v2_train.validate_split_manifest(
                    staged_dir, train_rows=tr_rows, val_rows=va_rows, parity_rows=pa_rows
                )
                if gate_receipts_path is not None:
                    v2_train.validate_gate_receipts(
                        staged_dir,
                        model_id=model_id,
                        revision=pinned_rev,
                        coord_mode=coord_mode,
                        min_pixels=min_pixels,
                        max_pixels=max_pixels,
                        enable_thinking=enable_thinking,
                    )
                preflight_report["train"] = v2_train.preflight_dataset_rows(
                    tr_rows,
                    staged_dir,
                    split_name="train",
                    require_geometry=True,
                    require_targets=True,
                    require_gt=False,
                    coord_mode=coord_mode,
                    patch_size=resolved_patch,
                    min_pixels=min_pixels,
                    max_pixels=max_pixels,
                )
                va_pf = v2_train.preflight_dataset_rows(
                    va_rows,
                    staged_dir,
                    split_name="val",
                    require_geometry=True,
                    require_targets=False,
                    require_gt=True,
                    coord_mode=coord_mode,
                    patch_size=resolved_patch,
                )
                if va_pf["total_gt_boxes"] < 1:
                    raise ValueError("train_full val.jsonl must contain >= 1 positive gt_pdf_markers box")
                preflight_report["val"] = va_pf
                pa_pf = v2_train.preflight_dataset_rows(
                    pa_rows,
                    staged_dir,
                    split_name="parity",
                    require_geometry=True,
                    require_targets=False,
                    require_gt=True,
                    coord_mode=coord_mode,
                    patch_size=resolved_patch,
                )
                if pa_pf["total_gt_boxes"] < 1:
                    raise ValueError("train_full parity.jsonl must contain >= 1 positive gt_pdf_markers box")
                preflight_report["parity"] = pa_pf

            if keep_images_dir:
                shutil.copytree(staged_dir / "images", build_root / "images", dirs_exist_ok=True)

        # Promote verified frozen pack atomically only after ALL checks passed.
        if out_root.exists():
            shutil.rmtree(out_root)
        shutil.move(str(build_root), str(out_root))
    finally:
        shutil.rmtree(stage_parent, ignore_errors=True)

    return {
        "pack_dir": str(out_root),
        "mode": mode,
        "input_id": input_id,
        "frozen_files": unique_frozen,
        "preflight": preflight_report,
    }


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def _parse_stratum_quotas(raw: str | None) -> dict[str, int] | None:
    if not raw:
        return None
    s = raw.strip()
    if s.startswith("{"):
        parsed = json.loads(s)
        return {str(k): int(v) for k, v in parsed.items()}
    quotas: dict[str, int] = {}
    for part in s.split(","):
        part = part.strip()
        if not part:
            continue
        k, v = part.split("=", 1)
        quotas[k.strip()] = int(v.strip())
    return quotas


def _cmd_render_strips(args: argparse.Namespace) -> int:
    verified = load_and_verify_v2_splits(
        maintenance_dir=Path(args.maintenance_dir) if args.maintenance_dir else None,
        splits_path=Path(args.splits_json) if args.splits_json else None,
        zotero_db=Path(args.zotero_db) if args.zotero_db else None,
    )
    pool = verified["train_works"] if args.split == "train" else verified["val_works"]
    keys = [k.strip() for k in args.work_keys.split(",") if k.strip()] if args.work_keys else None
    quotas = _parse_stratum_quotas(args.stratum_quotas)
    selected = select_works(
        pool,
        work_keys=keys,
        stratum_quotas=quotas,
        max_works=args.max_works,
        seed=args.seed,
    )
    out_dir = Path(args.out)
    rows = render_strips_for_works(
        selected,
        split=args.split,
        out_dir=out_dir,
        pages_per_work=args.pages_per_work,
        max_strips_per_page=args.max_strips_per_page,
        max_tile_px=args.max_tile_px,
        tile_factor=args.tile_factor,
        zotero_storage=Path(args.zotero_storage) if args.zotero_storage else None,
        strip_bin=Path(args.strip_bin) if args.strip_bin else None,
        seed=args.seed,
    )
    out_jsonl = Path(args.out_jsonl) if args.out_jsonl else (out_dir / f"{args.split}_strips.jsonl")
    write_jsonl_atomic(out_jsonl, rows)
    print(
        json.dumps(
            {
                "split": args.split,
                "works_selected": len(selected),
                "strips_rendered": len(rows),
                "out_jsonl": str(out_jsonl),
            },
            indent=2,
        )
    )
    return 0


def _cmd_label_strips(args: argparse.Namespace) -> int:
    in_jsonl = Path(args.strips_jsonl)
    pack_dir = Path(args.pack_dir) if args.pack_dir else in_jsonl.parent
    rows = load_jsonl(in_jsonl)
    summary = label_strips(
        rows,
        pack_dir=pack_dir,
        out_dir=Path(args.out),
        workers=args.workers,
        center_tol_px=args.center_tol_px,
        snap_to_component=args.snap_to_component,
        hybrid_vision_tier1=args.hybrid_vision_tier1,
        tier1_center_tol_px=args.tier1_center_tol_px,
        agy_model=args.agy_model,
        codex_model=args.codex_model,
        render_sheets=not args.no_audit_sheets,
        max_per_sheet=args.max_per_sheet,
    )
    print(json.dumps(summary, indent=2))
    return 0


def _cmd_build_pack(args: argparse.Namespace) -> int:
    diag_keys = list(W49_DIAGNOSTIC_KEYS)
    fresh_keys: list[str] = []
    holdout_keys: list[str] = []
    if not args.skip_maintenance_lookup:
        verified = load_and_verify_v2_splits(
            maintenance_dir=Path(args.maintenance_dir) if args.maintenance_dir else None,
            splits_path=Path(args.splits_json) if args.splits_json else None,
            zotero_db=Path(args.zotero_db) if args.zotero_db else None,
        )
        diag_keys = verified["diagnostic_keys"]
        fresh_keys = verified["sealed_fresh_test_keys"]
        holdout_keys = verified["reserved_holdout_keys"]
    if args.sealed_fresh_keys:
        fresh_keys = [k.strip() for k in args.sealed_fresh_keys.split(",") if k.strip()]
    if args.diagnostic_keys:
        diag_keys = [k.strip() for k in args.diagnostic_keys.split(",") if k.strip()]

    model_id = args.model
    revision = args.revision
    coord_mode = args.coord_mode
    patch_size = args.patch_size
    if args.model_preset:
        preset = _MODEL_PRESETS[args.model_preset]
        model_id = preset["model_id"]
        revision = preset["revision"]
        coord_mode = preset["coord_mode"]
        patch_size = preset["patch_size"]

    def _load_opt(path_str: str | None, base_str: str | None) -> tuple[list[dict[str, Any]] | None, Path | None]:
        if not path_str:
            return None, None
        p = Path(path_str)
        return load_jsonl(p), (Path(base_str) if base_str else p.parent)

    probe_rows, probe_base = _load_opt(args.probe_jsonl, args.probe_dir)
    train_rows, train_base = _load_opt(args.train_jsonl, args.train_dir)
    shifted_rows, shifted_base = _load_opt(args.shifted_jsonl, args.shifted_dir)
    unseen_rows, unseen_base = _load_opt(args.unseen_jsonl, args.unseen_dir)
    val_rows, val_base = _load_opt(args.val_jsonl, args.val_dir)
    parity_rows, parity_base = _load_opt(args.parity_jsonl, args.parity_dir)

    receipt = build_pack(
        mode=args.mode,
        out_dir=Path(args.out),
        model_id=model_id,
        revision=revision,
        coord_mode=coord_mode,
        patch_size=patch_size,
        lora_scope=args.lora_scope,
        min_pixels=args.min_pixels,
        max_pixels=args.max_pixels,
        enable_thinking=args.enable_thinking,
        epochs=args.epochs,
        rank=args.rank,
        lora_alpha=args.lora_alpha,
        lora_dropout=args.lora_dropout,
        lr=args.lr,
        weight_decay=args.weight_decay,
        grad_accum=args.grad_accum,
        warmup_ratio=args.warmup_ratio,
        min_lr_ratio=args.min_lr_ratio,
        neg_weight=args.neg_weight,
        seed=args.seed,
        save_every=args.save_every,
        max_new_tokens=args.max_new_tokens,
        probe_rows=probe_rows,
        probe_base_dir=probe_base,
        train_rows=train_rows,
        train_base_dir=train_base,
        shifted_rows=shifted_rows,
        shifted_base_dir=shifted_base,
        unseen_rows=unseen_rows,
        unseen_base_dir=unseen_base,
        val_rows=val_rows,
        val_base_dir=val_base,
        parity_rows=parity_rows,
        parity_base_dir=parity_base,
        diagnostic_work_keys=diag_keys,
        sealed_fresh_test_keys=fresh_keys,
        reserved_holdout_keys=holdout_keys,
        gate_receipts_path=Path(args.gate_receipts) if args.gate_receipts else None,
        allow_missing_gate_receipts=args.allow_missing_gate_receipts,
        dhash_threshold=args.dhash_threshold,
        keep_images_dir=args.keep_images_dir,
    )
    print(json.dumps(receipt, indent=2))
    return 0


def build_arg_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="subcommand", required=True)

    # render-strips
    p_ren = sub.add_parser("render-strips", help="Sample interior pages & render 300-DPI 2D tile strips")
    p_ren.add_argument("--split", required=True, choices=("train", "val"))
    p_ren.add_argument("--out", default=str(DEFAULT_CACHE_ROOT), help="Output directory (images/ + JSONL)")
    p_ren.add_argument("--out-jsonl", default=None, help="Explicit output JSONL path")
    p_ren.add_argument("--work-keys", default=None, help="Comma-separated attachment keys to render")
    p_ren.add_argument("--stratum-quotas", default=None, help="e.g. numeric_footnotes=3,symbol_footnotes=2 or JSON")
    p_ren.add_argument("--max-works", type=int, default=None)
    p_ren.add_argument("--pages-per-work", type=int, default=4)
    p_ren.add_argument("--max-strips-per-page", type=int, default=None)
    p_ren.add_argument("--max-tile-px", type=int, default=DEFAULT_MAX_TILE_PX)
    p_ren.add_argument("--tile-factor", type=int, default=DEFAULT_TILE_FACTOR)
    p_ren.add_argument("--seed", type=int, default=42)
    p_ren.add_argument("--strip-bin", default=None, help="Pre-compiled note_link_strip binary")
    p_ren.add_argument("--maintenance-dir", default=None)
    p_ren.add_argument("--splits-json", default=None)
    p_ren.add_argument("--zotero-db", default=None)
    p_ren.add_argument("--zotero-storage", default=None)
    p_ren.set_defaults(func=_cmd_render_strips)

    # label-strips
    p_lbl = sub.add_parser("label-strips", help="Dual-teacher consensus labeling + Otsu tightening + audit sheets")
    p_lbl.add_argument("--strips-jsonl", required=True, help="Input JSONL from render-strips")
    p_lbl.add_argument("--pack-dir", default=None, help="Base dir resolving image_rel (default: strips-jsonl parent)")
    p_lbl.add_argument("--out", required=True, help="Output directory for teacher_cache/, accepted.jsonl, audit_sheets/")
    p_lbl.add_argument("--workers", type=int, default=4)
    p_lbl.add_argument("--center-tol-px", type=float, default=14.0)
    p_lbl.add_argument("--snap-to-component", action="store_true",
                       help="Require dual teachers within 3 pt and box the complete ink component")
    p_lbl.add_argument(
        "--hybrid-vision-tier1",
        action="store_true",
        help="Train-only Tier-1 shortcut: accept 1-to-1 Vision+agy matches (<=10px) without Codex; never used on val/symbol/mixed/negatives",
    )
    p_lbl.add_argument("--tier1-center-tol-px", type=float, default=10.0)
    p_lbl.add_argument("--agy-model", default=TEACHER_AGY_MODEL)
    p_lbl.add_argument("--codex-model", default=TEACHER_CODEX_MODEL)
    p_lbl.add_argument("--no-audit-sheets", action="store_true")
    p_lbl.add_argument("--max-per-sheet", type=int, default=12)
    p_lbl.set_defaults(func=_cmd_label_strips)

    # build-pack
    p_pk = sub.add_parser("build-pack", help="Freeze & round-trip verify a note-link-vlm-v2 Colab pack")
    p_pk.add_argument("--mode", required=True, choices=pack_remote.VALID_NOTE_LINK_VLM_V2_MODES)
    p_pk.add_argument("--out", required=True, help="Destination pack directory")
    p_pk.add_argument("--model-preset", choices=sorted(_MODEL_PRESETS), default=None)
    p_pk.add_argument("--model", default=v2_train.DEFAULT_MODEL_ID)
    p_pk.add_argument("--revision", default=v2_train.DEFAULT_REVISION)
    p_pk.add_argument("--coord-mode", default="qwen25_abs", choices=v2_train.VALID_COORD_MODES)
    p_pk.add_argument("--patch-size", type=int, default=None)
    p_pk.add_argument("--lora-scope", default="llm_only", choices=sorted(v2_train.LORA_SCOPE_PATTERNS))
    p_pk.add_argument("--min-pixels", type=int, default=common.V2_MIN_PIXELS)
    p_pk.add_argument("--max-pixels", type=int, default=common.V2_MAX_PIXELS)
    p_pk.add_argument("--enable-thinking", action="store_true")
    p_pk.add_argument("--epochs", type=int, default=None)
    p_pk.add_argument("--rank", type=int, default=32)
    p_pk.add_argument("--lora-alpha", type=int, default=64)
    p_pk.add_argument("--lora-dropout", type=float, default=0.05)
    p_pk.add_argument("--lr", type=float, default=1e-4)
    p_pk.add_argument("--weight-decay", type=float, default=0.01)
    p_pk.add_argument("--grad-accum", type=int, default=None)
    p_pk.add_argument("--warmup-ratio", type=float, default=0.08)
    p_pk.add_argument("--min-lr-ratio", type=float, default=0.1)
    p_pk.add_argument("--neg-weight", type=float, default=0.35)
    p_pk.add_argument("--seed", type=int, default=42)
    p_pk.add_argument("--save-every", type=int, default=25)
    p_pk.add_argument("--max-new-tokens", type=int, default=512)
    p_pk.add_argument("--probe-jsonl", default=None)
    p_pk.add_argument("--probe-dir", default=None)
    p_pk.add_argument("--train-jsonl", default=None)
    p_pk.add_argument("--train-dir", default=None)
    p_pk.add_argument("--shifted-jsonl", default=None)
    p_pk.add_argument("--shifted-dir", default=None)
    p_pk.add_argument("--unseen-jsonl", default=None)
    p_pk.add_argument("--unseen-dir", default=None)
    p_pk.add_argument("--val-jsonl", default=None)
    p_pk.add_argument("--val-dir", default=None)
    p_pk.add_argument("--parity-jsonl", default=None)
    p_pk.add_argument("--parity-dir", default=None)
    p_pk.add_argument("--gate-receipts", default=None)
    p_pk.add_argument("--allow-missing-gate-receipts", action="store_true")
    p_pk.add_argument("--dhash-threshold", type=int, default=DEFAULT_DHASH_THRESHOLD)
    p_pk.add_argument("--keep-images-dir", action="store_true")
    p_pk.add_argument("--maintenance-dir", default=None)
    p_pk.add_argument("--splits-json", default=None)
    p_pk.add_argument("--zotero-db", default=None)
    p_pk.add_argument("--skip-maintenance-lookup", action="store_true")
    p_pk.add_argument("--diagnostic-keys", default=None)
    p_pk.add_argument("--sealed-fresh-keys", default=None)
    p_pk.set_defaults(func=_cmd_build_pack)

    return ap


def main(argv: list[str] | None = None) -> int:
    ap = build_arg_parser()
    args = ap.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
