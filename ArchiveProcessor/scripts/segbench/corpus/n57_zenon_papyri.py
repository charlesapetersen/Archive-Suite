#!/usr/bin/env python3
"""Freeze 21 Ptolemaic Greek documentary papyri from the Zenon archive (D-Scribes, Zenodo 6565706)."""
import argparse
import hashlib
from io import BytesIO
from pathlib import Path
import re
import shutil
import unicodedata
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus
import extension_manifest as ext

ZENODO_RECORD_ID = "6565706"
ZENODO_RECORD_URL = f"https://zenodo.org/records/{ZENODO_RECORD_ID}"
ZENODO_DOI = "10.5281/zenodo.6565706"
FILES_API_PREFIX = f"https://zenodo.org/api/records/{ZENODO_RECORD_ID}/files"
SOURCE = "zenodo-dscribes-zenon-papyri"

# Deterministically selected 21 of 27 JPG+PageXML pairs in Zenodo 6565706 (5 additional JPGs have no XML).
# Excluded 6 of 27 pairs:
# - 2 fragments below the 80-character floor: P.Cair.Zen.III.59411 (51 chars), P.Cair.Zen.III.59420 (35 chars)
# - 4 papyri containing Private Use Area (Unicode category Co) numeral glyphs:
#   P.Cair.Zen.II.59263r (U+E600), P.Cair.Zen.III.59377 (U+E6C2, U+E790),
#   P.Cair.Zen.III.59418 (U+E6C2, U+E790), P.Cair.Zen.III.59433 (U+E6C2, U+E790)
PINNED_PAPYRI = (
    ("P.Cair.Zen.III.59376", "ab8aacdfebec02b3562e6585007284e6", "fbb5591f0acc36c81187ed414646f2bc"),
    ("P.Cair.Zen.III.59381r", "ee55c49347e7d8ecfbb30956bbfc2ad6", "7c728db103b02997591b832544813d0a"),
    ("P.Cair.Zen.III.59390r", "08d4bd50dc28fe5ae8b1602367c99709", "d4caf1d65f9224f122fe3d937e49c29a"),
    ("P.Cair.Zen.III.59391", "9ed247376d8e93cee2eac7723f57b54d", "12c983f8e3018be1e2d6351ea3de760d"),
    ("P.Cair.Zen.III.59392", "1b9701ce23ad40c8ef03190e4f9502f8", "f17220ef65b61639d4faaa48f506650c"),
    ("P.Cair.Zen.III.59408", "7d0483699cff752962aceb47ddb74dd3", "152c1a4d5eddac635f8a470e7419ac77"),
    ("P.Cair.Zen.III.59409", "791fae2286e176b9d04a5d112605f676", "3d35a5fdece23a87d59eb1985978e808"),
    ("P.Cair.Zen.III.59412", "a649eb164ba4765511b4ad016a20db18", "7b796e5bdc2dce2a386f3bd754de4adb"),
    ("P.Cair.Zen.III.59414r", "45562a64ce126a65b5351f506f167a3b", "7540f3b4cad35fd49c596a4c19a7df9c"),
    ("P.Cair.Zen.III.59416r", "07bce45f7eaa20479a4b8866ab79c3cb", "df480299b3d9d1eee7fd02b4c30ee481"),
    ("P.Cair.Zen.III.59419", "18781a51b55415837c731c9d4af9342d", "d1b9020aa22ce78db7368799e02387df"),
    ("P.Cair.Zen.III.59422", "00a05de1e8e8318b8f7a0c2662da3ece", "27a94a82e81d6d05ff52ee631fa999a4"),
    ("P.Cair.Zen.III.59423", "b13034de0c925b992270833f0414c1db", "f8c5a2b2600b8924f65f14eed3f183e9"),
    ("P.Cair.Zen.III.59425", "02b4039542630c0e40a8c45110c209c1", "71a205d546554a62e19cd51239e672db"),
    ("P.Cair.Zen.III.59426", "ca767621e22e14d96be93f43e2ca8c4b", "2e40da955e00603f67a7951a7b1183b5"),
    ("P.Cair.Zen.III.59428", "cdffa1fd575e8deaab374fd5b8d6a1f9", "4d053f6eac85ed0dc8a81f9a817c3290"),
    ("P.Cair.Zen.III.59429", "2779f9623734c2ef07f5b026691116b1", "37988ca4a2f247c016bf2e11ac76c706"),
    ("P.Cair.Zen.III.59430r", "b5866ba4d3108a4804a774301caf5d26", "48d2355c613ba02c2fe9471cd79906e5"),
    ("P.Cair.Zen.III.59431", "aeb6f8a60b8c40951d18f535972303dd", "660e86bdb601fc9064b32acc2854120a"),
    ("P.Cair.Zen.III.59432r", "5445999cceb46791ca7b831c4b83772e", "4706ef7f47d15ad07f543a61db2b7538"),
    ("P.Cair.Zen.III.59434", "8aec800010e77b65862492eb657543a7", "d345242b2a92122c85369c896586a340"),
)

LICENCE = (
    "Ground-Truthed Data Set of Zenon Papyri for Handwritten Text Recognition "
    "(Isabelle Marthot-Santaniello & Tobias Hodel, D-Scribes, Universities of Basel and Bern; "
    "Zenodo 6565706, DOI 10.5281/zenodo.6565706): Creative Commons Attribution 4.0 International (CC BY 4.0)."
)
CONVENTION = (
    "Diplomatic transcription of 3rd-century BCE Ptolemaic Greek documentary papyri from the Zenon archive "
    "(Philadelphia, Fayum, Egypt) in original-script Greek Unicode (no transliteration, scriptio continua and "
    "lunate sigma preserved as transcribed in the D-Scribes Transkribus PAGE XML, without editorial restorations). "
    "Read text regions in PAGE XML ReadingOrder and lines top to bottom within each region; internal multi-space "
    "lacuna runs within a line are deterministically collapsed to single spaces and text is NFC-normalized. "
    "Ignore modern museum inventory labels and scale rulers outside the papyrus text."
)
CONTAMINATION = (
    "CHURRO-DS upstream corpus (papyri, 26 rows in CHURRO-DS; pulled untouched from original Zenodo 6565706 "
    "CC BY 4.0 PAGE XML). Exclude CHURRO-3B and any CHURRO-DS-trained or D-Scribes Zenon-trained specialist "
    "models from scoring on N57. See the N57 pre-freeze CHURRO-DS audit."
)

READING_ORDER_RE = re.compile(r"readingOrder\s*\{\s*index\s*:\s*(\d+)\s*;")


def _page_id(stem: str) -> str:
    # "P.Cair.Zen.III.59412" -> "pcz-59412"
    return "pcz-" + stem.rsplit(".", 1)[-1].lower()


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
                raise ValueError(f"{name}: untranscribed empty TextLine in {reg.attrib.get('id')}")
            pua = [ch for ch in cleaned if unicodedata.category(ch) == "Co"]
            if pua:
                raise ValueError(f"{name}: PUA code point {[hex(ord(c)) for c in pua]} in {tl.attrib.get('id')}")
            ordered_lines.append(cleaned)

    if len(ordered_lines) < 4:
        raise ValueError(f"{name}: too few transcribed lines ({len(ordered_lines)})")
    truth = unicodedata.normalize("NFC", "\n".join(ordered_lines))
    if len(truth) < 80:
        raise ValueError(f"{name}: short reference text ({len(truth)} chars)")
    return orig_size, truth, len(ordered_lines)


def _verify_md5(path: Path, expected_md5: str) -> bytes:
    raw = path.read_bytes()
    actual = hashlib.md5(raw).hexdigest()
    if actual != expected_md5:
        raise ValueError(f"MD5 mismatch on {path.name}: got {actual}, expected {expected_md5}")
    return raw


def stage(download_dir: Path, out_dir: Path, *, keep: bool = False) -> list[dict]:
    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = ext.kept_root() / "N57"
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)

    rows: list[dict] = []
    for idx, (stem, jpg_md5, xml_md5) in enumerate(PINNED_PAPYRI, start=1):
        jpg_name = f"{stem}.jpg"
        xml_name = f"{stem}.xml"
        raw_img = _verify_md5(download_dir / jpg_name, jpg_md5)
        raw_xml = _verify_md5(download_dir / xml_name, xml_md5)

        orig_size, truth_text, line_count = parse_pagexml_bytes(raw_xml, xml_name)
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
        dst_txt.write_bytes((truth_text + "\n").encode("utf-8"))
        if keep:
            shutil.copy2(dst_img, kept_dir / dst_img.name)
            shutil.copy2(dst_txt, kept_dir / dst_txt.name)

        rows.append(
            {
                "stratum": "N57",
                "track": "breadth",
                "source": SOURCE,
                "page_id": pid,
                "source_page": idx,
                "source_filename": jpg_name,
                "source_pagexml": xml_name,
                "source_pagexml_md5": xml_md5,
                "source_pagexml_sha256": hashlib.sha256(raw_xml).hexdigest(),
                "source_image_md5": jpg_md5,
                "collection": "Zenon Archive Greek Documentary Papyri (D-Scribes, Zenodo 6565706)",
                "language": "Ancient Greek",
                "script": "Grek",
                "era": "3rd century BCE (c. 260–240 BCE)",
                "document_date": "3rd century BCE",
                "publication_city": "Philadelphia (Fayum)",
                "publication_country": "Egypt",
                "kind": "Documentary Greek papyrus (Ptolemaic Egypt)",
                "item_url": ZENODO_RECORD_URL,
                "image_url": f"{FILES_API_PREFIX}/{jpg_name}/content",
                "reference_url": f"{FILES_API_PREFIX}/{xml_name}/content",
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
    print(f"Staged {len(rows)} papyri, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print(f"source-pairs.jsonl sha256: {digest}")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("download_dir", type=Path, help="Directory with downloaded Zenodo 6565706 files")
    parser.add_argument("out_dir", type=Path, help="Staging directory")
    parser.add_argument("--keep", action="store_true", help="Copy verified pairs into extension-v1/kept/N57")
    args = parser.parse_args()
    stage(args.download_dir, args.out_dir, keep=args.keep)


if __name__ == "__main__":
    main()
