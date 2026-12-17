#!/usr/bin/env python3
"""Freeze N44 from the Benghazi 1962 diwan scan and pinned, two-person validated Arabic Wikisource pages."""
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

SOURCE = 'commons-mahdawi-diwan-3'
FILE = 'ديوان شاعر الوطن الكبير- الفترة الثالثة.pdf'
PDF_SHA = '254b98f83bac9df2accacd4e533b4fa82e6cc3bb50437660658fe38c04f6a15c'
PDF_URL = ('https://upload.wikimedia.org/wikipedia/commons/8/85/'
           '%D8%AF%D9%8A%D9%88%D8%A7%D9%86_%D8%B4%D8%A7%D8%B9%D8%B1_%D8%A7%D9%84%D9%88%D8%B7%D9%86_'
           '%D8%A7%D9%84%D9%83%D8%A8%D9%8A%D8%B1-_%D8%A7%D9%84%D9%81%D8%AA%D8%B1%D8%A9_'
           '%D8%A7%D9%84%D8%AB%D8%A7%D9%84%D8%AB%D8%A9.pdf')
ITEM = 'https://commons.wikimedia.org/wiki/File:' + FILE.replace(' ', '_')
API = 'https://ar.wikisource.org/w/api.php'
TITLE = 'صفحة:' + FILE
REVISION = 'https://ar.wikisource.org/wiki/Special:PermanentLink/'
LEAVES = range(9, 226)
# Revisions after the draw date are ignored, so a later fetch reproduces the frozen draw.
CUTOFF = '2026-12-17T05:00:00Z'
COUNT = 40
CONVENTION = (
    'Read the page in Arabic script: headings, dates and prose, then each verse line with its right '
    'hemistich before its left, followed by the footnotes in order. Omit footnote numbers, folios, '
    'rules and ornaments. Keep printed vowel marks and tatweel.'
)
TEMPLATE = re.compile(r'\{\{([^{}]*)\}\}')
DROP = {'نهاية محتوى', 'بداية محتوى', 'بداية محتوى أبيات', 'محتوى', 'حواشي', '***', 'rule'}
TEXT = {'وسط', 'يمين', 'يسار', 'عنوان', 'ع', 'ع2', 'ع4'}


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
    footnotes = []

    def substitute(match):
        name, *args = (part.strip() for part in match[1].split('|'))
        if name == 'حا':
            if len(args) != 1 or args[0].startswith('اسم='):
                raise LookupError('named or empty footnote')
            footnotes.append(args[0])
            return ''
        if name in DROP:
            return ''
        if name in TEXT:
            positional = [arg for arg in args if not re.match(r'^[^=\s]+=', arg)]
            if len(positional) != 1:
                raise LookupError(f'{name} without one text argument')
            return '\n' + positional[0] + '\n'
        if name == 'أبيات':
            if len(args) != 1:
                raise LookupError('verse block with options')
            # One verse per line; the right hemistich precedes the left after the \\ separator.
            return '\n' + '\n'.join(' '.join(line.split('\\\\')) for line in args[0].split('\n')) + '\n'
        raise LookupError(f'unreviewed template {name}')

    try:
        while TEMPLATE.search(body):
            body = TEMPLATE.sub(substitute, body)
        while any(TEMPLATE.search(note) for note in footnotes):
            footnotes = [TEMPLATE.sub(substitute, note) for note in footnotes]
    except LookupError:
        return None
    text = '\n'.join([body, *footnotes])
    text = re.sub(r'<(?:br|/?p)\s*/?>', '\n', text)
    text = unicodedata.normalize('NFC', unescape(text).replace("'''", '').replace("''", ''))
    if any(mark in text for mark in ('{{', '}}', '[[', ']]', '<', '>', '|', '\\')):
        return None
    # A Latin letter in this Arabic edition is a transcription slip; exclude the page, never amend it.
    if re.search(r'[A-Za-z]', text):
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
        if leaf not in LEAVES or not revisions or not validated_by_second_reader(revisions):
            continue
        body = render(revisions[-1]['slots']['main']['*'])
        if body and len(body) >= 200:
            eligible.append((leaf, revisions[-1]['revid'], body))
    if len(eligible) < COUNT:
        raise ValueError(f'Only {len(eligible)} eligible validated leaves.')
    selected = [eligible[(2 * i + 1) * len(eligible) // (2 * COUNT)] for i in range(COUNT)]

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, revision, body in selected:
        page_id = f'leaf{leaf:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        with tempfile.TemporaryDirectory() as scratch:
            subprocess.run(['pdfimages', '-j', '-f', str(leaf), '-l', str(leaf), str(pdf), f'{scratch}/scan'],
                           check=True)
            scans = sorted(Path(scratch).iterdir())
            if len(scans) != 1 or scans[0].suffix != '.jpg':
                raise ValueError(f'Leaf {leaf} does not hold exactly one embedded JPEG.')
            raw = scans[0].read_bytes()
        stem.with_suffix('.jpg').write_bytes(raw)
        with Image.open(stem.with_suffix('.jpg')) as scan:
            width, height = scan.size
            if scan.format != 'JPEG' or not width < height:
                raise ValueError(f'Unexpected scan on leaf {leaf}.')
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='N44', source=SOURCE, page_id=page_id, source_page=leaf, source_pdf_sha256=PDF_SHA,
            reference_revision=revision, reference_quality=4,
            collection='Dīwān shāʿir al-waṭan al-kabīr, al-fatra al-thālitha (Aḥmad Rafīq al-Mahdawī, Benghazi, 1962)',
            language='Arabic', script='Arab', era='20th century (1962 edition)', kind='Printed poetry book',
            publication_city='Benghazi', publication_country='Libya',
            item_url=f'{ITEM}?page={leaf}', image_url=f'{PDF_URL}#page={leaf}', reference_url=f'{REVISION}{revision}',
            licence='Commons facsimile marked public domain. Arabic Wikisource contributors, '
                    'pinned revision under CC BY-SA 4.0.',
            convention=CONVENTION, contamination='Public historical edition. See the N44 pre-freeze audit.',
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
