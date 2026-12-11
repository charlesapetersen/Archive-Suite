#!/usr/bin/env python3
"""W46.newspaper-whole-27b-tiles: the whole-page newspaper flag (3 x 3 Vision tiles, cut 0.20) on Qwen3.6 27B's own readings.

  bash ArchiveProcessor/scripts/segbench/read_l9_27b_app.sh --paid     # the reading (paid, a few cents; its header)
  uv run --offline --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy --with pillow \
      python ArchiveProcessor/scripts/segbench/post_read_flag_newspaper_whole_27b.py

W49.proc-read-flag-newspaper-whole-app shipped one tile cut for every whole-page reader, but no Qwen3.6 27B reading of the
15 L9 scans was on this Mac, and that is the reader that reads every newspaper whole. `read_l9_27b_app.sh` read them
once through the app's own Process Files pipeline on the deployed route (OpenRouter qwen/qwen3.6-27b pinned to
chutes/fp8, the app's prompt and image preparation, NewspaperWholeReader) and kept the run's recovery journal, which
holds each page's OCRResult as the app kept it, its newspaperReadWhole mark and the app's own read-poorly flag.

This scores each reading against the truth (strict NES, poor under 0.70, as in post_read_flag_newspaper_whole_app.py),
runs the app's tile text from W49.proc-read-flag-newspaper-whole-app (its app-tiles.json, the app's
ReadQualityDisagreement.tileVisionText on the same frozen scans) against it at 0.20 by NewsBench's bag-of-words F1, and
reports the false alarms among good readings, the poor caught, the scorable pages, and any route mismatch: a page the
app did not mark as a newspaper read whole (so the app runs no tile check on it), a failed reading, or an in-run flag
that disagrees with the recomputed one. The bench's PIL tiles are reported beside the app's. If good readings go over 5%
flagged the item asks the owner rather than change the cut (owner, 2026-11-18). No network or money here.
Writes score-only files: segbench-results/post-read-flag-newspaper-whole-27b.{md,json}.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / 'corpus')]
import post_read_flag as F                        # noqa: E402
import post_read_flag_newspaper as N              # noqa: E402
import post_read_flag_newspaper_whole as W        # noqa: E402
import post_read_flag_newspaper_whole_app as A    # noqa: E402

DIR = N.CACHE / 'read-flag-newspaper-whole-27b'
JOURNAL = DIR / 'journal.json'
CUT = A.CUT
OUT_MD = N.RESULTS / 'post-read-flag-newspaper-whole-27b.md'
OUT_JSON = N.RESULTS / 'post-read-flag-newspaper-whole-27b.json'
# The OpenRouter key's usage read just before and after the run (`/api/v1/key`, 2026-12-11 04:17 and 04:34): an upper
# bound on the run's spend, since another session on the key would add to it. The app's own estimate is estimate.txt.
SPEND = {'before': 20.894559738, 'after': 21.090510126}
ORDER_ONLY = 0.85   # a poor reading with at least this bag-of-words F1 against the truth has its words, out of order


def readings():
    """Each L9 page's reading from the run's journal, keyed by the scan's stem."""
    j = json.loads(JOURNAL.read_text())
    files = [Path(u.removeprefix('file://')).stem for u in j['fileURLs']]
    out = {}
    for k, r in j['completedResults'].items():
        out[files[int(k)]] = r
    return j, out


def failure(message):
    """The app's failure message as a short reason; a reply cut off at the output limit is `length`, as the API says."""
    if not message:
        return 'no reading'
    return 'length: the reply was cut off at the output limit' if 'cut off' in message else message


def report():
    import ocr_panel_score as S
    import ocr_scorers as O
    ill = re.compile(r'\[illegible\]', re.I)
    j, got = readings()
    app = {Path(a['image']).stem: a for a in json.loads(A.APP_TILES.read_text())}
    rows = []
    for p in N.l9_pages():
        truth = (N.FROZEN / 'L9' / f'{p}.txt').read_text()
        r = got.get(p) or {}
        text = r.get('text')
        ok = text is not None and bool(text.strip())
        v = (app.get(p) or {}).get('text')
        bench_v = W.partner_texts(p)['tiles 3x3']
        nes = S.score(truth, text, 'L9')['nes'] if ok else 0.
        bow_truth = O.newsbench(ill.sub(' ', truth), ill.sub(' ', text))['bowF1'] if ok else 0.
        if not ok or v is None:
            risk = bench_risk = F.FAILED
        else:
            risk = 1. if not v.strip() else 1 - O.newsbench(v, text)['bowF1']
            bench_risk = 1. if not bench_v.strip() else 1 - O.newsbench(bench_v, text)['bowF1']
        flag = r.get('readPoorly') or None
        pdf = next((t for t in (DIR / 'pdf-text').glob(f'{p}*.txt')), None) if (DIR / 'pdf-text').exists() else None
        rows.append({'page': p, 'in_journal': p in got, 'ok': ok, 'scorable': ok and v is not None,
                     'chars': len(text or ''), 'nes': nes, 'bowf1': bow_truth, 'poor': nes < F.POOR,
                     'risk': risk, 'bench_risk': bench_risk,
                     'error': None if ok else failure(r.get('error') or r.get('errorMessage')),
                     'order_only': ok and nes < F.POOR and bow_truth >= ORDER_ONLY,
                     'pdf_bowf1': O.newsbench(text, pdf.read_text())['bowF1'] if ok and pdf else None,
                     'read_whole_mark': bool(r.get('newspaperReadWhole')),
                     'app_flag': flag is not None and flag.get('reader') == 'newspaper read whole',
                     'app_disagreement': flag and flag.get('disagreement'),
                     'app_flag_reader': flag and flag.get('reader'),
                     'model': r.get('modelID') or (r.get('route') if isinstance(r.get('route'), str) else None)})
    scored = [r for r in rows if r['scorable']]

    def tally(sub, key='risk'):
        return F.rates(F.counts([r[key] for r in sub], [r['poor'] for r in sub], [r['nes'] for r in sub], CUT))
    pooled, bench = tally(scored), tally(scored, 'bench_risk')
    good = [r for r in scored if not r['poor']]
    marked = [r for r in scored if r['read_whole_mark']]
    flag_mismatch = [r['page'] for r in marked if r['app_flag'] != (r['risk'] >= CUT)]
    res = {'cut': CUT, 'model': j['model'].get('id'), 'pages': len(rows), 'in_journal': sum(r['in_journal'] for r in rows),
           'answered': sum(r['ok'] for r in rows), 'scored': len(scored), 'poor': sum(r['poor'] for r in scored),
           'pooled': pooled, 'bench_tiles': bench,
           'within_ceiling': pooled['false_alarms'] <= F.CEILING * pooled['good'],
           'max_good_risk': max((r['risk'] for r in good), default=None),
           'min_poor_risk': min((r['risk'] for r in scored if r['poor']), default=None),
           'mean_nes': sum(r['nes'] for r in scored) / len(scored) if scored else None,
           'read_whole_marked': len(marked), 'not_marked': [r['page'] for r in scored if not r['read_whole_mark']],
           'app_flags': sum(r['app_flag'] for r in rows), 'flag_mismatch': flag_mismatch,
           'changed_flags': sum((r['risk'] >= CUT) != (r['bench_risk'] >= CUT) for r in scored),
           'failed': {r['page']: r['error'] for r in rows if not r['ok']},
           'order_only_poor': [r['page'] for r in scored if r['order_only']],
           'pdf_agreement_min': min((r['pdf_bowf1'] for r in rows if r['pdf_bowf1'] is not None), default=None),
           'status': (DIR / 'status.txt').read_text().strip() if (DIR / 'status.txt').exists() else None,
           'estimate': (DIR / 'estimate.txt').read_text().strip() if (DIR / 'estimate.txt').exists() else None,
           'spend': round(SPEND['after'] - SPEND['before'], 4),
           'rows': rows}
    OUT_JSON.write_text(json.dumps(res, indent=1).replace('Infinity', 'null') + '\n')
    OUT_MD.write_text(render(res))
    print(json.dumps({k: v for k, v in res.items() if k != 'rows'}, indent=1, default=str))


def render(r):
    p, b = r['pooled'], r['bench_tiles']
    f = lambda x, d=3: '—' if x is None or x == F.FAILED else f'{x:.{d}f}'  # noqa: E731
    L = ['# W46.newspaper-whole-27b-tiles: the whole-page newspaper flag on Qwen3.6 27B\'s own readings', '',
         'Generated by `scripts/segbench/post_read_flag_newspaper_whole_27b.py` (the method is its docstring); every figure '
         'is in `post-read-flag-newspaper-whole-27b.json`. The readings came from one paid run of the app\'s own Process '
         'Files pipeline (`read_l9_27b_app.sh`: OpenRouter `qwen/qwen3.6-27b` pinned to chutes/fp8, the app\'s prompt and '
         'image preparation, no tagging), copied from the run\'s recovery journal; the tile text is the app\'s, from '
         'W49.proc-read-flag-newspaper-whole-app.', '',
         '## What this says', '',
         f"- **Qwen3.6 27B on the deployed route.** {r['answered']} of {r['pages']} scans answered and {r['scored']} are "
         f"scorable against the app's tile text; mean strict NES {f(r['mean_nes'])}, {r['poor']} poor (under {F.POOR:.2f}).",
         f"- **The cut at {r['cut']:.2f} on the app's tiles.** It flags {A._cell(p, False)} good readings and catches "
         f"{A._cell(p)} poor. The ceiling is 5% of the good readings; "
         + ('it holds.' if r['within_ceiling'] else '**it does not hold; the owner is asked in the Daemon Report rather '
            'than the cut changed (2026-11-18 withholding rule).**')
         + f" The largest good reading's risk is {f(r['max_good_risk'])}"
         + (f", the smallest poor reading's {f(r['min_poor_risk'])}." if r['min_poor_risk'] is not None else '.'),
         f"- **Against the bench's tiles.** The bench's PIL tiles give {A._cell(b, False)} good flagged and {A._cell(b)} "
         f"poor caught; {r['changed_flags']} readings change sides of the cut.",
         f"- **The route in the app.** {r['read_whole_marked']} of {r['scored']} scorable readings carry the app's "
         "newspaper-read-whole mark (the page-kind classifier called them newspapers), so the app ran its tile check on them"
         + (f"; not marked, so not checked in the app: {', '.join(r['not_marked'])}" if r['not_marked'] else '')
         + f". The app's own run flagged {r['app_flags']} page(s); "
         + ('every in-run decision matches the recomputed one on the app\'s tiles.' if not r['flag_mismatch']
            else f"in-run decisions differ from the recomputed ones on {', '.join(r['flag_mismatch'])}."),
         f"- **What the cut misses.** " + (f"The poor reading{'s' if len(r['order_only_poor']) > 1 else ''} "
         f"{', '.join(r['order_only_poor'])} keep{' their' if len(r['order_only_poor']) > 1 else 's its'} words (bag-of-words "
         f"F1 against the truth at least {ORDER_ONLY}) in the wrong order, which an order-free comparison cannot see, the "
         "known limit of the tile check." if r['order_only_poor'] else 'No poor reading keeps its words out of order.'),
         f"- **Failed pages.** {len(r['failed'])} of {r['pages']} scans gave no reading: "
         + '; '.join(f'{k} ({v})' for k, v in r['failed'].items())
         + ". The app reports these as failed pages (the run's marker: \"" + (r['status'] or '?') + "\"), so they get no "
         "warning but no silent bad text either; the reading's limit is the app's 8,192 output tokens.",
         f"- **The run.** The app's journal and its PDFs' text pages agree (bag-of-words F1 at least "
         f"{f(r['pdf_agreement_min'])}; the PDF adds a header and line breaks). OpenRouter's key usage rose ${r['spend']:.2f} "
         "over the run (an upper bound) against the app's pre-run estimate (`" + (r['estimate'] or '').split('\t')[2]
         + "`). Writing the PDFs of this Debug build took 40-90 s for each long page, almost all in the text layer's "
         "word alignment (`Recogniser.alignedReading`, by a `sample`); a Release build's time was not measured.", '',
         '## Each scan', '',
         '| page | chars | strict NES | bag-of-words F1 vs truth | risk (app tiles) | risk (bench tiles) | read-whole mark | flagged in the run |',
         '|---|---:|---:|---:|---:|---:|---|---|']
    for x in r['rows']:
        L.append(f"| {x['page']} | {x['chars']} | {f(x['nes'])} | {f(x['bowf1'])} | {f(x['risk'])} | "
                 f"{f(x['bench_risk'])} | {'yes' if x['read_whole_mark'] else 'no'} | "
                 f"{'yes' if x['app_flag'] else ('other: ' + x['app_flag_reader'] if x['app_flag_reader'] else 'no')} |")
    L += ['', CARD.strip()]
    return '\n'.join(L) + '\n'


CARD = '''
## Measurement card

- **Truth.** The 15 L9 scans' Library of Congress By the People volunteer transcriptions (NewsBench), as in
  `post-read-flag-newspaper-whole.md`; 15 scanned newspaper pages, 14 from one collection (`mss34132`). The owner checked
  none of it; Qwen3.6 27B did not draft it.
- **Selection.** Every L9 scan, read once, none dropped for its result. The cut (0.20) and grid (3 x 3) were fixed by
  W49.proc-read-flag-newspaper-whole on the other twelve readers before this run, so this is the first check of the cut
  on a reader it was not chosen on.
- **Comparison.** The same scans, truth, scorer, poor line and tile text (the app's) as
  `post-read-flag-newspaper-whole-app.md`; the reading is the app's own deployed route, not a bench replica. FarmShare's
  earlier Qwen3.6 27B run (a different endpoint, scores only) is not compared.
- **Noise.** 15 readings, one per page and one run, so one false alarm among about a dozen good readings is about 8%;
  the reading was not repeated, and a reader's run-to-run variation on a page is not measured here.
- **Scope.** Scanned newspapers read whole by Qwen3.6 27B on OpenRouter's chutes/fp8 endpoint. Not measured: photographed
  newspapers (W46.newspaper-recheck-human), a page read whole because its kind was uncertain, other endpoints, and an
  order-poor reading, which an order-free check cannot see.
'''


if __name__ == '__main__':
    report()
