#!/usr/bin/env python3
"""Freeze 21 Ukrainian archival document pages (1919–1935, ЦДАВО) from RUKOPYS v3.0 test split.

Pulls untouched human-verified region transcriptions and JPEG scans from the official RUKOPYS v3.0
test split (`UkrainianCatholicUniversity/rukopys`, CC BY 4.0, re-annotated 2026-11-21).
Selection rule (fixed, non-text): keep every `source == "archive"` page in `test/metadata.jsonl`
that has no illegible region / `[illegible]` token, no `table`/`formula`/`graph` region, no
strikethrough (`~~`) marker, no empty text region, >= 8 non-empty text lines, and >= 250 chars.
All 21 qualifying pages are frozen (10 pure handwritten, 9 mixed printed+handwritten, 2 archival
print/typescript).
"""
import argparse
import hashlib
from pathlib import Path
import shutil
import unicodedata

from PIL import Image

import common as corpus

HF_REPO = "UkrainianCatholicUniversity/rukopys"
HF_WEB = f"https://huggingface.co/datasets/{HF_REPO}"
HF_RESOLVE = f"{HF_WEB}/resolve/main/test"
HF_META_URL = f"{HF_WEB}/raw/main/test/metadata.jsonl"
SOURCE = "rukopys-v3-tsdavo-ukrainian"
STRATUM = "N60"
TEXT_TYPES = ("handwritten", "printed", "annotation")
SKIP_TYPES = ("table", "formula", "graph")
MIN_LINES = 8
MIN_CHARS = 250

LICENCE = (
    "RUKOPYS v3.0 (Ukrainian Catholic University: Dmytro Voitekh, Volodymyr Zmiivskyi, "
    "Oleksii Molchanovskyi, Roman Kyslyi, Mariana Romanyshyn; "
    "UkrainianCatholicUniversity/rukopys): Creative Commons Attribution 4.0 International (CC BY 4.0)."
)
CONVENTION = (
    "Full single-page scan of a 1919–1935 Ukrainian archival document from the Central State Archive "
    "of Supreme Bodies of Power and Government of Ukraine (ЦДАВО; including Ukrainian émigré "
    "correspondence and institutional notices from Prague and Berlin). Read all text regions "
    "(`handwritten`, `printed`, `annotation`) ordered by `(center_y // 15, center_x)` per the "
    "official RUKOPYS v3.0 evaluation rule, preserving original archaic 1920s orthography, "
    "punctuation, and Cyrillic/Latin forms in NFC Unicode."
)
CONTAMINATION = (
    "Not a CHURRO-DS upstream corpus (verified against pinned CHURRO-DS cbeaba69). RUKOPYS v3.0 "
    "was released 2026-11-21 and its test split is scored on the public RUKOPYS Leaderboard. "
    "Exclude any model fine-tuned on RUKOPYS (e.g. `Hukyl/parseq-b-rukopys`, "
    "`cyrillic-trocr/trocr-ukrainian-handwritten`, or Kaggle Handwritten-to-Data submissions) from "
    "scoring on N60. Silver split is auto-annotated (Gemini-assisted) and is never used here."
)


def is_clean(record: dict) -> bool:
    if record.get("source") != "archive":
        return False
    regs = record.get("regions") or []
    if not regs:
        return False
    if any(g.get("type") in SKIP_TYPES for g in regs):
        return False
    if any(g.get("legibility") != "legible" or "[illegible]" in (g.get("text") or "") for g in regs):
        return False
    if any("~~" in (g.get("text") or "") for g in regs):
        return False
    text_regs = [g for g in regs if g.get("type") in TEXT_TYPES]
    if any(not (g.get("text") or "").strip() for g in text_regs):
        return False
    lines = [(g.get("text") or "").strip() for g in text_regs]
    return len(lines) >= MIN_LINES and sum(len(t) for t in lines) >= MIN_CHARS


def ordered_lines(record: dict) -> list[str]:
    regs = [g for g in record["regions"] if g.get("type") in TEXT_TYPES]
    regs.sort(
        key=lambda g: (
            ((g["bbox"][1] + g["bbox"][3]) / 2) // 15,
            (g["bbox"][0] + g["bbox"][2]) / 2,
        )
    )
    return [unicodedata.normalize("NFC", g["text"].strip()) for g in regs]


def doc_kind(record: dict) -> str:
    n_hw = sum(1 for g in record["regions"] if g.get("type") == "handwritten")
    n_pr = sum(1 for g in record["regions"] if g.get("type") == "printed")
    if n_hw > 0 and n_pr == 0:
        return "Archival Ukrainian pen-and-ink handwritten document (ЦДАВО, 1919–1935)"
    if n_hw > 0 and n_pr > 0:
        return "Archival Ukrainian mixed typed/printed and handwritten document (ЦДАВО, 1919–1935)"
    return "Archival Ukrainian printed/typewritten document (ЦДАВО, 1919–1935)"


def stage(meta_path: Path, image_dir: Path, out_dir: Path, keep: bool = False) -> list[dict]:
    meta_bytes = meta_path.read_bytes()
    meta_sha256 = hashlib.sha256(meta_bytes).hexdigest()
    all_rows = corpus.read_jsonl(meta_path)
    picks = sorted((r for r in all_rows if is_clean(r)), key=lambda r: r["file_name"])
    if len(picks) < 20:
        raise RuntimeError(f"Only {len(picks)} qualifying archive pages, need >= 20")

    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/extension-v1/kept" / STRATUM
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)

    rows = []
    for idx, rec in enumerate(picks, start=1):
        fname = Path(rec["file_name"]).name
        stem_id = Path(fname).stem
        pid = f"tsdavo-{stem_id}"
        src_img = image_dir / fname
        if not src_img.exists():
            raise FileNotFoundError(f"Missing downloaded image: {src_img}")
        with Image.open(src_img) as im:
            if im.format != "JPEG":
                raise ValueError(f"{fname}: expected JPEG, got {im.format}")
            width, height = im.size
            if (width, height) != (rec["image_width"], rec["image_height"]):
                raise ValueError(
                    f"{fname}: image size {(width, height)} != metadata {(rec['image_width'], rec['image_height'])}"
                )
            im.load()

        lines = ordered_lines(rec)
        truth = "\n".join(lines)
        n_hw = sum(1 for g in rec["regions"] if g.get("type") == "handwritten")
        n_pr = sum(1 for g in rec["regions"] if g.get("type") == "printed")
        n_ann = sum(1 for g in rec["regions"] if g.get("type") == "annotation")

        dst_img = pages_dir / f"{SOURCE}__{pid}.jpg"
        dst_txt = pages_dir / f"{SOURCE}__{pid}.txt"
        shutil.copy2(src_img, dst_img)
        dst_txt.write_bytes((truth + "\n").encode("utf-8"))
        if keep:
            shutil.copy2(dst_img, kept_dir / dst_img.name)
            shutil.copy2(dst_txt, kept_dir / dst_txt.name)

        rows.append(
            {
                "stratum": STRATUM,
                "track": "breadth",
                "source": SOURCE,
                "page_id": pid,
                "source_page": idx,
                "source_filename": fname,
                "source_metadata_sha256": meta_sha256,
                "source_split": "test",
                "source_detail": rec.get("source_detail", "tsdavo"),
                "annotation_source": rec.get("annotation_source", "annotator"),
                "collection": "RUKOPYS v3.0 — State Archive of Ukraine (ЦДАВО, 1919–1935)",
                "language": "Ukrainian",
                "script": "Cyrl",
                "era": "1919–1935 (archival Ukrainian pen-and-ink and mixed documents)",
                "document_date": "1919–1935",
                "publication_city": "Kyiv",
                "publication_country": "Ukraine",
                "kind": doc_kind(rec),
                "handwritten_regions": n_hw,
                "printed_regions": n_pr,
                "annotation_regions": n_ann,
                "item_url": f"{HF_WEB}/blob/main/test/{rec['file_name']}",
                "image_url": f"{HF_RESOLVE}/{rec['file_name']}",
                "reference_url": HF_META_URL,
                "licence": LICENCE,
                "licence_permits_images": True,
                "publish_image": False,
                "convention": CONVENTION,
                "contamination": CONTAMINATION,
                "width": width,
                "height": height,
                "truth_lines": len(lines),
                "truth_chars": len(truth),
                "image_sha256": corpus.sha256(dst_img),
                "truth_sha256": corpus.sha256(dst_txt),
            }
        )

    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    digest = corpus.sha256(out_dir / "source-pairs.jsonl")
    print(f"Staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print(f"source-pairs.jsonl sha256: {digest}")
    return rows


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("meta_path", type=Path, help="Path to test/metadata.jsonl")
    ap.add_argument("image_dir", type=Path, help="Directory with downloaded JPEG files")
    ap.add_argument("out_dir", type=Path, help="Staging output directory")
    ap.add_argument("--keep", action="store_true", help="Copy verified pairs into extension-v1/kept/N60")
    args = ap.parse_args()
    stage(args.meta_path, args.image_dir, args.out_dir, keep=args.keep)


if __name__ == "__main__":
    main()
