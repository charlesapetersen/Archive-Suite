#!/usr/bin/env python3
"""Local Mac merge, MLX conversion (4/6/8-bit or mixed), and parity evaluation for W52 LoRA-v2.

Invoke under Archive Suite's `heavy-lock` whenever loading model weights or running
conversion/evaluation on the Mac.

Subcommands:
  merge-convert  Verify `adapter_manifest.json`, merge LoRA into its pinned HF base
                 (`merge_and_unload()`), write pinned `preprocessor_config.json`
                 (`min_pixels`/`max_pixels`/`size`), convert to MLX via `mlx_vlm.convert`
                 (`--bits 4 6 8`, writing `mlx-<N>bit/`; `--direct-mlx-merge --mixed <recipe>`
                 writes `mlx-mixed-<recipe>/`, see `MIXED_QUANT_RECIPES`),
                 and propagate `adapter_manifest.json` into every MLX build.
  eval           Preflight all rows upfront, verify `adapter_manifest.json` when present,
                 run deterministic greedy MLX inference (`temperature=0.0`,
                 `repetition_penalty=None`) using `note_link_vlm_common`, decode via exact
                 generated token IDs (`skip_special_tokens=True` matching Torch), record
                 full untruncated receipts + `generated_token_ids` + `raw_with_special_tokens`,
                 consistent byte / decimal-GB / binary-GiB memory counters, latency, and
                 strict `--compare-torch` parity (exiting 1 on parity failure).
"""
from __future__ import annotations

import argparse
import contextlib
import ctypes
import gc
import glob
import hashlib
import json
import math
import os
import re
import resource
import shutil
import statistics
import subprocess
import sys
import time
import unicodedata
from pathlib import Path
from typing import Any

_HERE = Path(__file__).resolve().parent
for _cand in (str(_HERE), str(_HERE / "colab")):
    if _cand not in sys.path:
        sys.path.insert(0, _cand)

try:
    import note_link_vlm_common as common
except ModuleNotFoundError:  # pragma: no cover - allows offline helper import before common is staged
    common = None  # type: ignore[assignment]

DEFAULT_MODEL_ID = getattr(common, "QWEN25_MODEL_ID", "Qwen/Qwen2.5-VL-3B-Instruct")
DEFAULT_REVISION = getattr(common, "QWEN25_DEFAULT_REVISION", "66285546d2b821cf421d4f5eb2576359d3770cd3")
DEFAULT_PATCH_SIZE = getattr(common, "QWEN25_PATCH_SIZE", 14)
DEFAULT_MIN_PIXELS = getattr(common, "V2_MIN_PIXELS", 3136)
DEFAULT_MAX_PIXELS = getattr(common, "V2_MAX_PIXELS", 500_192)
VALID_NON_ERROR_STATUSES = frozenset({"accepted", "none"})
VALID_PARITY_MODES = ("b7_strict", "b13_quant", "b13_v3_strict")
B13_MAX_MEDIAN_BOX_DELTA_PT = 1.5
B13_MAX_P90_BOX_DELTA_PT = 3.5
B13_MIN_CENTER_F1_DELTA = -0.05
B13_MAX_PAIRED_LOSS_EXCESS = 2
B13_MIN_PAIRED_BOX_AGREEMENT = 0.90
B13_V3_MAX_DISPLACEMENT_PT = 4.0
B13_V3_MAX_MEDIAN_CENTER_DELTA_PT = 1.0
B13_V3_MAX_P90_CENTER_DELTA_PT = 2.5
B13_V3_MIN_CENTER_F1_DELTA = -0.015
MLX_CACHE_LIMIT_BYTES = 256 * 1024 * 1024
MANIFEST_REQUIRED_KEYS = (
    "model_id",
    "revision",
    "coord_mode",
    "patch_size",
    "min_pixels",
    "max_pixels",
    "enable_thinking",
    "lora_scope",
    "adapter_sha256",
)


def _require_common():
    global common
    if common is None:
        import note_link_vlm_common as _common
        common = _common
    return common


def _file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


# ---------------------------------------------------------------------------
# macOS memory & swap instrumentation (exact integer bytes + GB & GiB)
# ---------------------------------------------------------------------------

class _RusageInfoV4(ctypes.Structure):
    """Exact layout of macOS `struct rusage_info_v4` from `<sys/resource.h>` (RUSAGE_INFO_V4 = 4)."""

    _fields_ = [
        ("ri_uuid", ctypes.c_uint8 * 16),
        ("ri_user_time", ctypes.c_uint64),
        ("ri_system_time", ctypes.c_uint64),
        ("ri_pkg_idle_wkups", ctypes.c_uint64),
        ("ri_interrupt_wkups", ctypes.c_uint64),
        ("ri_pageins", ctypes.c_uint64),
        ("ri_wired_size", ctypes.c_uint64),
        ("ri_resident_size", ctypes.c_uint64),
        ("ri_phys_footprint", ctypes.c_uint64),
        ("ri_proc_start_abstime", ctypes.c_uint64),
        ("ri_proc_exit_abstime", ctypes.c_uint64),
        ("ri_child_user_time", ctypes.c_uint64),
        ("ri_child_system_time", ctypes.c_uint64),
        ("ri_child_pkg_idle_wkups", ctypes.c_uint64),
        ("ri_child_interrupt_wkups", ctypes.c_uint64),
        ("ri_child_pageins", ctypes.c_uint64),
        ("ri_child_elapsed_abstime", ctypes.c_uint64),
        ("ri_diskio_bytesread", ctypes.c_uint64),
        ("ri_diskio_byteswritten", ctypes.c_uint64),
        ("ri_cpu_time_qos_default", ctypes.c_uint64),
        ("ri_cpu_time_qos_maintenance", ctypes.c_uint64),
        ("ri_cpu_time_qos_background", ctypes.c_uint64),
        ("ri_cpu_time_qos_utility", ctypes.c_uint64),
        ("ri_cpu_time_qos_legacy", ctypes.c_uint64),
        ("ri_cpu_time_qos_user_initiated", ctypes.c_uint64),
        ("ri_cpu_time_qos_user_interactive", ctypes.c_uint64),
        ("ri_billed_system_time", ctypes.c_uint64),
        ("ri_serviced_system_time", ctypes.c_uint64),
        ("ri_logical_writes", ctypes.c_uint64),
        ("ri_lifetime_max_phys_footprint", ctypes.c_uint64),
        ("ri_instructions", ctypes.c_uint64),
        ("ri_cycles", ctypes.c_uint64),
        ("ri_billed_energy", ctypes.c_uint64),
        ("ri_serviced_energy", ctypes.c_uint64),
        ("ri_interval_max_phys_footprint", ctypes.c_uint64),
        ("ri_runnable_time", ctypes.c_uint64),
    ]


_LIBPROC = None


def read_rusage_v4_footprint(pid: int | None = None) -> dict[str, int | None]:
    """Read macOS `ri_phys_footprint` and `ri_lifetime_max_phys_footprint` in exact bytes."""
    global _LIBPROC
    if sys.platform != "darwin":
        return {"phys_footprint": None, "ri_lifetime_max_phys_footprint": None, "resident_size": None}
    try:
        if _LIBPROC is None:
            lib = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
            lib.proc_pid_rusage.argtypes = (ctypes.c_int, ctypes.c_int, ctypes.c_void_p)
            lib.proc_pid_rusage.restype = ctypes.c_int
            _LIBPROC = lib
        info = _RusageInfoV4()
        target_pid = int(os.getpid() if pid is None else pid)
        if _LIBPROC.proc_pid_rusage(target_pid, 4, ctypes.byref(info)) != 0:
            return {"phys_footprint": None, "ri_lifetime_max_phys_footprint": None, "resident_size": None}
        return {
            "phys_footprint": int(info.ri_phys_footprint),
            "ri_lifetime_max_phys_footprint": int(info.ri_lifetime_max_phys_footprint),
            "resident_size": int(info.ri_resident_size),
        }
    except OSError:
        return {"phys_footprint": None, "ri_lifetime_max_phys_footprint": None, "resident_size": None}


def parse_vm_swap_bytes(sysctl_output: str) -> int | None:
    """Parse `used = <num><unit>` from macOS `sysctl -n vm.swapusage` into integer bytes."""
    m = re.search(r"used\s*=\s*([\d.]+)\s*([KMGT]?)B?\b", sysctl_output, re.IGNORECASE)
    if not m:
        return None
    val = float(m.group(1))
    unit = m.group(2).upper()
    scale = {"": 1, "K": 1024, "M": 1024**2, "G": 1024**3, "T": 1024**4}[unit]
    return int(round(val * scale))


def read_vm_swap_bytes() -> int | None:
    if sys.platform != "darwin":
        return None
    try:
        out = subprocess.check_output(["/usr/sbin/sysctl", "-n", "vm.swapusage"], text=True, timeout=10)
        return parse_vm_swap_bytes(out)
    except Exception:
        return None


def read_peak_rss_bytes() -> int:
    maxrss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    # macOS reports ru_maxrss in bytes; Linux reports KiB.
    return int(maxrss) if sys.platform == "darwin" else int(maxrss) * 1024


def bytes_to_gb(nbytes: int | None) -> float | None:
    return round(int(nbytes) / 1e9, 4) if nbytes is not None else None


def bytes_to_gib(nbytes: int | None) -> float | None:
    return round(int(nbytes) / float(2**30), 4) if nbytes is not None else None


def format_memory_metrics(
    *,
    peak_mlx_bytes: int | None,
    peak_rss_bytes: int | None,
    phys_footprint_bytes: int | None,
    lifetime_max_phys_footprint_bytes: int | None,
    vm_swap_bytes: int | None,
    vm_swap_start_bytes: int | None = None,
    vm_swap_max_bytes: int | None = None,
) -> dict[str, Any]:
    """Normalize all memory counters to exact integer bytes plus consistent decimal GB & binary GiB."""
    swap_delta = (
        int(vm_swap_max_bytes - vm_swap_start_bytes)
        if (vm_swap_max_bytes is not None and vm_swap_start_bytes is not None)
        else None
    )
    return {
        "peak_mlx_bytes": int(peak_mlx_bytes) if peak_mlx_bytes is not None else None,
        "peak_mlx_gb": bytes_to_gb(peak_mlx_bytes),
        "peak_mlx_gib": bytes_to_gib(peak_mlx_bytes),
        "peak_rss_bytes": int(peak_rss_bytes) if peak_rss_bytes is not None else None,
        "peak_rss_gb": bytes_to_gb(peak_rss_bytes),
        "peak_rss_gib": bytes_to_gib(peak_rss_bytes),
        "phys_footprint_bytes": int(phys_footprint_bytes) if phys_footprint_bytes is not None else None,
        "phys_footprint_gb": bytes_to_gb(phys_footprint_bytes),
        "phys_footprint_gib": bytes_to_gib(phys_footprint_bytes),
        "ri_lifetime_max_phys_footprint": (
            int(lifetime_max_phys_footprint_bytes) if lifetime_max_phys_footprint_bytes is not None else None
        ),
        "lifetime_max_phys_footprint_bytes": (
            int(lifetime_max_phys_footprint_bytes) if lifetime_max_phys_footprint_bytes is not None else None
        ),
        "ri_lifetime_max_phys_footprint_gb": bytes_to_gb(lifetime_max_phys_footprint_bytes),
        "ri_lifetime_max_phys_footprint_gib": bytes_to_gib(lifetime_max_phys_footprint_bytes),
        "vm_swap_bytes": int(vm_swap_bytes) if vm_swap_bytes is not None else None,
        "vm_swap_bytes_start": int(vm_swap_start_bytes) if vm_swap_start_bytes is not None else None,
        "vm_swap_bytes_max": int(vm_swap_max_bytes) if vm_swap_max_bytes is not None else None,
        "vm_swap_delta_bytes": swap_delta,
        "vm_swap_delta_gb": bytes_to_gb(swap_delta),
        "vm_swap_delta_gib": bytes_to_gib(swap_delta),
    }


def percentile(values: list[float], pct: float) -> float | None:
    if not values:
        return None
    xs = sorted(float(v) for v in values)
    if len(xs) == 1:
        return xs[0]
    k = (len(xs) - 1) * (pct / 100.0)
    lo = math.floor(k)
    hi = math.ceil(k)
    if lo == hi:
        return xs[lo]
    return xs[lo] + (xs[hi] - xs[lo]) * (k - lo)


# ---------------------------------------------------------------------------
# Pure-Python manifest, config, decoding & Torch-vs-MLX parity helpers
# ---------------------------------------------------------------------------

REQUIRED_ADAPTER_FILES = ("adapter_config.json", "adapter_model.safetensors")
COMMIT_SHA_RE = re.compile(r"^[0-9a-fA-F]{40}$")
SHA256_RE = re.compile(r"^[0-9a-fA-F]{64}$")


def _require_pinned_revision(model_id: str, revision: Any) -> str:
    if model_id and Path(str(model_id)).is_dir():
        return str(revision).strip() if isinstance(revision, str) and revision.strip() else "local"
    if not isinstance(revision, str) or not COMMIT_SHA_RE.fullmatch(revision.strip()):
        raise ValueError(
            f"adapter_manifest.json model {model_id!r} requires a pinned 40-char commit SHA revision (got {revision!r})"
        )
    return revision.strip()


def load_and_verify_adapter_manifest(
    model_or_adapter_dir: Path,
    *,
    require_adapter_hashes: bool = True,
    expected: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Load and strictly validate `adapter_manifest.json` (required fields, pinned SHA, weight hashes, config)."""
    manifest_path = Path(model_or_adapter_dir) / "adapter_manifest.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"Missing required adapter_manifest.json in {model_or_adapter_dir}")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if not isinstance(manifest, dict):
        raise ValueError(f"adapter_manifest.json must be a JSON object: {manifest_path}")
    missing = [k for k in MANIFEST_REQUIRED_KEYS if k not in manifest]
    if missing:
        raise ValueError(f"adapter_manifest.json missing required fields {missing}: {manifest_path}")

    _require_pinned_revision(str(manifest["model_id"]), manifest.get("revision"))

    digests = manifest.get("adapter_sha256")
    if not isinstance(digests, dict) or not digests:
        raise ValueError(f"adapter_manifest.json missing non-empty adapter_sha256: {manifest_path}")
    missing_files = [f for f in REQUIRED_ADAPTER_FILES if f not in digests]
    if missing_files:
        raise ValueError(
            f"adapter_manifest.json adapter_sha256 missing required files {missing_files}: {manifest_path}"
        )
    for fname, want_sha in digests.items():
        if not isinstance(want_sha, str) or not SHA256_RE.fullmatch(want_sha.strip()):
            raise ValueError(
                f"adapter_manifest.json invalid SHA-256 for {fname!r}: {want_sha!r}"
            )
        if require_adapter_hashes:
            fpath = Path(model_or_adapter_dir) / fname
            if not fpath.is_file():
                raise ValueError(f"Adapter file listed in adapter_manifest.json is missing: {fpath}")
            actual_sha = _file_sha256(fpath)
            if actual_sha.lower() != want_sha.strip().lower():
                raise ValueError(
                    f"Adapter digest mismatch for {fname}: expected {want_sha}, got {actual_sha}"
                )

    if expected:
        mismatches = {}
        for k, want in expected.items():
            if want is None:
                continue
            got = manifest.get(k)
            if got != want:
                mismatches[k] = {"manifest": got, "expected": want}
        if mismatches:
            raise ValueError(f"adapter_manifest.json mismatch against run settings: {mismatches}")
    return manifest


def collect_mlx_stream_output(
    stream: Any, *, max_tokens: int
) -> tuple[list[int], str, int, bool, str | None]:
    """Collect exact generated token IDs, streamed text, count, capped flag, and finish_reason from MLX stream_generate.

    Avoids the `mlx-vlm==0.7.4` final-summary duplicate token bug on `finish_reason == 'length'` by preferring
    the authoritative `part.token_ids` list when present and ignoring non-advancing `generation_tokens` repeats.
    """
    stream_parts: list[str] = []
    gen_token_ids: list[int] = []
    final_token_ids: list[int] | None = None
    gen_tokens = 0
    prev_gen_tokens = 0
    finish_reason: str | None = None

    for part in stream:
        if getattr(part, "is_draft", False):
            continue
        text = getattr(part, "text", None)
        if text:
            stream_parts.append(str(text))
        fr = getattr(part, "finish_reason", None)
        if fr is not None:
            finish_reason = str(fr)
        gtok = getattr(part, "generation_tokens", None)
        gtok_int = int(gtok) if gtok is not None else None
        full_ids = getattr(part, "token_ids", None)
        if full_ids is not None:
            final_token_ids = [int(t) for t in full_ids]
        else:
            tok_id = getattr(part, "token", None)
            if tok_id is not None and (gtok_int is None or gtok_int > prev_gen_tokens):
                gen_token_ids.append(int(tok_id))
        if gtok_int is not None:
            gen_tokens = max(gen_tokens, gtok_int)
            prev_gen_tokens = max(prev_gen_tokens, gtok_int)

    token_ids = final_token_ids if final_token_ids is not None else gen_token_ids
    if final_token_ids is not None:
        gen_tokens = len(final_token_ids)
    elif gen_tokens == 0 and token_ids:
        gen_tokens = len(token_ids)
    if finish_reason is not None:
        capped = finish_reason == "length"
    else:
        capped = gen_tokens >= int(max_tokens)
    return token_ids, "".join(stream_parts), gen_tokens, capped, finish_reason


def patch_preprocessor_config(model_dir: Path, *, min_pixels: int, max_pixels: int) -> dict[str, Any]:
    """Keep the standalone and nested image-processor settings in sync."""
    cfg_path = model_dir / "preprocessor_config.json"
    cfg = json.loads(cfg_path.read_text(encoding="utf-8")) if cfg_path.is_file() else {}

    def apply(config: dict[str, Any]) -> None:
        config["min_pixels"] = int(min_pixels)
        config["max_pixels"] = int(max_pixels)
        config["size"] = {**(config.get("size") or {}), "shortest_edge": int(min_pixels),
                          "longest_edge": int(max_pixels)}

    apply(cfg)
    _write_json_atomic(cfg_path, cfg)
    processor_path = model_dir / "processor_config.json"
    if processor_path.is_file():
        processor = json.loads(processor_path.read_text(encoding="utf-8"))
        if isinstance(processor.get("image_processor"), dict):
            apply(processor["image_processor"])
            _write_json_atomic(processor_path, processor)
    return cfg


def pin_image_processor(processor: Any, *, min_pixels: int, max_pixels: int) -> None:
    """Explicitly pin `min_pixels`, `max_pixels`, and `size` on `processor.image_processor`."""
    ip = getattr(processor, "image_processor", None)
    if ip is None:
        return
    if hasattr(ip, "min_pixels"):
        ip.min_pixels = int(min_pixels)
    if hasattr(ip, "max_pixels"):
        ip.max_pixels = int(max_pixels)
    size = getattr(ip, "size", None)
    if isinstance(size, dict):
        size["shortest_edge"] = int(min_pixels)
        size["longest_edge"] = int(max_pixels)
    elif hasattr(ip, "size"):
        try:
            ip.size = {"shortest_edge": int(min_pixels), "longest_edge": int(max_pixels)}
        except Exception:
            pass


def strip_special_tokens(text: str, tokenizer: Any) -> str:
    """Fallback special-token stripper matching tokenizer special tokens (longest first)."""
    tokens = list(getattr(tokenizer, "all_special_tokens", ()) or ())
    cleaned = str(text)
    for tok in sorted({t for t in tokens if isinstance(t, str) and t}, key=len, reverse=True):
        cleaned = cleaned.replace(tok, "")
    return cleaned


def decode_generated_tokens(
    tokenizer: Any, token_ids: list[int], fallback_text: str = ""
) -> tuple[str, str]:
    """Decode generated token IDs identically to Torch (`skip_special_tokens=True` & `False`).

    Returns `(raw_text_for_parser, raw_with_special_tokens)`.
    """
    if token_ids and hasattr(tokenizer, "decode"):
        raw_clean = str(tokenizer.decode(token_ids, skip_special_tokens=True))
        raw_full = str(tokenizer.decode(token_ids, skip_special_tokens=False))
        return raw_clean, raw_full
    raw_full = str(fallback_text)
    raw_clean = strip_special_tokens(raw_full, tokenizer)
    return raw_clean, raw_full


def _parse_crop_bounds(raw: Any) -> list[int]:
    c = _require_common()
    return [int(v) for v in c.parse_crop_bounds(raw)]


def _normalize_label(label: Any) -> str:
    return unicodedata.normalize("NFKC", str(label)).strip()


def _normalize_grid(grid: Any) -> list[int] | None:
    if grid is None:
        return None
    if hasattr(grid, "tolist"):
        grid = grid.tolist()
    if isinstance(grid, (list, tuple)) and grid and isinstance(grid[0], (list, tuple)):
        grid = grid[0]
    if not isinstance(grid, (list, tuple)) or len(grid) != 3:
        return None
    out = [int(x) for x in grid]
    return out if all(v > 0 for v in out) else None


def _marker_box(marker: dict[str, Any]) -> list[float]:
    box = marker.get("bbox_2d")
    if box is None:
        box = marker.get("box_2d")
    if box is None:
        box = marker.get("box")
    if box is None:
        raise KeyError(f"Marker missing bbox_2d/box_2d/box: {marker}")
    return [float(v) for v in box]


def _box_center(box: list[float]) -> tuple[float, float]:
    return (0.5 * (box[0] + box[2]), 0.5 * (box[1] + box[3]))


def _strip_key(receipt: dict[str, Any], idx: int) -> str:
    if receipt.get("strip_id") is not None:
        return str(receipt["strip_id"])
    if receipt.get("image_rel") is not None:
        return str(receipt["image_rel"])
    return f"{receipt.get('key', 'row')}_{receipt.get('page_index', idx)}_{receipt.get('row_index', idx)}"


def _extract_receipts_and_metrics(obj: Any) -> tuple[list[dict[str, Any]], dict[str, Any] | None]:
    if isinstance(obj, list):
        return obj, None
    if isinstance(obj, dict) and isinstance(obj.get("receipts"), list):
        return obj["receipts"], obj.get("metrics")
    raise ValueError("Expected a list of receipt dicts or a dict with a 'receipts' list")


def _receipt_has_valid_geometry(receipt: dict[str, Any]) -> bool:
    if receipt.get("pdf_markers") is None:
        return False
    if _normalize_grid(receipt.get("image_grid_thw")) is None:
        return False
    raw_bounds = receipt.get("crop_bounds")
    if raw_bounds is None:
        raw_bounds = receipt.get("bounds")
    if raw_bounds is None:
        return False
    try:
        cb = _parse_crop_bounds(raw_bounds)
    except (ValueError, TypeError):
        return False
    scan_size = receipt.get("scan_size")
    if not isinstance(scan_size, (list, tuple)) or len(scan_size) != 2:
        return False
    sw, sh = int(scan_size[0]), int(scan_size[1])
    if sw <= 0 or sh <= 0:
        return False
    return 0 <= cb[0] < cb[2] <= sw and 0 <= cb[1] < cb[3] <= sh


def _score_strip_fallback(
    pred_markers: list[dict[str, Any]],
    gt_markers: list[dict[str, Any]],
    *,
    tol_x_pt: float = 7.0,
    tol_y_pt: float = 5.0,
) -> tuple[int, int, int]:
    used_gt: set[int] = set()
    center_tp = 0
    for pm in pred_markers:
        plbl = _normalize_label(pm.get("label", ""))
        pcx, pcy = _box_center(_marker_box(pm))
        best_j = None
        best_dist = float("inf")
        for j, gm in enumerate(gt_markers):
            if j in used_gt or _normalize_label(gm.get("label", "")) != plbl:
                continue
            gcx, gcy = _box_center(_marker_box(gm))
            dx, dy = abs(pcx - gcx), abs(pcy - gcy)
            if dx <= tol_x_pt and dy <= tol_y_pt:
                dist = math.hypot(dx, dy)
                if dist < best_dist:
                    best_dist = dist
                    best_j = j
        if best_j is not None:
            used_gt.add(best_j)
            center_tp += 1
    return center_tp, len(pred_markers), len(gt_markers)


def _compute_center_f1_over_receipts(
    receipts: list[dict[str, Any]], *, tol_x_pt: float = 7.0, tol_y_pt: float = 5.0
) -> float | None:
    scored = 0
    all_pred: list[dict[str, Any]] = []
    all_gt: list[dict[str, Any]] = []
    for strip_idx, r in enumerate(receipts):
        gt = r.get("gt_pdf_markers")
        if gt is None:
            continue
        scored += 1
        pred = r.get("pdf_markers") or []
        for pm in pred:
            all_pred.append({"label": pm.get("label", ""), "bbox_2d": _marker_box(pm), "page": strip_idx})
        for gm in gt:
            all_gt.append({"label": gm.get("label", ""), "bbox_2d": _marker_box(gm), "page": strip_idx})
    if scored == 0:
        return None
    if common is not None and hasattr(common, "score_box_localization"):
        sc = common.score_box_localization(all_pred, all_gt, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt)
        return float(sc["center_f1"])
    gt_total = pred_total = center_tp = 0
    for r in receipts:
        gt = r.get("gt_pdf_markers")
        if gt is None:
            continue
        tp, pn, gn = _score_strip_fallback(r.get("pdf_markers") or [], gt, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt)
        center_tp += tp
        pred_total += pn
        gt_total += gn
    if gt_total == 0:
        return 1.0 if pred_total == 0 else 0.0
    if pred_total == 0 or center_tp == 0:
        return 0.0
    prec = center_tp / pred_total
    rec = center_tp / gt_total
    return 2.0 * prec * rec / (prec + rec)


def _index_receipts_detecting_dups(receipts: list[dict[str, Any]]) -> tuple[dict[str, dict[str, Any]], list[str]]:
    by_id: dict[str, dict[str, Any]] = {}
    dups: list[str] = []
    for i, r in enumerate(receipts):
        sid = _strip_key(r, i)
        if sid in by_id:
            if sid not in dups:
                dups.append(sid)
        else:
            by_id[sid] = r
    return by_id, dups


def _canonical_gt_signature(gt_markers: list[dict[str, Any]]) -> list[tuple[str, tuple[float, float, float, float]]]:
    sig = [
        (_normalize_label(m.get("label", "")), tuple(round(v, 4) for v in _marker_box(m)))
        for m in gt_markers
    ]
    return sorted(sig)


def _match_boxes_to_gt_indices(
    boxes: list[dict[str, Any]],
    gt_markers: list[dict[str, Any]],
    *,
    tol_x_pt: float = 7.0,
    tol_y_pt: float = 5.0,
) -> dict[int, int]:
    """Return 1-to-1 greedy nearest mapping `{pred_idx: gt_idx}` within center tolerance."""
    cands: list[tuple[float, int, int]] = []
    for pi, pm in enumerate(boxes):
        plbl = _normalize_label(pm.get("label", ""))
        pcx, pcy = _box_center(_marker_box(pm))
        for gi, gm in enumerate(gt_markers):
            if _normalize_label(gm.get("label", "")) != plbl:
                continue
            gcx, gcy = _box_center(_marker_box(gm))
            dx, dy = abs(pcx - gcx), abs(pcy - gcy)
            if dx <= tol_x_pt and dy <= tol_y_pt:
                cands.append((math.hypot(dx, dy), pi, gi))
    cands.sort()
    used_p: set[int] = set()
    used_g: set[int] = set()
    matched: dict[int, int] = {}
    for _dist, pi, gi in cands:
        if pi in used_p or gi in used_g:
            continue
        used_p.add(pi)
        used_g.add(gi)
        matched[pi] = gi
    return matched


def compare_receipts(
    mlx_input: Any,
    torch_input: Any,
    *,
    parity_tol_pt: float = 2.0,
    min_strips: int = 30,
    tol_x_pt: float = 7.0,
    tol_y_pt: float = 5.0,
    expected_strip_ids: list[str] | set[str] | tuple[str, ...] | None = None,
    require_gt: bool = True,
    parity_mode: str = "b7_strict",
) -> dict[str, Any]:
    """Compare MLX receipts against Torch receipts for B7 (strict pipeline) or B13 (quantization) parity.

    Modes:
      - `b7_strict` (default, B7 >=4 frozen positive-GT strips): preserves all strict checks
        (`grid_match_rate == 1.0`, zero unmatched boxes, unrounded `max_box_delta_pt < parity_tol_pt`,
        `matched_gt_tp_boxes >= 1`, no missing/dup/invalid/capped/geometry/GT issues).
      - `b13_quant` (B13 >=30 frozen held-out strips covering positives + hard-negative controls):
        enforces all structural hard gates (`compared_strips >= min_strips`, exact strip set equality,
        zero invalid/capped/geometry/GT issues, `grid_match_rate == 1.0`, `matched_gt_tp_boxes >= 1`),
        plus frozen downstream-click-tolerance quantization gates:
          - `mlx_hard_negative_fp <= torch_hard_negative_fp`
          - `median_box_delta_pt < 1.5`
          - `p90_box_delta_pt < 3.5`
          - `center_f1_delta >= -0.05`
          - `paired_center_losses <= paired_center_gains + 2`
          - `paired_box_agreement >= 0.90`

    Invalid statuses (every mode; W46.p23-mlx-parity-shared-invalid, measurement review 2026-12-16 pass 23):
    the gate measures whether MLX departs from the Torch reference, so a reference-side defect is not an MLX
    parity failure.
      - A strip invalid/error/capped on BOTH sides is excluded from pairing (no grid, geometry, box, F1 or
        hard-negative comparison) and reported in `shared_invalid_strips`. It still counts towards
        `compared_strips` and `min_strips`, which measure coverage of the frozen set; the schema rate itself
        is the separate Gate-3 check, not this one.
      - Status fails the gate only when MLX adds an invalid status Torch lacks (`mlx_only_invalid_statuses`).
      - A strip invalid on Torch alone stays paired and is reported in `torch_only_invalid_statuses`; its
        other checks (geometry, boxes, hard negatives) still apply.
    `mlx_invalid_statuses` / `torch_invalid_statuses` keep listing every invalid strip on each side.
    """
    if parity_mode not in VALID_PARITY_MODES:
        raise ValueError(f"Unsupported parity_mode {parity_mode!r}; expected one of {VALID_PARITY_MODES}")

    mlx_list, mlx_summary = _extract_receipts_and_metrics(mlx_input)
    torch_list, torch_summary = _extract_receipts_and_metrics(torch_input)

    mlx_by_id, duplicate_mlx_ids = _index_receipts_detecting_dups(mlx_list)
    torch_by_id, duplicate_torch_ids = _index_receipts_detecting_dups(torch_list)

    common_ids = [sid for sid in torch_by_id if sid in mlx_by_id]
    missing_in_torch = [sid for sid in mlx_by_id if sid not in torch_by_id]
    missing_in_mlx = [sid for sid in torch_by_id if sid not in mlx_by_id]

    duplicate_expected_ids: list[str] = []
    missing_from_expected_mlx: list[str] = []
    missing_from_expected_torch: list[str] = []
    unexpected_in_mlx: list[str] = []
    unexpected_in_torch: list[str] = []
    if expected_strip_ids is not None:
        exp_seen: set[str] = set()
        for raw_sid in expected_strip_ids:
            s = str(raw_sid)
            if s in exp_seen and s not in duplicate_expected_ids:
                duplicate_expected_ids.append(s)
            exp_seen.add(s)
        missing_from_expected_mlx = sorted(exp_seen - set(mlx_by_id))
        missing_from_expected_torch = sorted(exp_seen - set(torch_by_id))
        unexpected_in_mlx = sorted(set(mlx_by_id) - exp_seen)
        unexpected_in_torch = sorted(set(torch_by_id) - exp_seen)

    grid_matches = 0
    grid_mismatches: list[dict[str, Any]] = []
    raw_matches = 0
    status_matches = 0
    mlx_invalid_statuses: list[dict[str, Any]] = []
    torch_invalid_statuses: list[dict[str, Any]] = []
    invalid_geometry_strips: list[dict[str, Any]] = []
    missing_gt_strips: list[str] = []
    gt_mismatch_strips: list[str] = []
    box_deltas: list[float] = []
    center_deltas: list[float] = []
    unmatched_mlx_boxes = 0
    unmatched_torch_boxes = 0
    positive_gt_strips = 0
    positive_gt_boxes = 0
    negative_gt_strips = 0
    matched_boxes_on_positive_strips = 0
    matched_gt_tp_boxes = 0
    mlx_gt_center_tp = 0
    torch_gt_center_tp = 0
    paired_center_gains = 0
    paired_center_losses = 0
    mlx_hard_negative_fp = 0
    torch_hard_negative_fp = 0
    newly_incorrect_hn = 0
    gt_anchored_center_deltas: list[float] = []
    catastrophic_displacements: list[dict[str, Any]] = []
    per_symbol_losses: dict[str, int] = {}
    per_layout_losses: dict[str, int] = {}

    paired_mlx: list[dict[str, Any]] = []
    paired_torch: list[dict[str, Any]] = []
    shared_invalid_strips: list[dict[str, Any]] = []
    mlx_only_invalid_statuses: list[dict[str, Any]] = []
    torch_only_invalid_statuses: list[dict[str, Any]] = []
    paired_ids: list[str] = []

    for sid in common_ids:
        mr = mlx_by_id[sid]
        tr = torch_by_id[sid]
        mst = str(mr.get("status", "unknown"))
        tst = str(tr.get("status", "unknown"))
        m_bad = mst not in VALID_NON_ERROR_STATUSES or bool(mr.get("capped"))
        t_bad = tst not in VALID_NON_ERROR_STATUSES or bool(tr.get("capped"))
        m_row = {"strip_id": sid, "status": mst, "capped": bool(mr.get("capped"))}
        t_row = {"strip_id": sid, "status": tst, "capped": bool(tr.get("capped"))}
        if m_bad:
            mlx_invalid_statuses.append(m_row)
        if t_bad:
            torch_invalid_statuses.append(t_row)
        if m_bad and t_bad:
            # Shared defect: excluded from pairing, reported (see docstring).
            shared_invalid_strips.append({"strip_id": sid, "mlx_status": mst, "torch_status": tst,
                                          "mlx_capped": m_row["capped"], "torch_capped": t_row["capped"]})
            continue
        if m_bad:
            mlx_only_invalid_statuses.append(m_row)
        if t_bad:
            torch_only_invalid_statuses.append(t_row)
        paired_ids.append(sid)
        paired_mlx.append(mr)
        paired_torch.append(tr)

        m_geom_ok = _receipt_has_valid_geometry(mr)
        t_geom_ok = _receipt_has_valid_geometry(tr)
        if not (m_geom_ok and t_geom_ok):
            invalid_geometry_strips.append({"strip_id": sid, "mlx_geom_ok": m_geom_ok, "torch_geom_ok": t_geom_ok})

        mg = _normalize_grid(mr.get("image_grid_thw"))
        tg = _normalize_grid(tr.get("image_grid_thw"))
        if mg is not None and mg == tg:
            grid_matches += 1
        else:
            grid_mismatches.append({"strip_id": sid, "mlx_grid": mg, "torch_grid": tg})

        if mr.get("raw_text") == tr.get("raw_text"):
            raw_matches += 1
        if mst == tst:
            status_matches += 1

        m_gt = mr.get("gt_pdf_markers")
        t_gt = tr.get("gt_pdf_markers")
        gt_eff: list[dict[str, Any]] | None = None
        if m_gt is None or t_gt is None:
            missing_gt_strips.append(sid)
            gt_eff = m_gt if m_gt is not None else t_gt
        else:
            if _canonical_gt_signature(m_gt) != _canonical_gt_signature(t_gt):
                gt_mismatch_strips.append(sid)
            gt_eff = m_gt

        m_boxes = mr.get("pdf_markers") or []
        t_boxes = tr.get("pdf_markers") or []
        if isinstance(gt_eff, list):
            if len(gt_eff) > 0:
                positive_gt_strips += 1
                positive_gt_boxes += len(gt_eff)
            else:
                negative_gt_strips += 1
                mlx_hard_negative_fp += len(m_boxes)
                torch_hard_negative_fp += len(t_boxes)
                if len(m_boxes) > len(t_boxes):
                    newly_incorrect_hn += len(m_boxes) - len(t_boxes)

        m_gt_map = _match_boxes_to_gt_indices(m_boxes, gt_eff, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt) if gt_eff else {}
        t_gt_map = _match_boxes_to_gt_indices(t_boxes, gt_eff, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt) if gt_eff else {}
        mlx_gt_center_tp += len(m_gt_map)
        torch_gt_center_tp += len(t_gt_map)
        layout_tag = str(tr.get("layout") or mr.get("layout") or tr.get("stratum") or "unknown")
        if gt_eff:
            m_hit_gts = set(m_gt_map.values())
            t_hit_gts = set(t_gt_map.values())
            paired_center_gains += len(m_hit_gts - t_hit_gts)
            lost_gts = t_hit_gts - m_hit_gts
            paired_center_losses += len(lost_gts)
            for gi in lost_gts:
                sym = _normalize_label(gt_eff[gi].get("label", "")) or "?"
                per_symbol_losses[sym] = per_symbol_losses.get(sym, 0) + 1
                per_layout_losses[layout_tag] = per_layout_losses.get(layout_tag, 0) + 1

            # GT-anchored pairing (b13_v3_strict): pair MLX and Torch predictions through the
            # same ground-truth marker index `gi`, preventing greedy same-label swaps across 100+ pt.
            m_by_gt = {gi: mi for mi, gi in m_gt_map.items()}
            t_by_gt = {gi: ti for ti, gi in t_gt_map.items()}
            for gi in sorted(set(m_by_gt) & set(t_by_gt)):
                mcx, mcy = _box_center(_marker_box(m_boxes[m_by_gt[gi]]))
                tcx, tcy = _box_center(_marker_box(t_boxes[t_by_gt[gi]]))
                cd = math.hypot(mcx - tcx, mcy - tcy)
                gt_anchored_center_deltas.append(cd)
                if cd > B13_V3_MAX_DISPLACEMENT_PT:
                    sym = _normalize_label(gt_eff[gi].get("label", "")) or "?"
                    catastrophic_displacements.append({
                        "strip_id": sid,
                        "gt_index": gi,
                        "label": sym,
                        "layout": layout_tag,
                        "center_delta_pt": round(cd, 4),
                    })
                    per_symbol_losses[sym] = per_symbol_losses.get(sym, 0) + 1
                    per_layout_losses[layout_tag] = per_layout_losses.get(layout_tag, 0) + 1
                    paired_center_losses += 1

        candidates: list[tuple[float, float, int, int]] = []
        for mi, mb in enumerate(m_boxes):
            mlbl = _normalize_label(mb.get("label", ""))
            mbox = _marker_box(mb)
            mcx, mcy = _box_center(mbox)
            for ti, tb in enumerate(t_boxes):
                if _normalize_label(tb.get("label", "")) != mlbl:
                    continue
                tbox = _marker_box(tb)
                tcx, tcy = _box_center(tbox)
                edge_delta = max(abs(a - b) for a, b in zip(mbox, tbox))
                center_delta = math.hypot(mcx - tcx, mcy - tcy)
                candidates.append((edge_delta, center_delta, mi, ti))
        candidates.sort()
        used_m: set[int] = set()
        used_t: set[int] = set()
        for edge_delta, center_delta, mi, ti in candidates:
            if mi in used_m or ti in used_t:
                continue
            used_m.add(mi)
            used_t.add(ti)
            box_deltas.append(edge_delta)
            center_deltas.append(center_delta)
            if isinstance(gt_eff, list) and len(gt_eff) > 0:
                matched_boxes_on_positive_strips += 1
                if (
                    edge_delta < float(parity_tol_pt)
                    and mi in m_gt_map
                    and ti in t_gt_map
                    and m_gt_map[mi] == t_gt_map[ti]
                ):
                    matched_gt_tp_boxes += 1
        unmatched_mlx_boxes += len(m_boxes) - len(used_m)
        unmatched_torch_boxes += len(t_boxes) - len(used_t)

    n = len(common_ids)
    n_paired = len(paired_ids)
    compared_boxes = len(box_deltas)
    grid_match_rate = (grid_matches / n_paired) if n_paired else None
    raw_match_rate = round(raw_matches / n_paired, 6) if n_paired else None
    status_match_rate = round(status_matches / n_paired, 6) if n_paired else None
    # Keep unrounded floats for strict threshold comparisons.
    max_box_delta = float(max(box_deltas)) if box_deltas else None
    med_box_delta = float(statistics.median(box_deltas)) if box_deltas else None
    p90_box_delta = float(percentile(box_deltas, 90.0)) if box_deltas else None
    max_center_delta = float(max(center_deltas)) if center_deltas else None
    med_center_delta = float(statistics.median(center_deltas)) if center_deltas else None
    p90_center_delta = float(percentile(center_deltas, 90.0)) if center_deltas else None
    paired_box_agreement = compared_boxes / max(1, compared_boxes + max(unmatched_mlx_boxes, unmatched_torch_boxes))

    mlx_f1 = _compute_center_f1_over_receipts(paired_mlx, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt)
    torch_f1 = _compute_center_f1_over_receipts(paired_torch, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt)
    if mlx_f1 is None and isinstance(mlx_summary, dict) and mlx_summary.get("center_f1") is not None:
        mlx_f1 = float(mlx_summary["center_f1"])
    if torch_f1 is None and isinstance(torch_summary, dict) and torch_summary.get("center_f1") is not None:
        torch_f1 = float(torch_summary["center_f1"])
    center_f1_delta_raw = (mlx_f1 - torch_f1) if (mlx_f1 is not None and torch_f1 is not None) else None
    center_f1_delta = round(center_f1_delta_raw, 6) if center_f1_delta_raw is not None else None

    failure_reasons: list[str] = []
    if duplicate_expected_ids:
        failure_reasons.append(f"duplicate strip_ids in expected_strip_ids: {duplicate_expected_ids[:5]}")
    if duplicate_mlx_ids:
        failure_reasons.append(f"duplicate strip_ids in MLX receipts: {duplicate_mlx_ids[:5]}")
    if duplicate_torch_ids:
        failure_reasons.append(f"duplicate strip_ids in Torch receipts: {duplicate_torch_ids[:5]}")
    if missing_from_expected_mlx:
        failure_reasons.append(
            f"MLX missing {len(missing_from_expected_mlx)} frozen expected strips: {missing_from_expected_mlx[:5]}"
        )
    if missing_from_expected_torch:
        failure_reasons.append(
            f"Torch missing {len(missing_from_expected_torch)} frozen expected strips: {missing_from_expected_torch[:5]}"
        )
    if unexpected_in_mlx:
        failure_reasons.append(f"MLX has {len(unexpected_in_mlx)} unexpected strips: {unexpected_in_mlx[:5]}")
    if unexpected_in_torch:
        failure_reasons.append(f"Torch has {len(unexpected_in_torch)} unexpected strips: {unexpected_in_torch[:5]}")
    if missing_in_mlx:
        failure_reasons.append(f"missing {len(missing_in_mlx)} strips in MLX receipts: {missing_in_mlx[:5]}")
    if missing_in_torch:
        failure_reasons.append(f"extra {len(missing_in_torch)} strips in MLX not in Torch: {missing_in_torch[:5]}")
    if len(torch_by_id) < int(min_strips) or n < int(min_strips):
        failure_reasons.append(f"insufficient strips compared: {n} < min_strips={int(min_strips)}")
    if mlx_only_invalid_statuses:
        failure_reasons.append(
            f"MLX adds {len(mlx_only_invalid_statuses)} invalid/error/capped statuses Torch lacks: "
            f"{[r['strip_id'] for r in mlx_only_invalid_statuses][:5]}"
        )
    if n and not n_paired:
        failure_reasons.append("no strips left to pair: every compared strip is invalid on both sides")
    if invalid_geometry_strips:
        failure_reasons.append(f"{len(invalid_geometry_strips)} strips missing valid geometry")
    if grid_mismatches or grid_match_rate != 1.0:
        failure_reasons.append(f"image_grid_thw mismatch on {len(grid_mismatches)}/{n_paired} paired strips")
    if require_gt:
        if missing_gt_strips:
            failure_reasons.append(
                f"{len(missing_gt_strips)} strips missing gt_pdf_markers on MLX or Torch: {missing_gt_strips[:5]}"
            )
        if gt_mismatch_strips:
            failure_reasons.append(
                f"{len(gt_mismatch_strips)} strips have mismatched gt_pdf_markers between MLX and Torch: {gt_mismatch_strips[:5]}"
            )
        if positive_gt_boxes < 1:
            failure_reasons.append("positive_gt_boxes == 0 (parity split must contain >= 1 positive GT box)")
        if matched_gt_tp_boxes < 1:
            failure_reasons.append(
                "matched_gt_tp_boxes == 0 (need >= 1 true-positive GT marker matched by BOTH Torch and MLX)"
            )
        if mlx_f1 is None or mlx_f1 <= 0.0 or torch_f1 is None or torch_f1 <= 0.0:
            failure_reasons.append(
                f"non-positive localization F1 on parity split: mlx_center_f1={mlx_f1}, torch_center_f1={torch_f1}"
            )
    if compared_boxes < 1:
        failure_reasons.append("compared_boxes == 0 (need >= 1 matched positive box; undefined box delta fails)")

    if parity_mode == "b7_strict":
        if unmatched_mlx_boxes != 0 or unmatched_torch_boxes != 0:
            failure_reasons.append(
                f"unmatched predicted boxes: mlx={unmatched_mlx_boxes}, torch={unmatched_torch_boxes}"
            )
        if max_box_delta is None or not (max_box_delta < float(parity_tol_pt)):
            failure_reasons.append(
                f"unrounded max_box_delta_pt={max_box_delta} >= parity_tol_pt={float(parity_tol_pt)}"
            )
    elif parity_mode == "b13_v3_strict":
        # GT-anchored strict quantization parity: also catch any non-GT-matched displacement > 4.0 pt.
        all_v3_center_deltas = list(gt_anchored_center_deltas)
        worst_case_disp = float(max(max(all_v3_center_deltas, default=0.0), max(center_deltas, default=0.0))) if (all_v3_center_deltas or center_deltas) else None
        v3_med = float(statistics.median(all_v3_center_deltas)) if all_v3_center_deltas else None
        v3_p90 = float(percentile(all_v3_center_deltas, 90.0)) if all_v3_center_deltas else None
        for cd in center_deltas:
            if cd > B13_V3_MAX_DISPLACEMENT_PT and not any(
                abs(c["center_delta_pt"] - round(cd, 4)) < 1e-4 for c in catastrophic_displacements
            ):
                catastrophic_displacements.append({
                    "strip_id": "<paired_pred>",
                    "gt_index": None,
                    "label": "?",
                    "layout": "unknown",
                    "center_delta_pt": round(cd, 4),
                })
        if catastrophic_displacements:
            failure_reasons.append(
                f"catastrophic displacements (> {B13_V3_MAX_DISPLACEMENT_PT} pt): "
                f"{len(catastrophic_displacements)} (worst={worst_case_disp:.2f} pt)"
            )
        if newly_incorrect_hn > 0 or mlx_hard_negative_fp > torch_hard_negative_fp:
            failure_reasons.append(
                f"newly incorrect hard negatives: newly_incorrect_hn={newly_incorrect_hn}, "
                f"mlx_hard_negative_fp={mlx_hard_negative_fp} > torch_hard_negative_fp={torch_hard_negative_fp}"
            )
        if v3_med is None or not (v3_med <= B13_V3_MAX_MEDIAN_CENTER_DELTA_PT):
            failure_reasons.append(
                f"gt_anchored_median_center_delta_pt={v3_med} > {B13_V3_MAX_MEDIAN_CENTER_DELTA_PT}"
            )
        if v3_p90 is None or not (v3_p90 <= B13_V3_MAX_P90_CENTER_DELTA_PT):
            failure_reasons.append(
                f"gt_anchored_p90_center_delta_pt={v3_p90} > {B13_V3_MAX_P90_CENTER_DELTA_PT}"
            )
        if center_f1_delta_raw is None or not (center_f1_delta_raw >= B13_V3_MIN_CENTER_F1_DELTA):
            failure_reasons.append(
                f"center_f1_delta={center_f1_delta_raw} < {B13_V3_MIN_CENTER_F1_DELTA}"
            )
    else:  # b13_quant
        if mlx_hard_negative_fp > torch_hard_negative_fp:
            failure_reasons.append(
                f"hard-negative FP regression: mlx_hard_negative_fp={mlx_hard_negative_fp} > "
                f"torch_hard_negative_fp={torch_hard_negative_fp}"
            )
        if med_box_delta is None or not (med_box_delta < B13_MAX_MEDIAN_BOX_DELTA_PT):
            failure_reasons.append(
                f"median_box_delta_pt={med_box_delta} >= {B13_MAX_MEDIAN_BOX_DELTA_PT}"
            )
        if p90_box_delta is None or not (p90_box_delta < B13_MAX_P90_BOX_DELTA_PT):
            failure_reasons.append(
                f"p90_box_delta_pt={p90_box_delta} >= {B13_MAX_P90_BOX_DELTA_PT}"
            )
        if center_f1_delta_raw is None or not (center_f1_delta_raw >= B13_MIN_CENTER_F1_DELTA):
            failure_reasons.append(
                f"center_f1_delta={center_f1_delta_raw} < {B13_MIN_CENTER_F1_DELTA}"
            )
        if paired_center_losses > paired_center_gains + B13_MAX_PAIRED_LOSS_EXCESS:
            failure_reasons.append(
                f"paired_center_losses={paired_center_losses} > "
                f"paired_center_gains + {B13_MAX_PAIRED_LOSS_EXCESS} ({paired_center_gains + B13_MAX_PAIRED_LOSS_EXCESS})"
            )
        if paired_box_agreement < B13_MIN_PAIRED_BOX_AGREEMENT:
            failure_reasons.append(
                f"paired_box_agreement={paired_box_agreement:.4f} < {B13_MIN_PAIRED_BOX_AGREEMENT}"
            )

    return {
        "parity_mode": parity_mode,
        "compared_strips": n,
        "min_strips": int(min_strips),
        "duplicate_mlx_ids": duplicate_mlx_ids,
        "duplicate_torch_ids": duplicate_torch_ids,
        "missing_from_expected_mlx": missing_from_expected_mlx,
        "missing_from_expected_torch": missing_from_expected_torch,
        "unexpected_in_mlx": unexpected_in_mlx,
        "unexpected_in_torch": unexpected_in_torch,
        "missing_in_torch": missing_in_torch,
        "missing_in_mlx": missing_in_mlx,
        "mlx_invalid_statuses": mlx_invalid_statuses,
        "torch_invalid_statuses": torch_invalid_statuses,
        "paired_strips": n_paired,
        "shared_invalid_strips": shared_invalid_strips,
        "mlx_only_invalid_statuses": mlx_only_invalid_statuses,
        "torch_only_invalid_statuses": torch_only_invalid_statuses,
        "invalid_geometry_strips": invalid_geometry_strips,
        "missing_gt_strips": missing_gt_strips,
        "gt_mismatch_strips": gt_mismatch_strips,
        "positive_gt_strips": positive_gt_strips,
        "positive_gt_boxes": positive_gt_boxes,
        "negative_gt_strips": negative_gt_strips,
        "grid_matches": grid_matches,
        "grid_match_rate": round(grid_match_rate, 6) if grid_match_rate is not None else None,
        "grid_mismatches": grid_mismatches,
        "exact_raw_text_match_rate": raw_match_rate,
        "status_match_rate": status_match_rate,
        "compared_boxes": compared_boxes,
        "matched_pred_boxes": compared_boxes,
        "matched_boxes_on_positive_strips": matched_boxes_on_positive_strips,
        "matched_gt_tp_boxes": matched_gt_tp_boxes,
        "mlx_gt_center_tp": mlx_gt_center_tp,
        "torch_gt_center_tp": torch_gt_center_tp,
        "paired_center_gains": paired_center_gains,
        "paired_center_losses": paired_center_losses,
        "mlx_hard_negative_fp": mlx_hard_negative_fp,
        "torch_hard_negative_fp": torch_hard_negative_fp,
        "newly_incorrect_hn": newly_incorrect_hn,
        "gt_anchored_compared_boxes": len(gt_anchored_center_deltas),
        "gt_anchored_median_center_delta_pt": float(statistics.median(gt_anchored_center_deltas)) if gt_anchored_center_deltas else None,
        "gt_anchored_p90_center_delta_pt": float(percentile(gt_anchored_center_deltas, 90.0)) if gt_anchored_center_deltas else None,
        "worst_case_displacement_pt": float(max(max(gt_anchored_center_deltas, default=0.0), max(center_deltas, default=0.0))) if (gt_anchored_center_deltas or center_deltas) else None,
        "catastrophic_displacements": catastrophic_displacements,
        "per_symbol_losses": per_symbol_losses,
        "per_layout_losses": per_layout_losses,
        "paired_box_agreement": paired_box_agreement,
        "unmatched_mlx_boxes": unmatched_mlx_boxes,
        "unmatched_torch_boxes": unmatched_torch_boxes,
        "max_box_delta_pt": max_box_delta,
        "median_box_delta_pt": med_box_delta,
        "p90_box_delta_pt": p90_box_delta,
        "max_center_delta_pt": max_center_delta,
        "median_center_delta_pt": med_center_delta,
        "p90_center_delta_pt": p90_center_delta,
        "mlx_center_f1": round(mlx_f1, 6) if mlx_f1 is not None else None,
        "torch_center_f1": round(torch_f1, 6) if torch_f1 is not None else None,
        "center_f1_delta": center_f1_delta,
        "parity_tol_pt": float(parity_tol_pt),
        "failure_reasons": failure_reasons,
        "parity_passed": len(failure_reasons) == 0,
    }


def _folder_bytes(folder: Path) -> int:
    return sum(p.stat().st_size for p in folder.rglob("*") if p.is_file())


def _write_json_atomic(path: Path, payload: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    os.replace(tmp, path)


# ---------------------------------------------------------------------------
# Direct in-memory PEFT LoRA merge + disk-space guard (zero BF16 merged/ copy)
# ---------------------------------------------------------------------------

DEFAULT_Q_GROUP_SIZE = 64
DEFAULT_Q_MODE = "affine"
VALID_MLX_BITS = (4, 6, 8)

# Mixed-precision recipes (W52.note-link-v3-mlx-bitwidth): a low-bit body with chosen
# language-model projections kept at a higher width. Vision modules stay unquantized as in
# every other build (`skip_multimodal_module`).
#   4-8attn: every self-attention q/k/v/o projection plus the (tied) token embedding at 8-bit.
#   4-8edge: mlx-lm's `mixed_4_8` layout: v_proj and down_proj at 8-bit in the first and last
#            eighth of the layers and every third layer between, plus the embedding / lm_head.
MIXED_QUANT_RECIPES: dict[str, dict[str, Any]] = {
    "4-8attn": {"base_bits": 4, "high_bits": 8, "layout": "attn"},
    "4-8edge": {"base_bits": 4, "high_bits": 8, "layout": "edge"},
}
_ATTN_PROJ_RE = re.compile(r"\.self_attn\.(q_proj|k_proj|v_proj|o_proj)$")
_LAYER_IDX_RE = re.compile(r"\.layers\.(\d+)\.")


def mixed_quant_override(recipe: str, path: str, num_layers: int | None) -> dict[str, Any] | None:
    """Return per-module quantization params when `recipe` keeps `path` at its high width, else None."""
    spec = MIXED_QUANT_RECIPES[recipe]
    high = {"group_size": DEFAULT_Q_GROUP_SIZE, "bits": int(spec["high_bits"]), "mode": DEFAULT_Q_MODE}
    if path.endswith("embed_tokens") or path.endswith("lm_head"):
        return high
    if spec["layout"] == "attn":
        return high if _ATTN_PROJ_RE.search(path) else None
    if spec["layout"] == "edge":
        if not (path.endswith(".self_attn.v_proj") or path.endswith(".mlp.down_proj")):
            return None
        m = _LAYER_IDX_RE.search(path)
        if m is None or not num_layers:
            return None
        idx = int(m.group(1))
        n = int(num_layers)
        use_more = idx < n // 8 or idx >= 7 * n // 8 or (idx - n // 8) % 3 == 2
        return high if use_more else None
    raise ValueError(f"unknown mixed recipe layout: {spec['layout']}")


def mlx_build_specs(bits: list[int], mixed: list[str] | None) -> list[dict[str, Any]]:
    """Ordered build list: uniform widths first, then mixed recipes, each with its output dir name."""
    specs: list[dict[str, Any]] = [
        {"name": f"mlx-{b}bit", "bits": int(b), "recipe": None} for b in sorted({int(b) for b in bits})
    ]
    for r in dict.fromkeys(mixed or []):
        if r not in MIXED_QUANT_RECIPES:
            raise SystemExit(f"unknown --mixed recipe {r!r}; choose from {sorted(MIXED_QUANT_RECIPES)}")
        specs.append({"name": f"mlx-mixed-{r}", "bits": int(MIXED_QUANT_RECIPES[r]["base_bits"]), "recipe": r})
    return specs
_PEFT_LORA_KEY_RE = re.compile(
    r"^(?P<prefix>.+)\.(?P<ab>lora_A|lora_B)(?:\.(?P<adapter>[^.]+))?\.weight$"
)


def _strip_peft_wrapper_prefix(module_name: str) -> str:
    name = module_name.strip()
    while name.startswith("base_model.model."):
        name = name[len("base_model.model.") :]
    if name.startswith("base_model."):
        name = name[len("base_model.") :]
    return name


def _candidate_mlx_weight_keys(peft_module: str) -> list[str]:
    """Generate ordered candidate MLX parameter weight keys for a stripped PEFT module path."""
    mod = _strip_peft_wrapper_prefix(peft_module)
    raw_cands: list[str] = [f"{mod}.weight"]

    if mod.startswith("model.language_model.visual."):
        rest = mod[len("model.language_model.visual.") :]
        raw_cands.append(f"vision_tower.{rest}.weight")
    elif mod.startswith("model.language_model."):
        rest = mod[len("model.language_model.") :]
        raw_cands.append(f"language_model.model.{rest}.weight")
    elif mod.startswith("model.visual."):
        rest = mod[len("model.visual.") :]
        raw_cands.append(f"vision_tower.{rest}.weight")
    elif mod.startswith("visual."):
        rest = mod[len("visual.") :]
        raw_cands.append(f"vision_tower.{rest}.weight")
    elif mod.startswith("model."):
        rest = mod[len("model.") :]
        raw_cands.append(f"language_model.model.{rest}.weight")
    elif mod == "lm_head":
        raw_cands.append("language_model.lm_head.weight")
    elif mod.startswith("language_model.model."):
        rest = mod[len("language_model.model.") :]
        raw_cands.append(f"model.language_model.{rest}.weight")
        raw_cands.append(f"model.{rest}.weight")
    elif mod.startswith("vision_tower."):
        rest = mod[len("vision_tower.") :]
        raw_cands.append(f"model.visual.{rest}.weight")
        raw_cands.append(f"visual.{rest}.weight")

    seen: set[str] = set()
    out: list[str] = []
    for k in raw_cands:
        if k not in seen:
            seen.add(k)
            out.append(k)
    return out


def _lookup_peft_pattern(
    pattern_map: dict[str, Any] | None,
    peft_module: str,
    resolved_module: str,
    default_value: Any,
) -> Any:
    """Resolve PEFT `rank_pattern` / `alpha_pattern` matching exact, dotted-suffix, or full regex."""
    if not pattern_map:
        return default_value
    candidates = [peft_module]
    if resolved_module != peft_module:
        candidates.append(resolved_module)

    for cand in candidates:
        if cand in pattern_map:
            return pattern_map[cand]

    # Prefer longer (more specific) pattern keys on suffix/regex matches.
    for pat in sorted(pattern_map.keys(), key=len, reverse=True):
        val = pattern_map[pat]
        for cand in candidates:
            if cand.endswith(f".{pat}"):
                return val
            try:
                if re.fullmatch(pat, cand) is not None or re.match(rf".*\.{pat}$", cand) is not None:
                    return val
            except re.error:
                continue
    return default_value


def _is_mlx_array(arr: Any) -> bool:
    return type(arr).__module__.startswith("mlx.")


def _merge_delta_float32(
    base_w: Any, lora_a: Any, lora_b: Any, scale: float, *, eager_eval: bool = True
) -> Any:
    """Compute `(W.float32 + scale * (B.float32 @ A.float32)).astype(W.dtype)` for MLX or NumPy."""
    if _is_mlx_array(base_w) or _is_mlx_array(lora_a) or _is_mlx_array(lora_b):
        import mlx.core as mx

        w = base_w if _is_mlx_array(base_w) else mx.array(base_w)
        a = lora_a if _is_mlx_array(lora_a) else mx.array(lora_a)
        b = lora_b if _is_mlx_array(lora_b) else mx.array(lora_b)
        if not mx.issubdtype(w.dtype, mx.floating):
            raise ValueError(f"Base weight must have floating dtype for LoRA merge, got {w.dtype}")
        delta = b.astype(mx.float32) @ a.astype(mx.float32)
        merged = (w.astype(mx.float32) + mx.array(float(scale), dtype=mx.float32) * delta).astype(w.dtype)
        if eager_eval:
            mx.eval(merged)
        return merged

    import numpy as np

    w = np.asarray(base_w)
    a = np.asarray(lora_a)
    b = np.asarray(lora_b)
    if not np.issubdtype(w.dtype, np.floating):
        raise ValueError(f"Base weight must have floating dtype for LoRA merge, got {w.dtype}")
    delta = b.astype(np.float32) @ a.astype(np.float32)
    return (w.astype(np.float32) + np.float32(scale) * delta).astype(w.dtype)


def merge_peft_lora_into_weights(
    base_weights: dict[str, Any],
    adapter_weights: dict[str, Any],
    adapter_config: dict[str, Any],
    *,
    stats_out: dict[str, Any] | None = None,
    eager_eval: bool = True,
) -> dict[str, Any]:
    """Merge PEFT LoRA weights directly into a flat MLX/HF base weight dict in float32.

    Hard-fails loudly (`ValueError`) on unsupported PEFT features (DoRA, `modules_to_save`,
    `fan_in_fan_out`, `lora_bias`, embedding LoRA), unpaired `lora_A`/`lora_B` tensors,
    unmatched/ambiguous target keys, or rank/shape mismatches.
    """
    if not isinstance(adapter_config, dict):
        raise ValueError("adapter_config must be a dict")
    peft_type = adapter_config.get("peft_type", "LORA")
    if str(peft_type).upper() != "LORA":
        raise ValueError(f"Unsupported peft_type {peft_type!r}; only 'LORA' is supported")
    if adapter_config.get("use_dora"):
        raise ValueError("Unsupported PEFT feature: DoRA (use_dora=True) is not supported in direct MLX merge")
    if adapter_config.get("modules_to_save"):
        raise ValueError(
            f"Unsupported PEFT feature: modules_to_save={adapter_config.get('modules_to_save')!r} "
            "is not supported in direct MLX merge"
        )
    if adapter_config.get("fan_in_fan_out"):
        raise ValueError("Unsupported PEFT feature: fan_in_fan_out=True is not supported in direct MLX merge")
    if adapter_config.get("lora_bias"):
        raise ValueError("Unsupported PEFT feature: lora_bias=True is not supported in direct MLX merge")

    default_r = adapter_config.get("r")
    default_alpha = adapter_config.get("lora_alpha")
    if default_r is None or isinstance(default_r, bool) or int(default_r) <= 0:
        raise ValueError(f"Invalid LoRA rank r={default_r!r} in adapter_config")
    if default_alpha is None or isinstance(default_alpha, bool):
        raise ValueError(f"Invalid LoRA lora_alpha={default_alpha!r} in adapter_config")
    default_r = int(default_r)
    default_alpha = float(default_alpha)
    use_rslora = bool(adapter_config.get("use_rslora", False))
    rank_pattern = adapter_config.get("rank_pattern") or {}
    alpha_pattern = adapter_config.get("alpha_pattern") or {}
    if not isinstance(rank_pattern, dict) or not isinstance(alpha_pattern, dict):
        raise ValueError("rank_pattern and alpha_pattern in adapter_config must be dicts")

    if not adapter_weights:
        raise ValueError("Adapter contains no weight tensors to merge")

    pairs: dict[str, dict[str, Any]] = {}
    adapter_names_seen: set[str | None] = set()
    for raw_key, tensor in adapter_weights.items():
        if "lora_magnitude_vector" in raw_key:
            raise ValueError(f"Unsupported DoRA tensor in adapter_weights: {raw_key!r}")
        if "modules_to_save" in raw_key:
            raise ValueError(f"Unsupported modules_to_save tensor in adapter_weights: {raw_key!r}")
        if "lora_embedding_" in raw_key:
            raise ValueError(f"Unsupported embedding LoRA tensor in adapter_weights: {raw_key!r}")
        m = _PEFT_LORA_KEY_RE.match(raw_key)
        if m is None:
            raise ValueError(f"Unrecognized or unsupported adapter tensor key: {raw_key!r}")
        peft_mod = _strip_peft_wrapper_prefix(m.group("prefix"))
        ab = m.group("ab")
        aname = m.group("adapter")
        adapter_names_seen.add(aname)
        if len(adapter_names_seen) > 1:
            raise ValueError(f"Multiple adapter namespaces in adapter_weights are not supported: {sorted(map(str, adapter_names_seen))}")
        entry = pairs.setdefault(peft_mod, {})
        if ab in entry:
            raise ValueError(f"Duplicate {ab} tensor for module {peft_mod!r} (key {raw_key!r})")
        entry[ab] = (raw_key, tensor)

    # Verify every pair has both lora_A and lora_B before modifying any weight.
    for peft_mod, entry in sorted(pairs.items()):
        if "lora_A" not in entry or "lora_B" not in entry:
            present = sorted(entry.keys())
            raise ValueError(f"Unpaired LoRA tensors for module {peft_mod!r}: only found {present}")

    merged = dict(base_weights)
    merged_keys: list[str] = []
    seen_targets: dict[str, str] = {}

    for peft_mod in sorted(pairs.keys()):
        a_key, a_tensor = pairs[peft_mod]["lora_A"]
        b_key, b_tensor = pairs[peft_mod]["lora_B"]

        cands = _candidate_mlx_weight_keys(peft_mod)
        matches = [k for k in cands if k in merged]
        if not matches:
            raise ValueError(
                f"LoRA module {peft_mod!r} ({a_key}, {b_key}) did not match any base weight tensor "
                f"(tried {cands})"
            )
        if len(matches) > 1:
            raise ValueError(
                f"LoRA module {peft_mod!r} ambiguously matched multiple base weight tensors: {matches}"
            )
        target_key = matches[0]
        if target_key in seen_targets:
            raise ValueError(
                f"Multiple LoRA modules ({seen_targets[target_key]!r} and {peft_mod!r}) mapped to {target_key!r}"
            )
        seen_targets[target_key] = peft_mod

        base_w = merged[target_key]
        if len(base_w.shape) != 2 or len(a_tensor.shape) != 2 or len(b_tensor.shape) != 2:
            raise ValueError(
                f"Expected 2D matrices for {target_key!r}: W={base_w.shape}, A={a_tensor.shape}, B={b_tensor.shape}"
            )

        resolved_mod = target_key[: -len(".weight")] if target_key.endswith(".weight") else target_key
        r_eff = int(_lookup_peft_pattern(rank_pattern, peft_mod, resolved_mod, default_r))
        alpha_eff = float(_lookup_peft_pattern(alpha_pattern, peft_mod, resolved_mod, default_alpha))
        if r_eff <= 0:
            raise ValueError(f"Invalid effective rank r={r_eff} for module {peft_mod!r}")

        if a_tensor.shape[0] != r_eff or b_tensor.shape[1] != r_eff:
            raise ValueError(
                f"LoRA rank mismatch for {target_key!r}: expected r={r_eff}, "
                f"got A={a_tensor.shape}, B={b_tensor.shape}"
            )
        if b_tensor.shape[0] != base_w.shape[0] or a_tensor.shape[1] != base_w.shape[1]:
            raise ValueError(
                f"LoRA shape mismatch for {target_key!r}: W={base_w.shape}, "
                f"B@A=({b_tensor.shape[0]}, {a_tensor.shape[1]})"
            )

        scale = (alpha_eff / math.sqrt(float(r_eff))) if use_rslora else (alpha_eff / float(r_eff))
        merged[target_key] = _merge_delta_float32(
            base_w, a_tensor, b_tensor, scale, eager_eval=eager_eval
        )
        merged_keys.append(target_key)

    if stats_out is not None:
        stats_out.clear()
        stats_out.update(
            {
                "merged_tensors": len(merged_keys),
                "merged_keys": merged_keys,
                "default_r": default_r,
                "default_alpha": default_alpha,
                "use_rslora": use_rslora,
            }
        )
    return merged


def estimate_merge_convert_bytes(
    *,
    bits_list: list[int],
    direct_mlx_merge: bool,
    base_model_bytes: int | None = None,
    headroom_bytes: int = 2 * (1024**3),
) -> int:
    """Conservative peak free-disk estimate (bytes) needed for merge-convert outputs."""
    bf16_bytes = int(base_model_bytes) if (base_model_bytes is not None and base_model_bytes > 0) else int(7.5 * (1024**3))
    per_bit_frac = {4: 0.35, 6: 0.48, 8: 0.60}
    mlx_bytes = sum(int(math.ceil(bf16_bytes * per_bit_frac.get(int(b), 0.65))) for b in sorted(set(bits_list)))
    intermediate_bytes = 0 if direct_mlx_merge else bf16_bytes
    return int(intermediate_bytes + mlx_bytes + headroom_bytes)


def check_merge_convert_disk_space(
    out_dir: Path,
    *,
    bits_list: list[int],
    direct_mlx_merge: bool,
    base_model_bytes: int | None = None,
    free_bytes: int | None = None,
) -> dict[str, Any]:
    """Verify sufficient free disk space before writing merge-convert outputs."""
    if free_bytes is None:
        probe = out_dir if out_dir.exists() else out_dir.parent
        while not probe.exists() and probe != probe.parent:
            probe = probe.parent
        free_bytes = int(shutil.disk_usage(probe).free)
    required_bytes = estimate_merge_convert_bytes(
        bits_list=bits_list,
        direct_mlx_merge=direct_mlx_merge,
        base_model_bytes=base_model_bytes,
    )
    info = {
        "free_bytes": int(free_bytes),
        "free_gib": bytes_to_gib(free_bytes),
        "required_bytes": int(required_bytes),
        "required_gib": bytes_to_gib(required_bytes),
        "direct_mlx_merge": bool(direct_mlx_merge),
        "ok": int(free_bytes) >= int(required_bytes),
    }
    if not info["ok"]:
        hint = (
            " Re-run with --direct-mlx-merge to skip writing the intermediate BF16 merged/ folder."
            if not direct_mlx_merge
            else ""
        )
        raise RuntimeError(
            f"Insufficient free disk space at {out_dir}: {info['free_gib']:.2f} GiB free, "
            f"need ~{info['required_gib']:.2f} GiB for bits={sorted(set(bits_list))} "
            f"(direct_mlx_merge={direct_mlx_merge}).{hint}"
        )
    if not direct_mlx_merge and int(free_bytes) < int(required_bytes + 4 * (1024**3)):
        print(
            f"[WARNING] Tight free disk space ({info['free_gib']:.2f} GiB free vs ~{info['required_gib']:.2f} GiB "
            "for BF16 merged/ + MLX builds). Consider passing --direct-mlx-merge.",
            file=sys.stderr,
            flush=True,
        )
    return info


# ---------------------------------------------------------------------------
# Subcommand 1: merge-convert
# ---------------------------------------------------------------------------


def _resolve_base_snapshot_path(base_model: str, revision: str) -> Path:
    """Resolve pinned base model directory from local path, model_store cache, or HF snapshot_download."""
    local = Path(base_model)
    if local.is_dir():
        return local.resolve()
    import model_store

    cached = model_store.snapshot(base_model, revision)
    if cached.is_dir() and (cached / "config.json").is_file():
        return cached.resolve()
    from huggingface_hub import snapshot_download

    return Path(snapshot_download(repo_id=base_model, revision=revision)).resolve()


def _copy_file_writable(src: Path, dst: Path) -> Path:
    out = Path(shutil.copy(str(src), str(dst)))
    try:
        os.chmod(out, 0o644)
    except OSError:
        pass
    return out


def _chmod_tree_writable(root: Path) -> None:
    for p in root.rglob("*"):
        try:
            if p.is_dir():
                os.chmod(p, 0o755)
            elif p.is_file():
                os.chmod(p, 0o644)
        except OSError:
            pass


def _copy_mlx_sidecars(
    model_path: Path, target_dir: Path, processor: Any, config: dict[str, Any]
) -> None:
    """Replicate `mlx_vlm.convert` sidecar/processor/config saving with 0o644 writable permissions."""
    from mlx_vlm.utils import save_config

    for pattern in ("*.py", "*.json"):
        for file_str in glob.glob(str(model_path / pattern)):
            src = Path(file_str)
            if src.name in ("model.safetensors.index.json", "adapter_manifest.json", "conversion_meta.json"):
                continue
            _copy_file_writable(src, target_dir / src.name)

    for item in model_path.iterdir():
        if item.is_dir():
            dest = target_dir / item.name
            if dest.exists():
                shutil.rmtree(dest)
            shutil.copytree(item, dest, symlinks=False)
            _chmod_tree_writable(dest)

    if hasattr(processor, "save_pretrained"):
        processor.save_pretrained(target_dir)
    else:
        for pattern in ("*.json", "*.txt", "*.jinja", "*.model"):
            for f in model_path.glob(pattern):
                if f.name not in ("config.json", "model.safetensors.index.json"):
                    _copy_file_writable(f, target_dir / f.name)

    save_config(config, config_path=target_dir / "config.json")
    _chmod_tree_writable(target_dir)


@contextlib.contextmanager
def _mlx_cache_limit_scope(mx_mod: Any, limit_bytes: int = MLX_CACHE_LIMIT_BYTES):
    """Single owner for bounding MLX Metal buffer cache and restoring the caller's true original limit."""
    prev_cache_limit = None
    if hasattr(mx_mod, "set_cache_limit"):
        try:
            prev_cache_limit = mx_mod.set_cache_limit(int(limit_bytes))
        except Exception:
            prev_cache_limit = None
    try:
        yield prev_cache_limit
    finally:
        if prev_cache_limit is not None and hasattr(mx_mod, "set_cache_limit"):
            try:
                mx_mod.set_cache_limit(prev_cache_limit)
            except Exception:
                pass


def _direct_mlx_merge_and_quantize_one(
    *,
    base_snapshot_path: Path,
    adapter_weights: dict[str, Any],
    adapter_config: dict[str, Any],
    target_dir: Path,
    bits: int,
    q_group_size: int = DEFAULT_Q_GROUP_SIZE,
    q_mode: str = DEFAULT_Q_MODE,
    eager_eval: bool = False,
    mixed_recipe: str | None = None,
) -> dict[str, Any]:
    """Merge PEFT LoRA weights directly into loaded MLX model, quantize identically to `mlx_vlm.convert`, and save."""
    import mlx.core as mx
    from mlx.utils import tree_flatten, tree_map_with_path, tree_unflatten
    from mlx_vlm.quant_utils import quantize_model
    from mlx_vlm.utils import (
        MODEL_CONVERSION_DTYPES,
        fetch_from_hub,
        save_weights,
        skip_multimodal_module,
    )

    model, config, processor = fetch_from_hub(
        base_snapshot_path, lazy=True, trust_remote_code=False
    )

    model_quant_predicate = getattr(model, "quant_predicate", None)

    text_cfg = config.get("text_config") or {}
    num_layers = text_cfg.get("num_hidden_layers", config.get("num_hidden_layers"))
    high_width_paths: list[str] = []

    def base_quant_predicate(path, module):
        if skip_multimodal_module(path):
            return False
        decision = model_quant_predicate(path, module) if model_quant_predicate is not None else True
        if mixed_recipe is not None and decision is True:
            override = mixed_quant_override(mixed_recipe, path, num_layers)
            if override is not None:
                high_width_paths.append(path)
                return dict(override)
        return decision

    target = model
    dtype = config.get("torch_dtype", None)
    if dtype is None and (text_config := config.get("text_config", None)):
        dtype = text_config.get("dtype", None)
    if dtype in MODEL_CONVERSION_DTYPES:
        mx_dtype = getattr(mx, dtype)
        cast_predicate = getattr(model, "cast_predicate", lambda _: True)

        def set_dtype(k, v):
            if cast_predicate(k) and mx.issubdtype(v.dtype, mx.floating):
                return v.astype(mx_dtype)
            return v

        target.update(tree_map_with_path(set_dtype, target.parameters()))

    with _mlx_cache_limit_scope(mx, MLX_CACHE_LIMIT_BYTES):
        try:
            flat_base = dict(tree_flatten(target.parameters()))
            merge_stats: dict[str, Any] = {}
            merged_flat = merge_peft_lora_into_weights(
                flat_base,
                adapter_weights,
                adapter_config,
                stats_out=merge_stats,
                eager_eval=bool(eager_eval),
            )
            target.update(
                tree_unflatten([(k, merged_flat[k]) for k in merge_stats["merged_keys"]])
            )
            del flat_base, merged_flat

            config.setdefault("vision_config", {})
            target, config = quantize_model(
                target,
                config,
                q_group_size,
                int(bits),
                mode=q_mode,
                quant_predicate=base_quant_predicate,
            )

            # Stream-evaluate quantized modules one parent module at a time so each
            # lazy BF16 weight -> FP32 LoRA delta -> quantized (weight, scales, biases)
            # graph is materialized and its BF16/FP32 temporaries immediately freed
            # before loading the next layer (keeps peak RAM ~3-5.5 GB instead of >11 GB).
            module_groups: dict[str, list[Any]] = {}
            for k, v in tree_flatten(target.parameters()):
                prefix = k.rsplit(".", 1)[0] if "." in k else k
                module_groups.setdefault(prefix, []).append(v)
            for idx, (_prefix, arrs) in enumerate(module_groups.items(), 1):
                if hasattr(mx, "eval"):
                    mx.eval(*arrs)
                if idx % 8 == 0 and hasattr(mx, "clear_cache"):
                    mx.clear_cache()
            del module_groups
            gc.collect()
            if hasattr(mx, "clear_cache"):
                mx.clear_cache()

            target_dir.mkdir(parents=True, exist_ok=True)
            save_weights(target_dir, target, donate_weights=True)
            _copy_mlx_sidecars(base_snapshot_path, target_dir, processor, config)
        finally:
            del target, model, config, processor
            gc.collect()
            if hasattr(mx, "clear_cache"):
                mx.clear_cache()
    if mixed_recipe is not None:
        if not high_width_paths:
            raise RuntimeError(f"mixed recipe {mixed_recipe!r} matched no module; the build would be uniform")
        merge_stats["high_width_modules"] = len(high_width_paths)
    return merge_stats


def _mlx_convert_writable(merged_dir: Path, target_dir: Path, bits: int) -> None:
    """Run `mlx_vlm.convert.convert` with writable copy workaround (see `train_seg.py:823-840`)."""
    from mlx_vlm.convert import convert

    orig_copy = shutil.copy

    def _writable_copy(src, dst, **kw):
        out = orig_copy(src, dst, **kw)
        try:
            os.chmod(out, 0o644)
        except OSError:
            pass
        return out

    shutil.copy = _writable_copy
    try:
        convert(
            str(merged_dir),
            str(target_dir),
            quantize=True,
            q_bits=int(bits),
            q_group_size=DEFAULT_Q_GROUP_SIZE,
            q_mode=DEFAULT_Q_MODE,
        )
    finally:
        shutil.copy = orig_copy


def cmd_merge_convert(args: argparse.Namespace) -> int:
    import model_store

    model_store.use()  # Must run before huggingface_hub / transformers / mlx_vlm import

    c = _require_common()
    adapter_dir = Path(args.adapter).resolve()
    out_dir = Path(args.out).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    bits_list = sorted({int(b) for b in args.bits})
    direct_mlx_merge = bool(getattr(args, "direct_mlx_merge", False))
    mixed = list(getattr(args, "mixed", None) or [])
    if mixed and not direct_mlx_merge:
        raise SystemExit("--mixed needs --direct-mlx-merge (mlx_vlm.convert has no per-module widths)")
    specs = mlx_build_specs(bits_list, mixed)

    # Strictly load & verify unified adapter_manifest.json before touching HF weights.
    expected = {
        "model_id": args.base_model,
        "revision": args.revision,
        "min_pixels": args.min_pixels,
        "max_pixels": args.max_pixels,
    }
    manifest = load_and_verify_adapter_manifest(adapter_dir, require_adapter_hashes=True, expected=expected)
    base_model = str(manifest["model_id"])
    revision = _require_pinned_revision(base_model, manifest["revision"])
    min_pixels = int(manifest["min_pixels"])
    max_pixels = int(manifest["max_pixels"])

    # Pre-flight free-disk check before allocating gigabytes on disk.
    cached_snap = Path(base_model) if Path(base_model).is_dir() else model_store.snapshot(base_model, revision)
    base_bytes = (
        sum(p.stat().st_size for p in cached_snap.glob("*.safetensors") if p.is_file())
        if cached_snap.is_dir()
        else None
    )
    disk_info = check_merge_convert_disk_space(
        out_dir,
        bits_list=[s["bits"] for s in specs],
        direct_mlx_merge=direct_mlx_merge,
        base_model_bytes=base_bytes or None,
    )

    if direct_mlx_merge:
        for spec in specs:
            target = out_dir / spec["name"]
            if target.exists() and not args.overwrite:
                raise SystemExit(f"Target MLX directory already exists: {target} (pass --overwrite to replace)")

        import mlx.core as mx

        base_snapshot_path = _resolve_base_snapshot_path(base_model, revision)
        adapter_cfg_path = adapter_dir / "adapter_config.json"
        adapter_wt_path = adapter_dir / "adapter_model.safetensors"
        adapter_config = json.loads(adapter_cfg_path.read_text(encoding="utf-8"))
        adapter_weights = mx.load(str(adapter_wt_path))

        builds: dict[str, Any] = {}
        for spec in specs:
            bits, recipe = spec["bits"], spec["recipe"]
            target = out_dir / spec["name"]
            if target.exists():
                shutil.rmtree(target)
            print(
                f"=== Direct MLX merge+quantize {base_model}@{revision} + {adapter_dir.name} -> {target} "
                f"({f'mixed {recipe}' if recipe else f'{bits}-bit'}) ===",
                flush=True,
            )
            t0 = time.monotonic()
            merge_stats = _direct_mlx_merge_and_quantize_one(
                base_snapshot_path=base_snapshot_path,
                adapter_weights=adapter_weights,
                adapter_config=adapter_config,
                target_dir=target,
                bits=bits,
                q_group_size=DEFAULT_Q_GROUP_SIZE,
                q_mode=DEFAULT_Q_MODE,
                mixed_recipe=recipe,
            )
            patch_preprocessor_config(target, min_pixels=min_pixels, max_pixels=max_pixels)
            build_manifest = dict(manifest, mlx_bits=bits)
            if recipe:
                build_manifest["mlx_quant_recipe"] = recipe
            _write_json_atomic(target / "adapter_manifest.json", build_manifest)
            nbytes = _folder_bytes(target)
            meta = {
                "merge_mode": "direct_mlx",
                "base_model": base_model,
                "revision": revision,
                "adapter": str(adapter_dir),
                "bits": bits,
                "q_group_size": DEFAULT_Q_GROUP_SIZE,
                "q_mode": DEFAULT_Q_MODE,
                "merged_lora_tensors": int(merge_stats["merged_tensors"]),
                "quant_recipe": recipe,
                "high_width_modules": merge_stats.get("high_width_modules"),
                "coord_mode": manifest["coord_mode"],
                "patch_size": manifest["patch_size"],
                "min_pixels": min_pixels,
                "max_pixels": max_pixels,
                "enable_thinking": manifest["enable_thinking"],
                "disk_bytes": nbytes,
                "disk_gb": bytes_to_gb(nbytes),
                "disk_gib": bytes_to_gib(nbytes),
                "convert_s": round(time.monotonic() - t0, 2),
            }
            _write_json_atomic(target / "conversion_meta.json", meta)
            builds[spec["name"]] = meta
            print(
                f"  wrote {target} ({meta['disk_gib']} GiB / {meta['disk_gb']} GB, "
                f"{meta['merged_lora_tensors']} LoRA tensors merged in {meta['convert_s']}s)",
                flush=True,
            )

        summary = {
            "merge_mode": "direct_mlx",
            "base_model": base_model,
            "revision": revision,
            "adapter": str(adapter_dir),
            "merged_dir": None,
            "disk_preflight": disk_info,
            "coord_mode": manifest["coord_mode"],
            "patch_size": manifest["patch_size"],
            "min_pixels": min_pixels,
            "max_pixels": max_pixels,
            "builds": builds,
        }
        _write_json_atomic(out_dir / "merge_convert_summary.json", summary)
        print("DONE:", json.dumps(summary, indent=2), flush=True)
        return 0

    import torch
    from peft import PeftModel
    from transformers import AutoModelForImageTextToText, AutoProcessor

    merged_dir = Path(args.merged_dir).resolve() if args.merged_dir else (out_dir / "merged")
    if merged_dir.exists() and args.overwrite:
        shutil.rmtree(merged_dir)
    merged_dir.mkdir(parents=True, exist_ok=True)

    print(f"=== Merging LoRA adapter {adapter_dir} into {base_model}@{revision} ===", flush=True)
    is_local_base = Path(base_model).is_dir()
    kw: dict[str, Any] = {"dtype": torch.bfloat16}
    if not is_local_base:
        kw["revision"] = revision
    try:
        base = AutoModelForImageTextToText.from_pretrained(base_model, **kw)
    except TypeError:
        kw.pop("dtype", None)
        kw["torch_dtype"] = torch.bfloat16
        base = AutoModelForImageTextToText.from_pretrained(base_model, **kw)

    merged = PeftModel.from_pretrained(base, str(adapter_dir)).merge_and_unload()
    merged.save_pretrained(str(merged_dir), safe_serialization=True)

    proc_kw = dict(c.processor_kwargs(min_pixels=min_pixels, max_pixels=max_pixels))
    if not is_local_base:
        proc_kw["revision"] = revision
    try:
        proc = AutoProcessor.from_pretrained(base_model, **proc_kw)
    except (TypeError, ValueError):
        size_dict = {"shortest_edge": min_pixels, "longest_edge": max_pixels}
        for extra in ({"size": size_dict, "use_fast": False}, {"size": size_dict}, {}):
            attempt = dict(extra)
            if not is_local_base:
                attempt["revision"] = revision
            try:
                proc = AutoProcessor.from_pretrained(base_model, **attempt)
                break
            except (TypeError, ValueError):
                continue
        else:  # pragma: no cover
            raise
    pin_image_processor(proc, min_pixels=min_pixels, max_pixels=max_pixels)
    proc.save_pretrained(str(merged_dir))
    patch_preprocessor_config(merged_dir, min_pixels=min_pixels, max_pixels=max_pixels)
    _write_json_atomic(merged_dir / "adapter_manifest.json", manifest)

    del merged, base, proc
    builds = {}
    for bits in bits_list:
        target = out_dir / f"mlx-{bits}bit"
        if target.exists():
            if not args.overwrite:
                raise SystemExit(f"Target MLX directory already exists: {target} (pass --overwrite to replace)")
            shutil.rmtree(target)
        print(f"=== Converting {merged_dir} -> {target} ({bits}-bit MLX) ===", flush=True)
        t0 = time.monotonic()
        _mlx_convert_writable(merged_dir, target, bits)
        patch_preprocessor_config(target, min_pixels=min_pixels, max_pixels=max_pixels)
        _write_json_atomic(target / "adapter_manifest.json", dict(manifest, mlx_bits=bits))
        nbytes = _folder_bytes(target)
        meta = {
            "merge_mode": "hf_peft",
            "base_model": base_model,
            "revision": revision,
            "adapter": str(adapter_dir),
            "bits": bits,
            "q_group_size": DEFAULT_Q_GROUP_SIZE,
            "q_mode": DEFAULT_Q_MODE,
            "coord_mode": manifest["coord_mode"],
            "patch_size": manifest["patch_size"],
            "min_pixels": min_pixels,
            "max_pixels": max_pixels,
            "enable_thinking": manifest["enable_thinking"],
            "disk_bytes": nbytes,
            "disk_gb": bytes_to_gb(nbytes),
            "disk_gib": bytes_to_gib(nbytes),
            "convert_s": round(time.monotonic() - t0, 2),
        }
        _write_json_atomic(target / "conversion_meta.json", meta)
        builds[f"mlx-{bits}bit"] = meta
        print(f"  wrote {target} ({meta['disk_gib']} GiB / {meta['disk_gb']} GB in {meta['convert_s']}s)", flush=True)

    summary = {
        "merge_mode": "hf_peft",
        "base_model": base_model,
        "revision": revision,
        "adapter": str(adapter_dir),
        "merged_dir": str(merged_dir),
        "disk_preflight": disk_info,
        "coord_mode": manifest["coord_mode"],
        "patch_size": manifest["patch_size"],
        "min_pixels": min_pixels,
        "max_pixels": max_pixels,
        "builds": builds,
    }
    _write_json_atomic(out_dir / "merge_convert_summary.json", summary)
    if args.cleanup_merged and merged_dir.exists():
        shutil.rmtree(merged_dir)
    print("DONE:", json.dumps(summary, indent=2), flush=True)
    return 0


# ---------------------------------------------------------------------------
# Subcommand 2: eval
# ---------------------------------------------------------------------------

def _resolve_jsonl(pack_dir: Path, jsonl_arg: str | None) -> Path:
    if jsonl_arg:
        p = Path(jsonl_arg)
        return p if p.is_file() else (pack_dir / p)
    for cand in ("val.jsonl", "parity.jsonl", "dry_run_train.jsonl", "probe.jsonl"):
        p = pack_dir / cand
        if p.is_file():
            return p
    raise FileNotFoundError(f"No JSONL file specified or auto-detected in {pack_dir}")


def _apply_mlx_chat_template(processor: Any, config: Any, prompt: str, *, enable_thinking: bool) -> str:
    from mlx_vlm.prompt_utils import apply_chat_template

    try:
        return apply_chat_template(processor, config, prompt, num_images=1, enable_thinking=enable_thinking)
    except TypeError:
        return apply_chat_template(processor, config, prompt, num_images=1)


def _resolve_pack_input_id(pack_dir: Path, explicit_input_id: str | None = None) -> str | None:
    if explicit_input_id is not None and str(explicit_input_id).strip():
        return str(explicit_input_id).strip()
    pack_meta = pack_dir / "colab-pack.json"
    if pack_meta.is_file():
        try:
            data = json.loads(pack_meta.read_text(encoding="utf-8"))
            if isinstance(data, dict) and data.get("input_id"):
                return str(data["input_id"]).strip()
        except Exception:
            pass
    return None


def _resolve_model_bit_width(model_path: Path, manifest: dict[str, Any] | None = None) -> int | None:
    def _coerce_bits(val: Any) -> int | None:
        if isinstance(val, int) and not isinstance(val, bool) and val > 0:
            return int(val)
        return None

    meta_path = model_path / "conversion_meta.json"
    if meta_path.is_file():
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
            if isinstance(meta, dict):
                bits = _coerce_bits(meta.get("bits"))
                if bits is not None:
                    return bits
        except Exception:
            pass

    cfg_path = model_path / "config.json"
    if cfg_path.is_file():
        try:
            cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
            if isinstance(cfg, dict):
                for qkey in ("quantization", "quantization_config"):
                    qcfg = cfg.get(qkey)
                    if isinstance(qcfg, dict):
                        bits = _coerce_bits(qcfg.get("bits"))
                        if bits is not None:
                            return bits
        except Exception:
            pass

    if isinstance(manifest, dict):
        bits = _coerce_bits(manifest.get("mlx_bits"))
        if bits is not None:
            return bits
    return None


def _resolve_model_quant_recipe(model_path: Path) -> str | None:
    meta_path = model_path / "conversion_meta.json"
    try:
        recipe = json.loads(meta_path.read_text(encoding="utf-8")).get("quant_recipe")
    except Exception:
        return None
    return recipe if isinstance(recipe, str) else None


def _extract_geometry(row: dict[str, Any]) -> tuple[list[int], tuple[int, int], list[float], list[float]] | None:
    raw_bounds = row.get("crop_bounds")
    if raw_bounds is None and "bounds" in row:
        raw_bounds = row["bounds"]
    scan_size = row.get("scan_size")
    if scan_size is None and "scan_width" in row and "scan_height" in row:
        scan_size = (int(row["scan_width"]), int(row["scan_height"]))
    elif scan_size is not None:
        scan_size = (int(scan_size[0]), int(scan_size[1]))
    to_pdf = row.get("to_pdf") if row.get("to_pdf") is not None else row.get("transform")
    if raw_bounds is None or scan_size is None or to_pdf is None:
        return None
    crop_bounds = _parse_crop_bounds(raw_bounds)
    frame = [float(v) for v in (row.get("frame") or [0.0, 0.0, 1.0, 1.0])]
    return (crop_bounds, scan_size, frame, [float(v) for v in to_pdf])


def cmd_eval(args: argparse.Namespace) -> int:
    import model_store

    model_store.use()  # Must run before huggingface_hub / mlx_vlm import

    from colab import note_link_vlm_v2_train as v2

    c = _require_common()
    pack_dir = Path(args.pack).resolve()
    jsonl_path = _resolve_jsonl(pack_dir, args.jsonl)
    all_rows = [json.loads(ln) for ln in jsonl_path.read_text(encoding="utf-8").splitlines() if ln.strip()]
    if not all_rows:
        raise SystemExit(f"Empty JSONL split: {jsonl_path}")
    all_expected_ids = [v2.row_strip_id(r, i) for i, r in enumerate(all_rows)]
    rows = all_rows[: int(args.limit)] if args.limit is not None else all_rows
    if not rows:
        raise SystemExit(f"Empty JSONL split after --limit={args.limit}: {jsonl_path}")

    # Upfront row preflight + manifest verification BEFORE loading model weights.
    v2.preflight_dataset_rows(rows, pack_dir, split_name="mlx_eval", require_geometry=True, require_targets=False)

    model_path = Path(args.model)
    manifest = None
    manifest_file = model_path / "adapter_manifest.json"
    if manifest_file.is_file() or args.require_manifest:
        expected = {
            "coord_mode": args.coord_mode,
            "min_pixels": args.min_pixels,
            "max_pixels": args.max_pixels,
            "enable_thinking": args.enable_thinking,
        }
        manifest = load_and_verify_adapter_manifest(model_path, require_adapter_hashes=False, expected=expected)
        coord_mode = str(manifest["coord_mode"])
        min_pixels = int(manifest["min_pixels"])
        max_pixels = int(manifest["max_pixels"])
        enable_thinking = bool(manifest["enable_thinking"])
    else:
        coord_mode = str(args.coord_mode or "qwen25_abs")
        min_pixels = int(args.min_pixels if args.min_pixels is not None else DEFAULT_MIN_PIXELS)
        max_pixels = int(args.max_pixels if args.max_pixels is not None else DEFAULT_MAX_PIXELS)
        enable_thinking = bool(args.enable_thinking)

    import mlx.core as mx
    from mlx_vlm import load, stream_generate
    from mlx_vlm.utils import prepare_inputs

    input_id = _resolve_pack_input_id(pack_dir, getattr(args, "input_id", None))
    bit_width = _resolve_model_bit_width(model_path, manifest)
    parity_mode = str(getattr(args, "parity_mode", "b7_strict") or "b7_strict")

    swap_start = read_vm_swap_bytes()
    rusage_start = read_rusage_v4_footprint()

    with _mlx_cache_limit_scope(mx, MLX_CACHE_LIMIT_BYTES):
        t_load0 = time.monotonic()
        model, processor = load(str(args.model), trust_remote_code=False)
        cold_load_s = round(time.monotonic() - t_load0, 4)

        pin_image_processor(processor, min_pixels=min_pixels, max_pixels=max_pixels)
        vcfg = getattr(model.config, "vision_config", None)
        patch_size = int(getattr(vcfg, "patch_size", DEFAULT_PATCH_SIZE))
        if manifest is not None and int(manifest["patch_size"]) != patch_size:
            raise ValueError(
                f"Loaded model patch_size={patch_size} != adapter_manifest.json patch_size={manifest['patch_size']}"
            )
        image_token_index = getattr(model.config, "image_token_index", None)
        tokenizer = getattr(processor, "tokenizer", processor)
        prompt_str = c.build_prompt(coord_mode=coord_mode)

        receipts: list[dict[str, Any]] = []
        strip_latencies: list[float] = []
        peak_mlx_bytes_max = int(mx.get_peak_memory())
        peak_rss_bytes_max = read_peak_rss_bytes()
        peak_phys_bytes_max = rusage_start.get("phys_footprint") or 0
        peak_lifetime_phys = rusage_start.get("ri_lifetime_max_phys_footprint") or 0
        max_swap_bytes = swap_start if swap_start is not None else None
        t_eval0 = time.monotonic()

        for idx, row in enumerate(rows):
            rel = row.get("image_rel") or row.get("image")
            img_path = Path(rel) if Path(rel).is_absolute() else (pack_dir / rel)
            img = c.load_image_rgb(img_path)

            t0 = time.monotonic()
            chat_prompt = _apply_mlx_chat_template(
                processor, model.config, prompt_str, enable_thinking=enable_thinking
            )
            tensors = prepare_inputs(
                processor,
                images=[img],
                prompts=chat_prompt,
                image_token_index=image_token_index,
            )
            grid_thw = _normalize_grid(tensors.get("image_grid_thw"))
            if grid_thw is not None:
                proc_w = int(grid_thw[2]) * patch_size
                proc_h = int(grid_thw[1]) * patch_size
            else:
                proc_w, proc_h = img.size
            input_tokens = int(tensors["input_ids"].size)

            gen_token_ids, streamed_text, gen_tokens, capped, finish_reason = collect_mlx_stream_output(
                stream_generate(
                    model,
                    processor,
                    chat_prompt,
                    temperature=0.0,
                    repetition_penalty=None,
                    max_tokens=int(args.max_tokens),
                    verbose=False,
                    mask=tensors.pop("attention_mask", None),
                    **tensors,
                ),
                max_tokens=int(args.max_tokens),
            )
            mx.synchronize()
            elapsed_s = round(time.monotonic() - t0, 4)
            strip_latencies.append(elapsed_s)

            raw_text, raw_with_special_tokens = decode_generated_tokens(
                tokenizer, gen_token_ids, streamed_text
            )

            peak_mlx_bytes = int(mx.get_peak_memory())
            peak_rss_bytes = read_peak_rss_bytes()
            ru = read_rusage_v4_footprint()
            phys_bytes = ru.get("phys_footprint")
            lifetime_phys = ru.get("ri_lifetime_max_phys_footprint")
            swap_now = read_vm_swap_bytes()

            peak_mlx_bytes_max = max(peak_mlx_bytes_max, peak_mlx_bytes)
            peak_rss_bytes_max = max(peak_rss_bytes_max, peak_rss_bytes)
            if phys_bytes is not None:
                peak_phys_bytes_max = max(peak_phys_bytes_max, phys_bytes)
            if lifetime_phys is not None:
                peak_lifetime_phys = max(peak_lifetime_phys, lifetime_phys)
            if swap_now is not None:
                max_swap_bytes = swap_now if max_swap_bytes is None else max(max_swap_bytes, swap_now)

            parsed_markers, status, parse_meta = c.parse_vlm_markers(
                raw_text,
                coord_mode=coord_mode,
                proc_size=(proc_w, proc_h),
                capped=capped,
            )

            geom = _extract_geometry(row)
            pdf_markers: list[dict[str, Any]] | None = None
            conversion_errors: list[str] = []
            if geom is not None and grid_thw is not None:
                crop_bounds, scan_size, frame, to_pdf = geom
                pdf_markers = []
                for m in parsed_markers:
                    try:
                        pbox = c.proc_box_to_pdf(
                            _marker_box(m),
                            tuple(grid_thw),
                            crop_bounds,
                            scan_size,
                            frame,
                            to_pdf,
                            coord_mode=coord_mode,
                            patch_size=patch_size,
                        )
                        pdf_markers.append({"label": m["label"], "bbox_2d": pbox})
                    except Exception as exc:
                        conversion_errors.append(f"{m}: {exc}")
                if conversion_errors and not pdf_markers and status == "accepted":
                    status = "out_of_range"
            else:
                crop_bounds = row.get("crop_bounds")
                scan_size = row.get("scan_size")

            gt_pdf = row.get("gt_pdf_markers")
            row_score = None
            if gt_pdf is not None and pdf_markers is not None:
                row_score = c.score_box_localization(pdf_markers, gt_pdf)

            receipt = {
                "row_index": idx,
                "strip_id": v2.row_strip_id(row, idx),
                "key": row.get("key"),
                "page_index": row.get("page_index"),
                "image_rel": rel,
                "backend": "mlx",
                "model_path": str(args.model),
                "coord_mode": coord_mode,
                "patch_size": patch_size,
                "min_pixels": min_pixels,
                "max_pixels": max_pixels,
                "image_size": [img.width, img.height],
                "image_grid_thw": grid_thw,
                "proc_size": [proc_w, proc_h],
                "crop_bounds": crop_bounds,
                "scan_size": list(scan_size) if scan_size is not None else None,
                "input_tokens": input_tokens,
                "generation_tokens": gen_tokens,
                "max_tokens": int(args.max_tokens),
                "finish_reason": finish_reason,
                "capped": bool(capped),
                "raw_text": raw_text,
                "raw_with_special_tokens": raw_with_special_tokens,
                "generated_token_ids": gen_token_ids,
                "status": status,
                "parse_meta": parse_meta,
                "parsed_markers": parsed_markers,
                "pdf_markers": pdf_markers,
                "conversion_errors": conversion_errors,
                "gt_pdf_markers": gt_pdf,
                "row_score": row_score,
                "elapsed_s": elapsed_s,
                "peak_mlx_bytes": peak_mlx_bytes,
                "peak_mlx_gb": bytes_to_gb(peak_mlx_bytes),
                "peak_mlx_gib": bytes_to_gib(peak_mlx_bytes),
                "peak_rss_bytes": peak_rss_bytes,
                "peak_rss_gb": bytes_to_gb(peak_rss_bytes),
                "peak_rss_gib": bytes_to_gib(peak_rss_bytes),
                "phys_footprint_bytes": phys_bytes,
                "ri_lifetime_max_phys_footprint": lifetime_phys,
                "vm_swap_bytes": swap_now,
            }
            receipts.append(receipt)
            print(
                f"  [mlx {idx + 1}/{len(rows)}] {receipt['strip_id']} grid={grid_thw} "
                f"status={status} {elapsed_s:.2f}s mlx={receipt['peak_mlx_gib']:.2f}GiB rss={receipt['peak_rss_gib']:.2f}GiB",
                flush=True,
            )

    metrics = v2.aggregate_receipt_metrics(receipts)
    swap_end = read_vm_swap_bytes()
    ru_end = read_rusage_v4_footprint()
    final_phys = ru_end.get("phys_footprint")
    if final_phys is not None:
        peak_phys_bytes_max = max(peak_phys_bytes_max, final_phys)
    final_lifetime_phys = ru_end.get("ri_lifetime_max_phys_footprint")
    if final_lifetime_phys is not None:
        peak_lifetime_phys = max(peak_lifetime_phys, final_lifetime_phys)

    memory = format_memory_metrics(
        peak_mlx_bytes=peak_mlx_bytes_max,
        peak_rss_bytes=max(peak_rss_bytes_max, read_peak_rss_bytes()),
        phys_footprint_bytes=peak_phys_bytes_max or None,
        lifetime_max_phys_footprint_bytes=peak_lifetime_phys or None,
        vm_swap_bytes=swap_end,
        vm_swap_start_bytes=swap_start,
        vm_swap_max_bytes=max_swap_bytes,
    )
    latency = {
        "cold_load_s": cold_load_s,
        "median_strip_s": round(float(percentile(strip_latencies, 50.0) or 0.0), 4),
        "p90_strip_s": round(float(percentile(strip_latencies, 90.0) or 0.0), 4),
        "mean_strip_s": round(sum(strip_latencies) / max(1, len(strip_latencies)), 4),
        "total_eval_s": round(time.monotonic() - t_eval0, 3),
    }

    parity = None
    if args.compare_torch:
        torch_data = json.loads(Path(args.compare_torch).read_text(encoding="utf-8"))
        parity = compare_receipts(
            {"metrics": metrics, "receipts": receipts},
            torch_data,
            parity_tol_pt=args.parity_tol_pt,
            min_strips=args.min_parity_strips,
            expected_strip_ids=all_expected_ids,
            parity_mode=parity_mode,
        )
        print("TORCH_VS_MLX_PARITY:", json.dumps(parity, indent=2), flush=True)

    report = {
        "backend": "mlx",
        "model": str(args.model),
        "model_id": manifest["model_id"] if manifest else None,
        "revision": manifest["revision"] if manifest else None,
        "adapter_sha256": manifest.get("adapter_sha256") if manifest else None,
        "input_id": input_id,
        "bit_width": bit_width,
        "quant_recipe": _resolve_model_quant_recipe(model_path),
        "parity_mode": parity_mode,
        "pack": str(pack_dir),
        "jsonl": str(jsonl_path),
        "parity_jsonl_sha256": _file_sha256(jsonl_path),
        "coord_mode": coord_mode,
        "patch_size": patch_size,
        "min_pixels": min_pixels,
        "max_pixels": max_pixels,
        "enable_thinking": enable_thinking,
        "max_tokens": int(args.max_tokens),
        "latency": latency,
        "memory": memory,
        "metrics": metrics,
        "parity": parity,
        "parity_passed": parity["parity_passed"] if parity is not None else None,
        "receipts": receipts,
    }

    out_path = Path(args.out)
    if out_path.suffix == ".json":
        _write_json_atomic(out_path, report)
        summary_path = out_path.with_name(out_path.stem + "_summary.json")
    else:
        out_path.mkdir(parents=True, exist_ok=True)
        _write_json_atomic(out_path / "mlx_receipts.json", report)
        summary_path = out_path / "mlx_summary.json"
    summary_payload = {k: v for k, v in report.items() if k != "receipts"}
    _write_json_atomic(summary_path, summary_payload)
    print("MLX_EVAL_SUMMARY:", json.dumps(summary_payload, indent=2), flush=True)

    if parity is not None and not parity["parity_passed"]:
        print(f"ERROR: Torch-vs-MLX parity FAILED: {parity['failure_reasons']}", file=sys.stderr, flush=True)
        return 1
    return 0


def build_arg_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_mc = sub.add_parser("merge-convert", help="Verify adapter_manifest.json, merge LoRA, and convert to MLX 4/6/8-bit or mixed")
    p_mc.add_argument("--adapter", required=True, help="Path to LoRA adapter directory (with adapter_manifest.json)")
    p_mc.add_argument("--out", required=True, help="Output directory (writes mlx-4bit/ and/or mlx-8bit/)")
    p_mc.add_argument("--base-model", default=None, help="Optional base model check (must match adapter_manifest.json)")
    p_mc.add_argument("--revision", default=None, help="Optional revision check (must match adapter_manifest.json)")
    p_mc.add_argument(
        "--bits", type=int, nargs="*", choices=VALID_MLX_BITS, default=[4, 8], help="Uniform MLX bit widths (4, 6, 8)"
    )
    p_mc.add_argument(
        "--mixed",
        nargs="+",
        choices=sorted(MIXED_QUANT_RECIPES),
        default=None,
        help="Mixed-precision recipes (needs --direct-mlx-merge), writing mlx-mixed-<recipe>/",
    )
    p_mc.add_argument("--min-pixels", type=int, default=None, help="Optional min_pixels check (must match manifest)")
    p_mc.add_argument("--max-pixels", type=int, default=None, help="Optional max_pixels check (must match manifest)")
    p_mc.add_argument("--merged-dir", default=None, help="Optional explicit path for merged BF16 HF weights")
    p_mc.add_argument("--cleanup-merged", action="store_true", help="Remove intermediate merged BF16 dir after convert")
    p_mc.add_argument(
        "--direct-mlx-merge",
        action="store_true",
        help="Merge PEFT LoRA directly into loaded MLX weights in memory and quantize straight to mlx-*bit/ (zero BF16 merged/ disk copy)",
    )
    p_mc.add_argument("--overwrite", action="store_true", help="Overwrite existing merged / mlx-*bit directories")

    p_ev = sub.add_parser("eval", help="Run MLX evaluation on a JSONL strip pack with full receipts & strict parity")
    p_ev.add_argument("--model", required=True, help="Path to MLX model directory (e.g. mlx-4bit/ or mlx-8bit/)")
    p_ev.add_argument("--pack", required=True, help="Pack directory containing JSONL and strip images")
    p_ev.add_argument("--jsonl", default=None, help="JSONL filename/path (default: auto-detect val/parity/dry_run/probe)")
    p_ev.add_argument("--out", required=True, help="Output JSON file or directory")
    p_ev.add_argument("--coord-mode", default=None, help="Coordinate mode (default: manifest or qwen25_abs)")
    p_ev.add_argument("--min-pixels", type=int, default=None, help="min_pixels (default: manifest or V2_MIN_PIXELS)")
    p_ev.add_argument("--max-pixels", type=int, default=None, help="max_pixels (default: manifest or V2_MAX_PIXELS)")
    p_ev.add_argument("--max-tokens", type=int, default=512)
    p_ev.add_argument("--limit", type=int, default=None)
    p_ev.add_argument("--compare-torch", default=None, help="Torch receipts JSON path for B7/B13 parity comparison")
    p_ev.add_argument(
        "--parity-mode",
        choices=VALID_PARITY_MODES,
        default="b7_strict",
        help="Parity gate mode: b7_strict (strict pipeline parity) or b13_quant (quantization parity)",
    )
    p_ev.add_argument(
        "--input-id",
        default=None,
        help="Optional pack input_id override (default: read from pack colab-pack.json if present)",
    )
    p_ev.add_argument("--parity-tol-pt", type=float, default=2.0)
    p_ev.add_argument("--min-parity-strips", type=int, default=30, help="Minimum strips required for parity pass")
    p_ev.add_argument("--enable-thinking", action=argparse.BooleanOptionalAction, default=None)
    p_ev.add_argument("--require-manifest", action="store_true", help="Fail if adapter_manifest.json is absent")

    return ap


def main(argv: list[str] | None = None) -> int:
    args = build_arg_parser().parse_args(argv)
    if args.cmd == "merge-convert":
        return cmd_merge_convert(args)
    if args.cmd == "eval":
        return cmd_eval(args)
    raise ValueError(f"Unknown command: {args.cmd}")


if __name__ == "__main__":
    raise SystemExit(main())
