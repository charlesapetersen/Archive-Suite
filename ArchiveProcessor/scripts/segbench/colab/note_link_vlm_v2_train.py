#!/usr/bin/env python3
"""Colab GPU trainer & evaluator for W52.proc-note-link-vlm-localize (LoRA-v2).

Fixes pre-training audit blockers B4, B5, B11, B12, B13 and Phase-1 adversarial
review blockers:
  - Native processed-pixel `bbox_2d` coordinates via shared `note_link_vlm_common`.
  - Explicit LoRA module-path regex (`llm_only`, `llm_merger`, `qwen35_llm_only`)
    with startup assertion confirming zero accidental `visual.blocks` leakage.
  - Upfront row preflight (image path, EXIF-oriented dimensions, `parse_crop_bounds`,
    `scan_size`, `frame`, `to_pdf`, and explicit target annotations) BEFORE step 1
    or generation 1.
  - Explicit training targets (`crop_px_markers` derived against actual processor
    `image_grid_thw` at encode time, or pre-encoded `markers` with verified
    `coord_mode`, `patch_size`, `expected_grid_thw`, and strict coordinate bounds).
  - Strict token-prefix equality assertion (`inputs.input_ids[:, :prompt_len] == prompt_ids`)
    and pre-flight decoded unmasked target inspection on the first 3 rows.
  - Deterministic greedy decoding (`do_sample=False, repetition_penalty=1.0`, sampling
    fields cleared) with `raw_text`, `raw_with_special_tokens`, and `generated_token_ids`.
  - Binding `dry_run_overfit` gate (center_recall >= 0.95, label_recall >= 0.95,
    pre-tolerance dx/dy bounds, >=4 hard negatives with 0 FPs, mandatory shifted
    translation-equivariance gate, unseen 100% valid schema, non-zero exit on fail).
  - `train_full` upfront enforcement of non-empty `val.jsonl`, `split_manifest.json`,
    and `gate_receipts.json`, unified `adapter_manifest.json` beside every saved
    adapter, full resume signature + mid-epoch loss state, and no fallback promotion
    of unvalidated weights to `best_adapter`.

Modes (`--mode`):
  - `zero_shot_probe`: preflight every model in `pack/probe_models.json` then eval on `pack/probe.jsonl`.
  - `dry_run_overfit`: tiny 16-20 strip overfit gate + `dry_run_shifted.jsonl` + optional `dry_run_unseen.jsonl`.
  - `train_full`: full resumable LoRA training on `pack/train.jsonl` with per-epoch eval on `pack/val.jsonl`.
"""
from __future__ import annotations

import argparse
import copy
import gc
import hashlib
import json
import math
import os
import random
import re
import statistics
import sys
import time
from pathlib import Path
from typing import Any, Iterable

_HERE = Path(__file__).resolve().parent
for _cand in (str(_HERE), str(_HERE.parent)):
    if _cand not in sys.path:
        sys.path.insert(0, _cand)

try:
    import note_link_vlm_common as common
except ModuleNotFoundError:  # pragma: no cover - allows standalone helper import before common is staged
    common = None  # type: ignore[assignment]

DEFAULT_MODEL_ID = getattr(common, "QWEN25_MODEL_ID", "Qwen/Qwen2.5-VL-3B-Instruct")
DEFAULT_REVISION = getattr(common, "QWEN25_DEFAULT_REVISION", "66285546d2b821cf421d4f5eb2576359d3770cd3")
DEFAULT_PATCH_SIZE = getattr(common, "QWEN25_PATCH_SIZE", 14)
QWEN3_PATCH_SIZE = getattr(common, "QWEN3_PATCH_SIZE", 16)
DEFAULT_MIN_PIXELS = getattr(common, "V2_MIN_PIXELS", 3136)
DEFAULT_MAX_PIXELS = getattr(common, "V2_MAX_PIXELS", 500_192)
VALID_COORD_MODES = ("qwen25_abs", "qwen3_norm1000")
REQUIRED_SPLITS = ("train", "val", "diagnostic", "sealed_fresh_test")
REQUIRED_ADAPTER_FILES = ("adapter_config.json", "adapter_model.safetensors")
MIN_PARITY_STRIPS = 30
MIN_B7_PARITY_STRIPS = 4
B13_MAX_MEDIAN_BOX_DELTA_PT = 1.5
B13_MAX_P90_BOX_DELTA_PT = 3.5
B13_MIN_CENTER_F1_DELTA = -0.05
B13_MAX_PAIRED_LOSS_EXCESS = 2
B13_MIN_PAIRED_BOX_AGREEMENT = 0.90
B13_PARITY_MODES = ("b13_quant", "b13_v3_strict")
# Dec 27 plan v3 (§3.5): the binding dry-run check is the independent Gate-2 v3 verifier, and the legacy
# 100% unseen-schema check is replaced by Gate 3's >= 99.0% valid-schema bar on the 400 unseen validation
# strips (measurement review pass 23, finding 5: reported before train_full unblocks).
GATE2_V3_SPEC_VERSION = "gate2_v3_spec.v1"
GATE3_MIN_SCHEMA_STRIPS = 400
GATE3_MIN_VALID_SCHEMA_RATE = 0.99
GATE2_V3_SUPERSEDED_DRY_RUN_CHECKS = frozenset({"unseen_valid_schema"})
COMMIT_SHA_RE = re.compile(r"^[0-9a-fA-F]{40}$")
SHA256_RE = re.compile(r"^[0-9a-fA-F]{64}$")

# Explicit LoRA target regexes (B12):
# - `llm_only`: Qwen2.5-VL / Qwen3-VL language-model self_attn + mlp ONLY (zero visual.blocks, zero visual.merger).
# - `llm_merger`: same LLM projections PLUS vision-language merger linear layers, still excluding `visual.blocks`.
# - `qwen35_llm_only`: matches `train_seg.py:187-189` (hybrid Gated DeltaNet `linear_attn` + `self_attn` + `mlp`).
LLM_ONLY_REGEX = (
    r"^(?!.*(?:^|\.)visual(?:\.|$))"
    r"(?:.*\.)?layers\.\d+\."
    r"(?:self_attn\.(?:q_proj|k_proj|v_proj|o_proj)|mlp\.(?:gate_proj|up_proj|down_proj))$"
)
VISUAL_MERGER_REGEX = (
    r"^(?:.*\.)?visual\."
    r"(?:merger\.(?:mlp\.(?:0|2)|linear_fc[12]|.*linear.*)|"
    r"deepstack_merger_list\.\d+\.(?:linear_fc[12]|mlp\.(?:0|2)))$"
)
LLM_MERGER_REGEX = f"(?:{LLM_ONLY_REGEX})|(?:{VISUAL_MERGER_REGEX})"
QWEN35_LLM_ONLY_REGEX = (
    r"^(?!.*(?:^|\.)visual(?:\.|$))"
    r".*language_model.*\.(?:self_attn\.(?:q_proj|k_proj|v_proj|o_proj)"
    r"|linear_attn\.(?:in_proj_qkv|in_proj_z|in_proj_a|in_proj_b|out_proj)"
    r"|mlp\.(?:gate_proj|up_proj|down_proj))$"
)

LORA_SCOPE_PATTERNS: dict[str, str] = {
    "llm_only": LLM_ONLY_REGEX,
    "llm_merger": LLM_MERGER_REGEX,
    "qwen35_llm_only": QWEN35_LLM_ONLY_REGEX,
}


def _require_common():
    global common
    if common is None:
        import note_link_vlm_common as _common
        common = _common
    return common


# ---------------------------------------------------------------------------
# Pure-Python helpers (unit-testable with zero GPU and zero torch download)
# ---------------------------------------------------------------------------

def matched_lora_modules(param_names: Iterable[str], scope: str) -> list[str]:
    """Return sorted unique module names matched by PEFT full-match regex for `scope`."""
    if scope not in LORA_SCOPE_PATTERNS:
        raise ValueError(f"Unknown lora_scope {scope!r}; expected one of {sorted(LORA_SCOPE_PATTERNS)}")
    pattern = re.compile(LORA_SCOPE_PATTERNS[scope])
    matched: set[str] = set()
    for raw_name in param_names:
        name = raw_name[:-7] if raw_name.endswith(".weight") else raw_name
        if pattern.fullmatch(name):
            matched.add(name)
    return sorted(matched)


def summarize_lora_modules(matched_names: Iterable[str], scope: str) -> dict[str, Any]:
    """Categorize matched LoRA module names to audit LLM vs vision-tower coverage."""
    names = sorted(set(matched_names))
    llm_self_attn: list[str] = []
    llm_linear_attn: list[str] = []
    llm_mlp: list[str] = []
    visual_merger: list[str] = []
    visual_blocks: list[str] = []
    visual_other: list[str] = []
    other: list[str] = []

    for name in names:
        is_visual = bool(re.search(r"(?:^|\.)visual(?:\.|$)", name))
        if is_visual:
            if ".blocks." in name or name.startswith("visual.blocks."):
                visual_blocks.append(name)
            elif ".merger." in name or name.startswith("visual.merger.") or "deepstack_merger_list." in name:
                visual_merger.append(name)
            else:
                visual_other.append(name)
        elif ".self_attn." in name:
            llm_self_attn.append(name)
        elif ".linear_attn." in name:
            llm_linear_attn.append(name)
        elif ".mlp." in name:
            llm_mlp.append(name)
        else:
            other.append(name)

    llm_count = len(llm_self_attn) + len(llm_linear_attn) + len(llm_mlp)
    visual_count = len(visual_merger) + len(visual_blocks) + len(visual_other)
    return {
        "scope": scope,
        "pattern": LORA_SCOPE_PATTERNS[scope],
        "total_matched": len(names),
        "llm_count": llm_count,
        "llm_self_attn_count": len(llm_self_attn),
        "llm_linear_attn_count": len(llm_linear_attn),
        "llm_mlp_count": len(llm_mlp),
        "visual_count": visual_count,
        "visual_merger_count": len(visual_merger),
        "visual_blocks_count": len(visual_blocks),
        "visual_other_count": len(visual_other),
        "other_count": len(other),
        "sample_matched": names[:12],
    }


def assert_lora_scope(param_names: Iterable[str], scope: str) -> dict[str, Any]:
    """Assert that `scope` hits the intended LLM (and optional merger) modules with zero visual.blocks leakage."""
    matched = matched_lora_modules(param_names, scope)
    summary = summarize_lora_modules(matched, scope)
    if summary["total_matched"] == 0 or summary["llm_count"] == 0:
        raise AssertionError(f"LoRA scope {scope!r} matched 0 LLM modules: {summary}")
    if summary["visual_blocks_count"] != 0 or summary["visual_other_count"] != 0:
        raise AssertionError(
            f"LoRA scope {scope!r} leaked into visual.blocks/other: "
            f"visual_blocks={summary['visual_blocks_count']}, visual_other={summary['visual_other_count']}"
        )
    if scope in ("llm_only", "qwen35_llm_only") and summary["visual_count"] != 0:
        raise AssertionError(f"LoRA scope {scope!r} matched visual modules: {summary}")
    if scope == "llm_merger" and summary["visual_merger_count"] == 0:
        raise AssertionError(f"LoRA scope 'llm_merger' matched 0 visual.merger modules: {summary}")
    if scope == "qwen35_llm_only":
        if summary["llm_linear_attn_count"] == 0 or summary["llm_self_attn_count"] == 0 or summary["llm_mlp_count"] == 0:
            raise AssertionError(f"LoRA scope 'qwen35_llm_only' missing hybrid projections: {summary}")
    return summary


def grad_accum_divisor(step_idx: int, total_steps: int, grad_accum: int) -> int:
    """Exact gradient-accumulation divisor for 0-based `step_idx` in an epoch of `total_steps`."""
    if grad_accum < 1:
        raise ValueError(f"grad_accum must be >= 1, got {grad_accum}")
    if total_steps < 1:
        raise ValueError(f"total_steps must be >= 1, got {total_steps}")
    if not (0 <= step_idx < total_steps):
        raise ValueError(f"step_idx {step_idx} out of range [0, {total_steps})")
    chunk_start = (step_idx // grad_accum) * grad_accum
    return min(grad_accum, total_steps - chunk_start)


def cosine_warmup_lr_multiplier(
    step: int,
    total_steps: int,
    *,
    warmup_ratio: float = 0.08,
    min_lr_ratio: float = 0.1,
) -> float:
    """Linear warmup over `warmup_ratio` of `total_steps`, then cosine decay to `min_lr_ratio`."""
    if not (0.0 <= min_lr_ratio <= 1.0):
        raise ValueError(f"min_lr_ratio must be in [0, 1], got {min_lr_ratio}")
    if not (0.0 <= warmup_ratio < 1.0):
        raise ValueError(f"warmup_ratio must be in [0, 1), got {warmup_ratio}")
    if total_steps <= 1:
        return 1.0
    step = max(0, int(step))
    warmup_steps = max(1, int(math.ceil(warmup_ratio * total_steps))) if warmup_ratio > 0 else 0
    if warmup_steps >= total_steps:
        return min(1.0, (step + 1) / float(total_steps))
    if step < warmup_steps:
        return (step + 1) / float(warmup_steps)
    decay_steps = total_steps - warmup_steps
    if decay_steps <= 1:
        return float(min_lr_ratio)
    progress = min(1.0, (step - warmup_steps) / float(decay_steps - 1))
    cosine = 0.5 * (1.0 + math.cos(math.pi * progress))
    return float(min_lr_ratio + (1.0 - min_lr_ratio) * cosine)


def _to_1d_int_list(ids: Any) -> list[int]:
    if hasattr(ids, "tolist"):
        ids = ids.tolist()
    if isinstance(ids, (list, tuple)) and ids and isinstance(ids[0], (list, tuple)):
        if len(ids) != 1:
            raise ValueError(f"Expected batch size 1, got {len(ids)}")
        ids = ids[0]
    return [int(x) for x in ids]


def assert_token_prefix_equal(full_ids: Any, prompt_ids: Any) -> int:
    """Assert `full_ids[:len(prompt_ids)] == prompt_ids` and that target tokens follow."""
    full_seq = _to_1d_int_list(full_ids)
    prompt_seq = _to_1d_int_list(prompt_ids)
    prompt_len = len(prompt_seq)
    if prompt_len == 0:
        raise ValueError("prompt_ids is empty")
    if len(full_seq) <= prompt_len:
        raise ValueError(
            f"full_ids length ({len(full_seq)}) must exceed prompt_ids length ({prompt_len}); "
            "no unmasked target tokens would remain"
        )
    if full_seq[:prompt_len] != prompt_seq:
        mismatch = next((i for i, (a, b) in enumerate(zip(full_seq, prompt_seq)) if a != b), prompt_len)
        lo = max(0, mismatch - 4)
        hi = min(prompt_len, mismatch + 4)
        raise ValueError(
            f"Token prefix mismatch at index {mismatch} (prompt_len={prompt_len}): "
            f"full[{lo}:{hi}]={full_seq[lo:hi]} != prompt[{lo}:{hi}]={prompt_seq[lo:hi]}"
        )
    return prompt_len


def example_loss_weight(num_markers: int, *, neg_weight: float = 0.35) -> float:
    """Balanced loss multiplier: downweight empty `[]` strips so 2-token negatives do not dominate."""
    if neg_weight < 0.0:
        raise ValueError(f"neg_weight must be >= 0, got {neg_weight}")
    return float(neg_weight) if num_markers == 0 else 1.0


def default_patch_size_for_coord_mode(coord_mode: str) -> int:
    """Return architecture default vision patch size for `coord_mode` (14 for Qwen2.5-VL, 16 for Qwen3/3.5)."""
    if coord_mode == "qwen3_norm1000":
        return int(QWEN3_PATCH_SIZE)
    if coord_mode == "qwen25_abs":
        return int(DEFAULT_PATCH_SIZE)
    raise ValueError(f"Unknown coord_mode {coord_mode!r}; expected one of {VALID_COORD_MODES}")


def is_pinned_commit_sha(revision: Any) -> bool:
    return isinstance(revision, str) and bool(COMMIT_SHA_RE.fullmatch(revision.strip()))


def is_sha256_hex(val: Any) -> bool:
    return isinstance(val, str) and bool(SHA256_RE.fullmatch(val.strip()))


def _strict_int(val: Any, name: str) -> int:
    if isinstance(val, bool) or not isinstance(val, int):
        raise ValueError(f"{name} must be a strict int (no bool/float), got {val!r}")
    return val


def require_pinned_revision(model_id: str, revision: Any, *, allow_local: bool = True) -> str:
    """Require a pinned 40-char Hugging Face commit SHA for remote models (never None or floating branch)."""
    if allow_local and model_id and Path(str(model_id)).is_dir():
        return str(revision).strip() if isinstance(revision, str) and revision.strip() else "local"
    if not is_pinned_commit_sha(revision):
        raise ValueError(
            f"Model {model_id!r} requires a pinned 40-char Hugging Face commit SHA revision (got {revision!r})"
        )
    return str(revision).strip()


def is_valid_checkpoint_metrics(metrics: dict[str, Any] | None) -> bool:
    """Return True only when validation metrics cover 100% of rows and at least 1 GT marker."""
    if not isinstance(metrics, dict):
        return False
    rows = int(metrics.get("rows") or 0)
    scored = int(metrics.get("scored_rows") or 0)
    gt_total = int(metrics.get("gt_total") or 0)
    return rows > 0 and scored == rows and gt_total >= 1


def checkpoint_rank_key(metrics: dict[str, Any]) -> tuple[float, int, float]:
    """Rank validation checkpoints by highest `center_f1`, lowest `fp`, lowest `median_center_err_pt`."""
    f1 = float(metrics.get("center_f1") or 0.0)
    fp = int(metrics.get("fp") if metrics.get("fp") is not None else 10**9)
    med_err = metrics.get("median_center_err_pt")
    if med_err is None:
        dx = metrics.get("median_dx_pt")
        dy = metrics.get("median_dy_pt")
        if dx is not None and dy is not None:
            med_err = math.hypot(float(dx), float(dy))
        else:
            med_err = float("inf")
    else:
        med_err = float(med_err)
    return (round(f1, 6), -fp, -med_err)


def is_better_checkpoint(candidate: dict[str, Any], best: dict[str, Any] | None) -> bool:
    """Return True if valid scored `candidate` beats `best` under `checkpoint_rank_key`."""
    if not is_valid_checkpoint_metrics(candidate):
        return False
    if best is None or not is_valid_checkpoint_metrics(best):
        return True
    return checkpoint_rank_key(candidate) > checkpoint_rank_key(best)


def _gt_matches_reference(
    gt_a: list[dict[str, Any]], gt_b: list[dict[str, Any]], *, tol_pt: float = 2.0
) -> bool:
    """Return True if at least one GT marker in `gt_a` matches a same-label GT marker in `gt_b` within `tol_pt`."""
    c = _require_common()
    for ma in gt_a:
        la = c.normalize_label(str(ma.get("label", "")))
        ba = _marker_box(ma)
        cxa, cya = 0.5 * (ba[0] + ba[2]), 0.5 * (ba[1] + ba[3])
        for mb in gt_b:
            lb = c.normalize_label(str(mb.get("label", "")))
            if la != lb:
                continue
            bb = _marker_box(mb)
            cxb, cyb = 0.5 * (bb[0] + bb[2]), 0.5 * (bb[1] + bb[3])
            if abs(cxa - cxb) <= tol_pt and abs(cya - cyb) <= tol_pt:
                return True
    return False


def _decoded_rgb_sha256(path: Path) -> str:
    c = _require_common()
    img = c.load_image_rgb(path)
    h = hashlib.sha256()
    h.update(f"{img.width}x{img.height}:".encode("ascii"))
    h.update(img.tobytes())
    return h.hexdigest()


def verify_shifted_split(
    train_rows: list[dict[str, Any]],
    shifted_rows: list[dict[str, Any]],
    pack_dir: Path | None = None,
    *,
    min_shift_px: int = 8,
) -> dict[str, Any]:
    """Verify every `dry_run_shifted.jsonl` row is a genuinely crop-shifted positive view of a training strip."""
    if len(shifted_rows) < 4:
        raise ValueError(f"dry_run_shifted requires >= 4 shifted positive strips, got {len(shifted_rows)}")

    train_by_id: dict[str, tuple[dict[str, Any], list[int]]] = {}
    train_by_page: dict[tuple[Any, Any], list[tuple[str, dict[str, Any], list[int]]]] = {}
    train_image_hashes: set[str] = set()
    train_pixel_hashes: set[str] = set()

    for idx, row in enumerate(train_rows):
        sid = row_strip_id(row, idx)
        geom = extract_geometry(row)
        if geom is None:
            continue
        cb = geom[0]
        train_by_id[sid] = (row, cb)
        page_key = (row.get("work_key") or row.get("key"), row.get("page_index"))
        train_by_page.setdefault(page_key, []).append((sid, row, cb))
        if pack_dir is not None and (row.get("image_rel") or row.get("image")):
            p = resolve_image_path(pack_dir, row)
            if p.is_file():
                train_image_hashes.add(file_sha256(p))
                train_pixel_hashes.add(_decoded_rgb_sha256(p))

    verified_count = 0
    unshifted_rows = 0
    min_observed_shift: int | None = None

    for idx, row in enumerate(shifted_rows):
        sid = row_strip_id(row, idx)
        if sid in train_by_id:
            raise ValueError(f"dry_run_shifted[{idx}] ({sid}) reuses training strip_id")
        geom = extract_geometry(row)
        if geom is None:
            raise ValueError(f"dry_run_shifted[{idx}] ({sid}) missing required crop geometry")
        scb = geom[0]
        sgt = row.get("gt_pdf_markers")
        if not isinstance(sgt, list) or len(sgt) == 0:
            raise ValueError(f"dry_run_shifted[{idx}] ({sid}) must carry >= 1 positive gt_pdf_markers")

        parent_id = row.get("source_strip_id") or row.get("parent_strip_id")
        page_key = (row.get("work_key") or row.get("key"), row.get("page_index"))
        page_trains = train_by_page.get(page_key, [])

        if parent_id is not None:
            parent_id_str = str(parent_id)
            if parent_id_str not in train_by_id:
                raise ValueError(
                    f"dry_run_shifted[{idx}] ({sid}) source_strip_id={parent_id_str!r} not found in dry_run_train"
                )
            prow, pcb = train_by_id[parent_id_str]
            p_page = (prow.get("work_key") or prow.get("key"), prow.get("page_index"))
            if page_key != p_page:
                raise ValueError(
                    f"dry_run_shifted[{idx}] ({sid}) page {page_key} != parent {parent_id_str!r} page {p_page}"
                )
            pgt = prow.get("gt_pdf_markers") or []
            if not _gt_matches_reference(sgt, pgt):
                raise ValueError(
                    f"dry_run_shifted[{idx}] ({sid}) gt_pdf_markers do not match parent {parent_id_str!r}"
                )
            candidates = [(parent_id_str, prow, pcb)]
        else:
            candidates = [
                (tsid, trow, tcb)
                for tsid, trow, tcb in page_trains
                if isinstance(trow.get("gt_pdf_markers"), list)
                and _gt_matches_reference(sgt, trow["gt_pdf_markers"])
            ]
            if not candidates:
                raise ValueError(
                    f"dry_run_shifted[{idx}] ({sid}) has no matching positive training strip on page {page_key}"
                )

        # Must be shifted relative to EVERY training strip on the same page (never an unchanged copy).
        same_page_bounds = [tcb for _, _, tcb in page_trains] or [tcb for _, _, tcb in candidates]
        nearest_shift = min(max(abs(scb[0] - tcb[0]), abs(scb[1] - tcb[1])) for tcb in same_page_bounds)
        if nearest_shift < int(min_shift_px):
            unshifted_rows += 1
            raise ValueError(
                f"dry_run_shifted[{idx}] ({sid}) crop_bounds {scb} shifted by only {nearest_shift} px "
                f"(need >= {int(min_shift_px)} px from every training crop on page {page_key})"
            )

        if pack_dir is not None and (row.get("image_rel") or row.get("image")):
            sp = resolve_image_path(pack_dir, row)
            if sp.is_file():
                if file_sha256(sp) in train_image_hashes or _decoded_rgb_sha256(sp) in train_pixel_hashes:
                    unshifted_rows += 1
                    raise ValueError(
                        f"dry_run_shifted[{idx}] ({sid}) image pixels are identical to a dry_run_train strip"
                    )

        verified_count += 1
        min_observed_shift = nearest_shift if min_observed_shift is None else min(min_observed_shift, nearest_shift)

    return {
        "shift_verified": True,
        "verified_shifted_rows": verified_count,
        "unshifted_rows": unshifted_rows,
        "min_shift_px": min_observed_shift,
    }


def verify_disjoint_unseen_split(
    train_rows: list[dict[str, Any]],
    unseen_rows: list[dict[str, Any]],
    pack_dir: Path | None = None,
) -> dict[str, Any]:
    """Verify `dry_run_unseen.jsonl` shares zero strip IDs, crops, or image hashes with `dry_run_train.jsonl`."""
    train_ids: set[str] = set()
    train_crops: set[tuple[Any, Any, tuple[int, ...]]] = set()
    train_hashes: set[str] = set()
    for idx, row in enumerate(train_rows):
        train_ids.add(row_strip_id(row, idx))
        geom = extract_geometry(row)
        if geom is not None:
            train_crops.add((row.get("work_key") or row.get("key"), row.get("page_index"), tuple(geom[0])))
        if pack_dir is not None and (row.get("image_rel") or row.get("image")):
            p = resolve_image_path(pack_dir, row)
            if p.is_file():
                train_hashes.add(file_sha256(p))

    for idx, row in enumerate(unseen_rows):
        sid = row_strip_id(row, idx)
        if sid in train_ids:
            raise ValueError(f"dry_run_unseen[{idx}] ({sid}) overlaps dry_run_train strip_id")
        geom = extract_geometry(row)
        if geom is not None:
            ck = (row.get("work_key") or row.get("key"), row.get("page_index"), tuple(geom[0]))
            if ck in train_crops:
                raise ValueError(f"dry_run_unseen[{idx}] ({sid}) duplicates a dry_run_train crop {ck}")
        if pack_dir is not None and (row.get("image_rel") or row.get("image")):
            p = resolve_image_path(pack_dir, row)
            if p.is_file() and file_sha256(p) in train_hashes:
                raise ValueError(f"dry_run_unseen[{idx}] ({sid}) image bytes match a dry_run_train strip")

    return {"unseen_disjoint_verified": True, "unseen_rows": len(unseen_rows)}


def evaluate_dry_run_gate(
    final_loss: float,
    train_metrics: dict[str, Any],
    *,
    shifted_metrics: dict[str, Any] | None = None,
    unseen_metrics: dict[str, Any] | None = None,
    allow_no_shifted: bool = False,
    allow_no_unseen: bool = False,
) -> dict[str, Any]:
    """Evaluate binding dry-run overfit, translation-equivariance, and unseen-schema gates."""
    failures: list[str] = []
    checks: dict[str, Any] = {}

    def _check(name: str, ok: bool, detail: str) -> None:
        checks[name] = {"passed": bool(ok), "detail": detail}
        if not ok:
            failures.append(f"{name}: {detail}")

    _check("final_loss", final_loss < 0.10, f"{final_loss:.4f} (need < 0.10)")

    t_rows = int(train_metrics.get("rows") or 0)
    t_scored = int(train_metrics.get("scored_rows") or 0)
    _check(
        "train_all_rows_scored",
        t_rows >= 5 and t_scored == t_rows,
        f"scored_rows={t_scored}/{t_rows} (need >= 5 rows and 100% scored)",
    )

    gt_total = int(train_metrics.get("gt_total") or 0)
    _check("train_positive_gt", gt_total >= 1, f"gt_total={gt_total} (need >= 1)")

    valid_rate = float(train_metrics.get("valid_schema_rate") or 0.0)
    has_t_counts = (
        isinstance(train_metrics.get("invalid_schema_count"), int)
        and not isinstance(train_metrics.get("invalid_schema_count"), bool)
        and isinstance(train_metrics.get("capped_count"), int)
        and not isinstance(train_metrics.get("capped_count"), bool)
    )
    invalid_n = int(train_metrics["invalid_schema_count"]) if has_t_counts else -1
    capped_n = int(train_metrics["capped_count"]) if has_t_counts else -1
    _check(
        "valid_schema",
        has_t_counts and valid_rate == 1.0 and invalid_n == 0 and capped_n == 0,
        f"rate={valid_rate:.4f}, invalid={train_metrics.get('invalid_schema_count')!r}, "
        f"capped={train_metrics.get('capped_count')!r} (need 100% valid, explicit 0 invalid/capped)",
    )

    label_recall = float(train_metrics.get("label_recall") or 0.0)
    center_recall = float(train_metrics.get("center_recall") or 0.0)
    _check("label_recall", label_recall >= 0.95, f"{label_recall:.4f} (need >= 0.95)")
    _check("center_recall", center_recall >= 0.95, f"{center_recall:.4f} (need >= 0.95)")

    label_tp = int(train_metrics.get("label_tp") or 0)
    center_tp = int(train_metrics.get("center_tp") or 0)
    beyond_tol_gt = max(0, label_tp - center_tp)
    _check(
        "beyond_tolerance_gt",
        beyond_tol_gt == 0,
        f"{beyond_tol_gt} same-label matched GT markers fell outside center tolerance (need 0)",
    )

    hn_strips = int(train_metrics.get("hard_negative_strips") or 0)
    hn_fp = int(train_metrics.get("hard_negative_fp") or 0)
    _check("hard_negative_strips", hn_strips >= 4, f"{hn_strips} hard-negative [] strips (need >= 4)")
    _check(
        "hard_negative_fp",
        hn_fp == 0,
        f"{hn_fp} FPs across {hn_strips} hard-negative [] strips (need 0)",
    )

    for axis in ("dx", "dy"):
        med = train_metrics.get(f"median_{axis}_pt")
        mx = train_metrics.get(f"max_{axis}_pt")
        _check(
            f"median_{axis}_pt",
            med is not None and float(med) < 3.0,
            f"{med} pt (need < 3.0 pt)",
        )
        _check(
            f"max_{axis}_pt",
            mx is not None and float(mx) < 5.0,
            f"{mx} pt (need < 5.0 pt)",
        )

    # Shifted translation-equivariance gate (mandatory unless --allow-no-shifted).
    if shifted_metrics is None:
        if not allow_no_shifted:
            _check(
                "shifted_present",
                False,
                "missing dry_run_shifted.jsonl (required for translation-equivariance gate)",
            )
    else:
        s_total = int(shifted_metrics.get("rows") or 0)
        s_scored = int(shifted_metrics.get("scored_rows") or 0)
        s_gt_total = int(shifted_metrics.get("gt_total") or 0)
        s_shift_verified = shifted_metrics.get("shift_verified") is True
        s_verified_rows = int(shifted_metrics.get("verified_shifted_rows") or 0)
        s_unshifted = int(shifted_metrics.get("unshifted_rows") or 0)
        s_valid = float(shifted_metrics.get("valid_schema_rate") or 0.0)
        has_s_counts = (
            isinstance(shifted_metrics.get("invalid_schema_count"), int)
            and not isinstance(shifted_metrics.get("invalid_schema_count"), bool)
            and isinstance(shifted_metrics.get("capped_count"), int)
            and not isinstance(shifted_metrics.get("capped_count"), bool)
        )
        s_invalid = int(shifted_metrics["invalid_schema_count"]) if has_s_counts else -1
        s_capped = int(shifted_metrics["capped_count"]) if has_s_counts else -1
        s_crec = float(shifted_metrics.get("center_recall") or 0.0)
        s_mdx = shifted_metrics.get("median_dx_pt")
        s_mdy = shifted_metrics.get("median_dy_pt")
        _check(
            "shifted_all_rows_scored",
            s_total >= 4 and s_scored == s_total,
            f"scored_rows={s_scored}/{s_total} (need >= 4 and 100% scored)",
        )
        _check(
            "shifted_positive_gt",
            s_gt_total >= 1,
            f"gt_total={s_gt_total} (need >= 1 positive shifted marker)",
        )
        _check(
            "shifted_crop_verified",
            s_shift_verified and s_verified_rows >= 4 and s_verified_rows == s_total and s_unshifted == 0,
            f"shift_verified={s_shift_verified}, verified={s_verified_rows}/{s_total}, unshifted={s_unshifted} "
            f"(need 100% of >= 4 rows verified and 0 unshifted)",
        )
        _check(
            "shifted_valid_schema",
            has_s_counts and s_valid == 1.0 and s_invalid == 0 and s_capped == 0,
            f"rate={s_valid:.4f}, invalid={shifted_metrics.get('invalid_schema_count')!r}, "
            f"capped={shifted_metrics.get('capped_count')!r} (need 100% valid, explicit 0 invalid/capped)",
        )
        _check("shifted_center_recall", s_crec >= 0.85, f"{s_crec:.4f} (need >= 0.85)")
        _check(
            "shifted_median_dx_pt",
            s_mdx is not None and float(s_mdx) < 4.0,
            f"{s_mdx} pt (need < 4.0 pt)",
        )
        _check(
            "shifted_median_dy_pt",
            s_mdy is not None and float(s_mdy) < 4.0,
            f"{s_mdy} pt (need < 4.0 pt)",
        )

    # Unseen dev split schema & scoring gate (mandatory unless --allow-no-unseen).
    if unseen_metrics is None:
        if not allow_no_unseen:
            _check(
                "unseen_present",
                False,
                "missing dry_run_unseen.jsonl (required for unseen schema & localization gate)",
            )
    else:
        u_total = int(unseen_metrics.get("rows") or 0)
        u_scored = int(unseen_metrics.get("scored_rows") or 0)
        u_valid = float(unseen_metrics.get("valid_schema_rate") or 0.0)
        has_u_counts = (
            isinstance(unseen_metrics.get("invalid_schema_count"), int)
            and not isinstance(unseen_metrics.get("invalid_schema_count"), bool)
            and isinstance(unseen_metrics.get("capped_count"), int)
            and not isinstance(unseen_metrics.get("capped_count"), bool)
        )
        u_invalid = int(unseen_metrics["invalid_schema_count"]) if has_u_counts else -1
        u_capped = int(unseen_metrics["capped_count"]) if has_u_counts else -1
        _check(
            "unseen_all_rows_scored",
            u_total >= 1 and u_scored == u_total,
            f"scored_rows={u_scored}/{u_total} (need >= 1 row and 100% scored)",
        )
        _check(
            "unseen_valid_schema",
            has_u_counts and u_valid == 1.0 and u_invalid == 0 and u_capped == 0,
            f"rate={u_valid:.4f}, invalid={unseen_metrics.get('invalid_schema_count')!r}, "
            f"capped={unseen_metrics.get('capped_count')!r} (need 100% valid, explicit 0 invalid/capped)",
        )

    return {"passed": len(failures) == 0, "checks": checks, "failures": failures}


def _row_work_key(row: dict[str, Any], *, split_name: str, idx: int) -> str:
    raw_wk = row.get("work_key")
    raw_k = row.get("key")
    wk = raw_wk.strip() if isinstance(raw_wk, str) and raw_wk.strip() else None
    k = raw_k.strip() if isinstance(raw_k, str) and raw_k.strip() else None
    if wk is not None and k is not None and wk != k:
        raise ValueError(
            f"{split_name}[{idx}] ({row_strip_id(row, idx)}): contradictory work_key={wk!r} vs key={k!r}"
        )
    resolved = wk if wk is not None else k
    if not resolved:
        raise ValueError(f"{split_name}[{idx}] ({row_strip_id(row, idx)}): missing required work_key/key")
    return resolved


def validate_split_manifest(
    pack_dir: Path,
    *,
    train_rows: list[dict[str, Any]] | None = None,
    val_rows: list[dict[str, Any]] | None = None,
    parity_rows: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Enforce split hygiene before `train_full`: canonical disjointness across splits AND row reconciliation."""
    manifest_path = pack_dir / "split_manifest.json"
    if not manifest_path.is_file():
        raise ValueError(f"train_full requires split_manifest.json in {pack_dir}")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if not isinstance(manifest, dict):
        raise ValueError("split_manifest.json must be a JSON object")
    if manifest.get("split_verified") is not True:
        raise ValueError(f"split_manifest.json must assert split_verified=True (got {manifest.get('split_verified')!r})")
    if manifest.get("dhash_checked") is not True:
        raise ValueError(f"split_manifest.json must assert dhash_checked=True (got {manifest.get('dhash_checked')!r})")

    # Validate explicit overlap counters/lists if provided.
    for key in ("overlaps", "overlap_counts", "cross_split_overlaps"):
        ov = manifest.get(key)
        if ov is None:
            continue
        if isinstance(ov, dict):
            bad = {
                k: v
                for k, v in ov.items()
                if (isinstance(v, (int, float)) and v != 0) or (isinstance(v, (list, dict, set)) and len(v) > 0)
            }
            if bad:
                raise ValueError(f"split_manifest.json reports non-zero {key}: {bad}")
        elif isinstance(ov, list) and len(ov) > 0:
            raise ValueError(f"split_manifest.json reports non-empty {key}: {ov}")
        elif isinstance(ov, (int, float)) and ov != 0:
            raise ValueError(f"split_manifest.json reports non-zero {key}: {ov}")

    splits_map = manifest.get("splits") or manifest.get("works") or manifest.get("work_keys")
    if not isinstance(splits_map, dict):
        raise ValueError(
            "split_manifest.json must declare a 'splits' (or 'works'/'work_keys') mapping covering "
            f"{REQUIRED_SPLITS}"
        )
    missing_splits = [s for s in REQUIRED_SPLITS if s not in splits_map]
    if missing_splits:
        raise ValueError(f"split_manifest.json missing required splits: {missing_splits}")

    def _extract_canonical_sets(entry: Any) -> dict[str, set[str]]:
        out: dict[str, set[str]] = {
            "work_ids": set(),
            "titles": set(),
            "image_hashes": set(),
            "dhashes": set(),
        }
        if isinstance(entry, list):
            out["work_ids"].update(str(x).strip() for x in entry if str(x).strip())
            return out
        if isinstance(entry, dict):
            for field in ("work_keys", "works", "keys", "items"):
                vals = entry.get(field)
                if isinstance(vals, list):
                    out["work_ids"].update(str(x).strip() for x in vals if str(x).strip())
            vals = entry.get("titles")
            if isinstance(vals, list):
                out["titles"].update(" ".join(str(x).strip().lower().split()) for x in vals if str(x).strip())
            for field in ("image_sha256", "page_sha256"):
                vals = entry.get(field)
                if isinstance(vals, list):
                    out["image_hashes"].update(str(x).strip().lower() for x in vals if str(x).strip())
            vals = entry.get("dhashes")
            if isinstance(vals, list):
                out["dhashes"].update(str(x).strip().lower() for x in vals if str(x).strip())
            return out
        raise ValueError(f"Unsupported split entry format in split_manifest.json: {type(entry).__name__}")

    all_split_names = list(splits_map.keys())
    parsed_sets = {s: _extract_canonical_sets(splits_map[s]) for s in all_split_names}
    hash_declared = {
        s: isinstance(splits_map[s], dict)
        and any(isinstance(splits_map[s].get(f), list) for f in ("image_sha256", "page_sha256"))
        for s in all_split_names
    }
    for s in REQUIRED_SPLITS:
        if not parsed_sets[s]["work_ids"]:
            raise ValueError(f"split_manifest.json split {s!r} has no recorded work identities")

    for i, s1 in enumerate(all_split_names):
        for s2 in all_split_names[i + 1 :]:
            for category in ("work_ids", "titles", "image_hashes", "dhashes"):
                inter = parsed_sets[s1][category] & parsed_sets[s2][category]
                if inter:
                    raise ValueError(
                        f"split_manifest.json overlap between {s1!r} and {s2!r} in {category!r}: {sorted(inter)[:5]}"
                    )

    # Reconcile actual dataset rows against the declared split manifest.
    def _check_rows_membership(rows: list[dict[str, Any]], *, split_name: str, allowed_split: str) -> set[str]:
        allowed_works = parsed_sets[allowed_split]["work_ids"]
        allowed_hashes = parsed_sets[allowed_split]["image_hashes"]
        forbidden_works = set().union(
            *(parsed_sets[s]["work_ids"] for s in all_split_names if s != allowed_split)
        )
        forbidden_hashes = set().union(
            *(parsed_sets[s]["image_hashes"] for s in all_split_names if s != allowed_split)
        )
        observed_hashes: set[str] = set()
        for idx, row in enumerate(rows):
            wk = _row_work_key(row, split_name=split_name, idx=idx)
            if wk in forbidden_works:
                raise ValueError(
                    f"{split_name}[{idx}] ({row_strip_id(row, idx)}): work_key {wk!r} belongs to a non-{allowed_split} split"
                )
            if wk not in allowed_works:
                raise ValueError(
                    f"{split_name}[{idx}] ({row_strip_id(row, idx)}): work_key {wk!r} not declared in split_manifest[{allowed_split!r}]"
                )
            if row.get("image_rel") or row.get("image"):
                p = resolve_image_path(pack_dir, row)
                if p.is_file():
                    h = file_sha256(p).lower()
                    if h in forbidden_hashes:
                        raise ValueError(
                            f"{split_name}[{idx}] ({row_strip_id(row, idx)}): image sha256 {h[:12]} collides with another split"
                        )
                    if hash_declared[allowed_split] and h not in allowed_hashes:
                        raise ValueError(
                            f"{split_name}[{idx}] ({row_strip_id(row, idx)}): image sha256 {h[:12]} not in declared split_manifest[{allowed_split!r}] image hashes"
                        )
                    observed_hashes.add(h)
        return observed_hashes

    train_hashes = _check_rows_membership(train_rows, split_name="train", allowed_split="train") if train_rows else set()
    val_hashes = _check_rows_membership(val_rows, split_name="val", allowed_split="val") if val_rows else set()
    parity_hashes = _check_rows_membership(parity_rows, split_name="parity", allowed_split="val") if parity_rows else set()

    if train_hashes and val_hashes and (train_hashes & val_hashes):
        raise ValueError(f"Image hash overlap between train.jsonl and val.jsonl: {sorted(train_hashes & val_hashes)[:5]}")
    if train_hashes and parity_hashes and (train_hashes & parity_hashes):
        raise ValueError(
            f"Image hash overlap between train.jsonl and parity.jsonl: {sorted(train_hashes & parity_hashes)[:5]}"
        )
    return manifest


def _load_gate2_v3_verifier() -> tuple[Any, Path]:
    """Import `verify_gate2_v3.py` and its spec from beside this trainer (a Colab pack ships both next to it)."""
    import importlib.util

    here = Path(__file__).resolve().parent
    # A staged pack keeps both files beside the trainer (frozen in freeze.json). The repo layout
    # (segbench/colab/ trainer, segbench/ verifier) is the only other place searched.
    folders = (here, here.parent) if here.name == "colab" else (here,)
    for folder in folders:
        script, spec_path = folder / "verify_gate2_v3.py", folder / "gate2_v3_spec.json"
        if script.is_file() and spec_path.is_file():
            module_spec = importlib.util.spec_from_file_location("verify_gate2_v3", script)
            module = importlib.util.module_from_spec(module_spec)
            assert module_spec.loader is not None
            module_spec.loader.exec_module(module)
            return module, spec_path
    raise ValueError("gate_receipts.json[gate2_v3] requires verify_gate2_v3.py and gate2_v3_spec.json beside the trainer")


def _validate_gate2_v3_and_gate3_schema(
    receipts: dict[str, Any], dry_run: dict[str, Any], *, pack_dir: Path
) -> frozenset[str]:
    """Re-verify the independent Gate-2 v3 receipt and the Gate-3 schema report, both bound to the dry run.

    Returns the legacy dry-run checks this evidence supersedes. The spec is read from the pack, never
    from the receipts, so a receipt cannot loosen its own bar.
    """
    section = receipts["gate2_v3"]
    if not isinstance(section, dict) or not isinstance(section.get("input"), dict):
        raise ValueError("gate_receipts.json[gate2_v3] must carry the verifier 'input' receipt object")
    verifier, spec_path = _load_gate2_v3_verifier()
    spec = verifier.load_spec(spec_path)
    result = verifier.verify_gate2_v3(section["input"], spec=spec)
    if result.get("spec_version") != GATE2_V3_SPEC_VERSION:
        raise ValueError(f"gate_receipts.json[gate2_v3] spec_version {result.get('spec_version')!r} != {GATE2_V3_SPEC_VERSION!r}")
    if result.get("passed") is not True:
        raise ValueError(f"gate_receipts.json[gate2_v3] failed independent re-verification: {result.get('failures')}")

    if _parity_field(receipts.get("mlx_parity_b13") or {}, "parity_mode", label="mlx_parity_b13") != "b13_v3_strict":
        raise ValueError("gate_receipts.json[gate2_v3] requires mlx_parity_b13 parity_mode == 'b13_v3_strict'")
    dry_input_id = dry_run.get("input_id") or dry_run.get("dry_run_input_id")
    dry_adapter = _extract_adapter_sha256(dry_run, label="dry_run")
    # The verifier input must describe the same dry run the trainer recorded.
    train_metrics = dry_run.get("train_metrics") or {}
    for field, metric in (("valid_schema_rate", "valid_schema_rate"), ("label_recall", "label_recall"),
                          ("center_recall", "center_recall"), ("hard_negative_fps", "hard_negative_fp"),
                          ("row_count", "rows")):
        a, b = section["input"].get(field), train_metrics.get(metric)
        if a is None or b is None or isinstance(a, bool) or isinstance(b, bool) or not math.isclose(float(a), float(b), abs_tol=1e-9):
            raise ValueError(f"gate_receipts.json[gate2_v3.input].{field}={a!r} disagrees with dry_run.train_metrics.{metric}={b!r}")
    for label, evidence in (("gate2_v3.input", section["input"]), ("gate3_schema", receipts.get("gate3_schema"))):
        if not isinstance(evidence, dict):
            raise ValueError(f"gate_receipts.json[{label}] receipt object is required with gate2_v3")
        if str(evidence.get("input_id") or "").lower() != str(dry_input_id or "").lower():
            raise ValueError(f"gate_receipts.json[{label}] input_id does not match dry_run")
        if _extract_adapter_sha256(evidence, label=label) != dry_adapter:
            raise ValueError(f"gate_receipts.json[{label}] adapter_sha256 does not match dry_run")
    if float(section["input"].get("final_loss", math.inf)) != float(dry_run["final_loss"]):
        raise ValueError("gate_receipts.json[gate2_v3.input] final_loss does not match dry_run")

    gate3 = receipts["gate3_schema"]
    strips = _strict_int(gate3.get("compared_strips"), "gate_receipts.json[gate3_schema].compared_strips")
    valid = _strict_int(gate3.get("valid_schema_count"), "gate_receipts.json[gate3_schema].valid_schema_count")
    if strips < GATE3_MIN_SCHEMA_STRIPS or not 0 <= valid <= strips:
        raise ValueError(
            f"gate_receipts.json[gate3_schema] needs >= {GATE3_MIN_SCHEMA_STRIPS} strips with a valid count (got {valid}/{strips})"
        )
    # Owner, 2026-12-16: the >= GATE3_MIN_VALID_SCHEMA_RATE bar binds the trained checkpoint (plan §3.5),
    # not this dry-run adapter, so the rate is reported here but does not refuse train_full.
    val_path = pack_dir / "val.jsonl"
    if not val_path.is_file() or str(gate3.get("val_jsonl_sha256") or "").lower() != file_sha256(val_path).lower():
        raise ValueError("gate_receipts.json[gate3_schema].val_jsonl_sha256 does not match pack val.jsonl")
    if len(load_jsonl(val_path)) != strips:
        raise ValueError("gate_receipts.json[gate3_schema].compared_strips does not match pack val.jsonl rows")
    return GATE2_V3_SUPERSEDED_DRY_RUN_CHECKS


def _extract_adapter_sha256(section: dict[str, Any], *, label: str) -> dict[str, str]:
    digests = section.get("adapter_sha256")
    if digests is None and isinstance(section.get("adapter_manifest"), dict):
        digests = section["adapter_manifest"].get("adapter_sha256")
    if not isinstance(digests, dict):
        raise ValueError(f"gate_receipts.json[{label}] missing adapter_sha256 digest map")
    out: dict[str, str] = {}
    for fname in REQUIRED_ADAPTER_FILES:
        sha = digests.get(fname)
        if not is_sha256_hex(sha):
            raise ValueError(
                f"gate_receipts.json[{label}].adapter_sha256 missing valid 64-hex SHA-256 for {fname!r} (got {sha!r})"
            )
        out[fname] = str(sha).lower()
    return out


def _parity_field(section: dict[str, Any], key: str, *, label: str) -> Any:
    """Read a parity metric from either top-level `section` or nested `section['parity']`, rejecting contradictions."""
    has_top = key in section and section[key] is not None
    nested = section.get("parity") if isinstance(section.get("parity"), dict) else None
    has_nested = nested is not None and key in nested and nested[key] is not None
    if has_top and has_nested and section[key] != nested[key]:
        raise ValueError(
            f"gate_receipts.json[{label}] contradictory top-level vs nested parity value for {key!r}: "
            f"{section[key]!r} != {nested[key]!r}"
        )
    if has_top:
        return section[key]
    if has_nested:
        return nested[key]
    return None


def _strict_float(val: Any, label: str) -> float:
    if isinstance(val, bool) or not isinstance(val, (int, float)):
        raise ValueError(f"{label} must be a finite number (got {val!r})")
    f = float(val)
    if not math.isfinite(f):
        raise ValueError(f"{label} must be finite (got {val!r})")
    return f


def _validate_strict_b7_parity_section(
    section: dict[str, Any],
    *,
    label: str,
    min_strips: int,
    require_b7_mode: bool,
    pack_dir: Path,
    check_pack_parity_file: bool,
) -> None:
    parity_passed = _parity_field(section, "parity_passed", label=label)
    if parity_passed is not True or section.get("passed") is False:
        raise ValueError(
            f"gate_receipts.json[{label}] parity gate did not pass: "
            f"parity_passed={parity_passed!r}, passed={section.get('passed')!r}"
        )
    pmode = _parity_field(section, "parity_mode", label=label)
    if require_b7_mode:
        if pmode != "b7_strict":
            raise ValueError(
                f"gate_receipts.json[{label}] requires parity_mode == 'b7_strict' (got {pmode!r})"
            )
    elif pmode is not None and pmode != "b7_strict":
        raise ValueError(
            f"gate_receipts.json[{label}] legacy parity requires parity_mode == 'b7_strict' when set (got {pmode!r})"
        )

    comp_strips = _strict_int(
        _parity_field(section, "compared_strips", label=label),
        f"gate_receipts.json[{label}].compared_strips",
    )
    if comp_strips < int(min_strips):
        raise ValueError(
            f"gate_receipts.json[{label}] compared_strips={comp_strips} < min_strips={int(min_strips)}"
        )
    matched_gt_tp = _strict_int(
        _parity_field(section, "matched_gt_tp_boxes", label=label),
        f"gate_receipts.json[{label}].matched_gt_tp_boxes",
    )
    if matched_gt_tp < 1:
        raise ValueError(
            f"gate_receipts.json[{label}] requires matched_gt_tp_boxes >= 1 (got {matched_gt_tp})"
        )
    um_mlx = _strict_int(
        _parity_field(section, "unmatched_mlx_boxes", label=label),
        f"gate_receipts.json[{label}].unmatched_mlx_boxes",
    )
    um_torch = _strict_int(
        _parity_field(section, "unmatched_torch_boxes", label=label),
        f"gate_receipts.json[{label}].unmatched_torch_boxes",
    )
    if um_mlx != 0 or um_torch != 0:
        raise ValueError(f"gate_receipts.json[{label}] has non-zero unmatched boxes (mlx={um_mlx}, torch={um_torch})")
    gmr = _parity_field(section, "grid_match_rate", label=label)
    if gmr != 1.0:
        raise ValueError(f"gate_receipts.json[{label}] requires grid_match_rate == 1.0 (got {gmr!r})")
    max_delta = _parity_field(section, "max_box_delta_pt", label=label)
    if max_delta is None or not (_strict_float(max_delta, f"gate_receipts.json[{label}].max_box_delta_pt") < 2.0):
        raise ValueError(
            f"gate_receipts.json[{label}] requires max_box_delta_pt < 2.0 pt (got {max_delta!r})"
        )
    rec_tol = _parity_field(section, "parity_tol_pt", label=label)
    if rec_tol is not None and _strict_float(rec_tol, f"gate_receipts.json[{label}].parity_tol_pt") > 2.0:
        raise ValueError(
            f"gate_receipts.json[{label}] used relaxed parity_tol_pt={rec_tol} > 2.0 pt"
        )

    parity_sha = section.get("parity_jsonl_sha256")
    if not is_sha256_hex(parity_sha):
        raise ValueError(
            f"gate_receipts.json[{label}] missing valid 64-hex parity_jsonl_sha256 (got {parity_sha!r})"
        )
    if check_pack_parity_file:
        parity_path = pack_dir / "parity.jsonl"
        if parity_path.is_file():
            actual_parity_sha = file_sha256(parity_path).lower()
            if str(parity_sha).lower() != actual_parity_sha:
                raise ValueError(
                    f"gate_receipts.json[{label}].parity_jsonl_sha256 ({parity_sha}) != "
                    f"pack parity.jsonl sha256 ({actual_parity_sha})"
                )
            parity_row_count = len(load_jsonl(parity_path))
            if comp_strips != parity_row_count:
                raise ValueError(
                    f"gate_receipts.json[{label}] compared_strips={comp_strips} != "
                    f"pack parity.jsonl rows={parity_row_count}"
                )


def _validate_b13_quant_parity_section(
    section: dict[str, Any],
    *,
    label: str,
    min_strips: int,
    pack_dir: Path,
) -> None:
    parity_passed = _parity_field(section, "parity_passed", label=label)
    if parity_passed is not True or section.get("passed") is False:
        raise ValueError(
            f"gate_receipts.json[{label}] parity gate did not pass: "
            f"parity_passed={parity_passed!r}, passed={section.get('passed')!r}"
        )
    pmode = _parity_field(section, "parity_mode", label=label)
    if pmode not in B13_PARITY_MODES:
        raise ValueError(
            f"gate_receipts.json[{label}] requires parity_mode in {B13_PARITY_MODES} (got {pmode!r})"
        )
    if pmode == "b13_v3_strict":
        catastrophic = _parity_field(section, "catastrophic_displacements", label=label)
        # compare_receipts records the displacements themselves (a list of strip records); a count also reads.
        count = len(catastrophic) if isinstance(catastrophic, list) else catastrophic
        if count is None or _strict_int(count, f"gate_receipts.json[{label}].catastrophic_displacements") != 0:
            raise ValueError(
                f"gate_receipts.json[{label}] b13_v3_strict requires catastrophic_displacements == 0 (got {catastrophic!r})"
            )

    raw_bw = section.get("bit_width")
    if raw_bw is None and "mlx_bits" in section:
        raw_bw = section.get("mlx_bits")
    bw = _strict_int(raw_bw, f"gate_receipts.json[{label}].bit_width")
    if bw <= 0:
        raise ValueError(f"gate_receipts.json[{label}].bit_width must be > 0 (got {bw})")

    comp_strips = _strict_int(
        _parity_field(section, "compared_strips", label=label),
        f"gate_receipts.json[{label}].compared_strips",
    )
    if comp_strips < int(min_strips):
        raise ValueError(
            f"gate_receipts.json[{label}] compared_strips={comp_strips} < min_parity_strips={int(min_strips)}"
        )
    matched_gt_tp = _strict_int(
        _parity_field(section, "matched_gt_tp_boxes", label=label),
        f"gate_receipts.json[{label}].matched_gt_tp_boxes",
    )
    if matched_gt_tp < 1:
        raise ValueError(
            f"gate_receipts.json[{label}] requires matched_gt_tp_boxes >= 1 (got {matched_gt_tp})"
        )
    gmr = _parity_field(section, "grid_match_rate", label=label)
    if gmr != 1.0:
        raise ValueError(f"gate_receipts.json[{label}] requires grid_match_rate == 1.0 (got {gmr!r})")

    med_delta = _parity_field(section, "median_box_delta_pt", label=label)
    if med_delta is None or not (
        _strict_float(med_delta, f"gate_receipts.json[{label}].median_box_delta_pt") < B13_MAX_MEDIAN_BOX_DELTA_PT
    ):
        raise ValueError(
            f"gate_receipts.json[{label}] requires median_box_delta_pt < {B13_MAX_MEDIAN_BOX_DELTA_PT} pt (got {med_delta!r})"
        )
    p90_delta = _parity_field(section, "p90_box_delta_pt", label=label)
    if p90_delta is None or not (
        _strict_float(p90_delta, f"gate_receipts.json[{label}].p90_box_delta_pt") < B13_MAX_P90_BOX_DELTA_PT
    ):
        raise ValueError(
            f"gate_receipts.json[{label}] requires p90_box_delta_pt < {B13_MAX_P90_BOX_DELTA_PT} pt (got {p90_delta!r})"
        )
    f1_delta = _parity_field(section, "center_f1_delta", label=label)
    if f1_delta is None or not (
        _strict_float(f1_delta, f"gate_receipts.json[{label}].center_f1_delta") >= B13_MIN_CENTER_F1_DELTA
    ):
        raise ValueError(
            f"gate_receipts.json[{label}] requires center_f1_delta >= {B13_MIN_CENTER_F1_DELTA} (got {f1_delta!r})"
        )

    mlx_hn_fp = _strict_int(
        _parity_field(section, "mlx_hard_negative_fp", label=label),
        f"gate_receipts.json[{label}].mlx_hard_negative_fp",
    )
    torch_hn_fp = _strict_int(
        _parity_field(section, "torch_hard_negative_fp", label=label),
        f"gate_receipts.json[{label}].torch_hard_negative_fp",
    )
    if mlx_hn_fp < 0 or torch_hn_fp < 0 or mlx_hn_fp > torch_hn_fp:
        raise ValueError(
            f"gate_receipts.json[{label}] hard-negative FP regression: "
            f"mlx_hard_negative_fp={mlx_hn_fp} > torch_hard_negative_fp={torch_hn_fp}"
        )

    gains = _parity_field(section, "paired_center_gains", label=label)
    losses = _parity_field(section, "paired_center_losses", label=label)
    if gains is not None or losses is not None:
        g_int = _strict_int(gains, f"gate_receipts.json[{label}].paired_center_gains")
        l_int = _strict_int(losses, f"gate_receipts.json[{label}].paired_center_losses")
        if g_int < 0 or l_int < 0 or l_int > g_int + B13_MAX_PAIRED_LOSS_EXCESS:
            raise ValueError(
                f"gate_receipts.json[{label}] paired_center_losses={l_int} > "
                f"paired_center_gains + {B13_MAX_PAIRED_LOSS_EXCESS} ({g_int + B13_MAX_PAIRED_LOSS_EXCESS})"
            )

    pba = _parity_field(section, "paired_box_agreement", label=label)
    if pba is not None:
        if _strict_float(pba, f"gate_receipts.json[{label}].paired_box_agreement") < B13_MIN_PAIRED_BOX_AGREEMENT:
            raise ValueError(
                f"gate_receipts.json[{label}] paired_box_agreement={pba} < {B13_MIN_PAIRED_BOX_AGREEMENT}"
            )
    else:
        mp = _parity_field(section, "matched_pred_boxes", label=label)
        if mp is None:
            mp = _parity_field(section, "compared_boxes", label=label)
        um = _parity_field(section, "unmatched_mlx_boxes", label=label)
        ut = _parity_field(section, "unmatched_torch_boxes", label=label)
        if mp is not None and um is not None and ut is not None:
            mp_i = _strict_int(mp, f"gate_receipts.json[{label}].matched_pred_boxes")
            um_i = _strict_int(um, f"gate_receipts.json[{label}].unmatched_mlx_boxes")
            ut_i = _strict_int(ut, f"gate_receipts.json[{label}].unmatched_torch_boxes")
            ratio = mp_i / max(1, mp_i + max(um_i, ut_i))
            if ratio < B13_MIN_PAIRED_BOX_AGREEMENT:
                raise ValueError(
                    f"gate_receipts.json[{label}] paired_box_agreement={ratio:.4f} < {B13_MIN_PAIRED_BOX_AGREEMENT}"
                )

    parity_sha = section.get("parity_jsonl_sha256")
    if not is_sha256_hex(parity_sha):
        raise ValueError(
            f"gate_receipts.json[{label}] missing valid 64-hex parity_jsonl_sha256 (got {parity_sha!r})"
        )
    parity_path = pack_dir / "parity.jsonl"
    if parity_path.is_file():
        actual_parity_sha = file_sha256(parity_path).lower()
        if str(parity_sha).lower() != actual_parity_sha:
            raise ValueError(
                f"gate_receipts.json[{label}].parity_jsonl_sha256 ({parity_sha}) != "
                f"pack parity.jsonl sha256 ({actual_parity_sha})"
            )
        parity_row_count = len(load_jsonl(parity_path))
        if comp_strips != parity_row_count:
            raise ValueError(
                f"gate_receipts.json[{label}] compared_strips={comp_strips} != "
                f"pack parity.jsonl rows={parity_row_count}"
            )


def validate_gate_receipts(
    pack_dir: Path,
    *,
    model_id: str,
    revision: str | None,
    coord_mode: str,
    min_pixels: int,
    max_pixels: int,
    enable_thinking: bool | None = None,
    patch_size: int | None = None,
    min_parity_strips: int = MIN_PARITY_STRIPS,
) -> dict[str, Any]:
    """Enforce passed dry_run + MLX parity receipts (structured B7+B13 or legacy single mlx_parity) with full binding."""
    receipts_path = pack_dir / "gate_receipts.json"
    if not receipts_path.is_file():
        raise ValueError(f"train_full requires gate_receipts.json in {pack_dir} (dry_run + mlx_parity)")
    receipts = json.loads(receipts_path.read_text(encoding="utf-8"))
    if not isinstance(receipts, dict):
        raise ValueError("gate_receipts.json must be a JSON object")

    dry_run = receipts.get("dry_run")
    if not isinstance(dry_run, dict):
        raise ValueError("gate_receipts.json missing 'dry_run' receipt object")

    has_b7 = "mlx_parity_b7" in receipts
    has_b13 = "mlx_parity_b13" in receipts
    use_two_part = has_b7 or has_b13
    if use_two_part:
        mlx_b7 = receipts.get("mlx_parity_b7")
        mlx_b13 = receipts.get("mlx_parity_b13")
        if not isinstance(mlx_b7, dict):
            raise ValueError("gate_receipts.json missing 'mlx_parity_b7' receipt object")
        if not isinstance(mlx_b13, dict):
            raise ValueError("gate_receipts.json missing 'mlx_parity_b13' receipt object")
        parity_sections: list[tuple[str, dict[str, Any]]] = [
            ("mlx_parity_b7", mlx_b7),
            ("mlx_parity_b13", mlx_b13),
        ]
    else:
        mlx_parity = receipts.get("mlx_parity")
        if not isinstance(mlx_parity, dict):
            raise ValueError(
                "gate_receipts.json missing 'mlx_parity_b7'/'mlx_parity_b13' (or legacy 'mlx_parity') receipt object"
            )
        parity_sections = [("mlx_parity", mlx_parity)]

    superseded: frozenset[str] = frozenset()
    if "gate2_v3" in receipts:
        # v3 path: the trainer's legacy flags may be False; the binding checks are re-run below.
        superseded = _validate_gate2_v3_and_gate3_schema(receipts, dry_run, pack_dir=pack_dir)
    else:
        if dry_run.get("passed") is not True:
            raise ValueError(f"gate_receipts.json dry_run gate did not pass: passed={dry_run.get('passed')!r}")
        if isinstance(dry_run.get("gate"), dict) and dry_run["gate"].get("passed") is not True:
            raise ValueError(f"gate_receipts.json dry_run.gate did not pass: {dry_run['gate'].get('failures')}")
    # Re-evaluate the binding dry-run gate directly from the recorded metrics (never trust a bare passed=True flag).
    if (
        dry_run.get("final_loss") is None
        or not isinstance(dry_run.get("train_metrics"), dict)
        or not isinstance(dry_run.get("shifted_metrics"), dict)
        or not isinstance(dry_run.get("unseen_metrics"), dict)
    ):
        raise ValueError(
            "gate_receipts.json[dry_run] must carry final_loss, train_metrics, shifted_metrics, and unseen_metrics "
            "for independent gate re-verification"
        )
    rechecked = evaluate_dry_run_gate(
        float(dry_run["final_loss"]),
        dry_run["train_metrics"],
        shifted_metrics=dry_run["shifted_metrics"],
        unseen_metrics=dry_run["unseen_metrics"],
        allow_no_shifted=False,
        allow_no_unseen=False,
    )
    remaining = [f for f in rechecked["failures"] if str(f).split(":", 1)[0].strip() not in superseded]
    if remaining:
        raise ValueError(f"gate_receipts.json[dry_run] failed independent gate re-verification: {remaining}")

    pinned_rev = require_pinned_revision(model_id, revision)
    expected: dict[str, Any] = {
        "model_id": str(model_id),
        "revision": pinned_rev,
        "coord_mode": str(coord_mode),
        "min_pixels": int(min_pixels),
        "max_pixels": int(max_pixels),
    }
    if enable_thinking is not None:
        expected["enable_thinking"] = bool(enable_thinking)

    all_sections: list[tuple[str, dict[str, Any]]] = [("dry_run", dry_run), *parity_sections]
    if "gate2_v3" in receipts:
        # Gate 3 must be measured under the same model, processor and decode configuration.
        all_sections.append(("gate3_schema", receipts["gate3_schema"]))
        gate2_input = receipts["gate2_v3"]["input"]
        for key in ("model_id", "revision"):
            if str(gate2_input.get(key)) != str(expected[key]):
                raise ValueError(f"gate_receipts.json[gate2_v3.input] config mismatch: {key}")
    seen_patch_sizes: dict[str, int] = {}
    for section_name, section in all_sections:
        sec_model = section.get("model_id") if "model_id" in section else section.get("model")
        actual: dict[str, Any] = {
            "model_id": None if sec_model is None else str(sec_model),
            "revision": section.get("revision"),
            "coord_mode": None if section.get("coord_mode") is None else str(section.get("coord_mode")),
            "min_pixels": None if section.get("min_pixels") is None else int(section["min_pixels"]),
            "max_pixels": None if section.get("max_pixels") is None else int(section["max_pixels"]),
        }
        if enable_thinking is not None and "enable_thinking" in section:
            actual["enable_thinking"] = bool(section["enable_thinking"])
        elif enable_thinking is not None:
            actual["enable_thinking"] = None
        mismatches = {
            k: {"expected": expected[k], "actual": actual[k]}
            for k in expected
            if actual[k] != expected[k]
        }
        if mismatches:
            raise ValueError(f"gate_receipts.json[{section_name}] config mismatch: {mismatches}")

        raw_ps = section.get("patch_size")
        if raw_ps is None and isinstance(section.get("adapter_manifest"), dict):
            raw_ps = section["adapter_manifest"].get("patch_size")
        if raw_ps is not None:
            ps_int = _strict_int(raw_ps, f"gate_receipts.json[{section_name}].patch_size")
            if ps_int <= 0:
                raise ValueError(f"gate_receipts.json[{section_name}].patch_size must be > 0 (got {ps_int})")
            if patch_size is not None and ps_int != int(patch_size):
                raise ValueError(
                    f"gate_receipts.json[{section_name}] config mismatch: "
                    f"{{'patch_size': {{'expected': {int(patch_size)}, 'actual': {ps_int}}}}}"
                )
            seen_patch_sizes[section_name] = ps_int
        elif use_two_part:
            raise ValueError(f"gate_receipts.json[{section_name}] missing required integer patch_size")

    if len(set(seen_patch_sizes.values())) > 1:
        raise ValueError(f"gate_receipts.json patch_size mismatch across sections: {seen_patch_sizes}")

    # Cryptographic linkage between dry_run, every parity receipt, and the staged train_full pack.
    dry_input_id = dry_run.get("input_id") or dry_run.get("dry_run_input_id")
    if not is_sha256_hex(dry_input_id):
        raise ValueError(f"gate_receipts.json[dry_run] missing valid 64-hex input_id (got {dry_input_id!r})")
    dry_adapter_sha = _extract_adapter_sha256(dry_run, label="dry_run")

    for section_name, section in parity_sections:
        sec_input_id = section.get("input_id") or section.get("dry_run_input_id")
        if not is_sha256_hex(sec_input_id):
            raise ValueError(f"gate_receipts.json[{section_name}] missing valid 64-hex input_id (got {sec_input_id!r})")
        if str(dry_input_id).lower() != str(sec_input_id).lower():
            raise ValueError(
                f"gate_receipts.json input_id mismatch: dry_run={dry_input_id!r} != {section_name}={sec_input_id!r}"
            )
        sec_adapter_sha = _extract_adapter_sha256(section, label=section_name)
        if dry_adapter_sha != sec_adapter_sha:
            raise ValueError(
                f"gate_receipts.json adapter_sha256 mismatch between dry_run and {section_name}: "
                f"{dry_adapter_sha} != {sec_adapter_sha}"
            )

    if use_two_part:
        _validate_strict_b7_parity_section(
            receipts["mlx_parity_b7"],
            label="mlx_parity_b7",
            min_strips=MIN_B7_PARITY_STRIPS,
            require_b7_mode=True,
            pack_dir=pack_dir,
            check_pack_parity_file=False,
        )
        _validate_b13_quant_parity_section(
            receipts["mlx_parity_b13"],
            label="mlx_parity_b13",
            min_strips=int(min_parity_strips),
            pack_dir=pack_dir,
        )
    else:
        _validate_strict_b7_parity_section(
            receipts["mlx_parity"],
            label="mlx_parity",
            min_strips=int(min_parity_strips),
            require_b7_mode=False,
            pack_dir=pack_dir,
            check_pack_parity_file=True,
        )

    sm_sha = receipts.get("split_manifest_sha256")
    if sm_sha is not None:
        manifest_path = pack_dir / "split_manifest.json"
        if not manifest_path.is_file() or not is_sha256_hex(sm_sha):
            raise ValueError(f"gate_receipts.json invalid split_manifest_sha256: {sm_sha!r}")
        if str(sm_sha).lower() != file_sha256(manifest_path).lower():
            raise ValueError("gate_receipts.json split_manifest_sha256 does not match pack split_manifest.json")

    return receipts


def write_adapter_manifest(
    adapter_dir: Path,
    *,
    model_id: str,
    revision: str | None,
    coord_mode: str,
    patch_size: int,
    min_pixels: int,
    max_pixels: int,
    enable_thinking: bool,
    lora_scope: str,
) -> dict[str, Any]:
    """Write unified `adapter_manifest.json` beside every saved LoRA adapter (requiring pinned SHA & weight hashes)."""
    pinned_rev = require_pinned_revision(model_id, revision)
    missing = [name for name in REQUIRED_ADAPTER_FILES if not (adapter_dir / name).is_file()]
    if missing:
        raise FileNotFoundError(f"Cannot write adapter_manifest.json; missing required adapter files {missing} in {adapter_dir}")
    digests = {name: file_sha256(adapter_dir / name) for name in REQUIRED_ADAPTER_FILES}
    manifest = {
        "model_id": str(model_id),
        "revision": pinned_rev,
        "coord_mode": str(coord_mode),
        "patch_size": int(patch_size),
        "min_pixels": int(min_pixels),
        "max_pixels": int(max_pixels),
        "enable_thinking": bool(enable_thinking),
        "lora_scope": str(lora_scope),
        "adapter_sha256": digests,
    }
    write_json_atomic(adapter_dir / "adapter_manifest.json", manifest)
    return manifest


def build_torch_greedy_gen_kwargs(model: Any, *, max_new_tokens: int) -> dict[str, Any]:
    """Build deterministic Torch greedy decode kwargs matching MLX (`repetition_penalty=1.0`, sampling off)."""
    gen_kwargs: dict[str, Any] = {
        "max_new_tokens": int(max_new_tokens),
        "do_sample": False,
        "repetition_penalty": 1.0,
    }
    base_gcfg = getattr(model, "generation_config", None)
    if base_gcfg is not None:
        gcfg = copy.deepcopy(base_gcfg)
        gcfg.do_sample = False
        gcfg.repetition_penalty = 1.0
        for attr in ("temperature", "top_p", "top_k", "typical_p", "min_p"):
            if hasattr(gcfg, attr):
                setattr(gcfg, attr, None)
        gen_kwargs["generation_config"] = gcfg
    return gen_kwargs


def file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def load_jsonl(path: Path) -> list[dict[str, Any]]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]


def resolve_image_path(pack_dir: Path, row: dict[str, Any]) -> Path:
    rel = row.get("image_rel") or row.get("image")
    if not rel:
        raise ValueError(f"Row missing image_rel/image: {row}")
    p = Path(rel)
    return p if p.is_absolute() else (pack_dir / p)


def row_strip_id(row: dict[str, Any], index: int) -> str:
    sid = row.get("strip_id") or row.get("id")
    if sid is not None:
        return str(sid)
    key = row.get("key", "row")
    page_idx = row.get("page_index", index)
    return f"{key}_p{page_idx}_{index}"


def _parse_crop_bounds(raw: Any) -> list[int]:
    c = _require_common()
    return [int(v) for v in c.parse_crop_bounds(raw)]


def extract_geometry(row: dict[str, Any]) -> tuple[list[int], tuple[int, int], list[float], list[float]] | None:
    """Extract `(crop_bounds, scan_size, frame, to_pdf)` from a strip row, supporting Swift `{x,y,w,h}`."""
    raw_bounds = row.get("crop_bounds")
    if raw_bounds is None and "bounds" in row:
        raw_bounds = row["bounds"]
    scan_size = row.get("scan_size")
    if scan_size is None and "scan_width" in row and "scan_height" in row:
        scan_size = (int(row["scan_width"]), int(row["scan_height"]))
    elif scan_size is not None:
        if not isinstance(scan_size, (list, tuple)) or len(scan_size) != 2:
            raise ValueError(f"Invalid scan_size: {scan_size!r}")
        scan_size = (int(scan_size[0]), int(scan_size[1]))

    to_pdf = row.get("to_pdf") if row.get("to_pdf") is not None else row.get("transform")
    if raw_bounds is None or scan_size is None or to_pdf is None:
        return None
    crop_bounds = _parse_crop_bounds(raw_bounds)
    frame_raw = row.get("frame")
    frame = [float(v) for v in (frame_raw if frame_raw is not None else [0.0, 0.0, 1.0, 1.0])]
    if len(frame) != 4 or not all(math.isfinite(v) for v in frame) or frame[2] <= frame[0] or frame[3] <= frame[1]:
        raise ValueError(f"Invalid frame: {frame!r}")
    to_pdf_f = [float(v) for v in to_pdf]
    if len(to_pdf_f) != 6 or not all(math.isfinite(v) for v in to_pdf_f):
        raise ValueError(f"Invalid to_pdf transform: {to_pdf!r}")
    a, b, c_t, d = to_pdf_f[:4]
    if abs(a * d - b * c_t) <= 1e-12:
        raise ValueError(f"Singular to_pdf transform: {to_pdf_f!r}")
    return (crop_bounds, scan_size, frame, to_pdf_f)


def _marker_box(marker: dict[str, Any]) -> list[float]:
    box = marker.get("bbox_2d")
    if box is None:
        box = marker.get("box_2d")
    if box is None:
        box = marker.get("box")
    if box is None:
        raise KeyError(f"Marker missing bbox_2d/box_2d/box: {marker}")
    return [float(v) for v in box]


def _normalize_grid_thw(grid_tensor: Any) -> list[int]:
    grid = grid_tensor.tolist() if hasattr(grid_tensor, "tolist") else grid_tensor
    if isinstance(grid, (list, tuple)) and grid and isinstance(grid[0], (list, tuple)):
        grid = grid[0]
    out = [int(x) for x in grid]
    if len(out) != 3 or any(v <= 0 for v in out):
        raise ValueError(f"Invalid image_grid_thw: {grid!r}")
    return out


def resolve_training_markers(
    row: dict[str, Any],
    *,
    img_size: tuple[int, int],
    grid_thw: list[int] | tuple[int, int, int],
    coord_mode: str,
    patch_size: int,
    strip_id: str = "row",
) -> list[dict[str, Any]]:
    """Resolve and strictly validate training targets for `row` (never defaults missing targets to `[]`).

    Preferred path: `"crop_px_markers"` converted on-the-fly from crop pixels + actual `image_grid_thw`.
    Pre-encoded path: `"markers"` requiring explicit `coord_mode`, `patch_size`, and `expected_grid_thw`
    matching the actual processor grid, with every box strictly inside valid coordinate bounds.
    """
    c = _require_common()
    if coord_mode not in VALID_COORD_MODES:
        raise ValueError(f"Unsupported coord_mode: {coord_mode!r}")
    norm_grid = _normalize_grid_thw(grid_thw)
    proc_w = norm_grid[2] * int(patch_size)
    proc_h = norm_grid[1] * int(patch_size)
    img_w, img_h = int(img_size[0]), int(img_size[1])

    has_crop_px = "crop_px_markers" in row and row["crop_px_markers"] is not None
    has_markers = "markers" in row and row["markers"] is not None
    if not has_crop_px and not has_markers:
        raise ValueError(
            f"Training row {strip_id!r} missing explicit 'crop_px_markers' or 'markers' "
            "(hard-negative controls must explicitly contain [])"
        )

    expected_grid_raw = row.get("expected_grid_thw") if row.get("expected_grid_thw") is not None else row.get("grid_thw")
    if expected_grid_raw is not None:
        exp_grid = _normalize_grid_thw(expected_grid_raw)
        if exp_grid != norm_grid:
            raise ValueError(
                f"Grid mismatch on {strip_id!r}: actual image_grid_thw={norm_grid} != expected={exp_grid}"
            )

    if has_crop_px:
        raw_list = row["crop_px_markers"]
        if not isinstance(raw_list, list):
            raise ValueError(f"Row {strip_id!r} crop_px_markers must be a list, got {type(raw_list).__name__}")
        out: list[dict[str, Any]] = []
        for idx, m in enumerate(raw_list):
            if not isinstance(m, dict):
                raise ValueError(f"Row {strip_id!r} crop_px_markers[{idx}] must be a dict")
            norm_lbl = c.normalize_label(m.get("label", ""))
            if norm_lbl is None:
                raise ValueError(f"Row {strip_id!r} crop_px_markers[{idx}] invalid label: {m.get('label')!r}")
            cbox = _marker_box(m)
            if len(cbox) != 4 or not all(math.isfinite(v) for v in cbox):
                raise ValueError(f"Row {strip_id!r} crop_px_markers[{idx}] non-finite box: {cbox!r}")
            if not (0.0 <= cbox[0] < cbox[2] <= img_w and 0.0 <= cbox[1] < cbox[3] <= img_h):
                raise ValueError(
                    f"Row {strip_id!r} crop_px_markers[{idx}] box {cbox} outside crop image {(img_w, img_h)}"
                )
            pbox = c.crop_px_to_proc_box(cbox, (img_w, img_h), (proc_w, proc_h), coord_mode=coord_mode)
            out.append({"bbox_2d": pbox, "label": norm_lbl})
        return c.sort_markers_canonical(out)

    # Pre-encoded `markers` path: require explicit coord_mode, patch_size, and expected_grid_thw.
    raw_list = row["markers"]
    if not isinstance(raw_list, list):
        raise ValueError(f"Row {strip_id!r} markers must be a list, got {type(raw_list).__name__}")
    row_cm = row.get("coord_mode")
    if row_cm != coord_mode:
        raise ValueError(
            f"Pre-encoded row {strip_id!r} requires explicit coord_mode=={coord_mode!r}, got {row_cm!r}"
        )
    row_ps = row.get("patch_size")
    if row_ps is None or int(row_ps) != int(patch_size):
        raise ValueError(
            f"Pre-encoded row {strip_id!r} requires explicit patch_size=={patch_size}, got {row_ps!r}"
        )
    if expected_grid_raw is None:
        raise ValueError(
            f"Pre-encoded row {strip_id!r} requires explicit 'expected_grid_thw' (or 'grid_thw') matching processor grid"
        )

    max_x, max_y = (proc_w, proc_h) if coord_mode == "qwen25_abs" else (1000, 1000)
    out = []
    for idx, m in enumerate(raw_list):
        if not isinstance(m, dict):
            raise ValueError(f"Row {strip_id!r} markers[{idx}] must be a dict")
        norm_lbl = c.normalize_label(m.get("label", ""))
        if norm_lbl is None:
            raise ValueError(f"Row {strip_id!r} markers[{idx}] invalid label: {m.get('label')!r}")
        if "bbox_2d" not in m:
            raise ValueError(f"Row {strip_id!r} markers[{idx}] missing 'bbox_2d'")
        box = m["bbox_2d"]
        if not isinstance(box, (list, tuple)) or len(box) != 4:
            raise ValueError(f"Row {strip_id!r} markers[{idx}] bbox_2d must have 4 elements")
        coords: list[int] = []
        for v in box:
            if isinstance(v, bool) or not isinstance(v, int):
                raise ValueError(
                    f"Row {strip_id!r} markers[{idx}] bbox_2d elements must be strict ints (no bool/float): {box!r}"
                )
            coords.append(v)
        if not (0 <= coords[0] < coords[2] <= max_x and 0 <= coords[1] < coords[3] <= max_y):
            raise ValueError(
                f"Row {strip_id!r} markers[{idx}] bbox_2d {coords} out of bounds [0,{max_x}]x[0,{max_y}]"
            )
        out.append({"bbox_2d": coords, "label": norm_lbl})
    return c.sort_markers_canonical(out)


def preflight_dataset_rows(
    rows: list[dict[str, Any]],
    pack_dir: Path,
    *,
    split_name: str = "split",
    require_geometry: bool = True,
    require_targets: bool = False,
    require_gt: bool = False,
    coord_mode: str = "qwen25_abs",
    patch_size: int | None = None,
    min_pixels: int = DEFAULT_MIN_PIXELS,
    max_pixels: int = DEFAULT_MAX_PIXELS,
) -> dict[str, Any]:
    """Validate EVERY row's image, oriented size, geometry, GT, and targets BEFORE model load/training/eval."""
    c = _require_common()
    if not rows:
        raise ValueError(f"{split_name}: dataset has 0 rows")
    resolved_patch = int(patch_size) if patch_size is not None else default_patch_size_for_coord_mode(coord_mode)
    seen_ids: set[str] = set()
    hard_neg_targets = 0
    total_target_boxes = 0
    gt_rows = 0
    total_gt_boxes = 0
    for idx, row in enumerate(rows):
        sid = row_strip_id(row, idx)
        if sid in seen_ids:
            raise ValueError(f"{split_name}: duplicate strip_id {sid!r} at row {idx}")
        seen_ids.add(sid)

        img_path = resolve_image_path(pack_dir, row)
        if not img_path.is_file():
            raise FileNotFoundError(f"{split_name}[{idx}] ({sid}): missing image file {img_path}")
        img = c.load_image_rgb(img_path)
        iw, ih = img.size
        if iw <= 0 or ih <= 0:
            raise ValueError(f"{split_name}[{idx}] ({sid}): invalid image size {(iw, ih)}")

        geom = extract_geometry(row)
        if require_geometry and geom is None:
            raise ValueError(
                f"{split_name}[{idx}] ({sid}): missing required geometry (crop_bounds/bounds, scan_size, to_pdf)"
            )
        if geom is not None:
            crop_bounds, scan_size, _frame, _to_pdf = geom
            cx0, cy0, cx1, cy1 = crop_bounds
            sw, sh = scan_size
            if sw <= 0 or sh <= 0 or not (0 <= cx0 < cx1 <= sw and 0 <= cy0 < cy1 <= sh):
                raise ValueError(
                    f"{split_name}[{idx}] ({sid}): crop_bounds {crop_bounds} outside scan_size {scan_size}"
                )
            if (cx1 - cx0) != iw or (cy1 - cy0) != ih:
                raise ValueError(
                    f"{split_name}[{idx}] ({sid}): oriented image size {(iw, ih)} != "
                    f"crop_bounds size {(cx1 - cx0, cy1 - cy0)}"
                )

        if require_targets:
            # Estimate processor grid via smart_resize using architecture-matched patch_size.
            factor = resolved_patch * 2
            proc_h, proc_w = c.smart_resize(ih, iw, factor=factor, min_pixels=min_pixels, max_pixels=max_pixels)
            est_grid = [1, proc_h // resolved_patch, proc_w // resolved_patch]
            resolved = resolve_training_markers(
                row,
                img_size=(iw, ih),
                grid_thw=est_grid,
                coord_mode=coord_mode,
                patch_size=resolved_patch,
                strip_id=f"{split_name}[{idx}]:{sid}",
            )
            if len(resolved) == 0:
                hard_neg_targets += 1
            total_target_boxes += len(resolved)

        gt = row.get("gt_pdf_markers")
        if gt is None:
            if require_gt:
                raise ValueError(f"{split_name}[{idx}] ({sid}): missing required gt_pdf_markers")
        else:
            if not isinstance(gt, list):
                raise ValueError(f"{split_name}[{idx}] ({sid}): gt_pdf_markers must be a list")
            gt_rows += 1
            total_gt_boxes += len(gt)
            for gi, gm in enumerate(gt):
                if not isinstance(gm, dict) or c.normalize_label(str(gm.get("label", ""))) is None:
                    raise ValueError(f"{split_name}[{idx}] ({sid}): invalid gt_pdf_markers[{gi}]={gm!r}")
                gbox = _marker_box(gm)
                if len(gbox) != 4 or not all(math.isfinite(v) for v in gbox) or gbox[2] <= gbox[0] or gbox[3] <= gbox[1]:
                    raise ValueError(f"{split_name}[{idx}] ({sid}): invalid gt_pdf_markers[{gi}] box {gbox!r}")

    return {
        "split": split_name,
        "rows": len(rows),
        "patch_size": resolved_patch,
        "gt_rows": gt_rows,
        "total_gt_boxes": total_gt_boxes,
        "hard_negative_targets": hard_neg_targets,
        "total_target_boxes": total_target_boxes,
    }


def aggregate_receipt_metrics(receipts: list[dict[str, Any]], *, tol_x_pt: float = 7.0, tol_y_pt: float = 5.0) -> dict[str, Any]:
    """Aggregate localization and schema metrics across a list of per-strip receipts.

    Delegates exact 1-to-1 per-strip bipartite scoring to `note_link_vlm_common.score_box_localization`
    by tagging each strip with a unique `"page"` key so predictions never match across strips.
    """
    c = _require_common()
    total_rows = len(receipts)
    valid_statuses = {"accepted", "none"}
    valid_schema_count = sum(1 for r in receipts if r.get("status") in valid_statuses and not r.get("capped"))
    invalid_schema_count = total_rows - valid_schema_count
    capped_count = sum(1 for r in receipts if r.get("capped"))
    status_counts: dict[str, int] = {}
    for r in receipts:
        st = str(r.get("status", "unknown"))
        status_counts[st] = status_counts.get(st, 0) + 1

    scored_rows = 0
    hard_negative_strips = 0
    hard_negative_fp = 0
    all_pred_tagged: list[dict[str, Any]] = []
    all_gt_tagged: list[dict[str, Any]] = []
    all_center_err: list[float] = []

    for strip_idx, r in enumerate(receipts):
        gt = r.get("gt_pdf_markers")
        if gt is None:
            continue
        scored_rows += 1
        pred = r.get("pdf_markers") or []
        if len(gt) == 0:
            hard_negative_strips += 1
            hard_negative_fp += len(pred)

        if not isinstance(r.get("row_score"), dict):
            r["row_score"] = c.score_box_localization(pred, gt, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt)

        for pm in pred:
            all_pred_tagged.append({"label": pm.get("label", ""), "bbox_2d": _marker_box(pm), "page": strip_idx})
        for gm in gt:
            all_gt_tagged.append({"label": gm.get("label", ""), "bbox_2d": _marker_box(gm), "page": strip_idx})

        # Collect pre-tolerance 1-to-1 same-label Euclidean center errors (never hiding displaced matches).
        if gt and pred:
            pairs: list[tuple[float, int, int]] = []
            for pi, pm in enumerate(pred):
                pb = _marker_box(pm)
                pcx, pcy = 0.5 * (pb[0] + pb[2]), 0.5 * (pb[1] + pb[3])
                pl = c.normalize_label(str(pm.get("label", ""))) or str(pm.get("label", "")).strip()
                for gi, gm in enumerate(gt):
                    gl = c.normalize_label(str(gm.get("label", ""))) or str(gm.get("label", "")).strip()
                    if pl != gl:
                        continue
                    gb = _marker_box(gm)
                    gcx, gcy = 0.5 * (gb[0] + gb[2]), 0.5 * (gb[1] + gb[3])
                    pairs.append((math.hypot(pcx - gcx, pcy - gcy), pi, gi))
            pairs.sort()
            used_pred: set[int] = set()
            used_gt: set[int] = set()
            for dist, pi, gi in pairs:
                if pi in used_pred or gi in used_gt:
                    continue
                used_pred.add(pi)
                used_gt.add(gi)
                all_center_err.append(dist)

    if scored_rows > 0:
        agg = c.score_box_localization(all_pred_tagged, all_gt_tagged, tol_x_pt=tol_x_pt, tol_y_pt=tol_y_pt)
        gt_total = int(agg["gt"])
        pred_total = int(agg["pred"])
        label_tp = int(agg["label_recalled"])
        center_tp = int(agg["center_recalled"])
        fp_total = int(agg["fp"])
        unmatched_gt = int(agg.get("unmatched_gt", gt_total - label_tp))
        unmatched_pred = int(agg.get("unmatched_pred", pred_total - label_tp))
        label_recall = float(agg["label_recall"])
        center_recall = float(agg["center_recall"])
        center_precision = float(agg["precision"])
        center_f1 = float(agg["center_f1"])
        med_dx = round(float(agg["median_dx_pt"]), 4) if agg["median_dx_pt"] is not None else None
        med_dy = round(float(agg["median_dy_pt"]), 4) if agg["median_dy_pt"] is not None else None
        max_dx = round(float(agg["max_dx_pt"]), 4) if agg["max_dx_pt"] is not None else None
        max_dy = round(float(agg["max_dy_pt"]), 4) if agg["max_dy_pt"] is not None else None
    else:
        gt_total = pred_total = label_tp = center_tp = fp_total = unmatched_gt = unmatched_pred = 0
        label_recall = center_recall = center_precision = center_f1 = 0.0
        med_dx = med_dy = max_dx = max_dy = None

    return {
        "rows": total_rows,
        "scored_rows": scored_rows,
        "gt_total": gt_total,
        "pred_total": pred_total,
        "label_tp": label_tp,
        "center_tp": center_tp,
        "fp": fp_total,
        "unmatched_gt": unmatched_gt,
        "unmatched_pred": unmatched_pred,
        "hard_negative_strips": hard_negative_strips,
        "hard_negative_fp": hard_negative_fp,
        "label_recall": round(label_recall, 6),
        "center_recall": round(center_recall, 6),
        "center_precision": round(center_precision, 6),
        "center_f1": round(center_f1, 6),
        "median_dx_pt": med_dx,
        "median_dy_pt": med_dy,
        "max_dx_pt": max_dx,
        "max_dy_pt": max_dy,
        "median_center_err_pt": round(float(statistics.median(all_center_err)), 4) if all_center_err else None,
        "max_center_err_pt": round(float(max(all_center_err)), 4) if all_center_err else None,
        "valid_schema_count": valid_schema_count,
        "invalid_schema_count": invalid_schema_count,
        "valid_schema_rate": round(valid_schema_count / total_rows, 6) if total_rows else 0.0,
        "capped_count": capped_count,
        "status_counts": status_counts,
        "elapsed_s": round(sum(float(r.get("elapsed_s", 0.0)) for r in receipts), 3),
    }


# ---------------------------------------------------------------------------
# Torch / Transformers / PEFT training & inference helpers
# ---------------------------------------------------------------------------

def pin_image_processor(processor: Any, *, min_pixels: int, max_pixels: int) -> None:
    """Explicitly pin min_pixels/max_pixels and shortest_edge/longest_edge on `processor.image_processor`."""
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


def load_processor_pinned(
    model_id: str,
    *,
    revision: str | None = None,
    min_pixels: int = DEFAULT_MIN_PIXELS,
    max_pixels: int = DEFAULT_MAX_PIXELS,
):
    """Load `AutoProcessor` with pinned pixel bounds, gracefully falling back to `size=` when needed."""
    from transformers import AutoProcessor
    try:
        from transformers.utils import logging as hf_logging

        hf_logging.set_verbosity_error()
    except Exception:
        pass

    c = _require_common()
    kw = dict(c.processor_kwargs(min_pixels=min_pixels, max_pixels=max_pixels))
    if revision:
        kw["revision"] = revision
    try:
        processor = AutoProcessor.from_pretrained(model_id, **kw)
    except (TypeError, ValueError):
        size_dict = {"shortest_edge": int(min_pixels), "longest_edge": int(max_pixels)}
        for extra in ({"size": size_dict, "use_fast": False}, {"size": size_dict}, {}):
            attempt_kw = dict(extra)
            if revision:
                attempt_kw["revision"] = revision
            try:
                processor = AutoProcessor.from_pretrained(model_id, **attempt_kw)
                break
            except (TypeError, ValueError):
                continue
        else:  # pragma: no cover
            raise
    pin_image_processor(processor, min_pixels=min_pixels, max_pixels=max_pixels)
    return processor


def select_compute_dtype(torch_mod: Any) -> tuple[Any, bool]:
    """Return `(base_dtype, use_fp16_scaler)` for the active device.

    Uses native hardware BF16 (no scaler) on Ampere+/Ada/Hopper GPUs (`L4`, `A100`, `H100`, `G4`,
    compute capability >= 8.0), FP16 base + FP32 LoRA + GradScaler on Turing GPUs (`T4`, sm_75)
    where PyTorch only emulates BF16 slowly, and FP32 on CPU.
    """
    if not torch_mod.cuda.is_available():
        return torch_mod.float32, False
    fn = getattr(torch_mod.cuda, "is_bf16_supported", None)
    bf16_ok = False
    if fn is not None:
        try:
            bf16_ok = bool(fn(including_emulation=False))
        except TypeError:
            bf16_ok = bool(fn())
    cap_fn = getattr(torch_mod.cuda, "get_device_capability", None)
    if bf16_ok and cap_fn is not None:
        try:
            major, _minor = cap_fn(0)
            if int(major) < 8:
                bf16_ok = False
        except Exception:
            pass
    if bf16_ok:
        return torch_mod.bfloat16, False
    return torch_mod.float16, True


def compute_dtype_name(dtype: Any) -> str:
    """Return canonical compute dtype identifier (`'bfloat16'`, `'float16'`, `'float32'`)."""
    raw = str(dtype).strip()
    return raw[len("torch.") :] if raw.startswith("torch.") else raw


def load_model_for_vlm(model_id: str, *, revision: str | None = None, device_map: str | None = "auto"):
    """Load Qwen2.5-VL / Qwen3-VL / Qwen3.5 via `AutoModelForImageTextToText` in BF16/FP16 (CUDA) or FP32 (CPU)."""
    import torch
    from transformers import AutoModelForImageTextToText

    use_cuda = torch.cuda.is_available()
    dtype, use_fp16_scaler = select_compute_dtype(torch)
    gpu_name = torch.cuda.get_device_name(0) if use_cuda else "cpu"
    print(f"Loading {model_id}@{revision} on {gpu_name} dtype={dtype} fp16_scaler={use_fp16_scaler}", flush=True)
    kw: dict[str, Any] = {"dtype": dtype}
    if revision:
        kw["revision"] = revision
    if device_map and use_cuda:
        kw["device_map"] = device_map
    try:
        model = AutoModelForImageTextToText.from_pretrained(model_id, **kw)
    except TypeError:
        kw.pop("dtype", None)
        kw["torch_dtype"] = dtype
        model = AutoModelForImageTextToText.from_pretrained(model_id, **kw)
    if not use_cuda:
        model.to("cpu")
    return model


def detect_patch_size(model: Any, processor: Any, fallback: int = DEFAULT_PATCH_SIZE) -> int:
    vcfg = getattr(getattr(model, "config", None), "vision_config", None)
    if vcfg is not None and getattr(vcfg, "patch_size", None):
        return int(vcfg.patch_size)
    ip = getattr(processor, "image_processor", None)
    if ip is not None and getattr(ip, "patch_size", None):
        return int(ip.patch_size)
    return int(fallback)


def apply_chat_template_safe(
    processor: Any,
    messages: list[dict[str, Any]],
    *,
    add_generation_prompt: bool,
    enable_thinking: bool = False,
) -> str:
    try:
        return processor.apply_chat_template(
            messages,
            tokenize=False,
            add_generation_prompt=add_generation_prompt,
            enable_thinking=enable_thinking,
        )
    except TypeError:
        return processor.apply_chat_template(
            messages,
            tokenize=False,
            add_generation_prompt=add_generation_prompt,
        )


def encode_training_example(
    processor: Any,
    row: dict[str, Any],
    pack_dir: Path,
    *,
    coord_mode: str,
    patch_size: int = DEFAULT_PATCH_SIZE,
    enable_thinking: bool = False,
    row_index: int = 0,
) -> dict[str, Any]:
    """Build multimodal inputs & prompt-masked labels with strict prefix-equality & target verification."""
    import torch

    c = _require_common()
    sid = row_strip_id(row, row_index)
    img = c.load_image_rgb(resolve_image_path(pack_dir, row))
    prompt_str = c.build_prompt(coord_mode=coord_mode)
    user_msgs = [{"role": "user", "content": [{"type": "image", "image": img}, {"type": "text", "text": prompt_str}]}]
    prompt_text = apply_chat_template_safe(
        processor, user_msgs, add_generation_prompt=True, enable_thinking=enable_thinking
    )

    prompt_inputs = processor(text=[prompt_text], images=[img], return_tensors="pt")
    if "image_grid_thw" not in prompt_inputs:
        raise ValueError(f"Processor did not return image_grid_thw for {sid!r}")
    grid_thw = _normalize_grid_thw(prompt_inputs["image_grid_thw"])

    sorted_markers = resolve_training_markers(
        row,
        img_size=img.size,
        grid_thw=grid_thw,
        coord_mode=coord_mode,
        patch_size=patch_size,
        strip_id=sid,
    )
    target_json = c.format_target_json(sorted_markers)
    eos_token = getattr(processor.tokenizer, "eos_token", None) or ""
    full_text = prompt_text + target_json + eos_token

    inputs = processor(text=[full_text], images=[img], return_tensors="pt")
    prompt_ids = prompt_inputs["input_ids"]
    prompt_len = assert_token_prefix_equal(inputs["input_ids"], prompt_ids)
    if not torch.equal(inputs["input_ids"][:, :prompt_len], prompt_ids):
        raise AssertionError("Token prefix inequality: inputs.input_ids[:, :prompt_len] != prompt_ids")

    labels = inputs["input_ids"].clone()
    labels[:, :prompt_len] = -100
    if "attention_mask" in inputs:
        labels[inputs["attention_mask"] == 0] = -100

    return {
        "inputs": inputs,
        "labels": labels,
        "prompt_len": prompt_len,
        "target_json": target_json,
        "num_markers": len(sorted_markers),
        "image_grid_thw": grid_thw,
    }


def compute_reply_loss(model: Any, enc_inputs: dict[str, Any], labels: Any, *, weight: float = 1.0):
    """Compute cross-entropy over reply tokens only using `logits_to_keep` to save VRAM."""
    import torch.nn.functional as F

    unmasked = (labels[0] != -100).nonzero()
    if unmasked.numel() == 0:
        raise ValueError("All labels are masked (-100); no target tokens to train on")
    first = int(unmasked[0, 0])
    if first <= 0:
        raise ValueError(f"First unmasked label at position {first}; expected >= 1 after prompt")
    k = int(labels.shape[1]) - first + 1
    try:
        logits = model(**enc_inputs, logits_to_keep=k).logits
    except TypeError as exc:
        if "logits_to_keep" not in str(exc):
            raise
        logits = model(**enc_inputs).logits[:, -k:, :]
    raw_ce = F.cross_entropy(logits[0, :-1].float(), labels[0, -(k - 1) :], ignore_index=-100)
    return raw_ce * float(weight), float(raw_ce.detach().item())


def run_preflight_checks(
    model: Any,
    processor: Any,
    rows: list[dict[str, Any]],
    pack_dir: Path,
    *,
    lora_scope: str,
    coord_mode: str,
    patch_size: int,
    enable_thinking: bool = False,
    inspect_n: int = 3,
) -> dict[str, Any]:
    """Run B4/B12 pre-flight assertions before step 1: LoRA scope + prefix equality + decoded targets."""
    trainable_names = [n for n, p in model.named_parameters() if p.requires_grad]
    visual_block_trainable = [
        n for n in trainable_names if re.search(r"(?:^|\.)visual\.blocks(?:\.|$)", n)
    ]
    visual_any_trainable = [
        n for n in trainable_names if re.search(r"(?:^|\.)visual(?:\.|$)", n)
    ]
    if not trainable_names:
        raise AssertionError("No trainable parameters found after LoRA wrapping")
    if visual_block_trainable:
        raise AssertionError(f"Accidental visual.blocks trainable params: {visual_block_trainable[:5]}")
    if lora_scope in ("llm_only", "qwen35_llm_only") and visual_any_trainable:
        raise AssertionError(f"LoRA scope {lora_scope!r} has trainable visual params: {visual_any_trainable[:5]}")

    inspected: list[dict[str, Any]] = []
    for idx, row in enumerate(rows[: min(inspect_n, len(rows))]):
        enc = encode_training_example(
            processor,
            row,
            pack_dir,
            coord_mode=coord_mode,
            patch_size=patch_size,
            enable_thinking=enable_thinking,
            row_index=idx,
        )
        labels = enc["labels"][0]
        target_ids = labels[labels != -100]
        decoded_raw = processor.tokenizer.decode(target_ids, skip_special_tokens=False)
        decoded_clean = processor.tokenizer.decode(target_ids, skip_special_tokens=True)
        if decoded_clean != enc["target_json"]:
            raise AssertionError(
                f"Decoded unmasked target drift on {row_strip_id(row, idx)}: "
                f"decoded={decoded_clean!r} != expected={enc['target_json']!r}"
            )
        rec = {
            "row_index": idx,
            "strip_id": row_strip_id(row, idx),
            "prompt_len": enc["prompt_len"],
            "target_tokens": int(target_ids.numel()),
            "image_grid_thw": enc["image_grid_thw"],
            "expected_target_json": enc["target_json"],
            "decoded_unmasked_raw": decoded_raw,
            "decoded_unmasked_clean": decoded_clean,
        }
        inspected.append(rec)
        print(
            f"  [preflight {idx + 1}/{min(inspect_n, len(rows))}] {rec['strip_id']} "
            f"prompt_len={rec['prompt_len']} target_toks={rec['target_tokens']} "
            f"grid={rec['image_grid_thw']} target={rec['decoded_unmasked_raw']!r}",
            flush=True,
        )

    return {
        "lora_scope": lora_scope,
        "trainable_param_tensors": len(trainable_names),
        "visual_block_trainable_count": len(visual_block_trainable),
        "visual_any_trainable_count": len(visual_any_trainable),
        "inspected_rows": inspected,
    }


def eval_split(
    model: Any,
    processor: Any,
    rows: list[dict[str, Any]],
    pack_dir: Path,
    *,
    model_id: str,
    revision: str | None,
    coord_mode: str,
    min_pixels: int,
    max_pixels: int,
    max_new_tokens: int = 512,
    patch_size: int | None = None,
    enable_thinking: bool = False,
    model_key: str | None = None,
    split_name: str = "eval",
) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    """Run deterministic greedy inference on every strip in `rows`, emitting full untruncated receipts + metrics."""
    import torch

    c = _require_common()
    was_training = model.training
    prev_use_cache = getattr(getattr(model, "config", None), "use_cache", None)
    if hasattr(model, "config") and prev_use_cache is not None:
        model.config.use_cache = True
    gen_kwargs = build_torch_greedy_gen_kwargs(model, max_new_tokens=max_new_tokens)

    model.eval()
    psize = int(patch_size or detect_patch_size(model, processor))
    prompt_str = c.build_prompt(coord_mode=coord_mode)
    receipts: list[dict[str, Any]] = []
    t_split = time.monotonic()

    try:
        for idx, row in enumerate(rows):
            t0 = time.monotonic()
            img_path = resolve_image_path(pack_dir, row)
            img = c.load_image_rgb(img_path)
            messages = [
                {"role": "user", "content": [{"type": "image", "image": img}, {"type": "text", "text": prompt_str}]}
            ]
            chat_text = apply_chat_template_safe(
                processor, messages, add_generation_prompt=True, enable_thinking=enable_thinking
            )
            inputs = processor(text=[chat_text], images=[img], return_tensors="pt")
            grid_thw = _normalize_grid_thw(inputs["image_grid_thw"]) if "image_grid_thw" in inputs else None
            if grid_thw is not None:
                proc_w = int(grid_thw[2]) * psize
                proc_h = int(grid_thw[1]) * psize
            else:
                proc_w, proc_h = img.size
            input_tokens = int(inputs["input_ids"].shape[1])
            inputs = inputs.to(model.device)

            _, use_fp16_autocast = select_compute_dtype(torch)
            with torch.no_grad(), torch.amp.autocast("cuda", dtype=torch.float16, enabled=use_fp16_autocast):
                gen = model.generate(**inputs, **gen_kwargs)
            trimmed = gen[:, input_tokens:]
            gen_token_ids = [int(t) for t in trimmed[0].tolist()]
            gen_tokens = len(gen_token_ids)
            capped = gen_tokens >= max_new_tokens
            raw_text = processor.batch_decode(trimmed, skip_special_tokens=True)[0]
            raw_with_special_tokens = processor.batch_decode(trimmed, skip_special_tokens=False)[0]

            parsed_markers, status, parse_meta = c.parse_vlm_markers(
                raw_text,
                coord_mode=coord_mode,
                proc_size=(proc_w, proc_h),
                capped=capped,
            )

            geom = extract_geometry(row)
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
                            patch_size=psize,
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

            elapsed_s = round(time.monotonic() - t0, 4)
            receipt = {
                "row_index": idx,
                "strip_id": row_strip_id(row, idx),
                "key": row.get("key"),
                "page_index": row.get("page_index"),
                "image_rel": row.get("image_rel") or row.get("image"),
                "model_key": model_key,
                "model_id": model_id,
                "revision": revision,
                "coord_mode": coord_mode,
                "patch_size": psize,
                "min_pixels": int(min_pixels),
                "max_pixels": int(max_pixels),
                "image_size": [img.width, img.height],
                "image_grid_thw": grid_thw,
                "proc_size": [proc_w, proc_h],
                "crop_bounds": crop_bounds,
                "scan_size": list(scan_size) if scan_size is not None else None,
                "input_tokens": input_tokens,
                "generation_tokens": gen_tokens,
                "max_new_tokens": int(max_new_tokens),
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
            }
            receipts.append(receipt)
            if (idx + 1) % 10 == 0 or (idx + 1) == len(rows):
                print(
                    f"  [{split_name}] {idx + 1}/{len(rows)} last={receipt['strip_id']} "
                    f"status={status} toks={gen_tokens} ({time.monotonic() - t_split:.1f}s)",
                    flush=True,
                )
    finally:
        if hasattr(model, "config") and prev_use_cache is not None:
            model.config.use_cache = prev_use_cache
        if was_training:
            model.train()

    metrics = aggregate_receipt_metrics(receipts)
    return receipts, metrics


def run_amp_optimizer_step(
    opt: Any,
    sched: Any,
    scaler: Any,
    trainable_params: Any,
    *,
    use_fp16_scaler: bool,
    max_grad_norm: float = 1.0,
) -> dict[str, Any]:
    """Execute one grad-accum update window with AMP GradScaler overflow detection.

    Only advances `sched.step()` when the optimizer actually stepped (`not step_skipped`).
    """
    import torch

    scaler_active = bool(use_fp16_scaler and scaler is not None and getattr(scaler, "is_enabled", lambda: True)())
    if scaler_active:
        scaler.unscale_(opt)
        torch.nn.utils.clip_grad_norm_(trainable_params, max_grad_norm)
        scale_before = float(scaler.get_scale())
        scaler.step(opt)
        scaler.update()
        scale_after = float(scaler.get_scale())
        step_skipped = scale_after < scale_before
    else:
        torch.nn.utils.clip_grad_norm_(trainable_params, max_grad_norm)
        opt.step()
        scale_before = None
        scale_after = None
        step_skipped = False

    if not step_skipped:
        sched.step()
    opt.zero_grad()
    return {
        "step_skipped": step_skipped,
        "scale_before": scale_before,
        "scale_after": scale_after,
    }


def save_resume(
    path: Path,
    model: Any,
    opt: Any,
    sched: Any,
    cursor: dict[str, Any],
    signature: dict[str, Any],
    *,
    scaler: Any = None,
) -> None:
    import torch
    from peft import get_peft_model_state_dict

    scaler_enabled = scaler is not None and bool(getattr(scaler, "is_enabled", lambda: True)())
    scaler_state = scaler.state_dict() if scaler_enabled else None

    temp = path.with_suffix(".tmp")
    payload = {
        "adapter": get_peft_model_state_dict(model),
        "optimizer": opt.state_dict(),
        "schedule": sched.state_dict(),
        "scaler": scaler_state,
        "rng": torch.get_rng_state(),
        "cuda_rng": torch.cuda.get_rng_state_all() if torch.cuda.is_available() else None,
        "cursor": cursor,
        "signature": signature,
    }
    torch.save(payload, temp)
    os.replace(temp, path)


def load_resume(
    path: Path,
    model: Any,
    opt: Any,
    sched: Any,
    signature: dict[str, Any],
    *,
    scaler: Any = None,
) -> dict[str, Any]:
    import torch
    from peft import set_peft_model_state_dict

    saved = torch.load(path, map_location="cpu", weights_only=True)
    if saved.get("signature") != signature:
        raise ValueError(
            f"resume.pt belongs to different inputs or training settings: "
            f"saved={saved.get('signature')} != current={signature}"
        )
    scaler_enabled = scaler is not None and bool(getattr(scaler, "is_enabled", lambda: True)())
    saved_scaler = saved.get("scaler")
    if scaler_enabled and (not isinstance(saved_scaler, dict) or not saved_scaler):
        raise ValueError("resume.pt missing required GradScaler state for enabled FP16 scaler")
    set_peft_model_state_dict(model, saved["adapter"])
    opt.load_state_dict(saved["optimizer"])
    sched.load_state_dict(saved["schedule"])
    if scaler_enabled and isinstance(saved_scaler, dict):
        scaler.load_state_dict(saved_scaler)
    torch.set_rng_state(saved["rng"])
    if torch.cuda.is_available() and saved.get("cuda_rng") is not None:
        torch.cuda.set_rng_state_all(saved["cuda_rng"])
    return dict(saved["cursor"])


def write_json_atomic(path: Path, payload: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def _setup_lora_model(
    model_id: str,
    *,
    revision: str | None,
    min_pixels: int,
    max_pixels: int,
    lora_scope: str,
    rank: int,
    lora_alpha: int,
    lora_dropout: float,
    seed: int,
):
    import torch
    from peft import LoraConfig, get_peft_model

    torch.manual_seed(seed)
    if torch.cuda.is_available():
        torch.cuda.manual_seed_all(seed)

    processor = load_processor_pinned(model_id, revision=revision, min_pixels=min_pixels, max_pixels=max_pixels)
    model = load_model_for_vlm(model_id, revision=revision, device_map="auto")
    module_names = [name for name, _ in model.named_modules() if name]
    lora_summary = assert_lora_scope(module_names, lora_scope)
    print("LoRA target scope verified:", json.dumps(lora_summary), flush=True)

    model.gradient_checkpointing_enable()
    if hasattr(model, "config"):
        model.config.use_cache = False
    model.enable_input_require_grads()
    lora_cfg = LoraConfig(
        r=int(rank),
        lora_alpha=int(lora_alpha),
        lora_dropout=float(lora_dropout),
        target_modules=LORA_SCOPE_PATTERNS[lora_scope],
        bias="none",
        task_type="CAUSAL_LM",
    )
    model = get_peft_model(model, lora_cfg)
    _, use_fp16_scaler = select_compute_dtype(torch)
    if use_fp16_scaler:
        for p in model.parameters():
            if p.requires_grad and p.dtype != torch.float32:
                p.data = p.data.float()
    model.print_trainable_parameters()
    return model, processor, lora_summary


# ---------------------------------------------------------------------------
# Modes
# ---------------------------------------------------------------------------

def preflight_probe_models(
    model_specs: list[dict[str, Any]],
    *,
    default_coord_mode: str,
    default_min_pixels: int,
    default_max_pixels: int,
    default_enable_thinking: bool = False,
    config_loader: Any = None,
    processor_loader: Any = None,
) -> list[dict[str, Any]]:
    """Pre-validate EVERY model in `probe_models.json` (config, tokenizer, image_processor) before strip 1."""
    if not isinstance(model_specs, list) or not model_specs:
        raise ValueError("probe_models.json must be a non-empty list of model specs")
    if config_loader is None:
        from transformers import AutoConfig

        def config_loader(model_id: str, revision: str | None):
            return AutoConfig.from_pretrained(model_id, **({"revision": revision} if revision else {}))

    if processor_loader is None:
        processor_loader = load_processor_pinned

    seen_keys: set[str] = set()
    verified: list[dict[str, Any]] = []
    for idx, spec in enumerate(model_specs):
        if not isinstance(spec, dict) or not spec.get("key") or not spec.get("model_id"):
            raise ValueError(f"probe_models[{idx}] missing required 'key' or 'model_id': {spec!r}")
        key = str(spec["key"])
        if key in seen_keys:
            raise ValueError(f"Duplicate model key in probe_models.json: {key!r}")
        seen_keys.add(key)

        model_id = str(spec["model_id"])
        revision = require_pinned_revision(model_id, spec.get("revision"))
        coord_mode = str(spec.get("coord_mode", default_coord_mode))
        if coord_mode not in VALID_COORD_MODES:
            raise ValueError(f"probe_models[{key!r}] invalid coord_mode {coord_mode!r}")
        min_px = int(spec.get("min_pixels", default_min_pixels))
        max_px = int(spec.get("max_pixels", default_max_pixels))
        if min_px <= 0 or max_px < min_px:
            raise ValueError(f"probe_models[{key!r}] invalid pixel bounds [{min_px}, {max_px}]")
        enable_thinking = bool(spec.get("enable_thinking", default_enable_thinking))

        cfg = config_loader(model_id, revision)
        proc = processor_loader(model_id, revision=revision, min_pixels=min_px, max_pixels=max_px)
        if getattr(proc, "tokenizer", None) is None:
            raise ValueError(f"probe_models[{key!r}] processor missing tokenizer")
        if getattr(proc, "image_processor", None) is None:
            raise ValueError(f"probe_models[{key!r}] processor missing image_processor")
        dummy_msgs = [{"role": "user", "content": [{"type": "image"}, {"type": "text", "text": "test"}]}]
        apply_chat_template_safe(proc, dummy_msgs, add_generation_prompt=True, enable_thinking=enable_thinking)
        vcfg = getattr(cfg, "vision_config", None)
        cfg_ps = getattr(vcfg, "patch_size", None)
        proc_ps = getattr(proc.image_processor, "patch_size", None)
        detected_ps = cfg_ps if cfg_ps is not None else proc_ps
        if cfg_ps is not None and proc_ps is not None and int(cfg_ps) != int(proc_ps):
            raise ValueError(
                f"probe_models[{key!r}] config patch_size={cfg_ps} != image_processor patch_size={proc_ps}"
            )
        if spec.get("patch_size") is not None:
            decl_ps = _strict_int(spec["patch_size"], f"probe_models[{key!r}].patch_size")
            if detected_ps is not None and decl_ps != int(detected_ps):
                raise ValueError(
                    f"probe_models[{key!r}] declared patch_size={decl_ps} != model patch_size={int(detected_ps)}"
                )
            patch_size = decl_ps
        else:
            patch_size = int(detected_ps if detected_ps is not None else default_patch_size_for_coord_mode(coord_mode))
        verified.append(
            {
                "key": key,
                "model_id": model_id,
                "revision": revision,
                "model_type": getattr(cfg, "model_type", None),
                "coord_mode": coord_mode,
                "patch_size": patch_size,
                "min_pixels": min_px,
                "max_pixels": max_px,
                "enable_thinking": enable_thinking,
            }
        )
        print(
            f"  [probe preflight OK] {key}: {model_id}@{revision} "
            f"model_type={verified[-1]['model_type']} patch_size={patch_size} coord_mode={coord_mode}",
            flush=True,
        )
    return verified


def run_zero_shot_probe(args: argparse.Namespace, pack_dir: Path, out_dir: Path) -> dict[str, Any]:
    import torch

    models_path = Path(args.probe_models) if args.probe_models else (pack_dir / "probe_models.json")
    probe_path = Path(args.probe_jsonl) if args.probe_jsonl else (pack_dir / "probe.jsonl")
    model_specs = json.loads(models_path.read_text(encoding="utf-8"))
    probe_rows = load_jsonl(probe_path)

    # Upfront preflight: validate all rows + EVERY model config/tokenizer/image_processor before strip 1.
    row_preflight = preflight_dataset_rows(
        probe_rows,
        pack_dir,
        split_name="probe",
        require_geometry=True,
        require_targets=False,
    )
    verified_models = preflight_probe_models(
        model_specs,
        default_coord_mode=args.coord_mode,
        default_min_pixels=args.min_pixels,
        default_max_pixels=args.max_pixels,
        default_enable_thinking=args.enable_thinking,
    )
    write_json_atomic(out_dir / "probe_preflight.json", {"rows": row_preflight, "models": verified_models})

    results: dict[str, Any] = {}
    for spec in verified_models:
        key = spec["key"]
        model_id = spec["model_id"]
        revision = spec["revision"]
        coord_mode = spec["coord_mode"]
        min_px = spec["min_pixels"]
        max_px = spec["max_pixels"]
        enable_thinking = spec["enable_thinking"]
        print(
            f"=== zero_shot_probe [{key}] {model_id}@{revision} coord_mode={coord_mode} "
            f"pixels=[{min_px},{max_px}] ({len(probe_rows)} strips) ===",
            flush=True,
        )
        processor = load_processor_pinned(model_id, revision=revision, min_pixels=min_px, max_pixels=max_px)
        model = load_model_for_vlm(model_id, revision=revision, device_map="auto")
        patch_size = int(spec["patch_size"] or detect_patch_size(model, processor))
        receipts, metrics = eval_split(
            model,
            processor,
            probe_rows,
            pack_dir,
            model_id=model_id,
            revision=revision,
            coord_mode=coord_mode,
            min_pixels=min_px,
            max_pixels=max_px,
            max_new_tokens=args.max_new_tokens,
            patch_size=patch_size,
            enable_thinking=enable_thinking,
            model_key=key,
            split_name=f"probe:{key}",
        )
        write_json_atomic(
            out_dir / f"probe_{key}_receipts.json",
            {
                "mode": "zero_shot_probe",
                "model_key": key,
                "model_id": model_id,
                "revision": revision,
                "coord_mode": coord_mode,
                "patch_size": patch_size,
                "min_pixels": min_px,
                "max_pixels": max_px,
                "metrics": metrics,
                "receipts": receipts,
            },
        )
        results[key] = {
            "model_id": model_id,
            "revision": revision,
            "coord_mode": coord_mode,
            "patch_size": patch_size,
            "min_pixels": min_px,
            "max_pixels": max_px,
            "metrics": metrics,
        }
        del model, processor
        gc.collect()
        if torch.cuda.is_available():
            torch.cuda.empty_cache()

    summary = {"mode": "zero_shot_probe", "probe_rows": len(probe_rows), "models": results, "state": "done"}
    write_json_atomic(out_dir / "probe_summary.json", summary)
    write_json_atomic(out_dir / "status.json", summary)
    return summary


def run_dry_run_overfit(args: argparse.Namespace, pack_dir: Path, out_dir: Path) -> dict[str, Any]:
    import torch

    pinned_rev = require_pinned_revision(args.model, args.revision)
    args.revision = pinned_rev

    train_path = pack_dir / "dry_run_train.jsonl"
    shifted_path = pack_dir / "dry_run_shifted.jsonl"
    unseen_path = pack_dir / "dry_run_unseen.jsonl"
    train_rows = load_jsonl(train_path)
    shifted_rows = load_jsonl(shifted_path) if shifted_path.is_file() else []
    unseen_rows = load_jsonl(unseen_path) if unseen_path.is_file() else []

    if not shifted_rows and not args.allow_no_shifted:
        raise ValueError(
            f"dry_run_overfit requires non-empty {shifted_path} for translation-equivariance gate "
            "(pass --allow-no-shifted only in minimal unit tests)"
        )
    if not unseen_rows and not args.allow_no_unseen:
        raise ValueError(
            f"dry_run_overfit requires non-empty {unseen_path} for unseen schema & parity gate "
            "(pass --allow-no-unseen only in minimal unit tests)"
        )

    preflight_patch = (
        int(args.patch_size)
        if getattr(args, "patch_size", None) is not None
        else default_patch_size_for_coord_mode(args.coord_mode)
    )

    # Upfront row preflight + shift/disjoint verification BEFORE loading model weights.
    row_preflight: dict[str, Any] = {
        "train": preflight_dataset_rows(
            train_rows,
            pack_dir,
            split_name="dry_run_train",
            require_geometry=True,
            require_targets=True,
            require_gt=True,
            coord_mode=args.coord_mode,
            patch_size=preflight_patch,
            min_pixels=args.min_pixels,
            max_pixels=args.max_pixels,
        )
    }
    shift_verification: dict[str, Any] | None = None
    if shifted_rows:
        row_preflight["shifted"] = preflight_dataset_rows(
            shifted_rows,
            pack_dir,
            split_name="dry_run_shifted",
            require_geometry=True,
            require_targets=False,
            require_gt=True,
            coord_mode=args.coord_mode,
            patch_size=preflight_patch,
        )
        shift_verification = verify_shifted_split(train_rows, shifted_rows, pack_dir)
        row_preflight["shift_verification"] = shift_verification
    unseen_verification: dict[str, Any] | None = None
    if unseen_rows:
        row_preflight["unseen"] = preflight_dataset_rows(
            unseen_rows,
            pack_dir,
            split_name="dry_run_unseen",
            require_geometry=True,
            require_targets=False,
            require_gt=True,
            coord_mode=args.coord_mode,
            patch_size=preflight_patch,
        )
        unseen_verification = verify_disjoint_unseen_split(train_rows, unseen_rows, pack_dir)
        row_preflight["unseen_verification"] = unseen_verification

    epochs = int(args.epochs if args.epochs is not None else 20)
    grad_accum = int(args.grad_accum if args.grad_accum is not None else 4)
    print(
        f"=== dry_run_overfit ({len(train_rows)} train, {len(shifted_rows)} shifted, {len(unseen_rows)} unseen) "
        f"epochs={epochs} grad_accum={grad_accum} lr={args.lr} lora_scope={args.lora_scope} ===",
        flush=True,
    )

    model, processor, lora_summary = _setup_lora_model(
        args.model,
        revision=args.revision,
        min_pixels=args.min_pixels,
        max_pixels=args.max_pixels,
        lora_scope=args.lora_scope,
        rank=args.rank,
        lora_alpha=args.lora_alpha,
        lora_dropout=args.lora_dropout,
        seed=args.seed,
    )
    patch_size = detect_patch_size(model, processor)
    preflight = run_preflight_checks(
        model,
        processor,
        train_rows,
        pack_dir,
        lora_scope=args.lora_scope,
        coord_mode=args.coord_mode,
        patch_size=patch_size,
        enable_thinking=args.enable_thinking,
    )
    preflight["lora_module_summary"] = lora_summary
    preflight["row_preflight"] = row_preflight
    write_json_atomic(out_dir / "preflight.json", preflight)

    trainable_params = [p for p in model.parameters() if p.requires_grad]
    opt = torch.optim.AdamW(trainable_params, lr=args.lr, weight_decay=args.weight_decay)
    steps_per_epoch = math.ceil(len(train_rows) / grad_accum)
    total_opt_steps = steps_per_epoch * epochs
    sched = torch.optim.lr_scheduler.LambdaLR(
        opt,
        lambda s: cosine_warmup_lr_multiplier(
            s, total_opt_steps, warmup_ratio=args.warmup_ratio, min_lr_ratio=args.min_lr_ratio
        ),
    )

    compute_dtype, use_fp16_scaler = select_compute_dtype(torch)
    compute_dtype_str = compute_dtype_name(compute_dtype)
    scaler = torch.amp.GradScaler("cuda", enabled=use_fp16_scaler)

    model.train()
    t0 = time.monotonic()
    loss_curve: list[dict[str, Any]] = []
    optimizer_steps = 0
    update_windows = 0
    overflow_skips = 0
    for ep in range(1, epochs + 1):
        order = list(range(len(train_rows)))
        random.Random(args.seed + ep - 1).shuffle(order)
        opt.zero_grad()
        ep_raw_loss = 0.0
        ep_weighted_loss = 0.0
        for k, row_idx in enumerate(order):
            enc = encode_training_example(
                processor,
                train_rows[row_idx],
                pack_dir,
                coord_mode=args.coord_mode,
                patch_size=patch_size,
                enable_thinking=args.enable_thinking,
                row_index=row_idx,
            )
            inputs = {key: v.to(model.device) for key, v in enc["inputs"].items()}
            labels = enc["labels"].to(model.device)
            weight = example_loss_weight(enc["num_markers"], neg_weight=args.neg_weight)
            divisor = grad_accum_divisor(k, len(order), grad_accum)
            with torch.amp.autocast("cuda", dtype=torch.float16, enabled=use_fp16_scaler):
                w_loss, raw_ce = compute_reply_loss(model, inputs, labels, weight=weight)
            scaler.scale(w_loss / divisor).backward()
            ep_raw_loss += raw_ce
            ep_weighted_loss += float(w_loss.detach().item())

            if (k + 1) % grad_accum == 0 or (k + 1) == len(order):
                step_info = run_amp_optimizer_step(
                    opt,
                    sched,
                    scaler,
                    trainable_params,
                    use_fp16_scaler=use_fp16_scaler,
                    max_grad_norm=1.0,
                )
                update_windows += 1
                if step_info["step_skipped"]:
                    overflow_skips += 1
                else:
                    optimizer_steps += 1

        mean_raw = ep_raw_loss / len(order)
        mean_w = ep_weighted_loss / len(order)
        lr_now = float(sched.get_last_lr()[0])
        rec = {
            "epoch": ep,
            "global_step": optimizer_steps,
            "optimizer_steps": optimizer_steps,
            "update_windows": update_windows,
            "overflow_skips": overflow_skips,
            "loss": round(mean_raw, 5),
            "weighted_loss": round(mean_w, 5),
            "lr": lr_now,
            "elapsed_s": round(time.monotonic() - t0, 1),
        }
        loss_curve.append(rec)
        print(
            f"  [dry_run ep {ep}/{epochs}] loss={rec['loss']:.4f} w_loss={rec['weighted_loss']:.4f} "
            f"lr={lr_now:.2e} opt_steps={optimizer_steps} skips={overflow_skips}",
            flush=True,
        )

    final_loss = float(loss_curve[-1]["loss"])
    adapter_dir = out_dir / "adapter"
    adapter_dir.mkdir(parents=True, exist_ok=True)
    model.save_pretrained(str(adapter_dir))
    processor.save_pretrained(str(adapter_dir))
    adapter_manifest = write_adapter_manifest(
        adapter_dir,
        model_id=args.model,
        revision=args.revision,
        coord_mode=args.coord_mode,
        patch_size=patch_size,
        min_pixels=args.min_pixels,
        max_pixels=args.max_pixels,
        enable_thinking=args.enable_thinking,
        lora_scope=args.lora_scope,
    )

    train_receipts, train_metrics = eval_split(
        model,
        processor,
        train_rows,
        pack_dir,
        model_id=args.model,
        revision=args.revision,
        coord_mode=args.coord_mode,
        min_pixels=args.min_pixels,
        max_pixels=args.max_pixels,
        max_new_tokens=args.max_new_tokens,
        patch_size=patch_size,
        enable_thinking=args.enable_thinking,
        model_key="dry_run_adapter",
        split_name="dry_run_train",
    )
    write_json_atomic(out_dir / "dry_run_train_receipts.json", {"metrics": train_metrics, "receipts": train_receipts})

    shifted_metrics = None
    if shifted_rows:
        shifted_receipts, shifted_metrics = eval_split(
            model,
            processor,
            shifted_rows,
            pack_dir,
            model_id=args.model,
            revision=args.revision,
            coord_mode=args.coord_mode,
            min_pixels=args.min_pixels,
            max_pixels=args.max_pixels,
            max_new_tokens=args.max_new_tokens,
            patch_size=patch_size,
            enable_thinking=args.enable_thinking,
            model_key="dry_run_adapter",
            split_name="dry_run_shifted",
        )
        if shift_verification is not None:
            shifted_metrics.update(shift_verification)
        write_json_atomic(
            out_dir / "dry_run_shifted_receipts.json",
            {"metrics": shifted_metrics, "receipts": shifted_receipts},
        )

    unseen_metrics = None
    if unseen_rows:
        unseen_receipts, unseen_metrics = eval_split(
            model,
            processor,
            unseen_rows,
            pack_dir,
            model_id=args.model,
            revision=args.revision,
            coord_mode=args.coord_mode,
            min_pixels=args.min_pixels,
            max_pixels=args.max_pixels,
            max_new_tokens=args.max_new_tokens,
            patch_size=patch_size,
            enable_thinking=args.enable_thinking,
            model_key="dry_run_adapter",
            split_name="dry_run_unseen",
        )
        write_json_atomic(
            out_dir / "dry_run_unseen_receipts.json",
            {"metrics": unseen_metrics, "receipts": unseen_receipts},
        )

    gate = evaluate_dry_run_gate(
        final_loss,
        train_metrics,
        shifted_metrics=shifted_metrics,
        unseen_metrics=unseen_metrics,
        allow_no_shifted=args.allow_no_shifted,
        allow_no_unseen=args.allow_no_unseen,
    )
    report = {
        "mode": "dry_run_overfit",
        "model_id": args.model,
        "revision": args.revision,
        "input_id": args.input_id,
        "dry_run_unseen_sha256": file_sha256(unseen_path) if unseen_path.is_file() else None,
        "coord_mode": args.coord_mode,
        "patch_size": patch_size,
        "lora_scope": args.lora_scope,
        "rank": args.rank,
        "lora_alpha": args.lora_alpha,
        "lora_dropout": args.lora_dropout,
        "lr": args.lr,
        "weight_decay": args.weight_decay,
        "grad_accum": grad_accum,
        "neg_weight": args.neg_weight,
        "epochs": epochs,
        "seed": args.seed,
        "min_pixels": args.min_pixels,
        "max_pixels": args.max_pixels,
        "enable_thinking": bool(args.enable_thinking),
        "compute_dtype": compute_dtype_str,
        "optimizer_steps": optimizer_steps,
        "update_windows": update_windows,
        "overflow_skips": overflow_skips,
        "final_loss": final_loss,
        "loss_curve": loss_curve,
        "preflight": preflight,
        "adapter_manifest": adapter_manifest,
        "adapter_sha256": adapter_manifest["adapter_sha256"],
        "train_metrics": train_metrics,
        "shifted_metrics": shifted_metrics,
        "unseen_metrics": unseen_metrics,
        "gate": gate,
        "passed": gate["passed"],
        "gate_passed": gate["passed"],
        "wall_s": round(time.monotonic() - t0, 2),
        "cuda_peak_bytes": int(torch.cuda.max_memory_allocated()) if torch.cuda.is_available() else None,
        "state": "done",
    }
    write_json_atomic(out_dir / "dry_run_report.json", report)
    write_json_atomic(
        out_dir / "status.json",
        {
            "state": "done",
            "mode": "dry_run_overfit",
            "passed": gate["passed"],
            "gate_passed": gate["passed"],
            "gate_failures": gate["failures"],
            "final_loss": final_loss,
            "train_metrics": train_metrics,
            "shifted_metrics": shifted_metrics,
            "unseen_metrics": unseen_metrics,
        },
    )
    print(f"DRY_RUN_GATE passed={gate['passed']} failures={gate['failures']}", flush=True)
    return report


def run_train_full(args: argparse.Namespace, pack_dir: Path, out_dir: Path) -> dict[str, Any]:
    import torch

    pinned_rev = require_pinned_revision(args.model, args.revision)
    args.revision = pinned_rev

    train_path = pack_dir / "train.jsonl"
    val_path = pack_dir / "val.jsonl"
    parity_path = pack_dir / "parity.jsonl"
    if not train_path.is_file():
        raise FileNotFoundError(f"train_full requires {train_path}")
    if not val_path.is_file():
        raise ValueError(f"train_full requires non-empty {val_path}")
    train_rows = load_jsonl(train_path)
    val_rows = load_jsonl(val_path)
    if not train_rows:
        raise ValueError(f"Empty training split: {train_path}")
    if not val_rows:
        raise ValueError(f"train_full requires non-empty validation split: {val_path}")
    parity_rows = load_jsonl(parity_path) if parity_path.is_file() else []
    if not args.allow_no_parity:
        if not parity_rows:
            raise ValueError(
                f"train_full requires non-empty {parity_path} (>= {MIN_PARITY_STRIPS} strips) "
                "(pass --allow-no-parity only in minimal unit tests)"
            )
        if len(parity_rows) < MIN_PARITY_STRIPS:
            raise ValueError(
                f"train_full requires parity.jsonl with >= {MIN_PARITY_STRIPS} strips, got {len(parity_rows)}"
            )

    # Upfront gate & split-hygiene enforcement (including row reconciliation) BEFORE loading model weights.
    split_manifest = validate_split_manifest(
        pack_dir,
        train_rows=train_rows,
        val_rows=val_rows,
        parity_rows=parity_rows if parity_rows else None,
    )
    preflight_patch = (
        int(args.patch_size)
        if getattr(args, "patch_size", None) is not None
        else default_patch_size_for_coord_mode(args.coord_mode)
    )
    gate_receipts = None
    if not args.skip_gate_check:
        gate_receipts = validate_gate_receipts(
            pack_dir,
            model_id=args.model,
            revision=args.revision,
            coord_mode=args.coord_mode,
            min_pixels=args.min_pixels,
            max_pixels=args.max_pixels,
            enable_thinking=args.enable_thinking,
            patch_size=preflight_patch,
        )

    # Upfront row preflight BEFORE loading model weights.
    row_preflight: dict[str, Any] = {
        "train": preflight_dataset_rows(
            train_rows,
            pack_dir,
            split_name="train",
            require_geometry=True,
            require_targets=True,
            require_gt=False,
            coord_mode=args.coord_mode,
            patch_size=preflight_patch,
            min_pixels=args.min_pixels,
            max_pixels=args.max_pixels,
        ),
        "val": preflight_dataset_rows(
            val_rows,
            pack_dir,
            split_name="val",
            require_geometry=True,
            require_targets=False,
            require_gt=True,
            coord_mode=args.coord_mode,
            patch_size=preflight_patch,
        ),
    }
    if row_preflight["val"]["total_gt_boxes"] < 1:
        raise ValueError("train_full requires val.jsonl to contain >= 1 positive gt_pdf_markers box")
    if parity_rows:
        row_preflight["parity"] = preflight_dataset_rows(
            parity_rows,
            pack_dir,
            split_name="parity",
            require_geometry=True,
            require_targets=False,
            require_gt=True,
            coord_mode=args.coord_mode,
            patch_size=preflight_patch,
        )
        if row_preflight["parity"]["total_gt_boxes"] < 1:
            raise ValueError("train_full requires parity.jsonl to contain >= 1 positive gt_pdf_markers box")

    epochs = int(args.epochs if args.epochs is not None else 3)
    grad_accum = int(args.grad_accum if args.grad_accum is not None else 8)
    print(
        f"=== train_full ({len(train_rows)} train, {len(val_rows)} val) epochs={epochs} "
        f"grad_accum={grad_accum} r={args.rank} alpha={args.lora_alpha} lr={args.lr} "
        f"scope={args.lora_scope} neg_weight={args.neg_weight} seed={args.seed} ===",
        flush=True,
    )

    model, processor, lora_summary = _setup_lora_model(
        args.model,
        revision=args.revision,
        min_pixels=args.min_pixels,
        max_pixels=args.max_pixels,
        lora_scope=args.lora_scope,
        rank=args.rank,
        lora_alpha=args.lora_alpha,
        lora_dropout=args.lora_dropout,
        seed=args.seed,
    )
    patch_size = detect_patch_size(model, processor)
    if gate_receipts is not None and int(patch_size) != int(preflight_patch):
        validate_gate_receipts(
            pack_dir,
            model_id=args.model,
            revision=args.revision,
            coord_mode=args.coord_mode,
            min_pixels=args.min_pixels,
            max_pixels=args.max_pixels,
            enable_thinking=args.enable_thinking,
            patch_size=int(patch_size),
        )
    preflight = run_preflight_checks(
        model,
        processor,
        train_rows,
        pack_dir,
        lora_scope=args.lora_scope,
        coord_mode=args.coord_mode,
        patch_size=patch_size,
        enable_thinking=args.enable_thinking,
    )
    preflight["lora_module_summary"] = lora_summary
    preflight["row_preflight"] = row_preflight
    preflight["split_verified"] = bool(split_manifest.get("split_verified"))
    preflight["gate_receipts_checked"] = not bool(args.skip_gate_check)
    write_json_atomic(out_dir / "preflight.json", preflight)

    trainable_params = [p for p in model.parameters() if p.requires_grad]
    opt = torch.optim.AdamW(trainable_params, lr=args.lr, weight_decay=args.weight_decay)
    steps_per_epoch = math.ceil(len(train_rows) / grad_accum)
    total_opt_steps = steps_per_epoch * epochs
    sched = torch.optim.lr_scheduler.LambdaLR(
        opt,
        lambda s: cosine_warmup_lr_multiplier(
            s, total_opt_steps, warmup_ratio=args.warmup_ratio, min_lr_ratio=args.min_lr_ratio
        ),
    )

    compute_dtype, use_fp16_scaler = select_compute_dtype(torch)
    compute_dtype_str = compute_dtype_name(compute_dtype)
    scaler = torch.amp.GradScaler("cuda", enabled=use_fp16_scaler)

    signature = {
        "model": args.model,
        "revision": args.revision,
        "coord_mode": args.coord_mode,
        "patch_size": int(patch_size),
        "compute_dtype": compute_dtype_str,
        "lora_scope": args.lora_scope,
        "rank": int(args.rank),
        "lora_alpha": int(args.lora_alpha),
        "lora_dropout": float(args.lora_dropout),
        "lr": float(args.lr),
        "weight_decay": float(args.weight_decay),
        "grad_accum": grad_accum,
        "warmup_ratio": float(args.warmup_ratio),
        "min_lr_ratio": float(args.min_lr_ratio),
        "neg_weight": float(args.neg_weight),
        "epochs": epochs,
        "seed": int(args.seed),
        "min_pixels": int(args.min_pixels),
        "max_pixels": int(args.max_pixels),
        "enable_thinking": bool(args.enable_thinking),
        "max_new_tokens": int(args.max_new_tokens),
        "input_id": args.input_id,
        "train_sha256": file_sha256(train_path),
        "val_sha256": file_sha256(val_path),
    }

    resume_path = out_dir / "resume.pt"
    start_epoch = 1
    start_row_idx = 0
    optimizer_steps = 0
    update_windows = 0
    overflow_skips = 0
    global_step = 0
    elapsed_prior = 0.0
    prior_peak = 0
    best_metrics: dict[str, Any] | None = None
    best_epoch: int | None = None
    epoch_history: list[dict[str, Any]] = []
    resumed_ep_raw_ce_sum = 0.0
    resumed_ep_loss_sum = 0.0
    resumed_ep_rows_seen = 0

    if args.resume and resume_path.is_file():
        cursor = load_resume(resume_path, model, opt, sched, signature, scaler=scaler)
        start_epoch = int(cursor["epoch"])
        start_row_idx = int(cursor["row_idx"])
        optimizer_steps = int(cursor.get("optimizer_steps", cursor.get("global_step", 0)))
        update_windows = int(cursor.get("update_windows", cursor.get("global_step", optimizer_steps)))
        overflow_skips = int(cursor.get("overflow_skips", 0))
        global_step = optimizer_steps
        elapsed_prior = float(cursor.get("elapsed_s", 0.0))
        prior_peak = int(cursor.get("prior_peak", 0))
        best_metrics = cursor.get("best_metrics")
        best_epoch = cursor.get("best_epoch")
        epoch_history = list(cursor.get("epoch_history", []))
        resumed_ep_raw_ce_sum = float(cursor.get("epoch_raw_ce_sum", 0.0))
        resumed_ep_loss_sum = float(cursor.get("epoch_loss_sum", 0.0))
        resumed_ep_rows_seen = int(cursor.get("epoch_rows_seen", 0))
        print(
            f"Resumed from {resume_path}: epoch={start_epoch} row_idx={start_row_idx} "
            f"optimizer_steps={optimizer_steps} update_windows={update_windows} overflow_skips={overflow_skips} "
            f"best_epoch={best_epoch} ep_seen={resumed_ep_rows_seen}",
            flush=True,
        )

    if args.resume and (out_dir / "train.json").is_file():
        existing = json.loads((out_dir / "train.json").read_text(encoding="utf-8"))
        if existing.get("state") == "done":
            print(f"train_full already completed ({out_dir / 'train.json'}); returning existing summary.", flush=True)
            return existing

    log_path = out_dir / "train-log.jsonl"
    slice_t0 = time.monotonic()
    max_slice_s = float(os.environ.get("W52_MAX_SLICE_SECONDS", "0") or 0.0)
    write_json_atomic(
        out_dir / "run_status.json",
        {
            "state": "RUNNING",
            "mode": "train_full",
            "start_epoch": start_epoch,
            "start_row_idx": start_row_idx,
            "epochs": epochs,
            "total_opt_steps": total_opt_steps,
            "data_sha256": signature.get("data_sha256"),
        },
    )
    t0 = time.monotonic() - elapsed_prior
    model.train()

    with log_path.open("a", encoding="utf-8") as log_fh:
        for ep in range(start_epoch, epochs + 1):
            order = list(range(len(train_rows)))
            random.Random(args.seed + ep - 1).shuffle(order)
            row_start = start_row_idx if ep == start_epoch else 0
            opt.zero_grad()
            win_raw_loss = 0.0
            win_w_loss = 0.0
            win_n = 0
            ep_raw_ce_sum = resumed_ep_raw_ce_sum if ep == start_epoch else 0.0
            ep_loss_sum = resumed_ep_loss_sum if ep == start_epoch else 0.0
            ep_rows_seen = resumed_ep_rows_seen if ep == start_epoch else 0

            for k, row_idx in enumerate(order):
                if k < row_start:
                    continue
                enc = encode_training_example(
                    processor,
                    train_rows[row_idx],
                    pack_dir,
                    coord_mode=args.coord_mode,
                    patch_size=patch_size,
                    enable_thinking=args.enable_thinking,
                    row_index=row_idx,
                )
                inputs = {key: v.to(model.device) for key, v in enc["inputs"].items()}
                labels = enc["labels"].to(model.device)
                weight = example_loss_weight(enc["num_markers"], neg_weight=args.neg_weight)
                divisor = grad_accum_divisor(k, len(order), grad_accum)
                with torch.amp.autocast("cuda", dtype=torch.float16, enabled=use_fp16_scaler):
                    w_loss, raw_ce = compute_reply_loss(model, inputs, labels, weight=weight)
                scaler.scale(w_loss / divisor).backward()

                w_val = float(w_loss.detach().item())
                win_raw_loss += raw_ce
                win_w_loss += w_val
                win_n += 1
                ep_raw_ce_sum += raw_ce
                ep_loss_sum += w_val
                ep_rows_seen += 1

                if (k + 1) % grad_accum == 0 or (k + 1) == len(order):
                    step_info = run_amp_optimizer_step(
                        opt,
                        sched,
                        scaler,
                        trainable_params,
                        use_fp16_scaler=use_fp16_scaler,
                        max_grad_norm=1.0,
                    )
                    update_windows += 1
                    if step_info["step_skipped"]:
                        overflow_skips += 1
                    else:
                        optimizer_steps += 1
                    global_step = optimizer_steps

                    if update_windows % 10 == 0 or update_windows == total_opt_steps or (k + 1) == len(order):
                        rec = {
                            "epoch": ep,
                            "step": optimizer_steps,
                            "optimizer_steps": optimizer_steps,
                            "update_windows": update_windows,
                            "overflow_skips": overflow_skips,
                            "of": total_opt_steps,
                            "row": k + 1,
                            "rows_in_epoch": len(order),
                            "loss": round(win_raw_loss / max(1, win_n), 5),
                            "weighted_loss": round(win_w_loss / max(1, win_n), 5),
                            "lr": float(sched.get_last_lr()[0]),
                            "elapsed_s": round(time.monotonic() - t0, 1),
                        }
                        if use_fp16_scaler:
                            rec["grad_scale"] = step_info["scale_after"]
                        log_fh.write(json.dumps(rec) + "\n")
                        log_fh.flush()
                        print(json.dumps(rec), flush=True)
                        win_raw_loss, win_w_loss, win_n = 0.0, 0.0, 0

                    slice_expired = max_slice_s > 0.0 and (time.monotonic() - slice_t0) >= max_slice_s
                    periodic_save = args.save_every > 0 and update_windows % args.save_every == 0
                    if args.resume and (k + 1) < len(order) and (periodic_save or slice_expired):
                        peak = max(prior_peak, int(torch.cuda.max_memory_allocated()) if torch.cuda.is_available() else 0)
                        save_resume(
                            resume_path,
                            model,
                            opt,
                            sched,
                            {
                                "epoch": ep,
                                "row_idx": k + 1,
                                "global_step": global_step,
                                "optimizer_steps": optimizer_steps,
                                "update_windows": update_windows,
                                "overflow_skips": overflow_skips,
                                "elapsed_s": round(time.monotonic() - t0, 2),
                                "prior_peak": peak,
                                "best_metrics": best_metrics,
                                "best_epoch": best_epoch,
                                "epoch_history": epoch_history,
                                "epoch_raw_ce_sum": ep_raw_ce_sum,
                                "epoch_loss_sum": ep_loss_sum,
                                "epoch_rows_seen": ep_rows_seen,
                            },
                            signature,
                            scaler=scaler,
                        )
                        if slice_expired:
                            pause_meta = {
                                "state": "PAUSED_SLICE",
                                "mode": "train_full",
                                "epoch": ep,
                                "row_idx": k + 1,
                                "optimizer_steps": optimizer_steps,
                                "update_windows": update_windows,
                                "overflow_skips": overflow_skips,
                                "best_epoch": best_epoch,
                                "best_metrics": best_metrics,
                                "wall_s": round(time.monotonic() - t0, 2),
                                "slice_wall_s": round(time.monotonic() - slice_t0, 2),
                            }
                            write_json_atomic(out_dir / "status.json", pause_meta)
                            write_json_atomic(out_dir / "run_status.json", pause_meta)
                            print(
                                f"SLICE_PAUSED epoch={ep} row_idx={k + 1}/{len(order)} "
                                f"opt_steps={optimizer_steps} windows={update_windows} "
                                f"slice_s={pause_meta['slice_wall_s']}",
                                flush=True,
                            )
                            return pause_meta

            val_receipts, val_metrics = eval_split(
                model,
                processor,
                val_rows,
                pack_dir,
                model_id=args.model,
                revision=args.revision,
                coord_mode=args.coord_mode,
                min_pixels=args.min_pixels,
                max_pixels=args.max_pixels,
                max_new_tokens=args.max_new_tokens,
                patch_size=patch_size,
                enable_thinking=args.enable_thinking,
                model_key=f"epoch_{ep}",
                split_name=f"val:ep{ep}",
            )
            write_json_atomic(
                out_dir / f"val_epoch_{ep}_receipts.json",
                {"epoch": ep, "metrics": val_metrics, "receipts": val_receipts},
            )
            # Save real per-epoch PEFT adapter directory (`epoch_k/`) so any epoch can be recovered offline.
            ep_adapter_dir = out_dir / f"epoch_{ep}"
            ep_adapter_dir.mkdir(parents=True, exist_ok=True)
            model.save_pretrained(str(ep_adapter_dir))
            processor.save_pretrained(str(ep_adapter_dir))
            write_adapter_manifest(
                ep_adapter_dir,
                model_id=args.model,
                revision=args.revision,
                coord_mode=args.coord_mode,
                patch_size=patch_size,
                min_pixels=args.min_pixels,
                max_pixels=args.max_pixels,
                enable_thinking=args.enable_thinking,
                lora_scope=args.lora_scope,
            )
            write_json_atomic(ep_adapter_dir / "epoch_metrics.json", {"epoch": ep, "metrics": val_metrics})
            improved = False
            if is_better_checkpoint(val_metrics, best_metrics):
                improved = True
                best_metrics = val_metrics
                best_epoch = ep
                best_dir = out_dir / "best_adapter"
                best_dir.mkdir(parents=True, exist_ok=True)
                model.save_pretrained(str(best_dir))
                processor.save_pretrained(str(best_dir))
                write_adapter_manifest(
                    best_dir,
                    model_id=args.model,
                    revision=args.revision,
                    coord_mode=args.coord_mode,
                    patch_size=patch_size,
                    min_pixels=args.min_pixels,
                    max_pixels=args.max_pixels,
                    enable_thinking=args.enable_thinking,
                    lora_scope=args.lora_scope,
                )
                write_json_atomic(best_dir / "best_metrics.json", {"epoch": ep, "metrics": val_metrics})
                write_json_atomic(
                    out_dir / "val_best_receipts.json",
                    {"epoch": ep, "metrics": val_metrics, "receipts": val_receipts},
                )
                if parity_rows:
                    parity_receipts, parity_metrics = eval_split(
                        model,
                        processor,
                        parity_rows,
                        pack_dir,
                        model_id=args.model,
                        revision=args.revision,
                        coord_mode=args.coord_mode,
                        min_pixels=args.min_pixels,
                        max_pixels=args.max_pixels,
                        max_new_tokens=args.max_new_tokens,
                        patch_size=patch_size,
                        enable_thinking=args.enable_thinking,
                        model_key=f"best_adapter_ep{ep}",
                        split_name=f"parity:ep{ep}",
                    )
                    write_json_atomic(
                        out_dir / "torch_parity_receipts.json",
                        {"epoch": ep, "metrics": parity_metrics, "receipts": parity_receipts},
                    )
                print(
                    f"  *** New best_adapter at epoch {ep}: center_f1={val_metrics['center_f1']:.4f} "
                    f"fp={val_metrics['fp']} med_err={val_metrics['median_center_err_pt']} pt ***",
                    flush=True,
                )

            ep_rec = {
                "epoch": ep,
                "train_loss": round(ep_raw_ce_sum / max(1, ep_rows_seen), 5),
                "train_weighted_loss": round(ep_loss_sum / max(1, ep_rows_seen), 5),
                "train_rows_seen": ep_rows_seen,
                "val_metrics": val_metrics,
                "improved_best": improved,
                "elapsed_s": round(time.monotonic() - t0, 1),
            }
            epoch_history.append(ep_rec)

            if args.resume:
                peak = max(prior_peak, int(torch.cuda.max_memory_allocated()) if torch.cuda.is_available() else 0)
                save_resume(
                    resume_path,
                    model,
                    opt,
                    sched,
                    {
                        "epoch": ep + 1,
                        "row_idx": 0,
                        "global_step": global_step,
                        "optimizer_steps": optimizer_steps,
                        "update_windows": update_windows,
                        "overflow_skips": overflow_skips,
                        "elapsed_s": round(time.monotonic() - t0, 2),
                        "prior_peak": peak,
                        "best_metrics": best_metrics,
                        "best_epoch": best_epoch,
                        "epoch_history": epoch_history,
                        "epoch_raw_ce_sum": 0.0,
                        "epoch_loss_sum": 0.0,
                        "epoch_rows_seen": 0,
                    },
                    signature,
                    scaler=scaler,
                )
                if ep < epochs and max_slice_s > 0.0 and (time.monotonic() - slice_t0) >= max_slice_s:
                    pause_meta = {
                        "state": "PAUSED_SLICE",
                        "mode": "train_full",
                        "epoch": ep + 1,
                        "row_idx": 0,
                        "optimizer_steps": optimizer_steps,
                        "update_windows": update_windows,
                        "overflow_skips": overflow_skips,
                        "best_epoch": best_epoch,
                        "best_metrics": best_metrics,
                        "wall_s": round(time.monotonic() - t0, 2),
                        "slice_wall_s": round(time.monotonic() - slice_t0, 2),
                    }
                    write_json_atomic(out_dir / "status.json", pause_meta)
                    write_json_atomic(out_dir / "run_status.json", pause_meta)
                    print(
                        f"SLICE_PAUSED epoch={ep + 1} row_idx=0/{len(order)} "
                        f"opt_steps={optimizer_steps} windows={update_windows} "
                        f"slice_s={pause_meta['slice_wall_s']}",
                        flush=True,
                    )
                    return pause_meta

    final_dir = out_dir / "final_adapter"
    final_dir.mkdir(parents=True, exist_ok=True)
    model.save_pretrained(str(final_dir))
    processor.save_pretrained(str(final_dir))
    write_adapter_manifest(
        final_dir,
        model_id=args.model,
        revision=args.revision,
        coord_mode=args.coord_mode,
        patch_size=patch_size,
        min_pixels=args.min_pixels,
        max_pixels=args.max_pixels,
        enable_thinking=args.enable_thinking,
        lora_scope=args.lora_scope,
    )

    best_dir = out_dir / "best_adapter"
    if best_epoch is None or not (best_dir / "adapter_config.json").is_file():
        raise RuntimeError(
            "No validation evaluation selected a best_adapter; refusing to fall back to unvalidated final weights"
        )

    adapter_files = ("adapter_config.json", "adapter_model.safetensors")
    best_digests = {
        name: file_sha256(best_dir / name) for name in adapter_files if (best_dir / name).is_file()
    }
    peak_bytes = max(prior_peak, int(torch.cuda.max_memory_allocated()) if torch.cuda.is_available() else 0)

    train_meta = {
        "mode": "train_full",
        "model": args.model,
        "revision": args.revision,
        "coord_mode": args.coord_mode,
        "patch_size": int(patch_size),
        "lora_scope": args.lora_scope,
        "rank": int(args.rank),
        "lora_alpha": int(args.lora_alpha),
        "lora_dropout": float(args.lora_dropout),
        "lr": float(args.lr),
        "weight_decay": float(args.weight_decay),
        "grad_accum": grad_accum,
        "warmup_ratio": float(args.warmup_ratio),
        "min_lr_ratio": float(args.min_lr_ratio),
        "neg_weight": float(args.neg_weight),
        "epochs": epochs,
        "seed": int(args.seed),
        "min_pixels": int(args.min_pixels),
        "max_pixels": int(args.max_pixels),
        "enable_thinking": bool(args.enable_thinking),
        "max_new_tokens": int(args.max_new_tokens),
        "train_rows": len(train_rows),
        "val_rows": len(val_rows),
        "compute_dtype": compute_dtype_str,
        "steps": optimizer_steps,
        "optimizer_steps": optimizer_steps,
        "update_windows": update_windows,
        "overflow_skips": overflow_skips,
        "best_epoch": best_epoch,
        "best_metrics": best_metrics,
        "epoch_history": epoch_history,
        "input_id": args.input_id,
        "gate_receipts_checked": gate_receipts is not None,
        "best_adapter_sha256": best_digests,
        "cuda_peak_bytes": peak_bytes if torch.cuda.is_available() else None,
        "wall_s": round(time.monotonic() - t0, 2),
        "state": "done",
    }
    write_json_atomic(out_dir / "train.json", train_meta)
    write_json_atomic(
        out_dir / "run_status.json",
        {
            "state": "COMPLETED",
            "mode": "train_full",
            "best_epoch": best_epoch,
            "best_metrics": best_metrics,
            "optimizer_steps": optimizer_steps,
            "update_windows": update_windows,
            "wall_s": train_meta["wall_s"],
        },
    )
    write_json_atomic(
        out_dir / "status.json",
        {
            "state": "done",
            "mode": "train_full",
            "best_epoch": best_epoch,
            "best_metrics": best_metrics,
            "compute_dtype": compute_dtype_str,
            "steps": optimizer_steps,
            "optimizer_steps": optimizer_steps,
            "update_windows": update_windows,
            "overflow_skips": overflow_skips,
            "wall_s": train_meta["wall_s"],
        },
    )
    return train_meta


def build_arg_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pack", required=True, help="Pack directory containing JSONL splits and images")
    ap.add_argument("--out", required=True, help="Output directory for adapters, receipts, and reports")
    ap.add_argument(
        "--mode",
        required=True,
        choices=("zero_shot_probe", "dry_run_overfit", "train_full"),
        help="Execution mode",
    )
    ap.add_argument("--model", default=DEFAULT_MODEL_ID, help="Hugging Face model ID")
    ap.add_argument("--revision", default=DEFAULT_REVISION, help="Pinned Hugging Face commit SHA")
    ap.add_argument("--coord-mode", default="qwen25_abs", choices=VALID_COORD_MODES)
    ap.add_argument("--patch-size", type=int, default=None, help="Vision patch size override (default: 14 qwen25_abs, 16 qwen3_norm1000)")
    ap.add_argument("--lora-scope", default="llm_only", choices=sorted(LORA_SCOPE_PATTERNS))
    ap.add_argument("--epochs", type=int, default=None, help="Epochs (default: 20 dry_run_overfit, 3 train_full)")
    ap.add_argument("--rank", type=int, default=32)
    ap.add_argument("--lora-alpha", type=int, default=64)
    ap.add_argument("--lora-dropout", type=float, default=0.05)
    ap.add_argument("--lr", type=float, default=1e-4)
    ap.add_argument("--weight-decay", type=float, default=0.01)
    ap.add_argument("--grad-accum", type=int, default=None, help="Grad accum steps (default: 4 dry_run, 8 train_full)")
    ap.add_argument("--warmup-ratio", type=float, default=0.08)
    ap.add_argument("--min-lr-ratio", type=float, default=0.1)
    ap.add_argument("--neg-weight", type=float, default=0.35, help="Loss weight for empty [] strips")
    ap.add_argument("--min-pixels", type=int, default=DEFAULT_MIN_PIXELS)
    ap.add_argument("--max-pixels", type=int, default=DEFAULT_MAX_PIXELS)
    ap.add_argument("--max-new-tokens", type=int, default=512)
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--resume", action="store_true", help="Persist and resume from out/resume.pt")
    ap.add_argument("--save-every", type=int, default=25, help="Save resume.pt every N optimizer steps")
    ap.add_argument("--input-id", default=None, help="Verified freeze.json SHA-256 digest")
    ap.add_argument("--probe-models", default=None, help="Override path to probe_models.json")
    ap.add_argument("--probe-jsonl", default=None, help="Override path to probe.jsonl")
    ap.add_argument("--enable-thinking", action="store_true", help="Enable model thinking tokens (default: off)")
    ap.add_argument(
        "--allow-no-shifted",
        action="store_true",
        help="Allow missing dry_run_shifted.jsonl (minimal offline unit tests only)",
    )
    ap.add_argument(
        "--allow-no-unseen",
        action="store_true",
        help="Allow missing dry_run_unseen.jsonl (minimal offline unit tests only)",
    )
    ap.add_argument(
        "--allow-no-parity",
        action="store_true",
        help="Allow missing parity.jsonl in train_full (minimal offline unit tests only)",
    )
    ap.add_argument(
        "--skip-gate-check",
        action="store_true",
        help="Bypass gate_receipts.json check in train_full (offline unit tests only; never passed by Colab runner)",
    )
    return ap


def main(argv: list[str] | None = None) -> int:
    args = build_arg_parser().parse_args(argv)
    pack_dir = Path(args.pack)
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)

    if args.mode == "zero_shot_probe":
        run_zero_shot_probe(args, pack_dir, out_dir)
        return 0
    if args.mode == "dry_run_overfit":
        report = run_dry_run_overfit(args, pack_dir, out_dir)
        return 0 if report.get("passed") is True else 1
    if args.mode == "train_full":
        run_train_full(args, pack_dir, out_dir)
        return 0
    raise ValueError(f"Unsupported mode: {args.mode}")


if __name__ == "__main__":
    raise SystemExit(main())
