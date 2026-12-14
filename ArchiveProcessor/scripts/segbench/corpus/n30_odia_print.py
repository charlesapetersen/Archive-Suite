"""Rebuild the Odia print draw from the pinned PDF and Wikisource snapshot."""
import argparse
import html
from pathlib import Path
import re
import subprocess
from urllib.parse import quote

import pyarrow.parquet as pq
from PIL import Image

import common as corpus

FILENAME = 'Kathalahari (RN Das, 1927) opt.pdf'
ITEM = 'https://commons.wikimedia.org/wiki/File:' + quote(FILENAME.replace(' ', '_'))
SCAN = 'https://upload.wikimedia.org/wikipedia/commons/b/bb/' + quote(FILENAME.replace(' ', '_'))
SCAN_SHA256 = 'd7ece27e3cd6f7526f91ecf5d1ede1f3b3c9fab464035718667aa66271e3e0f1'
REVISION = 'c4212543644de27c08779061f1b5bbc79715477a'
SNAPSHOT = f'https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/{REVISION}/or.parquet'
SNAPSHOT_SHA256 = 'f30a780203f255614ae7c3e4caa7ca760b62c317242591dc8ea28ccf6450226e'
TITLE = f'ପୃଷ୍ଠା:{FILENAME}/'
ODIA = re.compile(r'[\u0b00-\u0b7f]')
ODIA_NUMERALS = str.maketrans('0123456789', '୦୧୨୩୪୫୬୭୮୯')
PAGE_COUNT = 40
LICENCE = ('Commons scan credited to Srujanika via Odia Bibhaba, CC BY-SA 4.0. '
           'Odia Wikisource transcription contributors, CC BY-SA 4.0.')
CONVENTION = ('Full PDF page rendered at up to 1600 pixels on the longer edge. Validated Odia body text, '
              'including in-body titles, verse and footnotes after the body. Running headers, folios, '
              'printer marks, footnote symbols and digitization watermark omitted.')


def reference(body):
    body = re.sub(r'<noinclude>.*?</noinclude>', '', body, flags=re.S)
    notes = re.findall(r'<ref>(.*?)</ref>', body, flags=re.S)
    body = re.sub(r'<ref>.*?</ref>', '', body, flags=re.S)
    text = '\n'.join([body, *notes])
    text = re.sub(r'\{\{(?:justify|block center|c)\|([^{}]*)\}\}', r'\1', text, flags=re.I)
    text = re.sub(r'\{\{(?:gap|custom rule)(?:\|[^{}]*)?\}\}', ' ', text, flags=re.I)
    text = re.sub(r'</?(?:br|hr)\s*/?>', '\n', text)
    text = re.sub(r'<section\b[^>]*/>', '', text)
    text = re.sub(r'</?(?:big|center|poem)>', '', text)
    text = re.sub(r"'{2,5}", '', text)
    text = html.unescape(text)
    if re.search(r'\{\{|\}\}|\[\[|\]\]|<|\[https?', text):
        raise ValueError('Unexpected markup in Odia reference')
    return '\n'.join(line for raw in text.splitlines() if (line := ' '.join(raw.split()))) + '\n'


def draw(snapshot):
    eligible = {}
    for batch in pq.ParquetFile(snapshot).iter_batches(columns=['title', 'quality', 'body']):
        for row in batch.to_pylist():
            if row['quality'] != 'VALIDATED' or not row['title'].startswith(TITLE):
                continue
            page = int(row['title'].removeprefix(TITLE))
            body = row['body']
            # Exclude front matter, image-only text and pages with superscript variants.
            if page >= 11 and not re.search(r'\{\{\s*Css image crop\b|<sup\b', body, re.I):
                text = reference(body)
                if len(ODIA.findall(text)) >= 550:
                    if page in eligible:
                        raise ValueError(f'More than one reference for PDF page {page}')
                    eligible[page] = text
    numbers = sorted(eligible)
    if len(numbers) != 78:
        raise ValueError(f'Expected 78 eligible Odia references, found {len(numbers)}')
    return {page: eligible[page] for page in (
        numbers[round(i * (len(numbers) - 1) / (PAGE_COUNT - 1))] for i in range(PAGE_COUNT)
    )}


def stage(source, output, pdftoppm):
    scan, snapshot = source / 'kathalahari.pdf', source / 'or.parquet'
    for path, digest in ((scan, SCAN_SHA256), (snapshot, SNAPSHOT_SHA256)):
        if corpus.sha256(path) != digest:
            raise ValueError(f'{path.name} differs from the frozen SHA-256')
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for page, text in draw(snapshot).items():
        page_id = f'p{page:03d}'
        image = output / f'odia-wikisource__{page_id}.png'
        truth = image.with_suffix('.txt')
        subprocess.run([pdftoppm, '-f', str(page), '-l', str(page), '-singlefile',
                        '-scale-to', '1600', '-png', str(scan), str(image.with_suffix(''))], check=True)
        truth.write_text(text, encoding='utf-8')
        with Image.open(image) as decoded:
            width, height = decoded.size
        rows.append(dict(
            stratum='N30', source='odia-wikisource', page_id=page_id, source_page=page,
            collection='Kathalahari (Folk Tales of Orissa), sixth edition',
            language='Odia', script='Orya', era='1927', year=1927, kind='Book print',
            item_url=ITEM, image_url=SCAN, source_pdf_sha256=SCAN_SHA256,
            reference_url='https://or.wikisource.org/wiki/' + quote(TITLE + str(page).translate(ODIA_NUMERALS)),
            reference_snapshot=SNAPSHOT, reference_snapshot_sha256=SNAPSHOT_SHA256,
            licence=LICENCE, licence_permits_images=True, publish_image=False,
            convention=CONVENTION, contamination='Public book and references. See the N30 CHURRO-DS audit.',
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            truth_chars=len(''.join(text.split())), width=width, height=height,
        ))
    return rows


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--manifest', required=True, type=Path)
    parser.add_argument('--pdftoppm', default='pdftoppm')
    args = parser.parse_args()
    corpus.write_jsonl(args.manifest, stage(args.source, args.output, args.pdftoppm))
