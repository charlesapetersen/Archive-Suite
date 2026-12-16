#!/usr/bin/env python3
"""Freeze the replacement N7 draw from the 1905 Kokkaron facsimile and pinned Wikisource pages.

The references are the volunteers' published page revisions, extracted without edits.
The page images are rendered from the first container of the Wikimedia DjVu upload.
"""
import argparse
import hashlib
import html
import io
import json
from pathlib import Path
import re
import subprocess

from PIL import Image

STRATUM = 'N7'
SOURCE = 'jawikisource-kokkaron-1905'
SCAN_URL = 'https://upload.wikimedia.org/wikipedia/commons/f/fb/Kokkaron1905.djvu'
SCAN_SHA = '1e3f341abdeb8ff3f9da42faaae3e33e58529efd1324c5842289552effeca69d'
# The upload holds two byte-identical DjVu containers; render the first.
CONTAINER_BYTES = 3736354
CONTAINER_SHA = 'f2b76b0a9a64936d536640ff5569386779cb3c568d3e2d8e43c81f7ef49e3a99'
REVISIONS_SHA = 'ec22d44f39abb0ad60de6ae17a2cd03d1e1b3618a924ee0c2395f362b54b7b10'
WORK_URL = 'https://ja.wikisource.org/wiki/%E5%9C%8B%E5%AE%B6%E8%AB%96'
INDEX_URL = 'https://ja.wikisource.org/w/index.php?oldid=149644'
SCAN_RECORD = 'https://commons.wikimedia.org/wiki/File:Kokkaron1905.djvu'
CONVENTION = (
    'Published Japanese Wikisource page text, in the volunteers’ reading order, kanji forms and '
    'punctuation. Running heads and folios are outside the published body.'
)
MIN_BODY = 150
# Scan leaf, pinned revision, proofreading level, rendered image SHA-256, reference SHA-256.
LEAVES = (
    (8, 149503, 3, 'f4295326f0905bd8a48d3aef98e0eff951bb34844726dd706bafc107585cbe86', '2fa4d466cdf79d5ce667f302afa59a19dbeca998966a1c0acab722b9aa3eb6a6'),
    (9, 171899, 3, 'ec877003fad098cb9464a6c4f3fe9973842aaa669fd617db7eb20a3200f0b61b', 'ddb4784df301171c2b848b77c1f6760a7d2877e66e965416ea3e4f5127792a4e'),
    (11, 149507, 3, 'bfa1c1a688c1c57b603bded7051dff634c795306e8ca193a8aff990f45396873', 'f9bcc00b018a350fce9c266b49b2d27c434c85958b6e09f9f8644015b49e13d4'),
    (15, 149511, 3, '656fc4b85a7bf4dcd52812da347f8f78f51fe8bc6a4861a20a97d87137bdf948', 'ef3676c5132cedc4cf75d575439b204fbdb9423429ec6ecdf8094b7dace9f06c'),
    (16, 149512, 3, '66e757c579d47a5a25cdc1800187f9abdc8b67f80ee804bb40b6324868af1025', 'ca12f08fd11e5d5420fd0cabdaaf746532ee19b3410cfba7baa3d98cda5bfc33'),
    (17, 149513, 3, '14c017f74216deac6852f37f236f8308f799976220e2b938a5a84aa45f246397', '00711f4833f2410ba5c70ea1793f67440800d7407a18210874992eeae423de81'),
    (20, 149629, 3, '096b01633c86bae117210b2b045cdfd0d06d016d95e62912d338347921ef8eaf', 'a77a79131e35b3a827a5dffd996003be95e97f7d14df0fd866d7b228ddc4d637'),
    (22, 149518, 3, 'ebdf67a2c1e8b6f11bdf53dd6728d185e683e6bcfb5c0f8a81269bc01a0f355f', '7cfad6f19b67ca006d053e764c5e95cb02f4048543b74cb60aaa0f944eb8d7b5'),
    (23, 149519, 3, 'e686fe3803068ffe54e46db418377632cb250cdc061ed292b9ece1ceb81907fa', 'ca887df4250c94c3fb21cfc5ee7b8cfa978ab1e16de608a1f029ff670044986c'),
    (24, 149520, 3, '0cd1c7274891dd0606f19ac023315dda5f6d772397d2400101d5ba9a4a470351', '93b528d537a91f7e43d7fa059c6ca403ff32db9515c67fba12b83ff403acc0d7'),
    (25, 149521, 3, '14418f5b66f48b7217bc33d7d253878cf850165218ddbc3c9f8c82b4fbccf5d1', 'af464bf05df662c492bacf8c873ce5e1b1830c6b4c50362dda2cc339edcf047d'),
    (29, 149526, 3, '0c3d4deeae26f9af2f960f7171a6be0a9c3c93223426d8a7624b513213d797bd', 'be1af1ff917458dc55dd0ed01a8aa846ca606fb0634bf99d9637f02532984b17'),
    (30, 149527, 3, '98f0d41b390973eab5ed73f960de1b86da102368d765b9b64bb3e6d0741a2250', '47052bd4a979961ece05cd118a040b14540ba0edab804e1c989062fc26e0ac08'),
    (33, 149627, 4, '0631298340dd94f9ef7befc1815168fe080e670ff6f57a145663b15af017a568', '1986deeb44f303eba8f4dfca50a5c77ff6e1fb835b55a773e13f7e270e50da75'),
    (34, 171901, 4, '0c2d73d3138a294cdd0a61aeee1124a48f44d706ee6ade14059e42536f650c91', '065857a760363f1d6bda4833cda9c453111be2129a08b3cef289973862f2ab43'),
    (35, 149535, 4, 'f053ee0d671d4a00dbd4e3fe328b106a9012b11f06fe670aac69a9e6eb8d5b36', 'eed99c125a9ec32375474b170722313e9807dca689d8c7ad574c034f2a4c85ce'),
    (36, 149536, 4, '80f18ab07dad3c4d8965b92832c9e942b3c618ffc662d2ee22c494d59e2453d9', 'be5cf0b3ea68b0be873ea0676294f3fe241668b1898845f3db2aa39ef128de1b'),
    (41, 149625, 4, '608d36b35e7c9d233d6a8f83e83e95bf5181aae3c535d79b8f5101f313a2d99b', '24f2cc394b0e511f8e100a4bc331536a18a0a1aef446d8cfbbe8dd1b5921e73d'),
    (47, 149577, 4, 'a240d7a008082262c8d1348dc8e5d0a7024b37d384876177ca47fe35546ff03c', '69aac9ba905de00dc0e96e4d04b6d31fe58b683a80857bc3a6e6335d45b0016d'),
    (48, 149623, 4, '62696cc34b72546901fa266b9f4ed8d17a6bd726db78dab720a036fff63d352d', '0d18a00a18fc78713bd17d8a303897ad151fab5b76e047b38a23afed8fe84568'),
    (49, 149622, 4, 'e53098dd0234f5afddd122bac75bb0ba2129946bc25a53d80d8a7d0149b5ef22', '82373d04b1289970d694f8c5bdb4feac3528f97ea924061a31d679e255b9f132'),
    (69, 149600, 4, 'c2730f7c3553139c7fcfd3f53e750c1eedf206d68234ef5cb34e39d05d6113fe', 'ea54dcebbed868da8aaa4959a3f497f6eced770d56a785de9b72660bcfe2396f'),
    (81, 149612, 4, 'f2fe5443fd5fe06800b8062a596bc8b9b2bd2d35d0745f2af0b3ca533e942e7d', '57f425023e844e5c2f76052d101a3a50fd2453837a81ef7717126e9d087d551b'),
)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def published_text(content, leaf, level):
    """Remove the page-status wrapper and the empty layout marker, and nothing else."""
    status = re.findall(r'<pagequality level="([0-4])"[^>]*/>', content)
    if status != [str(level)]:
        raise ValueError(f'leaf {leaf}: expected proofreading level {level}, found {status}')
    body = re.sub(r'<noinclude>.*?</noinclude>', '', content, flags=re.S).replace('{{nop}}', '')
    if re.search(r"\{\{|\}\}|<|\[\[|''", body):
        raise ValueError(f'leaf {leaf}: reference markup is not plain text')
    text = html.unescape(body).strip()
    if len(''.join(text.split())) < MIN_BODY:
        raise ValueError(f'leaf {leaf}: published body is too short')
    return text + '\n'


def render(container, leaf):
    ppm = subprocess.run(['ddjvu', '-format=ppm', '-size=1800x1800', f'-page={leaf}', str(container), '-'],
                         check=True, capture_output=True).stdout
    out = io.BytesIO()
    with Image.open(io.BytesIO(ppm)) as page:
        page.save(out, format='PNG')
    return out.getvalue()


def freeze(scan, revisions, stage):
    data = scan.read_bytes()
    if digest(data) != SCAN_SHA or digest(data[:CONTAINER_BYTES]) != CONTAINER_SHA:
        raise ValueError('Expected the pinned Wikimedia Kokkaron facsimile.')
    receipt = revisions.read_bytes()
    if digest(receipt) != REVISIONS_SHA:
        raise ValueError('Expected the pinned Wikisource revisions receipt.')
    pages_by_revision = {}
    for page in json.loads(receipt)['query']['pages']:
        revision, = page['revisions']
        pages_by_revision[revision['revid']] = (page['title'], revision['slots']['main']['content'])
    pages = stage / 'pages'
    pages.mkdir(parents=True, exist_ok=True, mode=0o700)
    container = stage / 'Kokkaron1905-container1.djvu'
    container.write_bytes(data[:CONTAINER_BYTES])
    rows = []
    try:
        for leaf, revision, level, image_sha, truth_sha in LEAVES:
            title, content = pages_by_revision[revision]
            if title != f'Page:Kokkaron1905.djvu/{leaf}':
                raise ValueError(f'revision {revision}: wrong leaf {title}')
            truth = published_text(content, leaf, level).encode('utf-8')
            image = render(container, leaf)
            if digest(image) != image_sha:
                raise ValueError(f'leaf {leaf}: rendered image differs from the pinned candidate')
            if digest(truth) != truth_sha:
                raise ValueError(f'leaf {leaf}: extracted reference differs from the pinned candidate')
            page_id = f'leaf{leaf:03d}'
            stem = pages / f'{SOURCE}__{page_id}'
            stem.with_suffix('.png').write_bytes(image)
            stem.with_suffix('.txt').write_bytes(truth)
            with Image.open(io.BytesIO(image)) as rendered:
                width, height = rendered.size
            rows.append(dict(
                stratum=STRATUM, source=SOURCE, page_id=page_id, source_leaf=leaf, printed_folio=str(leaf - 6),
                proofreading_level=level,
                collection='Endō Ryūkichi, Kokkaron (On the State), Bunmeidō, 1905',
                language='Japanese', script='Jpan', era='Meiji (1905)', kind='Printed vertical book text',
                work_url=WORK_URL, edition_url=INDEX_URL,
                item_url=f'https://ja.wikisource.org/w/index.php?oldid={revision}',
                image_url=f'{SCAN_URL}#page={leaf}',
                publication_city='Tokyo', publication_country='JP', publication_year=1905,
                licence='Public-domain Internet Archive facsimile via Wikimedia Commons; '
                        'Japanese Wikisource contributors, pinned page revision (CC BY-SA 4.0).',
                convention=CONVENTION,
                contamination='Japanese Wikisource text of a non-canonical political treatise. '
                              'See the N7 pre-freeze audit in gt-audit.md.',
                source_pdf_sha256=SCAN_SHA, reference_source_sha256=REVISIONS_SHA,
                publish_image=False, licence_permits_images=True, over_cap=False, width=width, height=height,
                image_sha256=image_sha, truth_sha256=truth_sha, truth_chars=len(''.join(truth.decode().split())),
            ))
    finally:
        container.unlink()
    (stage / 'source-pairs.jsonl').write_text(''.join(
        json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows), encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('scan', type=Path)
    parser.add_argument('revisions', type=Path)
    parser.add_argument('stage', type=Path)
    args = parser.parse_args()
    freeze(args.scan, args.revisions, args.stage)
