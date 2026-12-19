"""The versioned public OCR extension, alongside the frozen 895-page benchmark."""
from collections import Counter
from hashlib import sha256
import os
from pathlib import Path
import re
import unicodedata
from urllib.parse import urlsplit

import common as C
import gt_integrity as gt

NAME = 'manifest-ext-v1.jsonl'
AXES = ('stratum', 'language', 'script', 'era', 'kind')
SOURCE_URLS = ('item_url', 'work_url', 'edition_url')
LOCATIONS = ('publication_city', 'publication_country')
OPTIONAL_PROVENANCE = ('reference_url', 'reference_archive_url', *SOURCE_URLS[1:], 'source_pdf_sha256', *LOCATIONS)


def kept_root():
    if C.CACHE != C._DEFAULT_CACHE:
        return C.CACHE / 'extension-v1' / 'kept'
    return Path(os.environ.get('BENCH_CORPUS_EXT_KEPT',
                               C.FROZEN.parent / 'extension-v1' / 'kept'))


def source_identities(row):
    if row.get('collection'):
        yield 'source work', (row['source'], row['collection'].casefold())
    for field in SOURCE_URLS:
        if url := row.get(field):
            parts = urlsplit(url)
            host = parts.netloc.lower().removeprefix('www.')
            path = parts.path.rstrip('/')
            query = parts.query
            if host == 'archive.org' and (edition := re.match(r'^/details/[^/]+', path)):
                path, query = edition[0], ''
            yield 'edition URL', (host, path, query)
    for field, label in (('source_pdf_sha256', 'source PDF SHA-256'),
                         ('image_sha256', 'image SHA-256'), ('truth_sha256', 'truth SHA-256')):
        if digest := row.get(field):
            yield label, digest


def validate_source_placements(rows, baseline):
    placements = {}
    for row in (*baseline, *rows):
        stratum = row['stratum']
        for identity in source_identities(row):
            label = identity[0]
            existing_stratum, places = placements.setdefault(identity, (stratum, {}))
            if existing_stratum != stratum:
                raise ValueError(f"{row['source']}:{row['page_id']}: duplicate {label} across {existing_stratum} and {stratum}")
            for field in LOCATIONS:
                if place := row.get(field):
                    if places.setdefault(field, place.strip().casefold()) != place.strip().casefold():
                        raise ValueError(f"{row['source']}:{row['page_id']}: conflicting {field} for {label} in {stratum}")


def validate(rows, baseline, *, complete=False):
    """Reject overlapping sources, repeated page IDs and misplaced inputs."""
    base_strata = {r['stratum'] for r in baseline}
    seen_pages = {f"{r['source']}:{r['page_id']}" for r in baseline}
    seen_images = {r['image_sha256'] for r in baseline}
    seen_jobs = set()
    for row in rows:
        page = (row.get('source'), row.get('page_id'))
        label = f'{page[0]}:{page[1]}'
        for field in (*AXES, 'source', 'page_id', 'collection', 'item_url', 'licence', 'convention', 'contamination'):
            value = row.get(field)
            if not isinstance(value, str) or not value.strip() or value.strip() != value:
                raise ValueError(f'{label}: expected a nonblank {field}')
        stratum = row['stratum']
        if not re.fullmatch(r'[ELN][1-9][0-9]*', stratum) or stratum in base_strata:
            raise ValueError(f'{label}: {stratum} is not an extension stratum')
        for field in ('image_sha256', 'truth_sha256'):
            if not isinstance(row.get(field), str) or not re.fullmatch(r'[a-f0-9]{64}', row[field]):
                raise ValueError(f'{label}: invalid {field}')
        image = row['image_sha256']
        if label in seen_pages:
            raise ValueError(f'{label}: duplicate page ID')
        job = label.replace(':', '__').replace('/', '_')
        if job in seen_jobs:
            raise ValueError(f'{label}: duplicate cache key {job}')
        if image in seen_images:
            raise ValueError(f'{label}: duplicate image SHA-256')
        if row.get('publish_image') is not False:
            raise ValueError(f'{label}: bench images must stay outside the published bench')
        seen_pages.add(label)
        seen_jobs.add(job)
        seen_images.add(image)
    validate_source_placements(rows, baseline)
    gt.verify_draws(rows, complete=complete)
    return rows


def read(path: Path, baseline, *, complete=False):
    gt.verify_sources()
    return validate(C.read_jsonl(path), baseline, complete=complete)


def coverage(rows):
    counts = Counter(tuple(row[field] for field in AXES) for row in rows)
    return [{**dict(zip(AXES, labels)), 'pages': count} for labels, count in sorted(counts.items())]


# --- shared freeze steps (W52.bench-corpus-shared-helpers) -------------------------------------------
# A new stratum's freeze script pins its edition, reads the published truth deterministically and hands each
# page to stage_stratum; the image checks, hashes, file layout and source-pairs.jsonl are the same everywhere.
#
#   pages = [E.StagedPage(f'p{n:03d}', C.pdf_extract_jpegs(pdf, n)[0], truth_for(n), {'source_page': n})
#            for n in E.even_sample(eligible, 40)]
#   E.stage_stratum(out_dir, pages, fields=dict(stratum='N60', source=SOURCE, ...), image_checks={...})

def even_sample(items, count, *, ends=False):
    """`count` items spread evenly through `items`, in order.

    By default each pick is the middle of its equal share, items[(2i+1)n // 2count] (N52's draw); with
    `ends` the first and last items are kept, items[round(i(n-1) / (count-1))] (L24's draw)."""
    items = list(items)
    n = len(items)
    if count > n:
        raise ValueError(f'asked for {count} of {n} items')
    if count <= 0:
        return []
    if ends:
        if count == 1:
            return [items[0]]
        return [items[round(i * (n - 1) / (count - 1))] for i in range(count)]
    return [items[(2 * i + 1) * n // (2 * count)] for i in range(count)]


class StagedPage:
    """One drawn page: its id, the image bytes exactly as published, its truth text and row fields."""

    def __init__(self, page_id, image, truth, fields=None, suffix='.jpg'):
        self.page_id, self.image, self.truth, self.fields, self.suffix = page_id, image, truth, fields or {}, suffix


REQUIRED = (*AXES, 'source', 'collection', 'item_url', 'licence', 'convention', 'contamination')


def stage_stratum(out_dir, pages, *, fields, image_checks=None, normalize='NFC', min_pages=None,
                  verify=False, writer=C.write_jsonl):
    """Write pages/<source>__<page_id>.<ext|txt> and source-pairs.jsonl under `out_dir`; return the rows.

    `fields` are shared by every row and a page's own fields override them. Each image is decoded and
    checked with C.verify_image(**image_checks); width, height, truth_chars and both SHA-256s are added and
    publish_image is always False. Truth is written as given (NFC unless normalize=None) plus one newline.
    The draw digest is printed for gt_review.json; verify=True also checks the reviewed pin."""
    out_dir = Path(out_dir)
    pages = list(pages)
    floor = gt.MIN_PAGES if min_pages is None else min_pages
    if len(pages) < floor:
        raise ValueError(f'{len(pages)} pages staged, at least {floor} required')
    pages_dir = out_dir / 'pages'
    pages_dir.mkdir(parents=True, exist_ok=True)
    rows, seen = [], set()
    for page in pages:
        row = {**fields, **page.fields, 'page_id': page.page_id}
        label = f"{row.get('source')}:{page.page_id}"
        missing = [f for f in REQUIRED if not isinstance(row.get(f), str) or not row[f].strip()]
        if missing:
            raise ValueError(f'{label}: missing {missing}')
        if label in seen:
            raise ValueError(f'{label}: staged twice')
        seen.add(label)
        text = page.truth.rstrip('\n')
        if normalize:
            text = unicodedata.normalize(normalize, text)
        if not text.strip():
            raise ValueError(f'{label}: empty truth')
        width, height = C.verify_image(page.image, **(image_checks or {}))
        truth = (text + '\n').encode('utf-8')
        stem = pages_dir / f"{row['source']}__{page.page_id}"
        stem.with_suffix(page.suffix).write_bytes(page.image)
        stem.with_suffix('.txt').write_bytes(truth)
        row.update(width=width, height=height, truth_chars=len(text), publish_image=False,
                   image_sha256=sha256(page.image).hexdigest(), truth_sha256=sha256(truth).hexdigest())
        rows.append(row)
    writer(out_dir / 'source-pairs.jsonl', rows)
    print(f"Staged {len(rows)} pages, {sum(r['truth_chars'] for r in rows)} chars -> {out_dir}. "
          f'Draw digest {gt.draw_digest(rows)}.', flush=True)
    if verify:
        gt.verify_draws(rows)
    return rows
