#!/usr/bin/env python3
"""Freeze 20 full-page Maghrebi Arabic historical manuscript scans from BULAC BiNA against pinned TariMa PAGE XML."""
import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
from io import BytesIO
import json
from pathlib import Path
import shutil
import time
import unicodedata
import urllib.error
import urllib.request
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus

REVISION = "b2ba9b4760b01e753888ec70b65ffa90928ef40d"
REPO_BLOB_DIR = f"https://github.com/calfa-co/tarima/tree/{REVISION}/page/mss"
RAW_BASE = f"https://raw.githubusercontent.com/calfa-co/tarima/{REVISION}"
SOURCE = "tarima-bulac-maghrebi-mss"
USER_AGENT = "ArchiveSuiteBench/1.0 (https://github.com/ArchiveSuite)"
TARGET_WIDTH = 1800

MANUSCRIPTS = {
    "BULAC.MS.ARA.410": {
        "bina_id": 330793,
        "ark": "ark:/73193/b98sxv",
        "title": "Tuḥfat al-ikhwān bi-baʿḍ manāqib shurafāʾ Wazzān (BULAC MS.ARA.410)",
        "date": "19th century (note dated 1887)",
        "pages": (6, 81, 197, 249, 350),
    },
    "BULAC.MS.ARA.427": {
        "bina_id": 333206,
        "ark": "ark:/73193/bb8hbx",
        "title": "Recueil d'histoires de la Tunisie et de la Libye (BULAC MS.ARA.427)",
        "date": "19th century",
        "pages": (36, 68, 291, 428, 458),
    },
    "BULAC.MS.ARA.436C": {
        "bina_id": 331165,
        "ark": "ark:/73193/bf1w3q",
        "title": "Histoire anonyme de la Tunisie jusqu'en 1807 (BULAC MS.ARA.436C)",
        "date": "1890",
        "pages": (5, 6, 14, 18),
    },
    "BULAC.MS.ARA.453": {
        "bina_id": 333207,
        "ark": "ark:/73193/bg1khf",
        "title": "Fatḥ al-ilāh wa-minnatuh, autobiography of Muḥammad Abū Raʾs (BULAC MS.ARA.453)",
        "date": "1864",
        "pages": (12, 52),
    },
    "BULAC.MS.ARA.794": {
        "bina_id": 335499,
        "ark": "ark:/73193/bksnpp",
        "title": "Histoire politique de Salah Bey de Constantine (BULAC MS.ARA.794)",
        "date": "19th century",
        "pages": (6, 9, 23, 31),
    },
}

LICENCE = (
    "BULAC BiNA catalogue: public domain (Domaine public); "
    "TariMa PAGE XML ground truth (CNRS / Collex-Persée / BULAC / IREMAM / Calfa): Apache License 2.0."
)
CONVENTION = (
    "Full single-page manuscript scan in Maghrebi Arabic hand. Read the main Arabic text column "
    "in top-to-bottom PAGE XML line order, preserving original Maghrebi spelling (including misspellings), "
    "letters, numerals and punctuation, without vocalization (RASAM/TariMa guidelines). "
    "Omit modern pencil foliation and untranscribed margins."
)
CONTAMINATION = (
    "CHURRO-DS upstream corpus (TariMa, pulled untouched from calfa-co/tarima Apache-2.0 PAGE XML). "
    "Exclude CHURRO-3B, the BULAC/Calfa kraken Maghrebi models (Zenodo 7810571), RASAM 2-trained "
    "and Calfa Vision models from scoring on N53. "
    "See the N53 pre-freeze CHURRO-DS audit."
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


def _xml_name(shelf: str, page_num: int) -> str:
    return f"{shelf.replace('.', '_')}_{page_num:04d}.xml"


def _page_id(shelf: str, page_num: int) -> str:
    short = shelf.removeprefix("BULAC.MS.ARA.").lower()
    return f"ara{short}-p{page_num:04d}"


def parse_pagexml(xml_path: Path) -> tuple[tuple[int, int], str, int]:
    root = ET.parse(xml_path).getroot()
    page = root.find(".//{*}Page")
    if page is None:
        raise ValueError(f"{xml_path.name}: missing <Page>")
    orig_size = (int(page.attrib["imageWidth"]), int(page.attrib["imageHeight"]))
    regions = page.findall("./{*}TextRegion")
    if not regions:
        raise ValueError(f"{xml_path.name}: no TextRegion")
    lines_with_y: list[tuple[float, str]] = []
    for reg in regions:
        rcustom = reg.get("custom", "")
        if "type:MainZone;" not in rcustom:
            raise ValueError(f"{xml_path.name}: unexpected region type {rcustom!r}")
        reg_lines = reg.findall("./{*}TextLine")
        reg_ys: list[float] = []
        for line in reg_lines:
            text = " ".join(line.findtext("./{*}TextEquiv/{*}Unicode", "").split())
            if not text:
                raise ValueError(f"{xml_path.name}: untranscribed line in {reg.get('id')}")
            bl = line.find("./{*}Baseline")
            if bl is None:
                raise ValueError(f"{xml_path.name}: missing Baseline")
            pts = [tuple(map(int, pair.split(","))) for pair in bl.attrib["points"].split()]
            if not pts or not all(0 <= x <= orig_size[0] and 0 <= y <= orig_size[1] for x, y in pts):
                raise ValueError(f"{xml_path.name}: baseline outside image bounds")
            y_mean = sum(y for _, y in pts) / len(pts)
            reg_ys.append(y_mean)
            lines_with_y.append((y_mean, text))
        if reg_ys != sorted(reg_ys):
            raise ValueError(f"{xml_path.name}: non-monotonic baselines in {reg.get('id')}")
    if len(lines_with_y) < 15:
        raise ValueError(f"{xml_path.name}: too few lines ({len(lines_with_y)})")
    lines_with_y.sort(key=lambda item: item[0])
    truth = unicodedata.normalize("NFC", "\n".join(text for _, text in lines_with_y))
    if len(truth) < 600:
        raise ValueError(f"{xml_path.name}: short reference text ({len(truth)} chars)")
    return orig_size, truth, len(lines_with_y)


def download(dest: Path) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    xml_dir = dest / "xml"
    manifest_dir = dest / "manifests"
    img_dir = dest / "images"
    for d in (xml_dir, manifest_dir, img_dir):
        d.mkdir(parents=True, exist_ok=True)

    # Fetch manifests and PAGE XMLs
    canvas_lookup: dict[tuple[str, int], tuple[str, str]] = {}
    for shelf, info in MANUSCRIPTS.items():
        m_path = manifest_dir / f"{info['bina_id']}.json"
        if not m_path.exists():
            m_url = f"https://bina.bulac.fr/iiif/2/{info['bina_id']}/manifest"
            m_path.write_bytes(_fetch_bytes(m_url))
        manifest = json.loads(m_path.read_text(encoding="utf-8"))
        by_label = {str(c.get("label")): c for c in manifest["sequences"][0]["canvases"]}
        for pnum in info["pages"]:
            xname = _xml_name(shelf, pnum)
            xpath = xml_dir / xname
            if not xpath.exists():
                xpath.write_bytes(_fetch_bytes(f"{RAW_BASE}/page/mss/{xname}"))
            canvas = by_label[str(pnum)]
            svc = canvas["images"][0]["resource"]["service"]["@id"]
            img_url = f"{svc}/full/{TARGET_WIDTH},/0/default.jpg"
            canvas_lookup[(shelf, pnum)] = (canvas["@id"], img_url)

    # Download images concurrently
    def fetch_one(key: tuple[str, int]) -> str:
        shelf, pnum = key
        _, img_url = canvas_lookup[key]
        out = img_dir / f"{_page_id(shelf, pnum)}.jpg"
        if not out.exists():
            out.write_bytes(_fetch_bytes(img_url, timeout=60))
        return out.name

    with ThreadPoolExecutor(max_workers=4) as pool:
        futs = [pool.submit(fetch_one, key) for key in canvas_lookup]
        for fut in as_completed(futs):
            fut.result()


def stage(raw_dir: Path, out_dir: Path) -> list[dict]:
    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    xml_dir = raw_dir / "xml"
    manifest_dir = raw_dir / "manifests"
    img_dir = raw_dir / "images"

    rows: list[dict] = []
    for shelf, info in MANUSCRIPTS.items():
        manifest_path = manifest_dir / f"{info['bina_id']}.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        by_label = {str(c.get("label")): c for c in manifest["sequences"][0]["canvases"]}
        for pnum in info["pages"]:
            xname = _xml_name(shelf, pnum)
            xpath = xml_dir / xname
            orig_size, truth_text, line_count = parse_pagexml(xpath)
            pid = _page_id(shelf, pnum)
            src_img = img_dir / f"{pid}.jpg"
            raw_img = src_img.read_bytes()
            with Image.open(BytesIO(raw_img)) as scan:
                width, height = scan.size
                if scan.format != "JPEG" or width != TARGET_WIDTH:
                    raise ValueError(f"{pid}: unexpected image format/width {scan.format} {width}x{height}")
                if abs(width / height - orig_size[0] / orig_size[1]) > 0.025:
                    raise ValueError(
                        f"{pid}: aspect mismatch scan={width}x{height} vs xml={orig_size[0]}x{orig_size[1]}"
                    )
                scan.load()

            canvas = by_label[str(pnum)]
            svc = canvas["images"][0]["resource"]["service"]["@id"]
            img_url = f"{svc}/full/{TARGET_WIDTH},/0/default.jpg"

            stem = pages_dir / f"{SOURCE}__{pid}"
            dst_img = stem.with_suffix(".jpg")
            dst_txt = stem.with_suffix(".txt")
            shutil.copyfile(src_img, dst_img)
            truth_bytes = (truth_text + "\n").encode("utf-8")
            dst_txt.write_bytes(truth_bytes)

            rows.append(
                {
                    "stratum": "N53",
                    "source": SOURCE,
                    "page_id": pid,
                    "source_page": pnum,
                    "shelfmark": shelf,
                    "collection": info["title"],
                    "language": "Arabic",
                    "script": "Arab",
                    "era": "19th century (1864–1890)",
                    "document_date": info["date"],
                    "kind": "Handwritten historical manuscript",
                    "item_url": f"https://bina.bulac.fr/s/bina/{info['ark']}",
                    "iiif_canvas": canvas["@id"],
                    "image_url": img_url,
                    "reference_url": REPO_BLOB_DIR,
                    "source_revision": REVISION,
                    "source_pagexml": xname,
                    "source_pagexml_sha256": corpus.sha256(xpath),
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
    print(f"Staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)
    p_dl = sub.add_parser("download")
    p_dl.add_argument("dest", type=Path)
    p_st = sub.add_parser("stage")
    p_st.add_argument("raw_dir", type=Path)
    p_st.add_argument("out_dir", type=Path)
    args = parser.parse_args()
    if args.cmd == "download":
        download(args.dest)
    else:
        stage(args.raw_dir, args.out_dir)


if __name__ == "__main__":
    main()
