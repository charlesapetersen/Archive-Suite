#!/usr/bin/env python3
"""Freeze L23 from the facsimile edition of *Cartas Brasileiras* (CE-DOHS, UEFS).

Source: ``Vol_1-CD_1.pdf``, CD-ROM 1 of *Cartas Brasileiras: edicao semidiplomatica*
(Zenaide de Oliveira Novais Carneiro, org.; text editors Mariana Fagundes de Oliveira,
Klebson Oliveira and Adilson Silva de Jesus; UEFS Editora, Feira de Santana, 2011,
ISBN 978-85-99799-35-2), 208 letters of 1809-1904 held by the Instituto Geografico e
Historico da Bahia. From PDF page 190 on, each page carries one facsimile image of one
manuscript page beside the semi-diplomatic edition of exactly that page. All rights
reserved: images and reference text are never published (owner, 2026-12-17).

Read from the pinned PDF (SHA-256 in ``PDF_SHA256``, the Internet Archive capture of the
publisher's file) with ``mutool`` (text and fonts) and ``pdfimages`` (original JPEGs).

Draw rule, fixed from a font and image census before any reader ran:
1. PDF pages 190-602 that carry exactly one image, 500 pixels or more on the long side.
2. Edition text is the page's body-size, non-italic text. Italic text is the editors'
   expansion of abbreviations and is not on the scan (omitted, as L12 omits ``<ex>``).
   Smaller text above the body is the editors' description of the document (dropped);
   a page's folio label (``4v.``) is dropped.
3. Drop a page with a footnote (any text under 8 pt, or small text after the body begins),
   with an editorial mark (``[ ] < > { }``, ``...``), with a first-page description that
   is not smaller than its body, or with fewer than 150 reference characters.
4. Keep only letters whose catalogue place is a Brazilian place (drop ``NOT_BRAZIL``: written
   abroad, or with no place in the catalogue).
5. Order the letters by the SHA-256 of ``Carta N``. Take each letter's first remaining
   page in that order, then each letter's second remaining page, and so on, to 40.

Reference: manuscript lines are the edition's ``|`` line ends, whitespace collapsed,
NFC. No reference text was edited.
"""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import unicodedata

from PIL import Image

import gt_integrity as gt

SOURCE = 'cartas-brasileiras-vol1-cd1'
PDF_NAME = 'Vol_1-CD_1.pdf'
PDF_SHA256 = 'ba993f9e50f785875de074e54cbed98e027c82d73df90091cf2121cbb93f6151'
PDF_BYTES = 15514343
WAYBACK = 'https://web.archive.org/web/20210812195526/'
PDF_URL = ('http://www5.uefs.br/cedohs/assets/files/Cartas%20Brasileiras/'
           'Cartas%20Brasileiras%20-%20%20volume%201/Vol_1-CD_1.pdf')
FIRST_PAGE, LAST_PAGE = 190, 602
MIN_CHARS = 150
MIN_SIDE = 500
TARGET = 40
SMALL = 8   # points: footnote call numbers and notes
FOLIO = re.compile(r'^\d+[rv]\.?$')
MARKS = re.compile(r'[\[\]<>{}]|\.\.\.')
HEAD = re.compile(r'^Carta (\d+)$')

# (carta, pdf page) -> (image SHA-256, reference SHA-256), filled from the first run
# and confirmed by a second independent extraction.
PAGES = {
    (2, 192): (
        '8a7cc0366daf7d9ca29a94678598e1ddf1cb2b20df9189879c9290c21f1a0d24',
        'a1c47d47a6b7f16404d27775bf6481b5165471ab66139012b28f84e79e551d05'),
    (4, 193): (
        '637f117f8030cd7c00b31e62e0d93743a07cd713ba9fea4c9e7d6eab1fabd842',
        '750dbd87405fcf77b9ec87c2ecb7cb67a0742017f083821b1ac51493d7239812'),
    (7, 197): (
        '03b79f95c9b827b204ef7a11ba4c0edec786618c395da0f4de95c05df65ea09d',
        '63573d006bd40b8d71194eec38725d53336ddf8773a9b3fd38f68dff39d649c5'),
    (17, 212): (
        'c81fd2591b6f88a7c9828bf9c5b4bce5495493fdae65f5de0a08b71e54eade42',
        '588ab950b635d46bf158f7a0b6a945d47291940c6ab8639bdbd0b3a49f29f337'),
    (18, 216): (
        '400c22f53e0f7300abf87c8f8987c372eeba877aa31fae76e3b8df0067c6d688',
        'c6468c61fcf37500671106b19d8c08f049f520009173003b111624adf801f786'),
    (20, 220): (
        '14e4d209f494ccc8dfdee257856a0d586ff9040bc755a2a99e0e68d3d63d4ca8',
        'd99b17ab44529d3774d2e7d9cc2cca34be035aa644651ad4326697686d0a39f5'),
    (27, 233): (
        '6fa2a32696a0aa1acd2309eec8b136c7f2ca1c632c94032eef1a9f71398fc342',
        '9bf85d780da4deb9994bf5c454c2286c6aa764a706a9892232f6b885ec697faf'),
    (29, 235): (
        '3b6c4010a62c2ed495bca77a0921f0621e04d5f31ad9d4812e1feb72c8ad966d',
        '72f73c6a4e35091fb343dd3e3ec3d8cb30d75bdf9cb2fcac81233e21b382b47a'),
    (37, 254): (
        'caf2daca7993eb81f688a01efdf0144104f70e9a73ea8b3072b78110c457ed43',
        '491c57bf004601ade63676759999120ba0ccfd17695f5fa10bf7f1afac6da37c'),
    (65, 321): (
        'ea91847521146ce86c4e543d6eaaecc893c83386b9c7d3c4b274b63f36aea571',
        '4348ec81f612bc00d1de65b12a189c71e15596369eb54a0c5be3cad42c2b694b'),
    (68, 325): (
        '46d47523e17f18bed6bbed5e47960e69a40d8237cc58712ebdcbeaecbd0e6ca8',
        '8816b75457ad2606f1010d17e473cbcbd23feddc25fbbc8faac46b89132b7374'),
    (76, 337): (
        '940f371bb2099edff3aa7e5e4e90834cb15ea1de8844da07de99e100ad47895a',
        '9d172188af5b377dfbcf152384a3497465fa3a635f6b7a4bdaa7a0cf10daeb87'),
    (96, 376): (
        'd89e42fc63d879aa759fb15272d13fe351ecdf0ef2915a6979f36dc45611c7ec',
        'e9b77a108d814e9badfa036ec7f94853f71422261da530cd4ee344e8c6619eb7'),
    (97, 377): (
        'a15af7bf31745a4d21a0307202e0e7f46d8ad82d5f5bff41a1c10db008221ca7',
        '6af9d3ef46b2b9685df84a3b74a7bbef2ad41c4f52c3008236b4121758611ba1'),
    (98, 380): (
        'f6e585452d46a6eb7f09f62dcc319d702da11258f6325a78d0ff80b32e751a16',
        'c0b422ac27847288140b7f5b010c005b65ce1c5200f9d24e0e2f0fe953ba7342'),
    (100, 382): (
        '06edebaa42643f23dc852abb7fa1b63f3c921e008979c013db13bea1c581f0ae',
        '3d370da52402aec03e26621a16152a5f638038ec093c0821c15f32c2deb091c3'),
    (103, 387): (
        'ccae6cd95c66e592fd178f48b37a1ac77c8ff3835a405f07ec2165ebac801e52',
        '8e68b033c1360c9d094b234ef03574c8e3d785777ac470ec23072723ebc91033'),
    (105, 389): (
        'e1c30605c3fffbf6ad0489f184b6525ae0776a06a99b070a114b6a7faf1812ab',
        '0ac885b517c6b5dab927d5b3bf997be2e63c81985a99eafe7bb8d1afd6eaa3e2'),
    (111, 409): (
        'c7dbe3f21f31df361db6d90cdc65ea1f56fde80fcda6fc2d6c1ba8d2420231f8',
        '7dc8c2534a035344513ce576085036721f36d095a3e242c3e89fca119c336493'),
    (113, 417): (
        '480059c45c5fb7497992c1bfc5e8658c0a7885c6a0dea54551f176a3369348a2',
        '40079d59d8c9ca182e023ece48f27c3a36f3195e51efc022c265d4d26136d6f5'),
    (115, 420): (
        '88e6858af073a878da3c9e8ba05ca2c3fff9199098db01ae028ba456d82a2905',
        '6e633148833a3cead0769617663255574b7db4bcdeb516ac8939e58572279937'),
    (117, 424): (
        '351355a4c255168ab2d8aa1a1b0f64ab112315af3bb58da6f9ed764af57d0137',
        '8a0ff43066faaa507d8895dc5aee5c2ede12b79d282c5e799babb19e24dd9e22'),
    (122, 435): (
        'eda2dd892847037aab36d2729f24a2430693972757b099c09cf8223943f90e2c',
        '300641d7a464b6445578e1c2dd5a2274a051f1db29fe6c85fce60214ef9983ea'),
    (124, 438): (
        '12b2c3fc4624dc73b55df28a8fbbaf4ee22aedee96f7d079c1575441dff166dc',
        '21dc261c6013c9ba44ace5de2856201001298d622b4f7018879049ceb05f4791'),
    (126, 445): (
        '96718b02b13bec293f5e0953533c808681b4f05501fd21d629705fe2013e8491',
        '654d18cd3cce89289a1c64e82e9aeade22d1ea13cf4d6b074cd5cdf89a21b215'),
    (129, 456): (
        '4eea1632ced89eb0dc7f4787f4db6818930c64f004ea81c8ee31928916133d09',
        '4eacac24b5d63be1de5065ccdd7b36bdd3984f63bb5c5946caeb19b1a2d272da'),
    (131, 463): (
        '2692b50f33bdb5d1d70b5b577802c0981892211fd2c802fde7ed7c91aa1143de',
        '9b01f4caf9d06c0ecb9818d4ed527165833c4215af96b00f4d743377a3f5d8dd'),
    (133, 470): (
        '9841f05f0c442bb6ff6a290962a7058ba9142c6536c2ee9fd5a9d258851c6f94',
        '8366c97dc6b17e27bbe6266bbdf3fc40faaecdda2814d36359b1906a14d453da'),
    (139, 480): (
        '5c4ea1f861fbbeb81d1e6fc4f11ae4a0ed3d5a8fb5e80540b87363d3f2e200da',
        '117420db9e541a0dd3f66c26a57800d9a85485aba7f3f144b83768f7935ef0d8'),
    (140, 481): (
        '3009c68d968558b7b8640bfc268e1ac45dfe7536d964ea2cde5122c57dbee5d0',
        '80700534d4c7e88f98d80bde84119af73eae7807d08c6ca52a329d05a6164064'),
    (142, 486): (
        '872814c129d383e3b263203f0259b869c760c4eda8120f10f7da6e39fb201043',
        '5f0300c04cc5f15943f81843ead8787f18c848ac3d4e5bfa4db1dc9d762b48f6'),
    (143, 488): (
        '580c744c6b07971c9a1df2656aeb12f262143f7730c304c1e9d2062d97dc12a4',
        '466b42211e9e85d0079568cd996363a92eb5349aefaa879765c24dd7f5370d72'),
    (144, 492): (
        'ed0bdc913751a887e686681ef7e676cc32cca8d91b8b450184c3e27bb113588a',
        '3d82faa32cdd66d8c73ea8eab1d69fd1b9d646570fba9065b5fd49219dff6421'),
    (147, 497): (
        'e5ec3d4bc2e54b8948413bff674d90a3aa00d22370c924d12ab2087e663b49df',
        'c47c61d2709f1ae26186d79a6f176c76cca0dd75268853f567e52246f15d5bbd'),
    (158, 509): (
        '19a1be06978899a55ddd6a6d9546043bd93df343d6f28606442dc8cdbb90a1ce',
        '6fcd7fc45b9a499de88d4ecb9b07b23ddce5fce11af6c0e4a72f7b7da82e6f0c'),
    (162, 517): (
        '4d1d53525369c15cbef9334085b190baa46c1a755aa9161baaa7032e76b5cdbe',
        '650127cc089e27d3534a59d7825c2f804231a9270ba24168d59553b43b1e907a'),
    (179, 547): (
        '2cf7cdbe0ca40da0fcd3dc44481211b0e298c12a6234fe9e02fa3352bf188852',
        '1c41678c65aebacff91ecb097f1da564047792394ba4c5bf586bfbd31427dba8'),
    (183, 558): (
        '886939c55c2f7bcda7b73b4f1bf23eb6408fbea3cfb009f6bd64edf3ada98eee',
        'dbc710f03ddfe68a231524c045d348b5ef53b6436fd33db983011eca88407bc6'),
    (193, 576): (
        'a41eba6767bbdbfa2380c5a9bef2c7585135ff1fa30f1ac2e00952c12a40e14d',
        '0aec995580a36458bf5abcb6a4229f1e959a6e2f8189f823e4b7d6c9b28576e4'),
    (205, 598): (
        '7568c79a9f03358d2365775de52edbf258c54276d84068423f86b03113794c5e',
        '5d6c6c57f7da2637e6ae52d86dcc8c354393f65e6aef741ff1d666dc9a2798ea'),
}

# Rule 4: the CE-DOHS catalogue (catalog-CAV.html, "Cartas para vários destinatários") gives each
# letter's place. These 83 letters have no Brazilian place there: written abroad (Buenos Ayres,
# Corrientes, Turim, Paris, Lisboa, ...), or with no place or a place the catalogue leaves blank.
NOT_BRAZIL = frozenset({
    23, 24, 32, 34, 36, 38, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56,
    57, 58, 59, 60, 61, 62, 63, 64, 67, 70, 71, 73, 74, 77, 78, 79, 80, 81, 82, 84, 85, 86, 87,
    88, 89, 91, 92, 93, 94, 145, 150, 151, 152, 154, 155, 156, 159, 160, 163, 168, 171, 172,
    173, 174, 175, 176, 177, 180, 181, 184, 186, 187, 188, 190, 198, 199, 200, 201, 202, 203
})
ABROAD = NOT_BRAZIL

CONVENTION = (
    'Full manuscript page of a private or official letter. Read the Portuguese text line by '
    'line as written: keep abbreviations, spelling, accents and hyphenation as on the page '
    '(the editors’ expansions are omitted), and omit the editors’ notes and folio labels.'
)


def run(*cmd):
    return subprocess.run(cmd, check=True, capture_output=True).stdout


def sha(data):
    return sha256(data).hexdigest()


def stext(pdf):
    """Page number -> list of (text, size, italic, bold, x, y) lines, in reading order."""
    data = json.loads(run('mutool', 'draw', '-q', '-F', 'stext.json', '-o', '-', str(pdf),
                          f'{FIRST_PAGE}-{LAST_PAGE}'))
    pages = {}
    for number, page in enumerate(data['pages'], FIRST_PAGE):
        lines = []
        for block in page['blocks']:
            for line in block.get('lines', []):
                font = line['font']
                lines.append((line['text'], round(font['size']), 'Italic' in font['name'],
                              'Bold' in font['name'], line['bbox']['x'], line['bbox']['y']))
        pages[number] = lines
    return pages


def head_of(lines):
    """The letter number on a page that opens a letter, else None."""
    for text, _, _, bold, _, y in lines:
        if bold and y < 560 and (found := HEAD.match(text.strip())):
            return int(found[1])


def parse_page(lines):
    """Return the reference text of one page, or raise ValueError naming the drop reason."""
    body = [ln for ln in lines if ln[5] < 560 and ln[0].strip() and not ln[3]]
    if not body:
        raise ValueError('no text')
    if any(size < SMALL for _, size, *_ in body):
        raise ValueError('footnote')
    size = max(s for _, s, *_ in body)
    started, parts, prev = False, [], None
    for text, s, italic, _, x, y in body:
        if s < size:
            if started:
                raise ValueError('footnote')
            continue   # the editors' description of the document
        if italic:
            continue
        if not started and FOLIO.match(text.strip()):
            continue
        started = True
        if prev and x < prev[0] and y > prev[1] + 5 and not parts[-1].endswith(' '):
            parts.append(' ')
        parts.append(text)
        prev = (x, y)
    if head_of(lines) and all(s == size for _, s, *_ in body):
        raise ValueError('ambiguous description')
    joined = ''.join(parts)
    if MARKS.search(joined):
        raise ValueError('editorial mark')
    lines_out = (' '.join(line.split()) for line in unicodedata.normalize('NFC', joined).split('|'))
    text = '\n'.join(line for line in lines_out if line) + '\n'
    if len(text.strip()) < MIN_CHARS:
        raise ValueError('short')
    return text


def images(pdf, work):
    """PDF page -> JPEG path for pages with exactly one image of at least MIN_SIDE."""
    listing = run('pdfimages', '-list', '-f', str(FIRST_PAGE), '-l', str(LAST_PAGE), str(pdf)).decode()
    count, out = {}, {}
    for row in listing.splitlines()[2:]:
        count[int(row.split()[0])] = count.get(int(row.split()[0]), 0) + 1
    work.mkdir(parents=True, exist_ok=True)
    for page, n in count.items():
        if n != 1:
            continue
        stem = work / f'p{page}'
        if not list(work.glob(f'p{page}-*.jpg')):
            run('pdfimages', '-j', '-f', str(page), '-l', str(page), str(pdf), str(stem))
        jpg = next(work.glob(f'p{page}-*.jpg'))
        with Image.open(jpg) as scan:
            if max(scan.size) >= MIN_SIDE:
                out[page] = jpg
    return out


def candidates(pdf, work, dropped=None):
    """Return {carta: [page dicts]} for every page that passes rules 1-4."""
    scans = images(pdf, work)
    letters, carta = {}, None
    for page, lines in stext(pdf).items():
        head = head_of(lines)
        carta = head or carta
        try:
            text = parse_page(lines)
        except ValueError as why:
            if dropped is not None:
                dropped[page] = why.args[0]
            continue
        if carta is None or carta in ABROAD:
            continue
        if page not in scans:
            if dropped is not None:
                dropped[page] = 'image'
            continue
        letters.setdefault(carta, []).append(dict(carta=carta, pdf_page=page, jpg=scans[page], truth=text,
                                                  first_page=bool(head), dateline=text.splitlines()[:3]))
    return letters


def draw(pdf, work):
    pages = candidates(pdf, work)
    order = sorted(pages, key=lambda c: sha256(f'Carta {c}'.encode()).hexdigest())
    chosen, depth = [], 0
    while len(chosen) < TARGET and any(len(pages[c]) > depth for c in order):
        for carta in order:
            if len(chosen) < TARGET and len(pages[carta]) > depth:
                chosen.append(pages[carta][depth])
        depth += 1
    return chosen


def freeze(pdf, work, stage, record_pins=False, skip_verify=False):
    pdf_bytes = pdf.read_bytes()
    if sha(pdf_bytes) != PDF_SHA256 or len(pdf_bytes) != PDF_BYTES:
        raise ValueError('source PDF differs from the pinned file')
    pages_dir = stage / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows, pins = [], {}
    for page in draw(pdf, work):
        carta, number = page['carta'], page['pdf_page']
        page_id = f'carta{carta:03d}-pdf{number}'
        jpg = pages_dir / f'{SOURCE}__{page_id}.jpg'
        jpg.write_bytes(page['jpg'].read_bytes())
        with Image.open(jpg) as scan:
            width, height = scan.size
        image_sha = sha(jpg.read_bytes())
        truth_bytes = page['truth'].encode('utf-8')
        pins[(carta, number)] = (image_sha, sha(truth_bytes))
        if not record_pins and PAGES.get((carta, number)) != pins[(carta, number)]:
            raise ValueError(f'{page_id}: image or reference differs from the pinned page')
        (pages_dir / f'{SOURCE}__{page_id}.txt').write_bytes(truth_bytes)
        rows.append(dict(
            stratum='L23',
            source=SOURCE,
            page_id=page_id,
            carta=carta,
            source_page=number,
            first_page_of_letter=page['first_page'],
            collection='Cartas Brasileiras, edição semidiplomática (CE-DOHS, Universidade Estadual de '
                       'Feira de Santana): Vol. 1, CD 1, cartas para vários destinatários, 1809–1904; '
                       'originals in the Instituto Geográfico e Histórico da Bahia',
            language='Portuguese (19th-century Brazilian)',
            script='Latn',
            era='19th century (1809–1904)',
            kind='Handwritten manuscript',
            item_url=f'{WAYBACK}{PDF_URL}',
            source_pdf_sha256=PDF_SHA256,
            licence='© UEFS Editora, all rights reserved (Cartas Brasileiras, 2011); originals in the '
                    'Instituto Geográfico e Histórico da Bahia. Used for evaluation only; never published.',
            convention=CONVENTION,
            contamination='Scholarly semi-diplomatic edition (UEFS Editora). See the L23 pinned CHURRO-DS audit.',
            publish_image=False,
            licence_permits_images=False,
            width=width,
            height=height,
            image_sha256=image_sha,
            truth_sha256=sha(truth_bytes),
            truth_chars=len(page['truth']),
        ))
    if record_pins:
        print(json.dumps({f'{c}|{p}': v for (c, p), v in pins.items()}, indent=1))
        print(json.dumps({r['page_id']: r['truth_sha256'] and open(pages_dir / f"{SOURCE}__{r['page_id']}.txt").read().splitlines()[:2]
                          for r in rows}, ensure_ascii=False, indent=0))
    elif set(pins) != set(PAGES):
        raise ValueError('Draw differs from the pinned page list.')
    if not skip_verify:
        gt.verify_draws(rows)
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')
    return rows


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('pdf', type=Path, help=f'The pinned {PDF_NAME}.')
    parser.add_argument('work', type=Path, help='Folder for the extracted page images.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--record-pins', action='store_true', help='Print pins instead of checking them.')
    parser.add_argument('--skip-verify', action='store_true')
    args = parser.parse_args()
    freeze(args.pdf, args.work, args.stage, record_pins=args.record_pins, skip_verify=args.skip_verify)
