#!/usr/bin/env python3
"""Freeze L27 from the Commons DjVu and pinned Swedish Wikisource revisions."""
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

SOURCE = 'commons-marcus-nordiska-essayer'
DJVU = 'https://upload.wikimedia.org/wikipedia/commons/f/f0/Nordiska_Essayer.djvu'
DJVU_SHA = '7699aac9f86cb9d308e30a64b20b433724d3fdb1178527b41ae1491dc566c1eb'
ITEM = 'https://commons.wikimedia.org/wiki/File:Nordiska_Essayer.djvu'
TITLE = 'Sida:Nordiska Essayer.djvu'
REVISION = 'https://sv.wikisource.org/wiki/Special:PermanentLink/'
LEAVES = range(19, 293, 7)
CONVENTION = (
    'Read the body, including headings, quotations and verse, followed by footnotes. '
    'Omit footnote markers, folios and printer signatures. Retain printed spelling and punctuation, '
    'including page-edge fragments. Rejoin words split by line wrapping inside the page.'
)
TEMPLATE = re.compile(r'\{\{([^{}]+)\}\}')


def proofread_body(wikitext):
    quality = re.search(r'<pagequality level="([34])"', wikitext)
    if quality is None:
        raise ValueError('Expected a proofread or validated Wikisource page.')
    body = re.sub(r'<noinclude\b[^>]*>.*?</noinclude>', '', wikitext, flags=re.S)
    footnotes = re.findall(r'<ref>(.*?)</ref>', body, flags=re.S)
    body = re.sub(r'<ref>.*?</ref>', '', body, flags=re.S)
    body = '\n\n'.join([body, *footnotes])

    def substitute(match):
        name, *args = (part.strip() for part in match[1].split('|'))
        if name in ('Tomrad', 'Tre stjärnor'):
            return '\n\n'
        if name in ('c', 'sp', 'sc', 'm', 'större', 'nowrap', 'indraget stycke', 'rättelse'):
            # Rättelse's first argument retains the printed form.
            return args[0]
        raise ValueError(f'Unreviewed Wikisource template: {name}')

    while TEMPLATE.search(body):
        body = TEMPLATE.sub(substitute, body)
    body = re.sub(r'</?poem\b[^>]*>', '\n', body)
    body = re.sub(r'(?m)^:+[ \t]*', '', body)
    body = re.sub(r'\xAD[ \t]*\n[ \t]*(?=\w)', '', body)
    body = unicodedata.normalize('NFC', unescape(body).replace("'''", '').replace("''", '').replace('\u00ad', ''))
    if any(mark in body for mark in ('{{', '}}', '[[', ']]', '<', '>')):
        raise ValueError('Unreviewed markup in body.')
    return ' '.join(body.split()), int(quality[1])


def freeze(djvu, revision_file, stage, renderer):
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
    if sorted(selected) != list(LEAVES):
        raise ValueError('Unexpected leaf selection for L27.')

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, (revision, wikitext) in sorted(selected.items()):
        printed = leaf - 7
        body, quality = proofread_body(wikitext)
        if len(body) < 280:
            raise ValueError(f'Incomplete reference on printed page {printed}.')
        page_id = f'p{printed:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        rendered = subprocess.check_output([renderer, '-format=ppm', '-size=1800x1800', f'-page={leaf}', str(djvu)])
        with Image.open(io.BytesIO(rendered)) as scan:
            width, height = scan.size
            if not width < height == 1800:
                raise ValueError(f'Unexpected render dimensions for leaf {leaf}.')
            scan.save(stem.with_suffix('.png'))
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='L27', source=SOURCE, page_id=page_id, printed_page=printed, source_page=leaf,
            source_djvu_sha256=DJVU_SHA, reference_revision=revision, reference_quality=quality,
            collection='Nordiska essayer (Carl David Marcus, Helsingfors, 1923)',
            language='Swedish', script='Latn', era='20th century (1923)', kind='Printed book',
            item_url=f'{ITEM}?page={leaf}', image_url=f'{DJVU}#page={leaf}', reference_url=f'{REVISION}{revision}',
            licence='Public Domain Mark 1.0 (Commons facsimile). Swedish Wikisource contributors, '
                    'pinned revision under CC BY-SA 4.0.',
            convention=CONVENTION, contamination='Public historical edition. See the L27 pinned CHURRO-DS audit.',
            publish_image=False, licence_permits_images=True, width=width, height=height,
            image_sha256=sha256(stem.with_suffix('.png').read_bytes()).hexdigest(),
            truth_sha256=sha256(truth).hexdigest(), truth_chars=len(body)))
    gt.verify_draws(rows)
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('djvu', type=Path)
    parser.add_argument('revision_file', type=Path, help='List of forty pinned MediaWiki query pages.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--renderer', default='ddjvu')
    args = parser.parse_args()
    freeze(args.djvu, args.revision_file, args.stage, args.renderer)
