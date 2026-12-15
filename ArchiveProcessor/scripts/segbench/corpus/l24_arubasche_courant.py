#!/usr/bin/env python3
"""Rebuild the L24 Papiamento excerpts from the pinned Biblioteca Nacional Aruba scan."""
import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unicodedata

from PIL import Image

import common as corpus


SOURCE = 'arubasche-courant-1897-07-29'
EDITION = 'https://hdl.handle.net/10622/2C081B46-15D6-4E63-B56B-897328EF5A1A'
ITEM = 'https://archive.org/details/BNA-DIG-EXT-IISG-PM6815'
SCAN = 'https://archive.org/download/BNA-DIG-EXT-IISG-PM6815/BNA-DIG-EXT-IISG-PM6815.pdf'
SCAN_SHA256 = 'c62ed72abf723ad8c95a826444b5d00eb5a0331d0e5cbbeee90c6be597c74808'
RENDER_LONG_EDGE = 3000
CONVENTION = (
    'Single-column excerpts. Read top to bottom, preserving historical Papiamento spelling, '
    'accents, capitalization, punctuation, line breaks and visible line-end hyphens. '
    'Use straight double quotes for the printed quotation marks and omit blank lines.'
)

# One-based PDF pages and pixel bounds in the pinned rendering.
REGIONS = (
    ('p01-arends', 1, (166, 1606, 714, 2222)),
    ('p01-becker', 1, (174, 2250, 716, 2734)),
    ('p03-election', 3, (138, 2030, 696, 2274)),
    ('p03-shipping', 3, (1258, 1984, 1824, 2374)),
    ('p03-eclipse', 3, (1250, 2570, 1816, 2814)),
)


def stage(scan, references, output):
    if corpus.sha256(scan) != SCAN_SHA256:
        raise ValueError('Expected the pinned Biblioteca Nacional Aruba PDF.')
    pages = output / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    with TemporaryDirectory(dir=output) as temp:
        renders = {}
        for page_id, number, box in REGIONS:
            if number not in renders:
                render = Path(temp) / f'page-{number}'
                subprocess.run([
                    'pdftoppm', '-f', str(number), '-l', str(number), '-singlefile',
                    '-scale-to', str(RENDER_LONG_EDGE), '-png', str(scan), str(render),
                ], check=True)
                renders[number] = render.with_suffix('.png')
            stem = pages / f'{SOURCE}__{page_id}'
            image, truth = stem.with_suffix('.png'), stem.with_suffix('.txt')
            body = unicodedata.normalize('NFC', (references / f'{page_id}.txt').read_text(
                encoding='utf-8').strip())
            if len(body) < 100 or '\ufffd' in body or '\t' in body:
                raise ValueError(f'Incomplete reference for {page_id}.')
            with Image.open(renders[number]) as full:
                if full.height != RENDER_LONG_EDGE or box[2] > full.width or box[3] > full.height:
                    raise ValueError(f'Unexpected PDF render geometry for {page_id}.')
                region = full.crop(box)
            region.save(image)
            truth.write_text(body + '\n', encoding='utf-8')
            rows.append(dict(
                stratum='L24', source=SOURCE, page_id=page_id, source_page=number,
                source_crop_pixels=list(box), source_render_long_edge=RENDER_LONG_EDGE,
                source_pdf_sha256=SCAN_SHA256, source_render_sha256=corpus.sha256(renders[number]),
                collection='De Arubasche Courant, 29 July 1897, PM 6815',
                language='Papiamento', script='Latn', era='19th century (1897)',
                kind='Newspaper excerpts', date='1897-07-29',
                item_url=ITEM, edition_url=EDITION, image_url=f'{SCAN}#page={number}',
                publication_city='Oranjestad', publication_country='AW', publication_year=1897,
                licence='Public-domain 1897 newspaper. IISH Press Museum PM 6815, digitized by Biblioteca Nacional Aruba.',
                convention=CONVENTION, contamination='See the L24 pre-freeze audit.',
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
