#!/usr/bin/env python3
"""Freeze 21 Classical Armenian canon law manuscript pages (`nomikos-project/armenian-manuscript-htr`).

Pulls untouched human-verified line transcriptions and embedded full-page JPEG scans from
`nomikos-project/armenian-manuscript-htr` (`data/pages/train-00000-of-00001.parquet`,
LFS SHA-256 `b85c8ee1e46799cc9f68391aa11241da268f555cf6244591d2a2ffc10af9fdd2`).
Two-part licence: CC BY 4.0 for transcriptions/polygons/baselines/PAGE XML (credit:
Dr. Federico Alpi, NOMOS project, LMU Munich); page images remain under holding-library
terms (BnF/Gallica non-commercial research terms for Arménien 172; UCLA Library Special
Collections terms for Armenian MS 72), so `publish_image: false` and
`licence_permits_images: false`.

Selection rule (fixed, non-text): keep every page in `data/pages/train-00000-of-00001.parquet`
where all segmented lines are paired with non-empty text (`unpaired == 0`) and no paired line
contains ASCII letter or stray symbol noise (`[A-Za-z@|&]`). This yields 21 clean pages
(6 from Paris BnF Arménien 172, 15 from Los Angeles UCLA Armenian MS 72; 1,034 lines,
15,097 characters in NFC Unicode).

Requires `pyarrow` and `Pillow` (e.g. `kraken-venv/bin/python`).
"""
from __future__ import annotations

import argparse
import hashlib
from io import BytesIO
from pathlib import Path
import re
import shutil
import unicodedata

from PIL import Image
import pyarrow.parquet as pq

import common as corpus

HF_REPO = "nomikos-project/armenian-manuscript-htr"
HF_WEB = f"https://huggingface.co/datasets/{HF_REPO}"
PARQUET_REL = "data/pages/train-00000-of-00001.parquet"
PARQUET_URL = f"{HF_WEB}/resolve/main/{PARQUET_REL}"
EXPECTED_PARQUET_SHA256 = "b85c8ee1e46799cc9f68391aa11241da268f555cf6244591d2a2ffc10af9fdd2"
SOURCE = "nomikos-armenian-manuscript-htr"
STRATUM = "N61"
NOISE_RE = re.compile(r"[A-Za-z@|&]")

LICENCE = (
    "nomikos-mixed (two-part licence, see LICENSE.md): transcriptions, line polygons, baselines, "
    "and PAGE XML are CC BY 4.0 (credit: Dr. Federico Alpi, NOMOS project, LMU Munich); page images "
    "remain under holding-library terms — BnF Arménien 172 under Gallica non-commercial research "
    "terms (credit: Source gallica.bnf.fr / Bibliothèque nationale de France; AI research credit: "
    "BnF / Gallica) and UCLA Armenian MS 72 under UCLA Library Special Collections terms "
    "(credit: UCLA Library Special Collections)."
)
CONVENTION = (
    "Full single-page scan of a medieval Classical Armenian canon law manuscript (Armenian Book of "
    "Canons, 7th c. compilation) in two-column layout, minuscule/cursive hand. Transcribe all lines "
    "in PAGE XML reading order (column by column, top to bottom, including Armenian numeral labels "
    "and modern penciled folio numbers where present), preserving original Classical Armenian "
    "orthography, abbreviations, and Armenian punctuation (including mijaket `․` U+2024) in NFC "
    "Unicode."
)
CONTAMINATION = (
    "Not a CHURRO-DS upstream corpus (verified against pinned CHURRO-DS cbeaba69). Exclude "
    "NOMIKOS-project models trained on BnF Arménien 172 / UCLA Armenian MS 72 (and any specialist "
    "fine-tuned on `nomikos-project/armenian-manuscript-htr`) from scoring on N61."
)

MANUSCRIPT_META = {
    "bnf-armenien-172": {
        "short_shelfmark": "BnF Arménien 172, ff. 215v–223v",
        "city": "Paris",
        "country": "France",
        "source_url": "https://gallica.bnf.fr/",
        "credit": "Source gallica.bnf.fr / Bibliothèque nationale de France",
    },
    "ucla-armenian-ms-72": {
        "short_shelfmark": "UCLA Armenian MS 72, ff. 64v–73v",
        "city": "Los Angeles",
        "country": "United States",
        "source_url": "https://digital.library.ucla.edu/catalog/ark:/21198/zz0026w379",
        "credit": "UCLA Library Special Collections",
    },
}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def is_clean(objs: dict) -> bool:
    texts = objs["text"]
    paired = objs["paired"]
    if not texts or len(texts) != len(paired):
        return False
    for txt, is_p in zip(texts, paired):
        if not is_p or not (txt or "").strip():
            return False
        if NOISE_RE.search(txt):
            return False
    return True


def stage(parquet_path: Path, out_dir: Path, keep: bool = False) -> list[dict]:
    parquet_sha = sha256_file(parquet_path)
    if parquet_sha != EXPECTED_PARQUET_SHA256:
        raise ValueError(
            f"Parquet SHA-256 mismatch: got {parquet_sha}, expected {EXPECTED_PARQUET_SHA256}"
        )

    table = pq.read_table(parquet_path)
    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/extension-v1/kept" / STRATUM
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)

    rows = []
    source_page = 0
    for i in range(table.num_rows):
        objs = table["objects"][i].as_py()
        if not is_clean(objs):
            continue

        ms = table["manuscript"][i].as_py()
        raw_pid = table["page_id"][i].as_py()
        page_index = int(table["page_index"][i].as_py())
        shelfmark = table["shelfmark"][i].as_py()
        meta = MANUSCRIPT_META[ms]
        pid = raw_pid.replace("/", "-")
        img_struct = table["image"][i].as_py()
        img_bytes = img_struct["bytes"]

        with Image.open(BytesIO(img_bytes)) as im:
            if im.format != "JPEG":
                raise ValueError(f"{raw_pid}: expected JPEG, got {im.format}")
            width, height = im.size
            exp_w = int(table["width"][i].as_py())
            exp_h = int(table["height"][i].as_py())
            if (width, height) != (exp_w, exp_h):
                raise ValueError(f"{raw_pid}: image size {(width, height)} != {(exp_w, exp_h)}")
            im.load()

        lines = [unicodedata.normalize("NFC", t.strip()) for t in objs["text"]]
        truth = "\n".join(lines)

        source_page += 1
        dst_img = pages_dir / f"{SOURCE}__{pid}.jpg"
        dst_txt = pages_dir / f"{SOURCE}__{pid}.txt"
        dst_img.write_bytes(img_bytes)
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
                "source_page": source_page,
                "source_page_id": raw_pid,
                "source_page_index": page_index,
                "manuscript": ms,
                "shelfmark": shelfmark,
                "source_parquet_sha256": parquet_sha,
                "source_split": "train",
                "collection": f"NOMIKOS Armenian Manuscript HTR — {meta['short_shelfmark']}",
                "language": "Classical Armenian",
                "iso_639_3": "xcl",
                "script": "Armn",
                "era": "15th–19th c. (copies of 7th c. Armenian Book of Canons; exact codex dates not given in HF card)",
                "document_date": "15th–19th c. (undated in release)",
                "publication_city": meta["city"],
                "publication_country": meta["country"],
                "image_credit": meta["credit"],
                "kind": "Handwritten Classical Armenian canon law manuscript (two-column minuscule/cursive)",
                "item_url": meta["source_url"],
                "image_url": PARQUET_URL,
                "reference_url": f"{HF_WEB}/blob/main/README.md",
                "licence": LICENCE,
                "licence_permits_images": False,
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

    if len(rows) < 20:
        raise RuntimeError(f"Only {len(rows)} clean pages, need >= 20")

    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    digest = corpus.sha256(out_dir / "source-pairs.jsonl")
    print(f"Staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print(f"source-pairs.jsonl sha256: {digest}")
    return rows


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("parquet_path", type=Path, help="Path to data/pages/train-00000-of-00001.parquet")
    ap.add_argument("out_dir", type=Path, help="Staging output directory")
    ap.add_argument("--keep", action="store_true", help=f"Copy verified pairs into extension-v1/kept/{STRATUM}")
    args = ap.parse_args()
    stage(args.parquet_path, args.out_dir, keep=args.keep)


if __name__ == "__main__":
    main()
