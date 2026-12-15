"""The versioned public OCR extension, alongside the frozen 895-page benchmark."""
from collections import Counter
from pathlib import Path
import re
from urllib.parse import urlsplit

import common as C
import gt_integrity as gt

NAME = 'manifest-ext-v1.jsonl'
AXES = ('stratum', 'language', 'script', 'era', 'kind')
SOURCE_URLS = ('item_url', 'work_url', 'edition_url')
LOCATIONS = ('publication_city', 'publication_country')
OPTIONAL_PROVENANCE = ('reference_url', 'reference_archive_url', *SOURCE_URLS[1:], 'source_pdf_sha256', *LOCATIONS)


def kept_root():
    return C.CACHE / 'extension-v1' / 'kept'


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
