#!/usr/bin/env python3
"""Reconstruct the 40 Tagalog civic-history pages from the pinned facsimile and revisions."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
import json
from pathlib import Path
import re
import subprocess
import unicodedata
from urllib.parse import quote, urlencode

from PIL import Image


ARCHIVE_ITEM_ID = 'aqj7886.0001.001.umich.edu'
TITLE = f'Pagkatuklas sa ating lupain (microform) (IA {ARCHIVE_ITEM_ID}).pdf'
PDF_URL = ('https://upload.wikimedia.org/wikipedia/commons/'
           '9/94/' + quote(TITLE.replace(' ', '_')))
PDF_SHA256 = '02c2ab4868694dcedf1464e94415e2344249dacf5306a133b7cc9e851bb50253'
ITEM = f'https://archive.org/details/{ARCHIVE_ITEM_ID}'
SOURCE = 'aps-calderon-pagkatuklas-1908'
COUNT = 40
PAGE_NAME = f'Pahina:{TITLE}/'


def reference(content):
    """Extract body and section headings, preserving the page's historical spelling."""
    text = re.sub(r'<noinclude>.*?</noinclude>', '', content, flags=re.S).strip()
    text = re.sub(r'^\{\{(?:c|center)\|(?:[—―– -]*\d+[—―– -]*|\{\{larger\|\d+\}\})\}\}', '', text)
    text = re.sub(r'(?m)^:+\s*[—―– -]*\d+[—―– -]*$', '', text)
    if '<small>' in text:
        text = re.sub(r'<small>.*?</small>|\(\d\)(?=[\s:;,.]|$)', '', text, flags=re.S)
    omitted = re.compile(r'\{\{(?:rule|custom rule)(?:\|[^{}]*)?\}\}|^\s*_{3,}\s*$', re.I | re.M)
    text = omitted.sub('', text)
    formatting = re.compile(r'\{\{(?:c|center|ppoem|block left|[x-]*larger)\|([^{}]*)\}\}', re.I)
    while formatting.search(text):
        text = formatting.sub(r'\1', text)
    text = re.sub(r'</?big>|<br\s*/?>', '\n', text, flags=re.I)
    text = re.sub(r"'{2,3}", '', text)
    text = re.sub(r'(?m)^:+ *', '', text)
    text = re.sub(r'(?<=\w)-[^\S\n]*\n(?=\w)', '', text)
    if re.search(r'[{}<>\[\]]', text):
        raise ValueError('Unrecognized markup in the proofread reference')
    return unicodedata.normalize('NFC', ' '.join(text.split()))


def fetch_revisions(ids):
    query = urlencode(dict(action='query', prop='revisions', rvprop='ids|content',
                           rvslots='main', formatversion=2, format='json',
                           revids='|'.join(str(revision) for revision in ids)))
    url = f'https://tl.wikisource.org/w/api.php?{query}'
    data = subprocess.check_output(['curl', '-fsSL', '--max-time', '60', url])
    return json.loads(data)['query']['pages']


def freeze(pdf, revisions, stage, expected=None):
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != PDF_SHA256:
            raise ValueError('The PDF differs from the pinned scan')
    if len(revisions) != COUNT:
        raise ValueError(f'Expected {COUNT} selected page revisions')
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for item in sorted(revisions, key=lambda page: int(page['title'].removeprefix(PAGE_NAME))):
        page = int(item['title'].removeprefix(PAGE_NAME))
        revision, = item['revisions']
        content = revision['slots']['main']['content']
        proofread = re.search(r'<pagequality level="([34])"', content)
        if not proofread:
            raise ValueError(f'Revision {revision["revid"]} is neither proofread nor validated')
        body = reference(content)
        if len(body) < 500:
            raise ValueError(f'Unexpectedly short body text at PDF page {page}')

        folio = page - 7
        page_id = f'calderon-p{folio:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        subprocess.run(['pdftoppm', '-f', str(page), '-l', str(page), '-singlefile',
                        '-scale-to', '1800', '-png', str(pdf), str(stem)], check=True)
        image = stem.with_suffix('.png')
        with Image.open(image) as scan:
            width, height = scan.size
            if scan.format != 'PNG' or not width < height == 1800:
                raise ValueError(f'Expected a full portrait PNG at PDF page {page}')
            scan.verify()
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='N39', source=SOURCE, page_id=page_id, source_page=page, printed_page=folio,
            source_pdf_sha256=PDF_SHA256, reference_revision=revision['revid'],
            reference_wikitext_sha256=sha256(content.encode('utf-8')).hexdigest(),
            reference_quality=int(proofread[1]),
            collection='Pagkatuklas sa ating lupain, American Philosophical Society Library',
            language='Tagalog', script='Latn', era='Early 20th century (1908)',
            kind='Printed civic history', item_url=f'{ITEM}/page/n{page - 1}',
            edition_url=ITEM, image_url=f'{PDF_URL}#page={page}',
            reference_url=f'https://tl.wikisource.org/wiki/Special:PermanentLink/{revision["revid"]}',
            publication_city='Manila', publication_country='Philippines',
            licence='Public-domain 1908 print and scan. Wikisource contributor text under CC BY-SA 4.0.',
            convention='Full scan. Score body and section headings. Omit folios, printer signatures, '
                       'footnotes and their callouts. Keep original spelling and diacritics.',
            contamination='Online facsimile and proofread reference. See the N39 replacement audit.',
            publish_image=False, licence_permits_images=True, width=width, height=height,
            image_sha256=sha256(image.read_bytes()).hexdigest(), truth_sha256=sha256(truth).hexdigest(),
            truth_chars=len(body)))
    if len({row['page_id'] for row in rows}) != COUNT:
        raise ValueError('Repeated source page')
    if expected is not None and rows != expected:
        raise ValueError('Reconstructed pairs differ from the frozen manifest')
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')
    return rows


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path, help='Frozen extension manifest with the N39 revision pins.')
    parser.add_argument('stage', type=Path, help='Scratch directory for the PDF and rendered pairs.')
    args = parser.parse_args()
    args.stage.mkdir(parents=True, exist_ok=True)
    expected = [row for line in args.manifest.read_text(encoding='utf-8').splitlines()
                if (row := json.loads(line))['stratum'] == 'N39']
    pdf = args.stage / 'history.pdf'
    if not pdf.exists():
        subprocess.run(['curl', '-fsSL', '--max-time', '60', PDF_URL, '-o', str(pdf)], check=True)
    revisions = fetch_revisions([row['reference_revision'] for row in expected])
    size = len(freeze(pdf, revisions, args.stage, expected))
    print(f'{size} N39 pairs reproduced')


if __name__ == '__main__':
    main()
