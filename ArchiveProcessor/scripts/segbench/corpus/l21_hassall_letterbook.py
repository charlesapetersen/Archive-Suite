#!/usr/bin/env python3
"""Reconstruct L21 from State Library of NSW spread scans and volunteer transcripts."""
from argparse import ArgumentParser
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import unicodedata

from bs4 import BeautifulSoup
from PIL import Image

SOURCE = 'sl-nsw-hassall-letterbook'
COLLECTION = 'James Hassall letterbook, Series 12, Mitchell Library, State Library of New South Wales'
WORK = ('https://fromthepage.com/statelibrarynsw/hassall-family-papers-1793-2000/'
        'series-12-james-hassall-letter-book-1827-1846-1862-1870')
LICENSE = ('Public domain, 1827–1832 manuscripts. FromThePage volunteer transcriptions inherit '
           'the rights of the originals. Credit Mitchell Library, State Library of New South Wales.')
CONVENTION = ('One full leaf side per input. Read the handwritten letters, dates, addresses, signatures, '
              'lists and marginal entries. Follow the archive transcription’s order for entries alongside '
              'a letter. Omit folio labels, doodles and editorial notes. Keep short legible crossed-out '
              'words. Use [illegible] for unreadable text.')
IMAGE_INFO = re.compile(r'https://iiif\.sl\.nsw\.gov\.au/iiif/2/[^\s\"\']+\.jpg/info\.json')
EDITORIAL = re.compile(r"\[(?:Page \d+|new letter|(?:in )?margin(?: note)?|space|Fustian|met)\]", re.I)
BRACKETS = re.compile(r'\[([^\[\]]+)\]')


def digest(data):
    return sha256(data).hexdigest()


def spread_reference(html, asset):
    source = BeautifulSoup(html, 'html.parser')
    if source.select_one('h1.headline_title').get_text(strip=True) != asset:
        raise ValueError(f'Transcript does not identify {asset}.')
    if source.select_one('.page_status').get_text(' ', strip=True) != 'Status: Complete':
        raise ValueError(f'Transcript for {asset} is awaiting review.')
    preview = source.select_one('.page-preview')
    lines = []
    for paragraph in preview.find_all('p'):
        for line_break in paragraph.find_all('br'):
            line_break.replace_with('\n')
        lines.extend(' '.join(line.split()) for line in paragraph.get_text().splitlines() if line.strip())
    image_info, = set(IMAGE_INFO.findall(html))
    return lines, image_info.removesuffix('info.json') + 'full/2400,/0/default.jpg'


def leaf_reference(lines):
    text = '\n'.join(lines)
    text = EDITORIAL.sub('', text)
    text = text.replace("[underlined 'T']", 'T').replace('[p? (per) Corwin?]', 'per Corwin')
    text = BRACKETS.sub(lambda m: '[illegible]' if 'indecipherable' in m[1].lower() else m[1].rstrip('?'), text)
    return unicodedata.normalize('NFC', '\n'.join(' '.join(line.split()) for line in text.splitlines()
                                                if line.strip()) + '\n')


def assets(stage, asset, transcript_id, crop, split_lines):
    html = (stage / 'html' / f'{transcript_id}.html').read_text()
    lines, image_url = spread_reference(html, asset)
    start, stop = split_lines
    if not 0 <= start < stop <= len(lines):
        raise ValueError(f'Invalid reference line span for {asset}.')
    truth = leaf_reference(lines[start:stop])
    raw = (stage / 'source' / f'{asset}-wide.jpg').read_bytes()
    left, top, right, bottom = crop
    with Image.open(BytesIO(raw)) as scan:
        if not (0 <= left < right <= scan.width and 0 <= top < bottom <= scan.height):
            raise ValueError(f'Invalid leaf crop for {asset}.')
        page = scan.crop(crop).convert('L')
        output = BytesIO()
        page.save(output, format='PNG')
    metadata = dict(image_url=image_url, scan_sha256=digest(raw),
                    spread_text_sha256=digest('\n'.join(lines).encode()),
                    image_sha256=digest(output.getvalue()), truth_sha256=digest(truth.encode()),
                    truth_chars=len(truth.strip()), width=page.width, height=page.height)
    return metadata, output.getvalue(), truth


def write_leaf(pages, page_id, image, truth):
    stem = f'{SOURCE}__{page_id}'
    (pages / f'{stem}.png').write_bytes(image)
    (pages / f'{stem}.txt').write_text(truth, encoding='utf-8')


def restore(rows, stage):
    if len(rows) != 40 or len({row['page_id'] for row in rows}) != 40:
        raise ValueError('Expected exactly 40 distinct L21 leaf sides.')
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    for row in rows:
        page_id = row['page_id']
        metadata, image, truth = assets(stage, row['scan_id'], row['transcript_id'],
                                        row['scan_crop'], row['transcript_lines'])
        if any(row[field] != value for field, value in metadata.items()):
            raise ValueError(f'{page_id}: original or reconstructed asset differs from the manifest.')
        write_leaf(pages, page_id, image, truth)


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('stage', type=Path, help='Scratch directory with source/ JPEGs and html/ transcripts.')
    args = parser.parse_args()
    restore([row for line in args.manifest.read_text().splitlines() if (row := json.loads(line))['stratum'] == 'L21'],
            args.stage)
