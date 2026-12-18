#!/usr/bin/env python3
"""Freeze 40 full-page 19th/early-20th-c. Norwegian handwritten letter/diary pages from NorHand v3 test split (Zenodo 10255840).

The deposit is an 11.7 GB zip; only `test/` members are needed. Pass a directory holding the extracted `test/`
folder (images/, page/, metadata_test.csv), e.g. fetched by HTTP range requests from the zip's central directory.
"""
import argparse
import csv
import hashlib
from pathlib import Path
import unicodedata
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus

ZENODO_RECORD_URL = "https://zenodo.org/records/10255840"
ZENODO_DOI = "10.5281/zenodo.10255840"
ARCHIVE_URL = f"{ZENODO_RECORD_URL}/files/norhand_v3.zip"
SOURCE = "zenodo-norhand-v3-norwegian-letters"
N_PAGES = 40
MIN_LINES, MIN_CHARS, MAX_LINE = 15, 400, 200
# Test-split pages whose Digimanus id also appears as a CHURRO-DS train row (pinned cbeaba69 metadata audit):
# dropped before the draw so no frozen page is a known CHURRO-DS training page.
CHURRO_ID_OVERLAP = {"208401", "25418", "65922"}

LICENCE = (
    "NorHand v3 (Beyer & Solberg, National Library of Norway; curated by Teklia; Zenodo 10255840): "
    "Creative Commons Attribution 4.0 International (CC BY 4.0)."
)
CONVENTION = (
    "Full single-page scan of a handwritten Norwegian letter or diary page (1830–1940, National Library of Norway "
    "Digimanus). Read text regions top to bottom and lines top to bottom, preserving the original spelling "
    "(Danish-Norwegian and Riksmål orthography), punctuation and capitalisation exactly as transcribed in the "
    "published PAGE XML."
)
CONTAMINATION = (
    "CHURRO-DS upstream corpus (NorHand; pulled untouched from the original Zenodo 10255840 CC BY 4.0 PAGE XML, "
    "official test split). Exclude CHURRO-3B and any CHURRO-DS-trained or NorHand-trained specialist models "
    "(e.g. Teklia / NB Transkribus 'NorHand' HTR models) from scoring on N56. See the N56 pre-freeze CHURRO-DS audit."
)


def parse_page(path: Path):
    root = ET.parse(path).getroot()
    page = root.find(".//{*}Page")
    size = (int(page.attrib["imageWidth"]), int(page.attrib["imageHeight"]))
    status = root.find(".//{*}TranskribusMetadata").attrib.get("status")
    regions = []
    for reg in page.findall("./{*}TextRegion"):
        lines = []
        for tl in reg.findall("./{*}TextLine"):
            txt = " ".join((tl.findtext("./{*}TextEquiv/{*}Unicode") or "").split())
            ys = [int(p.split(",")[1]) for p in tl.find("./{*}Coords").attrib["points"].split()]
            lines.append((sum(ys) / len(ys), txt))
        if lines:
            ys = [int(p.split(",")[1]) for p in reg.find("./{*}Coords").attrib["points"].split()]
            lines.sort(key=lambda x: x[0])
            regions.append((min(ys), [t for _, t in lines]))
    regions.sort(key=lambda x: x[0])
    lines = [t for _, ls in regions for t in ls]
    return size, status, lines


def clean(lines, date):
    return bool(date) and all(lines) and len(lines) >= MIN_LINES and sum(map(len, lines)) >= MIN_CHARS and max(map(len, lines)) <= MAX_LINE


def stage(test_dir: Path, out_dir: Path) -> list[dict]:
    meta = {r["filename"]: r for r in csv.DictReader((test_dir / "metadata_test.csv").open(encoding="utf-8"))}
    cands = []
    for fn, m in meta.items():
        if fn.removeprefix("no-nb_digimanus_").split("_")[0] in CHURRO_ID_OVERLAP:
            continue
        size, status, lines = parse_page(test_dir / "page" / (fn[:-4] + ".xml"))
        if clean(lines, m["date"]):
            cands.append((m["date"], fn, size, status, lines))
    cands.sort()
    n = len(cands)
    picks = [cands[round(i * (n - 1) / (N_PAGES - 1))] for i in range(N_PAGES)]
    assert len({p[1] for p in picks}) == N_PAGES
    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows = []
    for idx, (date, fn, size, status, lines) in enumerate(picks, start=1):
        m = meta[fn]
        src_img = test_dir / "images" / fn
        with Image.open(src_img) as im:
            if im.format != "JPEG" or im.size != size:
                raise ValueError(f"{fn}: image mismatch {im.format} {im.size} vs xml {size}")
            im.load()
        urn_id = fn.removesuffix("_0001.jpg").removeprefix("no-nb_digimanus_")
        pid = f"dm{urn_id}"
        stem = pages_dir / f"{SOURCE}__{pid}"
        raw_img = src_img.read_bytes()
        stem.with_suffix(".jpg").write_bytes(raw_img)
        truth = unicodedata.normalize("NFC", "\n".join(lines))
        stem.with_suffix(".txt").write_bytes((truth + "\n").encode("utf-8"))
        xml_bytes = (test_dir / "page" / (fn[:-4] + ".xml")).read_bytes()
        rows.append({
            "stratum": "N56", "track": "depth", "source": SOURCE, "page_id": pid, "source_page": idx,
            "source_filename": fn, "source_pagexml": fn[:-4] + ".xml",
            "source_pagexml_sha256": hashlib.sha256(xml_bytes).hexdigest(),
            "upstream_split": "test", "transkribus_status": status,
            "collection": "NorHand v3 (National Library of Norway Digimanus letters and diaries; Zenodo 10255840)",
            "language": "Norwegian", "script": "Latn", "era": f"{date[:4]} (letter/diary date)",
            "document_date": date, "publication_city": "Norway", "publication_country": "Norway",
            "kind": "Handwritten Norwegian letter or diary page",
            "author": m["author"], "item_url": m["url"], "urn": m["urn"],
            "image_url": f"{ARCHIVE_URL}#test/images/{fn}",
            "reference_url": f"{ARCHIVE_URL}#test/page/{fn[:-4]}.xml",
            "source_doi": ZENODO_DOI, "licence": LICENCE, "licence_permits_images": True,
            "publish_image": False, "convention": CONVENTION, "contamination": CONTAMINATION,
            "width": size[0], "height": size[1], "truth_lines": len(lines), "truth_chars": len(truth),
            "image_sha256": corpus.sha256(stem.with_suffix(".jpg")), "truth_sha256": corpus.sha256(stem.with_suffix(".txt")),
        })
    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    print(f"{n} clean candidates; staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print("source-pairs.jsonl sha256:", corpus.sha256(out_dir / "source-pairs.jsonl"))
    return rows


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("test_dir", type=Path)
    ap.add_argument("out_dir", type=Path)
    a = ap.parse_args()
    stage(a.test_dir, a.out_dir)


if __name__ == "__main__":
    main()
