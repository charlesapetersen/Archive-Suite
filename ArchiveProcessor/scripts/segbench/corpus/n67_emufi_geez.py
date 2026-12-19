#!/usr/bin/env python3
"""Freeze N67 from geezorg/emufi-training-set (BL Or 719, 1431–1434; BL Or 699, 1746–1755) Classical Ethiopic (Geʾez) manuscripts."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import unicodedata
from urllib.request import Request, urlopen
import xml.etree.ElementTree as ET
import zipfile

from PIL import Image

import gt_integrity as gt

SOURCE = 'emufi-bl-geez'
REPO = 'https://github.com/geezorg/emufi-training-set'
RAW_BASE = 'https://raw.githubusercontent.com/geezorg/emufi-training-set'
REVISION = '205878a7b80902a61777d39bc14dc075f9655990'

# EMUFI Private Use Area (PUA) -> standard Unicode Ethiopic mapping.
# Verified visually against EMUFI-Simple-Inventory-v1_1.pdf, OR-719-EMUFI.pdf,
# OR-699-EMUFI.pdf, and the manuscript folio images.
EMUFI_TO_UNICODE = {
    # Bichromatic / rubricated Ethiopic full stops (።, U+1362)
    '\uf490': '\u1362',  # 4-dot bichromatic full stop
    '\uf491': '\u1362',  # bichromatic full stop variant
    '\uf4a2': '\u1362',  # red diamond cluster full stop
    '\uf4b7': '\u1362',  # red diamond-dash full stop
    '\uf4bf': '\u1362',  # red diamond cluster full stop
    '\uf484': '\u1362',  # vertical red-dot full stop
    '\uf487': '\u1362',  # vertical red-dot separator/stop
    # Bichromatic minor-pause separator (፣, U+1363)
    '\uf4ef': '\u1363',  # red-black vertical double-dot pause mark
    # Ornamental borders / line fillers (dropped, not lexical text)
    '\uf4ca': '',        # harag cross-ornament header row (OR-699 f4r)
    '\uf4dd': '',        # horizontal dotted border divider (OR-699 f4v)
    '\uf4c4': '',        # red dot-dash line filler (OR-719)
    '\uf4c5': '',        # red dot-dash line filler (OR-719)
    # Rubricated Ethiopic numerals (U+1369–U+137C), verified from EMUFI p. 4 & context
    '\uf51d': '\u1371',  # ፱ (9): "ሮ፡፱፡አውራኅ" (9 months)
    '\uf5fc': '\u1369',  # ፩ (1): "፩መነኮስ፡ቅዱስ", "፩ወልድ"
    '\uf5fd': '\u136a',  # ፪ (2): "፲ወ፪አርድእት" (12 apostles)
    '\uf605': '\u1372',  # ፲ (10): "፲ወ፪አርድእት" (12 apostles)
    '\uf626': '\u1369',  # ፩ (1): "፩ምግባር", "ሰማዕኩ፡፩ቃለ"
}

CONVENTION = (
    'Full two-column manuscript folio side rendered at 150 DPI from the pinned British Library '
    'facsimile PDFs in geezorg/emufi-training-set (Or 719, 1431–1434, Gadla Qeddus Lālibalā; '
    'Or 699, 1746–1755, History of Baralam and Yewasef). Read both columns of the Classical Ethiopic '
    '(Geʾez) parchment manuscript in logical reading order (left column top-to-bottom, then right '
    'column top-to-bottom), one reference line per manuscript line. EMUFI private-use bichromatic '
    'punctuation and rubricated numeral codepoints are mapped deterministically to standard Unicode '
    'Ethiopic (።, ፣, ፩–፲); purely ornamental harag borders and dotted line dividers are omitted. '
    'Preserve original manuscript orthography without modernizing.'
)

NS = {'w': 'http://schemas.openxmlformats.org/wordprocessingml/2006/main'}

# (ms_id, pdf_rel, docx_rel, shelfmark, work_title, date, folio_labels, pdf_pages, skip_doc_col_indices)
# Note: OR-699.pdf duplicates physical folio 3 (f005r) on PDF page 4; PDF page 4 is excluded.
# OR-699-EMUFI.docx has a single divider-only paragraph block at index 3 (U+F4DD x23), excluded.
MANUSCRIPTS = (
    (
        'OR-719',
        'OR-719/OR-719.pdf',
        'OR-719/OR-719-EMUFI.docx',
        'British Library Or 719',
        'Gadla Qeddus Lālibalā (The Acts of Lālibalā)',
        '1431–1434',
        ('f007r', 'f007v', 'f008r', 'f008v', 'f009r', 'f009v', 'f010r', 'f010v', 'f011r', 'f011v', 'f012r'),
        (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11),
        frozenset(),
        'https://www.bl.uk/manuscripts/FullDisplay.aspx?ref=Or_719',
        'Medieval (15th century)',
    ),
    (
        'OR-699',
        'OR-699/OR-699.pdf',
        'OR-699/OR-699-EMUFI.docx',
        'British Library Or 699',
        'Gadlōmu la-qeddusān Baralām wa-Yewāsef (The History of Baralam and Yewasef)',
        '1746–1755',
        ('f004r', 'f004v', 'f005r', 'f005v', 'f006r', 'f006v', 'f007r', 'f007v', 'f008r'),
        (1, 2, 3, 5, 6, 7, 8, 9, 10),
        frozenset({3}),
        'https://www.bl.uk/manuscripts/FullDisplay.aspx?ref=Or_699',
        'Early Modern (18th century)',
    ),
)

LICENCE = (
    'British Library Ethiopian manuscript usage statement: not in copyright under Ethiopian law '
    '(cultural heritage reuse with respect). Transcription from geezorg/emufi-training-set '
    '(GNU AGPL-3.0 / EMUFI project).'
)


def _download(url: str, dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 0:
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    req = Request(url, headers={'User-Agent': 'ArchiveSuite-bench/1.0'})
    with urlopen(req, timeout=120) as resp:
        data = resp.read()
    tmp = dest.with_suffix(dest.suffix + '.part')
    tmp.write_bytes(data)
    tmp.replace(dest)


def _parse_columns(docx_path: Path, skip_indices: frozenset[int]) -> list[list[str]]:
    with zipfile.ZipFile(docx_path) as zf:
        root = ET.fromstring(zf.read('word/document.xml'))
    body = root.find('w:body', NS)
    raw_cols: list[list[str]] = []
    cur: list[str] = []
    for p in body.findall('w:p', NS):
        txt = ''.join(t.text or '' for t in p.findall('.//w:t', NS))
        if txt.strip():
            cur.append(txt)
        elif cur:
            raw_cols.append(cur)
            cur = []
    if cur:
        raw_cols.append(cur)
    return [c for i, c in enumerate(raw_cols) if i not in skip_indices]


def _normalize_line(line: str) -> str:
    out_chars: list[str] = []
    for ch in line:
        if ch in EMUFI_TO_UNICODE:
            out_chars.append(EMUFI_TO_UNICODE[ch])
        else:
            cp = ord(ch)
            if 0xE000 <= cp <= 0xF8FF or cp >= 0xF0000:
                raise ValueError(f'Unmapped PUA codepoint U+{cp:04X} in line: {line!r}')
            out_chars.append(ch)
    cleaned = ''.join(out_chars)
    # Collapse spaces around dropped ornaments and strip trailing spaces
    cleaned = ' '.join(cleaned.split()).strip()
    return unicodedata.normalize('NFC', cleaned)


def _clean_column(col: list[str]) -> list[str]:
    lines: list[str] = []
    for raw in col:
        norm = _normalize_line(raw)
        if norm:
            lines.append(norm)
    return lines


def fetch(raw_dir: Path) -> None:
    raw_dir.mkdir(parents=True, exist_ok=True)
    for ms_id, pdf_rel, docx_rel, *_ in MANUSCRIPTS:
        _download(f'{RAW_BASE}/{REVISION}/{pdf_rel}', raw_dir / f'{ms_id}.pdf')
        _download(f'{RAW_BASE}/{REVISION}/{docx_rel}', raw_dir / f'{ms_id}-EMUFI.docx')


def freeze(raw_dir: Path, stage: Path, *, verify: bool = True) -> None:
    pages_dir = stage / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows: list[dict] = []

    for ms_id, pdf_rel, docx_rel, shelfmark, work_title, doc_date, folios, pdf_pages, skip_cols, item_url, era in MANUSCRIPTS:
        pdf_path = raw_dir / f'{ms_id}.pdf'
        docx_path = raw_dir / f'{ms_id}-EMUFI.docx'
        pdf_sha = sha256(pdf_path.read_bytes()).hexdigest()
        docx_sha = sha256(docx_path.read_bytes()).hexdigest()

        cols = _parse_columns(docx_path, skip_cols)
        if len(cols) != 2 * len(folios):
            raise ValueError(f'{ms_id}: expected {2 * len(folios)} columns, got {len(cols)}')

        ms_stem = ms_id.lower().replace('-', '_')
        render_dir = stage / f'_render_{ms_stem}'
        render_dir.mkdir(parents=True, exist_ok=True)

        for idx, (folio, pdf_page) in enumerate(zip(folios, pdf_pages)):
            page_id = f'{ms_stem}_{folio}'
            prefix = render_dir / page_id
            subprocess.run(
                ['pdftoppm', '-png', '-r', '150', '-f', str(pdf_page), '-l', str(pdf_page), '-singlefile', str(pdf_path), str(prefix)],
                check=True,
            )
            rendered = prefix.with_suffix('.png')
            img_path = pages_dir / f'{page_id}.png'
            img_bytes = rendered.read_bytes()
            img_path.write_bytes(img_bytes)
            with Image.open(img_path) as im:
                im.load()
                width, height = im.size

            left_col = _clean_column(cols[2 * idx])
            right_col = _clean_column(cols[2 * idx + 1])
            body = '\n'.join(left_col) + '\n\n' + '\n'.join(right_col)
            txt_bytes = body.encode('utf-8')
            txt_path = pages_dir / f'{page_id}.txt'
            txt_path.write_bytes(txt_bytes)

            # Verify zero residual PUA
            for ch in body:
                cp = ord(ch)
                if 0xE000 <= cp <= 0xF8FF or cp >= 0xF0000:
                    raise ValueError(f'{page_id}: residual PUA U+{cp:04X}')

            rows.append({
                'collection': f'{shelfmark} — {work_title} (via geezorg/emufi-training-set)',
                'contamination': (
                    'Small niche GitHub Transkribus/EMUFI training repository (2023, not in CHURRO-DS). '
                    'Exclude Ethiopic-specialist HTR models fine-tuned on BL Or 719 or Or 699 / EMUFI '
                    'unless shelfmark exclusion is verified. See the N67 pre-freeze audit.'
                ),
                'convention': CONVENTION,
                'document_date': doc_date,
                'document_type': 'Hagiography / religious narrative manuscript',
                'edition_citation': f'geezorg/emufi-training-set ({REVISION[:8]}), {docx_rel}',
                'era': era,
                'folio': folio,
                'height': height,
                'image_sha256': sha256(img_bytes).hexdigest(),
                'item_url': item_url,
                'kind': 'Handwritten parchment manuscript',
                'language': 'Classical Ethiopic (Geʾez)',
                'library': 'British Library',
                'licence': LICENCE,
                'licence_permits_images': False,
                'page_id': page_id,
                'pdf_page': pdf_page,
                'publication_city': 'Lalibela / Northern Ethiopia' if ms_id == 'OR-719' else 'Ethiopia',
                'publication_country': 'Ethiopia',
                'publish_image': False,
                'reference_docx_sha256': docx_sha,
                'reference_revision': REVISION,
                'reference_url': f'{REPO}/blob/{REVISION}/{docx_rel}',
                'script': 'Ethi',
                'shelfmark': shelfmark,
                'source': SOURCE,
                'source_pdf_sha256': pdf_sha,
                'source_pdf_url': f'{REPO}/blob/{REVISION}/{pdf_rel}',
                'stratum': 'N67',
                'track': 'breadth',
                'truth_chars': len(body),
                'truth_lines': len(left_col) + len(right_col),
                'truth_sha256': sha256(txt_bytes).hexdigest(),
                'width': width,
            })

    out = stage / 'source-pairs.jsonl'
    out.write_text(''.join(json.dumps(r, ensure_ascii=False, sort_keys=True) + '\n' for r in rows), encoding='utf-8')
    digest = gt.draw_digest(rows)
    total_chars = sum(r['truth_chars'] for r in rows)
    total_lines = sum(r['truth_lines'] for r in rows)
    print(f'Staged {len(rows)} pages, {total_lines} lines, {total_chars} chars, digest={digest}')
    if verify:
        gt.check_stratum_rows(rows)


def main() -> None:
    ap = ArgumentParser()
    sub = ap.add_subparsers(dest='cmd', required=True)
    p_fetch = sub.add_parser('fetch')
    p_fetch.add_argument('--raw', type=Path, required=True)
    p_freeze = sub.add_parser('freeze')
    p_freeze.add_argument('--raw', type=Path, required=True)
    p_freeze.add_argument('--stage', type=Path, required=True)
    p_freeze.add_argument('--no-verify', action='store_true')
    args = ap.parse_args()
    if args.cmd == 'fetch':
        fetch(args.raw)
    else:
        freeze(args.raw, args.stage, verify=not args.no_verify)


if __name__ == '__main__':
    main()
