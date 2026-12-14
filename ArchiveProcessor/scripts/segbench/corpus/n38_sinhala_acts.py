"""Freeze one page per sampled act from the pinned Sinhala Acts test split."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
from io import BytesIO
import json
from pathlib import Path
import re

from PIL import Image

RELEASE = '0450d2de3215672fffcdd04de755ba047a686439'
DATASET = 'https://huggingface.co/datasets/avishadilhara/sinhala-ocr-lk-acts-1010'
SHARD = 'data/test-00000-of-00001.parquet'
SHARD_SHA256 = 'e5112cb4a029eff1d3b3460b442628e89939d72f02fa85fc01b90789db7324e1'
SOURCE = 'sinhala-ocr-lk-acts-1010'
PAGE_COUNT = 40
ACT_HEADING = re.compile(r'(198[1-9])\s+අංක\s+([0-9]+)\s+')


def select_pages(rows):
    acts = {}
    for index, row in enumerate(rows):
        heading = ACT_HEADING.search(row['text'][:130])
        if heading is None or heading[1] != row['year']:
            continue
        key = (int(heading[1]), int(heading[2]))
        page = (int(row['doc_id']), int(row['page_num']))
        acts.setdefault(key, []).append((page, index, row))
    if len(acts) != 45:
        raise ValueError('Expected 45 distinct numbered 1980s acts in the pinned test split')
    candidates = sorted(acts)
    # Take the midpoint of each of 40 equal bins across the year and act number order.
    for offset in range(PAGE_COUNT):
        key = candidates[(2 * offset + 1) * len(candidates) // (2 * PAGE_COUNT)]
        _, index, row = min(acts[key])
        yield key, index, row


def freeze(shard, stage):
    import pyarrow.parquet as pq

    with shard.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != SHARD_SHA256:
            raise ValueError('Unexpected Sinhala Acts test shard SHA-256')
    image_dir = stage / 'pages'
    image_dir.mkdir(parents=True, exist_ok=True)
    rows = []
    for (year, act), index, record in select_pages(pq.read_table(shard).to_pylist()):
        page_id = record['filename']
        page = int(record['page_num'])
        if page_id != f"{year}_{record['doc_id']}_{page}":
            raise ValueError(f'Unexpected Sinhala Acts filename {page_id}')
        stem = image_dir / f'{SOURCE}__{page_id}'
        image = record['image']['bytes']
        truth = record['text'].encode('utf-8')
        with Image.open(BytesIO(image)) as scan:
            width, height = scan.size
            if scan.format != 'PNG' or width >= height:
                raise ValueError(f'Expected a portrait PNG for {page_id}')
            scan.verify()
        stem.with_suffix('.png').write_bytes(image)
        stem.with_suffix('.txt').write_bytes(truth)
        pinned = f'{DATASET}/blob/{RELEASE}/{SHARD}'
        rows.append(dict(stratum='N38', source=SOURCE, page_id=page_id, source_page=page,
                         source_row=index, source_revision=RELEASE, source_shard_sha256=SHARD_SHA256,
                         act_year=year, act_number=act,
                         collection='Sinhala OCR – Sri Lankan Acts Dataset',
                         language='Sinhala', script='Sinh', era='Late 20th century (1981–1989)',
                         kind='Printed legislation', item_url=pinned, image_url=pinned, reference_url=pinned,
                         licence='CC BY 4.0 (Avisha Dilhara and Nevidu Jayatilleke).',
                         convention='Original page PNG and published manually corrected UTF-8 transcription. The reference includes visible running titles and folios where transcribed.',
                         contamination='Public dataset test pages; see the N38 CHURRO-DS audit.',
                         publish_image=False, licence_permits_images=True, width=width, height=height,
                         image_sha256=sha256(image).hexdigest(), truth_sha256=sha256(truth).hexdigest(),
                         truth_chars=len(record['text'].strip())))
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('shard', type=Path, help=f'Download {DATASET}/resolve/{RELEASE}/{SHARD}')
    parser.add_argument('stage', type=Path)
    args = parser.parse_args()
    freeze(args.shard, args.stage)
