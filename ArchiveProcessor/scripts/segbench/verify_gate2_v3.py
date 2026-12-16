#!/usr/bin/env python3
"""Independent Gate-2 v3 dry-run validator (`gate2_v3_spec.json`).

Validates dry-run training and bidirectional crop-shift equivariance receipts strictly against
`gate2_v3_spec.json`, completely independent of `note_link_vlm_v2_train.py`'s exit status.
"""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
import sys
from typing import Any

DEFAULT_SPEC_PATH = Path(__file__).resolve().parent / "gate2_v3_spec.json"


def load_spec(spec_path: Path = DEFAULT_SPEC_PATH) -> dict[str, Any]:
    if not spec_path.is_file():
        raise FileNotFoundError(f"Gate-2 v3 spec missing: {spec_path}")
    return json.loads(spec_path.read_text(encoding="utf-8"))


def _number(value: Any) -> float | None:
    """A finite real number, or None. NaN, infinities, booleans and strings never satisfy a bar."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    number = float(value)
    return number if math.isfinite(number) else None


def verify_gate2_v3(
    receipt: dict[str, Any],
    *,
    spec: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Verify a Gate-2 v3 dry-run receipt against `gate2_v3_spec.json`.

    Never trusts `receipt.get("passed")` or trainer exit status; recomputes every gate from raw
    counters and per-direction shift metrics.
    """
    cfg = spec if spec is not None else load_spec()
    failures: list[str] = []

    row_count = receipt.get("row_count")
    if _number(row_count) is None or row_count != cfg["exact_row_count"]:
        failures.append(f"row_count={row_count} != exact_row_count={cfg['exact_row_count']}")

    hn_count = receipt.get("hard_negative_count")
    if _number(hn_count) is None or not (hn_count >= int(cfg["min_hard_negatives"])):
        failures.append(f"hard_negative_count={hn_count} < min_hard_negatives={cfg['min_hard_negatives']}")

    fn_hn_count = receipt.get("footnote_block_hard_negative_count")
    if _number(fn_hn_count) is None or not (fn_hn_count >= int(cfg["min_footnote_block_hard_negatives"])):
        failures.append(
            f"footnote_block_hard_negative_count={fn_hn_count} < "
            f"min_footnote_block_hard_negatives={cfg['min_footnote_block_hard_negatives']}"
        )

    final_loss = receipt.get("final_loss")
    if _number(final_loss) is None or not (final_loss < float(cfg["max_final_loss"])):
        failures.append(f"final_loss={final_loss} >= max_final_loss={cfg['max_final_loss']}")

    valid_schema = receipt.get("valid_schema_rate")
    if _number(valid_schema) is None or not (valid_schema >= float(cfg["min_valid_schema_rate"])):
        failures.append(f"valid_schema_rate={valid_schema} < {cfg['min_valid_schema_rate']}")

    label_recall = receipt.get("label_recall")
    if _number(label_recall) is None or not (label_recall >= float(cfg["min_label_recall"])):
        failures.append(f"label_recall={label_recall} < {cfg['min_label_recall']}")

    center_recall = receipt.get("center_recall")
    if _number(center_recall) is None or not (center_recall >= float(cfg["min_center_recall"])):
        failures.append(f"center_recall={center_recall} < {cfg['min_center_recall']}")

    hn_fps = receipt.get("hard_negative_fps")
    if _number(hn_fps) is None or not (hn_fps <= int(cfg["max_hard_negative_fps"])):
        failures.append(f"hard_negative_fps={hn_fps} > max_hard_negative_fps={cfg['max_hard_negative_fps']}")

    se_cfg = cfg["shift_equivariance"]
    se = receipt.get("shift_equivariance")
    if not isinstance(se, dict):
        failures.append("missing shift_equivariance dict in receipt")
    else:
        dx_lo, dx_hi = se_cfg["dx_px_abs_range"]
        dy_lo, dy_hi = se_cfg["dy_px_abs_range"]
        min_dir_recall = float(se_cfg["min_per_direction_recall"])
        max_nocopy = float(se_cfg["max_no_copy_parent_baseline_rate"])

        for direction in se_cfg["required_directions"]:
            d_rec = se.get(direction)
            if not isinstance(d_rec, dict):
                failures.append(f"shift_equivariance missing required direction {direction!r}")
                continue
            dx = d_rec.get("dx_px")
            dy = d_rec.get("dy_px")
            if _number(dx) is None or not (dx_lo <= abs(dx) <= dx_hi):
                failures.append(f"shift_equivariance.{direction}.dx_px={dx} outside abs range [{dx_lo}, {dx_hi}]")
            if _number(dy) is None or not (dy_lo <= abs(dy) <= dy_hi):
                failures.append(f"shift_equivariance.{direction}.dy_px={dy} outside abs range [{dy_lo}, {dy_hi}]")
            if direction == "positive" and _number(dx) is not None and dx <= 0:
                failures.append(f"shift_equivariance.positive.dx_px={dx} must be > 0")
            if direction == "negative" and _number(dx) is not None and dx >= 0:
                failures.append(f"shift_equivariance.negative.dx_px={dx} must be < 0")
            rec = d_rec.get("recall")
            if _number(rec) is None or not (rec >= min_dir_recall):
                failures.append(
                    f"shift_equivariance.{direction}.recall={rec} < min_per_direction_recall={min_dir_recall}"
                )
            nocopy = d_rec.get("no_copy_parent_baseline_rate")
            if _number(nocopy) is None or not (nocopy <= max_nocopy):
                failures.append(
                    f"shift_equivariance.{direction}.no_copy_parent_baseline_rate={nocopy} > {max_nocopy}"
                )

    return {
        "spec_version": cfg["spec_version"],
        "passed": len(failures) == 0,
        "failure_count": len(failures),
        "failures": failures,
    }


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Verify a Gate-2 v3 dry-run receipt against gate2_v3_spec.json.")
    ap.add_argument("receipt", type=Path, help="Path to Gate-2 dry-run receipt JSON")
    ap.add_argument("--spec", type=Path, default=DEFAULT_SPEC_PATH, help="Path to gate2_v3_spec.json")
    args = ap.parse_args(argv)

    spec = load_spec(args.spec)
    receipt = json.loads(args.receipt.read_text(encoding="utf-8"))
    result = verify_gate2_v3(receipt, spec=spec)
    print(json.dumps(result, indent=2))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
