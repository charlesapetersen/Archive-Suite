#!/usr/bin/env python3
"""Reconstruct N12's survey pages from the pinned facsimile and Wikisource revisions."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
import json
from pathlib import Path
import re
import subprocess
from unicodedata import normalize
from urllib.parse import urlencode

import mwparserfromhell
from mwparserfromhell import nodes
from PIL import Image

FILE = 'Xu Bac ky ngay nay.pdf'
SOURCE = 'cucherousset-tonkin-1924'
COMMONS = 'https://commons.wikimedia.org/wiki/File:Xu_Bac_ky_ngay_nay.pdf'
PDF_URL = 'https://upload.wikimedia.org/wikipedia/commons/f/f3/Xu_Bac_ky_ngay_nay.pdf'
PDF_SHA256 = '17ba0880f3dded5e2520a8a5e5bb96347920eeaf49f5a97f74d17446e929d9d9'
COLLECTION = 'Xứ Bắc-kỳ ngày nay, Éveil économique (Hanoi, 1924)'
VIETAGE_PIN = '4e22d5ff4cc0dce8c1128e8106852053f7192083'
CHURRO_PIN = 'cbeaba69179d5de122fbbc9e97b2a7d97942f688'
PAGE_NAME = f'Trang:{FILE}/'
COUNT = 40
DISPLAY = {'g', 'giữa', 'khung', 'larger', 'x-larger', 'uc'}
OMIT = {'nop', 'rh', 'rule'}


def render(code):
    parts = []
    for node in code.nodes:
        if isinstance(node, nodes.Text):
            parts.append(str(node))
        elif isinstance(node, nodes.HTMLEntity):
            parts.append(node.normalize())
        elif isinstance(node, nodes.Template):
            name = str(node.name).strip().casefold()
            if name in ('sic', 'cnc', 'cnd', 'tooltip'):
                fragment = render(node.get(1).value)
                parts.append(fragment + ('-' if name == 'cnd' else ''))
            elif name in DISPLAY:
                content = render(node.get(1).value)
                parts.append(content.upper() if name == 'uc' else content)
            elif name not in OMIT:
                raise ValueError(f'Unexpected template {name}')
        elif isinstance(node, nodes.Tag):
            tag = str(node.tag).casefold()
            if tag in ('i', 'b', 'sup'):
                parts.append(render(node.contents))
            elif tag == 'br':
                parts.append('\n')
            elif tag != 'noinclude':
                raise ValueError(f'Unexpected tag {tag}')
        elif isinstance(node, nodes.Wikilink):
            if not str(node.title).casefold().startswith(('file:', 'tập tin:')):
                parts.append(render(node.text if node.text is not None else node.title))
        elif not isinstance(node, nodes.Comment):
            raise ValueError(f'Unexpected Wikisource syntax: {node}')
    return ''.join(parts)


def reference(wikitext, folio):
    header = wikitext.split('</noinclude>', 1)[0]
    if not re.search(r'<pagequality\s+level="4"', header):
        raise ValueError(f'Folio {folio} is missing a validated transcription')
    if (running := re.search(r'\{\{rh\|([^{}]+)\}\}', header)) and (
            re.findall(r'\d+', running[1]) != [str(folio)]):
        raise ValueError(f'Wikisource running head differs from folio {folio}')
    text = render(mwparserfromhell.parse(wikitext))
    text = normalize('NFC', ' '.join(text.split()))
    if len(text) < 500 or not any(letter in text for letter in 'ăơưđ'):
        raise ValueError(f'Unexpected body at folio {folio}')
    return text


def fetch_revisions(revision_ids):
    query = urlencode(dict(action='query', prop='revisions', rvprop='ids|content',
                           rvslots='main', formatversion=2, format='json',
                           revids='|'.join(map(str, revision_ids))))
    data = subprocess.check_output([
        'curl', '-fsSL', '--retry', '2', '--max-time', '50',
        f'https://vi.wikisource.org/w/api.php?{query}'])
    return json.loads(data)['query']['pages']


def freeze(pdf, revisions, stage, expected=None):
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != PDF_SHA256:
            raise ValueError('The PDF differs from the pinned facsimile')
    if len(revisions) != COUNT:
        raise ValueError(f'Expected {COUNT} page revisions')
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for item in sorted(revisions, key=lambda page: int(page['title'].removeprefix(PAGE_NAME))):
        page = int(item['title'].removeprefix(PAGE_NAME))
        revision, = item['revisions']
        content = revision['slots']['main']['content']
        folio = page + 4
        body = reference(content, folio)
        page_id = f'tonkin-p{folio:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        subprocess.run(['pdftoppm', '-f', str(page), '-l', str(page), '-singlefile',
                        '-scale-to', '1800', '-png', str(pdf), str(stem)], check=True)
        image = stem.with_suffix('.png')
        with Image.open(image) as scan:
            width, height = scan.size
            if scan.format != 'PNG' or not width < height == 1800:
                raise ValueError(f'Expected a full portrait PNG at PDF page {page}')
            scan.verify()
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='N12', source=SOURCE, page_id=page_id, source_page=page, printed_page=folio,
            source_pdf_sha256=PDF_SHA256, reference_revision=revision['revid'],
            reference_wikitext_sha256=sha256(content.encode('utf-8')).hexdigest(),
            reference_quality=4, collection=COLLECTION,
            language='Vietnamese', script='Latn', era='Early 20th century (1924)',
            kind='Printed administrative survey', item_url=f'{COMMONS}#page={page}', edition_url=COMMONS,
            image_url=f'{PDF_URL}#page={page}',
            reference_url=f'https://vi.wikisource.org/wiki/Special:PermanentLink/{revision["revid"]}',
            publication_city='Hanoi', publication_country='Vietnam',
            licence='Public-domain 1924 print and facsimile. Wikisource contributor text under CC BY-SA 4.0.',
            convention='Full scan. Score headings and body in column order. Omit folios, running rules, '
                       'illustrations and their captions. Keep original spelling, diacritics and edge fragments.',
            contamination=f'Public facsimile and validated reference. No work or passage match in VietAge-OCR '
                          f'{VIETAGE_PIN}. See the pinned CHURRO-DS audit at {CHURRO_PIN}.',
            publish_image=False, licence_permits_images=True, width=width, height=height,
            image_sha256=sha256(image.read_bytes()).hexdigest(), truth_sha256=sha256(truth).hexdigest(),
            truth_chars=len(body)))
    if len({row['page_id'] for row in rows}) != COUNT:
        raise ValueError('Repeated source page')
    if expected is not None and rows != expected:
        raise ValueError('Reconstructed pairs differ from the frozen manifest')
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')
    return rows


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path, help='Frozen extension manifest with the N12 revision pins.')
    parser.add_argument('stage', type=Path, help='Scratch directory for the PDF and rendered pairs.')
    args = parser.parse_args()
    args.stage.mkdir(parents=True, exist_ok=True)
    expected = [row for line in args.manifest.read_text(encoding='utf-8').splitlines()
                if (row := json.loads(line))['stratum'] == 'N12']
    pdf = args.stage / 'tonkin.pdf'
    if not pdf.exists():
        subprocess.run(['curl', '-fsSL', '--retry', '2', '--max-time', '60',
                        PDF_URL, '-o', str(pdf)], check=True)
    revisions = fetch_revisions([row['reference_revision'] for row in expected])
    print(f'{len(freeze(pdf, revisions, args.stage, expected))} N12 pairs reproduced')


if __name__ == '__main__':
    main()
