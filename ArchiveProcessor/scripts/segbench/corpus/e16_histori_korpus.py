"""Rebuild E16 from selected HistoriKorpus JPEGs and pinned article transcriptions."""

import argparse
from collections import defaultdict
import json
from pathlib import Path
import unicodedata

from PIL import Image, ImageOps

import common as corpus


REVISION = '53ff2176a00ea892cc69c2aba58239cf67244d23'
REPOSITORY = 'https://github.com/histori-id/historikorpus'
RECORD = 'https://doi.org/10.17632/b6p3jgdx83.2'
SOURCE = 'historikorpus'
PAGES = tuple(number for number in (*range(1, 25), *range(33, 53)) if number not in {4, 13, 34, 37})
INPUT_HASHES = {
    'articles.jsonl': '92b67ca280b0b30d9b7d9ac3ab28763ed2bd527a362f2303d0203219b3bb61f3',
    'newspapers.jsonl': '25ec18e9f4bc001d3c0e1b3e354b6b91b99330c6e2d6da5d831a0e723dc990ca',
}
CONVENTION = (
    'Complete scan. Reference joins manually transcribed article titles and bodies in source article ID order. '
    'Retain historical spelling and punctuation. The source omits advertisements and image captions. '
    'Mastheads and other page furniture are outside the article reference.'
)


def reference(articles):
    parts = []
    for article in sorted(articles, key=lambda row: int(row['article_id'])):
        fields = [' '.join(article[field].split()) for field in ('article_title', 'content')]
        if not fields[1]:
            raise ValueError(f"Empty body for article {article['article_id']}")
        parts.append('\n'.join(filter(None, fields)))
    return unicodedata.normalize('NFC', '\n\n'.join(parts)) + '\n'


def stage(source, output):
    for filename, expected in INPUT_HASHES.items():
        if corpus.sha256(source / filename) != expected:
            raise ValueError(f'{filename}: differs from the pinned reference revision')
    newspapers = {int(row['newspaper_id']): row for row in corpus.read_jsonl(source / 'newspapers.jsonl')}
    articles = defaultdict(list)
    for row in corpus.read_jsonl(source / 'articles.jsonl'):
        articles[int(row['newspaper_id'])].append(row)

    mirror_ids = json.loads((source / 'drive-ids.json').read_bytes())
    output.mkdir(parents=True, exist_ok=True)
    rows = []
    for number in PAGES:
        page = newspapers[number]
        original = source / Path(page['jpg_path']).name
        page_id = f'newspaper-{number:03}'
        stem = output / f'{SOURCE}__{page_id}'
        image, truth = stem.with_suffix('.jpg'), stem.with_suffix('.txt')
        text = reference(articles[number])
        if len(text) < 8_000:
            raise ValueError(f'{page_id}: unexpectedly short article reference')
        truth.write_text(text, encoding='utf-8')
        with Image.open(original) as scan:
            if scan.format != 'JPEG':
                raise ValueError(f'{original.name}: expected JPEG')
            scan = ImageOps.exif_transpose(scan).convert('RGB')
            scan.thumbnail((3600, 3600), Image.Resampling.LANCZOS)
            scan.save(image, quality=92, subsampling=0)
            width, height = scan.size
        rows.append(dict(
            source=SOURCE, stratum='E16', page_id=page_id, collection=page['newspaper_name'],
            item_url=f"https://drive.google.com/file/d/{mirror_ids[page['jpg_path']]}/view",
            reference_url=f'{REPOSITORY}/blob/{REVISION}/data/jsonl/articles.jsonl',
            dataset_url=RECORD, source_newspaper_id=number, source_page=int(page['page']),
            source_image_member=page['jpg_path'], source_image_sha256=corpus.sha256(original),
            source_articles=len(articles[number]), date=page['publishing_date'], era='1960–1965',
            language='Indonesian', script='Latn', kind='Newspaper articles', convention=CONVENTION,
            licence='HistoriKorpus v2: National Library of Indonesia (Perpusnas), Khastara scans, '
                    'Public Domain Mark 1.0. Afriyanti, Muhammad Azzam and Krisnadhi, references, CC BY 4.0.',
            licence_permits_images=True, publish_image=False, over_cap=False,
            contamination='Public historical newspaper corpus. See the E16 freeze audit for CHURRO-DS coverage.',
            image_sha256=corpus.sha256(image), truth_sha256=corpus.sha256(truth),
            truth_chars=len(text.strip()), width=width, height=height,
        ))
    corpus.write_jsonl(output / 'source-pairs.jsonl', rows)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    stage(**vars(parser.parse_args()))
