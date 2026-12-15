"""Reconstruct the L19 Bambarre diary pages from Livingstone Online's published edition."""
from argparse import ArgumentParser
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import unicodedata
from xml.etree import ElementTree as ET

from PIL import Image

SOURCE = 'livingstone-bambarre-diary'
ITEM = 'https://livingstoneonline.org/in-his-own-words/catalogue?query=liv_000205'
EDITION = 'https://livingstoneonline.org/spectral-imaging/1870-edition-guide'
BASE = 'https://livingstoneonline.org/sites/default/files/shared/'
SCAN_ZIP = BASE + '1870-Field-Diary-flipbook-PDF.zip'
TEI_ZIP = BASE + 'Livingstone-Online-Complete-TEI-transcriptions.zip'
TEI = 'liv_000205_TEI.xml'
FIRST_PDF = 'liv_000205_0001-0036_flipbook'
SECOND_PDF = 'liv_000205_0037-liv_000207_0006_flipbook'
CONVENTION = (
    'Read the handwritten diary overtext and its Roman headings, not the underlying letterpress. '
    'Preserve manuscript spellings and abbreviations. Exclude editorial supplies, later hands, '
    'crossed-out text and repeated ink retracings. Mark gaps as [illegible].'
)
# Embedded JPEG order is the PDF's object order, which reverses XXII/XXIII and XXVIII/XXIX.
OBJECTS = {1: 5, 2: 11, 3: 10, 8: 29, 9: 28}
LATE_OBJECTS = (0, 2, 3, 6, 7, 10)


def references(xml):
    root = ET.fromstring(xml)
    pages = {}
    current = None

    def append(value):
        if value and current is not None:
            # XML indentation does not mark a manuscript line.
            pages[current]['parts'].append(re.sub(r'[\r\n\t]+', ' ', value))

    def visit(node):
        nonlocal current
        tag = node.tag.rsplit('}', 1)[-1]
        if tag == 'pb':
            current = node.attrib['facs']
            if current in pages:
                raise ValueError(f'Duplicate page {current}')
            pages[current] = dict(label=node.attrib['n'], parts=[], figures=0)
            return
        if tag in {'del', 'supplied', 'figDesc', 'desc', 'note', 'metamark'}:
            return
        if tag == 'add' and (node.get('hand') not in (None, '#DL')
                             or (node.get('place'), node.get('rend')) == ('over-text', 'red')):
            return
        if tag == 'figure':
            pages[current]['figures'] += 1
            return
        if tag == 'choice':
            visit(next(child for child in node
                       if child.tag.rsplit('}', 1)[-1] in {'abbr', 'orig', 'sic', 'unclear'}))
            return
        if tag == 'lb':
            pages[current]['parts'].append('\n')
        if tag in {'space', 'cb'}:
            append(' ')
        if tag == 'gap':
            append(' [illegible] ')
        append(node.text)
        for child in node:
            visit(child)
            append(child.tail)

    visit(root.find('.//{*}body'))
    for row in pages.values():
        lines = (' '.join(line.split()) for line in ''.join(row.pop('parts')).splitlines())
        row['truth'] = unicodedata.normalize('NFC', '\n'.join(line for line in lines if line) + '\n')
    return pages


def image_object(number):
    if number >= 37:
        return SECOND_PDF, LATE_OBJECTS[number - 37]
    # After the opening sheet, each PDF sheet contains two numbered manuscript pages.
    source_object = ((number - 2) // 2 + 1) * 6 + 4 + (number - 2) % 2
    return FIRST_PDF, OBJECTS.get(number, source_object)


def digest(value):
    return sha256(value).hexdigest()


def freeze(stage):
    xml = (stage / TEI).read_bytes()
    texts = references(xml)
    if list(texts) != [f'liv_000205_{number:04d}' for number in range(1, 43)]:
        raise ValueError('Unexpected pages in the published diary transcription.')
    pages = stage / 'pages'
    sources = stage / 'source'
    pages.mkdir(exist_ok=True)
    sources.mkdir(exist_ok=True)
    rows = []
    for number, (scan, reference) in enumerate(texts.items(), start=1):
        truth = reference['truth']
        if reference['figures'] or len(truth.strip()) < 500:
            continue
        pdf, image_number = image_object(number)
        raw = (stage / 'pdf-objects' / f'{pdf}-{image_number:03d}.jpg').read_bytes()
        (sources / f'{scan}.jpg').write_bytes(raw)
        with Image.open(BytesIO(raw)) as source:
            expected_size = (6340, 2090) if pdf == FIRST_PDF else (1500, 975)
            if source.format != 'JPEG' or source.size != expected_size:
                raise ValueError(f'Unexpected embedded JPEG geometry for {scan}.')
            crop = (0, 0, source.width // 2 if pdf == FIRST_PDF else source.width, source.height)
            page = source.crop(crop)
            page.thumbnail((1800, 1800), Image.Resampling.LANCZOS)
            output = BytesIO()
            page.save(output, format='JPEG', quality=92, subsampling=0)
        image = output.getvalue()
        stem = pages / f'{SOURCE}__{scan}'
        stem.with_suffix('.jpg').write_bytes(image)
        stem.with_suffix('.txt').write_bytes(truth.encode('utf-8'))
        rows.append(dict(
            stratum='L19', source=SOURCE, page_id=scan, label=reference['label'],
            collection='David Livingstone, 1870 Field Diary, NLS MS. 10703, fols. 3–23',
            language='English', script='Latn', era='19th century (1870)', kind='Handwritten field diary',
            item_url=ITEM, edition_url=EDITION, source_archive_url=SCAN_ZIP, source_pdf=f'{pdf}.pdf',
            source_image_index=image_number, scan_crop=list(crop), scan_sha256=digest(raw),
            reference_archive_url=TEI_ZIP, reference_file=TEI, reference_sha256=digest(xml),
            image_sha256=digest(image), truth_sha256=digest(truth.encode('utf-8')),
            width=page.width, height=page.height, truth_chars=len(truth.strip()),
            licence='Livingstone Online edition and flipbook downloads: CC BY-NC 3.0 Unported. '
                    'Credit Livingstone Spectral Imaging Project Team and National Library of Scotland.',
            convention=CONVENTION, contamination='See the L19 pinned CHURRO-DS overlap audit.',
            publish_image=False,
        ))
    if len(rows) != 40:
        raise ValueError(f'Expected 40 verified pages, got {len(rows)}.')
    return rows


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('stage', type=Path)
    parser.add_argument('--manifest', type=Path, help='Verify all reconstructed metadata against frozen rows.')
    args = parser.parse_args()
    rows = freeze(args.stage)
    if args.manifest:
        frozen = [row for line in args.manifest.read_text().splitlines()
                  if (row := json.loads(line))['stratum'] == 'L19']
        if rows != frozen:
            raise SystemExit('Reconstructed L19 rows differ from the frozen manifest.')
    else:
        print(''.join(json.dumps(row, ensure_ascii=False) + '\n' for row in rows), end='')
