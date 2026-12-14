"""Priority 1B task, pixel geometry, and metrics shared by training and replay."""
from __future__ import annotations

import hashlib
import json
import re
from pathlib import Path

import note_link_vlm_common as common

TASK = "note_def_first_line_v1"
BODY_TASK = "body_marker_v3"
COORD_MODE = "qwen3_norm1000"
MODEL = "Qwen/Qwen3-VL-4B-Instruct"
REVISION = "ebb281ec70b05090aa6165b016eac8ec08e71b17"
PATCH_SIZE = 16
MIN_PIXELS = common.V2_MIN_PIXELS
MAX_PIXELS = common.V2_MAX_PIXELS
PROMPT = (
    "Find each printed footnote or endnote definition that starts in this image. "
    "Box the leading note number or symbol and the first two to four opening words on that same "
    "line, including raised labels. A definition may start anywhere in the image. "
    "Ignore continuation lines, headings, body-text superscripts, page numbers and table entries. "
    'Return only a JSON array like [{"label":"26","bbox_2d":[x0,y0,x1,y1]}], '
    "using integer top-left x,y coordinates normalized to 0–1000 across the entire image. "
    "Keep separate starts even if their numbers repeat. Return [] if there are none."
)
PROMPTS = {TASK: PROMPT, BODY_TASK: common.build_prompt(COORD_MODE)}
PROMPT_HASHES = {task: hashlib.sha256(s.encode()).hexdigest() for task, s in PROMPTS.items()}


def sha256(path: Path) -> str:
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def load_rows(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.read_text().splitlines()]


def rgb_sha256(image) -> str:
    # Match the reserved pixel fingerprint export.
    h = hashlib.sha256()
    rgb = image.convert("RGB")
    h.update(f"{rgb.width}x{rgb.height}:RGB:".encode("ascii"))
    h.update(rgb.tobytes())
    return h.hexdigest()


def normalized_targets(targets: list[dict], size: tuple[int, int]) -> list[dict]:
    width, height = size
    normalized = []
    for item in targets:
        label = item["label"]
        if not re.fullmatch(r"[1-9][0-9]{0,2}|[*†‡§]", label):
            raise ValueError("unsupported definition label")
        box = item["box"]
        if len(box) != 4 or any(type(n) is not int for n in box):
            raise ValueError("expected an integer crop-pixel box")
        x0, y0, x1, y1 = box
        if not (0 <= x0 < x1 <= width and 0 <= y0 < y1 <= height):
            raise ValueError("definition outside crop")
        x0, y0, x1, y1 = [round(1000 * n / d) for n, d in zip(box, (width, height) * 2)]
        if x0 >= x1 or y0 >= y1:
            raise ValueError("box degenerates in normalized coordinates")
        normalized.append({"label": label, "bbox_2d": [x0, y0, x1, y1]})
    if len({tuple(item["bbox_2d"]) for item in normalized}) != len(normalized):
        raise ValueError("duplicate definition geometry")
    return sorted(normalized, key=lambda item: (item["bbox_2d"][1], item["bbox_2d"][0], item["label"]))


def parse(raw: str, image, *, capped: bool = False) -> tuple[list[dict], str]:
    boxes, status, _ = common.parse_vlm_markers(
        raw, coord_mode=COORD_MODE, proc_size=image.size, capped=capped,
    )
    if status != "accepted":
        return boxes, status
    # A definition box includes words, with ink in both its leading and trailing portions.
    # The body task uses the independent glyph validator and must not use this check.
    for item in boxes:
        x0, y0, x1, y1 = pixel_box(item, image.size)
        if x1 - x0 < 1.25 * (y1 - y0) or (x1 - x0) < 8 or (y1 - y0) < 3:
            return [], "line_geometry"
        crop = image.crop((round(x0), round(y0), round(x1), round(y1))).convert("L")
        middle = crop.width // 2
        for lo, hi in ((0, middle), (middle, crop.width)):
            hist = crop.crop((lo, 0, hi, crop.height)).histogram()
            if sum(hist[:160]) < max(2, sum(hist) * 0.01):
                return [], "line_ink"
    return boxes, status


def pixel_box(item: dict, size: tuple[int, int]) -> list[float]:
    return [n * d / 1000 for n, d in zip(item["bbox_2d"], size * 2)]


def iou(a: list[int], b: list[int]) -> float:
    x0, y0 = max(a[0], b[0]), max(a[1], b[1])
    x1, y1 = min(a[2], b[2]), min(a[3], b[3])
    inter = max(0, x1 - x0) * max(0, y1 - y0)
    return inter / ((a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter)


def match_lines(expected: list[dict], predicted: list[dict]) -> dict[int, int]:
    """One-to-one geometry match. Score the label after assigning the line."""
    candidates = sorted(
        ((iou(a["bbox_2d"], b["bbox_2d"]), i, j)
         for i, a in enumerate(expected) for j, b in enumerate(predicted)),
        reverse=True,
    )
    matched, used = {}, set()
    for overlap, i, j in candidates:
        if overlap >= 0.5 and i not in matched and j not in used:
            matched[i] = j
            used.add(j)
    return matched


def metrics(receipts: list[dict]) -> dict:
    n_targets = n_preds = correct = wrong = negatives = false_positives = invalid = 0
    for row in receipts:
        expected, predicted = row["expected"], row["predicted"]
        matched = match_lines(expected, predicted)
        n_targets += len(expected)
        n_preds += len(predicted)
        negatives += not expected
        # Invalid output on an HN must not make the precision gate pass by abstention.
        bad = row["status"] not in {"accepted", "none"}
        invalid += bad
        false_positives += not expected and (bool(predicted) or bad)
        for i, j in matched.items():
            if expected[i]["label"] == predicted[j]["label"]:
                correct += 1
            else:
                wrong += 1
    return {
        "crops": len(receipts), "targets": n_targets, "predictions": n_preds,
        "correct": correct, "wrong_relabels": wrong, "unmatched_predictions": n_preds - correct - wrong,
        "negatives": negatives, "negative_false_positives": false_positives, "invalid": invalid,
        "recall": correct / n_targets if n_targets else None,
        "wrong_relabel_rate": wrong / n_preds if n_preds else None,
        "negative_fp_rate": false_positives / negatives if negatives else None,
    }
