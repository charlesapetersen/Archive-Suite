#!/usr/bin/env python3
"""Freeze N64 from CUDL, Bodleian, and JTS scans and pinned Princeton Geniza Project Hebrew/Aramaic editions."""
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

SOURCE = 'pgp-geniza-heb-arc'
REPO = 'https://github.com/princetongenizalab/pgp-text'
RAW_BASE = 'https://raw.githubusercontent.com/princetongenizalab/pgp-text'
REVISION = '43092628a874bb1adeb08575ab383d177ef69963'
METADATA_REVISION = 'dd7c398ad6a26e21f4ac28b332fc5d9ea8a61f9e'
PGP_VIEW = 'https://geniza.princeton.edu/documents/{pgpid}/'

CONVENTION = (
    'Full manuscript side from the institutional IIIF JPEG (CUDL server max 2000 px; Bodleian and JTS '
    'images requested via IIIF v2 at max width 2000 px). Read the medieval Egyptian Hebrew- and Aramaic-language '
    'documentary and occasional text (legal deeds, letters, responsum, colophon, memorial/genealogical lists, '
    'and praise poems from the Cairo Geniza) in logical reading order, one reference line per manuscript line. '
    'Preserve original Hebrew/Aramaic orthography without modernizing or expanding abbreviations.'
)

# Twenty single-document Cairo Geniza leaves (17 CUL/Mosseri via CUDL, 2 Bodleian via Princeton/Bodleian IIIF,
# 1 JTS via Princeton Figgy IIIF) whose pinned published scholarly editions in pgp-text contain pure <ol><li>
# Hebrew/Aramaic diplomatic lines on the named canvas with zero editorial brackets, slashes, ellipses,
# parentheses, braces, angle brackets, question marks, double-bracket strikethroughs (⟦⟧), or PUA glyphs,
# >= 250 characters, >= 9 lines, Hebrew-script ratio >= 0.88, and no cross-canvas side leakage.
# All 20 are strictly disjoint from N51 (Judaeo-Arabic) and N59 (Arabic-script).
#
# Tuple: (pgpid, html_rel, shelfmark, library, iiif_manifest_url, canvas_match_suffix, folio_label,
#         doc_lang, doc_type, doc_date, view_url)
PAGES = (
    (744, '00000/744/PGPID744_s3_gil_transcription.html', 'JTS, ENA 3765.6', 'JTS',
     'https://figgy.princeton.edu/concern/scanned_resources/6f58e2aa-a3a2-49e6-ad48-910dfb4eae55/manifest',
     'canvas/3ada5876-dac3-4623-8417-6cf09e77b508', '1r', 'Hebrew', 'Letter', 'ca. 1052',
     'https://figgy.princeton.edu/concern/scanned_resources/6f58e2aa-a3a2-49e6-ad48-910dfb4eae55/manifest'),
    (945, '00000/945/PGPID945_s3_gil_transcription.html', 'Cambridge, CUL, T-S 13J13.21', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00013-J-00013-00021',
     'canvas/1', '1r', 'Hebrew', 'Letter', 'ca. 1050',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00013-J-00013-00021/1'),
    (1390, '01000/1390/PGPID1390_s31_mann_transcription.html', 'Cambridge, CUL, T-S Misc.35.4', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-MISC-00035-00004',
     'canvas/4', '2v', 'Hebrew', 'Letter', 'Medieval (11th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-MISC-00035-00004/4'),
    (1410, '01000/1410/PGPID1410_s16_gil_transcription.html', 'Cambridge, CUL, T-S NS J17', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-NS-J-00017',
     'canvas/1', '1r', 'Hebrew', 'Paraliterary text (colophon)', '1067-07-16',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-NS-J-00017/1'),
    (1750, '01000/1750/PGPID1750_s9_friedman_transcription.html', 'Cambridge, CUL, T-S 18J1.3', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00018-J-00001-00003',
     'canvas/1', '1r', 'Aramaic', 'Legal document', '1007',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00018-J-00001-00003/1'),
    (1882, '01000/1882/PGPID1882_s737_goitein_transcription.html', 'Cambridge, CUL, T-S 8J12.2', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00008-J-00012-00002',
     'canvas/1', '1r', 'Aramaic', 'Legal document', '1176-10-08',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00008-J-00012-00002/1'),
    (2052, '02000/2052/PGPID2052_s3_gil_transcription.html', 'Cambridge, CUL, T-S 8J20.1', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00008-J-00020-00001',
     'canvas/1', '1r', 'Hebrew', 'Letter', 'Medieval (11th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00008-J-00020-00001/1'),
    (2139, '02000/2139/PGPID2139_s737_goitein_transcription.html', 'Cambridge, CUL, T-S 8J5.18', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00008-J-00005-00018',
     'canvas/2', '1v', 'Aramaic', 'Legal document', '1157-08-27',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00008-J-00005-00018/2'),
    (2242, '02000/2242/PGPID2242_s30_goitein_transcription.html', 'Cambridge, CUL, T-S 8K22.2', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00008-K-00022-00002',
     'canvas/4', '2v', 'Hebrew', 'List or table', 'Medieval (11th–12th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00008-K-00022-00002/4'),
    (3384, '03000/3384/PGPID3384_s757_goitein_transcription.html', 'Cambridge, CUL, T-S 13J26.20', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00013-J-00026-00020',
     'canvas/2', '1v', 'Hebrew', 'Literary text (praise poem)', 'Medieval (11th–12th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00013-J-00026-00020/2'),
    (3611, '03000/3611/PGPID3611_s742_goitein_transcription.html', 'Cambridge, CUL, T-S 6J2.33', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00006-J-00002-00033',
     'canvas/1', '1r', 'Hebrew', 'Legal document', 'Medieval (11th–13th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00006-J-00002-00033/1'),
    (3811, '03000/3811/PGPID3811_s737_goitein_transcription.html', 'Cambridge, CUL, T-S 8J36.10', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00008-J-00036-00010',
     'canvas/1', '1r', 'Hebrew', 'Letter', 'ca. 1025–1051',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00008-J-00036-00010/1'),
    (4101, '04000/4101/PGPID4101_s745_goitein_transcription.html', 'Cambridge, CUL, T-S AS 146.14', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-AS-00146-00014',
     'canvas/1', '1r', 'Hebrew', 'List or table', 'Medieval (11th–13th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-AS-00146-00014/1'),
    (4118, '04000/4118/PGPID4118_s745_goitein_transcription.html', 'Cambridge, CUL, T-S AS 147.13', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-AS-00147-00013',
     'canvas/1', '1r', 'Aramaic', 'Legal document', '1079-10-31',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-AS-00147-00013/1'),
    (4749, '04000/4749/PGPID4749_s7_ashur_transcription.html', 'Oxford, Bodl. MS heb. f 56/58', 'Bodl.',
     'https://princetongenizalab.github.io/iiif/bodleian/f/ms-heb-f-56-58.json',
     'canvas/ms-heb-f-56-58/2.json', '58v', 'Aramaic, Hebrew', 'Legal document', '1184-12-24',
     'https://geniza.princeton.edu/documents/4749/'),
    (5434, '05000/5434/PGPID5434_s737_goitein_transcription.html', 'Cambridge, CUL, T-S 8J31.1', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00008-J-00031-00001',
     'canvas/1', '1r', 'Hebrew', 'Literary text (praise poem)', 'Medieval (12th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00008-J-00031-00001/1'),
    (5546, '05000/5546/PGPID5546_s1120_goitein-friedman_transcription.html', 'Cambridge, CUL, T-S Misc.29.4a', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-MISC-00029-00004-A',
     'canvas/1', '1r', 'Hebrew', 'Literary text (praise poem)', 'Medieval (12th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-MISC-00029-00004-A/1'),
    (5746, '05000/5746/PGPID5746_s11_gil_transcription.html', 'Cambridge, CUL, Moss. I,107.2', 'Mosseri',
     'https://cudl.lib.cam.ac.uk/iiif/MS-MOSSERI-I-00107-00002',
     'canvas/1', '1r', 'Hebrew', 'List or table', 'Medieval (mid-11th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-MOSSERI-I-00107-00002/1'),
    (5883, '05000/5883/PGPID5883_s11_gil_transcription.html', 'Cambridge, CUL, T-S 13G1', 'CUL',
     'https://cudl.lib.cam.ac.uk/iiif/MS-TS-00013-G-00001',
     'canvas/2', '1v', 'Aramaic, Hebrew', 'Legal query or responsum', 'Medieval (11th c.)',
     'https://cudl.lib.cam.ac.uk/view/MS-TS-00013-G-00001/2'),
    (19385, '19000/19385/PGPID19385_s166_weiss_transcription.html', 'Oxford, Bodl. MS heb. d 65/39', 'Bodl.',
     'https://princetongenizalab.github.io/iiif/bodleian/d/ms-heb-d-65-39.json',
     'canvas/ms-heb-d-65-39/1.json', '39r', 'Aramaic', 'Legal document', '1126-01-28',
     'https://geniza.princeton.edu/documents/19385/'),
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


def _norm_url(u):
    return u.replace('http://', 'https://').rstrip('/')


def _extract_canvas_text(html_text, canvas_suffix, folio_label, pgpid):
    """Return (body, citation) for the named canvas, enforcing mechanical cleanliness."""
    if 'lang="jrb"' in html_text or "lang='jrb'" in html_text:
        raise ValueError(f'PGPID{pgpid}: contains lang="jrb" (Judaeo-Arabic)')
    parser = _CanvasParser()
    parser.feed(html_text)
    if parser._canvas is not None:
        parser.blocks.append((parser._canvas, parser._lines, parser._extras))
    matched = [
        (_norm_url(c), ls, ex)
        for c, ls, ex in parser.blocks
        if _norm_url(c).endswith('/' + canvas_suffix) and ls
    ]
    if len(matched) != 1:
        raise ValueError(f'PGPID{pgpid}/{canvas_suffix}: expected 1 non-empty canvas block, found {len(matched)}')
    cn, lines, extras = matched[0]
    if any(tag == 'p' for tag, _ in extras):
        raise ValueError(f'PGPID{pgpid}/{canvas_suffix}: unexpected <p> tag inside canvas block')
    opp_word = 'verso' if folio_label.endswith('r') else 'recto'
    headings = [t.lower() for tag, t in extras if tag.startswith('h')]
    if any(opp_word in h or 'column' in h or 'upside' in h or 'page 1' in h or 'page 2' in h for h in headings):
        raise ValueError(f'PGPID{pgpid}/{canvas_suffix}: contradictory/partial heading {headings}')
    norm_lines = [' '.join(unicodedata.normalize('NFC', line).split()) for line in lines]
    norm_lines = [line for line in norm_lines if line]
    body = '\n'.join(norm_lines)
    if len(body) < 250:
        raise ValueError(f'PGPID{pgpid}/{canvas_suffix}: body too short ({len(body)} chars)')
    if len(norm_lines) < 9:
        raise ValueError(f'PGPID{pgpid}/{canvas_suffix}: too few lines ({len(norm_lines)})')
    if any(ch in body for ch in '[]/?(){}<>⟦⟧') or re.search(r'\.{3,}', body):
        raise ValueError(f'PGPID{pgpid}/{canvas_suffix}: editorial markup present in body')
    if re.search(r'[\u0600-\u06FF]', body):
        raise ValueError(f'PGPID{pgpid}/{canvas_suffix}: Arabic-script character found in Hebrew/Aramaic text')
    pua = [ch for ch in body if unicodedata.category(ch) == 'Co']
    if pua:
        raise ValueError(f'PGPID{pgpid}/{canvas_suffix}: PUA code points {pua}')
    heb = len(re.findall(r'[\u0590-\u05FF]', body))
    non_ws = len(re.sub(r'\s+', '', body))
    if non_ws == 0 or heb / non_ws < 0.88:
        raise ValueError(f'PGPID{pgpid}/{canvas_suffix}: Hebrew script ratio {heb}/{non_ws} below 0.88')
    citation = parser.top_ps[0] if parser.top_ps else ''
    return body, citation


def _image_url_from_manifest(manifest_bytes, canvas_suffix, folio_label, pgpid):
    manifest = json.loads(manifest_bytes.decode('utf-8'))
    canvases = manifest['sequences'][0]['canvases']
    matched = [c for c in canvases if _norm_url(c['@id']).endswith('/' + canvas_suffix)]
    if len(matched) != 1:
        raise ValueError(f'PGPID{pgpid}: expected 1 manifest canvas matching {canvas_suffix}, got {len(matched)}')
    canvas = matched[0]
    res = canvas['images'][0]['resource']
    svc = res.get('service', {}).get('@id', '')
    if svc:
        if 'cudl.lib.cam.ac.uk' in svc:
            return f'{svc}/full/full/0/default.jpg'
        return f'{svc}/full/2000,/0/default.jpg'
    return res['@id']


def fetch(raw_dir):
    """Download the pinned pgp-text HTML files, IIIF manifests, and JPEGs."""
    raw_dir.mkdir(parents=True, exist_ok=True)
    for pgpid, html_rel, _, _, manifest_url, canvas_suffix, folio_label, _, _, _, _ in PAGES:
        stem = f'pgpid{pgpid}_{folio_label}'
        html_dest = raw_dir / f'{stem}.html'
        manifest_dest = raw_dir / f'{stem}.manifest.json'
        img_dest = raw_dir / f'{stem}.jpg'
        if not html_dest.exists() or not html_dest.stat().st_size:
            html_dest.write_bytes(_get(f'{RAW_BASE}/{REVISION}/{html_rel}'))
        if not manifest_dest.exists() or not manifest_dest.stat().st_size:
            manifest_dest.write_bytes(_get(manifest_url))
        img_url = _image_url_from_manifest(manifest_dest.read_bytes(), canvas_suffix, folio_label, pgpid)
        if not img_dest.exists() or not img_dest.stat().st_size:
            img_dest.write_bytes(_get(img_url))
            print(f'Fetched {img_dest.name} ({img_dest.stat().st_size} bytes)', flush=True)


def freeze(raw_dir, stage, verify=True):
    """Stage all 20 image/text pairs and source-pairs.jsonl."""
    pages_dir = stage / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows = []
    for pgpid, html_rel, shelfmark, library, manifest_url, canvas_suffix, folio_label, doc_lang, doc_type, doc_date, view_url in PAGES:
        stem = f'pgpid{pgpid}_{folio_label}'
        html_bytes = (raw_dir / f'{stem}.html').read_bytes()
        manifest_bytes = (raw_dir / f'{stem}.manifest.json').read_bytes()
        img_bytes = (raw_dir / f'{stem}.jpg').read_bytes()

        body, citation = _extract_canvas_text(html_bytes.decode('utf-8'), canvas_suffix, folio_label, pgpid)
        img_url = _image_url_from_manifest(manifest_bytes, canvas_suffix, folio_label, pgpid)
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

        licence = (
            'Images copyright Syndics of Cambridge University Library (CC BY-NC 3.0; not published here). '
            'Transcriptions from the Princeton Geniza Project (CC BY-NC 4.0).'
            if library in ('CUL', 'Mosseri')
            else f'Images from {library} via IIIF (not published here). '
                 'Transcriptions from the Princeton Geniza Project (CC BY-NC 4.0).'
        )
        rows.append({
            'collection': 'Cairo Geniza Hebrew & Aramaic documentary manuscripts (CUL / Mosseri / Bodleian / JTS; Princeton Geniza Project)',
            'contamination': (
                'Not an OCR/HTR training set; published scholarly editions mirrored in the Princeton Geniza Project. '
                'Exclude Hebrew/Geniza-specialized HTR models trained on Cambridge, Bodleian, or JTS Cairo Geniza leaves '
                'unless shelfmark exclusion is verified. See the N64 pre-freeze audit.'
            ),
            'convention': CONVENTION,
            'document_date': doc_date,
            'document_type': doc_type,
            'edition_citation': citation,
            'era': 'Medieval (11th–12th century)',
            'folio': folio_label,
            'height': height,
            'iiif_manifest_url': manifest_url,
            'image_sha256': sha256(img_bytes).hexdigest(),
            'image_url': img_url,
            'item_url': PGP_VIEW.format(pgpid=pgpid),
            'kind': 'Handwritten documentary manuscript',
            'language': doc_lang,
            'library': library,
            'licence': licence,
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
            'script': 'Hebr',
            'shelfmark': shelfmark,
            'source': SOURCE,
            'stratum': 'N64',
            'track': 'breadth',
            'truth_chars': len(body),
            'truth_lines': len(body.splitlines()),
            'truth_sha256': sha256(txt_bytes).hexdigest(),
            'view_url': view_url,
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
