"""Reconstruct E5 from Commons page images and twice-proofread German Wikisource revisions."""
import argparse
import json
from pathlib import Path
import re
import unicodedata

import mwparserfromhell
from mwparserfromhell.nodes import Comment, HTMLEntity, Tag, Template, Text

import common as C

BOOKS = {
    'liebig': (
        'De Chemische Briefe Justus von Liebig', '1878', 'Antiqua print (collected essays)',
        'Justus von Liebig, Chemische Briefe, sixth edition, C. F. Winter',
        'Original edition scan via Wikimedia Commons',
        {8: 2885872, 17: 2891145, 28: 2875072, 37: 2891153, 48: 2891157, 58: 2875087,
         68: 2875091, 77: 2875096, 88: 2875102, 97: 2875105, 108: 2885884, 117: 3239307,
         128: 2885887, 137: 2875124, 148: 2875131, 158: 3239314, 169: 2885902,
         178: 2875146, 189: 2891173, 197: 3030439},
    ),
    'wegener': (
        'De Wegener Kontinente', '1929', 'Antiqua print (geology monograph)',
        'Alfred Wegener, Die Entstehung der Kontinente und Ozeane, fourth edition, Friedr. Vieweg & Sohn',
        'Kurt Stüber, MPIZ Köln, from the Universitätsbibliothek Köln copy via Wikimedia Commons',
        {3: 2876925, 13: 2876928, 23: 2876931, 39: 2886953, 53: 2876941, 58: 2876944,
         68: 2886968, 77: 2876948, 88: 2886979, 93: 2876953, 101: 2891605, 113: 2891608,
         123: 2886995, 130: 2886998, 139: 2876968, 148: 2887008, 157: 3259518,
         164: 3259525, 173: 3259534, 187: 3259548},
    ),
}
WEGENER_RUNNING_HEADS = (
    ((3,), '1. Geschichtliche Vorbemerkungen.'),
    ((13,), '2. Das Wesen der Verschiebungstheorie.'),
    ((23,), '3. Geodätische Argumente.'),
    ((39, 53, 58), '4. Geophysikalische Argumente.'),
    ((68, 77, 88, 93), '5. Geologische Argumente.'),
    ((101, 113, 123), '6. Paläontologische und biologische Argumente.'),
    ((130, 139, 148), '7. Paläoklimatische Argumente.'),
    ((157, 164), '8. Grundsätzliches über Kontinentverschiebungen usw.'),
    ((173,), '9. Die verschiebenden Kräfte.'),
    ((187,), '10. Ergänzende Bemerkungen über die Sialsphäre.'),
)
# Wikisource joins words split across pages. Keep the part actually printed on each scan.
OPENINGS = {'liebig-128': 'säure, ', 'liebig-137': 'tion ', 'wegener-053': 'artigem ',
            'wegener-157': 'oberfläche '}
ENDINGS = {
    'liebig-017': ('Athmungsprocesses', 'Athmungspro-'),
    'liebig-088': ('Schwefelsäurefabrikation', 'Schwefelsäure-'),
    'liebig-108': ('Elektricität.', 'Elek-'),
    'liebig-148': ('verhalten', 'ver-'),
    'wegener-077': ('Nordamerika', 'Nord-'),
    'wegener-113': ('Fachmann', 'Fach-'),
    'wegener-130': ('eingerichtet', 'ein-'),
    'wegener-173': ('schwimmenden', 'schwimmen-'),
}
CONVENTION = (
    'Read printed folio and running head from left to right before the body. Preserve historical spelling, '
    'printed citations and page-break fragments. Join word breaks within each page. '
    'Omit printer signatures, ornamental rules, marks and Wiki apparatus. Score with extension-v1.'
)
CONTAMINATION = (
    'CHURRO-DS pinned release: source and example IDs, German text and German dev/test images checked. '
    'See the E5 freeze audit for coverage and matches.'
)


def read_reference(path, filename, revision):
    receipt = json.loads(path.read_bytes())
    pinned, = receipt['revisions']
    if receipt['title'] != f'Seite:{filename}' or pinned['revid'] != revision:
        raise ValueError(f'{path}: wrong page or revision')
    raw = pinned['slots']['main']['content']
    if re.findall(r'<pagequality level="([0-4])"[^>]*/>', raw) != ['4']:
        raise ValueError(f'{path}: expected a twice-proofread Wikisource revision')
    return re.sub(r'<noinclude>.*?</noinclude>', '', raw, flags=re.S)


def extract_body(wikitext, page_id):
    def render(code):
        return ''.join(render_node(node) for node in code.nodes)

    def render_node(node):
        if isinstance(node, Text):
            return str(node)
        if isinstance(node, Comment):
            return ''
        if isinstance(node, HTMLEntity):
            return node.normalize()
        if isinstance(node, Tag):
            tag = str(node.tag)
            if tag == 'section':
                return ''
            if tag == 'br':
                return '\n'
            if tag in {'i', 'b', 'u', 'small', 'sup'}:
                return render(node.contents)
        if isinstance(node, Template):
            name = str(node.name).strip()
            if name == 'idt':
                return ''
            if name == 'SperrSchrift':
                return render(node.get(1).value)
            if name == 'LineCenterSize':
                return render(node.get(3).value)
            if name == 'WegenerLit':
                return '[' + render(node.get(1).value) + ']'
        raise ValueError(f'{page_id}: unexpected markup {node!s}')

    source = render(mwparserfromhell.parse(wikitext))
    lines = [' '.join(line.split()) for line in source.splitlines() if line.strip()]
    if not lines:
        raise ValueError(f'{page_id}: empty transcription')
    return unicodedata.normalize('NFC', '\n'.join(lines))


def restore_printed_text(book, page, page_id, body):
    body = OPENINGS.get(page_id, '') + body
    if page_id in ENDINGS:
        suffix, printed = ENDINGS[page_id]
        if not body.endswith(suffix):
            raise ValueError(f'{page_id}: expected ending {suffix!r}')
        body = body.removesuffix(suffix) + printed
    if page_id == 'wegener-068':
        if not body.endswith('Bahia Bianca'):
            raise ValueError(f'{page_id}: expected Bahia Bianca in the proofread revision')
        body = body.removesuffix('Bianca') + 'Blanca'
    header = str(page)
    if book == 'wegener':
        title = next(title for pages, title in WEGENER_RUNNING_HEADS if page in pages)
        header = f'{title} {page}' if page % 2 else f'{page} {title}'
    return f'{header}\n{body}\n'


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for key, (stem, era, kind, collection, credit, pages) in BOOKS.items():
        for page, revision in pages.items():
            page_id = f'{key}-{page:03}'
            image = inputs / f'{page_id}.jpg'
            if not image.is_file():
                raise ValueError(f'{image}: missing Commons JPEG')
            filename = f'{stem} {page:03}.jpg'
            raw = read_reference(inputs / f'{page_id}.wiki.json', filename, revision)
            body = extract_body(raw, page_id)
            truth = output / f'{page_id}.txt'
            truth.write_text(restore_printed_text(key, page, page_id, body), encoding='utf-8')
            rows.append(dict(
                source='de-wikisource-verified-antiqua', stratum='E5', page_id=page_id, collection=collection,
                item_url=f'https://de.wikisource.org/wiki/Special:PermanentLink/{revision}',
                language='German', script='Latn', era=era, kind=kind,
                licence=f'Scan: {credit} (public domain). '
                        'Transcription: German Wikisource contributors (CC BY-SA 4.0).',
                convention=CONVENTION, contamination=CONTAMINATION, publish_image=True, over_cap=False,
                image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='cached Commons JPEGs and pinned Wikisource revision receipts')
    parser.add_argument('output', type=Path, help='cache directory for the UTF-8 truth and draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
