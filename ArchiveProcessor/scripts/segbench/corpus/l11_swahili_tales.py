#!/usr/bin/env python3
"""Freeze Swahili Tales pages from the NLS scan and pinned Wikisource revisions."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
from html import unescape
import json
from pathlib import Path
import re
import subprocess
import unicodedata

from PIL import Image


SOURCE = 'nls-steere-zanzibar-tales'
PDF = 'https://deriv.nls.uk/dcn23/8212/82127602.23.pdf'
PDF_SHA = 'a90bc56953a1f50354363ea88052c16f5878f89a3241dec0ac739b751dbe5283'
ITEM = 'https://archive.org/details/swahilitalesasto00stee'
TITLE = 'Page:Swahili tales.djvu'
WIKI = 'https://wikisource.org/w/index.php?oldid='
LONDON_IMPRINT = 'https://wikisource.org/wiki/Page:Swahili_tales.djvu/7'
CONVENTION = (
    'Read the Swahili body, including in-text headings, inset verse and riddles. '
    'Keep visible start and end fragments of words split across pages. '
    'Omit running heads, folios and digitization marks.'
)
TEMPLATE = re.compile(r'\{\{([^{}]+)\}\}')


def proofread_body(wikitext):
    header = re.search(r'<pagequality level="([34])"', wikitext)
    if header is None:
        raise ValueError('Expected a proofread or validated Wikisource page.')

    def substitute(match):
        name, *args = (part.strip() for part in match[1].split('|'))
        if name in ('nop', 'gap'):
            return ' '
        if name in ('hws', 'hyphenated word start'):
            return args[0] + '-'
        if name in ('hwe', 'sc', 'c', 'smaller'):
            return args[0]
        if name == 'left margin':
            return args[1]
        raise ValueError(f'Unreviewed Wikisource template: {name}')

    body = re.sub(r'<noinclude\b[^>]*>.*?</noinclude>', '', wikitext, flags=re.S)
    while TEMPLATE.search(body):
        body = TEMPLATE.sub(substitute, body)
    body = re.sub(r'<(?:section\b[^>]*|br\s*/?)>', '\n', body)
    body = unicodedata.normalize('NFC', unescape(body).replace("''", ''))
    if any(mark in body for mark in ('{{', '}}', '[[', ']]', '<', '>')):
        raise ValueError('Unreviewed markup in body.')
    return ' '.join(body.split()), int(header[1])


def freeze(pdf, references, stage, stratum='L11'):
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != PDF_SHA:
            raise ValueError('NLS scan differs from the pinned PDF.')
    revisions = json.loads(references.read_text(encoding='utf-8'))['query']['pages']
    selected = {}
    for item in revisions:
        title = re.fullmatch(re.escape(TITLE) + r'/(\d+)', item['title'])
        if not title:
            raise ValueError(f'Unexpected Wikisource title: {item["title"]}')
        leaf = int(title[1])
        page = leaf - 20
        if not 2 <= page <= 450 or page % 2 or page in selected:
            raise ValueError(f'Unexpected or repeated Swahili leaf: {leaf}')
        rev, = item['revisions']
        selected[page] = (rev['revid'], rev['slots']['main']['content'])
    if len(selected) != 40:
        raise ValueError('Expected forty pinned Swahili leaves.')

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for page, (revision, wikitext) in sorted(selected.items()):
        body, quality = proofread_body(wikitext)
        if len(body) < 200:
            raise ValueError(f'Incomplete reference for printed page {page}.')
        leaf = page + 20
        page_id = f'p{page:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        subprocess.run(['pdftoppm', '-f', str(leaf), '-l', str(leaf), '-singlefile',
                        '-scale-to', '1800', '-png', str(pdf), str(stem)], check=True)
        image = stem.with_suffix('.png').read_bytes()
        with Image.open(stem.with_suffix('.png')) as scan:
            width, height = scan.size
            if scan.format != 'PNG' or not width < height == 1800:
                raise ValueError(f'Expected a portrait PNG for printed page {page}.')
            scan.verify()
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        row = dict(
            stratum=stratum, source=SOURCE, page_id=page_id, printed_page=page, source_page=leaf,
            source_pdf_sha256=PDF_SHA, reference_revision=revision, reference_quality=quality,
            collection='Swahili Tales, as Told by Natives of Zanzibar (Edward Steere, 1870)',
            language='Swahili', script='Latn', era='19th century (1870)', kind='Printed book',
            item_url=f'{ITEM}/page/n{leaf - 1}', image_url=f'{PDF}#page={leaf}', reference_url=f'{WIKI}{revision}',
            licence='Public-domain 1870 edition, Internet Archive scan mirrored by the National Library of '
                    'Scotland. Wikisource contributor transcription under CC BY-SA 4.0.',
            convention=CONVENTION, contamination=f'Public historical edition. See the {stratum} pinned CHURRO-DS audit.',
            publish_image=False, licence_permits_images=True, width=width, height=height,
            image_sha256=sha256(image).hexdigest(), truth_sha256=sha256(truth).hexdigest(), truth_chars=len(body))
        if stratum == 'E17':
            row.update(publication_city='London', publication_country='GB', publication_imprint_url=LONDON_IMPRINT)
        rows.append(row)
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('pdf', type=Path)
    parser.add_argument('references', type=Path, help='MediaWiki query response containing pinned page revisions.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--stratum', choices=('L11', 'E17'), default='L11')
    args = parser.parse_args()
    freeze(args.pdf, args.references, args.stage, args.stratum)
