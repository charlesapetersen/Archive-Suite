#!/usr/bin/env python3
"""Replay E2 Printed Ephemera scan and reference pairs from the extension manifest."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET


SOURCE = 'loc-printed-ephemera'
CONVENTION = (
    'Printed text in source order, including headings, lists, table cells, printed signatures and imprints. '
    'Long s is transcribed as s. Later handwriting, library markings and scan targets are omitted.'
)
BLOCKS = {'caption', 'cell', 'div', 'head', 'hsep', 'item', 'list', 'p', 'table'}
OMIT = {'note', 'handwritten', 'stamped'}


def reference(xml, source_id):
    root = ET.fromstring(xml)
    identity = root.findtext('teiheader/filedesc/titlestmt/amid')
    if identity not in {f'rbpe-{source_id}', f'rbpe01-{source_id}'}:
        raise ValueError(f'Unexpected Library of Congress identity for {source_id}.')
    text = root.find('text')
    if [page.get('entity') for page in text.findall('pageinfo/controlpgno')] != ['p001dr']:
        raise ValueError(f'{source_id} is not a single image with a matching reference.')
    body = text.find('body')
    if any(node.tag in {'omit', 'gap'} for node in body.iter()):
        raise ValueError(f'{source_id} contains omitted content.')

    def printed(node):
        if node.tag in OMIT or (node.tag == 'add' and node.get('place') == 'margin'):
            return ''
        if node.tag == 'lb':
            return '\n'
        content = (node.text or '') + ''.join(printed(child) + (child.tail or '') for child in node)
        return f' {content} ' if node.tag in BLOCKS else content

    content = re.sub(r'(?<=\w)-[ \t]*\n[ \t]*(?=\w)', '', printed(body))
    content = ' '.join(content.replace('ſ', 's').split())
    if source_id == '1490150a':
        # The fold obscures part of the h in the playbill's final printed line.
        content = content.replace('at t?e Theatre', 'at the Theatre')
    if len(content) < 400:
        raise ValueError(f'{source_id} has insufficient printed coverage.')
    return (content + '\n').encode()


def replay(manifest, stage):
    rows = [json.loads(line) for line in manifest.read_text().splitlines() if line.strip()]
    rows = [row for row in rows if row['stratum'] == 'E2' and row['source'] == SOURCE]
    if len(rows) != 40 or len({row['page_id'] for row in rows}) != 40:
        raise ValueError('Expected 40 distinct Printed Ephemera E2 pages.')
    sources, pages = stage / 'original', stage / 'pages'
    sources.mkdir(parents=True, exist_ok=True)
    pages.mkdir(parents=True, exist_ok=True)
    for row in rows:
        key = row['source_id']
        if not re.fullmatch(r'[0-9a-z]{8}', key) or row['page_id'] != f'rbpe-{key}-001':
            raise ValueError(f'Invalid Printed Ephemera page identity for {key}.')
        stem = pages / f'{SOURCE}__{row["page_id"]}'
        for suffix, url_field, hash_field in (
            ('jpg', 'source_image_url', 'image_sha256'),
            ('xml', 'reference_url', 'reference_xml_sha256'),
        ):
            path = sources / f'{key}.{suffix}'
            if not path.exists():
                pending = path.with_suffix('.part')
                subprocess.run(['curl', '-fsSL', '--retry', '2', '--max-time', '60',
                                row[url_field], '-o', str(pending)], check=True)
                pending.replace(path)
            raw = path.read_bytes()
            if sha256(raw).hexdigest() != row[hash_field]:
                raise ValueError(f'Source checksum differs for {path}.')
            if suffix == 'jpg':
                stem.with_suffix('.jpg').write_bytes(raw)
            else:
                truth = reference(raw, key)
                if sha256(truth).hexdigest() != row['truth_sha256']:
                    raise ValueError(f'Reference checksum differs for {key}.')
                stem.with_suffix('.txt').write_bytes(truth)


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('stage', type=Path)
    args = parser.parse_args()
    replay(args.manifest, args.stage)
