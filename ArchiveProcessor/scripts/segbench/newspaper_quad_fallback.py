#!/usr/bin/env python3
"""W52.newspaper-quad-fallback-noquad — the no-quad plan in place of the whole page where the app's quad fails.

  python3 ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/newspaper_quad_fallback.py quad
  python3 ArchiveProcessor/scripts/segbench/newspaper_quad_fallback.py report
  python3 ArchiveProcessor/scripts/segbench/newspaper_quad_fallback.py self-test

W46.layout-photo-newspapers: on 19 photographed clippings the app's quad is not found on 4, which the app then reads
whole; putting PP-DocLayoutV3's no-quad plan there ties the quad plan (+1.8 [-5.7, +11.5] strict NES, +5.1 [-0.3,
+15.4] recall). Before proposing that fallback, check it on Real5's Skew and Warping photographs (layout-photo.md),
where the quad lifted PP-DocLayoutV3 by 7.4 on Skew.

THE APP'S QUAD (NewspaperPagePlan.quad): Vision's document segmentation, its first result at confidence 0.5 or more,
then a perspective correction whose output is at most twice the page's area. The Real5 quads are layout-photo's own
(segbench-dewarp quad, the same Vision request on the same images, cached), judged here by the app's two conditions.
The 19 clippings' quads are measured afresh with the same helper (`quad`) and set beside the app's plan dump, which
is the app's verdict.

THE ARMS on Real5 (layout-photo-pages.csv, GLM-OCR on Sherlock, the published Real5 truth): today = the quad plan where
the quad is found, else the whole page; candidate = the quad plan where found, else the no-quad plan. Where the quad is
found on every page the two are the same reading. The counterfactual — what the candidate's fallback would give on a
page like these if its quad failed — is the no-quad plan against the whole page on the uncorrected photograph.
Reads only caches and committed results; writes the private cache and the report. $0.
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE)]
RESULTS = HERE.parents[1] / 'segbench-results'
CACHE = Path(os.environ.get('ARCHIVE_BENCH_CACHE', Path.home() / 'Library/Caches/ArchiveSuiteRehearsal'))
REAL5_QUAD = CACHE / 'layout-photo' / 'real5' / 'quad'
NEWS = CACHE / 'layout-photo-newspapers'
WORK = CACHE / 'newspaper-quad-fallback'
BIN = CACHE / 'segbench/bin/segbench-dewarp'
PHOTO_CSV = RESULTS / 'layout-photo-pages.csv'
NEWS_JSON = RESULTS / 'layout-photo-newspapers.json'
OUT_MD = RESULTS / 'newspaper-quad-fallback.md'
OUT_JSON = RESULTS / 'newspaper-quad-fallback.json'
MIN_CONFIDENCE, MAX_AREA = 0.5, 2.0       # NewspaperPagePlan.quad
CONDS = ('skew', 'warp')
PP = 'pp-doclayoutv3'


def app_quad(q: dict) -> bool:
    """Whether the app's quad would correct this page: a result at confidence 0.5 or more whose corrected size
    (CIPerspectiveCorrection's: the longer of each pair of opposite edges) is at most twice the page's area."""
    if not q.get('found') or q.get('confidence', 0) < MIN_CONFIDENCE:
        return False
    W, H = q['width'], q['height']
    p = [(x * W, y * H) for x, y in q['corners']]
    d = lambda a, b: math.dist(p[a], p[b])
    return max(d(0, 1), d(3, 2)) * max(d(1, 2), d(0, 3)) <= MAX_AREA * W * H


def cmd_quad(_):
    WORK.mkdir(parents=True, exist_ok=True)
    (WORK / 'quad').mkdir(exist_ok=True)
    jobs = WORK / 'quad-jobs.tsv'
    jobs.write_text(''.join(f"{img}\t{WORK / 'quad' / (pid + '.json')}\n" for pid, img in
                            (l.split('\t') for l in (NEWS / 'pages.tsv').read_text().splitlines())))
    subprocess.run([str(BIN), 'quad', str(jobs)], check=True)


def real5():
    import ocr_panel_score as S
    rows = [r for r in csv.DictReader(open(PHOTO_CSV)) if r['set'] == 'real5']
    nes = {(r['cond'], r['arm'], r['stem']): (float(r['nes']) if r['ok'] == 'True' else 0.) for r in rows}
    out = {}
    for c in CONDS:
        stems = sorted({r['stem'] for r in rows if r['cond'] == c})
        quads = {s: json.loads((REAL5_QUAD / c / f'{s}.json').read_text()) for s in stems}
        found = {s: app_quad(q) for s, q in quads.items()}
        quad_plan = [nes[(f'{c}-quad', PP, s)] for s in stems]
        raw_plan = [nes[(c, PP, s)] for s in stems]
        whole = [nes[(c, 'whole', s)] for s in stems]
        today = [nes[(f'{c}-quad', PP, s)] if found[s] else nes[(c, 'whole', s)] for s in stems]
        cand = [nes[(f'{c}-quad', PP, s)] if found[s] else nes[(c, PP, s)] for s in stems]
        conf = sorted(q.get('confidence', 0) for q in quads.values())
        mean = lambda xs: sum(xs) / len(xs)
        out[c] = {'pages': len(stems), 'quad_found': sum(found.values()), 'lowest_confidence': conf[0],
                  'means': {'whole': mean(whole), 'no-quad plan': mean(raw_plan), 'quad plan': mean(quad_plan),
                            'today': mean(today), 'candidate': mean(cand)},
                  'candidate|today': S.paired(cand, today), 'quad plan|no-quad plan': S.paired(quad_plan, raw_plan),
                  'no-quad plan|whole': S.paired(raw_plan, whole), 'quad plan|whole': S.paired(quad_plan, whole),
                  'no_quad_loses_to_whole': sum(a < b for a, b in zip(raw_plan, whole)),
                  'no_quad_beats_whole': sum(a > b for a, b in zip(raw_plan, whole))}
    return out


def clippings():
    rows = json.loads(NEWS_JSON.read_text())
    pages = []
    for line in (NEWS / 'pages.tsv').read_text().splitlines():
        pid = line.split('\t')[0]
        plan = json.loads((NEWS / 'plans' / 'pp' / pid / 'plan.json').read_text())
        qp = WORK / 'quad' / f'{pid}.json'
        q = json.loads(qp.read_text()) if qp.exists() else {}
        pages.append({'page': pid, 'app_fallback': plan.get('fallback'), 'confidence': q.get('confidence'),
                      'rule_found': app_quad(q) if q else None})
    fails = [p for p in pages if p['app_fallback']]
    agree = sum((p['rule_found'] is True) == (p['app_fallback'] is None) for p in pages if p['rule_found'] is not None)
    return {'pages': len(pages), 'app_fallbacks': len(fails), 'rule_agrees': agree,
            'fails': fails, 'pair': rows['paired'].get('pp+raw|pp'), 'quad|raw': rows['paired'].get('pp|ppraw')}


def _d(p):
    return f"{100 * p['delta']:+.1f} [{100 * p['lo']:+.1f}, {100 * p['hi']:+.1f}]"


def render(s: dict) -> str:
    R, C = s['real5'], s['clippings']
    sk, wa = R['skew'], R['warp']
    zero_conf = sum(1 for f in C['fails'] if (f['confidence'] or 0) < MIN_CONFIDENCE)
    L = ['# W52.newspaper-quad-fallback-noquad — the no-quad plan where the quad fails, checked on Real5', '',
         'Whether the app\'s newspaper route on a photograph should read PP-DocLayoutV3\'s plan on the uncorrected image',
         'where its quad is not found, in place of today\'s whole-page fallback. Generated by',
         '`scripts/segbench/newspaper_quad_fallback.py report` from layout-photo\'s Real5 rows and quads and',
         'W46.layout-photo-newspapers\' 19 clippings. $0.', '', '## What this says', '']
    L.append(f"- **On Real5 the fallback never fires, so it costs nothing there and proves nothing.** The app's quad "
             f"rule (Vision's document segmentation at confidence 0.5 or more, the correction at most twice the page) "
             f"finds the page on {sk['quad_found']} of {sk['pages']} Skew and {wa['quad_found']} of {wa['pages']} "
             f"Warping photographs (lowest confidence {sk['lowest_confidence']:.2f} and {wa['lowest_confidence']:.2f}). "
             f"The candidate is the quad plan on every page: {_d(sk['candidate|today'])} on Skew, "
             f"{_d(wa['candidate|today'])} on Warping. The quad's lift on Skew ({_d(sk['quad plan|no-quad plan'])}) "
             "is kept whole. The rule here is a reproduction: on the clippings it matched the app's plan dump on "
             f"{C['rule_agrees']} of {C['pages']} pages (the app refused one confident quad), so the app may refuse a "
             "few Real5 pages the rule accepts; on those the candidate gives the next bullet's figure.")
    L.append(f"- **Where it would fire on pages like these, it would lose to today's fallback.** On the uncorrected "
             f"photographs the no-quad plan scores {_d(sk['no-quad plan|whole'])} against the whole page on Skew "
             f"(under it on {sk['no_quad_loses_to_whole']} of {sk['pages']}) and {_d(wa['no-quad plan|whole'])} on "
             f"Warping. Skewed modern print is where the quad matters, and there the whole page is the better fallback.")
    pr = C['pair']
    L.append(f"- **On the clippings it ties.** The app's quad fails on {C['app_fallbacks']} of {C['pages']} clippings; "
             f"the no-quad plan there gives {_d(pr['nes'])} strict NES and {_d(pr['recall'])} recall over the "
             f"{C['pages']} pages (W46.layout-photo-newspapers). {zero_conf} of the {C['app_fallbacks']} failures have no "
             "Vision page edge at confidence 0.5 (a clipping filling the frame); the other had a confident near-full-frame "
             f"quad the app's correction still refused (cause not traced).")
    L.append("- **Verdict: not proposed.** A tie on four clippings against a 9.5-point loss on the kind of photograph the "
             "quad exists for (if its quad failed) does not justify changing the fallback; the whole page stays. The "
             "clippings' larger gap is the gate (W52.newspaper-photo-kind-gate), not this fallback. Where the quad is found, the "
             "no-quad plan still reads more of the clippings' agreed words (+7.7 recall): it covers more of the lines (91.5% "
             "against 85.6%, 68 outside crops against 24), so the quad trims text near a clipping's edge. Skipping the quad "
             "needs the gate to know a clipping, so that comparison is folded into W52.newspaper-clipping-column-gate's "
             "re-fit rather than filed alone. No app item filed.")
    L += ['', '## Real5 (GLM-OCR, strict NES)', '',
          '| condition | pages | quad found (app rule) | whole | no-quad plan | quad plan | today | candidate | candidate − today | no-quad plan − whole |',
          '|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|']
    for c, label in (('skew', 'Skew'), ('warp', 'Warping')):
        x = R[c]; m = x['means']
        L.append(f"| {label} | {x['pages']} | {x['quad_found']} | {100 * m['whole']:.1f} | {100 * m['no-quad plan']:.1f} | "
                 f"{100 * m['quad plan']:.1f} | {100 * m['today']:.1f} | {100 * m['candidate']:.1f} | "
                 f"{_d(x['candidate|today'])} | {_d(x['no-quad plan|whole'])} |")
    L += ['', '## The clippings whose quad the app refused', '', '| page | app fallback | Vision quad confidence | app rule here |',
          '|---|---|---:|---|']
    for f in C['fails']:
        conf = '–' if f['confidence'] is None else f"{f['confidence']:.2f}"
        L.append(f"| {f['page']} | {f['app_fallback']} | {conf} | {'found' if f['rule_found'] else 'not found'} |")
    L += ['', '## Measurement card', '',
          '- **Truth:** Real5\'s published transcriptions (layout-photo.md); the clippings\' provisional model-agreed truth '
          '(W46.layout-photo-newspapers). No new reading.',
          '- **Selection:** all of Real5\'s Skew and Warping pages; all 19 clippings. No tested route chose a page.',
          '- **Comparison:** same reader, image and settings per set; the quad found is the app\'s rule applied to the same '
          'Vision request\'s result (checked against the app\'s own plan dump on the clippings).',
          '- **Noise:** paired page bootstraps (ocr_panel_score.paired). Real5 and the clippings use different readers and '
          'are never pooled.',
          '- **Scope:** Real5 is modern print, not newspapers; the counterfactual assumes a newspaper photograph whose quad '
          'failed behaves like a skewed Real5 page, which these pages cannot test (none fails).', '']
    return '\n'.join(L) + '\n'


def cmd_report(_):
    s = {'real5': real5(), 'clippings': clippings()}
    OUT_JSON.write_text(json.dumps(s, indent=1) + '\n')
    OUT_MD.write_text(render(s))
    print(OUT_MD.read_text())


def self_test():
    full = {'found': True, 'confidence': 0.9, 'width': 100, 'height': 100,
            'corners': [[0, 0], [1, 0], [1, 1], [0, 1]]}
    assert app_quad(full) and not app_quad({**full, 'confidence': 0.4}) and not app_quad({**full, 'found': False})
    assert not app_quad({**full, 'corners': [[0, 0], [1, 0], [1, 3], [0, 3]], 'width': 400})  # 400 x 300 against 2 x 400 x 100
    print('self-test passed')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    for c in ('quad', 'report', 'self-test'):
        sub.add_parser(c)
    a = ap.parse_args()
    {'quad': cmd_quad, 'report': cmd_report, 'self-test': lambda _: self_test()}[a.cmd](a)


if __name__ == '__main__':
    main()
