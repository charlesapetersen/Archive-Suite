#!/usr/bin/env python3
"""Freeze 40 10th-century CE Byzantine Greek minuscule folios of Codex Palatinus graecus 23 (Greek Anthology, htr_cpgr23)."""
from __future__ import annotations

import argparse
from io import BytesIO
from pathlib import Path
import shutil
import tarfile
import unicodedata
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus
import extension_manifest as ext

SOURCE = "htr-cpgr23-palatine-anthology"
REPO_URL = "https://gitlab.huma-num.fr/ecrinum/anthologia/htr_cpgr23"
ARCHIVE_NAME = "htr_cpgr23-master.tar.gz"
ARCHIVE_SHA256 = "36cce469bb493837c4a3b783990d237c288499faee365c6192891f4ed6955d70"
HEIDELBERG_DOI = "10.11588/diglit.3449"
HEIDELBERG_URL = f"https://doi.org/{HEIDELBERG_DOI}"

TARGET_PAGES = 40
MIN_MAIN_LINES = 20

LICENCE = (
    "Codex palatinus graecus 23 - Ground Truth Dataset Medieval Greek Manuscripts (htr_cpgr23; "
    "Maxime Guénette, Mathilde Verstraete, Alix Chagué, Marcello Vitali-Rosati; "
    "Canada Research Chair on Digital Textualities, anthologiagraeca.org): "
    "Creative Commons Attribution 4.0 International (CC BY 4.0). "
    "Digital images from Universitätsbibliothek Heidelberg, Cod. Pal. graec. 23 "
    f"({HEIDELBERG_URL}; publish_image=false)."
)
CONVENTION = (
    "Diplomatic polytonic Ancient Greek transcription of 10th-century CE (c. 900–1000 CE, Constantinople) "
    "Byzantine round minuscule from Codex Heidelbergensis Palatinus graecus 23 (Anthologia Palatina / Greek Anthology). "
    "Sigma is always transcribed 'σ' (never 'ς'), reflecting the scribe's practice; abbreviations are left unresolved "
    "except where unambiguous; all punctuation is normalized to middle dot '·' (U+00B7). Editorial/structural symbols "
    "preserved verbatim per dataset README/table_CPgr23.csv: U+205B (⁛, start of epigram), U+22C7 (⋇, end of epigram), "
    "U+203B (※, start of scholia in main text), U+223B (∻, start of scholia in margin). Extracted deterministically "
    "from eScriptorium ALTO v4 XML: MainZone lines only, sorted top-to-bottom by (VPOS, HPOS), per-line whitespace "
    "collapsed, empty lines dropped, NFC-normalized (zero PUA code points, zero LLM edits). Excludes 4 XMLs without "
    "paired JPGs (cpgraec23-0174/0189/0190/0191.pdf_page_1) and 4 folios with 0 MainZone-labeled lines (177, 235, 236, 241). "
    "From the 62 remaining folios (>=20 MainZone lines), selects the 40 folios with the fewest MarginTextZone lines "
    "(ties broken by scan filename) to minimize marginalia noise under the MainZone-only reading convention. "
    "Original JPG bytes copied verbatim without re-encoding."
)
CONTAMINATION = (
    "CHURRO-DS UPSTREAM DEPOSIT: Full pinned CHURRO-DS cbeaba69 audit (churro_audit_stream.py, 107 shards / "
    "99,491 rows) found 40/40 exact image SHA-256 overlap (31 train-00069-of-00101, 4 dev-00001-of-00003, "
    "5 test-00001-of-00003), 9/9 heldout dev/test perceptual matches, and 24 metadata hits (heidelberg/cpgraec23_*). "
    "Per Rule 6, this stratum uses the original upstream htr_cpgr23 deposit only. EXCLUDE CHURRO-3B, any "
    "CHURRO-DS-trained model, Meleagre HTR models (Meleagre-NFC, Meleagre-NFD, Meleagre-NFD-finetuned), and any "
    "model trained on htr_cpgr23 / CPgr23 from scoring on N73."
)


def _local(tag: str) -> str:
    return tag.split("}", 1)[1] if "}" in tag else tag


def _parse_alto_mainzone(xml_bytes: bytes, stem: str) -> dict:
    root = ET.fromstring(xml_bytes)
    page_w = page_h = 0
    for el in root.iter():
        if _local(el.tag) == "Page":
            page_w = int(float(el.attrib.get("WIDTH", "0") or "0"))
            page_h = int(float(el.attrib.get("HEIGHT", "0") or "0"))
            break

    tag_map = {
        el.attrib.get("ID", ""): el.attrib.get("LABEL", "")
        for el in root.iter()
        if _local(el.tag) == "OtherTag"
    }

    main_lines: list[tuple[int, int, str]] = []
    margin_count = 0
    for tb in root.iter():
        if _local(tb.tag) != "TextBlock":
            continue
        zlabel = tag_map.get(tb.attrib.get("TAGREFS", ""), "")
        for tl in tb:
            if _local(tl.tag) != "TextLine":
                continue
            parts = [
                child.attrib.get("CONTENT", "")
                for child in tl
                if _local(child.tag) == "String" and child.attrib.get("CONTENT", "")
            ]
            txt = " ".join(" ".join(parts).split())
            if not txt:
                continue
            if zlabel == "MainZone":
                vpos = int(float(tl.attrib.get("VPOS", "0") or "0"))
                hpos = int(float(tl.attrib.get("HPOS", "0") or "0"))
                main_lines.append((vpos, hpos, unicodedata.normalize("NFC", txt)))
            elif zlabel == "MarginTextZone":
                margin_count += 1

    main_lines.sort(key=lambda x: (x[0], x[1]))
    truth = "\n".join(x[2] for x in main_lines)
    pua = sorted({f"U+{ord(c):04X}" for c in truth if unicodedata.category(c) == "Co"})
    return {
        "stem": stem,
        "xml_size": (page_w, page_h),
        "main_line_count": len(main_lines),
        "margin_line_count": margin_count,
        "truth": truth,
        "pua": pua,
    }


def stage(archive_path: Path, out_dir: Path, *, keep: bool = False) -> list[dict]:
    actual_sha = corpus.sha256(archive_path)
    if actual_sha != ARCHIVE_SHA256:
        raise ValueError(f"Archive SHA-256 mismatch: got {actual_sha}, expected {ARCHIVE_SHA256}")
    print(f"Verified archive SHA-256: {actual_sha}")

    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = ext.kept_root() / "N73"
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)

    rows: list[dict] = []
    with tarfile.open(archive_path, "r:gz") as tf:
        names = tf.getnames()
        xml_map = {
            Path(n).stem: n
            for n in names
            if n.startswith("htr_cpgr23-master/data/CPgr23/") and n.endswith(".xml")
        }
        jpg_map = {
            Path(n).stem: n
            for n in names
            if n.startswith("htr_cpgr23-master/data/CPgr23/") and n.lower().endswith(".jpg")
        }
        common_stems = sorted(set(xml_map) & set(jpg_map))
        parsed = [_parse_alto_mainzone(tf.extractfile(xml_map[s]).read(), s) for s in common_stems]

        eligible = [
            rec for rec in parsed
            if rec["main_line_count"] >= MIN_MAIN_LINES and not rec["pua"]
        ]
        # Prefer fewest marginalia lines to match MainZone-only convention, tie-break by stem
        eligible.sort(key=lambda r: (r["margin_line_count"], r["stem"]))
        selected = sorted(eligible[:TARGET_PAGES], key=lambda r: r["stem"])
        print(
            f"Paired={len(common_stems)}, eligible(>= {MIN_MAIN_LINES} MainZone, 0 PUA)={len(eligible)}, "
            f"selected={len(selected)}, max_margin_lines={max(r['margin_line_count'] for r in selected)}"
        )

        for idx, rec in enumerate(selected, start=1):
            stem = rec["stem"]
            jpg_bytes = tf.extractfile(jpg_map[stem]).read()
            with Image.open(BytesIO(jpg_bytes)) as im:
                width, height = im.size
            if rec["xml_size"] != (0, 0) and rec["xml_size"] != (width, height):
                raise ValueError(
                    f"{stem}: JPG size {width}x{height} != XML size {rec['xml_size'][0]}x{rec['xml_size'][1]}"
                )

            pid = stem.lower().replace("_", "-")
            out_stem = pages_dir / f"{SOURCE}__{pid}"
            dst_img = out_stem.with_suffix(".jpg")
            dst_txt = out_stem.with_suffix(".txt")
            dst_img.write_bytes(jpg_bytes)
            dst_txt.write_bytes((rec["truth"] + "\n").encode("utf-8"))
            if keep:
                shutil.copy2(dst_img, kept_dir / dst_img.name)
                shutil.copy2(dst_txt, kept_dir / dst_txt.name)

            rows.append(
                {
                    "stratum": "N73",
                    "track": "breadth",
                    "source": SOURCE,
                    "page_id": pid,
                    "source_page": idx,
                    "source_filename": Path(jpg_map[stem]).name,
                    "source_xml": Path(xml_map[stem]).name,
                    "source_archive": ARCHIVE_NAME,
                    "source_archive_sha256": ARCHIVE_SHA256,
                    "collection": (
                        "Codex Heidelbergensis Palatinus graecus 23 (Anthologia Palatina / Greek Anthology; "
                        "Universitätsbibliothek Heidelberg; htr_cpgr23)"
                    ),
                    "language": "Ancient Greek",
                    "script": "Grek",
                    "era": "10th century CE (c. 900–1000 CE)",
                    "document_date": "c. 900–1000 CE",
                    "publication_city": "Constantinople (held in Heidelberg)",
                    "publication_country": "Byzantine Empire / Turkey (held in Germany)",
                    "kind": "Non-scriptural classical Greek epigrams & poetry (Anthologia Palatina)",
                    "item_url": HEIDELBERG_URL,
                    "image_url": f"{REPO_URL}/-/raw/master/data/CPgr23/{Path(jpg_map[stem]).name}",
                    "reference_url": f"{REPO_URL}/-/raw/master/data/CPgr23/{Path(xml_map[stem]).name}",
                    "source_doi": HEIDELBERG_DOI,
                    "licence": LICENCE,
                    "licence_permits_images": True,
                    "publish_image": False,
                    "convention": CONVENTION,
                    "contamination": CONTAMINATION,
                    "width": width,
                    "height": height,
                    "truth_lines": rec["main_line_count"],
                    "margin_lines_excluded": rec["margin_line_count"],
                    "truth_chars": len(rec["truth"]),
                    "image_sha256": corpus.sha256(dst_img),
                    "truth_sha256": corpus.sha256(dst_txt),
                }
            )

    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    digest = corpus.sha256(out_dir / "source-pairs.jsonl")
    total_lines = sum(r["truth_lines"] for r in rows)
    total_chars = sum(r["truth_chars"] for r in rows)
    total_margin = sum(r["margin_lines_excluded"] for r in rows)
    print(
        f"Staged {len(rows)} folios, {total_lines} MainZone lines ({total_margin} margin lines excluded), "
        f"{total_chars} chars -> {out_dir}"
    )
    print(f"source-pairs.jsonl sha256: {digest}")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, required=True, help="Path to htr_cpgr23-master.tar.gz")
    parser.add_argument("--out", type=Path, required=True, help="Output staging directory")
    parser.add_argument("--keep", action="store_true", help="Copy verified pairs to ext.kept_root()/N73")
    args = parser.parse_args()
    stage(args.archive, args.out, keep=args.keep)


if __name__ == "__main__":
    main()
