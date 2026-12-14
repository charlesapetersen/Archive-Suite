#!/usr/bin/env python3
"""Independent pixel-only exact-click reference builder for W52 Phase 6C sealed evaluation.

Constructs, audits, and freezes whole-book exact-click reference JSONs compatible with
`note_link_exact_replay.py` WITHOUT touching Apple Vision OCR, ABBYY text layers, or Qwen VLMs:

- Pure-pixel 300-DPI rendering via Poppler `pdftoppm -png -r 300 -cropbox` (or pluggable renderer)
  paired with exact PDF `/CropBox`, `/MediaBox`, and `/Rotate` geometry via `qpdf`
  (`note_link_exact_replay.PDF`).
- Multi-layer disjointness verification (`verify-disjoint`) across work keys, attachment aliases,
  PDF SHA-256 digests, bibliographic identifiers, and rendered page image SHA-256 / dHash <= 6
  against all train, validation, diagnostic, and reserved holdout sets.
- Deterministic zero-peeking page sampling (`sample-pages`) by `sha256(seed:work_key:page_index)`.
- Dual-model subscription CLI (`agy` + `codex`, `$0`, paid API keys stripped) pixel-only
  annotation (`annotate-pages`) with overlapping high-res horizontal page bands, external pixel
  rulers, adaptive Otsu ink tightening (`<= 18x14 pt`), strict 1-to-1 dual-model consensus,
  resumable disk caches, and explicit disagreement tracking (NEVER accepting single-model boxes).
- 100%-coverage visual audit contact sheets (`render-audit-sheets`) drawing red zoomed `glyph`
  boxes side-by-side with green `note` first-line boxes and exact `destination()` anchors.
- Strict reference freezing (`freeze-reference`) into private rehearsal cache (refusing Git
  working trees by default) with a mathematical `note_link_exact_replay.score(..., strict_box=True)`
  self-check and `reference_sha256` manifest.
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
import re
import shutil
import subprocess
import sys
import tempfile
import time
from typing import Any, Callable, Sequence
import unicodedata

import numpy as np
from PIL import Image, ImageDraw, ImageFont

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import note_link_exact_replay as exact_replay
import note_link_split as nls
import note_link_vlm_common as common


# ---------------------------------------------------------------------------
# Constants & Defaults
# ---------------------------------------------------------------------------

AGY_BIN = "/opt/homebrew/bin/agy"
CODEX_BIN = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
PDFTOPPM_BIN = shutil.which("pdftoppm") or "/Users/cp1/.local/bin/pdftoppm"

DEFAULT_AGY_MODEL = "gemini-4-neon-medium"
DEFAULT_CODEX_MODEL = "gpt-6.2-astra"
CLAUDE_BIN = shutil.which("claude") or "/opt/homebrew/bin/claude"
# Model ceiling (owner, 2026-12-10): reference drafters stay below Opus.
DEFAULT_CLAUDE_MODEL = "claude-sonnet-5-5"
CLAUDE_CHECK_MODEL = "claude-haiku-4-5-20251001"
DEFAULT_DPI = 300
DEFAULT_DHASH_THRESHOLD = 6

STRIPPED_API_ENV_VARS: tuple[str, ...] = (
    "OPENAI_API_KEY",
    "ANTHROPIC_API_KEY",
    "GEMINI_API_KEY",
    "GOOGLE_API_KEY",
    "OPENROUTER_API_KEY",
    "HF_TOKEN",
)

# Optional caller/manifest-supplied W49 diagnostic keys (never hardcoded in Git).
W49_DIAGNOSTIC_KEYS: tuple[str, ...] = ()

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
        "author",
        "authors",
        "filename",
    }
)

MAX_GLYPH_W_PT = 18.0
MAX_GLYPH_H_PT = 14.0
MIN_GLYPH_W_PT = 1.2
MIN_GLYPH_H_PT = 2.5

_FENCE_RE = re.compile(r"```(?:json)?\s*(.*?)```", re.DOTALL | re.IGNORECASE)


# ---------------------------------------------------------------------------
# Basic I/O, Hashing & Privacy Helpers
# ---------------------------------------------------------------------------


def file_sha256(path: Path | str) -> str:
    h = hashlib.sha256()
    with Path(path).open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def write_json_atomic(path: Path, payload: Any) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
    tmp.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    os.replace(tmp, path)
    return path


def write_jsonl_atomic(path: Path, rows: Sequence[dict[str, Any]]) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
    with tmp.open("w", encoding="utf-8") as fh:
        for r in rows:
            fh.write(json.dumps(r, ensure_ascii=False) + "\n")
    os.replace(tmp, path)
    return path


def load_jsonl(path: Path) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not path.is_file():
        return rows
    for line in path.read_text(encoding="utf-8").splitlines():
        s = line.strip()
        if s:
            rows.append(json.loads(s))
    return rows


def sanitize_privacy(obj: Any) -> Any:
    if isinstance(obj, dict):
        return {k: sanitize_privacy(v) for k, v in obj.items() if k not in PRIVATE_METADATA_FIELDS}
    if isinstance(obj, list):
        return [sanitize_privacy(v) for v in obj]
    return obj


def _is_inside_git_repo(path: Path) -> bool:
    cur = path.resolve()
    for parent in (cur, *cur.parents):
        if (parent / ".git").exists():
            return True
    return False


def _hamming_hex(a: str, b: str) -> int:
    return (int(a, 16) ^ int(b, 16)).bit_count()


def _subscription_env(base_env: dict[str, str] | None = None) -> dict[str, str]:
    env = dict(os.environ if base_env is None else base_env)
    for var in STRIPPED_API_ENV_VARS:
        env.pop(var, None)
    return env


def _load_font(size: int) -> ImageFont.ImageFont:
    for candidate in (
        "/System/Library/Fonts/Menlo.ttc",
        "/System/Library/Fonts/Supplemental/Courier New.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
    ):
        if Path(candidate).is_file():
            try:
                return ImageFont.truetype(candidate, size=size)
            except Exception:
                pass
    return ImageFont.load_default()


# ---------------------------------------------------------------------------
# Exact PDF CropBox + Rotation Geometry & Pure-Pixel Rendering
# ---------------------------------------------------------------------------


def norm_to_pdf_matrix(bounds: Sequence[float], rotation: int) -> list[float]:
    """Return 6-float affine [a, b, c, d, tx, ty] mapping top-down normalized display (u, v) in [0,1]^2
    to PDF user-space (x, y) for a page with effective CropBox `bounds=[L, B, R, T]` and `rotation`."""
    L, B, R, T = (float(bounds[0]), float(bounds[1]), float(bounds[2]), float(bounds[3]))
    cw, ch = R - L, T - B
    if not (math.isfinite(cw) and math.isfinite(ch) and cw > 0 and ch > 0):
        raise ValueError(f"Invalid PDF page bounds: {bounds!r}")
    rot = int(rotation) % 360
    if rot == 0:
        return [cw, 0.0, 0.0, -ch, L, T]
    if rot == 90:
        return [0.0, ch, cw, 0.0, L, B]
    if rot == 180:
        return [-cw, 0.0, 0.0, ch, R, B]
    if rot == 270:
        return [0.0, -ch, -cw, 0.0, R, T]
    raise ValueError(f"Unsupported PDF page rotation: {rotation!r}")


def pdf_to_norm_matrix(bounds: Sequence[float], rotation: int) -> list[float]:
    """Analytical inverse of `norm_to_pdf_matrix(bounds, rotation)`."""
    a, b, c, d, tx, ty = norm_to_pdf_matrix(bounds, rotation)
    det = a * d - b * c
    if abs(det) < 1e-12:
        raise ValueError(f"Singular PDF transform for bounds={bounds!r}, rotation={rotation!r}")
    ia = d / det
    ib = -b / det
    ic = -c / det
    id_ = a / det
    itx = -(ia * tx + ic * ty)
    ity = -(ib * tx + id_ * ty)
    return [ia, ib, ic, id_, itx, ity]


def apply_affine_point(x: float, y: float, mat: Sequence[float]) -> tuple[float, float]:
    a, b, c, d, tx, ty = (float(v) for v in mat)
    return (a * x + c * y + tx, b * x + d * y + ty)


def apply_affine_box(box: Sequence[float], mat: Sequence[float]) -> list[float]:
    x0, y0, x1, y1 = (float(v) for v in box)
    pts = [
        apply_affine_point(x, y, mat)
        for x in (x0, x1)
        for y in (y0, y1)
    ]
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    return [min(xs), min(ys), max(xs), max(ys)]


def pixel_to_pdf_box(
    px_box: Sequence[float],
    image_size: tuple[int, int],
    bounds: Sequence[float],
    rotation: int,
) -> list[float]:
    """Map top-down display pixel box [x0, y0, x1, y1] -> PDF user-space [left, bottom, right, top]."""
    w, h = int(image_size[0]), int(image_size[1])
    if w <= 0 or h <= 0:
        raise ValueError(f"Invalid image size: {image_size!r}")
    x0, y0, x1, y1 = (float(v) for v in px_box)
    nx0, nx1 = sorted((x0 / w, x1 / w))
    ny0, ny1 = sorted((y0 / h, y1 / h))
    return apply_affine_box([nx0, ny0, nx1, ny1], norm_to_pdf_matrix(bounds, rotation))


def pdf_to_pixel_box(
    pdf_box: Sequence[float],
    image_size: tuple[int, int],
    bounds: Sequence[float],
    rotation: int,
) -> list[float]:
    """Map PDF user-space [left, bottom, right, top] -> top-down display pixel box [x0, y0, x1, y1]."""
    w, h = int(image_size[0]), int(image_size[1])
    if w <= 0 or h <= 0:
        raise ValueError(f"Invalid image size: {image_size!r}")
    nu0, nv0, nu1, nv1 = apply_affine_box(pdf_box, pdf_to_norm_matrix(bounds, rotation))
    return [nu0 * w, nv0 * h, nu1 * w, nv1 * h]


def pdf_point_to_pixel(
    pdf_pt: Sequence[float],
    image_size: tuple[int, int],
    bounds: Sequence[float],
    rotation: int,
) -> tuple[float, float]:
    w, h = int(image_size[0]), int(image_size[1])
    u, v = apply_affine_point(float(pdf_pt[0]), float(pdf_pt[1]), pdf_to_norm_matrix(bounds, rotation))
    return (u * w, v * h)


def assert_roundtrip_geometry(
    px_box: Sequence[float],
    image_size: tuple[int, int],
    bounds: Sequence[float],
    rotation: int,
    tol_px: float = 0.05,
) -> list[float]:
    pdf_box = pixel_to_pdf_box(px_box, image_size, bounds, rotation)
    back_px = pdf_to_pixel_box(pdf_box, image_size, bounds, rotation)
    orig = [
        min(float(px_box[0]), float(px_box[2])),
        min(float(px_box[1]), float(px_box[3])),
        max(float(px_box[0]), float(px_box[2])),
        max(float(px_box[1]), float(px_box[3])),
    ]
    err = max(abs(a - b) for a, b in zip(orig, back_px))
    if err > tol_px:
        raise ValueError(f"Pixel<->PDF round-trip error {err:.4f}px exceeds {tol_px}px for {px_box!r}")
    return pdf_box


def pdf_box_reading_dims_pt(pdf_box: Sequence[float], rotation: int) -> tuple[float, float]:
    """Return (width_pt, height_pt) in reading orientation matching `note_link_exact_replay`."""
    w = abs(float(pdf_box[2]) - float(pdf_box[0]))
    h = abs(float(pdf_box[3]) - float(pdf_box[1]))
    if int(rotation) % 360 in (90, 270):
        return (h, w)
    return (w, h)


def load_pdf_geometries(pdf_path: Path | str) -> list[dict[str, Any]]:
    """Read exact effective CropBox & rotation for every 0-based page via `qpdf` (ZERO Vision/ABBYY).

    Accepts `qpdf` exit code 0 (clean) and exit code 3 (succeeded with non-fatal warnings, common
    on historical archival PDFs) while enforcing identical `/CropBox`/`/MediaBox`/`/Rotate`
    inheritance to `note_link_exact_replay.PDF`.
    """
    proc = subprocess.run(
        ["qpdf", "--json=2", "--json-key=pages", "--json-key=qpdf", str(Path(pdf_path))],
        capture_output=True,
        text=True,
    )
    if proc.returncode not in (0, 3) or not proc.stdout.strip():
        raise subprocess.CalledProcessError(proc.returncode, proc.args, output=proc.stdout, stderr=proc.stderr)
    source = json.loads(proc.stdout)
    _meta, objects = source["qpdf"]

    def _resolve(val: Any) -> Any:
        if isinstance(val, str) and exact_replay.OBJECT_REF.fullmatch(val):
            return objects["obj:" + val]["value"]
        return val

    geoms: list[dict[str, Any]] = []
    for page_entry in source["pages"]:
        attrs = _resolve(page_entry["object"])
        inherited: dict[str, Any] = {}
        node = attrs
        while node is not None:
            for field in ("/CropBox", "/MediaBox", "/Rotate"):
                if field in node and field not in inherited:
                    inherited[field] = _resolve(node[field])
            node = _resolve(node.get("/Parent"))
        media = inherited["/MediaBox"]
        bounds = exact_replay.intersection(inherited.get("/CropBox", media), media)
        rotation = int(inherited.get("/Rotate", 0)) % 360
        if not exact_replay.has_area(bounds) or rotation % 90:
            raise ValueError(f"Invalid PDF page geometry in {pdf_path}: bounds={bounds!r}, rotation={rotation!r}")
        entries = _resolve(attrs.get("/Annots", []))
        occupied = [exact_replay.sorted_rect(_resolve(_resolve(a)["/Rect"])) for a in entries]
        geoms.append({"bounds": list(bounds), "rotation": rotation, "occupied": occupied})
    return geoms


def render_pdf_page_png(
    pdf_path: Path | str,
    page_index: int,
    out_png: Path | str,
    *,
    dpi: int = DEFAULT_DPI,
    pdftoppm_bin: str = PDFTOPPM_BIN,
) -> Path:
    """Render a single 0-based PDF page at `dpi` using pure-pixel Poppler `pdftoppm -cropbox`.

    Completely independent of Apple Vision, ABBYY text layers, and Qwen VLMs.
    """
    src = Path(pdf_path)
    dst = Path(out_png)
    if not src.is_file():
        raise FileNotFoundError(f"PDF not found: {src}")
    if page_index < 0:
        raise ValueError(f"Invalid 0-based page_index: {page_index}")
    dst.parent.mkdir(parents=True, exist_ok=True)
    one_based = int(page_index) + 1
    with tempfile.TemporaryDirectory(prefix="fresh-ref-render-") as tmp_s:
        tmp = Path(tmp_s)
        prefix = tmp / "page"
        cmd = [
            pdftoppm_bin,
            "-png",
            "-r",
            str(int(dpi)),
            "-cropbox",
            "-f",
            str(one_based),
            "-l",
            str(one_based),
            str(src),
            str(prefix),
        ]
        subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        rendered = sorted(tmp.glob("page-*.png"))
        if len(rendered) != 1:
            raise RuntimeError(f"pdftoppm produced {len(rendered)} PNGs for {src} page {page_index}")
        shutil.copyfile(rendered[0], dst)
    return dst


# ---------------------------------------------------------------------------
# Adaptive Otsu Ink Tightening (Glyph & Note First Line)
# ---------------------------------------------------------------------------


def tighten_glyph_box_px(
    px_box: Sequence[float],
    gray_image: Image.Image,
    *,
    dpi: float = float(DEFAULT_DPI),
    max_w_pt: float = MAX_GLYPH_W_PT,
    max_h_pt: float = MAX_GLYPH_H_PT,
    min_w_pt: float = MIN_GLYPH_W_PT,
    min_h_pt: float = MIN_GLYPH_H_PT,
    search_pad_px: int = 12,
) -> tuple[list[float] | None, str]:
    """Snap a proposed glyph box onto exact 300-DPI ink pixels using adaptive Otsu thresholding.

    If the direct crop misses slightly (common on full-page coordinates), tries expanding slightly
    around the center by `search_pad_px` and isolating the dark connected component nearest the
    proposed center before validating with `common.verify_and_tighten_ink_box`.
    """
    box = [
        min(float(px_box[0]), float(px_box[2])),
        min(float(px_box[1]), float(px_box[3])),
        max(float(px_box[0]), float(px_box[2])),
        max(float(px_box[1]), float(px_box[3])),
    ]
    cur = box
    tight: list[float] | None = None
    reason = "ink_missing"
    for _pass in range(3):
        nxt, rsn = common.verify_and_tighten_ink_box(
            cur,
            gray_image,
            dpi=dpi,
            max_w_pt=max_w_pt,
            max_h_pt=max_h_pt,
            min_w_pt=min_w_pt,
            min_h_pt=min_h_pt,
        )
        if nxt is None:
            reason = rsn
            break
        tight = nxt
        reason = rsn
        if max(abs(a - b) for a, b in zip(cur, nxt)) <= 0.5:
            break
        cur = nxt
    if tight is not None:
        return [round(float(v), 2) for v in tight], reason

    if search_pad_px <= 0:
        return None, reason

    # Try local connected-component recovery around proposed center when initial box was slightly off
    w_img, h_img = gray_image.size
    cx = 0.5 * (box[0] + box[2])
    cy = 0.5 * (box[1] + box[3])
    half_w = min(max(0.5 * (box[2] - box[0]) + search_pad_px, 18.0), max_w_pt * dpi / 72.0 * 0.85)
    half_h = min(max(0.5 * (box[3] - box[1]) + search_pad_px, 16.0), max_h_pt * dpi / 72.0 * 0.85)
    sx0 = max(0, int(math.floor(cx - half_w)))
    sy0 = max(0, int(math.floor(cy - half_h)))
    sx1 = min(w_img, int(math.ceil(cx + half_w)))
    sy1 = min(h_img, int(math.ceil(cy + half_h)))
    if sx1 - sx0 < 4 or sy1 - sy0 < 4:
        return None, reason

    patch = np.asarray(gray_image.crop((sx0, sy0, sx1, sy1)), dtype=np.uint8)
    if int(patch.max()) - int(patch.min()) < 25:
        return None, reason
    thr = common._otsu_threshold(patch)
    ink = patch <= min(thr, 210)
    if not np.any(ink):
        return None, reason

    # Keep only ink rows/cols near proposed center to avoid merging neighboring words
    ys, xs = np.where(ink)
    rel_cx = cx - sx0
    rel_cy = cy - sy0
    # Find connected components via simple 8-neighbor BFS on small patch
    visited = np.zeros_like(ink, dtype=bool)
    h_p, w_p = ink.shape
    comps: list[tuple[float, list[float]]] = []
    for y0_i, x0_i in zip(ys.tolist(), xs.tolist()):
        if visited[y0_i, x0_i]:
            continue
        stack = [(y0_i, x0_i)]
        visited[y0_i, x0_i] = True
        min_x = max_x = x0_i
        min_y = max_y = y0_i
        cnt = 0
        while stack:
            yy, xx = stack.pop()
            cnt += 1
            if xx < min_x:
                min_x = xx
            if xx > max_x:
                max_x = xx
            if yy < min_y:
                min_y = yy
            if yy > max_y:
                max_y = yy
            for dy in (-1, 0, 1):
                ny = yy + dy
                if 0 <= ny < h_p:
                    for dx in (-1, 0, 1):
                        nx = xx + dx
                        if 0 <= nx < w_p and ink[ny, nx] and not visited[ny, nx]:
                            visited[ny, nx] = True
                            stack.append((ny, nx))
        if cnt < 4:
            continue
        ccx = 0.5 * (min_x + max_x + 1)
        ccy = 0.5 * (min_y + max_y + 1)
        dist = math.hypot(ccx - rel_cx, ccy - rel_cy)
        comps.append((dist, [float(sx0 + min_x), float(sy0 + min_y), float(sx0 + max_x + 1), float(sy0 + max_y + 1)]))

    if not comps:
        return None, reason
    comps.sort(key=lambda item: item[0])
    # Merge up to 3 tiny horizontal sibling components (multi-digit marker like "12" or "104")
    seed_box = list(comps[0][1])
    max_w_px = max_w_pt * dpi / 72.0
    max_h_px = max_h_pt * dpi / 72.0
    for _dist, cb in comps[1:]:
        cand = [
            min(seed_box[0], cb[0]),
            min(seed_box[1], cb[1]),
            max(seed_box[2], cb[2]),
            max(seed_box[3], cb[3]),
        ]
        # Only merge closely aligned horizontal glyphs (same line) within max glyph bounds
        v_overlap = min(seed_box[3], cb[3]) - max(seed_box[1], cb[1])
        h_gap = max(cb[0] - seed_box[2], seed_box[0] - cb[2], 0.0)
        if v_overlap >= 0 and h_gap <= max(8.0, 0.04 * dpi) and (cand[2] - cand[0]) <= max_w_px and (cand[3] - cand[1]) <= max_h_px:
            seed_box = cand

    tight2, reason2 = common.verify_and_tighten_ink_box(
        seed_box,
        gray_image,
        dpi=dpi,
        max_w_pt=max_w_pt,
        max_h_pt=max_h_pt,
        min_w_pt=min_w_pt,
        min_h_pt=min_h_pt,
    )
    if tight2 is not None:
        return [round(float(v), 2) for v in tight2], f"recovered:{reason2}"
    return None, reason2


def verify_note_first_line_ink_box(
    px_box: Sequence[float],
    gray_image: Image.Image,
    *,
    dpi: float = float(DEFAULT_DPI),
    min_w_pt: float = 12.0,
    min_h_pt: float = 4.0,
    max_h_pt: float = 16.0,
    v_search_pad_px: int = 24,
) -> tuple[list[float] | None, str]:
    """Verify & snap a note first-line pixel box onto the single dark-ink first line.

    First tightens strictly inside the proposed box (with +/-2 px tolerance) so accurate single-line
    proposals never bleed into adjacent densely-spaced footnotes. Falls back to a padded vertical
    single-line band search (using strict >1px gap separation and <= max_h_pt height) only when the
    proposed box clipped ascenders/descenders or missed slightly vertically.
    """
    w_img, h_img = gray_image.size
    bx0 = max(0, int(math.floor(min(float(px_box[0]), float(px_box[2])))))
    by0 = max(0, int(math.floor(min(float(px_box[1]), float(px_box[3])))))
    bx1 = min(w_img, int(math.ceil(max(float(px_box[0]), float(px_box[2])))))
    by1 = min(h_img, int(math.ceil(max(float(px_box[1]), float(px_box[3])))))
    if bx1 - bx0 < 8 or by1 - by0 < 4:
        return None, "note_box_too_small_px"

    def _tight_in(rx0: int, ry0: int, rx1: int, ry1: int) -> tuple[list[float] | None, str]:
        patch = np.asarray(gray_image.crop((rx0, ry0, rx1, ry1)), dtype=np.uint8)
        if int(patch.max()) - int(patch.min()) < 25:
            return None, "note_box_low_contrast"
        thr = min(common._otsu_threshold(patch), 210)
        ink = patch <= thr
        if int(ink.sum()) < 16:
            return None, "note_box_no_ink"
        ys, xs = np.where(ink)
        tx0 = float(rx0 + int(xs.min()))
        ty0 = float(ry0 + int(ys.min()))
        tx1 = float(rx0 + int(xs.max()) + 1)
        ty1 = float(ry0 + int(ys.max()) + 1)
        w_pt = (tx1 - tx0) * 72.0 / dpi
        h_pt = (ty1 - ty0) * 72.0 / dpi
        if w_pt < min_w_pt:
            return None, f"note_box_too_narrow:{w_pt:.1f}pt"
        if h_pt < min_h_pt or h_pt > max_h_pt:
            return None, f"note_box_height_oob:{h_pt:.1f}pt"
        return [round(tx0, 2), round(ty0, 2), round(tx1, 2), round(ty1, 2)], "ok"

    # 1. Try strict proposed box first — never merge neighboring footnotes when the box already fits!
    direct, direct_reason = _tight_in(bx0, by0, bx1, by1)
    if direct is not None:
        return direct, direct_reason

    # 2. Fallback: find the single contiguous text-line band closest to the proposed vertical midpoint
    sy0 = max(0, by0 - int(v_search_pad_px))
    sy1 = min(h_img, by1 + int(v_search_pad_px))
    sx0 = max(0, bx0 - 10)
    sx1 = min(w_img, bx1 + 10)
    patch = np.asarray(gray_image.crop((sx0, sy0, sx1, sy1)), dtype=np.uint8)
    if int(patch.max()) - int(patch.min()) >= 25:
        thr = min(common._otsu_threshold(patch), 210)
        ink = patch <= thr
        row_counts = ink.sum(axis=1)
        min_row_ink = max(3, int(round((sx1 - sx0) * 0.005)))
        active = row_counts >= min_row_ink
        bands: list[tuple[int, int]] = []
        i = 0
        n_rows = len(active)
        while i < n_rows:
            if not active[i]:
                i += 1
                continue
            start = i
            gap = 0
            j = i + 1
            while j < n_rows:
                if active[j]:
                    gap = 0
                else:
                    gap += 1
                    if gap > 1:
                        break
                j += 1
            end = j - gap
            if end > start:
                bands.append((start, end))
            i = j
        prop_cy = 0.5 * (by0 + by1) - sy0
        valid_bands = []
        for s_r, e_r in bands:
            band_h_pt = (e_r - s_r) * 72.0 / dpi
            if min_h_pt <= band_h_pt <= max_h_pt:
                dist = abs(0.5 * (s_r + e_r) - prop_cy)
                valid_bands.append((dist, s_r, e_r))
        if valid_bands:
            valid_bands.sort(key=lambda item: item[0])
            _dist, best_s, best_e = valid_bands[0]
            sub = ink[best_s:best_e, :]
            col_hits = np.where(sub.any(axis=0))[0]
            if len(col_hits) >= 4:
                tx0 = float(sx0 + int(col_hits[0]))
                tx1 = float(sx0 + int(col_hits[-1]) + 1)
                ty0 = float(sy0 + best_s)
                ty1 = float(sy0 + best_e)
                w_pt = (tx1 - tx0) * 72.0 / dpi
                if w_pt >= min_w_pt:
                    return [round(tx0, 2), round(ty0, 2), round(tx1, 2), round(ty1, 2)], "ok"

    return direct, direct_reason


# ---------------------------------------------------------------------------
# Disjointness Audit (verify-disjoint)
# ---------------------------------------------------------------------------


def _load_panel_works(path: Path) -> list[dict[str, Any]]:
    doc = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(doc, list):
        return [dict(r) for r in doc]
    for key in ("titles", "works", "fresh_works"):
        if isinstance(doc.get(key), list):
            return [dict(r) for r in doc[key]]
    raise ValueError(f"Unrecognized panel manifest structure in {path}")


def decoded_rgb_sha256(im: Any) -> str:
    """SHA-256 of decoded RGB pixel bytes + dimensions (immune to PNG metadata/compression changes)."""
    rgb = im.convert("RGB")
    h = hashlib.sha256()
    h.update(f"{rgb.width}x{rgb.height}:RGB:".encode("ascii"))
    h.update(rgb.tobytes())
    return h.hexdigest().lower()


def _collect_existing_image_fingerprints(
    image_jsonls: Sequence[Path] = (),
    image_dirs: Sequence[Path] = (),
) -> tuple[dict[str, str], dict[str, str], list[tuple[str, str, float | None]]]:
    """Return `(png_sha -> label, rgb_sha -> label, [(dhash, label, aspect), ...])` for existing splits."""
    shas: dict[str, str] = {}
    rgb_shas: dict[str, str] = {}
    dhashes: list[tuple[str, str, float | None]] = []
    for jp in image_jsonls:
        if not jp.is_file():
            continue
        for r in load_jsonl(jp):
            lbl = f"{jp.name}:{r.get('strip_id') or r.get('work_key') or '?'}"
            sha = str(r.get("image_sha256") or "").strip().lower()
            if sha:
                shas[sha] = lbl
            rsha = str(r.get("decoded_rgb_sha256") or "").strip().lower()
            if rsha:
                rgb_shas[rsha] = lbl
            dh = str(r.get("dhash") or "").strip().lower()
            if dh:
                aspect: float | None = None
                cb = r.get("crop_bounds")
                if isinstance(cb, (list, tuple)) and len(cb) == 4:
                    cw, ch = float(cb[2]) - float(cb[0]), float(cb[3]) - float(cb[1])
                    if cw > 0 and ch > 0:
                        aspect = cw / ch
                dhashes.append((dh, lbl, aspect))
    for d in image_dirs:
        if not d.is_dir():
            continue
        for img_p in sorted(d.glob("*.png")):
            lbl = f"{d.name}:{img_p.name}"
            shas[file_sha256(img_p).lower()] = lbl
            im = common.load_image_rgb(img_p)
            rgb_shas[decoded_rgb_sha256(im)] = lbl
            aspect = im.width / float(im.height) if im.height > 0 else None
            dhashes.append((common.dhash_image(im).lower(), lbl, aspect))
    return shas, rgb_shas, dhashes


def verify_disjointness(
    fresh_works: Sequence[dict[str, Any]],
    *,
    train_works: Sequence[dict[str, Any]] = (),
    val_works: Sequence[dict[str, Any]] = (),
    diagnostic_works: Sequence[dict[str, Any]] = (),
    diagnostic_keys: Sequence[str] = W49_DIAGNOSTIC_KEYS,
    other_reserved_works: Sequence[dict[str, Any]] = (),
    fresh_pdf_map: dict[str, Path] | None = None,
    fresh_rendered_pages: dict[str, Sequence[Path]] | None = None,
    existing_image_jsonls: Sequence[Path] = (),
    existing_image_dirs: Sequence[Path] = (),
    dhash_threshold: int = DEFAULT_DHASH_THRESHOLD,
    require_diagnostic_pool: bool = True,
    check_all_pairs: bool = True,
    require_image_coverage: bool = False,
) -> dict[str, Any]:
    """Strictly verify zero collisions across ALL pairs of train/val/diagnostic/reserved/fresh pools.

    Checks work keys, attachment aliases, PDF SHA-256 (declared and actual disk bytes when
    `fresh_pdf_map` is provided), DOI, ISBN, normalized titles/parent_titles, and rendered page
    PNG SHA-256 + decoded-RGB SHA-256 + `dHash <= dhash_threshold`. Raises `ValueError` loudly on
    ANY collision, when `require_diagnostic_pool=True` and no diagnostic works/keys are provided,
    or with `UNVERIFIED` when image coverage is required/requested and 0 images are compared.
    """
    cleaned_diag_keys = [str(k).strip() for k in diagnostic_keys if str(k).strip()]
    if require_diagnostic_pool and not diagnostic_works and not cleaned_diag_keys:
        raise ValueError(
            "verify_disjointness requires non-empty diagnostic_works or diagnostic_keys "
            "(pass --diagnostic-keys or include diagnostic_keys in the private splits manifest; "
            "refusing to silently skip diagnostic overlap checks)"
        )
    diagnostic_keys = cleaned_diag_keys
    if check_all_pairs:
        diag_pool_rows = list(diagnostic_works)
        existing_diag_wks = {
            str(r.get("attachment_key") or r.get("work_key") or "").strip() for r in diag_pool_rows
        }
        for dk in diagnostic_keys:
            if dk not in existing_diag_wks:
                diag_pool_rows.append({"attachment_key": dk})
        nls.verify_all_pairs_disjoint({
            "train": list(train_works),
            "val": list(val_works),
            "diagnostic": diag_pool_rows,
            "reserved_holdout": list(other_reserved_works),
        })
    existing_identities: dict[tuple[str, str], str] = {}

    def _register_pool(rows: Sequence[dict[str, Any]], pool_name: str) -> None:
        for r in rows:
            wk = str(r.get("attachment_key") or r.get("work_key") or "").strip()
            if not wk:
                raise ValueError(f"{pool_name} work row missing attachment_key/work_key")
            for ident in nls.identities(r | {"attachment_key": wk}):
                existing_identities[ident] = f"{pool_name}:{wk}"

    _register_pool(train_works, "train")
    _register_pool(val_works, "val")
    _register_pool(diagnostic_works, "diagnostic")
    _register_pool(other_reserved_works, "reserved_holdout")
    for dk in diagnostic_keys:
        existing_identities[("attachment", str(dk).strip())] = f"diagnostic:{dk}"

    collisions: list[dict[str, Any]] = []
    fresh_seen_identities: dict[tuple[str, str], str] = {}
    fresh_records_audit: list[dict[str, Any]] = []

    for row in fresh_works:
        wk = str(row.get("attachment_key") or row.get("work_key") or "").strip()
        if not wk:
            raise ValueError("Fresh work row missing attachment_key/work_key")
        row_copy = dict(row)
        actual_pdf_sha = ""
        if fresh_pdf_map is not None and wk in fresh_pdf_map:
            pdf_p = Path(fresh_pdf_map[wk])
            if not pdf_p.is_file():
                raise FileNotFoundError(f"Fresh work PDF missing for {wk}: {pdf_p}")
            actual_pdf_sha = file_sha256(pdf_p).lower()
            declared_sha = str(row.get("sha256") or "").strip().lower()
            if declared_sha and declared_sha != actual_pdf_sha:
                raise ValueError(
                    f"Fresh work {wk} PDF SHA-256 mismatch: manifest={declared_sha}, disk={actual_pdf_sha}"
                )
            row_copy["sha256"] = actual_pdf_sha

        idents = nls.identities(row_copy)
        for kind, val in sorted(idents):
            if (kind, val) in existing_identities:
                # Redact title text in collision diagnostics for privacy
                safe_val = hashlib.sha256(val.encode("utf-8")).hexdigest()[:16] if kind == "title" else val
                collisions.append({
                    "layer": kind,
                    "fresh_work_key": wk,
                    "existing_source": existing_identities[(kind, val)],
                    "identifier": safe_val,
                })
            if (kind, val) in fresh_seen_identities and fresh_seen_identities[(kind, val)] != wk:
                safe_val = hashlib.sha256(val.encode("utf-8")).hexdigest()[:16] if kind == "title" else val
                collisions.append({
                    "layer": f"intra_fresh_{kind}",
                    "fresh_work_key": wk,
                    "existing_source": f"fresh:{fresh_seen_identities[(kind, val)]}",
                    "identifier": safe_val,
                })
            fresh_seen_identities[(kind, val)] = wk

        fresh_records_audit.append({
            "work_key": wk,
            "pdf_sha256": actual_pdf_sha or str(row.get("sha256") or "").strip().lower(),
            "note_style": str(row.get("note_style") or ""),
            "layout": str(row.get("layout") or ""),
        })

    # Rendered page image PNG SHA-256 + decoded-RGB SHA-256 + dHash <= threshold collision check
    img_sha_collisions = 0
    img_rgb_sha_collisions = 0
    img_dhash_collisions = 0
    pages_checked = 0
    existing_images_compared = 0
    image_check_requested = bool(
        require_image_coverage
        or fresh_rendered_pages is not None
        or existing_image_jsonls
        or existing_image_dirs
    )
    if fresh_rendered_pages:
        existing_shas, existing_rgb_shas, existing_dhashes = _collect_existing_image_fingerprints(
            existing_image_jsonls, existing_image_dirs
        )
        existing_images_compared = max(len(existing_shas), len(existing_rgb_shas), len(existing_dhashes))
        for wk, png_paths in sorted(fresh_rendered_pages.items()):
            for png_p in png_paths:
                pages_checked += 1
                sha = file_sha256(png_p).lower()
                if sha in existing_shas:
                    img_sha_collisions += 1
                    collisions.append({
                        "layer": "page_image_sha256",
                        "fresh_work_key": wk,
                        "existing_source": existing_shas[sha],
                        "identifier": sha[:16],
                    })
                im = common.load_image_rgb(png_p)
                rsha = decoded_rgb_sha256(im)
                if rsha in existing_rgb_shas:
                    img_rgb_sha_collisions += 1
                    collisions.append({
                        "layer": "page_decoded_rgb_sha256",
                        "fresh_work_key": wk,
                        "existing_source": existing_rgb_shas[rsha],
                        "identifier": rsha[:16],
                    })
                dh = common.dhash_image(im).lower()
                cur_aspect = im.width / float(im.height) if im.height > 0 else None
                for ex_dh, ex_lbl, ex_aspect in existing_dhashes:
                    if cur_aspect is not None and ex_aspect is not None:
                        ratio = max(cur_aspect / ex_aspect, ex_aspect / cur_aspect)
                        if ratio > 1.5:
                            continue
                    if _hamming_hex(dh, ex_dh) <= dhash_threshold:
                        img_dhash_collisions += 1
                        collisions.append({
                            "layer": "page_dhash_near_dup",
                            "fresh_work_key": wk,
                            "existing_source": ex_lbl,
                            "identifier": f"{dh}:{_hamming_hex(dh, ex_dh)}",
                        })
                        break

    if collisions:
        preview = "; ".join(
            f"{c['layer']}({c['fresh_work_key']} vs {c['existing_source']} [{c['identifier']}])"
            for c in collisions[:8]
        )
        raise ValueError(f"Disjointness audit FAILED with {len(collisions)} collision(s): {preview}")

    image_verified = (pages_checked > 0 and existing_images_compared > 0)
    if require_image_coverage and not image_verified:
        raise ValueError(
            f"UNVERIFIED: pixel overlap audit has 0 coverage "
            f"(pages_image_checked={pages_checked}, existing_images_compared={existing_images_compared})"
        )
    if image_check_requested and not image_verified:
        status = "UNVERIFIED"
    else:
        status = "DISJOINT_OK"

    return {
        "status": status,
        "fresh_works_count": len(fresh_works),
        "checked_against": {
            "train_works": len(train_works),
            "val_works": len(val_works),
            "diagnostic_works": len(diagnostic_works),
            "diagnostic_keys": len(diagnostic_keys),
            "other_reserved_works": len(other_reserved_works),
            "pages_image_checked": pages_checked,
            "existing_images_compared": existing_images_compared,
            "image_verified": image_verified,
        },
        "collisions": {
            "work_key": 0,
            "pdf_sha256": 0,
            "bib_id_and_title": 0,
            "page_image_sha256": img_sha_collisions,
            "page_decoded_rgb_sha256": img_rgb_sha_collisions,
            "page_dhash_near_dup": img_dhash_collisions,
            "total": 0,
        },
        "dhash_threshold": int(dhash_threshold),
        "fresh_works": fresh_records_audit,
    }


# ---------------------------------------------------------------------------
# Deterministic Zero-Peeking Page Sampling (sample-pages)
# ---------------------------------------------------------------------------


def deterministic_page_rank(seed: str | int, work_key: str, page_index: int) -> str:
    return hashlib.sha256(f"{seed}:{work_key}:{int(page_index)}".encode("utf-8")).hexdigest()


def sample_work_pages(
    work_key: str,
    total_pages: int,
    *,
    scored_count: int,
    reserve_count: int = 16,
    note_style: str = "",
    seed: str | int = "w52-phase6c-v1",
    body_start: int | None = None,
    body_end: int | None = None,
) -> dict[str, Any]:
    """Deterministically sample `scored_count` interior body pages + `reserve_count` overflow pages."""
    if total_pages <= 0:
        raise ValueError(f"Invalid total_pages={total_pages} for {work_key}")
    if body_start is not None or body_end is not None:
        lo = max(0, int(body_start or 0))
        hi = min(total_pages, int(body_end if body_end is not None else total_pages))
    elif total_pages <= 12:
        lo, hi = 0, total_pages
    else:
        front_frac = 0.08
        back_frac = 0.72 if note_style == "backmatter_endnotes" else 0.90
        lo = min(max(2, int(round(total_pages * front_frac))), max(0, total_pages - 1))
        hi = max(lo + 1, int(round(total_pages * back_frac)))

    candidates = list(range(lo, hi))
    ranked = sorted(candidates, key=lambda p: (deterministic_page_rank(seed, work_key, p), p))
    scored = sorted(ranked[:scored_count])
    reserve = ranked[scored_count : scored_count + reserve_count]
    return {
        "work_key": work_key,
        "total_pages": int(total_pages),
        "note_style": note_style,
        "candidate_range": [lo, hi],
        "seed": str(seed),
        "scored_pages": scored,
        "reserve_pages": reserve,
    }


def sample_panel_pages(
    works: Sequence[dict[str, Any]],
    page_counts: dict[str, int],
    *,
    pages_per_note_work: int = 24,
    pages_per_control_work: int = 30,
    reserve_per_work: int = 16,
    seed: str | int = "w52-phase6c-v1",
    body_ranges: dict[str, tuple[int, int]] | None = None,
) -> dict[str, Any]:
    """Deterministically sample scored + reserve pages across an entire sealed test panel."""
    plan_works: list[dict[str, Any]] = []
    total_scored = 0
    control_work_pages = 0
    for w in sorted(works, key=lambda r: str(r.get("attachment_key") or r.get("work_key"))):
        wk = str(w.get("attachment_key") or w.get("work_key"))
        if wk not in page_counts:
            raise ValueError(f"Missing page count for work {wk}")
        ns = str(w.get("note_style") or "")
        is_ctrl = ns == "no_notes_control"
        want = int(pages_per_control_work if is_ctrl else pages_per_note_work)
        br = (body_ranges or {}).get(wk)
        entry = sample_work_pages(
            wk,
            int(page_counts[wk]),
            scored_count=want,
            reserve_count=reserve_per_work,
            note_style=ns,
            seed=seed,
            body_start=br[0] if br else None,
            body_end=br[1] if br else None,
        )
        entry["layout"] = str(w.get("layout") or "")
        entry["is_control_work"] = is_ctrl
        plan_works.append(entry)
        total_scored += len(entry["scored_pages"])
        if is_ctrl:
            control_work_pages += len(entry["scored_pages"])

    return {
        "version": 1,
        "seed": str(seed),
        "works_count": len(plan_works),
        "total_scored_pages": total_scored,
        "control_work_pages": control_work_pages,
        "works": plan_works,
    }


# ---------------------------------------------------------------------------
# External Pixel Ruler & Overlapping Band Slicing (Pure Pixels)
# ---------------------------------------------------------------------------


def draw_page_ruler_copy(
    clean_image: Image.Image,
    out_path: Path,
    *,
    x_offset: int = 0,
    y_offset: int = 0,
    border_px: int = 64,
    major_step: int = 200,
    minor_step: int = 50,
) -> Path:
    """Save an external coordinate ruler overlay copy around `clean_image` without altering source pixels.

    Ruler labels show ORIGINAL FULL-PAGE PIXEL COORDINATES (`x_offset + x`, `y_offset + y`) so
    frontier vision models can read exact full-page coordinates even on cropped horizontal bands!
    """
    w, h = clean_image.size
    canvas = Image.new("RGB", (w + 2 * border_px, h + 2 * border_px), (246, 246, 246))
    canvas.paste(clean_image.convert("RGB"), (border_px, border_px))
    draw = ImageDraw.Draw(canvas)
    font = _load_font(16)

    # Frame around exact content pixels
    draw.rectangle([border_px - 1, border_px - 1, border_px + w, border_px + h], outline=(180, 40, 40), width=2)

    # Top & bottom X rulers
    x_first = int(math.ceil(x_offset / minor_step) * minor_step)
    for gx in range(x_first, x_offset + w + 1, minor_step):
        lx = border_px + (gx - x_offset)
        is_major = gx % major_step == 0
        tlen = 16 if is_major else 8
        color = (20, 20, 20) if is_major else (120, 120, 120)
        draw.line([(lx, border_px - tlen), (lx, border_px)], fill=color, width=2 if is_major else 1)
        draw.line([(lx, border_px + h), (lx, border_px + h + tlen)], fill=color, width=2 if is_major else 1)
        if is_major:
            draw.text((lx + 2, 10), str(gx), fill=(20, 20, 20), font=font)
            draw.text((lx + 2, border_px + h + 20), str(gx), fill=(20, 20, 20), font=font)

    # Left & right Y rulers
    y_first = int(math.ceil(y_offset / minor_step) * minor_step)
    for gy in range(y_first, y_offset + h + 1, minor_step):
        ly = border_px + (gy - y_offset)
        is_major = gy % major_step == 0
        tlen = 16 if is_major else 8
        color = (20, 20, 20) if is_major else (120, 120, 120)
        draw.line([(border_px - tlen, ly), (border_px, ly)], fill=color, width=2 if is_major else 1)
        draw.line([(border_px + w, ly), (border_px + w + tlen, ly)], fill=color, width=2 if is_major else 1)
        if is_major:
            draw.text((4, ly - 8), str(gy), fill=(20, 20, 20), font=font)
            draw.text((border_px + w + 20, ly - 8), str(gy), fill=(20, 20, 20), font=font)

    out_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(out_path)
    return out_path


def plan_overlapping_bands(width: int, height: int, *, num_bands: int = 3, overlap_frac: float = 0.14) -> list[tuple[int, int, int, int]]:
    """Slice a tall 300-DPI full page into overlapping horizontal bands `[x0, y0, x1, y1]`."""
    if num_bands <= 1 or height <= 1100:
        return [(0, 0, width, height)]
    step = height / float(num_bands)
    ov = int(round(height * overlap_frac))
    bands: list[tuple[int, int, int, int]] = []
    for i in range(num_bands):
        y0 = max(0, int(round(i * step)) - (ov if i > 0 else 0))
        y1 = min(height, int(round((i + 1) * step)) + (ov if i < num_bands - 1 else 0))
        bands.append((0, y0, width, y1))
    return bands


# ---------------------------------------------------------------------------
# Pixel-Only Dual-Model (`agy` + `codex`) Annotation & Consensus
# ---------------------------------------------------------------------------


def build_page_annotation_prompt(
    ruler_image_path: Path,
    full_page_size: tuple[int, int],
    band_bounds: tuple[int, int, int, int],
    *,
    page_index: int,
    note_mode: str = "auto",
    target_page_hint: dict[int, Path] | None = None,
    use_read_file: bool = False,
) -> str:
    """Build pixel-only reference annotation prompt for `agy` or `codex` ($0 subscription)."""
    fw, fh = full_page_size
    bx0, by0, bx1, by1 = band_bounds
    open_instr = (
        f"First open and carefully inspect the image at `{ruler_image_path}` using your file reader.\n"
        if use_read_file
        else "Carefully inspect the attached page image.\n"
    )
    target_hint_txt = ""
    if target_page_hint:
        listed = ", ".join(f"page {p} (`{path}`)" for p, path in sorted(target_page_hint.items()))
        target_hint_txt = (
            f"\nIf a callout refers to an endnote on another page, inspect these destination page ruler "
            f"images to find the exact target 0-based page index and the note's FIRST LINE pixel box: {listed}.\n"
        )
    return (
        f"{open_instr}"
        f"You are creating an independent, pixel-only ground-truth exact-click benchmark for printed note references.\n"
        f"This image shows region x=[{bx0}..{bx1}], y=[{by0}..{by1}] of 0-based physical PDF page {page_index} "
        f"(full 300-DPI page size: {fw} x {fh} px). The external ruler labels give FULL-PAGE pixel coordinates.\n"
        f"Expected note style hint: {note_mode}.{target_hint_txt}\n"
        f"TASK:\n"
        f"Find EVERY printed BODY-TEXT note reference marker (superscript number like 1..999 or footnote symbol *, †, ‡, §) "
        f"visible inside this body text region that points to a real footnote or endnote.\n"
        f"STRICT EXCLUSIONS (DO NOT include):\n"
        f"- Footnote/endnote definition labels at the bottom of the page or inside note blocks\n"
        f"- Running page numbers, chapter/section numbers, years/dates, statistics, table data values, equations, parenthetical citations like (36), or numbered list items\n"
        f"For each genuine body-text note callout visible inside x=[{bx0}..{bx1}], y=[{by0}..{by1}], return:\n"
        f"- `label`: exact normalized marker string (digits or one of *, †, ‡, §)\n"
        f"- `glyph_bbox_px`: tight [x0, y0, x1, y1] in FULL-PAGE pixel coordinates around ONLY the printed marker glyph ink\n"
        f"- `target`: integer 0-based physical PDF page index where the note text begins (`{page_index}` for same-page footnotes; or exact destination page index for endnotes; or `null` if destination page image is not shown here)\n"
        f"- `note_first_line_bbox_px`: tight [x0, y0, x1, y1] in FULL-PAGE pixel coordinates on the `target` page covering the ENTIRE FIRST LINE of that note (from its leading marker through the end of the first line), or `null` if `target` is not shown here.\n"
        f"If there are NO genuine body-text note callout markers in this region, return `[]`.\n"
        f"Output ONLY a valid JSON array (no prose, no explanation)."
    )


def parse_annotation_reply(
    raw_text: str,
    full_page_size: tuple[int, int],
    *,
    default_target: int | None = None,
    target_page_sizes: dict[int, tuple[int, int]] | None = None,
) -> tuple[list[dict[str, Any]], bool, str | None]:
    """Parse & validate a model's JSON array of `{label, glyph_bbox_px, target, note_first_line_bbox_px}`."""
    text = (raw_text or "").strip()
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

    fw, fh = full_page_size
    out: list[dict[str, Any]] = []
    errors: list[str] = []

    def _clean_box(raw_box: Any, lim_w: int, lim_h: int) -> list[float] | None:
        if not isinstance(raw_box, (list, tuple)) or len(raw_box) != 4:
            return None
        try:
            vals = [float(v) for v in raw_box]
        except (TypeError, ValueError):
            return None
        if not all(math.isfinite(v) for v in vals):
            return None
        x0, x1 = sorted((vals[0], vals[2]))
        y0, y1 = sorted((vals[1], vals[3]))
        x0 = max(0.0, min(float(lim_w), x0))
        x1 = max(0.0, min(float(lim_w), x1))
        y0 = max(0.0, min(float(lim_h), y0))
        y1 = max(0.0, min(float(lim_h), y1))
        if x1 <= x0 or y1 <= y0:
            return None
        return [round(x0, 2), round(y0, 2), round(x1, 2), round(y1, 2)]

    for idx, item in enumerate(parsed):
        if not isinstance(item, dict):
            errors.append(f"item[{idx}]_not_dict")
            continue
        lbl = common.normalize_label(str(item.get("label", "")))
        if not lbl:
            errors.append(f"item[{idx}]_invalid_label:{item.get('label')!r}")
            continue
        gbox = _clean_box(item.get("glyph_bbox_px") or item.get("bbox_2d"), fw, fh)
        if gbox is None:
            errors.append(f"item[{idx}]_invalid_glyph_bbox")
            continue
        raw_target = item.get("target")
        target = default_target if raw_target is None else int(raw_target)
        raw_nbox = item.get("note_first_line_bbox_px") or item.get("note_bbox_px")
        nbox: list[float] | None = None
        if raw_nbox is not None:
            tw, th = (target_page_sizes or {}).get(target, full_page_size) if target is not None else full_page_size
            nbox = _clean_box(raw_nbox, tw, th)
            if nbox is None:
                errors.append(f"item[{idx}]_invalid_note_bbox")
                continue
        out.append({
            "label": lbl,
            "glyph_bbox_px": gbox,
            "target": target,
            "note_first_line_bbox_px": nbox,
        })

    if errors:
        return [], False, "; ".join(errors)
    return out, True, None


def run_annotator_agy(
    ruler_png: Path,
    full_page_size: tuple[int, int],
    band_bounds: tuple[int, int, int, int],
    *,
    page_index: int,
    note_mode: str = "auto",
    target_page_hint: dict[int, Path] | None = None,
    target_page_sizes: dict[int, tuple[int, int]] | None = None,
    model: str = DEFAULT_AGY_MODEL,
    agy_bin: str = AGY_BIN,
    timeout_s: int = 180,
    retries: int = 2,
) -> dict[str, Any]:
    """Run Gemini pixel annotator via Antigravity CLI (`agy -p=...`, `$0` subscription)."""
    rpath = ruler_png.resolve()
    prompt = build_page_annotation_prompt(
        rpath,
        full_page_size,
        band_bounds,
        page_index=page_index,
        note_mode=note_mode,
        target_page_hint=target_page_hint,
        use_read_file=True,
    )
    add_dirs = {str(rpath.parent)}
    for tp in (target_page_hint or {}).values():
        add_dirs.add(str(Path(tp).resolve().parent))
    cmd = [agy_bin, "--model", model]
    for d in sorted(add_dirs):
        cmd.extend(["--add-dir", d])
    cmd.extend(["--output-format", "text", "--disable-slash-commands", f"-p={prompt}"])
    env = _subscription_env()
    t0 = time.monotonic()
    last_err = ""
    for attempt in range(max(1, int(retries) + 1)):
        try:
            proc = subprocess.run(cmd, cwd=str(rpath.parent), env=env, capture_output=True, text=True, timeout=timeout_s)
            raw = (proc.stdout or "").strip()
            if proc.returncode != 0 or not raw:
                last_err = f"agy exit={proc.returncode}: {(proc.stderr or proc.stdout or '')[-300:]}"
                if attempt < retries:
                    time.sleep(2 * (attempt + 1))
                    continue
                break
            refs, ok, err = parse_annotation_reply(
                raw, full_page_size, target_page_sizes=target_page_sizes
            )
            if ok:
                return {
                    "teacher": "agy",
                    "model": model,
                    "ok": True,
                    "items": refs,
                    "raw_text": raw,
                    "error": None,
                    "latency_s": round(time.monotonic() - t0, 3),
                }
            last_err = str(err)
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
        "items": [],
        "raw_text": "",
        "error": last_err,
        "latency_s": round(time.monotonic() - t0, 3),
    }


def run_annotator_claude(
    ruler_png: Path,
    full_page_size: tuple[int, int],
    band_bounds: tuple[int, int, int, int],
    *,
    page_index: int,
    note_mode: str = "auto",
    target_page_hint: dict[int, Path] | None = None,
    target_page_sizes: dict[int, tuple[int, int]] | None = None,
    model: str = DEFAULT_CLAUDE_MODEL,
    claude_bin: str = CLAUDE_BIN,
    timeout_s: int = 300,
    retries: int = 2,
) -> dict[str, Any]:
    """Run a Claude pixel annotator via `claude -p` on the owner's subscription ($0; API keys stripped).

    W52.proc-note-link-def-and-router (owner, 2026-12-10): the fresh-book reference drafter outside the
    Gemini and GPT teacher families. It sees only the page rulers it is given, never a teacher reference or a
    matcher/VLM output, and may only read files.
    """
    rpath = ruler_png.resolve()
    prompt = build_page_annotation_prompt(
        rpath, full_page_size, band_bounds, page_index=page_index, note_mode=note_mode,
        target_page_hint=target_page_hint, use_read_file=True,
    )
    add_dirs = {str(rpath.parent)} | {str(Path(tp).resolve().parent) for tp in (target_page_hint or {}).values()}
    cmd = [claude_bin, "-p", "--model", model, "--output-format", "text", "--restricted",
           "--strict-mcp-config", "--no-session-persistence", "--tools", "Read", "--allowedTools", "Read"]
    for d in sorted(add_dirs):
        cmd.extend(["--add-dir", d])
    env = _subscription_env()
    t0 = time.monotonic()
    last_err = ""
    for attempt in range(max(1, int(retries) + 1)):
        try:
            proc = subprocess.run(cmd, input=prompt, cwd=str(rpath.parent), env=env, capture_output=True,
                                  text=True, timeout=timeout_s)
            raw = (proc.stdout or "").strip()
            if proc.returncode != 0 or not raw:
                last_err = f"claude exit={proc.returncode}: {(proc.stderr or proc.stdout or '')[-300:]}"
            else:
                refs, ok, err = parse_annotation_reply(raw, full_page_size, target_page_sizes=target_page_sizes)
                if ok:
                    return {"teacher": "claude", "model": model, "ok": True, "items": refs, "raw_text": raw,
                            "error": None, "latency_s": round(time.monotonic() - t0, 3)}
                last_err = str(err)
        except Exception as exc:  # noqa: BLE001 - recorded, retried, then reported as a failed band
            last_err = f"exception:{exc}"
        if attempt < retries:
            time.sleep(2 * (attempt + 1))
    return {"teacher": "claude", "model": model, "ok": False, "items": [], "raw_text": "", "error": last_err,
            "latency_s": round(time.monotonic() - t0, 3)}


def run_annotator_codex(
    ruler_png: Path,
    full_page_size: tuple[int, int],
    band_bounds: tuple[int, int, int, int],
    *,
    page_index: int,
    note_mode: str = "auto",
    target_page_hint: dict[int, Path] | None = None,
    target_page_sizes: dict[int, tuple[int, int]] | None = None,
    model: str = DEFAULT_CODEX_MODEL,
    codex_bin: str = CODEX_BIN,
    timeout_s: int = 180,
    retries: int = 2,
) -> dict[str, Any]:
    """Run Codex pixel annotator via `codex exec -i ...` (`$0` subscription, API keys stripped)."""
    rpath = ruler_png.resolve()
    prompt = build_page_annotation_prompt(
        rpath,
        full_page_size,
        band_bounds,
        page_index=page_index,
        note_mode=note_mode,
        target_page_hint=target_page_hint,
        use_read_file=False,
    )
    env = _subscription_env()
    t0 = time.monotonic()
    last_err = ""
    for attempt in range(max(1, int(retries) + 1)):
        try:
            with tempfile.TemporaryDirectory(prefix="fresh-ref-codex-") as tmp_s:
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
                ]
                for _tp_idx, tp_path in sorted((target_page_hint or {}).items()):
                    cmd.extend(["-i", str(Path(tp_path).resolve())])
                cmd.extend(["-o", str(out_txt), "-"])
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
                    break
                refs, ok, err = parse_annotation_reply(
                    raw, full_page_size, target_page_sizes=target_page_sizes
                )
                if ok:
                    return {
                        "teacher": "codex",
                        "model": model,
                        "ok": True,
                        "items": refs,
                        "raw_text": raw,
                        "error": None,
                        "latency_s": round(time.monotonic() - t0, 3),
                    }
                last_err = str(err)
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
        "items": [],
        "raw_text": "",
        "error": last_err,
        "latency_s": round(time.monotonic() - t0, 3),
    }


def merge_band_annotations(
    band_results: Sequence[Sequence[dict[str, Any]]],
    *,
    dedup_center_px: float = 20.0,
) -> list[dict[str, Any]]:
    """Merge detections across overlapping horizontal bands from a single teacher, deduplicating overlaps."""
    merged: list[dict[str, Any]] = []
    for items in band_results:
        for item in items:
            gx0, gy0, gx1, gy1 = item["glyph_bbox_px"]
            gcx, gcy = 0.5 * (gx0 + gx1), 0.5 * (gy0 + gy1)
            dup_idx = None
            for idx, prev in enumerate(merged):
                if prev["label"] != item["label"]:
                    continue
                px0, py0, px1, py1 = prev["glyph_bbox_px"]
                if math.hypot(gcx - 0.5 * (px0 + px1), gcy - 0.5 * (py0 + py1)) <= dedup_center_px:
                    dup_idx = idx
                    break
            if dup_idx is None:
                merged.append(dict(item))
            else:
                # Prefer the detection that carries an explicit target + note first-line bbox
                prev = merged[dup_idx]
                if prev.get("note_first_line_bbox_px") is None and item.get("note_first_line_bbox_px") is not None:
                    merged[dup_idx] = dict(item)
    return merged


def _max_bipartite_match(adj: list[list[int]]) -> dict[int, int]:
    """Return mapping `right_idx -> left_idx` of maximum cardinality 1-to-1 matching."""
    owner: dict[int, int] = {}

    def _assign(i: int, visited: set[int]) -> bool:
        for j in adj[i]:
            if j in visited:
                continue
            visited.add(j)
            if j not in owner or _assign(owner[j], visited):
                owner[j] = i
                return True
        return False

    for i in range(len(adj)):
        _assign(i, set())
    return owner


def reconcile_page_references(
    page_index: int,
    agy_items: Sequence[dict[str, Any]],
    codex_items: Sequence[dict[str, Any]],
    *,
    source_gray: Image.Image,
    target_grays: dict[int, Image.Image],
    pdf_pages: Sequence[dict[str, Any]],
    dpi: float = float(DEFAULT_DPI),
    glyph_center_tol_px: float = 20.0,
    note_across_tol_pt: float = 10.0,
    note_along_tol_pt: float = 5.0,
) -> dict[str, Any]:
    """Apply strict dual-model (`agy` + `codex`) consensus + Otsu ink snapping + PDF projection.

    Returns `{status, reason, references, agy_count, codex_count}` where `status` is one of:
    - `"agreed_control"`: both models unanimously returned `[]`
    - `"agreed"`: both models matched 1-to-1 on EVERY reference (count, normalized label, Otsu-snapped
      glyph center within `glyph_center_tol_px`, exact target page, and note destination anchor within
      `note_across_tol_pt x note_along_tol_pt` in PDF space)
    - `"needs_adjudication"`: ANY disagreement, missing target/note, or ink/geometry validation failure
      (NEVER accepts single-model or unverified boxes!).
    """
    src_geom = pdf_pages[page_index]
    src_bounds = src_geom["bounds"]
    src_rot = int(src_geom["rotation"])
    src_size = source_gray.size

    if not agy_items and not codex_items:
        return {
            "status": "agreed_control",
            "reason": "unanimous_empty",
            "references": [],
            "agy_count": 0,
            "codex_count": 0,
        }

    if len(agy_items) != len(codex_items):
        return {
            "status": "needs_adjudication",
            "reason": f"count_mismatch:agy={len(agy_items)},codex={len(codex_items)}",
            "references": [],
            "agy_count": len(agy_items),
            "codex_count": len(codex_items),
        }

    def _prepare(items: Sequence[dict[str, Any]], tag: str) -> tuple[list[dict[str, Any]] | None, str | None]:
        prepared: list[dict[str, Any]] = []
        for idx, it in enumerate(items):
            lbl = common.normalize_label(str(it.get("label", "")))
            if not lbl:
                return None, f"{tag}[{idx}]_invalid_label"
            t_page = it.get("target")
            if t_page is None or not (0 <= int(t_page) < len(pdf_pages)):
                return None, f"{tag}[{idx}]_missing_or_invalid_target:{t_page!r}"
            t_page = int(t_page)
            if t_page not in target_grays:
                return None, f"{tag}[{idx}]_missing_target_image:{t_page}"
            n_raw = it.get("note_first_line_bbox_px")
            if not n_raw:
                return None, f"{tag}[{idx}]_missing_note_bbox"

            tight_g, g_reason = tighten_glyph_box_px(it["glyph_bbox_px"], source_gray, dpi=dpi)
            if tight_g is None:
                return None, f"{tag}[{idx}]_glyph_ink_rejected:{g_reason}"
            g_pdf = assert_roundtrip_geometry(tight_g, src_size, src_bounds, src_rot)
            if exact_replay.intersection(g_pdf, src_bounds) != g_pdf:
                return None, f"{tag}[{idx}]_glyph_outside_cropbox"
            gw_pt, gh_pt = pdf_box_reading_dims_pt(g_pdf, src_rot)
            if gw_pt > MAX_GLYPH_W_PT + 1e-6 or gh_pt > MAX_GLYPH_H_PT + 1e-6:
                return None, f"{tag}[{idx}]_glyph_oversized:{gw_pt:.2f}x{gh_pt:.2f}pt"

            t_gray = target_grays[t_page]
            t_geom = pdf_pages[t_page]
            tight_n, n_reason = verify_note_first_line_ink_box(n_raw, t_gray, dpi=dpi)
            if tight_n is None:
                return None, f"{tag}[{idx}]_note_ink_rejected:{n_reason}"
            n_pdf = assert_roundtrip_geometry(tight_n, t_gray.size, t_geom["bounds"], int(t_geom["rotation"]))
            if not exact_replay.has_area(n_pdf) or not exact_replay.touches(n_pdf, t_geom["bounds"]):
                return None, f"{tag}[{idx}]_note_outside_target_bounds"

            dest_pt = exact_replay.destination(n_pdf, t_geom)
            prepared.append({
                "label": lbl,
                "target": t_page,
                "glyph_px": tight_g,
                "glyph_reason": g_reason,
                "glyph_pdf": g_pdf,
                "note_px": tight_n,
                "note_pdf": n_pdf,
                "dest_pt": dest_pt,
            })
        return prepared, None

    prep_a, err_a = _prepare(agy_items, "agy")
    if prep_a is None:
        return {
            "status": "needs_adjudication",
            "reason": str(err_a),
            "references": [],
            "agy_count": len(agy_items),
            "codex_count": len(codex_items),
        }
    prep_b, err_b = _prepare(codex_items, "codex")
    if prep_b is None:
        return {
            "status": "needs_adjudication",
            "reason": str(err_b),
            "references": [],
            "agy_count": len(agy_items),
            "codex_count": len(codex_items),
        }

    # Build 1-to-1 compatibility graph across (label, snapped glyph center, target page, note destination anchor)
    adj: list[list[int]] = []
    for a in prep_a:
        acx = 0.5 * (a["glyph_px"][0] + a["glyph_px"][2])
        acy = 0.5 * (a["glyph_px"][1] + a["glyph_px"][3])
        row_edges: list[int] = []
        for j, b in enumerate(prep_b):
            if a["label"] != b["label"] or a["target"] != b["target"]:
                continue
            bcx = 0.5 * (b["glyph_px"][0] + b["glyph_px"][2])
            bcy = 0.5 * (b["glyph_px"][1] + b["glyph_px"][3])
            if math.hypot(acx - bcx, acy - bcy) > glyph_center_tol_px:
                continue
            t_rot = int(pdf_pages[a["target"]]["rotation"])
            dx = abs(a["dest_pt"][0] - b["dest_pt"][0])
            dy = abs(a["dest_pt"][1] - b["dest_pt"][1])
            across, along = (dy, dx) if t_rot in (90, 270) else (dx, dy)
            if across > note_across_tol_pt or along > note_along_tol_pt:
                continue
            row_edges.append(j)
        adj.append(row_edges)

    matched = _max_bipartite_match(adj)
    if len(matched) != len(prep_a):
        return {
            "status": "needs_adjudication",
            "reason": f"bipartite_mismatch:matched={len(matched)}/{len(prep_a)}",
            "references": [],
            "agy_count": len(agy_items),
            "codex_count": len(codex_items),
        }

    # Fuse each agreed pair: prefer direct (non-recovered) tighter ink box when one recovered slightly wider
    refs_out: list[dict[str, Any]] = []
    for j, i in sorted(matched.items(), key=lambda kv: (prep_a[kv[1]]["glyph_px"][1], prep_a[kv[1]]["glyph_px"][0])):
        a, b = prep_a[i], prep_b[j]
        a_rec = str(a.get("glyph_reason", "")).startswith("recovered:")
        b_rec = str(b.get("glyph_reason", "")).startswith("recovered:")
        if a_rec != b_rec:
            fused_g = b["glyph_px"] if a_rec else a["glyph_px"]
        else:
            avg_g = [0.5 * (a["glyph_px"][k] + b["glyph_px"][k]) for k in range(4)]
            fused_g, _ = tighten_glyph_box_px(avg_g, source_gray, dpi=dpi)
            if fused_g is None:
                fused_g = a["glyph_px"]
        fused_g_pdf = assert_roundtrip_geometry(fused_g, src_size, src_bounds, src_rot)

        t_page = a["target"]
        t_gray = target_grays[t_page]
        t_geom = pdf_pages[t_page]
        avg_n = [0.5 * (a["note_px"][k] + b["note_px"][k]) for k in range(4)]
        fused_n, _ = verify_note_first_line_ink_box(avg_n, t_gray, dpi=dpi)
        if fused_n is None:
            fused_n = a["note_px"]
        fused_n_pdf = assert_roundtrip_geometry(fused_n, t_gray.size, t_geom["bounds"], int(t_geom["rotation"]))

        refs_out.append({
            "page": int(page_index),
            "label": a["label"],
            "glyph": [round(float(v), 4) for v in fused_g_pdf],
            "target": int(t_page),
            "note": [round(float(v), 4) for v in fused_n_pdf],
            "_glyph_px": fused_g,
            "_note_px": fused_n,
            "_provenance": "dual_model_agreed",
        })

    return {
        "status": "agreed",
        "reason": "dual_model_1to1_consensus",
        "references": refs_out,
        "agy_count": len(agy_items),
        "codex_count": len(codex_items),
    }


def _load_or_run_cached(cache_file: Path, runner: Callable[[], dict[str, Any]]) -> dict[str, Any]:
    if cache_file.is_file():
        cached = json.loads(cache_file.read_text(encoding="utf-8"))
        if cached.get("ok"):
            return cached
    res = runner()
    if res.get("ok"):
        write_json_atomic(cache_file, res)
    return res


def annotate_book_pages(
    pdf_path: Path,
    work_key: str,
    scored_pages: Sequence[int],
    out_dir: Path,
    *,
    note_mode: str = "auto",
    target_pages_by_source: dict[int, Sequence[int]] | None = None,
    adjudications_path: Path | None = None,
    dpi: int = DEFAULT_DPI,
    num_bands: int = 3,
    workers: int = 4,
    agy_model: str = DEFAULT_AGY_MODEL,
    codex_model: str = DEFAULT_CODEX_MODEL,
    page_renderer: Callable[[Path, int, Path, int], Path] | None = None,
    agy_runner: Callable[..., dict[str, Any]] | None = None,
    codex_runner: Callable[..., dict[str, Any]] | None = None,
    pdf_geometries: Sequence[dict[str, Any]] | None = None,
    cache_names: tuple[str, str] = ("agy", "codex"),
) -> dict[str, Any]:
    """Render scored pages (+ optional destination pages) at 300 DPI and run dual-model pixel annotation."""
    out_dir.mkdir(parents=True, exist_ok=True)
    pages_dir = out_dir / "pages"
    rulers_dir = out_dir / "rulers"
    cache_agy_dir = out_dir / "teacher_cache" / cache_names[0]
    cache_codex_dir = out_dir / "teacher_cache" / cache_names[1]
    for d in (pages_dir, rulers_dir, cache_agy_dir, cache_codex_dir):
        d.mkdir(parents=True, exist_ok=True)

    geoms = list(pdf_geometries) if pdf_geometries is not None else load_pdf_geometries(pdf_path)
    render_fn = page_renderer or (lambda pdf, p, dst, d: render_pdf_page_png(pdf, p, dst, dpi=d))
    run_agy = agy_runner or run_annotator_agy
    run_codex = codex_runner or run_annotator_codex

    # Load optional explicit human visual adjudications
    adjudications: dict[int, dict[str, Any]] = {}
    if adjudications_path is not None and adjudications_path.is_file():
        adj_doc = json.loads(adjudications_path.read_text(encoding="utf-8"))
        for entry in adj_doc.get("pages", adj_doc if isinstance(adj_doc, list) else []):
            adjudications[int(entry["page"])] = entry

    # Pre-render all needed physical pages (scored + any explicit destination hint pages)
    needed_pages = set(int(p) for p in scored_pages)
    for tlist in (target_pages_by_source or {}).values():
        needed_pages.update(int(p) for p in tlist)
    for adj_entry in adjudications.values():
        for r in adj_entry.get("references", []):
            needed_pages.add(int(r["target"]))

    page_pngs: dict[int, Path] = {}
    page_sizes: dict[int, tuple[int, int]] = {}
    for p in sorted(needed_pages):
        if not (0 <= p < len(geoms)):
            raise ValueError(f"Page {p} out of range for {work_key} (total={len(geoms)})")
        dst = pages_dir / f"{work_key}_p{p:04d}.png"
        if not dst.is_file():
            render_fn(pdf_path, p, dst, dpi)
        page_pngs[p] = dst
        with Image.open(dst) as im:
            page_sizes[p] = im.size

    # Pre-render full-page ruler copies for any explicit destination hint pages
    target_ruler_paths: dict[int, Path] = {}
    all_target_hints = {int(tp) for tlist in (target_pages_by_source or {}).values() for tp in tlist}
    for tp in sorted(all_target_hints):
        tr = rulers_dir / f"{work_key}_p{tp:04d}_target_ruler.png"
        if not tr.is_file():
            draw_page_ruler_copy(common.load_image_rgb(page_pngs[tp]), tr)
        target_ruler_paths[tp] = tr

    def _annotate_one_page(p_idx: int) -> dict[str, Any]:
        clean_img = common.load_image_rgb(page_pngs[p_idx])
        gray_src = clean_img.convert("L")
        fw, fh = clean_img.size

        # Check if explicit human visual adjudication overrides this page
        if p_idx in adjudications:
            adj = adjudications[p_idx]
            decision = str(adj.get("decision", "")).strip().lower()
            if decision == "exclude_page":
                return {"page": p_idx, "status": "excluded_by_adjudication", "reason": adj.get("reviewer_note", ""), "references": []}
            if decision == "control":
                return {"page": p_idx, "status": "adjudicated_control", "reason": adj.get("reviewer_note", ""), "references": []}
            if decision == "accept":
                refs_adj: list[dict[str, Any]] = []
                for item in adj.get("references", []):
                    lbl = common.normalize_label(str(item["label"]))
                    if not lbl:
                        raise ValueError(f"Invalid adjudicated label on page {p_idx}: {item!r}")
                    tight_g, gr = tighten_glyph_box_px(item["glyph_bbox_px"], gray_src, dpi=float(dpi))
                    if tight_g is None:
                        raise ValueError(f"Adjudicated glyph failed Otsu ink check on page {p_idx}: {gr}")
                    g_pdf = assert_roundtrip_geometry(tight_g, (fw, fh), geoms[p_idx]["bounds"], geoms[p_idx]["rotation"])
                    t_p = int(item["target"])
                    t_gray = common.load_image_rgb(page_pngs[t_p]).convert("L")
                    tight_n, nr = verify_note_first_line_ink_box(item["note_first_line_bbox_px"], t_gray, dpi=float(dpi))
                    if tight_n is None:
                        raise ValueError(f"Adjudicated note failed ink check on page {p_idx}->{t_p}: {nr}")
                    n_pdf = assert_roundtrip_geometry(tight_n, t_gray.size, geoms[t_p]["bounds"], geoms[t_p]["rotation"])
                    refs_adj.append({
                        "page": p_idx,
                        "label": lbl,
                        "glyph": [round(float(v), 4) for v in g_pdf],
                        "target": t_p,
                        "note": [round(float(v), 4) for v in n_pdf],
                        "_glyph_px": tight_g,
                        "_note_px": tight_n,
                        "_provenance": "visual_adjudicated",
                    })
                return {"page": p_idx, "status": "adjudicated_accepted", "reason": adj.get("reviewer_note", ""), "references": refs_adj}
            raise ValueError(f"Unknown adjudication decision on page {p_idx}: {decision!r}")

        bands = plan_overlapping_bands(fw, fh, num_bands=num_bands)
        hint_pages = list((target_pages_by_source or {}).get(p_idx, ()))
        t_hint_map = {tp: target_ruler_paths[tp] for tp in hint_pages}
        t_size_map = {tp: page_sizes[tp] for tp in [p_idx, *hint_pages]}

        # For multi-band same-page/auto footnotes, pre-render the bottom 45% footer ruler once
        # so upper bands can simultaneously read exact same-page footnote first-line coordinates!
        footer_ruler_png: Path | None = None
        if len(bands) > 1 and note_mode != "backmatter_endnotes" and p_idx not in t_hint_map:
            fy0 = int(round(fh * 0.55))
            footer_ruler_png = rulers_dir / f"{work_key}_p{p_idx:04d}_footer_ruler.png"
            if not footer_ruler_png.is_file():
                draw_page_ruler_copy(clean_img.crop((0, fy0, fw, fh)), footer_ruler_png, x_offset=0, y_offset=fy0)

        agy_bands: list[list[dict[str, Any]]] = []
        codex_bands: list[list[dict[str, Any]]] = []
        for b_idx, b_bounds in enumerate(bands):
            bx0, by0, bx1, by1 = b_bounds
            band_png = rulers_dir / f"{work_key}_p{p_idx:04d}_b{b_idx}_ruler.png"
            if not band_png.is_file():
                crop = clean_img.crop((bx0, by0, bx1, by1))
                draw_page_ruler_copy(crop, band_png, x_offset=bx0, y_offset=by0)
            band_hints = dict(t_hint_map)
            if footer_ruler_png is not None and b_idx < len(bands) - 1:
                band_hints[p_idx] = footer_ruler_png
            cache_key = f"{work_key}_p{p_idx:04d}_b{b_idx}.json"
            res_a = _load_or_run_cached(
                cache_agy_dir / cache_key,
                lambda bp=band_png, bb=b_bounds, bh=band_hints: run_agy(
                    bp, (fw, fh), bb, page_index=p_idx, note_mode=note_mode,
                    target_page_hint=bh or None, target_page_sizes=t_size_map, model=agy_model,
                ),
            )
            res_b = _load_or_run_cached(
                cache_codex_dir / cache_key,
                lambda bp=band_png, bb=b_bounds, bh=band_hints: run_codex(
                    bp, (fw, fh), bb, page_index=p_idx, note_mode=note_mode,
                    target_page_hint=bh or None, target_page_sizes=t_size_map, model=codex_model,
                ),
            )
            if not res_a.get("ok") or not res_b.get("ok"):
                return {
                    "page": p_idx,
                    "status": "needs_adjudication",
                    "reason": f"teacher_error:agy={res_a.get('error')},codex={res_b.get('error')}",
                    "references": [],
                    "agy_raw": agy_bands,
                    "codex_raw": codex_bands,
                }
            agy_bands.append(res_a.get("items", []))
            codex_bands.append(res_b.get("items", []))

        agy_merged = merge_band_annotations(agy_bands)
        codex_merged = merge_band_annotations(codex_bands)
        target_grays = {p_idx: gray_src}
        for it in (*agy_merged, *codex_merged):
            tp = it.get("target")
            if tp is not None and 0 <= int(tp) < len(geoms) and int(tp) not in target_grays:
                tp = int(tp)
                if tp not in page_pngs:
                    dst = pages_dir / f"{work_key}_p{tp:04d}.png"
                    if not dst.is_file():
                        render_fn(pdf_path, tp, dst, dpi)
                    page_pngs[tp] = dst
                target_grays[tp] = common.load_image_rgb(page_pngs[tp]).convert("L")

        rec = reconcile_page_references(
            p_idx,
            agy_merged,
            codex_merged,
            source_gray=gray_src,
            target_grays=target_grays,
            pdf_pages=geoms,
            dpi=float(dpi),
        )
        rec["page"] = p_idx
        if rec["status"] == "needs_adjudication":
            rec["agy_proposals"] = agy_merged
            rec["codex_proposals"] = codex_merged
        return rec

    page_results: list[dict[str, Any]] = []
    if workers <= 1:
        for p in sorted(set(int(x) for x in scored_pages)):
            page_results.append(_annotate_one_page(p))
    else:
        with ThreadPoolExecutor(max_workers=int(workers)) as pool:
            futs = {pool.submit(_annotate_one_page, p): p for p in sorted(set(int(x) for x in scored_pages))}
            for fut in as_completed(futs):
                page_results.append(fut.result())
        page_results.sort(key=lambda r: int(r["page"]))

    agreed_pages = [r["page"] for r in page_results if r["status"] in ("agreed", "agreed_control", "adjudicated_accepted", "adjudicated_control")]
    disagreed = [r for r in page_results if r["status"] == "needs_adjudication"]
    all_refs = [ref for r in page_results if r["status"] in ("agreed", "adjudicated_accepted") for ref in r["references"]]

    write_jsonl_atomic(out_dir / "page_results.jsonl", page_results)
    write_jsonl_atomic(out_dir / "disagreements.jsonl", disagreed)

    draft = {
        "work_key": work_key,
        "scored_pages": sorted(agreed_pages),
        "pending_adjudication_pages": sorted(r["page"] for r in disagreed),
        "references": all_refs,
        "status_counts": dict(Counter(r["status"] for r in page_results)),
    }
    write_json_atomic(out_dir / "draft_annotations.json", draft)
    return draft


# ---------------------------------------------------------------------------
# Visual Audit Contact Sheets (render-audit-sheets)
# ---------------------------------------------------------------------------


def render_reference_audit_sheets(
    references: Sequence[dict[str, Any]],
    scored_pages: Sequence[int],
    pages_dir: Path,
    work_key: str,
    pdf_geometries: Sequence[dict[str, Any]],
    out_dir: Path,
    *,
    max_per_sheet: int = 8,
    disagreements: Sequence[dict[str, Any]] = (),
) -> dict[str, list[Path]]:
    """Render visual audit contact sheets for 100% of references, control pages, and disagreements.

    For every reference, renders a side-by-side tile:
    - Left: 3x zoomed clean source crop around `glyph` with a RED box.
    - Right: clean destination crop around `note` first line with a GREEN box + CYAN crosshair at
      exact `note_link_exact_replay.destination(note, target_page)`.
    """
    out_dir.mkdir(parents=True, exist_ok=True)
    font_hdr = _load_font(15)
    font_lbl = _load_font(13)

    img_cache: dict[int, Image.Image] = {}

    def _get_page(p: int) -> Image.Image:
        if p not in img_cache:
            png = pages_dir / f"{work_key}_p{p:04d}.png"
            img_cache[p] = common.load_image_rgb(png)
        return img_cache[p]

    ref_sheets: list[Path] = []
    tile_w = 1360
    left_w = 480
    right_w = tile_w - left_w - 20
    body_h = 220
    hdr_h = 28
    tile_h = hdr_h + body_h + 12

    for s_idx in range(0, len(references), max_per_sheet):
        chunk = references[s_idx : s_idx + max_per_sheet]
        sheet = Image.new("RGB", (tile_w + 24, len(chunk) * tile_h + 24), (242, 244, 248))
        sdraw = ImageDraw.Draw(sheet)

        for r_i, ref in enumerate(chunk):
            ty = 12 + r_i * tile_h
            tx = 12
            src_p = int(ref["page"])
            tgt_p = int(ref["target"])
            src_im = _get_page(src_p)
            tgt_im = _get_page(tgt_p)

            g_px = pdf_to_pixel_box(ref["glyph"], src_im.size, pdf_geometries[src_p]["bounds"], pdf_geometries[src_p]["rotation"])
            n_px = pdf_to_pixel_box(ref["note"], tgt_im.size, pdf_geometries[tgt_p]["bounds"], pdf_geometries[tgt_p]["rotation"])
            gw_pt, gh_pt = pdf_box_reading_dims_pt(ref["glyph"], pdf_geometries[src_p]["rotation"])
            dest_pdf = exact_replay.destination(ref["note"], pdf_geometries[tgt_p])
            dest_px = pdf_point_to_pixel(dest_pdf, tgt_im.size, pdf_geometries[tgt_p]["bounds"], pdf_geometries[tgt_p]["rotation"])

            # Tile frame + header
            sdraw.rectangle([tx, ty, tx + tile_w, ty + tile_h - 6], fill=(255, 255, 255), outline=(180, 188, 200), width=1)
            sdraw.rectangle([tx, ty, tx + tile_w, ty + hdr_h], fill=(230, 238, 248))
            hdr = (
                f"#{s_idx + r_i + 1:03d} | {work_key} p{src_p} -> p{tgt_p} | "
                f"label='{ref['label']}' | glyph={gw_pt:.1f}x{gh_pt:.1f}pt | "
                f"prov={ref.get('_provenance', 'frozen')}"
            )
            sdraw.text((tx + 8, ty + 5), hdr, fill=(20, 30, 50), font=font_hdr)

            # Left panel: 3x zoomed source crop around glyph with RED box
            gcx = 0.5 * (g_px[0] + g_px[2])
            gcy = 0.5 * (g_px[1] + g_px[3])
            crop_hw = left_w / 6.0  # 3x zoom -> width in src px = left_w / 3
            crop_hh = body_h / 6.0
            sx0 = max(0, int(round(gcx - crop_hw)))
            sy0 = max(0, int(round(gcy - crop_hh)))
            sx1 = min(src_im.width, max(sx0 + 16, int(round(gcx + crop_hw))))
            sy1 = min(src_im.height, max(sy0 + 16, int(round(gcy + crop_hh))))
            sub_g = src_im.crop((sx0, sy0, sx1, sy1))
            scale_g = min(left_w / max(1, sub_g.width), body_h / max(1, sub_g.height))
            zoom_g = sub_g.resize((max(1, int(round(sub_g.width * scale_g))), max(1, int(round(sub_g.height * scale_g)))), Image.Resampling.NEAREST)
            gdraw = ImageDraw.Draw(zoom_g)
            rg = [
                (g_px[0] - sx0) * scale_g,
                (g_px[1] - sy0) * scale_g,
                (g_px[2] - sx0) * scale_g,
                (g_px[3] - sy0) * scale_g,
            ]
            gdraw.rectangle(rg, outline=(220, 20, 20), width=3)
            gdraw.text((4, 4), f"GLYPH '{ref['label']}' (3x zoom)", fill=(200, 20, 20), font=font_lbl)
            sheet.paste(zoom_g, (tx + 6, ty + hdr_h + 4))

            # Right panel: target note first-line crop with GREEN box + CYAN destination anchor crosshair
            ny_pad = 70
            nx_pad = 40
            nx0 = max(0, int(math.floor(n_px[0] - nx_pad)))
            ny0 = max(0, int(math.floor(min(n_px[1], dest_px[1]) - ny_pad)))
            nx1 = min(tgt_im.width, int(math.ceil(n_px[2] + nx_pad)))
            ny1 = min(tgt_im.height, int(math.ceil(max(n_px[3], dest_px[1]) + ny_pad)))
            sub_n = tgt_im.crop((nx0, ny0, max(nx0 + 32, nx1), max(ny0 + 32, ny1)))
            scale_n = min(right_w / max(1, sub_n.width), body_h / max(1, sub_n.height))
            zoom_n = sub_n.resize((max(1, int(round(sub_n.width * scale_n))), max(1, int(round(sub_n.height * scale_n)))), Image.Resampling.LANCZOS)
            ndraw = ImageDraw.Draw(zoom_n)
            rn = [
                (n_px[0] - nx0) * scale_n,
                (n_px[1] - ny0) * scale_n,
                (n_px[2] - nx0) * scale_n,
                (n_px[3] - ny0) * scale_n,
            ]
            ndraw.rectangle(rn, outline=(16, 150, 48), width=3)
            dx_p = (dest_px[0] - nx0) * scale_n
            dy_p = (dest_px[1] - ny0) * scale_n
            ndraw.ellipse([dx_p - 6, dy_p - 6, dx_p + 6, dy_p + 6], outline=(0, 140, 220), width=2)
            ndraw.line([(dx_p - 10, dy_p), (dx_p + 10, dy_p)], fill=(0, 140, 220), width=2)
            ndraw.line([(dx_p, dy_p - 10), (dx_p, dy_p + 10)], fill=(0, 140, 220), width=2)
            ndraw.text((4, 4), f"NOTE FIRST LINE (p{tgt_p})", fill=(16, 130, 40), font=font_lbl)
            sheet.paste(zoom_n, (tx + left_w + 14, ty + hdr_h + 4))

        out_png = out_dir / f"audit_refs_{len(ref_sheets) + 1:03d}.png"
        sheet.save(out_png)
        ref_sheets.append(out_png)

    # Control page contact sheets (scored pages with 0 references)
    pages_with_refs = {int(r["page"]) for r in references}
    control_pages = sorted(set(int(p) for p in scored_pages) - pages_with_refs)
    ctrl_sheets: list[Path] = []
    cols, cell_w, cell_h = 3, 420, 560
    per_ctrl_sheet = 6
    for s_idx in range(0, len(control_pages), per_ctrl_sheet):
        chunk = control_pages[s_idx : s_idx + per_ctrl_sheet]
        rows_n = math.ceil(len(chunk) / cols)
        sheet = Image.new("RGB", (cols * (cell_w + 16) + 16, rows_n * (cell_h + 36) + 16), (242, 244, 248))
        cdraw = ImageDraw.Draw(sheet)
        for ci, p in enumerate(chunk):
            r_i, c_i = divmod(ci, cols)
            x = 16 + c_i * (cell_w + 16)
            y = 16 + r_i * (cell_h + 36)
            im = _get_page(p)
            sc = min(cell_w / max(1, im.width), cell_h / max(1, im.height))
            thumb = im.resize((max(1, int(round(im.width * sc))), max(1, int(round(im.height * sc)))), Image.Resampling.LANCZOS)
            cdraw.text((x, y), f"CONTROL {work_key} p{p} (0 refs)", fill=(20, 60, 120), font=font_hdr)
            sheet.paste(thumb, (x, y + 24))
        out_png = out_dir / f"audit_controls_{len(ctrl_sheets) + 1:03d}.png"
        sheet.save(out_png)
        ctrl_sheets.append(out_png)

    # Disagreement visual adjudication sheets (Teacher A blue vs Teacher B orange)
    adj_sheets: list[Path] = []
    for d_idx, item in enumerate(disagreements):
        p = int(item["page"])
        im = _get_page(p).copy()
        sc = min(1100 / max(1, im.width), 1500 / max(1, im.height))
        vis = im.resize((max(1, int(round(im.width * sc))), max(1, int(round(im.height * sc)))), Image.Resampling.LANCZOS)
        adraw = ImageDraw.Draw(vis)
        for prop in item.get("agy_proposals", []):
            gb = [v * sc for v in prop["glyph_bbox_px"]]
            adraw.rectangle(gb, outline=(0, 80, 220), width=3)
            adraw.text((gb[0], max(0, gb[1] - 16)), f"AGY:{prop['label']}->p{prop.get('target')}", fill=(0, 80, 220), font=font_lbl)
        for prop in item.get("codex_proposals", []):
            gb = [v * sc for v in prop["glyph_bbox_px"]]
            adraw.rectangle(gb, outline=(220, 110, 0), width=3)
            adraw.text((gb[2] + 2, gb[1]), f"CDX:{prop['label']}->p{prop.get('target')}", fill=(220, 110, 0), font=font_lbl)
        adraw.rectangle([0, 0, vis.width, 28], fill=(255, 240, 220))
        adraw.text((8, 5), f"ADJUDICATE {work_key} p{p} | {item.get('reason', '')}", fill=(160, 40, 0), font=font_hdr)
        out_png = out_dir / f"adjudication_{d_idx + 1:03d}_p{p:04d}.png"
        vis.save(out_png)
        adj_sheets.append(out_png)

    return {"reference_sheets": ref_sheets, "control_sheets": ctrl_sheets, "adjudication_sheets": adj_sheets}


# ---------------------------------------------------------------------------
# Reference Freezing & Replay Self-Check (freeze-reference)
# ---------------------------------------------------------------------------


def validate_and_freeze_reference(
    work_key: str,
    scored_pages: Sequence[int],
    references: Sequence[dict[str, Any]],
    pdf_pages: Sequence[dict[str, Any]],
    out_dir: Path,
    *,
    pdf_sha256: str = "",
    disjoint_audit_sha256: str = "",
    allow_in_repo: bool = False,
) -> dict[str, Any]:
    """Validate frozen schema + `note_link_exact_replay --strict-box` self-check, write reference & manifest.

    Refuses to write inside any Git working tree unless `allow_in_repo=True` (for tests).
    """
    if not allow_in_repo and _is_inside_git_repo(out_dir):
        raise ValueError(
            f"Refusing to freeze private book reference inside Git repository: {out_dir}. "
            f"Write strictly under private rehearsal cache (e.g. ~/Library/Caches/ArchiveSuiteRehearsal/...)."
        )

    clean_scored = sorted(set(int(p) for p in scored_pages))
    if not clean_scored:
        raise ValueError(f"Cannot freeze reference with empty scored_pages for {work_key}")
    for p in clean_scored:
        if not (0 <= p < len(pdf_pages)):
            raise ValueError(f"scored_page {p} out of bounds [0, {len(pdf_pages)})")

    clean_refs: list[dict[str, Any]] = []
    for idx, r in enumerate(references):
        p = int(r["page"])
        t = int(r["target"])
        lbl = unicodedata.normalize("NFKC", str(r["label"])).strip()
        g = [float(v) for v in r["glyph"]]
        n = [float(v) for v in r["note"]]
        if p not in clean_scored:
            raise ValueError(f"Reference[{idx}] page {p} not in scored_pages")
        if not (0 <= t < len(pdf_pages)):
            raise ValueError(f"Reference[{idx}] target {t} out of bounds [0, {len(pdf_pages)})")
        if not lbl:
            raise ValueError(f"Reference[{idx}] empty label")
        if not exact_replay.has_area(g) or exact_replay.intersection(g, pdf_pages[p]["bounds"]) != g:
            raise ValueError(f"Reference[{idx}] glyph {g} invalid or outside page {p} bounds {pdf_pages[p]['bounds']}")
        gw_pt, gh_pt = pdf_box_reading_dims_pt(g, pdf_pages[p]["rotation"])
        if gw_pt > MAX_GLYPH_W_PT + 1e-6 or gh_pt > MAX_GLYPH_H_PT + 1e-6:
            raise ValueError(f"Reference[{idx}] glyph exceeds strict_box 18x14pt cap: {gw_pt:.2f}x{gh_pt:.2f}pt")
        if not exact_replay.has_area(n) or not exact_replay.touches(n, pdf_pages[t]["bounds"]):
            raise ValueError(f"Reference[{idx}] note {n} invalid or outside target {t} bounds")
        clean_refs.append({
            "page": p,
            "label": lbl,
            "glyph": g,
            "target": t,
            "note": n,
        })

    clean_refs.sort(key=lambda r: (r["page"], -r["glyph"][3], r["glyph"][0], r["label"]))
    frozen_payload = {
        "scored_pages": clean_scored,
        "references": clean_refs,
    }

    # Self-check 1: zero-links replay schema validation via exact_replay.score(..., strict_box=True)
    replay_pages = [
        {"bounds": list(p["bounds"]), "rotation": int(p["rotation"]), "occupied": list(p.get("occupied", []))}
        for p in pdf_pages
    ]
    empty_score = exact_replay.score([], frozen_payload, replay_pages, strict_box=True)
    assert empty_score["counts"]["reference"] == len(clean_refs)
    assert empty_score["counts"]["scored_pages"] == len(clean_scored)

    # Self-check 2: synthetic oracle replay using reference's own glyph+note MUST score 100% exact under strict_box!
    oracle_matches = [
        {
            "source": r["page"],
            "target": r["target"],
            "marker_pdf": exact_replay.xywh(r["glyph"]),
            "note_pdf": exact_replay.xywh(r["note"]),
        }
        for r in clean_refs
    ]
    oracle_links = exact_replay.annotations(oracle_matches, replay_pages)
    oracle_score = exact_replay.score(oracle_links, frozen_payload, replay_pages, strict_box=True)
    # Note: if two distinct markers sit closer than 10pt clickable padding on a page, annotations()
    # intentionally suppresses touching clickboxes — check for that loudly so we know immediately!
    if oracle_score["counts"]["wrong"] != 0:
        raise ValueError(f"Oracle replay self-check produced wrong links under strict_box: {oracle_score['counts']}")

    out_dir.mkdir(parents=True, exist_ok=True)
    ref_path = out_dir / f"{work_key}_reference.json"
    write_json_atomic(ref_path, frozen_payload)
    ref_sha = file_sha256(ref_path)

    sym_counts = Counter(r["label"] for r in clean_refs if r["label"] in common.VALID_SYMBOLS)
    controls = len(set(clean_scored) - {r["page"] for r in clean_refs})
    manifest = sanitize_privacy({
        "work_key": work_key,
        "pdf_sha256": pdf_sha256,
        "disjoint_audit_sha256": disjoint_audit_sha256,
        "reference_file": ref_path.name,
        "reference_sha256": ref_sha,
        "scored_pages_count": len(clean_scored),
        "control_pages_count": controls,
        "references_count": len(clean_refs),
        "symbol_counts": dict(sym_counts),
        "oracle_strict_box_exact": int(oracle_score["counts"]["exact"]),
        "oracle_strict_box_wrong": int(oracle_score["counts"]["wrong"]),
        "replay_self_check": "PASS",
    })
    manifest_path = out_dir / f"{work_key}_manifest.json"
    write_json_atomic(manifest_path, manifest)
    return manifest


# ---------------------------------------------------------------------------
# CLI Entrypoints
# ---------------------------------------------------------------------------


def _cmd_verify_disjoint(args: argparse.Namespace) -> int:
    fresh_works = _load_panel_works(Path(args.fresh_panel))
    splits = json.loads(Path(args.splits_json).read_text(encoding="utf-8"))
    train_works = list(splits.get("train_works", []))
    val_works = list(splits.get("val_works", []))
    reserved_works: list[dict[str, Any]] = []
    for rp in (args.reserved_manifest or []):
        p = Path(rp)
        if p.is_file():
            reserved_works.extend(_load_panel_works(p))

    fresh_pdf_map: dict[str, Path] | None = None
    if args.zotero_storage:
        storage = Path(args.zotero_storage)
        fresh_pdf_map = {}
        for w in fresh_works:
            wk = str(w.get("attachment_key") or w.get("work_key"))
            pdfs = sorted((storage / wk).glob("*.pdf")) if (storage / wk).is_dir() else []
            if len(pdfs) != 1:
                raise FileNotFoundError(f"Expected exactly 1 PDF in {storage / wk}, found {len(pdfs)}")
            fresh_pdf_map[wk] = pdfs[0]

    if args.diagnostic_keys:
        diag_keys = [k.strip() for k in args.diagnostic_keys.split(",") if k.strip()]
    else:
        raw_diag = splits.get("diagnostic_keys") or splits.get("diagnostic_work_keys") or W49_DIAGNOSTIC_KEYS
        diag_keys = [str(k).strip() for k in raw_diag if str(k).strip()]

    report = verify_disjointness(
        fresh_works,
        train_works=train_works,
        val_works=val_works,
        diagnostic_keys=diag_keys,
        other_reserved_works=reserved_works,
        fresh_pdf_map=fresh_pdf_map,
        existing_image_jsonls=[Path(p) for p in (args.existing_image_jsonl or [])],
        existing_image_dirs=[Path(p) for p in (args.existing_image_dir or [])],
        dhash_threshold=int(args.dhash_threshold),
    )
    out = Path(args.out)
    write_json_atomic(out, report)
    print(json.dumps({"out": str(out), "sha256": file_sha256(out), "status": report["status"]}, indent=2))
    return 0


def _cmd_sample_pages(args: argparse.Namespace) -> int:
    fresh_works = _load_panel_works(Path(args.fresh_panel))
    storage = Path(args.zotero_storage)
    page_counts: dict[str, int] = {}
    for w in fresh_works:
        wk = str(w.get("attachment_key") or w.get("work_key"))
        pdfs = sorted((storage / wk).glob("*.pdf"))
        if len(pdfs) != 1:
            raise FileNotFoundError(f"Expected 1 PDF for {wk} under {storage / wk}")
        page_counts[wk] = len(load_pdf_geometries(pdfs[0]))
    plan = sample_panel_pages(
        fresh_works,
        page_counts,
        pages_per_note_work=int(args.pages_per_note_work),
        pages_per_control_work=int(args.pages_per_control_work),
        reserve_per_work=int(args.reserve_per_work),
        seed=args.seed,
    )
    out = Path(args.out)
    write_json_atomic(out, plan)
    print(json.dumps({"out": str(out), "sha256": file_sha256(out), "total_scored_pages": plan["total_scored_pages"]}, indent=2))
    return 0


def _annotator_slots(annotators: str) -> dict[str, Any]:
    """`agy+codex` (the teacher-convention pair) or `claude` (W52.proc-note-link-def-and-router: Claude Sonnet
    drafts, Claude Haiku is the second reading; a disagreement is never accepted, it goes to adjudication)."""
    if annotators == "agy+codex":
        return {}
    if annotators == "claude":
        return {
            "agy_runner": lambda *a, **k: run_annotator_claude(*a, **(k | {"model": DEFAULT_CLAUDE_MODEL})),
            "codex_runner": lambda *a, **k: run_annotator_claude(*a, **(k | {"model": CLAUDE_CHECK_MODEL})),
            "cache_names": ("claude-sonnet", "claude-haiku"),
        }
    raise ValueError(f"Unknown annotators {annotators!r}")


def _cmd_annotate_pages(args: argparse.Namespace) -> int:
    pages_arg = [int(p.strip()) for p in args.pages.split(",") if p.strip()]
    target_map: dict[int, list[int]] | None = None
    if args.target_pages_json:
        raw_tm = json.loads(Path(args.target_pages_json).read_text(encoding="utf-8"))
        target_map = {int(k): [int(v) for v in vs] for k, vs in raw_tm.items()}
    draft = annotate_book_pages(
        Path(args.pdf),
        args.work_key,
        pages_arg,
        Path(args.out),
        note_mode=args.note_mode,
        target_pages_by_source=target_map,
        adjudications_path=Path(args.adjudications) if args.adjudications else None,
        dpi=int(args.dpi),
        num_bands=int(args.num_bands),
        workers=int(args.workers),
        agy_model=args.agy_model,
        codex_model=args.codex_model,
        **_annotator_slots(args.annotators),
    )
    print(json.dumps({
        "work_key": draft["work_key"],
        "agreed_pages": len(draft["scored_pages"]),
        "pending_adjudication": len(draft["pending_adjudication_pages"]),
        "references": len(draft["references"]),
        "status_counts": draft["status_counts"],
    }, indent=2))
    return 0


def _cmd_render_audit_sheets(args: argparse.Namespace) -> int:
    draft = json.loads(Path(args.draft_json).read_text(encoding="utf-8"))
    geoms = load_pdf_geometries(Path(args.pdf))
    disagreements = load_jsonl(Path(args.disagreements_jsonl)) if args.disagreements_jsonl else []
    res = render_reference_audit_sheets(
        draft["references"],
        draft["scored_pages"],
        Path(args.pages_dir),
        draft["work_key"],
        geoms,
        Path(args.out),
        max_per_sheet=int(args.max_per_sheet),
        disagreements=disagreements,
    )
    print(json.dumps({k: [str(p) for p in v] for k, v in res.items()}, indent=2))
    return 0


def _cmd_freeze_reference(args: argparse.Namespace) -> int:
    draft = json.loads(Path(args.draft_json).read_text(encoding="utf-8"))
    if draft.get("pending_adjudication_pages") and not args.allow_excluded_disagreements:
        raise ValueError(
            f"Draft still has pending_adjudication_pages={draft['pending_adjudication_pages']}; "
            f"adjudicate them or pass --allow-excluded-disagreements to freeze only agreed pages."
        )
    pdf_p = Path(args.pdf)
    geoms = load_pdf_geometries(pdf_p)
    disjoint_sha = file_sha256(Path(args.disjoint_audit)) if args.disjoint_audit else ""
    manifest = validate_and_freeze_reference(
        draft["work_key"],
        draft["scored_pages"],
        draft["references"],
        geoms,
        Path(args.out),
        pdf_sha256=file_sha256(pdf_p),
        disjoint_audit_sha256=disjoint_sha,
    )
    print(json.dumps(manifest, indent=2))
    return 0


def build_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="command", required=True)

    p_dis = sub.add_parser("verify-disjoint", help="Audit fresh panel disjointness against train/val/diagnostic/holdouts.")
    p_dis.add_argument("--fresh-panel", required=True)
    p_dis.add_argument("--splits-json", required=True)
    p_dis.add_argument("--reserved-manifest", action="append", default=[])
    p_dis.add_argument("--diagnostic-keys", default=None)
    p_dis.add_argument("--zotero-storage", default=None)
    p_dis.add_argument("--existing-image-jsonl", action="append", default=[])
    p_dis.add_argument("--existing-image-dir", action="append", default=[])
    p_dis.add_argument("--dhash-threshold", type=int, default=DEFAULT_DHASH_THRESHOLD)
    p_dis.add_argument("--out", required=True)
    p_dis.set_defaults(func=_cmd_verify_disjoint)

    p_samp = sub.add_parser("sample-pages", help="Deterministically sample scored & reserve pages by SHA-256 hash.")
    p_samp.add_argument("--fresh-panel", required=True)
    p_samp.add_argument("--zotero-storage", required=True)
    p_samp.add_argument("--pages-per-note-work", type=int, default=24)
    p_samp.add_argument("--pages-per-control-work", type=int, default=30)
    p_samp.add_argument("--reserve-per-work", type=int, default=16)
    p_samp.add_argument("--seed", default="w52-phase6c-v1")
    p_samp.add_argument("--out", required=True)
    p_samp.set_defaults(func=_cmd_sample_pages)

    p_ann = sub.add_parser("annotate-pages", help="Run pixel-only dual-model (agy + codex) glyph + note annotation.")
    p_ann.add_argument("--pdf", required=True)
    p_ann.add_argument("--work-key", required=True)
    p_ann.add_argument("--pages", required=True, help="Comma-separated 0-based physical PDF page indices.")
    p_ann.add_argument("--out", required=True)
    p_ann.add_argument("--note-mode", default="auto")
    p_ann.add_argument("--target-pages-json", default=None)
    p_ann.add_argument("--adjudications", default=None)
    p_ann.add_argument("--dpi", type=int, default=DEFAULT_DPI)
    p_ann.add_argument("--num-bands", type=int, default=3)
    p_ann.add_argument("--workers", type=int, default=4)
    p_ann.add_argument("--agy-model", default=DEFAULT_AGY_MODEL)
    p_ann.add_argument("--codex-model", default=DEFAULT_CODEX_MODEL)
    p_ann.add_argument("--annotators", choices=("agy+codex", "claude"), default="agy+codex",
                       help="Reading pair: the Gemini+GPT teacher-convention pair, or Claude Sonnet+Haiku")
    p_ann.set_defaults(func=_cmd_annotate_pages)

    p_aud = sub.add_parser("render-audit-sheets", help="Render full-coverage visual audit sheets (red glyph + green note).")
    p_aud.add_argument("--draft-json", required=True)
    p_aud.add_argument("--pdf", required=True)
    p_aud.add_argument("--pages-dir", required=True)
    p_aud.add_argument("--disagreements-jsonl", default=None)
    p_aud.add_argument("--max-per-sheet", type=int, default=8)
    p_aud.add_argument("--out", required=True)
    p_aud.set_defaults(func=_cmd_render_audit_sheets)

    p_frz = sub.add_parser("freeze-reference", help="Validate exact_replay compatibility and freeze reference + SHA-256 manifest.")
    p_frz.add_argument("--draft-json", required=True)
    p_frz.add_argument("--pdf", required=True)
    p_frz.add_argument("--disjoint-audit", default=None)
    p_frz.add_argument("--allow-excluded-disagreements", action="store_true")
    p_frz.add_argument("--out", required=True)
    p_frz.set_defaults(func=_cmd_freeze_reference)

    return ap


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
