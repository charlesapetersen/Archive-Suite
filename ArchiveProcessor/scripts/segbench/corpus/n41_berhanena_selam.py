#!/usr/bin/env python3
"""Rebuild the N41 Amharic excerpts from the pinned ALMA scan."""
import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unicodedata

from PIL import Image

import common as corpus


SOURCE = 'berhanena-selam-1925-01-01'
EDITION = 'https://alma.nyc3.cdn.digitaloceanspaces.com/assets/uploads/2012/04/Berhanena-Selam-Vol-1-No-1-53-1925.pdf'
ITEM = f'{EDITION}#page=1'
SCAN_SHA256 = '9e1737dcf1d4c335f3e3bc3c80ebe66b78bff2d85d7e8b687e511b2a8c909fbe'
RENDER_LONG_EDGE = 2100
CONVENTION = (
    'Single-column excerpts in Amharic. Preserve historical spelling, Ethiopic punctuation and '
    'printed line breaks. Use single spaces between printed words and omit blank lines.'
)

# One-based PDF pages and pixel bounds in the pinned rendering.
REGIONS = (
    ('p02-trade-routes', 2, (870, 459, 1544, 619)),
    ('p02-trader-returns', 2, (870, 903, 1544, 1078)),
    ('p03-rural-grain', 3, (192, 1475, 870, 1659)),
)


def stage(scan, references, output):
    if corpus.sha256(scan) != SCAN_SHA256:
        raise ValueError('Expected the pinned African Language Materials Archive PDF.')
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
            if len(body) < 75 or '\ufffd' in body or '\t' in body:
                raise ValueError(f'Incomplete reference for {page_id}.')
            with Image.open(renders[number]) as full:
                if full.height != RENDER_LONG_EDGE or box[2] > full.width or box[3] > full.height:
                    raise ValueError(f'Unexpected PDF render geometry for {page_id}.')
                region = full.crop(box)
            region.save(image)
            truth.write_text(body + '\n', encoding='utf-8')
            rows.append(dict(
                stratum='N41', source=SOURCE, page_id=page_id, source_page=number,
                source_crop_pixels=list(box), source_render_long_edge=RENDER_LONG_EDGE,
                source_pdf_sha256=SCAN_SHA256, source_render_sha256=corpus.sha256(renders[number]),
                collection='Berhanena Selam (Lumière et Paix), 1 January 1925, volume 1 issue 1',
                language='Amharic', script='Ethi', era='20th century (1925)',
                kind='Newspaper excerpts', date='1925-01-01',
                item_url=ITEM, edition_url=EDITION, image_url=f'{EDITION}#page={number}',
                publication_city='Addis Ababa', publication_country='ET', publication_year=1925,
                licence='Public-domain 1925 unsigned newspaper reporting. Digital scan from the African Language Materials Archive.',
                convention=CONVENTION, contamination='See the N41 pre-freeze audit.',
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
