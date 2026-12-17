#!/usr/bin/env python3
"""Freeze L35 from the Commons PDF and pinned Spanish Wikisource revisions.

Source: Manuel Manquilef, *Comentarios del Pueblo Araucano II: La Jimnasia
Nacional (Juegos, Ejercicios y Bailes)* (Santiago de Chile, 1914; Memoria
Chilena 8193; *Revista de Folklore Chileno*, tomo IV / *Anales de la
Universidad de Chile*, tomo CXXXIV). Forty bilingual Mapudungun and Spanish
parallel-column pages, proofread (quality 3) on Spanish Wikisource with
``Modernizacion=N`` (diplomatic 1914 orthography preserved as published).
"""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
from html import unescape
import json
from pathlib import Path
import re
import subprocess
import tempfile
import unicodedata

from PIL import Image

import gt_integrity as gt

SOURCE = 'commons-manquilef-mapudungun-1914'
PDF_URL = (
    'https://upload.wikimedia.org/wikipedia/commons/1/18/'
    'Comentarios_del_Pueblo_Araucano_II.pdf'
)
PDF_SHA = '5997e646555c22067d7b23bf4f1c8d32d5185ad1e10d4e249ed8f74ffd4a561b'
ITEM = 'https://commons.wikimedia.org/wiki/File:Comentarios_del_Pueblo_Araucano_II.pdf'
TITLE = 'Página:Comentarios del Pueblo Araucano II.pdf'
REVISION = 'https://es.wikisource.org/wiki/Special:PermanentLink/'

# 40 clean, footnote-free, illustration-free parallel-column Mapudungun/Spanish
# leaves from the 151-page proofread (q3) Memoria Chilena 8193 scan.
LEAVES = (
    31, 33, 34, 36, 37, 38, 39, 40, 41, 42,
    43, 51, 56, 58, 59, 60, 61, 63, 65, 67,
    72, 75, 76, 77, 78, 79, 81, 83, 86, 87,
    88, 132, 133, 134, 135, 136, 138, 139, 145, 147,
)

# Monograph page numbers from the Spanish Wikisource Index <pagelist>
# (2=1, 21=21, 46=47, 89=91, 95..107=img, 108=97, 109=99, 129=121, 142=135).
PRINTED_BY_LEAF = {
    31: 31, 33: 33, 34: 34, 36: 36, 37: 37, 38: 38, 39: 39, 40: 40, 41: 41, 42: 42,
    43: 43, 51: 52, 56: 57, 58: 59, 59: 60, 60: 61, 61: 62, 63: 64, 65: 66, 67: 68,
    72: 73, 75: 76, 76: 77, 77: 78, 78: 79, 79: 80, 81: 82, 83: 84, 86: 87, 87: 88,
    88: 89, 132: 124, 133: 125, 134: 126, 135: 127, 136: 128, 138: 130, 139: 131,
    145: 138, 147: 140,
}

CONVENTION = (
    'Read the printed bilingual Mapudungun and Spanish body from top to bottom. '
    'For each two-column parallel block separated by a vertical rule, read the '
    'entire left column top to bottom before the right column. Include section '
    'headings and omit running heads, folios and decorative rules. Retain the '
    '1914 publication’s Mapudungun orthography (including ņ, ü, ñ) and Chilean '
    'Spanish spelling (ortografía de Bello) exactly as published on Spanish Wikisource.'
)

QUALITY = re.compile(r'<pagequality\s+level="(\d+)"[^>]*/>')
INCLUDEONLY = re.compile(r'<includeonly>.*?</includeonly>', re.S)
NOINCLUDE_TAG = re.compile(r'</?noinclude>')
TEMPLATE = re.compile(r'\{\{([^{}]*)\}\}')
TABLE_BLOCK = re.compile(r'\{\|[^\n]*\n(.*?)\n\|\}', re.S)


def _expand_templates(text):
    def substitute(match):
        parts = match[1].split('|')
        name = parts[0].strip()
        if name in {'cp', 'línea', 'np', 'npt'}:
            return ''
        if name in {'may', 't5'}:
            if len(parts) != 2:
                raise ValueError(f'Unexpected arity for {{{{{name}}}}}: {match[0]}')
            return parts[1]
        if name == 't4':
            # {{t4|Heading|id=§4}} or {{t4|Heading}}
            return parts[1]
        if name == 'bloque':
            # {{bloque|class=_sumario|Text}}
            for p in parts[1:]:
                if '=' not in p:
                    return p
            raise ValueError(f'Unexpected {{{{bloque}}}}: {match[0]}')
        if name == 'bloque derecha':
            # {{bloque derecha|ancho=50%|Text|menor}}
            positional = [p for p in parts[1:] if '=' not in p and p.strip() != 'menor']
            if len(positional) != 1:
                raise ValueError(f'Unexpected {{{{bloque derecha}}}}: {match[0]}')
            return positional[0]
        raise ValueError(f'Unreviewed Wikisource template: {name} in {match[0]}')

    while TEMPLATE.search(text):
        text = TEMPLATE.sub(substitute, text)
    return text


def _parse_table(table_inner):
    left_col = []
    right_col = []
    rows = re.split(r'^\s*\|-[^\n]*$', table_inner, flags=re.M)
    for raw_row in rows:
        lines = [ln for ln in raw_row.splitlines() if ln.strip()]
        if not lines:
            continue
        # Combine multiline cells starting with '|'
        cells = []
        for ln in lines:
            if ln.startswith('|'):
                # Handle inline '||' column separator
                if '||' in ln:
                    sub = ln[1:].split('||')
                    cells.extend(s.strip() for s in sub)
                else:
                    cells.append(ln[1:].strip())
            else:
                if not cells:
                    raise ValueError(f'Orphan text inside table row: {ln!r}')
                cells[-1] = (cells[-1] + ' ' + ln.strip()).strip()
        if not any(cells):
            continue
        if len(cells) > 2:
            raise ValueError(f'Expected at most 2 columns in table row, got {len(cells)}: {cells!r}')
        if cells[0]:
            left_col.append(cells[0])
        if len(cells) == 2 and cells[1]:
            right_col.append(cells[1])
    return ' '.join(left_col + right_col)


def proofread_body(wikitext):
    quality_match = QUALITY.search(wikitext)
    if not quality_match or int(quality_match[1]) < 3:
        raise ValueError('Wikisource page is not proofread (quality < 3).')
    # Render the Page: view: drop transclusion-only <includeonly> blocks,
    # unwrap <noinclude> so printed top/bottom continuation rows remain.
    text = INCLUDEONLY.sub('', wikitext)
    text = QUALITY.sub('', text)
    text = NOINCLUDE_TAG.sub('', text)
    text = _expand_templates(text)

    # Split into alternating full-width prose/headings and 2-column comp tables.
    segments = []
    pos = 0
    for m in TABLE_BLOCK.finditer(text):
        before = text[pos:m.start()].strip()
        if before:
            segments.append(before)
        segments.append(_parse_table(m[1]))
        pos = m.end()
    after = text[pos:].strip()
    if after:
        segments.append(after)

    body = ' '.join(segments)
    body = re.sub(r'\xAD[ \t]*\n[ \t]*(?=\w)', '', body)
    body = unicodedata.normalize(
        'NFC', unescape(body).replace("'''", '').replace("''", '').replace('\u00ad', '')
    )
    body = ' '.join(body.split())
    if any(mark in body for mark in ('{{', '}}', '[[', ']]', '<', '>', '{|', '|}', '|-', '||')):
        raise ValueError(f'Unreviewed markup in body: {body[:200]!r}')
    if '|' in body:
        raise ValueError(f'Stray pipe character in body: {body[:200]!r}')
    return body, int(quality_match[1])


def render_pdf_page(pdf_path, leaf, dest_png, renderer):
    with tempfile.TemporaryDirectory() as tmp:
        prefix = Path(tmp) / 'page'
        subprocess.run(
            [renderer, '-png', '-r', '300', '-f', str(leaf), '-l', str(leaf), str(pdf_path), str(prefix)],
            check=True,
        )
        matches = sorted(Path(tmp).glob('page-*.png'))
        if len(matches) != 1:
            raise ValueError(f'Expected 1 rendered PNG for leaf {leaf}, got {len(matches)}.')
        with Image.open(matches[0]) as scan:
            width, height = scan.size
            if width < 600 or height < 800 or width >= height:
                raise ValueError(f'Unexpected render dimensions {width}x{height} for leaf {leaf}.')
        dest_png.write_bytes(matches[0].read_bytes())
        return width, height


def freeze(pdf, revision_file, stage, renderer, skip_verify=False):
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != PDF_SHA:
            raise ValueError('PDF differs from the pinned Commons file.')
    selected = {}
    for item in json.loads(revision_file.read_text(encoding='utf-8')):
        title = re.fullmatch(re.escape(TITLE) + r'/(\d+)', item['title'])
        if not title or int(title[1]) in selected:
            raise ValueError(f'Unexpected or repeated Wikisource page: {item["title"]}')
        rev, = item['revisions']
        selected[int(title[1])] = (rev['revid'], rev['slots']['main']['content'])
    if sorted(selected) != list(LEAVES):
        raise ValueError('Unexpected leaf selection for L35.')

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, (revision, wikitext) in sorted(selected.items()):
        printed = PRINTED_BY_LEAF[leaf]
        body, quality = proofread_body(wikitext)
        if len(body) < 400:
            raise ValueError(f'Incomplete reference on leaf {leaf} ({len(body)} chars).')
        page_id = f'p{leaf:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        png_path = stem.with_suffix('.png')
        width, height = render_pdf_page(pdf, leaf, png_path, renderer)
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='L35',
            source=SOURCE,
            page_id=page_id,
            printed_page=printed,
            source_page=leaf,
            source_pdf_sha256=PDF_SHA,
            reference_revision=revision,
            reference_quality=quality,
            collection='Comentarios del Pueblo Araucano II: La Jimnasia Nacional (Santiago de Chile, 1914)',
            language='Mapudungun and Spanish',
            script='Latn',
            era='20th century (1914)',
            kind='Printed bilingual ethnography',
            item_url=f'{ITEM}?page={leaf}',
            image_url=f'{PDF_URL}#page={leaf}',
            reference_url=f'{REVISION}{revision}',
            licence='Public Domain (1914 Chilean imprint, author Manuel Manquilef d. 1950, '
                    'Memoria Chilena 8193 / Wikimedia Commons). '
                    'Spanish Wikisource contributors, pinned revision under CC BY-SA 4.0.',
            convention=CONVENTION,
            contamination='Public historical edition (Memoria Chilena 8193; Spanish Wikisource '
                          'proofread 2021–2022). See the L35 pinned CHURRO-DS audit.',
            publish_image=False,
            licence_permits_images=True,
            width=width,
            height=height,
            image_sha256=sha256(png_path.read_bytes()).hexdigest(),
            truth_sha256=sha256(truth).hexdigest(),
            truth_chars=len(body),
        ))
    if not skip_verify:
        gt.verify_draws(rows)
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('pdf', type=Path)
    parser.add_argument('revision_file', type=Path, help='List of 40 pinned MediaWiki query pages.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--renderer', default='pdftoppm')
    parser.add_argument('--skip-verify', action='store_true')
    args = parser.parse_args()
    freeze(args.pdf, args.revision_file, args.stage, args.renderer, skip_verify=args.skip_verify)
