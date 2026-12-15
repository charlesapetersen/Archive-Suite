"""Reproduce the readmitted print draws from publisher files, offline.

The reviewed manifest selects pages. Neither old derived text nor OCR replies
are inputs. The only use of the facsimile is to reproduce the image hash.
"""
import argparse
from functools import lru_cache
from hashlib import sha256
from html import unescape
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import unicodedata
from urllib.parse import parse_qs, unquote, urlsplit
import xml.etree.ElementTree as ET

from bs4 import BeautifulSoup
import mwparserfromhell
from mwparserfromhell.nodes import Comment, Heading, HTMLEntity, Tag, Template, Text, Wikilink
from PIL import Image

import clean_print_wiki as wiki
import common
import extension_manifest as manifest


BLOCKS = {'caption', 'cell', 'div', 'head', 'hsep', 'item', 'list', 'p', 'table'}
OMIT = {'note', 'handwritten', 'stamped'}


def ephemera(xml, source_id):
    root = ET.fromstring(xml)
    identity = root.findtext('teiheader/filedesc/titlestmt/amid')
    if identity not in {f'rbpe-{source_id}', f'rbpe01-{source_id}'}:
        raise ValueError(f'Unexpected Library of Congress identity for {source_id}.')
    text = root.find('text')
    if [page.get('entity') for page in text.findall('pageinfo/controlpgno')] != ['p001dr']:
        raise ValueError(f'{source_id} is not a single image with a matching reference.')
    body = text.find('body')
    if any(node.tag in {'omit', 'gap'} for node in body.iter()):
        raise ValueError(f'{source_id} contains omitted content.')

    def printed(node):
        if node.tag in OMIT or (node.tag == 'add' and node.get('place') == 'margin'):
            return ''
        if node.tag == 'lb':
            return '\n'
        content = (node.text or '') + ''.join(printed(child) + (child.tail or '') for child in node)
        return f' {content} ' if node.tag in BLOCKS else content

    content = ' '.join(printed(body).split())
    if len(content) < 400:
        raise ValueError(f'{source_id} has insufficient printed coverage.')
    return content + '\n'


def plain(code):
    return ''.join(node_text(node) for node in code.nodes)


def node_text(node):
    if isinstance(node, Comment):
        return ''
    if isinstance(node, Wikilink):
        return plain(node.text if node.text is not None else node.title)
    if isinstance(node, Heading):
        return '\n' + plain(node.title) + '\n'
    if isinstance(node, Tag):
        name = str(node.tag)
        if name in {'noinclude', 'pagequality', 'section'}:
            return ''
        if name == 'br':
            return '\n'
        contents = plain(node.contents)
        if name == 'ref':
            raise ValueError('Exclude pages with footnotes')
        if name in {'tr', 'table', 'li'}:
            return '\n' + contents + '\n'
        if name in {'th', 'td'}:
            return ' '.join(contents.split()) + ' '
        return contents
    if isinstance(node, Template):
        name = str(node.name).strip()
        if name in {'línea', 'nop', 'np', 'npt', 'brecha', 'ts', 'Asterismo', 'listaref'}:
            return ' '
        if name in {'ae', 'oe', 'ditto'}:
            return {'ae': 'æ', 'oe': 'œ', 'ditto': '»'}[name]
        if name in {'c', 'd', 'bc', 'menor', 'x-menor', 'may', 'sc'}:
            contents = plain(node.get(1).value)
            return '\n' + contents + '\n' if name in {'c', 'd'} else contents
        raise ValueError(f'Unexpected Wikisource template {name!r}')
    return str(node)


def spanish(wikitext, folio):
    header = f'{{{{c|— {folio} —}}}}'
    if '<pagequality level="4"' not in wikitext or header not in wikitext.split('</noinclude>', 1)[0]:
        raise ValueError(f'{folio}: expected a validated reference with its printed folio')
    # Wikisource's page-only sections include the inventory headers and carry totals.
    # Remove the transclusion controls before parsing the complete tables.
    page_text = re.sub(r'</?noinclude>|<pagequality[^>]+>', '', wikitext)
    text = unescape(plain(mwparserfromhell.parse(page_text)))
    text = unicodedata.normalize('NFC', text.replace('\u00ad', ''))
    lines = [' '.join(line.split()) for line in text.splitlines()]
    result = '\n'.join(line for line in lines if line) + '\n'
    if re.search(r'\{[|{]|[|}]\}|\[\[|<\w|\|\|', result) or len(result) < 700:
        raise ValueError(f'{folio}: incomplete reference or remaining markup')
    return result


MARKER = re.compile(r'<span class="pageNum" id="pb(\d+)">\[<a [^>]+>\1</a>\]</span>')


def eligible_pages(html):
    # Gutenberg rearranges facing pages into parallel columns. Keep the Hawaiian
    # cells in document order and cut at the original Hawaiian page breaks.
    doc = BeautifulSoup(html, 'html.parser')
    for node in doc.select('td.second[lang="haw"] .lineNum'):
        node.decompose()
    hawaiian = '\n'.join(cell.decode_contents() for cell in doc.select('td.second[lang="haw"]'))
    segments = MARKER.split(hawaiian)
    for index in range(1, len(segments) - 2, 2):
        page, fragment, following = int(segments[index]), segments[index + 1], int(segments[index + 2])
        if page % 2 != 1 or following != page + 2:
            continue
        fragment = re.sub(r'</(?:p|h[2-6])>|<br\s*/?>', '\n', fragment)
        body = BeautifulSoup(fragment, 'html.parser')
        if body.select_one('.corr, .sic, .noteRef, .line, .figure, table, img'):
            continue
        reference = unicodedata.normalize('NFC', ' '.join(body.get_text().split()))
        if len(reference) >= 1200:
            yield page, reference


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


def thai(raw, page):
    if '<pagequality level="3"' not in raw:
        raise ValueError(f'Page {page} lacks proofread Wikisource text')
    if '<ref>' in raw:
        raise ValueError('Exclude pages with footnotes')
    text = re.sub(r'</?noinclude>|<pagequality [^>]+>', '\n', raw)
    text = re.sub(r'\{\{([^{}]+)\}\}', template, text)
    if any(mark in text for mark in ('{{', '}}', '[[', ']]', '<')):
        raise ValueError(f'Unresolved markup on page {page}')
    lines = [' '.join(line.split()) for line in unescape(text).splitlines()]
    return '\n'.join(line for line in lines if line) + '\n'


def page_truth(soup, book, number):
    body = soup.select_one('.pagetext .mw-parser-output')
    if book == 'vigoni':
        header = body.select_one('table.ri')
        fields = [cell.get_text(strip=True) for cell in header.select('td')]
    else:
        header = body.find('div', style='position:relative')
        fields = [] if header is None else [
            cell.get_text(strip=True) for cell in header.find_all('div', recursive=False)]
        # The French running-head template puts the folio first in HTML even on rectos.
        if book == 'alhaiza' and number % 2:
            fields.reverse()
    if header:
        if str(number) not in fields:
            raise ValueError(f'{book} {number}: unexpected printed folio in reference')
        header.decompose()

    for node in body.select('style, script, .mw-editsection, .mw-cite-backlink'):
        node.decompose()
    if body.select_one('sup.reference, sup.mw-ref, .reference-text, .mw-reference-text'):
        raise ValueError('Exclude pages with footnotes')
    for node in body.select('h2, h3, h4, div, li, p, section, br'):
        node.insert_before('\n')
        node.insert_after('\n')
    text = '\n'.join([' '.join(fields), body.get_text()])
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    return unicodedata.normalize('NFC', '\n'.join(lines)) + '\n'


def german_revision(path, filename, revision):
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


@lru_cache
def verified(path, digest):
    if common.sha256(path) != digest:
        raise ValueError(f'{path}: source hash mismatch')
    return path


@lru_cache
def hawaiian(html):
    pairs = list(eligible_pages(html.read_text(encoding='utf-8')))
    if len(dict(pairs)) != len(pairs):
        raise ValueError('Duplicate page break')
    return dict(pairs)


@lru_cache
def revisions(path):
    return {rev['revid']: (page['title'], rev['slots']['main']['content'])
            for page in json.loads(path.read_bytes())['query']['pages'] for rev in page['revisions']}


def reference(row, inputs):
    sid, page = row['stratum'], row['page_id']
    if sid in wiki.DRAWS:
        return wiki.reference(row, inputs, revisions)
    if sid == 'E2':
        key = row['source_id']
        xml = verified(inputs / f'{key}.xml', row['reference_xml_sha256'])
        return ephemera(xml.read_bytes(), key)
    if sid == 'L14':
        html = verified(inputs / 'fornander-v1.html', row['reference_html_sha256'])
        return hawaiian(html)[row['printed_page']] + '\n'

    revision = int(row['reference_url'].rsplit('/', 1)[1])
    if sid == 'E5':
        raw = german_revision(inputs / f'{page}.wiki.json', row['source_filename'], revision)
        return extract_body(raw, page) + '\n'
    if sid == 'E4':
        soup = BeautifulSoup((inputs / f'{page}.html').read_bytes(), 'html.parser')
        book, number = page.split('-')
        filename = row['source_filename'].replace(' ', '_')
        leaf = row['source_page']
        namespace = 'Pagina' if book == 'vigoni' else 'Page'
        permalink = parse_qs(urlsplit(soup.select_one('#t-permalink a')['href']).query)
        scan_path = unquote(urlsplit(soup.select_one('.prp-page-image img')['src']).path)
        if (permalink.get('oldid') != [str(revision)] or permalink.get('title') != [f'{namespace}:{filename}/{leaf}']
                or f'/{filename}/page{leaf}-' not in scan_path
                or not soup.select_one('.prp-page-qualityheader.quality4')):
            raise ValueError(f'{page}: wrong leaf or revision, or missing validation')
        return page_truth(soup, book, int(number))
    if sid == 'L13':
        issue = page.split('-')[1].upper()
        title, raw = revisions(inputs / f'pinned-{issue}.json')[revision]
        if not title.startswith(f'Página:Revista del Jardín Zoológico de Buenos Ayres (Tomo I. Entrega {issue},') \
                or not title.endswith(f'.pdf/{row["source_page"]}'):
            raise ValueError(f'{page}: wrong Spanish revision title')
        return spanish(raw, row['printed_folio'])
    if sid == 'N23':
        title, raw = revisions(inputs / 'pinned-references.json')[revision]
        if title != f'หน้า:Chotmaihet Rueang Thut Amerikan 2466.djvu/{row["source_page"]}':
            raise ValueError(f'{page}: wrong Thai revision title')
        return thai(raw, row['source_page'])
    raise ValueError(f'Unknown draw {sid}')


def render(row, inputs, stem):
    sid = row['stratum']
    if sid in ('E2', 'E5'):
        name = row['source_id'] if sid == 'E2' else row['page_id']
        image = stem.with_suffix('.jpg')
        image.write_bytes(verified(inputs / f'{name}.jpg', row['image_sha256']).read_bytes())
        return image
    leaf = str(row['source_page'])
    image = stem.with_suffix('.png')
    if sid in wiki.DRAWS and row['source_filename'].endswith('.pdf'):
        book = row['page_id'].rsplit('-', 1)[0]
        pdf = verified(inputs / f'{book}.pdf', row['source_pdf_sha256'])
        command = ['pdftoppm', '-singlefile', '-f', leaf, '-l', leaf]
        command += ['-scale-to', '1900'] if sid == 'E12' else ['-scale-to-x', '1280', '-scale-to-y', '-1']
        if sid == 'E8':
            with Image.open(BytesIO(subprocess.check_output([*command, pdf]))) as scan:
                scan.save(image)
        else:
            subprocess.run([*command, '-png', pdf, stem], check=True)
    elif sid in ('E4', 'N23', 'E8', 'L10'):
        book = row['page_id'].split('-')[0] if sid != 'N23' else 'record'
        size = '1280x4096' if sid != 'N23' else '1920x4000'
        djvu = verified(inputs / f'{book}.djvu', row['source_djvu_sha256'])
        ppm = subprocess.check_output(['ddjvu', '-format=ppm', f'-size={size}', f'-page={leaf}', djvu, '-'])
        with Image.open(BytesIO(ppm)) as scan:
            scan.save(image)
    else:
        if sid == 'L14':
            index = verified(inputs / 'scandata.xml', row['source_scandata_sha256'])
            scan = ET.parse(index).findall('.//page')[int(leaf) - 1]
            if (int(scan.attrib['leafNum']) != row['source_leaf']
                    or int(scan.findtext('pageNumber')) != row['printed_page']):
                raise ValueError(f'{leaf}: page mismatch')
            filename = 'fornander.pdf'
        else:
            filename = f"I_{row['page_id'].split('-')[1].upper()}.pdf"
        pdf = verified(inputs / filename, row['source_pdf_sha256'])
        subprocess.run(['pdftoppm', '-f', leaf, '-l', leaf, '-singlefile',
                        '-scale-to', str(row['height']), '-png', pdf, stem], check=True)
    return image


DRAWS = ('E2', 'E4', 'E5', 'L13', 'L14', 'N23')


def replay(stratum, inputs, stage):
    results = manifest.gt.RESULTS
    rows = manifest.read(results / manifest.NAME, common.read_jsonl(results / 'manifest.jsonl'), complete=True)
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    for row in rows:
        if row['stratum'] != stratum:
            continue
        stem = pages / f"{row['source']}__{row['page_id']}"
        truth = reference(row, inputs).encode('utf-8')
        if sha256(truth).hexdigest() != row['truth_sha256']:
            raise ValueError(f'{stem}: reference differs from reviewed text')
        if common.sha256(render(row, inputs, stem)) != row['image_sha256']:
            raise ValueError(f'{stem}: image differs from reviewed image')
        stem.with_suffix('.txt').write_bytes(truth)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stratum', choices=DRAWS + wiki.DRAWS)
    parser.add_argument('inputs', type=Path)
    parser.add_argument('stage', type=Path)
    replay(**vars(parser.parse_args()))
