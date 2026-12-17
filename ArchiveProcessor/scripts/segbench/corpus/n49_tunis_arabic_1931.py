#!/usr/bin/env python3
"""Freeze N49 from the Tunis 1931 Ahmad Bayram lecture scan and pinned, two-person validated Arabic Wikisource pages."""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
from html import unescape
import json
from pathlib import Path
import re
import subprocess
import tempfile
import unicodedata
from urllib.parse import urlencode
from urllib.request import Request, urlopen
import xml.etree.ElementTree as ET

from PIL import Image

import gt_integrity as gt

SOURCE = 'commons-bayram-hayat-1931'
FILE = 'حياة اللغة العربية - أحمد بيرم.pdf'
PDF_SHA = '09a122c97e44cd5ddd045712039324c6296749af0126c637df361ee9007cddde'
PDF_URL = (
    'https://upload.wikimedia.org/wikipedia/commons/2/2a/'
    '%D8%AD%D9%8A%D8%A7%D8%A9_%D8%A7%D9%84%D9%84%D8%BA%D8%A9_'
    '%D8%A7%D9%84%D8%B9%D8%B1%D8%A8%D9%8A%D8%A9_-_%D8%A3%D8%AD%D9%85%D8%AF_'
    '%D8%A8%D9%8A%D8%B1%D9%85.pdf'
)
ITEM = 'https://commons.wikimedia.org/wiki/File:' + FILE.replace(' ', '_')
EXPORT_URL = 'https://ar.wikisource.org/wiki/Special:Export'
TITLE = 'صفحة:' + FILE
REVISION = 'https://ar.wikisource.org/wiki/Special:PermanentLink/'
# Body pages 3–24 (leaves 7–28); excludes title page (leaf 5, penciled library call number) and portrait plate (leaf 6).
LEAVES = range(7, 29)
# Revisions after the draw date are ignored, so a later fetch reproduces the frozen draw.
CUTOFF = '2026-12-17T12:00:00Z'
COUNT = 22
CONVENTION = (
    'Read the page in Arabic script: headings and prose in reading order, and any quoted verse '
    'with its right hemistich before its left, followed by the colophon where present. Omit page '
    'numbers in parentheses, rules and ornaments. Preserve the 1931 edition’s orthography '
    '(including unhamzated initial alifs, undotted final yāʾ where printed, and original spellings).'
)
TEMPLATE = re.compile(r'\{\{([^{}]*)\}\}')
DROP = {'نهاية محتوى', 'بداية محتوى', 'بداية محتوى أبيات', 'محتوى', 'nop', 'dhr', 'سطر', 'نجمات'}
TEXT = {'وسط', 'يمين', 'يسار', 'عنوان', 'ع', 'ع2', 'ع3', 'ع4'}


def fetch(output):
    """Save each body leaf's full revision history via a single MediaWiki Special:Export request."""
    page_list = '\n'.join(f'{TITLE}/{leaf}' for leaf in LEAVES)
    payload = urlencode({'pages': page_list, 'history': '1', 'action': 'submit'}).encode('utf-8')
    req = Request(
        EXPORT_URL,
        data=payload,
        headers={'User-Agent': 'ArchiveSuiteBench/1.0 (https://github.com/charlesapetersen/Archive-Suite)'},
    )
    with urlopen(req, timeout=60) as reply:
        root = ET.fromstring(reply.read())
    ns = {'mw': root.tag.split('}')[0].strip('{')}
    pages = []
    for page_el in root.findall('mw:page', ns):
        title = page_el.findtext('mw:title', default='', namespaces=ns)
        revs = []
        for rev_el in page_el.findall('mw:revision', ns):
            ts = rev_el.findtext('mw:timestamp', default='', namespaces=ns)
            if ts > CUTOFF:
                continue
            revs.append({
                'revid': int(rev_el.findtext('mw:id', default='0', namespaces=ns)),
                'timestamp': ts,
                'user': rev_el.findtext('mw:contributor/mw:username', default='', namespaces=ns),
                'slots': {'main': {'*': rev_el.findtext('mw:text', default='', namespaces=ns)}},
            })
        revs.sort(key=lambda r: r['revid'])
        pages.append({'title': title, 'revisions': revs})
    output.write_text(json.dumps(pages, ensure_ascii=False, indent=1), encoding='utf-8')


def validated_by_second_reader(revisions):
    """The current revision is level 4, signed off by someone other than every level-3 proofreader."""
    proofreaders = set()
    validator = None
    final_level = None
    for revision in revisions:
        mark = re.search(r'<pagequality level="(\d)" user="([^"]*)"', revision['slots']['main']['*'])
        level = int(mark[1]) if mark else None
        user = mark[2] if mark else None
        final_level = level
        if level == 3 and user:
            proofreaders.add(user)
        if level == 4 and user:
            validator = user
    return final_level == 4 and bool(proofreaders) and validator is not None and validator not in proofreaders


def render(wikitext):
    """Mechanical rendering of the published markup; returns None for markup outside the reviewed set."""
    body = re.sub(r'<noinclude\b[^>]*>.*?</noinclude>', '', wikitext, flags=re.S)
    body = re.sub(r'<nowiki\s*/>', '', body)

    def substitute(match):
        name, *args = (part.strip() for part in match[1].split('|'))
        if name == 'بسملة':
            return '\nبسم الله الرحمن الرحيم\n'
        if name == 'خطأ':
            # Page: namespace displays the original printed spelling (first argument).
            if len(args) < 1 or not args[0]:
                raise LookupError('empty typo template')
            return args[0]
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
            return '\n' + '\n'.join(' '.join(line.split('\\\\')) for line in args[0].split('\n')) + '\n'
        raise LookupError(f'unreviewed template {name}')

    try:
        while TEMPLATE.search(body):
            body = TEMPLATE.sub(substitute, body)
    except LookupError:
        return None
    text = re.sub(r'<(?:br|/?p)\s*/?>', '\n', body)
    text = unicodedata.normalize('NFC', unescape(text).replace("'''", '').replace("''", ''))
    if any(mark in text for mark in ('{{', '}}', '[[', ']]', '<', '>', '|', '\\')):
        return None
    if re.search(r'[A-Za-z]', text):
        return None
    return ' '.join(text.split())


def freeze(pdf, revision_file, stage, verify=True):
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != PDF_SHA:
            raise ValueError('PDF differs from the pinned Commons file.')
    eligible = []
    for page in json.loads(revision_file.read_text(encoding='utf-8')):
        leaf = int(re.fullmatch(re.escape(TITLE) + r'/(\d+)', page['title'])[1])
        revisions = page.get('revisions')
        if revisions and max(r['timestamp'] for r in revisions) > CUTOFF:
            raise ValueError(f'Leaf {leaf}: revision later than cutoff.')
        if leaf not in LEAVES or not revisions or not validated_by_second_reader(revisions):
            continue
        body = render(revisions[-1]['slots']['main']['*'])
        if body and len(body) >= 200:
            eligible.append((leaf, revisions[-1]['revid'], body))
    eligible.sort(key=lambda item: item[0])
    if len(eligible) < COUNT:
        raise ValueError(f'Only {len(eligible)} eligible validated leaves.')
    selected = eligible[:COUNT]

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, revision, body in selected:
        page_id = f'leaf{leaf:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        with tempfile.TemporaryDirectory() as scratch:
            subprocess.run(
                ['pdfimages', '-j', '-f', str(leaf), '-l', str(leaf), str(pdf), f'{scratch}/scan'],
                check=True,
            )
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
            stratum='N49', source=SOURCE, page_id=page_id, source_page=leaf, source_pdf_sha256=PDF_SHA,
            reference_revision=revision, reference_quality=4,
            collection='Ḥayāt al-lugha al-ʿArabiyya (Aḥmad Bayram, al-Maṭbaʿa al-Tūnisiyya, Tunis, 1931)',
            language='Arabic', script='Arab', era='20th century (1931 edition)', kind='Printed lecture monograph',
            publication_city='Tunis', publication_country='Tunisia',
            item_url=f'{ITEM}?page={leaf}', image_url=f'{PDF_URL}#page={leaf}',
            reference_url=f'{REVISION}{revision}',
            licence='Commons facsimile marked public domain. Arabic Wikisource contributors, '
                    'pinned revision under CC BY-SA 4.0.',
            convention=CONVENTION, contamination='Public historical edition. See the N49 pre-freeze audit.',
            publish_image=False, licence_permits_images=False, width=width, height=height,
            image_sha256=sha256(raw).hexdigest(), truth_sha256=sha256(truth).hexdigest(), truth_chars=len(body),
        ))
    (stage / 'source-pairs.jsonl').write_text(
        ''.join(json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows),
        encoding='utf-8',
    )
    if verify:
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
    build.add_argument('--no-verify', action='store_true', help='Skip gt_review draw digest check during initial staging.')
    args = parser.parse_args()
    if args.command == 'fetch':
        fetch(args.output)
    else:
        freeze(args.pdf, args.revision_file, args.stage, verify=not args.no_verify)
