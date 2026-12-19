"""Restore the State Library of NSW's reviewed MLMSS 5677 Vol. 1 Aboriginal vocabulary leaves."""
import argparse
from hashlib import sha256
from pathlib import Path
import re
from urllib.request import Request, urlopen

from bs4 import BeautifulSoup, NavigableString

SOURCE = 'slnsw-mlmss5677-vol1'
WORK = ('https://fromthepage.com/statelibrarynsw/vocabulary-of-new-south-wales-aboriginal-dialects/'
        'box-01-volume-1-indigenous-australian-to-english-a-ch-ca-1908-note-from-ida-leeson-17-may-1933')
SCAN_INFO = re.compile(r'https://iiif\.sl\.nsw\.gov\.au/[^"]+/info\.json')
LINE_AFTER = {'p': '\n', 'br': '\n'}


def rendered_text(node):
    if isinstance(node, NavigableString):
        return re.sub(r'\s+', ' ', str(node))
    if node.name not in LINE_AFTER:
        raise ValueError(f'Unknown transcription markup: {node.name}')
    return ''.join(rendered_text(child) for child in node.children) + LINE_AFTER[node.name]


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
    body = ''.join(rendered_text(node) for node in preview.children)
    truth = '\n'.join(line.strip() for line in body.splitlines() if line.strip()) + '\n'
    lines = truth.splitlines()
    if not lines or not lines[0].isdigit() or int(lines[0]) != folio:
        raise ValueError(f'{asset}: wrong manuscript page number')
    if '[' in truth or ']' in truth or len(truth.strip()) < 200:
        raise ValueError(f'{asset}: unexpected editorial brackets or short transcription')
    image_url = image_sources[0].removesuffix('/info.json') + '/full/1600,/0/default.jpg'
    return image_url, truth.encode('utf-8'), sha256(str(preview).encode('utf-8')).hexdigest()


def fetch(url):
    req = Request(url, headers={'User-Agent': 'ArchiveSuite-BenchRestore/1.0'})
    with urlopen(req, timeout=30) as reply:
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
    draw = [row for row in rows if row['stratum'] == 'L41']
    if len(draw) != 40:
        parser.error('expected all 40 L41 manifest rows')
    restore(draw, args.target)


if __name__ == '__main__':
    main()
