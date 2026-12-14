"""Reconstruct 40 full E15 scans and validated page references from the pinned sources."""
import argparse
from hashlib import sha1
import html
import json
from pathlib import Path
import re
import subprocess

import common as corpus


PDF_SHA256 = '7823bfca57ca2550cd10c113e9c1aff1ee957e83619190b55de67e7cddc8fae8'
DJVU_SHA1 = '72b4ec61ee21098c6bbff1fa091aa48cb6a13ad7'
SOURCE = 'nara-pentagon-papers-iv-a-1'
PAGES = range(4, 44)
TITLE = 'Pentagon-Papers-Part IV. A. 1.djvu'
PDF = ('https://nara-media-001.s3.amazonaws.com/arcmedia/research/'
       'pentagon-papers/Pentagon-Papers-Part-IV-A-1.pdf')
LICENCE = ('US Department of Defense scans, public domain under 17 USC §105 '
           '(Wikimedia Commons file revision 911236131); English Wikisource contributions, CC BY-SA 4.0.')
CONVENTION = ('Validated English Wikisource text. Keep the stamps, folios, original readings and footnotes. '
              'Read table cells across each row and each cell top to bottom. Omit proofing markup, '
              'dotted leaders and text repeated only for continuous web display.')


def template(match):
    name, *fields = match[1].split('|')
    name = name.strip().lower()
    if name in {'center', 'c', 'u', 'sic'}:
        return fields[0]
    if name == 'rh':
        return '\n'.join(field.strip() for field in fields if field.strip()) + '\n'
    if name == 'pent':
        return fields[-1] + '/'
    if name == 'note':
        return fields[-1]
    if name in {'nop', 'nopt', 'ts', 'hii', 'div end'}:
        return ''
    raise ValueError(f'Unrecognized reference template: {name}')


def plain_text(wiki):
    wiki = re.sub(r'<includeonly>.*?</includeonly>', '', wiki, flags=re.S)
    wiki = re.sub(r'<(?:br\s*/?|/p)>', '\n', wiki, flags=re.I)
    wiki = re.sub(r'<[^>]+>', '', wiki)
    wiki = re.sub(r'\[\[([^\[\]]+)\]\]', lambda m: m[1].split('|')[-1].removeprefix('w:'), wiki)
    while re.search(r'\{\{[^{}]+\}\}', wiki):
        wiki = re.sub(r'\{\{([^{}]+)\}\}', template, wiki)
    if any(mark in wiki for mark in ('{{', '}}', '[[', ']]')):
        raise ValueError('Unexpected reference markup remains')
    wiki = re.sub(r"'{2,5}", '', wiki)
    lines = []
    for raw in html.unescape(wiki).splitlines():
        line = raw.strip().lstrip(':').lstrip()
        if line.startswith(('{|', '|}', '|-')):
            continue
        if line.startswith('|'):
            cells = re.split(r'\|\|', line[1:])
            cells = [re.sub(r'^(?:[\w-]+\s*=\s*"[^"]*"\s*)+\|', '', cell.strip())
                     for cell in cells]
            line = ' '.join(cells)
        line = re.sub(r'\s+', ' ', line).strip()
        if line:
            lines.append(line)
    return '\n'.join(lines)


def reference(raw, page):
    if '<pagequality level="4"' not in raw:
        raise ValueError(f'Page {page} lacks validated Wikisource text')
    header, body = raw.split('</noinclude>', 1)
    # The header of page 34 has an extra source-markup quote before the stamp.
    header = header[header.index("<p style="):]
    footer_at = body.rfind('{{rh||')
    if footer_at < 0:
        raise ValueError(f'Page {page} lacks the original running footer')
    body, footer = body[:footer_at], body[footer_at:]
    notes = list(re.finditer(r'<ref(?:\s+[^>]+)?>(.*?)</ref>', body, flags=re.S))
    if len(notes) != {21: 1, 28: 2, 32: 1, 34: 1, 42: 1}.get(page, 0):
        raise ValueError(f'Unexpected number of footnotes on page {page}')
    for number, note in enumerate(notes, 1):
        body = body.replace(note[0], '*' * number, 1)
    if page == 34:
        body, repeated_notes = re.subn(r'<ref name=reserve\s*/>', '*', body)
        if repeated_notes != 2:
            raise ValueError('Expected two additional references to the reserve note on page 34')
    if '<ref' in body:
        raise ValueError(f'Unresolved note on page {page}')
    note_text = '\n'.join(f'{"*" * n} {note[1]}' for n, note in enumerate(notes, 1))
    return plain_text('\n'.join((header, body, note_text, footer))) + '\n'


def stage(source, output):
    pdf = source / 'part-iv-a-1.pdf'
    if corpus.sha256(pdf) != PDF_SHA256:
        raise ValueError('The National Archives PDF does not match its frozen SHA-256')
    if sha1((source / 'part-iv-a-1.djvu').read_bytes()).hexdigest() != DJVU_SHA1:
        raise ValueError('The Wikisource scan does not match the Commons SHA-1')
    pages = json.loads((source / 'pages.json').read_text())['query']['pages']
    records = {p['title']: p['revisions'][0] for p in pages if 'revisions' in p}
    output.mkdir(parents=True, exist_ok=True)
    subprocess.run(['pdftoppm', '-f', str(PAGES.start), '-l', str(PAGES.stop - 1),
                    '-r', '160', '-png', str(pdf), str(output / 'scan')], check=True)
    draw, pairs = [], []
    for page in PAGES:
        revision = records[f'Page:{TITLE}/{page}']
        image = output / f'scan-{page:02}.png'
        truth = image.with_suffix('.txt')
        truth.write_text(reference(revision['slots']['main']['content'], page), encoding='utf-8')
        if len(truth.read_text()) < 500:
            raise ValueError(f'Short reference on page {page}')
        page_id = image.stem
        truth_source = f'https://en.wikisource.org/wiki/Special:PermanentLink/{revision["revid"]}'
        draw.append(dict(
            stratum='E15', source=SOURCE, page_id=page_id, item_url=f'{PDF}#page={page}',
            collection='The Pentagon Papers · NATO and SEATO: A Comparison (NARA 5890488)',
            licence=LICENCE, convention=CONVENTION,
            contamination='No CHURRO-DS overlap found. Public document and transcription; GPT training exposure unknown.',
            script='Latn', language='English', era='Late 20th century (1969)',
            kind='Declassified government typescript', over_cap=False, publish_image=True,
            reference_url=truth_source, image=str(image), truth=str(truth),
        ))
        pairs.append(dict(page_id=page_id, pdf_page=page, reference_url=truth_source,
                          image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth)))
    corpus.write_jsonl(output / 'draw.jsonl', draw)
    corpus.write_jsonl(output / 'source-pairs.jsonl', pairs)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
