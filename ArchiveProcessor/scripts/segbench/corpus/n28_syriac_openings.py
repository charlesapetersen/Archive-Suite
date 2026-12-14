"""Reconstruct the N28 sample from the SMMJ 00036 PAGE and image release."""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET
import zipfile
import zlib

from PIL import Image

import common as corpus


IMAGE_URL = 'https://zenodo.org/api/records/18157525/files/images.zip/content'
IMAGE_ZIP_SIZE = 970_176_428
IMAGE_TAIL_SIZE = 66_000
IMAGE_TAIL_SHA256 = 'fdfb87b885b44dd9a6b3977500e6da0470070fe5b0f0b9b6869953f3e8b93b74'
PAGE_ZIP_SHA256 = 'cf5fb067c88e0138aeb326a5832e186e7e6a025ea13b0a5c8d8eeda244d10cd0'
MIRROR = ('https://raw.githubusercontent.com/HTR-School-Vienna/2025-syriac/'
          'c305aae529acc0d710fe986a9f3f847e849888eb/SMMJ_00036/images/')
COUNT = 40
SOURCE = 'smmj-00036'


def published_reference(raw):
    document = ET.fromstring(raw)
    ns = {'p': document.tag.split('}')[0][1:]}
    page = document.find('p:Page', ns)
    ordered = sorted(page.findall('p:ReadingOrder/p:OrderedGroup/p:RegionRefIndexed', ns),
                     key=lambda region: int(region.attrib['index']))
    regions = {region.attrib['id']: region for region in page.findall('p:TextRegion', ns)}
    lines = []
    for entry in ordered:
        region = regions.get(entry.attrib['regionRef'])
        if region is None:
            continue
        reading_order = sorted(region.findall('p:TextLine', ns), key=lambda line: int(
            re.search(r'readingOrder \{index:(\d+);', line.attrib['custom'])[1]))
        for line in reading_order:
            text = line.findtext('p:TextEquiv/p:Unicode', namespaces=ns)
            if text and text.strip():
                lines.append(text)
    dimensions = (int(page.attrib['imageWidth']), int(page.attrib['imageHeight']))
    return page.attrib['imageFilename'], dimensions, '\n'.join(lines) + '\n'


def selected_pages(page_zip):
    if corpus.sha256(page_zip) != PAGE_ZIP_SHA256:
        raise ValueError('PAGE archive SHA-256 differs from the pinned deposit')
    candidates = []
    with zipfile.ZipFile(page_zip) as archive:
        for name in sorted(archive.namelist()):
            raw = archive.read(name)
            image, dimensions, text = published_reference(raw)
            if Path(image).stem != Path(name).stem:
                raise ValueError(f'PAGE filename differs from its image: {name}')
            if sum('\u0710' <= char <= '\u074f' for char in text) >= 100:
                candidates.append((image, dimensions, text, hashlib.sha256(raw).hexdigest()))
    if len(candidates) != 133:
        raise ValueError('Expected 133 qualifying SMMJ 00036 openings')
    return [candidates[(2 * i + 1) * len(candidates) // (2 * COUNT)] for i in range(COUNT)]


def download_range(start, end):
    data = subprocess.run([str(corpus.FETCH), '--range', f'{start}-{end}', IMAGE_URL],
                          check=True, capture_output=True).stdout
    if len(data) != end - start + 1:
        raise ValueError(f'Image archive range {start}-{end} returned {len(data)} bytes')
    return data


def image_directory(tail):
    if hashlib.sha256(tail).hexdigest() != IMAGE_TAIL_SHA256:
        raise ValueError('Image archive directory SHA-256 differs from the pinned deposit')
    # zipfile can read the complete directory from the tail without opening any member.
    with zipfile.ZipFile(io.BytesIO(tail)) as archive:
        return {entry.filename: (entry.file_size, entry.CRC) for entry in archive.infolist()}


def fetch_image(name, entry):
    raw_size, crc = entry
    raw = subprocess.run([str(corpus.FETCH), '--stdout', MIRROR + name],
                         check=True, stdout=subprocess.PIPE).stdout
    if len(raw) != raw_size or zlib.crc32(raw) != crc:
        raise ValueError(f'Failed ZIP size or CRC verification for {name}')
    return raw


def stage(page_zip, output, tail):
    pages = selected_pages(page_zip)
    directory = image_directory(tail.read_bytes() if tail else download_range(
        IMAGE_ZIP_SIZE - IMAGE_TAIL_SIZE, IMAGE_ZIP_SIZE - 1))
    output.mkdir(parents=True, exist_ok=True)

    def write_one(page):
        name, dimensions, text, xml_sha256 = page
        raw = fetch_image(name, directory[name])
        image = output / f'{SOURCE}__{Path(name).stem}.jpg'
        truth = image.with_suffix('.txt')
        with Image.open(io.BytesIO(raw)) as scan:
            if scan.size != dimensions or scan.getexif().get(274, 1) != 1:
                raise ValueError(f'Scan dimensions or orientation differ on {name}')
            scan.thumbnail((2800, 2800), Image.Resampling.LANCZOS)
            scan.convert('RGB').save(image, quality=90, subsampling=0, optimize=True)
            width, height = scan.size
        truth.write_text(text, encoding='utf-8')
        print(name, image.stat().st_size, flush=True)
        return dict(page_id=Path(name).stem, source_image=name, source_image_sha256=hashlib.sha256(raw).hexdigest(),
                    source_reference_sha256=xml_sha256, image_sha256=corpus.sha256(image),
                    truth_sha256=corpus.sha256(truth), truth_chars=len(text), width=width, height=height)

    with ThreadPoolExecutor(max_workers=6) as workers:
        pairs = list(workers.map(write_one, pages))
    corpus.write_jsonl(output / 'source-pairs.jsonl', pairs)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('page_zip', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--tail', type=Path, help='Use an already downloaded 66,000-byte ZIP tail')
    stage(**vars(parser.parse_args()))
