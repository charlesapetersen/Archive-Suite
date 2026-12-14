#!/usr/bin/env python3
"""Whole-book V2 MLX inference, exact-click replay, and panel acceptance aggregator.

Implements the end-to-end Mac evaluation pipeline for W52.proc-note-link-vlm-localize
on both the 2 diagnostic books and the sealed fresh-book test split.

Always invoke live MLX inference under Archive Suite's `heavy-run.py`:
  python3 ops/autonomous/heavy-run.py run -- \\
      ~/.local/share/visionocr-ocrlab/venv/bin/python \\
      ArchiveProcessor/scripts/segbench/note_link_vlm_replay_v2.py book ...

Subcommands:
  book       Run whole-book V2 inference + single-pass & two-pass exact-click replay
             on a single book (via `--manifest` or explicit paths).
  panel      Run whole-book V2 replay across a multi-book panel manifest (reusing one
             loaded MLX model and one Swift build) and evaluate all acceptance gates.
  aggregate  Offline ($0, 0-GPU) multi-book aggregator over saved per-book V2 reports
             computing micro/macro coverage, strata, bootstrap 95% CIs, and gate checks.
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
import contextlib
import gc
import hashlib
import json
import math
import os
from pathlib import Path
import random
import statistics
import sys
import time
from typing import Any, Callable, Sequence
import unicodedata

from PIL import Image, ImageOps

_HERE = Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

import note_link_exact_replay as exact_replay
import note_link_strip_compare as strip_compare
import note_link_vlm_common as common
import note_link_vlm_mlx_eval as mlx_eval

# ---------------------------------------------------------------------------
# Canonical constants & W52 fresh-book acceptance thresholds
# ---------------------------------------------------------------------------

SCHEMA_VERSION = "w52_whole_book_v2"
DEFAULT_MAX_TOKENS = 512
DEFAULT_DPI = 300.0
LINK_MATCH_TOL_PT = 0.001
# Thin superscript '1' and narrow symbols ('*', '†') can measure 1.4-1.9 pt wide at 300 DPI
# while remaining >= 2.5 pt tall (10.4 px), clearly separated from 4x4 px dust specks.
V2_MIN_INK_W_PT = common.V2_MIN_INK_W_PT
MLX_CLEAR_CACHE_INTERVAL = 16
DEFAULT_BM_GAP_Y_MARGIN = 0.04
DEFAULT_UNLINKED_LINE_Y_PAD = 1.0
DEFAULT_ZERO_BODY_Y_PAD = 0.6

WRONG_OUTCOMES = frozenset(
    {"source_miss", "source_ambiguity", "source_oversized", "wrong_scan", "wrong_note"}
)
CANONICAL_STRATA = ("symbol", "backmatter", "numeric", "2-up/2-col", "controls")

ACCEPTANCE_MIN_EXACT_RATE = 0.75
ACCEPTANCE_MIN_GAIN_VS_VISION_PP = 15.0
ACCEPTANCE_MIN_GAIN_VS_VISION_STRIPS_PP = 5.0
ACCEPTANCE_MAX_WRONG_RATE = 0.02
ACCEPTANCE_MAX_VLM_ADDED_WRONG_RATE = 0.02
ACCEPTANCE_MAX_DUPLICATES = 0
ACCEPTANCE_MAX_BASELINE_LOST = 0
ACCEPTANCE_MAX_PEAK_FOOTPRINT_GB = 10.0
ACCEPTANCE_MAX_SWAP_GROWTH_BYTES = 256 * 1024 * 1024  # 256 MiB sustained growth guard


# ---------------------------------------------------------------------------
# Manifest verification & evidence/geometry helpers
# ---------------------------------------------------------------------------


def _write_json_atomic(path: Path, payload: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def _swift_rounded_int(value: float) -> int:
    """Match Swift `CGFloat.rounded()` (half-away-from-zero) for positive values."""
    if value >= 0.0:
        return int(math.floor(value + 0.5))
    return -int(math.floor(-value + 0.5))


def _parse_xyxy(raw: Any) -> list[float]:
    if isinstance(raw, dict):
        if {"x", "y", "w", "h"} <= set(raw.keys()):
            x, y, w, h = float(raw["x"]), float(raw["y"]), float(raw["w"]), float(raw["h"])
            return [x, y, x + w, y + h]
        if {"x", "y", "width", "height"} <= set(raw.keys()):
            x, y = float(raw["x"]), float(raw["y"])
            w, h = float(raw["width"]), float(raw["height"])
            return [x, y, x + w, y + h]
        raise ValueError(f"Unsupported box dict keys: {sorted(raw.keys())}")
    if isinstance(raw, (list, tuple)) and len(raw) == 4:
        return [float(raw[0]), float(raw[1]), float(raw[2]), float(raw[3])]
    raise ValueError(f"Unsupported box representation: {raw!r}")


def load_v2_model_manifest(
    model_dir: Path | str,
    *,
    expected: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Load and strictly verify `adapter_manifest.json` (plus `conversion_meta.json` & `preprocessor_config.json`).

    Calls `note_link_vlm_mlx_eval.load_and_verify_adapter_manifest(..., require_adapter_hashes=False)`
    to enforce pinned revision, non-empty SHA-256 adapter hashes, and required config keys, then
    validates `coord_mode`, `patch_size`, `min_pixels`, `max_pixels`, `enable_thinking`, and cross-checks
    `conversion_meta.json` and `preprocessor_config.json` when present.
    """
    model_path = Path(model_dir)
    manifest = dict(
        mlx_eval.load_and_verify_adapter_manifest(
            model_path,
            require_adapter_hashes=False,
            expected=expected,
        )
    )
    coord_mode = manifest.get("coord_mode")
    if coord_mode not in ("qwen25_abs", "qwen3_norm1000"):
        raise ValueError(f"adapter_manifest.json invalid coord_mode: {coord_mode!r}")

    patch_size = manifest.get("patch_size")
    if type(patch_size) is not int or patch_size <= 0:
        raise ValueError(f"adapter_manifest.json invalid patch_size: {patch_size!r}")

    min_pixels = manifest.get("min_pixels")
    max_pixels = manifest.get("max_pixels")
    if type(min_pixels) is not int or type(max_pixels) is not int or min_pixels <= 0 or max_pixels < min_pixels:
        raise ValueError(
            f"adapter_manifest.json invalid pixel bounds: min_pixels={min_pixels!r}, max_pixels={max_pixels!r}"
        )

    enable_thinking = manifest.get("enable_thinking")
    if not isinstance(enable_thinking, bool):
        raise ValueError(
            f"adapter_manifest.json enable_thinking must be a bool, got {type(enable_thinking).__name__}: {enable_thinking!r}"
        )

    # Cross-verify conversion_meta.json if present and capture quantization/disk provenance.
    conv_path = model_path / "conversion_meta.json"
    conv_meta: dict[str, Any] | None = None
    if conv_path.is_file():
        conv_meta = json.loads(conv_path.read_text(encoding="utf-8"))
        if not isinstance(conv_meta, dict):
            raise ValueError(f"conversion_meta.json must be a JSON object: {conv_path}")
        cross_checks = (
            ("base_model", "model_id"),
            ("revision", "revision"),
            ("coord_mode", "coord_mode"),
            ("patch_size", "patch_size"),
            ("min_pixels", "min_pixels"),
            ("max_pixels", "max_pixels"),
            ("enable_thinking", "enable_thinking"),
        )
        mismatches = {}
        for ck, mk in cross_checks:
            if ck in conv_meta and conv_meta[ck] != manifest.get(mk):
                mismatches[ck] = {"conversion_meta": conv_meta[ck], "adapter_manifest": manifest.get(mk)}
        if "bits" in conv_meta and "mlx_bits" in manifest and conv_meta["bits"] != manifest["mlx_bits"]:
            mismatches["bits"] = {"conversion_meta": conv_meta["bits"], "adapter_manifest": manifest["mlx_bits"]}
        if mismatches:
            raise ValueError(f"conversion_meta.json disagrees with adapter_manifest.json: {mismatches}")

    # Cross-verify preprocessor_config.json if present (catches unpatched pixel bounds or patch_size).
    preproc_path = model_path / "preprocessor_config.json"
    if preproc_path.is_file():
        preproc = json.loads(preproc_path.read_text(encoding="utf-8"))
        if isinstance(preproc, dict):
            if "patch_size" in preproc and int(preproc["patch_size"]) != patch_size:
                raise ValueError(
                    f"preprocessor_config.json patch_size={preproc['patch_size']} != adapter_manifest.json patch_size={patch_size}"
                )
            if "min_pixels" in preproc and int(preproc["min_pixels"]) != min_pixels:
                raise ValueError(
                    f"preprocessor_config.json min_pixels={preproc['min_pixels']} != adapter_manifest.json min_pixels={min_pixels}"
                )
            if "max_pixels" in preproc and int(preproc["max_pixels"]) != max_pixels:
                raise ValueError(
                    f"preprocessor_config.json max_pixels={preproc['max_pixels']} != adapter_manifest.json max_pixels={max_pixels}"
                )

    bit_width = mlx_eval._resolve_model_bit_width(model_path, manifest)
    if bit_width is not None:
        manifest["mlx_bits"] = bit_width
    if conv_meta is not None:
        manifest["conversion_meta"] = {
            k: conv_meta.get(k)
            for k in (
                "merge_mode",
                "bits",
                "q_group_size",
                "q_mode",
                "merged_lora_tensors",
                "disk_bytes",
                "disk_gb",
                "disk_gib",
            )
            if k in conv_meta
        }
    return manifest


def normalize_evidence(raw: dict[str, Any]) -> dict[str, Any]:
    """Normalize either W52 replay evidence or legacy capture schema into replay evidence."""
    if not isinstance(raw, dict) or not isinstance(raw.get("pages"), list):
        raise ValueError("Evidence must be a JSON object with a 'pages' list")
    pages = raw["pages"]
    if pages and any("raised" in p for p in pages):
        return exact_replay.captured_evidence(raw)
    if pages:
        for p in pages:
            for field in ("lines", "markers", "raised_labels"):
                items = p.get(field) or []
                if items and "rect" in items[0] and "box" not in items[0]:
                    return exact_replay.captured_evidence(raw)
    normalized_pages = []
    for p in pages:
        normalized_pages.append(
            {
                "index": int(p["index"]),
                "transform": [float(v) for v in p["transform"]],
                "rules": [float(v) for v in p.get("rules", [])],
                "lines": list(p.get("lines", [])),
                "markers": list(p.get("markers", [])),
                "raised_labels": list(p.get("raised_labels", [])),
            }
        )
    return {"pages": normalized_pages, "unread": [int(i) for i in raw.get("unread", [])]}


def invert_affine_transform(t: Sequence[float]) -> list[float]:
    """Compute the exact inverse of a 2D affine transform `[a, b, c, d, tx, ty]`."""
    if len(t) != 6:
        raise ValueError(f"Affine transform must have 6 elements, got {len(t)}")
    a, b, c, d, tx, ty = [float(v) for v in t]
    if not all(math.isfinite(v) for v in (a, b, c, d, tx, ty)):
        raise ValueError(f"Non-finite affine transform: {t!r}")
    det = a * d - b * c
    if not math.isfinite(det) or abs(det) < 1e-12:
        raise ValueError(f"Singular affine transform (det={det}): {t!r}")
    a_i = d / det
    b_i = -b / det
    c_i = -c / det
    d_i = a / det
    tx_i = -(a_i * tx + c_i * ty)
    ty_i = -(b_i * tx + d_i * ty)
    return [a_i, b_i, c_i, d_i, tx_i, ty_i]


def pdf_box_to_evidence(pdf_box: Sequence[float], to_pdf: Sequence[float]) -> list[float]:
    """Invert a PDF-point xyxy rectangle back to evidence-space normalized xyxy."""
    box = [float(v) for v in pdf_box]
    if len(box) != 4 or not exact_replay.has_area(box):
        raise ValueError(f"Invalid pdf_box: {pdf_box!r}")
    inv = invert_affine_transform(to_pdf)
    return exact_replay.transformed(box, inv)


def estimate_scan_size(
    page_evidence: dict[str, Any],
    *,
    frame: Sequence[float] = (0.0, 0.0, 1.0, 1.0),
    scan_page_geom: dict[str, Any] | None = None,
    dpi: float = DEFAULT_DPI,
) -> tuple[int, int]:
    """Compute 300-DPI scan pixel dimensions `(width, height)` matching `note_link_strip_driver.swift`."""
    if dpi <= 0:
        raise ValueError(f"dpi must be positive, got {dpi}")
    scale = float(dpi) / 72.0
    if scan_page_geom is not None and "bounds" in scan_page_geom:
        l, b, r, t_edge = [float(v) for v in scan_page_geom["bounds"]]
        rot = int(scan_page_geom.get("rotation", 0)) % 360
        w_pt, h_pt = (t_edge - b, r - l) if (rot % 180 != 0) else (r - l, t_edge - b)
    else:
        t = page_evidence.get("transform")
        if not isinstance(t, (list, tuple)) or len(t) != 6:
            raise ValueError(f"Page {page_evidence.get('index')} missing 6-element transform")
        a, b, c, d, _tx, _ty = [float(v) for v in t]
        fw = float(frame[2]) - float(frame[0])
        fh = float(frame[3]) - float(frame[1])
        if fw <= 0 or fh <= 0:
            raise ValueError(f"Invalid frame: {frame!r}")
        w_pt = math.hypot(a, b) * fw
        h_pt = math.hypot(c, d) * fh
    if not (math.isfinite(w_pt) and math.isfinite(h_pt) and w_pt > 0 and h_pt > 0):
        raise ValueError(f"Invalid scan point dimensions: {(w_pt, h_pt)}")
    return max(1, _swift_rounded_int(w_pt * scale)), max(1, _swift_rounded_int(h_pt * scale))


def normalize_frames(
    raw_frames: dict[Any, Any] | None,
    evidence: dict[str, Any],
) -> dict[int, tuple[list[float], int]]:
    """Normalize optional `frames` map (`page_index -> ([fx0, fy0, fx1, fy1], source_index)`)."""
    out: dict[int, tuple[list[float], int]] = {}
    if raw_frames:
        for k, v in raw_frames.items():
            idx = int(k)
            frame_box, src_idx = v
            out[idx] = ([float(x) for x in frame_box], int(src_idx))
    for p in evidence.get("pages", []):
        idx = int(p["index"])
        if idx not in out:
            out[idx] = ([0.0, 0.0, 1.0, 1.0], idx)
    return out


# ---------------------------------------------------------------------------
# Pure merging of VLM candidates into baseline evidence
# ---------------------------------------------------------------------------


def _clamp_unit_box(box: Sequence[float], eps: float = 1e-6) -> list[float] | None:
    x0, y0, x1, y1 = [float(v) for v in box]
    if not all(math.isfinite(v) for v in (x0, y0, x1, y1)) or x1 <= x0 or y1 <= y0:
        return None
    if x1 <= -eps or y1 <= -eps or x0 >= 1.0 + eps or y0 >= 1.0 + eps:
        return None
    cx0 = max(0.0, min(1.0, x0))
    cy0 = max(0.0, min(1.0, y0))
    cx1 = max(0.0, min(1.0, x1))
    cy1 = max(0.0, min(1.0, y1))
    if cx1 <= cx0 or cy1 <= cy0:
        return None
    return [cx0, cy0, cx1, cy1]


def _boxes_overlap(a: Sequence[float], b: Sequence[float]) -> bool:
    return exact_replay.has_area(exact_replay.intersection(a, b))


def _matches_host_line(ev_box: Sequence[float], lines: Sequence[dict[str, Any]]) -> bool:
    cx, cy = exact_replay.center(ev_box)
    for line in lines:
        lb = _parse_xyxy(line["box"])
        if (lb[0] - 0.020) <= cx <= (lb[2] + 0.030) and (lb[1] - 0.015) <= cy <= (lb[3] + 0.005):
            return True
    return False


def _sort_evidence_markers_reading_order(
    markers: list[dict[str, Any]],
    lines: Sequence[dict[str, Any]],
) -> list[dict[str, Any]]:
    """Deterministic reading-order sort: column-aware line rows, then left-to-right x."""
    if len(markers) <= 1:
        return list(markers)
    if not lines:
        return common.sort_markers_canonical(markers)

    line_boxes = [_parse_xyxy(l["box"]) for l in lines]
    wide_boxes = [b for l, b in zip(lines, line_boxes) if len(str(l.get("text", ""))) >= 4]
    cols = strip_compare.col_regions(wide_boxes) if wide_boxes else [(0.0, 1.0)]

    def _col_index(cx: float) -> int:
        for ci, (cl, cr) in enumerate(cols):
            if cl <= cx < cr:
                return ci
        best_ci = 0
        best_dist = float("inf")
        for ci, (cl, cr) in enumerate(cols):
            d = 0.0 if cl <= cx <= cr else min(abs(cx - cl), abs(cx - cr))
            if d < best_dist:
                best_dist = d
                best_ci = ci
        return best_ci

    def _sort_key(site: dict[str, Any]) -> tuple[Any, ...]:
        mb = _parse_xyxy(site["box"])
        mx, my = exact_replay.center(mb)
        col_idx = _col_index(mx)
        best_row_y: float | None = None
        best_dy = float("inf")
        for lb in line_boxes:
            if (lb[0] - 0.045) <= mx <= (lb[2] + 0.045) and (lb[1] - 0.015) <= my <= (lb[3] + 0.015):
                lmy = 0.5 * (lb[1] + lb[3])
                dy = abs(my - lmy)
                if dy < best_dy:
                    best_dy = dy
                    best_row_y = lmy
        row_y = best_row_y if best_row_y is not None else my
        lbl = unicodedata.normalize("NFKC", str(site.get("label", "")))
        return (
            col_idx,
            round(row_y, 6),
            round(mx, 6),
            round(mb[0], 6),
            round(mb[1], 6),
            round(mb[2], 6),
            round(mb[3], 6),
            lbl,
        )

    return sorted(markers, key=_sort_key)


def _resolve_candidate_boxes(
    cand: dict[str, Any],
    to_pdf: Sequence[float],
    default_frame: Sequence[float],
) -> tuple[list[float], list[float]] | None:
    """Convert a VLM candidate dict into `(ev_box_xyxy, pdf_box_xyxy)`."""
    if "pdf_box" in cand and cand["pdf_box"] is not None:
        pdf_box = _parse_xyxy(cand["pdf_box"])
        if not exact_replay.has_area(pdf_box):
            return None
        ev_box = pdf_box_to_evidence(pdf_box, to_pdf)
        clamped = _clamp_unit_box(ev_box)
        if clamped is None:
            return None
        # Re-project if clamped near boundary, else preserve exact pdf_box.
        if clamped != ev_box:
            pdf_box = exact_replay.transformed(clamped, to_pdf)
        return clamped, pdf_box

    if "scan_box" in cand and cand["scan_box"] is not None:
        scan_box = _parse_xyxy(cand["scan_box"])
        if not exact_replay.has_area(scan_box):
            return None
        frame = cand.get("frame") or default_frame
        ev_box = strip_compare.from_local(scan_box, frame)
        clamped = _clamp_unit_box(ev_box)
        if clamped is None:
            return None
        pdf_box = exact_replay.transformed(clamped, to_pdf)
        if not exact_replay.has_area(pdf_box):
            return None
        return clamped, pdf_box

    if "ev_box" in cand and cand["ev_box"] is not None:
        ev_box = _parse_xyxy(cand["ev_box"])
        clamped = _clamp_unit_box(ev_box)
        if clamped is None:
            return None
        pdf_box = exact_replay.transformed(clamped, to_pdf)
        if not exact_replay.has_area(pdf_box):
            return None
        return clamped, pdf_box

    if "box" in cand and cand["box"] is not None:
        ev_box = _parse_xyxy(cand["box"])
        clamped = _clamp_unit_box(ev_box)
        if clamped is None:
            return None
        pdf_box = exact_replay.transformed(clamped, to_pdf)
        if not exact_replay.has_area(pdf_box):
            return None
        return clamped, pdf_box

    return None


def _linked_baseline_marker_indices(
    base_markers: Sequence[dict[str, Any]],
    to_pdf: Sequence[float],
    page_link_rects: Sequence[Sequence[float]],
) -> set[int]:
    """Match baseline emitted links 1-to-1 to baseline OCR markers on a page."""
    if not base_markers or not page_link_rects:
        return set()
    m_pdfs = [exact_replay.transformed(_parse_xyxy(m["box"]), to_pdf) for m in base_markers]
    pair_cands: list[tuple[float, float, int, int]] = []
    for li, lr in enumerate(page_link_rects):
        lcx, lcy = exact_replay.center(lr)
        for mi, mpdf in enumerate(m_pdfs):
            inter = exact_replay.intersection(mpdf, lr)
            if not exact_replay.has_area(inter):
                continue
            iarea = (inter[2] - inter[0]) * (inter[3] - inter[1])
            mcx, mcy = exact_replay.center(mpdf)
            pair_cands.append((math.hypot(mcx - lcx, mcy - lcy), -iarea, li, mi))
    pair_cands.sort()
    used_links: set[int] = set()
    linked_markers: set[int] = set()
    for _dist, _neg_area, li, mi in pair_cands:
        if li in used_links or mi in linked_markers:
            continue
        used_links.add(li)
        linked_markers.add(mi)
    return linked_markers


def merge_vlm_markers_with_report(
    evidence: dict[str, Any],
    vlm_candidates_by_page: dict[int, Sequence[dict[str, Any]]],
    *,
    frames: dict[int, tuple[list[float], int]] | None = None,
    baseline_links: Sequence[dict[str, Any]] | None = None,
    require_host_line: bool = True,
    max_pdf_w_pt: float = common.MAX_GLYPH_W_PT,
    max_pdf_h_pt: float = common.MAX_GLYPH_H_PT,
) -> tuple[dict[str, Any], dict[str, Any]]:
    """Pure merge of deduplicated VLM PDF/scan markers into baseline evidence with audit stats.

    - Converts each candidate (`pdf_box`, `scan_box`, `ev_box`, or `box`) into evidence-space
      `{"label": ..., "box": {"x", "y", "w", "h"}}` (exact affine inverse of `to_pdf`,
      including rotated/offset pages).
    - Never mutates `evidence` or disturbs baseline-linked markers.
    - Rejects invalid labels, degenerate/out-of-page geometry, oversized PDF boxes
      (`> max_pdf_w_pt x max_pdf_h_pt`), and off-line margin specks (when `lines` exist).
    - Abstains on BOTH sides when two VLM candidates overlap with conflicting labels.
    - When `baseline_links` is supplied: strictly protects every baseline-linked marker, skips
      same-label overlaps with baseline, and allows an unambiguous VLM marker to replace an
      *unlinked* conflicting-label Vision misread (e.g. Vision read '43' as '41' or '59' as '9').
      When `baseline_links` is None: treats all baseline markers as protected.
    - Emits merged markers in deterministic reading order.
    """
    counts: Counter[str] = Counter()
    per_page: dict[str, dict[str, int]] = {}
    out_pages: list[dict[str, Any]] = []

    link_rects_by_page: dict[int, list[list[float]]] = defaultdict(list)
    if baseline_links is not None:
        for lk in baseline_links:
            if "page" in lk and "rect" in lk:
                link_rects_by_page[int(lk["page"])].append([float(v) for v in lk["rect"]])
            elif "source" in lk and "marker_pdf" in lk:
                link_rects_by_page[int(lk["source"])].append(_parse_xyxy(lk["marker_pdf"]))

    for page in evidence.get("pages", []):
        idx = int(page["index"])
        base_markers = list(page.get("markers", []))
        offered_raw = list(vlm_candidates_by_page.get(idx, ()))
        if not offered_raw:
            out_pages.append(dict(page, markers=base_markers))
            continue

        to_pdf = page["transform"]
        page_frame = frames[idx][0] if (frames and idx in frames) else [0.0, 0.0, 1.0, 1.0]
        lines = page.get("lines", [])
        page_counts: Counter[str] = Counter()
        page_counts["offered"] = len(offered_raw)

        # Pass 1: validate label, geometry, size guard, and host-line attachment.
        valid_items: list[dict[str, Any]] = []
        for cand in offered_raw:
            norm_lbl = common.normalize_label(str(cand.get("label", "")))
            if norm_lbl is None:
                page_counts["skipped_invalid_label"] += 1
                continue
            try:
                resolved = _resolve_candidate_boxes(cand, to_pdf, page_frame)
            except (ValueError, TypeError, KeyError):
                resolved = None
            if resolved is None:
                page_counts["skipped_invalid_geometry"] += 1
                continue
            ev_box, pdf_box = resolved
            pdf_w = pdf_box[2] - pdf_box[0]
            pdf_h = pdf_box[3] - pdf_box[1]
            if pdf_w > (float(max_pdf_w_pt) + 1e-6) or pdf_h > (float(max_pdf_h_pt) + 1e-6):
                page_counts["skipped_oversized"] += 1
                continue
            if require_host_line and lines and not _matches_host_line(ev_box, lines):
                page_counts["skipped_off_host_line"] += 1
                continue
            valid_items.append({"label": norm_lbl, "ev_box": ev_box, "pdf_box": pdf_box})

        base_boxes = [
            (
                common.normalize_label(str(m.get("label", "")))
                or unicodedata.normalize("NFKC", str(m.get("label", ""))),
                _parse_xyxy(m["box"]),
            )
            for m in base_markers
        ]
        if baseline_links is None:
            protected_base = set(range(len(base_markers)))
        else:
            protected_base = _linked_baseline_marker_indices(
                base_markers, to_pdf, link_rects_by_page.get(idx, ())
            )

        # Pass 2: check overlap against baseline markers.
        # - Always protect linked baseline markers (or all baseline markers when baseline_links is None).
        # - Always skip same-label overlaps (no duplicate).
        # - Record unlinked conflicting-label baseline markers as replaceable if the VLM candidate survives.
        disjoint_from_base: list[dict[str, Any]] = []
        for item in valid_items:
            ev_box = item["ev_box"]
            lbl = item["label"]
            overlapping_indices = [
                bi for bi, (_blbl, bbox) in enumerate(base_boxes) if _boxes_overlap(ev_box, bbox)
            ]
            if overlapping_indices:
                if any(bi in protected_base for bi in overlapping_indices):
                    if any(base_boxes[bi][0] != lbl for bi in overlapping_indices if bi in protected_base):
                        page_counts["skipped_baseline_conflict"] += 1
                    else:
                        page_counts["skipped_baseline_overlap"] += 1
                    continue
                if any(base_boxes[bi][0] == lbl for bi in overlapping_indices):
                    page_counts["skipped_baseline_overlap"] += 1
                    continue
                # Overlaps ONLY unlinked conflicting-label Vision misreads -> eligible to supersede.
                disjoint_from_base.append(dict(item, _replaces_base=tuple(overlapping_indices)))
                continue
            disjoint_from_base.append(dict(item, _replaces_base=()))

        # Pass 3: abstain on BOTH sides when offered VLM candidates overlap with conflicting labels.
        conflicted: set[int] = set()
        for i in range(len(disjoint_from_base)):
            for j in range(i + 1, len(disjoint_from_base)):
                if disjoint_from_base[i]["label"] != disjoint_from_base[j]["label"] and _boxes_overlap(
                    disjoint_from_base[i]["ev_box"], disjoint_from_base[j]["ev_box"]
                ):
                    conflicted.add(i)
                    conflicted.add(j)
        if conflicted:
            page_counts["skipped_vlm_conflict"] += len(conflicted)

        # Pass 4: deterministic canonical order before greedy non-overlap acceptance.
        non_conflicted = [
            disjoint_from_base[i] for i in range(len(disjoint_from_base)) if i not in conflicted
        ]
        non_conflicted.sort(
            key=lambda it: (
                round(it["ev_box"][1], 6),
                round(it["ev_box"][0], 6),
                round(it["ev_box"][3], 6),
                round(it["ev_box"][2], 6),
                it["label"],
            )
        )

        added_sites: list[dict[str, Any]] = []
        added_boxes: list[list[float]] = []
        replaced_base_indices: set[int] = set()

        for item in non_conflicted:
            ev_box = item["ev_box"]
            lbl = item["label"]
            if any(_boxes_overlap(ev_box, abox) for abox in added_boxes):
                page_counts["skipped_vlm_overlap"] += 1
                continue
            added_sites.append({"label": lbl, "box": exact_replay.xywh(ev_box)})
            added_boxes.append(ev_box)
            page_counts["added"] += 1
            if item["_replaces_base"]:
                replaced_base_indices.update(item["_replaces_base"])
                page_counts["replaced_unlinked_baseline_conflict"] += 1

        kept_base_markers = [
            m for bi, m in enumerate(base_markers) if bi not in replaced_base_indices
        ]
        combined = (
            _sort_evidence_markers_reading_order(kept_base_markers + added_sites, lines)
            if (added_sites or replaced_base_indices)
            else base_markers
        )
        out_pages.append(dict(page, markers=combined))
        counts.update(page_counts)
        per_page[str(idx)] = dict(page_counts)

    merged = dict(evidence)
    merged["pages"] = out_pages
    report = {
        "counts": dict(counts),
        "per_page": per_page,
    }
    return merged, report


def merge_vlm_markers_into_evidence(
    evidence: dict[str, Any],
    vlm_candidates_by_page: dict[int, Sequence[dict[str, Any]]],
    *,
    frames: dict[int, tuple[list[float], int]] | None = None,
    baseline_links: Sequence[dict[str, Any]] | None = None,
    require_host_line: bool = True,
    max_pdf_w_pt: float = common.MAX_GLYPH_W_PT,
    max_pdf_h_pt: float = common.MAX_GLYPH_H_PT,
) -> dict[str, Any]:
    """Pure convenience wrapper returning only the merged evidence dict."""
    merged, _ = merge_vlm_markers_with_report(
        evidence,
        vlm_candidates_by_page,
        frames=frames,
        baseline_links=baseline_links,
        require_host_line=require_host_line,
        max_pdf_w_pt=max_pdf_w_pt,
        max_pdf_h_pt=max_pdf_h_pt,
    )
    return merged


# ---------------------------------------------------------------------------
# Deterministic MLX greedy VLM tile runner
# ---------------------------------------------------------------------------


def _normalize_grid(grid: Any) -> list[int] | None:
    if grid is None:
        return None
    if hasattr(grid, "tolist"):
        grid = grid.tolist()
    if isinstance(grid, (list, tuple)) and grid and isinstance(grid[0], (list, tuple)):
        grid = grid[0]
    if not isinstance(grid, (list, tuple)) or len(grid) != 3:
        return None
    out = [int(v) for v in grid]
    return out if all(v > 0 for v in out) else None


class MlxTileRunner:
    """Lazy-loading, deterministic greedy MLX tile inference runner pinned to `adapter_manifest.json`."""

    def __init__(
        self,
        model_dir: Path | str,
        manifest: dict[str, Any],
        *,
        max_tokens: int = DEFAULT_MAX_TOKENS,
        clear_cache_interval: int = MLX_CLEAR_CACHE_INTERVAL,
    ) -> None:
        self.model_dir = Path(model_dir)
        self.manifest = dict(manifest)
        self.coord_mode = str(manifest["coord_mode"])
        self.patch_size = int(manifest["patch_size"])
        self.min_pixels = int(manifest["min_pixels"])
        self.max_pixels = int(manifest["max_pixels"])
        self.enable_thinking = bool(manifest["enable_thinking"])
        self.max_tokens = int(max_tokens)
        self.clear_cache_interval = max(1, int(clear_cache_interval))
        self.cold_load_s: float | None = None
        self.peak_mlx_bytes: int | None = None
        self._model: Any = None
        self._processor: Any = None
        self._tokenizer: Any = None
        self._image_token_index: Any = None
        self._prompt_str: str = common.build_prompt(coord_mode=self.coord_mode)
        self._mx: Any = None
        self._stream_generate: Any = None
        self._prepare_inputs: Any = None
        self._cache_scope_stack: contextlib.ExitStack | None = None
        self._tiles_inferred: int = 0

    def __enter__(self) -> "MlxTileRunner":
        return self

    def __exit__(self, *_exc: Any) -> None:
        self.close()

    def close(self) -> None:
        mx = self._mx
        if mx is not None and hasattr(mx, "clear_cache"):
            try:
                mx.clear_cache()
            except Exception:
                pass
        if self._cache_scope_stack is not None:
            try:
                self._cache_scope_stack.close()
            finally:
                self._cache_scope_stack = None

    def ensure_loaded(self) -> None:
        if self._model is not None:
            return
        import model_store

        model_store.use()  # Must run before huggingface_hub / mlx_vlm import

        import mlx.core as mx
        from mlx_vlm import load, stream_generate
        from mlx_vlm.utils import prepare_inputs

        stack = contextlib.ExitStack()
        stack.enter_context(mlx_eval._mlx_cache_limit_scope(mx, mlx_eval.MLX_CACHE_LIMIT_BYTES))
        try:
            t0 = time.monotonic()
            model, processor = load(str(self.model_dir), trust_remote_code=False)
            self.cold_load_s = round(time.monotonic() - t0, 4)

            mlx_eval.pin_image_processor(processor, min_pixels=self.min_pixels, max_pixels=self.max_pixels)
            vcfg = getattr(model.config, "vision_config", None)
            loaded_patch = int(getattr(vcfg, "patch_size", common.QWEN25_PATCH_SIZE))
            if loaded_patch != self.patch_size:
                raise ValueError(
                    f"Loaded model patch_size={loaded_patch} != adapter_manifest.json patch_size={self.patch_size}"
                )
            self._model = model
            self._processor = processor
            self._tokenizer = getattr(processor, "tokenizer", processor)
            # Qwen2.5-VL exposes image_token_index; Qwen3-VL exposes image_token_id (with image_token_index=None).
            img_tok = getattr(model.config, "image_token_index", None)
            if img_tok is None:
                img_tok = getattr(model.config, "image_token_id", None)
            self._image_token_index = img_tok
            self._mx = mx
            self._stream_generate = stream_generate
            self._prepare_inputs = prepare_inputs
            self._cache_scope_stack = stack
            self.peak_mlx_bytes = int(mx.get_peak_memory())
        except Exception:
            stack.close()
            raise

    def infer_tile(self, image_rgb: Image.Image) -> dict[str, Any]:
        self.ensure_loaded()
        mx = self._mx
        t0 = time.monotonic()
        chat_prompt = mlx_eval._apply_mlx_chat_template(
            self._processor,
            self._model.config,
            self._prompt_str,
            enable_thinking=self.enable_thinking,
        )
        tensors = self._prepare_inputs(
            self._processor,
            images=[image_rgb],
            prompts=chat_prompt,
            image_token_index=self._image_token_index,
        )
        grid_thw = _normalize_grid(tensors.get("image_grid_thw"))
        if grid_thw is not None:
            proc_w = int(grid_thw[2]) * self.patch_size
            proc_h = int(grid_thw[1]) * self.patch_size
        elif self.coord_mode == "qwen3_norm1000":
            proc_w, proc_h = 1000, 1000
        else:
            proc_w, proc_h = image_rgb.size
        input_tokens = int(tensors["input_ids"].size)

        gen_token_ids, streamed_text, gen_tokens, capped, finish_reason = mlx_eval.collect_mlx_stream_output(
            self._stream_generate(
                self._model,
                self._processor,
                chat_prompt,
                temperature=0.0,
                repetition_penalty=None,
                max_tokens=self.max_tokens,
                verbose=False,
                mask=tensors.pop("attention_mask", None),
                **tensors,
            ),
            max_tokens=self.max_tokens,
        )
        mx.synchronize()
        elapsed_s = round(time.monotonic() - t0, 4)
        raw_text, raw_with_special_tokens = mlx_eval.decode_generated_tokens(
            self._tokenizer,
            gen_token_ids,
            streamed_text,
        )
        peak_mlx = int(mx.get_peak_memory())
        self.peak_mlx_bytes = max(self.peak_mlx_bytes or 0, peak_mlx)
        self._tiles_inferred += 1
        if self._tiles_inferred % self.clear_cache_interval == 0 and hasattr(mx, "clear_cache"):
            mx.clear_cache()
        return {
            "raw_text": raw_text,
            "raw_with_special_tokens": raw_with_special_tokens,
            "generated_token_ids": gen_token_ids,
            "image_grid_thw": grid_thw,
            "proc_size": [proc_w, proc_h],
            "input_tokens": input_tokens,
            "generation_tokens": gen_tokens,
            "max_tokens": self.max_tokens,
            "finish_reason": finish_reason,
            "capped": bool(capped),
            "elapsed_s": elapsed_s,
            "peak_mlx_bytes": peak_mlx,
        }


# ---------------------------------------------------------------------------
# Truth-free VLM stage: Stage-1 routing -> 2D tiling -> crop -> MLX -> ink -> dedupe -> merge
# ---------------------------------------------------------------------------


def _load_clean_gray_and_rgb(path: Path) -> tuple[Image.Image, Image.Image]:
    """Open a rendered 300-DPI strip once and return detached `(gray_L, rgb)` images."""
    with Image.open(path) as img:
        oriented = ImageOps.exif_transpose(img)
        gray = oriented.convert("L")
        gray.load()
        rgb = oriented.convert("RGB")
        rgb.load()
        return gray.copy(), rgb.copy()


# ---------------------------------------------------------------------------
# Configurable 2D tiling & provably-sound Tier A1 truth-free tile pruning
# ---------------------------------------------------------------------------


def plan_2d_tiles_configurable(
    page_evidence: dict[str, Any],
    *,
    scan_size: tuple[int, int],
    frame: Sequence[float] = (0.0, 0.0, 1.0, 1.0),
    max_tile_px: int = common.V2_MAX_PIXELS,
    factor: int = common.QWEN25_FACTOR,
    tile_overlap_lines: float | None = None,
    tile_min_height: int | None = None,
    tile_h_thresh: float | None = None,
) -> list[dict[str, Any]]:
    """Plan overlapping 2D 300-DPI tiles, defaulting bit-for-bit to `common.plan_2d_tiles`.

    When all three optional overrides (`tile_overlap_lines`, `tile_min_height`, `tile_h_thresh`)
    are `None`, delegates directly to `common.plan_2d_tiles`. Otherwise mirrors its exact column,
    footnote-exclusion, `max_tile_px` no-downscale cap, and `owner_box` seam semantics with the
    requested parameter overrides (for controlled A/B latency evaluation).
    """
    if tile_overlap_lines is None and tile_min_height is None and tile_h_thresh is None:
        return common.plan_2d_tiles(
            page_evidence,
            scan_size=scan_size,
            frame=frame,
            max_tile_px=max_tile_px,
            factor=factor,
        )

    eff_overlap_lines = 1.5 if tile_overlap_lines is None else float(tile_overlap_lines)
    eff_min_h = (10 * int(factor)) if tile_min_height is None else int(tile_min_height)
    eff_h_thresh = 1150.0 if tile_h_thresh is None else float(tile_h_thresh)

    if not math.isfinite(eff_overlap_lines) or eff_overlap_lines < 0.0:
        raise ValueError(f"tile_overlap_lines must be finite and >= 0, got {tile_overlap_lines!r}")
    if eff_min_h < int(factor):
        raise ValueError(f"tile_min_height must be >= factor ({factor}), got {tile_min_height!r}")
    if not math.isfinite(eff_h_thresh) or eff_h_thresh <= 0.0:
        raise ValueError(f"tile_h_thresh must be finite and > 0, got {tile_h_thresh!r}")

    sw, sh = int(scan_size[0]), int(scan_size[1])
    if sw <= 0 or sh <= 0:
        raise ValueError(f"Invalid scan_size: {scan_size!r}")
    if max_tile_px <= 0:
        raise ValueError(f"Invalid max_tile_px: {max_tile_px}")
    if factor <= 0:
        raise ValueError(f"Invalid factor: {factor}")
    frame_box = [float(v) for v in frame]
    unit_page = [0.0, 0.0, 1.0, 1.0]

    raw_lines = [(line.get("text", ""), common._line_xyxy(line)) for line in page_evidence.get("lines", [])]
    lines = [(t, b) for t, b in raw_lines if len(t) >= 4] or raw_lines
    if not lines:
        return []

    raised_labels = page_evidence.get("raised_labels", [])
    regions = common._col_regions([b for _, b in lines])
    tiles: list[dict[str, Any]] = []

    for col_idx, (col_l, col_r) in enumerate(regions):
        column = [
            (text, box)
            for text, box in lines
            if col_l <= common._box_center(box)[0] < col_r
            and box[0] >= col_l - 0.01
            and box[2] <= col_r + 0.01
        ]
        if not column:
            continue

        typical = max(statistics.median(b[3] - b[1] for _, b in column), 12.0 / sh)
        note_starts = [
            b[1]
            for text, b in column
            if b[1] > 0.66
            and common._LEADING_NOTE_RE.match(text)
            and ((b[3] - b[1]) < 0.95 * typical or (text.lstrip()[:1] in common.VALID_SYMBOLS))
        ]
        for raised in raised_labels:
            rx, ry = common._box_center(common._line_xyxy(raised))
            if col_l <= rx < col_r and ry > 0.66:
                note_starts.append(ry)
        stop = min(note_starts, default=0.96)

        body = [(t, b) for t, b in column if 0.04 < b[1] < stop and (b[3] - b[1]) < 2.2 * typical]
        if not body:
            body = [(t, b) for t, b in column if b[1] < stop] or column

        body_sorted = sorted(body, key=lambda item: item[1][1])
        gaps = [
            body_sorted[i + 1][1][1] - body_sorted[i][1][1]
            for i in range(len(body_sorted) - 1)
            if 0.6 * typical <= (body_sorted[i + 1][1][1] - body_sorted[i][1][1]) <= 3.0 * typical
        ]
        pitch = statistics.median(gaps) if gaps else 1.4 * typical

        x_margin = max(0.025, 1.5 * typical)
        ev_x0 = max(col_l, min(b[0] for _, b in body) - x_margin)
        ev_x1 = min(col_r, max(b[2] for _, b in body) + x_margin)
        ev_y0 = max(0.0, min(b[1] for _, b in body) - 0.8 * typical)
        ev_y1 = min(1.0, max(b[3] for _, b in body) + 0.8 * typical, stop)

        scan_env = common._intersection(common._to_local([ev_x0, ev_y0, ev_x1, ev_y1], frame_box), unit_page)
        if not common._has_area(scan_env):
            continue
        sx0, sy0, sx1, sy1 = scan_env
        col_px_w = (sx1 - sx0) * sw
        col_px_h = (sy1 - sy0) * sh
        if col_px_w < 8 or col_px_h < 8:
            continue

        h_slices: list[tuple[float, float, float, float]] = []
        span_x = sx1 - sx0
        if col_px_w <= eff_h_thresh:
            h_slices.append((sx0, sx1, sx0, sx1))
        elif col_px_w * 0.54 <= max(1250.0, eff_h_thresh):
            mid_x = sx0 + 0.50 * span_x
            h_slices.append((sx0, sx0 + 0.54 * span_x, sx0, mid_x))
            h_slices.append((sx0 + 0.46 * span_x, sx1, mid_x, sx1))
        else:
            n_h = max(2, math.ceil(col_px_w / max(1050.0, eff_h_thresh * 0.9)))
            step_x = span_x / n_h
            ov_x = 0.04 * span_x
            for k in range(n_h):
                ox0 = sx0 + k * step_x
                ox1 = sx1 if k == n_h - 1 else sx0 + (k + 1) * step_x
                tx0 = sx0 if k == 0 else max(sx0, ox0 - ov_x)
                tx1 = sx1 if k == n_h - 1 else min(sx1, ox1 + ov_x)
                h_slices.append((tx0, tx1, ox0, ox1))

        frame_h = max(1e-6, frame_box[3] - frame_box[1])
        pitch_px = (pitch / frame_h) * sh
        typical_px = (typical / frame_h) * sh

        for h_idx, (tx0, tx1, ox0, ox1) in enumerate(h_slices):
            ix0 = max(0, math.floor(tx0 * sw))
            ix1 = min(sw, math.ceil(tx1 * sw))
            slice_w_px = ix1 - ix0
            if slice_w_px <= 0:
                continue

            max_h_px = common._max_no_downscale_height(slice_w_px, max_tile_px, factor=factor)
            min_snap_safe_h = float(min(max_h_px, eff_min_h))
            target_h_px = max(5.5 * pitch_px, min_snap_safe_h)
            tile_h_px = min(float(max_h_px), max(target_h_px, min(float(max_h_px), 4.0 * typical_px)))
            tile_h_px = max(float(factor), min(tile_h_px, float(max_h_px)))
            overlap_px = min(eff_overlap_lines * pitch_px, 0.40 * tile_h_px)
            stride_px = max(float(factor), tile_h_px - overlap_px)

            y_start_px = sy0 * sh
            y_end_px = sy1 * sh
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

            for row_idx, (iy0, iy1) in enumerate(v_bands):
                while (ix1 - ix0) * (iy1 - iy0) > max_tile_px and (iy1 - iy0) > 1:
                    iy1 -= 1
                if iy1 <= iy0:
                    continue
                ty0 = iy0 / sh
                ty1 = iy1 / sh
                oy0 = ty0 if row_idx == 0 else (0.5 * (iy0 + v_bands[row_idx - 1][1]) / sh)
                oy1 = ty1 if row_idx == len(v_bands) - 1 else (0.5 * (v_bands[row_idx + 1][0] + iy1) / sh)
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


def _extract_page_body_line_boxes_scan(
    page_evidence: dict[str, Any],
    frame: Sequence[float],
    *,
    y_pad_typical: float = DEFAULT_ZERO_BODY_Y_PAD,
) -> list[list[float]]:
    """Return padded Vision body-line boxes in scan-normalized `[0, 1]^2` coords."""
    raw_lines = [(line.get("text", ""), common._line_xyxy(line)) for line in page_evidence.get("lines", [])]
    lines = [(t, b) for t, b in raw_lines if len(t) >= 4] or raw_lines
    if not lines:
        return []
    raised_labels = page_evidence.get("raised_labels", [])
    unit_page = [0.0, 0.0, 1.0, 1.0]
    out: list[list[float]] = []

    for col_l, col_r in common._col_regions([b for _, b in lines]):
        column = [
            (t, b)
            for t, b in lines
            if col_l <= common._box_center(b)[0] < col_r
            and b[0] >= col_l - 0.01
            and b[2] <= col_r + 0.01
        ]
        if not column:
            continue
        typical = max(statistics.median(b[3] - b[1] for _, b in column), 0.004)
        note_starts = [
            b[1]
            for t, b in column
            if b[1] > 0.66
            and common._LEADING_NOTE_RE.match(t)
            and ((b[3] - b[1]) < 0.95 * typical or (t.lstrip()[:1] in common.VALID_SYMBOLS))
        ]
        for raised in raised_labels:
            rx, ry = common._box_center(common._line_xyxy(raised))
            if col_l <= rx < col_r and ry > 0.66:
                note_starts.append(ry)
        stop = min(note_starts, default=0.96)
        body = [(t, b) for t, b in column if 0.04 < b[1] < stop and (b[3] - b[1]) < 2.2 * typical]
        if not body:
            body = [(t, b) for t, b in column if b[1] < stop] or column
        yp = max(0.0, float(y_pad_typical)) * typical
        for _t, b in body:
            ev_pad = [max(0.0, b[0] - 0.02), max(0.0, b[1] - yp), min(1.0, b[2] + 0.02), min(1.0, b[3] + yp)]
            sb = common._intersection(common._to_local(ev_pad, frame), unit_page)
            if common._has_area(sb):
                out.append(sb)
    return out


def _uncovered_body_label_boxes_scan(
    page_evidence: dict[str, Any],
    page_links: Sequence[dict[str, Any]],
    frame: Sequence[float],
    *,
    y_pad_lines: float = DEFAULT_UNLINKED_LINE_Y_PAD,
) -> list[list[float]]:
    """Return scan-normalized padded boxes for body lines with uncovered `unlinked_body_label` sites."""
    raw_lines = [(l.get("text", ""), common._line_xyxy(l)) for l in page_evidence.get("lines", [])]
    lines = [(t, b) for t, b in raw_lines if len(t.strip()) >= 1]
    if not lines:
        return []

    t_mat = page_evidence.get("transform")
    link_rects = [r for l in page_links if (r := common._link_rect_pdf(l)) is not None]
    covered_markers: list[tuple[str | None, list[float]]] = []
    if t_mat is not None and link_rects:
        page_markers = list(page_evidence.get("markers", []))
        m_boxes = [common._line_xyxy(m) for m in page_markers]
        m_pdfs = [common._transformed(mb, t_mat) for mb in m_boxes]
        pair_cands: list[tuple[float, float, int, int]] = []
        for li, lr in enumerate(link_rects):
            lcx, lcy = common._box_center(lr)
            for mi, mpdf in enumerate(m_pdfs):
                inter = common._intersection(mpdf, lr)
                if not common._has_area(inter):
                    continue
                iarea = (inter[2] - inter[0]) * (inter[3] - inter[1])
                mcx, mcy = common._box_center(mpdf)
                pair_cands.append((math.hypot(mcx - lcx, mcy - lcy), -iarea, li, mi))
        pair_cands.sort()
        used_links: set[int] = set()
        used_markers: set[int] = set()
        for _dist, _neg_area, li, mi in pair_cands:
            if li in used_links or mi in used_markers:
                continue
            used_links.add(li)
            used_markers.add(mi)
            covered_markers.append((common.normalize_label(str(page_markers[mi].get("label", ""))), m_boxes[mi]))

    long_lines = [(t, b) for t, b in lines if len(t) >= 4]
    eligible: list[tuple[str, list[float]]] = []
    for col_l, col_r in common._col_regions([b for _, b in long_lines]):
        col_lines = sorted(
            [
                (t, b)
                for t, b in lines
                if col_l <= common._box_center(b)[0] < col_r
                and b[0] >= col_l - 0.01
                and b[2] <= col_r + 0.01
            ],
            key=lambda item: item[1][1],
        )
        if not col_lines:
            continue
        body_heights = [b[3] - b[1] for t, b in col_lines if 0.06 <= b[1] <= 0.65 and len(t.strip()) >= 10]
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
            if (
                box[1] > 0.66
                and common._LEADING_NOTE_RE.match(text)
                and (lh < 0.95 * med_h or stripped[:1] in common.VALID_SYMBOLS)
            ):
                note_starts.append(box[1])
            if (
                i > 0
                and 0.65 < box[1] < 0.95
                and lh < 0.88 * med_h
                and (box[1] - col_lines[i - 1][1][3]) >= 0.35 * med_h
                and (sum(c.isalpha() for c in stripped) >= 4 or stripped[:1] in common.VALID_SYMBOLS)
            ):
                note_starts.append(box[1])
        stop = min(note_starts, default=0.94)
        for text, box in col_lines:
            if 0.045 < box[1] < stop and len(text) >= 4:
                eligible.append((text, box))

    assigned: dict[int, dict[str, int]] = defaultdict(lambda: defaultdict(int))
    if covered_markers and eligible:
        padded = [[b[0] - 0.012, b[1] - 0.008, b[2] + 0.024, b[3] + 0.008] for _, b in eligible]
        for mlbl, mb in covered_markers:
            if mlbl is None:
                continue
            mx, my = common._box_center(mb)
            best_k: int | None = None
            best_rank: tuple[Any, ...] | None = None
            for k, (_, box) in enumerate(eligible):
                if not common._has_area(common._intersection(padded[k], mb)):
                    continue
                bx0, by0, bx1, by1 = box
                lh = max(1e-6, by1 - by0)
                rank = (
                    0 if by0 <= my <= by1 else 1,
                    abs(my - (by0 + 0.30 * lh)),
                    0.0 if bx0 <= mx <= bx1 else min(abs(mx - bx0), abs(mx - bx1)),
                    k,
                )
                if best_rank is None or rank < best_rank:
                    best_rank = rank
                    best_k = k
            if best_k is not None:
                assigned[best_k][mlbl] += 1

    unit_page = [0.0, 0.0, 1.0, 1.0]
    out: list[list[float]] = []
    for k, (text, box) in enumerate(eligible):
        sites = common._extract_body_label_sites(text)
        if not sites:
            continue
        cov = dict(assigned.get(k, {}))
        for _pos, site_lbl in sites:
            if cov.get(site_lbl, 0) > 0:
                cov[site_lbl] -= 1
            else:
                lh = max(0.008, box[3] - box[1])
                yp = max(0.0, float(y_pad_lines)) * lh
                ev_pad = [
                    max(0.0, box[0] - 0.02),
                    max(0.0, box[1] - yp),
                    min(1.0, box[2] + 0.02),
                    min(1.0, box[3] + yp),
                ]
                sb = common._intersection(common._to_local(ev_pad, frame), unit_page)
                if common._has_area(sb):
                    out.append(sb)
                break
    return out


def compute_safe_backmatter_gap_windows(
    evidence: dict[str, Any],
    baseline_links: Sequence[dict[str, Any]],
    *,
    y_margin: float = DEFAULT_BM_GAP_Y_MARGIN,
) -> tuple[dict[int, list[list[float]]], set[int]]:
    """Compute provably-sound truth-free open gap boxes & strictly-closed pages for backmatter books.

    Guarantees:
    - Never closes chapters with 0 baseline backmatter links.
    - Never closes trailing pages/regions after the last linked note in a chapter (`last_num` -> chapter end).
    - Never closes spans across non-monotonic linked note numbers (`n1 <= n0`).
    - Closes a body page strictly within `[c_start .. last_linked_pos - 1]` ONLY when every adjacent
      linked note pair touching that page is strictly consecutive (`n + 1`) and, if before `first_pos`,
      `first_num == 1`.
    """
    pages = sorted(evidence.get("pages", []), key=lambda p: int(p["index"]))
    bm_start_page, _folio_ranges, _bm_anchors = common._detect_backmatter(pages)
    if bm_start_page is None:
        return {}, set()

    body_pages = [p for p in pages if int(p["index"]) < bm_start_page]
    if not body_pages:
        return {}, set()

    page_by_index = {int(p["index"]): p for p in body_pages}
    pos_by_index = {int(p["index"]): pos for pos, p in enumerate(body_pages)}
    chapter_starts = [0] + [
        pos for pos in range(1, len(body_pages)) if common._is_chapter_opener(body_pages[pos])
    ]

    cols_by_pos: dict[int, list[tuple[float, float]]] = {}
    for pos, page in enumerate(body_pages):
        long_lines = [common._line_xyxy(l) for l in page.get("lines", []) if len(l.get("text", "")) >= 4]
        cols = common._col_regions(long_lines) if long_lines else [(0.0, 1.0)]
        cols_by_pos[pos] = cols

    def _col_for_x(pos: int, cx: float) -> int:
        cols = cols_by_pos[pos]
        if len(cols) <= 1:
            return 0
        split_x = 0.5 * (cols[0][1] + cols[1][0])
        return 0 if cx < split_x else 1

    def _col_x_span(pos: int, col_i: int) -> tuple[float, float]:
        cols = cols_by_pos[pos]
        if len(cols) <= 1 or not (0 <= col_i < len(cols)):
            return (0.0, 1.0)
        cl, cr = cols[col_i]
        return (max(0.0, cl - 0.015), min(1.0, cr + 0.015))

    events_by_pos: dict[int, list[tuple[int, float, int]]] = defaultdict(list)
    unlabeled_by_src: dict[int, list[list[float]]] = defaultdict(list)

    for link in baseline_links:
        src = common._link_page_index(link)
        tgt = link.get("target")
        if src is None or tgt is None or src not in page_by_index or int(tgt) < bm_start_page:
            continue
        lrect = common._link_rect_pdf(link)
        if lrect is None:
            continue
        pos = pos_by_index[src]
        page = page_by_index[src]
        t_mat = page.get("transform")
        num: int | None = None
        if "label" in link:
            norm = common.normalize_label(str(link["label"]))
            if norm is not None and norm.isdigit():
                num = int(norm)
        if num is not None and t_mat is not None:
            try:
                ev_box = pdf_box_to_evidence(lrect, t_mat)
                cx, cy = common._box_center(ev_box)
                events_by_pos[pos].append((_col_for_x(pos, cx), max(0.0, min(1.0, cy)), num))
                continue
            except ValueError:
                pass
        unlabeled_by_src[src].append(lrect)

    for src, lrects in unlabeled_by_src.items():
        page = page_by_index[src]
        t_mat = page.get("transform")
        if t_mat is None:
            continue
        num_markers: list[tuple[int, list[float], list[float]]] = []
        for m in page.get("markers", []):
            norm = common.normalize_label(str(m.get("label", "")))
            if norm is not None and norm.isdigit():
                mb = common._line_xyxy(m)
                num_markers.append((int(norm), mb, common._transformed(mb, t_mat)))
        if not num_markers:
            continue
        edges: list[tuple[int, int, float]] = []
        for li, lrect in enumerate(lrects):
            lcx, lcy = common._box_center(lrect)
            for mi, (_num, _mb, mpdf) in enumerate(num_markers):
                if common._has_area(common._intersection(mpdf, lrect)):
                    mcx, mcy = common._box_center(mpdf)
                    edges.append((li, mi, math.hypot(mcx - lcx, mcy - lcy)))
        pos = pos_by_index[src]
        for _li, mi, _cost in common._max_card_min_cost_matching(len(lrects), len(num_markers), edges):
            num, mb, _mpdf = num_markers[mi]
            cx, cy = common._box_center(mb)
            events_by_pos[pos].append((_col_for_x(pos, cx), max(0.0, min(1.0, cy)), num))

    ym = max(0.0, float(y_margin))
    open_boxes: dict[int, list[list[float]]] = defaultdict(list)
    safe_closed: set[int] = set()

    def _open_full(pos: int) -> None:
        open_boxes[int(body_pages[pos]["index"])].append([0.0, 0.0, 1.0, 1.0])

    def _open_col_band(pos: int, col_i: int, y0: float, y1: float) -> None:
        x0, x1 = _col_x_span(pos, col_i)
        cy0 = max(0.0, min(1.0, y0))
        cy1 = max(0.0, min(1.0, y1))
        if cy1 > cy0 and x1 > x0:
            open_boxes[int(body_pages[pos]["index"])].append([x0, cy0, x1, cy1])

    for ci, c_start in enumerate(chapter_starts):
        c_end = chapter_starts[ci + 1] if ci + 1 < len(chapter_starts) else len(body_pages)
        chap_events: list[tuple[int, int, float, int]] = []
        for pos in range(c_start, c_end):
            for col_i, cy, num in sorted(events_by_pos.get(pos, []), key=lambda x: (x[0], x[1])):
                chap_events.append((pos, col_i, cy, num))

        if not chap_events:
            for pos in range(c_start, c_end):
                _open_full(pos)
            continue

        f_pos, f_col, f_y, f_num = chap_events[0]
        l_pos, l_col, l_y, _l_num = chap_events[-1]

        if f_num > 1:
            for pos in range(c_start, f_pos):
                _open_full(pos)
            for col_i in range(f_col):
                _open_col_band(f_pos, col_i, 0.0, 1.0)
            _open_col_band(f_pos, f_col, 0.0, min(1.0, f_y + ym))

        for i in range(len(chap_events) - 1):
            p0, c0, y0, n0 = chap_events[i]
            p1, c1, y1, n1 = chap_events[i + 1]
            if n1 == n0 + 1:
                continue
            if n1 > n0 + 1:
                if p0 == p1:
                    if c0 == c1:
                        _open_col_band(p0, c0, y0 - ym, y1 + ym)
                    else:
                        _open_col_band(p0, c0, y0 - ym, 1.0)
                        for mid_c in range(c0 + 1, c1):
                            _open_col_band(p0, mid_c, 0.0, 1.0)
                        _open_col_band(p0, c1, 0.0, y1 + ym)
                else:
                    _open_col_band(p0, c0, y0 - ym, 1.0)
                    for col_i in range(c0 + 1, len(cols_by_pos[p0])):
                        _open_col_band(p0, col_i, 0.0, 1.0)
                    for pos in range(p0 + 1, p1):
                        _open_full(pos)
                    for col_i in range(c1):
                        _open_col_band(p1, col_i, 0.0, 1.0)
                    _open_col_band(p1, c1, 0.0, y1 + ym)
            else:
                for pos in range(p0, p1 + 1):
                    _open_full(pos)

        _open_col_band(l_pos, l_col, l_y - ym, 1.0)
        for col_i in range(l_col + 1, len(cols_by_pos[l_pos])):
            _open_col_band(l_pos, col_i, 0.0, 1.0)
        for pos in range(l_pos + 1, c_end):
            _open_full(pos)

        for pos in range(c_start, l_pos):
            pidx = int(body_pages[pos]["index"])
            if pidx not in open_boxes:
                safe_closed.add(pidx)

    return dict(open_boxes), safe_closed


def prune_routed_page_tiles(
    evidence: dict[str, Any],
    baseline_links: Sequence[dict[str, Any]],
    routed_pages: dict[int, list[str]],
    planned_tiles_by_page: dict[int, list[dict[str, Any]]],
    *,
    frames: dict[int, tuple[list[float], int]],
    bm_gap_y_margin: float = DEFAULT_BM_GAP_Y_MARGIN,
) -> tuple[dict[int, list[dict[str, Any]]], dict[str, Any]]:
    """Apply provably-sound, strictly truth-free Tier A1 tile pruning (zero change to tile geometry).

    Rules:
    1. `safe_closed_bm_page`: Skip pages routed solely by `backmatter_folio_range` /
       `backmatter_active_chapter` that are strictly enclosed by consecutive linked notes `(k, k+1)`
       before the chapter's last linked note (never prunes trailing chapter pages or zero-link chapters).
    2. `zero_body_line`: Drop tiles intersecting zero padded Vision body lines.
    3. `unlinked_only_line_loc`: On pages routed ONLY by `unlinked_body_label`, keep only tiles
       overlapping an uncovered body-label line (`±1 line`).
    4. `bm_gap_y_window`: On `backmatter_seq_gap` pages without footnote cues, keep only tiles
       overlapping the union of open monotonic gap regions (`±0.04` page height) and any uncovered
       `unlinked_body_label` lines on that page.
    """
    pages_by_index = {int(p["index"]): p for p in evidence.get("pages", [])}
    links_by_page: dict[int, list[dict[str, Any]]] = defaultdict(list)
    for link in baseline_links:
        src = common._link_page_index(link)
        if src is not None:
            links_by_page[src].append(link)

    open_ev_boxes_by_page, safe_closed_pages = compute_safe_backmatter_gap_windows(
        evidence,
        baseline_links,
        y_margin=bm_gap_y_margin,
    )

    pruned_by_page: dict[int, list[dict[str, Any]]] = {}
    pruned_reasons: Counter[str] = Counter()
    tiles_before = 0
    tiles_after = 0
    pages_fully_pruned = 0
    unit_page = [0.0, 0.0, 1.0, 1.0]

    for page_index in sorted(routed_pages.keys()):
        raw_tiles = list(planned_tiles_by_page.get(page_index, []))
        tiles_before += len(raw_tiles)
        cues = set(routed_pages[page_index])
        page_ev = pages_by_index.get(page_index)
        if not raw_tiles or page_ev is None:
            pruned_by_page[page_index] = []
            continue

        frame, _src = frames.get(page_index, ([0.0, 0.0, 1.0, 1.0], page_index))

        if (
            cues.issubset({"backmatter_folio_range", "backmatter_active_chapter"})
            and page_index in safe_closed_pages
        ):
            pruned_reasons["safe_closed_bm_page"] += len(raw_tiles)
            pruned_by_page[page_index] = []
            pages_fully_pruned += 1
            continue

        cur_tiles = raw_tiles

        body_boxes = _extract_page_body_line_boxes_scan(page_ev, frame)
        if body_boxes:
            kept = [t for t in cur_tiles if any(_boxes_overlap(t["box"], bb) for bb in body_boxes)]
            if kept:
                pruned_reasons["zero_body_line"] += len(cur_tiles) - len(kept)
                cur_tiles = kept

        if cues == {"unlinked_body_label"}:
            ul_boxes = _uncovered_body_label_boxes_scan(page_ev, links_by_page.get(page_index, []), frame)
            if ul_boxes:
                kept = [t for t in cur_tiles if any(_boxes_overlap(t["box"], ub) for ub in ul_boxes)]
                if kept:
                    pruned_reasons["unlinked_only_line_loc"] += len(cur_tiles) - len(kept)
                    cur_tiles = kept

        has_footnote_cue = any(c.startswith("footnote_") for c in cues)
        if not has_footnote_cue and "backmatter_seq_gap" in cues:
            allowed_scan_boxes: list[list[float]] = []
            for ev_box in open_ev_boxes_by_page.get(page_index, [[0.0, 0.0, 1.0, 1.0]]):
                sb = common._intersection(common._to_local(ev_box, frame), unit_page)
                if common._has_area(sb):
                    allowed_scan_boxes.append(sb)
            if "unlinked_body_label" in cues:
                allowed_scan_boxes.extend(
                    _uncovered_body_label_boxes_scan(page_ev, links_by_page.get(page_index, []), frame)
                )
            if allowed_scan_boxes:
                kept = [t for t in cur_tiles if any(_boxes_overlap(t["box"], ab) for ab in allowed_scan_boxes)]
                if kept:
                    pruned_reasons["bm_gap_y_window"] += len(cur_tiles) - len(kept)
                    cur_tiles = kept

        pruned_by_page[page_index] = cur_tiles
        tiles_after += len(cur_tiles)
        if not cur_tiles:
            pages_fully_pruned += 1

    prune_stats = {
        "enabled": True,
        "tier": "A1",
        "bm_gap_y_margin": round(float(bm_gap_y_margin), 4),
        "tiles_before_pruning": tiles_before,
        "tiles_after_pruning": tiles_after,
        "tiles_pruned_total": tiles_before - tiles_after,
        "tiles_pruned_fraction": round((tiles_before - tiles_after) / tiles_before, 6) if tiles_before else 0.0,
        "pages_fully_pruned": pages_fully_pruned,
        "active_tiled_pages": sum(1 for v in pruned_by_page.values() if v),
        "safe_closed_bm_pages_count": len(safe_closed_pages),
        "tiles_pruned_by_reason": dict(sorted(pruned_reasons.items())),
    }
    return pruned_by_page, prune_stats


ROUTE_MODES = ("targets", "endnote-targets", "heuristic", "all")


def route_stage1_pages(
    evidence: dict[str, Any],
    baseline_links: list[dict[str, Any]],
    *,
    mode: str = "targets",
    targets: dict[int, list[str]] | None = None,
    max_pages: int | None = None,
) -> dict[int, list[str]]:
    """Stage-1 page routing (W52.proc-note-link-def-and-router).

    `targets` (default): only pages whose parsed note definitions the baseline matcher left unlinked
    (`PrintedNoteLinks.unlinkedTargets`, emitted by the replay driver as `unlinked_targets`), so a book with
    no parsed notes sends nothing to the VLM. `endnote-targets`: numbered backmatter endnotes only.
    `all`: the opt-in whole-book pass. `heuristic`: the earlier cue router, kept to reproduce the sealed
    W52.proc-note-link-vlm-localize runs.
    """
    if mode == "heuristic":
        return common.select_stage1_pages(evidence, baseline_links, max_pages=max_pages)
    indices = sorted(int(p["index"]) for p in evidence.get("pages", []))
    if mode == "all":
        routed = {i: ["opt_in_all_pages"] for i in indices}
    elif mode in ("targets", "endnote-targets"):
        present = set(indices)
        # A page key with an empty label list is a footnote block whose labels OCR lost: still a target.
        routed = {int(i): ["unlinked_target" if labels else "label_less_note_block"]
                  for i, labels in sorted((targets or {}).items(), key=lambda kv: int(kv[0]))
                  if int(i) in present and (labels or mode == "targets")}
    else:
        raise ValueError(f"Unknown route mode {mode!r}")
    if max_pages is not None:
        routed = dict(list(routed.items())[:max_pages])
    return routed


def run_truth_free_vlm_stage(
    evidence: dict[str, Any],
    baseline_links: list[dict[str, Any]],
    *,
    manifest: dict[str, Any],
    scan_pdf: Path,
    frames: dict[int, tuple[list[float], int]],
    scan_pdf_pages: Sequence[dict[str, Any]] | None,
    scratch: Path,
    strip_bin: Path | None,
    strip_crop_fn: Callable[..., list[dict[str, Any]]],
    vlm_runner: Any,
    max_pages: int | None = None,
    route_mode: str = "heuristic",
    route_targets: dict[int, list[str]] | None = None,
    max_tokens: int = DEFAULT_MAX_TOKENS,
    max_tile_px: int | None = None,
    dpi: float = DEFAULT_DPI,
    min_ink_w_pt: float = V2_MIN_INK_W_PT,
    prune_tiles: bool = True,
    tile_overlap_lines: float | None = None,
    tile_min_height: int | None = None,
    tile_h_thresh: float | None = None,
    verbose: bool = False,
) -> tuple[dict[str, Any], dict[str, Any]]:
    """Run the entire V2 candidate generation pipeline strictly WITHOUT reference truth.

    Signature intentionally omits `reference` so truth cannot leak into routing, tiling,
    rendering, inference, ink tightening, cross-tile dedupe, or evidence merging.
    """
    coord_mode = str(manifest["coord_mode"])
    patch_size = int(manifest["patch_size"])
    factor = patch_size * 2
    eff_max_tile_px = (
        int(max_tile_px)
        if max_tile_px is not None
        else min(int(common.V2_MAX_PIXELS), int(manifest["max_pixels"]))
    )

    pages_by_index = {int(p["index"]): p for p in evidence.get("pages", [])}
    total_pages = len(pages_by_index)

    # Step 3: Truth-free Stage-1 Page Routing
    t_route0 = time.monotonic()
    routed_pages = route_stage1_pages(evidence, baseline_links, mode=route_mode, targets=route_targets,
                                      max_pages=max_pages)
    routing_s = round(time.monotonic() - t_route0, 4)

    reason_hist: Counter[str] = Counter()
    for reasons in routed_pages.values():
        reason_hist.update(reasons)

    # Step 4: 2D Overlapping Tile Planning on routed pages (+ optional provably-sound Tier A1 pruning)
    raw_tiles_by_page: dict[int, list[dict[str, Any]]] = {}
    planned_scan_size_by_page: dict[int, tuple[int, int]] = {}

    for page_index in sorted(routed_pages.keys()):
        page_ev = pages_by_index.get(page_index)
        if page_ev is None:
            continue
        frame, source_index = frames.get(page_index, ([0.0, 0.0, 1.0, 1.0], page_index))
        scan_geom = (
            scan_pdf_pages[source_index]
            if (scan_pdf_pages is not None and 0 <= source_index < len(scan_pdf_pages))
            else None
        )
        planned_scan_size = estimate_scan_size(page_ev, frame=frame, scan_page_geom=scan_geom, dpi=dpi)
        planned_scan_size_by_page[page_index] = planned_scan_size
        raw_tiles_by_page[page_index] = plan_2d_tiles_configurable(
            page_ev,
            scan_size=planned_scan_size,
            frame=frame,
            max_tile_px=eff_max_tile_px,
            factor=factor,
            tile_overlap_lines=tile_overlap_lines,
            tile_min_height=tile_min_height,
            tile_h_thresh=tile_h_thresh,
        )

    if prune_tiles:
        planned_tiles_by_page, prune_stats = prune_routed_page_tiles(
            evidence,
            baseline_links,
            routed_pages,
            raw_tiles_by_page,
            frames=frames,
        )
    else:
        planned_tiles_by_page = raw_tiles_by_page
        total_raw = sum(len(v) for v in raw_tiles_by_page.values())
        prune_stats = {
            "enabled": False,
            "tier": "none",
            "tiles_before_pruning": total_raw,
            "tiles_after_pruning": total_raw,
            "tiles_pruned_total": 0,
            "tiles_pruned_fraction": 0.0,
            "pages_fully_pruned": 0,
            "active_tiled_pages": sum(1 for v in planned_tiles_by_page.values() if v),
            "safe_closed_bm_pages_count": 0,
            "tiles_pruned_by_reason": {},
        }

    jobs: list[dict[str, Any]] = []
    job_meta: dict[int, dict[str, Any]] = {}
    for page_index in sorted(planned_tiles_by_page.keys()):
        tiles = planned_tiles_by_page[page_index]
        if not tiles:
            continue
        frame, source_index = frames.get(page_index, ([0.0, 0.0, 1.0, 1.0], page_index))
        planned_scan_size = planned_scan_size_by_page[page_index]
        for tile in tiles:
            jid = len(jobs)
            jobs.append(
                {
                    "id": jid,
                    "page": int(source_index),
                    "index": int(page_index),
                    "tile_id": int(tile["tile_id"]),
                    "box": exact_replay.xywh(tile["box"]),
                    "image": True,
                    "ocr": False,
                }
            )
            job_meta[jid] = {
                "page_index": int(page_index),
                "source_index": int(source_index),
                "frame": list(frame),
                "tile": tile,
                "planned_scan_size": list(planned_scan_size),
            }

    # Step 5: 300-DPI CoreGraphics Strip Rendering
    strips_dir = scratch / "strips"
    t_render0 = time.monotonic()
    rendered_strips: list[dict[str, Any]] = []
    if jobs:
        strips_dir.mkdir(parents=True, exist_ok=True)
        rendered_strips = list(strip_crop_fn(strip_bin, "crop", scan_pdf, strips_dir, jobs))
        got_ids = [int(s["id"]) for s in rendered_strips]
        if len(got_ids) != len(set(got_ids)) or set(got_ids) != set(job_meta.keys()):
            raise ValueError(
                f"Strip crop driver returned IDs {sorted(got_ids)}, expected exact match with {sorted(job_meta.keys())}"
            )
    strip_render_s = round(time.monotonic() - t_render0, 4)

    # Step 6: MLX Greedy VLM Inference + proc_box_to_pdf + Ink Verification
    tile_receipts: list[dict[str, Any]] = []
    tile_latencies: list[float] = []
    page_infer_latencies: dict[int, float] = defaultdict(float)
    page_preds: dict[int, list[dict[str, Any]]] = defaultdict(list)
    parse_status_counts: Counter[str] = Counter()
    ink_status_counts: Counter[str] = Counter()

    peak_mlx_bytes_max: int | None = None
    peak_rss_bytes_max = mlx_eval.read_peak_rss_bytes()
    ru0 = mlx_eval.read_rusage_v4_footprint()
    peak_phys_bytes_max = ru0.get("phys_footprint") or 0
    peak_lifetime_phys_max = ru0.get("ri_lifetime_max_phys_footprint") or 0
    swap_samples: list[int] = []
    s0 = mlx_eval.read_vm_swap_bytes()
    if s0 is not None:
        swap_samples.append(s0)

    # Ensure cold model load happens BEFORE tile inference loop so cold_load_s is never mixed into inference time.
    if rendered_strips and hasattr(vlm_runner, "ensure_loaded"):
        vlm_runner.ensure_loaded()

    ink_verify_total_s = 0.0
    t_infer_loop0 = time.monotonic()
    for tile_pos, strip in enumerate(rendered_strips, 1):
        jid = int(strip["id"])
        meta = job_meta[jid]
        page_index = meta["page_index"]
        page_ev = pages_by_index[page_index]
        to_pdf = page_ev["transform"]
        frame = meta["frame"]
        tile = meta["tile"]

        crop_bounds = common.parse_crop_bounds(strip["bounds"])
        cx0, cy0, cx1, cy1 = crop_bounds
        crop_w, crop_h = cx1 - cx0, cy1 - cy0
        actual_scan_w = int(strip["scan_width"])
        actual_scan_h = int(strip["scan_height"])
        actual_scan_size = (actual_scan_w, actual_scan_h)
        if not (0 <= cx0 < cx1 <= actual_scan_w and 0 <= cy0 < cy1 <= actual_scan_h):
            raise ValueError(
                f"Strip {jid} crop_bounds={crop_bounds} outside scan_size={actual_scan_size}"
            )

        strip_img_path = (
            Path(strip["image_path"])
            if strip.get("image_path")
            else (strips_dir / f"strip-{jid}.png")
        )
        gray_img, rgb_img = _load_clean_gray_and_rgb(strip_img_path)
        if gray_img.size != (crop_w, crop_h):
            raise ValueError(
                f"Strip {jid} image size {gray_img.size} != crop_bounds size {(crop_w, crop_h)}"
            )

        t_tile0 = time.monotonic()
        infer_out = vlm_runner.infer_tile(rgb_img)
        tile_elapsed_s = float(
            infer_out.get("elapsed_s")
            if infer_out.get("elapsed_s") is not None
            else round(time.monotonic() - t_tile0, 4)
        )
        tile_latencies.append(tile_elapsed_s)
        page_infer_latencies[page_index] += tile_elapsed_s

        # Track memory/swap peaks after each tile.
        tile_mlx = infer_out.get("peak_mlx_bytes")
        if tile_mlx is not None:
            peak_mlx_bytes_max = (
                int(tile_mlx) if peak_mlx_bytes_max is None else max(peak_mlx_bytes_max, int(tile_mlx))
            )
        peak_rss_bytes_max = max(peak_rss_bytes_max, mlx_eval.read_peak_rss_bytes())
        ru = mlx_eval.read_rusage_v4_footprint()
        if ru.get("phys_footprint") is not None:
            peak_phys_bytes_max = max(peak_phys_bytes_max, int(ru["phys_footprint"]))
        if ru.get("ri_lifetime_max_phys_footprint") is not None:
            peak_lifetime_phys_max = max(peak_lifetime_phys_max, int(ru["ri_lifetime_max_phys_footprint"]))
        sw_now = mlx_eval.read_vm_swap_bytes()
        if sw_now is not None:
            swap_samples.append(sw_now)

        grid_thw = _normalize_grid(infer_out.get("image_grid_thw"))
        if grid_thw is not None:
            proc_size = (int(grid_thw[2]) * patch_size, int(grid_thw[1]) * patch_size)
        elif coord_mode == "qwen3_norm1000":
            proc_size = (1000, 1000)
        elif infer_out.get("proc_size") is not None:
            ps = infer_out["proc_size"]
            proc_size = (int(ps[0]), int(ps[1]))
        else:
            proc_size = (crop_w, crop_h)

        raw_text = str(infer_out.get("raw_text", ""))
        raw_with_special = str(infer_out.get("raw_with_special_tokens", raw_text))
        gen_token_ids = list(infer_out.get("generated_token_ids") or [])
        capped = bool(infer_out.get("capped", False))

        parsed_markers, parse_status, parse_meta = common.parse_vlm_markers(
            raw_text,
            coord_mode=coord_mode,
            proc_size=proc_size,
            capped=capped,
        )
        conversion_errors: list[str] = []
        ink_rejected: list[dict[str, Any]] = []
        accepted_markers: list[dict[str, Any]] = []

        t_ink0 = time.monotonic()
        if parse_status == "accepted" and coord_mode == "qwen25_abs" and grid_thw is None:
            parse_status = "missing_grid"
            conversion_errors.append("qwen25_abs requires image_grid_thw")
        elif parse_status == "accepted":
            for m in parsed_markers:
                bbox_2d = list(m["bbox_2d"])
                label = str(m["label"])
                try:
                    raw_pdf_box = common.proc_box_to_pdf(
                        bbox_2d,
                        tuple(grid_thw) if grid_thw is not None else None,
                        crop_bounds,
                        actual_scan_size,
                        frame,
                        to_pdf,
                        coord_mode=coord_mode,
                        patch_size=patch_size,
                    )
                    crop_norm = common.proc_box_to_crop_norm(
                        bbox_2d,
                        proc_size,
                        coord_mode=coord_mode,
                    )
                except Exception as exc:
                    conversion_errors.append(f"{m}: {exc}")
                    continue

                pred_crop_px = [
                    crop_norm[0] * crop_w,
                    crop_norm[1] * crop_h,
                    crop_norm[2] * crop_w,
                    crop_norm[3] * crop_h,
                ]
                tight_crop_px, ink_status = common.verify_and_tighten_ink_box(
                    pred_crop_px,
                    gray_img,
                    dpi=dpi,
                    min_w_pt=min_ink_w_pt,
                )
                if tight_crop_px is None or ink_status != "accepted":
                    ink_status_counts[ink_status] += 1
                    ink_rejected.append(
                        {
                            "label": label,
                            "bbox_2d": bbox_2d,
                            "pred_crop_px": pred_crop_px,
                            "raw_pdf_box": raw_pdf_box,
                            "ink_status": ink_status,
                        }
                    )
                    continue

                tx0, ty0, tx1, ty1 = tight_crop_px
                scan_box = [
                    (cx0 + tx0) / actual_scan_w,
                    (cy0 + ty0) / actual_scan_h,
                    (cx0 + tx1) / actual_scan_w,
                    (cy0 + ty1) / actual_scan_h,
                ]
                scan_center = [
                    0.5 * (scan_box[0] + scan_box[2]),
                    0.5 * (scan_box[1] + scan_box[3]),
                ]
                ev_box = strip_compare.from_local(scan_box, frame)
                pdf_box = exact_replay.transformed(ev_box, to_pdf)
                pdf_w = pdf_box[2] - pdf_box[0]
                pdf_h = pdf_box[3] - pdf_box[1]
                if (
                    not exact_replay.has_area(pdf_box)
                    or pdf_w > (common.MAX_GLYPH_W_PT + 1e-6)
                    or pdf_h > (common.MAX_GLYPH_H_PT + 1e-6)
                ):
                    ink_status_counts["pdf_oversized"] += 1
                    ink_rejected.append(
                        {
                            "label": label,
                            "bbox_2d": bbox_2d,
                            "pred_crop_px": pred_crop_px,
                            "tight_crop_px": tight_crop_px,
                            "raw_pdf_box": raw_pdf_box,
                            "pdf_box": pdf_box,
                            "ink_status": "pdf_oversized",
                        }
                    )
                    continue

                ink_status_counts["accepted"] += 1
                cand_record = {
                    "label": label,
                    "tile_id": int(tile["tile_id"]),
                    "job_id": jid,
                    "owner_box": list(tile["owner_box"]),
                    "scan_box": scan_box,
                    "scan_center": scan_center,
                    "ev_box": ev_box,
                    "pdf_box": pdf_box,
                    "raw_pdf_box": raw_pdf_box,
                    "bbox_2d": bbox_2d,
                    "pred_crop_px": pred_crop_px,
                    "tight_crop_px": tight_crop_px,
                    "ink_status": ink_status,
                }
                accepted_markers.append(cand_record)
                page_preds[page_index].append(cand_record)
        ink_verify_total_s += time.monotonic() - t_ink0

        parse_status_counts[parse_status] += 1
        tile_receipts.append(
            {
                "job_id": jid,
                "page_index": page_index,
                "source_index": meta["source_index"],
                "tile_id": int(tile["tile_id"]),
                "col_index": int(tile["col_index"]),
                "row_index": int(tile["row_index"]),
                "h_index": int(tile["h_index"]),
                "owner_box": list(tile["owner_box"]),
                "crop_bounds": crop_bounds,
                "scan_size": [actual_scan_w, actual_scan_h],
                "image_size": [crop_w, crop_h],
                "image_grid_thw": grid_thw,
                "proc_size": list(proc_size),
                "input_tokens": infer_out.get("input_tokens"),
                "generation_tokens": infer_out.get("generation_tokens"),
                "max_tokens": int(infer_out.get("max_tokens", max_tokens)),
                "finish_reason": infer_out.get("finish_reason"),
                "capped": capped,
                "raw_text": raw_text,
                "raw_with_special_tokens": raw_with_special,
                "generated_token_ids": gen_token_ids,
                "parse_status": parse_status,
                "parse_meta": parse_meta,
                "conversion_errors": conversion_errors,
                "parsed_markers": parsed_markers,
                "ink_rejected": ink_rejected,
                "accepted_markers": accepted_markers,
                "elapsed_s": tile_elapsed_s,
            }
        )
        if verbose and (tile_pos % 25 == 0 or tile_pos == len(rendered_strips)):
            print(
                f"  [v2 tile {tile_pos}/{len(rendered_strips)}] page={page_index} "
                f"status={parse_status} accepted={len(accepted_markers)} "
                f"tile_s={tile_elapsed_s:.2f} elapsed_s={time.monotonic() - t_infer_loop0:.1f}",
                flush=True,
            )

    vlm_infer_loop_s = round(time.monotonic() - t_infer_loop0, 4)
    vlm_infer_total_s = round(sum(tile_latencies), 4)
    ink_verify_s = round(ink_verify_total_s, 4)

    # Step 7: Cross-Tile Deduplication per routed page
    t_dm0 = time.monotonic()
    deduped_by_page: dict[int, list[dict[str, Any]]] = {}
    page_receipts: list[dict[str, Any]] = []
    pre_dedupe_total = 0
    post_dedupe_total = 0
    per_page_latencies: list[float] = []

    for page_index in sorted(routed_pages.keys()):
        raw_page_preds = page_preds.get(page_index, [])
        deduped = common.dedupe_tile_predictions(raw_page_preds)
        deduped_by_page[page_index] = deduped
        pre_dedupe_total += len(raw_page_preds)
        post_dedupe_total += len(deduped)
        p_lat = round(float(page_infer_latencies.get(page_index, 0.0)), 4)
        if page_index in page_infer_latencies:
            per_page_latencies.append(p_lat)
        page_receipts.append(
            {
                "page_index": page_index,
                "reasons": list(routed_pages[page_index]),
                "planned_tiles": len(planned_tiles_by_page.get(page_index, [])),
                "pre_dedupe_count": len(raw_page_preds),
                "post_dedupe_count": len(deduped),
                "infer_s": p_lat,
                "deduped_markers": deduped,
            }
        )

    # Step 8: Merge deduplicated VLM markers into baseline evidence
    merged_evidence, merge_report = merge_vlm_markers_with_report(
        evidence,
        deduped_by_page,
        frames=frames,
        baseline_links=baseline_links,
    )
    dedupe_merge_s = round(time.monotonic() - t_dm0, 4)

    tiles_per_page = [len(v) for v in planned_tiles_by_page.values()]
    runner_mlx_peak = getattr(vlm_runner, "peak_mlx_bytes", None)
    if runner_mlx_peak is not None:
        peak_mlx_bytes_max = (
            int(runner_mlx_peak)
            if peak_mlx_bytes_max is None
            else max(peak_mlx_bytes_max, int(runner_mlx_peak))
        )

    stage_telemetry = {
        "routing": {
            "total_pages": total_pages,
            "routed_pages_count": len(routed_pages),
            "routed_page_fraction": round(len(routed_pages) / total_pages, 6) if total_pages else 0.0,
            "max_pages": max_pages,
            "route_mode": route_mode,
            "trigger_reason_histogram": dict(sorted(reason_hist.items())),
            "routed_page_indices": sorted(routed_pages.keys()),
            "routed_page_reasons": {str(k): list(v) for k, v in sorted(routed_pages.items())},
            "routing_s": routing_s,
        },
        "tiling": {
            "total_tiles": len(jobs),
            "rendered_tiles": len(rendered_strips),
            "tiles_per_routed_page_median": (
                round(float(statistics.median(tiles_per_page)), 2) if tiles_per_page else 0.0
            ),
            "max_tile_px": eff_max_tile_px,
            "factor": factor,
            "tile_overlap_lines": tile_overlap_lines,
            "tile_min_height": tile_min_height,
            "tile_h_thresh": tile_h_thresh,
            "pruning": prune_stats,
            "parse_status_counts": dict(sorted(parse_status_counts.items())),
            "ink_status_counts": dict(sorted(ink_status_counts.items())),
            "pre_dedupe_markers": pre_dedupe_total,
            "post_dedupe_markers": post_dedupe_total,
        },
        "merge": merge_report,
        "latency": {
            "cold_load_s": getattr(vlm_runner, "cold_load_s", None),
            "routing_s": routing_s,
            "strip_render_s": strip_render_s,
            "vlm_infer_total_s": vlm_infer_total_s,
            "vlm_infer_loop_s": vlm_infer_loop_s,
            "ink_verify_s": ink_verify_s,
            "dedupe_merge_s": dedupe_merge_s,
            "median_tile_s": (
                round(float(mlx_eval.percentile(tile_latencies, 50.0)), 4) if tile_latencies else None
            ),
            "p90_tile_s": (
                round(float(mlx_eval.percentile(tile_latencies, 90.0)), 4) if tile_latencies else None
            ),
            "mean_tile_s": (
                round(sum(tile_latencies) / len(tile_latencies), 4) if tile_latencies else None
            ),
            "median_page_s": (
                round(float(mlx_eval.percentile(per_page_latencies, 50.0)), 4)
                if per_page_latencies
                else None
            ),
            "p90_page_s": (
                round(float(mlx_eval.percentile(per_page_latencies, 90.0)), 4)
                if per_page_latencies
                else None
            ),
            "mean_page_s": (
                round(sum(per_page_latencies) / len(per_page_latencies), 4)
                if per_page_latencies
                else None
            ),
        },
        "memory_samples": {
            "peak_mlx_bytes": peak_mlx_bytes_max,
            "peak_rss_bytes": peak_rss_bytes_max,
            "phys_footprint_bytes": peak_phys_bytes_max or None,
            "lifetime_max_phys_footprint_bytes": peak_lifetime_phys_max or None,
            "swap_samples": swap_samples,
        },
        "page_receipts": page_receipts,
        "tile_receipts": tile_receipts,
    }
    return merged_evidence, stage_telemetry


# ---------------------------------------------------------------------------
# Exact-click attribution (baseline preserved/lost & VLM-added exact/wrong)
# ---------------------------------------------------------------------------


def _links_match_within_tol(a: dict[str, Any], b: dict[str, Any], tol_pt: float = LINK_MATCH_TOL_PT) -> bool:
    if int(a["page"]) != int(b["page"]) or int(a["target"]) != int(b["target"]):
        return False
    coords_a = list(a["rect"]) + list(a["point"])
    coords_b = list(b["rect"]) + list(b["point"])
    if len(coords_a) != len(coords_b):
        return False
    return max(abs(float(x) - float(y)) for x, y in zip(coords_a, coords_b)) < tol_pt


def _match_new_details(
    baseline_details: Sequence[dict[str, Any]],
    candidate_details: Sequence[dict[str, Any]],
) -> list[dict[str, Any]]:
    """Return scored detail rows in `candidate_details` not matched 1-to-1 to `baseline_details`."""
    used_base: set[int] = set()
    added: list[dict[str, Any]] = []
    for cand in candidate_details:
        c_ann = cand["annotation"]
        matched_bi: int | None = None
        for bi, base in enumerate(baseline_details):
            if bi in used_base:
                continue
            if _links_match_within_tol(c_ann, base["annotation"]):
                matched_bi = bi
                break
        if matched_bi is not None:
            used_base.add(matched_bi)
        else:
            added.append(cand)
    return added


def compute_control_page_fp_count(
    report: dict[str, Any],
    reference: dict[str, Any] | None,
) -> int:
    if reference is None:
        return 0
    ref_pages = {int(r["page"]) for r in reference.get("references", [])}
    control_pages = {int(p) for p in reference.get("scored_pages", [])} - ref_pages
    if not control_pages:
        return 0
    return sum(
        1
        for d in report.get("details", [])
        if int(d["annotation"]["page"]) in control_pages
    )


def compute_replay_attribution(
    baseline_report: dict[str, Any],
    candidate_report: dict[str, Any],
    *,
    reference: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Compute exact baseline preservation/regression & VLM-added attribution."""
    base_exact = set(int(i) for i in baseline_report.get("exact", []))
    cand_exact = set(int(i) for i in candidate_report.get("exact", []))

    preserved_refs = sorted(base_exact & cand_exact)
    lost_refs = sorted(base_exact - cand_exact)
    added_exact_refs = sorted(cand_exact - base_exact)

    added_details = _match_new_details(
        baseline_report.get("details", []),
        candidate_report.get("details", []),
    )
    vlm_added_emitted = len(added_details)
    vlm_added_wrong_outcomes = Counter(
        str(d["outcome"]) for d in added_details if str(d["outcome"]) in WRONG_OUTCOMES
    )
    vlm_added_wrong = sum(vlm_added_wrong_outcomes.values())
    vlm_added_exact_links = sum(1 for d in added_details if d["outcome"] == "exact")
    vlm_added_duplicates = sum(1 for d in added_details if d["outcome"] == "exact_duplicate")
    vlm_added_wrong_rate = (vlm_added_wrong / vlm_added_emitted) if vlm_added_emitted > 0 else 0.0

    cand_counts = candidate_report.get("counts", {})
    overall_emitted = int(cand_counts.get("scored_emitted", 0))
    overall_wrong = int(cand_counts.get("wrong", 0))
    overall_wrong_rate = (overall_wrong / overall_emitted) if overall_emitted > 0 else 0.0

    control_fp = compute_control_page_fp_count(candidate_report, reference)

    return {
        "baseline_exact_count": len(base_exact),
        "baseline_preserved_count": len(preserved_refs),
        "baseline_lost_count": len(lost_refs),
        "baseline_lost_ref_indices": lost_refs,
        "vlm_added_exact": len(added_exact_refs),
        "vlm_added_exact_ref_indices": added_exact_refs,
        "vlm_added_emitted": vlm_added_emitted,
        "vlm_added_exact_links": vlm_added_exact_links,
        "vlm_added_wrong": vlm_added_wrong,
        "vlm_added_wrong_rate": round(vlm_added_wrong_rate, 6),
        "vlm_added_wrong_outcomes": dict(sorted(vlm_added_wrong_outcomes.items())),
        "vlm_added_duplicates": vlm_added_duplicates,
        "overall_scored_emitted": overall_emitted,
        "overall_wrong": overall_wrong,
        "overall_wrong_rate": round(overall_wrong_rate, 6),
        "control_page_fp_count": control_fp,
    }


# ---------------------------------------------------------------------------
# End-to-end whole-book V2 pipeline
# ---------------------------------------------------------------------------


def _canonicalize_strata(strata: Sequence[str] | str | None, layout: str | None = None) -> list[str]:
    """Normalize book stratum tags into canonical names (`symbol`, `backmatter`, `numeric`, `2-up/2-col`, `controls`)."""
    raw_tokens: list[str] = []
    if isinstance(strata, str):
        raw_tokens.extend(tok.strip() for tok in strata.split(",") if tok.strip())
    elif strata is not None:
        raw_tokens.extend(str(tok).strip() for tok in strata if str(tok).strip())
    if layout:
        raw_tokens.append(str(layout).strip())

    out: set[str] = set()
    for tok in raw_tokens:
        low = tok.lower().strip()
        if not low:
            continue
        matched = False
        if "symbol" in low:
            out.add("symbol")
            matched = True
        if "backmatter" in low or "endnote" in low:
            out.add("backmatter")
            matched = True
        if any(k in low for k in ("2-up", "two-up", "2up", "2-col", "two-col", "2col", "multi-col", "multicol")):
            out.add("2-up/2-col")
            matched = True
        if "control" in low or "no-note" in low or "no_note" in low:
            out.add("controls")
            matched = True
        if "numeric" in low or ("footnote" in low and "symbol" not in low):
            out.add("numeric")
            matched = True
        if not matched and strata is not None:
            out.add(low)
    return sorted(out)


def _default_strip_capture(strip_bin: Path, pdf_path: Path, folder: Path) -> dict[str, Any]:
    return strip_compare.run_strip(strip_bin, "capture", pdf_path, folder, jobs=None)


def run_whole_book_v2(
    *,
    book_pdf: Path | str,
    reference: dict[str, Any],
    model_dir: Path | str,
    scratch: Path | str,
    scan_pdf: Path | str | None = None,
    evidence: dict[str, Any] | None = None,
    evidence_path: Path | str | None = None,
    frames: dict[Any, Any] | None = None,
    book_id: str | None = None,
    strata: Sequence[str] | str | None = None,
    layout: str | None = None,
    vision_strips_counts: dict[str, Any] | None = None,
    max_pages: int | None = None,
    route_mode: str = "heuristic",
    max_tokens: int = DEFAULT_MAX_TOKENS,
    max_tile_px: int | None = None,
    dpi: float = DEFAULT_DPI,
    min_ink_w_pt: float = V2_MIN_INK_W_PT,
    prune_tiles: bool = True,
    tile_overlap_lines: float | None = None,
    tile_min_height: int | None = None,
    tile_h_thresh: float | None = None,
    verbose: bool = False,
    expected_manifest: dict[str, Any] | None = None,
    out_path: Path | str | None = None,
    exact_bin: Path | None = None,
    strip_bin: Path | None = None,
    pdf: Any | None = None,
    scan_pdf_obj: Any | None = None,
    vlm_runner: Any | None = None,
    replay_fn: Callable[..., dict[str, Any]] | None = None,
    strip_capture_fn: Callable[[Path, Path, Path], dict[str, Any]] | None = None,
    strip_crop_fn: Callable[..., list[dict[str, Any]]] | None = None,
) -> dict[str, Any]:
    """Execute the full whole-book V2 inference & exact-click replay pipeline on one book."""
    t_book0 = time.monotonic()
    book_pdf_p = Path(book_pdf)
    scan_pdf_p = Path(scan_pdf) if scan_pdf is not None else book_pdf_p
    model_dir_p = Path(model_dir)
    scratch_p = Path(scratch)
    scratch_p.mkdir(parents=True, exist_ok=True)

    # Step 1: Strictly load & verify adapter_manifest.json upfront.
    manifest = load_v2_model_manifest(model_dir_p, expected=expected_manifest)

    swap_start = mlx_eval.read_vm_swap_bytes()
    rusage_start = mlx_eval.read_rusage_v4_footprint()
    peak_rss_start = mlx_eval.read_peak_rss_bytes()

    eff_replay = replay_fn or exact_replay.replay
    eff_capture = strip_capture_fn or _default_strip_capture
    eff_crop = strip_crop_fn or strip_compare.run_strip

    pdf_obj = pdf if pdf is not None else exact_replay.PDF(book_pdf_p)
    if scan_pdf_obj is not None:
        scan_pages = scan_pdf_obj.pages
    elif scan_pdf_p.resolve() != book_pdf_p.resolve():
        scan_pages = exact_replay.PDF(scan_pdf_p).pages
    else:
        scan_pages = None

    if exact_bin is None and replay_fn is None:
        exact_bin = exact_replay.build_exact_bin(scratch_p)
    if strip_bin is None and (
        (evidence is None and (evidence_path is None or not Path(evidence_path).is_file()) and strip_capture_fn is None)
        or strip_crop_fn is None
    ):
        strip_bin = strip_compare.build_strip_bin(scratch_p)

    # Step 2: Load/reuse or capture full-page Apple Vision baseline evidence.
    capture_s = 0.0
    if evidence is not None:
        norm_evidence = normalize_evidence(evidence)
    elif evidence_path is not None and Path(evidence_path).is_file():
        norm_evidence = normalize_evidence(json.loads(Path(evidence_path).read_text(encoding="utf-8")))
    else:
        t_cap0 = time.monotonic()
        cap_dir = scratch_p / "capture"
        raw_cap = eff_capture(strip_bin, book_pdf_p, cap_dir)
        capture_s = round(time.monotonic() - t_cap0, 4)
        norm_evidence = normalize_evidence(raw_cap)
        _write_json_atomic(cap_dir / "evidence.json", norm_evidence)

    norm_frames = normalize_frames(frames, norm_evidence)

    # Baseline exact-click replay (strict_box=True, reopen=True).
    t_base0 = time.monotonic()
    baseline_report = eff_replay(
        exact_bin,
        norm_evidence,
        scratch_p / "baseline",
        pdf_obj,
        reference,
        preserved=(),
        reopen=True,
        strict_box=True,
    )
    baseline_replay_s = round(time.monotonic() - t_base0, 4)
    baseline_links = list(baseline_report.get("links", []))
    route_targets: dict[int, list[str]] = {}
    baseline_matches = scratch_p / "baseline" / "matches.json"
    if route_mode in ("targets", "endnote-targets"):
        target_field = "unlinked_endnote_targets" if route_mode == "endnote-targets" else "unlinked_targets"
        raw_targets = json.loads(baseline_matches.read_text(encoding="utf-8")).get(target_field)
        if raw_targets is None:
            raise ValueError(f"Target routing needs a replay binary that emits {target_field}")
        route_targets = {int(k): list(v) for k, v in raw_targets.items()}

    # Runner instantiation (lazy load inside truth-free VLM stage only if tiles > 0).
    owns_runner = vlm_runner is None
    runner = (
        vlm_runner
        if vlm_runner is not None
        else MlxTileRunner(model_dir_p, manifest, max_tokens=max_tokens)
    )

    # Steps 3-8: Truth-free Stage-1 routing -> 2D tiles -> 300-DPI strips -> MLX -> ink -> dedupe -> merge.
    try:
        merged_evidence, stage_telemetry = run_truth_free_vlm_stage(
            norm_evidence,
            baseline_links,
            manifest=manifest,
            scan_pdf=scan_pdf_p,
            frames=norm_frames,
            scan_pdf_pages=scan_pages,
            scratch=scratch_p,
            strip_bin=strip_bin,
            strip_crop_fn=eff_crop,
            vlm_runner=runner,
            max_pages=max_pages,
            route_mode=route_mode,
            route_targets=route_targets,
            max_tokens=max_tokens,
            max_tile_px=max_tile_px,
            dpi=dpi,
            min_ink_w_pt=min_ink_w_pt,
            prune_tiles=prune_tiles,
            tile_overlap_lines=tile_overlap_lines,
            tile_min_height=tile_min_height,
            tile_h_thresh=tile_h_thresh,
            verbose=verbose,
        )
    finally:
        if owns_runner and hasattr(runner, "close"):
            runner.close()

    # Step 9a: Primary Acceptance Gate — Single-Pass Exact Replay (preserved=(), reopen=True, strict_box=True)
    t_sp0 = time.monotonic()
    single_pass_report = eff_replay(
        exact_bin,
        merged_evidence,
        scratch_p / "v2_single_pass",
        pdf_obj,
        reference,
        preserved=(),
        reopen=True,
        strict_box=True,
    )
    single_pass_replay_s = round(time.monotonic() - t_sp0, 4)
    single_pass_attr = compute_replay_attribution(
        baseline_report,
        single_pass_report,
        reference=reference,
    )

    # Step 9b: Secondary Diagnostic — Two-Pass Exact Replay (preserved=baseline_links, reopen=True, strict_box=True)
    t_tp0 = time.monotonic()
    two_pass_report = eff_replay(
        exact_bin,
        merged_evidence,
        scratch_p / "v2_two_pass_diagnostic",
        pdf_obj,
        reference,
        preserved=baseline_links,
        reopen=True,
        strict_box=True,
    )
    two_pass_replay_s = round(time.monotonic() - t_tp0, 4)
    two_pass_attr = compute_replay_attribution(
        baseline_report,
        two_pass_report,
        reference=reference,
    )

    # Step 10: Memory/swap & latency telemetry + post-hoc scored-page routing coverage diagnostic.
    swap_end = mlx_eval.read_vm_swap_bytes()
    ru_end = mlx_eval.read_rusage_v4_footprint()
    mem_s = stage_telemetry["memory_samples"]

    all_swaps = [s for s in (swap_start, *mem_s["swap_samples"], swap_end) if s is not None]
    swap_max = max(all_swaps) if all_swaps else None

    phys_vals = [
        v
        for v in (
            rusage_start.get("phys_footprint"),
            mem_s.get("phys_footprint_bytes"),
            ru_end.get("phys_footprint"),
        )
        if v is not None
    ]
    lifetime_vals = [
        v
        for v in (
            rusage_start.get("ri_lifetime_max_phys_footprint"),
            mem_s.get("lifetime_max_phys_footprint_bytes"),
            ru_end.get("ri_lifetime_max_phys_footprint"),
        )
        if v is not None
    ]
    peak_rss_bytes = max(peak_rss_start, mem_s["peak_rss_bytes"], mlx_eval.read_peak_rss_bytes())

    memory_metrics = mlx_eval.format_memory_metrics(
        peak_mlx_bytes=mem_s.get("peak_mlx_bytes"),
        peak_rss_bytes=peak_rss_bytes,
        phys_footprint_bytes=max(phys_vals) if phys_vals else None,
        lifetime_max_phys_footprint_bytes=max(lifetime_vals) if lifetime_vals else None,
        vm_swap_bytes=swap_end,
        vm_swap_start_bytes=swap_start,
        vm_swap_max_bytes=swap_max,
    )

    whole_book_wall_s = round(time.monotonic() - t_book0, 4)
    latency_metrics = {
        "cold_load_s": stage_telemetry["latency"]["cold_load_s"],
        "capture_s": capture_s,
        "baseline_replay_s": baseline_replay_s,
        "routing_s": stage_telemetry["latency"]["routing_s"],
        "strip_render_s": stage_telemetry["latency"]["strip_render_s"],
        "vlm_infer_total_s": stage_telemetry["latency"]["vlm_infer_total_s"],
        "vlm_infer_loop_s": stage_telemetry["latency"]["vlm_infer_loop_s"],
        "ink_verify_s": stage_telemetry["latency"]["ink_verify_s"],
        "dedupe_merge_s": stage_telemetry["latency"]["dedupe_merge_s"],
        "median_tile_s": stage_telemetry["latency"]["median_tile_s"],
        "p90_tile_s": stage_telemetry["latency"]["p90_tile_s"],
        "mean_tile_s": stage_telemetry["latency"]["mean_tile_s"],
        "median_page_s": stage_telemetry["latency"]["median_page_s"],
        "p90_page_s": stage_telemetry["latency"]["p90_page_s"],
        "mean_page_s": stage_telemetry["latency"]["mean_page_s"],
        "single_pass_replay_s": single_pass_replay_s,
        "two_pass_replay_s": two_pass_replay_s,
        "whole_book_wall_s": whole_book_wall_s,
    }

    routed_set = set(stage_telemetry["routing"]["routed_page_indices"])
    scored_set = {int(p) for p in reference.get("scored_pages", [])}
    routing_info = dict(stage_telemetry["routing"])
    routing_info["scored_pages_total"] = len(scored_set)
    routing_info["scored_pages_routed_count"] = len(routed_set & scored_set)

    conv_meta = manifest.get("conversion_meta") or {}
    model_info = {
        "model_dir": str(model_dir_p),
        "model_id": manifest["model_id"],
        "revision": manifest["revision"],
        "adapter_sha256": manifest["adapter_sha256"],
        "coord_mode": manifest["coord_mode"],
        "patch_size": int(manifest["patch_size"]),
        "min_pixels": int(manifest["min_pixels"]),
        "max_pixels": int(manifest["max_pixels"]),
        "enable_thinking": bool(manifest["enable_thinking"]),
        "max_tokens": int(max_tokens),
        "mlx_bits": manifest.get("mlx_bits"),
        "merge_mode": conv_meta.get("merge_mode"),
        "q_group_size": conv_meta.get("q_group_size"),
        "q_mode": conv_meta.get("q_mode"),
        "merged_lora_tensors": conv_meta.get("merged_lora_tensors"),
        "disk_bytes": conv_meta.get("disk_bytes"),
        "disk_gb": conv_meta.get("disk_gb"),
        "disk_gib": conv_meta.get("disk_gib"),
    }

    report = {
        "schema_version": SCHEMA_VERSION,
        "book_id": book_id or book_pdf_p.stem,
        "strata": _canonicalize_strata(strata, layout=layout),
        "layout": layout,
        "model": model_info,
        "routing": routing_info,
        "tiling": stage_telemetry["tiling"],
        "merge": stage_telemetry["merge"],
        "baseline": {
            "strict_box": bool(baseline_report.get("strict_box", True)),
            "counts": dict(baseline_report["counts"]),
            "exact": list(baseline_report.get("exact", [])),
            "control_page_fp_count": compute_control_page_fp_count(baseline_report, reference),
            "links": baseline_links,
            "details": list(baseline_report.get("details", [])),
        },
        "vision_strips": (
            {"counts": dict(vision_strips_counts)} if vision_strips_counts is not None else None
        ),
        "primary_single_pass": {
            "mode": "single_pass",
            "is_primary_gate": True,
            "preserved": False,
            "strict_box": bool(single_pass_report.get("strict_box", True)),
            "counts": dict(single_pass_report["counts"]),
            "exact": list(single_pass_report.get("exact", [])),
            "attribution": single_pass_attr,
            "links": list(single_pass_report.get("links", [])),
            "details": list(single_pass_report.get("details", [])),
        },
        "two_pass_diagnostic": {
            "mode": "two_pass_diagnostic",
            "is_primary_gate": False,
            "preserved": True,
            "strict_box": bool(two_pass_report.get("strict_box", True)),
            "counts": dict(two_pass_report["counts"]),
            "exact": list(two_pass_report.get("exact", [])),
            "attribution": two_pass_attr,
            "links": list(two_pass_report.get("links", [])),
            "details": list(two_pass_report.get("details", [])),
        },
        "latency": latency_metrics,
        "memory": memory_metrics,
        "page_receipts": stage_telemetry["page_receipts"],
        "tile_receipts": stage_telemetry["tile_receipts"],
    }

    if out_path is not None:
        _save_book_report(Path(out_path), report)
    return report


def _strip_bulky_fields(report: dict[str, Any]) -> dict[str, Any]:
    """Create a text-free compact summary omitting bulky per-tile receipts, details, and links."""
    summary: dict[str, Any] = {}
    for k, v in report.items():
        if k in ("tile_receipts", "page_receipts"):
            continue
        if k in ("baseline", "primary_single_pass", "two_pass_diagnostic") and isinstance(v, dict):
            summary[k] = {sk: sv for sk, sv in v.items() if sk not in ("links", "details")}
        else:
            summary[k] = v
    return summary


def _save_book_report(out_path: Path, report: dict[str, Any]) -> tuple[Path, Path]:
    if out_path.suffix == ".json":
        full_path = out_path
        summary_path = out_path.with_name(out_path.stem + "_summary.json")
    else:
        out_path.mkdir(parents=True, exist_ok=True)
        full_path = out_path / "whole_book_v2_report.json"
        summary_path = out_path / "whole_book_v2_summary.json"
    _write_json_atomic(full_path, report)
    _write_json_atomic(summary_path, _strip_bulky_fields(report))
    return full_path, summary_path


# ---------------------------------------------------------------------------
# Multi-book panel aggregator & W52 fresh-book acceptance gate
# ---------------------------------------------------------------------------


def _extract_book_peak_footprint_bytes(memory: dict[str, Any] | None) -> int | None:
    """Return peak memory footprint in bytes without summing overlapping RSS + MLX counters."""
    if not isinstance(memory, dict):
        return None
    candidates: list[int] = []
    for key in (
        "ri_lifetime_max_phys_footprint",
        "lifetime_max_phys_footprint_bytes",
        "phys_footprint_bytes",
        "peak_mlx_bytes",
        "peak_rss_bytes",
    ):
        val = memory.get(key)
        if val is not None:
            candidates.append(int(val))
    return max(candidates) if candidates else None


def _extract_attribution(report: dict[str, Any], arm_key: str) -> dict[str, Any]:
    arm = report[arm_key]
    if isinstance(arm.get("attribution"), dict):
        return arm["attribution"]
    base = report["baseline"]
    base_exact_set = set(int(i) for i in base.get("exact", []))
    arm_exact_set = set(int(i) for i in arm.get("exact", []))
    base_exact_n = int(base["counts"].get("exact", len(base_exact_set)))
    arm_exact_n = int(arm["counts"].get("exact", len(arm_exact_set)))
    if base_exact_set or arm_exact_set:
        preserved = len(base_exact_set & arm_exact_set)
        lost = len(base_exact_set - arm_exact_set)
        added_exact = len(arm_exact_set - base_exact_set)
    else:
        preserved = min(base_exact_n, arm_exact_n)
        lost = max(0, base_exact_n - arm_exact_n)
        added_exact = max(0, arm_exact_n - base_exact_n)
    base_emitted = int(base["counts"].get("scored_emitted", 0))
    arm_emitted = int(arm["counts"].get("scored_emitted", 0))
    base_wrong = int(base["counts"].get("wrong", 0))
    arm_wrong = int(arm["counts"].get("wrong", 0))
    added_emitted = max(0, arm_emitted - base_emitted)
    added_wrong = max(0, arm_wrong - base_wrong)
    return {
        "baseline_exact_count": base_exact_n,
        "baseline_preserved_count": preserved,
        "baseline_lost_count": lost,
        "vlm_added_exact": added_exact,
        "vlm_added_emitted": added_emitted,
        "vlm_added_wrong": added_wrong,
        "vlm_added_wrong_rate": (added_wrong / added_emitted) if added_emitted > 0 else 0.0,
        "control_page_fp_count": 0,
    }


def _paired_bootstrap_ci(
    rows: Sequence[dict[str, Any]],
    *,
    has_vision_strips: bool,
    iters: int = 1000,
    seed: int = 20261206,
) -> dict[str, Any]:
    ref_rows = [r for r in rows if r["references"] > 0]
    if not ref_rows or iters <= 0:
        return {
            "iters": 0,
            "seed": seed,
            "primary_exact_rate_ci95": None,
            "gain_vs_vision_pp_ci95": None,
            "gain_vs_vision_strips_pp_ci95": None,
        }
    rng = random.Random(seed)
    n = len(ref_rows)
    exact_rates: list[float] = []
    gains_v: list[float] = []
    gains_vs: list[float] = []
    for _ in range(iters):
        sample = [ref_rows[rng.randrange(n)] for _ in range(n)]
        tot_ref = sum(r["references"] for r in sample)
        tot_p = sum(r["primary_exact"] for r in sample)
        tot_b = sum(r["baseline_exact"] for r in sample)
        p_rate = tot_p / tot_ref
        b_rate = tot_b / tot_ref
        exact_rates.append(p_rate)
        gains_v.append((p_rate - b_rate) * 100.0)
        if has_vision_strips:
            tot_vs = sum(r["vision_strips_exact"] for r in sample)
            gains_vs.append((p_rate - (tot_vs / tot_ref)) * 100.0)

    def _ci(vals: list[float], ndigits: int = 4) -> list[float] | None:
        if not vals:
            return None
        lo = mlx_eval.percentile(vals, 2.5)
        hi = mlx_eval.percentile(vals, 97.5)
        return [round(float(lo), ndigits), round(float(hi), ndigits)]

    return {
        "iters": iters,
        "seed": seed,
        "primary_exact_rate_ci95": _ci(exact_rates, 6),
        "gain_vs_vision_pp_ci95": _ci(gains_v, 3),
        "gain_vs_vision_strips_pp_ci95": _ci(gains_vs, 3) if has_vision_strips else None,
    }


def aggregate_panel_replay(
    book_reports: Sequence[dict[str, Any]],
    *,
    min_exact_rate: float = ACCEPTANCE_MIN_EXACT_RATE,
    min_gain_vs_vision_pp: float = ACCEPTANCE_MIN_GAIN_VS_VISION_PP,
    min_gain_vs_vision_strips_pp: float = ACCEPTANCE_MIN_GAIN_VS_VISION_STRIPS_PP,
    max_wrong_rate: float = ACCEPTANCE_MAX_WRONG_RATE,
    max_vlm_added_wrong_rate: float = ACCEPTANCE_MAX_VLM_ADDED_WRONG_RATE,
    max_duplicates: int = ACCEPTANCE_MAX_DUPLICATES,
    max_baseline_lost: int = ACCEPTANCE_MAX_BASELINE_LOST,
    max_peak_footprint_gb: float = ACCEPTANCE_MAX_PEAK_FOOTPRINT_GB,
    max_swap_growth_bytes: int = ACCEPTANCE_MAX_SWAP_GROWTH_BYTES,
    require_vision_strips: bool = True,
    require_symbol_stratum: bool = True,
    require_backmatter_stratum: bool = True,
    require_memory: bool = True,
    bootstrap_iters: int = 1000,
    bootstrap_seed: int = 20261206,
) -> dict[str, Any]:
    """Aggregate per-book V2 replay reports and evaluate every W52 fresh-book acceptance gate.

    Primary metrics and all gates are strictly evaluated on `primary_single_pass` (`preserved=()`).
    `two_pass_diagnostic` is aggregated separately as informational telemetry only.
    """
    if not book_reports:
        return {
            "total_books": 0,
            "total_references": 0,
            "gates": {},
            "failure_reasons": ["empty book_reports"],
            "acceptance_passed": False,
        }

    per_book: list[dict[str, Any]] = []
    stratum_buckets: dict[str, list[dict[str, Any]]] = defaultdict(list)

    tot_ref = 0
    tot_scored_pages = 0
    tot_controls = 0

    base_exact = base_wrong = base_emitted = base_dups = 0
    vs_exact = vs_wrong = vs_emitted = vs_dups = 0
    vs_books_present = 0

    pri_exact = pri_wrong = pri_emitted = pri_dups = 0
    pri_base_exact = pri_base_preserved = pri_base_lost = 0
    pri_added_exact = pri_added_emitted = pri_added_wrong = 0
    pri_control_fps = 0

    tp_present = 0
    tp_exact = tp_wrong = tp_emitted = tp_dups = 0
    tp_base_lost = tp_added_exact = tp_added_emitted = tp_added_wrong = 0

    base_book_rates: list[float] = []
    vs_book_rates: list[float] = []
    pri_book_rates: list[float] = []
    tp_book_rates: list[float] = []

    peak_footprint_bytes: int | None = None
    peak_mlx_bytes: int | None = None
    peak_rss_bytes: int | None = None
    max_phys_bytes: int | None = None
    max_lifetime_phys_bytes: int | None = None
    book_swap_deltas: list[int] = []
    swap_starts: list[int] = []
    swap_ends: list[int] = []
    swap_maxes: list[int] = []

    total_wall_s = 0.0
    book_wall_times: list[float] = []
    total_book_pages = 0
    total_routed_pages = 0
    total_tiles = 0

    for idx, rep in enumerate(book_reports):
        bid = str(rep.get("book_id") or rep.get("key") or rep.get("id") or f"book_{idx}")
        strata = _canonicalize_strata(rep.get("strata") or rep.get("stratum"), layout=rep.get("layout"))

        bc = rep["baseline"]["counts"]
        pc = rep["primary_single_pass"]["counts"]
        pattr = _extract_attribution(rep, "primary_single_pass")

        refs = int(pc.get("reference", bc.get("reference", 0)))
        spages = int(pc.get("scored_pages", bc.get("scored_pages", 0)))
        ctrls = int(pc.get("controls", bc.get("controls", 0)))

        be = int(bc.get("exact", 0))
        bw = int(bc.get("wrong", 0))
        bem = int(bc.get("scored_emitted", 0))
        bd = int(bc.get("duplicates", 0))

        pe = int(pc.get("exact", 0))
        pw = int(pc.get("wrong", 0))
        pem = int(pc.get("scored_emitted", 0))
        pd = int(pc.get("duplicates", 0))

        vs_block = rep.get("vision_strips")
        vsc = vs_block.get("counts") if isinstance(vs_block, dict) else None
        has_vs = isinstance(vsc, dict) and "exact" in vsc
        vse = int(vsc["exact"]) if has_vs else None
        vsw = int(vsc.get("wrong", 0)) if has_vs else None
        vsem = int(vsc.get("scored_emitted", 0)) if has_vs else None
        vsd = int(vsc.get("duplicates", 0)) if has_vs else None
        if has_vs:
            vs_books_present += 1
            vs_exact += int(vse)
            vs_wrong += int(vsw)
            vs_emitted += int(vsem)
            vs_dups += int(vsd)
            if refs > 0:
                vs_book_rates.append(float(vse) / refs)

        tot_ref += refs
        tot_scored_pages += spages
        tot_controls += ctrls

        base_exact += be
        base_wrong += bw
        base_emitted += bem
        base_dups += bd

        pri_exact += pe
        pri_wrong += pw
        pri_emitted += pem
        pri_dups += pd

        b_exact_c = int(pattr.get("baseline_exact_count", be))
        b_pres_c = int(pattr.get("baseline_preserved_count", 0))
        b_lost_c = int(pattr.get("baseline_lost_count", 0))
        v_add_exact = int(pattr.get("vlm_added_exact", 0))
        v_add_emit = int(pattr.get("vlm_added_emitted", 0))
        v_add_wrong = int(pattr.get("vlm_added_wrong", 0))
        ctrl_fp = int(pattr.get("control_page_fp_count", 0))

        pri_base_exact += b_exact_c
        pri_base_preserved += b_pres_c
        pri_base_lost += b_lost_c
        pri_added_exact += v_add_exact
        pri_added_emitted += v_add_emit
        pri_added_wrong += v_add_wrong
        pri_control_fps += ctrl_fp

        if refs > 0:
            base_book_rates.append(be / refs)
            pri_book_rates.append(pe / refs)

        # Optional two-pass diagnostic aggregation (strictly separate from primary gate).
        if isinstance(rep.get("two_pass_diagnostic"), dict) and "counts" in rep["two_pass_diagnostic"]:
            tp_present += 1
            tpc = rep["two_pass_diagnostic"]["counts"]
            tpattr = _extract_attribution(rep, "two_pass_diagnostic")
            tpe = int(tpc.get("exact", 0))
            tp_exact += tpe
            tp_wrong += int(tpc.get("wrong", 0))
            tp_emitted += int(tpc.get("scored_emitted", 0))
            tp_dups += int(tpc.get("duplicates", 0))
            tp_base_lost += int(tpattr.get("baseline_lost_count", 0))
            tp_added_exact += int(tpattr.get("vlm_added_exact", 0))
            tp_added_emitted += int(tpattr.get("vlm_added_emitted", 0))
            tp_added_wrong += int(tpattr.get("vlm_added_wrong", 0))
            if refs > 0:
                tp_book_rates.append(tpe / refs)

        # Memory & swap tracking.
        mem = rep.get("memory")
        if isinstance(mem, dict):
            fp_b = _extract_book_peak_footprint_bytes(mem)
            if fp_b is not None:
                peak_footprint_bytes = (
                    fp_b if peak_footprint_bytes is None else max(peak_footprint_bytes, fp_b)
                )
            if mem.get("peak_mlx_bytes") is not None:
                v = int(mem["peak_mlx_bytes"])
                peak_mlx_bytes = v if peak_mlx_bytes is None else max(peak_mlx_bytes, v)
            if mem.get("peak_rss_bytes") is not None:
                v = int(mem["peak_rss_bytes"])
                peak_rss_bytes = v if peak_rss_bytes is None else max(peak_rss_bytes, v)
            if mem.get("phys_footprint_bytes") is not None:
                v = int(mem["phys_footprint_bytes"])
                max_phys_bytes = v if max_phys_bytes is None else max(max_phys_bytes, v)
            lm = mem.get("ri_lifetime_max_phys_footprint")
            if lm is None:
                lm = mem.get("lifetime_max_phys_footprint_bytes")
            if lm is not None:
                v = int(lm)
                max_lifetime_phys_bytes = (
                    v if max_lifetime_phys_bytes is None else max(max_lifetime_phys_bytes, v)
                )
            if mem.get("vm_swap_delta_bytes") is not None:
                book_swap_deltas.append(int(mem["vm_swap_delta_bytes"]))
            if mem.get("vm_swap_bytes_start") is not None:
                swap_starts.append(int(mem["vm_swap_bytes_start"]))
            if mem.get("vm_swap_bytes") is not None:
                swap_ends.append(int(mem["vm_swap_bytes"]))
            if mem.get("vm_swap_bytes_max") is not None:
                swap_maxes.append(int(mem["vm_swap_bytes_max"]))

        # Routing & latency tracking.
        lat = rep.get("latency") or {}
        if lat.get("whole_book_wall_s") is not None:
            ws = float(lat["whole_book_wall_s"])
            total_wall_s += ws
            book_wall_times.append(ws)
        rt = rep.get("routing") or {}
        total_book_pages += int(rt.get("total_pages", 0))
        total_routed_pages += int(rt.get("routed_pages_count", 0))
        tl = rep.get("tiling") or {}
        total_tiles += int(tl.get("total_tiles", 0))

        book_row = {
            "book_id": bid,
            "strata": strata,
            "references": refs,
            "scored_pages": spages,
            "controls": ctrls,
            "baseline_exact": be,
            "baseline_exact_rate": round(be / refs, 6) if refs > 0 else None,
            "baseline_wrong": bw,
            "baseline_scored_emitted": bem,
            "vision_strips_exact": vse,
            "vision_strips_exact_rate": round(vse / refs, 6) if (has_vs and refs > 0) else None,
            "primary_exact": pe,
            "primary_exact_rate": round(pe / refs, 6) if refs > 0 else None,
            "primary_wrong": pw,
            "primary_scored_emitted": pem,
            "primary_wrong_rate": round(pw / pem, 6) if pem > 0 else 0.0,
            "primary_duplicates": pd,
            "baseline_preserved_count": b_pres_c,
            "baseline_lost_count": b_lost_c,
            "vlm_added_exact": v_add_exact,
            "vlm_added_emitted": v_add_emit,
            "vlm_added_wrong": v_add_wrong,
            "vlm_added_wrong_rate": round(v_add_wrong / v_add_emit, 6) if v_add_emit > 0 else 0.0,
            "control_page_fp_count": ctrl_fp,
            "gain_vs_vision_pp": round(((pe - be) / refs) * 100.0, 3) if refs > 0 else None,
            "gain_vs_vision_strips_pp": (
                round(((pe - int(vse)) / refs) * 100.0, 3) if (has_vs and refs > 0) else None
            ),
        }
        per_book.append(book_row)
        for st in strata:
            stratum_buckets[st].append(book_row)

    # Pooled micro & macro summary metrics
    has_all_vision_strips = vs_books_present == len(book_reports) and len(book_reports) > 0
    base_micro = (base_exact / tot_ref) if tot_ref > 0 else None
    vs_micro = (vs_exact / tot_ref) if (has_all_vision_strips and tot_ref > 0) else None
    pri_micro = (pri_exact / tot_ref) if tot_ref > 0 else None
    tp_micro = (tp_exact / tot_ref) if (tp_present == len(book_reports) and tot_ref > 0) else None

    base_macro = (sum(base_book_rates) / len(base_book_rates)) if base_book_rates else None
    vs_macro = (
        (sum(vs_book_rates) / len(vs_book_rates))
        if (has_all_vision_strips and vs_book_rates)
        else None
    )
    pri_macro = (sum(pri_book_rates) / len(pri_book_rates)) if pri_book_rates else None
    tp_macro = (sum(tp_book_rates) / len(tp_book_rates)) if tp_book_rates else None

    pri_wrong_rate = (
        (pri_wrong / pri_emitted) if pri_emitted > 0 else (1.0 if pri_wrong > 0 else 0.0)
    )
    pri_added_wrong_rate = (
        (pri_added_wrong / pri_added_emitted)
        if pri_added_emitted > 0
        else (1.0 if pri_added_wrong > 0 else 0.0)
    )
    gain_vs_vision_pp = (
        (pri_micro - base_micro) * 100.0 if (pri_micro is not None and base_micro is not None) else None
    )
    gain_vs_vision_strips_pp = (
        (pri_micro - vs_micro) * 100.0 if (pri_micro is not None and vs_micro is not None) else None
    )

    # Stratum breakdown
    all_strata_names = list(CANONICAL_STRATA) + sorted(
        k for k in stratum_buckets.keys() if k not in CANONICAL_STRATA
    )
    strata_summary: dict[str, dict[str, Any]] = {}
    for st_name in all_strata_names:
        b_rows = stratum_buckets.get(st_name, [])
        st_ref = sum(r["references"] for r in b_rows)
        st_sp = sum(r["scored_pages"] for r in b_rows)
        st_ctrl = sum(r["controls"] for r in b_rows)
        st_be = sum(r["baseline_exact"] for r in b_rows)
        st_bw = sum(r["baseline_wrong"] for r in b_rows)
        st_bem = sum(r["baseline_scored_emitted"] for r in b_rows)
        st_pe = sum(r["primary_exact"] for r in b_rows)
        st_pw = sum(r["primary_wrong"] for r in b_rows)
        st_pem = sum(r["primary_scored_emitted"] for r in b_rows)
        st_pd = sum(r["primary_duplicates"] for r in b_rows)
        st_blost = sum(r["baseline_lost_count"] for r in b_rows)
        st_bpres = sum(r["baseline_preserved_count"] for r in b_rows)
        st_vae = sum(r["vlm_added_exact"] for r in b_rows)
        st_vaem = sum(r["vlm_added_emitted"] for r in b_rows)
        st_vaw = sum(r["vlm_added_wrong"] for r in b_rows)
        st_cfp = sum(r["control_page_fp_count"] for r in b_rows)
        st_has_vs = bool(b_rows) and all(r["vision_strips_exact"] is not None for r in b_rows)
        st_vse = sum(int(r["vision_strips_exact"]) for r in b_rows) if st_has_vs else None

        st_base_rate = (st_be / st_ref) if st_ref > 0 else None
        st_pri_rate = (st_pe / st_ref) if st_ref > 0 else None
        st_vs_rate = (st_vse / st_ref) if (st_has_vs and st_ref > 0) else None
        strata_summary[st_name] = {
            "books": [r["book_id"] for r in b_rows],
            "book_count": len(b_rows),
            "references": st_ref,
            "scored_pages": st_sp,
            "controls": st_ctrl,
            "baseline_exact": st_be,
            "baseline_exact_rate": round(st_base_rate, 6) if st_base_rate is not None else None,
            "baseline_wrong": st_bw,
            "baseline_scored_emitted": st_bem,
            "vision_strips_exact": st_vse,
            "vision_strips_exact_rate": round(st_vs_rate, 6) if st_vs_rate is not None else None,
            "primary_exact": st_pe,
            "primary_exact_rate": round(st_pri_rate, 6) if st_pri_rate is not None else None,
            "primary_wrong": st_pw,
            "primary_scored_emitted": st_pem,
            "primary_wrong_rate": round(st_pw / st_pem, 6) if st_pem > 0 else 0.0,
            "primary_duplicates": st_pd,
            "baseline_preserved_count": st_bpres,
            "baseline_lost_count": st_blost,
            "vlm_added_exact": st_vae,
            "vlm_added_emitted": st_vaem,
            "vlm_added_wrong": st_vaw,
            "vlm_added_wrong_rate": round(st_vaw / st_vaem, 6) if st_vaem > 0 else 0.0,
            "control_page_fp_count": st_cfp,
            "gain_vs_vision_pp": (
                round((st_pri_rate - st_base_rate) * 100.0, 3)
                if (st_pri_rate is not None and st_base_rate is not None)
                else None
            ),
            "gain_vs_vision_strips_pp": (
                round((st_pri_rate - st_vs_rate) * 100.0, 3)
                if (st_pri_rate is not None and st_vs_rate is not None)
                else None
            ),
        }

    # Swap growth analysis
    max_book_swap_delta = max(book_swap_deltas) if book_swap_deltas else None
    panel_net_swap_growth: int | None = None
    if swap_starts and swap_ends:
        panel_net_swap_growth = max(0, swap_ends[-1] - swap_starts[0])
    panel_peak_swap_growth: int | None = None
    if swap_starts and swap_maxes:
        panel_peak_swap_growth = max(0, max(swap_maxes) - swap_starts[0])

    effective_swap_growth_candidates = [
        v for v in (max_book_swap_delta, panel_net_swap_growth, panel_peak_swap_growth) if v is not None
    ]
    effective_max_swap_growth = (
        max(effective_swap_growth_candidates) if effective_swap_growth_candidates else None
    )
    sustained_swap_growth = (
        effective_max_swap_growth is not None and effective_max_swap_growth > int(max_swap_growth_bytes)
    )

    # Evaluate every W52.proc-note-link-vlm-localize fresh-book acceptance gate
    gates: dict[str, dict[str, Any]] = {}
    failure_reasons: list[str] = []

    def _record_gate(name: str, passed: bool, value: Any, threshold: Any, detail: str) -> None:
        gates[name] = {
            "passed": bool(passed),
            "value": value,
            "threshold": threshold,
            "detail": detail,
        }
        if not passed:
            failure_reasons.append(f"{name}: {detail}")

    # 1. >= 75% exact coverage
    g1 = pri_micro is not None and pri_micro >= (min_exact_rate - 1e-12)
    _record_gate(
        "exact_coverage_ge_75",
        g1,
        round(pri_micro, 6) if pri_micro is not None else None,
        min_exact_rate,
        (
            f"exact={pri_exact}/{tot_ref} ({100.0 * pri_micro:.2f}%) "
            f"{'>=' if g1 else '<'} {100.0 * min_exact_rate:.1f}%"
            if pri_micro is not None
            else "total_references == 0"
        ),
    )

    # 2. >= +15 pp vs corrected Vision
    g2 = gain_vs_vision_pp is not None and gain_vs_vision_pp >= (min_gain_vs_vision_pp - 1e-9)
    _record_gate(
        "gain_vs_vision_ge_15pp",
        g2,
        round(gain_vs_vision_pp, 3) if gain_vs_vision_pp is not None else None,
        min_gain_vs_vision_pp,
        (
            f"gain={gain_vs_vision_pp:+.2f} pp (VLM {pri_exact}/{tot_ref} vs Vision {base_exact}/{tot_ref}) "
            f"{'>=' if g2 else '<'} +{min_gain_vs_vision_pp:.1f} pp"
            if gain_vs_vision_pp is not None
            else "undefined (missing references)"
        ),
    )

    # 3. >= +5 pp vs Vision-only strips
    if not has_all_vision_strips:
        g3 = not require_vision_strips
        _record_gate(
            "gain_vs_vision_strips_ge_5pp",
            g3,
            None,
            min_gain_vs_vision_strips_pp,
            f"vision_strips counts present on {vs_books_present}/{len(book_reports)} books"
            + (" (required)" if require_vision_strips else " (optional)"),
        )
    else:
        g3 = gain_vs_vision_strips_pp is not None and gain_vs_vision_strips_pp >= (
            min_gain_vs_vision_strips_pp - 1e-9
        )
        _record_gate(
            "gain_vs_vision_strips_ge_5pp",
            g3,
            round(gain_vs_vision_strips_pp, 3) if gain_vs_vision_strips_pp is not None else None,
            min_gain_vs_vision_strips_pp,
            (
                f"gain={gain_vs_vision_strips_pp:+.2f} pp (VLM {pri_exact}/{tot_ref} vs Vision-strips {vs_exact}/{tot_ref}) "
                f"{'>=' if g3 else '<'} +{min_gain_vs_vision_strips_pp:.1f} pp"
                if gain_vs_vision_strips_pp is not None
                else "undefined (missing references)"
            ),
        )

    # 4. duplicates == 0
    g4 = pri_dups <= int(max_duplicates)
    _record_gate(
        "zero_duplicates",
        g4,
        pri_dups,
        int(max_duplicates),
        f"duplicates={pri_dups} {'<=' if g4 else '>'} {int(max_duplicates)}",
    )

    # 5. <= 2% wrong overall (includes control-page FPs)
    g5 = pri_wrong_rate <= (max_wrong_rate + 1e-12)
    _record_gate(
        "overall_wrong_rate_le_2pct",
        g5,
        round(pri_wrong_rate, 6),
        max_wrong_rate,
        f"wrong={pri_wrong}/{pri_emitted} ({100.0 * pri_wrong_rate:.2f}%) "
        f"{'<=' if g5 else '>'} {100.0 * max_wrong_rate:.1f}%",
    )

    # 6. <= 2% VLM-added wrong rate
    g6 = pri_added_wrong_rate <= (max_vlm_added_wrong_rate + 1e-12)
    _record_gate(
        "vlm_added_wrong_rate_le_2pct",
        g6,
        round(pri_added_wrong_rate, 6),
        max_vlm_added_wrong_rate,
        f"vlm_added_wrong={pri_added_wrong}/{pri_added_emitted} ({100.0 * pri_added_wrong_rate:.2f}%) "
        f"{'<=' if g6 else '>'} {100.0 * max_vlm_added_wrong_rate:.1f}%",
    )

    # 7. Baseline exact links preserved in single-pass
    g7 = pri_base_lost <= int(max_baseline_lost)
    _record_gate(
        "baseline_exact_preserved",
        g7,
        pri_base_lost,
        int(max_baseline_lost),
        f"baseline_preserved={pri_base_preserved}/{pri_base_exact}, baseline_lost={pri_base_lost} "
        f"{'<=' if g7 else '>'} {int(max_baseline_lost)}",
    )

    # 8. Positive gain on symbol stratum
    sym = strata_summary["symbol"]
    if sym["references"] <= 0:
        g8 = not require_symbol_stratum
        _record_gate(
            "symbol_stratum_gain",
            g8,
            None,
            "> 0 exact gain",
            "symbol stratum missing or has 0 references",
        )
    else:
        sym_delta = sym["primary_exact"] - sym["baseline_exact"]
        g8 = sym_delta > 0
        _record_gate(
            "symbol_stratum_gain",
            g8,
            sym_delta,
            "> 0 exact gain",
            f"symbol exact {sym['primary_exact']}/{sym['references']} vs Vision {sym['baseline_exact']}/{sym['references']} "
            f"(delta={sym_delta:+d}, {sym['gain_vs_vision_pp']:+.2f} pp)",
        )

    # 9. Positive gain on backmatter stratum
    bm = strata_summary["backmatter"]
    if bm["references"] <= 0:
        g9 = not require_backmatter_stratum
        _record_gate(
            "backmatter_stratum_gain",
            g9,
            None,
            "> 0 exact gain",
            "backmatter stratum missing or has 0 references",
        )
    else:
        bm_delta = bm["primary_exact"] - bm["baseline_exact"]
        g9 = bm_delta > 0
        _record_gate(
            "backmatter_stratum_gain",
            g9,
            bm_delta,
            "> 0 exact gain",
            f"backmatter exact {bm['primary_exact']}/{bm['references']} vs Vision {bm['baseline_exact']}/{bm['references']} "
            f"(delta={bm_delta:+d}, {bm['gain_vs_vision_pp']:+.2f} pp)",
        )

    # 10. <= 10 GB peak footprint
    max_fp_bytes = int(round(max_peak_footprint_gb * 1e9))
    if peak_footprint_bytes is None:
        g10 = not require_memory
        _record_gate(
            "memory_within_10gb",
            g10,
            None,
            max_peak_footprint_gb,
            "missing peak memory footprint telemetry",
        )
    else:
        fp_gb = mlx_eval.bytes_to_gb(peak_footprint_bytes)
        g10 = peak_footprint_bytes <= max_fp_bytes
        _record_gate(
            "memory_within_10gb",
            g10,
            fp_gb,
            max_peak_footprint_gb,
            f"peak_footprint={fp_gb:.3f} GB ({mlx_eval.bytes_to_gib(peak_footprint_bytes):.3f} GiB) "
            f"{'<=' if g10 else '>'} {max_peak_footprint_gb:.1f} GB",
        )

    # 11. No sustained swap growth
    g11 = not sustained_swap_growth
    _record_gate(
        "no_sustained_swap_growth",
        g11,
        effective_max_swap_growth,
        int(max_swap_growth_bytes),
        (
            f"max_swap_growth={mlx_eval.bytes_to_gib(effective_max_swap_growth):.3f} GiB "
            f"({effective_max_swap_growth} B) {'<=' if g11 else '>'} "
            f"{mlx_eval.bytes_to_gib(max_swap_growth_bytes):.3f} GiB"
            if effective_max_swap_growth is not None
            else "swap counters unavailable (no sustained growth observed)"
        ),
    )

    bootstrap = _paired_bootstrap_ci(
        per_book,
        has_vision_strips=has_all_vision_strips,
        iters=bootstrap_iters,
        seed=bootstrap_seed,
    )

    return {
        "schema_version": SCHEMA_VERSION + "_panel",
        "total_books": len(book_reports),
        "total_references": tot_ref,
        "total_scored_pages": tot_scored_pages,
        "total_controls": tot_controls,
        "baseline": {
            "exact": base_exact,
            "wrong": base_wrong,
            "scored_emitted": base_emitted,
            "duplicates": base_dups,
            "micro_exact_rate": round(base_micro, 6) if base_micro is not None else None,
            "macro_exact_rate": round(base_macro, 6) if base_macro is not None else None,
            "wrong_rate": round(base_wrong / base_emitted, 6) if base_emitted > 0 else 0.0,
        },
        "vision_strips": {
            "available_books": vs_books_present,
            "complete": has_all_vision_strips,
            "exact": vs_exact if has_all_vision_strips else None,
            "wrong": vs_wrong if has_all_vision_strips else None,
            "scored_emitted": vs_emitted if has_all_vision_strips else None,
            "duplicates": vs_dups if has_all_vision_strips else None,
            "micro_exact_rate": round(vs_micro, 6) if vs_micro is not None else None,
            "macro_exact_rate": round(vs_macro, 6) if vs_macro is not None else None,
            "wrong_rate": (
                round(vs_wrong / vs_emitted, 6)
                if (has_all_vision_strips and vs_emitted > 0)
                else (0.0 if has_all_vision_strips else None)
            ),
        },
        "primary_single_pass": {
            "mode": "single_pass",
            "is_primary_gate": True,
            "exact": pri_exact,
            "wrong": pri_wrong,
            "scored_emitted": pri_emitted,
            "duplicates": pri_dups,
            "micro_exact_rate": round(pri_micro, 6) if pri_micro is not None else None,
            "macro_exact_rate": round(pri_macro, 6) if pri_macro is not None else None,
            "wrong_rate": round(pri_wrong_rate, 6),
            "baseline_exact_count": pri_base_exact,
            "baseline_preserved_count": pri_base_preserved,
            "baseline_lost_count": pri_base_lost,
            "vlm_added_exact": pri_added_exact,
            "vlm_added_emitted": pri_added_emitted,
            "vlm_added_wrong": pri_added_wrong,
            "vlm_added_wrong_rate": round(pri_added_wrong_rate, 6),
            "control_page_fp_count": pri_control_fps,
            "gain_vs_vision_pp": round(gain_vs_vision_pp, 3) if gain_vs_vision_pp is not None else None,
            "gain_vs_vision_strips_pp": (
                round(gain_vs_vision_strips_pp, 3) if gain_vs_vision_strips_pp is not None else None
            ),
        },
        "diagnostic_two_pass": (
            {
                "mode": "two_pass_diagnostic",
                "is_primary_gate": False,
                "books_present": tp_present,
                "exact": tp_exact,
                "wrong": tp_wrong,
                "scored_emitted": tp_emitted,
                "duplicates": tp_dups,
                "micro_exact_rate": round(tp_micro, 6) if tp_micro is not None else None,
                "macro_exact_rate": round(tp_macro, 6) if tp_macro is not None else None,
                "wrong_rate": round(tp_wrong / tp_emitted, 6) if tp_emitted > 0 else 0.0,
                "baseline_lost_count": tp_base_lost,
                "vlm_added_exact": tp_added_exact,
                "vlm_added_emitted": tp_added_emitted,
                "vlm_added_wrong": tp_added_wrong,
                "vlm_added_wrong_rate": (
                    round(tp_added_wrong / tp_added_emitted, 6) if tp_added_emitted > 0 else 0.0
                ),
            }
            if tp_present > 0
            else None
        ),
        "strata": strata_summary,
        "memory": {
            "peak_footprint_bytes": peak_footprint_bytes,
            "peak_footprint_gb": mlx_eval.bytes_to_gb(peak_footprint_bytes),
            "peak_footprint_gib": mlx_eval.bytes_to_gib(peak_footprint_bytes),
            "peak_mlx_bytes": peak_mlx_bytes,
            "peak_mlx_gb": mlx_eval.bytes_to_gb(peak_mlx_bytes),
            "peak_mlx_gib": mlx_eval.bytes_to_gib(peak_mlx_bytes),
            "peak_rss_bytes": peak_rss_bytes,
            "peak_rss_gb": mlx_eval.bytes_to_gb(peak_rss_bytes),
            "peak_rss_gib": mlx_eval.bytes_to_gib(peak_rss_bytes),
            "max_phys_footprint_bytes": max_phys_bytes,
            "max_lifetime_phys_footprint_bytes": max_lifetime_phys_bytes,
            "max_book_vm_swap_delta_bytes": max_book_swap_delta,
            "panel_net_swap_growth_bytes": panel_net_swap_growth,
            "panel_peak_swap_growth_bytes": panel_peak_swap_growth,
            "effective_max_swap_growth_bytes": effective_max_swap_growth,
            "effective_max_swap_growth_gb": mlx_eval.bytes_to_gb(effective_max_swap_growth),
            "effective_max_swap_growth_gib": mlx_eval.bytes_to_gib(effective_max_swap_growth),
            "sustained_swap_growth_detected": sustained_swap_growth,
        },
        "latency": {
            "total_wall_s": round(total_wall_s, 3),
            "median_book_wall_s": (
                round(float(mlx_eval.percentile(book_wall_times, 50.0)), 3) if book_wall_times else None
            ),
            "p90_book_wall_s": (
                round(float(mlx_eval.percentile(book_wall_times, 90.0)), 3) if book_wall_times else None
            ),
            "total_book_pages": total_book_pages,
            "total_routed_pages": total_routed_pages,
            "routed_page_fraction": (
                round(total_routed_pages / total_book_pages, 6) if total_book_pages > 0 else 0.0
            ),
            "total_tiles": total_tiles,
        },
        "bootstrap_95ci": bootstrap,
        "per_book": per_book,
        "gates": gates,
        "failure_reasons": failure_reasons,
        "acceptance_passed": len(failure_reasons) == 0,
    }


# ---------------------------------------------------------------------------
# CLI helpers & entrypoints
# ---------------------------------------------------------------------------


def _load_verified_reference(ref_path: Path, expected_sha256: str) -> dict[str, Any]:
    raw = ref_path.read_bytes()
    actual = hashlib.sha256(raw).hexdigest()
    if actual.lower() != str(expected_sha256).strip().lower():
        raise ValueError(
            f"Frozen reference SHA-256 mismatch for {ref_path}: expected {expected_sha256}, got {actual}"
        )
    return json.loads(raw.decode("utf-8"))


def _load_vision_strips_counts(raw: Any) -> dict[str, Any] | None:
    if raw is None:
        return None
    if isinstance(raw, dict):
        if "counts" in raw and isinstance(raw["counts"], dict):
            return dict(raw["counts"])
        return dict(raw)
    path = Path(str(raw))
    data = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(data, dict) and isinstance(data.get("counts"), dict):
        return dict(data["counts"])
    if isinstance(data, dict):
        return dict(data)
    raise ValueError(f"Unsupported vision_strips score JSON in {path}")


def _book_spec_from_manifest(manifest_path: Path) -> dict[str, Any]:
    spec = json.loads(manifest_path.read_text(encoding="utf-8"))
    if not isinstance(spec, dict):
        raise ValueError(f"Book manifest must be a JSON object: {manifest_path}")
    return spec


def _resolve_manifest_expected(args: argparse.Namespace) -> dict[str, Any] | None:
    expected = {
        "coord_mode": getattr(args, "coord_mode", None),
        "min_pixels": getattr(args, "min_pixels", None),
        "max_pixels": getattr(args, "max_pixels", None),
        "enable_thinking": getattr(args, "enable_thinking", None),
    }
    if any(v is not None for v in expected.values()):
        return expected
    return None


def cmd_book(args: argparse.Namespace) -> int:
    spec: dict[str, Any] = {}
    if args.manifest:
        spec = _book_spec_from_manifest(Path(args.manifest))

    book_pdf = Path(args.book_pdf or spec["book_pdf"])
    scan_pdf = Path(args.scan_pdf or spec.get("scan_pdf") or book_pdf)
    ref_path = Path(args.reference or spec["reference"])
    ref_sha = args.reference_sha256 or spec["reference_sha256"]
    reference = _load_verified_reference(ref_path, ref_sha)

    ev_path_raw = args.evidence or spec.get("evidence")
    ev_path = Path(ev_path_raw) if ev_path_raw else None
    frames = spec.get("frames")
    if args.frames:
        frames = json.loads(Path(args.frames).read_text(encoding="utf-8"))

    vs_raw = args.vision_strips_score or spec.get("vision_strips") or spec.get("vision_strips_score")
    vs_counts = _load_vision_strips_counts(vs_raw)

    report = run_whole_book_v2(
        book_pdf=book_pdf,
        scan_pdf=scan_pdf,
        reference=reference,
        model_dir=Path(args.model),
        scratch=Path(args.scratch),
        evidence_path=ev_path,
        frames=frames,
        book_id=args.book_id or spec.get("book_id") or spec.get("key") or book_pdf.stem,
        strata=args.strata or spec.get("strata") or spec.get("stratum"),
        layout=args.layout or spec.get("layout"),
        vision_strips_counts=vs_counts,
        max_pages=args.max_pages,
        route_mode=args.route_mode,
        max_tokens=args.max_tokens,
        max_tile_px=args.max_tile_px,
        prune_tiles=args.prune_tiles,
        tile_overlap_lines=args.tile_overlap_lines,
        tile_min_height=args.tile_min_height,
        tile_h_thresh=args.tile_h_thresh,
        verbose=True,
        expected_manifest=_resolve_manifest_expected(args),
        out_path=Path(args.out),
        exact_bin=Path(args.exact_bin) if args.exact_bin else None,
        strip_bin=Path(args.strip_bin) if args.strip_bin else None,
    )
    print(json.dumps(_strip_bulky_fields(report), indent=2), flush=True)
    return 0


def cmd_panel(args: argparse.Namespace) -> int:
    panel_spec = json.loads(Path(args.panel_manifest).read_text(encoding="utf-8"))
    books = panel_spec["books"] if isinstance(panel_spec, dict) else panel_spec
    if not isinstance(books, list) or not books:
        raise SystemExit("Panel manifest must contain a non-empty 'books' list")

    model_dir = Path(args.model)
    expected_manifest = _resolve_manifest_expected(args)
    manifest = load_v2_model_manifest(model_dir, expected=expected_manifest)

    scratch_root = Path(args.scratch)
    scratch_root.mkdir(parents=True, exist_ok=True)
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    exact_bin = Path(args.exact_bin) if args.exact_bin else exact_replay.build_exact_bin(scratch_root)
    strip_bin = Path(args.strip_bin) if args.strip_bin else strip_compare.build_strip_bin(scratch_root)

    book_reports: list[dict[str, Any]] = []
    with MlxTileRunner(model_dir, manifest, max_tokens=args.max_tokens) as shared_runner:
        for idx, entry in enumerate(books):
            if isinstance(entry, (str, Path)):
                spec = _book_spec_from_manifest(Path(entry))
            else:
                spec = dict(entry)
            bid = str(spec.get("book_id") or spec.get("key") or f"book_{idx:02d}")
            book_pdf = Path(spec["book_pdf"])
            scan_pdf = Path(spec.get("scan_pdf") or book_pdf)
            reference = _load_verified_reference(Path(spec["reference"]), spec["reference_sha256"])
            ev_path = Path(spec["evidence"]) if spec.get("evidence") else None
            vs_counts = _load_vision_strips_counts(spec.get("vision_strips") or spec.get("vision_strips_score"))

            rep = run_whole_book_v2(
                book_pdf=book_pdf,
                scan_pdf=scan_pdf,
                reference=reference,
                model_dir=model_dir,
                scratch=scratch_root / bid,
                evidence_path=ev_path,
                frames=spec.get("frames"),
                book_id=bid,
                strata=spec.get("strata") or spec.get("stratum"),
                layout=spec.get("layout"),
                vision_strips_counts=vs_counts,
                max_pages=args.max_pages,
                route_mode=args.route_mode,
                max_tokens=args.max_tokens,
                max_tile_px=args.max_tile_px,
                prune_tiles=args.prune_tiles,
                tile_overlap_lines=args.tile_overlap_lines,
                tile_min_height=args.tile_min_height,
                tile_h_thresh=args.tile_h_thresh,
                verbose=True,
                expected_manifest=expected_manifest,
                out_path=out_dir / f"{bid}_v2_report.json",
                exact_bin=exact_bin,
                strip_bin=strip_bin,
                vlm_runner=shared_runner,
            )
            book_reports.append(rep)

    panel_summary = aggregate_panel_replay(
        book_reports,
        require_vision_strips=not args.allow_missing_vision_strips,
        require_symbol_stratum=not args.allow_missing_strata,
        require_backmatter_stratum=not args.allow_missing_strata,
    )
    _write_json_atomic(out_dir / "panel_summary.json", panel_summary)
    print(json.dumps(panel_summary, indent=2), flush=True)
    if args.check_gates and not panel_summary["acceptance_passed"]:
        print(
            f"ERROR: Panel acceptance gates FAILED: {panel_summary['failure_reasons']}",
            file=sys.stderr,
            flush=True,
        )
        return 1
    return 0


def cmd_aggregate(args: argparse.Namespace) -> int:
    paths: list[Path] = []
    if args.reports:
        paths.extend(Path(p) for p in args.reports)
    if args.reports_dir:
        paths.extend(sorted(Path(args.reports_dir).glob("*_v2_report.json")))
    if not paths:
        raise SystemExit("Provide --reports and/or --reports-dir")
    book_reports = [json.loads(p.read_text(encoding="utf-8")) for p in paths]
    summary = aggregate_panel_replay(
        book_reports,
        require_vision_strips=not args.allow_missing_vision_strips,
        require_symbol_stratum=not args.allow_missing_strata,
        require_backmatter_stratum=not args.allow_missing_strata,
    )
    if args.out:
        _write_json_atomic(Path(args.out), summary)
    print(json.dumps(summary, indent=2), flush=True)
    if args.check_gates and not summary["acceptance_passed"]:
        print(
            f"ERROR: Panel acceptance gates FAILED: {summary['failure_reasons']}",
            file=sys.stderr,
            flush=True,
        )
        return 1
    return 0


def _add_common_vlm_args(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--model", required=True, help="Path to converted MLX model dir (with adapter_manifest.json)")
    parser.add_argument("--scratch", required=True, help="Scratch directory for crops, capture, and exact replay")
    parser.add_argument("--max-pages", type=int, default=None, help="Optional Stage-1 max routed pages cap")
    parser.add_argument("--route-mode", choices=ROUTE_MODES, default="targets",
                        help="Stage-1 routing: parsed note targets (default), backmatter endnotes only, every "
                             "page (opt-in), or the earlier heuristic cues (reproduces the sealed W52 runs)")
    parser.add_argument("--max-tokens", type=int, default=DEFAULT_MAX_TOKENS)
    parser.add_argument("--max-tile-px", type=int, default=None, help="Optional 2D tile pixel cap override")
    parser.add_argument(
        "--prune-tiles",
        action=argparse.BooleanOptionalAction,
        default=True,
        help="Apply provably-sound truth-free Tier A1 tile pruning (default: True)",
    )
    parser.add_argument(
        "--tile-overlap-lines",
        type=float,
        default=None,
        help="Optional vertical tile overlap in body line pitches (default: baseline 1.5)",
    )
    parser.add_argument(
        "--tile-min-height",
        type=int,
        default=None,
        help="Optional minimum tile pixel height floor (default: baseline 10*factor)",
    )
    parser.add_argument(
        "--tile-h-thresh",
        type=float,
        default=None,
        help="Optional column pixel width threshold for horizontal splitting (default: baseline 1150)",
    )
    parser.add_argument("--coord-mode", default=None, help="Optional coord_mode check against manifest")
    parser.add_argument("--min-pixels", type=int, default=None, help="Optional min_pixels check against manifest")
    parser.add_argument("--max-pixels", type=int, default=None, help="Optional max_pixels check against manifest")
    parser.add_argument("--enable-thinking", action=argparse.BooleanOptionalAction, default=None)
    parser.add_argument("--exact-bin", default=None, help="Optional prebuilt note_link_vlm_replay binary")
    parser.add_argument("--strip-bin", default=None, help="Optional prebuilt note_link_strip binary")


def build_arg_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_book = sub.add_parser("book", help="Run whole-book V2 inference and exact-click replay on one book")
    p_book.add_argument("--manifest", default=None, help="Private book manifest JSON")
    p_book.add_argument("--book-pdf", default=None)
    p_book.add_argument("--scan-pdf", default=None)
    p_book.add_argument("--evidence", default=None, help="Optional pre-captured Vision evidence.json")
    p_book.add_argument("--reference", default=None)
    p_book.add_argument("--reference-sha256", default=None)
    p_book.add_argument("--frames", default=None, help="Optional frames JSON path")
    p_book.add_argument("--book-id", default=None)
    p_book.add_argument("--strata", default=None, help="Comma-separated stratum tags (e.g. symbol,2-up/2-col)")
    p_book.add_argument("--layout", default=None)
    p_book.add_argument("--vision-strips-score", default=None, help="Optional Vision-strips score JSON path")
    p_book.add_argument("--out", required=True, help="Output report JSON file or directory")
    _add_common_vlm_args(p_book)

    p_panel = sub.add_parser("panel", help="Run whole-book V2 replay across a multi-book panel and check gates")
    p_panel.add_argument("--panel-manifest", required=True, help="JSON file listing book specs/manifests")
    p_panel.add_argument("--out-dir", required=True, help="Output directory for per-book reports and panel_summary.json")
    p_panel.add_argument("--check-gates", action="store_true", help="Exit 1 if any acceptance gate fails")
    p_panel.add_argument("--allow-missing-vision-strips", action="store_true")
    p_panel.add_argument("--allow-missing-strata", action="store_true")
    _add_common_vlm_args(p_panel)

    p_agg = sub.add_parser("aggregate", help="Offline ($0) aggregation and acceptance-gate check over book reports")
    p_agg.add_argument("--reports", nargs="*", default=None, help="Paths to per-book V2 report JSON files")
    p_agg.add_argument("--reports-dir", default=None, help="Directory containing *_v2_report.json files")
    p_agg.add_argument("--out", default=None, help="Optional output path for panel_summary.json")
    p_agg.add_argument("--check-gates", action="store_true", help="Exit 1 if any acceptance gate fails")
    p_agg.add_argument("--allow-missing-vision-strips", action="store_true")
    p_agg.add_argument("--allow-missing-strata", action="store_true")

    return ap


def main(argv: list[str] | None = None) -> int:
    args = build_arg_parser().parse_args(argv)
    if args.cmd == "book":
        return cmd_book(args)
    if args.cmd == "panel":
        return cmd_panel(args)
    if args.cmd == "aggregate":
        return cmd_aggregate(args)
    raise ValueError(f"Unknown command: {args.cmd}")


if __name__ == "__main__":
    raise SystemExit(main())
