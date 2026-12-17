#!/usr/bin/env python3
"""Freeze L12 from CorColombia's paleographic edition of the Ospina family letters.

Source: CorColombia, Corpus historico del espanol de Colombia (GRAFILA, Universite de
Lausanne; director Elena Diez del Corral Areta; CHARTA network), a TEITOK edition.
The 55 documents with facsimiles are handwritten private letters of the Ospina family
(letters to and from Mariano Ospina Rodriguez), held by the EAFIT archive in Medellin
and written in Medellin, Bogota and other Colombian places, 1849-1879. All rights
reserved: images and reference text are never published (owner, 2026-12-17).

Draw rule, fixed from the publisher's metadata before any reader ran:
1. CorColombia documents whose edition carries facsimiles (55 letters, 158 folios).
2. A page is the text between one ``<pb facs=...>`` and the next ``<pb>``.
3. Drop a page whose facsimile does not download, whose transcription marks a gap
   or supplies lost letters (``<gap>``, ``<supplied>``: illegible, stain, tear or
   fold, so the reference and the page disagree), or whose rendered reference has
   fewer than 150 characters.
4. Drop a facsimile under 700 pixels on its long side: the publisher serves some
   letters only as thumbnails (down to 308 x 426), too small for the writing.
5. Order the letters by the SHA-256 of their CorColombia id. Take each letter's first
   remaining page in that order, then each letter's second remaining page, and so
   on, until 40 pages are drawn.

The pinned edition fragments and facsimiles are hashed in ``PAGES``; a changed
upstream page fails the freeze.
"""
from argparse import ArgumentParser
from hashlib import sha256
from html import unescape
import json
from pathlib import Path
import re
import time
import unicodedata
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from PIL import Image

import gt_integrity as gt

SOURCE = 'corcolombia-ospina-letters'
SITE = 'https://grafila.unil.ch/corcolombia'
HEADERS = {'User-Agent': 'Mozilla/5.0 (Macintosh) ArchiveSuite-bench/1.0'}
MIN_CHARS = 150
MIN_SIDE = 700
TARGET = 40

# The 55 CorColombia documents that carry facsimiles (rule step 1).
DOCUMENTS = [f'CorColombia-{n:04d}' for n in (
    *range(1, 24), *range(55, 67), *range(75, 94), 95)]

# (document, folio) -> (edition fragment SHA-256, facsimile SHA-256),
# filled from the first fetch and confirmed by a second independent fetch.
PAGES = {
    ('CorColombia-0089', '1r'): (
        '6b4bc62539238567a11dae0ee0c9317a3c2507cd57b5fdf447625b67b2d3f50a',
        'ef7f256fca15237fc63fef754959f0de2ea7bafc18a589c9d7886df6681e8648'),
    ('CorColombia-0081', '1r'): (
        '1e993c7a538332fa2b11f39fca850527e2a70a7d7ab37e6a928c9e9352ec035f',
        '11fd684a7fd33066d65e4cdbd4f67dcabfcdcc8e93f7ce6af8ddd4cc2feda060'),
    ('CorColombia-0013', '1r'): (
        '4ef2eff36f587ac32d42ef738b0125a98833ebe4ecf28dab1cd0dac249d75901',
        'e6223271ac8c36133ec8f42a4187ff5e39a2b1d7ed17e8779575b9d64715f772'),
    ('CorColombia-0011', '1r'): (
        'b2510c892320060f196b965e465c93382c8f2d80439cd9a9c6218c29e35398fb',
        'f3ab6ca4415b760593efe28bc367fdb33075a778f4acb5e829e57d0fa48843b5'),
    ('CorColombia-0022', '1r'): (
        'f6d0384ee9c2da3e0a7d35f65a065f3f387d2dd73b1276c5541679d6f48010b7',
        '2f1a02631acf8ceb8bb0f1554e4c09cab921de8e3178a351853c9dd57bc06be6'),
    ('CorColombia-0002', '1r'): (
        'dade29d7a4879b94a190314e8e77fb3ca100f46aa537588758a84ab65773f082',
        '7afd1b18f67d9f88cfc977ec124d92e9c58eaf086efe0d5a4d53113566d96d6b'),
    ('CorColombia-0078', '1v'): (
        '435451c8bfc349023788d585dec3306ec575594d1fbdf6e656ab8d2b9a2741d8',
        'f60ebbbdf92f6e0a1384b13ac45544703e7d3ee07d40078ae635e0bb722856cc'),
    ('CorColombia-0021', '1r'): (
        '8150d074f30d3f3bda012abe86fbcc5862d69b687f18acbb99ace2e245a94d5f',
        'e8b47988075de902ccfbeb094f588c80b6561f8101254ba14d6bccd93fb57927'),
    ('CorColombia-0007', '1r'): (
        'e9438439219ea1d78a68616625c219c0ff4e45432f7db8283b92b1ea6bd72c9e',
        '8efbc2cd695258eeca9afe94d22487a6a5ba0e71a01d5cca516a21da08fe6e79'),
    ('CorColombia-0057', '1r'): (
        '0a51ce83e98527e67a6c62e12574f0810e43c68130457c82c51430d73e55f04e',
        '030f1aed3a141fce8f1720d70b1656ada8249dc796bb10082664d8dfac4c4368'),
    ('CorColombia-0012', '1v'): (
        'b1adb2ad04d644a48d172608f76440e39f98589358f64e676d941dfff0dd3fc7',
        'f75ad5ac35578a3c6bfa56b8fac8ca5516225f3ec51f1eefcf16b0f79f41889b'),
    ('CorColombia-0018', '1r'): (
        'b584183465a98e6c84303d1fea5a709376191a061ea4a7f52818db334e8eefe9',
        '85336eb32dcb6955695dea30bce66a3107d5e2a0da0a599a2d26d0ac13063645'),
    ('CorColombia-0019', '1r'): (
        'ba56cb9855036ead9f117780945507ec5739d5f57659390d1134e25a0284dea8',
        '2781fa3711960e117239383e14150b6eb248da4793cd639c93657d745b07f7ad'),
    ('CorColombia-0080', '1r'): (
        '39b09af6aa647ab194bd1cb4885cc9ea2e8ea88a1b93e7defd578bc24c02ec82',
        '55792c8e1e1d9afc8d5f12dbc8ccddce5d453f28f1f6037dd558d93bdfb9b0aa'),
    ('CorColombia-0088', '1r'): (
        'b154bd28653585b144b0c0464ef8314b8b8d7b3d49b143e76f1c7b77cffa2cc9',
        '7d7a4f44b6b76fff316cc532ddd514ba1d55353c23c9b0ae4a4534a1b5db603a'),
    ('CorColombia-0017', '1r'): (
        'b7cbcbbdb37d244e9c91fb5b900bde1b9dd8570134e82def992237821974a895',
        'b6f270647a5b51688bf1a3f55ce9462e997ea18fa0b00fecbe532d86d51dc071'),
    ('CorColombia-0003', '1r'): (
        'f8f7dd88b2791582d5bb8237ca82cb8f82f7e34fc963c6656ceac16624682c8d',
        'df315581f277cd06a3984dec4a00d0c8a92b4dda9cf3bad42314722a8e98063f'),
    ('CorColombia-0095', '1r'): (
        'ded93d8940e003d820f983674a4c0ecd66f72646ed1d23c100b61904e1416c45',
        '8812b4a68a3365642e253878e0998a86290f4ca2e46135b31773a8f250fcb95c'),
    ('CorColombia-0009', '1r'): (
        'b93fa8a7e65f61b0931e7608e7bf514e9f49c38d8c175b377d9e6b057a0c13aa',
        'c2f9c0c433da38d73336d6a615b2e6ca26de5fc96691e120290c2762428e457b'),
    ('CorColombia-0063', '1v'): (
        'f4b4cc7084895957b13c0279f6c8bbfeb0746e6797afceae24394a17941f6abb',
        'a458ae90c7b711ae4748e18f093789943fe19da35ac0b09e92e0b79f99f46b15'),
    ('CorColombia-0016', '1r'): (
        '6606e1f2f5e6c8f64cbe2167b6129989b48dd929b1a5b82297ae54615fdaa21f',
        '1a0738a61c6b4dc2767688c5506e613a48a838b6714a227c0fc1ad6ddebd9ca2'),
    ('CorColombia-0055', '1r'): (
        'b666390e53dae5a32531a4044875c4de99264366c1790d43f083a514f7266c4b',
        '13d766a04597312e82bf536906f2656f0d7afa7d8253cde999d80b534d16d7dc'),
    ('CorColombia-0008', '1r'): (
        'bb2fd71010087332b52694eef571f9dbc37ee85500f66ed3657e38a7bdce7b0a',
        'c82e12a5abd3f8e9df2b4c4e4970b47f83246b9487f724a3f04ac238fee71f18'),
    ('CorColombia-0001', '1r'): (
        'ae1caab3bc1dab19a70588971a0f978b3498eb3e9e901eb2f967ebe7dffbeeb0',
        '37fec7e5c3490538b69541504b18f79b446a194f2b88d8aff869f98699751cf1'),
    ('CorColombia-0079', '1r'): (
        '31ac0fa45b8990a510de334a5bb85629715f8481b5398ce3f41e230d09cf07b8',
        'a532a2cbfb9bcd9c01757123f174e32c919ca416a8a6d319960265507a7942b7'),
    ('CorColombia-0065', '1r'): (
        '49ec9e20e072821a242e46971b549d8eb68f1d1b1982552f01cfb65f7f5c5353',
        '6b8d4753a12b27d993dda4760af129229c747930beae05db316eba3371aece90'),
    ('CorColombia-0004', '1r'): (
        '68e23bdbebfabc350577c22d3c5e5b72b37d4e1acf3dd5b07e8b151488a23a6b',
        'a1af3070276ff053545d51f34b21547e4cd9d2b718e78a682828951602e05ca6'),
    ('CorColombia-0006', '1v'): (
        '45c5940c396c83f3d27089d5bb5cb7c39dbf08323fa623a7b6e4186b19ed3238',
        'c0d023e863fdead5660cc71b6b920b3e3f853d8e3edafff0998d93ead9fdfb37'),
    ('CorColombia-0087', '1r'): (
        '3f0e4c81b43138cca06cf2e5b7edde534c2dbdb99c03f8e54991b8795b76d305',
        '21cf2520389e32a1beb660d4a059f574a5e0543565b200de2607fbdb7cadf9d5'),
    ('CorColombia-0014', '1r'): (
        '8be9a894a6601b8aa4b5fb0267edc8af6517c45f3270dff1608820e1db3abee2',
        'd91c2c7f21ed88221372a890fc7492bf3954d195587087c802c8e354f5337506'),
    ('CorColombia-0010', '1r'): (
        '7cd6624efdc2c3c37bf5cc36b9ad569d3bf98db9dcc5ab4b6106c907e3ee44fa',
        '7b9266dc8fd7fbd97d0b00035754b4146e5c5e6df9a1b9b0fd26f27055e27cd7'),
    ('CorColombia-0086', '1v'): (
        '04a86726b12297634f112aa22ed9cc173e2037d65625a3659bbeacb25e856ed5',
        '2ffd254dfc3d4f0333900b37098dde658a32ffa4f0b7e7d42228a3d1fa13bbb7'),
    ('CorColombia-0005', '1r'): (
        '595e1bc1288585f203e954092faf6a3efdb6e5354c1ac19fb76ef236e40d57c3',
        'e5626612200b91341e37be6e74058e1e1a6eda9d1ad8bbe6092cb44ec3777311'),
    ('CorColombia-0066', '1r'): (
        'cd20023c96e7d1fc3a6d5526e21cf9fd6db6ef676c12d4d5fc5fc0877603ed13',
        '02853224a5bc5e56051fa20a68a9ab5bc2bab43287ffa12fedb1aa71a3ce98fa'),
    ('CorColombia-0023', '1r'): (
        '99fe1ef4ca511492ad975b7d90e99378a3221da8002c10a8851dc353d90f045c',
        '508c175a833898a471138439b743b27503ea0dd332cfe7c561ba8cfcbde0b587'),
    ('CorColombia-0015', '1r'): (
        '104d3b08267bf5dde176fd70d09e6c0e29fe8ca697cee8d4f2fbcd4590cf15a3',
        'cf56222ff0bfe46a79cd04e0e64edbc5a8f2b9a8b51219c61e7926709b8a0858'),
    ('CorColombia-0089', '1v'): (
        'fb5336f91061cfcba98bc98577c5c7558eeaf9d7e71b08c6235cf530439f6a93',
        '04322ccb484d2d3243a18677864a4d840a27efde133087963d57f101aa666080'),
    ('CorColombia-0081', '2r'): (
        'f08785c9b884cbc4a4c7f832af6262bd93f4f48cf0c8326f0d27791628a9b095',
        'b9fba5d712f96daa7a946caf70a8a877d7e02f352f9576a8359e074a0bdda981'),
    ('CorColombia-0013', '1v'): (
        '0f684bb1c90800864b1634bdac65afbb6ff27e76a906e3a6f02b9132304d1aae',
        'ac1f3c37b1556755e57950eba137323f4aca39e4de4e0452a30e7bb1340c8bff'),
    ('CorColombia-0011', '1v'): (
        'c3577aedf1e1ed51e31599430d69d8bc77f044ecc65cc7ffba6a47b733eeb8f7',
        'ea6f70a8c84194c5f97f4e2e0f038b17e6caacd641fe0b924c14058bf1dc08fd'),
}

KNOWN_TAGS = {'tok', 'dtok', 'ex', 'ee', 'lb', 'pb', 'del', 'add', 'subst', 'signed',
              'tei_div', 'figure', 'hi'}
LINE_BREAK = re.compile(r'<(?:lb|pb)\b[^>]*>(?:</(?:lb|pb)>)?|</?(?:tei_div|signed)\b[^>]*>')
DROPPED = re.compile(r'<(ex|del|figure|dtok|ee)\b[^>]*>.*?</\1>|<(?:dtok|ee|figure)\b[^>]*/>', re.S)
PB = re.compile(r'<pb\b([^>]*)>')

CONVENTION = (
    'Full manuscript page of a private letter. Read the Spanish text line by line as '
    'written: keep abbreviations, spelling and accents as on the page (the editors’ '
    'expansions are omitted), include interlinear and overwritten additions, and omit '
    'struck-out words, rubrics and folio numbers.'
)


def fetch(url):
    for attempt in range(4):
        try:
            with urlopen(Request(url, headers=HEADERS), timeout=60) as reply:
                return reply.read()
        except HTTPError as error:
            if error.code == 404:
                return None
            if attempt == 3:
                raise
        except OSError:
            if attempt == 3:
                raise
        time.sleep(5 * (attempt + 1))


def edition_text(doc_html):
    """Return the edition's <text> element: the paleographic transcription."""
    start = doc_html.index('<text', doc_html.index('<div id=mtxt>'))
    return doc_html[start:doc_html.index('</text>', start) + len('</text>')]


def metadata(doc_html):
    """Read the letter's summary, date and place from the publisher's metadata table (verbatim)."""
    def field(name):
        cell = re.search(rf'<th>{name}<td>(.*?)(?:<tr>|</table>)', doc_html, re.S)
        return ' '.join(unescape(re.sub(r'<[^>]+>', ' ', cell[1])).split()) if cell else ''
    return dict(summary=field('Regesto'), date=field('Data cronológica'), place=field('Localidad'))


def split_pages(text):
    """Yield (folio, facsimile file name, fragment) for every <pb> that names a facsimile."""
    marks = list(PB.finditer(text))
    for i, mark in enumerate(marks):
        attrs = dict(re.findall(r'(\w+)="([^"]*)"', mark[1]))
        end = marks[i + 1].start() if i + 1 < len(marks) else len(text)
        facs = unescape(attrs.get('facs', '')).strip()
        if facs:
            # One folio (CorColombia-0008 1v) has no n attribute; its facsimile name carries it.
            folio = attrs.get('n') or re.search(r'(\d+[rv])\.\w+$', facs)[1]
            yield folio, facs, text[mark.start():end]


def render(fragment):
    """Turn one folio of the paleographic edition into the reference text."""
    tags = set(re.findall(r'</?([A-Za-z_]+)', fragment)) - {'text'}
    if tags - KNOWN_TAGS:
        raise ValueError(f'Unhandled markup: {sorted(tags - KNOWN_TAGS)}')
    text = DROPPED.sub('', fragment)
    text = LINE_BREAK.sub('\n', text)
    text = unescape(re.sub(r'<[^>]+>', '', text))
    if re.search(r'[<>\[\]{}]', text):
        raise ValueError(f'Unhandled editorial mark: {text[:200]!r}')
    lines = (' '.join(line.split()) for line in unicodedata.normalize('NFC', text).splitlines())
    return '\n'.join(line for line in lines if line) + '\n'


def download(cache):
    (cache / 'html').mkdir(parents=True, exist_ok=True)
    (cache / 'facs').mkdir(parents=True, exist_ok=True)
    for doc in DOCUMENTS:
        doc_html = fetch(f'{SITE}/index.php?action=file&id={doc}.xml')
        (cache / 'html' / f'{doc}.html').write_bytes(doc_html)
        for _, facs, _ in split_pages(edition_text(doc_html.decode('utf-8'))):
            if (cache / 'facs' / facs).exists():
                continue
            data = fetch(f'{SITE}/Facsimile/{facs}')
            if data is not None:
                (cache / 'facs' / facs).write_bytes(data)


def candidates(cache):
    """Return {doc: [page dicts]} for every page that passes rule steps 2-4."""
    out = {}
    for doc in DOCUMENTS:
        doc_html = (cache / 'html' / f'{doc}.html').read_text(encoding='utf-8')
        meta = metadata(doc_html)
        for folio, facs, fragment in split_pages(edition_text(doc_html)):
            if not (cache / 'facs' / facs).exists() or re.search(r'<(?:gap|supplied)\b', fragment):
                continue
            truth = render(fragment)
            if len(truth.strip()) < MIN_CHARS:
                continue
            with Image.open(cache / 'facs' / facs) as scan:
                if max(scan.size) < MIN_SIDE:
                    continue
            out.setdefault(doc, []).append(dict(doc=doc, folio=folio, facs=facs, fragment=fragment,
                                                truth=truth, **meta))
    return out


def draw(cache):
    pages = candidates(cache)
    order = sorted(pages, key=lambda doc: sha256(doc.encode()).hexdigest())
    chosen, depth = [], 0
    while len(chosen) < TARGET and any(len(pages[d]) > depth for d in order):
        for doc in order:
            if len(chosen) < TARGET and len(pages[doc]) > depth:
                chosen.append(pages[doc][depth])
        depth += 1
    return chosen


def freeze(cache, stage, record_pins=False, skip_verify=False):
    pages_dir = stage / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows, pins = [], {}
    for page in draw(cache):
        doc, folio = page['doc'], page['folio']
        page_id = f'{doc}-{folio}'
        jpg = pages_dir / f'{SOURCE}__{page_id}.jpg'
        jpg.write_bytes((cache / 'facs' / page['facs']).read_bytes())
        with Image.open(jpg) as scan:
            width, height = scan.size
        fragment_sha = sha256(page['fragment'].encode()).hexdigest()
        image_sha = sha256(jpg.read_bytes()).hexdigest()
        pins[(doc, folio)] = (fragment_sha, image_sha)
        if not record_pins and PAGES.get((doc, folio)) != (fragment_sha, image_sha):
            raise ValueError(f'{page_id}: upstream edition or facsimile differs from the pinned page')
        truth_bytes = page['truth'].encode('utf-8')
        (pages_dir / f'{SOURCE}__{page_id}.txt').write_bytes(truth_bytes)
        rows.append(dict(
            stratum='L12',
            source=SOURCE,
            page_id=page_id,
            corcolombia_id=doc,
            source_page=folio,
            letter=page['summary'],
            letter_date=page['date'],
            letter_place=page['place'],
            transcript_html_sha256=fragment_sha,
            collection='CorColombia, Corpus histórico del español de Colombia (GRAFILA, Université de '
                       'Lausanne): Ospina family letters, EAFIT archive, Medellín',
            language='Spanish (19th-century Colombian)',
            script='Latn',
            era='19th century (1849–1879)',
            kind='Handwritten manuscript',
            item_url=f'{SITE}/index.php?action=file&id={doc}.xml',
            image_url=f'{SITE}/Facsimile/{page["facs"]}',
            licence='© GRAFILA, all rights reserved (CorColombia edition and facsimiles); originals in '
                    'the EAFIT university archive, Medellín. Used for evaluation only; never published.',
            convention=CONVENTION,
            contamination='Scholarly paleographic edition (CorColombia, CHARTA network). See the L12 '
                          'pinned CHURRO-DS audit.',
            publish_image=False,
            licence_permits_images=False,
            width=width,
            height=height,
            image_sha256=image_sha,
            truth_sha256=sha256(truth_bytes).hexdigest(),
            truth_chars=len(page['truth']),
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
    parser.add_argument('cache', type=Path, help='Folder for the fetched CorColombia pages and facsimiles.')
    parser.add_argument('stage', type=Path)
    parser.add_argument('--download', action='store_true', help='Fetch the publisher pages first.')
    parser.add_argument('--record-pins', action='store_true', help='Print pins instead of checking them.')
    parser.add_argument('--skip-verify', action='store_true')
    args = parser.parse_args()
    if args.download:
        download(args.cache)
    freeze(args.cache, args.stage, record_pins=args.record_pins, skip_verify=args.skip_verify)
