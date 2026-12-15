"""Restore the State Library of NSW's reviewed B 505 vocabulary leaves."""
import argparse
from hashlib import sha256
from pathlib import Path
import re
from urllib.request import urlopen

from bs4 import BeautifulSoup, NavigableString

SOURCE = 'slnsw-gunther-b505'
WORK = ('https://fromthepage.com/statelibrarynsw/rediscovering-indigenous-languages/'
        'b-505-lecture-on-the-aborigines-of-australia-and-papers-on-wirradhurrei-dialect-1837-1840')
SCAN_INFO = re.compile(r'https://iiif\.sl\.nsw\.gov\.au/[^"]+/info\.json')
PAGE_LABEL = re.compile(r'\[Page (\d+)\]', re.I)
LINE_AFTER = {'p': '\n', 'table': '\n', 'tr': '\n', 'th': '\t', 'td': '\t', 'br': '\n'}
INLINE = {'u', 'tbody', 'thead'}


def rendered_text(node):
    if isinstance(node, NavigableString):
        return re.sub(r'\s+', ' ', str(node))
    if node.name not in LINE_AFTER.keys() | INLINE:
        raise ValueError(f'Unknown transcription markup: {node.name}')
    return ''.join(rendered_text(child) for child in node.children) + LINE_AFTER.get(node.name, '')


def publisher_page(html, folio, asset):
    soup = BeautifulSoup(html, 'html.parser')
    previews = soup.select('.page-preview')
    statuses = soup.find_all(string=lambda s: s and s.strip() == 'Status: Complete')
    image_sources = SCAN_INFO.findall(html)
    if len(previews) != 1 or len(statuses) != 1 or len(image_sources) != 1:
        raise ValueError(f'{asset}: incomplete or ambiguous publisher page')
    if not soup.find(string=lambda s: s and s.strip() == asset):
        raise ValueError(f'{asset}: publisher asset ID missing')
    preview = previews[0]
    folio_element, *content = list(preview.find_all(recursive=False))
    label = PAGE_LABEL.fullmatch(folio_element.get_text(strip=True))
    if folio_element.name != 'p' or not label or int(label[1]) != folio or not preview.find('table'):
        raise ValueError(f'{asset}: wrong manuscript folio or table missing')
    body = ''.join(rendered_text(node) for node in content)
    truth = '\n'.join(line.strip() for line in body.splitlines() if line.strip()) + '\n'
    if not truth.strip():
        raise ValueError(f'{asset}: empty published transcription')
    image_url = image_sources[0].removesuffix('/info.json') + '/full/1600,/0/default.jpg'
    return image_url, truth.encode(), sha256(str(preview).encode()).hexdigest()


def fetch(url):
    with urlopen(url, timeout=30) as reply:
        return reply.read()


def restore(rows, target):
    target.mkdir(parents=True, exist_ok=True)
    for row in rows:
        asset = row['scan_id']
        html = fetch(f"{WORK}/display/{row['transcript_id']}").decode('utf-8')
        image_url, truth, source_digest = publisher_page(html, row['folio'], asset)
        if (image_url != row['image_url'] or source_digest != row['transcript_html_sha256']
                or sha256(truth).hexdigest() != row['truth_sha256']):
            raise ValueError(f'{asset}: published page differs from the pinned transcription or scan')
        image = fetch(image_url)
        if sha256(image).hexdigest() != row['image_sha256']:
            raise ValueError(f'{asset}: image differs from the frozen scan')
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
    draw = [row for row in rows if row['stratum'] == 'L34']
    if len(draw) != 40:
        parser.error('expected all 40 L34 manifest rows')
    restore(draw, args.target)


if __name__ == '__main__':
    main()
