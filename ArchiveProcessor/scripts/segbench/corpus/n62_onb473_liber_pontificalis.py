#!/usr/bin/env python3
"""Freeze 40 9th-century CE Latin Caroline Minuscule folios of Liber Pontificalis (ÖNB Cod. 473, Zenodo 10610704)."""
import argparse
import hashlib
from io import BytesIO
from pathlib import Path
import shutil
import unicodedata
from urllib.parse import unquote
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image

import common as corpus
import extension_manifest as ext

ZENODO_RECORD_ID = "10610704"
ZENODO_RECORD_URL = f"https://zenodo.org/records/{ZENODO_RECORD_ID}"
ZENODO_DOI = "10.5281/zenodo.10610704"
FILES_API_PREFIX = f"https://zenodo.org/api/records/{ZENODO_RECORD_ID}/files"
SOURCE = "zenodo-htrws-onb473-liber-pontificalis"

XML_FILENAME = "Wien,_Österreichische_Nationalbibliothek_(ÖNB),_Cod__473.xml"
XML_MD5 = "0893282631fe6a7da4a3efb52660cde7"
ZIP_FILENAME = "Images Wien,_Österreichische_Nationalbibliothek_(ÖNB),_Cod__473.zip"
ZIP_MD5 = "dd93accb7e242dd6b44f122729ce6dcc"

# Deterministically selected 40 of 46 <pb>-delimited surfaces in ÖNB Cod. 473 TEI XML.
# Excluded 6 of 46 surfaces:
# - 2 early papal-list leaves lacking rubricated initials in transcription: facs_17, facs_18
# - 4 surfaces containing <unclear> spans: facs_42, facs_51, facs_52, facs_53
EXCLUDED_SURFACES = frozenset({"facs_17", "facs_18", "facs_42", "facs_51", "facs_52", "facs_53"})

TEI_NS = {"t": "http://www.tei-c.org/ns/1.0"}

LICENCE = (
    "HTR Winter School 2023/2024 - Carolingian Latin ÖNB 473 and 1239 "
    "(Cinzia Grifoni, Leon Pürstinger, Evina Stein et al., IMAFO / Austrian Academy of Sciences; "
    "Zenodo 10610704, DOI 10.5281/zenodo.10610704): Creative Commons Attribution 4.0 International (CC BY 4.0). "
    "Images sourced from Österreichische Nationalbibliothek (Cod. 473, manuscripta.at ID 12335)."
)
CONVENTION = (
    "Semi-diplomatic transcription of 9th-century CE (c. 869 CE) Latin Caroline Minuscule manuscript "
    "Wien, Österreichische Nationalbibliothek, Cod. 473 (Liber Pontificalis, Saint-Amand historical compendium) "
    "following the CMM Transcription Guidelines (Tim Geelhaar): original Latin orthography preserved "
    "(including u/v, ę e-caudata, U+2027 punctus elevatus, and U+00AC end-of-line hyphenation mark). "
    "Extracted deterministically from the Transkribus TEI XML by <pb> surface in reading order: "
    "inline <add> text is kept, <del>/<deletion> (struck-through scribal deletions) and empty <expan> are skipped "
    "(keeping <abbr> text inside <choice>), per-line whitespace is collapsed, and output is NFC-normalized."
)
CONTAMINATION = (
    "Check against pinned CHURRO-DS cbeaba69 via churro_audit_stream.py; exclude Transkribus CMM "
    "(used as guideline/seed model), CHURRO-3B, and any CHURRO-DS- or CMM-trained specialist models from scoring on N62."
)


def _verify_md5(path: Path, expected_md5: str) -> bytes:
    raw = path.read_bytes()
    actual = hashlib.md5(raw).hexdigest()
    if actual != expected_md5:
        raise ValueError(f"MD5 mismatch on {path.name}: got {actual}, expected {expected_md5}")
    return raw


def _extract_ab_lines(abs_list: list[ET.Element]) -> list[str]:
    lines: list[str] = []
    cur: list[str] = []

    def walk(el: ET.Element) -> None:
        tag = el.tag.split("}")[-1]
        if tag in ("del", "deletion", "expan"):
            if el.tail:
                cur.append(el.tail)
            return
        if tag == "lb":
            s = " ".join("".join(cur).split())
            if s:
                lines.append(s)
            cur.clear()
            if el.tail:
                cur.append(el.tail)
            return
        if el.text:
            cur.append(el.text)
        for ch in el:
            walk(ch)
        if el.tail:
            cur.append(el.tail)

    for ab in abs_list:
        walk(ab)
        s = " ".join("".join(cur).split())
        if s:
            lines.append(s)
        cur.clear()
    return lines


def parse_tei_surfaces(raw_xml: bytes) -> list[tuple[str, str, tuple[int, int], str, int]]:
    """Return list of (facs_id, image_filename, (width, height), truth_text, line_count)."""
    root = ET.fromstring(raw_xml)
    facs_map: dict[str, tuple[str, int, int]] = {}
    for surf in root.findall(".//t:facsimile/t:surface", TEI_NS):
        fid = surf.attrib.get("{http://www.w3.org/XML/1998/namespace}id", "")
        graphic = surf.find("t:graphic", TEI_NS)
        if not fid or graphic is None:
            continue
        filename = unquote(graphic.attrib.get("url", ""))
        width = int(surf.attrib["lrx"])
        height = int(surf.attrib["lry"])
        facs_map[fid] = (filename, width, height)

    body_div = root.find("t:text/t:body/t:div", TEI_NS)
    if body_div is None:
        raise ValueError("Missing TEI <text><body><div>")

    grouped: list[tuple[str, list[ET.Element]]] = []
    cur_fid: str | None = None
    cur_abs: list[ET.Element] = []
    for ch in body_div:
        tag = ch.tag.split("}")[-1]
        if tag == "pb":
            if cur_fid is not None:
                grouped.append((cur_fid, cur_abs))
            cur_fid = ch.attrib.get("facs", "").lstrip("#")
            cur_abs = []
        elif tag == "ab":
            cur_abs.append(ch)
    if cur_fid is not None:
        grouped.append((cur_fid, cur_abs))

    out: list[tuple[str, str, tuple[int, int], str, int]] = []
    for fid, abs_list in grouped:
        if fid in EXCLUDED_SURFACES:
            continue
        if fid not in facs_map:
            raise ValueError(f"Surface {fid} missing from <facsimile>")
        if any(ab.findall(".//t:unclear", TEI_NS) for ab in abs_list):
            raise ValueError(f"Surface {fid} unexpectedly contains <unclear>")
        lines = _extract_ab_lines(abs_list)
        if len(lines) < 10:
            raise ValueError(f"Surface {fid}: too few lines ({len(lines)})")
        truth = unicodedata.normalize("NFC", "\n".join(lines))
        pua = [ch for ch in truth if unicodedata.category(ch) == "Co"]
        if pua:
            raise ValueError(f"Surface {fid}: PUA code points {[hex(ord(c)) for c in pua]}")
        filename, w, h = facs_map[fid]
        out.append((fid, filename, (w, h), truth, len(lines)))

    if len(out) != 40:
        raise ValueError(f"Expected 40 surfaces, got {len(out)}")
    return out


def _page_id(filename: str) -> str:
    # "Cod. 473-0024.jpg" -> "onb473-0024"
    num = Path(filename).stem.rsplit("-", 1)[-1]
    return f"onb473-{num}"


def stage(xml_path: Path, zip_path: Path, out_dir: Path, *, keep: bool = False) -> list[dict]:
    raw_xml = _verify_md5(xml_path, XML_MD5)
    raw_zip = _verify_md5(zip_path, ZIP_MD5)
    xml_sha256 = hashlib.sha256(raw_xml).hexdigest()
    zip_sha256 = hashlib.sha256(raw_zip).hexdigest()

    surfaces = parse_tei_surfaces(raw_xml)

    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = ext.kept_root() / "N62"
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)

    rows: list[dict] = []
    with zipfile.ZipFile(BytesIO(raw_zip)) as zf:
        by_basename = {Path(n).name: n for n in zf.namelist() if not n.endswith("/")}
        for idx, (fid, filename, (expected_w, expected_h), truth_text, line_count) in enumerate(surfaces, start=1):
            if filename not in by_basename:
                raise ValueError(f"{fid}: {filename!r} not found in {ZIP_FILENAME}")
            raw_img = zf.read(by_basename[filename])
            with Image.open(BytesIO(raw_img)) as scan:
                width, height = scan.size
                if scan.format != "JPEG" or (width, height) != (expected_w, expected_h):
                    raise ValueError(
                        f"{fid} ({filename}): image mismatch format={scan.format} size={width}x{height} vs xml={expected_w}x{expected_h}"
                    )
                scan.load()

            pid = _page_id(filename)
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
                    "stratum": "N62",
                    "track": "breadth",
                    "source": SOURCE,
                    "page_id": pid,
                    "source_page": idx,
                    "source_surface": fid,
                    "source_filename": filename,
                    "source_tei_xml": XML_FILENAME,
                    "source_tei_xml_md5": XML_MD5,
                    "source_tei_xml_sha256": xml_sha256,
                    "source_zip": ZIP_FILENAME,
                    "source_zip_md5": ZIP_MD5,
                    "source_zip_sha256": zip_sha256,
                    "collection": "Österreichische Nationalbibliothek, Cod. 473 (Liber Pontificalis; HTR Winter School 2023/2024)",
                    "language": "Latin",
                    "script": "Latn",
                    "era": "9th century CE (c. 869 CE)",
                    "document_date": "c. 869 CE",
                    "publication_city": "Saint-Amand (held in Vienna)",
                    "publication_country": "France",
                    "kind": "Non-scriptural historical chronicle (Liber Pontificalis, Caroline Minuscule)",
                    "item_url": "https://manuscripta.at/?ID=12335",
                    "image_url": f"{FILES_API_PREFIX}/{ZIP_FILENAME}/content#{filename}",
                    "reference_url": f"{FILES_API_PREFIX}/{XML_FILENAME}/content",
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
    print(f"Staged {len(rows)} folios, {sum(r['truth_lines'] for r in rows)} lines, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print(f"source-pairs.jsonl sha256: {digest}")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("xml_path", type=Path, help=f"Path to {XML_FILENAME}")
    parser.add_argument("zip_path", type=Path, help=f"Path to {ZIP_FILENAME}")
    parser.add_argument("out_dir", type=Path, help="Staging directory")
    parser.add_argument("--keep", action="store_true", help="Copy verified pairs into extension-v1/kept/N62")
    args = parser.parse_args()
    stage(args.xml_path, args.zip_path, args.out_dir, keep=args.keep)


if __name__ == "__main__":
    main()
