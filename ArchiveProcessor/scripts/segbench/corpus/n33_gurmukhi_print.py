"""Rebuild the Sabha Shingar draw from the pinned scan and Wikisource snapshot."""
import argparse
import hashlib
import html
from pathlib import Path
import re
import subprocess
from urllib.parse import quote

import pyarrow.parquet as pq
from PIL import Image

import common as corpus

FILENAME = 'ਸਭਾ ਸ਼ਿੰਗਾਰ.pdf'
ITEM = 'https://pa.wikisource.org/wiki/Special:PermanentLink/242288'
SCAN = 'https://upload.wikimedia.org/wikisource/pa/7/72/' + quote(FILENAME.replace(' ', '_'))
SCAN_SHA256 = '3ecc31516ebc40237791375064ccd5291be99d250bb6b1805fe3ea44d1af1a77'
REVISION = 'c4212543644de27c08779061f1b5bbc79715477a'
SNAPSHOT = f'https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/{REVISION}/pa.parquet'
SNAPSHOT_SHA256 = 'b47b0874460cbb35db5d65c165a05a8950b4771cacff3263bcf25367fb916645'
TITLE = f'ਪੰਨਾ:{FILENAME}/'
GURMUKHI = re.compile(r'[\u0a00-\u0a7f]')
PAGE_COUNT = 40
LICENCE = ('Municipal Library, Patiala scan via Punjabi Wikisource (PD-India, 1896 edition). '
           'Punjabi Wikisource transcription contributors, CC BY-SA 4.0.')
CONVENTION = ('Full PDF leaf rendered at up to 1600 pixels on the longer edge. Validated body text '
              'preserves historical spelling and punctuation. Running folios and scan marks are omitted.')


def reference(body):
    text = html.unescape(body.replace('\ufeff', '').replace('\u200b', ''))
    text = re.sub(r"'{2,5}", '', text)
    if re.search(r'\{\{|\}\}|\[\[|\]\]|\{\||<|\[https?', text):
        return None
    return '\n'.join(line for raw in text.splitlines() if (line := ' '.join(raw.split()))) + '\n'


def draw(snapshot):
    eligible = {}
    for batch in pq.ParquetFile(snapshot).iter_batches(columns=['title', 'quality', 'body', 'url']):
        for row in batch.to_pylist():
            if row['quality'] != 'VALIDATED' or not row['title'].startswith(TITLE):
                continue
            page = int(row['title'].removeprefix(TITLE))
            if not 11 <= page <= 384:
                continue
            text = reference(row['body'] or '')
            if text is None or len(GURMUKHI.findall(text)) < 650:
                continue
            if page in eligible or f'/page{page}-' not in row['url']:
                raise ValueError(f'Ambiguous scan or reference for PDF leaf {page}')
            eligible[page] = text
    numbers = sorted(eligible)
    if len(numbers) != 367:
        raise ValueError(f'Expected 367 eligible references, found {len(numbers)}')
    selected = [numbers[round(i * (len(numbers) - 1) / (PAGE_COUNT - 1))] for i in range(PAGE_COUNT)]
    return len(numbers), {page: eligible[page] for page in selected}


def stage(source, output, pdftoppm):
    scan, snapshot = source / 'sb.pdf', source / 'pa.parquet'
    for path, digest in ((scan, SCAN_SHA256), (snapshot, SNAPSHOT_SHA256)):
        with path.open('rb') as stream:
            if hashlib.file_digest(stream, 'sha256').hexdigest() != digest:
                raise ValueError(f'{path.name} differs from the frozen SHA-256')
    output.mkdir(parents=True, exist_ok=True)
    eligible_count, selected = draw(snapshot)
    rows = []
    for page, text in selected.items():
        page_id = f'p{page:03d}'
        stem = output / f'gurmukhi-wikisource__{page_id}'
        image = stem.with_suffix('.png')
        truth = stem.with_suffix('.txt')
        subprocess.run([pdftoppm, '-f', str(page), '-l', str(page), '-singlefile',
                        '-scale-to', '1600', '-png', str(scan), str(stem)], check=True)
        with Image.open(image) as decoded:
            width, height = decoded.size
        truth.write_text(text, encoding='utf-8')
        rows.append(dict(
            stratum='N33', source='gurmukhi-wikisource', page_id=page_id, source_page=page,
            collection='Sabha Shingar', language='Hindustani', script='Guru',
            era='1896', year=1896, kind='Book print', item_url=ITEM, image_url=SCAN,
            source_scan_sha256=SCAN_SHA256, reference_url='https://pa.wikisource.org/wiki/' + quote(TITLE + str(page)),
            reference_snapshot=SNAPSHOT, reference_snapshot_sha256=SNAPSHOT_SHA256,
            licence=LICENCE, licence_permits_images=True, publish_image=False,
            convention=CONVENTION, contamination='Public book and references. See the N33 CHURRO-DS audit.',
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            truth_chars=len(''.join(text.split())), width=width, height=height,
        ))
    print(f'Staged {len(rows)} of {eligible_count} eligible leaves.')
    return rows


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--manifest', required=True, type=Path)
    parser.add_argument('--pdftoppm', default='pdftoppm')
    args = parser.parse_args()
    corpus.write_jsonl(args.manifest, stage(args.source, args.output, args.pdftoppm))
