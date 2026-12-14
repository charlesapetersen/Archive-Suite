#!/usr/bin/env python3
"""Restore E1 page assets from the Bodleian's published JPEG and TEI ZIP downloads."""

import argparse
import re
import xml.etree.ElementTree as ET
from pathlib import Path
from zipfile import ZipFile

import common as C

PROJECT = 'https://firstfolio.bodleian.ox.ac.uk'
REVISION = 'c6bb37ad87609ebf303043e342f99f3f1fb4f01b'
SOURCE = 'bodleian-first-folio'
TEI = '{http://www.tei-c.org/ns/1.0}'
DRAWS = {
    'ham': ('Hamlet', (766, 768, 769, 771, 772, 774, 776, 777, 779, 783, 786, 788, 790, 791)),
    'mac': ('Macbeth', (744, 745, 746, 748, 749, 750, 751, 753, 754, 755, 758, 760)),
    'mnd': ("A Midsummer Night's Dream", tuple(range(165, 179))),
}
ARCHIVE_HASHES = {
    'folio.zip': '05ab926f7b47af4f3761b76c9ec5150decb10acf9cebbbd641f2e5aafa60ab73',
    'F-ham.zip': '2a1ad6fdb4403cafcb73f9e45d311cb871d4e0d807c4cd68241d53b7862a5496',
    'F-mac.zip': '32fb80c11f6d01894b7697be54eaf7decf38f7418ceded28163089ab4bda3b8f',
    'F-mnd.zip': '5e41be45c7a72e5745147a9e199d56398dfa067bf20a0227d6a596c2ae7294e1',
}
BLOCKS = {'fw', 'head', 'l', 'p', 'speaker', 'stage', 'trailer'}
PRINTED_PAGE_NUMBERS = {'axc0173-0.jpg': '151'}  # The scan repeats 151; the TEI uses the expected 153.
LICENCE = ('Images and TEI from Bodleian Libraries, University of Oxford, digital facsimile of the '
           'Bodleian First Folio, Arch. G c.7 (1623), CC BY 3.0 Unported')
CONVENTION = ('Printed text in column order, including page number, heads, catchwords and signatures. '
              'Bodleian diplomatic spelling with long s transcribed as s. Exclude handwriting and editorial insertions.')
CONTAMINATION = ('No page match in CHURRO-DS English-primary text across train/dev/test or in 60 dev/test '
                 'English-print images. See E1 freeze audit for source checks and training-image limits.')


def diplomatic_pages(xml):
    body = ET.fromstring(xml).find(f'.//{TEI}body')
    if body is None:
        raise ValueError('TEI has no body')
    pages = {}
    gaps = set()
    image = None
    parts = None

    def append(text):
        if parts is not None and text:
            parts.append(text)

    def walk(node):
        nonlocal image, parts
        tag = node.tag.removeprefix(TEI)
        if tag == 'pb':
            image = node.get('facs').removeprefix('FFimg:')
            if image in pages:
                raise ValueError(f'duplicate page break for {image}')
            parts = pages[image] = [PRINTED_PAGE_NUMBERS.get(image, node.get('n')), '\n']
            return
        if tag == 'gap':
            gaps.add(image)
            return
        if tag == 'note' or (tag == 'head' and node.get('type') == 'supplied'):
            return
        if tag == 'add' and node.get('type') == 'annotation':
            return
        if tag in {'lb', 'cb'}:
            append('\n')
            return
        if tag == 'choice':
            original = node.find(f'{TEI}orig')
            if original is None:
                original = node.find(f'{TEI}abbr')
            if original is None:
                raise ValueError('TEI choice without original print reading')
            walk(original)
            return
        if tag in BLOCKS:
            append('\n')
        append(re.sub(r'\s+', ' ', node.text) if node.text else None)
        for child in node:
            walk(child)
            append(re.sub(r'\s+', ' ', child.tail) if child.tail else None)
        if tag in BLOCKS:
            append('\n')

    walk(body)
    return {
        image: '\n'.join(' '.join(line.split()) for line in ''.join(parts).splitlines() if line.strip()) + '\n'
        for image, parts in pages.items() if image not in gaps
    }


def restore(inputs, output):
    for archive, expected in ARCHIVE_HASHES.items():
        if C.sha256(inputs / archive) != expected:
            raise ValueError(f'{archive}: source ZIP SHA-256 differs')
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    with ZipFile(inputs / 'folio.zip') as edition:
        for play, (title, numbers) in DRAWS.items():
            xml_path = f'BodleianFirstFolio-{REVISION}/texts/F-{play}.xml'
            pages = diplomatic_pages(edition.read(xml_path))
            with ZipFile(inputs / f'F-{play}.zip') as images:
                for number in numbers:
                    page_id = f'axc{number:04d}-0'
                    image_name = f'{page_id}.jpg'
                    image = output / image_name
                    truth = output / f'{page_id}.txt'
                    if image_name not in pages:
                        raise ValueError(f'{image_name}: missing or incomplete TEI reference')
                    image.write_bytes(images.read(image_name))
                    truth.write_text(pages[image_name], encoding='utf-8')
                    rows.append(dict(
                        source=SOURCE, stratum='E1', page_id=page_id,
                        collection=f'Bodleian First Folio, Arch. G c.7 · {title}',
                        item_url=f'{PROJECT}/text/{number}', language='English', script='Latn',
                        era='Early Modern (1623)', kind='Letterpress print (long s)', licence=LICENCE,
                        convention=CONVENTION, contamination=CONTAMINATION, publish_image=True,
                        over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
                    ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='directory containing folio.zip and three F-*.zip files')
    parser.add_argument('output', type=Path, help='directory outside Git for reconstructed page assets')
    args = parser.parse_args()
    restore(args.inputs, args.output)
