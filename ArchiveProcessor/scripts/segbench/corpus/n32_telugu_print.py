"""Rebuild the Telugu print draw from the pinned DjVu and Wikisource snapshot."""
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

FILENAME = 'VrukshaSastramu.djvu'
ITEM = 'https://commons.wikimedia.org/w/index.php?title=File:VrukshaSastramu.djvu&oldid=1122824505'
SCAN = 'https://upload.wikimedia.org/wikipedia/commons/5/51/' + FILENAME
SCAN_SHA256 = 'ca628d2bed9bc6d40abff1ea753283da4f6d96870ff89efee317f0ac442d0379'
REVISION = 'c4212543644de27c08779061f1b5bbc79715477a'
SNAPSHOT = f'https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/{REVISION}/te.parquet'
SNAPSHOT_SHA256 = 'd5f67d3debd0b8473002f0b77e0dc4f4dfee2b77e708041e510d2968402a8264'
TITLE = f'పుట:{FILENAME}/'
TELUGU = re.compile(r'[\u0c00-\u0c7f]')
FOLIO = re.compile(r'[0-9౦-౯]{1,3}')
PAGE_COUNT = 40
LICENCE = ('Wikimedia Commons scan, CC BY-SA 3.0, uploaded by Rajasekhar1961 from the Internet Archive. '
           'Telugu Wikisource transcription contributors, CC BY-SA 4.0.')
CONVENTION = ('Full DjVu leaf rendered at up to 1600 pixels on the longer edge. Validated main text '
              'preserves historical spelling and inline terms in the printed language. '
              'Running headers and isolated edge folios omitted.')


def reference(body):
    text = re.sub(r'<section\b[^>]*?/>', '', body, flags=re.I)
    text = html.unescape(re.sub(r"'{2,5}", '', text))
    if re.search(r'\{\{|\}\}|\[\[|\]\]|\{\||<|\[https?', text):
        return None
    lines = [line for raw in text.splitlines() if (line := ' '.join(raw.split()))]
    if lines and FOLIO.fullmatch(lines[0]):
        lines.pop(0)
    if lines and FOLIO.fullmatch(lines[-1]):
        lines.pop()
    return '\n'.join(lines) + '\n'


def draw(snapshot):
    eligible = {}
    for batch in pq.ParquetFile(snapshot).iter_batches(columns=['title', 'quality', 'body', 'url']):
        for row in batch.to_pylist():
            if row['quality'] != 'VALIDATED' or not row['title'].startswith(TITLE):
                continue
            page = int(row['title'].removeprefix(TITLE))
            if not 15 <= page <= 511:
                continue
            text = reference(row['body'] or '')
            if text is None or len(TELUGU.findall(text)) < 650:
                continue
            if page in eligible or f'/page{page}-' not in row['url']:
                raise ValueError(f'Ambiguous scan or reference for DjVu leaf {page}')
            eligible[page] = text
    numbers = sorted(eligible)
    if len(numbers) != 228:
        raise ValueError(f'Expected 228 eligible Telugu references, found {len(numbers)}')
    selected = [numbers[round(i * (len(numbers) - 1) / (PAGE_COUNT - 1))] for i in range(PAGE_COUNT)]
    return {page: eligible[page] for page in selected}


def stage(source, output, ddjvu):
    scan, snapshot = source / 'vruksha.djvu', source / 'te.parquet'
    for path, digest in ((scan, SCAN_SHA256), (snapshot, SNAPSHOT_SHA256)):
        if corpus.sha256(path) != digest:
            raise ValueError(f'{path.name} differs from the frozen SHA-256')
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for page, text in draw(snapshot).items():
        page_id = f'p{page:03d}'
        image = output / f'telugu-wikisource__{page_id}.png'
        truth = image.with_suffix('.txt')
        pixels = subprocess.check_output([ddjvu, f'-page={page}', '-size=1600x1600', '-format=ppm', str(scan)])
        with Image.open(io.BytesIO(pixels)) as decoded:
            width, height = decoded.size
            decoded.save(image)
        truth.write_text(text, encoding='utf-8')
        rows.append(dict(
            stratum='N32', source='telugu-wikisource', page_id=page_id, source_page=page,
            collection='Vruksha Sastramu', language='Telugu', script='Telu',
            era='1916', year=1916, kind='Book print', item_url=ITEM, image_url=SCAN,
            source_scan_sha256=SCAN_SHA256, reference_url='https://te.wikisource.org/wiki/' + quote(TITLE + str(page)),
            reference_snapshot=SNAPSHOT, reference_snapshot_sha256=SNAPSHOT_SHA256,
            licence=LICENCE, licence_permits_images=True, publish_image=False,
            convention=CONVENTION, contamination='Public book and references. See the N32 CHURRO-DS audit.',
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
