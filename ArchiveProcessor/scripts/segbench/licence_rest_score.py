"""Score W46.licence-freed-rest from private detector boxes and cached Vision reads.

Pass the directory containing the extracted Colab JPEGs, keyed by page ID,
and a PP-DocLayoutV3 region cache for the same pages. Only metrics and source
metadata are written. Raw page images, transcriptions and detections stay in the cache.
"""
from __future__ import annotations

import argparse
from hashlib import file_digest
import json
from pathlib import Path
from statistics import fmean, median

import layout_order as O
import layout_photo as L
import ocr_panel as P
import ocr_panel_score as S

GROUPS = ('L9', 'the 96', 'agreement-only', 'handwritten', 'clippings', 'tables')
LAYOUT_ARMS = ('layoutlmv3', 'pp')
NEWS_ARMS = (*LAYOUT_ARMS, 'pp_with_layoutlmv3_fill', 'whole_vision')


def read_json(path):
    return json.loads(path.read_text())


def digest(path):
    with path.open('rb') as stream:
        return file_digest(stream, 'sha256').hexdigest()


def contrast(rows, metric, arm, base):
    return S.paired([row[arm][metric] for row in rows], [row[base][metric] for row in rows])


def assigned_lines(boxes, regions):
    picked = {}
    for arm in LAYOUT_ARMS:
        owned = O.assign(boxes, [r['box'] for r in L.C.keep_regions(regions[arm])])
        picked[arm] = {i for i, owner in enumerate(owned) if owner is not None}
    return picked


def news_lines(page, regions):
    """Same whole-page Vision lines for all arms, including the PP outside-region fill."""
    saved = read_json(O.WORK / 'vision' / f'{page}.json')
    truth = (O.NEWSBENCH_TXT / f"{page.split('__', 1)[1]}.txt").read_text()
    lines = saved['lines']
    refs = O.words(truth)
    picked = assigned_lines([line['box'] for line in lines], regions)
    picked['pp_with_layoutlmv3_fill'] = picked['pp'] | picked['layoutlmv3']
    picked['whole_vision'] = set(range(len(lines)))
    return {
        arm: {'lines': len(indices), 'word_f1': O.bow_f1(
            refs, O.words(' '.join(lines[i]['text'] for i in sorted(indices))))}
        for arm, indices in picked.items()
    }


def owner_lines(page, regions):
    saved = read_json(L.CACHE / 'enh-dewarp/lines-27.2/raw' / f'{page}.json')
    truth = (P.TRUTH / 'truth' / f'{page}.txt').read_text()
    lines = saved['lines']
    boxes = []
    for line in lines:
        xs, ys = zip(*line['quad'])
        boxes.append([min(xs), min(ys), max(xs), max(ys)])
    return {arm: {'lines': len(indices), 'word_f1': S.score(
        truth, '\n'.join(lines[i]['text'] for i in sorted(indices)))['word_f1']}
        for arm, indices in assigned_lines(boxes, regions).items()}


def line_summary(rows, arms):
    return {arm: {
        'word_f1': fmean(r[arm]['word_f1'] for r in rows),
        'lines': sum(r[arm]['lines'] for r in rows),
        'vs_pp': contrast(rows, 'word_f1', arm, 'pp')
    } for arm in arms}


def measure_page(image, regions):
    boxes = [r['box'] for r in L.C.keep_regions(regions)]
    largest = max(((x1 - x0) * (y1 - y0) for x0, y0, x1, y1 in boxes), default=0)
    return {**L.page_measures(str(image), regions), 'largest_region_area': largest}


def layout_summary(members, arm):
    values = [r[arm] for r in members]
    areas = [v['largest_region_area'] for v in values]
    return {**L.summarise(values), 'largest_area_median': median(areas),
            'largest_area_over_half': sum(area > 0.5 for area in areas)}


def score_layout(manifest, layout_file, pp_file, images):
    pages = read_json(manifest)['layout_pages']
    lmv3 = read_json(layout_file)
    incumbent = read_json(pp_file)
    expected = {p['id'] for p in pages}
    cohorts = {name: sum(name in p['groups'] for p in pages) for name in GROUPS[:3]}
    if (len(pages) != 114 or len(expected) != 114 or expected != lmv3['pages'].keys()
            or not expected <= incumbent['pages'].keys()
            or cohorts != {'L9': 15, 'the 96': 96, 'agreement-only': 3}):
        raise ValueError('Expected matched detector output on 15 L9, 96 owner and 3 agreement-only pages')

    rows, news, owner = [], [], []
    for p in pages:
        key = p['id']
        pp = incumbent['pages'][key]
        if (p['width'], p['height']) != (pp['w'], pp['h']):
            raise ValueError(f'PP-DocLayoutV3 dimensions differ from the manifest on {key}')
        regions = {'layoutlmv3': lmv3['pages'][key], 'pp': pp['regions']}
        path = images / f'{key}.jpg'
        rows.append({'id': key, 'groups': p['groups'], **{
            arm: measure_page(path, regs) for arm, regs in regions.items()}})
        if 'L9' in p['groups']:
            news.append({'id': key, **news_lines(key, regions)})
        elif 'the 96' in p['groups']:
            owner.append({'id': key, **owner_lines(key, regions)})

    groups = {'all': rows, **{g: [r for r in rows if g in r['groups']] for g in GROUPS}}
    return {
        'model': lmv3['repo'],
        'threshold': lmv3['score_thresh'],
        'sha256': {'manifest': digest(manifest), 'layoutlmv3': digest(layout_file), 'pp': digest(pp_file)},
        'coverage': {group: {
            **{arm: layout_summary(members, arm) for arm in LAYOUT_ARMS},
            'delta': contrast(members, 'ink_read', 'layoutlmv3', 'pp')
        } for group, members in groups.items()},
        'l9_vision': line_summary(news, NEWS_ARMS),
        'owner_vision': line_summary(owner, LAYOUT_ARMS),
        'page_scores': rows,
        'l9_vision_pages': news,
        'owner_vision_pages': owner,
    }


def main():
    cache = L.CACHE / 'licence-freed-rest'
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--images', type=Path, required=True, help='extracted Colab JPEGs keyed by page ID')
    parser.add_argument('--image-pack', type=Path, help='Colab tar archive used to extract the JPEGs, for provenance')
    parser.add_argument('--pp', type=Path, required=True, help='layout_photo.py PP region cache')
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    result = {'layout': score_layout(cache / 'manifest.json', cache / 'results/layoutlmv3-publaynet-114.json',
                                     args.pp, args.images)}
    if args.image_pack:
        result['layout']['sha256']['image_pack'] = digest(args.image_pack)
    args.out.write_text(json.dumps(result, ensure_ascii=False, indent=1) + '\n')


if __name__ == '__main__':
    main()
