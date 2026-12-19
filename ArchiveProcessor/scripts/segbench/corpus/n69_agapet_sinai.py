#!/usr/bin/env python3
"""Freeze N69 from Agapet (Zenodo 15473122): Sinai Arabic 423 (1626 CE) Christian Arabic Menologion."""
import argparse
import hashlib
from io import BytesIO
import json
from pathlib import Path
import re
import unicodedata
from urllib.request import Request, urlopen
import zipfile
import xml.etree.ElementTree as ET

from PIL import Image

ZENODO_RECORD_ID = "15473122"
ZENODO_RECORD_URL = f"https://zenodo.org/records/{ZENODO_RECORD_ID}"
ZENODO_DOI = "10.5281/zenodo.15473122"
ZIP_NAME = "Sin423 (17th cent).zip"
ZIP_URL = f"https://zenodo.org/api/records/{ZENODO_RECORD_ID}/files/Sin423%20(17th%20cent).zip/content"
ZIP_MD5 = "c27b5ed444d587f27f330dc7684dce85"
SOURCE = "zenodo-agapet-sinai-423"
COLLECTION = "Sinai Arabic 423 — Menologion of Antioch (St. Catherine's Monastery, Mount Sinai, A.D. 1626)"

LICENCE = (
    "Agapet (Christian Arabic HTR Model) Training Datasets "
    "(Habib Ibrahim & Giovanni DiRusso, University of Tübingen / Harvard University; "
    "Zenodo 15473122, DOI 10.5281/zenodo.15473122): Creative Commons Attribution 4.0 International (CC BY 4.0). "
    "Microfilm images of Sinai Arabic 423 (St. Catherine's Monastery, Mount Sinai, Egypt); "
    "bench images stay outside the published bench (publish_image: false)."
)
CONVENTION = (
    "Two-page RTL opening of the 17th-century (A.D. 1626) Christian Arabic Menologion manuscript "
    "Sinai Arabic 423 (St. Catherine's Monastery, Mount Sinai, Egypt) in original-script Arabic Unicode "
    "from the gold-standard expert-corrected Agapet PAGE XML (no transliteration, no editorial brackets). "
    "Read the right page top-to-bottom first, then the left page top-to-bottom, matching PAGE XML "
    "ReadingOrder; preserve folio numbers and catchwords when transcribed as lines on the page, "
    "collapse internal whitespace within each line to single spaces, and NFC-normalize."
)
CONTAMINATION = (
    "Not a CHURRO-DS source; see the N69 pre-freeze CHURRO-DS audit. "
    "Excluded: Agapet and any Christian Arabic HTR model trained on Sinai Arabic 423 "
    "(Zenodo 15473122 / Transkribus Agapet suite)."
)

# Pinned 20 evenly-spaced strictly spotless two-page RTL openings (0-based zip index prefix)
# selected deterministically from 166 eligible openings (frame numbers 10..235) with:
# - exact 2 non-empty TextRegions in RTL order (right page first, left page second)
# - >=18 lines per page, >=40 lines and >=2000 chars per opening
# - zero empty-region noise excluded, zero PUA, zero editorial brackets/ASCII punctuation, zero Latin letters
# - Arabic letter ratio >= 0.999
# - trailing lines are not bare ASCII microfilm frame numbers
READING_ORDER_RE = re.compile(r"readingOrder\s*\{\s*index\s*:\s*(\d+)\s*;")
BAD_CHARS = set("[]{}()<>⟦⟧/?*_#@$%^&+=|\\~`")


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _md5_file(path: Path) -> str:
    h = hashlib.md5()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _ro_idx(el: ET.Element, fallback: int) -> int:
    m = READING_ORDER_RE.search(el.attrib.get("custom", ""))
    return int(m.group(1)) if m else fallback


def _is_arabic_char(ch: str) -> bool:
    return ("\u0600" <= ch <= "\u06FF") or ("\u0750" <= ch <= "\u077F")


def _download_zip(dest: Path) -> None:
    if dest.exists() and _md5_file(dest) == ZIP_MD5:
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    req = Request(ZIP_URL, headers={"User-Agent": "ArchiveSuite-Bench/1.0"})
    tmp = dest.with_suffix(".zip.part")
    with urlopen(req, timeout=180) as resp, tmp.open("wb") as out:
        for chunk in iter(lambda: resp.read(1 << 20), b""):
            out.write(chunk)
    got = _md5_file(tmp)
    if got != ZIP_MD5:
        raise ValueError(f"MD5 mismatch for {ZIP_NAME}: expected {ZIP_MD5}, got {got}")
    tmp.replace(dest)


def parse_opening_xml(raw_xml: bytes, name: str) -> tuple[tuple[int, int], list[str], int, list[tuple[int, int, int, str, str]]]:
    root = ET.fromstring(raw_xml)
    page = root.find(".//{*}Page")
    if page is None:
        raise ValueError(f"{name}: missing <Page>")
    xml_size = (int(page.attrib["imageWidth"]), int(page.attrib["imageHeight"]))

    ro_map: dict[str, int] = {}
    for ref in page.findall(".//{*}RegionRefIndexed"):
        rid = ref.attrib.get("regionRef")
        if rid is not None:
            ro_map[rid] = int(ref.attrib.get("index", len(ro_map)))

    regions = list(page.findall("./{*}TextRegion"))
    regions.sort(
        key=lambda r: (
            ro_map.get(r.attrib.get("id", ""), 999),
            _ro_idx(r, 999),
        )
    )

    reg_summaries = []
    lines: list[str] = []
    for reg in regions:
        tls = list(reg.findall("./{*}TextLine"))
        tls_i = sorted((_ro_idx(tl, i), i, tl) for i, tl in enumerate(tls))
        reg_lines: list[str] = []
        for _, _, tl in tls_i:
            raw_line = tl.findtext("./{*}TextEquiv/{*}Unicode", "") or ""
            cleaned = " ".join(raw_line.split())
            if cleaned:
                reg_lines.append(cleaned)
        if not reg_lines:
            continue
        coords = reg.find("./{*}Coords")
        pts = coords.attrib["points"].split() if coords is not None else []
        xs = [int(p.split(",")[0]) for p in pts] if pts else [0]
        reg_summaries.append((min(xs), max(xs), len(reg_lines), reg_lines[0], reg_lines[-1]))
        lines.extend(reg_lines)

    return xml_size, lines, len(regions), reg_summaries


def is_eligible(raw_xml: bytes, name: str, num: int) -> tuple[bool, dict]:
    if num < 10 or num > 235:
        return False, {}
    xml_size, lines, _, reg_summaries = parse_opening_xml(raw_xml, name)
    if len(reg_summaries) != 2:
        return False, {}
    r0, r1 = reg_summaries
    # Right-to-left check: region 0 must lie right of region 1
    if not (r0[0] > r1[1] - 50):
        return False, {}
    if r0[2] < 18 or r1[2] < 18:
        return False, {}
    if r0[4].isdigit() or r1[4].isdigit():
        return False, {}
    txt = unicodedata.normalize("NFC", "\n".join(lines))
    if len(lines) < 40 or len(txt) < 2000:
        return False, {}
    if any(unicodedata.category(c) == "Co" for c in txt):
        return False, {}
    if any(c in BAD_CHARS for c in txt):
        return False, {}
    if any(("A" <= c <= "Z") or ("a" <= c <= "z") for c in txt):
        return False, {}
    alpha = sum(1 for c in txt if unicodedata.category(c).startswith("L"))
    arab = sum(1 for c in txt if _is_arabic_char(c) and unicodedata.category(c).startswith("L"))
    if alpha == 0 or (arab / alpha) < 0.999:
        return False, {}
    return True, {
        "num": num,
        "xml_size": xml_size,
        "lines": lines,
        "text": txt,
        "r0_first": r0[3],
        "r0_last": r0[4],
        "r1_first": r1[3],
        "r1_last": r1[4],
    }


def stage(zip_path: Path, stage_dir: Path, stratum: str = "N69", count: int = 20) -> dict:
    if _md5_file(zip_path) != ZIP_MD5:
        raise ValueError(f"MD5 mismatch for {zip_path}")
    pages_dir = stage_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)

    candidates = []
    with zipfile.ZipFile(zip_path) as zf:
        xml_names = sorted(n for n in zf.namelist() if n.endswith(".xml"))
        for xn in xml_names:
            stem = xn[:-4]
            num = int(stem.split("/")[-1].split("_")[0])
            ok, info = is_eligible(zf.read(xn), xn, num)
            if ok:
                info["xml_name"] = xn
                info["jpg_name"] = stem + ".jpg"
                candidates.append(info)

        if len(candidates) < count:
            raise ValueError(f"Only {len(candidates)} eligible openings found, need {count}")

        chosen = [candidates[round(i * (len(candidates) - 1) / (count - 1))] for i in range(count)]

        draw_hasher = hashlib.sha256()
        manifest_rows = []
        source_pairs = []
        total_lines = 0
        total_chars = 0

        for info in chosen:
            img_bytes = zf.read(info["jpg_name"])
            with Image.open(BytesIO(img_bytes)) as im:
                if im.size != info["xml_size"]:
                    raise ValueError(
                        f"{info['jpg_name']}: image size {im.size} != XML size {info['xml_size']}"
                    )
                img_w, img_h = im.size
            page_id = f"sin423-{info['num']:04d}"
            img_rel = f"pages/{page_id}.jpg"
            txt_rel = f"pages/{page_id}.txt"
            txt_bytes = (info["text"] + "\n").encode("utf-8")

            (stage_dir / img_rel).write_bytes(img_bytes)
            (stage_dir / txt_rel).write_bytes(txt_bytes)

            img_sha = _sha256(img_bytes)
            txt_sha = _sha256(txt_bytes)
            draw_hasher.update(f"{page_id}:{img_sha}:{txt_sha}\n".encode("utf-8"))

            n_lines = len(info["lines"])
            n_chars = len(info["text"])
            total_lines += n_lines
            total_chars += n_chars

            row = {
                "stratum": stratum,
                "track": "breadth",
                "source": SOURCE,
                "page_id": page_id,
                "language": "Arabic (Christian Arabic)",
                "script": "Arab",
                "era": "Early Modern (17th century)",
                "kind": "Handwritten hagiographical manuscript",
                "document_date": "1626",
                "document_type": "Hagiographical manuscript (Menologion)",
                "shelfmark": "Sinai Arabic 423",
                "library": "St. Catherine's Monastery, Mount Sinai",
                "collection": COLLECTION,
                "item_url": ZENODO_RECORD_URL,
                "reference_url": f"https://doi.org/{ZENODO_DOI}",
                "licence": LICENCE,
                "licence_permits_images": False,
                "convention": CONVENTION,
                "contamination": CONTAMINATION,
                "image_sha256": img_sha,
                "truth_sha256": txt_sha,
                "truth_tier": "external-human-verified",
                "truth_lines": n_lines,
                "truth_chars": n_chars,
                "width": img_w,
                "height": img_h,
                "publish_image": False,
                "publication_city": "Saint Catherine",
                "publication_country": "Egypt",
                "zip_member_jpg": info["jpg_name"],
                "zip_member_xml": info["xml_name"],
            }
            manifest_rows.append(row)
            source_pairs.append({
                "page_id": page_id,
                "source": SOURCE,
                "image_path": str(stage_dir / img_rel),
                "truth_path": str(stage_dir / txt_rel),
                "image_sha256": img_sha,
                "truth_sha256": txt_sha,
            })

    (stage_dir / "manifest-rows.jsonl").write_text(
        "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in manifest_rows),
        encoding="utf-8",
    )
    (stage_dir / "source-pairs.jsonl").write_text(
        "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in source_pairs),
        encoding="utf-8",
    )
    summary = {
        "stratum": stratum,
        "eligible_pool": len(candidates),
        "selected": len(chosen),
        "total_lines": total_lines,
        "total_chars": total_chars,
        "draw_sha256": draw_hasher.hexdigest(),
    }
    (stage_dir / "summary.json").write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    return summary


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--zip", type=Path, required=True, help="Path to Sin423 (17th cent).zip")
    ap.add_argument("--download", action="store_true", help="Download zip from Zenodo if missing")
    ap.add_argument("--stage", type=Path, required=True, help="Output stage directory")
    ap.add_argument("--stratum", default="N69")
    ap.add_argument("--count", type=int, default=20)
    args = ap.parse_args()
    if args.download:
        _download_zip(args.zip)
    summary = stage(args.zip, args.stage, stratum=args.stratum, count=args.count)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
