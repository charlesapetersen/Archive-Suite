#!/usr/bin/env python3
"""Freeze N24 from the 1961 Nandisena pyo photographs and pinned, proofread Burmese Wikisource pages."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
from html import unescape
import json
from pathlib import Path
import re
import subprocess
import tempfile
import time
import unicodedata
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from PIL import Image

import gt_integrity as gt

SOURCE = 'commons-nandisena-pyo-1961'
FILE = 'နန္ဒီသေနပျို့.pdf'
PDF_SHA = 'fa00c12b17cc9698aae8b898b8a63097d51c953a6001d0f56151ea94cdd72462'
PDF_URL = ('https://upload.wikimedia.org/wikipedia/commons/a/a6/'
           '%E1%80%94%E1%80%94%E1%80%B9%E1%80%92%E1%80%AE%E1%80%9E%E1%80%B1%E1%80%94%E1%80%95%E1%80%BB%E1%80%AD%E1%80%AF%E1%80%B7.pdf')
ITEM = 'https://commons.wikimedia.org/wiki/File:' + FILE
API = 'https://my.wikisource.org/w/api.php'
TITLE = 'စာမျက်နှာ:' + FILE
REVISION = 'https://my.wikisource.org/wiki/Special:PermanentLink/'
LEAVES = range(1, 52)
# Revisions after the draw date are ignored, so a later fetch reproduces the frozen draw.
CUTOFF = '2026-12-17T16:00:00Z'
COUNT = 40
BURMESE = re.compile(r'[က-႟]')
CONVENTION = (
    'Read the page in Burmese (Myanmar script) from top to bottom: headings, then the numbered verse '
    'paragraphs, then the footnotes in order, one per line. Keep the printed paragraph numbers and section '
    'marks. Omit running heads, page numbers, rules and the footnote reference numbers.'
)
TEMPLATE = re.compile(r'\{\{([^{}]*)\}\}')
DROP = {'dhr', 'rule', 'custom rule', 'runningheader'}
SPACE = {'gap'}
BREAK = {'prog vspace'}
TEXT = {'smaller', 'small', 'xx-larger', 'ct'}
TAGS = re.compile(r'</?(?:span|big|small|div|center|p)\b[^>]*>')


def fetch(output):
    """Save each leaf's full revision history from the MediaWiki API (pages are pinned at freeze)."""
    pages = []
    for leaf in LEAVES:
        page, more = None, {}
        while True:  # Follow rvcontinue: some leaves carry more than one batch of revisions.
            query = urlencode(dict(action='query', format='json', prop='revisions', titles=f'{TITLE}/{leaf}',
                                   rvprop='ids|user|timestamp|content', rvslots='main', rvlimit='50',
                                   rvdir='newer', rvend=CUTOFF, **more))
            for attempt in range(6):
                time.sleep(1)  # Stay well inside the API's anonymous rate limit.
                try:
                    with urlopen(Request(f'{API}?{query}', headers={'User-Agent': 'ArchiveSuite-bench/1.0'}),
                                 timeout=60) as reply:
                        reply = json.load(reply)
                    break
                except OSError:
                    if attempt == 5:
                        raise
                    time.sleep(30 * 2 ** attempt)
            batch, = reply['query']['pages'].values()
            if page is None:
                page = batch
            else:
                page['revisions'] += batch.get('revisions', [])
            if 'continue' not in reply:
                break
            more = dict(rvcontinue=reply['continue']['rvcontinue'])
        pages.append(page)
    output.write_text(json.dumps(pages, ensure_ascii=False, indent=1), encoding='utf-8')


def proofread_level(wikitext):
    mark = re.search(r'<pagequality level="(\d)" user="([^"]*)"', wikitext)
    return int(mark[1]) if mark else None


def expand(body):
    """Expand the reviewed layout templates; raises LookupError on anything else."""
    def substitute(match):
        name, *args = (part.strip() for part in match[1].split('|'))
        key = name.casefold()
        positional = [arg for arg in args if not re.match(r'^[^=\s]+\s*=', arg)]
        if key in DROP:
            return '\n'
        if key in SPACE:
            return ' '
        if key in BREAK:
            return '\n'
        if key in TEXT:
            if len(positional) != 1:
                raise LookupError(f'{name} without one text argument')
            return positional[0]
        raise LookupError(f'unreviewed template {name}')

    while TEMPLATE.search(body):
        body = TEMPLATE.sub(substitute, body)
    return body


def render(wikitext):
    """Mechanical rendering of the published markup; returns None for markup outside the reviewed set."""
    body = re.sub(r'<noinclude\b[^>]*>.*?</noinclude>', '', wikitext, flags=re.S)
    if re.search(r'^[#*:;]', body, flags=re.M) or any(
            mark in body for mark in ('[[', '{|', '<ref', '<poem', '<nowiki', 'Cquote', 'Left margin')):
        return None
    # Footnotes ({{Refn|text}}) print at the foot of the page in reference order.
    notes = []

    def footnote(match):
        notes.append(match[1])
        return ''

    body = re.sub(r'\{\{Refn\|((?:[^{}]|\{\{[^{}]*\}\})*)\}\}', footnote, body)
    try:
        parts = [expand(part) for part in (body, *notes)]
    except LookupError:
        return None
    lines = []
    for part in parts:
        text = re.sub(r'<br\s*/?>|</p>', '\n', part)
        text = TAGS.sub('', text)
        text = unicodedata.normalize('NFC', unescape(text).replace("'''", '').replace("''", ''))
        if any(mark in text for mark in ('{{', '}}', '[[', ']]', '<', '>', '|', '\\', '=')):
            return None
        lines += [line for raw in text.splitlines() if (line := ' '.join(raw.split()))]
    return '\n'.join(lines)


def freeze(pdf, revision_file, stage):
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != PDF_SHA:
            raise ValueError('PDF differs from the pinned Commons file.')
    eligible, skipped = [], []
    for page in json.loads(revision_file.read_text(encoding='utf-8')):
        leaf = int(re.fullmatch(re.escape(TITLE) + r'/(\d+)', page['title'])[1])
        revisions = page.get('revisions')
        if revisions and max(r['timestamp'] for r in revisions) > CUTOFF:
            raise ValueError(f'Leaf {leaf}: history later than the cutoff.')
        if not revisions:
            skipped.append((leaf, 'no page'))
            continue
        wikitext = revisions[-1]['slots']['main']['*']
        level = proofread_level(wikitext)
        if level not in (3, 4):
            skipped.append((leaf, f'level {level}'))
            continue
        body = render(wikitext)
        if body is None:
            skipped.append((leaf, 'markup'))
        elif len(BURMESE.findall(body)) < 200:
            skipped.append((leaf, 'under 200 Burmese characters'))
        else:
            eligible.append((leaf, revisions[-1]['revid'], level, body))
    print('Skipped:', skipped, flush=True)
    if len(eligible) < gt.MIN_PAGES:
        raise ValueError(f'Only {len(eligible)} eligible proofread leaves.')
    count = min(COUNT, len(eligible))
    selected = [eligible[(2 * i + 1) * len(eligible) // (2 * count)] for i in range(count)]

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, revision, level, body in selected:
        page_id = f'leaf{leaf:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        with tempfile.TemporaryDirectory() as scratch:
            # The leaf's one embedded phone photograph: a JPEG stream copied byte for byte, or the one
            # uncompressed photograph (leaf 17) written losslessly as PNG.
            subprocess.run(['pdfimages', '-all', '-f', str(leaf), '-l', str(leaf), str(pdf), f'{scratch}/scan'],
                           check=True)
            scans = sorted(Path(scratch).iterdir())
            if len(scans) != 1 or scans[0].suffix not in ('.jpg', '.png'):
                raise ValueError(f'Leaf {leaf} does not hold exactly one embedded photograph.')
            raw, suffix = scans[0].read_bytes(), scans[0].suffix
        stem.with_suffix(suffix).write_bytes(raw)
        with Image.open(stem.with_suffix(suffix)) as scan:
            width, height = scan.size
            if not width < height:
                raise ValueError(f'Unexpected scan on leaf {leaf}.')
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='N24', source=SOURCE, page_id=page_id, source_page=leaf, source_pdf_sha256=PDF_SHA,
            reference_revision=revision, reference_quality=level,
            collection='Letwe Thondara, Nandisena pyo (1769), edited by Maung Thuta (c. 1961)',
            language='Burmese', script='Mymr', era='20th century (c. 1961 edition of a 1769 verse text)',
            kind='Printed classical verse with editorial footnotes',
            publication_city='Yangon', publication_country='Myanmar',
            item_url=f'{ITEM}?page={leaf}', image_url=f'{PDF_URL}#page={leaf}', reference_url=f'{REVISION}{revision}',
            licence='Commons photographs of the c. 1961 edition, marked public domain (PD-Myanmar, PD-1996). '
                    'Burmese Wikisource contributors, pinned revision under CC BY-SA 4.0.',
            convention=CONVENTION, contamination='Public historical edition. See the N24 pre-freeze audit.',
            publish_image=False, licence_permits_images=False, width=width, height=height,
            image_sha256=sha256(raw).hexdigest(), truth_sha256=sha256(truth).hexdigest(), truth_chars=len(body)))
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')
    print(f'Staged {len(rows)} leaves from {len(eligible)} eligible proofread leaves. '
          f'Draw digest {gt.draw_digest(rows)}.', flush=True)
    gt.verify_draws(rows)


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    get = commands.add_parser('fetch', help='Save the leaves’ MediaWiki revision histories.')
    get.add_argument('output', type=Path)
    build = commands.add_parser('freeze')
    build.add_argument('pdf', type=Path)
    build.add_argument('revision_file', type=Path, help='Output of the fetch command.')
    build.add_argument('stage', type=Path)
    args = parser.parse_args()
    if args.command == 'fetch':
        fetch(args.output)
    else:
        freeze(args.pdf, args.revision_file, args.stage)
