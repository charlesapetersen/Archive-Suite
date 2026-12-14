"""Reconstruct N9 from pinned book facsimiles and validated Korean Wikisource revisions."""
import argparse
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import unicodedata

import mwparserfromhell
from mwparserfromhell.nodes import Comment, HTMLEntity, Tag, Template, Text
from PIL import Image

import common as C

BOOKS = {
    'kyemong': (
        '계몽편언해.pdf',
        '48efd73597322bceb61b0766c9c329d5ea9640e87e6b4c5d91160064453954ba',
        'Kyemongpyeon eonhae (啓蒙篇諺解), Kyujanggak GI40367_00',
        '1913', 'Woodblock book spread',
        'Kyujanggak Institute for Korean Studies, Seoul National University',
        {6: 431101, 7: 431102, 8: 431103, 9: 431104, 10: 431105, 11: 431132,
         12: 431130, 14: 431133, 16: 431150, 18: 431155},
    ),
    'geography': (
        '디구략론.djvu',
        '0da5b56774115caee6528da101e0f64dc9fbc2cf0bfe18fdd64f9571159f61e0',
        'Department of Education editorial bureau, Digu ryakron (地璆略論)',
        'c. 1897', 'Wooden movable-type geography textbook', 'National Library of Korea, KOL000003522',
        {2: 432531, 7: 432558, 8: 432559, 12: 432524, 15: 432527, 20: 432532,
         25: 432537, 30: 432543, 35: 432548, 41: 432555},
    ),
    'reader': (
        '보통학교학도용 국어독본 권2.djvu',
        'eed7e54f17b7a6a1b730a64dcf0ccd94d46802cd893eb00fc543b2bb35ede8a0',
        'Department of Education, Botong hakgyo hakdoyong gugeo dokbon, vol. II',
        '1909', 'Printed elementary reader', 'National Hangeul Museum, item 9302',
        {7: 469157, 11: 469109, 15: 469159, 20: 469016, 25: 469021, 30: 469165,
         40: 469123, 45: 469129, 55: 469141, 63: 469091},
    ),
    'friend': (
        '최남선 불상한 동무(1912).pdf',
        '24700e4651d7e1a3c80ecf32615996c334bd93a29f3c913be6990759960a6998',
        'Ouida, Bulsanghan dongmu (A Dog of Flanders), trans. Choe Nam-seon, Sinmungwan, fifth edition',
        '1923', 'Printed translated novella', 'National Library of Korea, CNTS-00076805934',
        {13: 464730, 20: 464780, 25: 464786, 30: 464791, 35: 464844, 45: 464852,
         50: 464860, 60: 464874, 70: 464943, 80: 464953},
    ),
}
CONVENTION = (
    'Read vertical columns from right to left. Preserve published historical Hangul, Hanja, '
    'punctuation, printed headings and page-break fragments. Exclude Wiki and scanning apparatus. '
    'Score with extension-v1.'
)
BOOK_CONVENTIONS = {
    'kyemong': 'Read the right leaf first. Include the small Hangul readings and omit the gutter marks.',
    'geography': 'Place small Hanja glosses immediately after their Hangul words, without added parentheses.',
    'reader': 'Read the framed main leaf and its folio. Omit visible fragments of the facing leaf.',
    'friend': 'Include the printed Arabic page number and omit ornamental section breaks and emphasis dots.',
}
CONTAMINATION = (
    'CHURRO-DS pinned release: source IDs, East Asian text and dev/test images checked. '
    'See the N9 freeze audit for coverage and matches.'
)
FORMAT_FIRST = {'크게', '작게', '굵게', 'sic', '드러냄표'}
SKIP_TEMPLATES = {'왼쪽 여백/s', '왼쪽 여백/e', '내어쓰기/시작', '내어쓰기/끝', 'nop', 'upe', '문단 그림'}
GEO_FOLIOS = {2: '一', 8: '四', 12: '六', 20: '十', 30: '十五'}
READER_FOLIOS = {
    11: '五', 15: '九', 20: '十四', 25: '十九', 30: '二十四',
    40: '三十四', 45: '三十九', 55: '四十九', 63: '五十七',
}
HANGUL = re.compile(r'[\u1100-\u11ff\u3130-\u318f\ua960-\ua97f\uac00-\ud7ff]')
HANJA = re.compile(r'[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\U00020000-\U000323af]')


def read_reference(path, title, revision):
    receipt = json.loads(path.read_bytes())
    pinned, = receipt['revisions']
    if receipt['title'] != title or pinned['revid'] != revision:
        raise ValueError(f'{path}: wrong Wikisource page or revision')
    return pinned['slots']['main']['content']


def extract_truth(raw, page_id):
    statuses = re.findall(r'<pagequality level="([0-4])"[^>]*/>', raw)
    if statuses != ['4']:
        raise ValueError(f'{page_id}: expected a validated Wikisource revision')
    body = re.sub(r'<noinclude>.*?</noinclude>', '', raw, flags=re.S)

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
            if tag in {'b', 'i', 'dd'}:
                return render(node.contents)
            if tag == 'br':
                return '\n'
        if isinstance(node, Template):
            name = str(node.name).strip()

            def param(index):
                return render(node.get(index).value).strip()

            if name in FORMAT_FIRST:
                return param(1)
            if name == '아랫주':
                return param(1) + param(2)
            if name == '왼쪽 여백':
                return param(2)
            if name == '공백':
                return ' '
            if name in SKIP_TEMPLATES:
                return ''
        raise ValueError(f'{page_id}: unsupported reference markup {node!s}')

    text = render(mwparserfromhell.parse(body))
    text = ''.join(c for c in text if unicodedata.category(c) != 'Cf')
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    return unicodedata.normalize('NFC', '\n'.join(lines))


def restore_folio(book, leaf, text):
    if book == 'geography':
        if leaf in GEO_FOLIOS:
            return text + '\n地璆略論 ' + GEO_FOLIOS[leaf]
        return '地璆略論\n' + text
    if book == 'reader' and leaf in READER_FOLIOS:
        return text + '\n' + READER_FOLIOS[leaf]
    if book == 'friend':
        return text + f'\n—({leaf - 11})—'
    return text


def render_image(facsimile, leaf, image):
    if facsimile.suffix == '.pdf':
        subprocess.run(['pdftoppm', '-f', str(leaf), '-l', str(leaf), '-png', '-singlefile',
                        '-scale-to-x', '1280', '-scale-to-y', '-1', str(facsimile),
                        str(image.with_suffix(''))], check=True)
    else:
        raster = subprocess.check_output(['ddjvu', '-format=ppm', '-size=1280x4096',
                                          f'-page={leaf}', str(facsimile), '-'])
        with Image.open(BytesIO(raster)) as scan:
            scan.save(image)


def restore(inputs, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for key, (filename, checksum, collection, era, kind, credit, pages) in BOOKS.items():
        facsimile = inputs / (key + Path(filename).suffix)
        if C.sha256(facsimile) != checksum:
            raise ValueError(f'{facsimile}: differs from the audited facsimile')
        for leaf, revision in pages.items():
            page_id = f'{key}-{leaf:03}'
            raw = read_reference(inputs / f'{page_id}.wiki.json', f'페이지:{filename}/{leaf}', revision)
            body = extract_truth(raw, page_id)
            if len(HANGUL.findall(body)) < 40:
                raise ValueError(f'{page_id}: missing Korean text')
            script = 'Kore' if HANJA.search(body) else 'Hang'
            text = restore_folio(key, leaf, body)
            truth = output / f'{page_id}.txt'
            truth.write_text(text + '\n', encoding='utf-8')
            image = output / f'{page_id}.png'
            render_image(facsimile, leaf, image)
            rows.append(dict(
                source='ko-wikisource-verified-print', stratum='N9', page_id=page_id, collection=collection,
                item_url=f'https://ko.wikisource.org/wiki/Special:PermanentLink/{revision}',
                language='Korean', script=script, era=era, kind=kind,
                licence=f'Scan: {credit} via Wikimedia Commons (public domain). '
                        'Transcription: Korean Wikisource contributors (CC BY-SA 4.0).',
                convention=f'{CONVENTION} {BOOK_CONVENTIONS[key]}', contamination=CONTAMINATION,
                publish_image=True, over_cap=False, image=str(image.resolve()), truth=str(truth.resolve()),
            ))
    C.write_jsonl(output / 'draw.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('inputs', type=Path, help='cached facsimiles and pinned Wikisource revision receipts')
    parser.add_argument('output', type=Path, help='cache directory for page pairs and the draw')
    args = parser.parse_args()
    restore(args.inputs, args.output)
