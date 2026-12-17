#!/usr/bin/env python3
"""Freeze N50 from Vatican scans of CLM 359 (White Monastery, 1002–1003) and the pinned SCAM-A transcriptions."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import re
import time
import unicodedata
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from xml.etree import ElementTree as ET

from PIL import Image

import gt_integrity as gt

SOURCE = 'vatlib-scam-clm359'
REPO = 'https://huggingface.co/datasets/blowing-up-groundhogs/scam'
REVISION = '53510134ec4ed739834bc1ed00c8b4bbc5237149'
ANNOTATIONS = 'annotations/page_annotations_RO.xml'
ANNOTATIONS_SHA = '48106f167d0489ff2e5b4f34cc5dc1617b9ba3dde563b965787ca58dc78bf00d'
IIIF = 'https://digi.vatlib.it/iiifimage/MSS_{fasc}/{name}.jp2/full/full/0/default.jpg'
VIEW = 'https://digi.vatlib.it/view/MSS_{fasc}'
FASCICLES = ('Borg.copt.109.cass.XXV.fasc.120', 'Borg.copt.109.cass.XXIX.fasc.159')
NAME = re.compile(r'(Borg\.copt\.109\.cass\.[XVI]+\.fasc\.\d+)_(\d{4})_fa_(\d{4}[rv])')
CONVENTION = (
    'Full parchment page from the IIIF full-size image. Read the left column top to bottom, then the right '
    'column, one reference line per manuscript line. Preserve the scriptio continua (no added word spaces), '
    'supralinear strokes, diaereses, raised points, abbreviation marks and enlarged initials as plain letters; '
    'do not expand abbreviations.'
)


def _get(url):
    for attempt in range(6):
        time.sleep(0.5)
        try:
            with urlopen(Request(url, headers={'User-Agent': 'ArchiveSuite-bench/1.0'}), timeout=120) as reply:
                return reply.read()
        except HTTPError as err:
            if err.code in (429, 503) and attempt < 5:
                time.sleep(8 * (attempt + 1))
                continue
            raise
        except OSError:
            if attempt == 5:
                raise
            time.sleep(5 * (attempt + 1))


def _resolve(path):
    return f'{REPO}/resolve/{REVISION}/{path}'


def _pages(xml_bytes):
    """Yield (name, split, annotated size, lines) in label order from the CVAT 1.1 annotation."""
    root = ET.fromstring(xml_bytes)
    for image in root.findall('image'):
        lines = []
        for polygon in image.findall('polygon'):
            index = int(re.fullmatch(r'Textline_(\d+)', polygon.get('label'))[1])
            content, = [a.text or '' for a in polygon.findall('attribute') if a.get('name') == 'Content']
            lines.append((index, content))
        lines.sort()
        if [i for i, _ in lines] != list(range(len(lines))):
            raise ValueError(f"{image.get('name')}: Textline labels are not contiguous")
        yield (image.get('name'), image.get('subset'), (int(image.get('width')), int(image.get('height'))),
               [text for _, text in lines])


def rtf_text(raw):
    """Decode the page RTF body: \\uN escapes, \\'hh bytes and \\-newlines; drop control words and groups."""
    text = raw.decode('latin-1')
    text = text[text.index('\\pardirnatural'):]
    out = []
    for m in re.finditer(r"\\u(-?\d+) ?|\\'([0-9a-f]{2})|\\\n|\\[a-z]+-?\d* ?|[{}]|\n|(.)", text, re.S):
        if m[1]:
            out.append(chr(int(m[1]) % 65536))
        elif m[2]:
            out.append(bytes([int(m[2], 16)]).decode('cp1252'))
        elif m[0] == '\\\n':
            out.append('\n')
        elif m[3] is not None:
            out.append(m[3])
    return ''.join(out)


def _squash(text):
    return re.sub(r'\s+', '', unicodedata.normalize('NFC', text))


def fetch(raw_dir):
    """Download the pinned annotation XML, the SCAM-A page RTFs and the Vatican IIIF full-size images."""
    raw_dir.mkdir(parents=True, exist_ok=True)
    xml_path = raw_dir / 'page_annotations_RO.xml'
    if not xml_path.exists():
        xml_path.write_bytes(_get(_resolve(ANNOTATIONS)))
    for name, _, _, _ in _pages(xml_path.read_bytes()):
        fasc = NAME.fullmatch(name)[1]
        for dest, url in ((raw_dir / f'{name}.rtf', _resolve(f'transcriptions/scam_a/{name}.rtf')),
                          (raw_dir / f'{name}.jpg', IIIF.format(fasc=fasc, name=name))):
            if not dest.exists() or not dest.stat().st_size:
                dest.write_bytes(_get(url))
                print(f'Fetched {dest.name} ({dest.stat().st_size} bytes)', flush=True)


def freeze(raw_dir, stage, verify=True):
    """Stage every SCAM-A page whose two published transcriptions agree, with its byte-identical IIIF image."""
    xml_bytes = (raw_dir / 'page_annotations_RO.xml').read_bytes()
    if sha256(xml_bytes).hexdigest() != ANNOTATIONS_SHA:
        raise ValueError('Annotation XML differs from the pinned SCAM revision.')
    pages_dir = stage / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)
    pages = sorted(_pages(xml_bytes), key=lambda p: (FASCICLES.index(NAME.fullmatch(p[0])[1]), p[0]))
    rows, skipped = [], []
    for name, split, (ann_w, ann_h), lines in pages:
        fasc, image_no, folio = NAME.fullmatch(name).groups()
        lines = [' '.join(unicodedata.normalize('NFC', line).split()) for line in lines]
        lines = [line for line in lines if line]
        # The line annotation and the page RTF are separate published releases of the same transcription.
        # Keep a page only when they agree letter for letter; never choose between them.
        if _squash(''.join(lines)) != _squash(rtf_text((raw_dir / f'{name}.rtf').read_bytes())):
            skipped.append(name)
            continue
        raw_img = (raw_dir / f'{name}.jpg').read_bytes()
        with Image.open(raw_dir / f'{name}.jpg') as im:
            width, height = im.size
            if im.format != 'JPEG':
                raise ValueError(f'{name}: expected JPEG, got {im.format}')
        # SCAM annotated half-size copies of these scans (within a pixel of rounding).
        if abs(width / 2 - ann_w) > 1 or abs(height / 2 - ann_h) > 1:
            raise ValueError(f'{name}: IIIF size {width}x{height} does not match annotation {ann_w}x{ann_h}')
        body = '\n'.join(lines)
        if len(body) < 200:
            raise ValueError(f'{name}: text too short ({len(body)} chars)')
        page_id = f'{fasc.split(".", 3)[3].replace(".", "-")}_{folio}'
        (pages_dir / f'{SOURCE}__{page_id}.jpg').write_bytes(raw_img)
        truth = (body + '\n').encode('utf-8')
        (pages_dir / f'{SOURCE}__{page_id}.txt').write_bytes(truth)
        rows.append(dict(
            stratum='N50', source=SOURCE, page_id=page_id, shelfmark=f'Vatican, BAV, {fasc}', folio=folio,
            scan=image_no, annotation_split=split, reference_revision=REVISION, reference_xml_sha256=ANNOTATIONS_SHA,
            collection='Coptic Literary Manuscript 359 (White Monastery codex, 1002–1003), Vatican leaves',
            language='Sahidic Coptic', script='Copt', era='11th century (colophon dated 1002–1003)',
            kind='Handwritten parchment codex',
            publication_city='Sohag', publication_country='Egypt',
            item_url=VIEW.format(fasc=fasc), image_url=IIIF.format(fasc=fasc, name=name),
            reference_url=f'{REPO}/blob/{REVISION}/{ANNOTATIONS}#{name}',
            licence=('Images copyright Biblioteca Apostolica Vaticana (not published; research use). '
                     'SCAM transcriptions (Quattrini et al., ICDAR 2026), CC BY 4.0.'),
            convention=CONVENTION,
            contamination=('Public HTR training release (SCAM, Hugging Face, June 2026; annotation_split gives each '
                           "page's train/eval/test role). Exclude models trained on SCAM. "
                           'See the N50 pre-freeze audit.'),
            publish_image=False, licence_permits_images=False, width=width, height=height,
            image_sha256=sha256(raw_img).hexdigest(), truth_sha256=sha256(truth).hexdigest(), truth_chars=len(body),
        ))

    (stage / 'source-pairs.jsonl').write_text(
        ''.join(json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows),
        encoding='utf-8',
    )
    if verify:
        gt.verify_draws(rows)
    print(f'Staged {len(rows)} pages ({sum(r["truth_chars"] for r in rows)} chars); '
          f'skipped where the releases differ: {skipped}; draw_sha256={gt.draw_digest(rows)}', flush=True)


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    p_fetch = sub.add_parser('fetch', help='Download the pinned annotation, page RTFs and IIIF images.')
    p_fetch.add_argument('raw_dir', type=Path)
    p_freeze = sub.add_parser('freeze', help='Stage the image/text pairs and source-pairs.jsonl.')
    p_freeze.add_argument('raw_dir', type=Path)
    p_freeze.add_argument('stage', type=Path)
    p_freeze.add_argument('--no-verify', action='store_true', help='Skip gt_review.json check before pinning.')
    args = parser.parse_args()
    if args.command == 'fetch':
        fetch(args.raw_dir)
    else:
        freeze(args.raw_dir, args.stage, verify=not args.no_verify)
