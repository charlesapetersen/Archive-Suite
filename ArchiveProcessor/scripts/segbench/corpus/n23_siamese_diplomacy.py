"""Reconstruct 40 Thai diplomatic print pages from a pinned DjVu and Wikisource receipts."""
import argparse
import html
import json
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image

import common as corpus


PAGES = range(9, 49)
FILE = 'Chotmaihet Rueang Thut Amerikan 2466.djvu'
SCAN = ('https://commons.wikimedia.org/w/index.php?'
        'title=File:Chotmaihet_Rueang_Thut_Amerikan_2466.djvu&oldid=1248026921')
SCAN_SHA256 = 'af604b877d9da19d1fbeb9550b24cd40e861c6f7d986fa75bd5d96e544aa5a66'
SOURCE = 'siamese-american-envoy-1923'
COLLECTION = 'Record Regarding the American Envoy · Bangkok, 1923'
LICENCE = ('1923 scan: public domain in Thailand and the United States '
           '(Wikimedia Commons file revision 1248026921); Thai Wikisource contributions: CC BY-SA 4.0.')
CONVENTION = ('Proofread Thai Wikisource text. Keep historical spelling, Thai folios, printed notes and '
              'lists. Flatten type styling and remove web navigation and spacing markup.')
THAI_DIGITS = str.maketrans('0123456789', '๐๑๒๓๔๕๖๗๘๙')


def thai_number(number):
    return str(number).translate(THAI_DIGITS)


def template(match):
    name, *fields = [part.strip() for part in match[1].split('|')]
    if name in {'ก', 'ข', 'ตตฉ'}:
        return fields[0]
    if name == 'รรลล':
        start = next((int(field.split('=', 1)[1]) for field in fields if field.startswith('เริ่ม=')), 1)
        entries = [field for field in fields if field and not field.startswith(('แบบ=', 'เริ่ม='))]
        return '\n'.join(f'{thai_number(n)} {entry}' for n, entry in enumerate(entries, start))
    if name in {'สต', 'รกออ', 'มปก'}:
        return ''
    if name == 'วว':
        return ' '
    raise ValueError(f'Unrecognized Thai Wikisource template: {name}')


def reference(raw, page):
    if '<pagequality level="3"' not in raw:
        raise ValueError(f'Page {page} lacks proofread Wikisource text')
    notes = re.findall(r'<ref>(.*?)</ref>', raw, flags=re.S)
    if len(notes) != {18: 1, 19: 1, 22: 2}.get(page, 0):
        raise ValueError(f'Unexpected number of printed notes on page {page}')
    for number, note in enumerate(notes, 1):
        raw = raw.replace(f'<ref>{note}</ref>', f' {thai_number(number)}', 1)
    text = re.sub(r'</?noinclude>|<pagequality [^>]+>', '\n', raw)
    text = re.sub(r'\{\{([^{}]+)\}\}', template, text)
    if any(mark in text for mark in ('{{', '}}', '[[', ']]', '<')):
        raise ValueError(f'Unresolved markup on page {page}')
    lines = [' '.join(line.split()) for line in html.unescape(text).splitlines()]
    separator = ', ' if page == 22 else ' '
    lines.extend(f'{thai_number(number)}{separator}{note}' for number, note in enumerate(notes, 1))
    return '\n'.join(line for line in lines if line) + '\n'


def stage(source, output, renderer):
    scan = source / 'record.djvu'
    if corpus.sha256(scan) != SCAN_SHA256:
        raise ValueError('The Commons DjVu does not match its frozen SHA-256')
    receipt = json.loads((source / 'pinned-references.json').read_text())
    revisions = {item['title']: item['revisions'][0] for item in receipt['query']['pages']}
    if len(revisions) != len(PAGES):
        raise ValueError('Expected 40 pinned Thai Wikisource revisions')
    output.mkdir(parents=True, exist_ok=True)
    draw, pairs = [], []
    with TemporaryDirectory(prefix='n23-render-', dir=output) as temp:
        ppm = Path(temp) / 'page.ppm'
        for page in PAGES:
            rev = revisions[f'หน้า:{FILE}/{page}']
            page_id = f'scan-{page:02d}'
            image = output / f'{page_id}.png'
            truth = image.with_suffix('.txt')
            subprocess.run([renderer, '-format=ppm', '-size=1920x4000', f'-page={page}', scan, ppm], check=True)
            with Image.open(ppm) as rendered:
                rendered.save(image, format='PNG')
            text = reference(rev['slots']['main']['content'], page)
            if sum('\u0e01' <= ch <= '\u0e5b' for ch in text) < 400:
                raise ValueError(f'Short Thai reference on page {page}')
            truth.write_text(text, encoding='utf-8')
            ref_url = f'https://th.wikisource.org/wiki/Special:PermanentLink/{rev["revid"]}'
            draw.append(dict(
                stratum='N23', source=SOURCE, page_id=page_id, item_url=f'{SCAN}&page={page}',
                collection=COLLECTION, licence=LICENCE, convention=CONVENTION,
                contamination='The edition and references are public. GPT training exposure is unknown.',
                script='Thai', language='Thai', era='Early 20th century (1923)',
                kind='Printed diplomatic records', over_cap=False, publish_image=True,
                reference_url=ref_url, image=str(image), truth=str(truth),
            ))
            pairs.append(dict(page_id=page_id, scan_page=page, reference_url=ref_url,
                              image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth)))
    corpus.write_jsonl(output / 'draw.jsonl', draw)
    corpus.write_jsonl(output / 'source-pairs.jsonl', pairs)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--renderer', default='ddjvu')
    stage(**vars(parser.parse_args()))
