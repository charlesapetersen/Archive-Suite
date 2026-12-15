"""Reconstruct E13 from its pinned Honkoku references and UTokyo IIIF scans."""
import argparse
import csv
import io
import json
from pathlib import Path
import re
import unicodedata
from zipfile import ZipFile

from PIL import Image

import common as corpus


REVISION = '1784a45287e53f57bd8f5b38d7519f7d87cc95f1'
BOOK = '015174438b5e1069f5f5afa600f2a30e'
ZIP_DIR = f'honkoku-data-{REVISION}/v3/honkokuv1/{BOOK}/'
TITLE = '従往古地震御届書記誌之一 (Chronicle of Earthquake Reports, vol. 1)'
SOURCE = 'utokyo-earthquake-l000455'
LICENCE = (
    'Earthquake Research Institute Library, The University of Tokyo, L000455 '
    '(UTokyo reuse terms equivalent to CC BY 4.0; full frame resized by IIIF). '
    'Minna de Honkoku contributors, pinned transcription (CC BY-SA 4.0).'
)
CONVENTION = (
    'Read both sides of each scanned opening in the source transcription order. '
    'Keep the transcribed body spelling, punctuation, and repetition marks. '
    'Flatten split-column notes and omit ruby readings and transcription markup.'
)
EDITION_TAG = re.compile(r'《(割書|ルビ)：([^《》]+)》')
OLD_RUBY = re.compile(r'（[ぁ-ゖァ-ヺゝゞヽヾ〳〴〵]+）')


def reference(raw):
    text = unicodedata.normalize('NFC', raw.decode('utf-8'))
    # Scan 33 lacks the closing tag after the count of homes destroyed by fire.
    text = text.replace('《割書：内拾軒｜焼　失一即死', '《割書：内拾軒｜焼　失》一即死')
    text = EDITION_TAG.sub(
        lambda m: m[2].split('｜', 1)[0] if m[1] == 'ルビ' else m[2].replace('｜', ' '), text
    )
    text = OLD_RUBY.sub('', text)
    text = text.replace('【村毎】', '村毎')
    if any(mark in text for mark in '《》〖〗【】'):
        raise ValueError('Unexpected transcription markup')
    lines = [' '.join(line.split()) for line in text.splitlines()]
    return '\n'.join(line for line in lines if line) + '\n'


def stage(manifest, archive, scans, output):
    if corpus.sha256(archive) != 'e01c57d1a3470e56bc87c83ad42028a34f240237ddc821ee049de2cafa9cd70e':
        raise ValueError('Expected the pinned Honkoku archive')
    materials = json.loads(manifest.read_text(encoding='utf-8'))
    canvases = materials['sequences'][0]['canvases']
    if materials['label'] != '従往古地震御届書記誌之一' or len(canvases) != 65:
        raise ValueError('Expected the 65-image UTokyo L000455 manifest')
    output.mkdir(parents=True, exist_ok=True)
    draw = []
    with ZipFile(archive) as source:
        rows = csv.DictReader(io.StringIO(source.read(ZIP_DIR + 'info.tsv').decode('utf-8')), delimiter='\t')
        pairs = {row['filename']: row for row in rows}
        for number in range(3, 43):
            filename = f'{number:03}.txt'
            paired = pairs[filename]
            media = canvases[number - 1]['images'][0]['resource']
            service = media['service']['@id']
            if (paired['status'] != 'completed' or paired['image'] != f'{service}/full/full/0/default.jpg'
                    or not service.endswith(f'/erilibsc%2FL000455%2FL000455_{number:02}.tif')):
                raise ValueError(f'Scan {number}: source pairing or completion status differs')
            image = scans / f'{number:03}.jpg'
            with Image.open(image) as decoded:
                expected_height = round(3000 * media['height'] / media['width'])
                if decoded.format != 'JPEG' or decoded.width != 3000 or abs(decoded.height - expected_height) > 1:
                    raise ValueError(f'Scan {number}: unexpected JPEG frame size')
                decoded.verify()
            text = reference(source.read(ZIP_DIR + filename))
            if len(''.join(text.split())) < 150:
                raise ValueError(f'Scan {number}: short reference')
            truth = output / filename
            truth.write_text(text, encoding='utf-8')
            draw.append(dict(
                stratum='E13', source=SOURCE, collection=TITLE, page_id=f'l000455-{number:03}',
                item_url=f'https://github.com/yuta1984/honkoku-data/blob/{REVISION}/v3/honkokuv1/{BOOK}/{filename}',
                licence=LICENCE, convention=CONVENTION,
                contamination='Public manuscript and references. See the E13 freeze record for CHURRO-DS coverage.',
                publish_image=True, script='Jpan', language='Japanese', era='1855 or later (late Edo)',
                kind='Handwritten earthquake reports', over_cap=False, image=str(image), truth=str(truth),
            ))
    corpus.write_jsonl(output / 'draw.jsonl', draw)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('manifest', 'archive', 'scans', 'output'):
        parser.add_argument(name, type=Path)
    stage(**vars(parser.parse_args()))
