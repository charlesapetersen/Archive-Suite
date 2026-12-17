"""Restore Native Bound Unbound's reviewed Trinidad 1688 pages (AGI Santo Domingo 179, R.1, N.34)."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
from urllib.request import Request, urlopen

SOURCE = 'nbu-agi-sd179-trinidad'
MANIFEST = 'https://fromthepage.com/iiif/32032757/manifest'
LIST = 'https://fromthepage.com/iiif/{}/list/transcription'
IMAGE = 'https://fromthepage.com/image-service/{}/full/full/0/default.jpg'
PROJECT = 'Native Bound Unbound Project'
HEADERS = {'User-Agent': 'Mozilla/5.0 (Macintosh) ArchiveSuite-bench/1.0'}
# Editorial position labels, including the publisher's two misspelt or mis-closed forms.
LABEL = re.compile(r'\{(?:left margin|let margin|center|rubic)[}\]]')
SUPPLIED = re.compile(r'\[\*[^\[\]{}<>]*\]')


def rendered_truth(chars, page):
    paragraphs = re.fullmatch(r'(?:<p>[^<]*(?:<br/>[^<]*)*</p>\s*)+', chars)
    if not paragraphs:
        raise ValueError(f'{page}: unknown transcription markup')
    body = chars.replace('<p>', '').replace('</p>', '\n').replace('<br/>', '')
    body = SUPPLIED.sub('', LABEL.sub('', body))
    if re.search(r'[{}\[\]<>^()]|ILL', body):
        raise ValueError(f'{page}: unhandled editorial mark')
    lines = (re.sub(r'\s+', ' ', line).strip() for line in body.splitlines())
    truth = '\n'.join(line for line in lines if line) + '\n'
    if len(truth) < 200:
        raise ValueError(f'{page}: published transcription too short')
    return truth.encode()


def published_page(annotation_list, canvas_id):
    """Return the transcription HTML, its review evidence and the rendered reference."""
    resources = annotation_list['resources']
    if len(resources) != 1 or not resources[0]['on'].startswith(f'https://fromthepage.com/iiif/32032757/canvas/{canvas_id}#'):
        raise ValueError(f'{canvas_id}: annotation does not point at its canvas')
    resource = resources[0]['resource']
    people = sorted({person['name'] for person in resource['annotatedBy']} - {PROJECT})
    if len(people) < 2:
        raise ValueError(f'{canvas_id}: fewer than two individual contributors')
    chars = resource['chars']
    return chars, people, rendered_truth(chars, canvas_id)


def fetch(url):
    with urlopen(Request(url, headers=HEADERS), timeout=60) as reply:
        return reply.read()


def restore(rows, target):
    target.mkdir(parents=True, exist_ok=True)
    for row in rows:
        canvas = row['transcript_id']
        chars, _, truth = published_page(json.loads(fetch(LIST.format(canvas))), canvas)
        if (sha256(chars.encode()).hexdigest() != row['transcript_html_sha256']
                or sha256(truth).hexdigest() != row['truth_sha256']):
            raise ValueError(f'{canvas}: published transcription differs from the pinned page')
        image = fetch(row['image_url'])
        if sha256(image).hexdigest() != row['image_sha256']:
            raise ValueError(f'{canvas}: image differs from the frozen scan')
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
    draw = [row for row in rows if row['stratum'] == 'L33']
    if len(draw) != 33:
        parser.error('expected all 33 L33 manifest rows')
    restore(draw, args.target)


if __name__ == '__main__':
    main()
