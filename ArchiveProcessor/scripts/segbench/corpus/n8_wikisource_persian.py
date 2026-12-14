"""Reconstruct the frozen N8 Persian pages from pinned scans and validated revisions."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import unicodedata

import mwparserfromhell
from mwparserfromhell.nodes import Comment, HTMLEntity, Tag, Template, Text, Wikilink

import common as C

WIKISOURCE = 'https://fa.wikisource.org'
DIGITS = str.maketrans('0123456789', '۰۱۲۳۴۵۶۷۸۹')
BOOKS = {
    'vaqaye': (
        'Rvznamh vghaye atfaghyh-shmarh hay 1 ta 35.pdf',
        '7594ac912bfba1f54b1bc2d381f0e732e87237471c1cd391e258e2b55aa81286',
        "Vaqaye'-e Ettefaqiyeh, issues 10–29",
        'Qajar (1851)', 'Lithographed newspaper',
        "Ketabnak facsimile via Wikimedia Commons (public domain)",
        {63: 197993, 65: 198040, 68: 198015, 72: 198035, 73: 198038, 75: 198055,
         77: 198088, 80: 200611, 85: 199582, 88: 280847, 94: 200298, 98: 200621,
         107: 207913, 115: 207891, 122: 261831, 132: 268947, 139: 280848, 157: 281630},
    ),
    'sharaf04': (
        'Sharaf 04 Rabi al thani 1300.pdf',
        'd6dc2bd890e700e2f1466f84273cee7e6afba10cde365a380fe778d4e741edfb',
        'Sharaf, issue 4 (Rabi al-Thani 1300 AH)',
        'Qajar (1883)', 'Illustrated lithographed periodical',
        'University and State Library Bonn via Wikimedia Commons (public domain)',
        {2: 226303, 3: 282021, 4: 226306},
    ),
    'kalameh': (
        'رساله موسومه به یک کلمه - میرزا یوسف خان مستشارالدوله - مطبعه مبارکه شاهنشاهی.pdf',
        '2bca3cd11b0075b6e20a8787fae04a1d1ec6ae9a10faf63ead272e56faf9c09f',
        'Yek Kalameh, Yusof Khan Mostashar al-Dowleh (Imperial Press)',
        'Qajar (1907)', 'Letterpress pamphlet',
        'National Library and Archives of Iran via Wikimedia Commons (public domain)',
        {7: 283895, 8: 283896, 9: 283897, 11: 283899, 12: 283900, 13: 283901,
         14: 283902, 16: 283907, 17: 283908, 18: 283909, 19: 283910, 21: 283912,
         22: 283913, 23: 283914, 24: 283915, 27: 283918, 31: 283922, 33: 283924},
    ),
    'farman': (
        'Fath Ali Shah Qajar Firman in Shikasta Nastaliq script January 1831.jpg',
        '1111f15da1be8d47b6b39e9523e16ead84a9a598de2ecad57c6d999796ab225d',
        "Firman issued in the name of Fath 'Ali Shah Qajar (Met 1998.6)",
        'Qajar (1831)', 'Shikasta Nastaliq manuscript',
        'PHGCOM photograph of Metropolitan Museum of Art 1998.6 via Wikimedia Commons (CC BY-SA 3.0)',
        {1: 204710},
    ),
}
CONVENTION = (
    'Validated Persian Wikisource text in page reading order, right column before left. '
    'Preserve published historical spelling, original-script quotations, headings and legible original '
    'numbers. Drop Wiki apparatus, facsimile foliation, ornaments, stamps and seal impressions. '
    'Read Persian verse in couplet order. Score with extension-v1.'
)
CONTAMINATION = (
    'CHURRO-DS pinned release: identifiers, normalized related-language text and relevant dev/test '
    'images checked. See the N8 freeze audit for coverage and remaining training-data limits.'
)
# These original issue headers are visible in the scan and absent from the pinned wikitext.
VAQAYE_ISSUE_HEADERS = {63: 'نمره ۱۰', 65: 'نمره ۱۰', 139: 'نمره ۲۶'}


def extract_truth(raw, key, leaf):
    page_id = f'{key}-{leaf:03}'
    code = mwparserfromhell.parse(raw)
    statuses = [node for node in code.filter_tags() if str(node.tag) == 'pagequality']
    if len(statuses) != 1 or str(statuses[0].get('level').value) != '4':
        raise ValueError(f'{page_id}: expected a validated Wikisource revision')

    def render(code):
        return ''.join(render_node(node) for node in code.nodes)

    def render_node(node):
        if isinstance(node, Text):
            return str(node)
        if isinstance(node, Comment):
            return ''
        if isinstance(node, HTMLEntity):
            return node.normalize()
        if isinstance(node, Wikilink):
            if str(node.title).startswith(('پرونده:', 'File:')):
                return ''
            return render(node.text if node.text is not None else node.title)
        if isinstance(node, Tag):
            tag = str(node.tag)
            if tag == 'noinclude':
                return render(node.contents)
            if tag in {'pagequality', 'references'}:
                return ''
            if tag in {'table', 'tr', 'td'}:
                return '\n' + render(node.contents) + '\n'
            if tag in {'b', 'i'}:
                return render(node.contents)
        if isinstance(node, Template):
            name = str(node.name).strip()
            if name == 'RunningHeader':
                return render(node.get('میان').value) + '\n'
            if name == 'سصم':
                return '\n'.join(render(node.get(n).value) for n in (1, 2, 3)) + '\n'
            if name in {'ب', 'ب۱'}:
                return ' '.join(render(node.get(n).value) for n in (1, 2)) + '\n'
            if name == 'wdl':
                return render(node.get(2).value)
            if name in {'روخط', 'بزرگتر۱', 'بزرگتر۲', 'کذا'}:
                return render(node.get(1).value)
            if name in {'و', 'ود', 'وسط', 'چپ'}:
                return '\n' + render(node.get(1).value) + '\n'
            if name in {'شعر', 'پایان شعر', 'فاصله', 'ته', 'سخ', 'خطکش', 'فمخ'}:
                return '\n'
        raise ValueError(f'{page_id}: unsupported reference markup {node!s}')

    text = render(code)
    if key == 'vaqaye' and leaf in VAQAYE_ISSUE_HEADERS:
        text = VAQAYE_ISSUE_HEADERS[leaf] + '\n' + text
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    if len(''.join(lines)) < 200 or not re.search('[پچژگکی]', text):
        raise ValueError(f'{page_id}: missing Persian body text')
    return unicodedata.normalize('NFC', '\n'.join(lines)) + '\n'


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for key, (filename, checksum, collection, era, kind, credit, pages) in BOOKS.items():
        suffix = Path(filename).suffix
        facsimile = inputs / (key + suffix)
        if C.sha256(facsimile) != checksum:
            raise ValueError(f'{facsimile}: differs from the audited Commons facsimile')
        for leaf, revision in pages.items():
            page_id = f'{key}-{leaf:03}'
            receipt = json.loads((inputs / f'{page_id}.wiki.json').read_bytes())
            pinned, = receipt['revisions']
            expected = 'برگه:' + filename
            if suffix == '.pdf':
                expected += '/' + str(leaf).translate(DIGITS)
            if receipt['title'] != expected or pinned['revid'] != revision:
                raise ValueError(f'{page_id}: wrong Wikisource page or revision')
            raw = pinned['slots']['main']['content']
            truth = output / f'{page_id}.txt'
            truth.write_text(extract_truth(raw, key, leaf), encoding='utf-8')
            if suffix == '.pdf':
                image = output / f'{page_id}.png'
                subprocess.run(['pdftoppm', '-f', str(leaf), '-l', str(leaf), '-png', '-singlefile',
                                '-scale-to-x', '1280', '-scale-to-y', '-1', str(facsimile),
                                str(image.with_suffix(''))], check=True)
            else:
                image = output / f'{page_id}.jpg'
                shutil.copyfile(facsimile, image)
            rows.append(dict(
                source='fa-wikisource-verified-qajar', stratum='N8', page_id=page_id,
                collection=collection, item_url=f'{WIKISOURCE}/wiki/Special:PermanentLink/{revision}',
                language='Persian', script='Arab', era=era, kind=kind,
                licence=f'Scan: {credit}. Transcription: Persian Wikisource contributors (CC BY-SA 4.0).',
                convention=CONVENTION, contamination=CONTAMINATION, publish_image=True,
                over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='cached Commons facsimiles and pinned Wikisource revisions')
    parser.add_argument('output', type=Path, help='cache directory for scans, text references and the draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
