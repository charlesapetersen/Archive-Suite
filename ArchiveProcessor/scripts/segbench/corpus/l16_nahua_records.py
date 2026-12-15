#!/usr/bin/env python3
"""Reconstruct L16 from two BnF manuscripts and their Amoxcalli transcriptions."""

import argparse
import hashlib
import re
import unicodedata
from pathlib import Path

from bs4 import BeautifulSoup
from PIL import Image

import common as corpus


ROOT = 'https://www.amoxcalli.org.mx'
COLLECTIONS = {
    '265': ('Padrón de Nobles de Ocotelolco, BnF Mexicain 265', 'Ocotelolco, Tlaxcala',
            'c. 1555–1556 census, BnF copy', [f'{n:02d}{side}' for n in range(1, 13) for side in 'rv'],
            'e8f82d2cdb32b8c34a60ae345b9004e49d2090fb3a6e1b791c332b290e76c58a'),
    '243': ('Tratado del principado y nobleza de San Juan Teotihuacan, BnF Mexicain 243',
            'San Juan Teotihuacan', '1621 text, 18th-century copy',
            [f'{n:02d}{side}' for n in range(2, 9) for side in 'rv'] + ['09r', '10r'],
            'bb067b2bbfeb3d4ba853eb2278391ca39f3f4fe8382bdc01c7b52653fa606450'),
}
FOLIO = re.compile(r'\{(?:F\.|foja)\s*0*(\d+)\s*([rv]?)\.?\s*\}', re.I)


def references(raw):
    soup = BeautifulSoup(raw, 'html.parser', from_encoding='windows-1252')
    section = soup.select_one('div.Section1')
    if section is None:
        raise ValueError('Missing Amoxcalli transcription')
    for note in section.select('a[href^="#"], div[style*="mso-element:footnote"]'):
        note.decompose()
    edition = ' '.join(' '.join(section.stripped_strings).split())
    marks = list(FOLIO.finditer(edition))
    return {f'{int(mark[1]):02d}{mark[2].lower() or "r"}': edition[mark.end():end].strip()
            for mark, end in zip(marks, [m.start() for m in marks[1:]] + [len(edition)])}


def clean(text):
    text = text.removeprefix('24 pages ')
    text = re.sub(r'^\$\s*(?:\[1\]\s*)?\d+\.?\s*', '', text)
    # The edition marks folio notes in braces, with occasional nested expansions.
    while re.search(r'\{[^{}]*\}', text):
        text = re.sub(r'\{([^{}]*)\}', lambda m: m[1] if re.fullmatch(r'[^\W\d_]{1,2}', m[1]) else '', text)
    text = re.sub(r'\[([^\]]+)\]', lambda m: m[1] if re.fullmatch(r'[^\W\d_]+', m[1]) else '', text)
    text = ' '.join(re.sub(r'[_\u00ad]+', '', text).split())
    if len(text) < 150 or re.search(r'[{}\[\]]', text):
        raise ValueError('Incomplete folio or unresolved reference markup')
    return unicodedata.normalize('NFC', text) + '\n'


def stage(scratch, originals):
    folder = scratch / 'pages'
    folder.mkdir(parents=True, exist_ok=True)
    rows = []
    for shelfmark, (collection, place, date, folios, digest) in COLLECTIONS.items():
        raw = (originals / f'amox-paleografia-{shelfmark}.html').read_bytes()
        if hashlib.sha256(raw).hexdigest() != digest:
            raise ValueError(f'Amoxcalli transcription changed for Mexicain {shelfmark}')
        by_folio = references(raw)
        source = f'bnf-mexicain-{shelfmark}'
        edition = f'{ROOT}/fichaTecnica.php?id={shelfmark}'
        for folio in folios:
            page_id = f'mexicain-{shelfmark}-{folio}'
            original_name = f'{shelfmark}_{folio}.jpg'
            scan_url = f'{ROOT}/manuscritos/{shelfmark}/Facsimilar/{original_name}'
            raw_image = (originals / 'amox-images' / original_name).read_bytes()
            stem = folder / f'{source}__{page_id}'
            image, text = stem.with_suffix('.jpg'), stem.with_suffix('.txt')
            image.write_bytes(raw_image)
            with Image.open(image) as scan:
                width, height = scan.size
                if scan.format != 'JPEG' or not width < height:
                    raise ValueError(f'Unexpected facsimile for Mexicain {shelfmark} f. {folio}')
                scan.verify()
            truth = clean(by_folio[folio])
            text.write_text(truth, encoding='utf-8')
            rows.append(dict(
                stratum='L16', source=source, page_id=page_id, source_folio=folio,
                collection=collection, language='Classical Nahuatl', script='Latn',
                era='Colonial Mexico (16th–18th century)', kind='Handwritten census and land records',
                item_url=scan_url, edition_url=edition, image_url=scan_url,
                reference_url=f'{ROOT}/paleografia.php?id={shelfmark}', reference_html_sha256=digest,
                source_place=f'{place}, Mexico', source_date=date,
                licence='Public-domain manuscript, Bibliothèque nationale de France. Facsimile and scholarly '
                        'transcription by CIESAS Amoxcalli for local research. Cite the source and editor.',
                convention='Full folio side. Score the Nahuatl body, census names and counts. Follow the '
                           'editors’ letter expansions and omit editorial notes, margins and seals.',
                contamination='Public archive facsimile and scholarly reference. See the E10/L16 gate receipt.',
                publish_image=False, licence_permits_images=False, width=width, height=height,
                image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(text), truth_chars=len(truth.strip())))
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('scratch', type=Path, help='Contains the two transcription HTML files and amox-images/')
    args = parser.parse_args()
    expected = [row for row in corpus.read_jsonl(args.manifest) if row['stratum'] == 'L16']
    rows = stage(args.scratch, args.scratch)
    if rows != expected:
        raise SystemExit('Reconstructed L16 rows differ from the frozen manifest')
    print(f'{len(rows)} L16 pairs reproduced')


if __name__ == '__main__':
    main()
