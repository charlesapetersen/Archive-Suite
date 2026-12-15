#!/usr/bin/env python3
"""Rebuild L18 newspaper crops from the Parliament scan and reviewed transcriptions."""
import argparse
from pathlib import Path
import subprocess
import tempfile
import unicodedata

from PIL import Image

import common as corpus


SOURCE = 'iwe-irohin-abeokuta'
ITEM = 'https://archive.parliament.gov.za/items/dd44173d-5544-4f3b-939f-c0727643963e'
EDITION = 'https://archive.parliament.gov.za/handle/123456789/4058'
SCAN = 'https://archive.parliament.gov.za/server/api/core/bitstreams/7222bccd-d000-446d-95b1-8a52ba276298/content'
SCAN_SHA256 = '05eab04b64b10d871f8639cb14f9cff573990a89fb1da65c57a1778c3031b835'
CONVENTION = (
    'Read the printed Yoruba excerpt from top to bottom. Preserve visible spelling, '
    'tone marks, underdots, punctuation and printed line-end hyphens. Preserve printed '
    'line breaks and include headings when present.'
)

# Page numbers are one-based PDF positions. Bounds are in the 1370-pixel render.
REGIONS = (
    (6, 'January', (109, 230, 589, 794)),
    (7, 'January', (72, 765, 542, 1180)),
    (8, 'January', (144, 100, 616, 584)),
    (15, 'January', (53, 758, 536, 1310)),
    (16, 'January', (71, 251, 554, 370)),
    (23, 'February', (87, 947, 582, 1317)),
    (25, 'February', (78, 654, 552, 1242)),
    (31, 'February', (64, 504, 538, 1054)),
)


def stage(scan, references, output):
    if corpus.sha256(scan) != SCAN_SHA256:
        raise ValueError('Expected the pinned Library of Parliament PDF.')
    pages = output / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    with tempfile.TemporaryDirectory(dir=output) as tmp:
        for number, month, box in REGIONS:
            page = str(number)
            page_id = f'p{number:03}'
            reference = references / f'{page_id}.txt'
            body = unicodedata.normalize('NFC', reference.read_text(encoding='utf-8').strip())
            if len(body) < 100 or '\ufffd' in body or '\t' in body:
                raise ValueError(f'Incomplete reference for {page_id}.')
            render = Path(tmp) / 'render'
            native = Path(tmp) / 'native'
            subprocess.run(['pdftoppm', '-f', page, '-l', page, '-scale-to', '1370',
                            '-singlefile', '-png', str(scan), str(render)], check=True)
            subprocess.run(['pdfimages', '-f', page, '-l', page, '-j', str(scan), str(native)], check=True)
            stem = pages / f'{SOURCE}__{page_id}'
            image, truth = stem.with_suffix('.png'), stem.with_suffix('.txt')
            with Image.open(render.with_suffix('.png')) as full:
                if full.height != 1370 or box[2] > full.width or box[3] > full.height:
                    raise ValueError(f'Unexpected PDF render geometry for {page_id}.')
                region = full.crop(box)
                region.save(image)
            truth.write_text(body + '\n', encoding='utf-8')
            rows.append(dict(
                stratum='L18', source=SOURCE, page_id=page_id, source_page=number,
                source_crop_pixels=list(box), source_render_long_edge=1370,
                source_pdf_sha256=SCAN_SHA256,
                source_scan_sha256=corpus.sha256(Path(tmp) / 'native-000.jpg'),
                collection='Ìwé Ìròhìn fún Àwọn Ará Ẹ̀gbá àti Yorùbá, bound volume 3',
                language='Yoruba', script='Latn', era='19th century (1864)',
                kind='Newspaper excerpts', date=f'{month} 1864',
                item_url=ITEM, edition_url=EDITION, image_url=f'{SCAN}#page={number}',
                publication_city='Abeokuta', publication_country='NG', publication_year=1864,
                licence='Public-domain 1864 newspaper. Source scan held by the Library of Parliament, South Africa.',
                convention=CONVENTION, contamination='See the L18 pre-freeze audit.',
                publish_image=False, width=region.width, height=region.height,
                image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth), truth_chars=len(body),
            ))
    corpus.write_jsonl(output / 'source-pairs.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('scan', type=Path)
    parser.add_argument('references', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
