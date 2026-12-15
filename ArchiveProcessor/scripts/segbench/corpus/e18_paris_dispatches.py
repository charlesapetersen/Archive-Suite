#!/usr/bin/env python3
"""Rebuild the 40 Paris dispatch pages from the NDL scan and Aozora Bunko text."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile

from lxml import html
from PIL import Image

SOURCE = 'ndl-yosano-paris-dispatches'
SCAN_URL = ('https://upload.wikimedia.org/wikipedia/commons/a/af/'
            'NDL951380_%E5%B7%B4%E9%87%8C%E3%82%88%E3%82%8A_part1.pdf')
REFERENCE_URL = 'https://www.aozora.gr.jp/cards/000320/files/2168_42800.html'
WORK_URL = 'https://doi.org/10.11501/951380'
CATALOGUE_URL = 'https://ndlsearch.ndl.go.jp/books/R100000002-I000000566568'
SCAN_SHA = 'e4c9375eba05aa2f4bf9752c272853ad9356ad2029b9e9588819f295721557c1'
REFERENCE_SHA = 'c9ddc4b49b8ed66a2b7cce00f8109ad83b9637a9891f3265a5d5e560049bfaed'
CONVENTION = (
    'Read the vertical Japanese body right to left, including section headings and dates. '
    'Omit ruby, running heads, folio numbers and illustration captions. Keep historical kana. '
    'Use the modern kanji forms in the Aozora Bunko edition.'
)
# Offsets in the whitespace-free, ruby-free Aozora body. Each pair starts the
# right leaf and then the left leaf of the named NDL canvas. The last pair is a sentinel.
LEAF_STARTS = (
    (73, 42381, 42842),
    (74, 43305, 43770),
    (75, 44259, 44497),
    (76, 44995, 45462),
    (77, 45730, 46181),
    (78, 46635, 46952),
    (79, 47377, 47845),
    (80, 48092, 48569),
    (81, 49049, 49451),
    (82, 49695, 50161),
    (83, 50532, 50847),
    (84, 51131, 51605),
    (85, 51935, 52400),
    (86, 52873, 53353),
    (87, 53578, 54079),
    (88, 54409, 54674),
    (89, 54983, 55478),
    (90, 55725, 56193),
    (91, 56483, 56965),
    (92, 57446, 57701),
    (93, 58158, None),
)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def published_body(source):
    raw = source.decode('shift_jis')
    raw = re.sub(
        r'※(<span class="notes">[^<]*?U\+([0-9A-Fa-f]+)[^<]*</span>)',
        lambda match: chr(int(match[2], 16)) + match[1], raw,
    )
    doc = html.fromstring(raw.encode('utf-8'), parser=html.HTMLParser(encoding='utf-8'))
    main, = doc.xpath('//div[@class="main_text"]')
    for el in main.xpath('.//rt|.//rp|.//span[@class="notes"]'):
        el.drop_tree()
    for el in main.xpath('.//img[@class="gaiji"]'):
        alt = el.get('alt', '')
        code = re.search(r'([12])-(\d+)-(\d+)', alt)
        if code:
            plane, row, cell = map(int, code.groups())
            prefix = b'\x8f' if plane == 2 else b''
            char = (prefix + bytes((row + 160, cell + 160))).decode('euc_jis_2004')
        elif alt == '※(アキュートアクセント付きE小文字)':
            char = 'é'
        else:
            raise ValueError(f'Unhandled Aozora character: {alt}')
        el.tail = char + (el.tail or '')
        el.drop_tree()
    return ''.join(ch for ch in main.text_content() if not ch.isspace())


def freeze(scan, reference, stage):
    with scan.open('rb') as stream:
        if hashlib.file_digest(stream, 'sha256').hexdigest() != SCAN_SHA:
            raise ValueError('Expected the pinned NDL scan PDF.')
    source_text = reference.read_bytes()
    if digest(source_text) != REFERENCE_SHA:
        raise ValueError('Expected the pinned Aozora Bunko edition.')
    body = published_body(source_text)
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    with tempfile.TemporaryDirectory(dir=stage) as tmp:
        prefix = Path(tmp) / 'spread'
        first_canvas, last_canvas = LEAF_STARTS[0][0], LEAF_STARTS[-2][0]
        subprocess.run(['pdfimages', '-f', str(first_canvas), '-l', str(last_canvas),
                        '-j', str(scan), str(prefix)], check=True)
        for i, (canvas, right, left) in enumerate(LEAF_STARTS[:-1]):
            following = LEAF_STARTS[i + 1][1]
            scan_image = prefix.parent / f'{prefix.name}-{i:03d}.jpg'
            spread_sha = digest(scan_image.read_bytes())
            with Image.open(scan_image) as spread:
                if spread.size != (4015, 2789):
                    raise ValueError(f'Unexpected scan geometry on canvas {canvas}.')
                for side, start, end, x0, x1 in (
                    ('right', right, left, 1900, 4015), ('left', left, following, 0, 1900),
                ):
                    printed = 2 * canvas - 32 + int(side == 'left')
                    page_id = f'p{printed:03d}'
                    stem = pages / f'{SOURCE}__{page_id}'
                    leaf = spread.crop((x0, 0, x1, spread.height))
                    leaf.thumbnail((2200, 2200), Image.Resampling.LANCZOS)
                    leaf.save(stem.with_suffix('.jpg'), quality=95)
                    truth = body[start:end]
                    if len(truth) < 175 or '※' in truth or '\ufffd' in truth:
                        raise ValueError(f'Incomplete reference for {page_id}.')
                    truth_bytes = (truth + '\n').encode('utf-8')
                    stem.with_suffix('.txt').write_bytes(truth_bytes)
                    rows.append(dict(
                        stratum='E18', source=SOURCE, page_id=page_id, printed_page=printed,
                        source_canvas=canvas, source_leaf=side, source_pdf_sha256=SCAN_SHA,
                        source_spread_sha256=spread_sha,
                        source_reference_sha256=REFERENCE_SHA, reference_start=start, reference_end=end,
                        collection='Pari yori (From Paris), Kanao Bun’endō, 1914',
                        language='Japanese', script='Jpan', era='Early 20th century (1912)',
                        kind='Printed newspaper dispatches',
                        work_url=WORK_URL, item_url=CATALOGUE_URL,
                        image_url=f'{SCAN_URL}#page={canvas}', reference_url=REFERENCE_URL,
                        creation_city='Paris', creation_country='FR', publication_city='Tokyo',
                        publication_country='JP', publication_year=1914,
                        licence='Public-domain NDL scan. Aozora Bunko public-domain transcription by '
                                'Hideo Takeda, proofread by Masatoshi Matsunaga, with reuse under Aozora terms.',
                        convention=CONVENTION, contamination='See the E18 pre-freeze audit.',
                        publish_image=False, licence_permits_images=True, width=leaf.width, height=leaf.height,
                        image_sha256=digest(stem.with_suffix('.jpg').read_bytes()),
                        truth_sha256=digest(truth_bytes), truth_chars=len(truth),
                    ))
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('scan', type=Path)
    parser.add_argument('reference', type=Path)
    parser.add_argument('stage', type=Path)
    args = parser.parse_args()
    freeze(args.scan, args.reference, args.stage)
