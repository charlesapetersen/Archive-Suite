#!/usr/bin/env python3
"""Reconstruct the frozen Chamorro body-text pairs from the 1908 edition."""
from argparse import ArgumentParser
from collections import defaultdict
from hashlib import file_digest, sha256
import json
from pathlib import Path
import subprocess
import unicodedata
from zipfile import ZipFile

from PIL import Image


ITEM = 'https://archive.org/details/fourgospelsactso00amerrich'
PDF = ('https://upload.wikimedia.org/wikipedia/commons/b/bd/'
       'California_Digital_Library_%28IA_fourgospelsactso00amerrich%29.pdf')
REFERENCE = 'https://ebible.org/find/details.php?id=cha'
SOURCE = 'abs-chamorro-scriptures-1908'
SCAN_SHA256 = '49c8a62537bb86c47f55e55dd05c131e1466c7a4d08fb6b6bf19727fbd78e354'
REFERENCE_SHA256 = 'e927afef341ac432ff6bd21ecba384bc9ba118659e0e099ab5da3beed9cff0bd'

# Each span starts and ends at the verified boundaries of the Chamorro page.
# Character offsets are into the NFC text of the named verse. End is exclusive.
SPANS = (
    (14, 'MAT', '2:2', 70, '3:6', 73),
    (16, 'MAT', '3:7', 0, '4:20', 42),
    (24, 'MAT', '7:1', 0, '8:2', 99),
    (30, 'MAT', '9:27', 67, '10:20', 86),
    (50, 'MAT', '17:16', 0, '18:16', 128),
    (54, 'MAT', '19:13', 0, '20:12', 143),
    (68, 'MAT', '24:33', 0, '25:18', 81),
    (80, 'MAT', '27:51', 34, '28:14', 69),
    (88, 'MAR', '4:8', 0, '4:39', 124),
    (98, 'MAR', '7:21', 33, '8:15', 98),
    (104, 'MAR', '9:38', 74, '10:20', 69),
    (108, 'MAR', '10:48', 61, '11:25', 100),
    (110, 'MAR', '11:25', 101, '12:19', 142),
    (114, 'MAR', '13:2', 35, '13:32', 131),
    (116, 'MAR', '13:33', 0, '14:25', 118),
    (118, 'MAR', '14:26', 0, '14:58', 71),
    (130, 'LUK', '1:78', 0, '2:29', 73),
    (134, 'LUK', '3:7', 0, '3:38', 66),
    (142, 'LUK', '6:6', 67, '6:35', 215),
    (170, 'LUK', '13:35', 106, '14:28', 68),
    (180, 'LUK', '18:14', 70, '19:5', 71),
    (184, 'LUK', '19:39', 0, '20:20', 174),
    (188, 'LUK', '21:9', 0, '22:2', 31),
    (196, 'LUK', '23:33', 65, '24:10', 144),
    (206, 'JOH', '3:6', 32, '4:1', 119),
    (212, 'JOH', '5:14', 0, '5:44', 73),
    (214, 'JOH', '5:44', 74, '6:28', 75),
    (222, 'JOH', '8:4', 0, '8:37', 64),
    (224, 'JOH', '8:37', 65, '9:9', 32),
    (228, 'JOH', '9:41', 34, '10:33', 107),
    (236, 'JOH', '12:32', 0, '13:11', 84),
    (238, 'JOH', '13:12', 0, '14:5', 97),
    (258, 'ACT', '1:9', 73, '2:10', 103),
    (262, 'ACT', '2:39', 71, '3:20', 86),
    (274, 'ACT', '7:43', 112, '8:13', 64),
    (276, 'ACT', '8:13', 65, '9:2', 152),
    (282, 'ACT', '10:18', 0, '10:45', 158),
    (286, 'ACT', '11:28', 105, '12:25', 31),
    (290, 'ACT', '13:26', 0, '14:2', 70),
    (302, 'ACT', '17:34', 67, '18:27', 181),
)


def read_verses(bundle):
    with ZipFile(bundle) as archive:
        lines = archive.read('cha_vpl.txt').decode('utf-8').splitlines()
    books = defaultdict(list)
    for line in lines:
        book, verse, text = line.split(maxsplit=2)
        books[book].append((verse, unicodedata.normalize('NFC', text)))
    return books


def reference_text(verses, first_verse, first_char, last_verse, last_char):
    indices = {verse: index for index, (verse, _) in enumerate(verses)}
    first, last = indices[first_verse], indices[last_verse]
    bodies = [text for _, text in verses[first:last + 1]]
    if len(bodies) < 2 or not (0 <= first_char < len(bodies[0]) and 0 < last_char <= len(bodies[-1])):
        raise ValueError(f'Invalid page span {first_verse}–{last_verse}')
    bodies[0] = bodies[0][first_char:]
    bodies[-1] = bodies[-1][:last_char]
    return ' '.join(' '.join(bodies).split())


def freeze(scan, bundle, stage):
    for path, expected in ((scan, SCAN_SHA256), (bundle, REFERENCE_SHA256)):
        with path.open('rb') as stream:
            if file_digest(stream, 'sha256').hexdigest() != expected:
                raise ValueError(f'{path.name} differs from the pinned source')
    if len(SPANS) != 40 or len({page for page, *_ in SPANS}) != 40:
        raise ValueError('Expected 40 distinct Chamorro leaves')
    books = read_verses(bundle)
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for page, book, first_verse, first_char, last_verse, last_char in SPANS:
        reference = reference_text(books[book], first_verse, first_char, last_verse, last_char)
        page_id = f'leaf-{page:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        subprocess.run(['pdftoppm', '-f', str(page), '-l', str(page), '-singlefile', '-scale-to', '1800',
                        '-png', str(scan), str(stem)], check=True)
        image = stem.with_suffix('.png')
        with Image.open(image) as source:
            width, height = source.size
            if source.format != 'PNG' or not width < height == 1800:
                raise ValueError(f'Expected a full portrait leaf at PDF page {page}')
            source.verify()
        truth = (reference + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='L22', source=SOURCE, page_id=page_id, source_page=page,
            collection='Chamorro and English Scriptures (1908)',
            language='Chamorro', script='Latn', era='Early 20th century (1908)', kind='Printed book',
            item_url=ITEM, image_url=f'{PDF}#page={page}', reference_url=REFERENCE,
            reference_span=[book, first_verse, first_char, last_verse, last_char],
            source_pdf_sha256=SCAN_SHA256, reference_archive_sha256=REFERENCE_SHA256,
            licence='Public-domain American Bible Society edition (1908) and public-domain eBible.org transcription.',
            convention='Full Chamorro leaf. Score the two body columns in printed order, omitting running titles, '
                       'chapter headings, verse and page numbers, and decorative paragraph marks.',
            contamination='Public historical edition and independent electronic transcription. See the L22 '
                          'pinned CHURRO-DS audit. Wider training exposure is unknown.',
            publish_image=False, licence_permits_images=True, width=width, height=height,
            image_sha256=sha256(image.read_bytes()).hexdigest(),
            truth_sha256=sha256(truth).hexdigest(), truth_chars=len(reference),
        ))
    with (stage / 'source-pairs.jsonl').open('w', encoding='utf-8') as manifest:
        for row in rows:
            manifest.write(json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('scan', type=Path, help='Pinned Internet Archive scan from Wikimedia Commons.')
    parser.add_argument('bundle', type=Path, help='Pinned eBible.org cha_vpl.zip.')
    parser.add_argument('stage', type=Path, help='Scratch output directory.')
    args = parser.parse_args()
    freeze(args.scan, args.bundle, args.stage)
