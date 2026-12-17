#!/usr/bin/env python3
"""Rebuild the N41 pairs from a pinned Beta maṣāḥǝft edition and BnF IIIF v3 scans."""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
from pathlib import Path
import re
import shutil
import time
import unicodedata
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus

TEI = "{http://www.tei-c.org/ns/1.0}"
REVISION = "8fdcf955f9ba4d0cabdf07c422c03ef34a9acbc0"
EDITION_BLOB = (
    f"https://github.com/BetaMasaheft/Manuscripts/blob/{REVISION}/ParisBNF/et/BNFet616.xml"
)
EDITION_RAW = (
    f"https://raw.githubusercontent.com/BetaMasaheft/Manuscripts/{REVISION}/ParisBNF/et/BNFet616.xml"
)
EDITION_SHA256 = "b3b64f46b2d44f661178a96ed46ce9f1cc6048e883614c9d297544c6b6626ec4"
IIIF = "https://openapi.bnf.fr/iiif/presentation/v3/ark:/12148/btv1b53115216c/manifest.json"
IIIF_SHA256 = "2b05efeccbfe6f58364dd0a1cedb6382efe17df2039e47ddab938714bce9eb7a"
CATALOGUE = "https://gallica.bnf.fr/ark:/12148/btv1b53115216c"
SOURCE = "bnf-ethiopien-616"
USER_AGENT = "ArchiveSuiteBench/1.0 (https://github.com/ArchiveSuite)"

FOLIOS = (
    "2r", "5v", "7v", "10r", "12v", "14v", "16r", "18v", "20v", "22r",
    "23v", "25r", "26v", "29r", "30v", "34v", "37r", "39v", "42r", "44r",
    "45v", "47r", "49v", "51r", "53r", "54v", "56r", "58r", "59v", "62v",
    "68r", "70v", "79v", "84r", "85v", "87r", "88v", "90v", "92r", "93v",
)

LICENCE = (
    "Bibliothèque nationale de France, Département des Manuscrits, Éthiopien 616 "
    "(Griaule 308; public domain / BnF Gallica non-commercial & research reuse). "
    "Beta maṣāḥǝft scholarly TEI transcription by Denis Nosnitsin et al., CC BY-SA 4.0."
)
CONVENTION = (
    "Full folio side in single-column handwritten Amharic (Ethiopic script). Read the main "
    "chronicle text top to bottom, preserving Ethiopic word separators, punctuation, and "
    "numerals. Flatten line breaks and whitespace. Omit modern European corner foliation."
)


def _fetch_bytes(url: str, retries: int = 5, timeout: int = 45) -> bytes:
    last_err: Exception | None = None
    for attempt in range(retries):
        req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read()
        except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError, OSError) as exc:
            last_err = exc
            if isinstance(exc, urllib.error.HTTPError) and exc.code not in (429, 500, 502, 503, 504):
                raise
            time.sleep(min(2 ** attempt, 12))
    raise RuntimeError(f"Failed to fetch {url}: {last_err}") from last_err


def references(xml: Path):
    if corpus.sha256(xml) != EDITION_SHA256:
        raise ValueError("BNFet616.xml differs from the frozen SHA-256")
    root = ET.parse(xml).getroot()
    edition = root.find(f".//{TEI}div[@type='edition']")
    if edition is None:
        raise ValueError("Missing <div type='edition'> in BNFet616.xml")

    pages: dict[str, tuple[str, set[str]]] = {}
    cur_pb: str | None = None
    cur_parts: list[str] = []
    cur_tags: set[str] = set()

    def walk(el: ET.Element) -> None:
        nonlocal cur_pb, cur_parts, cur_tags
        tag = el.tag.removeprefix(TEI)
        if tag == "pb":
            if cur_pb is not None:
                pages[cur_pb] = ("".join(cur_parts), set(cur_tags))
            cur_pb = el.attrib.get("n", "")
            cur_parts = []
            cur_tags = set()
            if el.tail:
                cur_parts.append(el.tail)
            return
        if cur_pb is not None and tag not in ("div", "ab"):
            cur_tags.add(tag)
        if cur_pb is not None and el.text:
            cur_parts.append(el.text)
        for child in el:
            walk(child)
        if cur_pb is not None and el.tail:
            cur_parts.append(el.tail)

    walk(edition)
    if cur_pb is not None:
        pages[cur_pb] = ("".join(cur_parts), set(cur_tags))

    for folio in FOLIOS:
        raw_text, tags = pages[folio]
        if tags:
            raise ValueError(f"Unexpected inline editorial tags {tags} on f. {folio}")
        text = unicodedata.normalize("NFC", " ".join(raw_text.split()))
        if len(text) < 150:
            raise ValueError(f"Short folio text ({len(text)} chars) on f. {folio}")
        if re.search(r"[^\s\u1200-\u139f\u2d80-\u2ddf\uab00-\uab2f]", text):
            raise ValueError(f"Non-Ethiopic characters on f. {folio}")
        yield folio, text + "\n"


def _canvas_map(manifest_path: Path) -> dict[str, tuple[str, str]]:
    if corpus.sha256(manifest_path) != IIIF_SHA256:
        raise ValueError("BnF Éthiopien 616 IIIF manifest differs from the frozen SHA-256")
    data = json.loads(manifest_path.read_bytes())
    out: dict[str, tuple[str, str]] = {}
    for canvas in data["items"]:
        lbl = canvas.get("label", {}).get("fr", [""])[0]
        body_id = canvas["items"][0]["items"][0]["body"]["id"]
        jpg_url = re.sub(r"/default\.[a-z]+$", "/default.jpg", body_id)
        out[lbl] = (canvas["id"], jpg_url)
    return out


def download_sources(source: Path, workers: int = 2) -> None:
    source.mkdir(parents=True, exist_ok=True)
    xml_path = source / "BNFet616.xml"
    if not xml_path.exists():
        xml_path.write_bytes(_fetch_bytes(EDITION_RAW))
    manifest_path = source / "bnf-eth616-manifest.json"
    if not manifest_path.exists():
        manifest_path.write_bytes(_fetch_bytes(IIIF))

    canvases = _canvas_map(manifest_path)
    img_dir = source / "images"
    img_dir.mkdir(parents=True, exist_ok=True)

    def _download_one(folio: str) -> str:
        dest = img_dir / f"{folio}.jpg"
        if dest.exists():
            return folio
        _, jpg_url = canvases[folio]
        blob = _fetch_bytes(jpg_url)
        if not blob.startswith(b"\xff\xd8"):
            raise ValueError(f"Non-JPEG response for f. {folio} from {jpg_url}")
        dest.write_bytes(blob)
        return folio

    with ThreadPoolExecutor(max_workers=workers) as pool:
        futs = [pool.submit(_download_one, folio) for folio in FOLIOS]
        for fut in as_completed(futs):
            fut.result()


def stage(source: Path, output: Path) -> list[dict]:
    manifest_path = source / "bnf-eth616-manifest.json"
    canvases = _canvas_map(manifest_path)
    output.mkdir(parents=True, exist_ok=True)
    rows: list[dict] = []
    for folio, reference in references(source / "BNFet616.xml"):
        canvas_id, image_url = canvases[folio]
        page_id = folio.zfill(4)
        image = output / f"{SOURCE}__{page_id}.jpg"
        truth = image.with_suffix(".txt")
        shutil.copyfile(source / "images" / f"{folio}.jpg", image)
        truth.write_text(reference, encoding="utf-8")
        with Image.open(image) as im:
            width, height = im.size
        rows.append({
            "stratum": "N41",
            "source": SOURCE,
            "page_id": page_id,
            "folio": folio,
            "language": "Amharic",
            "script": "Ethi",
            "era": "20th century (1932)",
            "kind": "Manuscript handwriting",
            "collection": "The History of the Land of Gondar (BnF Éthiopien 616 / Griaule 308)",
            "publication_city": "Gondar",
            "publication_country": "Ethiopia",
            "item_url": CATALOGUE,
            "iiif_manifest": IIIF,
            "iiif_manifest_sha256": IIIF_SHA256,
            "iiif_canvas": canvas_id,
            "image_url": image_url,
            "reference_url": EDITION_BLOB,
            "reference_snapshot_sha256": EDITION_SHA256,
            "licence": LICENCE,
            "licence_permits_images": True,
            "publish_image": False,
            "contamination": "Public BnF scans and Beta maṣāḥǝft edition. See the N41 pre-freeze audit.",
            "convention": CONVENTION,
            "width": width,
            "height": height,
            "image_sha256": corpus.sha256(image),
            "truth_sha256": corpus.sha256(truth),
            "truth_chars": len(reference.rstrip("\n")),
        })
    return rows


def restore(source: Path, output: Path, workers: int = 2) -> list[dict]:
    download_sources(source, workers=workers)
    return stage(source, output)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Cache directory for downloaded XML, manifest, and raw JPEGs")
    parser.add_argument("output", type=Path, help="Output directory for N41 JPG/TXT pairs")
    parser.add_argument("--manifest", type=Path, help="Optional path to write JSONL manifest rows")
    parser.add_argument("--workers", type=int, default=2, help="Concurrent IIIF image downloads")
    args = parser.parse_args()
    rows = restore(args.source, args.output, workers=args.workers)
    if args.manifest:
        args.manifest.parent.mkdir(parents=True, exist_ok=True)
        args.manifest.write_text(
            "\n".join(json.dumps(r, ensure_ascii=False, sort_keys=True) for r in rows) + "\n",
            encoding="utf-8",
        )
    print(f"Staged {len(rows)} N41 pairs ({sum(r['truth_chars'] for r in rows)} chars) -> {args.output}")


if __name__ == "__main__":
    main()
