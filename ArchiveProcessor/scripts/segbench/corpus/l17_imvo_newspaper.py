#!/usr/bin/env python3
"""Reproduce L17 from the pinned Cory Library and IsiXIT PDF pairs."""
from argparse import ArgumentParser
from collections import defaultdict
from hashlib import file_digest, sha256
from pathlib import Path
import json
import re
import subprocess
from tempfile import TemporaryDirectory
import unicodedata
import xml.etree.ElementTree as ET

from PIL import Image

SOURCE = 'emandulo-imvo-zabantsundu'
CONVENTION = (
    'Read all five newspaper columns left to right and top to bottom within a column, including '
    'headlines, notices and advertisements in every language present. Omit the running title and '
    'folio above the columns. Rejoin words split by line wrapping inside a column.'
)


def digest(path):
    with path.open('rb') as stream:
        return file_digest(stream, 'sha256').hexdigest()


def pdf_page(pdf, page):
    number = str(page)
    markup = subprocess.check_output([
        'pdftotext', '-f', number, '-l', number, '-bbox-layout', str(pdf), '-'
    ])
    element = ET.fromstring(markup).find('.//{*}page')
    if element is None:
        raise ValueError(f'Missing reference PDF page {page} in {pdf.name}.')
    return element


def reference_text(page, gutters, top):
    """Assign PDF text to physical columns, even when extraction joins two lines."""
    width, height = (float(page.get(k)) for k in ('width', 'height'))
    columns = [defaultdict(list) for _ in range(len(gutters) + 1)]
    for line in page.findall('.//{*}line'):
        y = float(line.get('yMin'))
        if y < top * height:
            continue
        for word in line.findall('{*}word'):
            left, right = (float(word.get(k)) for k in ('xMin', 'xMax'))
            column = sum((left + right) / (2 * width) >= gutter for gutter in gutters)
            columns[column][y].append((left, word.text or ''))

    paragraphs = []
    for column in columns:
        # PDF glyph runs on one line can begin at slightly different heights.
        groups = []
        line_y = float('-inf')
        for y, words in sorted(column.items()):
            if y - line_y > 4:
                groups.append([])
                line_y = y
            groups[-1].extend(words)
        lines = [' '.join(word for _, word in sorted(group)) for group in groups]
        text = '\n'.join(lines)
        text = re.sub(r'(?<=\w)[-\u00ad]\n(?=[^\W\d_])', '', text)
        paragraphs.append(' '.join(unicodedata.normalize('NFC', text).replace('\u00ad', '').split()))
    if any(len(text.split()) < 90 for text in paragraphs):
        raise ValueError('Reference does not have five substantial newspaper columns.')
    return '\n\n'.join(paragraphs) + '\n'


def render(scan, frame, crop, output):
    with TemporaryDirectory(dir=output.parent, prefix='imvo-raster-') as folder:
        stem = Path(folder) / 'frame'
        subprocess.run(['pdfimages', '-f', str(frame), '-l', str(frame), '-j', str(scan), str(stem)], check=True)
        raw, = list(Path(folder).glob('frame-*.jpg'))
        raster_sha = digest(raw)
        with Image.open(raw) as frame_image:
            left, top, right, bottom = crop
            if not (0 <= left < right <= frame_image.width and 0 <= top < bottom <= frame_image.height):
                raise ValueError(f'Crop lies outside scan frame {frame} of {scan.name}.')
            clipped = frame_image.crop(crop).convert('L')
            clipped.thumbnail((2400, 2400), Image.Resampling.LANCZOS)
            clipped.save(output)
    return raster_sha, *clipped.size


def restore(rows, stage):
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    if len(rows) != 40 or len({row['page_id'] for row in rows}) != 40:
        raise ValueError('Expected exactly 40 distinct L17 rows.')
    for row in rows:
        issue = row['issue_date']
        scan = stage / 'source' / f'{issue}-scan.pdf'
        reference = stage / 'source' / f'{issue}-reference.pdf'
        if (digest(scan), digest(reference)) != (row['scan_pdf_sha256'], row['reference_pdf_sha256']):
            raise ValueError(f'Source PDF differs from the frozen pair for {issue}.')
        stem = pages / f'{SOURCE}__{row["page_id"]}'
        truth = reference_text(pdf_page(reference, row['reference_page']), row['reference_gutters'], row['reference_top'])
        if (sha256(truth.encode()).hexdigest(), len(truth.strip())) != (row['truth_sha256'], row['truth_chars']):
            raise ValueError(f'Reconstructed reference differs on {row["page_id"]}.')
        with TemporaryDirectory(dir=pages, prefix='imvo-verify-') as folder:
            image, text = Path(folder) / 'page.png', Path(folder) / 'page.txt'
            raster, width, height = render(scan, row['scan_frame'], row['scan_crop'], image)
            if (raster, width, height, digest(image)) != (
                row['scan_raster_sha256'], row['width'], row['height'], row['image_sha256']
            ):
                raise ValueError(f'Reconstructed image differs on {row["page_id"]}.')
            text.write_text(truth, encoding='utf-8')
            image.replace(stem.with_suffix('.png'))
            text.replace(stem.with_suffix('.txt'))


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('stage', type=Path, help='Scratch directory with source/<issue>-{scan,reference}.pdf')
    args = parser.parse_args()
    rows = [json.loads(line) for line in args.manifest.read_text().splitlines()]
    restore([row for row in rows if row['stratum'] == 'L17'], args.stage)
