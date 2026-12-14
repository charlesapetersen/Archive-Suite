#!/usr/bin/env python3
"""Rebuild the E7 draw from pinned Russian Wikisource revisions and Commons facsimiles."""

import argparse
import json
from pathlib import Path
import subprocess
import unicodedata

import mwparserfromhell
from mwparserfromhell.nodes import Comment, HTMLEntity, Tag, Template, Text, Wikilink

import common as C

WIKISOURCE = 'https://ru.wikisource.org'
BOOKS = {
    'isis': (
        'Современная жрица Изиды (Соловьев).pdf',
        '112b24c53a1ce62dc249cb2c63545c2065a74d57fe6c17f6b69541889251b8ac',
        'Vsevolod Solovyov, Sovremennaya zhritsa Izidy (St Petersburg, 1893)',
        '19th century (1893)', 'Pre-reform printed book', 'Google Books', 4,
        {
            6: 2519972, 7: 2519973, 8: 2519978, 9: 2543103, 10: 2519983,
            11: 2543105, 12: 5817052, 18: 3481294, 19: 2520019, 20: 2520026,
            21: 2520031, 22: 2520036, 23: 2520039, 24: 5841633, 25: 2520095,
            30: 2520117, 31: 2520121, 32: 5799916, 33: 2520131, 34: 3481302,
            60: 3481313, 61: 3481314, 62: 2520785, 63: 5838319, 64: 2520818,
            115: 3481338, 117: 2521003, 169: 2524527, 170: 2524530, 171: 2524548,
            201: 3481365, 204: 5837354,
        },
    ),
    'sea': (
        '1908. Право женщин на море.pdf',
        '34afa57c5d8b5fa683e145be0dcfaf318867dafc049c6c4c1b72a58c66200f90',
        'Georgy Sedov, Pravo zhenshchin na more (St Petersburg, 1908)',
        'Early 20th century (1908)', 'Pre-reform printed pamphlet',
        'National Electronic Library of Russia (000200_000018_v19_rc_1841680)', 1,
        {
            4: 5602286, 5: 5602287, 6: 5602288, 7: 5602289, 8: 5754812,
            9: 5761338, 16: 5761339, 20: 5720331,
        },
    ),
}
ROMAN_HEADS = {'2': 'II', '3': 'III', '4': 'IV', '7': 'VII', '18': 'XVIII'}
UNNUMBERED = {'sea-004', 'sea-006'}
SIGNATURES = {'isis-007': '*', 'isis-021': '2', 'isis-023': '*', 'isis-117': '8'}
SCAN_CORRECTIONS = {'isis-115': ('обманѣ. 1)', 'обманѣ 1).')}
CONVENTION = ('Validated pre-reform Wikisource reading in top-to-bottom order. Reflow paragraphs; '
              'keep historical spelling, chapter heads, page numbers, printed notes, signatures and '
              'page-end fragments. Omit decorative rules, library and digitization marks, editorial '
              'annotations and the Wikisource modern-spelling duplicate.')
CONTAMINATION = ('No edition identifier or page match in the CHURRO-DS E7 source, text and image '
                 'audit. See the E7 freeze audit for split coverage and remaining training-data limits.')


def extract_truth(raw, book, page_id, printed_number):
    code = mwparserfromhell.parse(raw)
    statuses = [tag for tag in code.filter_tags() if tag.tag == 'pagequality']
    if len(statuses) != 1 or str(statuses[0].get('level').value) != '4':
        raise ValueError(f'{page_id}: expected a validated Wikisource revision')
    variants = [node for node in code.filter_templates(recursive=False)
                if str(node.name).strip() == 'ВАР']
    if not variants:
        raise ValueError(f'{page_id}: expected a historical-spelling transcription')

    notes = []

    def render(nodes):
        return ''.join(render_node(node) for node in nodes.nodes)

    def render_node(node):
        if isinstance(node, Text):
            return str(node)
        if isinstance(node, Comment):
            return ''
        if isinstance(node, HTMLEntity):
            return node.normalize()
        if isinstance(node, Wikilink):
            return render(node.text if node.text is not None else node.title)
        if isinstance(node, Tag):
            tag = str(node.tag).casefold()
            if tag == 'ref':
                # The editions use superscript 1) style or an asterisk followed by a parenthesis.
                note = render(node.contents)
                if 'Примѣчаніе редактора Викитеки' in note:
                    return ''
                label = '*)' if book == 'sea' else f'{len(notes) + 1})'
                notes.append(f'{label} {note}')
                return f' {label}'
            if tag == 'div':
                return '\n' + render(node.contents) + '\n'
            if tag in {'i', 'b', 'small', 'span', 'sup'}:
                return render(node.contents)
            if tag in {'br', 'hr'}:
                return '\n'
        if isinstance(node, Template):
            name = str(node.name).strip().casefold()
            if name in {'nop', '---'}:
                return '\n'
            if name == 'перенос':
                return render(node.get(1).value) + '-'
            if name in {'перенос2', 'lang'}:
                return render(node.get(2).value)
            if name in {'nobr', 'опечатка2'}:
                return render(node.get(1).value)
            if name == 'опечатка':
                # This draw's only instance is an editor-supplied comma absent from the scan.
                if str(node.get(1).value) == ',' and str(node.get(2).value) == 'пропущена запятая':
                    return ''
            if name in {'right2', 'h2', 'h3'}:
                return '\n' + render(node.get(1).value) + '\n'
            if name == 'r':
                return ROMAN_HEADS[str(node.get(1).value).strip()]
            if name in {'акут', 'гравис', 'fsp'}:
                return {'акут': '\u0301', 'гравис': '\u0300', 'fsp': ' '}[name]
        raise ValueError(f'{page_id}: unsupported reference markup {node!s}')

    # More than one historical/modern pair can occur where a chapter starts on the same leaf.
    text = '\n'.join(render(variant.get(1).value) for variant in variants)
    if page_id in SCAN_CORRECTIONS:
        before, after = SCAN_CORRECTIONS[page_id]
        if text.count(before) != 1:
            raise ValueError(f'{page_id}: could not locate the scan-checked reading')
        text = text.replace(before, after)
    if page_id not in UNNUMBERED:
        text = f'{printed_number}\n{text}'
    text += '\n' + '\n'.join(notes)
    if page_id in SIGNATURES:
        text += '\n' + SIGNATURES[page_id]
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    if len(''.join(lines)) < 200 or not any(letter in text for letter in 'ѣіъ'):
        raise ValueError(f'{page_id}: missing pre-reform body text')
    return unicodedata.normalize('NFC', '\n'.join(lines)) + '\n'


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for book, (filename, checksum, collection, era, kind, credit, offset, pages) in BOOKS.items():
        pdf = inputs / f'{book}.pdf'
        if C.sha256(pdf) != checksum:
            raise ValueError(f'{pdf}: differs from the audited Commons facsimile')
        for leaf, revision in pages.items():
            page_id = f'{book}-{leaf:03}'
            receipt = json.loads((inputs / f'{page_id}.wiki.json').read_bytes())
            pinned, = receipt['revisions']
            if receipt['title'] != f'Страница:{filename}/{leaf}' or pinned['revid'] != revision:
                raise ValueError(f'{page_id}: wrong Wikisource page or revision')
            raw = pinned['slots']['main']['content']
            truth = output / f'{page_id}.txt'
            truth.write_text(extract_truth(raw, book, page_id, leaf - offset), encoding='utf-8')
            image = output / f'{page_id}.png'
            subprocess.run(['pdftoppm', '-f', str(leaf), '-l', str(leaf), '-png', '-singlefile',
                            '-scale-to-x', '1280', '-scale-to-y', '-1', str(pdf),
                            str(image.with_suffix(''))], check=True)
            rows.append(dict(
                source='ru-wikisource-verified-print', stratum='E7', page_id=page_id,
                collection=collection, item_url=f'{WIKISOURCE}/wiki/Special:PermanentLink/{revision}',
                language='Russian', script='Cyrl', era=era, kind=kind,
                licence=f'Scan: {credit} via Wikimedia Commons (public domain). '
                        'Transcription: Russian Wikisource contributors (CC BY-SA 4.0).',
                convention=CONVENTION, contamination=CONTAMINATION, publish_image=True,
                over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='cached facsimile PDFs and pinned Wikisource revision JSON')
    parser.add_argument('output', type=Path, help='cache directory for PNGs, text references and the draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
