"""Reconstruct L10 from public-domain Polish books and validated Wikisource revisions."""

import argparse
from io import BytesIO
import json
from pathlib import Path
import subprocess
from unicodedata import normalize
from urllib.parse import quote

import mwparserfromhell as mw
from mwparserfromhell import nodes
from PIL import Image

import common as C

BOOKS = {
    'kostrzewski': (
        'Franciszek Kostrzewski - Pamiętnik.djvu',
        'dc85064cfd7c7743efa9fb22f73b7b58faf31c8b8736bc12323531e5c3e8055f',
        'Franciszek Kostrzewski, Pamiętnik (S. Lewental, Warsaw, 1891)',
        '1891', 'Printed illustrated memoir', 'NjY3OTAwMTY', 12,
        {13: 4095845, 17: 4095849, 26: 4095858, 34: 4095868, 43: 4095882,
         52: 4095902, 60: 4095917, 69: 4095927, 78: 4095936, 87: 4095952,
         96: 4095987, 105: 4096006, 115: 4096021, 124: 4174805, 134: 4096514,
         144: 4096532, 154: 4096542, 164: 4096558, 176: 4096573, 190: 4096605},
    ),
    'junosza': (
        'Klemens Junosza - Z pamiętników roznosiciela.djvu',
        '57126578adfd4e23662380390ccc76c38b51c4ab864b49de3a0d205beb11c9c1',
        'Klemens Junosza, Z pamiętników roznosiciela (M. Arct, Warsaw, 1908)',
        '1908', 'Printed fiction', 'MjA3MTg1MjI', 6,
        {9: 3101049, 11: 3101056, 14: 3101061, 16: 3101063, 19: 3101070,
         21: 3101074, 24: 3101081, 27: 3101093, 29: 3101127, 31: 3101180,
         34: 3101432, 36: 3101577, 39: 3101583, 41: 3101588, 44: 3101594,
         46: 3101597, 49: 3101763, 52: 3101768, 55: 3101773, 58: 3101781},
    ),
}
CONVENTION = (
    'Read running head and printed folio left to right, then body. '
    'Preserve historical spelling, Polish diacritics, punctuation and printed page-break fragments. '
    'Join words split within the page. Exclude signatures, ornaments, scan marks and wiki apparatus. '
    'Score with extension-v1.'
)
CONTAMINATION = (
    'CHURRO-DS pinned release: source and example IDs, Polish-primary text and '
    'Polish-primary dev/test images checked. See the L10 audit for scope and findings.'
)


def render(code):
    """Keep the printed side of editorial corrections and page-break templates."""
    parts = []
    for node in code.nodes:
        if isinstance(node, nodes.Text):
            parts.append(str(node))
        elif isinstance(node, nodes.HTMLEntity):
            parts.append(node.normalize())
        elif isinstance(node, nodes.Wikilink) and not node.title.startswith('File:'):
            parts.append(render(node.text if node.text is not None else node.title))
        elif isinstance(node, nodes.Template):
            name = str(node.name).strip().casefold()
            if name in {'korekta', 'c', 'rozstrzelony'}:
                parts.append(render(node.get(1).value))
            elif name == 'pk':
                parts.append(render(node.get(2).value))
            elif name == 'pp':
                parts.append(render(node.get(1).value) + '-')
            elif name not in {'tab', 'skan zawiera grafikę', 'tns'}:
                raise ValueError(f'unexpected reference template {node}')
        elif isinstance(node, nodes.Tag):
            if node.tag == 'br':
                parts.append('\n')
            elif node.tag == 'i':
                parts.append(render(node.contents))
            elif node.tag != 'noinclude':
                raise ValueError(f'unexpected reference tag {node}')
        else:
            raise ValueError(f'unexpected reference node {node}')
    return ''.join(parts)


def page_truth(book, folio, wikitext):
    code = mw.parse(wikitext)
    markers = [tag for tag in code.filter_tags() if tag.tag == 'pagequality']
    if len(markers) != 1 or markers[0].get('level').value != '4':
        raise ValueError(f'{book} page {folio}: expected a validated revision')
    body = render(code)
    # Wikisource omits the memoir's running heads and folios.
    if book == 'kostrzewski':
        if folio % 2 == 0:
            body = f'{folio} F. Kostrzewski.\n{body}'
        elif folio != 1:
            body = f'Pamiętnik. {folio}\n{body}'
    elif folio != 3:
        header = next(tag for tag in code.filter_tags(recursive=False) if tag.tag == 'noinclude')
        folios = [t for t in header.contents.filter_templates(recursive=False) if t.name == 'c']
        if len(folios) != 1 or render(folios[0].get(1).value) != f'— {folio} —':
            raise ValueError(f'{book} page {folio}: folio mismatch')
        body = f'— {folio} —\n{body}'
    return normalize('NFC', '\n'.join(' '.join(line.split()) for line in body.splitlines() if line.strip())) + '\n'


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for book, (filename, sha, collection, era, kind, credit, offset, pages) in BOOKS.items():
        facsimile = inputs / f'{book}.djvu'
        if C.sha256(facsimile) != sha:
            raise ValueError(f'{facsimile}: facsimile SHA-256 mismatch')
        source = json.loads((inputs / f'{book}.revisions.json').read_bytes())
        revisions = {
            revision['revid']: (page['title'], revision['slots']['main']['content'])
            for page in source['query']['pages'] for revision in page['revisions']
        }
        for leaf, revision in pages.items():
            title, wikitext = revisions[revision]
            if title != f'Strona:{filename}/{leaf}':
                raise ValueError(f'{book} leaf {leaf}: wrong title in revision {revision}')
            folio = leaf - offset
            text = page_truth(book, folio, wikitext)
            page_id = f'{book}-{folio:03}'
            image = output / f'{page_id}.png'
            truth = output / f'{page_id}.txt'
            command = ['ddjvu', '-format=ppm', '-size=1280x4096', f'-page={leaf}', str(facsimile), '-']
            with Image.open(BytesIO(subprocess.check_output(command))) as scan:
                scan.save(image)
            truth.write_text(text, encoding='utf-8')

            source_file = quote(filename.replace(' ', '_'))
            rows.append(dict(
                source='pl-wikisource-verified-print', stratum='L10', page_id=page_id,
                collection=collection,
                item_url=f'https://pl.wikisource.org/wiki/Special:PermanentLink/{revision}',
                language='Polish', script='Latn', era=era, kind=kind,
                licence=f'Scan: CBN Polona ({credit}, public domain), '
                        f'via https://commons.wikimedia.org/wiki/File:{source_file}. '
                        'Transcription: Polish Wikisource contributors (CC BY-SA 4.0), '
                        'adapted to match printed page boundaries and running heads.',
                convention=CONVENTION, contamination=CONTAMINATION, publish_image=True,
                over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='facsimiles and pinned revision API responses')
    parser.add_argument('output', type=Path, help='directory outside Git for pairs and draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
