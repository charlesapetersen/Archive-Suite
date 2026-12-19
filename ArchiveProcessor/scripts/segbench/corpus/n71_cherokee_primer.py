#!/usr/bin/env python3
"""Freeze N71 from the Commons DjVu and pinned multilingual Wikisource revisions.

Source: *Cherokee Primer* (Park Hill: Mission Press, Edwin Archer, Printer, 1854;
Yale Collection of Western Americana, Beinecke Rare Book and Manuscript Library,
Call Number Zc15 C5b 854ch). The scan is the 24-page DjVu on Wikimedia Commons.
All twenty secular reading-primer pages (leaves 1–20: title page, Cherokee
syllabary chart, illustrated vocabulary tables, short reading lessons, punctuation
guide, and Cherokee numerals 1–1000). Leaves 21–24 (*Catechism* / ᎠᏛᏛᎲᏍᎩ) are
excluded by the non-scriptural/non-doctrinal exposure rule (Check 1).

Four pages (1, 3, 4, 5) are ProofreadPage quality 4 (double-validated) and
sixteen pages (2, 6–20) are quality 3 (proofread) on multilingual Wikisource
(wikisource.org). Complementary to N42 (handwritten Cherokee manuscripts).
"""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
import json
from pathlib import Path
import re
import subprocess
import unicodedata

from PIL import Image

import gt_integrity as gt

STRATUM = 'N71'
SOURCE = 'commons-cherokee-primer-1854'
DJVU_URL = 'https://upload.wikimedia.org/wikipedia/commons/f/f6/Cherokee_Primer.djvu'
DJVU_SHA256 = 'ae64d4b1b9731b4fb42f88d5e62c812d57107016555d6123859f77ee666dacea'
DJVU_SHA1 = '111582056a643476e967029b01da066d63f41992'
ITEM_URL = 'https://commons.wikimedia.org/wiki/File:Cherokee_Primer.djvu'
REVISION_BASE = 'https://wikisource.org/wiki/Special:PermanentLink/'

# Draw rule, applied before any reader ran: all twenty secular pages (1–20)
# of the 24-page primer. Pages 21–24 are the Catechism and are excluded.
DRAW = tuple(range(1, 21))

# Pinned ProofreadPage revisions from wikisource.org (2026-12-19).
PINNED_REVISIONS = {
    1: (1389499, 4),
    2: (1389510, 3),
    3: (1389515, 4),
    4: (1389516, 4),
    5: (1389518, 4),
    6: (1389517, 3),
    7: (1389520, 3),
    8: (1389519, 3),
    9: (1389521, 3),
    10: (1389500, 3),
    11: (1389501, 3),
    12: (1389502, 3),
    13: (1389503, 3),
    14: (1389504, 3),
    15: (1389505, 3),
    16: (1389506, 3),
    17: (1389507, 3),
    18: (1389509, 3),
    19: (1389508, 3),
    20: (1389511, 3),
}

CONVENTION = (
    'Printed 1854 Cherokee syllabary reading primer (Park Hill, Mission Press, '
    'Indian Territory / Oklahoma; Yale Beinecke Zc15 C5b 854ch). Omit the running '
    'header and printed page number, woodcut illustrations, and decorative rules. '
    'Read tables row by row, left to right, separating cells by a single space. '
    'Retain original Cherokee syllabary Unicode (U+13A0–U+13FF), English title-page '
    'lines, Roman and Arabic numerals, and punctuation verbatim as published on '
    'multilingual Wikisource (wikisource.org).'
)

QUALITY = re.compile(r'<pagequality\s+level="(\d+)"[^>]*/>')
NOINCLUDE = re.compile(r'<noinclude>.*?</noinclude>', re.S)
INCLUDEONLY = re.compile(r'</?includeonly>')
NOWIKI = re.compile(r'<nowiki\s*/>')
SECTION_TAG = re.compile(r'<section\s+[^>]*/>')
IMAGE_TAG = re.compile(r'\[\[(?:image|file):[^\]]*\]\]', re.I)
CATEGORY_TAG = re.compile(r'\[\[Category:[^\]]*\]\]', re.I)
DROP_TEMPLATE = re.compile(r'\{\{(?:rule|nop)(?:\|[^{}]*)?\}\}', re.I)
UNWRAP_TEMPLATE = re.compile(r'\{\{(?:center|uc|c|sc)\|([^{}]*)\}\}', re.I)


def proofread_body(wikitext: str) -> str:
    qm = QUALITY.search(wikitext)
    if not qm or int(qm[1]) < 3:
        raise ValueError('Wikisource page is not proofread (quality < 3).')
    text = NOINCLUDE.sub('', wikitext)
    text = INCLUDEONLY.sub('', text)
    text = NOWIKI.sub('', text)
    text = SECTION_TAG.sub('', text)
    text = IMAGE_TAG.sub('', text)
    text = CATEGORY_TAG.sub('', text)
    text = DROP_TEMPLATE.sub('', text)
    for _ in range(4):
        updated = UNWRAP_TEMPLATE.sub(r'\1', text)
        if updated == text:
            break
        text = updated
    text = text.replace("'''", '').replace("''", '')

    lines = []
    for raw in text.splitlines():
        s = raw.strip()
        if s in ('{|', '|}', '|-'):
            continue
        if s.startswith('|'):
            s = s.lstrip('|').strip()
            cells = [re.sub(r'\s+', ' ', c.strip()) for c in s.split('||')]
            s = ' '.join(c for c in cells if c)
        else:
            s = re.sub(r'\s+', ' ', s)
        if s:
            lines.append(s)

    out = unicodedata.normalize('NFC', '\n'.join(lines).strip())
    if not out:
        raise ValueError('Empty extracted text.')
    if re.search(r'[<>{}\[\]|]', out):
        bad = re.findall(r'[<>{}\[\]|]', out)
        raise ValueError(f'Residual markup characters found: {bad[:10]}')
    return out


def render_page(djvu_path: Path, page_num: int, out_png: Path) -> tuple[int, int]:
    tif = out_png.with_suffix('.tmp.tif')
    try:
        subprocess.run(
            ['ddjvu', '-format=tiff', f'-page={page_num}', '-size=1600x2700', str(djvu_path), str(tif)],
            check=True,
        )
        with Image.open(tif) as im:
            rgb = im.convert('RGB')
            rgb.save(out_png, format='PNG', optimize=False)
            return rgb.size
    finally:
        tif.unlink(missing_ok=True)


def build_stage(djvu_path: Path, revisions_path: Path, stage_dir: Path, keep_dir: Path | None = None) -> list[dict]:
    with djvu_path.open('rb') as fh:
        actual_sha256 = file_digest(fh, 'sha256').hexdigest()
    if actual_sha256 != DJVU_SHA256:
        raise ValueError(f'DjVu SHA-256 mismatch: {actual_sha256} != {DJVU_SHA256}')

    revs = json.loads(revisions_path.read_text(encoding='utf-8'))
    stage_dir.mkdir(parents=True, exist_ok=True)
    rows = []

    for page_num in DRAW:
        entry = revs[str(page_num)]
        pinned_rev, pinned_q = PINNED_REVISIONS[page_num]
        if int(entry['revid']) != pinned_rev:
            raise ValueError(f'Page {page_num} revid mismatch: {entry["revid"]} != {pinned_rev}')
        if int(entry['quality']) != pinned_q:
            raise ValueError(f'Page {page_num} quality mismatch: {entry["quality"]} != {pinned_q}')

        pid = f'p{page_num:02d}'
        png_path = stage_dir / f'{pid}.png'
        txt_path = stage_dir / f'{pid}.txt'

        width, height = render_page(djvu_path, page_num, png_path)
        text = proofread_body(entry['wikitext'])
        txt_bytes = (text + '\n').encode('utf-8')
        txt_path.write_bytes(txt_bytes)

        with png_path.open('rb') as fh:
            img_sha = file_digest(fh, 'sha256').hexdigest()
        truth_sha = sha256(txt_bytes).hexdigest()

        rows.append({
            'collection': 'Cherokee Primer (Park Hill: Mission Press, 1854; Yale Beinecke Zc15 C5b 854ch)',
            'contamination': 'Public historical 1854 Cherokee syllabary reading primer (multilingual Wikisource, q3/q4 proofread). See the N71 pinned CHURRO-DS audit.',
            'convention': CONVENTION,
            'era': '19th-century North America / Cherokee Nation (1854)',
            'height': height,
            'image_sha256': img_sha,
            'image_url': f'{DJVU_URL}#page={page_num}',
            'item_url': f'{ITEM_URL}?page={page_num}',
            'kind': 'Printed syllabary reading primer',
            'language': 'Cherokee',
            'licence': 'Public Domain (1854 Park Hill Mission Press imprint on Wikimedia Commons). Multilingual Wikisource contributors, pinned revision under CC BY-SA 4.0.',
            'licence_permits_images': True,
            'page_id': pid,
            'publish_image': False,
            'reference_quality': pinned_q,
            'reference_revision': pinned_rev,
            'reference_url': f'{REVISION_BASE}{pinned_rev}',
            'script': 'Cher',
            'source': SOURCE,
            'source_djvu_sha256': DJVU_SHA256,
            'source_page': page_num,
            'stratum': STRATUM,
            'truth_chars': len(text),
            'truth_sha256': truth_sha,
            'width': width,
        })

    pairs_path = stage_dir / 'source-pairs.jsonl'
    pairs_path.write_text(
        ''.join(json.dumps(r, ensure_ascii=False, sort_keys=True) + '\n' for r in rows),
        encoding='utf-8',
    )

    if keep_dir is not None:
        keep_dir.mkdir(parents=True, exist_ok=True)
        for page_num in DRAW:
            pid = f'p{page_num:02d}'
            (keep_dir / f'{pid}.png').write_bytes((stage_dir / f'{pid}.png').read_bytes())
            (keep_dir / f'{pid}.txt').write_bytes((stage_dir / f'{pid}.txt').read_bytes())
        (keep_dir / 'source-pairs.jsonl').write_bytes(pairs_path.read_bytes())

    return rows


def main():
    ap = ArgumentParser(description=__doc__)
    ap.add_argument('--djvu', type=Path, required=True)
    ap.add_argument('--revisions', type=Path, required=True)
    ap.add_argument('--out', type=Path, required=True)
    ap.add_argument('--keep', type=Path, default=None)
    args = ap.parse_args()

    rows = build_stage(args.djvu, args.revisions, args.out, args.keep)
    digest = gt.draw_digest(rows)
    total_chars = sum(r['truth_chars'] for r in rows)
    print(f'Staged {len(rows)} pages for {STRATUM} ({total_chars} chars), draw_digest={digest}')


if __name__ == '__main__':
    main()
