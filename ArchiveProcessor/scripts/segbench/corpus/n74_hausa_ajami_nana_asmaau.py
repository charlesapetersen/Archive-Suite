"""Freeze 21 Hausa Ajami poetry pages of Nana Asmāʾu from manual ALTO XML."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import re
import shutil
import unicodedata
from xml.etree import ElementTree

from PIL import Image


RECORD = 'https://zenodo.org/records/20392539'
SOURCE = 'ajami-htr-nana-asmaau'
ARCHIVE_MD5 = '16a4453e6a8192c88b6a071bcb79e2d9'
CONVENTION = (
    'Full manuscript page. Read the annotated text block in manual ALTO line order '
    '(top to bottom), retaining Hausa Ajami letters and extended Arabic Unicode '
    'characters (e.g. U+0872, U+08BD), vocalization, catchwords, and page numerals. '
    'Skip blank annotations and keep the text in Arabic script (NFC normalized).'
)

WORKS = (
    (
        'godaben',
        'Nana_Asmāʾu_The_Authentic_Path_Nana_Asmāʾu_Godaben_Gaskiya.pdf_page_',
        'Hausa/Nana Asmāʾu The Authentic Path (Nana Asmāʾu Godaben Gaskiya)/manual',
        'Godaben Gaskiya (The Authentic Path, composed c. 1842)',
        '19th century (composed c. 1842; undated Sokoto offset manuscript edition)',
        'https://open.bu.edu/',
        10,
        frozenset({1}),  # cover/title page (153 chars, decorative border)
    ),
    (
        'tabbat',
        'Nana_Asmāʾu_The_Absolute_Truth_1_Nana_Asmāʾu_Tabbat_Haqiqan_1.pdf_page_',
        'Hausa/Nana Asmāʾu The Absolute Truth 1 (Nana Asmāʾu Tabbat Haqiqan 1)/manual',
        'Tabbat Haqiqan 1 (The Absolute Truth 1, 19th c. Sokoto Caliphate)',
        '19th century (composed; undated Sokoto offset manuscript edition)',
        'https://open.bu.edu/',
        10,
        frozenset(),
    ),
    (
        'waazi',
        'Nana_Asmāʾu_Admonition_Nana_Asmāʾu_Waazi.pdf_page_',
        'Hausa/Nana Asmāʾu Admonition (Nana Asmāʾu Wa’azi)/manual',
        'Wa’azi (Admonition, 19th c. Sokoto Caliphate)',
        '19th century (composed; undated Sokoto offset manuscript edition)',
        'https://open.bu.edu/',
        2,
        frozenset(),
    ),
)


def read_alto(path: Path):
    alto = ElementTree.parse(path)
    page = alto.find('./{*}Layout/{*}Page')
    filename = alto.findtext('.//{*}sourceImageInformation/{*}fileName')
    png_name = path.with_suffix('.png').name
    if filename and Path(filename).name != png_name:
        raise ValueError(f'{path.name}: ALTO names {filename!r}, expected {png_name!r}')
    blocks = page.findall('.//{*}TextBlock')
    if not blocks:
        raise ValueError(f'{path.name}: no TextBlock found')
    lines = []
    for block in blocks:
        for line in block.findall('./{*}TextLine'):
            words = (node.attrib['CONTENT'] for node in line.findall('./{*}String'))
            text = ' '.join(' '.join(words).split())
            if text:
                lines.append((int(line.attrib['VPOS']), text))
    if len(lines) < 5:
        raise ValueError(f'{path.name}: only {len(lines)} non-empty lines')
    if len(blocks) == 1 and lines != sorted(lines, key=lambda item: item[0]):
        lines.sort(key=lambda item: item[0])
    text = unicodedata.normalize('NFC', '\n'.join(t for _, t in lines))
    if len(text) < 200:
        raise ValueError(f'{path.name}: too short ({len(text)} chars)')
    return (int(page.attrib['WIDTH']), int(page.attrib['HEIGHT'])), text, len(lines)


def freeze(source: Path, stage: Path):
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for slug, prefix, member_dir, work_title, era, item_url, expected_count, excluded in WORKS:
        pattern = re.compile(re.escape(prefix) + r'(\d+)\.xml$')
        matched = []
        for p in source.iterdir():
            m = pattern.match(p.name)
            if m:
                matched.append((int(m.group(1)), p))
        matched.sort(key=lambda x: x[0])
        if len(matched) != expected_count:
            raise ValueError(f'{slug}: expected {expected_count} XMLs, found {len(matched)}')
        for number, alto in matched:
            if number in excluded:
                continue
            size, text, line_count = read_alto(alto)
            original = alto.with_suffix('.png')
            if not original.exists():
                raise FileNotFoundError(f'Missing image {original}')
            raw = original.read_bytes()
            with Image.open(original) as scan:
                if scan.size != size or scan.format != 'PNG':
                    raise ValueError(f'{original.name}: format={scan.format} size={scan.size}, ALTO={size}')
                scan.verify()
            page_id = f'{slug}_p{number:02d}'
            stem = pages / f'{SOURCE}__{page_id}'
            shutil.copyfile(original, stem.with_suffix('.png'))
            truth = (text + '\n').encode('utf-8')
            stem.with_suffix('.txt').write_bytes(truth)
            rows.append(dict(
                stratum='N74',
                source=SOURCE,
                page_id=page_id,
                source_page=number,
                collection=f'Nana Asmāʾu — {work_title}',
                language='Hausa',
                script='Arab',
                era=era,
                document_date='19th c. (undated Sokoto History Bureau offset edition, P.M.B. 2180)',
                document_type='Handwritten/offset Ajami poetry',
                kind='Handwritten/offset Ajami poetry',
                publication_city='Sokoto',
                publication_country='Nigeria',
                item_url=item_url,
                reference_url=f'{RECORD}#description',
                source_archive='Hausa.zip',
                source_archive_md5=ARCHIVE_MD5,
                source_image_member=f'{member_dir}/{original.name}',
                source_alto_member=f'{member_dir}/{alto.name}',
                source_alto_sha256=sha256(alto.read_bytes()).hexdigest(),
                licence='Yousuf et al., Ajami Handwritten Text Recognition Dataset v2, CC BY 4.0; '
                        'source manuscript facsimile via Boston University African Ajami Library / Arewa House.',
                convention=CONVENTION,
                contamination='Public HTR dataset (Ajami HTR v2, Zenodo 20392539); '
                              'exclude Hausa/Ajami HTR models trained on Zenodo 20392539 or 15691686. '
                              'See the N74 CHURRO-DS audit.',
                publish_image=False,
                licence_permits_images=True,
                track='breadth',
                width=size[0],
                height=size[1],
                truth_lines=line_count,
                image_sha256=sha256(raw).hexdigest(),
                truth_sha256=sha256(truth).hexdigest(),
                truth_chars=len(text),
            ))
    (stage / 'source-pairs.jsonl').write_text(
        ''.join(json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows),
        encoding='utf-8',
    )
    print(f'{len(rows)} pages frozen ({sum(r["truth_lines"] for r in rows)} lines, '
          f'{sum(r["truth_chars"] for r in rows)} chars).')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='Directory containing extracted Nana Asmāʾu PNG and ALTO XML files.')
    parser.add_argument('stage', type=Path, help='Output directory for the frozen pairs.')
    args = parser.parse_args()
    freeze(args.source, args.stage)
