#!/usr/bin/env python3
"""Reconstruct the forty Balinese palm-leaf photographs and page references."""
from argparse import ArgumentParser
from concurrent.futures import ThreadPoolExecutor
from hashlib import file_digest, sha256
from html import unescape
import json
from pathlib import Path
import re
import subprocess
import unicodedata
from urllib.parse import urlencode

from PIL import Image


WIKI = 'https://ban.wikisource.org'
FILE = 'Bali-lontar-gaguritan-balangtamak-300ppi.pdf'
TITLE = f'Kaca:{FILE}'
SCAN = f'https://upload.wikimedia.org/wikipedia/commons/5/5c/{FILE}'
SCAN_SHA256 = 'ba378efc8ba7ebec5f2a18cadae211b6e59852ec2ec8b4aa8559d07523768158'
SOURCE = 'gaguritan-balangtamak'
PAGES = tuple(round(3 + i * 66 / 39) for i in range(40))
LABEL = re.compile(r'^\[\s*[\u1b50-\u1b59\s]*([0-9]+[AB])\s*\]\s*', re.M)
LAYOUT_CONTROLS = str.maketrans('', '', '\u200b\u200c\u200d')
BALINESE_DIGITS = str.maketrans('0123456789', '᭐᭑᭒᭓᭔᭕᭖᭗᭘᭙')


def reference(wikitext, page):
    if not re.search(r'<pagequality level="[34]"', wikitext):
        raise ValueError(f'Page {page} lacks a proofread reference')
    body = re.sub(r'<noinclude>.*?</noinclude>', '', wikitext, flags=re.S).strip()
    markers = list(LABEL.finditer(body))
    labels = [marker[1] for marker in markers]
    # The lower side is visibly marked 35A in the scan. Its editorial label says 35B.
    lower_label = '35B' if page == 35 else f'{page}A'
    if labels != [f'{page - 1}B', lower_label]:
        raise ValueError(f'Page {page} has unexpected side labels: {labels!r}')
    first, second = markers
    upper = body[first.end():second.start()]
    lower = body[second.end():]
    # Folio numbers may be on their own line or prefixed to the first line.
    number = str(page - 1).translate(BALINESE_DIGITS)
    upper = re.sub(rf'^(?:\s|<br>)*{number}᭞(?:\s|<br>)*', '', upper)
    lines = [[line.strip() for line in unescape(side).split('<br>') if line.strip()]
             for side in (upper, lower)]
    if [len(side) for side in lines] != [4, 4]:
        raise ValueError(f'Page {page} must have four body lines per side')
    joined = [''.join(''.join(side).translate(LAYOUT_CONTROLS).split()) for side in lines]
    if not all(re.fullmatch(r'[\u1b00-\u1b7f]{200,}', side) for side in joined):
        raise ValueError(f'Page {page} contains unexpected body text')
    return unicodedata.normalize('NFC', '\n'.join(joined) + '\n')


def download(url, dest):
    part = dest.with_suffix(dest.suffix + '.part')
    subprocess.run(['curl', '-fsSL', '--max-time', '120', url, '-o', str(part)], check=True)
    part.replace(dest)


def get_references(stage, frozen):
    revisions = {}
    params = dict(action='query', prop='revisions', rvprop='ids|content', rvslots='main',
                  format='json', formatversion=2)
    for start in range(0, len(PAGES), 10):
        batch = PAGES[start:start + 10]
        selection = ({'revids': '|'.join(str(frozen[n]['reference_revision']) for n in batch)}
                     if frozen else {'titles': '|'.join(f'{TITLE}/{n}' for n in batch)})
        receipt = stage / f'{"pinned" if frozen else "api"}-{start}.json'
        if not receipt.exists():
            download(f'{WIKI}/w/api.php?{urlencode({**params, **selection})}', receipt)
        pages = json.loads(receipt.read_text())['query']['pages']
        if {page['title'] for page in pages} != {f'{TITLE}/{n}' for n in batch}:
            raise ValueError(f'Wrong Wikisource titles in {receipt}')
        for page in pages:
            n = int(page['title'].rsplit('/', 1)[1])
            revision, = page['revisions']
            ident = revision['revid']
            if frozen and ident != frozen[n]['reference_revision']:
                raise ValueError(f'Unexpected reference revision for page {n}')
            revisions[n] = ident, reference(revision['slots']['main']['content'], n)
    return revisions


def freeze(stage, frozen):
    stage.mkdir(parents=True, exist_ok=True)
    image_dir = stage / 'pages'
    image_dir.mkdir(exist_ok=True)
    pdf = stage / 'balangtamak.pdf'
    if not pdf.exists():
        download(SCAN, pdf)
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != SCAN_SHA256:
            raise ValueError('Unexpected Commons PDF SHA-256')
    revisions = get_references(stage, frozen)

    def pair(n):
        revision, text = revisions[n]
        page_id = f'p{n:03d}'
        stem = image_dir / f'{SOURCE}__{page_id}'
        png = stem.with_suffix('.png')
        subprocess.run(['pdftoppm', '-r', '180', '-f', str(n), '-l', str(n), '-singlefile',
                        '-png', str(pdf), str(stem)], check=True)
        truth = text.encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        with Image.open(png) as image:
            width, height = image.size
        item_url = f'{WIKI}/wiki/{TITLE}/{n}'
        row = dict(stratum='N37', source=SOURCE, page_id=page_id, source_page=n,
                   collection='Gaguritan Balangtamak (Dokbud Bali G/II/11/DOKBUD)',
                   language='Balinese', script='Bali', era='Late 20th century (c. 1991)',
                   kind='Palm-leaf manuscript', item_url=item_url, image_url=f'{SCAN}#page={n}',
                   source_pdf_sha256=SCAN_SHA256, reference_revision=revision,
                   reference_url=f'{WIKI}/w/index.php?title={TITLE}/{n}&oldid={revision}',
                   licence='Wikimedia Commons public-domain scan; Balinese Wikisource transcription CC BY-SA 4.0.',
                   convention='Two photographed leaf sides, upper then lower. Preserve native-script body letters and punctuation; omit foliation, catalogue labels and formatting controls.',
                   contamination='Public manuscript and transcription; see the N37 CHURRO-DS audit.',
                   publish_image=False, licence_permits_images=True, width=width, height=height,
                   image_sha256=sha256(png.read_bytes()).hexdigest(),
                   truth_sha256=sha256(truth).hexdigest(), truth_chars=len(text.strip()))
        if frozen and row != frozen[n]:
            raise ValueError(f'Frozen N37 manifest row differs for page {n}')
        return row

    with ThreadPoolExecutor(max_workers=2) as workers:
        rows = list(workers.map(pair, PAGES))
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('stage', type=Path)
    parser.add_argument('--frozen', type=Path, help='Reconstruct and verify the N37 rows from this manifest.')
    args = parser.parse_args()
    rows = ({row['source_page']: row for row in map(json.loads, args.frozen.read_text().splitlines())
             if row['stratum'] == 'N37'} if args.frozen else None)
    if rows is not None and set(rows) != set(PAGES):
        parser.error('expected the 40 frozen N37 page numbers')
    freeze(args.stage, rows)
