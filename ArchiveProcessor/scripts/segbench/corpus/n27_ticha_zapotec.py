#!/usr/bin/env python3
"""Freeze N27 from Ticha's checked Colonial Valley Zapotec manuscript transcriptions.

Source: Ticha, a digital text explorer for Colonial Zapotec (Lillehaugen, Broadwell,
Oudijk, Allen, Plumb and Zarafonetis, Haverford College, 2016-), CC BY-NC-SA 4.0.
Handwritten Zapotec bills of sale, testaments, receipts and petitions written by
town scribes in the Valley of Oaxaca, 1642-1744, and held at the Archivo General
de la Nacion, the Archivo Historico de Notarias del Estado de Oaxaca, the Archivo
General del Poder Ejecutivo del Estado de Oaxaca and the Archivo Historico de
Tlacolula de Matamoros.

Draw rule, fixed from the publisher's metadata before any reader ran:
1. Ticha's handwritten-manuscript list, language ``Zapotec`` and transcription
   status ``Completed and Checked`` (22 documents).
2. Keep a document only if its transcription is page-aligned: one page, or every
   page of the published page range carries exactly one ``[page]`` marker
   (13 documents, 24 pages).
3. Add the one Ticha digital edition marked ``Percent Needs Review 0``, the 1744
   San Sebastian Teitipac testament (5 pages, one edition page per image).
4. Drop a page whose transcription notes untranscribed content (``[firmas]``,
   ``[más firmas]``: both SDE677 pages) or that has fewer than 150 characters
   after rendering (SDE702c page 700, ``Blanca``; SDE715b page 811 and SDE700b
   pages 714-715, endorsements and signatures).
That leaves 23 pages (18 documentary pages and 5 edition pages); all are frozen.

The pinned transcription fragments and stitched Deep Zoom images are hashed in
``PAGES``; a changed upstream page fails the freeze.
"""
from argparse import ArgumentParser
from hashlib import sha256
from html import unescape
import io
import json
import math
from pathlib import Path
import re
import time
import unicodedata
from urllib.request import Request, urlopen

from PIL import Image

import gt_integrity as gt

SOURCE = 'ticha-colonial-zapotec'
SITE = 'https://ticha.haverford.edu'
HEADERS = {'User-Agent': 'Mozilla/5.0 (Macintosh) ArchiveSuite-bench/1.0'}
MIN_CHARS = 150

# (document, page) -> (transcription fragment SHA-256, stitched image SHA-256),
# filled from the first fetch and confirmed by a second independent fetch.
PAGES = {
    ('SME666', '832'): (
        '8101316ab7466ad4e4d46263e161e88056fad12712f2b5314a3f77533ac18e6f',
        'e71a75b3dfb1f986d55f1fee13f535d3a3e3435bd62073d7c425f378c2ff1e3d'),
    ('SDE715b', '808'): (
        '6552bee0b00217e369c7e9ffa4c215c45ce4e938e6b1a74ca4e9bc023364718d',
        'c3cd2dda34bbcddc10f5db037ba317c4e860f27e4a04a039e2b2300af716a847'),
    ('SDE715b', '809'): (
        '1127a07d0aff33878609302492dd3cee82bdb999fcf2adea4b3ced4355d35d78',
        'cd7ee6c88d6b92a87d9085e7839ac58c788438a8f411c1653863a0b7c2b7dd9a'),
    ('SDE715b', '810'): (
        '2aa7dfa7e42070a4e249e7f50f3f8fa96d9e34272abca687e3485d2011a2da68',
        '0e91abeb7a8e9fa574f303560d3e2751b28e23f3cdf755ac96f75a144c4d15d4'),
    ('Al642', '40r'): (
        '9621e7e058a6ea97ef41e2de0b311b705e038dceec1bb497176c36087468cc10',
        '8c45e9a2736ab0e2f8a6fddc73d56a1e1ec9ab981d562c9f7b6fe90dc8cbbf60'),
    ('Al642', '40v'): (
        'b23a85ba1162a4e2f2b1b566cf5e16009c5b60d8f84b7ec84b068e3fdd6d6dca',
        '98a2440193e9888ee2c44c75c105e3d82e63db86a486e2d7b8be37cc898deaff'),
    ('Al698', '48r'): (
        '007af9bbb64c845c99a0cd328a451e15eb03107a32861ef6f283f82dfbb87984',
        'a07f44931aa4a78481f778fd22dcaf0b95fd30545be3fd14a36f4d676a0501f3'),
    ('SDE679', '777'): (
        '313698f855b92d88a3bad7aeecc0287506544bc5bd3e6307cb6d381df80a12c4',
        '1922d596ab895c7831253055ba2961472ff96833173473ff3ba42eb599effa71'),
    ('Al700', '48v'): (
        'ac488b307f5d7fcb69b6ab85b6ac5d7730c094ffec29d1013a70344cede13fa9',
        'f663cbab1e90af7825d2d67efe728099627f97df99db69f38c164de0d7ebd02a'),
    ('Tl675a', '4r'): (
        '28780d144c8ed28086b68995a6107cf833d28f1756bb77dd34efc98c63a7c13e',
        'cb20454c03e57c310c2dc037aeb5b43f51795108c4541e4ef18f8ae3ce1d5017'),
    ('Al709b', '52r'): (
        '5203ca5393822808abf1006d2d1a383afd9f512e73584812c46b5d80901eb26e',
        '77503387feb95f7a65cf23ae4525ec105e3ed215a4e1db62793a73249a8fc148'),
    ('Al709a', '50r'): (
        'd8af36512cfd2121c5eba222f8b4e468372ef99e5e8f272224e6d64bf7757d24',
        '29fa536dd485cd7495d5117dcb4e24a0685ceb1f506d91241299cf79f9b46c8b'),
    ('SDE700b', '712'): (
        '72c37beb39f19d350f6ce24b7b33439aa8ba89e584cb84fad6e78a43614bdaea',
        'c5877dfec4ca9648012c4ab816efcd03c42a3c85a66142e58587ca14419b4061'),
    ('SDE700b', '713'): (
        'c9688a9423a3aaa62a1c91202649d1f4f88c7dfdb30ca3636597bac855393e69',
        '69fa99d0feed1335126723d1ce9e900e575ec03393d0666ff72b0dc93032be27'),
    ('SDE701b', '695'): (
        '88f5e1730e79ffee4026de2d8fa1afb72fa75970562d2ad25bff63356073c53a',
        'ce539ec5b7f2ed461868c1e7f8e1803f15b632f8093d451ecb6e97eebebac631'),
    ('SDE702c', '698'): (
        '2b467eeedadbf0dbfa90283c7143d346277a651f472373dfaae02bc82dd267fc',
        '57cbe9fb4f1fc9c7c256109ce66bd9c6f0fbdcf73a8cc744538737af83752f07'),
    ('SDE702c', '699'): (
        '57a73750c67e61917e87654da270693f4dd9806478eae0291a3f62765c1f0a7a',
        '7e3249f126133065becdb3b682b37d764eb345255100b3c565ebe4a28f26719a'),
    ('SDE702c', '701'): (
        'cf2ac5a34c82b24879b891703b393c9d7eed0d4d13f8f4851a245e92caeb815e',
        '80f946830030e7041462c77f2d788435327f8bc9125c46068ff8ebf4d208cf88'),
    ('Te744', '7r'): (
        'bea6a6ba1517a8b0b715383f90651ded58673bec301b06b1f41a7a4b8a8ca32e',
        'c904bf9f1fd1f7b0b47db6c09c299a311339ed0ee40c13e1e84643fd9e93a9f2'),
    ('Te744', '7v'): (
        '1f653988be7f4a442b77dd362d5842f284854ad1834974d2d633f7d184907830',
        'd79cf34bb0e026c692d63f920a1c04343b313f531019e3f977ec371a65c6c8b8'),
    ('Te744', '8r'): (
        '43cb3abdf65f186494d61dac3d64ba54a721cc86b53e7544ac10c7682d92ee2f',
        '52936e240e907218d71f95557fe504b40d001c0801ef36eaaf381e9207007738'),
    ('Te744', '8v'): (
        '183a3b085b38c0edecd3e03a51a0f916a0efbdebc172a40133381d76576b2229',
        '53a9ba0c2c23744fc15943dc0cc98a237fe75f5fe267343c11abd00c6cb2c6d2'),
    ('Te744', '9r'): (
        '2551d3025c518fa32cbadece5eb3480d3b0dfc1e29b539b2184c85988e7dd9c0',
        '6c9b67bc7ab2d89a1c1931a587ca0e8c7173431a750be95fac6b12bf0e13944e'),
}

DOCUMENTS = [
    # Checked, page-aligned handwritten documents (rule steps 1-2).
    'SME666', 'SDE715b', 'Al642', 'Al698', 'SDE679', 'Al700', 'Tl675a', 'Al709b',
    'Al709a', 'SDE700b', 'SDE677', 'SDE701b', 'SDE702c',
]
EDITION = 'Te744'
EDITION_PAGES = ['7r', '7v', '8r', '8v', '9r']

NOTES = re.compile(r'\[(?:firmas|más firmas)\]', re.I)
PAGE_MARK = re.compile(r'\[(\d+[rv]?)\]')
BRACKET = re.compile(r'\[([^\[\]]*)\]')

CONVENTION = (
    'Full manuscript page. Read the Colonial Valley Zapotec text and any Spanish notarial '
    'lines, names, dates and amounts line by line. Keep abbreviations as written (the editors’ '
    'bracketed expansions are omitted), write superscript letters inline, and omit editorial '
    'notes, page numbers, column rules and illegibility marks.'
)


def fetch(url):
    for attempt in range(4):
        try:
            with urlopen(Request(url, headers=HEADERS), timeout=60) as reply:
                return reply.read()
        except OSError:
            if attempt == 3:
                raise
            time.sleep(5 * (attempt + 1))


def expand_pages(spec):
    pages = []
    for part in (piece.strip() for piece in spec.split(',')):
        bounds = part.split('-')
        if len(bounds) == 1:
            pages.append(bounds[0])
        elif bounds[0][-1] in 'rv':
            width = len(bounds[0]) - 1
            half = lambda p: int(p[:-1]) * 2 + (p[-1] == 'v')
            pages += [f'{n // 2:0{width}d}{"rv"[n % 2]}' for n in range(half(bounds[0]), half(bounds[1]) + 1)]
        else:
            pages += [str(n) for n in range(int(bounds[0]), int(bounds[1]) + 1)]
    return pages


def render(text):
    """Turn one page's published transcription into the reference text."""
    # Diplomatic, as in the retired N27 draw: Ticha brackets hold the editors' expansions of
    # abbreviations, supplied letters and notes, none of which is written on the page.
    text = BRACKET.sub('', text)
    text = text.replace('#', '').replace('|', ' ')
    if re.search(r'[<>{}\[\]]', text):
        raise ValueError(f'Unhandled markup: {text[:200]!r}')
    lines = (' '.join(line.split()) for line in unicodedata.normalize('NFC', text).splitlines())
    return '\n'.join(line for line in lines if line) + '\n'


def html_lines(fragment):
    """Flatten Ticha's HTML transcription: <br>, <p>, <div> and <lb> end lines."""
    fragment = ' '.join(fragment.split())
    fragment = re.sub(r'<br\s*/?>|</?(?:p|div|lb)\b[^>]*>', '\n', fragment)
    fragment = re.sub(r'<br/ ', '\n', fragment)  # one unclosed <br/ in the publisher's HTML
    fragment = re.sub(r'</?(?:sup|span|strong)\b[^>]*>', '', fragment)
    return unescape(fragment)


def document_pages(doc_html):
    spec = re.search(r'data-pages="([^"]*)"', doc_html)[1]
    start = doc_html.index('id="transcription"')
    fragment = doc_html[doc_html.index('>', start) + 1:doc_html.index('id="submitTranscription"')]
    fragment = fragment[:fragment.rindex('</div>')]
    pages = expand_pages(spec)
    if len(pages) == 1:
        return {pages[0]: fragment}
    marks = PAGE_MARK.findall(fragment)
    if sorted(marks) != sorted(pages) or len(set(marks)) != len(marks):
        raise ValueError(f'Transcription is not page-aligned: {spec} vs {marks}')
    pieces = PAGE_MARK.split(fragment)
    return {pieces[i]: pieces[i + 1] for i in range(1, len(pieces), 2)}


def edition_page(page_html):
    start = page_html.index('id="transcription-tab"')
    fragment = page_html[page_html.index('>', start) + 1:page_html.index('</div>', start)]
    image = re.search(r'"/images/dzi/" \+ "([^"]+)\.dzi"', page_html)[1]
    return fragment, image


def stitch(stem):
    """Rebuild the full-resolution scan from Ticha's Deep Zoom tiles."""
    meta = fetch(f'{SITE}/images/dzi/{stem}.dzi').decode()
    width = int(re.search(r'Width="(\d+)"', meta)[1])
    height = int(re.search(r'Height="(\d+)"', meta)[1])
    tile = int(re.search(r'TileSize="(\d+)"', meta)[1])
    overlap = int(re.search(r'Overlap="(\d+)"', meta)[1])
    fmt = re.search(r'Format="(\w+)"', meta)[1]
    level = math.ceil(math.log2(max(width, height)))
    canvas = Image.new('RGB', (width, height))
    for col in range(math.ceil(width / tile)):
        for row in range(math.ceil(height / tile)):
            data = fetch(f'{SITE}/images/dzi/{stem}_files/{level}/{col}_{row}.{fmt}')
            with Image.open(io.BytesIO(data)) as piece:
                x0, y0 = col * tile - (overlap if col else 0), row * tile - (overlap if row else 0)
                canvas.paste(piece.convert('RGB'), (x0, y0))
    return canvas


def download(cache):
    (cache / 'html').mkdir(parents=True, exist_ok=True)
    for doc in DOCUMENTS:
        (cache / 'html' / f'{doc}.html').write_bytes(fetch(f'{SITE}/en/texts/{doc}/'))
    for n in range(len(EDITION_PAGES)):
        (cache / 'html' / f'{EDITION}_{n}.html').write_bytes(fetch(f'{SITE}/en/text/{EDITION}/{n}/'))


def draw(cache):
    """Yield (doc, page, fragment, published URL, image stem, kind) for every page of the rule."""
    for doc in DOCUMENTS:
        doc_html = (cache / 'html' / f'{doc}.html').read_text(encoding='utf-8')
        for page, fragment in document_pages(doc_html).items():
            yield doc, page, html_lines(fragment), fragment, f'{SITE}/en/texts/{doc}/', f'{doc}_{page}'
    for n, page in enumerate(EDITION_PAGES):
        page_html = (cache / 'html' / f'{EDITION}_{n}.html').read_text(encoding='utf-8')
        fragment, stem = edition_page(page_html)
        if stem != f'{EDITION}_{page}':
            raise ValueError(f'Edition page {n} shows {stem}, expected {EDITION}_{page}')
        yield EDITION, page, unescape(fragment), fragment, f'{SITE}/en/text/{EDITION}/{n}/', stem


def freeze(cache, stage, record_pins=False, skip_verify=False):
    pages_dir = stage / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows, pins = [], {}
    for doc, page, text, fragment, url, stem in draw(cache):
        if NOTES.search(text):
            continue
        truth = render(PAGE_MARK.sub('', text))
        if len(truth.strip()) < MIN_CHARS:
            continue
        page_id = f'{doc}-{page}'
        png = pages_dir / f'{SOURCE}__{page_id}.png'
        if not png.exists():
            stitch(stem).save(png, format='PNG')
        with Image.open(png) as scan:
            width, height = scan.size
        fragment_sha = sha256(fragment.encode()).hexdigest()
        image_sha = sha256(png.read_bytes()).hexdigest()
        pins[(doc, page)] = (fragment_sha, image_sha)
        if not record_pins and PAGES.get((doc, page)) != (fragment_sha, image_sha):
            raise ValueError(f'{page_id}: upstream transcription or scan differs from the pinned page')
        truth_bytes = truth.encode('utf-8')
        (pages_dir / f'{SOURCE}__{page_id}.txt').write_bytes(truth_bytes)
        rows.append(dict(
            stratum='N27',
            source=SOURCE,
            page_id=page_id,
            ticha_id=doc,
            source_page=page,
            transcript_html_sha256=fragment_sha,
            collection='Ticha: a digital text explorer for Colonial Zapotec (Haverford College)',
            language='Colonial Valley Zapotec (with Spanish notarial lines)',
            script='Latn',
            era='17th–18th century (1642–1744)',
            kind='Handwritten manuscript',
            item_url=url,
            image_url=f'{SITE}/images/dzi/{stem}.dzi',
            licence='CC BY-NC-SA 4.0 (Ticha transcriptions and images, Haverford College); '
                    'originals held by Oaxacan and Mexican archives.',
            convention=CONVENTION,
            contamination='Public scholarly digital edition (Ticha). See the N27 pinned CHURRO-DS audit.',
            publish_image=False,
            licence_permits_images=False,
            width=width,
            height=height,
            image_sha256=image_sha,
            truth_sha256=sha256(truth_bytes).hexdigest(),
            truth_chars=len(truth),
        ))
    if record_pins:
        print(json.dumps({f'{d}|{p}': v for (d, p), v in pins.items()}, indent=1))
    elif set(pins) != set(PAGES):
        raise ValueError('Draw differs from the pinned page list.')
    if not skip_verify:
        gt.verify_draws(rows)
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')
    return rows


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('cache', type=Path, help='Folder for the fetched Ticha HTML.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--download', action='store_true', help='Fetch the publisher pages first.')
    parser.add_argument('--record-pins', action='store_true', help='Print pins instead of checking them.')
    parser.add_argument('--skip-verify', action='store_true')
    args = parser.parse_args()
    if args.download:
        download(args.cache)
    freeze(args.cache, args.stage, record_pins=args.record_pins, skip_verify=args.skip_verify)
