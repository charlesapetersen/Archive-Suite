#!/usr/bin/env python3
"""Freeze L24 from the Commons DjVu and pinned French Wikisource revisions.

Source: Alfred Parépou, *Atipa (roman guyanais)* (1885), the first novel
written in French Guianese Creole. The scan is the Google Books copy of the
Nettie Lee Benson Latin American Collection, University of Texas at Austin
copy (call number PQ 3959 P367), uploaded to Wikimedia Commons as a 238-page DjVu. Forty
Creole prose pages, proofread (quality 3, ``Corrigée``) on French Wikisource
by one contributor in July 2023 (account Darmo117, renamed Danÿa in 2024).
"""
from argparse import ArgumentParser
from hashlib import file_digest, sha256
from html import unescape
import io
import json
from pathlib import Path
import re
import subprocess
import unicodedata

from PIL import Image

import gt_integrity as gt

SOURCE = 'commons-parepou-atipa-1885'
DJVU_URL = (
    'https://upload.wikimedia.org/wikipedia/commons/0/02/'
    'Par%C3%A9pou_-_Atipa%2C_1885.djvu'
)
DJVU_SHA = '68975a9616210adb454e40fabc3fbcb2c86ea05c6941e9d4127ef385b46d9f68'
ITEM = 'https://commons.wikimedia.org/wiki/File:Par%C3%A9pou_-_Atipa,_1885.djvu'
TITLE = 'Page:Parépou - Atipa, 1885.djvu'
REVISION = 'https://fr.wikisource.org/wiki/Special:PermanentLink/'

# Draw rule, applied to the 238 pinned pages before any reader ran: keep
# leaves 13 and later (chapter I onward; the French preface and front matter
# are excluded) at quality 3 or 4 whose body has no template, footnote, link
# or other markup beyond <nowiki/> paragraph guards and wiki italics, and at
# least 800 characters after whitespace collapse. That leaves 136 leaves;
# take the 40 at positions round(i * 135 / 39), i = 0..39.
REVISIONS = {
    14: 13403632, 17: 13403636, 22: 13403640, 28: 13403644, 34: 13403651,
    38: 13403656, 44: 13403661, 50: 13403667, 54: 13403671, 57: 13403676,
    65: 13403686, 68: 13403690, 74: 13403696, 77: 13403701, 82: 13403705,
    86: 13403709, 89: 13403712, 97: 13403721, 100: 13403725, 108: 13403732,
    111: 13403735, 118: 13403742, 124: 13403746, 133: 13403754, 137: 13403759,
    141: 13401860, 147: 13403767, 151: 13403771, 159: 13403781, 165: 13403785,
    170: 13403791, 177: 13403798, 187: 13403812, 198: 13403824, 202: 13403828,
    205: 13403831, 217: 13403844, 220: 13403847, 228: 13403856, 232: 13403860,
}

# The Wikisource Index <pagelist> sets leaf 7 = printed page 1.
PRINTED_OFFSET = 6

CONVENTION = (
    'Read the printed French Guianese Creole body from top to bottom. Omit the '
    'running folio (“— 131 —”) and the “Digitized by Google” mark. Join words '
    'hyphenated across a line end and retain the 1885 Creole orthography (ò, è, é, ç) exactly as '
    'published on French Wikisource.'
)

QUALITY = re.compile(r'<pagequality\s+level="(\d+)"[^>]*/>')
NOINCLUDE = re.compile(r'<noinclude>.*?</noinclude>', re.S)
NOWIKI = re.compile(r'<nowiki\s*/>')


def proofread_body(wikitext):
    quality_match = QUALITY.search(wikitext)
    if not quality_match or int(quality_match[1]) < 3:
        raise ValueError('Wikisource page is not proofread (quality < 3).')
    # The header holds only <pagequality/>, the footer only <references/>.
    text = NOINCLUDE.sub('', wikitext)
    text = NOWIKI.sub('', text)
    text = text.replace("'''", '').replace("''", '')
    if re.search(r'[<>{}\[\]|]', text):
        raise ValueError(f'Unreviewed markup in body: {text[:200]!r}')
    body = unicodedata.normalize('NFC', unescape(text))
    body = ' '.join(body.split())
    return body, int(quality_match[1])


def render_djvu_page(djvu, leaf, dest_png, renderer):
    ppm = subprocess.run(
        [renderer, '-format=ppm', '-scale=300', f'-page={leaf}', str(djvu), '-'],
        check=True, capture_output=True,
    ).stdout
    with Image.open(io.BytesIO(ppm)) as scan:
        width, height = scan.size
        if width < 600 or height < 800 or width >= height:
            raise ValueError(f'Unexpected render dimensions {width}x{height} for leaf {leaf}.')
        scan.save(dest_png, format='PNG')
    return width, height


def freeze(djvu, revision_file, stage, renderer, skip_verify=False):
    with djvu.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != DJVU_SHA:
            raise ValueError('DjVu differs from the pinned Commons file.')
    selected = {}
    for item in json.loads(revision_file.read_text(encoding='utf-8')):
        title = re.fullmatch(re.escape(TITLE) + r'/(\d+)', item['title'])
        if not title or int(title[1]) in selected:
            raise ValueError(f'Unexpected or repeated Wikisource page: {item["title"]}')
        rev, = item['revisions']
        selected[int(title[1])] = (rev['revid'], rev['slots']['main']['content'])
    if {leaf: rev for leaf, (rev, _) in selected.items()} != REVISIONS:
        raise ValueError('Unexpected leaf or revision selection for L24.')

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, (revision, wikitext) in sorted(selected.items()):
        body, quality = proofread_body(wikitext)
        if len(body) < 800:
            raise ValueError(f'Incomplete reference on leaf {leaf} ({len(body)} chars).')
        page_id = f'p{leaf:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        png_path = stem.with_suffix('.png')
        width, height = render_djvu_page(djvu, leaf, png_path, renderer)
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='L24',
            source=SOURCE,
            page_id=page_id,
            printed_page=leaf - PRINTED_OFFSET,
            source_page=leaf,
            source_djvu_sha256=DJVU_SHA,
            reference_revision=revision,
            reference_quality=quality,
            collection='Alfred Parépou, Atipa (roman guyanais), 1885',
            language='French Guianese Creole',
            script='Latn',
            era='19th century (1885)',
            kind='Printed novel',
            item_url=f'{ITEM}?page={leaf}',
            image_url=f'{DJVU_URL}#page={leaf}',
            reference_url=f'{REVISION}{revision}',
            licence='Public Domain (1885 imprint; Google Books scan of the University of Texas '
                    'at Austin Benson Latin American Collection copy, Wikimedia Commons). '
                    'French Wikisource contributors, pinned revision under CC BY-SA 4.0.',
            convention=CONVENTION,
            contamination='Public historical edition (French Wikisource, proofread 2023). '
                          'See the L24 pinned CHURRO-DS audit.',
            publish_image=False,
            licence_permits_images=True,
            width=width,
            height=height,
            image_sha256=sha256(png_path.read_bytes()).hexdigest(),
            truth_sha256=sha256(truth).hexdigest(),
            truth_chars=len(body),
        ))
    if not skip_verify:
        gt.verify_draws(rows)
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('djvu', type=Path)
    parser.add_argument('revision_file', type=Path, help='List of 40 pinned MediaWiki query pages.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--renderer', default='ddjvu')
    parser.add_argument('--skip-verify', action='store_true')
    args = parser.parse_args()
    freeze(args.djvu, args.revision_file, args.stage, args.renderer, skip_verify=args.skip_verify)
