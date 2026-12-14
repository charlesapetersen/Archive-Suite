#!/usr/bin/env python3
"""Reconstruct the frozen N36 Gothic draw from the published edition and 1927 plates."""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
import json
from pathlib import Path
import re
import subprocess
import unicodedata
from zipfile import ZipFile
from xml.etree import ElementTree as ET

from PIL import Image

FACSIMILE = 'https://www.modeemi.fi/~david/Codex_Argenteus/'
REFERENCE = ('https://risorse-esterne.edizionicafoscari.it/evt/Gothic-Bible/'
             'Codex%20Argenteus%20%2B%20Speyer/tei.zip')
REFERENCE_SHA256 = '21606467b8e33edb0c3c69d4932923394a5633f2184d657adb65a39a81f97f95'
CATALOGUE = 'https://www.uu.se/en/library/visit-and-contact/exhibitions/codex-argenteus/printed-editions-of-codex-argenteus'
TEI = '{http://www.tei-c.org/ns/1.0}'
XML_ID = '{http://www.w3.org/XML/1998/namespace}id'
GOSPELS = {'Mt': 'Matthew', 'Gv': 'John', 'Lc': 'Luke', 'Mc': 'Mark'}
GOTHIC_LATIN = 'abgdeqzhþiklmnjuprstwfxƕo'
GOTHIC = ''.join(chr(n) for n in range(0x10330, 0x1034A) if n != 0x10341)
TO_GOTHIC = str.maketrans(GOTHIC_LATIN, GOTHIC)
PLATE_LINK = re.compile(r'href="\./(jpg_files/\d{3}[a-z]+\d+f\.html)"[^>]*>\s*'
                        r'(\d+)\s+[^<]*?Ms\.\s*(\d+)\s*([rv])\.', re.IGNORECASE)
SKIP = {'del', 'gap', 'supplied', 'note', 'label', 'expan', 'fw', 'table'}
PREFIX = 'codex-argenteus'


def digest(data):
    return hashlib.sha256(data).hexdigest()


def download(url, path):
    if not path.is_file():
        pending = path.with_suffix('.part')
        subprocess.run(['curl', '-fsSL', '--retry', '2', '--max-time', '45', '-o', str(pending), url], check=True)
        pending.replace(path)
    return path.read_bytes()


def glyph_text(element, glyphs):
    """Keep the manuscript reading and drop cross-line echoes and supplied text."""
    tag = element.tag.removeprefix(TEI)
    if tag in SKIP or element.get('type') == 'corresp-text':
        return ''
    if tag == 'g':
        return glyphs.get(element.get('ref').removeprefix('#'), '\ufffd')
    if tag == 'choice':
        for name in ('abbr', 'sic'):
            original = element.find(TEI + name)
            if original is not None:
                return glyph_text(original, glyphs)
        raise ValueError(f'Unknown diplomatic choice: {element.get(XML_ID)}')
    return (element.text or '') + ''.join(glyph_text(child, glyphs) + (child.tail or '') for child in element)


def manuscript_tokens(node):
    tag = node.tag.removeprefix(TEI)
    if tag in {'pb', 'lb', 'w', 'pc'}:
        yield node
    elif tag not in SKIP:
        for child in node:
            yield from manuscript_tokens(child)


def pages_for_gospel(document, glyphs):
    surfaces = {e.get(XML_ID): e.find(TEI + 'graphic').get('url')
                for e in document.iter(TEI + 'surface')}
    page = None
    for node in manuscript_tokens(document.find(f'.//{TEI}body')):
        tag = node.tag.removeprefix(TEI)
        if tag == 'pb':
            if page is not None:
                yield page
            folio = node.get('n')
            image = surfaces[node.get('facs').removeprefix('#')]
            page = {'folio': folio, 'facs': image, 'line_count': 0, 'tokens': [], 'tail_segment': None}
        elif tag == 'lb':
            page['line_count'] += 1
        else:
            raw = glyph_text(node, glyphs).strip().casefold()
            # The edition marks one gold initial with {g.i} and has a stray zero after jah.
            raw = raw.removeprefix('{g.i}')
            if raw == 'jah0':
                raw = 'jah'
            letters = ''.join(ch for ch in unicodedata.normalize('NFD', raw) if not unicodedata.combining(ch))
            if not letters:
                continue
            segment = node.find(TEI + 'seg')
            joins_previous = (segment is not None and 'corresp' in segment.attrib
                              and segment.get('corresp') == page['tail_segment'])
            if tag == 'pc' or joins_previous:
                if page['tokens']:
                    page['tokens'][-1] += letters
                else:
                    page['tokens'].append(letters)
            else:
                page['tokens'].append(letters)
            page['tail_segment'] = segment.get(XML_ID) if segment is not None else None
    yield page


def read_pairs(archive, contents):
    plates = {(number + side.lower()): (int(plate), link) for link, plate, number, side in PLATE_LINK.findall(contents)}
    if len(plates) < 300:
        raise ValueError(f'Expected the complete facsimile catalogue, found {len(plates)} labelled plates.')
    with ZipFile(io.BytesIO(archive)) as edition:
        header = ET.fromstring(edition.read('CArg_TEI.xml'))
        glyphs = {node.get(XML_ID): child.text for node in header.iter(TEI + 'char')
                  for child in node.findall(TEI + 'mapping') if child.get('type') == 'diplomatic'}
        for gospel, name in GOSPELS.items():
            document = ET.fromstring(edition.read(f'CArg_{gospel}_TEI.xml'))
            eligible = [page for page in pages_for_gospel(document, glyphs)
                        if page['folio'] in plates and page['line_count'] >= 15
                        and not any('\ufffd' in token for token in page['tokens'])]
            for k in range(10):
                page = eligible[k * (len(eligible) - 1) // 9]
                plate, link = plates[page['folio']]
                latin = ' '.join(page['tokens'])
                truth = latin.translate(TO_GOTHIC)
                if any(ch.isalpha() and ch not in GOTHIC for ch in truth):
                    raise ValueError(f'Unmapped letter on {page["folio"]}.')
                yield page, name, plate, link, truth, len(eligible)


def stage_pairs(stage, frozen=None):
    stage.mkdir(parents=True, exist_ok=True)
    archive = download(REFERENCE, stage / 'tei.zip')
    if digest(archive) != REFERENCE_SHA256:
        raise ValueError('The downloaded Archivum Gothicum edition differs from the frozen release.')
    contents = download(FACSIMILE + 'contents.html', stage / 'facsimile.html').decode('utf-8', errors='replace')
    pages = stage / 'pages'
    pages.mkdir(exist_ok=True)

    def materialize(pair):
        page, gospel, plate, link, truth, eligible = pair
        folio = page['folio']
        page_id = f'f{folio}'
        stem = pages / f'{PREFIX}__{page_id}'
        # The facsimile's linked JPEG has the same basename as its labelled plate page.
        image_url = FACSIMILE + link.removesuffix('.html') + '.jpg'
        image = download(image_url, stem.with_suffix('.jpg'))
        with Image.open(io.BytesIO(image)) as scan:
            scan.load()
            width, height = scan.size
            if scan.format != 'JPEG':
                raise ValueError(f'Expected JPEG for plate {plate}.')
        reference = (truth + '\n').encode()
        stem.with_suffix('.txt').write_bytes(reference)
        print(gospel, folio, plate, width, height, len(truth), eligible, flush=True)
        return {
            'catalogue_url': CATALOGUE, 'collection': 'Codex Argenteus (Uppsala, DG 1)',
            'contamination': 'Public manuscript and editions. See the N36 CHURRO-DS overlap audit.',
            'convention': 'One manuscript side per image; Gothic body text with editorial word spaces and written punctuation. Omit supralinear marks, supplied text, marginal labels and canon tables.',
            'era': 'Early 6th century', 'gospel': gospel, 'height': height, 'image_sha256': digest(image),
            'image_url': image_url, 'item_url': FACSIMILE + link, 'kind': 'Parchment manuscript', 'language': 'Gothic',
            'licence': 'Public-domain 1927 Uppsala facsimile, digitized by David Landau. Falluomini and Gottardi, Archivum Gothicum, CC BY 4.0 (published edition).',
            'licence_permits_images': True, 'page_id': page_id, 'publish_image': False,
            'reference_folio': folio, 'reference_graphic_id': page['facs'], 'reference_sha256': REFERENCE_SHA256,
            'reference_url': REFERENCE, 'script': 'Goth', 'source': PREFIX, 'source_page': plate,
            'stratum': 'N36', 'truth_chars': sum(not ch.isspace() for ch in truth),
            'truth_sha256': digest(reference), 'width': width,
        }

    with ThreadPoolExecutor(6) as pool:
        rows = list(pool.map(materialize, read_pairs(archive, contents)))
    if len(rows) != 40 or len({row['page_id'] for row in rows}) != 40:
        raise ValueError('Expected exactly forty distinct folio sides.')
    if frozen is not None:
        expected = [row for line in frozen.read_text().splitlines()
                    if (row := json.loads(line))['stratum'] == 'N36']
        if rows != expected:
            raise ValueError('Reconstructed N36 rows differ from the frozen manifest.')
    (stage / 'source-pairs.jsonl').write_text(''.join(json.dumps(r, sort_keys=True, ensure_ascii=False) + '\n' for r in rows))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', type=Path)
    parser.add_argument('--frozen', type=Path, help='Verify the reconstruction against the extension manifest.')
    args = parser.parse_args()
    stage_pairs(args.stage, args.frozen)
