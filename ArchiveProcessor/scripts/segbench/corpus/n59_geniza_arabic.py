#!/usr/bin/env python3
"""Freeze N59 from Cambridge CUDL scans and pinned Princeton Geniza Project Arabic-script editions."""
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

SOURCE = 'pgp-cudl-geniza-arb'
REPO = 'https://github.com/princetongenizalab/pgp-text'
RAW_BASE = 'https://raw.githubusercontent.com/princetongenizalab/pgp-text'
REVISION = '89c72c6537125c6ee46824684781b9fae106c50f'
METADATA_REVISION = 'dd7c398ad6a26e21f4ac28b332fc5d9ea8a61f9e'
CUDL_MANIFEST = 'https://cudl.lib.cam.ac.uk/iiif/{manifest_id}'
CUDL_VIEW = 'https://cudl.lib.cam.ac.uk/view/{manifest_id}/{canvas_num}'
PGP_VIEW = 'https://geniza.princeton.edu/documents/{pgpid}/'

CONVENTION = (
    'Full manuscript side from the Cambridge University Digital Library (CUDL) IIIF JPEG (server max 2000 px). '
    'Read the medieval Egyptian Arabic-script documentary text (Fatimid, Ayyubid, and Mamluk state documents, '
    'legal deeds, and letters from the Cairo Geniza) in logical reading order (main text top to bottom, '
    'then right margin where present), one reference line per manuscript line. '
    'Preserve original Arabic orthography without modernizing or expanding abbreviations.'
)

# Twenty-one single-document, two-canvas (1r/1v) CUDL Cairo Geniza leaves whose pinned published scholarly
# editions in pgp-text contain pure <ol><li> Arabic-script diplomatic lines on the named canvas with zero
# brackets, slashes, ellipses, parentheses, braces, angle brackets, question marks, or Hebrew characters,
# >= 250 characters, >= 7 lines, and no cross-canvas side leakage. All 21 are disjoint from N51.
PAGES = (
    (8056, '08000/8056/PGPID8056_s1238_zinger_transcription.html', 'T-S 13J30.6', 'MS-TS-00013-J-00030-00006', 1, 'Letter', 'Medieval (11th–13th century)'),
    (8270, '08000/8270/PGPID8270_s21_aodeh_transcription.html', 'T-S Ar.40.126', 'MS-TS-AR-00040-00126', 1, 'Letter', 'Medieval (11th–13th century)'),
    (8797, '08000/8797/PGPID8797_s135_khan_transcription.html', 'T-S NS J469', 'MS-TS-NS-J-00469', 1, 'Legal document', '1257-05-10'),
    (16242, '16000/16242/PGPID16242_s135_khan_transcription.html', 'T-S Ar.34.18', 'MS-TS-AR-00034-00018', 1, 'State document', '1013-08-05'),
    (16243, '16000/16243/PGPID16243_s135_khan_transcription.html', 'T-S Ar.34.89', 'MS-TS-AR-00034-00089', 1, 'State document', '1015-03-07'),
    (16256, '16000/16256/PGPID16256_s135_khan_transcription.html', 'T-S Ar.39.26', 'MS-TS-AR-00039-00026', 1, 'State document', '1014-08-24'),
    (16257, '16000/16257/PGPID16257_s135_khan_transcription.html', 'T-S Ar.39.395', 'MS-TS-AR-00039-00395', 1, 'State document', '1156/1157'),
    (16263, '16000/16263/PGPID16263_s135_khan_transcription.html', 'T-S Ar.51.107', 'MS-TS-AR-00051-00107', 1, 'State document', '1161/1164'),
    (16719, '16000/16719/PGPID16719_s135_khan_transcription.html', 'T-S AS 176.257', 'MS-TS-AS-00176-00257', 1, 'State document', '1013-03-20'),
    (16723, '16000/16723/PGPID16723_s135_khan_transcription.html', 'T-S AS 181.225', 'MS-TS-AS-00181-00225', 1, 'State document', '1013-05'),
    (18599, '18000/18599/PGPID18599_s135_khan_transcription.html', 'T-S AS 178.233', 'MS-TS-AS-00178-00233', 1, 'State document', '1012-12-09'),
    (18707, '18000/18707/PGPID18707_s135_khan_transcription.html', 'T-S Ar.40.13', 'MS-TS-AR-00040-00013', 1, 'State document', '1013-10-29'),
    (19851, '19000/19851/PGPID19851_s135_khan_transcription.html', 'CUL Or.1081 2.25', 'MS-OR-01081-00002-00025', 1, 'Legal document', '1259-07-01'),
    (20605, '20000/20605/PGPID20605_s1039_umrethwala-elbaum_transcription.html', 'T-S Ar.35.131', 'MS-TS-AR-00035-00131', 1, 'Letter', 'Medieval (11th–13th century)'),
    (21037, '21000/21037/PGPID21037_s1040_umrethwala_transcription.html', 'T-S Ar.40.196', 'MS-TS-AR-00040-00196', 1, 'Letter', 'Medieval (11th–13th century)'),
    (21106, '21000/21106/PGPID21106_s21_aodeh_transcription.html', 'T-S Ar.42.146', 'MS-TS-AR-00042-00146', 2, 'Letter', 'Medieval (11th–13th century)'),
    (25139, '25000/25139/PGPID25139_s21_aodeh_transcription.html', 'T-S NS 306.112', 'MS-TS-NS-00306-00112', 1, 'Letter', 'Medieval (11th–13th century)'),
    (29021, '29000/29021/PGPID29021_s135_khan_transcription.html', 'T-S AS 183.172', 'MS-TS-AS-00183-00172', 1, 'State document', '1013-08-21'),
    (34348, '34000/34348/PGPID34348_s135_khan_transcription.html', 'T-S NS 111.114', 'MS-TS-NS-00111-00114', 2, 'State document', '1137-09-19/1137-10-18'),
    (37783, '37000/37783/PGPID37783_s953_elbaum_transcription.html', 'T-S H10.299', 'MS-TS-H-00010-00299', 1, 'State document', 'Medieval (11th–13th century)'),
    (38380, '38000/38380/PGPID38380_s21_aodeh_transcription.html', 'T-S 18J1.17', 'MS-TS-00018-J-00001-00017', 2, 'Legal document', '1115-04'),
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
        time.sleep(0.35)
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
    if parser._canvas is not None:
        parser.blocks.append((parser._canvas, parser._lines, parser._extras))
    target = f'https://cudl.lib.cam.ac.uk/iiif/{manifest_id}/canvas/{canvas_num}'
    side_word, opp_word = ('recto', 'verso') if canvas_num == 1 else ('verso', 'recto')
    all_h = {
        c.replace('http://', 'https://'): [t.lower() for tag, t in ex if tag.startswith('h')]
        for c, _, ex in parser.blocks
    }
    matched = [
        (c.replace('http://', 'https://'), ls, ex)
        for c, ls, ex in parser.blocks
        if c.replace('http://', 'https://') == target and ls
    ]
    if len(matched) != 1:
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: expected 1 non-empty canvas block, found {len(matched)}')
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
    if len(body) < 250:
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: body too short ({len(body)} chars)')
    if len(norm_lines) < 7:
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: too few lines ({len(norm_lines)})')
    if any(ch in body for ch in '[]/?(){}<>') or re.search(r'\.{3,}', body):
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: editorial markup present in body')
    if re.search(r'[\u0590-\u05FF]', body):
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: Hebrew character found in Arabic-script text')
    pua = [ch for ch in body if unicodedata.category(ch) == 'Co']
    if pua:
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: PUA code points {pua}')
    arab = len(re.findall(r'[\u0600-\u06FF]', body))
    non_ws = len(re.sub(r'\s+', '', body))
    if non_ws == 0 or arab / non_ws < 0.88:
        raise ValueError(f'{manifest_id}/canvas/{canvas_num}: Arabic script ratio {arab}/{non_ws} below 0.88')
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
    """Stage all 21 image/text pairs and source-pairs.jsonl."""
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
        if img_bytes[:3] != b'\xff\xd8\xff':
            raise ValueError(f'{stem}.jpg: not a JPEG')
        img_path = pages_dir / f'{stem}.jpg'
        img_path.write_bytes(img_bytes)
        with Image.open(img_path) as im:
            im.load()
            width, height = im.size
        txt_bytes = body.encode('utf-8')
        txt_path = pages_dir / f'{stem}.txt'
        txt_path.write_bytes(txt_bytes)

        rows.append({
            'collection': 'Cairo Geniza Arabic-script documentary manuscripts (Cambridge University Library / Princeton Geniza Project)',
            'contamination': (
                'Not an OCR/HTR training set; published scholarly editions mirrored in the Princeton Geniza Project. '
                'Exclude Arabic/Geniza-specialized HTR models trained on Cambridge Cairo Geniza leaves unless shelfmark '
                'exclusion is verified. See the N59 pre-freeze audit.'
            ),
            'convention': CONVENTION,
            'cudl_view_url': CUDL_VIEW.format(manifest_id=manifest_id, canvas_num=canvas_num),
            'document_date': doc_date,
            'document_type': doc_type,
            'edition_citation': citation,
            'era': 'Medieval (11th–13th century)',
            'folio': folio,
            'height': height,
            'iiif_manifest_url': CUDL_MANIFEST.format(manifest_id=manifest_id),
            'image_sha256': sha256(img_bytes).hexdigest(),
            'image_url': img_url,
            'item_url': PGP_VIEW.format(pgpid=pgpid),
            'kind': 'Handwritten documentary manuscript',
            'language': 'Arabic',
            'licence': (
                'Images copyright Syndics of Cambridge University Library (CC BY-NC 3.0; not published here). '
                'Transcriptions from the Princeton Geniza Project (CC BY-NC 4.0).'
            ),
            'licence_permits_images': False,
            'metadata_revision': METADATA_REVISION,
            'page_id': stem,
            'pgpid': pgpid,
            'publication_city': 'Cairo',
            'publication_country': 'Egypt',
            'publish_image': False,
            'reference_html_sha256': sha256(html_bytes).hexdigest(),
            'reference_revision': REVISION,
            'reference_url': f'{REPO}/blob/{REVISION}/{html_rel}',
            'script': 'Arab',
            'shelfmark': f'Cambridge, CUL, {shelfmark}',
            'source': SOURCE,
            'stratum': 'N59',
            'track': 'breadth',
            'truth_chars': len(body),
            'truth_lines': len(body.splitlines()),
            'truth_sha256': sha256(txt_bytes).hexdigest(),
            'width': width,
        })

    out = stage / 'source-pairs.jsonl'
    out.write_text(''.join(json.dumps(r, ensure_ascii=False, sort_keys=True) + '\n' for r in rows), encoding='utf-8')
    digest = gt.draw_digest(rows)
    total_chars = sum(r['truth_chars'] for r in rows)
    total_lines = sum(r['truth_lines'] for r in rows)
    print(f'Staged {len(rows)} pages, {total_lines} lines, {total_chars} chars, digest={digest}')
    if verify:
        gt.check_stratum_rows(rows)


def main():
    ap = ArgumentParser()
    sub = ap.add_subparsers(dest='cmd', required=True)
    p_fetch = sub.add_parser('fetch')
    p_fetch.add_argument('--raw', type=Path, required=True)
    p_freeze = sub.add_parser('freeze')
    p_freeze.add_argument('--raw', type=Path, required=True)
    p_freeze.add_argument('--stage', type=Path, required=True)
    p_freeze.add_argument('--no-verify', action='store_true')
    args = ap.parse_args()
    if args.cmd == 'fetch':
        fetch(args.raw)
    else:
        freeze(args.raw, args.stage, verify=not args.no_verify)


if __name__ == '__main__':
    main()
