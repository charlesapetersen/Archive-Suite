#!/usr/bin/env python3
"""Freeze N70 from HTR Winter School 2024 (Zenodo 14714089): ÖNB Cod. Syr. 1 (1545 CE, Classical Syriac Serto)."""
import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path
import re
import unicodedata
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image

ZENODO_RECORD_ID = "14714089"
ZENODO_RECORD_URL = f"https://zenodo.org/records/{ZENODO_RECORD_ID}"
ZENODO_DOI = "10.5281/zenodo.14714089"
IMAGES_ZIP_NAME = "images.zip"
IMAGES_ZIP_MD5 = "a890f61ac5caa1a62c141327be56b696"
PAGE_ZIP_NAME = "page.zip"
PAGE_ZIP_MD5 = "1e06e5814a3c08daf4e9158289231dc1"
SOURCE = "zenodo-htrws-onb-syr-1"
COLLECTION = "ÖNB Cod. Syr. 1 — Syriac Gospels (copied by Moses of Mardin, Vienna, 1545 AD)"

LICENCE = (
    "ÖNB Cod. Syr. 1, Ground Truth from HTR Winter School 2024 "
    "(Ephrem Aboud Ishac, Christine Roughan et al.; Institute for Medieval Research, ÖAW; "
    "Zenodo 14714089, DOI 10.5281/zenodo.14714089): Creative Commons Attribution 4.0 International (CC BY 4.0) "
    "per Zenodo record metadata (CITATION.cff lists CC-BY-SA-4.0). "
    "Source scans from Österreichische Nationalbibliothek (DTL_2933415); "
    "bench images stay outside the published bench (publish_image: false)."
)
CONVENTION = (
    "Single-page folio side of ÖNB Cod. Syr. 1 (Syriac Gospels in Serto / Western Syriac script, "
    "copied in 1545 AD by Moses of Mardin in Vienna) in original-script Syriac Unicode from the "
    "manually corrected HTR Winter School 2024 PAGE XML (no transliteration, no vowel dots, "
    "no qushoyo/rukokho dots, preserving syome and homograph/participle/pronoun dots and original "
    "Syriac punctuation . ܆ ܇ : ܀). MainZone lines only (top-to-bottom in PAGE XML ReadingOrder; "
    "excludes NumberingZone folio numerals, MarginTextZone catchwords/glosses, and MainZone-gold). "
    "Internal whitespace collapsed to single spaces and NFC-normalized."
)
CONTAMINATION = (
    "Not a CHURRO-DS source; see the N70 pre-freeze CHURRO-DS audit. "
    "Excluded: Vienna Syriac Gospels (Transkribus public model) and any HTR model trained on "
    "ÖNB Cod. Syr. 1 / HTR-School-Vienna/2024--Syriac (Zenodo 14714089)."
)

NS = {"p": "http://schema.primaresearch.org/PAGE/gts/pagecontent/2019-07-15"}
STRUCT_RE = re.compile(r"structure\s*\{[^}]*type:([^;}]+)")
READING_ORDER_RE = re.compile(r"readingOrder\s*\{\s*index\s*:\s*(\d+)\s*;")
BAD_CHARS = set("[]{}()<>⟦⟧/?*_#@$%^&+=|\\~`")


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _md5_file(path: Path) -> str:
    h = hashlib.md5()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _ro_idx(el: ET.Element, fallback: int) -> int:
    m = READING_ORDER_RE.search(el.attrib.get("custom", ""))
    return int(m.group(1)) if m else fallback


def _region_type(el: ET.Element) -> str:
    m = STRUCT_RE.search(el.attrib.get("custom", ""))
    return m.group(1).strip() if m else "NONE"


def _is_syriac_char(ch: str) -> bool:
    return "\u0700" <= ch <= "\u074F"


def parse_folio_xml(raw_xml: bytes, name: str) -> dict:
    root = ET.fromstring(raw_xml)
    page = root.find(".//p:Page", NS)
    if page is None:
        raise ValueError(f"{name}: missing <Page>")
    img_fn = page.attrib["imageFilename"]
    xml_size = (int(page.attrib["imageWidth"]), int(page.attrib["imageHeight"]))

    ro_map: dict[str, int] = {}
    for ref in page.findall(".//p:RegionRefIndexed", NS):
        rid = ref.attrib.get("regionRef")
        if rid is not None:
            ro_map[rid] = int(ref.attrib.get("index", len(ro_map)))

    regs = list(page.findall("./p:TextRegion", NS))
    regs.sort(key=lambda r: (ro_map.get(r.attrib.get("id", ""), 999), _ro_idx(r, 999), r.attrib.get("id", "")))

    has_unclear = False
    has_margin = False
    has_gold = False
    has_none = False
    has_main_latin_or_digit = False
    has_bad = False
    main_lines: list[str] = []
    num_lines: list[str] = []

    for reg in regs:
        custom = reg.attrib.get("custom", "")
        rtype = _region_type(reg)
        if rtype == "NONE":
            has_none = True
        elif rtype == "MainZone-gold":
            has_gold = True
        elif rtype not in ("MainZone", "NumberingZone"):
            has_margin = True
        if "unclear" in custom.lower():
            has_unclear = True

        tls = list(reg.findall("./p:TextLine", NS))
        tls_sorted = sorted((_ro_idx(tl, i), i, tl) for i, tl in enumerate(tls))
        for _, _, tl in tls_sorted:
            if "unclear" in tl.attrib.get("custom", "").lower():
                has_unclear = True
            raw_line = tl.findtext("./p:TextEquiv/p:Unicode", "", NS) or ""
            cleaned = " ".join(raw_line.split())
            if not cleaned:
                continue
            if rtype == "MainZone":
                if re.search(r"[A-Za-z0-9]", cleaned):
                    has_main_latin_or_digit = True
                if any(c in BAD_CHARS for c in cleaned):
                    has_bad = True
                main_lines.append(cleaned)
            elif rtype == "NumberingZone":
                num_lines.append(cleaned)

    txt = unicodedata.normalize("NFC", "\n".join(main_lines))
    has_pua = any(unicodedata.category(c) == "Co" for c in txt)
    alpha = sum(1 for c in txt if unicodedata.category(c).startswith("L"))
    syr = sum(1 for c in txt if _is_syriac_char(c) and unicodedata.category(c).startswith("L"))

    eligible = (
        not has_unclear
        and not has_margin
        and not has_gold
        and not has_none
        and not has_main_latin_or_digit
        and not has_bad
        and not has_pua
        and len(main_lines) >= 15
        and alpha > 0
        and (syr / alpha) >= 0.999
    )

    return {
        "xml_name": name,
        "img_filename": img_fn,
        "xml_size": xml_size,
        "eligible": eligible,
        "lines": main_lines,
        "text": txt,
        "numbering": num_lines,
    }


def stage(page_zip: Path, images_zip: Path, stage_dir: Path, stratum: str = "N70", count: int = 29) -> dict:
    if _md5_file(page_zip) != PAGE_ZIP_MD5:
        raise ValueError(f"MD5 mismatch for {page_zip}: expected {PAGE_ZIP_MD5}")
    if _md5_file(images_zip) != IMAGES_ZIP_MD5:
        raise ValueError(f"MD5 mismatch for {images_zip}: expected {IMAGES_ZIP_MD5}")

    pages_dir = stage_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)

    candidates: list[dict] = []
    with zipfile.ZipFile(page_zip) as pzf:
        xml_names = sorted(n for n in pzf.namelist() if n.endswith(".xml") and not n.endswith(".DS_Store"))
        for xn in xml_names:
            info = parse_folio_xml(pzf.read(xn), xn)
            if info["eligible"]:
                candidates.append(info)

    if len(candidates) < count:
        raise ValueError(f"Only {len(candidates)} eligible folios found, need {count}")

    chosen = [candidates[round(i * (len(candidates) - 1) / (count - 1))] for i in range(count)]

    draw_hasher = hashlib.sha256()
    manifest_rows = []
    source_pairs = []
    total_lines = 0
    total_chars = 0

    with zipfile.ZipFile(images_zip) as izf:
        img_index = {Path(n).name: n for n in izf.namelist() if not n.endswith("/") and not n.endswith(".DS_Store")}
        for info in chosen:
            img_fn = info["img_filename"]
            if img_fn not in img_index:
                raise ValueError(f"Image {img_fn} not found in {images_zip}")
            img_member = img_index[img_fn]
            img_bytes = izf.read(img_member)
            with Image.open(BytesIO(img_bytes)) as im:
                if im.size != info["xml_size"]:
                    raise ValueError(f"{img_fn}: image size {im.size} != XML size {info['xml_size']}")
                img_w, img_h = im.size

            stem = Path(img_fn).stem
            page_id = f"onb-syr1-{stem}"
            img_rel = f"pages/{page_id}.jpg"
            txt_rel = f"pages/{page_id}.txt"
            txt_bytes = (info["text"] + "\n").encode("utf-8")

            (stage_dir / img_rel).write_bytes(img_bytes)
            (stage_dir / txt_rel).write_bytes(txt_bytes)

            img_sha = _sha256(img_bytes)
            txt_sha = _sha256(txt_bytes)
            draw_hasher.update(f"{page_id}:{img_sha}:{txt_sha}\n".encode("utf-8"))

            n_lines = len(info["lines"])
            n_chars = len(info["text"])
            total_lines += n_lines
            total_chars += n_chars

            row = {
                "stratum": stratum,
                "track": "breadth",
                "source": SOURCE,
                "page_id": page_id,
                "iso_639_3": "syc",
                "language": "Classical Syriac",
                "script": "Syrj",
                "era": "Early Modern (16th century, 1545 AD)",
                "kind": "Handwritten biblical manuscript (Serto)",
                "document_date": "1545",
                "document_type": "Biblical manuscript (Gospels)",
                "shelfmark": "ÖNB Cod. Syr. 1",
                "library": "Österreichische Nationalbibliothek, Vienna",
                "collection": COLLECTION,
                "item_url": ZENODO_RECORD_URL,
                "reference_url": f"https://doi.org/{ZENODO_DOI}",
                "licence": LICENCE,
                "licence_permits_images": False,
                "convention": CONVENTION,
                "contamination": CONTAMINATION,
                "image_sha256": img_sha,
                "truth_sha256": txt_sha,
                "truth_tier": "external-human-verified",
                "truth_lines": n_lines,
                "truth_chars": n_chars,
                "width": img_w,
                "height": img_h,
                "publish_image": False,
                "publication_city": "Vienna",
                "publication_country": "Austria",
                "zip_member_jpg": img_member,
                "zip_member_xml": info["xml_name"],
            }
            manifest_rows.append(row)
            source_pairs.append({
                "page_id": page_id,
                "source": SOURCE,
                "image_path": str(stage_dir / img_rel),
                "truth_path": str(stage_dir / txt_rel),
                "image_sha256": img_sha,
                "truth_sha256": txt_sha,
            })

    (stage_dir / "manifest-rows.jsonl").write_text(
        "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in manifest_rows),
        encoding="utf-8",
    )
    (stage_dir / "source-pairs.jsonl").write_text(
        "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in source_pairs),
        encoding="utf-8",
    )
    summary = {
        "stratum": stratum,
        "eligible_pool": len(candidates),
        "selected": len(chosen),
        "total_lines": total_lines,
        "total_chars": total_chars,
        "draw_sha256": draw_hasher.hexdigest(),
    }
    (stage_dir / "summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    return summary


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--page-zip", type=Path, required=True)
    ap.add_argument("--images-zip", type=Path, required=True)
    ap.add_argument("--stage", type=Path, required=True)
    ap.add_argument("--stratum", default="N70")
    ap.add_argument("--count", type=int, default=29)
    args = ap.parse_args()
    summary = stage(args.page_zip, args.images_zip, args.stage, stratum=args.stratum, count=args.count)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
