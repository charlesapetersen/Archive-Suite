"""Reconstruct E8 from public-domain scans and pinned Greek Wikisource revisions."""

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
    'axiotis': (
        'Διηγήματα (Αξιώτης).pdf',
        '72e3033b9328ddb33910fab114fa4293254fdbc0b88fc87755ef4e778a148f91',
        'Panagiotis Axiotis, Diigimata (Athens, 1899)',
        '1899', 'Polytonic printed short stories', '141-0000167', 6,
        {2: 115947, 8: 119782, 15: 119790, 22: 119835, 29: 121535,
         36: 121560, 43: 121650, 50: 121674, 57: 121681, 64: 122191,
         71: 122199, 78: 122392, 85: 122415, 92: 123061, 99: 123068,
         106: 123557, 113: 123565, 120: 123811, 127: 123868, 134: 123875},
    ),
    'karyotakis': (
        'Ελεγεία και Σάτιρες.djvu',
        '3f56fad2d5ac95be8a98009cc114f3ac6a1671d6440e94c5d8198805e19a0830',
        'Kostas Karyotakis, Elegeia kai Satires (Athina, 1927)',
        '1927', 'Polytonic printed poetry', '219-0000001', 3,
        {8: 86295, 12: 86308, 16: 86323, 20: 86330, 24: 86334,
         27: 86338, 32: 86343, 35: 86370, 40: 86376, 44: 86383,
         50: 86437, 55: 86440, 58: 86444, 61: 119117, 66: 86453,
         72: 86460, 76: 86464, 80: 86468, 94: 86501, 105: 86516},
    ),
}
CONVENTION = (
    'Read printed head folio, then body text with headings and attributions, then foot folio. '
    'Preserve polytonic marks, historical spellings, poetry line breaks and page-break fragments. '
    'Omit ornaments, printer signatures and wiki apparatus. Score with extension-v1.'
)
CONTAMINATION = (
    'CHURRO-DS pinned release: source and example IDs, Greek-primary text, Greek dev/test images, '
    'and Greek print training images checked. See the E8 freeze audit for scope and findings.'
)
FORMATTING = {'block center', 'c', 'δεξιά', 'right', 'smaller', 'xx-larger'}
ORNAMENTS = {'nop', 'αστεράκι', 'εικόνα', 'vgap', 'rule'}
# Keep the scan's reading when it differs from the validated reference.
SCAN_READINGS = {
    ('axiotis', 2): (('στὸ πρόσωπα τῆς μάννας', 'στὸ πρόσωπο τῆς μάννας'),),
    ('axiotis', 57): (('— 63 —\n', '— 57 —\n'),),
    ('karyotakis', 55): (('Dorian Grey', 'Dorian Gray'),),
    ('karyotakis', 72): (('τοῦ Παγκάλου).\n', 'τοῦ Παγκάλου).\n72\n'),),
    ('karyotakis', 105): (('Tistan Corbière', 'Tristan Corbière'),),
}


def render(code):
    """Read the text of the formatting templates and retain the printed side of sic."""
    parts = []
    for node in code.nodes:
        if isinstance(node, nodes.Text):
            parts.append(str(node))
        elif isinstance(node, nodes.Wikilink) and node.text is not None:
            parts.append(render(node.text))
        elif isinstance(node, nodes.Template):
            name = str(node.name).strip()
            if name in FORMATTING or name == 'sic':
                parts.append(render(node.get(1).value))
            elif name not in ORNAMENTS:
                raise ValueError(f'unexpected reference template {name}')
        elif isinstance(node, nodes.Tag):
            tag = str(node.tag)
            if tag in {'noinclude', 'section'}:
                continue
            if tag == 'br':
                parts.append('\n')
            elif tag in {'b', 'i', 'poem', 'dd'}:
                parts.append(render(node.contents))
            else:
                raise ValueError(f'unexpected reference tag {tag}')
        else:
            raise ValueError(f'unexpected reference node {node!r}')
    return ''.join(parts).replace('⁂', '')


def page_truth(book, number, wikitext):
    code = mw.parse(wikitext.replace('</br />', '<br />'))
    markers = [tag for tag in code.filter_tags() if tag.tag == 'pagequality']
    if len(markers) != 1 or markers[0].get('level').value != '4':
        raise ValueError(f'{book} {number}: expected a validated revision')

    folios = [template for tag in code.filter_tags(recursive=False)
              if tag.tag == 'noinclude' for template in tag.contents.filter_templates()
              if str(template.name).strip() in {'c', 'κβ'}]
    body = render(code)
    if folios:
        if len(folios) != 1:
            raise ValueError(f'{book} {number}: expected one folio')
        folio = folios[0]
        if folio.name == 'c':
            body = render(folio.get(1).value) + '\n' + body
        else:
            body = body + '\n' + render(folio.get(2).value)

    text = normalize('NFC', '\n'.join(' '.join(line.split()) for line in body.splitlines() if line.strip())) + '\n'
    for before, after in SCAN_READINGS.get((book, number), ()):
        if text.count(before) != 1:
            raise ValueError(f'{book} {number}: expected the scan-checked passage once')
        text = text.replace(before, after)
    return text


def raster_page(facsimile, leaf):
    if facsimile.suffix == '.pdf':
        command = ['pdftoppm', '-singlefile', '-f', str(leaf), '-l', str(leaf),
                   '-scale-to-x', '1280', '-scale-to-y', '-1', str(facsimile)]
    else:
        command = ['ddjvu', '-format=ppm', '-size=1280x4096', f'-page={leaf}', str(facsimile), '-']
    return subprocess.check_output(command)


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for book, (filename, sha, collection, year, kind, credit, offset, pages) in BOOKS.items():
        facsimile = inputs / f'{book}{Path(filename).suffix}'
        if C.sha256(facsimile) != sha:
            raise ValueError(f'{facsimile}: facsimile SHA-256 mismatch')
        source = json.loads((inputs / f'{book}.revisions.json').read_bytes())
        revisions = {
            revision['revid']: (page['title'], revision['slots']['main']['content'])
            for page in source['query']['pages'] for revision in page['revisions']
        }
        for number, revision in pages.items():
            leaf = number + offset
            title, wikitext = revisions[revision]
            if title != f'Σελίδα:{filename}/{leaf}':
                raise ValueError(f'{book} {number}: wrong leaf in revision {revision}')
            page_id = f'{book}-{number:03}'
            image = output / f'{page_id}.png'
            truth = output / f'{page_id}.txt'
            with Image.open(BytesIO(raster_page(facsimile, leaf))) as scan:
                scan.save(image)
            truth.write_text(page_truth(book, number, wikitext), encoding='utf-8')

            source_file = quote(filename.replace(' ', '_'))
            rows.append(dict(
                source='el-wikisource-verified-print', stratum='E8', page_id=page_id,
                collection=collection,
                item_url=f'https://el.wikisource.org/wiki/Special:PermanentLink/{revision}',
                language='Greek', script='Grek', era=year, kind=kind,
                licence=f'Scan: Anemi Digital Library, University of Crete ({credit}, public domain), '
                        f'via https://commons.wikimedia.org/wiki/File:{source_file}. '
                        'Transcription: Greek Wikisource contributors (CC BY-SA 4.0).',
                convention=CONVENTION, contamination=CONTAMINATION, publish_image=True,
                over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='directory with facsimiles and pinned revision API responses')
    parser.add_argument('output', type=Path, help='directory outside Git for images, references and the draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
