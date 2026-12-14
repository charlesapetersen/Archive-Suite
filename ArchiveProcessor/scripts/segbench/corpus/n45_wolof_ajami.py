"""Freeze forty pages of Serigne Mor Kayre's manuscript from its manual ALTO."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import shutil
import unicodedata
from xml.etree import ElementTree

from PIL import Image


RECORD = 'https://zenodo.org/records/20392539'
ITEM = 'https://searcharchives.bl.uk/catalog/040-002501009'
SOURCE = 'ajami-htr-serigne-mor-kayre'
PREFIX = 'eap334_w0025_full.pdf_page_'
MEMBER_DIR = 'Wolof/Yeneen mbindum Serigne Mor Kayre/manual'
ARCHIVE_MD5 = '94bead235f1ebf305699e89e7c7b1697'
CONVENTION = (
    'Full manuscript page. Read the annotated column in manual ALTO line order, '
    'retaining Wolof Ajami letters, vocalization, numerals, and Arabic phrases. '
    'Skip blank annotations and keep the text in Arabic script.'
)


def read_alto(path):
    alto = ElementTree.parse(path)
    page = alto.find('./{*}Layout/{*}Page')
    filename = alto.findtext('.//{*}sourceImageInformation/{*}fileName')
    if filename != path.with_suffix('.png').name:
        raise ValueError(f'{path.name}: ALTO does not name its paired scan')
    blocks = page.findall('.//{*}TextBlock')
    if len(blocks) != 1:
        return None
    lines = []
    for line in blocks[0].findall('./{*}TextLine'):
        words = (node.attrib['CONTENT'] for node in line.findall('./{*}String'))
        text = ' '.join(' '.join(words).split())
        if text:
            lines.append((int(line.attrib['VPOS']), text))
    if len(lines) < 10 or lines != sorted(lines, key=lambda line: line[0]):
        return None
    text = unicodedata.normalize('NFC', '\n'.join(text for _, text in lines))
    if len(text) < 400:
        return None
    return (int(page.attrib['WIDTH']), int(page.attrib['HEIGHT'])), text, len(lines)


def freeze(source, stage):
    paths = sorted(source.glob(f'{PREFIX}*.xml'), key=lambda path: int(path.stem.removeprefix(PREFIX)))
    if len(paths) != 76:
        raise ValueError('Expected the 76 ALTO records in the deposited manual directory')
    eligible = [(path, result) for path in paths if (result := read_alto(path)) is not None]
    count = 40
    if len(eligible) < count:
        raise ValueError('Fewer than forty full one-column manuscript pages have usable truth')
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for index in range(count):
        alto, (size, text, line_count) = eligible[(2 * index + 1) * len(eligible) // (2 * count)]
        number = int(alto.stem.removeprefix(PREFIX))
        original = alto.with_suffix('.png')
        raw = original.read_bytes()
        with Image.open(original) as scan:
            if scan.size != size or scan.format != 'PNG':
                raise ValueError(f'{original.name}: image format or dimensions differ from ALTO')
            scan.verify()
        page_id = f'p{number:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        shutil.copyfile(original, stem.with_suffix('.png'))
        truth = (text + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='N45', source=SOURCE, page_id=page_id, source_page=number,
            collection='Yeneen mbindum Serigne Mor Kayre (EAP334/14/1)',
            language='Wolof', script='Arab', era='Early 20th century (1903–1907 texts)',
            kind='Handwritten Ajami poetry', item_url=ITEM, reference_url=f'{RECORD}#description',
            source_archive='Wolof.zip', source_archive_md5=ARCHIVE_MD5,
            source_image_member=f'{MEMBER_DIR}/{original.name}', source_alto_member=f'{MEMBER_DIR}/{alto.name}',
            source_alto_sha256=sha256(alto.read_bytes()).hexdigest(),
            licence='Yousuf et al., Ajami Handwritten Text Recognition Dataset v2, CC BY 4.0; '
                    'source facsimile credited to the British Library EAP and the Kayre family.',
            convention=CONVENTION, contamination='Public HTR dataset; see the N45 CHURRO-DS audit.',
            publish_image=False, licence_permits_images=True, width=size[0], height=size[1],
            truth_lines=line_count, image_sha256=sha256(raw).hexdigest(),
            truth_sha256=sha256(truth).hexdigest(), truth_chars=len(text),
        ))
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')
    print(f'{len(rows)} full pages frozen from {len(eligible)} eligible manual ALTO references.')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='Extracted manual directory with original PNG and ALTO files.')
    parser.add_argument('stage', type=Path, help='Output directory for the frozen pairs.')
    args = parser.parse_args()
    freeze(args.source, args.stage)
