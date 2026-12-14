"""Rebuild L15 from the Ål parish JPEG and PAGE XML records of DiEm HTR."""
import argparse
from pathlib import Path
import re
import shutil
import unicodedata
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus


REVISION = '6984292ba5992f039ea8a90b3f0fce709ad63093'
DATASET = 'https://huggingface.co/datasets/RA-Data-Science/DiEm_HTR'
REGISTER = '0834247701'
SOURCE = 'diem-aal'
SEQUENCES = range(5, 45)
CONVENTION = (
    'Danish National Archives volunteer transcription in PAGE region and line order. '
    'Keep spellings, abbreviations, unclear marks (##) and line-break signs (¬ and =). '
    'Omit empty annotations and formatting tags.'
)


def line_order(line):
    order = re.search(r'readingOrder \{index:(\d+);\}', line.get('custom', ''))
    if order is None:
        raise ValueError(f'Missing reading order for line {line.get("id")}')
    return int(order[1])


def reference(page):
    regions = {region.get('id'): region for region in page.findall('./{*}TextRegion')}
    order = sorted(page.findall('./{*}ReadingOrder/{*}OrderedGroup/{*}RegionRefIndexed'),
                   key=lambda region: int(region.get('index')))
    region_ids = [region.get('regionRef') for region in order]
    if len(region_ids) != len(regions) or set(region_ids) != regions.keys():
        raise ValueError('PAGE reading order does not cover every text region once')
    lines = []
    for region_id in region_ids:
        ordered = sorted(regions[region_id].findall('./{*}TextLine'), key=line_order)
        if len({line_order(line) for line in ordered}) != len(ordered):
            raise ValueError(f'Duplicate line position in region {region_id}')
        for line in ordered:
            text = ' '.join((line.findtext('./{*}TextEquiv/{*}Unicode') or '').split())
            if text:
                lines.append(text)
    return unicodedata.normalize('NFC', '\n'.join(lines)) + '\n'


def stage(source, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for sequence in SEQUENCES:
        original = source / f'{sequence:03}.jpg'
        xml = original.with_suffix('.xml')
        page = ET.parse(xml).find('./{*}Page')
        filename = page.get('imageFilename')
        if not filename.startswith(f'{REGISTER}-'):
            raise ValueError(f'Sequence {sequence}: unexpected register for {filename}')
        page_id = f'aal-{sequence:03}'
        stem = output / f'{SOURCE}__{page_id}'
        image, truth = stem.with_suffix('.jpg'), stem.with_suffix('.txt')
        text = reference(page)
        with Image.open(original) as scan:
            width, height = scan.size
            if scan.format != 'JPEG' or scan.size != (int(page.get('imageWidth')), int(page.get('imageHeight'))):
                raise ValueError(f'Sequence {sequence}: JPEG and PAGE XML dimensions differ')
            scan.verify()
        if len(text) < 500:
            raise ValueError(f'Sequence {sequence}: unexpectedly short transcription')
        shutil.copyfile(original, image)
        truth.write_text(text, encoding='utf-8')
        rows.append(dict(
            source=SOURCE, page_id=page_id, stratum='L15', collection='Ål parish register, Danish National Archives',
            item_url=f'{DATASET}/tree/{REVISION}', reference_url=f'{DATASET}/blob/{REVISION}/README.md',
            date='1692–1720', era='1692–1720', language='Danish', script='Latn',
            kind='Handwritten parish register', source_document=REGISTER, source_page=sequence,
            source_image_filename=filename, source_page_xml_sha256=corpus.sha256(xml),
            licence='CC BY 4.0, Danish National Archives (Rigsarkivet), DiEm HTR scans and transcriptions.',
            licence_permits_images=True, publish_image=False, over_cap=False, convention=CONVENTION,
            contamination='DiEm HTR training data. See the L15 freeze audit for the distinct CHURRO-DS release.',
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            truth_chars=len(text.strip()), width=width, height=height,
        ))
    corpus.write_jsonl(output / 'source-pairs.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
