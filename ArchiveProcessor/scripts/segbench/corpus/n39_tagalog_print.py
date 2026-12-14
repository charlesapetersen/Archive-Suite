#!/usr/bin/env python3
"""Freeze the 1911 Tagalog Filibusterismo draw from the Duke scans and Gutenberg text."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
import json
from pathlib import Path
import re
import subprocess
import unicodedata
from xml.etree import ElementTree

from bs4 import BeautifulSoup
from PIL import Image


ITEM = 'https://archive.org/details/angfilibusterism00riza'
REFERENCE = 'https://www.gutenberg.org/files/47629/47629-h/47629-h.htm'
SOURCE = 'duke-filibusterismo-1911'
FILES = {
    'fili.pdf': 'deee85b798cab7b35834ceb3a3c6335019feac5b92ae63b10b8372d9fdbcfcd7',
    'fili-scandata.xml': '8a6725c0264dfbba5004f9855ba17eb6de00d642d09d405961f3f677d7d97251',
    'fili.html': 'b355470d47a8cdce120b2ea06c98d50ad6e53c80cee6420b4199131885717dc2',
}
MARKER = re.compile(r'<a class="pagenum" name="Pahina_(\d+)" id="Pahina_\1">\[\1\]</a>')
PAGE_COUNT = 40


def eligible_pages(html):
    corrections = html.rsplit('<ul class="tnlist">', 1)[1].split('</ul>', 1)[0]
    altered = {int(number) for number in re.findall(r'href="#Pahina_(\d+)"', corrections)}
    segments = MARKER.split(html)
    for index in range(1, len(segments) - 2, 2):
        page, fragment, following = int(segments[index]), segments[index + 1], int(segments[index + 2])
        if not 8 <= page < 357 or following != page + 1 or page in altered:
            continue
        if 'class="footnote"' in fragment or 'href="#Talababa-' in fragment:
            continue
        # Separate block elements and line breaks while preserving inline spelling.
        fragment = re.sub(r'</(?:p|h2|blockquote)>|<br\s*/?>', '\n', fragment)
        reference = BeautifulSoup(fragment, 'html.parser').get_text()
        reference = unicodedata.normalize('NFC', ' '.join(reference.split()))
        if len(reference) >= 1000:
            yield page, reference


def freeze(source, stage):
    for filename, expected in FILES.items():
        with (source / filename).open('rb') as stream:
            if file_digest(stream, 'sha256').hexdigest() != expected:
                raise ValueError(f'{filename} differs from the pinned SHA-256')

    scans = ElementTree.parse(source / 'fili-scandata.xml').findall('.//page')
    scans = [scan for scan in scans if scan.findtext('addToAccessFormats') == 'true']
    if len(scans) != 370:
        raise ValueError('Expected 370 access scans')
    by_number = {int(number): (index, int(scan.attrib['leafNum']))
                 for index, scan in enumerate(scans, 1) if (number := scan.findtext('pageNumber'))
                 and number.isdecimal()}
    eligible = list(eligible_pages((source / 'fili.html').read_text(encoding='utf-8')))
    if len(eligible) < PAGE_COUNT or len({page for page, _ in eligible}) != len(eligible):
        raise ValueError('Incomplete or repeated proofread page references')

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for offset in range(PAGE_COUNT):
        page, reference = eligible[(2 * offset + 1) * len(eligible) // (2 * PAGE_COUNT)]
        pdf_page, leaf = by_number[page]
        page_id = f'p{page:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        subprocess.run(['pdftoppm', '-f', str(pdf_page), '-l', str(pdf_page), '-singlefile',
                        '-scale-to', '1800', '-png', str(source / 'fili.pdf'), str(stem)], check=True)
        image = stem.with_suffix('.png')
        with Image.open(image) as scan:
            width, height = scan.size
            if scan.format != 'PNG' or not width < height == 1800:
                raise ValueError(f'Expected a portrait PNG for printed page {page}')
            scan.verify()
        truth = (reference + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(stratum='N39', source=SOURCE, page_id=page_id, source_page=pdf_page,
                         printed_page=page, source_leaf=leaf, source_pdf_sha256=FILES['fili.pdf'],
                         source_scandata_sha256=FILES['fili-scandata.xml'],
                         reference_html_sha256=FILES['fili.html'],
                         collection='Ang Filibusterismo, Duke University Libraries',
                         language='Tagalog', script='Latn', era='Early 20th century (1911)',
                         kind='Printed novel', item_url=f'{ITEM}/page/n{pdf_page - 1}',
                         image_url=f'https://archive.org/download/angfilibusterism00riza/angfilibusterism00riza.pdf#page={pdf_page}',
                         reference_url=f'{REFERENCE}#Pahina_{page}',
                         licence='Public domain in the U.S. (1911 edition); Project Gutenberg #47629, transcription by Marie Bartolo.',
                         convention='Full scan. Score the published body text and chapter headings, retaining historical spelling and diacritics. Omit running titles and folios.',
                         contamination='Public-domain novel and public transcription; see the N39 CHURRO-DS audit.',
                         publish_image=False, licence_permits_images=True, width=width, height=height,
                         image_sha256=sha256(image.read_bytes()).hexdigest(), truth_sha256=sha256(truth).hexdigest(),
                         truth_chars=len(reference)))
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')
    print(f'{len(rows)} pages frozen from {len(eligible)} eligible references')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='Directory containing the three pinned source files.')
    parser.add_argument('stage', type=Path, help='Output directory for the frozen pairs.')
    args = parser.parse_args()
    freeze(args.source, args.stage)
