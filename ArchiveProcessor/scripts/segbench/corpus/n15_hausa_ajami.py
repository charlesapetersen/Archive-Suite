"""Rebuild the N15 draw from the original Infiraji 4 PNGs and manual ALTO files."""
import argparse
from pathlib import Path
import shutil
import unicodedata
import xml.etree.ElementTree as ET

from PIL import Image

import common as corpus


RECORD = 'https://zenodo.org/records/20392539'
MEMBER_DIR = 'Hausa/Infiraji 4/manual'
SOURCE = 'ajami-htr-infiraji-4'
PAGES = tuple(n for n in range(3, 47) if n not in {5, 10, 27, 32})
CONVENTION = (
    'Manual ALTO line order, with empty annotations omitted and whitespace normalized. '
    'Keep Hausa Ajami letters, vowel marks, numerals and Arabic phrases. No transliteration.'
)


def stage(source, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for number in PAGES:
        original = source / f'Infiraji_4.pdf_page_{number}.png'
        xml = original.with_suffix('.xml')
        alto = ET.parse(xml)
        page = alto.find('./{*}Layout/{*}Page')
        if alto.findtext('.//{*}sourceImageInformation/{*}fileName') != original.name:
            raise ValueError(f'{xml.name}: scan filename differs')
        with Image.open(original) as scan:
            width, height = scan.size
            if scan.format != 'PNG' or scan.size != (int(page.get('WIDTH')), int(page.get('HEIGHT'))):
                raise ValueError(f'{original.name}: PNG and ALTO dimensions differ')
            scan.verify()

        lines, positions = [], []
        for line in page.findall('.//{*}TextLine'):
            words = (node.attrib['CONTENT'] for node in line.findall('./{*}String'))
            text = ' '.join(' '.join(words).split())
            if text:
                lines.append(text)
                positions.append(int(line.get('VPOS')))
        if len(lines) < 13 or positions != sorted(positions):
            raise ValueError(f'{xml.name}: expected body text in top-to-bottom order')

        page_id = f'infiraji-4-{number:03}'
        stem = output / f'{SOURCE}__{page_id}'
        image, truth = stem.with_suffix('.png'), stem.with_suffix('.txt')
        text = unicodedata.normalize('NFC', '\n'.join(lines))
        shutil.copyfile(original, image)
        truth.write_text(text + '\n', encoding='utf-8')
        rows.append(dict(
            source=SOURCE, page_id=page_id, stratum='N15',
            collection='Aliyu Namangi, Infiraji 4 (Ajami Handwritten Text Recognition Dataset)',
            item_url=RECORD, reference_url=f'{RECORD}#description',
            date='20th century (copy undated)', era='20th century', language='Hausa', script='Arab',
            kind='Handwritten Ajami poetry', source_document='Infiraji 4', source_page=number,
            source_archive='Hausa.zip', source_image_member=f'{MEMBER_DIR}/{original.name}',
            source_alto_member=f'{MEMBER_DIR}/{xml.name}', source_alto_sha256=corpus.sha256(xml),
            licence='CC BY 4.0, Oreen Yousuf et al., Ajami Handwritten Text Recognition Dataset v2, scans and annotations.',
            licence_permits_images=True, publish_image=False, over_cap=False, convention=CONVENTION,
            contamination='Public HTR dataset. See N15 freeze audit for CHURRO-DS checks.',
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            truth_chars=len(text), width=width, height=height,
        ))
    corpus.write_jsonl(output / 'source-pairs.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
