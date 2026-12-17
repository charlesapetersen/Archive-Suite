"""Restore Yale Beinecke Kilpatrick Cherokee manuscripts from DAILP (Cherokees Writing the Keetoowah Way)."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import unicodedata
from urllib.request import Request, urlopen

SOURCE = 'dailp-yale-kilpatrick-cherokee'
GRAPHQL_URL = 'https://wop7v65o49.execute-api.us-east-1.amazonaws.com/prod/graphql'
HEADERS = {'User-Agent': 'Mozilla/5.0 (Macintosh) ArchiveSuite-bench/1.0'}
EDITORIAL_MARK = re.compile(r'\(\?\)|[\[\]{}<>]')

PAGE_QUERY = """
query($slug: String!) {
  document(slug: $slug) {
    slug
    title
    date { year month day }
    translatedPages {
      pageNumber
      image { url }
      paragraphs {
        index
        source {
          __typename
          ... on AnnotatedForm {
            source
            lineBreak
          }
        }
      }
    }
  }
}
"""


def fetch_document(slug):
    payload = json.dumps({'query': PAGE_QUERY, 'variables': {'slug': slug}}).encode('utf-8')
    req = Request(
        GRAPHQL_URL,
        data=payload,
        headers={**HEADERS, 'Content-Type': 'application/json'},
    )
    with urlopen(req, timeout=60) as reply:
        data = json.loads(reply.read().decode('utf-8'))
    if data.get('errors') or not (data.get('data') or {}).get('document'):
        raise ValueError(f'{slug}: GraphQL query failed: {data.get("errors")}')
    return data['data']['document']


def rendered_truth(page_obj, page_id):
    lines = []
    cur = []
    for para in page_obj.get('paragraphs') or []:
        for seg in para.get('source') or []:
            if seg.get('__typename') == 'LineBreak':
                if cur:
                    lines.append(' '.join(cur))
                    cur = []
            else:
                word = (seg.get('source') or '').strip()
                if word:
                    cur.append(word)
                if seg.get('lineBreak'):
                    if cur:
                        lines.append(' '.join(cur))
                        cur = []
        if cur:
            lines.append(' '.join(cur))
            cur = []
    body = '\n'.join(re.sub(r'\s+', ' ', line).strip() for line in lines if line.strip())
    body = unicodedata.normalize('NFC', body)
    if EDITORIAL_MARK.search(body):
        raise ValueError(f'{page_id}: unhandled editorial mark')
    cher = sum(1 for ch in body if '\u13a0' <= ch <= '\u13ff' or '\uab70' <= ch <= '\uabbf')
    if cher < 150:
        raise ValueError(f'{page_id}: fewer than 150 Cherokee syllabary characters ({cher})')
    return (body + '\n').encode('utf-8')


def fetch_bytes(url):
    with urlopen(Request(url, headers=HEADERS), timeout=60) as reply:
        return reply.read()


def restore(rows, target):
    target.mkdir(parents=True, exist_ok=True)
    docs = {}
    for row in rows:
        slug = row['dailp_slug']
        if slug not in docs:
            docs[slug] = fetch_document(slug)
        doc = docs[slug]
        page_num = str(row['source_page'])
        matches = [p for p in (doc.get('translatedPages') or []) if str(p.get('pageNumber')) == page_num]
        if len(matches) != 1:
            raise ValueError(f"{row['page_id']}: expected 1 page matching {page_num}, found {len(matches)}")
        page_obj = matches[0]
        truth = rendered_truth(page_obj, row['page_id'])
        if sha256(truth).hexdigest() != row['truth_sha256']:
            raise ValueError(f"{row['page_id']}: published transcription differs from pinned hash")
        image = fetch_bytes(row['image_url'])
        if sha256(image).hexdigest() != row['image_sha256']:
            raise ValueError(f"{row['page_id']}: image differs from frozen scan")
        stem = f"{SOURCE}__{row['page_id']}"
        (target / f'{stem}.jpg').write_bytes(image)
        (target / f'{stem}.txt').write_bytes(truth)


def main():
    import common
    import extension_manifest as extension

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('target', type=Path)
    args = parser.parse_args()
    rows = extension.read(args.manifest, common.read_jsonl(args.manifest.with_name('manifest.jsonl')))
    draw = [row for row in rows if row['stratum'] == 'N42']
    if len(draw) != 40:
        parser.error(f'expected all 40 N42 manifest rows, found {len(draw)}')
    restore(draw, args.target)


if __name__ == '__main__':
    main()
