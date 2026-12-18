#!/usr/bin/env python3
"""Freeze 22 full-page early modern Ashkenazi cursive Hebrew pages from The Pinkas Dataset (Zenodo 3569694)."""
import argparse
import hashlib
from io import BytesIO
from pathlib import Path
import unicodedata
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image

import common as corpus

ZENODO_RECORD_ID = "3569694"
ZENODO_RECORD_URL = f"https://zenodo.org/records/{ZENODO_RECORD_ID}"
ZENODO_DOI = "10.1109/ICDAR.2019.00122_dataset"
ARCHIVE_URL = f"https://zenodo.org/api/records/{ZENODO_RECORD_ID}/files/pinkas_dataset.zip/content"
ARCHIVE_MD5 = "802f14fbdb400efab9cb0808c3620be8"
ARCHIVE_SHA256 = "40857c02c106dcd0e7d7467977c44373dad77a8b680557fbd6f3e560cc42ee6d"
SOURCE = "zenodo-pinkas-frankfurt-hebrew-mss"
ZIP_PREFIX = "pinkas_dataset/pinkas_dataset_images_and_xmls/"

# Deterministically excluded 8 of 30 archive pages:
# - 4 empty or single-word pages: Page 107_2, Page 114_1, Page 115_2, Page 116_1
# - 1 page with a corrupted 1,614-char merged/reversed TextLine: Page 127_1
# - 3 pages with untranscribed empty TextLine elements: Page 113_1 (1), Page 121_2 (5), Page 130_2 (1)
CLEAN_STEMS = (
    "Page 105_1",
    "Page 105_2",
    "Page 107_1",
    "Page 112_1",
    "Page 112_2",
    "Page 113_2",
    "Page 114_2",
    "Page 115_1",
    "Page 116_2",
    "Page 121_1",
    "Page 122_1",
    "Page 122_2",
    "Page 127_2",
    "Page 130_1",
    "Page 131_1",
    "Page 131_2",
    "Page 132_1",
    "Page 132_2",
    "Page 133_1",
    "Page 133_2",
    "Page 134_1",
    "Page 134_2",
)

LICENCE = (
    "The Pinkas Dataset (Kurar Barakat, Rabaev & El-Sana, ICDAR 2019; Zenodo 3569694): "
    "Creative Commons Attribution 4.0 International (CC BY 4.0)."
)
CONVENTION = (
    "Full single-page manuscript scan of a 17th-century Ashkenazi Jewish community minute book (pinkas) "
    "from Frankfurt am Main in cursive Hebrew script (with early modern Western Yiddish legal/communal terms). "
    "Read all transcribed text regions top to bottom and lines top to bottom within each region (right to left "
    "in Hebrew script), preserving original spelling, abbreviations, punctuation, and visible entry/year "
    "annotations exactly as transcribed in the published PAGE XML."
)
CONTAMINATION = (
    "CHURRO-DS upstream corpus (pinkas, 26 rows in CHURRO-DS; pulled untouched from original Zenodo 3569694 "
    "CC BY 4.0 PAGE XML). Exclude CHURRO-3B and any CHURRO-DS-trained or Pinkas-trained specialist models "
    "from scoring on N55. See the N55 pre-freeze CHURRO-DS audit."
)


def _page_id(stem: str) -> str:
    # "Page 105_1" -> "p105-1"
    return "p" + stem.removeprefix("Page ").replace("_", "-")


def _line_text(tl: ET.Element) -> str:
    te = " ".join((tl.findtext("./{*}TextEquiv/{*}Unicode", "") or "").split())
    if te:
        return te
    words = [
        " ".join((w.findtext("./{*}TextEquiv/{*}Unicode", "") or "").split())
        for w in tl.findall("./{*}Word")
    ]
    return " ".join(w for w in words if w)


def _coords_ys(el: ET.Element) -> list[int]:
    coords = el.find("./{*}Coords")
    if coords is None or not coords.attrib.get("points"):
        raise ValueError(f"Missing Coords on {el.tag} id={el.attrib.get('id')}")
    return [int(pair.split(",")[1]) for pair in coords.attrib["points"].split()]


def parse_pagexml_bytes(raw_xml: bytes, name: str) -> tuple[tuple[int, int], str, int]:
    root = ET.fromstring(raw_xml)
    page = root.find(".//{*}Page")
    if page is None:
        raise ValueError(f"{name}: missing <Page>")
    orig_size = (int(page.attrib["imageWidth"]), int(page.attrib["imageHeight"]))
    regions_with_y: list[tuple[int, list[str]]] = []
    total_lines = 0
    for reg in page.findall("./{*}TextRegion"):
        reg_lines: list[tuple[float, str]] = []
        for tl in reg.findall("./{*}TextLine"):
            txt = _line_text(tl)
            if not txt:
                raise ValueError(f"{name}: untranscribed empty TextLine in {reg.attrib.get('id')}")
            if len(txt) > 200:
                raise ValueError(f"{name}: abnormally long TextLine ({len(txt)} chars) in {reg.attrib.get('id')}")
            ys = _coords_ys(tl)
            reg_lines.append((sum(ys) / len(ys), txt))
        if reg_lines:
            reg_lines.sort(key=lambda item: item[0])
            reg_min_y = min(_coords_ys(reg))
            regions_with_y.append((reg_min_y, [t for _, t in reg_lines]))
            total_lines += len(reg_lines)
    if total_lines < 15:
        raise ValueError(f"{name}: too few transcribed lines ({total_lines})")
    regions_with_y.sort(key=lambda item: item[0])
    ordered_lines = [line for _, lines in regions_with_y for line in lines]
    truth = unicodedata.normalize("NFC", "\n".join(ordered_lines))
    if len(truth) < 1000:
        raise ValueError(f"{name}: short reference text ({len(truth)} chars)")
    return orig_size, truth, total_lines


def verify_archive(zip_path: Path) -> None:
    raw = zip_path.read_bytes()
    md5 = hashlib.md5(raw).hexdigest()
    sha256 = hashlib.sha256(raw).hexdigest()
    if md5 != ARCHIVE_MD5:
        raise ValueError(f"MD5 mismatch on {zip_path}: got {md5}, expected {ARCHIVE_MD5}")
    if sha256 != ARCHIVE_SHA256:
        raise ValueError(f"SHA-256 mismatch on {zip_path}: got {sha256}, expected {ARCHIVE_SHA256}")


def stage(zip_path: Path, out_dir: Path) -> list[dict]:
    verify_archive(zip_path)
    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)

    rows: list[dict] = []
    with zipfile.ZipFile(zip_path) as zf:
        train_set = {line.strip() for line in zf.read("pinkas_dataset/train_set.txt").decode("utf-8").splitlines() if line.strip()}
        test_set = {line.strip() for line in zf.read("pinkas_dataset/test_set.txt").decode("utf-8").splitlines() if line.strip()}
        for idx, stem in enumerate(CLEAN_STEMS, start=1):
            xml_member = f"{ZIP_PREFIX}{stem}.xml"
            jpg_member = f"{ZIP_PREFIX}{stem}.jpg"
            raw_xml = zf.read(xml_member)
            raw_img = zf.read(jpg_member)

            orig_size, truth_text, line_count = parse_pagexml_bytes(raw_xml, f"{stem}.xml")
            with Image.open(BytesIO(raw_img)) as scan:
                width, height = scan.size
                if scan.format != "JPEG" or (width, height) != orig_size:
                    raise ValueError(
                        f"{stem}: image mismatch format={scan.format} size={width}x{height} vs xml={orig_size}"
                    )
                scan.load()

            pid = _page_id(stem)
            out_stem = pages_dir / f"{SOURCE}__{pid}"
            dst_img = out_stem.with_suffix(".jpg")
            dst_txt = out_stem.with_suffix(".txt")
            dst_img.write_bytes(raw_img)
            truth_bytes = (truth_text + "\n").encode("utf-8")
            dst_txt.write_bytes(truth_bytes)

            xml_name = f"{stem}.xml"
            split = "test" if xml_name in test_set else ("train" if xml_name in train_set else "unspecified")

            rows.append(
                {
                    "stratum": "N55",
                    "track": "depth",
                    "source": SOURCE,
                    "page_id": pid,
                    "source_page": idx,
                    "source_filename": f"{stem}.jpg",
                    "source_pagexml": xml_name,
                    "source_pagexml_sha256": hashlib.sha256(raw_xml).hexdigest(),
                    "source_archive_sha256": ARCHIVE_SHA256,
                    "upstream_split": split,
                    "collection": "Frankfurt am Main Jewish Community Pinkas (The Pinkas Dataset, ICDAR 2019 / Zenodo 3569694)",
                    "language": "Hebrew",
                    "script": "Hebr",
                    "era": "17th century (1640–1675)",
                    "document_date": "1640–1675",
                    "publication_city": "Frankfurt am Main",
                    "publication_country": "Germany",
                    "kind": "Early modern cursive Hebrew communal minute book (pinkas)",
                    "item_url": ZENODO_RECORD_URL,
                    "image_url": f"{ARCHIVE_URL}#{jpg_member}",
                    "reference_url": f"{ZENODO_RECORD_URL}#{xml_member}",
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
    parser.add_argument("zip_path", type=Path, help="Path to downloaded pinkas_dataset.zip")
    parser.add_argument("out_dir", type=Path, help="Staging directory (e.g. W52.bench-expand-depth-n55-pinkas-hebrew)")
    args = parser.parse_args()
    stage(args.zip_path, args.out_dir)


if __name__ == "__main__":
    main()
