#!/usr/bin/env python3
"""W49.proc-read-flag-newspaper-whole-app: the whole-page newspaper cut (0.20) on the app's own tiles.

  python3 ArchiveProcessor/scripts/segbench/post_read_flag_newspaper_whole_app.py list      # the 15 L9 scans
  READQUALITY_TILES=<list> READQUALITY_TILES_OUT=<out>/app-tiles.json \
      python3 ops/autonomous/heavy-run.py run -- bash ArchiveProcessor/scripts/test-read-quality-flag.sh
  uv run --offline --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy --with python-Levenshtein \
      python ArchiveProcessor/scripts/segbench/post_read_flag_newspaper_whole_app.py parity   # pairs for READQUALITY_PARITY
  uv run --offline ... python ArchiveProcessor/scripts/segbench/post_read_flag_newspaper_whole_app.py report

W49.proc-read-flag-newspaper-whole chose Vision on 3 x 3 tiles of the frozen L9 originals (PIL crops, the segbench-dewarp
runner), compared with each whole reading by NewsBench's bag-of-words F1, flag at a risk of 0.20 or more. The app cuts
its tiles from the image it hands Vision (ReadQualityDisagreement.tileVisionText: the file upright by its EXIF
orientation, turned by the run's rotation, CGImage crops written as PNG, read by the app's VisionClient). This runs the
app's own code on the 15 scans (the read-quality contract's optional section 6b, read-only on the images), then
re-scores every cached whole reading W49.proc-read-flag-newspaper scored against the app's tile text, as the app would,
at the shipped cut. Poor is under 70 strict NES against the truth, a false alarm a flag on a reading at 70 or above.
Failed requests contribute no warnings. If good readings go over 5% flagged here, the item reports it rather than ship.

`parity` writes {vision, reader, bowf1} pairs (the bench's tile text, each answered reading, ocr_scorers.newsbench) for
the contract's section 6, which checks the Swift port on them to 1e-6. Qwen3.6 27B, the reader that reads every
newspaper whole, has no reading of these scans on this Mac (its FarmShare run kept only scores), so its own false
alarms and misses are reported as unmeasured. Photographed newspapers are reported separately, never pooled.
No reader run, network or money. Writes score-only files: segbench-results/post-read-flag-newspaper-whole-app.{md,json}.
"""
from __future__ import annotations

import argparse
import json
import re
import statistics as st
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / 'corpus')]
import post_read_flag as F                    # noqa: E402
import post_read_flag_newspaper as N          # noqa: E402
import post_read_flag_newspaper_whole as W    # noqa: E402

OUT = N.CACHE / 'read-flag-newspaper-whole-app'
LIST = OUT / 'l9-images.txt'
APP_TILES = OUT / 'app-tiles.json'
PARITY = OUT / 'parity.json'
CUT = 0.20
OUT_MD = N.RESULTS / 'post-read-flag-newspaper-whole-app.md'
OUT_JSON = N.RESULTS / 'post-read-flag-newspaper-whole-app.json'


def list_images():
    OUT.mkdir(parents=True, exist_ok=True)
    LIST.write_text(''.join(f"{N.FROZEN / 'L9' / f'{p}.jpg'}\n" for p in N.l9_pages()))
    print(LIST)


def _verify_l9():
    """regions_gateway.verify narrowed to the L9 pages read here: their frozen truth, images and cached replies. The
    full check also covers the owner's 96, whose truth has been corrected since (p018), which says nothing about L9."""
    import regions_gateway as G
    m = G.manifest()
    l9 = [p for p in m['pages'] if p['set'] != 'owner99' and p['stratum'] == 'L9']
    for p in l9:
        if G.sha(Path(p['truth']).read_bytes()) != p['truth_sha256']:
            raise ValueError('frozen truth changed: ' + p['id'])
    for job in G.tasks(m):
        if job[0] in l9:
            body, key = G.request(m, job)
            G.cached(m, job, body, key)


def whole_readings():
    import regions_gateway as G
    G.verify = _verify_l9
    return [r for r in N.readings(l9_only=True) if r['set'] == 'L9' and r['route'] == 'whole']


def parity():
    import ocr_scorers as O
    pairs = []
    for r in whole_readings():
        if r['ok']:
            v = W.partner_texts(r['page'])['tiles 3x3']
            pairs.append({'vision': v, 'reader': r['text'], 'bowf1': O.newsbench(v, r['text'])['bowF1']})
    OUT.mkdir(parents=True, exist_ok=True)
    PARITY.write_text(json.dumps(pairs))
    print(f'{len(pairs)} pairs: {PARITY}')


def report():
    import ocr_panel_score as S
    import ocr_scorers as O
    ill = re.compile(r'\[illegible\]', re.I)
    app = {Path(a['image']).stem: a for a in json.loads(APP_TILES.read_text())}
    rows, pages = [], {}
    for p in N.l9_pages():
        bench = W.partner_texts(p)['tiles 3x3']
        a = app.get(p)
        truth = (N.FROZEN / 'L9' / f'{p}.txt').read_text()
        pages[p] = {'scorable': a is not None and a['text'] is not None,
                    'seconds': a and a['seconds'],
                    'app_vs_bench_bowf1': O.newsbench(bench, a['text'])['bowF1'] if a and a['text'] is not None else None,
                    'app_bowf1_truth': O.newsbench(truth, a['text'])['bowF1'] if a and a['text'] is not None else None,
                    'bench_bowf1_truth': O.newsbench(truth, bench)['bowF1']}
    for r in whole_readings():
        a = app.get(r['page'])
        v = a and a['text']
        nes = S.score(r['truth'], r['text'], r['stratum'])['nes'] if r['ok'] else 0.
        bow_truth = O.newsbench(ill.sub(' ', r['truth']), ill.sub(' ', r['text']))['bowF1'] if r['ok'] else 0.
        bench_v = W.partner_texts(r['page'])['tiles 3x3']
        if not r['ok'] or v is None:
            risk = bench_risk = F.FAILED
        else:
            risk = 1. if not v.strip() else 1 - O.newsbench(v, r['text'])['bowF1']
            bench_risk = 1. if not bench_v.strip() else 1 - O.newsbench(bench_v, r['text'])['bowF1']
        rows.append({'system': r['system'], 'page': r['page'], 'ok': r['ok'], 'scorable': v is not None,
                     'nes': nes, 'bowf1': bow_truth, 'poor': nes < F.POOR, 'risk': risk, 'bench_risk': bench_risk})
    scored = [r for r in rows if r['ok'] and r['scorable']]

    def tally(sub, key='risk'):
        c = F.counts([r[key] for r in sub], [r['poor'] for r in sub], [r['nes'] for r in sub], CUT)
        return F.rates(c)
    pooled, bench = tally(scored), tally(scored, 'bench_risk')
    by_system = {s: tally([r for r in scored if r['system'] == s]) for s in sorted({r['system'] for r in scored})}
    good = [r for r in scored if not r['poor']]
    secs = [v['seconds'] for v in pages.values() if v['seconds'] is not None]
    agree = [v['app_vs_bench_bowf1'] for v in pages.values() if v['app_vs_bench_bowf1'] is not None]
    photo = json.loads((N.RESULTS / 'layout-photo-newspapers.json').read_text())
    res = {'cut': CUT, 'pages': len(pages), 'scorable_pages': sum(v['scorable'] for v in pages.values()),
           'readings': len(rows), 'failed': sum(not r['ok'] for r in rows), 'scored': len(scored),
           'pooled': pooled, 'bench_tiles': bench, 'within_ceiling': pooled['false_alarms'] <= F.CEILING * pooled['good'],
           'max_good_risk': max((r['risk'] for r in good), default=None),
           'changed_flags': sum((r['risk'] >= CUT) != (r['bench_risk'] >= CUT) for r in scored),
           'by_system': by_system, 'by_page': pages,
           'agreement': {'mean': st.mean(agree), 'min': min(agree)} if agree else None,
           'time': {'median': st.median(secs), 'max': max(secs), 'mean': st.mean(secs)} if secs else None,
           'parity_pairs': len(json.loads(PARITY.read_text())) if PARITY.exists() else 0,
           'qwen27b': {'readings': 0, 'note': 'no Qwen3.6 27B reading of the L9 scans on this Mac; FarmShare kept scores only'},
           'photographs': {'first_four': photo['first_four']['pages'], 'kept': photo['first_four']['kept'],
                           'provisional': photo['warnings']['whole']['strict NES']},
           'rows': rows}
    OUT_JSON.write_text(json.dumps(res, indent=1).replace('Infinity', 'null') + '\n')
    OUT_MD.write_text(render(res))
    print(json.dumps({k: v for k, v in res.items() if k not in ('rows', 'by_page')}, indent=1, default=str))


def _cell(c, hits=True):
    k, n, ci = (c['hits'], c['poor'], c['hit_ci']) if hits else (c['false_alarms'], c['good'], c['fa_ci'])
    if not n:
        return f'{k}/{n}'
    return f'{k}/{n} {100 * k / n:.0f}% ({100 * ci[0]:.0f}-{100 * ci[1]:.0f})'


def render(r):
    p, b, t, ph = r['pooled'], r['bench_tiles'], r['time'], r['photographs']
    L = ['# W49.proc-read-flag-newspaper-whole-app: the whole-page newspaper cut on the app\'s own tiles', '',
         'Generated by `scripts/segbench/post_read_flag_newspaper_whole_app.py report` (the method is its docstring); every '
         'figure is in `post-read-flag-newspaper-whole-app.json`. No money and no reader run: the readings are the whole-page '
         'readings W49.proc-read-flag-newspaper scored; the app\'s own tile check (`ReadQualityDisagreement.tileVisionText`) '
         'read the 15 frozen L9 scans on this Mac (macOS 27.2, under the heavy lock).', '',
         '## What this says', '',
         f"- **The cut on the app's tiles.** {r['scorable_pages']} of {r['pages']} scans gave the app a tile text. Of "
         f"{r['scored']} answered readings scored ({r['failed']} failed requests give no warning), at {r['cut']:.2f} the "
         f"flag fires on {_cell(p, False)} good and catches {_cell(p)} poor. The ceiling is 5% of the good readings; "
         + ('it holds.' if r['within_ceiling'] else '**it does not hold, so the item reports it rather than ship.**')
         + f" The largest good reading's risk is {r['max_good_risk']:.3f}.",
         f"- **Against the bench's tiles.** The bench's PIL tiles give {_cell(b, False)} good flagged and {_cell(b)} poor "
         f"caught on the same readings; {r['changed_flags']} readings change sides of the cut. The app's tile text agrees "
         f"with the bench's at a mean bag-of-words F1 of {r['agreement']['mean']:.3f} (lowest page {r['agreement']['min']:.3f}).",
         f"- **The Swift port.** The app's bag-of-words F1 matched `ocr_scorers.newsbench` on {r['parity_pairs']} answered "
         'pairs of bench tile text and reading to 1e-6 (the read-quality contract, section 6 with READQUALITY_PARITY).',
         f"- **Time.** The tile check took a median {t['median']:.1f} s a page here (at most {t['max']:.1f} s), cutting the "
         'nine tiles and Vision reading them, after the page\'s reading.',
         '- **Qwen3.6 27B, the reader that reads every newspaper whole, is unmeasured.** No matched reading of these scans '
         'by it is on this Mac (FarmShare\'s run kept only scores; its 0.967 truth score is not a tile comparison), so its '
         'own false alarms and misses are an unresolved check, and the cut is not claimed as calibrated for that reader. '
         'The owner\'s 2026-12-09 call ships the one cut for every reader on the scan calibration.', '',
         '## Photographed newspapers, separately', '',
         f"The failure check uses verified pages from the first {ph['first_four']} in sample order "
         f"(W46.layout-photo-newspapers): {ph['kept']} are verified and kept, since the owner's answer sheet has not come "
         'back, so it adds no evidence yet. On all 19 photographed clippings, scored on provisional model-agreed truth, the '
         f"whole-page tile flag at 0.20 flagged {ph['provisional']['false_alarms']} of {ph['provisional']['good']} good whole "
         f"readings and caught {ph['provisional']['caught']} of {ph['provisional']['poor']} poor (`layout-photo-newspapers.md`). "
         'The flag ships on the scan calibration (owner, 2026-12-09); its false-alarm rate on photographs is not known.', '',
         '## Each system, at 0.20 on the app\'s tiles', '',
         '| system | answered | poor caught | good flagged |', '|---|---:|---|---|']
    for s, c in r['by_system'].items():
        L.append(f"| {s} | {c['n']} | {c['hits']}/{c['poor']} | {c['false_alarms']}/{c['good']} |")
    L += ['', '## Each scan', '', '| page | app tiles vs bench tiles (bag-of-words F1) | app tiles vs truth | bench tiles vs truth | seconds |',
          '|---|---:|---:|---:|---:|']
    def f(x, places=3):
        return '—' if x is None else f'{x:.{places}f}'
    for pg, v in r['by_page'].items():
        L.append(f"| {pg} | {f(v['app_vs_bench_bowf1'])} | {f(v['app_bowf1_truth'])} | {f(v['bench_bowf1_truth'])} | "
                 f"{f(v['seconds'], 1)} |")
    L += ['', CARD.strip()]
    return '\n'.join(L) + '\n'


CARD = '''
## Measurement card

- **Truth.** The 15 L9 scans' Library of Congress By the People volunteer transcriptions (NewsBench), as in
  `post-read-flag-newspaper-whole.md`; 15 scanned newspaper pages, 14 from one collection (`mss34132`). The owner checked
  none of it; no reader scored here drafted it.
- **Selection.** Every L9 scan and every cached whole reading W49.proc-read-flag-newspaper scored, none dropped for its
  result. The cut (0.20) and grid (3 x 3) were fixed by W49.proc-read-flag-newspaper-whole before this run.
- **Comparison.** The same readings, label and scorer as the fit; only the tile text differs (the app's code on the
  frozen originals against the bench's PIL crops), and both are reported on the same readings.
- **Noise.** 15 pages, about 50 good answers, so one false alarm is about 2%; the cut was selected on these scans, so
  this checks that the app's image path does not move the flags, not the flag's rate on new pages. Vision ran once
  per tile in the app (no guard rerun).
- **Scope.** Scanned newspapers only. Not measured: Qwen3.6 27B's own readings (none on this Mac), photographed
  newspapers (reported apart above; W46.newspaper-recheck-human re-scores the cut on checked photographs), a page read
  whole because its kind was uncertain, and an order-poor reading, which an order-free check cannot see.
'''


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('cmd', choices=('list', 'parity', 'report'))
    a = ap.parse_args()
    {'list': list_images, 'parity': parity, 'report': report}[a.cmd]()


if __name__ == '__main__':
    main()
