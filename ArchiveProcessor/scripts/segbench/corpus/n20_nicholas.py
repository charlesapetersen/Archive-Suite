"""Reconstruct N20 from the pinned Commons PDF and Tamil Wikisource HTML."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import unicodedata
from urllib.parse import parse_qs, urlsplit

from bs4 import BeautifulSoup, Comment, NavigableString, Tag

import common as corpus


PDF_SHA256 = '5654a818d193bdcbf10bd448e2867db4afaac84942de5d0903355f65c0b2c519'
TITLE = '1840-vocabulary of English and Tamil words compiled by Innocent Nicholas.pdf'
SOURCE = 'nicholas-tamil-vocabulary'
VOCABULARY = range(10, 30)
DIALOGUES = range(140, 160)
REMOVALS = 'style, script, link, .mw-editsection, .pagenum, .prp-pagequality, .wst-custom-rule'
RULE_CROP = {'Image': TITLE, 'Page': '7', 'bSize': '600', 'cWidth': '374',
             'cHeight': '15', 'oTop': '170', 'oLeft': '95', 'Description': '', 'annotations': ''}
# Restore pair order and page boundaries where the published transcription joins text.
CORRECTIONS = {
    '1645206': (('Bring the Table cloth, Spread it on the Table,\n'
                 'மேசை துப்பட்டியை கொண்டு வா. அதை விரித்து மேசையின் மேல் மூடு.',
                 'Bring the Table cloth,\nமேசை துப்பட்டியை கொண்டு வா.\n'
                 'Spread it on the Table,\nஅதை விரித்து மேசையின் மேல் மூடு.'),),
    '1645227': (('by burying numerous persons\n', 'by burying numerous persons who\n'),
                ('அடக்கம் பண்ணுகிறதின் மூலமாய்\n', 'அடக்கம் பண்ணுகிறதின் மூலமாய் அ\n')),
    '1645229': (('who departed this life,', 'departed this life,'),
                ('அவர் முன்னதாகவே', 'வர் முன்னதாகவே')),
    '1645334': (('It is good, but I do approve of the Texture.',
                 'It is good, but I do not approve of the Texture.'),),
}
CONVENTION = (
    'Retain English and Tamil in printed order. Read vocabulary entries row by row, English '
    'then Tamil. Read paired dialogue turns in the same order. Retain the running head and folio, '
    'and omit ornamental rules and dotted leaders. Correct visible pairing, folio breaks and a missing word.'
)
LICENCE = (
    'Innocent Nicholas (1840), Wikimedia Commons facsimile uploaded by Info-farmer '
    '(Public Domain Mark 1.0); Tamil Wikisource contributors, pinned revision (CC BY-SA 4.0).'
)


def ordered_text(node):
    if isinstance(node, Comment):
        return ''
    if isinstance(node, NavigableString):
        return str(node)
    if not isinstance(node, Tag):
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


def reference(path, number):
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
    revision, = permalink['oldid']
    for old, corrected in CORRECTIONS.get(revision, ()):
        if text.count(old) != 1:
            raise ValueError(f'PDF page {number}: pinned correction no longer applies')
        text = text.replace(old, corrected)
    return revision, text


def stage(pdf, references, output):
    if corpus.sha256(pdf) != PDF_SHA256:
        raise ValueError('The Commons PDF does not match the pinned edition')
    output.mkdir(parents=True, exist_ok=True)
    draw = []
    for pages, kind in ((VOCABULARY, 'Printed bilingual vocabulary'),
                        (DIALOGUES, 'Printed bilingual dialogues')):
        subprocess.run(['pdftoppm', '-f', str(pages.start), '-l', str(pages.stop - 1),
                        '-r', '144', '-png', str(pdf), str(output / 'scan')], check=True)
        for number in pages:
            revision, text = reference(references / f'pinned-{number:03}.html', number)
            truth = output / f'scan-{number:03}.txt'
            truth.write_text(text, encoding='utf-8')
            draw.append(dict(
                stratum='N20', source=SOURCE, collection='Innocent Nicholas, A Vocabulary of English and Tamil Words',
                page_id=f'nicholas-{number:03}', item_url=f'https://ta.wikisource.org/wiki/Special:PermanentLink/{revision}',
                licence=LICENCE, convention=CONVENTION,
                contamination='Public edition and references. See the N20 freeze audit for CHURRO-DS coverage.',
                publish_image=True, script='Taml+Latn', language='Tamil and English', era='1840', kind=kind,
                over_cap=False, image=str(output / f'scan-{number:03}.png'), truth=str(truth),
            ))
    corpus.write_jsonl(output / 'draw.jsonl', draw)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('pdf', type=Path)
    parser.add_argument('references', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    stage(args.pdf, args.references, args.output)
