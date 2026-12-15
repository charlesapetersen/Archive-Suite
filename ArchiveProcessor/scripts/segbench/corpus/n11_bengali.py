"""Rebuild N11 scans and references from the cached PDFs and pinned revisions."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
from subprocess import run
from unicodedata import normalize
from urllib.parse import quote

import mwparserfromhell
from mwparserfromhell import nodes
from PIL import Image

import common
import extension_manifest as extension

BOOKS = {
    'hitadip': {
        'file': 'হিতদীপ - গুরুনাথ সেনগুপ্ত.pdf',
        'sha256': 'd3bb1f0638fd89d3be7c36db75f769ee916df5d927dbce22d0ce88f85a92b0b7',
        'title': 'Gurunath Sengupta, Hitadeep (School Book Press, Calcutta, 1887)',
        'era': '1887', 'kind': 'Printed didactic verse', 'dli': '4990010197097',
        'leaves': [11, 14, 15, 18, 19, 22, 23, 26, 27, 30, 31, 34, 35, 38, 39, 42, 43, 46, 47, 49],
        'offset': 10,
    },
    'katha': {
        'file': 'কথা-চতুষ্টয় - রবীন্দ্রনাথ ঠাকুর.pdf',
        'sha256': '835cb5ba16154d9784c03b4779fd06591068349ffc7db794f9887ab4d87cdf5c',
        'title': 'Rabindranath Tagore, Katha-chatustay (Calcutta, 1894)',
        'era': '1894', 'kind': 'Printed short stories', 'dli': '4990010202975',
        'leaves': [5 + 125 * i // 19 for i in range(20)],
        'offset': 4,
    },
}
STYLES = {'block center', 'c', 'center', 'কেন্দ্র', 'larger', 'left', 'right',
          'smaller', 'small', 'x-larger', 'xx-larger', 'xxx-larger', 'xxxx-larger'}
IGNORED = {'block center/e', 'block center/s', 'custom rule', 'dhr', 'nop', 'rule', 'smallrefs'}
DIGITS = str.maketrans('0123456789', '০১২৩৪৫৬৭৮৯')
CONVENTION = ('Read the printed running head and folio left to right, then the published body and '
              'annotated footnotes in reading order. Preserve Bengali spelling, punctuation, verse '
              'lines and page-break fragments. Omit decorative marks, stamps, gathering signatures and Wiki '
              'apparatus. Score with extension-v1.')
CONTAMINATION = ('Checked against the existing corpus and the CHURRO-DS REID2017/REID2019 '
                 'and Bangla-primary comparison set. See the N11 freeze audit for scope and results.')


def render(code, footnotes):
    parts = []
    for node in code.nodes:
        if isinstance(node, nodes.Text):
            parts.append(str(node))
        elif isinstance(node, nodes.HTMLEntity):
            parts.append(node.normalize())
        elif isinstance(node, nodes.Wikilink):
            if not str(node.title).casefold().startswith(('file:', 'image:')):
                parts.append(render(node.text if node.text is not None else node.title, footnotes))
        elif isinstance(node, nodes.Template):
            name = str(node.name).strip().casefold()
            if name in STYLES:
                parts.append(render(node.get(1).value, footnotes))
            elif name in {'gap', 'ফাঁক'}:
                parts.append(' ')
            elif name not in IGNORED:
                raise ValueError(f'unexpected template: {node}')
        elif isinstance(node, nodes.Tag):
            tag = str(node.tag).casefold()
            if tag == 'ref':
                marker = '(' + str(len(footnotes) + 1).translate(DIGITS) + ')'
                note = re.sub(r'\s*:{2,}', '\n', render(node.contents, []))
                footnotes.append(f'{marker} {note}')
                parts.append(f' {marker}')
            elif tag in {'poem', 'div', 'span', 'b', 'i', 'dd', 'small', 'sup', 'sub', 'u'}:
                parts.append(render(node.contents, footnotes) if node.contents else '')
            elif tag == 'br':
                parts.append('\n')
            elif tag not in {'section', 'noinclude', 'hr'}:
                raise ValueError(f'unexpected tag: {node}')
        elif not isinstance(node, nodes.Comment):
            raise ValueError(f'unexpected wiki node: {node}')
    return ''.join(parts)


def truth_for(wikitext, folio):
    code = mwparserfromhell.parse(wikitext)
    header = next(t for t in code.filter_tags(recursive=False) if t.tag == 'noinclude')
    quality = [t for t in header.contents.filter_tags(recursive=False) if t.tag == 'pagequality']
    if len(quality) != 1 or str(quality[0].get('level').value) != '4':
        raise ValueError('expected a validated Wikisource revision')
    running = []
    for template in header.contents.filter_templates(recursive=False):
        name = str(template.name).strip().casefold()
        if name in {'rh', 'runningheader'}:
            running.extend(render(template.get(i).value, []) for i in (1, 2, 3) if template.has(i))
        elif name in {'center', 'c', 'কেন্দ্র'}:
            running.append(render(template.get(1).value, []))
        elif name not in IGNORED:
            raise ValueError(f'unexpected header template: {template}')
    head = ' '.join(part.replace('\ufeff', '').strip() for part in running if part.strip())
    if head and str(folio).translate(DIGITS) not in head.split():
        raise ValueError(f'printed folio mismatch: {head!r}, expected {folio}')
    footnotes = []
    body = render(code, footnotes)
    text = '\n'.join([head, body, *footnotes]).replace('\ufeff', '')
    lines = [' '.join(line.lstrip(':').split()) for line in text.splitlines() if line.strip(': \t')]
    return normalize('NFC', '\n'.join(lines)) + '\n'


def stage(sources, output):
    results = extension.gt.RESULTS
    rows = extension.read(results / extension.NAME, common.read_jsonl(results / 'manifest.jsonl'))
    approved = {r['page_id']: r for r in rows if r['stratum'] == 'N11'}
    output.mkdir(parents=True, exist_ok=True)
    draw = []
    for key, book in BOOKS.items():
        pdf = sources / f'{key}.pdf'
        if sha256(pdf.read_bytes()).hexdigest() != book['sha256']:
            raise ValueError(f'changed scan: {pdf}')
        revisions = json.loads((sources / f'{key}.selected.json').read_text(encoding='utf-8'))
        if [entry['leaf'] for entry in revisions] != book['leaves']:
            raise ValueError(f'changed draw: {key}')
        for entry in revisions:
            leaf = entry['leaf']
            expected = f"পাতা:{book['file']}/{str(leaf).translate(DIGITS)}"
            if entry['title'] != expected:
                raise ValueError(f"{entry['revision']}: expected {expected}")
            stem = output / f'{key}-{leaf:03}'
            image = stem.with_suffix('.png')
            truth = stem.with_suffix('.txt')
            reference = truth_for(entry['wikitext'], leaf - book['offset'])
            if not re.search(r'[\u0985-\u09b9]', reference):
                raise ValueError(f'{stem.name}: missing Bengali transcription')
            frozen = approved[stem.name]
            permalink = f"https://bn.wikisource.org/wiki/Special:PermanentLink/{entry['revision']}"
            if frozen['item_url'] != permalink or sha256(reference.encode()).hexdigest() != frozen['truth_sha256']:
                raise ValueError(f'{stem.name}: reference differs from the published revision')
            truth.write_text(reference, encoding='utf-8')
            run(['pdftoppm', '-f', str(leaf), '-l', str(leaf), '-singlefile', '-png',
                 '-scale-to-x', '1280', '-scale-to-y', '-1', str(pdf), str(stem)], check=True)
            with Image.open(image) as scan:
                scan.load()
                if scan.width != 1280 or scan.height < scan.width:
                    raise ValueError(f'unexpected image dimensions: {image}')
            commons = 'https://commons.wikimedia.org/wiki/File:' + quote(book['file'].replace(' ', '_'))
            draw.append(dict(
                stratum='N11', source='bn-wikisource-verified-print', page_id=stem.name,
                collection=book['title'],
                item_url=permalink,
                licence=(f"Scan: Digital Library of India {book['dli']}, uploaded by Jayantanth "
                         f"to Wikimedia Commons (public domain), {commons}. "
                         "Transcription: Bengali Wikisource contributors, CC BY-SA 4.0 "
                         "(https://creativecommons.org/licenses/by-sa/4.0/), flattened for scoring."),
                convention=CONVENTION, contamination=CONTAMINATION, publish_image=True,
                language='Bengali', script='Beng', era=book['era'], kind=book['kind'], over_cap=False,
                image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    (output / 'draw.jsonl').write_text(''.join(json.dumps(row, ensure_ascii=False) + '\n' for row in draw),
                                      encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('sources', type=Path)
    parser.add_argument('output', type=Path)
    arguments = parser.parse_args()
    stage(arguments.sources, arguments.output)
