#!/usr/bin/env python3
"""Freeze 40 9th–10th century CE Caroline Minuscule Latin manuscript pages (CMM, Zenodo 16613534)."""
import argparse
import hashlib
from io import BytesIO
from pathlib import Path
import re
import shutil
import unicodedata
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image

import common as corpus
import extension_manifest as ext

ZENODO_RECORD_ID = "16613534"
ZENODO_RECORD_URL = f"https://zenodo.org/records/{ZENODO_RECORD_ID}"
ZENODO_DOI = "10.5281/zenodo.16613534"
CMM_ZIP_MD5 = "86fa64e423713bb05d796fe1ea22cee7"
SOURCE = "zenodo-cmm-caroline-minuscule"

# 40 single-page, non-scriptural, PUA-free pages across 4 9th–10th c. CE manuscripts
# from 3 scriptoria/libraries (BSB Munich & Stiftsbibliothek St. Gallen):
#   10 pp Clm 6417 (Eutyches: Ars de Verbo, c. 900 CE, Freising?, grammar)
#    9 pp Clm 19437 (Alcuin: Dialogus de dialectica, 10th c. CE, Tegernsee, logic; excludes 00062 w/ U+F1F0)
#   10 pp Cod. Sang. 614 (Ratpert: Casus Sancti Galli, 9th/10th c. CE, St. Gallen, history; excludes 078 title)
#   11 pp Cod. Sang. 231 (Isidore: Etymologiae, 9th c. CE, St. Gallen, encyclopedia; XML 00006..00016 -> jp2 004..014)
MANUSCRIPTS = (
    {
        "key": "clm6417",
        "zip_dir": "12_München_BSB_Clm_6417_Eutyches,_Ars_de_Verbo_1v-6r",
        "shelfmark": "BSB Clm 6417",
        "work": "Eutyches: Ars de Verbo",
        "era": "9th/10th century CE (c. 900)",
        "document_date": "c. 900 CE",
        "publication_city": "Freising",
        "publication_country": "Germany",
        "kind": "Caroline Minuscule grammatical treatise (parchment manuscript)",
        "item_url": "https://www.digitale-sammlungen.de/de/details/bsb00065409",
        "pages": tuple(
            (
                f"clm6417-{i:05d}",
                f"v2_bsb00065409_{i:05d}_full_full_0_default.xml",
                f"clm6417-{i:05d}.jpg",
                f"https://api.digitale-sammlungen.de/iiif/image/v2/bsb00065409_{i:05d}/full/full/0/default.jpg",
            )
            for i in range(4, 14)
        ),
    },
    {
        "key": "clm19437",
        "zip_dir": "38_München_BSB_Clm_19437_25r-29v",
        "shelfmark": "BSB Clm 19437",
        "work": "Alcuin: Dialogus de dialectica",
        "era": "10th century CE (late)",
        "document_date": "10th century CE",
        "publication_city": "Tegernsee / Munich",
        "publication_country": "Germany",
        "kind": "Caroline Minuscule didactic/logical treatise (parchment manuscript)",
        "item_url": "https://www.digitale-sammlungen.de/de/details/bsb00065177",
        "pages": tuple(
            (
                f"clm19437-{i:05d}",
                f"{i:05d}.xml",
                f"clm19437-{i:05d}.jpg",
                f"https://api.digitale-sammlungen.de/iiif/image/v2/bsb00065177_{i:05d}/full/full/0/default.jpg",
            )
            for i in range(53, 62)
        ),
    },
    {
        "key": "csg0614",
        "zip_dir": "28_St__Gallen_Stiftsbib__Cod__Sang__614_78-85_and_87-97_or_38v-42r_and_43r-48r",
        "shelfmark": "Stiftsbibliothek St. Gallen, Cod. Sang. 614",
        "work": "Ratpert: Casus Sancti Galli",
        "era": "9th/10th century CE",
        "document_date": "9th/10th century CE",
        "publication_city": "St. Gallen",
        "publication_country": "Switzerland",
        "kind": "Caroline Minuscule historical chronicle (parchment manuscript)",
        "item_url": "https://www.e-codices.unifr.ch/en/list/one/csg/0614",
        "pages": tuple(
            (
                f"csg0614-{i:03d}",
                f"e-codices_csg-0614_{i:03d}_large.xml",
                f"csg0614-{i:03d}.jpg",
                f"https://www.e-codices.unifr.ch/loris/csg/csg-0614/csg-0614_{i:03d}.jp2/full/full/0/default.jpg",
            )
            for i in (79, 80, 81, 82, 83, 84, 85, 87, 88, 89)
        ),
    },
    {
        "key": "csg0231",
        "zip_dir": "34_St__Gallen,_Stiftsbibliothek,_Cod__Sang__Etymologiae_4-23_or_2v-12r",
        "shelfmark": "Stiftsbibliothek St. Gallen, Cod. Sang. 231",
        "work": "Isidore of Seville: Etymologiae",
        "era": "9th century CE",
        "document_date": "9th century CE",
        "publication_city": "St. Gallen",
        "publication_country": "Switzerland",
        "kind": "Caroline Minuscule encyclopedia (parchment manuscript)",
        "item_url": "https://www.e-codices.unifr.ch/en/list/one/csg/0231",
        "pages": tuple(
            (
                f"csg0231-{i:03d}",
                f"{i + 2:05d}.xml",
                f"csg0231-{i:03d}.jpg",
                f"https://www.e-codices.unifr.ch/loris/csg/csg-0231/csg-0231_{i:03d}.jp2/full/full/0/default.jpg",
            )
            for i in range(4, 15)
        ),
    },
)

LICENCE = (
    "The Caroline Minuscule Model (CMM) — Documentation, Dataset, Guidelines and Evaluation Results "
    "(Tim Geelhaar & Leon Pürstinger, Zenodo 16613534, DOI 10.5281/zenodo.16613534): Creative Commons "
    "Attribution 4.0 International (CC BY 4.0). Manuscript scans served via public IIIF by "
    "Bayerische Staatsbibliothek (BSB Munich, Clm 6417 & Clm 19437) and e-codices / Stiftsbibliothek "
    "St. Gallen (Cod. Sang. 231 & Cod. Sang. 614)."
)
CONVENTION = (
    "Intermediary scholarly transcription of 9th–10th century CE Latin Caroline Minuscule manuscripts "
    "following the CMM Transcription Guidelines 2025 (Geelhaar): original Latin orthography preserved "
    "(including u/v, e-caudata ę, uncial N, and Greek words in UTF-8), abbreviations expanded per "
    "Bischoff/Cappelli, ligatures resolved (&, st, ct, rt, æ), long s normalized to s, punctus elevatus "
    "as U+2027 (‧), and end-of-line missing hyphens marked with U+00AC (¬). Read main-text regions in "
    "PAGE XML ReadingOrder and lines top to bottom within each region; internal multi-space runs per line "
    "are collapsed to single spaces and text is NFC-normalized. Exclude interlinear glosses, marginalia, "
    "later hands, and multi-line initials outside the baseline."
)
CONTAMINATION = (
    "Pulled directly from original Zenodo 16613534 CC BY 4.0 PAGE XML and institutional IIIF scans. "
    "Pinned CHURRO-DS cbeaba69 audit found 0 exact image SHA-256 hits (0/99,491) and 0 manifest duplicates, "
    "but 1 different folio of BSB Clm 6417 (caroline/bsb00065409_0035) plus other witnesses of Eutyches "
    "(eutyches/*, 14 shared normalized 32-char Latin passage hits). Exclude Transkribus Caroline Minuscule "
    "Model (CMM), CHURRO-3B, and any CHURRO-DS- or CMM-trained model from scoring on N58. See "
    "n58-cmm-churro-audit.json."
)

READING_ORDER_RE = re.compile(r"readingOrder\s*\{\s*index\s*:\s*(\d+)\s*;")
TAG_RE = re.compile(r"<(add|del|gap|unclear)\b", re.IGNORECASE)


def _reading_order_index(el: ET.Element, fallback: int) -> int:
    custom = el.attrib.get("custom", "")
    match = READING_ORDER_RE.search(custom)
    return int(match.group(1)) if match else fallback


def parse_pagexml_bytes(raw_xml: bytes, name: str) -> tuple[tuple[int, int], str, int]:
    root = ET.fromstring(raw_xml)
    page = root.find(".//{*}Page")
    if page is None:
        raise ValueError(f"{name}: missing <Page>")
    orig_size = (int(page.attrib["imageWidth"]), int(page.attrib["imageHeight"]))

    region_order: dict[str, int] = {}
    for ref in page.findall(".//{*}RegionRefIndexed"):
        rid = ref.attrib.get("regionRef")
        if rid is not None:
            region_order[rid] = int(ref.attrib.get("index", len(region_order)))

    regions = list(page.findall("./{*}TextRegion"))
    regions.sort(
        key=lambda r: (
            region_order.get(r.attrib.get("id", ""), len(region_order)),
            _reading_order_index(r, len(region_order)),
        )
    )

    ordered_lines: list[str] = []
    for reg in regions:
        tls = list(reg.findall("./{*}TextLine"))
        tls_indexed = [(_reading_order_index(tl, i), i, tl) for i, tl in enumerate(tls)]
        tls_indexed.sort(key=lambda item: (item[0], item[1]))
        for _, _, tl in tls_indexed:
            raw_line = tl.findtext("./{*}TextEquiv/{*}Unicode", "") or ""
            cleaned = " ".join(raw_line.split())
            if not cleaned:
                continue
            if TAG_RE.search(cleaned):
                raise ValueError(f"{name}: inline editorial tag in {tl.attrib.get('id')}: {cleaned[:80]}")
            pua = [ch for ch in cleaned if unicodedata.category(ch) == "Co"]
            if pua:
                raise ValueError(f"{name}: PUA code point {[hex(ord(c)) for c in pua]} in {tl.attrib.get('id')}")
            ordered_lines.append(cleaned)

    if len(ordered_lines) < 4:
        raise ValueError(f"{name}: too few transcribed lines ({len(ordered_lines)})")
    truth = unicodedata.normalize("NFC", "\n".join(ordered_lines))
    if len(truth) < 200:
        raise ValueError(f"{name}: short reference text ({len(truth)} chars)")
    return orig_size, truth, len(ordered_lines)


def stage(zip_path: Path, image_dir: Path, out_dir: Path, *, keep: bool = False) -> list[dict]:
    zip_bytes = zip_path.read_bytes()
    actual_md5 = hashlib.md5(zip_bytes).hexdigest()
    if actual_md5 != CMM_ZIP_MD5:
        raise ValueError(f"CMM_Dataset.zip MD5 mismatch: got {actual_md5}, expected {CMM_ZIP_MD5}")

    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = ext.kept_root() / "N58"
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)

    rows: list[dict] = []
    source_page = 0
    with zipfile.ZipFile(BytesIO(zip_bytes)) as zf:
        for ms in MANUSCRIPTS:
            for pid, xml_name, img_name, img_url in ms["pages"]:
                source_page += 1
                xml_member = f"CMM_Dataset/{ms['zip_dir']}/page/{xml_name}"
                raw_xml = zf.read(xml_member)
                orig_size, truth_text, line_count = parse_pagexml_bytes(raw_xml, xml_member)

                img_path = image_dir / img_name
                raw_img = img_path.read_bytes()
                with Image.open(BytesIO(raw_img)) as scan:
                    width, height = scan.size
                    if scan.format != "JPEG":
                        raise ValueError(f"{pid}: expected JPEG, got {scan.format}")
                    xml_ratio = orig_size[0] / orig_size[1]
                    img_ratio = width / height
                    if abs(xml_ratio - img_ratio) > 0.02:
                        raise ValueError(
                            f"{pid}: aspect mismatch img={width}x{height} ({img_ratio:.3f}) "
                            f"vs xml={orig_size[0]}x{orig_size[1]} ({xml_ratio:.3f})"
                        )
                    scan.load()

                out_stem = pages_dir / f"{SOURCE}__{pid}"
                dst_img = out_stem.with_suffix(".jpg")
                dst_txt = out_stem.with_suffix(".txt")
                dst_img.write_bytes(raw_img)
                dst_txt.write_bytes((truth_text + "\n").encode("utf-8"))
                if keep:
                    shutil.copy2(dst_img, kept_dir / dst_img.name)
                    shutil.copy2(dst_txt, kept_dir / dst_txt.name)

                rows.append(
                    {
                        "stratum": "N58",
                        "track": "breadth",
                        "source": SOURCE,
                        "page_id": pid,
                        "source_page": source_page,
                        "source_filename": img_name,
                        "source_pagexml": xml_member,
                        "source_pagexml_md5": hashlib.md5(raw_xml).hexdigest(),
                        "source_pagexml_sha256": hashlib.sha256(raw_xml).hexdigest(),
                        "collection": f"Caroline Minuscule Model (CMM, Zenodo 16613534) — {ms['shelfmark']} ({ms['work']})",
                        "language": "Latin",
                        "script": "Latn",
                        "era": ms["era"],
                        "document_date": ms["document_date"],
                        "publication_city": ms["publication_city"],
                        "publication_country": ms["publication_country"],
                        "kind": ms["kind"],
                        "item_url": ms["item_url"],
                        "image_url": img_url,
                        "reference_url": ZENODO_RECORD_URL,
                        "source_doi": ZENODO_DOI,
                        "licence": LICENCE,
                        "licence_permits_images": True,
                        "publish_image": False,
                        "convention": CONVENTION,
                        "contamination": CONTAMINATION,
                        "width": width,
                        "height": height,
                        "truth_lines": line_count,
                        "truth_chars": len(truth_text),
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
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip_path", type=Path, help="Path to downloaded CMM_Dataset.zip")
    parser.add_argument("image_dir", type=Path, help="Directory containing downloaded IIIF JPGs")
    parser.add_argument("out_dir", type=Path, help="Staging directory")
    parser.add_argument("--keep", action="store_true", help="Copy verified pairs into extension-v1/kept/N58")
    args = parser.parse_args()
    stage(args.zip_path, args.image_dir, args.out_dir, keep=args.keep)


if __name__ == "__main__":
    main()
