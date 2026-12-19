#!/usr/bin/env python3
"""Freeze 40 late-10th-century CE (c. 970–999 CE) Old English + Latin folios of OCCC MS 197 (Bilingual Rule of St. Benedict, Zenodo 21242748)."""
from __future__ import annotations

import argparse
import csv
import hashlib
from io import BytesIO
from pathlib import Path
import re
import shutil
import unicodedata
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image

import common as corpus
import extension_manifest as ext

ZENODO_RECORD_ID = "21242748"
ZENODO_RECORD_URL = f"https://zenodo.org/records/{ZENODO_RECORD_ID}"
ZENODO_DOI = "10.5281/zenodo.21242748"
FILES_API_PREFIX = f"https://zenodo.org/api/records/{ZENODO_RECORD_ID}/files"
SOURCE = "zenodo-occc197-bilingual-rsb"

ZIP_FILENAME = "bilingual_RSB_GT.zip"
ZIP_MD5 = "3f428eeac889e21b1a76e473f5ee6195"
METADATA_FILENAME = "BilingualRSB_metadata.csv"
METADATA_MD5 = "e99d9d13a6a59068b76e04538dc3f5c9"

MIN_LINES = 15
TARGET_PAGES = 40
JPEG_QUALITY = 92

LICENCE = (
    "Dataset for the bilingual Rule of St. Benedict (manuscripts: OCCC197, CCCC178, BLCTaiv) "
    "(Malamatenia Vlachou Efstathiou, IRHT; Mark Faulkner & Elisabetta Magnanti, Trinity College Dublin; "
    "Zenodo 21242748, DOI 10.5281/zenodo.21242748, published 2026-07-07): "
    "Creative Commons Attribution 4.0 International (CC BY 4.0). "
    "Digital images from Oxford, Corpus Christi College, MS 197 (Digital Bodleian object "
    "5d0e482b-2222-455a-b75e-d8ca73e93c6b)."
)
CONVENTION = (
    "Graphemic diplomatic transcription of late-10th-century CE (c. 970–999 CE) Old English and Latin "
    "from Oxford, Corpus Christi College, MS 197 (oldest surviving witness of Æthelwold's Old English "
    "translation of the Regula Sancti Benedicti, interleaved with Latin chapters). Original orthography "
    "and manuscript abbreviation glyphs preserved (including þ, ð, æ, ƿ wynn, ⁊ Tironian et, ꝥ, ꝑ, ꝓ, "
    "ꝰ, combining tildes/macrons, and U+2E4E punctus elevatus; zero Leiden brackets). Extracted "
    "deterministically from eScriptorium ALTO v4 XML in reading order (MainZone lines sorted top-to-bottom "
    "by VPOS/HPOS when needed): per-line whitespace (including U+00A0 NBSP) is collapsed, empty lines are "
    "dropped, and output is NFC-normalized. Excludes CCCC178 and BL-CTAiv (mid-11th century, post-1000 CE), "
    "14 partial folios with <15 lines, and 27 OCCC197 folios containing Private Use Area (MUFI) glyphs. "
    "From the 45 clean zero-PUA >=15-line folios, keeps all 10 bilingual folios, all 10 Latin-only folios, "
    "and the top 20 Old English-only folios (preferring zero empty lines and highest line count)."
)
CONTAMINATION = (
    "Dataset published 2026-07-07, after pinned CHURRO-DS cbeaba69. Still verified against pinned "
    "CHURRO-DS cbeaba69 via churro_audit_stream.py (exact image SHA-256, metadata, passage, intra-draw "
    "perceptual hash). Exclude any model fine-tuned on Zenodo 21242748 from scoring on N68."
)

FOLIO_RE = re.compile(r"^OCCC197_(\d+)([rv])$")


def _folio_sort_key(stem: str) -> tuple[int, int]:
    m = FOLIO_RE.match(stem)
    if not m:
        raise ValueError(f"Unexpected OCCC197 folio stem: {stem!r}")
    return int(m.group(1)), (0 if m.group(2) == "r" else 1)


def _folio_label(stem: str) -> str:
    m = FOLIO_RE.match(stem)
    if not m:
        raise ValueError(f"Unexpected OCCC197 folio stem: {stem!r}")
    return f"{m.group(1)}{m.group(2)}"


def _verify_md5(path: Path, expected_md5: str) -> str:
    h = hashlib.md5()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(16 * 1024 * 1024), b""):
            h.update(chunk)
    actual = h.hexdigest()
    if actual != expected_md5:
        raise ValueError(f"MD5 mismatch on {path.name}: got {actual}, expected {expected_md5}")
    return actual


def _load_chapters(metadata_path: Path | None) -> list[dict[str, str]]:
    if metadata_path is None or not metadata_path.exists():
        return []
    _verify_md5(metadata_path, METADATA_MD5)
    out: list[dict[str, str]] = []
    with metadata_path.open("r", encoding="utf-8", errors="replace", newline="") as f:
        reader = csv.DictReader(f, delimiter=";")
        for row in reader:
            if (row.get("manuscript_ID") or "").strip() == "OCCC197":
                out.append({k.strip(): (v or "").strip() for k, v in row.items()})
    return out


def _folio_num_in_range(folio_num: int, side: int, rng: str) -> bool:
    # e.g. "7v-8v" or "19v-20v"
    parts = rng.split("-")
    if len(parts) != 2:
        return False
    m1 = re.match(r"^(\d+)([rv])$", parts[0].strip())
    m2 = re.match(r"^(\d+)([rv])$", parts[1].strip())
    if not m1 or not m2:
        return False
    k = (folio_num, side)
    k1 = (int(m1.group(1)), 0 if m1.group(2) == "r" else 1)
    k2 = (int(m2.group(1)), 0 if m2.group(2) == "r" else 1)
    return k1 <= k <= k2


def _chapters_for_folio(stem: str, chapters: list[dict[str, str]]) -> str:
    fn, side = _folio_sort_key(stem)
    hits: list[str] = []
    for ch in chapters:
        rng = ch.get("folio/page range", "")
        if _folio_num_in_range(fn, side, rng):
            cnum = ch.get("chapter_number", "?")
            part = ch.get("partition", "?")
            hits.append(f"ch.{cnum} ({part})")
    return "; ".join(hits)


def _parse_alto(raw_xml: bytes, stem: str) -> dict:
    root = ET.fromstring(raw_xml)
    ns_uri = root.tag.split("}")[0].strip("{") if "}" in root.tag else ""
    ns = {"a": ns_uri} if ns_uri else {}

    def findall(el: ET.Element, path: str) -> list[ET.Element]:
        return el.findall(path, ns) if ns else el.findall(path.replace("a:", ""))

    def find(el: ET.Element, path: str) -> ET.Element | None:
        return el.find(path, ns) if ns else el.find(path.replace("a:", ""))

    tag_map: dict[str, str] = {}
    for ot in findall(root, ".//a:OtherTag"):
        tid = ot.attrib.get("ID")
        if tid:
            tag_map[tid] = ot.attrib.get("LABEL", "")

    line_items: list[tuple[int, int, str, str]] = []
    empty_lines = 0
    for tl in findall(root, ".//a:TextLine"):
        s_el = find(tl, "a:String")
        raw_txt = s_el.attrib.get("CONTENT", "") if s_el is not None else ""
        # Normalize NBSP and collapse per-line whitespace deterministically.
        norm_txt = " ".join(raw_txt.replace("\u00a0", " ").split())
        if not norm_txt:
            empty_lines += 1
            continue
        norm_txt = unicodedata.normalize("NFC", norm_txt)
        vpos = int(float(tl.attrib.get("VPOS", "0")))
        hpos = int(float(tl.attrib.get("HPOS", "0")))
        llbls = [tag_map.get(t, t) for t in tl.attrib.get("TAGREFS", "").split()]
        if any("English" in x for x in llbls):
            lang_tag = "en"
        elif any("Latin" in x for x in llbls):
            lang_tag = "la"
        else:
            lang_tag = "other"
        line_items.append((vpos, hpos, lang_tag, norm_txt))

    # Preserve single-column reading order (top-to-bottom by VPOS, tie-break HPOS).
    line_items.sort(key=lambda x: (x[0], x[1]))
    lines = [x[3] for x in line_items]
    en_lines = sum(1 for x in line_items if x[2] == "en")
    la_lines = sum(1 for x in line_items if x[2] == "la")
    other_lines = sum(1 for x in line_items if x[2] == "other")
    truth = unicodedata.normalize("NFC", "\n".join(lines))
    pua = sorted({f"U+{ord(ch):04X}" for ch in truth if unicodedata.category(ch) == "Co"})

    page_el = find(root, ".//a:Page")
    xml_w = int(page_el.attrib["WIDTH"]) if page_el is not None and "WIDTH" in page_el.attrib else 0
    xml_h = int(page_el.attrib["HEIGHT"]) if page_el is not None and "HEIGHT" in page_el.attrib else 0

    return {
        "stem": stem,
        "folio": _folio_label(stem),
        "sort_key": _folio_sort_key(stem),
        "truth": truth,
        "line_count": len(lines),
        "en_lines": en_lines,
        "la_lines": la_lines,
        "other_lines": other_lines,
        "empty_lines": empty_lines,
        "pua": pua,
        "xml_size": (xml_w, xml_h),
    }


def select_folios(parsed: list[dict]) -> tuple[list[dict], dict[str, int]]:
    partial = [r for r in parsed if r["line_count"] < MIN_LINES]
    with_pua = [r for r in parsed if r["line_count"] >= MIN_LINES and r["pua"]]
    clean = [r for r in parsed if r["line_count"] >= MIN_LINES and not r["pua"]]

    bilingual = [r for r in clean if r["en_lines"] > 0 and r["la_lines"] > 0]
    la_only = [r for r in clean if r["en_lines"] == 0 and r["la_lines"] > 0]
    oe_only = [r for r in clean if r["en_lines"] > 0 and r["la_lines"] == 0]

    # Deterministically keep all 10 bilingual, all 10 Latin-only, and top 20 OE-only
    # (preferring zero empty lines, then highest line count, then folio order).
    oe_only_sorted = sorted(
        oe_only,
        key=lambda r: (r["empty_lines"] > 0, -r["line_count"], r["sort_key"]),
    )
    need_oe = TARGET_PAGES - len(bilingual) - len(la_only)
    if need_oe <= 0 or len(oe_only_sorted) < need_oe:
        raise ValueError(
            f"Cannot select {TARGET_PAGES} folios: bilingual={len(bilingual)}, "
            f"la_only={len(la_only)}, oe_only={len(oe_only_sorted)}"
        )

    selected = sorted(bilingual + la_only + oe_only_sorted[:need_oe], key=lambda r: r["sort_key"])
    if len(selected) != TARGET_PAGES:
        raise ValueError(f"Expected {TARGET_PAGES} selected folios, got {len(selected)}")
    stats = {
        "total_xml": len(parsed),
        "excluded_partial": len(partial),
        "excluded_pua": len(with_pua),
        "clean_candidates": len(clean),
        "selected_bilingual": len(bilingual),
        "selected_la_only": len(la_only),
        "selected_oe_only": need_oe,
    }
    return selected, stats


def stage(
    zip_path: Path,
    out_dir: Path,
    *,
    metadata_path: Path | None = None,
    keep: bool = False,
) -> list[dict]:
    _verify_md5(zip_path, ZIP_MD5)
    zip_sha256 = corpus.sha256(zip_path)
    chapters = _load_chapters(metadata_path)

    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = ext.kept_root() / "N68"
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)

    rows: list[dict] = []
    with zipfile.ZipFile(zip_path) as zf:
        names = [n for n in zf.namelist() if not n.startswith("__MACOSX/")]
        ann_map = {
            Path(n).stem: n
            for n in names
            if n.startswith("annotations/OCCC197_") and n.endswith(".xml")
        }
        img_map = {
            Path(n).stem: n
            for n in names
            if n.startswith("images/OCCC197_") and n.lower().endswith(".tif")
        }
        common_stems = sorted(set(ann_map) & set(img_map), key=_folio_sort_key)
        if not common_stems:
            raise ValueError("No matched OCCC197 XML/TIFF pairs found in zip")

        parsed = [_parse_alto(zf.read(ann_map[s]), s) for s in common_stems]
        selected, stats = select_folios(parsed)
        print(f"Selection stats: {stats}")

        for idx, rec in enumerate(selected, start=1):
            stem = rec["stem"]
            folio = rec["folio"]
            raw_tif = zf.read(img_map[stem])
            with Image.open(BytesIO(raw_tif)) as im:
                width, height = im.size
                if rec["xml_size"] != (0, 0) and rec["xml_size"] != (width, height):
                    raise ValueError(
                        f"{stem}: TIFF size {width}x{height} != XML size {rec['xml_size'][0]}x{rec['xml_size'][1]}"
                    )
                rgb = im.convert("RGB") if im.mode != "RGB" else im
                buf = BytesIO()
                rgb.save(buf, format="JPEG", quality=JPEG_QUALITY, optimize=True)
                jpg_bytes = buf.getvalue()

            pid = f"occc197-{folio}"
            out_stem = pages_dir / f"{SOURCE}__{pid}"
            dst_img = out_stem.with_suffix(".jpg")
            dst_txt = out_stem.with_suffix(".txt")
            dst_img.write_bytes(jpg_bytes)
            dst_txt.write_bytes((rec["truth"] + "\n").encode("utf-8"))
            if keep:
                shutil.copy2(dst_img, kept_dir / dst_img.name)
                shutil.copy2(dst_txt, kept_dir / dst_txt.name)

            if rec["en_lines"] > 0 and rec["la_lines"] > 0:
                lang_str = "Old English, Latin"
            elif rec["en_lines"] > 0:
                lang_str = "Old English"
            else:
                lang_str = "Latin"

            rows.append(
                {
                    "stratum": "N68",
                    "track": "breadth",
                    "source": SOURCE,
                    "page_id": pid,
                    "source_page": idx,
                    "source_folio": folio,
                    "source_filename": Path(img_map[stem]).name,
                    "source_xml": Path(ann_map[stem]).name,
                    "source_zip": ZIP_FILENAME,
                    "source_zip_md5": ZIP_MD5,
                    "source_zip_sha256": zip_sha256,
                    "collection": (
                        "Oxford, Corpus Christi College, MS 197 "
                        "(Bilingual Rule of St. Benedict; Digital Bodleian)"
                    ),
                    "chapters": _chapters_for_folio(stem, chapters),
                    "language": lang_str,
                    "script": "Latn",
                    "era": "10th century CE (c. 970–999 CE)",
                    "document_date": "c. 970–999 CE",
                    "publication_city": "Winchester/Worcester region (held in Oxford)",
                    "publication_country": "England",
                    "kind": "Non-scriptural monastic rule (Regula Sancti Benedicti, bilingual OE + Latin)",
                    "item_url": "https://digital.bodleian.ox.ac.uk/objects/5d0e482b-2222-455a-b75e-d8ca73e93c6b/",
                    "image_url": f"{FILES_API_PREFIX}/{ZIP_FILENAME}/content#{img_map[stem]}",
                    "reference_url": f"{FILES_API_PREFIX}/{ZIP_FILENAME}/content#{ann_map[stem]}",
                    "source_doi": ZENODO_DOI,
                    "licence": LICENCE,
                    "licence_permits_images": True,
                    "publish_image": False,
                    "convention": CONVENTION,
                    "contamination": CONTAMINATION,
                    "width": width,
                    "height": height,
                    "truth_lines": rec["line_count"],
                    "oe_lines": rec["en_lines"],
                    "la_lines": rec["la_lines"],
                    "other_lines": rec["other_lines"],
                    "truth_chars": len(rec["truth"]),
                    "image_sha256": corpus.sha256(dst_img),
                    "truth_sha256": corpus.sha256(dst_txt),
                }
            )

    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    digest = corpus.sha256(out_dir / "source-pairs.jsonl")
    total_lines = sum(r["truth_lines"] for r in rows)
    total_oe = sum(r["oe_lines"] for r in rows)
    total_la = sum(r["la_lines"] for r in rows)
    total_chars = sum(r["truth_chars"] for r in rows)
    print(
        f"Staged {len(rows)} folios, {total_lines} lines (OE={total_oe}, LA={total_la}), "
        f"{total_chars} chars -> {out_dir}"
    )
    print(f"source-pairs.jsonl sha256: {digest}")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zip", type=Path, required=True, help="Path to bilingual_RSB_GT.zip (or fetch-job content)")
    parser.add_argument("--metadata", type=Path, default=None, help="Optional path to BilingualRSB_metadata.csv")
    parser.add_argument("--out", type=Path, required=True, help="Output staging directory")
    parser.add_argument("--keep", action="store_true", help="Copy verified pairs to ext.kept_root()/N68")
    args = parser.parse_args()
    stage(args.zip, args.out, metadata_path=args.metadata, keep=args.keep)


if __name__ == "__main__":
    main()
