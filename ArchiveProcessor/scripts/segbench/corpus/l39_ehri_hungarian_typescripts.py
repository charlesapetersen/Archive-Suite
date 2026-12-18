#!/usr/bin/env python3
"""Freeze 30 full-page Hungarian archival typescripts (1945–1946) from the EHRI Multilingual Dataset.

Pulls untouched human-verified ALTO v4 XMLs and JPEG scans from FloChiff/ehri-dataset (data/hungarian,
European Holocaust Research Infrastructure, CC BY 4.0). All 30 pages pass the completeness rule
(no empty lines, >=12 lines, >=500 chars), so all are frozen: ten DEGOB survivor-testimony protocols
(1945–1946) held at the Hungarian Jewish Archives, Budapest.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
from pathlib import Path
import unicodedata
import urllib.request
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus

REPO_RAW = "https://raw.githubusercontent.com/FloChiff/ehri-dataset/main"
REPO_WEB = "https://github.com/FloChiff/ehri-dataset/blob/main"
SOURCE = "ehri-hungarian-typescripts"
N_PAGES = 30
MIN_LINES, MIN_CHARS, MAX_LINE = 12, 500, 140
ALTO_NS = {"a": "http://www.loc.gov/standards/alto/ns-v4#"}

LICENCE = (
    "EHRI Multilingual Dataset (European Holocaust Research Infrastructure / Floriane Chiffoleau, "
    "Michal Frankl, Magdalena Sedlická, Daniela Bartáková et al.; FloChiff/ehri-dataset): "
    "Creative Commons Attribution 4.0 International (CC BY 4.0)."
)
CONVENTION = (
    "Full single-page scan of a 1945–1946 Hungarian typewritten survivor-testimony protocol (DEGOB, "
    "Hungarian Jewish Archives, Budapest; EHRI Early Holocaust Testimony). Read lines top to bottom "
    "(tie-breaking left to right), preserving original Hungarian orthography (including long "
    "double-acute ő/ű), punctuation and capitalisation as transcribed in the published ALTO v4 XML; "
    "marginal handwritten additions and struck-out text are excluded per EHRI guidelines."
)
CONTAMINATION = (
    "Not a CHURRO-DS upstream corpus (verified against pinned CHURRO-DS cbeaba69). Exclude the "
    "EHRI Kraken models trained on this dataset (the Hungarian model in its models/ folder and ehri_nfd_9720.mlmodel) "
    "and any other EHRI-dataset-trained model from scoring on L39. See the L39 pre-freeze CHURRO-DS audit."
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
    return (
        bool(lines)
        and all(lines)
        and len(lines) >= MIN_LINES
        and sum(map(len, lines)) >= MIN_CHARS
        and max(map(len, lines)) <= MAX_LINE
    )


def subcorpus_info(stem: str) -> tuple[str, str, str]:
    return (
        "EHRI Online Editions — Early Holocaust Testimony (DEGOB protocols, Hungarian Jewish Archives, Budapest, 1945–1946)",
        "1945–1946",
        "Typewritten Hungarian survivor-testimony protocol (DEGOB, 1945–1946)",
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
    img_cache = xml_dir.parent / "tmp-ehri-hungarian-img"
    img_cache.mkdir(parents=True, exist_ok=True)

    def ensure_img(item: tuple[Path, tuple[int, int], str, list[str]]) -> tuple[str, Path]:
        xml_p, _size, img_name, _lines = item
        fn = xml_p.stem + ".jpg"
        dst = img_cache / fn
        if not dst.exists() or dst.stat().st_size == 0:
            url = f"{REPO_RAW}/data/hungarian/{fn}"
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
        collection, doc_date, kind = subcorpus_info(pid)
        rows.append(
            {
                "stratum": "L39",
                "track": "depth",
                "source": SOURCE,
                "page_id": pid,
                "source_page": idx,
                "source_filename": fn,
                "source_altoxml": xml_p.name,
                "source_altoxml_sha256": hashlib.sha256(xml_bytes).hexdigest(),
                "collection": collection,
                "language": "Hungarian",
                "script": "Latn",
                "era": "1945–1946 (postwar Hungarian archival typescripts)",
                "document_date": doc_date,
                "publication_city": "Budapest",
                "publication_country": "Hungary",
                "kind": kind,
                "item_url": f"{REPO_WEB}/data/hungarian/{fn}",
                "image_url": f"{REPO_RAW}/data/hungarian/{fn}",
                "reference_url": f"{REPO_RAW}/data/hungarian/{xml_p.name}",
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
