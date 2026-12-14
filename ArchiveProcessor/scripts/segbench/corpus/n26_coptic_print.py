"""Rebuild the N26 Coptic draw from the Sobhy scan and Coptic Scriptorium release."""
import argparse
import html
from pathlib import Path
import re
import subprocess
import unicodedata

from PIL import Image

import common as corpus

ITEM = 'https://archive.org/details/lemartyredesaint00sobhuoft'
SCAN = 'https://archive.org/download/lemartyredesaint00sobhuoft/lemartyredesaint00sobhuoft.pdf'
SCAN_SHA256 = 'd9e3a7da6c03e65c19829216454b95660a57d275942da57b7151946813985c6f'
RELEASE = '6c2acf0ebebf62f40c3834259cf6fd734238e371'
REFERENCE = f'https://github.com/CopticScriptorium/corpora/blob/{RELEASE}/helias/helias_TT/'
PART_SHA256 = (
    'c01e658b06b786bf7bbd26190532c590047b4aca86eaaa5666e9ead875c385c0',
    '07c814e4f4ed6d6e38ae71dc0341fe4c60f46817fcaa6a222bef715d2e8b76f7',
    '89f11e3068a13d0c2e0a1fb84656baf203a05b2bd8353ab0d0c54bef77e707bb',
    '2f72c28370ea7a39059901c43c401257be025d1ef7541d7d59e4a96d59232571',
    '5b9c7c5c5976e6cfa2b12321cd2d15b0f363e928ecf7ac9c7a4d4b7ec5b183c0',
)
PAGE_MARK = re.compile(r'^<ed_page_n ed_page_n="(\d+)">$', re.M)
PAGE_COUNT = 40
# The print alignment check documented in the corpus README identified these
# pages with letter differences between the working transcription and release.
DISPUTED_PAGES = {2, 19, 21, 22, 23, 24, 31}
LICENCE = ('Public-domain 1919 print scanned by the University of Toronto via Internet Archive. '
           'Coptic Scriptorium transcription, CC BY 4.0.')
CONVENTION = ('Full PDF leaf rendered at 1600 pixels on the longer edge. Read Coptic body columns '
              'left then right, excluding folio labels, printer marks and footnotes. The reference '
              'uses the release’s original orthographic groups and preserves print abbreviations, '
              'punctuation and marks.')


def coptic_letter(char):
    return char.isalpha() and unicodedata.name(char, '').startswith('COPTIC ')


def references(source):
    pages = {}
    for part, expected in enumerate(PART_SHA256, 1):
        path = source / f'helias_martyrdom_part{part}.tt'
        if corpus.sha256(path) != expected:
            raise ValueError(f'Coptic Scriptorium part {part} differs from the frozen SHA-256')
        pieces = PAGE_MARK.split(path.read_text(encoding='utf-8'))
        # TreeTagger markup can overlap. The line-oriented format writes each original
        # text token once, with orig_group openings carrying orthographic word boundaries.
        for number, body in zip(pieces[1::2], pieces[2::2], strict=True):
            page = int(number)
            tokens = []
            for line in body.splitlines():
                if line.startswith('<orig_group '):
                    tokens.append(' ')
                elif not line.startswith('<'):
                    tokens.append(html.unescape(line))
            text = ''.join(tokens)
            if page in pages or any(char.isalpha() and not coptic_letter(char) for char in text):
                raise ValueError(f'Invalid or repeated reference for Sobhy page {page}')
            pages[page] = (path.name, ' '.join(text.split()) + '\n')
    if sorted(pages) != list(range(1, 68)):
        raise ValueError('The pinned transcription should cover Sobhy pages 1–67')
    return pages


def stage(scan, source, output, pdftoppm, frozen=None):
    if corpus.sha256(scan) != SCAN_SHA256:
        raise ValueError('Source PDF differs from the frozen SHA-256')
    pages = references(source)
    # Exclude the opening and closing pages, where the print starts or ends partway down.
    eligible = [page for page in range(2, 67) if page not in DISPUTED_PAGES]
    selected = [eligible[round(i * (len(eligible) - 1) / (PAGE_COUNT - 1))] for i in range(PAGE_COUNT)]
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for printed_page in selected:
        filename, reference = pages[printed_page]
        if sum(map(coptic_letter, reference)) < 400:
            raise ValueError(f'Incomplete body text for Sobhy page {printed_page}')
        source_page = printed_page + 18
        page_id = f'p{printed_page:03d}'
        stem = output / f'coptic-scriptorium__{page_id}'
        image, truth = stem.with_suffix('.png'), stem.with_suffix('.txt')
        subprocess.run([pdftoppm, '-f', str(source_page), '-l', str(source_page), '-singlefile',
                        '-scale-to', '1600', '-png', str(scan), str(stem)], check=True)
        with Image.open(image) as decoded:
            width, height = decoded.size
        truth.write_text(reference, encoding='utf-8')
        rows.append(dict(
            stratum='N26', source='coptic-scriptorium', page_id=page_id, source_page=source_page,
            printed_page=printed_page, collection='The Martyrdom of Saint Helias (Sobhy edition)',
            language='Sahidic Coptic', script='Copt', era='1919', kind='Book print',
            item_url=f'{ITEM}/page/n{source_page - 1}', image_url=SCAN, source_scan_sha256=SCAN_SHA256,
            reference_url=REFERENCE + filename, licence=LICENCE,
            licence_permits_images=True, publish_image=False, convention=CONVENTION,
            contamination='Public edition and transcription. See the N26 CHURRO-DS audit.',
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            truth_chars=len(''.join(reference.split())), width=width, height=height,
        ))
    if frozen is not None and rows != frozen:
        raise ValueError('Reconstruction differs from the frozen manifest rows')
    return rows


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scan', type=Path, required=True)
    parser.add_argument('--source', type=Path, required=True, help='Directory containing the five pinned TT files.')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--manifest', type=Path, required=True)
    parser.add_argument('--frozen', type=Path, help='Verify the N26 rows against a frozen manifest.')
    parser.add_argument('--pdftoppm', default='pdftoppm')
    args = parser.parse_args()
    frozen = [row for row in corpus.read_jsonl(args.frozen) if row['stratum'] == 'N26'] if args.frozen else None
    corpus.write_jsonl(args.manifest, stage(args.scan, args.source, args.output, args.pdftoppm, frozen))
