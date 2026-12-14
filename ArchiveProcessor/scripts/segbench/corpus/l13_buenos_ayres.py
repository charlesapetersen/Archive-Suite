"""Rebuild L13 from the four pinned Commons PDFs and validated Wikisource revisions."""
import argparse
from html import unescape
import json
from pathlib import Path
import re
import subprocess
import unicodedata

import mwparserfromhell
from mwparserfromhell.nodes import Comment, Heading, Tag, Template, Wikilink
from PIL import Image

import common as corpus


TITLE = 'Revista del Jardín Zoológico de Buenos Ayres'
SOURCE = 'revista-jardin-zoologico-buenos-ayres'
COMMONS = 'https://commons.wikimedia.org/wiki/Special:PermanentLink/'
WIKISOURCE = 'https://es.wikisource.org/wiki/Special:PermanentLink/'
# Issue, first printed folio, first PDF page, Commons record, PDF SHA-256, reference revisions.
EDITIONS = (
    ('I', 5, 5, 1194438577, '64c4c4b824cddc3601bcb055c9e0886875b5a651d726d9d88c9db39a5ae6d684',
     (1024860, 1024865, 1024863, 1024866, 1024867, 1024868, 1024869, 1024870, 1024871, 1024872)),
    ('II', 46, 15, 1078554119, 'cf5728882cb32c3b482402c3af058066a628c7780986a09342d9f3eccd5f56d7',
     (1025724, 1025728, 1025730, 1537596, 1025738, 1025742, 1025748, 1025754, 1025759, 1025762)),
    ('III', 78, 16, 1078554214, '1f632f372962a6ca83db0394f86031f89a5d8548700ab928f02c5f77878f3cad',
     (1026669, 1026670, 1026671, 1026672, 1026673, 1026674, 1026675, 1026676, 1207851, 1026678)),
    ('IV', 112, 18, 1250772037, 'f9bf2d191e2096b2edeaff4854f7126d4e0bc27293ab2c3ab03781559b861f3b',
     (1027651, 1027652, 1027653, 1027654, 1186751, 1186840, 1186754, 1186755, 1027664, 1027665)),
)
CONVENTION = (
    'Validated Spanish Wikisource with historical spelling, folios and printed notes. '
    'Flatten table rows in source order, retain printed ditto marks, and omit decorative rules.'
)
FOOTNOTE_MARKS = {6: '(*)', 53: '(1)', 55: '(1)', 85: '(1)', 121: '*'}


def plain(code, notes):
    return ''.join(node_text(node, notes) for node in code.nodes)


def node_text(node, notes):
    if isinstance(node, Comment):
        return ''
    if isinstance(node, Wikilink):
        return plain(node.text if node.text is not None else node.title, notes)
    if isinstance(node, Heading):
        return '\n' + plain(node.title, notes) + '\n'
    if isinstance(node, Tag):
        name = str(node.tag)
        if name in {'noinclude', 'pagequality', 'section'}:
            return ''
        if name == 'br':
            return '\n'
        contents = plain(node.contents, notes)
        if name == 'ref':
            notes.append(contents)
            return '\x00'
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
            contents = plain(node.get(1).value, notes)
            return '\n' + contents + '\n' if name in {'c', 'd'} else contents
        raise ValueError(f'Unexpected Wikisource template {name!r}')
    return str(node)


def reference(wikitext, folio):
    header = f'{{{{c|— {folio} —}}}}'
    if '<pagequality level="4"' not in wikitext or header not in wikitext.split('</noinclude>', 1)[0]:
        raise ValueError(f'{folio}: expected a validated reference with its printed folio')
    # Wikisource's page-only sections include the inventory headers and carry totals.
    # Remove the transclusion controls before parsing the complete tables.
    page_text = re.sub(r'</?noinclude>|<pagequality[^>]+>', '', wikitext).replace(header, '', 1)
    notes = []
    body = plain(mwparserfromhell.parse(page_text), notes)
    mark = FOOTNOTE_MARKS.get(folio, '')
    if len(notes) != bool(mark):
        raise ValueError(f'{folio}: printed footnote count differs from the scan')
    body = body.replace('\x00', mark)
    text = unescape('\n'.join([f'— {folio} —', body, *(f'{mark} {note}' for note in notes)]))
    text = unicodedata.normalize('NFC', text.replace('\u00ad', ''))
    lines = [' '.join(line.split()) for line in text.splitlines()]
    result = '\n'.join(line for line in lines if line) + '\n'
    if re.search(r'\{[|{]|[|}]\}|\[\[|<\w|\|\|', result) or len(result) < 700:
        raise ValueError(f'{folio}: incomplete reference or remaining markup')
    return result


def stage(source, output):
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for month, (issue, first_folio, first_page, file_revision, pdf_sha, revisions) in enumerate(EDITIONS, 1):
        pdf = source / f'I_{issue}.pdf'
        if corpus.sha256(pdf) != pdf_sha:
            raise ValueError(f'{pdf.name}: PDF SHA-256 differs from the pinned scan')
        receipt = json.loads((source / f'pinned-{issue}.json').read_text())
        by_revision = {
            revision['revid']: (page['title'], revision['slots']['main']['content'])
            for page in receipt['query']['pages'] for revision in page['revisions']
        }
        if set(by_revision) != set(revisions):
            raise ValueError(f'{issue}: reference revisions differ from the frozen selection')
        prefix = output / f'render-{issue}'
        subprocess.run(
            ['pdftoppm', '-f', str(first_page), '-l', str(first_page + len(revisions) - 1),
             '-scale-to', '1900', '-png', str(pdf), str(prefix)], check=True,
        )
        for offset, revision in enumerate(revisions):
            page = first_page + offset
            folio = first_folio + offset
            title, wikitext = by_revision[revision]
            if not title.startswith(f'Página:{TITLE} (Tomo I. Entrega {issue},') or not title.endswith(f'.pdf/{page}'):
                raise ValueError(f'{issue}/{page}: reference page title does not match the scan')
            page_id = f'issue-{issue.lower()}-{folio:03}'
            stem = output / f'{SOURCE}__{page_id}'
            image, truth = stem.with_suffix('.png'), stem.with_suffix('.txt')
            (output / f'{prefix.name}-{page:02}.png').replace(image)
            text = reference(wikitext, folio)
            truth.write_text(text, encoding='utf-8')
            with Image.open(image) as scan:
                width, height = scan.size
            rows.append(dict(
                source=SOURCE, page_id=page_id, stratum='L13', collection=f'{TITLE}, vol. I, issue {issue}',
                item_url=COMMONS + str(file_revision), reference_url=WIKISOURCE + str(revision),
                date=f'1893-{month:02}-15', era='1893', language='Spanish', script='Latn',
                kind='Scientific periodical with tables' if '{|' in wikitext else 'Scientific periodical prose',
                source_page=page, printed_folio=folio, source_pdf_sha256=pdf_sha, convention=CONVENTION,
                licence='Public domain facsimile, Academia Nacional de la Historia de la República Argentina '
                        'via Wikimedia Commons. Validated Spanish Wikisource contributors, CC BY-SA 4.0.',
                licence_permits_images=True, publish_image=False, over_cap=False,
                contamination='Public periodical and references. See the L13 freeze audit for CHURRO-DS coverage.',
                image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
                truth_chars=len(text.strip()), width=width, height=height,
            ))
    corpus.write_jsonl(output / 'source-pairs.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
