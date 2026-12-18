#!/usr/bin/env python3
"""Freeze N54 from a pencil Jawi sermon notebook and pinned, proofread Malay Wikisource pages."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
from html import unescape
import json
from pathlib import Path
import re
import subprocess
import time
import unicodedata
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from PIL import Image

import gt_integrity as gt

SOURCE = 'commons-malay-kings-customs-1837'
FILE = 'The customs of the Malay kings especially concerning child birth.pdf'
PDF_SHA = 'd2a9db9d6bbcb2c3cd9fcf6a19079886ea3f33ef1284d3d227cecc76ca220c56'
PDF_URL = ('https://upload.wikimedia.org/wikipedia/commons/a/a0/'
           'The_customs_of_the_Malay_kings_especially_concerning_child_birth.pdf')
ITEM = 'https://commons.wikimedia.org/wiki/File:' + FILE.replace(' ', '_')
API = 'https://ms.wikisource.org/w/api.php'
TITLE = 'Laman:' + FILE
REVISION = 'https://ms.wikisource.org/wiki/Special:PermanentLink/'
LEAVES = range(1, 102)
# Revisions after the draw date are ignored, so a later fetch reproduces the frozen draw.
CUTOFF = '2026-12-17T23:30:00Z'
COUNT = 40
ARABIC = re.compile(r'[\u0600-\u06ff\u0750-\u077f]')
CONVENTION = (
    'Read the page in Arabic script (Jawi Malay) from right to left, top to bottom, as one continuous text '
    'without line breaks. Omit the printed page number above the text and the digitiser\'s banner and '
    'margin notes outside the text block.'
)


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
                time.sleep(2)  # Stay well inside the API's anonymous rate limit.
                try:
                    with urlopen(Request(f'{API}?{query}', headers={'User-Agent': 'ArchiveSuite-bench/1.0 (research)'}),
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


def render(wikitext):
    """Mechanical rendering of the published markup; returns None for markup outside the reviewed set."""
    body = re.sub(r'<noinclude\b[^>]*>.*?</noinclude>', '', wikitext, flags=re.S)
    body = re.sub(r'</?page\b[^>]*>', '', body)
    body = re.sub(r'</?big>', '', body)
    # Illegible-word placeholders (---), editorial brackets, strike-outs, colour or alignment templates
    # and any other markup stay out of the draw: such pages are excluded, never amended.
    if any(mark in body for mark in ('---', '[', ']', '{', '}', '<', '>', '|', '=', '?')) or re.search(r'[A-Za-z]', body):
        return None
    text = unicodedata.normalize('NFC', unescape(body))
    lines = [' '.join(raw.split()) for raw in text.splitlines()]
    return '\n'.join(line for line in lines if line)


def freeze(pdf, revision_file, stage):
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != PDF_SHA:
            raise ValueError('PDF differs from the pinned Commons file.')
    eligible, skipped = [], []
    for page in json.loads(revision_file.read_text(encoding='utf-8')):
        leaf = int(page['title'].rsplit('/', 1)[1])
        revisions = page.get('revisions')
        if revisions and max(r['timestamp'] for r in revisions) > CUTOFF:
            raise ValueError(f'Leaf {leaf}: history later than the cutoff.')
        if not revisions:
            skipped.append((leaf, 'no page'))
            continue
        wikitext = revisions[-1]['slots']['main']['*']
        level = proofread_level(wikitext)
        if level != 4:
            skipped.append((leaf, f'level {level}'))
            continue
        body = render(wikitext)
        if body is None:
            skipped.append((leaf, 'markup'))
        elif len(ARABIC.findall(body)) < 200:
            skipped.append((leaf, 'under 200 Arabic-script characters'))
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
        # The page image is a JPEG 2000 stream inside the PDF; render it at its native 150 ppi as a JPEG.
        subprocess.run(['pdftoppm', '-jpeg', '-jpegopt', 'quality=92', '-r', '150', '-f', str(leaf),
                        '-l', str(leaf), '-singlefile', str(pdf), str(stem)], check=True)
        raw = stem.with_suffix('.jpg').read_bytes()
        with Image.open(stem.with_suffix('.jpg')) as scan:
            width, height = scan.size
            if not width < height:
                raise ValueError(f'Unexpected scan orientation on leaf {leaf}.')
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='N54', source=SOURCE, page_id=page_id, source_page=leaf, source_pdf_sha256=PDF_SHA,
            reference_revision=revision, reference_quality=level,
            collection='The customs of the Malay kings especially concerning child birth (Singapore copy, 1837)',
            language='Malay (Jawi)', script='Arab', era='19th century (1837)',
            kind='Jawi book in a calligraphic hand',
            publication_city='Singapore', publication_country='Singapore',
            item_url=ITEM, image_url=f'{PDF_URL}#page={leaf}', reference_url=f'{REVISION}{revision}',
            licence='Public domain (PD-US-expired) Google/HathiTrust scan of the 1837 volume. '
                    'Malay Wikisource contributors, pinned validated revision under CC BY-SA 4.0.',
            convention=CONVENTION, contamination='Public historical edition. See the N54 pre-freeze audit.',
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
