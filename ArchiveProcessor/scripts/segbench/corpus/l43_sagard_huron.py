#!/usr/bin/env python3
"""Freeze L43 from the Commons DjVu and pinned French Wikisource revisions.

Source: Gabriel Sagard, *Dictionaire de la langue huronne*, appended to
*Le Grand voyage du pays des Hurons* (Paris: Denys Moreau, 1632; Librairie
Tross reprint, Paris, 1865). The scan is the 472-page DjVu on Wikimedia
Commons. Forty pure two-column bilingual French–Wendat (Huron) dictionary
and phrasebook pages (leaves 322–338, of which 322–333 are quality 4
double-validated, and leaves 400–422, quality 3 proofread on French
Wikisource).
"""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
from html import unescape
import io
import json
from pathlib import Path
import re
import subprocess
import unicodedata

from PIL import Image

import gt_integrity as gt

SOURCE = 'commons-sagard-huron-1865'
DJVU_URL = (
    'https://upload.wikimedia.org/wikipedia/commons/7/7e/'
    'Sagard_-_Le_Grand_voyage_du_pays_des_Hurons_'
    '%28Avec_un_dictionnaire_de_la_langue_huronne%29%2C_Librairie_Tross%2C_1865.djvu'
)
DJVU_SHA = '4022b7a0eb193fcd2153179fc6c7fafcee1b679935b32872022ada9c7d48419c'
ITEM = (
    'https://commons.wikimedia.org/wiki/'
    'File:Sagard_-_Le_Grand_voyage_du_pays_des_Hurons_'
    '(Avec_un_dictionnaire_de_la_langue_huronne),_Librairie_Tross,_1865.djvu'
)
TITLE = (
    'Page:Sagard - Le Grand voyage du pays des Hurons '
    '(Avec un dictionnaire de la langue huronne), Librairie Tross, 1865.djvu'
)
REVISION = 'https://fr.wikisource.org/wiki/Special:PermanentLink/'

# Draw rule, applied before any reader ran: select the contiguous pure
# two-column bilingual dictionary pages at quality 3 or 4 with no ornamental
# headpiece (leaf 321 excluded) and no French-only index pages (leaves 453+
# excluded). Leaves 322–338 (17 pp., 12 q4 + 5 q3) and 400–422 (23 pp., all
# q3) give exactly 40 pages.
REVISIONS = {
    322: 15183110, 323: 13541148, 324: 13536658, 325: 13366505, 326: 13536661,
    327: 13536663, 328: 13536664, 329: 13366533, 330: 13366536, 331: 13536665,
    332: 13536666, 333: 13538278, 334: 13541149, 335: 13538678, 336: 15180708,
    337: 13538676, 338: 13538717, 400: 15167996, 401: 15168002, 402: 15168004,
    403: 15169206, 404: 15169219, 405: 15169239, 406: 15176357, 407: 15170814,
    408: 15170847, 409: 15171067, 410: 15171081, 411: 15180713, 412: 15171937,
    413: 15171971, 414: 15172616, 415: 15172617, 416: 15172623, 417: 15172621,
    418: 15172625, 419: 15172627, 420: 15173201, 421: 15173223, 422: 15174053,
}

CONVENTION = (
    'Two-column bilingual French–Wendat (Huron) dictionary page (1632 text, '
    '1865 Librairie Tross reprint). Read the entire left column top to bottom '
    'before the right column. Omit the two-column running heads (e.g. “Al”, '
    '“Mo”, “Pl”). Join words hyphenated across a line break within a page; '
    'keep page-break split syllables as printed. Retain historical long s (ſ), '
    'u/v and i/j conventions, ligatures, punctuation, and Wendat orthography '
    'verbatim as published on French Wikisource.'
)

QUALITY = re.compile(r'<pagequality\s+level="(\d+)"[^>]*/>')
NOINCLUDE = re.compile(r'<noinclude>.*?</noinclude>', re.S)
INCLUDEONLY = re.compile(r'<includeonly>.*?</includeonly>', re.S)
NOWIKI = re.compile(r'<nowiki\s*/>')
SECTION_TAG = re.compile(r'<section\s+[^>]*/>')
TEMPLATE = re.compile(r'\{\{([^{}]*)\}\}')


def _expand_templates(text):
    def substitute(match):
        raw = match[1].strip()
        if raw == '·':
            return '.'
        parts = raw.split('|')
        name = parts[0].strip()
        if name == 'colonnes':
            return ''
        if name in {'c', 't4'}:
            if len(parts) < 2:
                raise ValueError(f'Unexpected arity for {{{{{name}}}}}: {match[0]}')
            return parts[1]
        if name == 'rom':
            if parts[1:] == ['i']:
                return '1'
            raise ValueError(f'Unexpected {{{{rom}}}} argument: {match[0]}')
        if name == 'tiret':
            if len(parts) != 3:
                raise ValueError(f'Unexpected {{{{tiret}}}}: {match[0]}')
            return parts[1]
        if name == 'tiret2':
            if len(parts) != 3:
                raise ValueError(f'Unexpected {{{{tiret2}}}}: {match[0]}')
            return parts[2]
        raise ValueError(f'Unreviewed Wikisource template: {name} in {match[0]}')

    while TEMPLATE.search(text):
        text = TEMPLATE.sub(substitute, text)
    return text


def proofread_body(wikitext):
    quality_match = QUALITY.search(wikitext)
    if not quality_match or int(quality_match[1]) < 3:
        raise ValueError('Wikisource page is not proofread (quality < 3).')
    text = NOINCLUDE.sub('', wikitext)
    text = INCLUDEONLY.sub('', text)
    text = NOWIKI.sub('', text)
    text = SECTION_TAG.sub('', text)
    text = _expand_templates(text)
    text = text.replace("'''", '').replace("''", '')
    if re.search(r'[<>{}\[\]|]', text):
        raise ValueError(f'Unreviewed markup in body: {text[:240]!r}')
    body = unicodedata.normalize('NFC', unescape(text))
    body = ' '.join(body.split())
    return body, int(quality_match[1])


def render_djvu_page(djvu, leaf, dest_png, renderer):
    ppm = subprocess.run(
        [renderer, '-format=ppm', '-scale=300', f'-page={leaf}', str(djvu), '-'],
        check=True, capture_output=True,
    ).stdout
    with Image.open(io.BytesIO(ppm)) as scan:
        width, height = scan.size
        if width < 600 or height < 800 or width >= height:
            raise ValueError(f'Unexpected render dimensions {width}x{height} for leaf {leaf}.')
        scan.save(dest_png, format='PNG')
    return width, height


def freeze(djvu, revision_file, stage, renderer, skip_verify=False):
    with djvu.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != DJVU_SHA:
            raise ValueError('DjVu differs from the pinned Commons file.')
    selected = {}
    for item in json.loads(revision_file.read_text(encoding='utf-8')):
        title = re.fullmatch(re.escape(TITLE) + r'/(\d+)', item['title'])
        if not title or int(title[1]) in selected:
            raise ValueError(f'Unexpected or repeated Wikisource page: {item["title"]}')
        rev, = item['revisions']
        selected[int(title[1])] = (rev['revid'], rev['slots']['main']['content'])
    if {leaf: rev for leaf, (rev, _) in selected.items()} != REVISIONS:
        raise ValueError('Unexpected leaf or revision selection for L43.')

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, (revision, wikitext) in sorted(selected.items()):
        body, quality = proofread_body(wikitext)
        if len(body) < 500:
            raise ValueError(f'Incomplete reference on leaf {leaf} ({len(body)} chars).')
        page_id = f'p{leaf:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        png_path = stem.with_suffix('.png')
        width, height = render_djvu_page(djvu, leaf, png_path, renderer)
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='L43',
            source=SOURCE,
            page_id=page_id,
            source_page=leaf,
            source_djvu_sha256=DJVU_SHA,
            reference_revision=revision,
            reference_quality=quality,
            collection='Gabriel Sagard, Dictionaire de la langue huronne (1632; Librairie Tross 1865)',
            language='Wendat (Huron) and French',
            script='Latn',
            era='Early Modern North America (1632 / 1865 reprint)',
            kind='Printed bilingual dictionary',
            item_url=f'{ITEM}?page={leaf}',
            image_url=f'{DJVU_URL}#page={leaf}',
            reference_url=f'{REVISION}{revision}',
            licence='Public Domain (1632 text; 1865 Librairie Tross reprint on Wikimedia Commons). '
                    'French Wikisource contributors, pinned revision under CC BY-SA 4.0.',
            convention=CONVENTION,
            contamination='Public historical bilingual dictionary (French Wikisource, q3/q4 proofread). '
                          'See the L43 pinned CHURRO-DS audit.',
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
    parser.add_argument('djvu', type=Path)
    parser.add_argument('revision_file', type=Path, help='List of 40 pinned MediaWiki query pages.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--renderer', default='/opt/homebrew/bin/ddjvu')
    parser.add_argument('--skip-verify', action='store_true')
    args = parser.parse_args()
    freeze(args.djvu, args.revision_file, args.stage, args.renderer, skip_verify=args.skip_verify)
