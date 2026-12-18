#!/usr/bin/env python3
"""Freeze 40 full-page French cursive WWI soldiers' wills (1898–1918) from CREMMA-AN-TestamentsDePoilus batch-2.

Pulls untouched human-verified ALTO v4 XMLs and JPEG scans from the original HTR-United/CREMMA-AN-TestamentsDePoilus
repository (Zenodo DOI 10.5281/zenodo.10177106, CC BY 4.0). Selects 1 clean page per distinct will (40 evenly
spaced ranks from 43 qualifying batch-2 wills) so every page is a distinct writer.
"""
import argparse
import hashlib
import json
from pathlib import Path
import unicodedata
import urllib.request
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor

from PIL import Image

import common as corpus

REPO_RAW = "https://raw.githubusercontent.com/HTR-United/CREMMA-AN-TestamentsDePoilus/main"
REPO_API = "https://api.github.com/repos/HTR-United/CREMMA-AN-TestamentsDePoilus/contents/data/batch-2"
ZENODO_DOI = "10.5281/zenodo.10177106"
SOURCE = "cremma-an-testaments-de-poilus-b2"
N_PAGES = 40
MIN_LINES, MIN_CHARS, MAX_LINE = 12, 300, 200
ALTO_NS = {"a": "http://www.loc.gov/standards/alto/ns-v4#"}

LICENCE = (
    "CREMMA-AN-TestamentDePoilus (Archives nationales / ALMAnaCH Inria Paris / Centre Jean Mabillon; "
    "Chagué, Clérice, Mazoue & Van Kote; Zenodo 10.5281/zenodo.10177106): Creative Commons Attribution 4.0 International (CC BY 4.0)."
)
CONVENTION = (
    "Full single-page scan of a handwritten French last will and testament written by a WWI soldier (1898–1918, "
    "Archives nationales Testaments de Poilus project). Read text blocks top to bottom (tie-breaking left to right) "
    "and lines top to bottom, preserving original historical spelling, punctuation, and capitalisation as transcribed "
    "in the published ALTO v4 XML."
)
CONTAMINATION = (
    "CHURRO-DS upstream corpus (cremma-testament, 187 train rows; pulled untouched from the original "
    "HTR-United/CREMMA-AN-TestamentsDePoilus CC BY 4.0 ALTO v4 XML). Exclude CHURRO-3B and any CHURRO-DS-trained "
    "or CREMMA-Testaments-trained specialist models from scoring on E19. See the E19 pre-freeze CHURRO-DS audit."
)


def parse_alto(path: Path) -> tuple[tuple[int, int], str, list[str]]:
    root = ET.parse(path).getroot()
    page = root.find(".//a:Page", ALTO_NS)
    size = (int(page.attrib["WIDTH"]), int(page.attrib["HEIGHT"]))
    img_name = (root.findtext(".//a:sourceImageInformation/a:fileName", default="", namespaces=ALTO_NS) or "").strip()
    blocks = []
    for tb in page.findall(".//a:TextBlock", ALTO_NS):
        vpos = float(tb.attrib.get("VPOS", 0))
        hpos = float(tb.attrib.get("HPOS", 0))
        lines = []
        for tl in tb.findall("./a:TextLine", ALTO_NS):
            lv = float(tl.attrib.get("VPOS", 0))
            txt = " ".join(s.attrib.get("CONTENT", "") for s in tl.findall("./a:String", ALTO_NS)).strip()
            lines.append((lv, txt))
        if lines:
            lines.sort(key=lambda x: x[0])
            blocks.append((vpos, hpos, [t for _, t in lines]))
    blocks.sort(key=lambda x: (x[0], x[1]))
    all_lines = [t for _, _, ls in blocks for t in ls]
    return size, img_name, all_lines


def clean(lines: list[str]) -> bool:
    return bool(lines) and all(lines) and len(lines) >= MIN_LINES and sum(map(len, lines)) >= MIN_CHARS and max(map(len, lines)) <= MAX_LINE


def parse_readme_table(readme_text: str) -> dict[str, dict[str, str]]:
    meta = {}
    for line in readme_text.splitlines():
        if not line.startswith("| TestamentsDePoilus_will_"):
            continue
        parts = [p.strip() for p in line.strip("|").split("|")]
        if len(parts) >= 5:
            meta[parts[0]] = {
                "author": parts[1],
                "department": parts[2],
                "birth_year": parts[3],
                "batch": parts[4],
            }
    return meta


def stage(xml_dir: Path, out_dir: Path, readme_path: Path | None = None) -> list[dict]:
    if readme_path is None:
        with urllib.request.urlopen(f"{REPO_RAW}/README.md", timeout=20) as r:
            readme_text = r.read().decode("utf-8")
    else:
        readme_text = readme_path.read_text(encoding="utf-8")
    meta = parse_readme_table(readme_text)

    by_will: dict[str, tuple[Path, tuple[int, int], str, list[str]]] = {}
    for p in sorted(xml_dir.glob("*.xml")):
        size, img_name, lines = parse_alto(p)
        if not clean(lines):
            continue
        will_id = p.stem.rsplit("-", 1)[0]
        if will_id not in by_will:
            by_will[will_id] = (p, size, img_name, lines)

    wills = sorted(by_will.items(), key=lambda kv: kv[0])
    n = len(wills)
    if n < N_PAGES:
        raise RuntimeError(f"Only {n} clean unique wills found, need {N_PAGES}")
    picks = [wills[round(i * (n - 1) / (N_PAGES - 1))] for i in range(N_PAGES)]
    assert len({w[0] for w in picks}) == N_PAGES

    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    img_cache = xml_dir.parent / "tmp-cremma-b2-img"
    img_cache.mkdir(parents=True, exist_ok=True)

    def ensure_img(item):
        will_id, (xml_p, size, img_name, lines) = item
        fn = img_name or (xml_p.stem + ".jpg")
        dst = img_cache / fn
        if not dst.exists():
            url = f"{REPO_RAW}/data/batch-2/{fn}"
            with urllib.request.urlopen(url, timeout=30) as r:
                dst.write_bytes(r.read())
        return fn, dst

    with ThreadPoolExecutor(max_workers=6) as ex:
        img_paths = list(ex.map(ensure_img, picks))

    rows = []
    for idx, ((will_id, (xml_p, size, img_name, lines)), (fn, src_img)) in enumerate(zip(picks, img_paths), start=1):
        with Image.open(src_img) as im:
            if im.format != "JPEG" or im.size != size:
                raise ValueError(f"{fn}: image mismatch {im.format} {im.size} vs alto {size}")
            im.load()
        pid = xml_p.stem.removeprefix("TestamentsDePoilus_will_")
        stem = pages_dir / f"{SOURCE}__{pid}"
        stem.with_suffix(".jpg").write_bytes(src_img.read_bytes())
        truth = unicodedata.normalize("NFC", "\n".join(lines))
        stem.with_suffix(".txt").write_bytes((truth + "\n").encode("utf-8"))
        xml_bytes = xml_p.read_bytes()
        m = meta.get(will_id, {})
        rows.append({
            "stratum": "E19",
            "track": "depth",
            "source": SOURCE,
            "page_id": pid,
            "source_page": idx,
            "source_filename": fn,
            "source_altoxml": xml_p.name,
            "source_altoxml_sha256": hashlib.sha256(xml_bytes).hexdigest(),
            "collection": "CREMMA-AN-TestamentDePoilus (Archives nationales, batch-2)",
            "language": "French",
            "script": "Latn",
            "era": "1898–1918 (WWI soldier's will)",
            "document_date": "1898–1918",
            "publication_city": "Paris",
            "publication_country": "France",
            "kind": "Handwritten French WWI soldier's will",
            "author": m.get("author", ""),
            "birth_department": m.get("department", ""),
            "item_url": f"https://github.com/HTR-United/CREMMA-AN-TestamentsDePoilus/blob/main/data/batch-2/{fn}",
            "image_url": f"{REPO_RAW}/data/batch-2/{fn}",
            "reference_url": f"{REPO_RAW}/data/batch-2/{xml_p.name}",
            "source_doi": ZENODO_DOI,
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
        })
    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    print(f"{n} clean unique wills; staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print("source-pairs.jsonl sha256:", corpus.sha256(out_dir / "source-pairs.jsonl"))
    return rows


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("xml_dir", type=Path)
    ap.add_argument("out_dir", type=Path)
    ap.add_argument("--readme", type=Path, default=None)
    a = ap.parse_args()
    stage(a.xml_dir, a.out_dir, a.readme)


if __name__ == "__main__":
    main()
