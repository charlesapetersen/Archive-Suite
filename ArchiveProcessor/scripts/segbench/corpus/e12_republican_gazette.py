"""Rebuild the E12 page pairs from pinned PDFs and Wikisource revision receipts."""
import argparse
from html import unescape
import json
from pathlib import Path
import re
import subprocess

import mwparserfromhell
from mwparserfromhell.nodes import Comment, ExternalLink, Heading, Tag, Template, Wikilink
from PIL import Image

import common as corpus


TITLE = 'Provisional Government Gazette (臨時政府公報)'
SOURCE = 'nanjing-provisional-government-gazette'
COMMONS = 'https://commons.wikimedia.org/wiki/Special:PermanentLink/'
WIKISOURCE = 'https://zh.wikisource.org/wiki/Special:PermanentLink/'
CONVENTION = (
    'Traditional Han from right to left and top to bottom. Follow Wikisource sequence, '
    'punctuation and table transcription. Include readable running titles and folios, '
    'flatten formatting and omit editorial notes and markup.'
)
NUMBERS = ('零', '一', '二', '三', '四', '五', '六', '七', '八', '九', '十',
           '十一', '十二', '十三', '十四', '十五', '十六')


def plain(code):
    return ''.join(map(node_text, code.nodes))


def node_text(node):
    if isinstance(node, Comment):
        return ''
    if isinstance(node, Wikilink):
        return plain(node.text if node.text is not None else node.title)
    if isinstance(node, ExternalLink):
        return plain(node.title) if node.title is not None else ''
    if isinstance(node, Heading):
        return '\n' + plain(node.title) + '\n'
    if isinstance(node, Tag):
        name = str(node.tag)
        if name in {'noinclude', 'pagequality', 'ref', 'section'}:
            return ''
        if name == 'br':
            return '\n'
        contents = plain(node.contents)
        if name in {'li', 'dd', 'table', 'tr'}:
            return '\n' + contents + '\n'
        if name in {'td', 'th'}:
            return ' '.join(contents.split()) + ' '
        return contents
    if isinstance(node, Template):
        name = str(node.name).strip()
        if name in {'gap', 'nop', 'brace2', '漏字'}:
            return ''
        if name in {'!', '參', '另2', '校', 'small', 'center', 'x-larger', 'xxxx-larger', 'visible anchor'}:
            return plain(node.get(1).value)
        if name == 'section':
            return plain(node.get(2).value)
        if name in {'lsp', '多行合一', 'RunningHeader', 'left-right', '專'}:
            params = node.params[1:] if name == 'lsp' else node.params
            separator = ' ' if name in {'多行合一', 'RunningHeader', 'left-right'} else ''
            return separator.join(plain(param.value) for param in params)
        raise ValueError(f'Unexpected Wikisource template: {name}')
    return str(node)


def scan_furniture(issue, page):
    """Running text and archive folios checked against the four source PDFs."""
    if issue == '01':
        return '', f'({page + 2:03})'
    if issue == '02':
        section = '令示' if page < 5 else '電報'
        folio = f'{page + 26:0{3 if page < 5 else 4}}'
    elif issue == '11':
        folio = f'{page + 212:04}'
        if page == 13:
            return '', f'({folio})'
        if page >= 5:
            return f'臨時政府公報 第十一號 附錄 {NUMBERS[page - 4]}', f'({folio})'
        section = '令示' if page == 2 else '紀事'
    else:
        folio = f'{page + 320:04}'
        section = '雜報' if page == 12 else '令示'
        if page == 6:
            return '臨時政府公報 第十五號 附錄 第十六號 六', f'({folio})'
    return f'臨時政府公報 {section} 第{NUMBERS[int(issue)]}號 {NUMBERS[page]}', f'({folio})'


def reference(wikitext, issue, page, quality):
    if f'<pagequality level="{quality}"' not in wikitext or quality not in (3, 4):
        raise ValueError(f'{issue}/{page}: reference must be proofread or validated')
    # Page transclusions can split a proper-name marker across a scan boundary.
    wikitext = re.sub(r'<noinclude>(?:<pagequality[^>]*/>)?\{\{專\|</noinclude>', '{{專|', wikitext)
    wikitext = wikitext.replace('<noinclude>}}</noinclude>', '}}')
    text = unescape(plain(mwparserfromhell.parse(wikitext)))
    text = re.sub(r'-\{([^{}]*)\}-', r'\1', text)
    if any(markup in text for markup in ('{{', '}}', '[[', '<ref', '<noinclude', '-{')):
        raise ValueError(f'{issue}/{page}: residual Wikisource markup')
    minimum = 45 if issue == '16' and page >= 6 else 80
    if sum('\u3400' <= character <= '\u9fff' for character in text) < minimum:
        raise ValueError(f'{issue}/{page}: expected a substantive Han reference')
    body = '\n'.join(' '.join(line.split()) for line in text.splitlines() if line.strip())
    header, footer = scan_furniture(issue, page)
    # The running title is on the right of even pages and the left of odd pages.
    return '\n'.join(part for part in ((header, body, footer) if page % 2 == 0
                                      else (body, header, footer)) if part) + '\n'


def stage(source, output):
    editions = json.loads((source / 'editions.json').read_text())
    receipts = json.loads((source / 'reference-revisions.json').read_text())
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for edition in editions:
        issue = edition['issue']
        pdf = source / f'issue-{issue}.pdf'
        if corpus.sha256(pdf) != edition['sha256'] or edition['rights']['value'] != 'Public domain':
            raise ValueError(f'{pdf.name}: PDF digest or recorded rights differ')
        prefix = output / f'render-{issue}'
        subprocess.run(
            ['pdftoppm', '-f', str(edition['pages'][0][0]), '-l', str(edition['pages'][-1][0]),
             '-scale-to', '1900', '-png', str(pdf), str(prefix)], check=True
        )
        for page, quality, rev in edition['pages']:
            receipt = receipts[str(rev)]
            if receipt['title'] != f"Page:{edition['file']}/{page}":
                raise ValueError(f'{rev}: reference page does not match the scan')
            page_id = f'issue-{issue}-{page:02}'
            path = output / f'{SOURCE}__{page_id}'
            image, truth = path.with_suffix('.png'), path.with_suffix('.txt')
            (output / f'render-{issue}-{page:02}.png').replace(image)
            text = reference(receipt['text'], issue, page, quality)
            truth.write_text(text, encoding='utf-8')
            with Image.open(image) as scan:
                width, height = scan.size
            rows.append(dict(
                source=SOURCE, page_id=page_id, stratum='E12', collection=f'{TITLE}, no. {int(issue)}',
                item_url=COMMONS + str(edition['file_revision']), reference_url=WIKISOURCE + str(rev),
                source_page=page, source_pdf_sha256=edition['sha256'],
                era='1912', date=edition['date'], language='Chinese', script='Hant',
                kind='Gazette tables' if issue == '16' and page >= 6 else 'Gazette prose',
                convention=CONVENTION, licence='Public-domain 1912 Republic of China official gazette. '
                'Wikimedia Commons facsimile from the Legislative Yuan image system. '
                'Chinese Wikisource contributors, CC BY-SA 4.0, credited at the pinned revisions.',
                licence_permits_images=True, publish_image=False, over_cap=False,
                contamination='Public facsimile and references. See the E12 freeze audit for CHURRO-DS coverage.',
                image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
                truth_chars=len(text.strip()), width=width, height=height,
            ))
        for excess in output.glob(f'render-{issue}-*.png'):
            excess.unlink()
    if len(rows) != 40:
        raise ValueError('E12 must contain exactly 40 page pairs')
    corpus.write_jsonl(output / 'source-pairs.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
