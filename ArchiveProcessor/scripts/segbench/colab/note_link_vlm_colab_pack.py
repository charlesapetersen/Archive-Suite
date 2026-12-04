#!/usr/bin/env python3
"""Stage the W49.note-link-train-next (400-page + 2-up half-page crop) Colab pack.

For any wide 2-up facing-page spread (width > height * 1.12), splits into left (0..52%)
and right (48..100%) half-pages so each half gets full 1024x1024 VLM resolution.
"""
from __future__ import annotations

import json
import shutil
from pathlib import Path
from PIL import Image

HERE = Path(__file__).resolve().parent
EXPAND_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-train-expand"
VLM_PILOT_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-vlm-pilot"
BASE_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.proc-note-links-whole-books"
PACK_ROOT = Path.home() / "Library/Application Support/Archive Suite/ArchiveSuite-Colab/packs/note-link-vlm-400"


def remap_markers_for_crop(markers: list[dict], x_lo: float, x_hi: float) -> list[dict]:
    """Keep markers whose horizontal center lies inside [x_lo, x_hi] and remap x into [0, 1000]."""
    span = x_hi - x_lo
    out = []
    for m in markers:
        y0, x0, y1, x1 = m["box_2d"]
        cx = (x0 + x1) / 2000.0
        if not (x_lo <= cx <= x_hi):
            continue
        nx0 = max(0, min(1000, int(round(((x0 / 1000.0) - x_lo) / span * 1000))))
        nx1 = max(0, min(1000, int(round(((x1 / 1000.0) - x_lo) / span * 1000))))
        if nx1 <= nx0:
            continue
        out.append({"label": m["label"], "box_2d": [y0, nx0, y1, nx1]})
    return out


def stage_image_and_crops(src_img: Path, stem: str, img_dir: Path, markers: list[dict] | None):
    im = Image.open(src_img).convert("RGB")
    w, h = im.size
    if w > h * 1.12:
        # 2-up spread: split into left (0..0.52) and right (0.48..1.0)
        crops = [("L", 0.0, 0.52), ("R", 0.48, 1.0)]
        rows = []
        for side, x_lo, x_hi in crops:
            rel = f"images/{stem}_{side}.jpg"
            crop_im = im.crop((int(w * x_lo), 0, int(w * x_hi), h))
            crop_im.save(PACK_ROOT / rel, quality=88)
            row = {"image_rel": rel, "crop_x_lo": x_lo, "crop_x_hi": x_hi}
            if markers is not None:
                row["markers"] = remap_markers_for_crop(markers, x_lo, x_hi)
            rows.append(row)
        return rows
    else:
        rel = f"images/{stem}.jpg"
        shutil.copy2(src_img, PACK_ROOT / rel)
        row = {"image_rel": rel, "crop_x_lo": 0.0, "crop_x_hi": 1.0}
        if markers is not None:
            row["markers"] = markers
        return [row]


def main():
    if PACK_ROOT.exists():
        shutil.rmtree(PACK_ROOT)
    img_dir = PACK_ROOT / "images"
    img_dir.mkdir(parents=True)

    train_src = EXPAND_CACHE / "train_400.jsonl"
    raw_train = [json.loads(ln) for ln in train_src.read_text().splitlines() if ln.strip()]
    train_out = []
    for r in raw_train:
        stem = f"{r['key']}_p{r['page_index']:04d}"
        for crop_row in stage_image_and_crops(Path(r["image"]), stem, img_dir, r["markers"]):
            crop_row["key"] = r["key"]
            crop_row["page_index"] = r["page_index"]
            train_out.append(crop_row)
    (PACK_ROOT / "train_400.jsonl").write_text("\n".join(json.dumps(x) for x in train_out) + "\n")

    # Stage 81-page validation split (with 2-up half-page crops for B78DWR9G!)
    freeze = json.loads((BASE_CACHE / "truth-freeze.json").read_text())
    val_out = []
    for m in freeze["manifest"]:
        key = m["key"]
        for idx in m["sampled_pages"]:
            src_img = VLM_PILOT_CACHE / "pages" / key / f"p{idx:04d}.jpg"
            stem = f"val_{key}_p{idx:04d}"
            for crop_row in stage_image_and_crops(src_img, stem, img_dir, None):
                crop_row["key"] = key
                crop_row["page_index"] = idx
                val_out.append(crop_row)
    (PACK_ROOT / "val_81.jsonl").write_text("\n".join(json.dumps(x) for x in val_out) + "\n")

    shutil.copy2(HERE / "note_link_vlm_train.py", PACK_ROOT / "note_link_vlm_train.py")
    (PACK_ROOT / "colab-pack.json").write_text(json.dumps({
        "pack_type": "note-link-vlm",
        "mode": "lora_400",
        "model_id": "Qwen/Qwen2.5-VL-3B-Instruct",
        "epochs": 3,
        "train_examples": len(train_out),
        "val_crops": len(val_out),
    }, indent=2) + "\n")
    size_mb = sum(p.stat().st_size for p in PACK_ROOT.rglob("*") if p.is_file()) / (1024 * 1024)
    print(f"Staged {PACK_ROOT} ({size_mb:.1f} MB): train_examples={len(train_out)} val_crops={len(val_out)}")


if __name__ == "__main__":
    main()
