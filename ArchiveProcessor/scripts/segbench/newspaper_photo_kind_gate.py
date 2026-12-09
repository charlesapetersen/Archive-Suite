#!/usr/bin/env python3
"""W52.newspaper-photo-kind-gate — why the app's kind gate reads photographed clippings as printed.

  python3 ArchiveProcessor/scripts/segbench/newspaper_photo_kind_gate.py list
  python3 ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/newspaper_photo_kind_gate.py run
  python3 ArchiveProcessor/scripts/segbench/newspaper_photo_kind_gate.py report
  python3 ArchiveProcessor/scripts/segbench/newspaper_photo_kind_gate.py self-test

W46.layout-photo-newspapers found the app's page-kind classifier calls 2 of the 19 photographed clippings newspapers,
so the app reads 17 whole although PP-DocLayoutV3's plan beats the whole page there (+18.7). On the 96's printed
photographs the whole page beats the plan (layout-photo.md, the 96: 90.9 whole against 84.9 for PP-DocLayoutV3).
This dumps the gate's signals on both sets, as the app measures them (OCRPageKindTestDriver §11, the Debug
Processor, Apple Vision on this Mac), and asks whether any threshold or signal separates them.

THE GATE, as the app runs it (NewspaperPageReader.Preparation, NewspaperPagePlan.usesRegions):
  1. the classifier's hand call (Vision signals + feature print, two logistic regressions); only `printed` goes on;
  2. the engine's banded Vision reading (EnginePageKind.readNewspaper): a newspaper at 600 lines or more, or 200 or
     more whose widest tenth of lines reaches under 0.2 of the page width;
  3. PageKind.detect: a Finder tag `Clippings` makes the kind `clippings` whatever 1 and 2 say;
  4. usesRegions: only kind `newspapers` at confidence 0.8 or more is read through a plan.
The clippings' bench copies are tag-free JPEGs; each page is called twice, with the original's Finder tags (as the
app sees the owner's file) and with none (as the bench's plan dump saw it).

THE SETS. clippings: the 19 of W46.layout-photo-newspapers, with each page's plan-minus-whole strict NES from its
results JSON (PP-DocLayoutV3 after the quad, the Mac PaddleOCR-VL reader). printed96: the 96's pages whose truth kind
is printed or that carry the Clippings tag, with each page's PP-DocLayoutV3-minus-whole NES from layout-photo-pages.csv
(GLM-OCR on Sherlock). The two readers differ, so the gains are compared by sign within a set, never pooled as levels.
Reads images where they are; writes only the private cache and the report (page ids and aggregates). $0.
"""
from __future__ import annotations

import argparse
import csv
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
APP_DIR = HERE.parents[1]
RESULTS = APP_DIR / 'segbench-results'
CACHE = Path(os.environ.get('ARCHIVE_BENCH_CACHE', Path.home() / 'Library/Caches/ArchiveSuiteRehearsal'))
WORK = CACHE / 'newspaper-photo-kind-gate'
TRUTH = CACHE / 'newspaper-photo-truth' / 'extended'
OWNER_PAGES = CACHE / 'ocr-truth' / 'pages.tsv'
OWNER_LIST = CACHE / 'page-kinds' / 'owner.tsv'
APP = APP_DIR / 'macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor'
NEWS_JSON = RESULTS / 'layout-photo-newspapers.json'
PHOTO_CSV = RESULTS / 'layout-photo-pages.csv'
OUT_MD = RESULTS / 'newspaper-photo-kind-gate.md'
OUT_JSON = RESULTS / 'newspaper-photo-kind-gate.json'
CALL_COLS = ['id', 'call', 'source', 'confidence', 'classifier', 'lines', 'wideW', 'photographed', 'untagged',
             'seconds', 'engine_newspaper', 'routing', 'untagged_routing', 'header', 'classifier_confidence']
LINES, COLUMN_LINES, COLUMN_WIDTH, SURE = 600, 200, 0.2, 0.8     # Recogniser.pageKind, PageKindRouting
SETS = ('clippings', 'printed96')


# --- the pages -----------------------------------------------------------------------------------------------------

def clipping_rows():
    rows = [json.loads(x) for x in (TRUTH / 'pages.jsonl').read_text().splitlines() if x.strip()]
    drafted = {p['id'] for p in json.loads((TRUTH / 'compare.json').read_text())['pages']}
    return [(r['id'], TRUTH / 'prep' / f"{r['key']}.jpg", '; '.join(r['tags']))
            for r in sorted(rows, key=lambda r: r['order']) if r['id'] in drafted]


def owner_rows():
    with open(OWNER_PAGES, newline='', encoding='utf-8') as f:
        truth = {r['page']: r for r in csv.DictReader(f, delimiter='\t')}
    scored = {r['page'] for r in csv.DictReader(open(PHOTO_CSV)) if r['set'] == 'owner99'}
    out = []
    for line in open(OWNER_LIST, encoding='utf-8'):
        if line.startswith('#'):
            continue
        f = line.rstrip('\n').split('\t')
        t = truth.get(f[0])
        if t and f[0] in scored and (t['kind'] == 'printed' or t['clippings'] == 'yes'):
            out.append((f[0], Path(f[1]), f[3]))
    return out


def cmd_list(_):
    WORK.mkdir(parents=True, exist_ok=True)
    for name, rows in (('clippings', clipping_rows()), ('printed96', owner_rows())):
        for _, img, _ in rows:
            assert img.exists(), img
        (WORK / f'{name}.tsv').write_text('# id\tfile\tpage\ttags\n' + ''.join(
            f'{pid}\t{img}\t1\t{tags}\n' for pid, img, tags in rows))
        print(name, len(rows), 'pages')


def cmd_run(_):
    if not APP.exists():
        sys.exit('Build the Debug Processor first')
    for name in SETS:
        with tempfile.TemporaryDirectory() as work:
            report = Path(work) / 'result.txt'
            env = dict(os.environ, ARCHIVEPROC_HEADLESS='1', ARCHIVEPROC_TEST_BACKUP_ROOT=f'{work}/backup',
                       OCRPAGEKIND_TEST='1', OCRPAGEKIND_TEST_OUT=str(report),
                       OCRPAGEKIND_KINDS_LIST=str(WORK / f'{name}.tsv'), OCRPAGEKIND_KINDS_OUT=str(WORK / f'calls-{name}.tsv'))
            subprocess.run([str(APP)], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=3600)
            text = report.read_text() if report.exists() else ''
            if not text.startswith('ALL PASS'):
                sys.exit(f"the app's page-kind driver did not pass:\n{text[:2000]}")
        print(name, sum(1 for _ in open(WORK / f'calls-{name}.tsv')), 'pages called')


# --- the report ----------------------------------------------------------------------------------------------------

def calls(name):
    out = {}
    for line in open(WORK / f'calls-{name}.tsv', encoding='utf-8'):
        f = line.rstrip('\n').split('\t')
        if len(f) == len(CALL_COLS):
            r = dict(zip(CALL_COLS, f))
            out[r['id']] = {**r, 'lines': int(r['lines']), 'wideW': float(r['wideW']),
                            'confidence': float(r['confidence']), 'classifier_confidence': float(r['classifier_confidence']),
                            'photographed': r['photographed'] == '1', 'engine_newspaper': r['engine_newspaper'] == '1'}
    return out


def gains():
    """{set: {page: plan minus whole strict NES, points}} from the two results files."""
    rows = json.loads(NEWS_JSON.read_text())['rows']
    nes = {(r['arm'], r['page']): r['nes'] for r in rows}
    # A page whose quad the app could not find took the whole page's reading, so it says nothing about the plan.
    planned = {r['page'] for r in rows if r['arm'] == 'pp' and not r['fallback']}
    news = {p: 100 * (nes[('pp', p)] - nes[('whole', p)]) for (a, p) in nes
            if a == 'pp' and ('whole', p) in nes and p in planned}
    photo = {}
    pr = [r for r in csv.DictReader(open(PHOTO_CSV)) if r['set'] == 'owner99']
    by = {(r['arm'], r['page']): float(r['nes']) for r in pr}
    for (a, p), v in by.items():
        if a == 'pp-doclayoutv3' and ('whole', p) in by:
            photo[p] = 100 * (v - by[('whole', p)])
    return {'clippings': news, 'printed96': photo}


def gate(r, tagged: bool) -> str:
    """Where the app's gate stops the page: the stage that sends it whole, or 'regions'. A Clippings tag decides the
    kind before the classifier's hand or the shape is consulted (PageKind.detect)."""
    call = r['call'] if tagged else r['untagged']
    if call == 'clippings':
        return 'Clippings tag'
    if r['classifier'] != 'printed':
        return f"classifier: {r['classifier']}"
    if not r['engine_newspaper']:
        return 'shape: not a newspaper'
    if call != 'newspapers':
        return f'kind: {call}'
    return 'regions'


def shape_reason(r) -> str:
    if r['lines'] >= LINES:
        return 'lines >= 600'
    if r['lines'] >= COLUMN_LINES and r['wideW'] < COLUMN_WIDTH:
        return 'columns'
    if r['lines'] < COLUMN_LINES and r['wideW'] < COLUMN_WIDTH:
        return 'narrow, too few lines'
    if r['lines'] >= COLUMN_LINES:
        return 'enough lines, too wide'
    return 'too few lines, too wide'


def best_cut(a: list[float], b: list[float]):
    """The single threshold on one signal that best separates set a from set b: (cut, a above?, balanced accuracy,
    a on its side, b on its side). Cuts lie midway between neighbouring values."""
    vals = sorted(set(a + b))
    best = None
    for lo, hi in zip(vals, vals[1:]):
        c = (lo + hi) / 2
        for above in (True, False):
            ka = sum((x > c) == above for x in a)
            kb = sum((x > c) != above for x in b)
            bal = (ka / len(a) + kb / len(b)) / 2
            if best is None or bal > best[2]:
                best = (c, above, bal, ka, kb)
    return best


def median(xs):
    s = sorted(xs)
    return None if not s else (s[len(s) // 2] if len(s) % 2 else (s[len(s) // 2 - 1] + s[len(s) // 2]) / 2)


SIGNALS = (('lines', 'engine lines (4+ characters, upright)'), ('wideW', 'widest tenth of lines, share of page width'),
           ('classifier_confidence', "classifier's confidence in its call"))


def summarise():
    C = {s: calls(s) for s in SETS}
    G = gains()
    rows = []
    for s in SETS:
        for pid, r in C[s].items():
            rows.append({'set': s, 'page': pid, 'classifier': r['classifier'],
                         'classifier_confidence': round(r['classifier_confidence'], 4), 'lines': r['lines'],
                         'wideW': r['wideW'], 'photographed': r['photographed'], 'engine_newspaper': r['engine_newspaper'],
                         'call_tagged': r['call'], 'call_untagged': r['untagged'], 'shape': shape_reason(r),
                         'gate_tagged': gate(r, True), 'gate_untagged': gate(r, False),
                         'plan_gain': None if pid not in G[s] else round(G[s][pid], 1)})
    per = {}
    for s in SETS:
        rr = [r for r in rows if r['set'] == s]
        count = lambda k: sorted({v: sum(1 for r in rr if r[k] == v) for v in {r[k] for r in rr}}.items(),
                                 key=lambda kv: -kv[1])
        g = [r['plan_gain'] for r in rr if r['plan_gain'] is not None]
        per[s] = {'pages': len(rr), 'photographed': sum(r['photographed'] for r in rr),
                  'classifier': count('classifier'), 'shape': count('shape'), 'gate_tagged': count('gate_tagged'),
                  'gate_untagged': count('gate_untagged'), 'plan_wins': sum(x > 0 for x in g), 'plan_scored': len(g),
                  'plan_gain_median': median(g),
                  'medians': {k: median([r[k] for r in rr]) for k, _ in SIGNALS},
                  'ranges': {k: [min(r[k] for r in rr), max(r[k] for r in rr)] for k, _ in SIGNALS}}
    cuts = {}
    a = [r for r in rows if r['set'] == 'clippings']
    b = [r for r in rows if r['set'] == 'printed96']
    for k, _ in SIGNALS:
        c, above, bal, ka, kb = best_cut([r[k] for r in a], [r[k] for r in b])
        cuts[k] = {'cut': c, 'clippings_above': above, 'balanced': bal, 'clippings_side': ka, 'printed96_side': kb}
    # Within each set: do the pages the plan helps differ in the signals from the pages it does not?
    within = {}
    for s in SETS:
        rr = [r for r in rows if r['set'] == s and r['plan_gain'] is not None]
        win = [r for r in rr if r['plan_gain'] > 0]
        lose = [r for r in rr if r['plan_gain'] <= 0]
        within[s] = {'wins': len(win), 'not': len(lose)}
        if win and lose:
            for k, _ in SIGNALS:
                c, above, bal, ka, kb = best_cut([r[k] for r in win], [r[k] for r in lose])
                within[s][k] = {'cut': c, 'wins_above': above, 'balanced': bal, 'wins_side': ka, 'not_side': kb,
                                'median_wins': median([r[k] for r in win]), 'median_not': median([r[k] for r in lose])}
    # The plan-helped clippings against the 96's pages the plan does not help: the rule a gate would need.
    hw = [r for r in a if (r['plan_gain'] or 0) > 0]
    bl = [r for r in b if r['plan_gain'] is not None and r['plan_gain'] <= 0]
    target = {'clippings_helped': len(hw), 'printed96_not_helped': len(bl)}
    for k, _ in SIGNALS:
        c, above, bal, ka, kb = best_cut([r[k] for r in hw], [r[k] for r in bl])
        target[k] = {'cut': c, 'helped_above': above, 'balanced': bal, 'helped_side': ka, 'not_side': kb}
    # The column rule loosened: lines >= L and widest lines < Wc. Each pair is judged by how it splits the helped
    # clippings from the 96's pages the plan does not help, and by the plan's gain summed over the pages it routes.
    # Only a page the classifier calls printed reaches the shape test.
    def routes(r, L_, W_):
        return r['classifier'] == 'printed' and r['lines'] >= L_ and r['wideW'] < W_

    def effect(L_, W_):
        out = {}
        for s_ in SETS:
            rr = [r for r in rows if r['set'] == s_ and r['plan_gain'] is not None]
            hit = [r for r in rr if routes(r, L_, W_)]
            out[s_] = {'routed': len(hit), 'helped': sum(r['plan_gain'] > 0 for r in hit),
                       'gain_sum': round(sum(r['plan_gain'] for r in hit), 1), 'pages': [r['page'] for r in hit]}
        bal = (sum(routes(r, L_, W_) for r in hw) / len(hw) + sum(not routes(r, L_, W_) for r in bl) / len(bl)) / 2
        return {'lines': L_, 'width': W_, 'balanced': bal, **out}
    pairs = [effect(L_, W_) for L_ in range(20, 260, 10) for W_ in [x / 100 for x in range(15, 46)]]
    rule = {'today': effect(COLUMN_LINES, COLUMN_WIDTH),
            'best': max(pairs, key=lambda e: (e['balanced'], -e['printed96']['routed'], e['lines']))}
    return {'per_set': per, 'cuts': cuts, 'within': within, 'target': target, 'rule': rule, 'rows': rows,
            'gate': {'lines': LINES, 'column_lines': COLUMN_LINES, 'column_width': COLUMN_WIDTH, 'sure': SURE}}


def _cut(k, c):
    return f'{c:.0f}' if k == 'lines' else f'{c:.3f}'


def _counts(kv):
    return ', '.join(f'{k} {n}' for k, n in kv)


def render(s: dict) -> str:
    P, K, W, T = s['per_set'], s['cuts'], s['within'], s['target']
    c, p = P['clippings'], P['printed96']
    L = ['# W52.newspaper-photo-kind-gate — why the kind gate reads photographed clippings as printed', '',
         'The app\'s page-kind gate (OCRPageKindTestDriver §11 on the Debug Processor: the classifier, the engine\'s banded',
         'Vision reading for the newspaper shape, the Finder-tag rule, `NewspaperPagePlan.usesRegions`) on the 19',
         'photographed clippings of W46.layout-photo-newspapers and on the 96\'s printed or Clippings-tagged pages.',
         'Generated by `scripts/segbench/newspaper_photo_kind_gate.py report`. $0: Apple Vision on this Mac.', '']
    L += ['## What this says', '']
    shape_pass = sum(n for k, n in c['shape'] if k in ('lines >= 600', 'columns'))
    L.append(f"- **The Clippings tag sends every one of these pages whole, before any signal is read.** All {c['pages']} "
             "originals carry the owner's `Clippings` Finder tag, and `PageKind.detect` makes a tagged page `clippings` "
             "whatever the classifier or the shape says; `NewspaperPagePlan.usesRegions` reads only `newspapers` through a "
             f"plan. With the files' tags the app's gate gives: {_counts(c['gate_tagged'])}. The bench's plan dump saw "
             "tag-free copies, so W46.layout-photo-newspapers' 'as the app routes it today' (2 of 19 through a plan) is "
             "what the app does with an untagged clipping; the owner's own files get 0 of 19.")
    L.append(f"- **Without the tag, the shape rule stops them, not the classifier.** The classifier calls "
             f"{_counts(c['classifier'])} of {c['pages']}, so every page reaches the newspaper shape test, which passes "
             f"{shape_pass}: {_counts(c['shape'])}. A clipping holds a few columns of one or two articles: median "
             f"{c['medians']['lines']:.0f} lines against the 200 the column rule needs, and its widest lines reach a median "
             f"{c['medians']['wideW']:.3f} of the page against the rule's 0.2. The rule was set on whole newspaper pages "
             "(Recogniser.pageKind: 'a single article clipped onto a page reads as print'), so it does what it was written for.")
    k = K['lines']; w = K['wideW']; q = K['classifier_confidence']
    L.append(f"- **One signal does not separate the two sets.** The 96's {p['pages']} printed or Clippings-tagged pages "
             f"have a median {p['medians']['lines']:.0f} lines and widest lines {p['medians']['wideW']:.3f}. The best single "
             f"cut on lines (more than {_cut('lines', k['cut'])}) puts {k['clippings_side']} of {c['pages']} clippings and "
             f"{k['printed96_side']} of {p['pages']} of the 96's pages on their own sides ({100 * k['balanced']:.0f}% "
             f"balanced); on the widest lines (under {_cut('wideW', w['cut'])}) {w['clippings_side']} and "
             f"{w['printed96_side']} ({100 * w['balanced']:.0f}%); on the classifier's confidence {q['clippings_side']} "
             f"and {q['printed96_side']} ({100 * q['balanced']:.0f}%).")
    b, t0 = s['rule']['best'], s['rule']['today']
    L.append(f"- **Two together nearly do, on the pages that matter.** The plan beats the whole page on "
             f"{c['plan_wins']} of the {c['plan_scored']} clippings whose quad was found and on {p['plan_wins']} of "
             f"{p['plan_scored']} of the 96's pages (different readers: signs, not levels). The column rule loosened to "
             f"{b['lines']} lines or more with widest lines under {b['width']:.2f} (today 200 and 0.2) would route "
             f"{b['clippings']['routed']} of those clippings ({b['clippings']['helped']} helped, plan gains summing "
             f"{b['clippings']['gain_sum']:+.0f} points) and {b['printed96']['routed']} of the 96's pages "
             f"({b['printed96']['helped']} helped, {b['printed96']['gain_sum']:+.1f}); balanced "
             f"{100 * b['balanced']:.0f}% against today's {100 * t0['balanced']:.0f}%. Fitted on these 49 pages and on "
             f"provisional truth for the clippings, so an upper bound. {sum(1 for x in b['printed96']['pages'] if next(r for r in s['rows'] if r['page'] == x)['call_tagged'] == 'clippings')} "
             f"of those {b['printed96']['routed']} of the 96's pages are Clippings-tagged too, so the rule only acts if the tag stops forcing a whole read.")
    L.append(verdict(s))
    L += ['', '## The gate on each set', '',
          '| set | pages | photographed | classifier calls | shape test | gate, with the files\' tags | gate, no tags | plan beats whole |',
          '|---|---:|---:|---|---|---|---|---:|']
    for name in SETS:
        x = P[name]
        L.append(f"| {name} | {x['pages']} | {x['photographed']} | {_counts(x['classifier'])} | {_counts(x['shape'])} | "
                 f"{_counts(x['gate_tagged'])} | {_counts(x['gate_untagged'])} | {x['plan_wins']} of {x['plan_scored']} |")
    L += ['', '## The signals', '',
          '| signal | clippings median (range) | printed96 median (range) | best cut | clippings on their side | printed96 on theirs | balanced |',
          '|---|---|---|---:|---:|---:|---:|']
    for key, label in SIGNALS:
        f = (lambda v: f'{v:.0f}') if key == 'lines' else (lambda v: f'{v:.3f}')
        x = K[key]
        L.append(f"| {label} | {f(c['medians'][key])} ({f(c['ranges'][key][0])}–{f(c['ranges'][key][1])}) | "
                 f"{f(p['medians'][key])} ({f(p['ranges'][key][0])}–{f(p['ranges'][key][1])}) | "
                 f"{'>' if x['clippings_above'] else '<'} {_cut(key, x['cut'])} | {x['clippings_side']} / {c['pages']} | "
                 f"{x['printed96_side']} / {p['pages']} | {100 * x['balanced']:.0f}% |")
    L += ['', 'Within each set, the pages the plan helps against the rest (best single cut, balanced accuracy):', '',
          '| set | helped / not | lines | widest lines | classifier confidence |', '|---|---:|---|---|---|']
    for name in SETS:
        x = W[name]
        cells = []
        for key, _ in SIGNALS:
            y = x.get(key)
            cells.append('–' if not y else f"{'>' if y['wins_above'] else '<'} {_cut(key, y['cut'])}: "
                         f"{y['wins_side']} / {y['not_side']} ({100 * y['balanced']:.0f}%)")
        L.append(f"| {name} | {x['wins']} / {x['not']} | " + ' | '.join(cells) + ' |')
    L += ['', '## Pages', '', '| set | page | classifier (conf.) | lines | widest | shape | gate, tagged | gate, no tags | plan − whole |',
          '|---|---|---|---:|---:|---|---|---|---:|']
    for r in sorted(s['rows'], key=lambda r: (r['set'], -r['lines'])):
        g = '–' if r['plan_gain'] is None else f"{r['plan_gain']:+.1f}"
        L.append(f"| {r['set']} | {r['page']} | {r['classifier']} ({r['classifier_confidence']:.2f}) | {r['lines']} | "
                 f"{r['wideW']:.3f} | {r['shape']} | {r['gate_tagged']} | {r['gate_untagged']} | {g} |")
    L += ['', '## Measurement card', '',
          '- **Truth:** none of its own. The plan − whole gains are the two results files\': the clippings on '
          'W46.layout-photo-newspapers\' provisional model-agreed truth (Mac PaddleOCR-VL 1.6 4-bit), the 96 on the '
          'owner\'s adjudicated truth (GLM-OCR on Sherlock, layout-photo.md). Readers differ, so gains are compared by sign.',
          '- **Selection:** the clippings are W46.newspaper-photo-truth\'s draw; the 96\'s pages are those whose truth kind '
          'is printed or that carry the Clippings tag (ocr-truth pages.tsv). No tested route chose a page; no ABBYY text.',
          '- **Comparison:** the app\'s own measure (§11) on each image as the app loads it, its camera tags read from '
          'the file, its Finder tags from the truth set\'s record; called with and without those tags.',
          '- **Noise:** Vision is deterministic on one Mac; the cuts are fitted on these pages (in-sample), so a balanced '
          'accuracy here is an upper bound on what the cut would do on new pages.',
          '- **Scope:** the gate\'s signals only. Whether to change the gate, and whether a clipping should go through a '
          'plan in the app, is an app change for a separate item (outside the Closed Beta freeze list).', '']
    return '\n'.join(L) + '\n'


def verdict(s: dict) -> str:
    b = s['rule']['best']
    return (f"- **Verdict.** The gate reads these clippings whole for two reasons, in order: the owner's Clippings tag "
            f"(every page), then the column rule's 200-line floor. A loosened rule ({b['lines']} lines, widest lines under "
            f"{b['width']:.2f}) plus letting a tagged page take the newspaper shape test is the candidate; it is an app "
            "change (NewspaperPagePlan.usesRegions, PageKind.detect's tag precedence, Recogniser's column rule shared with "
            "the engine), outside the Closed Beta freeze, and fitted in-sample on provisional truth. Filed for 1.1 as "
            "W52.newspaper-clipping-column-gate, to be re-fitted on the human-checked photographs "
            "(blocked on W46.newspaper-recheck-human).")


def cmd_report(_):
    s = summarise()
    OUT_JSON.write_text(json.dumps(s, indent=1) + '\n')
    OUT_MD.write_text(render(s))
    print(OUT_MD.read_text())


def self_test():
    assert best_cut([1, 2, 3], [7, 8, 9])[2] == 1.0 and best_cut([1, 2, 3], [7, 8, 9])[1] is False
    assert best_cut([5, 6], [1, 2])[1] is True
    r = {'classifier': 'printed', 'engine_newspaper': True, 'call': 'clippings', 'untagged': 'newspapers',
         'lines': 250, 'wideW': 0.15}
    assert gate(r, True) == 'Clippings tag' and gate(r, False) == 'regions' and shape_reason(r) == 'columns'
    assert gate({**r, 'classifier': 'forms'}, False) == 'classifier: forms'
    assert shape_reason({'lines': 120, 'wideW': 0.15}) == 'narrow, too few lines'
    assert shape_reason({'lines': 700, 'wideW': 0.5}) == 'lines >= 600'
    assert median([3, 1, 2]) == 2 and median([1, 2, 3, 4]) == 2.5
    print('self-test passed')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    for c in ('list', 'run', 'report', 'self-test'):
        sub.add_parser(c)
    a = ap.parse_args()
    {'list': cmd_list, 'run': cmd_run, 'report': cmd_report, 'self-test': lambda _: self_test()}[a.cmd](a)


if __name__ == '__main__':
    main()
