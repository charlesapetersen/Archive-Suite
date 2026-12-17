#!/usr/bin/env python3
"""Freeze N51 from Cambridge CUDL scans and pinned Princeton Geniza Project published Judaeo-Arabic editions."""
from argparse import ArgumentParser
from hashlib import sha256
from html.parser import HTMLParser
import json
from pathlib import Path
import re
import time
import unicodedata
from urllib.error import HTTPError
from urllib.request import Request, urlopen

from PIL import Image

import gt_integrity as gt

SOURCE = 'pgp-cudl-geniza-jrb'
REPO = 'https://github.com/princetongenizalab/pgp-text'
RAW_BASE = 'https://raw.githubusercontent.com/princetongenizalab/pgp-text'
REVISION = '89c72c6537125c6ee46824684781b9fae106c50f'
METADATA_REVISION = 'dd7c398ad6a26e21f4ac28b332fc5d9ea8a61f9e'
CUDL_MANIFEST = 'https://cudl.lib.cam.ac.uk/iiif/{manifest_id}'
CUDL_VIEW = 'https://cudl.lib.cam.ac.uk/view/{manifest_id}/{canvas_num}'
PGP_VIEW = 'https://geniza.princeton.edu/documents/{pgpid}/'

CONVENTION = (
    'Full manuscript side from the Cambridge University Digital Library (CUDL) IIIF JPEG (server max 2000 px). '
    'Read the Judaeo-Arabic (Hebrew-script) documentary text in logical reading order (main text top to bottom, '
    'then right/top margin or address blocks where present), one reference line per manuscript line. '
    'Preserve original Hebrew-script Judaeo-Arabic orthography without modernizing or expanding abbreviations.'
)

# Twenty-two single-document, two-canvas (1r/1v) CUDL Cairo Geniza leaves whose pinned published scholarly
# editions in pgp-text contain pure <ol><li> diplomatic lines on the named canvas with zero brackets, slashes,
# ellipses, parentheses or question marks, >= 350 characters, and no cross-canvas side leakage.
PAGES = (
    (877, '00000/877/PGPID877_s292_goitein_transcription.html', 'Moss. II,195', 'MS-MOSSERI-II-00195', 1, 'Letter', '11th–13th century'),
    (1018, '01000/1018/PGPID1018_s38_gil_transcription.html', 'T-S 13J20.15', 'MS-TS-00013-J-00020-00015', 1, 'Letter', '11th–13th century'),
    (1147, '01000/1147/PGPID1147_s10_ashtor_transcription.html', 'T-S 13J4.16', 'MS-TS-00013-J-00004-00016', 1, 'Legal document', '1482-06-05'),
    (1176, '01000/1176/PGPID1176_s32_goitein_transcription.html', 'T-S 13J6.27', 'MS-TS-00013-J-00006-00027', 1, 'Legal document', '1160-02'),
    (1239, '01000/1239/PGPID1239_s11_gil_transcription.html', 'T-S 13J9.7', 'MS-TS-00013-J-00009-00007', 1, 'Legal query or responsum', '1166'),
    (1383, '01000/1383/PGPID1383_s20_gil_transcription.html', 'T-S Misc.28.260', 'MS-TS-MISC-00028-00260', 1, 'Letter', '11th century'),
    (1519, '01000/1519/PGPID1519_s47_goitein_transcription.html', 'T-S 10J16.12', 'MS-TS-00010-J-00016-00012', 1, 'Letter', '1237–1300'),
    (1523, '01000/1523/PGPID1523_s13_gil_transcription.html', 'T-S 10J17.21', 'MS-TS-00010-J-00017-00021', 1, 'Letter', '11th century'),
    (1527, '01000/1527/PGPID1527_s16_gil_transcription.html', 'T-S 10J19.16', 'MS-TS-00010-J-00019-00016', 1, 'Letter', '11th century'),
    (1691, '01000/1691/PGPID1691_s13_gil_transcription.html', 'T-S 12.721', 'MS-TS-00012-00721', 1, 'Letter', '11th century'),
    (1734, '01000/1734/PGPID1734_s13_gil_transcription.html', 'T-S 16.302', 'MS-TS-00016-00302', 1, 'Letter', '11th century'),
    (1777, '01000/1777/PGPID1777_s11_gil_transcription.html', 'T-S 20.128', 'MS-TS-00020-00128', 1, 'Letter', '11th century'),
    (3522, '03000/3522/PGPID3522_s11_gil_transcription.html', 'T-S 18J1.5', 'MS-TS-00018-J-00001-00005', 1, 'Letter', '11th century'),
    (3937, '03000/3937/PGPID3937_s20_gil_transcription.html', 'T-S NS J463', 'MS-TS-NS-J-00463', 1, 'Letter', '11th century'),
    (5436, '05000/5436/PGPID5436_s1122_goitein-friedman_transcription.html', 'T-S 8J15.24', 'MS-TS-00008-J-00015-00024', 1, 'Letter', '1100'),
    (5479, '05000/5479/PGPID5479_s1122_goitein-friedman_transcription.html', 'T-S NS J1', 'MS-TS-NS-J-00001', 1, 'Letter', '1135'),
    (9044, '09000/9044/PGPID9044_s141_goitein-friedman-ashur_transcription.html', 'CUL Add.3340', 'MS-ADD-03340', 2, 'Letter', '1130-05'),
    (9054, '09000/9054/PGPID9054_s141_goitein-friedman-ashur_transcription.html', 'T-S 13J22.33', 'MS-TS-00013-J-00022-00033', 1, 'Letter', '1132'),
    (9063, '09000/9063/PGPID9063_s141_goitein-friedman-ashur_transcription.html', 'T-S J1.53', 'MS-TS-J-00001-00053', 1, 'List or table', '12th century'),
    (9088, '09000/9088/PGPID9088_s141_goitein-friedman-ashur_transcription.html', 'T-S 13J26.11', 'MS-TS-00013-J-00026-00011', 2, 'Letter', '12th century'),
    (9119, '09000/9119/PGPID9119_s141_goitein-friedman-ashur_transcription.html', 'T-S 13J19.17', 'MS-TS-00013-J-00019-00017', 1, 'Letter', '1140-10-23'),
    (32744, '32000/32744/PGPID32744_s996_friedman_transcription.html', 'T-S Misc.28.102', 'MS-TS-MISC-00028-00102', 1, 'Legal query or responsum', '11th–13th century'),
)


class _CanvasParser(HTMLParser):
    """Extract <div data-canvas="..."> blocks and their <ol><li> diplomatic lines."""

    def __init__(self):
        super().__init__()
        self.blocks = []
        self.top_ps = []
        self._canvas = None
        self._in_li = False
        self._in_p = False
        self._in_h = False
        self._buf = []
        self._lines = []
        self._extras = []

    def handle_starttag(self, tag, attrs):
        d = dict(attrs)
        if tag == 'div' and 'data-canvas' in d:
            if self._canvas is not None:
                self.blocks.append((self._canvas, self._lines, self._extras))
            self._canvas, self._lines, self._extras = d['data-canvas'], [], []
        elif self._canvas is not None:
            if tag == 'li':
                self._in_li, self._buf = True, []
            elif tag == 'p':
                self._in_p, self._buf = True, []
            elif tag in ('h1', 'h2', 'h3', 'h4'):
                self._in_h, self._buf = True, []
        elif tag == 'p':
            self._in_p, self._buf = True, []

    def handle_endtag(self, tag):
        if self._canvas is not None:
            if tag == 'li' and self._in_li:
                self._in_li = False
                text = ' '.join(''.join(self._buf).split())
                if text:
                    self._lines.append(text)
            elif tag == 'p' and self._in_p:
                self._in_p = False
                text = ' '.join(''.join(self._buf).split())
                if text:
                    self._extras.append(('p', text))
            elif tag in ('h1', 'h2', 'h3', 'h4') and self._in_h:
                self._in_h = False
                text = ' '.join(''.join(self._buf).split())
                if text:
                    self._extras.append((tag, text))
            elif tag == 'div':
                self.blocks.append((self._canvas, self._lines, self._extras))
                self._canvas = None
        elif tag == 'p' and self._in_p:
            self._in_p = False
            self.top_ps.append(' '.join(''.join(self._buf).split()))

    def handle_data(self, data):
        if self._in_li or self._in_p or self._in_h:
            self._buf.append(data)


def _get(url):
    for attempt in range(6):
        time.sleep(0.4)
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


def _extract_canvas_text(html_text, manifest_id, canvas_num):
    """Return (body, citation) for the named CUDL canvas, enforcing mechanical cleanliness."""
    parser = _CanvasParser()
    parser.feed(html_text)
    target = f'https://cudl.lib.cam.ac.uk/iiif/{manifest_id}/canvas/{canvas_num}'
    side_word, opp_word = ('recto', 'verso') if canvas_num == 1 else ('verso', 'recto')
    all_h = {
        c.replace('http://', 'https://'): [t.lower() for tag, t in ex if tag.startswith('h')]
        for c, _, ex in parser.blocks
    }
    matched = [
        (c.replace('http://', 'https://'), ls, ex)
        for c, ls, ex in parser.blocks
        if c.replace('http://', 'https://') == target
    ]
    if len(matched) != 1:
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: expected 1 canvas block, found {len(matched)}')
    cn, lines, extras = matched[0]
    if any(tag == 'p' for tag, _ in extras):
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: unexpected <p> tag inside canvas block')
    headings = [t.lower() for tag, t in extras if tag.startswith('h')]
    if any(opp_word in h or 'column' in h or 'upside' in h or 'page 1' in h or 'page 2' in h for h in headings):
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: contradictory/partial heading {headings}')
    if any(oc != cn and any(side_word in h for h in ohs) for oc, ohs in all_h.items()):
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: cross-canvas side leakage')
    norm_lines = [' '.join(unicodedata.normalize('NFC', line).split()) for line in lines]
    norm_lines = [line for line in norm_lines if line]
    body = '\n'.join(norm_lines)
    if len(body) < 350:
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: body too short ({len(body)} chars)')
    if any(ch in body for ch in '[]/?(){}<>') or re.search(r'\.{3,}', body):
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: editorial markup present in body')
    citation = parser.top_ps[0] if parser.top_ps else ''
    return body, citation


def _image_url_from_manifest(manifest_bytes, manifest_id, canvas_num):
    manifest = json.loads(manifest_bytes.decode('utf-8'))
    canvases = manifest['sequences'][0]['canvases']
    if len(canvases) != 2:
        raise ValueError(f'{manifest_id}: expected 2 canvases, got {len(canvases)}')
    canvas = canvases[canvas_num - 1]
    expected_label = '1r' if canvas_num == 1 else '1v'
    if canvas.get('label') != expected_label:
        raise ValueError(f'{manifest_id}: canvas {canvas_num} label {canvas.get("label")!r} != {expected_label!r}')
    svc = canvas['images'][0]['resource']['service']['@id']
    return f'{svc}/full/full/0/default.jpg'


def fetch(raw_dir):
    """Download the pinned pgp-text HTML files, CUDL IIIF manifests, and CUDL JPEGs."""
    raw_dir.mkdir(parents=True, exist_ok=True)
    for pgpid, html_rel, _, manifest_id, canvas_num, _, _ in PAGES:
        folio = '1r' if canvas_num == 1 else '1v'
        stem = f'pgpid{pgpid}_{folio}'
        html_dest = raw_dir / f'{stem}.html'
        manifest_dest = raw_dir / f'{stem}.manifest.json'
        img_dest = raw_dir / f'{stem}.jpg'
        if not html_dest.exists() or not html_dest.stat().st_size:
            html_dest.write_bytes(_get(f'{RAW_BASE}/{REVISION}/{html_rel}'))
        if not manifest_dest.exists() or not manifest_dest.stat().st_size:
            manifest_dest.write_bytes(_get(CUDL_MANIFEST.format(manifest_id=manifest_id)))
        img_url = _image_url_from_manifest(manifest_dest.read_bytes(), manifest_id, canvas_num)
        if not img_dest.exists() or not img_dest.stat().st_size:
            img_dest.write_bytes(_get(img_url))
            print(f'Fetched {img_dest.name} ({img_dest.stat().st_size} bytes)', flush=True)


def freeze(raw_dir, stage, verify=True):
    """Stage all 22 image/text pairs and source-pairs.jsonl."""
    pages_dir = stage / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows = []
    for pgpid, html_rel, shelfmark, manifest_id, canvas_num, doc_type, doc_date in PAGES:
        folio = '1r' if canvas_num == 1 else '1v'
        stem = f'pgpid{pgpid}_{folio}'
        html_bytes = (raw_dir / f'{stem}.html').read_bytes()
        manifest_bytes = (raw_dir / f'{stem}.manifest.json').read_bytes()
        img_bytes = (raw_dir / f'{stem}.jpg').read_bytes()

        body, citation = _extract_canvas_text(html_bytes.decode('utf-8'), manifest_id, canvas_num)
        img_url = _image_url_from_manifest(manifest_bytes, manifest_id, canvas_num)
        with Image.open(raw_dir / f'{stem}.jpg') as im:
            width, height = im.size
            if im.format != 'JPEG':
                raise ValueError(f'{stem}: expected JPEG, got {im.format}')

        page_id = stem
        (pages_dir / f'{SOURCE}__{page_id}.jpg').write_bytes(img_bytes)
        truth = (body + '\n').encode('utf-8')
        (pages_dir / f'{SOURCE}__{page_id}.txt').write_bytes(truth)
        rows.append(dict(
            stratum='N51', source=SOURCE, page_id=page_id,
            pgpid=pgpid, shelfmark=f'Cambridge, CUL, {shelfmark}', folio=folio,
            document_type=doc_type, document_date=doc_date, edition_citation=citation,
            reference_revision=REVISION, metadata_revision=METADATA_REVISION,
            reference_html_sha256=sha256(html_bytes).hexdigest(),
            collection='Cairo Geniza Judaeo-Arabic documentary manuscripts (Cambridge University Library / Princeton Geniza Project)',
            language='Judaeo-Arabic', script='Hebr', era='Medieval (11th–15th century)',
            kind='Handwritten documentary manuscript',
            publication_city='Cairo', publication_country='Egypt',
            item_url=PGP_VIEW.format(pgpid=pgpid),
            image_url=img_url,
            iiif_manifest_url=CUDL_MANIFEST.format(manifest_id=manifest_id),
            cudl_view_url=CUDL_VIEW.format(manifest_id=manifest_id, canvas_num=canvas_num),
            reference_url=f'{REPO}/blob/{REVISION}/{html_rel}',
            licence=('Images copyright Syndics of Cambridge University Library (CC BY-NC 3.0; not published here). '
                     'Transcriptions from the Princeton Geniza Project (CC BY-NC 4.0).'),
            convention=CONVENTION,
            contamination=('Not an OCR/HTR training set; published scholarly editions mirrored in the Princeton Geniza '
                           'Project. Exclude Hebrew/Geniza-specialized HTR models trained on Cambridge Cairo Geniza '
                           'leaves (e.g. MiDRASH Geniza 01) unless shelfmark exclusion is verified. '
                           'See the N51 pre-freeze audit.'),
            publish_image=False, licence_permits_images=False, width=width, height=height,
            image_sha256=sha256(img_bytes).hexdigest(), truth_sha256=sha256(truth).hexdigest(), truth_chars=len(body),
        ))

    (stage / 'source-pairs.jsonl').write_text(
        ''.join(json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows),
        encoding='utf-8',
    )
    if verify:
        gt.verify_draws(rows)
    print(f'Staged {len(rows)} pages ({sum(r["truth_chars"] for r in rows)} chars); '
          f'draw_sha256={gt.draw_digest(rows)}', flush=True)


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='command', required=True)
    p_fetch = sub.add_parser('fetch', help='Download the pinned pgp-text HTML, CUDL manifests, and IIIF JPEGs.')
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
