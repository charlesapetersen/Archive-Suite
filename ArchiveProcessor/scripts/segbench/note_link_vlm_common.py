#!/usr/bin/env python3
"""Canonical shared utilities for W52 VLM printed-note localization.

Imported by Colab training/eval, Mac MLX inference, 2D tile planning, Stage-1
page routing, local ink verification, and unit tests. Kept self-contained
(stdlib + numpy + Pillow) so it runs identically on Colab Linux and macOS.
"""
from __future__ import annotations

from collections import defaultdict
import json
import math
from pathlib import Path
import re
import statistics
from typing import Any, Sequence
import unicodedata

import numpy as np
from PIL import Image, ImageOps

# ---------------------------------------------------------------------------
# Canonical constants (B2, B7, B9, B11, B15)
# ---------------------------------------------------------------------------

QWEN25_MODEL_ID = "Qwen/Qwen2.5-VL-3B-Instruct"
QWEN25_DEFAULT_REVISION = "66285546d2b821cf421d4f5eb2576359d3770cd3"
QWEN25_PATCH_SIZE = 14
QWEN25_MERGE_SIZE = 2
QWEN25_FACTOR = QWEN25_PATCH_SIZE * QWEN25_MERGE_SIZE  # 28

# Real Qwen2.5-VL HF preprocessor_config.json min_pixels = 4 * 28 * 28 = 3,136.
V2_MIN_PIXELS = 3136
# 638 * 28 * 28 = 500,192: preserves 1:1 native 300-DPI on 2D tiles up to ~1200x416.
V2_MAX_PIXELS = 500_192

# Tight PDF-point glyph bounds (real train glyphs are 3.1-9.4 pt x 4.8-10.6 pt).
MAX_GLYPH_W_PT = 18.0
MAX_GLYPH_H_PT = 14.0
MIN_GLYPH_W_PT = 2.0
MIN_GLYPH_H_PT = 2.5
V2_MIN_INK_W_PT = 1.2

VALID_SYMBOLS = ("*", "†", "‡", "§")

_COORD_MODES = ("qwen25_abs", "qwen3_norm1000")

# Stage-1 layout / text regexes (mirroring PrintedNoteLinks.swift & note_link_strip_compare.py).
_LEADING_NOTE_RE = re.compile(r"^\s*(?:[1-9]\d{0,2}[.)]?|[*†‡§])\s+\S")
_STRICT_NOTE_ANCHOR_RE = re.compile(r"^\s*(?:([1-9]\d{0,2})[.)]\s*\S|([1-9]\d{0,2}):\s+\S|([*†‡§])\s*\S)")
_ABBREV_NUM_RE = re.compile(
    r"\b(?:p|pp|vol|vols|no|nos|ch|chap|fig|figs|sec|pt|st|dr|mr|mrs|ms|vs|cf|ed|eds|rev)\.\s*[1-9]\d{0,2}\b",
    re.IGNORECASE,
)
_BODY_LABEL_SUPER_RE = re.compile(r"[¹²³⁴⁵⁶⁷⁸⁹⁰]{1,3}|(?<!\*)\*(?!\*)|[†‡]|(?<!§)§(?!§|\s*\d)")
_BODY_LABEL_PUNCT_NUM_RE = re.compile(r"(?:(?<!\d)[.,]|[;:?!’”)])\s*([1-9]\d{0,2})(?!\w)")
_NOTES_PAGE_RANGE_RE_1 = re.compile(
    r"notes\s+(?:to|for|on)\s*p{1,2}\.?\s*([1-9]\d{0,3})(?:\s*[-–—]\s*(\d{1,4}))?"
)
_NOTES_PAGE_RANGE_RE_2 = re.compile(
    r"notes\s+(?:to|for|on)\s+pages?\s+([1-9]\d{0,3})(?:\s*[-–—]\s*(\d{1,4}))?"
)
_NOTES_PAGE_RANGE_HEADING_RE = re.compile(
    r"^(?:[0-9]{1,4}\s+)?(?:(?:chapter|chap\.?|ch\.?)\s+[a-z0-9]+\s*[:.\-–—]?\s*)?"
    r"notes\s+(?:to|for|on)\s*(?:p{1,2}\.?|pages?)\s*[1-9]\d{0,3}(?:\s*[-–—]\s*\d{1,4})?"
    r"(?:\s+[0-9]{1,4})?\.?$"
)
_CHAPTER_HEADING_RE = re.compile(
    r"^(?:chapter|chap|ch|chapitre|kapitel)\s+([a-z]+|[1-9]\d?)(?:\s+.*)?$"
)
_NAMED_SECTIONS = frozenset(
    {"introduction", "prologue", "preface", "conclusion", "epilogue", "afterword", "postscript"}
)
_OPENER_HEADINGS = frozenset(
    {
        "notes",
        "endnotes",
        "end notes",
        "chapter notes",
        "notes to the text",
        "notes and references",
        "reference notes",
        "notes to chapters",
        "annotations",
        "anmerkungen",
    }
)
_FENCE_RE = re.compile(r"^```(?:json)?[ \t]*(?:\r?\n)?(.*?)(?:\r?\n)?```$", re.DOTALL)


# ---------------------------------------------------------------------------
# Processor config, label normalization, image loading, smart_resize
# ---------------------------------------------------------------------------


def processor_kwargs(min_pixels: int = V2_MIN_PIXELS, max_pixels: int = V2_MAX_PIXELS) -> dict[str, Any]:
    """Canonical AutoProcessor / image-processor kwargs pinned across Torch & MLX."""
    if min_pixels <= 0 or max_pixels < min_pixels:
        raise ValueError(f"Invalid pixel bounds: min_pixels={min_pixels}, max_pixels={max_pixels}")
    return {
        "min_pixels": min_pixels,
        "max_pixels": max_pixels,
        "size": {"shortest_edge": min_pixels, "longest_edge": max_pixels},
        "use_fast": False,
    }


def normalize_label(raw: str) -> str | None:
    """NFKC-normalize a marker label; accept '1'..'999' (no leading zeros) or VALID_SYMBOLS."""
    if not isinstance(raw, str):
        return None
    s = unicodedata.normalize("NFKC", raw).strip()
    if not s:
        return None
    if s in VALID_SYMBOLS:
        return s
    if s.isascii() and s.isdigit():
        n = int(s)
        if 1 <= n <= 999 and str(n) == s:
            return s
    return None


def load_image_rgb(path: Path | str) -> Image.Image:
    """Open an image, apply EXIF orientation transposition, and return a detached RGB Image."""
    with Image.open(path) as img:
        oriented = ImageOps.exif_transpose(img)
        rgb = oriented.convert("RGB")
        rgb.load()
        return rgb.copy()


def smart_resize(
    height: int,
    width: int,
    *,
    factor: int = QWEN25_FACTOR,
    min_pixels: int = V2_MIN_PIXELS,
    max_pixels: int = V2_MAX_PIXELS,
) -> tuple[int, int]:
    """Exact replica of transformers' Qwen2VLImageProcessor.smart_resize."""
    if height <= 0 or width <= 0:
        raise ValueError(f"height and width must be positive, got {(height, width)}")
    if factor <= 0:
        raise ValueError(f"factor must be positive, got {factor}")
    if max(height, width) / min(height, width) > 200:
        raise ValueError(
            f"Absolute aspect ratio must be <= 200, got {max(height, width) / min(height, width):.2f}"
        )
    h_bar = round(height / factor) * factor
    w_bar = round(width / factor) * factor
    if h_bar * w_bar > max_pixels:
        beta = math.sqrt((height * width) / max_pixels)
        h_bar = max(factor, math.floor(height / beta / factor) * factor)
        w_bar = max(factor, math.floor(width / beta / factor) * factor)
    elif h_bar * w_bar < min_pixels:
        beta = math.sqrt(min_pixels / (height * width))
        h_bar = math.ceil(height * beta / factor) * factor
        w_bar = math.ceil(width * beta / factor) * factor
    return int(h_bar), int(w_bar)


# ---------------------------------------------------------------------------
# Prompt, canonical ordering, target formatting, strict parser (B2, B5, B11)
# ---------------------------------------------------------------------------


def build_prompt(coord_mode: str = "qwen25_abs") -> str:
    """Build the canonical grounding prompt for Qwen2.5-VL native pixels or Qwen3 norm1000."""
    if coord_mode == "qwen25_abs":
        return (
            "Locate every body-text superscript footnote or endnote reference marker in this image "
            "(small raised numbers 1-999 or symbols *, †, ‡, § attached to body text). "
            'Return ONLY a JSON array in the exact format [{"bbox_2d":[x1,y1,x2,y2],"label":"14"}] '
            "using top-left integer absolute pixel coordinates in the processed image tightly bounding each marker glyph. "
            "Exclude bottom footnote or endnote blocks, page numbers, running headers, years, inline numbers, and exponents. "
            "Return [] if none."
        )
    if coord_mode == "qwen3_norm1000":
        return (
            "Locate every body-text superscript footnote or endnote reference marker in this image "
            "(small raised numbers 1-999 or symbols *, †, ‡, § attached to body text). "
            'Return ONLY a JSON array in the exact format [{"bbox_2d":[x1,y1,x2,y2],"label":"14"}] '
            "using top-left normalized integer coordinates [x1,y1,x2,y2] in [0, 1000] tightly bounding each marker glyph. "
            "Exclude bottom footnote or endnote blocks, page numbers, running headers, years, inline numbers, and exponents. "
            "Return [] if none."
        )
    raise ValueError(f"Unsupported coord_mode: {coord_mode!r}")


def _extract_xyxy(item: dict[str, Any]) -> list[float]:
    if "pdf_box" in item:
        b = item["pdf_box"]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    if "page_box" in item:
        b = item["page_box"]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    if "glyph" in item:
        b = item["glyph"]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    if "box" in item:
        b = item["box"]
        if isinstance(b, dict):
            return [float(b["x"]), float(b["y"]), float(b["x"] + b["w"]), float(b["y"] + b["h"])]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    if "bbox_2d" in item:
        b = item["bbox_2d"]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    raise KeyError("Marker dict is missing geometry ('pdf_box', 'page_box', 'glyph', 'box', or 'bbox_2d')")


def sort_markers_canonical(markers: list[dict[str, Any]], *, row_tol: float | None = None) -> list[dict[str, Any]]:
    """Deterministic reading-order sort: top-to-bottom row clustering, then left-to-right x0, then label."""
    if not markers:
        return []
    records = []
    heights = []
    for m in markers:
        b = _extract_xyxy(m)
        cy = 0.5 * (b[1] + b[3])
        h = max(0.0, b[3] - b[1])
        heights.append(h)
        lbl = str(m.get("label", ""))
        records.append((cy, b[0], lbl, b[1], b[2], b[3], m))

    tol = float(row_tol) if row_tol is not None else statistics.median(heights) * 0.75
    # Pre-sort by (cy, x0, label, ...) so row clustering is completely invariant to input order.
    records.sort(key=lambda r: (r[0], r[1], r[2], r[3], r[4], r[5]))

    rows: list[list[tuple[Any, ...]]] = []
    row_anchor_cy = 0.0
    for rec in records:
        if not rows or (rec[0] - row_anchor_cy) > tol:
            rows.append([rec])
            row_anchor_cy = rec[0]
        else:
            rows[-1].append(rec)

    ordered: list[dict[str, Any]] = []
    for row in rows:
        row.sort(key=lambda r: (r[1], r[2], r[3], r[4], r[5]))
        ordered.extend(r[6] for r in row)
    return ordered


def format_target_json(markers: list[dict[str, Any]]) -> str:
    """Canonical sorted compact JSON with exact key order {"bbox_2d":[...],"label":"..."}."""
    canonical_items: list[dict[str, Any]] = []
    for m in markers:
        norm = normalize_label(m.get("label", ""))
        if norm is None:
            raise ValueError(f"Invalid marker label: {m.get('label')!r}")
        raw_box = m["bbox_2d"]
        if not isinstance(raw_box, (list, tuple)) or len(raw_box) != 4:
            raise ValueError(f"Invalid bbox_2d: {raw_box!r}")
        coords = [int(round(float(v))) for v in raw_box]
        if coords[2] <= coords[0] or coords[3] <= coords[1]:
            raise ValueError(f"Inverted or degenerate bbox_2d: {coords!r}")
        canonical_items.append({"bbox_2d": coords, "label": norm})
    ordered = sort_markers_canonical(canonical_items)
    return json.dumps(ordered, separators=(",", ":"), ensure_ascii=False)


class _DuplicateKeyError(ValueError):
    pass


def _unique_object_pairs(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in pairs:
        if k in out:
            raise _DuplicateKeyError(f"Duplicate JSON key: {k!r}")
        out[k] = v
    return out


def _reject_json_constant(val: str) -> Any:
    raise ValueError(f"Non-standard JSON constant: {val!r}")


def parse_vlm_markers(
    raw_text: str,
    *,
    coord_mode: str,
    proc_size: tuple[int, int],
    capped: bool = False,
) -> tuple[list[dict[str, Any]], str, dict[str, Any]]:
    """Strictly parse and validate VLM marker JSON without collapsing errors into 'none'."""
    if coord_mode not in _COORD_MODES:
        raise ValueError(f"Unsupported coord_mode: {coord_mode!r}")
    proc_w, proc_h = int(proc_size[0]), int(proc_size[1])
    if proc_w <= 0 or proc_h <= 0:
        raise ValueError(f"Invalid proc_size: {proc_size!r}")

    diag: dict[str, Any] = {
        "coord_mode": coord_mode,
        "proc_size": [proc_w, proc_h],
        "capped": bool(capped),
        "fenced": False,
        "raw_len": len(raw_text) if isinstance(raw_text, str) else 0,
        "error": None,
    }

    if capped:
        diag["error"] = "generation reached max token budget"
        return [], "token_budget", diag

    if not isinstance(raw_text, str) or not raw_text.strip():
        diag["error"] = "empty or non-string reply"
        return [], "malformed", diag

    stripped = raw_text.strip()
    body = stripped
    fence_match = _FENCE_RE.match(stripped)
    if fence_match is not None and "```" not in fence_match.group(1):
        diag["fenced"] = True
        body = fence_match.group(1).strip()

    try:
        data = json.loads(
            body,
            object_pairs_hook=_unique_object_pairs,
            parse_constant=_reject_json_constant,
        )
    except _DuplicateKeyError as exc:
        diag["error"] = str(exc)
        return [], "schema", diag
    except (ValueError, TypeError) as exc:
        diag["error"] = f"json parse failed: {exc}"
        return [], "malformed", diag

    if not isinstance(data, list):
        diag["error"] = f"top-level JSON must be a list, got {type(data).__name__}"
        return [], "schema", diag

    if len(data) == 0:
        return [], "none", diag

    max_x, max_y = (proc_w, proc_h) if coord_mode == "qwen25_abs" else (1000, 1000)

    # First pass: strict schema validation on all items (strict int coordinates, no floats/bools).
    validated_raw: list[tuple[int, str, list[int]]] = []
    for idx, item in enumerate(data):
        if not isinstance(item, dict):
            diag["bad_index"] = idx
            diag["error"] = f"item {idx} must be an object, got {type(item).__name__}"
            return [], "schema", diag
        keys = set(item.keys())
        if "box_2d" in keys:
            diag["bad_index"] = idx
            diag["wrong_key"] = "box_2d"
            diag["error"] = f"item {idx} used forbidden key 'box_2d' instead of 'bbox_2d'"
            return [], "schema", diag
        if keys != {"bbox_2d", "label"}:
            diag["bad_index"] = idx
            diag["error"] = f"item {idx} keys {sorted(keys)} != ['bbox_2d', 'label']"
            return [], "schema", diag
        raw_label = item["label"]
        if not isinstance(raw_label, str):
            diag["bad_index"] = idx
            diag["error"] = f"item {idx} label must be a string, got {type(raw_label).__name__}"
            return [], "schema", diag
        norm_label = normalize_label(raw_label)
        if norm_label is None:
            diag["bad_index"] = idx
            diag["error"] = f"item {idx} has invalid label {raw_label!r}"
            return [], "schema", diag
        raw_box = item["bbox_2d"]
        if not isinstance(raw_box, list) or len(raw_box) != 4:
            diag["bad_index"] = idx
            diag["error"] = f"item {idx} bbox_2d must be a 4-element list"
            return [], "schema", diag
        coords: list[int] = []
        for coord_i, v in enumerate(raw_box):
            if type(v) is not int:
                diag["bad_index"] = idx
                diag["error"] = f"item {idx} bbox_2d[{coord_i}] must be an int, got {type(v).__name__}: {v!r}"
                return [], "schema", diag
            coords.append(v)
        validated_raw.append((idx, norm_label, coords))

    # Second pass: pure-integer geometry validation (inversion then range — avoids float OverflowError).
    parsed: list[dict[str, Any]] = []
    for idx, norm_label, (x0, y0, x1, y1) in validated_raw:
        if x1 <= x0 or y1 <= y0:
            diag["bad_index"] = idx
            diag["error"] = f"item {idx} has inverted/degenerate box {[x0, y0, x1, y1]}"
            return [], "inverted", diag
        if x0 < 0 or y0 < 0 or x1 > max_x or y1 > max_y:
            diag["bad_index"] = idx
            diag["error"] = f"item {idx} box {[x0, y0, x1, y1]} out of bounds [0,{max_x}]x[0,{max_y}]"
            return [], "out_of_range", diag
        parsed.append({"bbox_2d": [x0, y0, x1, y1], "label": norm_label})

    diag["count"] = len(parsed)
    return parsed, "accepted", diag


# ---------------------------------------------------------------------------
# Coordinate conversion helpers (B2, B11)
# ---------------------------------------------------------------------------


def _transformed(box: Sequence[float], t: Sequence[float]) -> list[float]:
    a, b, c, d, tx, ty = t
    corners = [
        (a * x + c * y + tx, b * x + d * y + ty)
        for x in (box[0], box[2])
        for y in (box[1], box[3])
    ]
    xs = [p[0] for p in corners]
    ys = [p[1] for p in corners]
    return [min(xs), min(ys), max(xs), max(ys)]


def _to_local(box: Sequence[float], frame: Sequence[float]) -> list[float]:
    fx0, fy0, fx1, fy1 = frame
    fw, fh = fx1 - fx0, fy1 - fy0
    return [(box[0] - fx0) / fw, (box[1] - fy0) / fh, (box[2] - fx0) / fw, (box[3] - fy0) / fh]


def _from_local(box: Sequence[float], frame: Sequence[float]) -> list[float]:
    fx0, fy0, fx1, fy1 = frame
    fw, fh = fx1 - fx0, fy1 - fy0
    return [fx0 + box[0] * fw, fy0 + box[1] * fh, fx0 + box[2] * fw, fy0 + box[3] * fh]


def _intersection(a: Sequence[float], b: Sequence[float]) -> list[float]:
    return [max(a[0], b[0]), max(a[1], b[1]), min(a[2], b[2]), min(a[3], b[3])]


def _has_area(r: Sequence[float]) -> bool:
    return all(math.isfinite(v) for v in r) and r[0] < r[2] and r[1] < r[3]


def _box_center(box: Sequence[float]) -> tuple[float, float]:
    return (0.5 * (box[0] + box[2]), 0.5 * (box[1] + box[3]))


def crop_px_to_proc_box(
    crop_box: list[float],
    crop_size: tuple[int, int],
    proc_size: tuple[int, int],
    *,
    coord_mode: str = "qwen25_abs",
) -> list[int]:
    """Map crop pixel xyxy [x0,y0,x1,y1] -> VLM target integer xyxy box."""
    if coord_mode not in _COORD_MODES:
        raise ValueError(f"Unsupported coord_mode: {coord_mode!r}")
    crop_w, crop_h = int(crop_size[0]), int(crop_size[1])
    proc_w, proc_h = int(proc_size[0]), int(proc_size[1])
    if crop_w <= 0 or crop_h <= 0 or proc_w <= 0 or proc_h <= 0:
        raise ValueError(f"Invalid sizes: crop_size={crop_size!r}, proc_size={proc_size!r}")
    x0, y0, x1, y1 = [float(v) for v in crop_box]
    if x1 <= x0 or y1 <= y0:
        raise ValueError(f"Invalid crop_box: {crop_box!r}")

    sx, sy = (proc_w, proc_h) if coord_mode == "qwen25_abs" else (1000, 1000)
    px0 = max(0, min(sx, round((x0 / crop_w) * sx)))
    py0 = max(0, min(sy, round((y0 / crop_h) * sy)))
    px1 = max(0, min(sx, round((x1 / crop_w) * sx)))
    py1 = max(0, min(sy, round((y1 / crop_h) * sy)))
    if px1 <= px0 or py1 <= py0:
        raise ValueError(f"Degenerate encoded box {[px0, py0, px1, py1]} from {crop_box}")
    return [int(px0), int(py0), int(px1), int(py1)]


def proc_box_to_crop_norm(
    proc_box: list[int],
    proc_size: tuple[int, int],
    *,
    coord_mode: str = "qwen25_abs",
) -> list[float]:
    """Map VLM integer xyxy box -> normalized [0, 1]^2 crop coordinates."""
    if coord_mode not in _COORD_MODES:
        raise ValueError(f"Unsupported coord_mode: {coord_mode!r}")
    proc_w, proc_h = int(proc_size[0]), int(proc_size[1])
    if coord_mode == "qwen25_abs":
        if proc_w <= 0 or proc_h <= 0:
            raise ValueError(f"Invalid proc_size: {proc_size!r}")
        sx, sy = float(proc_w), float(proc_h)
    else:
        sx, sy = 1000.0, 1000.0

    px0, py0, px1, py1 = [float(v) for v in proc_box]
    if not (0.0 <= px0 < px1 <= sx and 0.0 <= py0 < py1 <= sy):
        raise ValueError(f"Out-of-range or inverted proc_box {proc_box} for scale {(sx, sy)}")
    return [px0 / sx, py0 / sy, px1 / sx, py1 / sy]


def _require_exact_int(val: Any, name: str) -> int:
    if isinstance(val, bool):
        raise ValueError(f"{name} must be an integer, got bool {val!r}")
    if isinstance(val, int):
        return val
    if isinstance(val, float) and math.isfinite(val) and val.is_integer():
        return int(val)
    raise ValueError(f"{name} must be an exact integer, got {val!r}")


def parse_crop_bounds(raw: Any) -> list[int]:
    """Decode crop bounds from [x0,y0,x1,y1], Swift RectIn {x,y,w,h}, or {x,y,width,height}."""
    if isinstance(raw, dict):
        keys = set(raw.keys())
        if keys == {"x", "y", "w", "h"}:
            x = _require_exact_int(raw["x"], "x")
            y = _require_exact_int(raw["y"], "y")
            w = _require_exact_int(raw["w"], "w")
            h = _require_exact_int(raw["h"], "h")
            x0, y0, x1, y1 = x, y, x + w, y + h
        elif keys == {"x", "y", "width", "height"}:
            x = _require_exact_int(raw["x"], "x")
            y = _require_exact_int(raw["y"], "y")
            w = _require_exact_int(raw["width"], "width")
            h = _require_exact_int(raw["height"], "height")
            x0, y0, x1, y1 = x, y, x + w, y + h
        else:
            raise ValueError(
                f"crop_bounds dict must have keys {{x,y,w,h}} or {{x,y,width,height}}, got {sorted(keys)}"
            )
    elif isinstance(raw, (list, tuple)) and len(raw) == 4:
        x0 = _require_exact_int(raw[0], "crop_bounds[0]")
        y0 = _require_exact_int(raw[1], "crop_bounds[1]")
        x1 = _require_exact_int(raw[2], "crop_bounds[2]")
        y1 = _require_exact_int(raw[3], "crop_bounds[3]")
    else:
        raise ValueError(f"Unsupported crop_bounds representation: {raw!r}")

    if x0 < 0 or y0 < 0 or x0 >= x1 or y0 >= y1:
        raise ValueError(f"Invalid crop_bounds {[x0, y0, x1, y1]}: require 0 <= x0 < x1 and 0 <= y0 < y1")
    return [x0, y0, x1, y1]


def proc_box_to_pdf(
    proc_box: list[int],
    grid_thw: list[int] | tuple[int, int, int] | None,
    crop_bounds: list[int] | dict[str, Any],
    scan_size: tuple[int, int],
    frame: list[float],
    to_pdf: list[float],
    *,
    coord_mode: str = "qwen25_abs",
    patch_size: int = QWEN25_PATCH_SIZE,
) -> list[float]:
    """Invert VLM xyxy box + image_grid_thw -> integer crop -> scan -> frame -> PDF-point xyxy."""
    if coord_mode not in _COORD_MODES:
        raise ValueError(f"Unsupported coord_mode: {coord_mode!r}")
    if coord_mode == "qwen25_abs":
        if grid_thw is None or len(grid_thw) != 3:
            raise ValueError("qwen25_abs requires grid_thw=(t, grid_h, grid_w)")
        _, grid_h, grid_w = grid_thw
        proc_size = (int(grid_w) * patch_size, int(grid_h) * patch_size)
    else:
        if grid_thw is not None and len(grid_thw) == 3:
            _, grid_h, grid_w = grid_thw
            proc_size = (int(grid_w) * patch_size, int(grid_h) * patch_size)
        else:
            proc_size = (1000, 1000)

    crop_norm = proc_box_to_crop_norm(proc_box, proc_size, coord_mode=coord_mode)
    cx0, cy0, cx1, cy1 = [float(v) for v in parse_crop_bounds(crop_bounds)]
    sw, sh = float(scan_size[0]), float(scan_size[1])
    if sw <= 0 or sh <= 0:
        raise ValueError(f"Invalid scan_size={scan_size!r}")
    sx0, sy0, sx1, sy1 = _from_local(crop_norm, [cx0, cy0, cx1, cy1])
    scan_norm = [sx0 / sw, sy0 / sh, sx1 / sw, sy1 / sh]
    ev_box = _from_local(scan_norm, frame)
    return _transformed(ev_box, to_pdf)


# ---------------------------------------------------------------------------
# Adaptive local ink verification & tightening (B10, B15)
# ---------------------------------------------------------------------------


def _otsu_threshold(gray_window: np.ndarray) -> float:
    """Plateau-midpoint Otsu threshold on an 8-bit grayscale array."""
    hist = np.bincount(gray_window.ravel(), minlength=256).astype(np.float64)
    total = float(hist.sum())
    if total <= 0:
        return 127.5
    bins = np.arange(256, dtype=np.float64)
    cum_w = np.cumsum(hist)
    cum_m = np.cumsum(hist * bins)
    total_m = cum_m[-1]

    w0 = cum_w[:-1]
    w1 = total - w0
    valid = (w0 > 0) & (w1 > 0)
    if not np.any(valid):
        return float(np.median(gray_window))

    mu0 = np.zeros_like(w0)
    mu1 = np.zeros_like(w1)
    mu0[valid] = cum_m[:-1][valid] / w0[valid]
    mu1[valid] = (total_m - cum_m[:-1][valid]) / w1[valid]
    between = np.zeros_like(w0)
    between[valid] = w0[valid] * w1[valid] * (mu0[valid] - mu1[valid]) ** 2

    max_val = float(between.max())
    if max_val <= 0.0:
        return float(np.median(gray_window))
    # Midpoint across the flat optimal plateau handles clean synthetic bimodal images
    # (e.g., flat ink=195 on paper=255) without sitting on the ink value itself.
    best_indices = np.flatnonzero(between >= max_val * (1.0 - 1e-12))
    return 0.5 * (float(best_indices[0]) + float(best_indices[-1])) + 0.5


def _overlapping_component_mask(
    pad_ink: np.ndarray,
    inner_y0: int,
    inner_y1: int,
    inner_x0: int,
    inner_x1: int,
) -> np.ndarray:
    """Return mask of all 8-connected ink components in pad_ink that touch the inner box."""
    h, w = pad_ink.shape
    keep = np.zeros((h, w), dtype=bool)
    visited = np.zeros((h, w), dtype=bool)
    seed_ys, seed_xs = np.nonzero(pad_ink[inner_y0:inner_y1, inner_x0:inner_x1])
    if seed_ys.size == 0:
        return keep

    for sy_off, sx_off in zip(seed_ys.tolist(), seed_xs.tolist()):
        sy, sx = inner_y0 + sy_off, inner_x0 + sx_off
        if visited[sy, sx]:
            continue
        stack = [(sy, sx)]
        visited[sy, sx] = True
        while stack:
            cy, cx = stack.pop()
            keep[cy, cx] = True
            y_lo = max(0, cy - 1)
            y_hi = min(h, cy + 2)
            x_lo = max(0, cx - 1)
            x_hi = min(w, cx + 2)
            for ny in range(y_lo, y_hi):
                for nx in range(x_lo, x_hi):
                    if pad_ink[ny, nx] and not visited[ny, nx]:
                        visited[ny, nx] = True
                        stack.append((ny, nx))
    return keep


def verify_and_tighten_ink_box(
    pred_crop_px: list[float],
    gray_image: Image.Image,
    *,
    dpi: float = 300.0,
    max_w_pt: float = MAX_GLYPH_W_PT,
    max_h_pt: float = MAX_GLYPH_H_PT,
    min_w_pt: float = MIN_GLYPH_W_PT,
    min_h_pt: float = MIN_GLYPH_H_PT,
) -> tuple[list[float] | None, str]:
    """Adaptive local Otsu ink verifier & tightener supporting multi-digit & broken symbols."""
    if dpi <= 0:
        raise ValueError(f"dpi must be positive, got {dpi}")
    gray = gray_image if gray_image.mode == "L" else gray_image.convert("L")
    img_w, img_h = gray.size
    if img_w <= 0 or img_h <= 0:
        return None, "ink_missing"

    if len(pred_crop_px) != 4 or not all(math.isfinite(float(v)) for v in pred_crop_px):
        return None, "undersized"

    x0, y0, x1, y1 = [float(v) for v in pred_crop_px]
    bx0 = max(0.0, min(float(img_w), x0))
    by0 = max(0.0, min(float(img_h), y0))
    bx1 = max(0.0, min(float(img_w), x1))
    by1 = max(0.0, min(float(img_h), y1))
    if bx1 <= bx0 or by1 <= by0:
        return None, "undersized"

    px_to_pt = 72.0 / float(dpi)
    max_shift_px = 4.0
    snap_pad_px = 3
    win_pad_px = 24
    contrast_floor = 22.0
    min_bg_drop = 18.0

    # Early impossible-oversize reject: even maximum inward tightening (+/-4 px per edge)
    # cannot bring this prediction within [max_w_pt, max_h_pt].
    if (bx1 - bx0) * px_to_pt > max_w_pt + (2.0 * max_shift_px * px_to_pt) or (
        by1 - by0
    ) * px_to_pt > max_h_pt + (2.0 * max_shift_px * px_to_pt):
        return None, "oversized"

    ix0 = max(0, min(img_w, int(math.floor(bx0))))
    iy0 = max(0, min(img_h, int(math.floor(by0))))
    ix1 = max(0, min(img_w, int(math.ceil(bx1))))
    iy1 = max(0, min(img_h, int(math.ceil(by1))))
    if ix1 <= ix0 or iy1 <= iy0:
        return None, "undersized"

    arr = np.asarray(gray, dtype=np.uint8)
    wx0 = max(0, ix0 - win_pad_px)
    wy0 = max(0, iy0 - win_pad_px)
    wx1 = min(img_w, ix1 + win_pad_px)
    wy1 = min(img_h, iy1 + win_pad_px)
    win = arr[wy0:wy1, wx0:wx1]
    pred_win = arr[iy0:iy1, ix0:ix1]
    if win.size == 0 or pred_win.size == 0:
        return None, "ink_missing"

    bg = float(np.percentile(win, 90))
    # Require >= 3 pixels in pred_win below background by contrast_floor so 1-2 dust pixels
    # or flat scanner noise on blank white paper never trigger adaptive thresholding.
    kth = min(2, pred_win.size - 1)
    fg_probe = float(np.partition(pred_win.ravel(), kth)[kth])
    if (bg - fg_probe) < contrast_floor:
        if float(np.median(pred_win)) < 128.0:
            return None, "ink_solid"
        return None, "ink_missing"

    t_win = min(_otsu_threshold(win), bg - min_bg_drop)
    # Reconcile wider-window Otsu with inside-box Otsu & local paper contrast so a faded
    # glyph (e.g. gray=190-205) sitting beside dark body text outside pred is not washed out.
    bg_contrast_thresh = bg - max(24.0, 0.14 * bg)
    t_local = min(_otsu_threshold(pred_win), bg_contrast_thresh)
    thresh = max(t_win, t_local)
    win_ink = win <= thresh

    pred_mask = win_ink[iy0 - wy0 : iy1 - wy0, ix0 - wx0 : ix1 - wx0]
    pred_frac = float(pred_mask.mean())
    if pred_frac > 0.85:
        return None, "ink_solid"
    if not np.any(pred_mask):
        return None, "ink_missing"

    # Multi-component union inside pred (+ +/-3 px snap pad for clipped strokes, ignoring
    # disconnected neighbor letters sitting outside pred).
    sx0 = max(wx0, ix0 - snap_pad_px)
    sy0 = max(wy0, iy0 - snap_pad_px)
    sx1 = min(wx1, ix1 + snap_pad_px)
    sy1 = min(wy1, iy1 + snap_pad_px)
    pad_ink = win_ink[sy0 - wy0 : sy1 - wy0, sx0 - wx0 : sx1 - wx0]
    kept = _overlapping_component_mask(
        pad_ink,
        inner_y0=iy0 - sy0,
        inner_y1=iy1 - sy0,
        inner_x0=ix0 - sx0,
        inner_x1=ix1 - sx0,
    )
    ky, kx = np.nonzero(kept)
    if ky.size == 0:
        return None, "ink_missing"

    ux0 = float(sx0 + int(kx.min()))
    uy0 = float(sy0 + int(ky.min()))
    ux1 = float(sx0 + int(kx.max()) + 1)
    uy1 = float(sy0 + int(ky.max()) + 1)

    # Check actual supported foreground ink dimensions BEFORE the +/-4 px edge-motion cap
    # so a tiny 4x4 dust speck inside a 24x24 box cannot masquerade as a 16x16 glyph.
    ink_w_pt = (ux1 - ux0) * px_to_pt
    ink_h_pt = (uy1 - uy0) * px_to_pt
    if ink_w_pt > max_w_pt or ink_h_pt > max_h_pt:
        return None, "oversized"
    if ink_w_pt < min_w_pt or ink_h_pt < min_h_pt:
        return None, "undersized"

    # Tighten each edge toward real ink, strictly capped to +/-4 px from the prediction.
    tx0 = max(0.0, min(float(img_w), max(bx0 - max_shift_px, min(bx0 + max_shift_px, ux0))))
    ty0 = max(0.0, min(float(img_h), max(by0 - max_shift_px, min(by0 + max_shift_px, uy0))))
    tx1 = max(0.0, min(float(img_w), max(bx1 - max_shift_px, min(bx1 + max_shift_px, ux1))))
    ty1 = max(0.0, min(float(img_h), max(by1 - max_shift_px, min(by1 + max_shift_px, uy1))))

    if tx1 <= tx0 or ty1 <= ty0:
        return None, "undersized"

    t_ix0 = max(wx0, int(math.floor(tx0)))
    t_iy0 = max(wy0, int(math.floor(ty0)))
    t_ix1 = min(wx1, int(math.ceil(tx1)))
    t_iy1 = min(wy1, int(math.ceil(ty1)))
    tight_mask = win_ink[t_iy0 - wy0 : t_iy1 - wy0, t_ix0 - wx0 : t_ix1 - wx0]
    if tight_mask.size == 0:
        return None, "undersized"

    tight_frac = float(tight_mask.mean())
    if tight_frac < 0.03:
        return None, "ink_missing"

    w_pt = (tx1 - tx0) * px_to_pt
    h_pt = (ty1 - ty0) * px_to_pt
    if w_pt > max_w_pt or h_pt > max_h_pt:
        return None, "oversized"
    if w_pt < min_w_pt or h_pt < min_h_pt:
        return None, "undersized"
    if tight_frac > 0.85:
        return None, "ink_solid"

    return [tx0, ty0, tx1, ty1], "accepted"


# ---------------------------------------------------------------------------
# Column detection & 2D native-300-DPI tile planning (B9)
# ---------------------------------------------------------------------------


def _col_regions(lines: Sequence[Sequence[float]]) -> list[tuple[float, float]]:
    """Require recurring separated wide lines before splitting a scan at its gutter."""
    wide = [r for r in lines if r[2] - r[0] >= 0.16]
    if not wide:
        return [(0.0, 1.0)]
    for gutter in sorted((i / 100.0 for i in range(37, 64)), key=lambda x: abs(x - 0.5)):
        left = sum(r[2] <= gutter - 0.012 for r in wide)
        right = sum(r[0] >= gutter + 0.012 for r in wide)
        if min(left, right) >= 3 and 5 * (left + right) >= 4 * len(wide):
            return [(0.0, gutter - 0.009), (gutter + 0.009, 1.0)]
    return [(0.0, 1.0)]


def _line_xyxy(line: dict[str, Any]) -> list[float]:
    b = line["box"]
    if isinstance(b, dict):
        return [float(b["x"]), float(b["y"]), float(b["x"] + b["w"]), float(b["y"] + b["h"])]
    return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]


def _max_no_downscale_height(slice_w_px: int, max_tile_px: int, factor: int = QWEN25_FACTOR) -> int:
    """Largest tile pixel height whose smart_resize(h, w) never downscales below 1:1."""
    if slice_w_px <= 0:
        return factor
    w_bar = max(factor, round(slice_w_px / factor) * factor)
    h_bar_max = (max_tile_px // w_bar // factor) * factor
    if h_bar_max < factor:
        return max(factor, max_tile_px // slice_w_px)
    # Keep both raw pixels <= max_tile_px and smart_resize snapped pixels <= max_tile_px.
    return min(h_bar_max, max_tile_px // slice_w_px)


def plan_2d_tiles(
    page_evidence: dict[str, Any],
    *,
    scan_size: tuple[int, int],
    frame: Sequence[float] = (0.0, 0.0, 1.0, 1.0),
    max_tile_px: int = V2_MAX_PIXELS,
    factor: int = QWEN25_FACTOR,
) -> list[dict[str, Any]]:
    """Split each detected column into overlapping 2D tiles at native 300 DPI <= max_tile_px."""
    sw, sh = int(scan_size[0]), int(scan_size[1])
    if sw <= 0 or sh <= 0:
        raise ValueError(f"Invalid scan_size: {scan_size!r}")
    if max_tile_px <= 0:
        raise ValueError(f"Invalid max_tile_px: {max_tile_px}")
    if factor <= 0:
        raise ValueError(f"Invalid factor: {factor}")
    frame_box = [float(v) for v in frame]
    unit_page = [0.0, 0.0, 1.0, 1.0]

    raw_lines = [(line.get("text", ""), _line_xyxy(line)) for line in page_evidence.get("lines", [])]
    lines = [(t, b) for t, b in raw_lines if len(t) >= 4]
    if not lines:
        lines = raw_lines
    if not lines:
        return []

    raised_labels = page_evidence.get("raised_labels", [])
    regions = _col_regions([b for _, b in lines])
    tiles: list[dict[str, Any]] = []

    for col_idx, (col_l, col_r) in enumerate(regions):
        column = [
            (text, box)
            for text, box in lines
            if col_l <= _box_center(box)[0] < col_r and box[0] >= col_l - 0.01 and box[2] <= col_r + 0.01
        ]
        if not column:
            continue

        typical = max(statistics.median(b[3] - b[1] for _, b in column), 12.0 / sh)

        # Exclude lower footnote block when clearly present.
        note_starts = [
            b[1]
            for text, b in column
            if b[1] > 0.66
            and _LEADING_NOTE_RE.match(text)
            and ((b[3] - b[1]) < 0.95 * typical or (text.lstrip()[:1] in VALID_SYMBOLS))
        ]
        for raised in raised_labels:
            rx, ry = _box_center(_line_xyxy(raised))
            if col_l <= rx < col_r and ry > 0.66:
                note_starts.append(ry)
        stop = min(note_starts, default=0.96)

        body = [(t, b) for t, b in column if 0.04 < b[1] < stop and (b[3] - b[1]) < 2.2 * typical]
        if not body:
            body = [(t, b) for t, b in column if b[1] < stop]
        if not body:
            body = column

        # Estimate vertical line pitch from consecutive body lines.
        body_sorted = sorted(body, key=lambda item: item[1][1])
        gaps = [
            body_sorted[i + 1][1][1] - body_sorted[i][1][1]
            for i in range(len(body_sorted) - 1)
            if 0.6 * typical <= (body_sorted[i + 1][1][1] - body_sorted[i][1][1]) <= 3.0 * typical
        ]
        pitch = statistics.median(gaps) if gaps else 1.4 * typical

        # Column horizontal & vertical envelope in evidence space, then projected to scan space.
        x_margin = max(0.025, 1.5 * typical)
        ev_x0 = max(col_l, min(b[0] for _, b in body) - x_margin)
        ev_x1 = min(col_r, max(b[2] for _, b in body) + x_margin)
        ev_y0 = max(0.0, min(b[1] for _, b in body) - 0.8 * typical)
        ev_y1 = min(1.0, max(b[3] for _, b in body) + 0.8 * typical, stop)

        scan_env = _intersection(_to_local([ev_x0, ev_y0, ev_x1, ev_y1], frame_box), unit_page)
        if not _has_area(scan_env):
            continue
        sx0, sy0, sx1, sy1 = scan_env
        col_px_w = (sx1 - sx0) * sw
        col_px_h = (sy1 - sy0) * sh
        if col_px_w < 8 or col_px_h < 8:
            continue

        # Horizontal tiling: split columns wider than 1150 px into 2 overlapping halves (0..54%, 46..100%),
        # or more slices if ultra-wide so every slice stays <= ~1150 px wide.
        h_slices: list[tuple[float, float, float, float]] = []
        span_x = sx1 - sx0
        if col_px_w <= 1150.0:
            h_slices.append((sx0, sx1, sx0, sx1))
        elif col_px_w * 0.54 <= 1250.0:
            mid_x = sx0 + 0.50 * span_x
            h_slices.append((sx0, sx0 + 0.54 * span_x, sx0, mid_x))
            h_slices.append((sx0 + 0.46 * span_x, sx1, mid_x, sx1))
        else:
            n_h = max(2, math.ceil(col_px_w / 1050.0))
            step_x = span_x / n_h
            ov_x = 0.04 * span_x
            for k in range(n_h):
                ox0 = sx0 + k * step_x
                ox1 = sx1 if k == n_h - 1 else sx0 + (k + 1) * step_x
                tx0 = sx0 if k == 0 else max(sx0, ox0 - ov_x)
                tx1 = sx1 if k == n_h - 1 else min(sx1, ox1 + ov_x)
                h_slices.append((tx0, tx1, ox0, ox1))

        # Frame scale for vertical pitch in scan pixels.
        frame_h = max(1e-6, frame_box[3] - frame_box[1])
        pitch_px = (pitch / frame_h) * sh
        typical_px = (typical / frame_h) * sh

        for h_idx, (tx0, tx1, ox0, ox1) in enumerate(h_slices):
            ix0 = max(0, math.floor(tx0 * sw))
            ix1 = min(sw, math.ceil(tx1 * sw))
            slice_w_px = ix1 - ix0
            if slice_w_px <= 0:
                continue

            max_h_px = _max_no_downscale_height(slice_w_px, max_tile_px, factor=factor)
            # Target ~5 body lines tall (~4-6 body lines) with ~1.5-line overlap.
            # Floor at 10*factor (when max_h_px allows) so factor snapping never drops below 0.95x.
            min_snap_safe_h = float(min(max_h_px, 10 * factor))
            target_h_px = max(5.5 * pitch_px, min_snap_safe_h)
            tile_h_px = min(float(max_h_px), max(target_h_px, min(float(max_h_px), 4.0 * typical_px)))
            tile_h_px = max(float(factor), min(tile_h_px, float(max_h_px)))
            overlap_px = min(1.5 * pitch_px, 0.40 * tile_h_px)
            stride_px = max(float(factor), tile_h_px - overlap_px)

            y_start_px = sy0 * sh
            y_end_px = sy1 * sh
            # Build vertical bands covering [y_start_px, y_end_px].
            v_bands: list[tuple[int, int]] = []
            if (y_end_px - y_start_px) <= tile_h_px:
                iy0 = max(0, math.floor(y_start_px))
                iy1 = min(sh, math.ceil(y_end_px))
                if (iy1 - iy0) > max_h_px:
                    iy1 = iy0 + max_h_px
                v_bands.append((iy0, iy1))
            else:
                cur = y_start_px
                while True:
                    top_i = max(0, math.floor(cur))
                    bot_i = min(sh, math.ceil(cur + tile_h_px))
                    if (bot_i - top_i) > max_h_px:
                        bot_i = top_i + max_h_px
                    if bot_i >= math.ceil(y_end_px):
                        # Anchor final tile cleanly at y_end_px while preserving height <= max_h_px.
                        bot_i = min(sh, math.ceil(y_end_px))
                        top_i = max(0, math.floor(max(y_start_px, bot_i - tile_h_px)))
                        if (bot_i - top_i) > max_h_px:
                            top_i = bot_i - max_h_px
                        v_bands.append((top_i, bot_i))
                        break
                    v_bands.append((top_i, bot_i))
                    next_cur = cur + stride_px
                    if next_cur <= cur:
                        break
                    cur = next_cur

            # Compute exact non-overlapping owner_box seams at the midpoint of each vertical overlap.
            for row_idx, (iy0, iy1) in enumerate(v_bands):
                # Hard pixel-cap enforcement (accounts for rounding).
                while (ix1 - ix0) * (iy1 - iy0) > max_tile_px and (iy1 - iy0) > 1:
                    iy1 -= 1
                if iy1 <= iy0:
                    continue
                ty0 = iy0 / sh
                ty1 = iy1 / sh
                if row_idx == 0:
                    oy0 = ty0
                else:
                    prev_iy1 = v_bands[row_idx - 1][1]
                    oy0 = 0.5 * (iy0 + prev_iy1) / sh
                if row_idx == len(v_bands) - 1:
                    oy1 = ty1
                else:
                    next_iy0 = v_bands[row_idx + 1][0]
                    oy1 = 0.5 * (next_iy0 + iy1) / sh

                tiles.append(
                    {
                        "tile_id": len(tiles),
                        "col_index": col_idx,
                        "row_index": row_idx,
                        "h_index": h_idx,
                        "box": [ix0 / sw, ty0, ix1 / sw, ty1],
                        "owner_box": [ox0, oy0, ox1, oy1],
                        "crop_bounds": [ix0, iy0, ix1, iy1],
                        "pixel_width": ix1 - ix0,
                        "pixel_height": iy1 - iy0,
                        "pixels": (ix1 - ix0) * (iy1 - iy0),
                    }
                )

    return tiles


# ---------------------------------------------------------------------------
# Truth-free Stage-1 page routing trigger (B8)
# ---------------------------------------------------------------------------


def _title_key(text: str) -> str:
    cleaned = re.sub(r"[^a-z0-9]+", " ", text.lower()).strip()
    return cleaned.replace("c h a p t e r ", "chapter ")


def _strip_folio_from_heading(text: str) -> str:
    key = _title_key(text)
    key = re.sub(r"^[0-9]{1,4}\s+", "", key)
    key = re.sub(r"\s+[0-9]{1,4}$", "", key)
    return key.strip()


def _parse_notes_page_range(text: str) -> tuple[int, int] | None:
    s = text.lower().strip()
    s = re.sub(r"([0-9])o", r"\g<1>0", s)
    s = re.sub(r"o([0-9])", r"0\g<1>", s)
    m = _NOTES_PAGE_RANGE_RE_1.search(s) or _NOTES_PAGE_RANGE_RE_2.search(s)
    if m is None:
        return None
    lo = int(m.group(1))
    hi_str = m.group(2)
    if not hi_str:
        return (lo, lo)
    hi = int(hi_str)
    if hi < lo:
        lo_str = str(lo)
        if len(hi_str) < len(lo_str):
            hi = int(lo_str[: len(lo_str) - len(hi_str)] + hi_str)
    if hi < lo or (hi - lo) > 80:
        return None
    return (lo, hi)


def _is_notes_page_range_heading(idx: int, lines: Sequence[tuple[str, list[float]]]) -> bool:
    """Require heading syntax + header-band or isolated placement; reject mid-paragraph prose."""
    text, box = lines[idx]
    low = re.sub(r"\s+", " ", text.lower().strip())
    if not low or len(low) > 64:
        return False
    low = re.sub(r"([0-9])o", r"\g<1>0", low)
    low = re.sub(r"o([0-9])", r"0\g<1>", low)
    if _NOTES_PAGE_RANGE_HEADING_RE.match(low) is None:
        return False
    return box[1] < 0.14 or _is_isolated_line(idx, lines)


def _page_folio(page: dict[str, Any]) -> int | None:
    candidates: list[int] = []
    for line in page.get("lines", []):
        box = _line_xyxy(line)
        if (box[1] < 0.12 or box[3] > 0.90) and (box[2] - box[0]) < 0.14:
            t = line.get("text", "").strip()
            if t.isascii() and t.isdigit():
                n = int(t)
                if 1 <= n <= 9999 and str(n) == t:
                    candidates.append(n)
    return candidates[0] if len(candidates) == 1 else None


def _page_half_folios(page: dict[str, Any], split_x: float = 0.5) -> tuple[int | None, int | None]:
    """Extract printed folios independently for left and right half-pages of a two-up spread."""
    left_cands: list[int] = []
    right_cands: list[int] = []
    for line in page.get("lines", []):
        box = _line_xyxy(line)
        if (box[1] < 0.12 or box[3] > 0.90) and (box[2] - box[0]) < 0.14:
            t = line.get("text", "").strip()
            if t.isascii() and t.isdigit():
                n = int(t)
                if 1 <= n <= 9999 and str(n) == t:
                    if _box_center(box)[0] < split_x:
                        left_cands.append(n)
                    else:
                        right_cands.append(n)
    left = left_cands[0] if len(left_cands) == 1 else None
    right = right_cands[0] if len(right_cands) == 1 else None
    return left, right


def _is_isolated_line(idx: int, lines: Sequence[tuple[str, list[float]]]) -> bool:
    box = lines[idx][1]
    h = max(1e-6, box[3] - box[1])
    before = box[1] if idx == 0 else box[1] - lines[idx - 1][1][3]
    after = (1.0 - box[3]) if idx + 1 == len(lines) else lines[idx + 1][1][1] - box[3]
    return before >= 0.45 * h and after >= 0.30 * h


def _is_chapter_opener(page: dict[str, Any]) -> bool:
    lines = [(l.get("text", ""), _line_xyxy(l)) for l in page.get("lines", [])]
    for i, (text, box) in enumerate(lines):
        if not (0.05 <= box[1] <= 0.55):
            continue
        if not _is_isolated_line(i, lines):
            continue
        key = _title_key(text)
        if _CHAPTER_HEADING_RE.match(key):
            return True
        if key in _NAMED_SECTIONS or any(key.startswith(name + " ") for name in _NAMED_SECTIONS):
            return True
    return False


def _extract_body_label_sites(text: str) -> list[tuple[int, str]]:
    """Extract normalized candidate footnote/endnote labels from a body OCR line."""
    sites: list[tuple[int, str]] = []
    seen: set[tuple[int, str]] = set()

    for m in _BODY_LABEL_SUPER_RE.finditer(text):
        norm = normalize_label(m.group(0))
        if norm is not None:
            key = (m.start(), norm)
            if key not in seen:
                seen.add(key)
                sites.append(key)

    abbrev_spans = [m.span() for m in _ABBREV_NUM_RE.finditer(text)]
    for m in _BODY_LABEL_PUNCT_NUM_RE.finditer(text):
        s, e = m.span(1)
        if any(a_s <= s and e <= a_e for a_s, a_e in abbrev_spans):
            continue
        norm = normalize_label(m.group(1))
        if norm is not None:
            key = (s, norm)
            if key not in seen:
                seen.add(key)
                sites.append(key)

    sites.sort()
    return sites


def _has_unlinked_body_label(text: str) -> bool:
    return bool(_extract_body_label_sites(text))


def _link_page_index(link: dict[str, Any]) -> int | None:
    if "page" in link:
        return int(link["page"])
    if "source" in link:
        return int(link["source"])
    return None


def _link_rect_pdf(link: dict[str, Any]) -> list[float] | None:
    if "rect" in link:
        r = link["rect"]
        return [float(r[0]), float(r[1]), float(r[2]), float(r[3])]
    if "marker_pdf" in link:
        b = link["marker_pdf"]
        if isinstance(b, dict):
            return [float(b["x"]), float(b["y"]), float(b["x"] + b["w"]), float(b["y"] + b["h"])]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    return None


def _detect_backmatter(
    pages: Sequence[dict[str, Any]],
) -> tuple[int | None, list[tuple[int, int]], int]:
    """Detect backmatter Notes/Endnotes opener or page-range note headings in the latter half."""
    n = len(pages)
    if n < 2:
        return None, [], 0
    half_pos = max(1, n // 2)

    # Identify repeating running headers at y < 0.12 in the latter half.
    header_counts: dict[str, int] = defaultdict(int)
    for page in pages[half_pos:]:
        seen_keys: set[str] = set()
        for line in page.get("lines", []):
            box = _line_xyxy(line)
            if box[1] < 0.12:
                k = _strip_folio_from_heading(line.get("text", ""))
                if k:
                    seen_keys.add(k)
        for k in seen_keys:
            header_counts[k] += 1
    running_headers = {k for k, cnt in header_counts.items() if cnt >= 3}

    opener_candidates: list[tuple[int, bool, bool]] = []
    folio_ranges: list[tuple[int, int]] = []
    first_range_pos: int | None = None

    for pos in range(half_pos, n):
        page = pages[pos]
        lines = [(l.get("text", ""), _line_xyxy(l)) for l in page.get("lines", [])]
        found_opener_on_page = False
        for j, (text, box) in enumerate(lines):
            if _is_notes_page_range_heading(j, lines):
                rng = _parse_notes_page_range(text)
                if rng is not None:
                    folio_ranges.append(rng)
                    if first_range_pos is None:
                        first_range_pos = pos
            if not found_opener_on_page and 0.05 <= box[1] <= 0.65 and _is_isolated_line(j, lines):
                key = _strip_folio_from_heading(text)
                if key in _OPENER_HEADINGS:
                    is_rh = box[1] < 0.12 and key in running_headers
                    has_anchors = any(
                        _STRICT_NOTE_ANCHOR_RE.match(t) or _LEADING_NOTE_RE.match(t)
                        for t, _ in lines[j + 1 :]
                    )
                    if not has_anchors:
                        for nxt in range(pos + 1, min(n, pos + 3)):
                            if any(
                                _STRICT_NOTE_ANCHOR_RE.match(l.get("text", ""))
                                or _LEADING_NOTE_RE.match(l.get("text", ""))
                                for l in pages[nxt].get("lines", [])
                            ):
                                has_anchors = True
                                break
                    opener_candidates.append((pos, is_rh, has_anchors))
                    found_opener_on_page = True

    start_pos: int | None = None
    non_rh = [c for c in opener_candidates if not c[1]]
    with_anchors = [c for c in non_rh if c[2]]
    if with_anchors:
        start_pos = with_anchors[0][0]
    elif len(non_rh) == 1:
        start_pos = non_rh[0][0]
    else:
        rh_with_anchors = [c for c in opener_candidates if c[2]]
        if rh_with_anchors:
            start_pos = rh_with_anchors[0][0]

    if first_range_pos is not None:
        start_pos = first_range_pos if start_pos is None else min(start_pos, first_range_pos)

    if start_pos is None:
        return None, [], 0

    # Count backmatter note anchors to confirm substantive endnotes section.
    bm_anchors = 0
    for page in pages[start_pos:]:
        for line in page.get("lines", []):
            if _STRICT_NOTE_ANCHOR_RE.match(line.get("text", "")):
                bm_anchors += 1

    return pages[start_pos]["index"], folio_ranges, bm_anchors


_CUE_PRIORITY = {
    "footnote_rule": 100,
    "footnote_lower_anchor": 95,
    "footnote_raised_footer": 90,
    "footnote_small_bottom_block": 85,
    "backmatter_seq_gap": 80,
    "backmatter_folio_range": 70,
    "unlinked_body_label": 60,
    "backmatter_active_chapter": 40,
}


def select_stage1_pages(
    evidence: dict[str, Any],
    baseline_links: list[dict[str, Any]],
    *,
    max_pages: int | None = None,
) -> dict[int, list[str]]:
    """Deterministic, truth-free Stage-1 page trigger for footnote and backmatter endnote recovery."""
    pages = sorted(evidence.get("pages", []), key=lambda p: p["index"])
    if not pages:
        return {}

    links_by_page: dict[int, list[dict[str, Any]]] = defaultdict(list)
    for link in baseline_links:
        src = _link_page_index(link)
        if src is not None:
            links_by_page[src].append(link)

    bm_start_page, folio_ranges, bm_anchors = _detect_backmatter(pages)
    body_pages = [p for p in pages if bm_start_page is None or p["index"] < bm_start_page]

    reasons: dict[int, set[str]] = defaultdict(set)

    # (a) Footnote cues on body pages (never on backmatter pages).
    for page in body_pages:
        idx = page["index"]
        raw_lines = [(l.get("text", ""), _line_xyxy(l)) for l in page.get("lines", [])]
        lines = [(t, b) for t, b in raw_lines if len(t.strip()) >= 1]
        if not lines and not page.get("rules") and not page.get("raised_labels"):
            continue

        if page.get("rules"):
            reasons[idx].add("footnote_rule")

        for raised in page.get("raised_labels", []):
            _, ry = _box_center(_line_xyxy(raised))
            if ry > 0.62:
                reasons[idx].add("footnote_raised_footer")
                break

        t_mat = page.get("transform")
        page_links = links_by_page.get(idx, [])
        link_rects = [r for l in page_links if (r := _link_rect_pdf(l)) is not None]
        covered_markers: list[tuple[str | None, list[float]]] = []
        if t_mat is not None and link_rects:
            # Match each baseline link 1-to-1 to at most one OCR marker so a single padded
            # baseline link intersecting two adjacent markers cannot suppress both lines.
            page_markers = list(page.get("markers", []))
            m_boxes = [_line_xyxy(m) for m in page_markers]
            m_pdfs = [_transformed(mb, t_mat) for mb in m_boxes]
            pair_cands: list[tuple[float, float, int, int]] = []
            for li, lr in enumerate(link_rects):
                lcx, lcy = _box_center(lr)
                for mi, mpdf in enumerate(m_pdfs):
                    inter = _intersection(mpdf, lr)
                    if not _has_area(inter):
                        continue
                    iarea = (inter[2] - inter[0]) * (inter[3] - inter[1])
                    mcx, mcy = _box_center(mpdf)
                    pair_cands.append((math.hypot(mcx - lcx, mcy - lcy), -iarea, li, mi))
            pair_cands.sort()
            used_links: set[int] = set()
            used_markers: set[int] = set()
            for _dist, _neg_area, li, mi in pair_cands:
                if li in used_links or mi in used_markers:
                    continue
                used_links.add(li)
                used_markers.add(mi)
                m = page_markers[mi]
                covered_markers.append((normalize_label(str(m.get("label", ""))), m_boxes[mi]))

        long_lines = [(t, b) for t, b in lines if len(t) >= 4]
        eligible_body_lines: list[tuple[str, list[float]]] = []
        for col_l, col_r in _col_regions([b for _, b in long_lines]):
            col_lines = sorted(
                [
                    (t, b)
                    for t, b in lines
                    if col_l <= _box_center(b)[0] < col_r and b[0] >= col_l - 0.01 and b[2] <= col_r + 0.01
                ],
                key=lambda item: item[1][1],
            )
            if not col_lines:
                continue

            body_heights = [
                b[3] - b[1]
                for t, b in col_lines
                if 0.06 <= b[1] <= 0.65 and len(t.strip()) >= 10
            ]
            if not body_heights:
                body_heights = [b[3] - b[1] for t, b in col_lines if len(t.strip()) >= 4]
            if not body_heights:
                continue
            med_h = statistics.median(body_heights)
            if med_h <= 0:
                continue

            note_starts: list[float] = []
            for i, (text, box) in enumerate(col_lines):
                lh = box[3] - box[1]
                stripped = text.strip()
                # Lower note anchor (number or symbol).
                if (
                    box[1] > 0.66
                    and _LEADING_NOTE_RE.match(text)
                    and (lh < 0.95 * med_h or stripped[:1] in VALID_SYMBOLS)
                ):
                    reasons[idx].add("footnote_lower_anchor")
                    note_starts.append(box[1])

                # Bottom smaller-font block (catches symbol footnote pages even when Vision
                # missed the leading '*' / '†' completely). Exclude lone page numbers.
                if (
                    i > 0
                    and 0.65 < box[1] < 0.95
                    and lh < 0.88 * med_h
                    and (box[1] - col_lines[i - 1][1][3]) >= 0.35 * med_h
                    and (sum(c.isalpha() for c in stripped) >= 4 or stripped[:1] in VALID_SYMBOLS)
                ):
                    reasons[idx].add("footnote_small_bottom_block")
                    note_starts.append(box[1])

            stop = min(note_starts, default=0.94)
            for text, box in col_lines:
                if 0.045 < box[1] < stop and len(text) >= 4:
                    eligible_body_lines.append((text, box))

        # Assign each baseline-linked marker 1-to-1 to its single nearest host body OCR line
        # so one linked marker can never suppress an unlinked marker on an adjacent line.
        assigned_by_line: dict[int, dict[str, int]] = defaultdict(lambda: defaultdict(int))
        if covered_markers and eligible_body_lines:
            padded_lines = [
                [b[0] - 0.012, b[1] - 0.008, b[2] + 0.024, b[3] + 0.008]
                for _, b in eligible_body_lines
            ]
            for mlbl, mb in covered_markers:
                if mlbl is None:
                    continue
                mx, my = _box_center(mb)
                best_k: int | None = None
                best_rank: tuple[Any, ...] | None = None
                for k, (_, box) in enumerate(eligible_body_lines):
                    if not _has_area(_intersection(padded_lines[k], mb)):
                        continue
                    bx0, by0, bx1, by1 = box
                    lh = max(1e-6, by1 - by0)
                    inside_y = 0 if (by0 <= my <= by1) else 1
                    super_y = by0 + 0.30 * lh
                    dy = abs(my - super_y)
                    dx_out = 0.0 if bx0 <= mx <= bx1 else min(abs(mx - bx0), abs(mx - bx1))
                    rank = (inside_y, dy, dx_out, k)
                    if best_rank is None or rank < best_rank:
                        best_rank = rank
                        best_k = k
                if best_k is not None:
                    assigned_by_line[best_k][mlbl] += 1

        for k, (text, _) in enumerate(eligible_body_lines):
            sites = _extract_body_label_sites(text)
            if not sites:
                continue
            cov_counts = dict(assigned_by_line.get(k, {}))
            has_uncovered = False
            for _, site_lbl in sites:
                if cov_counts.get(site_lbl, 0) > 0:
                    cov_counts[site_lbl] -= 1
                else:
                    has_uncovered = True
                    break
            if has_uncovered:
                reasons[idx].add("unlinked_body_label")
                break

    # (b) Backmatter endnote cues.
    if bm_start_page is not None and body_pages:
        substantive_body = [
            p for p in body_pages if sum(1 for l in p.get("lines", []) if len(l.get("text", "").strip()) >= 4) >= 3
        ]

        # 1. Page-range note headings -> resolve printed folios per half-page on 2-up books
        #    (or per page on 1-up books) & mark pages in note-bearing ranges.
        folio_range_matched_pages = 0
        if folio_ranges:
            two_up_votes = 0
            for page in body_pages:
                p_lines = [_line_xyxy(l) for l in page.get("lines", []) if len(l.get("text", "")) >= 4]
                cols = _col_regions(p_lines)
                lf, rf = _page_half_folios(page)
                if len(cols) == 2 or (lf is not None and rf is not None and rf == lf + 1):
                    two_up_votes += 1
            is_two_up_book = two_up_votes >= 1 and (two_up_votes * 2 >= len(body_pages))

            if is_two_up_book:
                direct_slots: dict[int, int] = {}
                offsets: list[int] = []
                for pos, page in enumerate(body_pages):
                    p_lines = [_line_xyxy(l) for l in page.get("lines", []) if len(l.get("text", "")) >= 4]
                    cols = _col_regions(p_lines)
                    split_x = 0.5 * (cols[0][1] + cols[1][0]) if len(cols) == 2 else 0.5
                    lf, rf = _page_half_folios(page, split_x=split_x)
                    if lf is not None:
                        direct_slots[2 * pos] = lf
                        offsets.append(lf - 2 * pos)
                    if rf is not None:
                        direct_slots[2 * pos + 1] = rf
                        offsets.append(rf - (2 * pos + 1))
                med_offset = round(statistics.median(offsets)) if offsets else None
                for pos, page in enumerate(body_pages):
                    page_folios: list[int] = []
                    for slot_idx in (2 * pos, 2 * pos + 1):
                        f = direct_slots.get(slot_idx)
                        if f is None and med_offset is not None:
                            f = slot_idx + med_offset
                        if f is not None and f >= 1:
                            page_folios.append(f)
                    if any((lo - 1) <= f <= (hi + 1) for f in page_folios for lo, hi in folio_ranges):
                        reasons[page["index"]].add("backmatter_folio_range")
                        folio_range_matched_pages += 1
            else:
                direct_folios: dict[int, int] = {}
                offsets = []
                for pos, page in enumerate(body_pages):
                    f = _page_folio(page)
                    if f is not None:
                        direct_folios[pos] = f
                        offsets.append(f - pos)
                med_offset = round(statistics.median(offsets)) if offsets else None
                for pos, page in enumerate(body_pages):
                    folio = direct_folios.get(pos)
                    if folio is None and med_offset is not None:
                        folio = pos + med_offset
                    if folio is None or folio < 1:
                        continue
                    if any((lo - 1) <= folio <= (hi + 1) for lo, hi in folio_ranges):
                        reasons[page["index"]].add("backmatter_folio_range")
                        folio_range_matched_pages += 1

        # 2. Vision-linked backmatter sequence gaps (e.g. linked note 14 on P and note 17 on Q -> P..Q).
        # Partition body into chapters (or a single chapter if none detected).
        chapter_starts: list[int] = [0]
        for pos in range(1, len(body_pages)):
            if _is_chapter_opener(body_pages[pos]):
                chapter_starts.append(pos)

        page_by_index = {p["index"]: p for p in body_pages}
        pos_by_index = {p["index"]: pos for pos, p in enumerate(body_pages)}

        # Extract linked endnote numbers per body page using 1-to-1 link-to-marker matching
        # for unlabeled links so two links on the same page can never double-claim the same marker.
        linked_nums_by_pos: dict[int, list[int]] = defaultdict(list)
        unlabeled_links_by_src: dict[int, list[list[float]]] = defaultdict(list)
        total_bm_links = 0
        for link in baseline_links:
            src = _link_page_index(link)
            tgt = link.get("target")
            if src is None or tgt is None or src not in page_by_index or int(tgt) < bm_start_page:
                continue
            total_bm_links += 1
            pos = pos_by_index[src]
            num: int | None = None
            if "label" in link:
                norm = normalize_label(str(link["label"]))
                if norm is not None and norm.isdigit():
                    num = int(norm)
            if num is not None:
                linked_nums_by_pos[pos].append(num)
            else:
                lrect = _link_rect_pdf(link)
                if lrect is not None:
                    unlabeled_links_by_src[src].append(lrect)

        for src, lrects in unlabeled_links_by_src.items():
            page = page_by_index[src]
            t_mat = page.get("transform")
            if t_mat is None:
                continue
            num_markers: list[tuple[int, list[float]]] = []
            for m in page.get("markers", []):
                norm = normalize_label(str(m.get("label", "")))
                if norm is not None and norm.isdigit():
                    num_markers.append((int(norm), _transformed(_line_xyxy(m), t_mat)))
            if not num_markers:
                continue
            edges: list[tuple[int, int, float]] = []
            for li, lrect in enumerate(lrects):
                lcx, lcy = _box_center(lrect)
                for mi, (_, mpdf) in enumerate(num_markers):
                    if _has_area(_intersection(mpdf, lrect)):
                        mcx, mcy = _box_center(mpdf)
                        edges.append((li, mi, math.hypot(mcx - lcx, mcy - lcy)))
            matched_pairs = _max_card_min_cost_matching(len(lrects), len(num_markers), edges)
            pos = pos_by_index[src]
            for _li, mi, _cost in matched_pairs:
                linked_nums_by_pos[pos].append(num_markers[mi][0])

        for ci, c_start in enumerate(chapter_starts):
            c_end = chapter_starts[ci + 1] if ci + 1 < len(chapter_starts) else len(body_pages)
            chap_events: list[tuple[int, int]] = []
            for pos in range(c_start, c_end):
                for num in sorted(linked_nums_by_pos.get(pos, [])):
                    chap_events.append((pos, num))

            if chap_events:
                # Gap before first linked note if chapter starts at note > 1.
                first_pos, first_num = chap_events[0]
                if first_num > 1:
                    for pos in range(c_start, first_pos + 1):
                        reasons[body_pages[pos]["index"]].add("backmatter_seq_gap")

                # Sequence gaps between consecutive monotonically increasing linked notes.
                prev_pos, prev_num = chap_events[0]
                for pos, num in chap_events[1:]:
                    if num > prev_num + 1:
                        for span_pos in range(prev_pos, pos + 1):
                            reasons[body_pages[span_pos]["index"]].add("backmatter_seq_gap")
                    if num > prev_num:
                        prev_pos, prev_num = pos, num

                # Unlinked substantive body pages inside an active note chapter.
                for pos in range(c_start, c_end):
                    if pos not in linked_nums_by_pos:
                        page = body_pages[pos]
                        if sum(1 for l in page.get("lines", []) if len(l.get("text", "").strip()) >= 4) >= 3:
                            reasons[page["index"]].add("backmatter_active_chapter")

        # Fallback when backmatter notes exist (anchors or ranges) but neither baseline links
        # nor page-range folio matching mapped any body scans.
        if total_bm_links == 0 and folio_range_matched_pages == 0 and (bm_anchors >= 2 or bool(folio_ranges)):
            for page in substantive_body:
                reasons[page["index"]].add("backmatter_active_chapter")

    if not reasons:
        return {}

    result = {idx: sorted(cues) for idx, cues in sorted(reasons.items())}
    if max_pages is not None and len(result) > max_pages:
        if max_pages <= 0:
            return {}
        ranked = sorted(
            result.items(),
            key=lambda kv: (
                -max(_CUE_PRIORITY.get(c, 0) for c in kv[1]),
                -len(kv[1]),
                kv[0],
            ),
        )
        kept = sorted(ranked[:max_pages], key=lambda kv: kv[0])
        return dict(kept)
    return result


# ---------------------------------------------------------------------------
# Overlap tile deduplication (B9)
# ---------------------------------------------------------------------------


def _box_iou(a: Sequence[float], b: Sequence[float]) -> float:
    inter = _intersection(a, b)
    if not _has_area(inter):
        return 0.0
    ia = (inter[2] - inter[0]) * (inter[3] - inter[1])
    aa = max(0.0, a[2] - a[0]) * max(0.0, a[3] - a[1])
    ab = max(0.0, b[2] - b[0]) * max(0.0, b[3] - b[1])
    denom = aa + ab - ia
    return ia / denom if denom > 0 else 0.0


def _is_owner_prediction(p: dict[str, Any]) -> bool | None:
    owner = p.get("owner_box")
    if owner is None:
        return None
    if "scan_center" in p:
        scx, scy = float(p["scan_center"][0]), float(p["scan_center"][1])
    elif "scan_box" in p:
        scx, scy = _box_center(p["scan_box"])
    else:
        return None
    ox0, oy0, ox1, oy1 = [float(v) for v in owner]
    eps = 1e-9
    return (ox0 - eps <= scx <= ox1 + eps) and (oy0 - eps <= scy <= oy1 + eps)


def _extract_page_space_xyxy(item: dict[str, Any]) -> list[float]:
    """Extract explicit page-space box (preferring pdf_box/page_box/glyph/box over crop-local bbox_2d)."""
    if "pdf_box" in item:
        b = item["pdf_box"]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    if "page_box" in item:
        b = item["page_box"]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    if "glyph" in item:
        b = item["glyph"]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    if "box" in item:
        b = item["box"]
        if isinstance(b, dict):
            return [float(b["x"]), float(b["y"]), float(b["x"] + b["w"]), float(b["y"] + b["h"])]
        return [float(b[0]), float(b[1]), float(b[2]), float(b[3])]
    raise KeyError(
        "Tile prediction must carry page-space coordinates ('pdf_box', 'page_box', 'glyph', or 'box'); "
        "crop-local 'bbox_2d' cannot be deduplicated in PDF-point space"
    )


def dedupe_tile_predictions(
    preds: list[dict[str, Any]],
    *,
    iou_thresh: float = 0.25,
    center_tol_pt: float = 3.0,
) -> list[dict[str, Any]]:
    """Deduplicate cross-tile predictions in page space with owner preference & conflict abstention.

    - Non-owner detections survive when the owner tile abstained.
    - Cross-tile same-label matches merge only when boxes overlap (intersection area > 0)
      or their centers are within <= min(center_tol_pt, 3.0) pt, preferring the owner tile.
    - Same-tile detections never merge unless their boxes genuinely overlap (IoU >= iou_thresh).
    - Overlapping detections with conflicting labels abstain (both dropped as ambiguous).
    - Disjoint boxes centered 5 pt apart (even with the same label) are never collapsed.
    """
    if not preds:
        return []

    n = len(preds)
    boxes = [_extract_page_space_xyxy(p) for p in preds]
    centers = [_box_center(b) for b in boxes]
    areas = [max(0.0, b[2] - b[0]) * max(0.0, b[3] - b[1]) for b in boxes]
    labels = [
        normalize_label(str(p.get("label", ""))) or unicodedata.normalize("NFKC", str(p.get("label", "")))
        for p in preds
    ]
    owners = [_is_owner_prediction(p) for p in preds]
    tile_ids = [p.get("tile_id") for p in preds]
    disjoint_center_tol = min(float(center_tol_pt), 3.0)

    # Step 1: Identify conflicting-label overlaps (abstain on both sides when labels conflict).
    conflicted: set[int] = set()
    same_label_pairs: dict[int, list[tuple[float, int]]] = defaultdict(list)
    for i in range(n):
        for j in range(i + 1, n):
            same_tile = tile_ids[i] is not None and tile_ids[j] is not None and tile_ids[i] == tile_ids[j]
            same_label = labels[i] == labels[j]
            iou = _box_iou(boxes[i], boxes[j])
            inter = _intersection(boxes[i], boxes[j])
            inter_area = (inter[2] - inter[0]) * (inter[3] - inter[1]) if _has_area(inter) else 0.0
            min_area = min(areas[i], areas[j])
            overlap_ratio = (inter_area / min_area) if min_area > 0.0 else 0.0
            dist = math.hypot(centers[i][0] - centers[j][0], centers[i][1] - centers[j][1])

            if not same_label:
                if iou >= iou_thresh or (inter_area > 0.0 and overlap_ratio >= iou_thresh):
                    conflicted.add(i)
                    conflicted.add(j)
            else:
                matched = False
                if same_tile:
                    if iou >= iou_thresh:
                        matched = True
                else:
                    if iou >= iou_thresh or inter_area > 0.0 or dist <= disjoint_center_tol:
                        matched = True
                if matched:
                    same_label_pairs[i].append((dist, j))
                    same_label_pairs[j].append((dist, i))

    def _owner_tier(flag: bool | None) -> int:
        if flag is True:
            return 0
        if flag is None:
            return 1
        return 2

    def _rank_idx(i: int) -> tuple[Any, ...]:
        p = preds[i]
        b = boxes[i]
        score = float(p.get("score", p.get("confidence", 1.0)))
        return (_owner_tier(owners[i]), -score, areas[i], b[1], b[0], b[3], b[2], labels[i])

    # Step 2: Clique-bounded rank-ordered NMS with per-tile 1-to-1 suppression:
    # A kept detection `k` can absorb `idx` ONLY if `idx` directly matches EVERY member already
    # absorbed into `k`'s cluster (so two disjoint boxes >3 pt apart can never be collapsed by
    # an intermediate detection regardless of score or tile ID).
    order = sorted((i for i in range(n) if i not in conflicted), key=_rank_idx)
    kept_indices: list[int] = []
    matched_tiles_by_kept: dict[int, set[Any]] = defaultdict(set)
    cluster_members: dict[int, list[int]] = {}
    same_label_adj: dict[int, set[int]] = {i: {nbr for _d, nbr in nbrs} for i, nbrs in same_label_pairs.items()}

    for idx in order:
        idx_nbrs = same_label_adj.get(idx, set())
        suppressed = False
        tid_idx = tile_ids[idx]
        for k in kept_indices:
            if k not in idx_nbrs:
                continue
            # Require mutual match with every already-absorbed member of cluster `k`.
            if not all(m in idx_nbrs for m in cluster_members[k]):
                continue
            tid_k = tile_ids[k]
            same_tile = tid_k is not None and tid_idx is not None and tid_k == tid_idx
            if same_tile:
                cluster_members[k].append(idx)
                suppressed = True
                break
            if tid_idx is None or tid_idx not in matched_tiles_by_kept[k]:
                if tid_idx is not None:
                    matched_tiles_by_kept[k].add(tid_idx)
                cluster_members[k].append(idx)
                suppressed = True
                break
        if not suppressed:
            kept_indices.append(idx)
            cluster_members[idx] = [idx]

    return sort_markers_canonical([preds[i] for i in kept_indices])


# ---------------------------------------------------------------------------
# Exact bipartite box localization scorer (B6, B15)
# ---------------------------------------------------------------------------


def _max_card_min_cost_matching(
    n_left: int,
    n_right: int,
    edges: list[tuple[int, int, float]],
) -> list[tuple[int, int, float]]:
    """Exact maximum-cardinality minimum-cost bipartite matching via successive shortest paths."""
    if n_left == 0 or n_right == 0 or not edges:
        return []

    src = 0
    left_off = 1
    right_off = 1 + n_left
    sink = 1 + n_left + n_right
    num_nodes = sink + 1

    # Residual graph: list of [to, rev_idx, cap, cost]
    graph: list[list[list[Any]]] = [[] for _ in range(num_nodes)]

    def add_edge(u: int, v: int, cap: int, cost: float) -> None:
        graph[u].append([v, len(graph[v]), cap, cost])
        graph[v].append([u, len(graph[u]) - 1, 0, -cost])

    for i in range(n_left):
        add_edge(src, left_off + i, 1, 0.0)
    for j in range(n_right):
        add_edge(right_off + j, sink, 1, 0.0)
    edge_lookup: dict[tuple[int, int], float] = {}
    for i, j, cost in edges:
        add_edge(left_off + i, right_off + j, 1, cost)
        edge_lookup[(i, j)] = cost

    inf = float("inf")
    eps = 1e-12
    while True:
        dist = [inf] * num_nodes
        parent_node = [-1] * num_nodes
        parent_edge = [-1] * num_nodes
        in_queue = [False] * num_nodes
        dist[src] = 0.0
        queue = [src]
        in_queue[src] = True
        head = 0
        while head < len(queue):
            u = queue[head]
            head += 1
            in_queue[u] = False
            du = dist[u]
            for ei, e in enumerate(graph[u]):
                v, _, cap, cost = e
                if cap > 0 and du + cost + eps < dist[v]:
                    dist[v] = du + cost
                    parent_node[v] = u
                    parent_edge[v] = ei
                    if not in_queue[v]:
                        queue.append(v)
                        in_queue[v] = True
        if parent_node[sink] == -1:
            break
        cur = sink
        while cur != src:
            pu = parent_node[cur]
            pe = parent_edge[cur]
            rev = graph[pu][pe][1]
            graph[pu][pe][2] -= 1
            graph[cur][rev][2] += 1
            cur = pu

    matched: list[tuple[int, int, float]] = []
    for i in range(n_left):
        u = left_off + i
        for v, _, cap, _ in graph[u]:
            if right_off <= v < sink and cap == 0:
                j = v - right_off
                matched.append((i, j, edge_lookup[(i, j)]))
    return matched


def score_box_localization(
    pred_pdf_markers: list[dict[str, Any]],
    gt_pdf_markers: list[dict[str, Any]],
    *,
    tol_x_pt: float = 7.0,
    tol_y_pt: float = 5.0,
) -> dict[str, Any]:
    """Exact 1-to-1 localization scorer with unfiltered same-label dx/dy error stats.

    Performs exact 1-to-1 minimum-cost matching across ALL same-label pairs first
    (prioritizing in-tolerance pairs to maximize center_recalled, then minimizing
    Euclidean center distance). Position error stats (`median_dx_pt`, `median_dy_pt`,
    `max_dx_pt`, `max_dy_pt`) are computed over ALL matched same-label pairs so large
    spatial drifts cannot be hidden by tolerance truncation; `in_tol_*` stats are also
    reported alongside `unmatched_gt` and `unmatched_pred`.
    """
    has_page = any("page" in m for m in pred_pdf_markers) or any("page" in m for m in gt_pdf_markers)

    preds_by_page: dict[Any, list[dict[str, Any]]] = defaultdict(list)
    gts_by_page: dict[Any, list[dict[str, Any]]] = defaultdict(list)
    for m in pred_pdf_markers:
        preds_by_page[m.get("page", 0) if has_page else 0].append(m)
    for m in gt_pdf_markers:
        gts_by_page[m.get("page", 0) if has_page else 0].append(m)

    all_pages = sorted(set(preds_by_page) | set(gts_by_page))
    label_recalled = 0
    center_recalled = 0
    all_dxs: list[float] = []
    all_dys: list[float] = []
    in_tol_dxs: list[float] = []
    in_tol_dys: list[float] = []
    out_of_tol_penalty = 1e6

    for page_key in all_pages:
        gts = gts_by_page.get(page_key, [])
        preds = preds_by_page.get(page_key, [])
        if not gts or not preds:
            continue

        gt_info = [
            (normalize_label(str(m.get("label", ""))) or unicodedata.normalize("NFKC", str(m.get("label", ""))), _box_center(_extract_xyxy(m)))
            for m in gts
        ]
        pred_info = [
            (normalize_label(str(m.get("label", ""))) or unicodedata.normalize("NFKC", str(m.get("label", ""))), _box_center(_extract_xyxy(m)))
            for m in preds
        ]

        same_label_edges: list[tuple[int, int, float]] = []
        for i, (gl, (gx, gy)) in enumerate(gt_info):
            for j, (pl, (px, py)) in enumerate(pred_info):
                if gl == pl:
                    dx = abs(px - gx)
                    dy = abs(py - gy)
                    in_tol = dx <= tol_x_pt and dy <= tol_y_pt
                    cost = (0.0 if in_tol else out_of_tol_penalty) + math.hypot(dx, dy)
                    same_label_edges.append((i, j, cost))

        # Exact max-cardinality min-cost matching over ALL same-label pairs.
        # Because each label's subgraph is complete bipartite K_{m,n}, prioritizing
        # in-tolerance edges simultaneously maximizes BOTH label_recalled and center_recalled.
        matched = _max_card_min_cost_matching(len(gt_info), len(pred_info), same_label_edges)
        label_recalled += len(matched)
        for i, j, _ in matched:
            gx, gy = gt_info[i][1]
            px, py = pred_info[j][1]
            dx = abs(px - gx)
            dy = abs(py - gy)
            all_dxs.append(dx)
            all_dys.append(dy)
            if dx <= tol_x_pt and dy <= tol_y_pt:
                center_recalled += 1
                in_tol_dxs.append(dx)
                in_tol_dys.append(dy)

    n_gt = len(gt_pdf_markers)
    n_pred = len(pred_pdf_markers)
    fp = n_pred - center_recalled
    fn = n_gt - center_recalled
    unmatched_gt = n_gt - label_recalled
    unmatched_pred = n_pred - label_recalled

    label_recall = (label_recalled / n_gt) if n_gt > 0 else 1.0
    center_recall = (center_recalled / n_gt) if n_gt > 0 else 1.0
    precision = (center_recalled / n_pred) if n_pred > 0 else (1.0 if n_gt == 0 else 0.0)
    center_f1 = (
        (2.0 * precision * center_recall / (precision + center_recall))
        if (precision + center_recall) > 0.0
        else 0.0
    )

    return {
        "gt": n_gt,
        "pred": n_pred,
        "label_recalled": label_recalled,
        "center_recalled": center_recalled,
        "fp": fp,
        "fn": fn,
        "unmatched_gt": unmatched_gt,
        "unmatched_pred": unmatched_pred,
        "label_recall": label_recall,
        "center_recall": center_recall,
        "precision": precision,
        "center_f1": center_f1,
        "median_dx_pt": float(statistics.median(all_dxs)) if all_dxs else None,
        "median_dy_pt": float(statistics.median(all_dys)) if all_dys else None,
        "max_dx_pt": float(max(all_dxs)) if all_dxs else None,
        "max_dy_pt": float(max(all_dys)) if all_dys else None,
        "in_tol_median_dx_pt": float(statistics.median(in_tol_dxs)) if in_tol_dxs else None,
        "in_tol_median_dy_pt": float(statistics.median(in_tol_dys)) if in_tol_dys else None,
        "in_tol_max_dx_pt": float(max(in_tol_dxs)) if in_tol_dxs else None,
        "in_tol_max_dy_pt": float(max(in_tol_dys)) if in_tol_dys else None,
    }


# ---------------------------------------------------------------------------
# Perceptual dHash deduplication (B14)
# ---------------------------------------------------------------------------


def dhash_image(image: Image.Image, hash_size: int = 8) -> str:
    """Compute a horizontal difference perceptual hash (hex string, 16 chars for hash_size=8)."""
    if hash_size < 1:
        raise ValueError(f"hash_size must be >= 1, got {hash_size}")
    gray = image if image.mode == "L" else image.convert("L")
    resized = gray.resize((hash_size + 1, hash_size), Image.Resampling.LANCZOS)
    arr = np.asarray(resized, dtype=np.int16)
    diff = arr[:, 1:] > arr[:, :-1]
    bits = 0
    for val in diff.ravel().tolist():
        bits = (bits << 1) | (1 if val else 0)
    hex_width = math.ceil((hash_size * hash_size) / 4)
    return f"{bits:0{hex_width}x}"


def hamming_hex(a: str, b: str) -> int:
    """Bitwise Hamming distance between two equal-length hex hash strings."""
    if not isinstance(a, str) or not isinstance(b, str) or not a or len(a) != len(b):
        raise ValueError(f"Hex hashes must be non-empty equal-length strings, got {a!r} vs {b!r}")
    return (int(a, 16) ^ int(b, 16)).bit_count()
