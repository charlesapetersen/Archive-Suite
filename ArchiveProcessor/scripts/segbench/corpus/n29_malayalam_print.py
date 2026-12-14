"""Rebuild the Malayalam print draw from the pinned DjVu and Wikisource snapshot."""
import argparse
import html
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from urllib.parse import quote

from PIL import Image
import pyarrow.parquet as pq

import common as corpus

FILENAME = 'Keralolpatti_The_origin_of_Malabar_1868.djvu'
SCAN = f'https://upload.wikimedia.org/wikipedia/commons/4/4a/{FILENAME}'
ITEM = f'https://commons.wikimedia.org/wiki/File:{FILENAME}'
SCAN_SHA256 = 'd1d7d1b38367c4ebe2c6164718a0f6c744fa62b920b798d82487c324592bd04d'
REVISION = 'c4212543644de27c08779061f1b5bbc79715477a'
SNAPSHOT = f'https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/{REVISION}/ml.parquet'
SNAPSHOT_SHA256 = '827136d5e857db441c63791f59a8d42ee97c9bcd1b6623b7b624f25ade972f6c'
TITLE = 'താൾ:' + FILENAME.replace('_', ' ') + '/'
MALAYALAM = re.compile(r'[\u0d00-\u0d7f]')
PAGE_COUNT = 40
LICENCE = ('1868 edition and scan in the public domain in India and the United States. '
           'Malayalam Wikisource transcription contributors, CC BY-SA 4.0.')
CONVENTION = ('Full DjVu page rendered at up to 1600 pixels on the longer edge. '
              'Validated Malayalam body text, section headings and printed footnotes, with '
              'folio numbers, standalone footnote markers and formatting removed.')


def reference(body):
    body = re.sub(r'<noinclude>.*?</noinclude>', '', body, flags=re.S)
    notes = re.findall(r'<ref>(.*?)</ref>', body, flags=re.S)
    body = re.sub(r'<ref>.*?</ref>', '', body, flags=re.S)
    body = re.sub(r'\{\{hw[se]\|([^|{}]+)\|[^{}]+\}\}', r'\1', body)
    body = re.sub(r'\{\{ന\|([^{}]+)\}\}', r'\1', body)
    body = re.sub(r'</?center>', '', body)
    body = html.unescape(re.sub(r"'{2,5}", '', body))
    body = '\n'.join([body, *notes])
    if re.search(r'\{\{|\}\}|\[\[|\]\]|<|\[https?', body):
        raise ValueError('Unexpected markup in Malayalam reference')
    return '\n'.join(line for raw in body.splitlines() if (line := ' '.join(raw.split()))) + '\n'


def stage(source, output, ddjvu):
    scan, snapshot = source / 'keralolpatti.djvu', source / 'ml.parquet'
    for path, digest in ((scan, SCAN_SHA256), (snapshot, SNAPSHOT_SHA256)):
        if corpus.sha256(path) != digest:
            raise ValueError(f'{path.name} differs from the frozen SHA-256')
    pages = {}
    for batch in pq.ParquetFile(snapshot).iter_batches(columns=['title', 'quality', 'body']):
        for row in batch.to_pylist():
            if row['quality'] != 'VALIDATED' or not row['title'].startswith(TITLE):
                continue
            page = int(row['title'].removeprefix(TITLE))
            body = row['body']
            if page > 2 and '{{പഴയ-ഈ}}' not in body:
                text = reference(body)
                if len(MALAYALAM.findall(text)) >= 550:
                    pages[page] = text
    if len(pages) != 43:
        raise ValueError(f'Expected 43 eligible Malayalam references, found {len(pages)}')
    eligible = sorted(pages)
    draw = [eligible[round(i * (len(eligible) - 1) / (PAGE_COUNT - 1))]
            for i in range(PAGE_COUNT)]

    output.mkdir(parents=True, exist_ok=True)
    rows = []
    with TemporaryDirectory(dir=output) as temp:
        for page in draw:
            text = pages[page]
            page_id = f'p{page:03d}'
            image = output / f'malayalam-wikisource__{page_id}.png'
            truth = image.with_suffix('.txt')
            ppm = Path(temp) / 'page.ppm'
            subprocess.run([ddjvu, '-format=ppm', '-size=1600x1600', f'-page={page}',
                            str(scan), str(ppm)], check=True)
            with Image.open(ppm) as decoded:
                width, height = decoded.size
                decoded.save(image)
            truth.write_text(text, encoding='utf-8')
            rows.append(dict(
                stratum='N29', source='malayalam-wikisource', page_id=page_id, source_page=page,
                collection='Keralolpatti (The Origin of Malabar), second edition',
                language='Malayalam', script='Mlym', era='1868', year=1868, kind='Book print',
                item_url=ITEM, image_url=SCAN, source_djvu_sha256=SCAN_SHA256,
                reference_url='https://ml.wikisource.org/wiki/' + quote(TITLE + str(page)),
                reference_snapshot=SNAPSHOT, reference_snapshot_sha256=SNAPSHOT_SHA256,
                licence=LICENCE, licence_permits_images=True, publish_image=False,
                convention=CONVENTION, contamination='Public book and references. See the N29 CHURRO-DS audit.',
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
