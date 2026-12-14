"""Rebuild N22 from the pinned Gujarati Wikisource snapshot and Commons PDFs."""
import argparse
import html
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
from urllib.parse import quote

from PIL import Image
import pyarrow.parquet as pq

import common as corpus

REFERENCE_REVISION = 'c4212543644de27c08779061f1b5bbc79715477a'
REFERENCE_SHA256 = 'd3ee58a3471edc5e14c13295c6f775a877c865384b330b1c14c8bcc4ff7217fa'
REFERENCE = f'https://huggingface.co/datasets/ramSeraph/indic_wikisource/blob/{REFERENCE_REVISION}/gu.parquet'
BOOKS = (
    ('amdavad', 'Amdavad na Milmajuroni Ladat no Itihas.pdf', 'Ek Dharmayuddha', 1923,
     '7c1f264e5c66afd2ba47df15dc577f18469c9888ed4b56363921e8e16fffc6a0',
     (22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 40, 41, 42)),
    ('bardoli', 'Bardoli Satyagrahno Itihas.pdf', 'Bardoli Satyagrahno Itihas', 1929,
     '255a5733163fe4bffc784d5c2563e3ad05e7b9b5c0308667228e90a3c96c7a15',
     (32, 33, 34, 35, 36, 39, 40, 41, 42, 43, 44, 45, 46, 47, 53, 54, 55, 60, 61, 67)),
)
LICENCE = ('Gandhi Heritage Portal facsimile via Wikimedia Commons, public-domain edition '
           '(India and United States); Gujarati Wikisource transcription contributors, CC BY-SA 4.0.')
CONVENTION = ('Full embedded page scan. Validated Wikisource body text retains spelling and punctuation. '
              'Omit running heads, folios, and digital watermarks. Flatten formatting and remove spacing markup.')


def reference(row):
    if row['quality'] != 'VALIDATED':
        raise ValueError(f"{row['title']} is not validated in the frozen release")
    body = re.sub(r'\{\{\s*gap(?:\|[^{}]*)?\s*\}\}', ' ', row['body'], flags=re.I)
    body = re.sub(r'\{\{\s*nop\s*\}\}', '', body, flags=re.I)
    body = re.sub(r'</?poem\s*>|<br\s*/?>', '\n', body)
    if re.search(r'\{\{|\}\}|\[\[|\]\]|<|\[https?', body):
        raise ValueError(f"Unresolved markup in {row['title']}")
    body = html.unescape(re.sub(r"'{2,5}", '', body))
    return '\n'.join(line for raw in body.splitlines() if (line := ' '.join(raw.split()))) + '\n'


def stage(source, output):
    snapshot = source / 'gu.parquet'
    if corpus.sha256(snapshot) != REFERENCE_SHA256:
        raise ValueError('Gujarati Wikisource snapshot differs from the frozen SHA-256')
    records = pq.read_table(snapshot, columns=['title', 'body', 'quality']).to_pylist()
    references = {row['title']: row for row in records}
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for key, filename, collection, year, pdf_hash, pages in BOOKS:
        pdf = source / f'{key}.pdf'
        if corpus.sha256(pdf) != pdf_hash:
            raise ValueError(f'{pdf.name} differs from the frozen SHA-256')
        item_url = 'https://commons.wikimedia.org/wiki/File:' + quote(filename.replace(' ', '_'))
        for page in pages:
            folio = str(page).translate(str.maketrans('0123456789', '૦૧૨૩૪૫૬૭૮૯'))
            title = f'પૃષ્ઠ:{filename}/{folio}'
            text = reference(references[title])
            if sum('\u0a80' <= char <= '\u0aff' for char in text) < 550:
                raise ValueError(f'Short Gujarati reference in {title}')
            page_id = f'{key}-{page:03d}'
            image = output / f'gujarati-wikisource__{page_id}.jpg'
            truth = image.with_suffix('.txt')
            with TemporaryDirectory(dir=output) as temp:
                prefix = Path(temp) / 'page'
                subprocess.run(['pdfimages', '-f', str(page), '-l', str(page), '-j', str(pdf), str(prefix)],
                               check=True)
                files = list(Path(temp).iterdir())
                if len(files) != 1 or files[0].suffix != '.jpg':
                    raise ValueError(f'Expected exactly one embedded JPEG on {title}')
                files[0].replace(image)
            with Image.open(image) as decoded:
                width, height = decoded.size
                decoded.verify()
            truth.write_text(text, encoding='utf-8')
            rows.append(dict(
                stratum='N22', source='gujarati-wikisource', page_id=page_id, collection=collection,
                language='Gujarati', script='Gujr', era='1923–1929', year=year, kind='Book print',
                item_url=item_url, reference_url='https://gu.wikisource.org/wiki/' + quote(title),
                reference_snapshot=REFERENCE, reference_snapshot_sha256=REFERENCE_SHA256,
                source_pdf_sha256=pdf_hash, source_page=page, licence=LICENCE,
                licence_permits_images=True, publish_image=False, convention=CONVENTION,
                contamination='Public facsimiles and transcriptions. See the N22 freeze audit for CHURRO-DS coverage.',
                image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
                truth_chars=len(''.join(text.split())), width=width, height=height,
            ))
    return rows


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--manifest', type=Path, required=True)
    args = parser.parse_args()
    corpus.write_jsonl(args.manifest, stage(args.source, args.output))
