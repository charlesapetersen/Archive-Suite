#!/usr/bin/env python3
"""Local Mac merge, MLX conversion (4-bit / 8-bit), and parity evaluation for W52 LoRA-v2.

Invoke under Archive Suite's `heavy-lock` whenever loading model weights or running
conversion/evaluation on the Mac.

Subcommands:
  merge-convert  Verify `adapter_manifest.json`, merge LoRA into its pinned HF base
                 (`merge_and_unload()`), write pinned `preprocessor_config.json`
                 (`min_pixels`/`max_pixels`/`size`), convert to MLX via `mlx_vlm.convert`
                 (`--bits 4` and/or `--bits 8`, writing `mlx-4bit/` and/or `mlx-8bit/`),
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
import ctypes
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
    """Write pinned `min_pixels`, `max_pixels`, and `size` into `preprocessor_config.json`."""
    cfg_path = model_dir / "preprocessor_config.json"
    cfg = json.loads(cfg_path.read_text(encoding="utf-8")) if cfg_path.is_file() else {}
    cfg["min_pixels"] = int(min_pixels)
    cfg["max_pixels"] = int(max_pixels)
    size = dict(cfg.get("size") or {})
    size["shortest_edge"] = int(min_pixels)
    size["longest_edge"] = int(max_pixels)
    cfg["size"] = size
    tmp = cfg_path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(cfg, indent=2) + "\n", encoding="utf-8")
    os.chmod(tmp, 0o644)
    os.replace(tmp, cfg_path)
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
) -> dict[str, Any]:
    """Strictly compare MLX receipts against Torch receipts for B7/B13 backend parity.

    Enforces:
      - Zero duplicate strip IDs in either side (and in `expected_strip_ids` if supplied).
      - Exact strip ID set equality (`torch_ids == mlx_ids`, and `== expected_strip_ids` when supplied).
      - `len(torch_ids) >= min_strips` (default 30).
      - 100% valid non-error statuses (`accepted`/`none`, uncapped) and valid geometry on all strips.
      - 100% identical `image_grid_thw`.
      - When `require_gt=True`: every strip carries matching `gt_pdf_markers`, at least 1 positive GT box exists,
        at least 1 predicted box matches BOTH across backends (`< parity_tol_pt`) AND against a true-positive GT
        marker (`matched_gt_tp_boxes >= 1`), and both backends achieve `center_f1 > 0.0` (blocking shared FPs on
        negative controls from passing parity when positives are missed).
      - Zero unmatched boxes between Torch and MLX, and unrounded `max_box_delta_pt < parity_tol_pt`.
    """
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
    matched_boxes_on_positive_strips = 0
    matched_gt_tp_boxes = 0
    mlx_gt_center_tp = 0
    torch_gt_center_tp = 0

    paired_mlx: list[dict[str, Any]] = []
    paired_torch: list[dict[str, Any]] = []

    for sid in common_ids:
        mr = mlx_by_id[sid]
        tr = torch_by_id[sid]
        paired_mlx.append(mr)
        paired_torch.append(tr)

        mst = str(mr.get("status", "unknown"))
        tst = str(tr.get("status", "unknown"))
        if mst not in VALID_NON_ERROR_STATUSES or mr.get("capped"):
            mlx_invalid_statuses.append({"strip_id": sid, "status": mst, "capped": bool(mr.get("capped"))})
        if tst not in VALID_NON_ERROR_STATUSES or tr.get("capped"):
            torch_invalid_statuses.append({"strip_id": sid, "status": tst, "capped": bool(tr.get("capped"))})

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
        if isinstance(gt_eff, list) and len(gt_eff) > 0:
            positive_gt_strips += 1
            positive_gt_boxes += len(gt_eff)

        m_boxes = mr.get("pdf_markers") or []
        t_boxes = tr.get("pdf_markers") or []
        m_gt_map = _match_boxes_to_gt_indices(m_boxes, gt_eff, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt) if gt_eff else {}
        t_gt_map = _match_boxes_to_gt_indices(t_boxes, gt_eff, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt) if gt_eff else {}
        mlx_gt_center_tp += len(m_gt_map)
        torch_gt_center_tp += len(t_gt_map)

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
    compared_boxes = len(box_deltas)
    grid_match_rate = (grid_matches / n) if n else None
    raw_match_rate = round(raw_matches / n, 6) if n else None
    status_match_rate = round(status_matches / n, 6) if n else None
    # Keep unrounded floats for strict `< parity_tol_pt` threshold comparison.
    max_box_delta = float(max(box_deltas)) if box_deltas else None
    med_box_delta = float(statistics.median(box_deltas)) if box_deltas else None
    max_center_delta = float(max(center_deltas)) if center_deltas else None
    med_center_delta = float(statistics.median(center_deltas)) if center_deltas else None

    mlx_f1 = _compute_center_f1_over_receipts(paired_mlx, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt)
    torch_f1 = _compute_center_f1_over_receipts(paired_torch, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt)
    if mlx_f1 is None and isinstance(mlx_summary, dict) and mlx_summary.get("center_f1") is not None:
        mlx_f1 = float(mlx_summary["center_f1"])
    if torch_f1 is None and isinstance(torch_summary, dict) and torch_summary.get("center_f1") is not None:
        torch_f1 = float(torch_summary["center_f1"])
    center_f1_delta = (
        round(mlx_f1 - torch_f1, 6) if (mlx_f1 is not None and torch_f1 is not None) else None
    )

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
    if mlx_invalid_statuses:
        failure_reasons.append(f"MLX has {len(mlx_invalid_statuses)} invalid/error/capped statuses")
    if torch_invalid_statuses:
        failure_reasons.append(f"Torch has {len(torch_invalid_statuses)} invalid/error/capped statuses")
    if invalid_geometry_strips:
        failure_reasons.append(f"{len(invalid_geometry_strips)} strips missing valid geometry")
    if grid_mismatches or grid_match_rate != 1.0:
        failure_reasons.append(f"image_grid_thw mismatch on {len(grid_mismatches)}/{n} strips")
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
        failure_reasons.append("compared_boxes == 0 (need >= 1 matched positive box; undefined max_box_delta_pt fails)")
    if unmatched_mlx_boxes != 0 or unmatched_torch_boxes != 0:
        failure_reasons.append(
            f"unmatched predicted boxes: mlx={unmatched_mlx_boxes}, torch={unmatched_torch_boxes}"
        )
    if max_box_delta is None or not (max_box_delta < float(parity_tol_pt)):
        failure_reasons.append(
            f"unrounded max_box_delta_pt={max_box_delta} >= parity_tol_pt={float(parity_tol_pt)}"
        )

    return {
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
        "invalid_geometry_strips": invalid_geometry_strips,
        "missing_gt_strips": missing_gt_strips,
        "gt_mismatch_strips": gt_mismatch_strips,
        "positive_gt_strips": positive_gt_strips,
        "positive_gt_boxes": positive_gt_boxes,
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
        "unmatched_mlx_boxes": unmatched_mlx_boxes,
        "unmatched_torch_boxes": unmatched_torch_boxes,
        "max_box_delta_pt": max_box_delta,
        "median_box_delta_pt": med_box_delta,
        "max_center_delta_pt": max_center_delta,
        "median_center_delta_pt": med_center_delta,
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
# Subcommand 1: merge-convert
# ---------------------------------------------------------------------------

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
        convert(str(merged_dir), str(target_dir), quantize=True, q_bits=int(bits))
    finally:
        shutil.copy = orig_copy


def cmd_merge_convert(args: argparse.Namespace) -> int:
    import model_store

    model_store.use()  # Must run before huggingface_hub / transformers / mlx_vlm import

    import torch
    from peft import PeftModel
    from transformers import AutoModelForImageTextToText, AutoProcessor

    c = _require_common()
    adapter_dir = Path(args.adapter).resolve()
    out_dir = Path(args.out).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    bits_list = sorted({int(b) for b in args.bits})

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
    builds: dict[str, Any] = {}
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
            "base_model": base_model,
            "revision": revision,
            "adapter": str(adapter_dir),
            "bits": bits,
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
        "base_model": base_model,
        "revision": revision,
        "adapter": str(adapter_dir),
        "merged_dir": str(merged_dir),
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

    mx.set_cache_limit(256 * 2**20)
    swap_start = read_vm_swap_bytes()
    rusage_start = read_rusage_v4_footprint()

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
        )
        print("TORCH_VS_MLX_PARITY:", json.dumps(parity, indent=2), flush=True)

    report = {
        "backend": "mlx",
        "model": str(args.model),
        "model_id": manifest["model_id"] if manifest else None,
        "revision": manifest["revision"] if manifest else None,
        "adapter_sha256": manifest.get("adapter_sha256") if manifest else None,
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

    p_mc = sub.add_parser("merge-convert", help="Verify adapter_manifest.json, merge LoRA, and convert to MLX 4/8-bit")
    p_mc.add_argument("--adapter", required=True, help="Path to LoRA adapter directory (with adapter_manifest.json)")
    p_mc.add_argument("--out", required=True, help="Output directory (writes mlx-4bit/ and/or mlx-8bit/)")
    p_mc.add_argument("--base-model", default=None, help="Optional base model check (must match adapter_manifest.json)")
    p_mc.add_argument("--revision", default=None, help="Optional revision check (must match adapter_manifest.json)")
    p_mc.add_argument("--bits", type=int, nargs="+", choices=(4, 8), default=[4, 8], help="MLX bit widths (4 and/or 8)")
    p_mc.add_argument("--min-pixels", type=int, default=None, help="Optional min_pixels check (must match manifest)")
    p_mc.add_argument("--max-pixels", type=int, default=None, help="Optional max_pixels check (must match manifest)")
    p_mc.add_argument("--merged-dir", default=None, help="Optional explicit path for merged BF16 HF weights")
    p_mc.add_argument("--cleanup-merged", action="store_true", help="Remove intermediate merged BF16 dir after convert")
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
