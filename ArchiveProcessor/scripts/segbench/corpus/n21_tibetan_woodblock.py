"""Reconstruct N21 from the pinned ALL-BDRC Tibetan page pairs."""
import argparse
from collections import defaultdict
from hashlib import sha256
import io
from pathlib import Path
import re

from PIL import Image
import pyarrow.parquet as parquet

import common as corpus


RELEASE = '3b00426aa9aa3821492a819e7a798e7a5572fa77'
SHARD = 'train-00000-of-00032.parquet'
SHARD_SHA256 = '8a45f0b6f8e55114fc5d6f8cea723dd3b24c77d86db3c1890ed7c32b44032a04'
DATASET = 'https://huggingface.co/datasets/BDRC/ALL-BDRC-alignments'
IIIF = 'https://iiif.bdrc.io/bdr:'
GROUPS = ('I1KG1068', 'I1KG1074', 'I1KG1075', 'I1KG1077')
SOURCE = 'bdrc-mw635'
LICENCE = ('BDRC catalogue MW635 marks the edition public domain. '
           'BDRC and Asian Legacy Library release the aligned scans and ACIP references under CC0 1.0.')
CONVENTION = ('Read the six main lines in source order. Retain the published Unicode text, Tibetan punctuation '
              'and line breaks. The references omit page labels and foliation outside the text block.')


def selected_pairs(document):
    by_group = defaultdict(list)
    metadata = document.read(columns=['id', 'mw_id', 'technology', 'script', 'transcription'])
    for index, row in enumerate(metadata.to_pylist()):
        if (row['mw_id'], row['technology'], row['script']) != ('MW635', 'woodblock', 'uchen'):
            continue
        filename = row['id'].rsplit(':', 1)[-1]
        match = re.fullmatch(r'(I1KG\d{4})(\d{4})\.tif', filename)
        if not match or match[1] not in GROUPS:
            continue
        lines = row['transcription'].splitlines()
        if len(lines) == 6 and all(re.search(r'[\u0f40-\u0fbc]', line) for line in lines):
            by_group[match[1]].append((match[2], index, row['id'], '\n'.join(lines) + '\n'))
    selected = {}
    for group in GROUPS:
        candidates = sorted(by_group[group])
        if len(candidates) < 10 or len({row[0] for row in candidates}) != len(candidates):
            raise ValueError(f'{group}: expected at least ten distinct six-line scans')
        # Take the middle page of each of ten equal intervals in scan order.
        for bucket in range(10):
            number, index, pair_id, reference = candidates[(2 * bucket + 1) * len(candidates) // 20]
            selected[index] = (group, number, pair_id, reference)
    return selected


def stage(shard, output):
    if corpus.sha256(shard) != SHARD_SHA256:
        raise ValueError(f'Expected SHA-256 {SHARD_SHA256} for {SHARD}')
    document = parquet.ParquetFile(shard)
    selected = selected_pairs(document)
    output.mkdir(parents=True, exist_ok=True)
    draw, source_pairs = [], []
    start = 0
    for batch in document.iter_batches(columns=['id', 'image'], batch_size=16):
        for offset in range(batch.num_rows):
            if (pair := selected.get(start + offset)) is None:
                continue
            group, number, pair_id, reference = pair
            original = batch.column(1)[offset].as_py()
            if batch.column(0)[offset].as_py() != pair_id or original['path'] != f'{group}{number}.tif':
                raise ValueError(f'{pair_id}: pair and image identifiers differ')
            page_id = f'{group.lower()}-{number}'
            image, truth = output / f'{page_id}.png', output / f'{page_id}.txt'
            with Image.open(io.BytesIO(original['bytes'])) as scan:
                if (scan.format != 'TIFF' or scan.n_frames != 1 or scan.mode != '1'
                        or scan.width < 1500 or scan.width < 3 * scan.height):
                    raise ValueError(f'{pair_id}: unexpected pecha scan')
                scan.convert('L').save(image)
            truth.write_text(reference, encoding='utf-8')
            draw.append(dict(
                stratum='N21', source=SOURCE,
                collection='Collected Works of Tsongkhapa (Old Zhol edition)', page_id=page_id,
                item_url=f'{IIIF}{group}::{group}{number}.tif/full/full/0/default.jpg',
                licence=LICENCE, convention=CONVENTION, publish_image=True,
                contamination='Public ALL-BDRC training source; exact exposure for GPT-6.2 Sol is unknown.',
                script='Tibt', language='Tibetan', era='1978–1979 facsimile of 1897 blocks',
                kind='Uchen woodblock facsimile', over_cap=False, image=str(image), truth=str(truth),
            ))
            source_pairs.append(dict(
                page_id=page_id, release=RELEASE, shard=SHARD, row=start + offset, pair_id=pair_id,
                tiff_sha256=sha256(original['bytes']).hexdigest(),
                image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            ))
        start += batch.num_rows
    if len(draw) != 40 or len({row['page_id'] for row in draw}) != 40:
        raise ValueError('Expected 40 distinct scan and reference pairs')
    corpus.write_jsonl(output / 'draw.jsonl', sorted(draw, key=lambda row: row['page_id']))
    corpus.write_jsonl(output / 'source-pairs.jsonl', sorted(source_pairs, key=lambda row: row['page_id']))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('shard', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
