#!/usr/bin/env python3
"""Freeze L26 from the Commons PDF and pinned multilingual Wikisource revisions."""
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

SOURCE = 'commons-garvie-dakota-1893'
PDF_URL = (
    'https://upload.wikimedia.org/wikipedia/commons/d/d8/'
    'Abraham_Lincoln_toni_kin%2C_qa_Aesop_tawoyake_kin_%3D_'
    'Life_of_Abraham_Lincoln_and_Aesop%27s_fables_%28IA_abrahamlincolnt00garv%29.pdf'
)
PDF_SHA = 'd62568aa3882ef3d091e7fbaed10fab59f2600f8dbe48bb489f2875ce029e302'
ITEM = (
    'https://commons.wikimedia.org/wiki/File:'
    'Abraham_Lincoln_toni_kin,_qa_Aesop_tawoyake_kin_=_Life_of_Abraham_Lincoln_and_Aesop%27s_fables_(IA_abrahamlincolnt00garv).pdf'
)
TITLE = (
    'Page:Abraham Lincoln toni kin, qa Aesop tawoyake kin = '
    "Life of Abraham Lincoln and Aesop's fables (IA abrahamlincolnt00garv).pdf"
)
REVISION = 'https://wikisource.org/wiki/Special:PermanentLink/'
LEAVES = (*range(7, 20), *range(23, 31))
PRINTED_BY_LEAF = {
    **{leaf: leaf - 2 for leaf in range(7, 20)},
    **{leaf: leaf - 20 for leaf in range(23, 31)},
}
CONVENTION = (
    'Read the printed Dakota body, including headings and titles, omitting running heads, folios '
    'and decorative rules. Retain historical Riggs-orthography spelling, diacritics and punctuation, '
    'including page-edge word fragments. Rejoin words split by line wrapping inside the page.'
)
TEMPLATE = re.compile(r'\{\{([^{}]+)\}\}')


def proofread_body(wikitext):
    quality = re.search(r'<pagequality level="([34])"', wikitext)
    if quality is None:
        raise ValueError('Expected a proofread or validated Wikisource page.')
    body = re.sub(r'<noinclude\b[^>]*>.*?</noinclude>', '', wikitext, flags=re.S)

    def substitute(match):
        name, *args = (part.strip() for part in match[1].split('|'))
        if name == 'nop':
            return ''
        if name in ('c', 'sc', 'x-smaller'):
            inner = args[0] if args else ''
            if re.fullmatch(r'[—\-]+', inner):
                return ''
            return inner
        raise ValueError(f'Unreviewed Wikisource template: {name}')

    while TEMPLATE.search(body):
        body = TEMPLATE.sub(substitute, body)
    body = re.sub(r'\xAD[ \t]*\n[ \t]*(?=\w)', '', body)
    body = unicodedata.normalize(
        'NFC', unescape(body).replace("'''", '').replace("''", '').replace('\u00ad', '')
    )
    if any(mark in body for mark in ('{{', '}}', '[[', ']]', '<', '>')):
        raise ValueError('Unreviewed markup in body.')
    return ' '.join(body.split()), int(quality[1])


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
        raise ValueError('Unexpected leaf selection for L26.')

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, (revision, wikitext) in sorted(selected.items()):
        printed = PRINTED_BY_LEAF[leaf]
        body, quality = proofread_body(wikitext)
        if len(body) < 100:
            raise ValueError(f'Incomplete reference on leaf {leaf}.')
        page_id = f'p{leaf:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        png_path = stem.with_suffix('.png')
        width, height = render_pdf_page(pdf, leaf, png_path, renderer)
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='L26',
            source=SOURCE,
            page_id=page_id,
            printed_page=printed,
            source_page=leaf,
            source_pdf_sha256=PDF_SHA,
            reference_revision=revision,
            reference_quality=quality,
            collection="Abraham Lincoln toni kin, qa Aesop tawoyake kin (Santee Agency, Nebraska, 1893)",
            language='Dakota',
            script='Latn',
            era='19th century (1893)',
            kind='Printed book',
            item_url=f'{ITEM}?page={leaf}',
            image_url=f'{PDF_URL}#page={leaf}',
            reference_url=f'{REVISION}{revision}',
            licence='Public Domain (1893 U.S. imprint, Internet Archive / Wikimedia Commons). '
                    'Multilingual Wikisource contributors, pinned revision under CC BY-SA 4.0.',
            convention=CONVENTION,
            contamination='Public historical edition (Wikisource proofread April 2026). '
                          'See the L26 pinned CHURRO-DS audit.',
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
    parser.add_argument('revision_file', type=Path, help='List of 21 pinned MediaWiki query pages.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--renderer', default='pdftoppm')
    parser.add_argument('--skip-verify', action='store_true')
    args = parser.parse_args()
    freeze(args.pdf, args.revision_file, args.stage, args.renderer, skip_verify=args.skip_verify)
