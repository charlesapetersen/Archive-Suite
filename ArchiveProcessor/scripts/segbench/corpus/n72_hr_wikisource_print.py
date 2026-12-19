#!/usr/bin/env python3
"""Freeze 39 double-validated historical Croatian printed book pages (1889–1908).

Pulls untouched human-validated ProofreadPage transcriptions (`Kategorija:Provjereno`,
quality level 4 — proofread and independently validated by a second editor
against the scan) from Croatian Wikisource (`hr.wikisource.org`) together with
matching public-domain page scans rendered from Wikimedia Commons / Croatian
Wikisource DjVu files.

Selection rule (fixed, non-text): All 5 pre-1950 public-domain Croatian books
represented in `Kategorija:Provjereno` (1889–1908; literary criticism, orthography
manual, historical ethnography, literary preface, history — all Zagreb imprints).
Within each book, `Provjereno` page numbers are shuffled deterministically by
`sha256(f"hr-wikisource-print-1889-1908:{book}:{page}")` and filtered for pure
prose (no `<ref>`, tables, poems, galleries, images, `<small>`, `<nowiki>`,
interwiki links, or leftover markup; >= 500 NFC chars). Round-robin selection
across the 5 books yields 40 pages; excluding 1 low-resolution (`width < 800 px`)
scan (`ruski-pripovjedaci-1894-p010`, 500×789 px) leaves 39 high-resolution
pages (1280 px wide).
"""
import argparse
from html import unescape
import json
from pathlib import Path
import re
import shutil
import unicodedata

from PIL import Image

import common as corpus

STRATUM = "N72"
SOURCE = "hr-wikisource-print-1889-1908"
REVISION_URL = "https://hr.wikisource.org/wiki/Special:PermanentLink/{revid}"

LICENCE = (
    "Page scans: Public domain (pre-1950 Croatian editions on Wikimedia Commons "
    "and hr.wikisource.org). Transcriptions: Croatian Wikisource "
    "(hr.wikisource.org, ProofreadPage quality level 4 / Provjereno), CC BY-SA 4.0."
)
CONVENTION = (
    "Single-page scan of a historical printed Croatian book (1889–1908, Latin script). "
    "Read the main body text top-to-bottom verbatim as published on Croatian Wikisource "
    "(ProofreadPage quality level 4 / Provjereno). Exclude running headers and page "
    "numbers (`<noinclude>`). Preserve original historical orthography (e.g. pre-1892 "
    "etymological spellings such as `pripoviesti`, `obćenita`, `družtvo`), punctuation "
    "(`„”`, `»«`, `–`, `—`), and Croatian diacritics (`č`, `ć`, `đ`, `š`, `ž`), "
    "NFC-normalized."
)
CONTAMINATION = (
    "Not a CHURRO-DS upstream corpus (verified against pinned CHURRO-DS cbeaba69). "
    "Public-domain pre-1950 Croatian printed books drawn from Croatian Wikisource "
    "`Kategorija:Provjereno` (quality level 4) with pinned `Special:PermanentLink` "
    "revisions. Bench images stay outside the published repo (`publish_image: false`)."
)

QUALITY = re.compile(r'<pagequality\s+level="(\d+)"[^>]*/>')
NOINCLUDE = re.compile(r"<noinclude>.*?</noinclude>", re.S)
INCLUDEONLY = re.compile(r"<includeonly>.*?</includeonly>", re.S)
NOWIKI = re.compile(r"<nowiki\s*/>")
SECTION = re.compile(r"<section\s+[^>]*/>")
TEMPLATE = re.compile(r"\{\{([^{}]*)\}\}")


def _expand_template(match: re.Match[str]) -> str:
    parts = [p.strip() for p in match.group(1).split("|")]
    name = parts[0].lower()
    if name == "razmaknuto" and len(parts) == 2:
        return parts[1]
    if name in ("početak rastavljene riječi", "kraj rastavljene riječi") and len(parts) >= 2:
        return parts[1]
    raise ValueError(f"Unreviewed Wikisource template: {name!r} in {match.group(0)!r}")


def proofread_body(wikitext: str) -> str:
    qm = QUALITY.search(wikitext)
    if not qm or int(qm.group(1)) != 4:
        raise ValueError("Wikisource page is not double-validated (quality != 4)")
    text = NOINCLUDE.sub("", wikitext)
    text = INCLUDEONLY.sub("", text)
    text = NOWIKI.sub("", text)
    text = SECTION.sub("", text)
    if re.search(r"<(ref|table|poem|gallery|math|center|div|span|small|nowiki)", text, re.I):
        raise ValueError("Disallowed XML/HTML tag in body")
    if re.search(r"\[\[(File|Datoteka|Slika|Image|Category|Kategorija|:w:)", text, re.I):
        raise ValueError("Disallowed media/category/interwiki link in body")
    if "{|" in text:
        raise ValueError("Disallowed wikitable in body")
    text = text.replace("'''", "").replace("''", "")
    text = re.sub(r"</?br\s*/?>", "\n", text, flags=re.I)
    text = re.sub(r"</?p\s*/?>", "\n", text, flags=re.I)
    while TEMPLATE.search(text):
        text = TEMPLATE.sub(_expand_template, text)
    text = unescape(text)
    if re.search(r"[<>{}\[\]|]", text):
        raise ValueError("Leftover markup characters after cleaning")
    text = unicodedata.normalize("NFC", text)
    text = "\n".join(line.strip() for line in text.splitlines())
    text = re.sub(r"\n{3,}", "\n\n", text).strip()
    if len(text) < 500:
        raise ValueError(f"Cleaned text too short ({len(text)} chars < 500)")
    return text


def stage(meta_dir: Path, out_dir: Path, *, keep: bool = False) -> list[dict]:
    selected_path = meta_dir / "selected-39.json"
    revs_path = meta_dir / "pinned-revs-40.json"
    img_dir = meta_dir / "img"
    selected = json.loads(selected_path.read_text(encoding="utf-8"))
    revs = json.loads(revs_path.read_text(encoding="utf-8"))
    meta_sha256 = corpus.sha256(selected_path)

    pages_dir = out_dir / "pages"
    pages_dir.mkdir(parents=True, exist_ok=True)
    kept_dir = corpus.CACHE / "extension-v1" / "kept" / STRATUM
    if keep:
        kept_dir.mkdir(parents=True, exist_ok=True)

    rows: list[dict] = []
    for idx, item in enumerate(selected, 1):
        pid = item["page_id"]
        title = item["title"]
        rev = revs[title]
        if rev["revid"] != item["revid"]:
            raise ValueError(f"{pid}: revid mismatch {rev['revid']} != {item['revid']}")
        truth = proofread_body(rev["content"])

        src_img = img_dir / f"{pid}.jpg"
        if not src_img.exists():
            raise FileNotFoundError(f"Missing image: {src_img}")
        with Image.open(src_img) as im:
            if im.format != "JPEG":
                raise ValueError(f"{pid}: expected JPEG, got {im.format}")
            width, height = im.size
            if width < 800:
                raise ValueError(f"{pid}: width {width} < 800 px")
            im.load()

        dst_img = pages_dir / f"{SOURCE}__{pid}.jpg"
        dst_txt = pages_dir / f"{SOURCE}__{pid}.txt"
        shutil.copy2(src_img, dst_img)
        dst_txt.write_bytes((truth + "\n").encode("utf-8"))
        if keep:
            shutil.copy2(dst_img, kept_dir / dst_img.name)
            shutil.copy2(dst_txt, kept_dir / dst_txt.name)

        rows.append(
            {
                "stratum": STRATUM,
                "track": "breadth",
                "source": SOURCE,
                "page_id": pid,
                "source_page": idx,
                "source_reference": f"{title}@{rev['revid']}",
                "source_metadata_sha256": meta_sha256,
                "collection": item["collection"],
                "language": "Croatian",
                "script": "Latn",
                "era": "1889–1908 (historical printed Croatian books)",
                "document_date": str(item["document_date"]),
                "document_type": item["document_type"],
                "publication_city": "Zagreb",
                "publication_country": "Croatia",
                "kind": f"Historical printed Croatian book ({item['document_type']}, {item['document_date']})",
                "item_url": item["item_url"],
                "image_url": item["image_url"],
                "reference_url": REVISION_URL.format(revid=rev["revid"]),
                "licence": LICENCE,
                "licence_permits_images": True,
                "publish_image": False,
                "convention": CONVENTION,
                "contamination": CONTAMINATION,
                "width": width,
                "height": height,
                "truth_lines": len(truth.splitlines()),
                "truth_chars": len(truth),
                "image_sha256": corpus.sha256(dst_img),
                "truth_sha256": corpus.sha256(dst_txt),
            }
        )

    if len(rows) < 20:
        raise RuntimeError(f"Only {len(rows)} pages staged, need >= 20")

    corpus.write_jsonl(out_dir / "source-pairs.jsonl", rows)
    digest = corpus.sha256(out_dir / "source-pairs.jsonl")
    print(f"Staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}")
    print(f"source-pairs.jsonl sha256: {digest}")
    return rows


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("meta_dir", type=Path, help="Directory with selected-40.json, pinned-revs-40.json, img/")
    ap.add_argument("out_dir", type=Path, help="Staging output directory")
    ap.add_argument("--keep", action="store_true", help="Copy verified pairs into extension-v1/kept/N72")
    args = ap.parse_args()
    stage(args.meta_dir, args.out_dir, keep=args.keep)


if __name__ == "__main__":
    main()
