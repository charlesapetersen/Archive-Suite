#!/usr/bin/env python3
"""Freeze L20 from the Commons DjVu and pinned French Wikisource revisions.

Source: Charles Baissac, *Le Folk-lore de l’Île-Maurice (Texte créole et
traduction française)* (Paris: Maisonneuve et Ch. Leclerc, 1888; *Les
Littératures populaires de toutes les nations*, vol. XXVII; preface signed
``Port-Louis, île Maurice, ancienne île de France, octobre 1887``). The scan
is the Robarts Library (University of Toronto) copy via Internet Archive
(``lefolkloredell00baisuoft``), uploaded to Wikimedia Commons as a 502-page
DjVu. All 20 validated (quality 4, ``Validée``, two distinct contributors)
Mauritian Creole recto leaves from Part I (*Contes et Légendes*, leaves
35–419, printed pages 5–389).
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

SOURCE = 'commons-baissac-folklore-maurice-1888'
DJVU_URL = (
    'https://upload.wikimedia.org/wikipedia/commons/1/13/'
    'Baissac_-_Le_Folk-lore_de_l%E2%80%99%C3%8Ele-Maurice%2C_1888.djvu'
)
DJVU_SHA = '1e350957faf923989c354c70b8de5322a225b73c855bd8e54075c6c8ebc92a52'
ITEM = (
    'https://commons.wikimedia.org/wiki/'
    'File:Baissac_-_Le_Folk-lore_de_l%E2%80%99%C3%8Ele-Maurice,_1888.djvu'
)
TITLE = 'Page:Baissac - Le Folk-lore de l’Île-Maurice, 1888.djvu'
REVISION = 'https://fr.wikisource.org/wiki/Special:PermanentLink/'

# Draw rule, fixed before any reader ran: take every odd-numbered (Mauritian
# Creole recto) leaf in Part I (Contes et Légendes, leaves 33–419, excluding
# the Part I half-title on leaf 31 and the bilingual riddles/French song
# commentary from leaf 421 onward) validated at proofread quality 4 (Validée)
# on French Wikisource with a distinct proofreader and validator account. That
# yields exactly 20 leaves (all taken): 5 full-page Creole rectos (35–43) and
# 15 end-of-tale Creole rectos carrying a continued French editorial footnote
# below the horizontal rule.
REVISIONS = {
    35: 13212328,
    37: 13359972,
    39: 13195023,
    41: 13335598,
    43: 13348366,
    45: 13959220,
    63: 13389659,
    73: 13648127,
    87: 13642557,
    105: 13635809,
    159: 13394108,
    191: 13142519,
    209: 12826730,
    245: 13426948,
    253: 13413439,
    361: 13406650,
    367: 13491132,
    375: 13308760,
    387: 13276221,
    419: 13400926,
}

# The Wikisource Index <pagelist> sets leaf 31 = printed page 1.
PRINTED_OFFSET = 30

CONVENTION = (
    'Read the printed Mauritian Creole body from top to bottom; when a '
    'French editorial footnote continues below the horizontal rule, read it '
    'after the Creole body. Omit the running header, printed page folio, and '
    'decorative tailpieces. Retain the 1888 Creole orthography and the literal '
    'printed forms of typographical errors recorded in French Wikisource '
    '{{corr}} tags (for example taeé, couteur, recréaut, tonrnoi). Join words '
    'hyphenated across line breaks and flatten whitespace.'
)

OUTER_WRAP = re.compile(
    r'^\s*<noinclude>\s*<pagequality\s+level="(\d+)"[^>]*/>\s*</noinclude>'
    r'(.*?)'
    r'<noinclude>\s*<references\s*/>\s*</noinclude>\s*$',
    re.S,
)
SAFE_TAGS = re.compile(
    r'<section\s+(?:begin|end)="(?:mfe|fr)"\s*/>'
    r'|<nowiki\s*/>'
    r'|<br\s*/?>'
    r'|<ref\s+follow="?[a-z0-9]+"?\s*>'
    r'|</ref>'
    r'|<poem(?:\s+style="[^"]*")?\s*>'
    r'|</poem>'
    r'|</?noinclude>',
    re.I,
)
INNER_TEMPLATE = re.compile(r'\{\{([^{}]*)\}\}')
SPACING_TEMPLATES = frozenset({'brn', 'em', 'interligne', 'séparateur', 'séparateur4'})


def _expand_template(match):
    parts = match[1].split('|')
    name = parts[0].strip().lower()
    if name == 'corr' and len(parts) == 3:
        # Diplomatic: keep the literal printed form (first argument).
        return parts[1]
    if name == 'alinéa' and len(parts) >= 2:
        return ' ' + parts[1] + ' '
    if name == 'bloc centré' and len(parts) == 2:
        return ' ' + parts[1] + ' '
    if name in SPACING_TEMPLATES:
        return ' '
    raise ValueError(f'Unexpected Wikisource template: {match[0]!r}')


def validated_body(wikitext):
    match = OUTER_WRAP.match(wikitext)
    if not match:
        raise ValueError(f'Unexpected page header/footer wrapper: {wikitext[:160]!r}')
    quality = int(match[1])
    if quality != 4:
        raise ValueError(f'Wikisource page is not validated (quality={quality}).')
    text = match[2]
    # Remove only structural tags; unwrap inner <noinclude> on leaf 45 where
    # visibly printed footnote continuation text is wrapped for transclusion.
    text = SAFE_TAGS.sub(' ', text)
    while True:
        expanded = INNER_TEMPLATE.sub(_expand_template, text)
        if expanded == text:
            break
        text = expanded
    text = text.replace("'''", '').replace("''", '')
    if re.search(r'[<>{}\[\]|]', text):
        raise ValueError(f'Unreviewed markup remains in body: {text[:240]!r}')
    body = unicodedata.normalize('NFC', unescape(text))
    body = ' '.join(body.split())
    return body, quality


def render_djvu_page(djvu, leaf, dest_png, renderer):
    # Render at native DjVu resolution (1346x2258) without downscaling.
    ppm = subprocess.run(
        [renderer, '-format=ppm', f'-page={leaf}', str(djvu), '-'],
        check=True, capture_output=True,
    ).stdout
    with Image.open(io.BytesIO(ppm)) as scan:
        width, height = scan.size
        if width < 1000 or height < 1600 or width >= height:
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
        raise ValueError('Unexpected leaf or revision selection for L20.')

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for leaf, (revision, wikitext) in sorted(selected.items()):
        body, quality = validated_body(wikitext)
        if len(body) < 150:
            raise ValueError(f'Incomplete reference on leaf {leaf} ({len(body)} chars).')
        page_id = f'p{leaf:03d}'
        stem = pages / f'{SOURCE}__{page_id}'
        png_path = stem.with_suffix('.png')
        width, height = render_djvu_page(djvu, leaf, png_path, renderer)
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='L20',
            source=SOURCE,
            page_id=page_id,
            printed_page=leaf - PRINTED_OFFSET,
            source_page=leaf,
            source_djvu_sha256=DJVU_SHA,
            reference_revision=revision,
            reference_quality=quality,
            collection='Charles Baissac, Le Folk-lore de l’Île-Maurice (Texte créole et traduction française), 1888',
            language='Mauritian Creole (with French editorial footnotes)',
            script='Latn',
            era='19th century (1888)',
            kind='Printed folklore with editorial footnotes',
            item_url=f'{ITEM}?page={leaf}',
            image_url=f'{DJVU_URL}#page={leaf}',
            reference_url=f'{REVISION}{revision}',
            licence='Public Domain (1888 imprint; author Charles Baissac died 1892; '
                    'Robarts Library, University of Toronto scan via Internet Archive '
                    'lefolkloredell00baisuoft, Wikimedia Commons). French Wikisource '
                    'contributors, pinned validated revision under CC BY-SA 4.0.',
            convention=CONVENTION,
            contamination='Public historical edition (French Wikisource, validated '
                          'level 4). See the L20 pinned CHURRO-DS audit.',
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
    parser.add_argument('revision_file', type=Path, help='List of 20 pinned MediaWiki query pages.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--renderer', default='ddjvu')
    parser.add_argument('--skip-verify', action='store_true')
    args = parser.parse_args()
    freeze(args.djvu, args.revision_file, args.stage, args.renderer, skip_verify=args.skip_verify)
