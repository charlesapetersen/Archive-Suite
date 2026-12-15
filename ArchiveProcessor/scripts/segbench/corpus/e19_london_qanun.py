#!/usr/bin/env python3
"""Rebuild the E19 Persian newspaper excerpts from four pinned page scans."""
import argparse
from pathlib import Path
import unicodedata

from PIL import Image

import common as corpus


SOURCE = 'qanun-london-issue-15'
WORK = 'https://commons.wikimedia.org/wiki/Category:Qanun_(London_newspaper)'
REFERENCE = 'https://fa.wikisource.org/wiki/Special:PermanentLink/291013'
FILE = 'Law_newspaper_(London)_-_number_15_-_page_{number}.png'
SCANS = {
    1: ('6/6f', '92dbaa1afb027c49c3210b09e86ec14e527de87dc1a7e6da074ef57b5daa61fb'),
    2: ('5/59', '1a924fc9309ad3322152729ada88e94d3f6b8472581f3925288f6fab257fb0a2'),
    3: ('1/16', '9adca8ba7f123d6d6fc506c9852cd426d6c3b306d3df982123088258ffce7d61'),
    4: ('a/a0', 'dd752ba1174cd1f54f0e8c27a3e0c7b853d5fdcda2cadb881c328d71afdb289f'),
}
REGIONS = (
    ('p01-tax-assembly', 1, (475, 1030, 875, 1226)),
    ('p01-opinions', 1, (475, 1329, 875, 1475)),
    ('p02-replies', 2, (42, 749, 441, 962)),
    ('p02-azerbaijan', 2, (42, 990, 441, 1254)),
    ('p03-kurdistan', 3, (462, 283, 864, 424)),
    ('p03-borujerd', 3, (462, 453, 864, 666)),
    ('p03-kerman', 3, (41, 897, 439, 1159)),
    ('p04-tehran', 4, (28, 265, 424, 363)),
    ('p04-notice', 4, (451, 177, 855, 311)),
)
CONVENTION = (
    'Single Persian column excerpts in printed line order. Keep period spelling and '
    'printed punctuation, using Persian yeh and kaf, single spaces and no blank lines.'
)


def stage(scans, references, output):
    for number, (_, expected_hash) in SCANS.items():
        if corpus.sha256(scans / f'page{number}.png') != expected_hash:
            raise ValueError(f'Expected the pinned Commons scan of page {number}.')
    pages = output / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for page_id, number, box in REGIONS:
        source = scans / f'page{number}.png'
        stem = pages / f'{SOURCE}__{page_id}'
        image, truth = stem.with_suffix('.png'), stem.with_suffix('.txt')
        body = unicodedata.normalize('NFC', (references / f'{page_id}.txt').read_text(encoding='utf-8').strip())
        if len(body) < 70 or '\ufffd' in body or any(not line or line != line.strip() for line in body.splitlines()):
            raise ValueError(f'Incomplete reference for {page_id}.')
        with Image.open(source) as full:
            if box[2] > full.width or box[3] > full.height:
                raise ValueError(f'Crop exceeds the scan of page {number}.')
            region = full.crop(box)
        region.save(image)
        truth.write_text(body + '\n', encoding='utf-8')
        path, source_hash = SCANS[number]
        filename = FILE.format(number=number)
        rows.append(dict(
            stratum='E19', source=SOURCE, page_id=page_id, source_page=number,
            source_crop_pixels=list(box), source_image_sha256=source_hash,
            collection='Qānun, London, issue 15 (undated)',
            language='Persian', script='Arab', era='Late 19th century (1890s)',
            kind='Newspaper excerpts', publication_city='London', publication_country='GB',
            work_url=WORK, edition_url='https://commons.wikimedia.org/wiki/File:' + FILE.format(number=1),
            item_url='https://commons.wikimedia.org/wiki/File:' + filename,
            image_url=f'https://upload.wikimedia.org/wikipedia/commons/{path}/{filename}',
            reference_url=REFERENCE,
            licence='Public-domain 19th-century print. Wikimedia Commons facsimile of the '
                    'Homā Nāteq edition. Persian Wikisource contributors, revision 291013, CC BY-SA 4.0.',
            convention=CONVENTION, contamination='See the E19 pre-freeze audit.',
            publish_image=False, width=region.width, height=region.height,
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth), truth_chars=len(body),
        ))
    corpus.write_jsonl(output / 'source-pairs.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('scans', type=Path)
    parser.add_argument('references', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
