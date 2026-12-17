#!/usr/bin/env python3
"""Freeze N52 from the full-resolution Manuscript R scans and verbatim CSV of Utendi wa Jaʿfar (Swahili Ajami)."""
from argparse import ArgumentParser
import collections
import csv
from hashlib import file_digest, sha256
import json
from pathlib import Path
import subprocess
import tempfile
import unicodedata
from urllib.request import Request, urlopen

from PIL import Image

import gt_integrity as gt

SOURCE = 'donnelly-jaafari-r'
ITEM_URL = 'https://kevindonnelly.org.uk/swahili/jaafari/'
PDF_URL = ITEM_URL + 'JaafariR_ms.pdf'
CSV_URL = ITEM_URL + 'JaafariR.csv'
PDF_SHA = 'abf31a0ee29f9ce60d2187e585b6f62457f1d7ac4e0a7d045cf5a924a69ca00f'
CSV_SHA = '5da9c31feb743d3cc0cc5101b603ecc6a3bfc472b5de4f4558933d56d61512e6'
COUNT = 40

CONVENTION = (
    'Full manuscript page in Swahili Ajami (Arabic script). Read verse lines top to bottom across the '
    'central gap, right hemistich before left hemistich, one line per ruled manuscript line. Keep Swahili '
    'Ajami letters and vowel marks; omit Jan Knappert’s red marginal stanza numerals and tick marks. '
    'No transliteration.'
)

# Page-start alignment for all 71 text pages of Manuscript R (ms_page 1..71 -> PDF pages 3..73).
# Each entry is (ms_page, stanza, half) where stanza is the 1..384 sequential stanza ID in JaafariR.csv
# and half is 'ab' (first ruled line of a stanza) or 'cd' (second ruled line). Derived exclusively from
# Jan Knappert's red Western-Arabic marginal stanza numerals and tick marks on the full-res scans under
# the owner's 2026-12-17 narrow exception; 100% of the Swahili Ajami text comes verbatim from JaafariR.csv.
PAGE_STARTS = (
    (1, 1, 'ab'),
    (2, 6, 'ab'),
    (3, 11, 'ab'),
    (4, 16, 'cd'),
    (5, 22, 'ab'),
    (6, 27, 'cd'),
    (7, 33, 'ab'),
    (8, 38, 'cd'),
    (9, 44, 'ab'),
    (10, 49, 'cd'),
    (11, 55, 'ab'),
    (12, 60, 'cd'),
    (13, 66, 'ab'),
    (14, 71, 'cd'),
    (15, 76, 'cd'),
    (16, 82, 'ab'),
    (17, 87, 'ab'),
    (18, 92, 'cd'),
    (19, 97, 'cd'),
    (20, 103, 'ab'),
    (21, 108, 'ab'),
    (22, 113, 'cd'),
    (23, 118, 'cd'),
    (24, 124, 'ab'),
    (25, 129, 'ab'),
    (26, 134, 'cd'),
    (27, 139, 'cd'),
    (28, 145, 'ab'),
    (29, 150, 'ab'),
    (30, 155, 'cd'),
    (31, 160, 'cd'),
    (32, 166, 'ab'),
    (33, 171, 'ab'),
    (34, 176, 'cd'),
    (35, 181, 'cd'),
    (36, 187, 'ab'),
    (37, 192, 'cd'),
    (38, 198, 'ab'),
    (39, 203, 'cd'),
    (40, 209, 'ab'),
    (41, 214, 'cd'),
    (42, 220, 'ab'),
    (43, 225, 'cd'),
    (44, 231, 'ab'),
    (45, 236, 'cd'),
    (46, 242, 'ab'),
    (47, 247, 'cd'),
    (48, 253, 'ab'),
    (49, 258, 'cd'),
    (50, 264, 'ab'),
    (51, 269, 'cd'),
    (52, 275, 'ab'),
    (53, 280, 'cd'),
    (54, 286, 'ab'),
    (55, 291, 'cd'),
    (56, 297, 'ab'),
    (57, 302, 'cd'),
    (58, 308, 'ab'),
    (59, 313, 'cd'),
    (60, 319, 'ab'),
    (61, 324, 'cd'),
    (62, 330, 'ab'),
    (63, 335, 'cd'),
    (64, 341, 'ab'),
    (65, 346, 'cd'),
    (66, 352, 'ab'),
    (67, 357, 'cd'),
    (68, 363, 'ab'),
    (69, 368, 'cd'),
    (70, 374, 'ab'),
    (71, 379, 'cd'),
)


def fetch(out_dir: Path) -> None:
    """Download the full-resolution Manuscript R PDF and CSV transcription and verify pinned digests."""
    out_dir.mkdir(parents=True, exist_ok=True)
    for url, name, expected in ((CSV_URL, 'JaafariR.csv', CSV_SHA), (PDF_URL, 'JaafariR_ms.pdf', PDF_SHA)):
        dest = out_dir / name
        req = Request(url, headers={'User-Agent': 'ArchiveSuite-bench/1.0'})
        with urlopen(req, timeout=120) as reply, dest.open('wb') as stream:
            while chunk := reply.read(1024 * 1024):
                stream.write(chunk)
        with dest.open('rb') as stream:
            digest = file_digest(stream, 'sha256').hexdigest()
        if digest != expected:
            raise ValueError(f'{name} digest {digest} != pinned {expected}')


def build_lines(csv_path: Path) -> tuple[list[tuple[int, str, str]], dict[tuple[int, str], int]]:
    """Reconstruct the 768 ruled manuscript lines (384 stanzas x 2) verbatim from JaafariR.csv."""
    with csv_path.open(encoding='utf-8-sig', newline='') as stream:
        rows = list(csv.DictReader(stream))
    rows.sort(key=lambda r: int(r['word_id']))
    by_stanza: dict[int, dict[str, list[tuple[int, str]]]] = collections.defaultdict(
        lambda: collections.defaultdict(list)
    )
    for row in rows:
        by_stanza[int(row['stanza'])][row['loc']].append((int(row['position']), row['arabic'].strip()))
    if len(by_stanza) != 384 or min(by_stanza) != 1 or max(by_stanza) != 384:
        raise ValueError(f'Unexpected stanza set in {csv_path}: count={len(by_stanza)}')

    lines: list[tuple[int, str, str]] = []
    for stanza in range(1, 385):
        parts = by_stanza[stanza]
        if set(parts) != {'a', 'b', 'c', 'd'}:
            raise ValueError(f'Stanza {stanza} missing half-lines: {sorted(parts)}')
        for right_loc, left_loc, half in (('a', 'b', 'ab'), ('c', 'd', 'cd')):
            right_txt = ' '.join(w for _, w in sorted(parts[right_loc]))
            left_txt = ' '.join(w for _, w in sorted(parts[left_loc]))
            line = unicodedata.normalize('NFC', f'{right_txt} {left_txt}')
            lines.append((stanza, half, line))
    idx_of = {(stanza, half): i for i, (stanza, half, _) in enumerate(lines)}
    return lines, idx_of


def build_pages(csv_path: Path) -> list[tuple[int, int, str, int, int]]:
    """Partition the 768 verbatim CSV lines across all 71 manuscript pages and return eligible body pages."""
    lines, idx_of = build_lines(csv_path)
    eligible: list[tuple[int, int, str, int, int]] = []
    total_lines = 0
    for i, (ms_page, start_stanza, start_half) in enumerate(PAGE_STARTS):
        start_idx = idx_of[(start_stanza, start_half)]
        end_idx = (
            idx_of[(PAGE_STARTS[i + 1][1], PAGE_STARTS[i + 1][2])]
            if i + 1 < len(PAGE_STARTS)
            else len(lines)
        )
        n_lines = end_idx - start_idx
        if n_lines not in (10, 11):
            raise ValueError(f'Manuscript page {ms_page} has unexpected line count {n_lines}')
        total_lines += n_lines
        # Exclude ms_page 1 (un-transcribed Arabic basmala on line 1) and ms_page 71 (Arabic colophon at foot).
        if ms_page in (1, 71):
            continue
        body = '\n'.join(text for _, _, text in lines[start_idx:end_idx])
        pdf_page = ms_page + 2  # PDF page 1 = title, page 2 = red cover, pages 3..73 = ms_page 1..71
        eligible.append((ms_page, pdf_page, body, start_stanza, lines[end_idx - 1][0]))
    if total_lines != len(lines):
        raise ValueError(f'Page partition covered {total_lines} lines != {len(lines)}')
    return eligible


def freeze(pdf: Path, csv_path: Path, stage: Path) -> None:
    with pdf.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != PDF_SHA:
            raise ValueError('PDF differs from the pinned JaafariR_ms.pdf file.')
    with csv_path.open('rb') as stream:
        if file_digest(stream, 'sha256').hexdigest() != CSV_SHA:
            raise ValueError('CSV differs from the pinned JaafariR.csv file.')

    eligible = build_pages(csv_path)
    if len(eligible) < gt.MIN_PAGES:
        raise ValueError(f'Only {len(eligible)} eligible manuscript pages.')
    count = min(COUNT, len(eligible))
    selected = [eligible[(2 * i + 1) * len(eligible) // (2 * count)] for i in range(count)]

    pages_dir = stage / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows = []
    for ms_page, pdf_page, body, first_stanza, last_stanza in selected:
        page_id = f'p{ms_page:03d}'
        stem = pages_dir / f'{SOURCE}__{page_id}'
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run(
                ['pdfimages', '-all', '-f', str(pdf_page), '-l', str(pdf_page), str(pdf), f'{tmp}/scan'],
                check=True,
            )
            scans = sorted(Path(tmp).iterdir())
            if len(scans) != 1 or scans[0].suffix != '.jpg':
                raise ValueError(f'PDF page {pdf_page} (ms_page {ms_page}) does not hold exactly one JPEG.')
            raw = scans[0].read_bytes()
        img_path = stem.with_suffix('.jpg')
        img_path.write_bytes(raw)
        with Image.open(img_path) as scan:
            width, height = scan.size
            if not (1800 <= width < height <= 2600):
                raise ValueError(f'Unexpected scan dimensions {width}x{height} on ms_page {ms_page}.')
        truth = (body + '\n').encode('utf-8')
        stem.with_suffix('.txt').write_bytes(truth)
        rows.append(dict(
            stratum='N52',
            source=SOURCE,
            page_id=page_id,
            source_page=pdf_page,
            ms_page=ms_page,
            stanza_range=f'{first_stanza}-{last_stanza}',
            source_pdf_sha256=PDF_SHA,
            source_csv_sha256=CSV_SHA,
            collection='Utendi wa Jaʿfar (Manuscript R), edited by Kevin Donnelly and Yahya Ali Omar (2015)',
            language='Swahili',
            script='Arab',
            era='20th century (undated copybook; received before 1980)',
            kind='Handwritten Ajami poetry',
            publication_city='Mombasa',
            publication_country='Kenya',
            item_url=ITEM_URL,
            image_url=f'{PDF_URL}#page={pdf_page}',
            reference_url=CSV_URL,
            licence='GPL-3.0-or-later (Kevin Donnelly & Yahya Ali Omar, 2015, Utendi wa Jaʿfar digital edition)',
            convention=CONVENTION,
            contamination='Previously unpublished Swahili Ajami manuscript ballad. See the N52 pre-freeze audit.',
            publish_image=False,
            licence_permits_images=True,
            width=width,
            height=height,
            image_sha256=sha256(raw).hexdigest(),
            truth_sha256=sha256(truth).hexdigest(),
            truth_chars=len(body),
        ))
    (stage / 'source-pairs.jsonl').write_text(
        ''.join(json.dumps(row, ensure_ascii=False, sort_keys=True) + '\n' for row in rows),
        encoding='utf-8',
    )
    print(
        f'Staged {len(rows)} pages from {len(eligible)} eligible pages. '
        f'Total chars {sum(r["truth_chars"] for r in rows)}. Draw digest {gt.draw_digest(rows)}.',
        flush=True,
    )
    gt.verify_draws(rows)


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    get = commands.add_parser('fetch', help='Download and verify JaafariR_ms.pdf and JaafariR.csv.')
    get.add_argument('out_dir', type=Path)
    build = commands.add_parser('freeze', help='Stage the 40-page N52 draw.')
    build.add_argument('pdf', type=Path)
    build.add_argument('csv', type=Path)
    build.add_argument('stage', type=Path)
    args = parser.parse_args()
    if args.command == 'fetch':
        fetch(args.out_dir)
    else:
        freeze(args.pdf, args.csv, args.stage)
