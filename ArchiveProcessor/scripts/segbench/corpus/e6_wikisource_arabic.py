#!/usr/bin/env python3
"""Rebuild the E6 draw from pinned Arabic Wikisource transcriptions and Commons facsimiles."""

import argparse
import json
from pathlib import Path
import subprocess
from urllib.parse import parse_qs, urlsplit

from bs4 import BeautifulSoup, Comment, NavigableString, Tag

import common as C

WIKISOURCE = 'https://ar.wikisource.org'
BOOKS = {
    'money': (
        'إصلاح نظام النقد في مصر.pdf',
        '4089bb4753352ddffeb51955937c7490f05bb59cd7647b21e22fe60a7e6cd3b7',
        'Muṣṭafā Badawī Shītī, Iṣlāḥ niẓām al-naqd fī Miṣr (1915)',
        1915, 'American University of Beirut, Arabic Collections Online (aub_aco003385)',
        {
            5: 608356, 6: 608357, 7: 608358, 8: 608158, 9: 608159,
            13: 608181, 14: 608165, 15: 608182, 16: 608183, 17: 608184,
            23: 608169, 24: 608390, 25: 608191, 26: 608192, 27: 608194,
            32: 608394, 33: 608241, 34: 608395, 35: 608396, 36: 608397,
        },
    ),
    'opinions': (
        'الآراء والمعتقدات (1926) - غوستاف لوبون.pdf',
        '36ef815d7be8b0abba6e262ef193a4563681439c275691fcd9e5d92f1286e2d0',
        'Gustave Le Bon, al-Ārāʾ wa-al-muʿtaqadāt, trans. ʿĀdil Zuʿaytir (1926)',
        1926, 'Internet Archive (al.aaraa.w.al.mootqdat)',
        {
            10: 479949, 11: 479952, 12: 562852, 13: 561887, 14: 562652,
            20: 479953, 21: 479954, 22: 479959, 23: 479960, 24: 562564,
            35: 479970, 36: 479971, 37: 479972, 38: 479973, 39: 479974,
            46: 561346, 47: 480000, 48: 480001, 49: 480002, 50: 480003,
        },
    ),
}
BLOCKS = {'br', 'div', 'h1', 'h2', 'h3', 'h4', 'li', 'p', 'section', 'tr'}
ARABIC_DIGITS = str.maketrans('0123456789', '٠١٢٣٤٥٦٧٨٩')
# Restore logical number order lost when flattening right-to-left table cells and stacked type.
# The other replacements correct readings checked against the scans.
SCAN_CORRECTIONS = {
    'money-005': {
        '١٠/٤٠ ١٩': '١٩ ١٠/٤٠',
        '٢٠/٤٠ ٩٧': '٩٧ ٢٠/٤٠',
        '٦/٤٠ ٧٧': '٧٧ ٦/٤٠',
        '٢٦/٤٠ ٤٥': '٤٥ ٢٦/٤٠',
        '١٧/٤٠ ٤٦': '٤٦ ١٧/٤٠',
    },
    'money-007': {'على النزيف في مصر': 'على التزيف في مصر'},
    'money-014': {'٤١,٢٢٠': '٤,٢٢٠'},
    'money-026': {'الجرئد': 'الجرائد'},
    'money-032': {'٣٤٤٤٠٤٤': '٣٤٤٤٫٤٤'},
    'money-033': {'٢٧ شلن٩ بنس': '٢٧ شلن ٩ بنس', '٢٧ شلن١/٢١٠بنس': '٢٧ شلن ١٠ ١/٢ بنس'},
    'opinions-024': {'ولا ينتقل الخس': 'ولا ينتقل الحس'},
}
CONVENTION = ('Validated Arabic Wikisource text in top-to-bottom, right-to-left reading order. '
              'Keep printed page numbers, headings and notes. Flatten tables and stacked fractions in '
              'reading order. Omit decorative rules and navigation markup. See audit for scan corrections.')
CONTAMINATION = ('No page match in CHURRO-DS Arabic-primary text across train/dev/test or in the 60 '
                 'Arabic-primary dev/test images. See E6 freeze audit for training-image limits.')


def source_page(inputs, page_id, title, revision):
    """Accept a saved Page view or a saved API revision object with rendered HTML."""
    html = inputs / f'{page_id}.html'
    if html.is_file():
        soup = BeautifulSoup(html.read_bytes(), 'html.parser')
        link = soup.select_one('#t-permalink a')
        query = parse_qs(urlsplit(link['href']).query) if link else {}
        found_title = query.get('title', [''])[0].replace('_', ' ')
        found_revision = query.get('oldid', [''])[0]
    else:
        response = json.loads((inputs / f'{page_id}.revision.json').read_bytes())
        saved_revision, = response['revisions']
        soup = BeautifulSoup(saved_revision['content'], 'html.parser')
        found_title, found_revision = response['title'], str(saved_revision['revid'])
    if (found_title, found_revision) != (title, str(revision)):
        raise ValueError(f'{page_id}: wrong page or revision')
    body = soup.select_one('.pagetext')
    if body is None or not soup.select_one('.prp-page-qualityheader.quality4'):
        raise ValueError(f'{page_id}: expected a validated Wikisource transcription')
    return body


def rendered_text(node):
    if isinstance(node, Comment):
        return ''
    if not isinstance(node, Tag):
        return str(node) if isinstance(node, NavigableString) else ''
    text = ''.join(rendered_text(child) for child in node.children)
    if node.name in BLOCKS:
        return '\n' + text + '\n'
    if node.name in {'td', 'th'}:
        return text + ' '
    return text


def page_truth(body, page_id, number, number_at_top):
    for node in body.select('style, script, .mw-editsection, .mw-cite-backlink'):
        node.decompose()
    for marker in body.select('sup.mw-ref, sup.reference'):
        label = marker.get_text(strip=True).strip('[]')
        marker.replace_with(f' ({label})')
    for index, note in enumerate(body.select('.mw-reference-text, .reference-text'), 1):
        label = str(index).translate(ARABIC_DIGITS)
        note.insert(0, f'({label}) ')
    text = rendered_text(body).replace('\u2060', '')
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    if len(''.join(lines)) < 300:
        raise ValueError(f'{page_id}: missing body text')
    # The 1926 book has an unnumbered chapter opening on leaf 46.
    if page_id != 'opinions-046':
        printed = (lines[0] if number_at_top else lines[-1]).strip(' –—-')
        if printed != str(number).translate(ARABIC_DIGITS):
            raise ValueError(f'{page_id}: expected printed page {number}, found {printed!r}')
    text = '\n'.join(lines) + '\n'
    for original, corrected in SCAN_CORRECTIONS.get(page_id, {}).items():
        if text.count(original) != 1:
            raise ValueError(f'{page_id}: could not locate the scan-checked reading')
        text = text.replace(original, corrected)
    return text


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for book, (filename, checksum, collection, year, credit, pages) in BOOKS.items():
        pdf = inputs / f'{book}.pdf'
        if C.sha256(pdf) != checksum:
            raise ValueError(f'{pdf}: differs from the audited Commons facsimile')
        for leaf, revision in pages.items():
            page_id = f'{book}-{leaf:03}'
            body = source_page(inputs, page_id, f'صفحة:{filename}/{leaf}', revision)
            number = leaf + 1 if book == 'money' else leaf
            truth = output / f'{page_id}.txt'
            truth.write_text(page_truth(body, page_id, number, book == 'opinions'), encoding='utf-8')
            image = output / f'{page_id}.png'
            subprocess.run(['pdftoppm', '-f', str(leaf), '-l', str(leaf), '-png', '-singlefile',
                            '-scale-to-x', '1280', '-scale-to-y', '-1', str(pdf),
                            str(image.with_suffix(''))], check=True)
            rows.append(dict(
                source='ar-wikisource-verified-books', stratum='E6', page_id=page_id, collection=collection,
                item_url=f'{WIKISOURCE}/wiki/Special:PermanentLink/{revision}', language='Arabic', script='Arab',
                era=f'Early 20th century ({year})', kind='Printed Arabic book',
                licence=f'Scan: {credit} via Wikimedia Commons (public domain). '
                        'Transcription: Arabic Wikisource contributors (CC BY-SA 4.0).',
                convention=CONVENTION, contamination=CONTAMINATION, publish_image=True,
                over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='cached facsimile PDFs and pinned Arabic Wikisource Pages')
    parser.add_argument('output', type=Path, help='cache directory for PNGs, text references and the draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
