#!/usr/bin/env python3
"""Freeze 38 double-validated historical Romanian printed book pages (1891–1945).

Pulls untouched human-validated ProofreadPage transcriptions (`Category:Validat`,
quality level 4 — proofread and independently validated by a second editor
against the scan) from Romanian Wikisource (`ro.wikisource.org`) together with
matching public-domain page scans rendered from Wikimedia Commons PDF/DjVu files.

Selection rule (fixed, non-text): 16 candidate pre-1950 public-domain Romanian
books (1891–1945; literary criticism, essays, history, philosophy, travel,
ethnography, lectures, novel; excluding scripture and post-1950 party texts).
Within each book, `Category:Validat` page numbers are shuffled deterministically
by `sha256(f"N65:{file}:{page}")` and filtered for pure prose (no `<ref>`, tables,
poems, galleries, images, complex layout templates, or leftover markup; >= 500
NFC chars). Round-robin selection across the 16 books yields 40 pages; excluding
the 2 low-resolution (`width < 800 px`) scans from *Din Anglia* (330×531 px)
leaves 38 high-resolution pages (960–1280 px wide) across 15 books (1–3 pp. each).
"""
import argparse
from html import unescape
import json
from pathlib import Path
import re
import shutil
import unicodedata
from urllib.parse import quote

from PIL import Image

import common as corpus

STRATUM = "N66"
SOURCE = "ro-wikisource-print-1891-1945"
REVISION_URL = "https://ro.wikisource.org/wiki/Special:PermanentLink/{revid}"

LICENCE = (
    "Page scans: Public domain (pre-1950 Romanian editions on Wikimedia Commons). "
    "Transcriptions: Romanian Wikisource (ro.wikisource.org, ProofreadPage quality "
    "level 4 / Validat), CC BY-SA 4.0."
)
CONVENTION = (
    "Single-page scan of a historical printed Romanian book (1891–1945, Latin script). "
    "Read the main body text top-to-bottom verbatim as published on Romanian Wikisource "
    "(ProofreadPage quality level 4 / Validat). Exclude running headers and page numbers "
    "(`<noinclude>`). Preserve original historical orthography (e.g. pre-1953 spellings), "
    "punctuation (`„”`, `«»`, `–`, `—`), and canonical Unicode comma-below diacritics "
    "(`ș`, `ț`), NFC-normalized."
)
CONTAMINATION = (
    "Not a CHURRO-DS upstream corpus (verified against pinned CHURRO-DS cbeaba69). "
    "Public-domain pre-1950 Romanian printed books drawn from Romanian Wikisource "
    "`Category:Validat` (quality level 4) with pinned `Special:PermanentLink` revisions. "
    "Bench images stay outside the published repo (`publish_image: false`)."
)

QUALITY = re.compile(r'<pagequality\s+level="(\d+)"[^>]*/>')
NOINCLUDE = re.compile(r"<noinclude>.*?</noinclude>", re.S)
INCLUDEONLY = re.compile(r"<includeonly>.*?</includeonly>", re.S)
NOWIKI = re.compile(r"<nowiki\s*/>")
SECTION = re.compile(r"<section\s+[^>]*/>")
TEMPLATE = re.compile(r"\{\{([^{}]*)\}\}")


def _expand_template(match: re.Match[str]) -> str:
    raw = match.group(1).strip()
    parts = raw.split("|")
    name = parts[0].strip().lower()
    if name in ("nop", "fin", "sep", "separator", "dhr", "***", "separator personalizat"):
        return ""
    if name in (
        "c", "dreapta", "centrat", "mai mare", "x-mai mare", "xx-mai mare",
        "xxx-mai mare", "xxxx-mai mare", "mai mic", "lsp", "uc", "sc", "asc",
        "cifre stil vechi", "letrină",
    ) and len(parts) == 2:
        return parts[1]
    if name == "lang" and len(parts) >= 3:
        return parts[2]
    raise ValueError(f"Unreviewed Wikisource template: {name!r} in {match.group(0)!r}")


def proofread_body(wikitext: str) -> str:
    qm = QUALITY.search(wikitext)
    if not qm or int(qm.group(1)) != 4:
        raise ValueError("Wikisource page is not double-validated (quality != 4)")
    text = NOINCLUDE.sub("", wikitext)
    text = INCLUDEONLY.sub("", text)
    text = NOWIKI.sub("", text)
    text = SECTION.sub("", text)
    if re.search(r"<(ref|table|poem|gallery|math|center|div|span)", text, re.I):
        raise ValueError("Disallowed XML/HTML tag in body")
    if re.search(r"\[\[(File|Fișier|Imagine|Image|Category|Categorie):", text, re.I):
        raise ValueError("Disallowed media/category link in body")
    if "{|" in text:
        raise ValueError("Disallowed wikitable in body")
    text = text.replace("'''", "").replace("''", "")
    text = re.sub(r"<br\s*/?>", "\n", text, flags=re.I)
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
    selected_path = meta_dir / "selected-38.json"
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

        fn = item["file"]
        collection_name = re.sub(r"\.(pdf|djvu)$", "", fn)
        commons_url = item.get("commons_url") or (
            "https://commons.wikimedia.org/wiki/File:" + quote(fn.replace(" ", "_"))
        )

        rows.append(
            {
                "stratum": STRATUM,
                "track": "breadth",
                "source": SOURCE,
                "page_id": pid,
                "source_page": idx,
                "source_reference": f"{title}@{rev['revid']}",
                "source_metadata_sha256": meta_sha256,
                "collection": collection_name,
                "language": "Romanian",
                "script": "Latn",
                "era": "1891–1945 (historical printed Romanian books)",
                "document_date": str(item["year"]),
                "document_type": item["genre"],
                "publication_city": item["city"],
                "publication_country": "Romania",
                "kind": f"Historical printed Romanian book ({item['genre']}, {item['year']})",
                "item_url": commons_url,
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
    ap.add_argument("--keep", action="store_true", help="Copy verified pairs into extension-v1/kept/N66")
    args = ap.parse_args()
    stage(args.meta_dir, args.out_dir, keep=args.keep)


if __name__ == "__main__":
    main()
