#!/usr/bin/env python3
"""Freeze 21 historical Vietnamese Hán-Nôm woodblock pages (`Aerbote88/nom-ocr-data`).

Pulls human-corrected full-page transcriptions and embedded JPEG scans from
`Aerbote88/nom-ocr-data` (`pages/train-00000-of-00001.parquet`,
SHA-256 `88d74e66a9d54e9fd2bd77e0617d8ca1cceceb313896669993ec82d927007dc6`).
Annotations (per-page labels, bboxes, column polygons) are CC-BY-4.0 (credit:
Albert Errickson, Digitizing Vietnam project, Columbia University × Fulbright
University Vietnam). Source page images come from the Hán-Nôm Sino-Vietnamese
Digital Collection at Columbia University Libraries (originally digitized by the
Vietnamese Nôm Preservation Foundation, 1999–2018, with the National Library of
Vietnam), redistributed with permission; `publish_image: false` and
`licence_permits_images: false` are set conservatively.

Selection rule (fixed, non-text):
  1. Exclude `thanh-giao-yeu-ly-quoc-ngu-mtr7trnm` (tiny 260×413 px scans with
     Biblioteca Apostolica Vaticana watermarks).
  2. Require `min(width, height) >= 600` px.
  3. Require `len(chars) >= 30`, zero `uncertain` characters, zero empty char
     labels, zero IDS placeholders (`ids` field or U+2FF0..U+2FFF in text), zero
     ASCII letters (`[A-Za-z]`), and zero Private Use Area codepoints
     (U+E000..U+F8FF, U+F0000..U+10FFFF).
  4. Require `len(raw_text_no_ws) / len(chars) >= 0.90` so pages with heavy
     interlinear commentary omitted from `raw_text` (e.g.
     `co-chau-phap-van-phat-ban-hanh-ngu-luc-moszgm0q`, ratio 0.44–0.60) are
     excluded. Only the narrow center-fold binding/running-title strip (2–5% of
     characters on double-folio spreads) sits outside `raw_text`.

This yields 21 clean, high-resolution, watermark-free, standard-Unicode Hán-Nôm
woodblock pages across 5 distinct works (`bao-xich-tien-ngam`,
`chieu-quan-tan-truyen`, `co-chau-phat-ban-hanh`,
`huong-son-quan-the-am-chan-kinh-tan-dich`, `lac-thien-quoc-am-chan-kinh`).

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
import extension_manifest as EM

HF_REPO = "Aerbote88/nom-ocr-data"
HF_WEB = f"https://huggingface.co/datasets/{HF_REPO}"
PARQUET_REL = "pages/train-00000-of-00001.parquet"
PARQUET_URL = f"{HF_WEB}/resolve/main/{PARQUET_REL}"
EXPECTED_PARQUET_SHA256 = "88d74e66a9d54e9fd2bd77e0617d8ca1cceceb313896669993ec82d927007dc6"
SOURCE = "digitizing-vietnam-nom-ocr"
STRATUM = "N65"
EXCLUDED_SLUGS = {"thanh-giao-yeu-ly-quoc-ngu-mtr7trnm"}
IDS_RE = re.compile(r"[\u2ff0-\u2fff]")
ASCII_RE = re.compile(r"[A-Za-z]")

LICENCE = (
    "CC-BY-4.0 annotations (credit: Albert Errickson, Digitizing Vietnam project, "
    "Columbia University × Fulbright University Vietnam); source page images are "
    "from the Hán-Nôm Sino-Vietnamese Digital Collection at Columbia University "
    "Libraries (originally digitized by the Vietnamese Nôm Preservation Foundation, "
    "1999–2018, with the National Library of Vietnam), redistributed with "
    "permission. publish_image=false and licence_permits_images=false set "
    "conservatively."
)
CONVENTION = (
    "Full-page scan of a historical Vietnamese Hán-Nôm woodblock imprint (single "
    "leaf or double-folio spread). Transcribe the main vertical text columns in "
    "traditional right-to-left, top-to-bottom reading order (one column per line), "
    "preserving original Hán and Chữ Nôm glyphs in standard NFC Unicode. Narrow "
    "center-fold binding/running-title strips on double-folio spreads are omitted "
    "from `raw_text`."
)
CONTAMINATION = (
    "Not a CHURRO-DS upstream corpus (2026 release; verified against pinned "
    "CHURRO-DS cbeaba69). Annotations were human-corrected from first-pass "
    "Kandianguji and Nôm Na Việt OCR candidates: exclude Kandianguji, Nôm Na Việt, "
    "and any specialist fine-tuned on `Aerbote88/nom-ocr-data` from scoring on N65."
)

WORK_META = {
    "bao-xich-tien-ngam-molosajc": {
        "title": "Bảo xích tiện ngâm (保赤便吟, NLV R.1954)",
        "date": "c. 1901 (colophon: 龍飛辛丑冬)",
    },
    "chieu-quan-tan-truyen-momaux37": {
        "title": "Chiêu Quân tân truyện (昭君新傳)",
        "date": "1923 (colophon: 啓定癸亥夏)",
    },
    "co-chau-phat-ban-hanh-mpckmzer": {
        "title": "Cổ Châu Phật bản hạnh (古珠佛本行)",
        "date": "undated woodblock (17th–20th c. VNPF range)",
    },
    "huong-son-quan-the-am-chan-kinh-tan-dich-mtppsqf5": {
        "title": "Hương Sơn Quan Thế Âm chân kinh tân dịch (香山觀世音真經新譯)",
        "date": "undated woodblock (17th–20th c. VNPF range)",
    },
    "lac-thien-quoc-am-chan-kinh-mozyhxsd": {
        "title": "Lạc thiện quốc âm chân kinh (樂善國音真經)",
        "date": "1905 (colophon: 皇朝成泰乙巳年六月望降著)",
    },
}


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def has_pua(text: str) -> bool:
    return any((0xE000 <= ord(c) <= 0xF8FF) or (0xF0000 <= ord(c) <= 0x10FFFF) for c in text)


def stage(parquet_path: Path, out_dir: Path, keep: bool) -> list[dict]:
    parquet_sha = sha256_file(parquet_path)
    if parquet_sha != EXPECTED_PARQUET_SHA256:
        raise ValueError(
            f"parquet sha256 mismatch: got {parquet_sha}, expected {EXPECTED_PARQUET_SHA256}"
        )

    table = pq.read_table(parquet_path)
    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = EM.kept_root() / STRATUM
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)
        foreign = [p.name for p in kept_dir.iterdir() if not p.name.startswith(f"{SOURCE}__")]
        if foreign:
            raise RuntimeError(f"Refusing to write into {kept_dir}: contains foreign files {foreign[:3]!r}")

    rows: list[dict] = []
    source_page = 0
    for i in range(table.num_rows):
        slug = table["slug"][i].as_py()
        if slug in EXCLUDED_SLUGS:
            continue
        w = int(table["width"][i].as_py())
        h = int(table["height"][i].as_py())
        if min(w, h) < 600:
            continue
        raw = table["raw_text"][i].as_py() or ""
        raw_nospace = raw.replace("\n", "").replace(" ", "")
        chars = table["chars"][i].as_py() or []
        if len(chars) < 30:
            continue
        if any(c.get("uncertain") for c in chars):
            continue
        if any(not (c.get("text") or "").strip() for c in chars):
            continue
        if any((c.get("ids") or "") or IDS_RE.search(c.get("text") or "") for c in chars):
            continue
        if IDS_RE.search(raw) or ASCII_RE.search(raw) or has_pua(raw):
            continue
        if len(raw_nospace) / len(chars) < 0.90:
            continue

        page_num = int(table["page"][i].as_py())
        pid = f"{slug}-p{page_num:03d}"
        img_struct = table["image"][i].as_py()
        img_bytes = img_struct["bytes"]

        with Image.open(BytesIO(img_bytes)) as im:
            if im.format != "JPEG":
                raise ValueError(f"{pid}: expected JPEG, got {im.format}")
            width, height = im.size
            if (width, height) != (w, h):
                raise ValueError(f"{pid}: image size {(width, height)} != {(w, h)}")
            im.load()

        lines = [unicodedata.normalize("NFC", ln.strip()) for ln in raw.splitlines() if ln.strip()]
        truth = "\n".join(lines)
        meta = WORK_META[slug]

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
                "source_slug": slug,
                "source_page_number": page_num,
                "source_parquet_sha256": parquet_sha,
                "source_split": "train",
                "collection": f"Digitizing Vietnam Nôm OCR Corpus — {meta['title']}",
                "language": "Vietnamese (Chữ Nôm) / Literary Chinese",
                "iso_639_3": "vie",
                "script": "Hani",
                "era": "19th–early 20th c. (Vietnamese Hán-Nôm woodblock imprints; VNPF range 1667–1957)",
                "document_date": meta["date"],
                "publication_city": "Hanoi",
                "publication_country": "Vietnam",
                "kind": "Historical Vietnamese Hán-Nôm woodblock imprint (vertical RTL columns)",
                "item_url": HF_WEB,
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
    ap.add_argument("parquet_path", type=Path, help="Path to pages/train-00000-of-00001.parquet")
    ap.add_argument("out_dir", type=Path, help="Staging output directory")
    ap.add_argument("--keep", action="store_true", help=f"Copy verified pairs into extension-v1/kept/{STRATUM}")
    args = ap.parse_args()
    stage(args.parquet_path, args.out_dir, keep=args.keep)


if __name__ == "__main__":
    main()
