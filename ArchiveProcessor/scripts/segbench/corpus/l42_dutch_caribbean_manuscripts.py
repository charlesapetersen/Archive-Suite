#!/usr/bin/env python3
"""Freeze L42 from pinned Nationaal Archief Dutch Caribbean (Curaçao, Bonaire, Aruba, St. Eustatius, St. Maarten, Saba) PAGE XML and scans."""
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

SOURCE = 'na-dutch-caribbean'
RECORDS = {
    '19450810': (
        'https://zenodo.org/records/19450810',
        'https://zenodo.org/api/records/19450810/files/GT_misc_totaal.zip/content',
    ),
}
CONVENTION = (
    'Full manuscript page or opening; read all handwritten (and bound official) lines in PAGE XML '
    'TextLine order, preserving diplomatic Dutch spelling, abbreviations, punctuation and numerals. '
    'Skip blank lines and normalize whitespace.'
)

# All 32 pages >= 200 characters across the four Dutch Caribbean island inventories
# in Nationaal Archief Zenodo 19450810 (GT_misc_totaal.zip):
#   1.05.12.02 Archieven van Curaçao, Bonaire en Aruba, 1828-1845 (1914) — 15 pages
#   1.05.13.01 Archieven van St. Eustatius, St. Maarten en Saba, 1709-1828 (1869) — 12 pages
#   1.05.13.02 Archieven van St. Eustatius en Saba, 1828-1845 (1860) — 1 page
#   1.05.13.03 Archieven van St. Maarten, (1806) 1828-1845 (1902) — 4 pages
# Six blank or page-number-only scans (< 200 chars: 0-3 chars each) are excluded mechanically.
# Tuple: (zenodo_record, archive, inv, scan, date_label)
PAGES = (
    # 1.05.12.02 Curaçao, Bonaire en Aruba (15 pages)
    ('19450810', '1.05.12.02', '34', '0014', '1828–1845'),
    ('19450810', '1.05.12.02', '115', '0358', '1840'),
    ('19450810', '1.05.12.02', '193', '0153', '1829'),
    ('19450810', '1.05.12.02', '317', '0009', '1839–1840'),
    ('19450810', '1.05.12.02', '321', '0055', '1816–1845'),
    ('19450810', '1.05.12.02', '331', '0017', '1841'),
    ('19450810', '1.05.12.02', '398', '0017', '1829–1830'),
    ('19450810', '1.05.12.02', '414', '0005', '1828'),
    ('19450810', '1.05.12.02', '718', '0380', '1830–1831'),
    ('19450810', '1.05.12.02', '855', '0067', '1843'),
    ('19450810', '1.05.12.02', '868', '0014', '1841–1842'),
    ('19450810', '1.05.12.02', '869', '0007', '1842'),
    ('19450810', '1.05.12.02', '908', '0062', '1828–1845'),
    ('19450810', '1.05.12.02', '1001', '0027', '1828–1830'),
    ('19450810', '1.05.12.02', '1035', '0011', '1840'),
    # 1.05.13.01 St. Eustatius, St. Maarten en Saba (12 pages)
    ('19450810', '1.05.13.01', '31', '0083', '1709–1828'),
    ('19450810', '1.05.13.01', '82', '0123', '1814–1834'),
    ('19450810', '1.05.13.01', '306', '0033', '1792'),
    ('19450810', '1.05.13.01', '307', '0085', '1792'),
    ('19450810', '1.05.13.01', '313B', '0002', '1755'),
    ('19450810', '1.05.13.01', '452', '0162', '1797'),
    ('19450810', '1.05.13.01', '454', '0030', '1709–1828'),
    ('19450810', '1.05.13.01', '458', '0359', '1709–1828'),
    ('19450810', '1.05.13.01', '471', '0213', '1709–1828'),
    ('19450810', '1.05.13.01', '491', '0016', '1709–1828'),
    ('19450810', '1.05.13.01', '527', '0136', '1709–1828'),
    ('19450810', '1.05.13.01', '586', '0006', '1709–1828'),
    # 1.05.13.02 St. Eustatius en Saba (1 page)
    ('19450810', '1.05.13.02', '12', '0203', '1839'),
    # 1.05.13.03 St. Maarten (4 pages)
    ('19450810', '1.05.13.03', '4', '0018', '1828–1845'),
    ('19450810', '1.05.13.03', '20B', '0032', '1828–1845'),
    ('19450810', '1.05.13.03', '31A', '0002', '1828–1845'),
    ('19450810', '1.05.13.03', '40', '0003', '1833'),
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
    """Download the 32 pinned PAGE XML and JPEG pairs via HTTP Range requests from Zenodo."""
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
    """Stage the 32 Dutch Caribbean image/text pairs and source-pairs.jsonl deterministically."""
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
            stratum='L42',
            source=SOURCE,
            page_id=page_id,
            archive=arch,
            inventory=inv,
            scan=scan,
            date=date_label,
            zenodo_record=rec,
            collection=(
                'Nationaal Archief Dutch Caribbean (Curaçao, Bonaire, Aruba, St. Eustatius, '
                'St. Maarten, Saba) manuscripts (1.05.12.02, 1.05.13.01, 1.05.13.02, 1.05.13.03)'
            ),
            language='Dutch',
            script='Latn',
            era='18th–19th century (1755–1845)',
            kind='Handwritten colonial archival manuscript',
            publication_city='Willemstad',
            publication_country='Curaçao',
            item_url=f'https://www.nationaalarchief.nl/onderzoeken/archief/{arch}/invnr/{inv}',
            image_url=f'{zip_url}#{img_path.name}',
            reference_url=f'{record_url}#{xml_path.name}',
            licence='Nationaal Archief (The Hague) HTR Ground Truth (Zenodo 19450810), CC BY 4.0.',
            convention=CONVENTION,
            contamination=(
                'Nationaal Archief Dutch HTR training release (Zenodo 19450810, CC BY 4.0); '
                'exclude Nationaal Archief/Loghi/Transkribus Dutch specialist models trained on these records. '
                'Zero CHURRO-DS overlap; see the L42 pre-freeze audit.'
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
    p_fetch = sub.add_parser('fetch', help='Download the 32 pinned PAGE XML and JPEG pairs from Zenodo.')
    p_fetch.add_argument('raw_dir', type=Path)
    p_freeze = sub.add_parser('freeze', help='Stage the 32 image/text pairs and source-pairs.jsonl.')
    p_freeze.add_argument('raw_dir', type=Path)
    p_freeze.add_argument('stage', type=Path)
    p_freeze.add_argument('--no-verify', action='store_true', help='Skip gt_review.json check before pinning.')
    args = parser.parse_args()
    if args.command == 'fetch':
        fetch(args.raw_dir)
    else:
        freeze(args.raw_dir, args.stage, verify=not args.no_verify)
