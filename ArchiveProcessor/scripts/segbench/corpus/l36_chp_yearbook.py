#!/usr/bin/env python3
"""Freeze L36 from the CHP 1938 yearbook scan and pinned, two-person validated Turkish Wikisource pages."""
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

SOURCE = 'commons-chp-15-yil-kitabi-1938'
FILE = 'C.H.P. 15. Yıl Kitabı (1938).pdf'
PDF_SHA = '2c6c4e75def606288408c0deb4a54404b7d83069e4f2812854c8cb90545dd2b3'
PDF_URL = 'https://upload.wikimedia.org/wikipedia/commons/b/b2/C.H.P._15._Y%C4%B1l_Kitab%C4%B1_%281938%29.pdf'
ITEM = 'https://commons.wikimedia.org/wiki/File:C.H.P._15._Y%C4%B1l_Kitab%C4%B1_(1938).pdf'
API = 'https://tr.wikisource.org/w/api.php'
TITLE = 'Sayfa:' + FILE
REVISION = 'https://tr.wikisource.org/wiki/Special:PermanentLink/'
# Every leaf at quality level 4 when the draw was made; later validations do not change the draw.
LEAVES = (1, 2, 3, 4, 5, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 50, 63,
          111, 125, 162, 243, 290, 336, 414, 444, 588, 589, 590, 591, 592, 593, 594, 595, 596, 597)
# Leaves 3-4 reprint Atatürk's 1933 Tenth Anniversary Speech, a heavily mirrored canonical text (gate check 1).
CANONICAL = {3, 4}
# Revisions after the draw date are ignored, so a later fetch reproduces the frozen draw.
CUTOFF = '2026-12-17T08:00:00Z'
COUNT = 40
CONVENTION = (
    'Read the page in Turkish (Latin script) from top to bottom: headings, then the body text. Join words '
    'hyphenated at a line end. For a word broken across pages, give only the part printed on this page. Omit '
    'running heads, page numbers and rules. Keep circumflexes and the printed spelling.'
)
TEMPLATE = re.compile(r'\{\{([^{}]*)\}\}')
DROP = {'çsy', 'bb'}
TEXT = {'center', 'Sola hizala'}
# The printed fragment is the first argument of both page-break templates.
FRAGMENT = {'yss', 'ysb'}
TAGS = re.compile(r'</?(?:span|big|u|div|center)\b[^>]*>')


def fetch(output):
    """Save each leaf's full revision history from the MediaWiki API (pages are pinned at freeze)."""
    pages = []
    for leaf in LEAVES:
        query = urlencode(dict(action='query', format='json', prop='revisions', titles=f'{TITLE}/{leaf}',
                               rvprop='ids|user|timestamp|content', rvslots='main', rvlimit='50', rvdir='newer',
                               rvend=CUTOFF))
        for attempt in range(6):
            time.sleep(1)  # Stay well inside the API's anonymous rate limit.
            try:
                with urlopen(Request(f'{API}?{query}', headers={'User-Agent': 'ArchiveSuite-bench/1.0'}),
                             timeout=60) as reply:
                    page, = json.load(reply)['query']['pages'].values()
                break
            except OSError:
                if attempt == 5:
                    raise
                time.sleep(30 * 2 ** attempt)
        pages.append(page)
    output.write_text(json.dumps(pages, ensure_ascii=False, indent=1), encoding='utf-8')


def validated_by_second_reader(revisions):
    """The current revision is level 4, made by someone other than every level-3 proofreader."""
    levels = []
    for revision in revisions:
        mark = re.search(r'<pagequality level="(\d)" user="([^"]*)"', revision['slots']['main']['*'])
        levels.append((int(mark[1]) if mark else None, revision['user']))
    final_level, validator = levels[-1]
    proofreaders = {user for level, user in levels if level == 3}
    return final_level == 4 and bool(proofreaders) and validator not in proofreaders


def render(wikitext):
    """Mechanical rendering of the published markup; returns None for markup outside the reviewed set."""
    body = re.sub(r'<noinclude\b[^>]*>.*?</noinclude>', '', wikitext, flags=re.S)
    # Numbered lists, links, images, tables and footnotes would need numbering or layout the markup does not carry.
    if re.search(r'^[#*:;]', body, flags=re.M) or any(mark in body for mark in ('[[', '{|', '<ref')):
        return None

    def substitute(match):
        name, *args = (part.strip() for part in match[1].split('|'))
        positional = [arg for arg in args if not re.match(r'^[^=\s]+=', arg)]
        if name in DROP:
            return ''
        if name in TEXT:
            if len(positional) != 1:
                raise LookupError(f'{name} without one text argument')
            return '\n' + positional[0] + '\n'
        if name in FRAGMENT:
            if len(positional) != 2:
                raise LookupError(f'{name} without two arguments')
            return positional[0]
        raise LookupError(f'unreviewed template {name}')

    try:
        while TEMPLATE.search(body):
            body = TEMPLATE.sub(substitute, body)
    except LookupError:
        return None
    text = re.sub(r'<(?:br|/?p)\s*/?>', '\n', body)
    text = TAGS.sub('', text)
    # A soft hyphen only marks where the print hyphenated a word at a line end.
    text = unicodedata.normalize('NFC', unescape(text).replace("'''", '').replace("''", '').replace('­', ''))
    if any(mark in text for mark in ('{{', '}}', '[[', ']]', '<', '>', '|', '\\')):
        return None
    return ' '.join(text.split())


def freeze(pdf, revision_file, stage):
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != PDF_SHA:
            raise ValueError('PDF differs from the pinned Commons file.')
    eligible = []
    for page in json.loads(revision_file.read_text(encoding='utf-8')):
        leaf = int(re.fullmatch(re.escape(TITLE) + r'/(\d+)', page['title'])[1])
        revisions = page.get('revisions')
        if revisions and (len(revisions) == 50 or max(r['timestamp'] for r in revisions) > CUTOFF):
            raise ValueError(f'Leaf {leaf}: history incomplete or later than the cutoff.')
        if leaf not in LEAVES or leaf in CANONICAL or not revisions or not validated_by_second_reader(revisions):
            continue
        body = render(revisions[-1]['slots']['main']['*'])
        if body and len(body) >= 200:
            eligible.append((leaf, revisions[-1]['revid'], body))
    if len(eligible) < gt.MIN_PAGES:
        raise ValueError(f'Only {len(eligible)} eligible validated leaves.')
    count = min(COUNT, len(eligible))
    selected = [eligible[(2 * i + 1) * len(eligible) // (2 * count)] for i in range(count)]

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, revision, body in selected:
        page_id = f'leaf{leaf:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        with tempfile.TemporaryDirectory() as scratch:
            # The leaf's one embedded 1-bit scan, decoded losslessly to PNG.
            subprocess.run(['pdfimages', '-png', '-f', str(leaf), '-l', str(leaf), str(pdf), f'{scratch}/scan'],
                           check=True)
            scans = sorted(Path(scratch).iterdir())
            if len(scans) != 1 or scans[0].suffix != '.png':
                raise ValueError(f'Leaf {leaf} does not hold exactly one embedded scan.')
            raw = scans[0].read_bytes()
        stem.with_suffix('.png').write_bytes(raw)
        with Image.open(stem.with_suffix('.png')) as scan:
            width, height = scan.size
            if scan.mode != '1' or not width < height:
                raise ValueError(f'Unexpected scan on leaf {leaf}.')
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='L36', source=SOURCE, page_id=page_id, source_page=leaf, source_pdf_sha256=PDF_SHA,
            reference_revision=revision, reference_quality=4,
            collection='Cümhuriyet Halk Partisi, On Beşinci Yıl Kitabı (1938)',
            language='Turkish', script='Latn', era='20th century (1938)', kind='Printed party yearbook',
            publication_city='Ankara', publication_country='Turkey',
            item_url=f'{ITEM}?page={leaf}', image_url=f'{PDF_URL}#page={leaf}', reference_url=f'{REVISION}{revision}',
            licence='Commons facsimile marked public domain (PD-old). Turkish Wikisource contributors, '
                    'pinned revision under CC BY-SA 4.0.',
            convention=CONVENTION, contamination='Public historical edition. See the L36 pre-freeze audit.',
            publish_image=False, licence_permits_images=False, width=width, height=height,
            image_sha256=sha256(raw).hexdigest(), truth_sha256=sha256(truth).hexdigest(), truth_chars=len(body)))
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')
    gt.verify_draws(rows)
    print(f'Staged {len(rows)} leaves from {len(eligible)} eligible validated leaves.', flush=True)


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
