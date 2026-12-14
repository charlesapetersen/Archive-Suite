"""Reconstruct E4 from the hashed Commons facsimiles and validated Wikisource pages."""

import argparse
from io import BytesIO
from pathlib import Path
import subprocess
from unicodedata import normalize
from urllib.parse import parse_qs, quote, unquote, urlsplit

from bs4 import BeautifulSoup
from PIL import Image

import common as C
from e2_wikisource_books import rendered_text

BOOKS = {
    'sieyes': (
        "Dire de l'abbé Sieyès sur la question du Veto royal, à la séance du 7 septembre 1789.djvu",
        '33ea5aafe141167b893965a8581f5782b0e16c167bda656f48175e3752c18992',
        'fr', 'French', '1789', 'Letterpress pamphlet (long s)',
        'Emmanuel-Joseph Sieyès, Dire sur la question du Veto royal (Paris, Baudouin, 1789)',
        'Internet Archive, bub_gb_RyI6gBFZV8EC (Public Domain Mark 1.0)',
        {2: (4, 10222477), 4: (6, 7657682), 8: (10, 7657692), 9: (11, 7657695),
         12: (14, 7657701), 15: (17, 7657707), 18: (20, 10223496), 21: (23, 7657723),
         24: (26, 7657731), 27: (29, 7657739)},
    ),
    'vigoni': (
        'Abissinia, giornale di un viaggio di Pippo Vigoni, Milano, Hoepli, 1881.djvu',
        'b0f7c5c2f8ceea1d2e3a2a7397f091d042394c8171edbff817d5116fb0c00522',
        'it', 'Italian', '1881', 'Printed travel journal',
        'Pippo Vigoni, Abissinia, giornale di un viaggio (Milan, Hoepli, 1881)',
        'Biblioteca Nazionale Braidense (public domain)',
        {4: (20, 3419391), 8: (24, 3419387), 13: (29, 3193687), 23: (43, 3419373),
         32: (52, 3193707), 45: (69, 3419352), 55: (81, 3419340), 67: (95, 3419284),
         77: (109, 3419274), 88: (122, 3419261), 98: (132, 3419252), 107: (151, 3380982),
         119: (167, 3420282), 133: (187, 3419166), 147: (215, 3193952), 161: (231, 3419139),
         175: (247, 3418640), 189: (263, 3418690), 205: (287, 3418724), 221: (305, 3419084)},
    ),
    'alhaiza': (
        "Alhaiza, Cybèle, voyage extraordinaire dans l'avenir, Georges Carré, 1904.djvu",
        '7b64f5d4895628febe0755b857f62ebed14aa6558b30b46deb179f34d692fd70',
        'fr', 'French', '1904', 'Printed novel',
        "Jean-Adolphe Alhaiza, Cybèle, voyage extraordinaire dans l'avenir (Paris, Georges Carré, 1904)",
        'Bibliothèque nationale de France, Gallica bpt6k69098x (public domain)',
        {18: (16, 11181300), 37: (35, 11186326), 58: (56, 11186257), 79: (77, 13158893),
         101: (99, 13806207), 132: (130, 11186182), 161: (159, 11198226), 189: (187, 11198273),
         219: (217, 11374780), 249: (247, 11197905)},
    ),
}
CONVENTION = (
    'Read the printed running head and folio left to right, then the body and printed notes. '
    'Preserve historical spelling, long s, ligatures and page-break fragments. '
    'Omit handwritten marks, printer signatures, ornamental rules and scan or wiki apparatus. '
    'Score with extension-v1.'
)
CONTAMINATION = (
    'CHURRO-DS pinned release: source IDs, French and Italian text, and dev/test images checked. '
    'See the E4 freeze audit for coverage and matches.'
)
# Keep the printed readings where they differ from the validated Wikisource text.
SCAN_READINGS = {
    ('alhaiza', 37): ('ce fantastique voyage', 'ce fantatisque voyage'),
    ('alhaiza', 132): ('phrases écrite.', 'phrases écrites.'),
    ('sieyes', 9): ('aux voyageurs et aux', 'aux voyageurs & aux'),
    ('vigoni', 45): ('cristiani e umanitari,', 'cristiani e umanitarii,'),
}


def page_truth(soup, book, number):
    body = soup.select_one('.pagetext .mw-parser-output')
    if book == 'vigoni':
        header = body.select_one('table.ri')
        fields = [cell.get_text(strip=True) for cell in header.select('td')]
    elif (book, number) == ('alhaiza', 58):
        # The chapter opening has no folio or running title.
        header, fields = None, []
    else:
        header = body.find('div', style='position:relative')
        fields = [cell.get_text(strip=True) for cell in header.find_all('div', recursive=False)]
        # The French running-head template puts the folio first in HTML even on rectos.
        if book == 'alhaiza' and number % 2:
            fields.reverse()
    if header:
        if str(number) not in fields:
            raise ValueError(f'{book} {number}: unexpected printed folio in reference')
        header.decompose()

    for node in body.select('style, script, .mw-editsection, .mw-cite-backlink'):
        node.decompose()
    # Sieyès p. 2 uses parentheses for the printed note number, visible at both positions.
    for node in body.select('sup.reference, sup.mw-ref'):
        if (book, number) != ('sieyes', 2):
            raise ValueError(f'{book} {number}: check printed footnote marker')
        node.replace_with(' (1)')
    for node in body.select('.reference-text, .mw-reference-text'):
        if (book, number) != ('sieyes', 2):
            raise ValueError(f'{book} {number}: check printed footnote numbering')
        node.insert(0, '(1) ')
    for heading in body.select('h2, h3, h4'):
        heading.insert_before('\n')
        heading.insert_after('\n')
    text = '\n'.join([' '.join(fields), rendered_text(body)])
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    text = normalize('NFC', '\n'.join(lines)) + '\n'
    if (book, number) in SCAN_READINGS:
        before, after = SCAN_READINGS[book, number]
        if text.count(before) != 1:
            raise ValueError(f'{book} {number}: expected the scan-checked passage once')
        text = text.replace(before, after)
    return text


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for book, (filename, sha, lang, language, year, kind, collection, credit, pages) in BOOKS.items():
        facsimile = inputs / f'{book}.djvu'
        if C.sha256(facsimile) != sha:
            raise ValueError(f'{facsimile}: facsimile SHA-256 mismatch')
        for number, (leaf, revision) in pages.items():
            page_id = f'{book}-{number:03}'
            soup = BeautifulSoup((inputs / f'{page_id}.html').read_bytes(), 'html.parser')
            namespace = 'Pagina' if lang == 'it' else 'Page'
            title = f'{namespace}:{filename}/{leaf}'.replace(' ', '_')
            permalink = parse_qs(urlsplit(soup.select_one('#t-permalink a')['href']).query)
            scan_path = unquote(urlsplit(soup.select_one('.prp-page-image img')['src']).path)
            if (permalink.get('oldid') != [str(revision)] or permalink.get('title') != [title]
                    or f'/{filename.replace(" ", "_")}/page{leaf}-' not in scan_path
                    or not soup.select_one('.prp-page-qualityheader.quality4')):
                raise ValueError(f'{page_id}: wrong leaf or revision, or missing validation')

            image = output / f'{page_id}.png'
            truth = output / f'{page_id}.txt'
            raster = subprocess.check_output(['ddjvu', '-format=ppm', '-size=1280x4096',
                                              f'-page={leaf}', str(facsimile), '-'])
            with Image.open(BytesIO(raster)) as scan:
                scan.save(image)
            truth.write_text(page_truth(soup, book, number), encoding='utf-8')

            source_title = quote(filename.replace(' ', '_'), safe=',')
            rows.append(dict(
                source=f'{lang}-wikisource-verified-print', stratum='E4', page_id=page_id,
                collection=collection,
                item_url=f'https://{lang}.wikisource.org/wiki/Special:PermanentLink/{revision}',
                language=language, script='Latn', era=year, kind=kind,
                licence=f'Scan: {credit} via https://commons.wikimedia.org/wiki/File:{source_title}. '
                        f'Transcription: {language} Wikisource contributors (CC BY-SA 4.0).',
                convention=CONVENTION, contamination=CONTAMINATION, publish_image=True,
                over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='directory with the Commons DjVu files and pinned Wikisource HTML')
    parser.add_argument('output', type=Path, help='directory outside Git for raster images, references and the draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
