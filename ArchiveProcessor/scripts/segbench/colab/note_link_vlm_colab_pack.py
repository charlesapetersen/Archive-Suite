#!/usr/bin/env python3
"""Stage the W49.note-link-tuning-pilot Colab pack from W49.note-link-train-expand + 81-page validation split."""
from __future__ import annotations

import json
import shutil
from pathlib import Path

HERE = Path(__file__).resolve().parent
EXPAND_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-train-expand"
VLM_PILOT_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.note-link-vlm-pilot"
BASE_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/W49.proc-note-links-whole-books"
PACK_ROOT = Path.home() / "Library/Application Support/Archive Suite/ArchiveSuite-Colab/packs/note-link-vlm-pilot"


def main():
    if PACK_ROOT.exists():
        shutil.rmtree(PACK_ROOT)
    img_dir = PACK_ROOT / "images"
    img_dir.mkdir(parents=True)

    def stage_jsonl(src_jsonl: Path, dst_jsonl: Path) -> int:
        rows = [json.loads(ln) for ln in src_jsonl.read_text().splitlines() if ln.strip()]
        out_lines = []
        for r in rows:
            src_img = Path(r["image"])
            rel = f"images/{r['key']}_p{r['page_index']:04d}.jpg"
            dst_img = PACK_ROOT / rel
            if not dst_img.exists():
                shutil.copy2(src_img, dst_img)
            out_lines.append(json.dumps({
                "key": r["key"],
                "page_index": r["page_index"],
                "image_rel": rel,
                "markers": r["markers"],
            }))
        dst_jsonl.write_text("\n".join(out_lines) + "\n")
        return len(out_lines)

    n100 = stage_jsonl(EXPAND_CACHE / "train_100.jsonl", PACK_ROOT / "train_100.jsonl")
    n200 = stage_jsonl(EXPAND_CACHE / "train_200.jsonl", PACK_ROOT / "train_200.jsonl")

    # Stage 81-page validation split (5 whole works)
    freeze = json.loads((BASE_CACHE / "truth-freeze.json").read_text())
    val_lines = []
    for m in freeze["manifest"]:
        key = m["key"]
        for idx in m["sampled_pages"]:
            src_img = VLM_PILOT_CACHE / "pages" / key / f"p{idx:04d}.jpg"
            rel = f"images/val_{key}_p{idx:04d}.jpg"
            shutil.copy2(src_img, PACK_ROOT / rel)
            val_lines.append(json.dumps({"key": key, "page_index": idx, "image_rel": rel}))
    (PACK_ROOT / "val_81.jsonl").write_text("\n".join(val_lines) + "\n")

    shutil.copy2(HERE / "note_link_vlm_train.py", PACK_ROOT / "note_link_vlm_train.py")
    (PACK_ROOT / "colab-pack.json").write_text(json.dumps({
        "pack_type": "note-link-vlm",
        "model_id": "Qwen/Qwen2.5-VL-3B-Instruct",
        "epochs": 3,
        "train_100": n100,
        "train_200": n200,
        "val_pages": len(val_lines),
    }, indent=2) + "\n")
    size_mb = sum(p.stat().st_size for p in PACK_ROOT.rglob("*") if p.is_file()) / (1024 * 1024)
    print(f"Staged {PACK_ROOT} ({size_mb:.1f} MB): train_100={n100} train_200={n200} val={len(val_lines)}")


if __name__ == "__main__":
    main()
