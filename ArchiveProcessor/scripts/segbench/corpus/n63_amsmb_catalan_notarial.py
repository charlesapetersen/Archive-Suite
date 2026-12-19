#!/usr/bin/env python3
"""Freeze 28 medieval notarial charters on parchment (1208–1499, Catalonia) from AMSMB HTR.

Pulls untouched human-transcribed PAGE-XML (`MainZone`) and JPEG scans from the official
`test` (16) and `validation` (12) splits of AMSMB HTR (Coll Ardanuy, Berganzo-Besga, Sarobe,
& Cuadrada, ICDAR 2025; BSC Dataverse `perma:BSC/0VB0MC`, CC BY-SA 4.0). The `train` split
(60 charters) is never used.

Selection rule (fixed, non-text): keep every `test` or `validation` charter whose `MainZone`
text has no bracketed lacunae/editorial restorations (`[` / `]`), no empty lines, and no stray
non-Latin-script characters (excluding `AMSMB_C1-F2-04`, which contains stray `U+1455` `ᑕ`
instead of `C`). Yields 28 clean parchment charters (1208–1499 CE, 938 lines, 179,975 chars).
"""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import shutil
import unicodedata
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus

DATAVERSE_PID = "perma:BSC/0VB0MC"
DATASET_URL = f"https://dataverse.bsc.es/citation?persistentId={DATAVERSE_PID}"
FILE_URL = "https://dataverse.bsc.es/api/access/datafile/{fid}"
SOURCE = "amsmb-catalan-notarial-1208-1499"
STRATUM = "N63"
ALLOWED_SPLITS = ("test", "validation")
ALLOWED_EXTRA_CHARS = set("’“”–—…")

LICENCE = (
    "AMSMB HTR (Mariona Coll Ardanuy, Coral Cuadrada, Ramon Sarobe; Barcelona Supercomputing Center, "
    "Arxiu dels Marquesos de Santa Maria de Barberà, Arxiu Municipal de Vilassar de Dalt; "
    "BSC Dataverse perma:BSC/0VB0MC, ICDAR 2025): Creative Commons Attribution-ShareAlike 4.0 "
    "International (CC BY-SA 4.0)."
)
CONVENTION = (
    "Full single-page scan of a medieval parchment notarial charter (1208–1499 CE) from the "
    "Arxiu dels Marquesos de Santa Maria de Barberà (Catalonia, Spain), written primarily in "
    "Medieval Latin with Medieval Catalan vernacular clauses and names. Read all `MainZone` "
    "text lines top-to-bottom (regions ordered by `(min_y, min_x)`, lines by baseline/bbox "
    "`(center_y, min_x)`), excluding later archival endorsement stamps in `MarginTextZone`. "
    "Semi-diplomatic transcription with abbreviations expanded, NFC-normalized, verbatim."
)
CONTAMINATION = (
    "Not a CHURRO-DS upstream corpus (verified against pinned CHURRO-DS cbeaba69). "
    "Uses only the official `test` (16) and `validation` (12) splits; the 60-page `train` split "
    "is untouched. Exclude any HTR model trained on AMSMB HTR (ICDAR 2025) from scoring on N63."
)


def _coords_bounds(elem: ET.Element | None, ns: str) -> tuple[int, int, int, int]:
    if elem is None:
        return (0, 0, 0, 0)
    coords = elem.find(f"{{{ns}}}Coords") if ns else elem.find("Coords")
    if coords is None or not coords.attrib.get("points"):
        return (0, 0, 0, 0)
    pts = []
    for pair in coords.attrib["points"].split():
        parts = pair.split(",")
        if len(parts) == 2:
            pts.append((int(float(parts[0])), int(float(parts[1]))))
    if not pts:
        return (0, 0, 0, 0)
    xs = [x for x, _ in pts]
    ys = [y for _, y in pts]
    return (min(xs), min(ys), max(xs), max(ys))


def _line_sort_key(tl: ET.Element, ns: str) -> tuple[float, int]:
    bl = tl.find(f"{{{ns}}}Baseline") if ns else tl.find("Baseline")
    if bl is not None and bl.attrib.get("points"):
        pts = []
        for pair in bl.attrib["points"].split():
            parts = pair.split(",")
            if len(parts) == 2:
                pts.append((int(float(parts[0])), int(float(parts[1]))))
        if pts:
            avg_y = sum(y for _, y in pts) / len(pts)
            min_x = min(x for x, _ in pts)
            return (avg_y, min_x)
    x0, y0, _, y1 = _coords_bounds(tl, ns)
    return ((y0 + y1) / 2.0, x0)


def extract_mainzone_lines(xml_path: Path) -> tuple[list[str], int, int]:
    root = ET.parse(xml_path).getroot()
    ns = root.tag.split("}")[0][1:] if root.tag.startswith("{") else ""
    page = root.find(f"{{{ns}}}Page") if ns else root.find("Page")
    if page is None:
        raise ValueError(f"{xml_path.name}: missing <Page>")
    pw = int(page.attrib.get("imageWidth", 0))
    ph = int(page.attrib.get("imageHeight", 0))
    trs = page.findall(f"{{{ns}}}TextRegion") if ns else page.findall("TextRegion")
    main_regs = [tr for tr in trs if "MainZone" in tr.attrib.get("custom", "")]
    main_regs.sort(key=lambda tr: (_coords_bounds(tr, ns)[1], _coords_bounds(tr, ns)[0]))

    lines: list[str] = []
    for tr in main_regs:
        tls = tr.findall(f"{{{ns}}}TextLine") if ns else tr.findall("TextLine")
        tls.sort(key=lambda tl: _line_sort_key(tl, ns))
        for tl in tls:
            te = tl.find(f"{{{ns}}}TextEquiv") if ns else tl.find("TextEquiv")
            u = (te.find(f"{{{ns}}}Unicode") if ns else te.find("Unicode")) if te is not None else None
            txt = (u.text or "").strip() if u is not None else ""
            if not txt:
                raise ValueError(f"{xml_path.name}: empty line inside MainZone")
            lines.append(unicodedata.normalize("NFC", txt))
    return lines, pw, ph


def is_clean(lines: list[str]) -> tuple[bool, str]:
    if not lines:
        return False, "no_mainzone_lines"
    full = "\n".join(lines)
    if "[" in full or "]" in full:
        return False, "editorial_brackets"
    for ch in full:
        if ord(ch) > 0x024F and ch not in ALLOWED_EXTRA_CHARS:
            return False, f"non_latin_char_{ord(ch):#x}"
    return True, "ok"


def stage(meta_dir: Path, xml_dir: Path, img_dir: Path, out_dir: Path, keep: bool = False) -> list[dict]:
    meta_tab = meta_dir / "metadata.tab"
    meta_sha256 = hashlib.sha256(meta_tab.read_bytes()).hexdigest()
    ds = json.loads((meta_dir / "dataverse.json").read_text())
    file_map = {
        f["dataFile"]["filename"]: (f["dataFile"]["id"], f["dataFile"]["filesize"], f["dataFile"].get("md5"))
        for f in ds["data"]["latestVersion"]["files"]
    }

    with meta_tab.open(encoding="utf-8") as f:
        meta_rows = [r for r in csv.DictReader(f, delimiter="\t") if r["split"] in ALLOWED_SPLITS]
    meta_rows.sort(key=lambda r: r["reference"])

    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = Path.home() / "Library/Caches/ArchiveSuiteRehearsal/extension-v1/kept" / STRATUM
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)

    rows = []
    skipped = []
    for m in meta_rows:
        ref = m["reference"]
        xml_path = xml_dir / f"{ref}.xml"
        if not xml_path.exists():
            raise FileNotFoundError(f"Missing XML: {xml_path}")
        lines, xml_w, xml_h = extract_mainzone_lines(xml_path)
        ok, reason = is_clean(lines)
        if not ok:
            skipped.append((ref, reason))
            continue

        img_path = img_dir / f"{ref}.jpg"
        if not img_path.exists():
            raise FileNotFoundError(f"Missing JPEG: {img_path}")
        with Image.open(img_path) as im:
            if im.format != "JPEG":
                raise ValueError(f"{ref}: expected JPEG, got {im.format}")
            width, height = im.size
            if (width, height) != (xml_w, xml_h):
                raise ValueError(f"{ref}: image size {(width, height)} != PAGE-XML {(xml_w, xml_h)}")
            im.load()

        jpg_id, jpg_sz, jpg_md5 = file_map[f"{ref}.jpg"]
        if img_path.stat().st_size != jpg_sz:
            raise ValueError(f"{ref}: JPEG size {img_path.stat().st_size} != Dataverse {jpg_sz}")
        actual_md5 = hashlib.md5(img_path.read_bytes()).hexdigest()
        if jpg_md5 and actual_md5 != jpg_md5:
            raise ValueError(f"{ref}: JPEG MD5 {actual_md5} != Dataverse {jpg_md5}")

        xml_id, _, _ = file_map[f"{ref}.xml"]
        pid = ref.lower().replace("_", "-")
        truth = "\n".join(lines)

        dst_img = pages_dir / f"{SOURCE}__{pid}.jpg"
        dst_txt = pages_dir / f"{SOURCE}__{pid}.txt"
        shutil.copy2(img_path, dst_img)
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
                "source_page": len(rows) + 1,
                "source_reference": ref,
                "source_split": m["split"],
                "source_metadata_sha256": meta_sha256,
                "collection": "AMSMB HTR — Medieval Notarial Charters on Parchment (1208–1499)",
                "language": "Medieval Latin / Medieval Catalan",
                "script": "Latn",
                "era": "1208–1499 CE (medieval notarial charters on parchment)",
                "document_date": m["date"],
                "notary": m["scrivener/notary"],
                "document_type": m["type"],
                "publication_city": "Barberà del Vallès",
                "publication_country": "Spain",
                "kind": f"Medieval parchment notarial charter ({m['type']}, {m['date']})",
                "item_url": DATASET_URL,
                "image_url": FILE_URL.format(fid=jpg_id),
                "reference_url": FILE_URL.format(fid=xml_id),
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

    if len(rows) < 20:
        raise RuntimeError(f"Only {len(rows)} qualifying charters, need >= 20")

    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    digest = corpus.sha256(out_dir / "source-pairs.jsonl")
    print(f"Staged {len(rows)} pages (skipped {len(skipped)}), {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print(f"Skipped: {skipped}")
    print(f"source-pairs.jsonl sha256: {digest}")
    return rows


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("meta_dir", type=Path, help="Directory with metadata.tab and dataverse.json")
    ap.add_argument("xml_dir", type=Path, help="Directory with PAGE-XML files")
    ap.add_argument("img_dir", type=Path, help="Directory with downloaded JPEG files")
    ap.add_argument("out_dir", type=Path, help="Staging output directory")
    ap.add_argument("--keep", action="store_true", help="Copy verified pairs into extension-v1/kept/N63")
    args = ap.parse_args()
    stage(args.meta_dir, args.xml_dir, args.img_dir, args.out_dir, keep=args.keep)


if __name__ == "__main__":
    main()
