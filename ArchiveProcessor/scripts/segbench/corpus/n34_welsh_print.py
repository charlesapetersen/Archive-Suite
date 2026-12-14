"""Rebuild the historical Welsh draw from its scan and Wikisource revision records."""
import argparse
import html
from pathlib import Path
import re
import subprocess
import unicodedata

from PIL import Image

import common as corpus

FILENAME = 'Drych_yr_Amseroedd,_Robert_Jones,_Rhoslan.pdf'
TITLE = 'Tudalen:' + FILENAME.replace('_', ' ') + '/'
ITEM = 'https://commons.wikimedia.org/wiki/Special:Redirect/page/121926192'
SCAN = 'https://upload.wikimedia.org/wikipedia/commons/f/f9/' + FILENAME.replace(',', '%2C')
SCAN_SHA256 = '9bf486174aeb420d0629caa6a67300753f05070ad23d2f046dd3dac3d9b82e0b'
REVISION_URL = 'https://cy.wikisource.org/wiki/Special:PermanentLink/'
PAGE_COUNT = 40
LICENCE = ('Public-domain Google Books scan via Wikimedia Commons (PD-old-70-expired). '
           'Welsh Wikisource transcription contributors, CC BY-SA 4.0.')
ERA = 'Late 19th century (undated reprint)'
CONVENTION = ('Full PDF leaf rendered at 1600 pixels on the longer edge. Validated main body and '
              'in-body headings retain Welsh spelling, diacritics and punctuation. Running heads, '
              "folios, printer's signatures and digitization marks are outside the reference.")


def reference(wikitext):
    if not re.search(r'<pagequality level="4"', wikitext):
        return None
    text = re.sub(r'<noinclude>.*?</noinclude>', '', wikitext, flags=re.S)
    text = re.sub(r'<section\b[^>]*?/\s*>', '', text)
    text = re.sub(r'</?poem\s*>|<br\s*/?>', '\n', text)
    text = text.replace('{{nop}}', '')
    text = re.sub(r"'{2,5}", '', text)
    text = html.unescape(text)
    if re.search(r'\{\{|\}\}|\[\[|\]\]|\{\||<|\[https?', text):
        return None
    if any(c.isalpha() and not unicodedata.name(c, '').startswith('LATIN ') for c in text):
        return None
    return '\n'.join(line for raw in text.splitlines() if (line := ' '.join(raw.split()))) + '\n'


def references(revisions):
    eligible = {}
    for row in revisions:
        title = row['title']
        if not title.startswith(TITLE):
            raise ValueError(f'Unexpected reference page {title}')
        page = int(title.removeprefix(TITLE))
        if not 16 <= page <= 121:
            continue
        revision, = row['revisions']
        text = reference(revision['slots']['main']['content'])
        if text is None or sum(char.isalpha() for char in text) < 650:
            continue
        if page in eligible:
            raise ValueError(f'Multiple references for PDF leaf {page}')
        eligible[page] = (revision['revid'], text)
    return eligible


def stage(scan, revisions, output, pdftoppm, frozen=None):
    if corpus.sha256(scan) != SCAN_SHA256:
        raise ValueError('Source PDF differs from the frozen SHA-256')
    eligible = references(revisions)
    if frozen is None:
        numbers = sorted(eligible)
        if len(numbers) < PAGE_COUNT:
            raise ValueError(f'Expected at least {PAGE_COUNT} eligible leaves, found {len(numbers)}')
        selected = [numbers[round(i * (len(numbers) - 1) / (PAGE_COUNT - 1))] for i in range(PAGE_COUNT)]
        print(f'Selected {PAGE_COUNT} from {len(numbers)} eligible leaves.')
    else:
        selected = [row['source_page'] for row in frozen]
        expected = {row['source_page']: int(row['reference_url'].removeprefix(REVISION_URL)) for row in frozen}
        if {page: revision for page, (revision, _) in eligible.items()} != expected:
            raise ValueError('Supplied revisions differ from the frozen references')
    if len(set(selected)) != PAGE_COUNT or len(selected) != PAGE_COUNT:
        raise ValueError(f'Expected {PAGE_COUNT} distinct leaves')
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for page in selected:
        revision, text = eligible[page]
        page_id = f'p{page:03d}'
        stem = output / f'welsh-wikisource__{page_id}'
        image, truth = stem.with_suffix('.png'), stem.with_suffix('.txt')
        subprocess.run([pdftoppm, '-f', str(page), '-l', str(page), '-singlefile',
                        '-scale-to', '1600', '-png', str(scan), str(stem)], check=True)
        with Image.open(image) as decoded:
            width, height = decoded.size
        truth.write_text(text, encoding='utf-8')
        rows.append(dict(
            stratum='N34', source='welsh-wikisource', page_id=page_id, source_page=page,
            printed_page=page - 2, collection='Drych yr Amseroedd', language='Welsh', script='Latn',
            era=ERA, kind='Book print', item_url=ITEM, image_url=SCAN, source_scan_sha256=SCAN_SHA256,
            reference_url=REVISION_URL + str(revision), licence=LICENCE,
            licence_permits_images=True, publish_image=False, convention=CONVENTION,
            contamination='Public book and references. See the N34 CHURRO-DS audit.',
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            truth_chars=len(''.join(text.split())), width=width, height=height,
        ))
    if frozen is not None and rows != frozen:
        raise ValueError('Reconstruction differs from the frozen manifest rows')
    return rows


if __name__ == '__main__':
    import json

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scan', type=Path, required=True)
    parser.add_argument('--revisions', type=Path, required=True, help='JSON array of MediaWiki API page objects.')
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--manifest', type=Path, required=True)
    parser.add_argument('--frozen', type=Path, help='Use the N34 selection and identities in a prior manifest.')
    parser.add_argument('--pdftoppm', default='pdftoppm')
    args = parser.parse_args()
    frozen = [r for r in corpus.read_jsonl(args.frozen) if r['stratum'] == 'N34'] if args.frozen else None
    corpus.write_jsonl(args.manifest, stage(args.scan, json.loads(args.revisions.read_text()),
                                           args.output, args.pdftoppm, frozen))
