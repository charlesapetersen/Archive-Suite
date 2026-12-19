#!/usr/bin/env python3
"""Freeze 30 full-page medieval & Renaissance Italian manuscript pages from HTRomance.

Pulls untouched human-verified SegmOnto ALTO v4 XMLs (`.chocomufin.xml`) and JPEG scans from
HTRomance-Project/medieval-italian (Zenodo DOI 10.5281/zenodo.8256728, CC BY 4.0).

To satisfy pre-freeze Check 1 (no heavily mirrored canonical classics), we exclude Dante
(`bnf-it-70`, `bnf-it-79`), Boccaccio (`bnf-it-481`, `bnf-it-583`), Marco Polo (`bnf-it-434`),
and Virgil (`bnf-it-590`). Of the remaining 31 pages across 5 non-canonical manuscripts, 30 pass
the completeness filter (`>=8` MainZone lines, `>=150` chars, skipping `bnf-it-912`
`btv1b52501692k_f14` at 102 chars):
  - `bnf-it-912`: Cataloghi di prezzi delle merci (14th c., 5 pp.)
  - `bnf-it-783`: Andrea Dandolo, Cronica (14th c., 5 pp.)
  - `bnf-it-594`: El Sinibaldo (15th c., 5 pp.)
  - `bnf-it-820`: Vita di Cola di Rienzo (et alia) (16th c., 5 pp.)
  - `bnf-it-1534`: G.B. Strozzi, Rime (16th c., 10 pp.)
"""
import argparse
import hashlib
from pathlib import Path
import unicodedata
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus

REPO_RAW = "https://raw.githubusercontent.com/HTRomance-Project/medieval-italian/main"
REPO_WEB = "https://github.com/HTRomance-Project/medieval-italian/blob/main"
SOURCE = "htromance-medieval-italian"
MIN_LINES, MIN_CHARS = 8, 150
ALTO_NS = {"a": "http://www.loc.gov/standards/alto/ns-v4#"}

MANUSCRIPTS = {
    "bnf-it-912": {
        "collection": "BnF MS it. 912 — Cataloghi di prezzi delle merci (merchant price lists, 14th c.)",
        "document_date": "14th century",
        "city": "Venice",
        "country": "Italy",
        "item_url": "https://gallica.bnf.fr/ark:/12148/btv1b52501692k",
        "kind": "Handwritten medieval Venetian/Italian merchant price catalogue (14th c.)",
    },
    "bnf-it-783": {
        "collection": "BnF MS it. 783 — Andrea Dandolo, Cronica (14th c.)",
        "document_date": "14th century",
        "city": "Venice",
        "country": "Italy",
        "item_url": "https://gallica.bnf.fr/ark:/12148/btv1b52515037r",
        "kind": "Handwritten medieval Venetian/Italian chronicle (14th c.)",
    },
    "bnf-it-594": {
        "collection": "BnF MS it. 594 — El Sinibaldo (15th c.)",
        "document_date": "15th century",
        "city": "Italy",
        "country": "Italy",
        "item_url": "https://gallica.bnf.fr/ark:/12148/btv1b8433322f",
        "kind": "Handwritten medieval Italian verse manuscript (15th c.)",
    },
    "bnf-it-820": {
        "collection": "BnF MS it. 820 — Vita di Cola di Rienzo (et alia) (16th c.)",
        "document_date": "16th century",
        "city": "Rome",
        "country": "Italy",
        "item_url": "https://gallica.bnf.fr/ark:/12148/btv1b52500670h",
        "kind": "Handwritten Renaissance Italian chronicle manuscript (16th c.)",
    },
    "bnf-it-1534": {
        "collection": "BnF MS it. 1534 — G.B. Strozzi, Rime (16th c.)",
        "document_date": "16th century",
        "city": "Florence",
        "country": "Italy",
        "item_url": "https://gallica.bnf.fr/ark:/12148/btv1b52504356m",
        "kind": "Handwritten Renaissance Italian verse manuscript (16th c.)",
    },
}

LICENCE = (
    "HTRomance Medieval Italian corpus (Thibault Clérice, Alix Chagué, Federico Boschetti, "
    "Franz Fischer, Rachele Alba, Giorgia Rubin et al.; HTRomance-Project/medieval-italian, "
    "DOI 10.5281/zenodo.8256728): Creative Commons Attribution 4.0 International (CC BY 4.0). "
    "Manuscript images via Bibliothèque nationale de France (Gallica)."
)
CONVENTION = (
    "Full single-page scan of a 14th–16th century Italian/Venetian manuscript from HTRomance "
    "(non-canonical subset: BnF it. 912, 783, 594, 820, 1534). Score MainZone lines only in "
    "top-to-bottom reading order from the SegmOnto-normalized .chocomufin.xml ALTO v4 truth "
    "(NFC-normalized; no manual edits), preserving diplomatic medieval orthography and "
    "abbreviations (e.g. ⁊, ꝑ, combining tildes, ł, đ, ¶). Exclude NumberingZone folio numbers, "
    "MarginTextZone marginalia, QuireMarksZone catchwords, and standalone DropCapitalZone initials."
)
CONTAMINATION = (
    "CHURRO-DS (pinned cbeaba69) includes this corpus as upstream `medieval-it` (30/30 exact "
    "image_byte_sha256 hits: 26 train in train-00062-of-00101, 2 dev in dev-00000-of-00003, "
    "2 test in test-00000-of-00003). Exclude CHURRO-3B, any CHURRO-DS-trained model, and "
    "HTRomance-trained Kraken models (including Generic CREMMA Medieval models if trained with "
    "this deposit) from scoring on E21. See the E21 pre-freeze CHURRO-DS audit."
)


def parse_mainzone_alto(path: Path) -> tuple[tuple[int, int], list[str]]:
    root = ET.parse(path).getroot()
    page = root.find(".//a:Page", ALTO_NS)
    size = (int(page.attrib["WIDTH"]), int(page.attrib["HEIGHT"]))
    tag_map = {
        t.attrib["ID"]: t.attrib["LABEL"]
        for t in root.findall(".//a:OtherTag", ALTO_NS)
        if "ID" in t.attrib and "LABEL" in t.attrib
    }
    lines: list[tuple[float, float, str]] = []
    for tb in page.findall(".//a:TextBlock", ALTO_NS):
        refs = tb.attrib.get("TAGREFS", "").split()
        labels = [tag_map.get(r, r) for r in refs]
        if "MainZone" not in labels:
            continue
        for tl in tb.findall("./a:TextLine", ALTO_NS):
            lv = float(tl.attrib.get("VPOS", 0))
            lh = float(tl.attrib.get("HPOS", 0))
            txt = " ".join(s.attrib.get("CONTENT", "") for s in tl.findall("./a:String", ALTO_NS)).strip()
            txt = txt.replace("\u00a0", " ")
            if txt:
                lines.append((lv, lh, txt))
    lines.sort(key=lambda x: (x[0], x[1]))
    return size, [t for _, _, t in lines]


def stage(raw_root: Path, out_dir: Path) -> list[dict]:
    data_dir = raw_root / "data"
    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows: list[dict] = []
    idx = 0
    for folder in sorted(MANUSCRIPTS):
        meta = MANUSCRIPTS[folder]
        fdir = data_dir / folder
        if not fdir.is_dir():
            raise FileNotFoundError(f"Missing folder: {fdir}")
        for xml_p in sorted(fdir.glob("*.chocomufin.xml")):
            size, lines = parse_mainzone_alto(xml_p)
            chars = sum(len(t) for t in lines)
            if len(lines) < MIN_LINES or chars < MIN_CHARS:
                print(f"SKIP {folder}/{xml_p.name}: {len(lines)} lines, {chars} chars")
                continue
            fn = xml_p.name.replace(".chocomufin.xml", ".jpg")
            src_img = fdir / fn
            if not src_img.exists():
                raise FileNotFoundError(f"Missing image: {src_img}")
            with Image.open(src_img) as im:
                if im.format != "JPEG" or im.size != size:
                    raise ValueError(f"{fn}: image mismatch {im.format} {im.size} vs alto {size}")
                im.load()
            idx += 1
            pid = f"{folder}_{src_img.stem}"
            stem = pages_dir / f"{SOURCE}__{pid}"
            stem.with_suffix(".jpg").write_bytes(src_img.read_bytes())
            truth = unicodedata.normalize("NFC", "\n".join(lines))
            stem.with_suffix(".txt").write_bytes((truth + "\n").encode("utf-8"))
            xml_bytes = xml_p.read_bytes()
            rows.append(
                {
                    "stratum": "E21",
                    "track": "depth",
                    "source": SOURCE,
                    "page_id": pid,
                    "source_page": idx,
                    "source_filename": fn,
                    "source_altoxml": xml_p.name,
                    "source_altoxml_sha256": hashlib.sha256(xml_bytes).hexdigest(),
                    "collection": meta["collection"],
                    "language": "Italian",
                    "script": "Latn",
                    "era": "14th–16th century (medieval & Renaissance Italian manuscripts)",
                    "document_date": meta["document_date"],
                    "publication_city": meta["city"],
                    "publication_country": meta["country"],
                    "kind": meta["kind"],
                    "item_url": meta["item_url"],
                    "image_url": f"{REPO_RAW}/data/{folder}/{fn}",
                    "reference_url": f"{REPO_RAW}/data/{folder}/{xml_p.name}",
                    "licence": LICENCE,
                    "licence_permits_images": True,
                    "publish_image": False,
                    "convention": CONVENTION,
                    "contamination": CONTAMINATION,
                    "width": size[0],
                    "height": size[1],
                    "truth_lines": len(lines),
                    "truth_chars": len(truth),
                    "image_sha256": corpus.sha256(stem.with_suffix(".jpg")),
                    "truth_sha256": corpus.sha256(stem.with_suffix(".txt")),
                }
            )
    if len(rows) < 20:
        raise RuntimeError(f"Only {len(rows)} qualifying pages, need >=20")
    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    print(f"Staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print("source-pairs.jsonl sha256:", corpus.sha256(out_dir / "source-pairs.jsonl"))
    return rows


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("raw_root", type=Path)
    ap.add_argument("out_dir", type=Path)
    a = ap.parse_args()
    stage(a.raw_root, a.out_dir)


if __name__ == "__main__":
    main()
