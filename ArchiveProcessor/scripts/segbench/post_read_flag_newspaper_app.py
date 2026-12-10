#!/usr/bin/env python3
"""W49.proc-read-flag-newspaper-app: the newspaper region cut (0.45) on the app's own masked plan images.

  bash ArchiveProcessor/scripts/segbench/layout_partition_plans.sh          # the 15 L9 plans, as the app cuts them
  python3 ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/post_read_flag_newspaper_app.py vision
  uv run --offline --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy --with python-Levenshtein \
      python ArchiveProcessor/scripts/segbench/post_read_flag_newspaper_app.py report

W49.proc-read-flag-newspaper fitted the cut with Vision reading unmasked PP-DocLayoutV3 crops. The app compares a
region reading with Vision reading the images its plan handed the reader: masked regions, then the crops of text
outside them (NewspaperPagePlan), joined in that order (ReadQualityDisagreement.regionVisionText). This reads the
current plans' images with Apple Vision (segbench-dewarp lines, the app's VisionClient settings, under vision_guard)
and scores the cached PaddleOCR-VL 1.6 partition reads (W46.layout-partition-score/-fix) against them, as the app
would. A cached read set is used for a page only where its requests match the plan's images name for name and size
for size; a page with neither set matching is reported and left out. Poor is under 70 strict NES against the truth,
a false alarm a flag on a reading at 70 or above, as in post-read-flag-newspaper.md.

Time: each plan's images are also read once more unguarded in one segbench-dewarp process, timed, less the time of a
one-image process (startup), to estimate what Vision adds to a page in the app. No reader, network or money.
Writes score-only files: segbench-results/post-read-flag-newspaper-app.{md,json}.
"""
from __future__ import annotations

import argparse
import json
import statistics as st
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / 'corpus')]
import post_read_flag as F             # noqa: E402
import post_read_flag_newspaper as N   # noqa: E402

WORK = N.CACHE / 'layout-partition-score'
PLANS = WORK / 'plans'
OUT = N.CACHE / 'read-flag-newspaper-app'
ARMS = ('partition-shipped', 'partition')
CUT = 0.45
OUT_MD = N.RESULTS / 'post-read-flag-newspaper-app.md'
OUT_JSON = N.RESULTS / 'post-read-flag-newspaper-app.json'


def plans():
    out = {}
    for d in sorted(p for p in PLANS.iterdir() if (p / 'plan.json').exists()):
        out[d.name] = json.loads((d / 'plan.json').read_text())
    return out


def lines_path(page, i):
    return OUT / 'lines' / page / f'{i:03d}.json'


def matching_arm(page, plan):
    """The cached read set whose requests are exactly this plan's images (name and pixel size), or None."""
    from PIL import Image
    want = [(name, list(Image.open(PLANS / page / name).size)) for name in plan['images']]
    for arm in ARMS:
        d = N.PARTITION / arm / page
        recs = sorted((json.loads(f.read_text()) for f in d.glob('*.json')), key=lambda r: r['index'])
        if [(r['source'], r['size']) for r in recs] == want:
            return arm, recs
    return None, None


def vision():
    import vision_guard
    ps = plans()
    rows = [(PLANS / p / name, lines_path(p, i)) for p, plan in ps.items() for i, name in enumerate(plan['images'])]
    todo = [r for r in rows if not r[1].exists()]
    print(f'{len(ps)} plans, {len(rows)} images, {len(todo)} for Vision', flush=True)
    for _, out in todo:
        out.parent.mkdir(parents=True, exist_ok=True)
    for k in range(0, len(todo), N.BATCH):
        jobs = OUT / 'lines-jobs.tsv'
        jobs.write_text(''.join(f'{a}\t{b}\n' for a, b in todo[k:k + N.BATCH]))
        vision_guard.run(N.BIN, jobs, 'lines')
    timing = OUT / 'timing.json'
    if timing.exists():
        return
    scratch = OUT / 'timing-scratch'

    def timed(images):
        scratch.mkdir(parents=True, exist_ok=True)
        for f in scratch.glob('*.json'):   # segbench-dewarp skips an output that exists
            f.unlink()
        jobs = scratch / 'jobs.tsv'
        jobs.write_text(''.join(f'{img}\t{scratch / f"{i:03d}.json"}\n' for i, img in enumerate(images)))
        t0 = time.monotonic()
        subprocess.run([str(N.BIN), 'lines', str(jobs)], check=True, capture_output=True)
        took = time.monotonic() - t0
        assert len(list(scratch.glob('*.json'))) == len(images), 'Vision did not read every image'
        return took

    first = next(iter(ps))
    startup = st.median(timed([PLANS / first / ps[first]['images'][0]]) for _ in range(3))
    per_page = {p: max(0., timed([PLANS / p / n for n in plan['images']]) - startup) for p, plan in ps.items()}
    timing.write_text(json.dumps({'startup_seconds': startup, 'pages': per_page,
                                  'images': {p: len(plan['images']) for p, plan in ps.items()}}, indent=1))
    for f in scratch.glob('*'):
        f.unlink()
    scratch.rmdir()


def report():
    import ocr_panel_score as S
    ps = plans()
    rows, skipped = [], []
    for p, plan in ps.items():
        arm, recs = matching_arm(p, plan)
        if arm is None:
            skipped.append(p)
            continue
        text = N.stitch(r['text'] for r in recs)
        if any(r.get('error') for r in recs) or not text.strip():
            skipped.append(p)
            continue
        vtexts = ['\n'.join(l['text'] for l in N.vision_lines(lines_path(p, i))) for i in range(len(plan['images']))]
        vision_text = N.stitch(vtexts)
        truth = (N.FROZEN / 'L9' / f'{p}.txt').read_text()
        nes = S.score(truth, text, 'L9')['nes']
        risk = 1 - S.score(vision_text, text)['nes'] if vision_text.strip() else 1.
        vision_nes = S.score(truth, vision_text, 'L9')['nes']
        rows.append({'page': p, 'arm': arm, 'images': len(plan['images']), 'nes': nes, 'poor': nes < F.POOR,
                     'risk': risk, 'flagged': risk >= CUT, 'vision_nes': vision_nes})
    good = [r for r in rows if not r['poor']]
    poor = [r for r in rows if r['poor']]
    timing = json.loads((OUT / 'timing.json').read_text())
    secs = [timing['pages'][p] for p in timing['pages']]
    per_image = sum(secs) / sum(timing['images'].values())
    res = {'item': 'W49.proc-read-flag-newspaper-app', 'cut': CUT, 'poor_below': F.POOR, 'ceiling': F.CEILING,
           'pages': len(ps), 'scored': len(rows), 'skipped': skipped,
           'arms': {a: sum(r['arm'] == a for r in rows) for a in ARMS},
           'good': len(good), 'poor': len(poor),
           'false_alarms': sum(r['flagged'] for r in good), 'caught': sum(r['flagged'] for r in poor),
           'false_alarm_rate': (sum(r['flagged'] for r in good) / len(good)) if good else None,
           'within_ceiling': (sum(r['flagged'] for r in good) / len(good) <= F.CEILING) if good else None,
           'vision_nes_mean': st.mean(r['vision_nes'] for r in rows) if rows else None,
           'time': {'startup_seconds': timing['startup_seconds'], 'median_page_seconds': st.median(secs),
                    'max_page_seconds': max(secs), 'seconds_per_image': per_image,
                    'images_median': st.median(timing['images'].values()), 'images_max': max(timing['images'].values())},
           'rows': rows, 'photographs': photographs()}
    OUT_JSON.write_text(json.dumps(res, indent=1) + '\n')
    OUT_MD.write_text(render(res))
    print(json.dumps({k: v for k, v in res.items() if k != 'rows'}, indent=1))


def photographs():
    """The failure check on photographed newspapers (W46.p20-newspaper-scope): the owner's first four pages in sample
    order, counted only once verified, and the provisional all-page figures, never pooled with the scans."""
    d = json.loads((N.RESULTS / 'layout-photo-newspapers.json').read_text())
    pp = d['warnings']['pp']['strict NES']
    return {'first_four': d['first_four']['pages'], 'kept': d['first_four']['kept'],
            'provisional': {k: pp[k] for k in ('scored', 'good', 'false_alarms', 'poor', 'caught')}}


def render(r):
    t = r['time']
    lines = [
        '# W49.proc-read-flag-newspaper-app: the newspaper region cut on the app\'s own plan images', '',
        'Generated by `scripts/segbench/post_read_flag_newspaper_app.py report` (the method is its docstring); every figure '
        'is in `post-read-flag-newspaper-app.json`. No money and no reader run: the readings are PaddleOCR-VL 1.6\'s cached '
        'partition reads (W46.layout-partition-score/-fix); Apple Vision read the current plans\' images on this Mac '
        '(macOS 27.2, the guarded runner).', '',
        '## What this says', '',
        f"- **The cut on the app's masked images.** Of {r['scored']} PaddleOCR-VL partition readings scored "
        f"({r['pages']} plans; {len(r['skipped'])} left out: {', '.join(r['skipped']) or 'none'}), {r['good']} are good "
        f"(70 NES or above) and {r['poor']} poor. At {r['cut']} the flag fires on {r['false_alarms']} of the {r['good']} good "
        f"and {r['caught']} of the {r['poor']} poor. The ceiling is 5% of the good readings; "
        + ('it holds.' if r['within_ceiling'] else 'it does not hold.'),
        f"- **Vision on the same images** scores {r['vision_nes_mean']:.3f} strict NES against the truth on these pages "
        '(mean).',
        f"- **Time.** Vision took {t['seconds_per_image']:.2f} s an image here, a median {t['median_page_seconds']:.1f} s a page "
        f"(at most {t['max_page_seconds']:.1f} s; plans of {t['images_median']:.0f} images in the median, {t['images_max']} at "
        f"most), less {t['startup_seconds']:.1f} s of process startup. In the app it runs after the page's region reads, "
        'on the same worker, while the plan\'s images still exist.', '',
        '## Photographed newspapers, separately', '',
        f"The failure check uses verified pages from the first {r['photographs']['first_four']} in sample order "
        f"(W46.layout-photo-newspapers): {r['photographs']['kept']} are verified and kept, since the owner's answer sheet "
        'has not come back, so it adds no evidence yet. On all 19 photographed clippings, scored on provisional '
        f"model-agreed truth, the region flag at 0.45 fired on {r['photographs']['provisional']['false_alarms']} of "
        f"{r['photographs']['provisional']['good']} good plan readings and caught {r['photographs']['provisional']['caught']} "
        f"of {r['photographs']['provisional']['poor']} poor (`layout-photo-newspapers.md`). The flag ships on the scan "
        'calibration (owner, 2026-12-09); its false-alarm rate on photographs is not known.', '',
        '## Measurement card', '',
        '- **Truth:** the NewsBench L9 truth (15 scanned newspaper pages, 14 from one collection), as in '
        '`post-read-flag-newspaper.md`; the owner checked none of it.',
        '- **Selection:** the 15 L9 scans, every one; none chosen by a tested route or the ABBYY text.',
        '- **Comparison:** one reader (PaddleOCR-VL 1.6 4-bit on this Mac) on the app\'s own partition images, the cut fitted '
        'on 27 readers with unmasked crops applied unchanged.',
        f"- **Noise:** n = {r['scored']}; with {r['good']} good readings one false alarm is "
        f"{100 / max(r['good'], 1):.0f}%, so this is a check that the masked images do not break the cut, not an estimate "
        'of its rate.',
        '- **Scope:** scans only. Photographed newspapers have no calibrated rate (W46.newspaper-recheck-human re-scores '
        'the cut on checked photographs). A batch run has Vision read the plan images while it prepares the batch, '
        'so the time above is added there instead.', '',
        '## By page', '',
        '| page | read set | images | NES | disagreement | flagged |',
        '|---|---|---:|---:|---:|---|',
    ]
    for x in r['rows']:
        lines.append(f"| {x['page']} | {x['arm']} | {x['images']} | {100 * x['nes']:.1f} | {x['risk']:.3f} | "
                     f"{'yes' if x['flagged'] else ''} |")
    return '\n'.join(lines) + '\n'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('cmd', choices=('vision', 'report'))
    a = ap.parse_args()
    {'vision': vision, 'report': report}[a.cmd]()


if __name__ == '__main__':
    main()
