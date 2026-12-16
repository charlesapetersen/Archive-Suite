"""Rebuild the third clean-print batch from published Wikisource revisions.

An audited historical manifest supplies page identities and image digests.
The facsimile is copied for scoring. No earlier derived reference is an input.
"""
import argparse
import html
import json
from pathlib import Path
import re
import shutil
import unicodedata
from urllib.parse import parse_qs, urlsplit

from bs4 import BeautifulSoup, Comment as HTMLComment, NavigableString, Tag as HTMLTag
import mwparserfromhell
from mwparserfromhell.nodes import Comment, HTMLEntity, Tag, Template, Text, Wikilink

import clean_print
import common
from ext_vision_sweep import _find_image


DRAWS = ('N8', 'N9', 'N16', 'N20')
RETIRED_SHA256 = '1cf74540012fec72efe8d0435ee6a7f39fcdcbce26c19476bc64cd553b1fdf67'
N8_SKIP = {'vaqaye-063', 'vaqaye-065', 'vaqaye-139'}
N20_SKIP = {'nicholas-145', 'nicholas-155', 'nicholas-156', 'nicholas-158'}
FA_DIGITS = str.maketrans('0123456789', '۰۱۲۳۴۵۶۷۸۹')
FA_EDITION = {
    'vaqaye': 'Rvznamh vghaye atfaghyh-shmarh hay 1 ta 35.pdf',
    'sharaf04': 'Sharaf 04 Rabi al thani 1300.pdf',
    'kalameh': 'رساله موسومه به یک کلمه - میرزا یوسف خان مستشارالدوله - مطبعه مبارکه شاهنشاهی.pdf',
    'farman': 'Fath Ali Shah Qajar Firman in Shikasta Nastaliq script January 1831.jpg',
}
KO_EDITION = {
    'kyemong': '계몽편언해.pdf',
    'geography': '디구략론.djvu',
    'reader': '보통학교학도용 국어독본 권2.djvu',
    'friend': '최남선 불상한 동무(1912).pdf',
}
HY_EDITION = 'Շուշանիկ Կուրղինյան - Արշալոյսի Ղօղանջներ Պրակ Ա.pdf'
TITLE = '1840-vocabulary of English and Tamil words compiled by Innocent Nicholas.pdf'
REMOVALS = 'style, script, link, .mw-editsection, .pagenum, .prp-pagequality, .wst-custom-rule'
RULE_CROP = {'Image': TITLE, 'Page': '7', 'bSize': '600', 'cWidth': '374',
             'cHeight': '15', 'oTop': '170', 'oLeft': '95', 'Description': '', 'annotations': ''}
FORMAT_FIRST = {'크게', '작게', '굵게', 'sic', '드러냄표'}
SKIP_TEMPLATES = {'왼쪽 여백/s', '왼쪽 여백/e', '내어쓰기/시작', '내어쓰기/끝', 'nop', 'upe', '문단 그림'}
HANGUL = re.compile(r'[\u1100-\u11ff\u3130-\u318f\ua960-\ua97f\uac00-\ud7ff]')


def persian(raw, page_id):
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
        raise ValueError(f'{page_id}: unsupported reference markup {type(node).__name__}')

    text = render(code)
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    if len(''.join(lines)) < 200 or not re.search('[پچژگکی]', text):
        raise ValueError(f'{page_id}: missing Persian body text')
    return unicodedata.normalize('NFC', '\n'.join(lines)) + '\n'


def korean(raw, page_id):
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
        raise ValueError(f'{page_id}: unsupported reference markup {type(node).__name__}')

    text = render(mwparserfromhell.parse(body))
    text = ''.join(c for c in text if unicodedata.category(c) != 'Cf')
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    return unicodedata.normalize('NFC', '\n'.join(lines)) + '\n'


def armenian(markup, number):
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
    return re.sub(r'\n{3,}', '\n\n', text) + '\n'


def ordered_text(node):
    if isinstance(node, HTMLComment):
        return ''
    if isinstance(node, NavigableString):
        return str(node)
    if not isinstance(node, HTMLTag):
        return ''
    if node.name == 'br':
        return '\n'
    if node.name == 'tr':
        cells = node.find_all(['th', 'td'], recursive=False)
        return '\n' + ' '.join(' '.join(ordered_text(cell).split()) for cell in cells) + '\n'
    contents = ''.join(map(ordered_text, node.children))
    if node.name in {'div', 'p', 'section', 'h2', 'h3', 'h4', 'li'}:
        return '\n' + contents + '\n'
    return contents


def tamil(path, number):
    page = BeautifulSoup(path.read_bytes(), 'html.parser')
    permalink = parse_qs(urlsplit(page.select_one('#t-permalink a')['href']).query)
    if permalink['title'] != [f'பக்கம்:{TITLE.replace(" ", "_")}/{number}']:
        raise ValueError(f'PDF page {number}: mismatched Wikisource page title')
    classes = set(page.select_one('.prp-page-qualityheader')['class'])
    if not classes & {'quality3', 'quality4'}:
        raise ValueError(f'PDF page {number}: reference is not proofread or validated')
    content = page.select_one('.pagetext')
    for element in content.select('.center[data-mw]'):
        parts = json.loads(element['data-mw']).get('parts', [])
        if len(parts) != 1 or not isinstance(parts[0], dict):
            continue
        template = parts[0].get('template', {})
        if template.get('target', {}).get('href') == './வார்ப்புரு:Css_image_crop':
            params = template['params']
            if all(params.get(key, {}).get('wt') == value for key, value in RULE_CROP.items()):
                element.decompose()
    for element in content.select(REMOVALS):
        element.decompose()
    if content.select_one('img, sup.reference'):
        raise ValueError(f'PDF page {number}: inspect image or editorial note before extraction')
    header = content.select_one('.wst-running-header')
    if str(number - 6) not in header.get_text(' ', strip=True).replace('\ufeff', '').split():
        raise ValueError(f'PDF page {number}: mismatched printed folio')
    body = unicodedata.normalize('NFC', ordered_text(content))
    body = body.replace('\ufeff', '').replace('\u2060', '').replace('\u00ad', '')
    lines = [' '.join(line.split()) for line in body.splitlines()]
    text = '\n'.join(line for line in lines if line) + '\n'
    if len(re.findall(r'[\u0b85-\u0bb9]', text)) < 100 or len(re.findall(r'[A-Za-z]', text)) < 100:
        raise ValueError(f'PDF page {number}: incomplete bilingual reference')
    return int(permalink['oldid'][0]), text


def wiki_page(source, page_id, revision, title):
    receipt = json.loads(source.read_bytes())
    pinned, = receipt['revisions']
    if receipt['title'] != title or pinned['revid'] != revision:
        raise ValueError(f'{page_id}: wrong Wikisource leaf or revision')
    return pinned['slots']['main']['content']


def reference(row, inputs):
    sid, page_id = row['stratum'], row['page_id']
    revision = int(row['item_url'].rsplit('/', 1)[1])
    work, _, leaf = page_id.rpartition('-')
    number = int(leaf)
    if sid == 'N8':
        source = inputs / f'{page_id}.wiki.json'
        filename = FA_EDITION[work]
        title = f'برگه:{filename}'
        if filename.endswith('.pdf'):
            title += '/' + str(number).translate(FA_DIGITS)
        text = persian(wiki_page(source, page_id, revision, title), page_id)
    elif sid == 'N9':
        source = inputs / f'{page_id}.wiki.json'
        title = f'페이지:{KO_EDITION[work]}/{number}'
        text = korean(wiki_page(source, page_id, revision, title), page_id)
        if len(HANGUL.findall(text)) < 40:
            raise ValueError(f'{page_id}: incomplete Korean body')
    elif sid == 'N16':
        source = inputs / 'pinned-revisions.json'
        title, markup = clean_print.revisions(source)[revision]
        if title != f'Էջ:{HY_EDITION}/{number}':
            raise ValueError(f'{page_id}: wrong Armenian leaf')
        text = armenian(markup, number)
    else:
        source = inputs / f'pinned-{number:03}.html'
        actual, text = tamil(source, number)
        if actual != revision:
            raise ValueError(f'{page_id}: wrong Tamil revision')
    return source, text


CONVENTIONS = {
    'N8': 'Published Persian Wikisource text, including headings already present. Keep the published order and punctuation.',
    'N9': 'Published Korean Wikisource body, retaining historical Hangul and Hanja. Omit running titles and folios in page metadata.',
    'N16': 'Published Armenian Wikisource body, preserving verse and headings. Omit ornamental rules and folios in page metadata.',
    'N20': 'Published Tamil Wikisource text, including bilingual pairs and published running heads. Omit decorative rules.',
}


def roots(cache, offload):
    tamil_root = offload / 'W52.bench-lang-script-expand-20261214-n20'
    return {**{sid: (cache / 'sources' / sid, cache / 'kept' / sid) for sid in DRAWS[:3]},
            'N20': (tamil_root / 'source', tamil_root / 'extension-v1' / 'kept' / 'N20')}


def stage(retired, cache, offload, output):
    clean_print.verified(retired, RETIRED_SHA256)
    locations = roots(cache, offload)
    rebuilt = []
    source_hashes = {}
    for row in common.read_jsonl(retired):
        sid, page_id = row['stratum'], row['page_id']
        if sid not in locations or page_id in N8_SKIP | N20_SKIP:
            continue
        inputs, images = locations[sid]
        stem = f"{row['source']}__{page_id}"
        image = _find_image(images, stem)
        clean_print.verified(image, row['image_sha256'])
        source, text = reference(row, inputs)
        if source not in source_hashes:
            source_hashes[source] = common.sha256(source)
        out = output / sid / 'pages'
        out.mkdir(parents=True, exist_ok=True, mode=0o700)
        shutil.copyfile(image, out / image.name)
        truth = out / (stem + '.txt')
        truth.write_text(text, encoding='utf-8')
        rebuilt.append(dict(
            row, convention=CONVENTIONS[sid], reference_source_sha256=source_hashes[source],
            truth_sha256=common.sha256(truth), truth_chars=len(''.join(text.split())),
        ))
    common.write_jsonl(output / 'manifest.jsonl', rebuilt)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('retired', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--cache', type=Path, default=common.CACHE / 'extension-v1')
    parser.add_argument('--offload', type=Path, default=Path('/Volumes/Archive Test/ArchiveSuiteRehearsal-offload'))
    args = parser.parse_args()
    stage(args.retired, args.cache, args.offload, args.output)
