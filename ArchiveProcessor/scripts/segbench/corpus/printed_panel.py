#!/usr/bin/env python3
"""Check the frozen print pilot, stage matched JPEGs, or score local replies."""
from __future__ import annotations

import argparse
import collections
import io
import json
from pathlib import Path

from PIL import Image

import common as C
import routes as R
import ocr_panel_score as S
from ocr_scorers import reading_order_edit, truth_blocks

MANIFEST = R.RESULTS / 'printed-panel.jsonl'
STRATA = ('CY-print', 'L8', 'L9', 'N5', 'N6')


def verified(cyrillic):
    rows = C.read_jsonl(MANIFEST)
    if not rows or len({r['id'] for r in rows}) != len(rows):
        raise ValueError('Print manifest is empty or has duplicate IDs')
    kept = {r['key']: r for r in C.read_jsonl(R.INDEX)}
    for row in rows:
        if row['stratum'] == 'CY-print':
            image, truth = (cyrillic / row[field + '_file'] for field in ('image', 'truth'))
        else:
            entry = kept[row['source'] + ':' + row['page_id']]
            image, truth = (C.FROZEN / entry[field] for field in ('image', 'truth'))
        for field, path in [('image', image), ('truth', truth)]:
            if C.sha256(path) != row[field + '_sha256']:
                raise ValueError(f"{row['id']}: {field} checksum differs")
        ref = truth.read_bytes().decode('utf-8-sig')
        if not ref.strip():
            raise ValueError(f"{row['id']}: empty reference")
        yield row, image, ref


def jpeg(image):
    # Same whole-page preparation as corpus/routes.py. No upscaling.
    with Image.open(image) as source:
        rgb = source.convert('RGB')
    rgb.thumbnail((R.P.SIDE, R.P.SIDE), Image.Resampling.LANCZOS)
    with io.BytesIO() as out:
        rgb.save(out, 'JPEG', quality=90)
        return out.getvalue()


def prepare(rows, run):
    images = run / 'images'
    images.mkdir(parents=True)
    jobs = []
    for row, original, _ in rows:
        image = images / (row['id'] + '.jpg')
        data = jpeg(original)
        if R.P.digest(data) != row['jpeg_sha256']:
            raise ValueError(f"{row['id']}: prepared JPEG checksum differs")
        image.write_bytes(data)
        jobs.append(f"{image.resolve()}\t{run.resolve() / 'vision' / (row['id'] + '.txt')}\n")
    (run / 'vision-jobs.tsv').write_text(''.join(jobs), encoding='utf-8')


def page_score(row, ref, text):
    # S0 keeps Cyrillic spelling distinct. The 895 retain their published stratum conventions.
    stratum = 'S0' if row['stratum'] == 'CY-print' else row['stratum']
    order = reading_order_edit(ref, text) if text.strip() else None
    return {**S.score(ref, text, stratum), 'ok': bool(text.strip()),
            'order': order or {'blocks': len(truth_blocks(ref)), 'matched': 0, 'edit': None}}


def check_ids(rows, readings):
    expected = {row['id'] for row, _, _ in rows}
    if expected != readings.keys():
        raise ValueError(f"Reply IDs differ from manifest: {sorted(expected ^ readings.keys())}")


def summarize(rows, readings, baseline=None):
    check_ids(rows, readings)
    if baseline is not None:
        check_ids(rows, baseline)
    groups = collections.defaultdict(list)
    paired_baseline = collections.defaultdict(list)
    for row, _, ref in rows:
        stratum, page_id = row['stratum'], row['id']
        groups[stratum].append(page_score(row, ref, readings[page_id]))
        if baseline is not None:
            paired_baseline[stratum].append(page_score(row, ref, baseline[page_id])['nes'])
    result = {}
    for stratum, pages in sorted(groups.items()):
        order = [p['order'] for p in pages]
        edits = [o['edit'] for o in order if o['edit'] is not None]
        result[stratum] = {
            **S.aggregate(pages),
            'order_scored_pages': len(edits),
            'order_matched_blocks': sum(p['matched'] for p in order),
            'order_reference_blocks': sum(p['blocks'] for p in order),
            'order_mean_edit': sum(edits) / len(edits) if edits else None,
        }
        if baseline is not None:
            result[stratum]['paired_nes_vs_baseline'] = S.paired(
                [p['nes'] for p in pages], paired_baseline[stratum])
    return result


def dry_run(rows):
    reference = {r['id']: ref for r, _, ref in rows}
    exact = summarize(rows, reference, reference)
    blank = summarize(rows, dict.fromkeys(reference, ''))
    if not all(r['nes'] == 1 and r['failed'] == r['miss'] == 0 for r in exact.values()):
        raise ValueError('Exact-copy control failed')
    if not all(r['paired_nes_vs_baseline']['delta'] == 0 for r in exact.values()):
        raise ValueError('Identical-arm pairing failed')
    if not all(r['nes'] == 0 and r['failed'] == r['miss'] == 1 and not r['order_scored_pages']
               for r in blank.values()):
        raise ValueError('Blank-reply control failed')
    print(f"{len(rows)} verified image/reference pairs. Exact and blank controls passed.")


def load_replies(folder, ids=None):
    return {p.stem: p.read_text(encoding='utf-8') for p in folder.glob('*.txt')
            if ids is None or p.stem in ids}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cyrillic', type=Path, required=True, help='downloaded pages-img-plaintext directory')
    actions = parser.add_subparsers(dest='action', required=True)
    actions.add_parser('dry-run')
    actions.add_parser('prepare').add_argument('run', type=Path)
    score = actions.add_parser('score')
    score.add_argument('replies', type=Path, help='directory containing one .txt per ID')
    score.add_argument('--baseline', type=Path, help='optional matched directory for paired NES')
    score.add_argument('--stratum', choices=STRATA, help='score a reader scoped to a single stratum')
    args = parser.parse_args()
    rows = list(verified(args.cyrillic))
    if args.action == 'dry-run':
        dry_run(rows)
    elif args.action == 'prepare':
        prepare(rows, args.run)
    else:
        baseline_ids = None
        if args.stratum:
            rows = [item for item in rows if item[0]['stratum'] == args.stratum]
            baseline_ids = {row['id'] for row, _, _ in rows}
        baseline = load_replies(args.baseline, baseline_ids) if args.baseline else None
        print(json.dumps(summarize(rows, load_replies(args.replies), baseline), indent=2))


if __name__ == '__main__':
    main()
