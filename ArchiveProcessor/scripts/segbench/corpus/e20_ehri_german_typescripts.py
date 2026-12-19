#!/usr/bin/env python3
"""Freeze 40 full-page German archival typescripts (1938–1946) from the EHRI Multilingual Dataset.

Pulls untouched human-verified ALTO v4 XMLs and JPEG scans from FloChiff/ehri-dataset (data/german,
European Holocaust Research Infrastructure, CC BY 4.0). Of 56 pages in the repository, 41 pass the
completeness and script-purity rule (no empty lines, >=12 lines, >=500 chars, <=140 chars/line,
pure Latin alphabetic characters — skipping 2 short trailing pages and 13 pages whose XML carries
Cyrillic homoglyphs Ӓ/ӓ/ӧ in place of Latin Ä/ä/ö). Forty pages are drawn evenly across the 41
qualifying pages, spanning BeGrenzte Flucht (1938), Die Nisko-Deportationen (1939), and Early
Holocaust Testimony (Jewish Museum in Prague & Wiener Holocaust Library, 1938–1946).
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
from pathlib import Path
import re
import unicodedata
import urllib.request
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus

REPO_RAW = "https://raw.githubusercontent.com/FloChiff/ehri-dataset/main"
REPO_WEB = "https://github.com/FloChiff/ehri-dataset/blob/main"
SOURCE = "ehri-german-typescripts"
N_PAGES = 40
MIN_LINES, MIN_CHARS, MAX_LINE = 12, 500, 140
ALTO_NS = {"a": "http://www.loc.gov/standards/alto/ns-v4#"}

LICENCE = (
    "EHRI Multilingual Dataset (European Holocaust Research Infrastructure / Floriane Chiffoleau, "
    "Michal Frankl, Wolfgang Schellenbacher, Magdalena Sedlická, Christine Schmidt, Daniela "
    "Bartáková et al.; FloChiff/ehri-dataset): Creative Commons Attribution 4.0 International (CC BY 4.0)."
)
CONVENTION = (
    "Full single-page scan of a 1938–1946 German archival typescript from the EHRI Online Editions "
    "(BeGrenzte Flucht, Die Nisko-Deportationen, and Early Holocaust Testimony). Read lines top to "
    "bottom (tie-breaking left to right), preserving original German orthography (including ß, "
    "umlauts, typewriter digraphs ae/oe/ue, and spaced emphasis), punctuation, and archival notation "
    "as transcribed in the published ALTO v4 XML; marginal handwritten additions and struck-out text "
    "are excluded per EHRI guidelines."
)
CONTAMINATION = (
    "Not a CHURRO-DS upstream corpus (verified against pinned CHURRO-DS cbeaba69). Exclude the "
    "EHRI Kraken models trained on this dataset (german_nfd_9791.mlmodel and ehri_nfd_9720.mlmodel) "
    "and any other EHRI-dataset-trained model from scoring on E20. See the E20 pre-freeze CHURRO-DS audit."
)


def parse_alto(path: Path) -> tuple[tuple[int, int], str, list[str]]:
    root = ET.parse(path).getroot()
    page = root.find(".//a:Page", ALTO_NS)
    size = (int(page.attrib["WIDTH"]), int(page.attrib["HEIGHT"]))
    img_name = (
        root.findtext(".//a:sourceImageInformation/a:fileName", default="", namespaces=ALTO_NS) or ""
    ).strip()
    lines: list[tuple[float, float, str]] = []
    for tl in page.findall(".//a:TextLine", ALTO_NS):
        lv = float(tl.attrib.get("VPOS", 0))
        lh = float(tl.attrib.get("HPOS", 0))
        txt = " ".join(s.attrib.get("CONTENT", "") for s in tl.findall("./a:String", ALTO_NS)).strip()
        lines.append((lv, lh, txt))
    lines.sort(key=lambda x: (x[0], x[1]))
    return size, img_name, [t for _, _, t in lines]


def is_clean(lines: list[str]) -> bool:
    if not (
        bool(lines)
        and all(lines)
        and len(lines) >= MIN_LINES
        and sum(map(len, lines)) >= MIN_CHARS
        and max(map(len, lines)) <= MAX_LINE
    ):
        return False
    return all(
        "LATIN" in unicodedata.name(ch, "")
        for line in lines
        for ch in line
        if ch.isalpha()
    )


def subcorpus_info(stem: str) -> tuple[str, str, str, str, str]:
    m = re.search(r"(\d{4})(\d{2})(\d{2})", stem)
    if stem.startswith("EHRI-BF-"):
        doc_date = f"{m.group(1)}-{m.group(2)}-{m.group(3)}" if m else "1938"
        return (
            "EHRI Online Editions — BeGrenzte Flucht (Austrian/Czechoslovak border & security reports, 1938)",
            doc_date,
            "Vienna",
            "Austria",
            "Typewritten German archival report (BeGrenzte Flucht, 1938)",
        )
    if stem.startswith("EHRI-NISKO-"):
        doc_date = f"{m.group(1)}-{m.group(2)}-{m.group(3)}" if m else "1939"
        return (
            "EHRI Online Editions — Die Nisko-Deportationen (IKG Vienna & Nisko reports, 1939)",
            doc_date,
            "Vienna",
            "Austria",
            "Typewritten German archival deportation report (Die Nisko-Deportationen, 1939)",
        )
    if stem.startswith("EHRI-ET-JMP"):
        return (
            "EHRI Online Editions — Early Holocaust Testimony (Jewish Museum in Prague, 1945–1946)",
            "1945–1946",
            "Prague",
            "Czechoslovakia",
            "Typewritten German archival testimony protocol (Early Holocaust Testimony, 1945–1946)",
        )
    return (
        "EHRI Online Editions — Early Holocaust Testimony (Wiener Holocaust Library, London, 1938–1946)",
        "1938–1946",
        "London",
        "United Kingdom",
        "Typewritten German eyewitness testimony (Wiener Holocaust Library / Early Holocaust Testimony, 1938–1946)",
    )


def stage(xml_dir: Path, out_dir: Path) -> list[dict]:
    qualifying: list[tuple[Path, tuple[int, int], str, list[str]]] = []
    for p in sorted(xml_dir.glob("*.xml")):
        size, img_name, lines = parse_alto(p)
        if is_clean(lines):
            qualifying.append((p, size, img_name, lines))

    n = len(qualifying)
    if n < N_PAGES:
        raise RuntimeError(f"Only {n} clean pages found, need {N_PAGES}")
    picks = [qualifying[round(i * (n - 1) / (N_PAGES - 1))] for i in range(N_PAGES)]
    assert len({p[0].name for p in picks}) == N_PAGES

    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    img_cache = xml_dir.parent / "tmp-ehri-german-img"
    img_cache.mkdir(parents=True, exist_ok=True)

    def ensure_img(item: tuple[Path, tuple[int, int], str, list[str]]) -> tuple[str, Path]:
        xml_p, _size, img_name, _lines = item
        fn = xml_p.stem + ".jpg"
        dst = img_cache / fn
        if not dst.exists() or dst.stat().st_size == 0:
            url = f"{REPO_RAW}/data/german/{fn}"
            req = urllib.request.Request(url, headers={"User-Agent": "ArchiveSuite-Bench/1.0"})
            with urllib.request.urlopen(req, timeout=120) as r:
                dst.write_bytes(r.read())
        return fn, dst

    with ThreadPoolExecutor(max_workers=6) as ex:
        img_paths = list(ex.map(ensure_img, picks))

    rows = []
    for idx, ((xml_p, size, _img_name, lines), (fn, src_img)) in enumerate(
        zip(picks, img_paths), start=1
    ):
        with Image.open(src_img) as im:
            if im.format != "JPEG" or im.size != size:
                raise ValueError(f"{fn}: image mismatch {im.format} {im.size} vs alto {size}")
            im.load()
        pid = xml_p.stem
        stem = pages_dir / f"{SOURCE}__{pid}"
        stem.with_suffix(".jpg").write_bytes(src_img.read_bytes())
        truth = unicodedata.normalize("NFC", "\n".join(lines))
        stem.with_suffix(".txt").write_bytes((truth + "\n").encode("utf-8"))
        xml_bytes = xml_p.read_bytes()
        collection, doc_date, city, country, kind = subcorpus_info(pid)
        rows.append(
            {
                "stratum": "E20",
                "track": "depth",
                "source": SOURCE,
                "page_id": pid,
                "source_page": idx,
                "source_filename": fn,
                "source_altoxml": xml_p.name,
                "source_altoxml_sha256": hashlib.sha256(xml_bytes).hexdigest(),
                "collection": collection,
                "language": "German",
                "script": "Latn",
                "era": "1938–1946 (WWII & postwar German archival typescripts)",
                "document_date": doc_date,
                "publication_city": city,
                "publication_country": country,
                "kind": kind,
                "item_url": f"{REPO_WEB}/data/german/{fn}",
                "image_url": f"{REPO_RAW}/data/german/{fn}",
                "reference_url": f"{REPO_RAW}/data/german/{xml_p.name}",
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
    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    print(f"{n} clean pages; staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print("source-pairs.jsonl sha256:", corpus.sha256(out_dir / "source-pairs.jsonl"))
    return rows


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("xml_dir", type=Path)
    ap.add_argument("out_dir", type=Path)
    a = ap.parse_args()
    stage(a.xml_dir, a.out_dir)


if __name__ == "__main__":
    main()
