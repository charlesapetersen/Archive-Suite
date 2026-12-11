#!/usr/bin/env python3
"""W46.p22-newspaper-outside-lines: what the app should do with the Vision lines outside every newspaper region.

  python3 ops/autonomous/heavy-run.py run -- ArchiveProcessor/scripts/segbench/newspaper_outside_lines.sh
  python3 ops/autonomous/heavy-run.py run -- "$HOME/Library/Application Support/ArchiveSuite/VisionOCRKit/Runtime/bin/python3" \
      ArchiveProcessor/scripts/segbench/newspaper_outside_lines.py read
  uv run --offline --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy --with python-Levenshtein \
      python ArchiveProcessor/scripts/segbench/newspaper_outside_lines.py score

The app's fixed partition (W46.layout-partition-fix) reads each region, then the Vision lines no region touches as
small crops of their own, after every region. On the 15 L9 scans and the 19 photographed clippings
(W46.layout-photo-newspapers' pp plans), with the app's shipped Mac reader (PaddleOCR-VL 1.6 4-bit, the bench's
saved reads; only the merged crops are new reads), the arms are assembled end to end as
NewspaperPageReader.combine does (texts joined in order; a failed request reads the page whole):
  shipped      the regions, then the outside crops' reads (what the app ships).
  none         the regions alone (the partition-fix item's descriptive no-outside row).
  vision       the regions, then the outside lines' own Vision text, no read (the app already holds it).
  merged       the outside lines merged into the nearest read region: that region's crop is re-composed with them
               as its own lines (newspaper_outside_lines.swift) and read again; no outside crops.
  vision-near  the outside lines' Vision text placed right after its nearest region's read (descriptive).
  crop-near    the outside crops' reads placed right after their nearest region (descriptive).
Each arm is paired with shipped. The outside groups, their Vision text and nearest region are re-derived by the Swift
tool from the saved plans and checked against every saved crop's size; a page that fails the check stops the run.

Measures: L9 against its published transcriptions, as layout_partition_fix_score.py (strict NES, order-free F1,
missed and added words per 100); clippings against W46.layout-photo-newspapers' provisional two-drafter truth (strict
NES, recall and precision of the bag of words), the same functions as that item. Score-only outputs:
segbench-results/newspaper-outside-lines.{md,json}. No network, no money.
"""
from __future__ import annotations

import argparse
import json
import os
import statistics as st
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / 'corpus')]

CACHE = Path(os.environ.get('ARCHIVE_BENCH_CACHE', Path.home() / 'Library/Caches/ArchiveSuiteRehearsal'))
WORK = CACHE / 'newspaper-outside-lines'
L9 = CACHE / 'layout-partition-score'
PH = CACHE / 'layout-photo-newspapers'
RES = HERE.parents[1] / 'segbench-results'
OUT = RES / 'newspaper-outside-lines'
ARMS = ('shipped', 'none', 'vision', 'merged', 'vision-near', 'crop-near')
NAMES = {'shipped': 'shipped: outside crops read, after every region',
         'none': 'no outside lines (regions only)',
         'vision': 'outside lines as their Vision text, after every region',
         'merged': 'outside lines merged into the nearest region, re-read',
         'vision-near': 'Vision text placed after its nearest region',
         'crop-near': 'outside crop reads placed after their nearest region'}
SETS = ('l9', 'clippings')
# Each arm against shipped, then the leading candidates against each other.
PAIRS = [(a, 'shipped') for a in ARMS if a != 'shipped'] + [('merged', 'vision-near'), ('vision-near', 'none'),
                                                         ('merged', 'none')]


def outside(st_: str, pid: str) -> dict:
    return json.loads((WORK / st_ / pid / 'outside.json').read_text())


def plan_dir(st_: str, pid: str) -> Path:
    return L9 / 'plans' / pid if st_ == 'l9' else PH / 'plans' / 'pp' / pid


def plan_reads(st_: str, pid: str) -> list[dict]:
    d = L9 / 'reads' / 'partition' / pid if st_ == 'l9' else PH / 'reads' / 'pp' / pid
    recs = [json.loads(p.read_text()) for p in sorted(d.glob('*.json'))]
    names = json.loads((plan_dir(st_, pid) / 'plan.json').read_text())['images']
    assert [r['source'] for r in recs] == names, (st_, pid)
    return recs


def whole_reads(st_: str, pid: str) -> list[dict]:
    d = L9 / 'reads' / 'whole' / pid if st_ == 'l9' else PH / 'reads' / 'whole' / pid
    return [json.loads(p.read_text()) for p in sorted(d.glob('*.json'))]


def page_ids(st_: str) -> list[str]:
    tsv = WORK / f'{st_}.tsv'
    return [line.split('\t')[0] for line in tsv.read_text().splitlines() if line.strip()]


# --- reading the merged crops (the app's runtime python) -----------------------------------------------------------

def cmd_read(_):
    import layout_partition_read as L
    os.environ.update(HF_HOME=str(L.MODELS), HF_HUB_OFFLINE='1', HF_HUB_DISABLE_TELEMETRY='1')
    import mlx.core as mx
    from mlx_vlm import load, stream_generate
    from mlx_vlm.prompt_utils import apply_chat_template
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    mx.set_cache_limit(256 * 2**20)
    t0 = time.time()
    model, processor = load(L.REPO, trust_remote_code=True)
    print(f'loaded in {time.time() - t0:.1f} s', flush=True)
    prompt = apply_chat_template(processor, model.config, L.PROMPT, num_images=1)
    tmp = Path(tempfile.mkdtemp(prefix='nol-'))
    for st_ in SETS:
        for pid in page_ids(st_):
            o = outside(st_, pid)
            out = WORK / 'reads' / st_ / pid
            out.mkdir(parents=True, exist_ok=True)
            for m in o['merged']:
                dest = out / (Path(m['image']).stem + '.json')
                if dest.exists():
                    continue
                src = WORK / st_ / pid / m['image']
                im = Image.open(src).convert('RGB')
                size = list(im.size)
                im.thumbnail((L.MAX_SIDE, L.MAX_SIDE), Image.LANCZOS)
                shown = tmp / 'image.png'
                im.save(shown)
                started, piece, last, cut, error = time.time(), [], None, '-', None
                try:
                    for r in stream_generate(model, processor, prompt, image=[str(shown)], max_tokens=L.CROP_TOKENS,
                                             temperature=0.0):
                        piece.append(r.text); last = r
                        if time.time() - started > L.SECONDS:
                            cut = 'seconds'; break
                except Exception as e:   # a failed request is a result, as the app counts it
                    error = repr(e)
                gen = getattr(last, 'generation_tokens', 0)
                if cut == '-' and last is not None and gen >= L.CROP_TOKENS:
                    cut = 'max_tokens'
                rec = {'set': st_, 'page': pid, 'source': m['image'], 'region': m['region'], 'size': size,
                       'shown': list(im.size), 'max_tokens': L.CROP_TOKENS, 'text': ''.join(piece), 'cut': cut,
                       'error': error, 'seconds': round(time.time() - started, 2), 'gen_tokens': gen,
                       'mlx_peak_gb': round(mx.get_peak_memory() / 2**30, 2)}
                part = dest.with_suffix('.part')
                part.write_text(json.dumps(rec))
                part.replace(dest)
            print(f'{st_} {pid}: {len(o["merged"])} merged crops, {time.time() - t0:.0f} s', flush=True)


# --- assembling the arms -------------------------------------------------------------------------------------------

def arms(st_: str, pid: str) -> dict[str, dict]:
    """Each arm's request list for one page: [{'text', 'cut', 'error', 'seconds'}], in the order the text is joined."""
    o = outside(st_, pid)
    # Every outside frame must equal its saved crop. A region frame may differ by a pixel (Vision's line boxes vary
    # by a fraction between runs), but never on a region the merged arm re-composes.
    targets = {m['region'] for m in o['merged']}
    for bad in o['mismatched']:
        name, *dims = bad.split(' ')
        assert name.startswith('region-') and name not in targets and len(dims) == 3, (st_, pid, bad)
        (w1, h1), (w2, h2) = (map(int, d.split('x')) for d in (dims[0], dims[2]))
        assert abs(w1 - w2) <= 1 and abs(h1 - h2) <= 1, (st_, pid, bad)
    recs = plan_reads(st_, pid)
    regions = [r for r in recs if not r['source'].startswith('outside')]
    crops = {r['source']: r for r in recs if r['source'].startswith('outside')}
    assert sorted(crops) == sorted(g['image'] for g in o['outside']), (st_, pid)
    vis = {g['image']: {'text': g['text'], 'cut': '-', 'error': None, 'seconds': 0., 'vision': True}
           for g in o['outside']}
    near: dict[str, list[str]] = {}
    for g in o['outside']:
        near.setdefault(g['nearest'], []).append(g['image'])
    merged = {}
    for m in o['merged']:
        merged[m['region']] = json.loads((WORK / 'reads' / st_ / pid / (Path(m['image']).stem + '.json')).read_text())
    # A group with no read region to join (none on these pages) stays where the app reads it, after the regions.
    orphan = [g['image'] for g in o['outside'] if g['nearest'] is None]

    def placed(extra):
        out = []
        for r in regions:
            out.append(r)
            out += [extra[n] for n in near.get(r['source'], [])]
        return out + [extra[n] for n in orphan]

    return {'shipped': recs, 'none': regions,
            'vision': regions + [vis[g['image']] for g in o['outside']],
            'merged': [merged.get(r['source'], r) for r in regions] + [crops[n] for n in orphan],
            'vision-near': placed(vis), 'crop-near': placed(crops)}


def stitch(recs: list[dict]) -> str:
    return '\n\n'.join(r['text'].strip() for r in recs if r['text'].strip())


def rows() -> list[dict]:
    import layout_partition_score as P
    import layout_photo_newspapers as PN
    import ocr_panel_score as S
    # L9's published transcriptions, beside each frozen page image (the frozen 895 copy, as
    # post_read_flag_newspaper.py reads them).
    images9 = dict(line.split('\t') for line in (L9 / 'pages.tsv').read_text().splitlines() if line.strip())
    truthc = {p['id']: PN.provisional(p) for p in PN.compare()['pages']}
    out = []
    for st_ in SETS:
        for pid in page_ids(st_):
            o = outside(st_, pid)
            whole = whole_reads(st_, pid)
            for arm, recs in arms(st_, pid).items():
                errors = sum(1 for r in recs if r['error'])
                used = recs + whole if errors else recs
                text = stitch(whole if errors else recs)
                row = {'set': st_, 'arm': arm, 'page': pid, 'requests': sum(1 for r in used if not r.get('vision')),
                       'errors': errors, 'caps': sum(1 for r in recs if r['cut'] != '-'),
                       'seconds': sum(r['seconds'] for r in used), 'fallback': bool(errors),
                       'outside_groups': len(o['outside']), 'outside_lines': sum(g['lines'] for g in o['outside']),
                       'merged_regions': len(o['merged']), 'vision_lines': o['vision_lines']}
                if st_ == 'l9':
                    row.update(P.page_scores(Path(images9[pid]).with_suffix('.txt').read_text(), text))
                else:
                    t = truthc[pid]
                    row.update(nes=S.score(t['text'], text)['nes'], **PN.bag_measures(t, text))
                out.append(row)
    return out


MEASURES = {'l9': [('nes', 'strict NES, in order', True, 100), ('bowf1', 'order-free bag-of-words F1', True, 100),
                   ('missed', 'missed words per 100 truth words', False, 1),
                   ('added', 'added words per 100 truth words', False, 1)],
            'clippings': [('nes', 'strict NES against the agreed text', True, 100),
                          ('recall', 'recall of the agreed words', True, 100),
                          ('precision', 'precision against either draft', True, 100)]}
FLOOR = 0.49   # points: ocr-rerun-noise.md's floor, as layout_partition_score.py


def pair(rr, st_, a, b, m, higher, scale):
    import ocr_panel_score as S
    x = {r['page']: r[m] for r in rr if r['set'] == st_ and r['arm'] == a}
    y = {r['page']: r[m] for r in rr if r['set'] == st_ and r['arm'] == b}
    pages = sorted(x)
    d = S.paired([scale * x[p] for p in pages], [scale * y[p] for p in pages])
    d.update(a=scale * st.mean(x.values()), b=scale * st.mean(y.values()),
             a_wins=sum((x[p] > y[p]) == higher and x[p] != y[p] for p in pages),
             b_wins=sum((x[p] < y[p]) == higher and x[p] != y[p] for p in pages))
    tie = d['lo'] <= 0 <= d['hi'] or abs(d['delta']) < FLOOR
    d['verdict'] = 'tie' if tie else (a if (d['delta'] > 0) == higher else b)
    return d


def cmd_score(_):
    rr = rows()
    summary = {}
    for st_ in SETS:
        mine = [r for r in rr if r['set'] == st_]
        ship = [r for r in mine if r['arm'] == 'shipped']
        arms_ = {}
        for arm in ARMS:
            a = [r for r in mine if r['arm'] == arm]
            arms_[arm] = {'pages': len(a), 'requests': sum(r['requests'] for r in a),
                          'errors': sum(r['errors'] for r in a), 'pages_capped': sum(1 for r in a if r['caps']),
                          'fallbacks': sum(r['fallback'] for r in a), 'seconds': sum(r['seconds'] for r in a),
                          **{m: sc * st.mean(r[m] for r in a) for m, _, _, sc in MEASURES[st_]}}
        comps = {m: {f'{a} − {b}': pair(rr, st_, a, b, m, hi, sc) for a, b in PAIRS}
                 for m, _, hi, sc in MEASURES[st_]}
        summary[st_] = {'pages': len(ship), 'pages_with_outside': sum(1 for r in ship if r['outside_groups']),
                        'outside_groups': sum(r['outside_groups'] for r in ship),
                        'outside_lines': sum(r['outside_lines'] for r in ship),
                        'merged_regions': sum(r['merged_regions'] for r in ship),
                        'vision_lines': sum(r['vision_lines'] for r in ship), 'arms': arms_, 'comparisons': comps}
    v = summary['l9']['comparisons']['nes']['vision − shipped']
    verdict = {'vision_clears_interval_l9': v['lo'] > 0 and v['delta'] >= FLOOR}
    OUT.with_suffix('.json').write_text(json.dumps({'sets': summary, 'verdict': verdict,
                                                    'rows': rr}, indent=1) + '\n')
    OUT.with_suffix('.md').write_text(render(summary, verdict))
    print(OUT.with_suffix('.md').read_text())


def findings(s: dict, verdict: dict) -> list[str]:
    def d(st_, key, m='nes'):
        x = s[st_]['comparisons'][m][key]
        return f"{x['delta']:+.1f} [{x['lo']:+.1f}, {x['hi']:+.1f}]"

    def w(st_, key, m='nes'):
        x = s[st_]['comparisons'][m][key]
        return f"{x['a_wins']} / {x['b_wins']}"
    l9, cl = s['l9'], s['clippings']
    a = lambda st_, arm, m='nes': f"{s[st_]['arms'][arm][m]:.1f}"
    return [
        f"- **The Vision text in place of the outside crops, where the app puts them now, is a tie.** On the 15 L9 scans "
        f"it scores {a('l9', 'vision')} strict NES against {a('l9', 'shipped')} for the shipped crops, "
        f"{d('l9', 'vision − shipped')}, and misses as few words ({a('l9', 'vision', 'missed')} against "
        f"{a('l9', 'shipped', 'missed')} per 100); on the clippings {d('clippings', 'vision − shipped')}. The predeclared "
        f"test (the Vision-text arm clears the interval) is **{'met' if verdict['vision_clears_interval_l9'] else 'not met'}**. "
        f"It saves the {l9['arms']['shipped']['requests'] - l9['arms']['vision']['requests']} outside-crop requests "
        f"({l9['arms']['shipped']['seconds'] - l9['arms']['vision']['seconds']:.0f} s of reading on L9).",
        f"- **Where the outside text goes is what costs the order, not who reads it.** Placed right after its nearest "
        f"region instead of after every region, the Vision text gains {d('l9', 'vision-near − shipped')} on L9 "
        f"({w('l9', 'vision-near − shipped')} pages) and the crop reads gain {d('l9', 'crop-near − shipped')}; the "
        f"Vision text near its region keeps the words dropping the lines loses ({a('l9', 'vision-near', 'missed')} "
        f"against {a('l9', 'none', 'missed')} missed per 100, {d('l9', 'vision-near − none', 'missed')}) and ties "
        f"dropping them on strict NES ({d('l9', 'vision-near − none')}). On the clippings it is a tie with the shipped "
        f"crops, {d('clippings', 'vision-near − shipped')}.",
        f"- **Merging the lines into the nearest region and reading it again clears the interval on both sets, narrowly.** "
        f"L9 {d('l9', 'merged − shipped')} ({w('l9', 'merged − shipped')} pages), clippings "
        f"{d('clippings', 'merged − shipped')} ({w('clippings', 'merged − shipped')}); against the Vision text near its "
        f"region it ties on L9 ({d('l9', 'merged − vision-near')}) and leads on the clippings "
        f"({d('clippings', 'merged − vision-near')}), where three pages carry most of the gain (one is a shipped outside crop "
        f"that ran to its token cap). It changes {l9['merged_regions']} region crops on L9 and "
        f"{cl['merged_regions']} on the clippings, reads more pixels a crop, and on the one L9 page whose regions loop "
        f"(mss3413201819-6, which the kind gate reads whole) adds a capped crop: added words "
        f"{d('l9', 'merged − shipped', 'added')} per 100, a wide tie.",
        "- **Filed:** `W52.newspaper-outside-near`, behind the Closed Beta freeze (blocked on `W40.h4`): use the outside "
        "lines' own Vision text, placed after the nearest region's reading, in place of reading their crops. It is the "
        "arm that clears on L9 with no new reads and no new image, and is behind the shipped crops on no measure of either "
        "set; the merged crop "
        "is the stronger clipping result, recorded there as the alternative, but it adds a re-composed image and a "
        "read per merged region, and the clipping gain rests on three pages of a provisional truth.",
    ]


CARD = [
    '## Measurement card', '',
    "- **Truth.** L9: the published transcriptions, independent of every arm (the frozen 895's copies). Clippings: "
    "W46.layout-photo-newspapers' provisional truth, the text two blind drafts of different families agree on, disputed "
    "spans left out; no person checked it, so its levels are for comparing arms on the same pages. The owner checked "
    "nothing specific to this item.",
    "- **Selection.** The 15 frozen L9 pages and the 19 drafted clippings, the bench's draws, not chosen by any arm. The "
    "4 clippings whose plan falls back to the whole page (no quad or no region) have no outside lines and are left out; "
    "every arm reads them the same. No ABBYY text.",
    "- **Comparison.** One reader for every arm, the app's shipped Mac PaddleOCR-VL 1.6 4-bit, temperature 0, 2,048 px, "
    "4,096 tokens a crop, the app's prompt. The region and outside-crop reads are the saved ones of "
    "W46.layout-partition-fix and W46.layout-photo-newspapers (all 1,043 L9 reads match today's plan images in size); "
    "only the merged crops are new reads. The outside groups, their Vision text and nearest region are re-derived by "
    "`newspaper_outside_lines.swift` from the saved detector regions with VisionOCRKit's own Vision lines; every outside "
    "crop's size equals the app's saved one, every page's Vision line count equals its plan's, and one region frame "
    "(mss3413201819-6, not a merge target) is a pixel wider. Assembly is NewspaperPageReader.combine's: texts joined in "
    "order. The shipped arm reproduces the committed 78.7 strict NES. Both OCR sets: the owner's 96 has no newspaper "
    "page by its labels.",
    "- **Noise.** n = 15 and 15 pages, paired; one temperature-0 reading per arm; 95% page-bootstrap intervals and a "
    "paired permutation p; a gap under the 0.49-point rerun floor or an interval crossing 0 is a tie. L9 is almost all "
    "one Library of Congress collection, so its bootstrap is optimistic.",
    "- **Scope.** One small reader; larger readers unmeasured. Nearest region is the read region with the smallest "
    "rectangle gap to the group's lines; another placement rule is unmeasured. The bench loop has no repetition guard "
    "(the app's Mac route stops a repeating stream and re-reads once), so a capped crop counts here as read. The "
    "Vision text arm uses Vision's lines on the whole page, as the app holds them; the read-poorly flag's region "
    "comparison (W49.proc-read-flag-newspaper-app) is not re-measured.",
    '',
]


def render(s: dict, verdict: dict) -> str:
    def f(x):
        return f'{x:.1f}'
    lines = ['# W46.p22-newspaper-outside-lines — the outside Vision lines of newspaper pages, end to end', '',
             'Generated by `scripts/segbench/newspaper_outside_lines.py`. $0: the bench\'s saved reads of the app\'s',
             'shipped Mac reader (PaddleOCR-VL 1.6 4-bit), plus new reads of the merged crops only.', '',
             '## What this says', ''] + findings(s, verdict) + ['']
    for st_, title in (('l9', 'The 15 L9 scans'), ('clippings', 'The 19 photographed clippings')):
        x = s[st_]
        lines += [f'## {title}', '',
                  f"{x['pages']} pages, {x['pages_with_outside']} with outside lines: {x['outside_groups']} outside "
                  f"groups holding {x['outside_lines']} of {x['vision_lines']} Vision lines; merging them changes "
                  f"{x['merged_regions']} region crops.", '']
        ms = MEASURES[st_]
        lines += ['| arm | ' + ' | '.join(lab for _, lab, _, _ in ms) + ' | requests | capped pages | fallbacks | reading s |',
                  '|---|' + '---:|' * (len(ms) + 4)]
        for arm in ARMS:
            a = x['arms'][arm]
            lines.append(f'| {NAMES[arm]} | ' + ' | '.join(f(a[m]) for m, _, _, _ in ms)
                         + f" | {a['requests']:,} | {a['pages_capped']} | {a['fallbacks']} | {a['seconds']:,.0f} |")
        lines += ['']
        for m, lab, hi, _ in ms:
            lines += [f'### {lab}', '', '| pair | first | second | Δ [95%] | p | wins first / second | verdict |',
                      '|---|---:|---:|---:|---:|---:|---|']
            for k, d in x['comparisons'][m].items():
                lines.append(f"| {k} | {f(d['a'])} | {f(d['b'])} | {d['delta']:+.1f} [{d['lo']:+.1f}, {d['hi']:+.1f}] "
                             f"| {d['p']:.3f} | {d['a_wins']} / {d['b_wins']} | {d['verdict']} |")
            lines += ['']
    lines += CARD
    return '\n'.join(lines) + '\n'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('cmd', choices=('read', 'score'))
    a = ap.parse_args()
    {'read': cmd_read, 'score': cmd_score}[a.cmd](a)


if __name__ == '__main__':
    main()
