#!/usr/bin/env python3
"""Rebuild the E2 draw from cached Wikisource Page HTML and matching JPEGs."""

import argparse
from pathlib import Path
from urllib.parse import parse_qs, urljoin, urlsplit

from bs4 import BeautifulSoup, Comment, NavigableString, Tag

import common as C

WIKISOURCE = 'https://en.wikisource.org'
BOOKS = {
    'women': (
        'Mary Wollstonecraft, A Vindication of the Rights of Woman (Boston, Thomas and Andrews, 1792)',
        '18th century (1792)', 'Letterpress book (long s)', 'Internet Archive, vindicationofrig00wol',
        (21, 51, 101, 151), 6,
    ),
    'franken': (
        'Mary Wollstonecraft Shelley, Frankenstein (London, first edition, vol. 1, 1818)',
        '19th century (1818)', 'Letterpress book', 'New York Public Library Digital Collections',
        (21, 51, 81, 141), 16,
    ),
}
BLOCKS = {'br', 'div', 'li', 'p', 'section'}
# These six signatures are visible in the scans and absent from the published transcription.
SHELLEY_FOOTERS = {25: 'VOL. I. C', 51: 'D 2', 53: 'D 3', 55: 'D 4', 81: 'E 5', 145: 'VOL. I. H'}
CONVENTION = ('Validated Wikisource text in page order, with running heads, page numbers, catchwords, '
              'signatures and printed notes. Keep transcribed long s, ligatures and page-end fragments. '
              'Use reflowed text; omit wiki markup and repeated quotation marks at line starts.')
CONTAMINATION = ('No page match in CHURRO-DS English-primary text across train/dev/test or in 60 dev/test '
                 'English-print images. See E2 freeze audit for source checks and training-image limits.')


def rendered_text(node):
    if isinstance(node, Comment):
        return ''
    if not isinstance(node, Tag):
        return str(node) if isinstance(node, NavigableString) else ''
    if 'wst-rh' in node.get('class', []):
        return '\n' + ' '.join(cell.get_text() for cell in node.select('.wst-rh-cell')) + '\n'
    text = ''.join(rendered_text(child) for child in node.children)
    return '\n' + text + '\n' if node.name in BLOCKS else text


def page_truth(soup, book, number):
    if not soup.select_one('.prp-page-qualityheader.quality4'):
        raise ValueError(f'{book} {number}: expected a validated page')
    body = soup.select_one('.pagetext')
    header = body.select_one('.wst-rh')
    if str(number) not in [cell.get_text(strip=True) for cell in header.select('.wst-rh-cell')]:
        raise ValueError(f'{book} {number}: unexpected printed page number')
    for node in body.select('style, script, .mw-editsection, .mw-cite-backlink'):
        node.decompose()
    # Wikisource wraps printed footnotes in a numbered navigation list. The scans use asterisks.
    for marker in body.select('sup.mw-ref'):
        marker.replace_with('*')
    for note in body.select('.mw-reference-text'):
        note.insert(0, '* ')
    text = rendered_text(body)
    if (book, number) == ('women', 102):
        before = 'allow to be coquetry, if is the'
        after = 'allow to be coquetry, it is the'
        if text.count(before) != 1:
            raise ValueError('Wollstonecraft 102: could not locate the scan-checked reading')
        text = text.replace(before, after)
    if book == 'franken' and number in SHELLEY_FOOTERS:
        text += '\n' + SHELLEY_FOOTERS[number]
    return '\n'.join(' '.join(line.split()) for line in text.splitlines() if line.strip()) + '\n'


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for book, (collection, era, kind, credit, starts, offset) in BOOKS.items():
        for start in starts:
            for number in range(start, start + 5):
                page_id = f'{book}-{number:03}'
                html, image = (inputs / f'{page_id}{suffix}' for suffix in ('.html', '.jpg'))
                soup = BeautifulSoup(html.read_bytes(), 'html.parser')
                link = soup.select_one('a[title="Permanent link to this revision of this page"]')['href']
                url = urljoin(WIKISOURCE, link)
                revision = parse_qs(urlsplit(url).query)
                page_image = soup.select_one('.prp-page-image img')['src']
                leaf = number + offset
                if (not revision['title'][0].endswith(f'/{leaf}') or f'/page{leaf}-1280px-' not in page_image
                        or not revision['oldid'][0].isdigit() or not image.is_file()):
                    raise ValueError(f'{page_id}: missing or mismatched source image or revision')
                truth = output / f'{page_id}.txt'
                truth.write_text(page_truth(soup, book, number), encoding='utf-8')
                rows.append(dict(
                    source='en-wikisource-verified-books', stratum='E2', page_id=page_id,
                    collection=collection, item_url=url, language='English', script='Latn', era=era, kind=kind,
                    licence=f'Scan: {credit} via Wikimedia Commons (Public Domain Mark 1.0). '
                            'Transcription: English Wikisource contributors (CC BY-SA 4.0).',
                    convention=CONVENTION, contamination=CONTAMINATION, publish_image=True,
                    over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
                ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='directory containing cached Page HTML and original JPEG responses')
    parser.add_argument('output', type=Path, help='directory outside Git for plain text references and the draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
