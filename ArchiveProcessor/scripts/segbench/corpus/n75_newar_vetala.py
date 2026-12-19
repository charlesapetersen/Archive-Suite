#!/usr/bin/env python3
"""Freeze N75 from Zenodo 6967421: SBB HS. Or. 6414 Vetālapañcaviṃśati (1675 CE, Newar in Pracalit / Newa script)."""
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

ZENODO_RECORD_ID = "6967421"
ZENODO_RECORD_URL = f"https://zenodo.org/records/{ZENODO_RECORD_ID}"
ZENODO_DOI = "10.5281/zenodo.6967421"
ARCHIVE_NAME = "export_job_3435367.zip"
ARCHIVE_SIZE = 503947549
ARCHIVE_MD5 = "76d464a6b656482b7c0594c0cb37fb18"
SOURCE = "zenodo-pracalit-vetala-6414"
COLLECTION = "Staatsbibliothek zu Berlin, HS. Or. 6414 — Vetālapañcaviṃśati (Newar, 1675 CE)"

LICENCE = (
    "OCR model for Pracalit for Sanskrit and Newar MSS 16th to 19th C., Ground Truth "
    "(Dr Alexander O'Neill, SOAS University of London; Zenodo 6967421, DOI 10.5281/zenodo.6967421): "
    "Creative Commons Attribution 4.0 International (CC BY 4.0) per Zenodo record metadata. "
    "Source scans of HS. Or. 6414 (Vetālapañcaviṃśati, 1675 CE) from Staatsbibliothek zu Berlin; "
    "transcription aided by unpublished materials from Dr Felix Otter (Philipps-Universität Marburg). "
    "Bench images stay outside the published bench (publish_image: false)."
)
CONVENTION = (
    "Single-page landscape pothi folio side of Staatsbibliothek zu Berlin MS HS. Or. 6414 "
    "(Vetālapañcaviṃśati, Newar, 1675 CE) in original-script Pracalit / Newa Unicode (U+11400–U+1147F) "
    "from Dr Alexander O'Neill's Transkribus GT PAGE XML (scriptio continua; no transliteration; "
    "marginal folio numerals outside the single main TextRegion are excluded). "
    "Internal whitespace collapsed to single spaces and NFC-normalized."
)
CONTAMINATION = (
    "Upstream Pracalit Newa GT pool (Zenodo 6967421) is present in CHURRO-DS cbeaba69 "
    "(286 metadata hits, 13/40 exact image SHA-256 hits: 10 train, 1 dev, 2 test; 3/3 heldout "
    "dev/test perceptual matches; see n75-newar-vetala-churro-audit.json). Drawn strictly from "
    "the original Zenodo 6967421 deposit. Excluded: CHURRO-3B and any CHURRO-DS-trained model, "
    "Alexander O'Neill's Transkribus PyLaia model (model_id=41561, 'Pracalit for Sanskrit and "
    "Newar MSS 16th to 19th C.'), and any model trained on Zenodo 6967421 / HS. Or. 6414."
)

NS = {"p": "http://schema.primaresearch.org/PAGE/gts/pagecontent/2013-07-15"}
READING_ORDER_RE = re.compile(r"readingOrder\s*\{\s*index\s*:\s*(\d+)\s*;")
VETALA_PREFIX = "MS B Vetala 6414-"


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


def _is_newa_cp(ch: str) -> bool:
    return "\U00011400" <= ch <= "\U0001147F"


def parse_folio_xml(raw_xml: bytes, name: str) -> dict:
    root = ET.fromstring(raw_xml)
    tmeta = root.find(".//p:TranskribusMetadata", NS)
    status = tmeta.attrib.get("status", "NONE") if tmeta is not None else "MISSING"
    page = root.find(".//p:Page", NS)
    if page is None:
        raise ValueError(f"{name}: missing <Page>")
    img_fn = page.attrib["imageFilename"]
    xml_size = (int(page.attrib["imageWidth"]), int(page.attrib["imageHeight"]))

    regs = list(page.findall("./p:TextRegion", NS))
    has_unclear = False
    lines: list[str] = []

    for reg in regs:
        if "unclear" in reg.attrib.get("custom", "").lower():
            has_unclear = True
        tls = list(reg.findall("./p:TextLine", NS))
        tls_sorted = sorted((_ro_idx(tl, i), i, tl) for i, tl in enumerate(tls))
        for _, _, tl in tls_sorted:
            if "unclear" in tl.attrib.get("custom", "").lower():
                has_unclear = True
            raw_line = tl.findtext("./p:TextEquiv/p:Unicode", "", NS) or ""
            cleaned = " ".join(raw_line.split())
            if cleaned:
                lines.append(cleaned)

    txt = unicodedata.normalize("NFC", "\n".join(lines))
    only_newa_or_ws = bool(txt) and all(_is_newa_cp(c) or c in " \n" for c in txt)

    eligible = (
        status == "GT"
        and len(regs) == 1
        and len(lines) == 6
        and not has_unclear
        and only_newa_or_ws
    )

    return {
        "xml_name": name,
        "img_filename": img_fn,
        "xml_size": xml_size,
        "status": status,
        "eligible": eligible,
        "lines": lines,
        "text": txt,
    }


def stage(archive_path: Path, stage_dir: Path, stratum: str = "N75", count: int = 40) -> dict:
    if archive_path.stat().st_size != ARCHIVE_SIZE:
        raise ValueError(f"Size mismatch for {archive_path}: got {archive_path.stat().st_size}, expected {ARCHIVE_SIZE}")
    if _md5_file(archive_path) != ARCHIVE_MD5:
        raise ValueError(f"MD5 mismatch for {archive_path}: expected {ARCHIVE_MD5}")

    pages_dir = stage_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)

    candidates: list[dict] = []
    with zipfile.ZipFile(archive_path) as zf:
        xml_names = sorted(
            n for n in zf.namelist()
            if not n.startswith("__MACOSX/")
            and "/page/" in n
            and n.endswith(".xml")
            and Path(n).stem.startswith(VETALA_PREFIX)
        )
        for xn in xml_names:
            info = parse_folio_xml(zf.read(xn), xn)
            if info["eligible"]:
                candidates.append(info)

        if len(candidates) < count:
            raise ValueError(f"Only {len(candidates)} eligible folios found, need {count}")

        chosen = [candidates[round(i * (len(candidates) - 1) / (count - 1))] for i in range(count)]

        img_index = {
            Path(n).name: n
            for n in zf.namelist()
            if not n.startswith("__MACOSX/")
            and "/page/" not in n
            and n.lower().endswith(".jpg")
            and not n.endswith(".DS_Store")
        }

        draw_hasher = hashlib.sha256()
        manifest_rows = []
        source_pairs = []
        total_lines = 0
        total_chars = 0

        for info in chosen:
            img_fn = info["img_filename"]
            if img_fn not in img_index:
                raise ValueError(f"Image {img_fn} not found in {archive_path}")
            img_member = img_index[img_fn]
            img_bytes = zf.read(img_member)
            with Image.open(BytesIO(img_bytes)) as im:
                if im.size != info["xml_size"]:
                    raise ValueError(f"{img_fn}: image size {im.size} != XML size {info['xml_size']}")
                img_w, img_h = im.size

            m = re.search(r"(\d{4})$", Path(img_fn).stem)
            if not m:
                raise ValueError(f"Unexpected filename format: {img_fn}")
            seq = m.group(1)
            page_id = f"sbb-hsor6414-{seq}"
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
                "iso_639_3": "new",
                "language": "Newar (Nepal Bhasa)",
                "script": "Newa",
                "era": "Early Modern (17th century, 1675 CE)",
                "kind": "Handwritten pothi manuscript (Pracalit / Newa)",
                "document_date": "1675",
                "document_type": "Narrative manuscript (Vetālapañcaviṃśati)",
                "shelfmark": "HS. Or. 6414",
                "library": "Staatsbibliothek zu Berlin",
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
                "publication_city": "Kathmandu Valley",
                "publication_country": "Nepal",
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
    ap.add_argument("--archive", type=Path, required=True)
    ap.add_argument("--stage", type=Path, required=True)
    ap.add_argument("--stratum", default="N75")
    ap.add_argument("--count", type=int, default=40)
    args = ap.parse_args()
    summary = stage(args.archive, args.stage, stratum=args.stratum, count=args.count)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
