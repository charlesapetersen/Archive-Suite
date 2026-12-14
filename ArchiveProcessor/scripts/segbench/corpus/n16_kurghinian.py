"""Stage N16 from a pinned Commons PDF and Armenian Wikisource revision receipt."""
from hashlib import sha256
import html
import json
from pathlib import Path
import re
import subprocess
import sys
import unicodedata

import common as corpus


PDF_SHA256 = '3727fb749aa67987acd46f2410b4eb384543bc4bf27370f555f4d67432810a88'
TITLE = 'Շուշանիկ Կուրղինյան - Արշալոյսի Ղօղանջներ Պրակ Ա.pdf'
SOURCE = 'kurghinian-dawn-bells'
PAGE_NUMBERS = range(4, 44)
CONVENTION = (
    'Armenian Wikisource verse and headings in printed order. Retain the published spelling, '
    'restore the printed folio number at the end and omit proofing markup and ornamental rules.'
)
LICENCE = (
    'National Library of Armenia facsimile via Wikimedia Commons (public domain, PD-old-70); '
    'Armenian Wikisource contributors, pinned page revision (CC BY-SA 4.0).'
)


def reference(markup, number):
    quality = re.findall(r'<pagequality level="([34])"[^>]*/>', markup)
    if len(quality) != 1:
        raise ValueError(f'PDF page {number}: expected a proofread or validated revision')
    body = re.sub(r'<noinclude>.*?</noinclude>', '', markup, flags=re.S)
    body = re.sub(r'</?poem>|\{\{rule\|6em\}\}', '', body)
    body = unicodedata.normalize('NFC', html.unescape(body))
    if re.search(r'\{\{|\[\[|</?\w', body) or len(re.findall(r'[Ա-Ֆա-և]', body)) < 60:
        raise ValueError(f'PDF page {number}: unsupported markup or incomplete reference')
    lines = [line.strip() for line in body.splitlines()]
    text = '\n'.join(lines).strip()
    return re.sub(r'\n{3,}', '\n\n', text) + f'\n\n{number - 1}\n'


def stage(pdf, revisions, output):
    if sha256(pdf.read_bytes()).hexdigest() != PDF_SHA256:
        raise ValueError('The Commons PDF does not match the pinned edition')
    pages = {page['title']: page for page in json.loads(revisions.read_bytes())['query']['pages']}
    output.mkdir(parents=True, exist_ok=True)
    subprocess.run(['pdftoppm', '-f', str(PAGE_NUMBERS.start), '-l', str(PAGE_NUMBERS.stop - 1),
                    '-r', '144', '-png', str(pdf), str(output / 'page')], check=True)
    draw = []
    for number in PAGE_NUMBERS:
        title = f'Էջ:{TITLE}/{number}'
        pinned, = pages[title]['revisions']
        truth = output / f'page-{number:02d}.txt'
        truth.write_bytes(reference(pinned['slots']['main']['content'], number).encode('utf-8'))
        draw.append(dict(
            stratum='N16', source=SOURCE, collection='Shushanik Kurghinian, The Bells of Dawn, fascicle I',
            page_id=f'dawn-bells-{number:02d}', item_url=f"https://hy.wikisource.org/wiki/Special:PermanentLink/{pinned['revid']}",
            licence=LICENCE, convention=CONVENTION,
            contamination='Public edition and references. See the N16 freeze audit for CHURRO-DS coverage.',
            publish_image=True, script='Armn', language='Armenian', era='1907',
            kind='Printed poetry', over_cap=False, image=str(output / f'page-{number:02d}.png'), truth=str(truth),
        ))
    corpus.write_jsonl(output / 'draw.jsonl', draw)


if __name__ == '__main__':
    stage(*map(Path, sys.argv[1:]))
