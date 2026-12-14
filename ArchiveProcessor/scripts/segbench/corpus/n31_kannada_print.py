"""Rebuild the Kannada print draw from the pinned DjVu and Wikisource snapshot."""
import argparse
import html
import io
from pathlib import Path
import re
import subprocess
from urllib.parse import quote

import pyarrow.parquet as pq
from PIL import Image

import common as corpus

FILENAME = 'ಕರ್ನಾಟಕ ಗತವೈಭವ.djvu'
FILE_URL_NAME = quote(FILENAME.replace(' ', '_'))
ITEM = 'https://commons.wikimedia.org/wiki/File:' + FILE_URL_NAME
SCAN = 'https://upload.wikimedia.org/wikipedia/commons/f/f3/' + FILE_URL_NAME
SCAN_SHA256 = '2617f4e2e722aac3f43ec8e98c0c06f97e351a7b05cc67fcdd8e1d4870481ef8'
REVISION = 'c4212543644de27c08779061f1b5bbc79715477a'
SNAPSHOT = f'https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/{REVISION}/kn.parquet'
SNAPSHOT_SHA256 = 'd3f30862277fad7a0de58974be4cbd5bb74baca33fa48c863a1d3836cfbf4739'
TITLE = f'ಪುಟ:{FILENAME}/'
KANNADA = re.compile(r'[\u0c80-\u0cff]')
NUMERALS = str.maketrans('0123456789', '೦೧೨೩೪೫೬೭೮೯')
PAGE_COUNT = 40
LICENCE = ('Public-domain scan from the Osmania University Digital Library via Internet Archive '
           'and Wikimedia Commons. Kannada Wikisource transcription contributors, CC BY-SA 4.0.')
CONVENTION = ('Full DjVu leaf rendered at up to 1600 pixels on the longer edge. Validated main text '
              'includes in-body headings, verse, footnotes and quotations in the printed language. '
              'Running headers, folios and decorative rules omitted.')
COMPLEX_LAYOUT = re.compile(r'\{\||\{\{\s*(?:chart2|css image crop)\b|<sup\b|<div\b[^>]*float:', re.I)


def reference(body):
    text = body.replace('\ufeff', '')
    text = re.sub(r'^\s*\{\{RunningHeader\b[^{}]*\}\}', '', text, flags=re.I)
    text = re.sub(r'\{\{(?:gap|rule|custom rule)(?:\|[^{}]*)?\}\}', ' ', text, flags=re.I)
    text = re.sub(r'</?(?:br|hr|p|div|center|poem)\b[^>]*>', '\n', text, flags=re.I)
    text = re.sub(r'</?(?:big|small|font|section)\b[^>]*>', '', text, flags=re.I)
    text = re.sub(r"'{2,5}", '', text)
    text = re.sub(r'^\s*:+\s*', '', text, flags=re.M)
    text = html.unescape(text)
    if re.search(r'\{\{|\}\}|\[\[|\]\]|<|\[https?', text):
        raise ValueError('Unexpected markup in Kannada reference')
    return '\n'.join(line for raw in text.splitlines() if (line := ' '.join(raw.split()))) + '\n'


def draw(snapshot):
    eligible = {}
    for batch in pq.ParquetFile(snapshot).iter_batches(columns=['title', 'quality', 'body', 'url']):
        for row in batch.to_pylist():
            if row['quality'] != 'VALIDATED' or not row['title'].startswith(TITLE):
                continue
            page = int(row['title'].removeprefix(TITLE))
            body = row['body']
            if not 28 <= page <= 198 or COMPLEX_LAYOUT.search(body):
                continue
            text = reference(body)
            if len(KANNADA.findall(text)) < 550:
                continue
            if page in eligible or f'/page{page}-' not in row['url']:
                raise ValueError(f'Ambiguous scan or reference for DjVu page {page}')
            eligible[page] = text
    numbers = sorted(eligible)
    if len(numbers) != 126:
        raise ValueError(f'Expected 126 eligible Kannada references, found {len(numbers)}')
    return {page: eligible[page] for page in (
        numbers[round(i * (len(numbers) - 1) / (PAGE_COUNT - 1))] for i in range(PAGE_COUNT)
    )}


def stage(source, output, ddjvu):
    scan, snapshot = source / 'karnataka.djvu', source / 'kn.parquet'
    for path, digest in ((scan, SCAN_SHA256), (snapshot, SNAPSHOT_SHA256)):
        if corpus.sha256(path) != digest:
            raise ValueError(f'{path.name} differs from the frozen SHA-256')
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for page, text in draw(snapshot).items():
        page_id = f'p{page:03d}'
        image = output / f'kannada-wikisource__{page_id}.png'
        truth = image.with_suffix('.txt')
        pixels = subprocess.check_output([ddjvu, f'-page={page}', '-size=1600x1600', '-format=ppm', str(scan)])
        with Image.open(io.BytesIO(pixels)) as decoded:
            width, height = decoded.size
            decoded.save(image)
        truth.write_text(text, encoding='utf-8')
        rows.append(dict(
            stratum='N31', source='kannada-wikisource', page_id=page_id, source_page=page,
            collection='Karnataka Gatavaibhava, second edition', language='Kannada', script='Knda',
            era='1920', year=1920, kind='Book print', item_url=ITEM, image_url=SCAN,
            source_scan_sha256=SCAN_SHA256,
            reference_url='https://kn.wikisource.org/wiki/' + quote(TITLE + str(page).translate(NUMERALS)),
            reference_snapshot=SNAPSHOT, reference_snapshot_sha256=SNAPSHOT_SHA256,
            licence=LICENCE, licence_permits_images=True, publish_image=False,
            convention=CONVENTION, contamination='Public book and references. See the N31 CHURRO-DS audit.',
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            truth_chars=len(''.join(text.split())), width=width, height=height,
        ))
    return rows


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--manifest', required=True, type=Path)
    parser.add_argument('--ddjvu', default='ddjvu')
    args = parser.parse_args()
    corpus.write_jsonl(args.manifest, stage(args.source, args.output, args.ddjvu))
