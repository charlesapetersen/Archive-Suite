"""Freeze 40 full scans of BULAC MS.ARA.609 against pinned RASAM PAGE XML."""
from argparse import ArgumentParser
from concurrent.futures import ThreadPoolExecutor
import csv
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import subprocess
import unicodedata
from xml.etree import ElementTree

from PIL import Image


REVISION = 'c670eb6e6b3292899873d8b98c6575b8defce96f'
REPOSITORY = f'https://github.com/calfa-co/rasam-dataset/tree/{REVISION}'
ITEM = 'https://bina.bulac.fr/s/bina/ark:/73193/b63z67'
MANIFEST = 'https://bina.bulac.fr/iiif/2/149540/manifest'
SOURCE = 'rasam-bulac-ms-ara-609'
CONVENTION = (
    'Full folio side; score the main Arabic column in top-to-bottom PAGE XML line order only. '
    'Preserve the reference spelling, letters, numerals and partial vocalization. '
    'Omit catchwords, margins and folio numbers. Pages with annotated tables are excluded.'
)
PAGE_COUNT = 40


def fetch(url):
    return subprocess.check_output(['curl', '-fsSL', '--retry', '2', '--max-time', '40', url])


def reference(path):
    page = ElementTree.parse(path).find('.//{*}Page')
    if page.get('imageFilename') != path.with_suffix('.jpg').name:
        raise ValueError(f'{path.name}: unexpected image filename in PAGE XML')
    size = int(page.attrib['imageWidth']), int(page.attrib['imageHeight'])
    regions = page.findall('./{*}TextRegion')
    if page.findall('.//{*}TableRegion') or any('type:table;' in r.get('custom', '') for r in regions):
        return None
    body = [r for r in regions if 'type:text;' in r.get('custom', '')]
    if len(body) != 1:
        return None
    lines = []
    heights = []
    for line in body[0].findall('./{*}TextLine'):
        value = line.findtext('./{*}TextEquiv/{*}Unicode', '').strip()
        if not value:
            return None
        points = [tuple(map(int, pair.split(',')))
                  for pair in line.find('./{*}Baseline').attrib['points'].split()]
        if not points or not all(0 <= x < size[0] and 0 <= y < size[1] for x, y in points):
            raise ValueError(f'{path.name}: line baseline outside the source scan')
        heights.append(sum(y for _, y in points) / len(points))
        lines.append(' '.join(value.split()))
    truth = unicodedata.normalize('NFC', '\n'.join(lines))
    if len(lines) < 15 or len(truth) < 600 or heights != sorted(heights):
        return None
    return size, truth, len(lines)


def freeze(source, stage):
    with (source / 'list-images.tsv').open(encoding='utf-8', newline='') as data:
        records = {int(row['FileName'].split('_')[-1]): row for row in csv.DictReader(data, delimiter='\t')
                   if row['Dataset'] == 'RASAM1' and row['Manuscript'] == 'MS.ARA.609'}
    directory = source / 'page' / 'rasam1'
    annotations = {int(path.stem.split('_')[-1]): path for path in directory.glob('BULAC_MS_ARA_609_*.xml')}
    if len(records) != 101 or records.keys() != annotations.keys():
        raise ValueError('Expected the same 101 folio sides in the pinned scan index and PAGE XML')
    eligible = [(n, item) for n, path in sorted(annotations.items()) if (item := reference(path)) is not None]
    if len(eligible) < PAGE_COUNT:
        raise ValueError('Fewer than 40 complete main-text sides')
    canvases = json.loads(fetch(MANIFEST))['sequences'][0]['canvases']
    canvases = {int(canvas['label'].removesuffix('.jpg').split('_')[-1]): canvas
                for canvas in canvases if canvas['label'].startswith('BULAC_MS_ARA_609_')
                and canvas['label'].removesuffix('.jpg').split('_')[-1].isdigit()}
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)

    def save(entry):
        number, (original_size, truth, line_count) = entry
        xml = annotations[number]
        row = records[number]
        if original_size != (int(row['Width (px)']), int(row['Height (px)'])):
            raise ValueError(f'{xml.name}: PAGE XML and scan index dimensions differ')
        canvas = canvases[number]
        resource = canvas['images'][0]['resource']['service']['@id']
        if resource.rsplit('/', 1)[-1] != row['IIIF image ID']:
            raise ValueError(f'{xml.name}: IIIF canvas and pinned scan index disagree')
        image_url = f'{resource}/full/1800,/0/default.jpg'
        raw = fetch(image_url)
        with Image.open(BytesIO(raw)) as scan:
            width, height = scan.size
            if (scan.format != 'JPEG' or width != 1800
                    or abs(width / height - original_size[0] / original_size[1]) > 0.015):
                raise ValueError(f'{xml.name}: IIIF JPEG geometry disagrees with PAGE XML')
            scan.load()
        page_id = f'p{number:04d}'
        stem = pages / f'{SOURCE}__{page_id}'
        stem.with_suffix('.jpg').write_bytes(raw)
        truth_bytes = (truth + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth_bytes)
        return dict(
            stratum='N40', source=SOURCE, page_id=page_id, source_page=number,
            collection='Šarḥ al-Durra al-bayḍāʾ (BULAC MS.ARA.609)',
            language='Arabic', script='Arab', era='18th century (1734)',
            kind='Handwritten treatise', item_url=ITEM, image_url=image_url, iiif_canvas=canvas['@id'],
            reference_url=f'{REPOSITORY}/page/rasam1', source_revision=REVISION,
            source_pagexml=xml.name, source_pagexml_sha256=sha256(xml.read_bytes()).hexdigest(),
            licence='BULAC catalogue: public domain; RASAM PAGE XML: Apache License 2.0.',
            convention=CONVENTION, contamination='Public RASAM 1 references; see the N40 pinned CHURRO-DS audit.',
            publish_image=False, licence_permits_images=True, width=width, height=height,
            truth_lines=line_count, image_sha256=sha256(raw).hexdigest(),
            truth_sha256=sha256(truth_bytes).hexdigest(), truth_chars=len(truth),
        )

    draw = [eligible[(2 * i + 1) * len(eligible) // (2 * PAGE_COUNT)] for i in range(PAGE_COUNT)]
    with ThreadPoolExecutor(max_workers=6) as pool:
        rows = list(pool.map(save, draw))
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')
    print(f'{len(rows)} full-page scans frozen from {len(eligible)} eligible RASAM references.')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='Extracted pinned RASAM GitHub archive')
    parser.add_argument('stage', type=Path, help='Scratch destination for matched images and text')
    options = parser.parse_args()
    freeze(options.source, options.stage)
