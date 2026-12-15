"""Stage historical Touba Ajami scans and their reviewed diplomatic ALTO transcriptions."""
from argparse import ArgumentParser
from pathlib import Path
import unicodedata
from xml.etree import ElementTree

from PIL import Image

import common as C


RECORD = 'https://zenodo.org/records/20392539'
CATALOGUE = 'https://sites.bu.edu/nehajami/the-four-languages/wolof/wolof-manuscripts/'
ARCHIVE_MD5 = '94bead235f1ebf305699e89e7c7b1697'
WORKS = (
    ('Poem of the Mosque of Touba (Wolofalu Jumaa ji)', 'wolofalu-jumaa-ji',
     '1932–1963 (composition)', 'Handwritten historical poetry',
     'https://searcharchives.bl.uk/catalog/040-002500976', 19),
    ('A Murid Expression of Gratitude (Càntug Murid)', 'cantug-murid',
     '1980s', 'Handwritten historical poetry', 'https://searcharchives.bl.uk/catalog/040-002500992', 17),
    ('Speech by Shaykh Abdul Ahad Mbakke 1 Tabaski 1972', 'speech-1-tabaski-1972',
     '1972 (speech)', 'Printed speech', None, 3),
    ('Speech by Shaykh Abdul Ahad Mbakke 2', 'speech-2-korite-1971-1972',
     '1971 or 1972 (speech)', 'Printed speech', None, 9),
    ('Water Tower Inaugural Speech (Ubbiteg Fooraas bi)', 'ubbiteg-fooraas-bi',
     '1972 (speech)', 'Printed speech', None, 10),
)
CONVENTION = (
    'Transcribe the body in Wolof Ajami, preserving letters, vowel marks, Arabic phrases and body numerals. '
    'Read verse lines across the central gap, right half before left half. Include body headings. '
    'Omit standalone folios and marginal notes.'
)
# These pages devote substantial space to quotations of scripture in Arabic.
SCRIPTURE_HEAVY = {'speech-1-tabaski-1972': {3}, 'speech-2-korite-1971-1972': {3, 6, 7}}


def body(xml):
    alto = ElementTree.parse(xml)
    page = alto.find('./{*}Layout/{*}Page')
    filename = alto.findtext('.//{*}sourceImageInformation/{*}fileName')
    if page is None or filename != xml.with_suffix('.png').name:
        raise ValueError(f'{xml.name}: invalid ALTO and scan pairing')
    lines = []
    for line in page.findall('.//{*}TextLine'):
        text = ' '.join(' '.join(node.attrib['CONTENT'] for node in line.findall('./{*}String')).split())
        if text and not text.isdecimal():
            polygon = line.find('./{*}Shape/{*}Polygon')
            bounds = polygon.get('POINTS').split() if polygon is not None else []
            coords = list(zip(map(int, bounds[::2]), map(int, bounds[1::2]), strict=True))
            if not coords:
                raise ValueError(f'{xml.name}: body line has no polygon')
            lines.append((text, coords))
    if len(lines) < 7:
        return None
    text = unicodedata.normalize('NFC', '\n'.join(line for line, _ in lines))
    if len(text) < 300:
        return None
    size = (int(page.get('WIDTH')), int(page.get('HEIGHT')))
    if any(not (0 <= x <= size[0] and 0 <= y <= size[1]) for _, points in lines for x, y in points):
        raise ValueError(f'{xml.name}: body line outside the scan')
    return size, text, len(lines)


def stage(extracted, output):
    eligible = []
    for title, slug, date, kind, work_url, expected_pages in WORKS:
        folder = extracted / 'Wolof' / title / 'manual'
        refs = sorted(folder.glob('*_page_*.xml'), key=lambda p: int(p.stem.rsplit('_', 1)[1]))
        if len(refs) != expected_pages:
            raise ValueError(f'{title}: expected {expected_pages} manual references, found {len(refs)}')
        for xml in refs:
            number = int(xml.stem.rsplit('_', 1)[1])
            if number in SCRIPTURE_HEAVY.get(slug, ()):
                continue
            if reference := body(xml):
                eligible.append((title, slug, date, kind, work_url, xml, reference))
    if len(eligible) < 40:
        raise ValueError(f'Expected at least forty usable full-page references, found {len(eligible)}')
    selected = [eligible[(2 * i + 1) * len(eligible) // 80] for i in range(40)]
    pages = output / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for title, slug, date, kind, work_url, xml, (size, text, line_count) in selected:
        source = f'touba-{slug}'
        number = int(xml.stem.rsplit('_', 1)[1])
        page_id = f'p{number:03}'
        scan = xml.with_suffix('.png')
        stem = pages / f'{source}__{page_id}'
        jpeg = stem.with_suffix('.jpg')
        truth = stem.with_suffix('.txt')
        with Image.open(scan) as original:
            if original.size != size or original.format != 'PNG':
                raise ValueError(f'{scan.name}: dimensions differ from ALTO')
            image = original.convert('RGB')
            image.thumbnail((2600, 2600), Image.Resampling.LANCZOS)
            image.save(jpeg, quality=95, subsampling=0, optimize=True)
            width, height = image.size
        truth.write_text(text + '\n', encoding='utf-8')
        item_url = f'{CATALOGUE}{slug}/'
        rows.append(dict(
            stratum='N48', source=source, page_id=page_id, source_page=number, collection=title,
            item_url=item_url, work_url=work_url or item_url, reference_url=RECORD,
            source_archive='Wolof.zip', source_archive_md5=ARCHIVE_MD5,
            source_image_member=scan.relative_to(extracted).as_posix(),
            source_alto_member=xml.relative_to(extracted).as_posix(),
            source_image_sha256=C.sha256(scan), source_alto_sha256=C.sha256(xml),
            language='Wolof', script='Arab', era='20th century', date=date, kind=kind,
            licence='Reviewed ALTO from Yousuf et al., Ajami HTR v2 (CC BY 4.0). '
                    'Boston University NEH Ajami source scans (CC BY-NC 4.0), used for research.',
            licence_permits_images=False, publish_image=False, over_cap=False,
            convention=CONVENTION, contamination='See the N48 pre-freeze audit.',
            image_sha256=C.sha256(jpeg), truth_sha256=C.sha256(truth), truth_chars=len(text),
            width=width, height=height, truth_lines=line_count,
        ))
    C.write_jsonl(output / 'source-pairs.jsonl', rows)
    print(f'Staged {len(rows)} pages from {len(eligible)} eligible references.')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('extracted', type=Path, help='Archive root containing Wolof/*/manual folders.')
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
