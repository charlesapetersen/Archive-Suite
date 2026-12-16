#!/usr/bin/env python3
"""Run the pinned Indra CPU routes on the frozen image-only OCR and rotation inputs.

Use indra-ocr==1.3.1 and ocr-panel-requirements.txt. Download its pinned weights
first, then run with HF_HUB_OFFLINE=1 under ops/autonomous/heavy-run.py.
Results contain only metrics. Send stdout to a private scratch file.
"""
import argparse
from collections import Counter
import hashlib
from importlib.metadata import version
import json
from pathlib import Path
from statistics import median
from time import perf_counter

import cv2
import indra_ocr
import numpy as np

import ocr_panel_score as scorer


def read_image(path, digest):
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f'frozen image digest differs: {path.name}')
    image = cv2.imdecode(np.frombuffer(data, dtype=np.uint8), cv2.IMREAD_GRAYSCALE)
    if image is None:
        raise ValueError(f'image decode failed: {path.name}')
    return image


def manifest(path):
    return [json.loads(line) for line in path.read_text().splitlines() if line]


def score_panel(ocr, panel, truth, limit, sample):
    rows = manifest(panel)
    ids = {row['id'] for row in rows}
    if len(rows) != 99 or len(ids) != 99 or not scorer.P.AGREEMENT <= ids:
        raise ValueError('expected the complete frozen truth99 manifest')
    usable = {row['id']: row for row in rows if row['id'] not in scorer.P.AGREEMENT}
    sample_ids = sample.read_text().split() if sample else list(usable)
    if not sample_ids or len(sample_ids) != len(set(sample_ids)) or not set(sample_ids) <= usable.keys():
        raise ValueError('sample must contain distinct adjudicated panel IDs')
    results = []
    for pid in sample_ids[:limit]:
        row = usable[pid]
        image = read_image(panel.parent / 'images' / Path(row['image']).name, row['sha256'])
        start = perf_counter()
        try:
            page = ocr(image)
            text = page.text.strip()
            status = 'error' if page.source == 'error' else 'ok' if text else 'blank'
        except Exception as exc:
            status = f'error:{type(exc).__name__}'
        seconds = perf_counter() - start
        reference = (truth / (row['id'] + '.txt')).read_text()
        scores = scorer.score(reference, text if status == 'ok' else '')
        results.append({'seconds': seconds, 'status': status, 'ok': status == 'ok', **scores})
    return {
        'pages': len(results),
        'outcomes': dict(Counter(row['status'] for row in results)),
        'score': scorer.aggregate(results),
        'seconds_total': sum(row['seconds'] for row in results),
        'seconds_median': median(row['seconds'] for row in results),
    }


def score_rotation(ocr, entries, limit):
    groups = {}
    for row in manifest(entries)[:limit]:
        stored = row.get('stored_correction_clockwise', 0)
        if stored not in (0, 90, 180, 270):
            raise ValueError('expected a stored clockwise correction in quarter turns')
        image = read_image(Path(row['path']), row['sha256'])
        turns = groups.setdefault(row['stratum'], [])
        for k in range(4):
            rotated = np.ascontiguousarray(np.rot90(image, -k))
            thumbnail = indra_ocr.pipeline.preview(rotated)
            start = perf_counter()
            probs = ocr.orientation_probs(thumbnail)
            seconds = perf_counter() - start
            if probs is None:
                raise ValueError('orientation model missing')
            guessed = int(np.argmax(probs))
            # Indra applies the predicted class as a clockwise correction.

            gold = (stored // 90 - k) % 4
            turns.append((gold, guessed, float(probs[guessed]), seconds))
    return {group: {
        'turns': len(turns),
            # Indra applies the predicted class as a clockwise correction.

        'argmax_correct': sum(gold == guess for gold, guess, _, _ in turns),
            # Indra applies the predicted class as a clockwise correction.

        'upright_wrong_turns': sum(gold == 0 and guess not in (0, 4) and p > ocr.orient_min
                                   for gold, guess, p, _ in turns),
            # Indra applies the predicted class as a clockwise correction.

        'high_confidence_correct': sum(gold == guess and p > ocr.orient_min for gold, guess, p, _ in turns),
        'high_confidence_wrong': sum(gold != guess and p > ocr.orient_min for gold, guess, p, _ in turns),
        'median_ms': 1000 * median(seconds for _, _, _, seconds in turns),
    } for group, turns in groups.items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('panel', type=Path)
    parser.add_argument('truth', type=Path)
    parser.add_argument('rotation', type=Path)
    parser.add_argument('--variant', choices=('tiny', 'default'), required=True)
    parser.add_argument('--pilot', action='store_true')
    parser.add_argument('--sample', type=Path, help='optional file of adjudicated page IDs')
    parser.add_argument('--rotation-only', action='store_true')
    args = parser.parse_args()
    cv2.setNumThreads(1)
    model_dir = indra_ocr.model_dir(variant=args.variant, math=args.variant == 'default')
    start = perf_counter()
    ocr = indra_ocr.load(path=model_dir, variant=args.variant, mode='ocr', threads=4,
                         providers=['CPUExecutionProvider'], rot_gate=False).ocr
    load_s = perf_counter() - start
    limit = 3 if args.pilot else None
    print(json.dumps({
        'variant': args.variant, 'revision': model_dir.name, 'package': version('indra-ocr'),
        'onnxruntime': version('onnxruntime'), 'load_s': load_s,
        'panel': None if args.rotation_only else score_panel(ocr, args.panel, args.truth, limit, args.sample),
        'rotation': score_rotation(ocr, args.rotation, limit),
    }, indent=2))


if __name__ == '__main__':
    main()
