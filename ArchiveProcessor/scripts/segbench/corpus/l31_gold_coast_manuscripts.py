#!/usr/bin/env python3
"""Freeze L31 from pinned Nationaal Archief Dutch Gold Coast (Elmina/Ghana) PAGE XML and scans."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import struct
import time
import unicodedata
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from xml.etree import ElementTree as ET
import zipfile
import zlib

from PIL import Image

import gt_integrity as gt

SOURCE = 'na-gold-coast'
RECORDS = {
    '19450810': (
        'https://zenodo.org/records/19450810',
        'https://zenodo.org/api/records/19450810/files/GT_misc_totaal.zip/content',
    ),
    '19549948': (
        'https://zenodo.org/records/19549948',
        'https://zenodo.org/api/records/19549948/files/gt_2.10.01_2.10.02_totaal.zip/content',
    ),
}
CONVENTION = (
    'Full manuscript page or opening; read all handwritten lines in PAGE XML TextLine order, '
    'preserving diplomatic Dutch spelling, abbreviations, punctuation and numerals. '
    'Skip blank lines and normalize whitespace.'
)

# 40 pinned Dutch Gold Coast (Kust van Guinea / Elmina / Accra / Axim / Kumasi, Ghana) pages
# verified against official Nationaal Archief EAD inventories 1.05.14, 1.05.01.02, and 2.10.01.
# Tuple: (zenodo_record, archive, inv, scan, date_label)
PAGES = (
    # 1.05.14 Nederlandse Bezittingen ter Kuste van Guinea (10 pages, Zenodo 19450810)
    ('19450810', '1.05.14', '277', '0218', '1781'),
    ('19450810', '1.05.14', '369', '0025', '1862'),
    ('19450810', '1.05.14', '379', '0177', '1829–1833'),
    ('19450810', '1.05.14', '424', '0042', '1815–1816'),
    ('19450810', '1.05.14', '551', '0157', '1855'),
    ('19450810', '1.05.14', '558', '0799', '1857'),
    ('19450810', '1.05.14', '793', '0305', '1858–1865'),
    ('19450810', '1.05.14', '900', '0134', '1834–1836'),
    ('19450810', '1.05.14', '990', '0009', '1839–1850'),
    ('19450810', '1.05.14', '1033', '0131', '1839'),
    # 1.05.01.02 Tweede West-Indische Compagnie — Kust van Guinea (22 pages, Zenodo 19450810)
    ('19450810', '1.05.01.02', '98', '0486', '1702–1705'),
    ('19450810', '1.05.01.02', '102', '0415', '1713–1716'),
    ('19450810', '1.05.01.02', '105', '0142', '1720–1723'),
    ('19450810', '1.05.01.02', '113', '0140', '1741–1749'),
    ('19450810', '1.05.01.02', '290', '0120', '1767–1769'),
    ('19450810', '1.05.01.02', '294', '0018', '1774–1775'),
    ('19450810', '1.05.01.02', '497', '0281', '1774–1777'),
    ('19450810', '1.05.01.02', '498', '0282', '1777–1779'),
    ('19450810', '1.05.01.02', '500', '1124', '1783–1788'),
    ('19450810', '1.05.01.02', '920', '0057', '1716–1720'),
    ('19450810', '1.05.01.02', '923', '0108', '1731–1736'),
    ('19450810', '1.05.01.02', '925', '0506', '1742–1750'),
    ('19450810', '1.05.01.02', '927', '0186', '1756–1760'),
    ('19450810', '1.05.01.02', '931', '0008', '1771–1774'),
    ('19450810', '1.05.01.02', '936', '0129', '1779–1784'),
    ('19450810', '1.05.01.02', '937', '0506', '1783–1785'),
    ('19450810', '1.05.01.02', '939', '0505', '1787–1792'),
    ('19450810', '1.05.01.02', '964', '0056', '1763'),
    ('19450810', '1.05.01.02', '966', '0673', '1765'),
    ('19450810', '1.05.01.02', '993', '0158', '1783'),
    ('19450810', '1.05.01.02', '1000', '0082', '1788'),
    ('19450810', '1.05.01.02', '1327', '0049', '1768'),
    # 2.10.01 Ministerie van Koloniën — Kust van Guinea (8 pages, Zenodo 19549948)
    ('19549948', '2.10.01', '3964', '0081', '1831'),
    ('19549948', '2.10.01', '3966', '0049', '1833'),
    ('19549948', '2.10.01', '3979', '0021', '1846'),
    ('19549948', '2.10.01', '3991', '0109', '1822'),
    ('19549948', '2.10.01', '4002', '0103', '1833'),
    ('19549948', '2.10.01', '4006', '0224', '1837'),
    ('19549948', '2.10.01', '4019', '0239', '1849'),
    ('19549948', '2.10.01', '4027', '0118', '1822–1826'),
)


def _fetch_range(url, start, end):
    for attempt in range(6):
        time.sleep(0.4)
        try:
            req = Request(url, headers={
                'User-Agent': 'ArchiveSuite-bench/1.0',
                'Range': f'bytes={start}-{end}',
            })
            with urlopen(req, timeout=60) as reply:
                return reply.read()
        except HTTPError as err:
            if err.code == 429 and attempt < 5:
                time.sleep(8 * (attempt + 1))
                continue
            raise
        except OSError:
            if attempt == 5:
                raise
            time.sleep(5 * (attempt + 1))


class _RemoteCentralDir:
    def __init__(self, url):
        self.url = url
        req = Request(url, method='HEAD', headers={'User-Agent': 'ArchiveSuite-bench/1.0'})
        with urlopen(req, timeout=30) as reply:
            self.size = int(reply.headers['Content-Length'])
        self.pos = 0

    def seekable(self):
        return True

    def seek(self, offset, whence=0):
        if whence == 0:
            self.pos = offset
        elif whence == 1:
            self.pos += offset
        elif whence == 2:
            self.pos = self.size + offset
        return self.pos

    def tell(self):
        return self.pos

    def read(self, n=-1):
        if n < 0:
            n = self.size - self.pos
        if n == 0:
            return b''
        data = _fetch_range(self.url, self.pos, min(self.size - 1, self.pos + n - 1))
        self.pos += len(data)
        return data


def _read_zip_member(url, info):
    buf = _fetch_range(url, info.header_offset, info.header_offset + 512 + info.compress_size)
    sig, _, _, _, _, _, _, _, _, fnlen, exlen = struct.unpack('<IHHHHHIIIHH', buf[:30])
    if sig != 0x04034B50:
        raise ValueError(f'Bad local ZIP header for {info.filename}')
    start = 30 + fnlen + exlen
    cdata = buf[start:start + info.compress_size]
    if info.compress_type == zipfile.ZIP_STORED:
        raw = cdata
    elif info.compress_type == zipfile.ZIP_DEFLATED:
        raw = zlib.decompress(cdata, -15)
    else:
        raise ValueError(f'Unsupported ZIP method {info.compress_type} for {info.filename}')
    if (zlib.crc32(raw) & 0xFFFFFFFF) != info.CRC:
        raise ValueError(f'CRC mismatch for {info.filename}')
    return raw


def fetch(raw_dir):
    """Download the 40 pinned PAGE XML and JPEG pairs via HTTP Range requests from Zenodo."""
    xml_dir = raw_dir / 'xml'
    img_dir = raw_dir / 'images'
    xml_dir.mkdir(parents=True, exist_ok=True)
    img_dir.mkdir(parents=True, exist_ok=True)

    by_record = {}
    for rec, arch, inv, scan, _ in PAGES:
        by_record.setdefault(rec, []).append(f'NL-HaNA_{arch}_{inv}_{scan}')

    for rec, stems in by_record.items():
        _, zip_url = RECORDS[rec]
        with zipfile.ZipFile(_RemoteCentralDir(zip_url)) as zf:
            index = {info.filename.rsplit('/', 1)[-1]: info for info in zf.infolist()}
        for stem in stems:
            for ext, dest_dir in (('.xml', xml_dir), ('.jpg', img_dir)):
                fname = stem + ext
                dest = dest_dir / fname
                if dest.exists() and dest.stat().st_size > 0:
                    continue
                if fname not in index:
                    raise KeyError(f'{fname} missing from Zenodo {rec}')
                dest.write_bytes(_read_zip_member(zip_url, index[fname]))
                print(f'Fetched {fname} ({dest.stat().st_size} bytes)', flush=True)


def extract_page_text(xml_path, expected_image_name, expected_size):
    """Deterministically extract PAGE XML TextLine Unicode strings in document order."""
    root = ET.parse(xml_path).getroot()
    page = root.find('.//{*}Page')
    if page is None:
        raise ValueError(f'{xml_path.name}: missing Page element')
    if page.get('imageFilename') != expected_image_name:
        raise ValueError(f'{xml_path.name}: imageFilename {page.get("imageFilename")!r} != {expected_image_name!r}')
    if (int(page.get('imageWidth')), int(page.get('imageHeight'))) != expected_size:
        raise ValueError(f'{xml_path.name}: image dimensions differ from PAGE XML')
    lines = []
    for tl in page.findall('.//{*}TextLine'):
        uni = tl.find('./{*}TextEquiv/{*}Unicode')
        if uni is not None and uni.text and uni.text.strip():
            lines.append(uni.text.strip())
    text = unicodedata.normalize('NFC', ' '.join(lines))
    return ' '.join(text.split())


def freeze(raw_dir, stage, verify=True):
    """Stage the 40 Gold Coast image/text pairs and source-pairs.jsonl deterministically."""
    xml_dir = raw_dir / 'xml'
    img_dir = raw_dir / 'images'
    pages_dir = stage / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)

    rows = []
    for rec, arch, inv, scan, date_label in PAGES:
        stem = f'NL-HaNA_{arch}_{inv}_{scan}'
        xml_path = xml_dir / f'{stem}.xml'
        img_path = img_dir / f'{stem}.jpg'
        raw_img = img_path.read_bytes()
        with Image.open(img_path) as im:
            width, height = im.size
            if im.format != 'JPEG':
                raise ValueError(f'{img_path.name}: expected JPEG, got {im.format}')
        body = extract_page_text(xml_path, img_path.name, (width, height))
        if len(body) < 200:
            raise ValueError(f'{stem}: text too short ({len(body)} chars)')

        page_id = f'{arch.replace(".", "-")}_{inv}_{scan}'
        (pages_dir / f'{SOURCE}__{page_id}.jpg').write_bytes(raw_img)
        truth = (body + '\n').encode('utf-8')
        (pages_dir / f'{SOURCE}__{page_id}.txt').write_bytes(truth)

        record_url, zip_url = RECORDS[rec]
        rows.append(dict(
            stratum='L31',
            source=SOURCE,
            page_id=page_id,
            archive=arch,
            inventory=inv,
            scan=scan,
            date=date_label,
            zenodo_record=rec,
            collection='Nationaal Archief Dutch Gold Coast (Kust van Guinea / Elmina) manuscripts (1.05.14, 1.05.01.02, 2.10.01)',
            language='Dutch',
            script='Latn',
            era='18th–19th century (1702–1865)',
            kind='Handwritten colonial archival manuscript',
            publication_city='Elmina',
            publication_country='Ghana',
            item_url=f'https://www.nationaalarchief.nl/onderzoeken/archief/{arch}/invnr/{inv}',
            image_url=f'{zip_url}#{img_path.name}',
            reference_url=f'{record_url}#{xml_path.name}',
            licence='Nationaal Archief (The Hague) HTR Ground Truth (Zenodo 19450810 & 19549948), CC BY 4.0.',
            convention=CONVENTION,
            contamination=(
                'Nationaal Archief Dutch HTR training release (Zenodo 19450810 & 19549948, CC BY 4.0); '
                'exclude Nationaal Archief/Loghi/Transkribus Dutch specialist models trained on these records. '
                'Zero CHURRO-DS overlap; see the L31 pre-freeze audit.'
            ),
            publish_image=False,
            licence_permits_images=True,
            width=width,
            height=height,
            image_sha256=sha256(raw_img).hexdigest(),
            truth_sha256=sha256(truth).hexdigest(),
            truth_chars=len(body),
        ))

    (stage / 'source-pairs.jsonl').write_text(
        ''.join(json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows),
        encoding='utf-8',
    )
    if verify:
        gt.verify_draws(rows)
    print(f'Staged {len(rows)} pages ({sum(r["truth_chars"] for r in rows)} chars), '
          f'draw_sha256={gt.draw_digest(rows)}', flush=True)


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    p_fetch = sub.add_parser('fetch', help='Download the 40 pinned PAGE XML and JPEG pairs from Zenodo.')
    p_fetch.add_argument('raw_dir', type=Path)
    p_freeze = sub.add_parser('freeze', help='Stage the 40 image/text pairs and source-pairs.jsonl.')
    p_freeze.add_argument('raw_dir', type=Path)
    p_freeze.add_argument('stage', type=Path)
    p_freeze.add_argument('--no-verify', action='store_true', help='Skip gt_review.json check before pinning.')
    args = parser.parse_args()
    if args.command == 'fetch':
        fetch(args.raw_dir)
    else:
        freeze(args.raw_dir, args.stage, verify=not args.no_verify)
