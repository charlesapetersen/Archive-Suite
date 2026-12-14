#!/usr/bin/env python3
"""Freeze Hawaiian pages of Fornander's first series from the scans and proofread text."""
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


ITEM = 'https://archive.org/details/FornanderCollection4'
PDF = 'https://archive.org/download/FornanderCollection4/Fornander_collection_of_Hawaiian_antiqui4.pdf'
REFERENCE = 'https://www.gutenberg.org/cache/epub/72686/pg72686-images.html'
SOURCE = 'bishop-museum-fornander-first-series'
FILES = {
    'fornander.pdf': '9c5f94134b9cfab36609a08a7cf34b77337d20cd4b2ebc37153dc0d735ffbc75',
    'scandata.xml': '0c245023922456bdafdc38d47560307720f29ef7a0b03f446a3045eb16d39126',
    'fornander-v1.html': '84de871feaacab5e53832a05714d3b920dc7c3e3174898fd5737127266dfbaff',
}
MARKER = re.compile(r'<span class="pageNum" id="pb(\d+)">\[<a [^>]+>\1</a>\]</span>')
PAGE_COUNT = 40
# In these five reviewed openings Gutenberg moved a split word to the preceding
# page. Move the printed suffix back to the page where it appears.
SPLIT_WORD_SUFFIX_LENGTHS = {303: 9, 325: 11, 427: 4, 467: 12, 505: 8}


def eligible_pages(html):
    # Gutenberg rearranges facing pages into parallel columns. Keep the Hawaiian
    # cells in document order and cut at the original Hawaiian page breaks.
    doc = BeautifulSoup(html, 'html.parser')
    for node in doc.select('td.second[lang="haw"] .lineNum'):
        node.decompose()
    hawaiian = '\n'.join(cell.decode_contents() for cell in doc.select('td.second[lang="haw"]'))
    segments = MARKER.split(hawaiian)
    for index in range(1, len(segments), 2):
        length = SPLIT_WORD_SUFFIX_LENGTHS.get(int(segments[index]))
        if length:
            preceding = segments[index - 1].rstrip()
            word = re.search(r'[A-Za-z]+\.?$', preceding)
            if word is None or len(word[0]) <= length:
                raise ValueError(f'Expected a split word before page {segments[index]}')
            segments[index - 1] = preceding[:-length] + '-'
            segments[index + 1] = preceding[-length:] + ' ' + segments[index + 1].lstrip()
    for index in range(1, len(segments) - 2, 2):
        page, fragment, following = int(segments[index]), segments[index + 1], int(segments[index + 2])
        if page % 2 != 1 or following != page + 2:
            continue
        fragment = re.sub(r'</(?:p|h[2-6])>|<br\s*/?>', '\n', fragment)
        body = BeautifulSoup(fragment, 'html.parser')
        if body.select_one('.corr, .sic, .noteRef, .line, .figure, table, img'):
            continue
        reference = unicodedata.normalize('NFC', ' '.join(body.get_text().split()))
        if len(reference) >= 1200:
            yield page, reference


def freeze(source, stage):
    for filename, expected in FILES.items():
        with (source / filename).open('rb') as stream:
            if file_digest(stream, 'sha256').hexdigest() != expected:
                raise ValueError(f'{filename} differs from the pinned SHA-256')

    scans = ElementTree.parse(source / 'scandata.xml').findall('.//page')
    if len(scans) != 690:
        raise ValueError('Expected 690 scan leaves in the archived PDF')
    by_number = {int(number): (index, int(scan.attrib['leafNum']))
                 for index, scan in enumerate(scans, 1)
                 if (number := scan.findtext('pageNumber')) and number.isdecimal()}
    eligible = [(page, reference) for page, reference in eligible_pages(
        (source / 'fornander-v1.html').read_text(encoding='utf-8')) if page in by_number]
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
                        '-scale-to', '1800', '-png', str(source / 'fornander.pdf'), str(stem)], check=True)
        image = stem.with_suffix('.png')
        with Image.open(image) as scan:
            width, height = scan.size
            if scan.format != 'PNG' or not width < height == 1800:
                raise ValueError(f'Expected a portrait PNG for printed page {page}')
            scan.verify()
        truth = (reference + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='L14', source=SOURCE, page_id=page_id, source_page=pdf_page,
            printed_page=page, source_leaf=leaf, source_pdf_sha256=FILES['fornander.pdf'],
            source_scandata_sha256=FILES['scandata.xml'], reference_html_sha256=FILES['fornander-v1.html'],
            collection='Fornander Collection of Hawaiian Antiquities and Folk-Lore, first series',
            language='Hawaiian', script='Latn', era='Early 20th century (1916–1917)',
            kind='Printed prose', item_url=f'{ITEM}/page/n{pdf_page - 1}', image_url=f'{PDF}#page={pdf_page}',
            reference_url=f'{REFERENCE}#pb{page}',
            licence='Public-domain U.S. edition (1916–1917); Project Gutenberg #72686 (Distributed Proofreaders).',
            convention='Full Hawaiian-language scan. Score body and section headings in printed order. '
                       'Keep visible fragments of words split across pages. Omit running titles, '
                       'folios, notes, printer signatures and digitization marks.',
            contamination='Public-domain text and public transcription. See the L14 pinned CHURRO-DS audit.',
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
