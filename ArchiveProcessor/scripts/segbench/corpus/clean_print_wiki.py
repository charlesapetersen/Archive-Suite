"""Extract the second print batch from immutable Wikisource page revisions.

These functions have no image or reader input. In particular a missing header,
folio or footnote marker is never inferred from a page number or book.
"""
import json
import re
import unicodedata
from html import unescape
from urllib.parse import parse_qs, urlsplit

from bs4 import BeautifulSoup, Comment as HTMLComment, NavigableString, Tag as HTMLTag
import mwparserfromhell as mw
from mwparserfromhell.nodes import Comment, ExternalLink, Heading, HTMLEntity, Tag, Template, Text, Wikilink


DRAWS = ('E6', 'E7', 'E8', 'E9', 'E12', 'L10')
BLOCKS = {'br', 'div', 'h1', 'h2', 'h3', 'h4', 'li', 'p', 'section', 'tr'}


def source_page(inputs, page_id, title, revision):
    """Accept a saved Page view or a saved API revision object with rendered HTML."""
    html = inputs / f'{page_id}.html'
    if html.is_file():
        soup = BeautifulSoup(html.read_bytes(), 'html.parser')
        link = soup.select_one('#t-permalink a')
        query = parse_qs(urlsplit(link['href']).query) if link else {}
        found_title = query.get('title', [''])[0].replace('_', ' ')
        found_revision = query.get('oldid', [''])[0]
    else:
        response = json.loads((inputs / f'{page_id}.revision.json').read_bytes())
        saved_revision, = response['revisions']
        soup = BeautifulSoup(saved_revision['content'], 'html.parser')
        found_title, found_revision = response['title'], str(saved_revision['revid'])
    if (found_title, found_revision) != (title, str(revision)):
        raise ValueError(f'{page_id}: wrong page or revision')
    body = soup.select_one('.pagetext')
    if body is None or not soup.select_one('.prp-page-qualityheader.quality4'):
        raise ValueError(f'{page_id}: expected a validated Wikisource transcription')
    return body


def rendered_text(node):
    if isinstance(node, HTMLComment):
        return ''
    if not isinstance(node, HTMLTag):
        return str(node) if isinstance(node, NavigableString) else ''
    text = ''.join(rendered_text(child) for child in node.children)
    if node.name in BLOCKS:
        return '\n' + text + '\n'
    if node.name in {'td', 'th'}:
        return text + ' '
    return text


def normalized(text):
    lines = [' '.join(line.split()) for line in text.splitlines() if line.strip()]
    if not lines:
        raise ValueError('Empty page')
    return unicodedata.normalize('NFC', '\n'.join(lines)) + '\n'


def arabic(body):
    if body.select_one('sup.mw-ref, sup.reference, .mw-reference-text, .reference-text'):
        raise ValueError('Exclude pages with notes')
    for node in body.select('style, script, .mw-editsection, .mw-cite-backlink'):
        node.decompose()
    text = rendered_text(body).replace('\u2060', '')
    if len(text.strip()) < 300:
        raise ValueError('Missing Arabic body')
    return normalized(text)


def validated(raw):
    code = mw.parse(raw)
    levels = [str(tag.get('level').value) for tag in code.filter_tags() if tag.tag == 'pagequality']
    if levels != ['4']:
        raise ValueError('Expected a validated Wikisource revision')
    return code


ROMAN_HEADS = {'2': 'II', '3': 'III', '4': 'IV', '7': 'VII', '18': 'XVIII'}


def russian(raw):
    code = validated(raw)
    variants = [node for node in code.filter_templates(recursive=False)
                if str(node.name).strip() == 'ВАР']
    if not variants:
        raise ValueError('Expected a historical-spelling transcription')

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
            if name in {'right2', 'h2', 'h3'}:
                return '\n' + render(node.get(1).value) + '\n'
            if name == 'r':
                return ROMAN_HEADS[str(node.get(1).value).strip()]
            if name in {'акут', 'гравис', 'fsp'}:
                return {'акут': '\u0301', 'гравис': '\u0300', 'fsp': ' '}[name]
        raise ValueError('Unsupported Russian markup')

    # More than one historical/modern pair can occur where a chapter starts on the same leaf.
    text = '\n'.join(render(variant.get(1).value) for variant in variants)
    if len(text.strip()) < 200 or not any(letter in text for letter in 'ѣіъ'):
        raise ValueError('Missing pre-reform body text')
    return normalized(text)


FORMATTING = {'block center', 'c', 'δεξιά', 'right', 'smaller', 'xx-larger'}
ORNAMENTS = {'nop', 'αστεράκι', 'εικόνα', 'vgap', 'rule'}


def render_greek(code):
    """Read the text of the formatting templates and retain the printed side of sic."""
    parts = []
    for node in code.nodes:
        if isinstance(node, Text):
            parts.append(str(node))
        elif isinstance(node, Wikilink) and node.text is not None:
            parts.append(render_greek(node.text))
        elif isinstance(node, Template):
            name = str(node.name).strip()
            if name in FORMATTING or name == 'sic':
                parts.append(render_greek(node.get(1).value))
            elif name not in ORNAMENTS:
                raise ValueError(f'unexpected reference template {name}')
        elif isinstance(node, Tag):
            tag = str(node.tag)
            if tag in {'noinclude', 'section'}:
                continue
            if tag == 'br':
                parts.append('\n')
            elif tag in {'b', 'i', 'poem', 'dd'}:
                parts.append(render_greek(node.contents))
            else:
                raise ValueError(f'unexpected reference tag {tag}')
        else:
            raise ValueError(f'unexpected reference node {node!r}')
    return ''.join(parts).replace('⁂', '')


def greek(raw):
    code = validated(raw.replace('</br />', '<br />'))
    folios = [template for tag in code.filter_tags(recursive=False)
              if tag.tag == 'noinclude' for template in tag.contents.filter_templates()
              if str(template.name).strip() in {'c', 'κβ'}]
    body = render_greek(code)
    if folios:
        if len(folios) != 1:
            raise ValueError('Expected one folio')
        folio = folios[0]
        if folio.name == 'c':
            body = render_greek(folio.get(1).value) + '\n' + body
        else:
            body = body + '\n' + render_greek(folio.get(2).value)

    return normalized(body)


FORMAT_FIRST = {
    'ג', 'ק', 'קטן', 'גדול', 'קיצור', 'ב', 'רווח בין אותיות', 'שוליים', 'שולייםלמטה', 'SperrSchrift',
}
BLOCK_FIRST = {'מרכז', 'מ', 'צ'}
SKIP_TEMPLATES = {
    'Iwpage', 'Seitenstatus2', 'Zitierempfehlung', 'מיספור עברי', 'מיספור עברי-סוף', 'PRZU',
}


def read_reference(path, title, revision, page_id):
    receipt = json.loads(path.read_bytes())
    pinned, = receipt['revisions']
    if receipt['title'] != title or pinned['revid'] != revision:
        raise ValueError(f'{page_id}: wrong Wikisource page or revision')
    return pinned['slots']['main']['content']


def hebrew_block(raw):
    code = validated(raw.replace('</noinclude>==', '</noinclude>\n=='))

    def render(code):
        return ''.join(render_node(node) for node in code.nodes)

    def render_node(node):
        if isinstance(node, Text):
            return str(node)
        if isinstance(node, Comment):
            return ''
        if isinstance(node, HTMLEntity):
            return node.normalize()
        if isinstance(node, Heading):
            return '\n' + render(node.title) + '\n'
        if isinstance(node, Wikilink):
            return render(node.text if node.text is not None else node.title)
        if isinstance(node, Tag):
            tag = str(node.tag)
            if tag in {'noinclude', 'pagequality', 'section', 'קטע', 'references'}:
                return ''
            if tag == 'span' and node.has('style') and 'float:' in str(node.get('style').value):
                return render(node.contents) + ' '
            if tag in {'b', 'i', 'em', 'small', 'big', 'span', 'dd'}:
                return render(node.contents)
            if tag in {'div', 'center'}:
                return '\n' + render(node.contents) + '\n'
            if tag in {'br', 'hr'}:
                return '\n'
        if isinstance(node, Template):
            name = str(node.name).strip()

            def param(key):
                return render(node.get(key).value).strip()

            if name in FORMAT_FIRST:
                return param(1)
            if name in BLOCK_FIRST:
                return '\n' + param(1) + '\n'
            if name == 'כו':
                return '\n'.join(render(p.value).strip() for p in node.params) + '\n'
            if name in {'מח', 'דף ויקיפדיה'}:
                return param(2)
            if name == 'נוסח':
                return param('דפוס!')
            if name == 'LineCenterSize':
                return '\n' + param(3) + '\n'
            if name in {'ש', 'Linie'}:
                return '\n'
            if name in SKIP_TEMPLATES:
                return ''
        raise ValueError('Unsupported Hebrew or German markup')

    # Directional controls affect display only. Preserve the published punctuation.
    # Bilingual pages have an unpaired transclusion delimiter before Iwpage.
    body = render(code).replace('<noinclude>', '')
    return normalized(''.join(c for c in body if unicodedata.category(c) != 'Cf'))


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
        if name in {'noinclude', 'pagequality', 'section'}:
            return ''
        if name == 'ref':
            raise ValueError('Exclude annotated pages')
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
        if name in {'gap', 'nop', 'brace2'}:
            return ''
        if name in {'!', '參', '另2', 'small', 'center', 'x-larger', 'xxxx-larger', 'visible anchor'}:
            return plain(node.get(1).value)
        if name == 'section':
            return plain(node.get(2).value)
        if name in {'lsp', '多行合一', 'RunningHeader', 'left-right', '專'}:
            params = node.params[1:] if name == 'lsp' else node.params
            separator = ' ' if name in {'多行合一', 'RunningHeader', 'left-right'} else ''
            return separator.join(plain(param.value) for param in params)
        raise ValueError(f'Unexpected Wikisource template: {name}')
    return str(node)


def chinese(wikitext, issue, page, quality):
    if f'<pagequality level="{quality}"' not in wikitext or quality not in (3, 4):
        raise ValueError(f'{issue}/{page}: reference must be proofread or validated')
    # Page transclusions can split a proper-name marker across a scan boundary.
    wikitext = re.sub(r'<noinclude>(?:<pagequality[^>]*/>)?\{\{專\|</noinclude>', '{{專|', wikitext)
    wikitext = wikitext.replace('<noinclude>}}</noinclude>', '}}')
    text = unescape(plain(mw.parse(wikitext)))
    text = re.sub(r'-\{([^{}]*)\}-', r'\1', text)
    if any(markup in text for markup in ('{{', '}}', '[[', '<ref', '<noinclude', '-{')):
        raise ValueError(f'{issue}/{page}: residual Wikisource markup')
    minimum = 45 if issue == '16' and page >= 6 else 80
    if sum('\u3400' <= character <= '\u9fff' for character in text) < minimum:
        raise ValueError(f'{issue}/{page}: expected a substantive Han reference')
    return normalized(text)


def render_polish(code):
    """Keep the printed side of editorial corrections and page-break templates."""
    parts = []
    for node in code.nodes:
        if isinstance(node, Text):
            parts.append(str(node))
        elif isinstance(node, HTMLEntity):
            parts.append(node.normalize())
        elif isinstance(node, Wikilink) and not node.title.startswith('File:'):
            parts.append(render_polish(node.text if node.text is not None else node.title))
        elif isinstance(node, Template):
            name = str(node.name).strip().casefold()
            if name in {'korekta', 'c', 'rozstrzelony'}:
                parts.append(render_polish(node.get(1).value))
            elif name == 'pk':
                parts.append(render_polish(node.get(2).value))
            elif name == 'pp':
                parts.append(render_polish(node.get(1).value) + '-')
            elif name not in {'tab', 'skan zawiera grafikę', 'tns'}:
                raise ValueError(f'unexpected reference template {node}')
        elif isinstance(node, Tag):
            if node.tag == 'br':
                parts.append('\n')
            elif node.tag == 'i':
                parts.append(render_polish(node.contents))
            elif node.tag != 'noinclude':
                raise ValueError(f'unexpected reference tag {node}')
        else:
            raise ValueError(f'unexpected reference node {node}')
    return ''.join(parts)


def polish(raw):
    code = validated(raw)
    # Only the fiction edition supplies folios. Use the actual template argument.
    folios = [t for tag in code.filter_tags(recursive=False) if tag.tag == 'noinclude'
              for t in tag.contents.filter_templates(recursive=False) if t.name == 'c']
    if len(folios) > 1:
        raise ValueError('Ambiguous Polish folio')
    return normalized('\n'.join([render_polish(t.get(1).value) for t in folios] + [render_polish(code)]))


def reference(row, inputs, revisions):
    sid, page = row['stratum'], row['page_id']
    book = page.rsplit('-', 1)[0]
    leaf, filename = row['source_page'], row['source_filename']
    revision = int(row['reference_url'].rsplit('/', 1)[1])
    namespace = {'E6': 'صفحة', 'E7': 'Страница', 'E8': 'Σελίδα', 'E9': 'עמוד',
                 'E12': 'Page', 'L10': 'Strona'}[sid]
    title = f'{namespace}:{filename}/{leaf}'
    if sid == 'E6':
        return arabic(source_page(inputs, page, title, revision))
    if sid == 'E12':
        record = json.loads((inputs / 'reference-revisions.json').read_bytes())[str(revision)]
        if record['title'] != title:
            raise ValueError(f'{page}: wrong gazette page')
        return chinese(record['text'], book.split('-')[1], leaf, row['quality'])
    if sid in ('E8', 'L10'):
        found, raw = revisions(inputs / f'{book}.revisions.json')[revision]
        if found != title:
            raise ValueError(f'{page}: wrong revision title')
        return greek(raw) if sid == 'E8' else polish(raw)
    raw = read_reference(inputs / f'{page}.wiki.json', title, revision, page)
    if sid == 'E7':
        return russian(raw)
    text = hebrew_block(raw)
    if len(re.findall('[א-ת]', text)) < 80:
        raise ValueError(f'{page}: missing Hebrew body')
    if book == 'tapuah':
        german = int(row['german_reference_url'].rsplit('/', 1)[1])
        text += hebrew_block(read_reference(inputs / f'{page}.de.wiki.json',
                                            f'Seite:{filename}/{leaf}', german, page))
    return text
