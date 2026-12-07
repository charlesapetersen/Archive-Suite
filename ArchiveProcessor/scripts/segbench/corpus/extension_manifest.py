"""The versioned public OCR extension, alongside the frozen 895-page benchmark."""
from collections import Counter
from pathlib import Path
import re

import common as C

NAME = 'manifest-ext-v1.jsonl'
AXES = ('stratum', 'language', 'script', 'era', 'kind')


def kept_root():
    return C.CACHE / 'extension-v1' / 'kept'


def validate(rows, baseline):
    """Reject baseline overlap and repeated page IDs or image bytes before admitting pages."""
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
    return rows


def read(path: Path, baseline):
    return validate(C.read_jsonl(path), baseline)


def coverage(rows):
    counts = Counter(tuple(row[field] for field in AXES) for row in rows)
    return [{**dict(zip(AXES, labels)), 'pages': count} for labels, count in sorted(counts.items())]
