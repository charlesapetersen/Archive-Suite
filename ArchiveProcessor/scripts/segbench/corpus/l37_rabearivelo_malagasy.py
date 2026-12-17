#!/usr/bin/env python3
"""Freeze L37 from the EMAN archival scans and pinned ITEM/Lattice TEI edition.

Source: Jean-Joseph Rabearivelo (1901–1937), *Poèmes épars en malgache*
(Antananarivo, Madagascar, 1925–1928; archival typescripts and handwritten
manuscript from the Rabearivelo family "Malle de documents"). Edited by Claire
Riffard (ITEM, UMR 8132 CNRS–ENS) and encoded/reviewed in TEI-XML by Clément
Plancq (Lattice / Translitterae), published at ``clement-plancq/rabearivelo``
(CC BY-SA 4.0) with full-resolution facsimiles hosted on EMAN
(``eman-archives.org/francophone/collections/show/2``).

All 20 complete single-page Malagasy archival leaves (19 faded/aged 1925–1928
typescript leaves and 1 cursive handwritten manuscript leaf, ``p12`` / poem 20)
whose full visible text is covered 1-to-1 by the TEI ``<div type="mg">``
transcriptions. Excludes the two multi-page/newspaper spreads (poems 4 and 22),
the crossed-out draft of poem 3 (using the clean full-page typescript shared
with poem 17 on ``p11`` instead), the duplicate multi-poem witness leaf of
poem 19, and the French-language translation (poem 31).
"""
from argparse import ArgumentParser
from hashlib import sha256
import io
import json
from pathlib import Path
import unicodedata
import urllib.request
import xml.etree.ElementTree as ET

from PIL import Image

import gt_integrity as gt

SOURCE = 'eman-rabearivelo-poemes-epars-malgache'
REPO_COMMIT = 'd6602790a55fb024dbe3dc94538a51b15c66c0c3'
TEI_URL = (
    'https://raw.githubusercontent.com/clement-plancq/rabearivelo/'
    f'{REPO_COMMIT}/poemes-epars-en-malgache.xml'
)
TEI_SHA256 = '3ffbaf95252a4b43b745e9e4e084de7e25f9a3c1adf9bb3e2a46574aa0f6f8f1'
COLLECTION_URL = 'https://eman-archives.org/francophone/collections/show/2'
REPO_URL = f'https://github.com/clement-plancq/rabearivelo/blob/{REPO_COMMIT}/poemes-epars-en-malgache.xml'
NS = {'tei': 'http://www.tei-c.org/ns/1.0'}
XML_LANG = '{http://www.w3.org/XML/1998/namespace}lang'

# Draw rule, fixed before any reader ran: take every complete single-page
# Malagasy archival leaf in poemes-epars-en-malgache.xml whose full visible
# text is covered 1-to-1 by the TEI <div type="mg"> edition (20 leaves total;
# two-poem leaves p03, p06, and p11 concatenate their two poems in top-to-bottom
# visual order on the leaf). Excludes poem 4 (2-page printed spread), poem 22
# (4-column printed newspaper page), poem 3's crossed-out draft (using the clean
# typescript witness on p11 with poem 17), poem 19 (partial witness sharing a
# leaf with copies of poems 11 and 18), and poem 31 (French translation).
PAGES = (
    ('p01', ('1',), 'https://eman-archives.org/francophone/files/fullsize/8b99a290e69a88275c3e8cf82d3da509.jpg', '6f7fb61bebbe86d2bf84a9f8bafd405a8ac80d45210480d15ba4c51fbbe09ca5'),
    ('p02', ('2',), 'https://eman-archives.org/francophone/book-reader/index/image-proxy/?image=0001&id=2074', '2adad5d3e21ac7937892cc0883949722879ab19a1217b3ba19314d2bb7800606'),
    ('p03', ('7', '8'), 'https://eman-archives.org/francophone/book-reader/index/image-proxy/?image=0005&id=2068', 'cc8de42c6b9082d81e3bc9319d005a32f328469205b14fc2a4834f023e687c90'),
    ('p04', ('9',), 'https://eman-archives.org/francophone/book-reader/index/image-proxy/?image=0017&id=2074', 'e706409b52d4a86321f77cf175fb093f6ababec9e4f6117293b7664bb0fd9bad'),
    ('p05', ('10',), 'https://eman-archives.org/francophone/book-reader/index/image-proxy/?image=0015&id=2074', 'eba3b2770922634f9a36a6580c36aac7d6180c0a7975adcaecdcf96610dfd9b1'),
    ('p06', ('18', '11'), 'https://eman-archives.org/francophone/files/fullsize/8aff802717aaf23df68f05b83f22fb17.jpg', 'c96c32a55d34c4a311df65e28c2b37b44b0d82312b423f1ca0835cdb01de33a3'),
    ('p07', ('12',), 'https://eman-archives.org/francophone/book-reader/index/image-proxy/?image=0001&id=2068', '44b0380c0fe9efa9e0ac8c3376b28f153bf4080d2a220161fa438fa75d508f7c'),
    ('p08', ('13',), 'https://eman-archives.org/francophone/files/fullsize/7d8f73d2740de97fec775e6ad04483d6.jpg', '458541ad6bf5b9819d98d455d3f0b0bb0c2d76bd6f95819b5fe98d996e4a5eb1'),
    ('p09', ('14',), 'https://eman-archives.org/francophone/files/fullsize/6eccdb3998540cf1bba1c3a5aae3a773.jpg', '4b325a2c4b518a4647007732dfc865e59389642559589d826ec661dda46867c2'),
    ('p10', ('16',), 'https://eman-archives.org/francophone/files/fullsize/5d890e3b6a4beeb38488bc094e28df69.jpg', '17abb218fbaa96d005313f147302b7f2a7fac1885897496190258c60e313dc0e'),
    ('p11', ('17', '3'), 'https://eman-archives.org/francophone/files/fullsize/ee66f2fb1cb52e9776b95c7a5b1790c8.jpg', '34d28da2758a9ab258ce2501ccdc5fb9664ca34827983bf015ca7810f83f3b41'),
    ('p12', ('20',), 'https://eman-archives.org/francophone/book-reader/index/image-proxy/?image=0001&id=2006', '0a6c716c7f0763895b73d49dd41597d4bab025bed5dc8bd4c7fbd12d70f6a0fd'),
    ('p13', ('21',), 'https://eman-archives.org/francophone/files/fullsize/518d526de3d7e35d5ca3cb8303e20d6a.jpg', 'e7350ec137dba8c806bc93f6ab1525713ee04424784f8f11988bb8f5538bd9b6'),
    ('p14', ('23',), 'https://eman-archives.org/francophone/files/fullsize/7782459160e2fd0288598885105fa764.jpg', 'ac1efe23593d9106524a4e88722058f987fae8249a6b1d5d9b633b86a1719080'),
    ('p15', ('24',), 'https://eman-archives.org/francophone/files/fullsize/3540a86e540381d4b5407ef93c1cd42c.jpg', 'c1692c564074b22030f6a647676206efe6b431901ad4d70dfba7cc4bf3ba8c1a'),
    ('p16', ('25',), 'https://eman-archives.org/francophone/files/fullsize/4049c65f3865d556f29191ae0b6993e0.jpg', '1e4ce63c1a0f98a64c7b21cfcd2fc229af81ae3c9591a122065812d4fff872f8'),
    ('p17', ('26',), 'https://eman-archives.org/francophone/files/fullsize/1ce6690bbc17562dcc8355036cf2865e.jpg', '150a6ef10ac95e8486a171ebfb33cce3ece88a9ddc0a48473cedaed451235e36'),
    ('p18', ('28',), 'https://eman-archives.org/francophone/files/fullsize/a0f962daf8d837c34685940d2afc194e.jpg', 'e979e67c0040339b04b6dd0fb8fd64bd0e95fe3715204c52c54ec8de5a155cae'),
    ('p19', ('29',), 'https://eman-archives.org/francophone/files/fullsize/6455309849fb2da265c84b5c7f1113aa.jpg', '571fee02660da3c86f951553003458bfb39acae18d5ac44ad0bc65823a51c97f'),
    ('p20', ('30',), 'https://eman-archives.org/francophone/files/fullsize/c81f22dea7e123a6b5886ef1a9976d28.jpg', '6329c59b03113854c2bf03528ac72f951d08ef78586e5ebd40b5c2430029ebbd'),
)

CONVENTION = (
    'Read each Malagasy poem leaf from top to bottom (and left column before '
    'right column on two-column leaf p17), following Claire Riffard and '
    'Clément Plancq’s ITEM/Lattice TEI-XML edition. Retain titles, dedications, '
    'French literary epigraphs (p10, p15), and 1920s Malagasy orthography; '
    'omit editorial "Sans titre" placeholders, crossed-out typewritten '
    'characters, decorative rules, and marginal publication dates/signatures '
    'omitted by the TEI edition. Flatten whitespace to NFC.'
)


def _fetch(url):
    req = urllib.request.Request(
        url,
        headers={'User-Agent': 'ArchiveSuiteBench/1.0 (scholarly OCR evaluation)'},
    )
    with urllib.request.urlopen(req, timeout=45) as resp:
        return resp.read()


def _extract_div(div):
    parts = []
    for child in div:
        tag = child.tag.split('}')[-1]
        text = ' '.join(''.join(child.itertext()).split())
        if not text:
            continue
        if tag == 'head' and text.lower() == 'sans titre':
            continue
        parts.append(text)
    return unicodedata.normalize('NFC', ' '.join(' '.join(parts).split()))


def freeze(stage, tei_path=None, image_cache=None, skip_verify=False):
    if tei_path is not None:
        tei_bytes = tei_path.read_bytes()
    else:
        tei_bytes = _fetch(TEI_URL)
    if sha256(tei_bytes).hexdigest() != TEI_SHA256:
        raise ValueError('TEI XML differs from the pinned GitHub commit.')

    root = ET.fromstring(tei_bytes)
    by_n = {}
    for div in root.findall('.//tei:div[@facs]', NS):
        if div.attrib.get(XML_LANG) == 'mg':
            n = div.attrib.get('n')
            if n in by_n:
                raise ValueError(f'Duplicate Malagasy div n={n!r} in TEI XML.')
            by_n[n] = div

    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    rows = []
    for page_id, div_ns, image_url, expected_sha in PAGES:
        for n in div_ns:
            if n not in by_n:
                raise ValueError(f'Missing Malagasy div n={n!r} for {page_id}.')
        body = ' '.join(_extract_div(by_n[n]) for n in div_ns)
        body = unicodedata.normalize('NFC', ' '.join(body.split()))
        if len(body) < 250:
            raise ValueError(f'Unexpectedly short reference on {page_id} ({len(body)} chars).')

        cached = image_cache / f'{page_id}.jpg' if image_cache is not None else None
        if cached is not None and cached.exists():
            jpg_bytes = cached.read_bytes()
        else:
            jpg_bytes = _fetch(image_url)
        actual_sha = sha256(jpg_bytes).hexdigest()
        if actual_sha != expected_sha:
            raise ValueError(f'Image SHA mismatch on {page_id}: {actual_sha} != {expected_sha}')

        with Image.open(io.BytesIO(jpg_bytes)) as scan:
            width, height = scan.size
            if width < 1500 or height < 2000 or width >= height:
                raise ValueError(f'Unexpected image dimensions {width}x{height} on {page_id}.')

        stem = pages / f'{SOURCE}__{page_id}'
        stem.with_suffix('.jpg').write_bytes(jpg_bytes)
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)

        rows.append(dict(
            stratum='L37',
            source=SOURCE,
            page_id=page_id,
            source_poems=list(div_ns),
            tei_commit=REPO_COMMIT,
            tei_sha256=TEI_SHA256,
            collection='Jean-Joseph Rabearivelo, Poèmes épars en malgache (1925–1928), ITEM/CNRS–ENS EMAN archive',
            language='Malagasy',
            script='Latn',
            era='20th century (1925–1928)',
            kind='Archival typescripts and handwritten manuscript',
            item_url=COLLECTION_URL,
            image_url=image_url,
            reference_url=REPO_URL,
            licence=(
                'TEI-XML scholarly edition by Claire Riffard (ITEM, UMR 8132 CNRS–ENS) '
                'and Clément Plancq (Lattice), CC BY-SA 4.0 (clement-plancq/rabearivelo). '
                'Archival scans hosted by EMAN (eman-archives.org/francophone, '
                'Manuscrits de Jean-Joseph Rabearivelo, Antananarivo 1925–1928); '
                'non-redistribution local evaluation only (publish_image: false).'
            ),
            convention=CONVENTION,
            contamination=(
                'Public scholarly TEI edition (ITEM/CNRS–ENS, CC BY-SA 4.0). '
                'See the L37 pinned CHURRO-DS audit.'
            ),
            publish_image=False,
            licence_permits_images=False,
            width=width,
            height=height,
            image_sha256=actual_sha,
            truth_sha256=sha256(truth).hexdigest(),
            truth_chars=len(body),
        ))

    if not skip_verify:
        gt.verify_draws(rows)
    (stage / 'source-pairs.jsonl').write_text(
        ''.join(json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows),
        encoding='utf-8',
    )


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('stage', type=Path)
    parser.add_argument('--tei-path', type=Path, default=None)
    parser.add_argument('--image-cache', type=Path, default=None)
    parser.add_argument('--skip-verify', action='store_true')
    args = parser.parse_args()
    freeze(args.stage, tei_path=args.tei_path, image_cache=args.image_cache, skip_verify=args.skip_verify)
