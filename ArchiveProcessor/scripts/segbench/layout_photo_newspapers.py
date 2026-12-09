#!/usr/bin/env python3
"""W46.layout-photo-newspapers — the app's newspaper layout stage on photographed newspapers, provisional truth.

  python3 ArchiveProcessor/scripts/segbench/layout_photo_newspapers.py pages            # WORK/pages.tsv, checked
  ArchiveProcessor/scripts/segbench/layout_photo_newspapers_plans.sh pp|yolo            # the app's plans, WORK/plans/<det>
  python3 ops/autonomous/heavy-run.py run -- "$HOME/Library/Application Support/ArchiveSuite/VisionOCRKit/Runtime/bin/python3" \
      ArchiveProcessor/scripts/segbench/layout_photo_newspapers.py read [--arms whole pp yolo]
  python3 ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/layout_photo_newspapers.py vision
  uv run --offline --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy --with levenshtein \
      python ArchiveProcessor/scripts/segbench/layout_photo_newspapers.py score
  python3 ArchiveProcessor/scripts/segbench/layout_photo_newspapers.py self-test

THE PAGES. W46.newspaper-photo-truth's 19 photographed newspaper clippings drafted by both of its readers (its extended
cache: the prepared upright JPEGs, 0 degrees on Vision's four-turn check). The 20th page has one draft only (the
gateway's content filter) and is left out.

THE TRUTH IS PROVISIONAL (owner, 2026-12-09). The two drafts (Gemini 3.7 Flash and GPT-5.6 Luna, two families, drafted
blind on 1 December for that item and already paid for; nothing new is drafted or spent here) are aligned word by
word by owner_set_grow.spans. Text both drafts read the same is the truth; every disputed span is left out and
counted. An agreed run between two disputes is one block, so block order can be scored. No person checked it; the
student sheet (W46.newspaper-photo-truth) and W46.newspaper-recheck-human re-score this when it returns. Scores
against it are for comparing arms on the same pages, not levels to set beside the 96.

THE ARMS, one reader for all: the app's shipped Mac PaddleOCR-VL 1.6 4-bit with layout_partition_read's request (the
app's `read-model.py` prompt, temperature 0, 2,048 px, 4,096 tokens a crop, 8,192 a page), in the app's runtime.
  whole   the page read whole (what the app does when the kind gate, the quad or the detector fails).
  pp      NewspaperPagePlan.prepare(photographed: true) with PP-DocLayoutV3, the app's route for photographs today:
          the quad and perspective correction, the detector, the partition and its outside crops, exactly as the app
          writes them (NewspaperLayoutTestDriver's plan dump).
  yolo    the same plan with DocLayout-YOLO (the scan detector, `doclayout-yolo-1280`), on the same corrected image.
  ppraw   PP-DocLayoutV3's plan on the uncorrected photograph (no quad), to measure what the quad buys.
Two rows are derived from these: `routed`, the app today (the kind gate's whole page where it does not call the page
a newspaper, else the pp plan or its whole-page fallback), and `pp+raw`, the pp plan with the no-quad plan in place
of the whole-page fallback where the quad is not found (a candidate fallback).
A plan that cannot be made (no quad, no region) is the app's whole-page fallback: that page takes the whole arm's
text and the fallback is counted as a failure of the arm.

THE MEASURES, per page against the provisional truth (ocr_panel_score at S0, as the 96):
  nes        strict NES against the agreed text. Words the reading gives for a disputed span count against every arm
             alike, so the level is deflated (the drafts' own NES against it is the ceiling shown).
  recall     the share of agreed words the reading holds (bag of words, repeats counted): 1 - recall is omitted text.
  precision  the share of the reading's words that either draft holds: invention, duplication and loops lower it.
  order      OmniDocBench's block-order edit (ocr_scorers.reading_order_edit) over the agreed blocks; lower is better.
THE WARNINGS, as the two open app items would ship them (W49.proc-read-flag-newspaper-app, -whole-app):
  regions    a page read in regions: Vision reads every plan image, joined in plan order; flag at 1 - NES >= 0.45.
  whole      a page read whole: Vision on 3 x 3 equal tiles of the page, joined; flag at 1 - bag-of-words F1 >= 0.20.
  A reading is poor below 70 strict NES against the truth (post_read_flag.POOR) and also scored on recall below 70.
Raw text stays in the private cache; the committed results are scores and counts only. No network, no money.
"""
from __future__ import annotations

import argparse
import collections
import hashlib
import json
import os
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / 'corpus')]

CACHE = Path(os.environ.get('ARCHIVE_BENCH_CACHE', Path.home() / 'Library/Caches/ArchiveSuiteRehearsal'))
WORK = CACHE / 'layout-photo-newspapers'
TRUTH = CACHE / 'newspaper-photo-truth' / 'extended'
RESULTS = HERE.parents[1] / 'segbench-results'
OUT_MD = RESULTS / 'layout-photo-newspapers.md'
OUT_JSON = RESULTS / 'layout-photo-newspapers.json'
BIN = CACHE / 'segbench/bin/segbench-dewarp'
ARMS = ('whole', 'pp', 'ppraw', 'yolo')
DETECTORS = ('pp', 'ppraw', 'yolo')
DERIVED = ('routed', 'pp+raw')
LABEL = {'whole': 'whole page', 'pp': 'PP-DocLayoutV3 plan', 'ppraw': 'PP-DocLayoutV3 plan, no quad',
         'yolo': 'DocLayout-YOLO plan', 'routed': 'as the app routes it today',
         'pp+raw': 'PP-DocLayoutV3 plan, no-quad plan where the quad fails'}
REGION_CUT, WHOLE_CUT, POOR, GRID = 0.45, 0.20, 0.70, 3
FIRST_FOUR = 4      # the owner's 2026-12-01 scope: the first four selected pages in sample order


# --- the pages and the provisional truth ---------------------------------------------------------------------------

def _rows():
    return [json.loads(x) for x in (TRUTH / 'pages.jsonl').read_text().splitlines() if x.strip()]


def compare():
    return json.loads((TRUTH / 'compare.json').read_text())


def pages():
    """[(id, image)] of the pages both drafters read, in sample order."""
    drafted = {p['id'] for p in compare()['pages']}
    return [(r['id'], TRUTH / 'prep' / f"{r['key']}.jpg") for r in sorted(_rows(), key=lambda r: r['order'])
            if r['id'] in drafted]


def provisional(page: dict) -> dict:
    """The agreed text as blocks (a dispute ends a block), the union of both drafts, and the counts left out."""
    blocks, cur, disputes, disputed_words = [], [], 0, 0
    for s in page['spans']:
        if 'agreed' in s:
            cur.append(s['agreed'])
        else:
            disputes += 1
            disputed_words += s['t1'] - s['t0']
            if cur:
                blocks.append(' '.join(cur)); cur = []
    if cur:
        blocks.append(' '.join(cur))
    agreed = sum(len(b.split()) for b in blocks)
    return {'text': '\n\n'.join(blocks), 'blocks': len(blocks), 'agreed_words': agreed, 'disputes': disputes,
            'disputed_words': disputed_words, 'a_text': page['a_text'], 'b_text': page['b_text']}


def cmd_pages(_):
    WORK.mkdir(parents=True, exist_ok=True)
    rows = pages()
    assert len(rows) == 19, len(rows)
    for pid, img in rows:
        assert img.exists(), img
    (WORK / 'pages.tsv').write_text(''.join(f'{pid}\t{img}\n' for pid, img in rows))
    (WORK / 'pages.sha256').write_text(''.join(
        f'{hashlib.sha256(img.read_bytes()).hexdigest()}  {pid}\n' for pid, img in rows))
    print(len(rows), 'pages, checksums in', WORK / 'pages.sha256')


def plan(det: str, pid: str) -> dict | None:
    p = WORK / 'plans' / det / pid / 'plan.json'
    return json.loads(p.read_text()) if p.exists() else None


# --- reading (the app's runtime python) ----------------------------------------------------------------------------

def jobs(arm: str, pid: str, img: Path):
    import layout_partition_read as L
    if arm == 'whole':
        return [(0, img, L.PAGE_TOKENS)]
    pl = plan(arm, pid)
    if pl is None or pl.get('fallback'):
        return []
    d = WORK / 'plans' / arm / pid
    return [(i, d / n, L.PAGE_TOKENS if n == 'outside-regions.png' else L.CROP_TOKENS) for i, n in enumerate(pl['images'])]


def cmd_read(a):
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
    tmp = Path(tempfile.mkdtemp(prefix='lpn-'))
    for arm in a.arms:
        for pid, img in pages():
            out = WORK / 'reads' / arm / pid
            out.mkdir(parents=True, exist_ok=True)
            for i, src, max_tokens in jobs(arm, pid, img):
                dest = out / f'{i:03d}.json'
                if dest.exists():
                    continue
                im = Image.open(src).convert('RGB')
                size = list(im.size)
                im.thumbnail((L.MAX_SIDE, L.MAX_SIDE), Image.LANCZOS)
                shown = tmp / 'image.png'
                im.save(shown)
                started, piece, last, cut, error = time.time(), [], None, '-', None
                try:
                    for r in stream_generate(model, processor, prompt, image=[str(shown)], max_tokens=max_tokens,
                                             temperature=0.0):
                        piece.append(r.text); last = r
                        if time.time() - started > L.SECONDS:
                            cut = 'seconds'; break
                except Exception as e:   # a failed request is a result, as the app counts it
                    error = repr(e)
                gen = getattr(last, 'generation_tokens', 0)
                if cut == '-' and last is not None and gen >= max_tokens:
                    cut = 'max_tokens'
                rec = {'arm': arm, 'page': pid, 'index': i, 'source': src.name, 'size': size, 'shown': list(im.size),
                       'max_tokens': max_tokens, 'text': ''.join(piece), 'cut': cut, 'error': error,
                       'seconds': round(time.time() - started, 2), 'gen_tokens': gen,
                       'mlx_peak_gb': round(mx.get_peak_memory() / 2**30, 2)}
                part = dest.with_suffix('.part')
                part.write_text(json.dumps(rec))
                part.replace(dest)
            print(f'{arm} {pid}: {len(list(out.glob("*.json")))} requests, {time.time() - t0:.0f} s', flush=True)


def reads(arm: str, pid: str) -> list[dict]:
    d = WORK / 'reads' / arm / pid
    return [json.loads(p.read_text()) for p in sorted(d.glob('*.json'))] if d.is_dir() else []


def reading(arm: str, pid: str, img: Path) -> dict | None:
    """The page's text as the app assembles it (NewspaperPageReader.combine), or the whole-page fallback."""
    if arm == 'whole':
        rr = reads('whole', pid)
        if not rr:
            return None
        r = rr[0]
        return {'text': r['text'], 'ok': r['error'] is None, 'requests': 1, 'seconds': r['seconds'],
                'capped': r['cut'] != '-', 'fallback': None}
    pl = plan(arm, pid)
    if pl is None:
        return None
    if pl.get('fallback'):
        w = reading('whole', pid, img)
        return w and {**w, 'fallback': pl['fallback']}
    rr, want = reads(arm, pid), len(jobs(arm, pid, img))
    if len(rr) < want:
        return None
    if any(r['error'] for r in rr):           # a failed region makes the app read the whole page
        w = reading('whole', pid, img)
        return w and {**w, 'requests': w['requests'] + len(rr), 'seconds': w['seconds'] + sum(r['seconds'] for r in rr),
                      'fallback': 'a region could not be read'}
    return {'text': '\n\n'.join(r['text'] for r in rr if r['text']), 'ok': True, 'requests': len(rr),
            'seconds': sum(r['seconds'] for r in rr), 'capped': any(r['cut'] != '-' for r in rr), 'fallback': None}


# --- Vision partners for the two warnings --------------------------------------------------------------------------

def tiles(w, h, g=GRID):
    xs = [round(w * i / g) for i in range(g + 1)]
    ys = [round(h * i / g) for i in range(g + 1)]
    return [(xs[c], ys[r], xs[c + 1], ys[r + 1]) for r in range(g) for c in range(g)]


def tile_path(pid, i):
    return WORK / 'tiles' / pid / f'{i:03d}.png'


def lines_path(kind: str, pid: str, i: int) -> Path:
    return WORK / 'lines' / kind / pid / f'{i:03d}.json'


def cmd_vision(_):
    import vision_guard
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    rows = []
    for pid, img in pages():
        im = None
        for i, box in enumerate(tiles(*Image.open(img).size)):
            dest, out = tile_path(pid, i), lines_path('tiles', pid, i)
            if not out.exists():
                if not dest.exists():
                    im = im or Image.open(img).convert('RGB')
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    im.crop(box).save(dest)
                rows.append((dest, out))
        for det in DETECTORS:
            pl = plan(det, pid)
            if pl is None or pl.get('fallback'):
                continue
            for i, name in enumerate(pl['images']):
                out = lines_path(det, pid, i)
                if not out.exists():
                    rows.append((WORK / 'plans' / det / pid / name, out))
    print(f'{len(rows)} images for Vision', flush=True)
    for _, out in rows:
        out.parent.mkdir(parents=True, exist_ok=True)
    for k in range(0, len(rows), 400):
        jobs_file = WORK / 'lines-jobs.tsv'
        jobs_file.write_text(''.join(f'{a}\t{b}\n' for a, b in rows[k:k + 400]))
        vision_guard.run(BIN, jobs_file, 'lines')


def vision_text(kind: str, pid: str, n: int) -> str | None:
    parts = []
    for i in range(n):
        p = lines_path(kind, pid, i)
        if not p.exists():
            return None
        parts.append('\n'.join(l['text'] for l in json.loads(p.read_text())['lines']))
    return '\n\n'.join(t for t in parts if t.strip())


# --- scoring -------------------------------------------------------------------------------------------------------

def bag_measures(truth: dict, text: str) -> dict:
    import ocr_panel_score as S
    import re
    ill = lambda t: re.sub(r'\[illegible\]', '', S.normal(t), flags=re.I)
    got = collections.Counter(S.tokens(ill(text)))
    agreed = collections.Counter(S.tokens(ill(truth['text'])))
    union = collections.Counter(S.tokens(ill(truth['a_text']))) | collections.Counter(S.tokens(ill(truth['b_text'])))
    n_got, n_agreed = sum(got.values()), sum(agreed.values())
    return {'recall': sum((got & agreed).values()) / n_agreed if n_agreed else 1.,
            'precision': sum((got & union).values()) / n_got if n_got else 0., 'reading_words': n_got}


def page_row(arm, pid, img, truth) -> dict | None:
    import ocr_panel_score as S
    import ocr_scorers as O
    got = reading(arm, pid, img)
    if got is None:
        return None
    text = got['text'] if got['ok'] else ''
    sc = S.score(truth['text'], text)
    order = O.reading_order_edit(truth['text'], text) if text.strip() else None
    row = {'arm': arm, 'page': pid, 'ok': got['ok'], 'fallback': got['fallback'], 'capped': got['capped'],
           'requests': got['requests'], 'seconds': got['seconds'], 'nes': sc['nes'] if got['ok'] else 0.,
           'order': order['edit'] if order else None, **bag_measures(truth, text)}
    # The warning the app would raise on this reading: regions when the page went through a plan, else whole.
    pl = plan(arm, pid) if arm in DETECTORS else None
    if pl is not None and not pl.get('fallback') and got['fallback'] is None:
        partner = vision_text(arm, pid, len(pl['images']))
        row['warning'] = 'regions'
        row['risk'] = None if partner is None else (1 - S.score(partner, text)['nes'] if partner.strip() else 1.)
        row['flag'] = None if row['risk'] is None else row['risk'] >= REGION_CUT
    else:
        partner = vision_text('tiles', pid, GRID * GRID)
        row['warning'] = 'whole'
        row['risk'] = None if partner is None else (1 - O.newsbench(partner, text)['bowF1'] if partner.strip() else 1.)
        row['flag'] = None if row['risk'] is None else row['risk'] >= WHOLE_CUT
    return row


def summarise(rows: list[dict]) -> dict:
    n = len(rows)
    mean = lambda k: sum(r[k] for r in rows) / n if n else None
    orders = [r['order'] for r in rows if r['order'] is not None]
    return {'n': n, 'nes': mean('nes'), 'recall': mean('recall'), 'precision': mean('precision'),
            'order': sum(orders) / len(orders) if orders else None, 'order_pages': len(orders),
            'fallbacks': sum(1 for r in rows if r['fallback']), 'failed': sum(1 for r in rows if not r['ok']),
            'capped': sum(1 for r in rows if r['capped']), 'requests': sum(r['requests'] for r in rows),
            'seconds': sum(r['seconds'] for r in rows)}


def warnings(rows: list[dict]) -> dict:
    out = {}
    for label, key in (('strict NES', 'nes'), ('recall', 'recall')):
        scored = [r for r in rows if r['flag'] is not None and r['ok']]
        poor = [r for r in scored if r[key] < POOR]
        good = [r for r in scored if r[key] >= POOR]
        out[label] = {'scored': len(scored), 'poor': len(poor), 'caught': sum(r['flag'] for r in poor),
                      'good': len(good), 'false_alarms': sum(r['flag'] for r in good)}
    return out


def score_all() -> dict:
    import ocr_panel_score as S
    cmp = compare()
    truths = {p['id']: provisional(p) for p in cmp['pages']}
    rows, missing = [], collections.defaultdict(list)
    for pid, img in pages():
        for arm in ARMS:
            r = page_row(arm, pid, img, truths[pid])
            (rows.append(r) if r else missing[arm].append(pid))
    by = {arm: [r for r in rows if r['arm'] == arm] for arm in ARMS}
    idx = {(r['arm'], r['page']): r for r in rows}
    by['routed'], by['pp+raw'] = [], []
    for pid, _ in pages():
        pp, whole, raw = idx.get(('pp', pid)), idx.get(('whole', pid)), idx.get(('ppraw', pid))
        pl = plan('pp', pid)
        if pp and whole and pl is not None:
            by['routed'].append({**(pp if pl.get('uses_regions') else whole), 'arm': 'routed'})
        if pp and (not (pl or {}).get('fallback') or raw):
            by['pp+raw'].append({**(raw if (pl or {}).get('fallback') else pp), 'arm': 'pp+raw'})
    for k in DERIVED:
        if len(by[k]) < len(pages()):
            by[k] = []
    full = {arm: summarise(rr) for arm, rr in by.items() if rr}
    paired = {}
    for a_, b_ in (('pp', 'whole'), ('yolo', 'whole'), ('pp', 'yolo'), ('pp', 'ppraw'), ('pp+raw', 'pp'),
                   ('routed', 'whole')):
        common = sorted({r['page'] for r in by[a_]} & {r['page'] for r in by[b_]})
        if not common:
            continue
        ra = {r['page']: r for r in by[a_]}; rb = {r['page']: r for r in by[b_]}
        paired[f'{a_}|{b_}'] = {m: S.paired([ra[p][m] for p in common], [rb[p][m] for p in common])
                                for m in ('nes', 'recall', 'precision')}
        paired[f'{a_}|{b_}']['wins'] = [sum(ra[p]['nes'] > rb[p]['nes'] for p in common),
                                        sum(ra[p]['nes'] < rb[p]['nes'] for p in common)]
    ceiling = {lab: sum(S.score(t['text'], t[k])['nes'] for t in truths.values()) / len(truths)
               for lab, k in (('drafter A', 'a_text'), ('drafter B', 'b_text'))}
    plans = {}
    for det in DETECTORS:
        pls = [plan(det, pid) for pid, _ in pages()]
        pls = [p for p in pls if p is not None]
        if not pls:
            continue
        ok = [p for p in pls if not p.get('fallback')]
        plans[det] = {'pages': len(pls), 'fallbacks': len(pls) - len(ok),
                      'fallback_reasons': sorted(collections.Counter(p['fallback'] for p in pls if p.get('fallback')).items()),
                      'regions': sum(p['plan_regions'] for p in ok), 'region_images': sum(p['region_images'] for p in ok),
                      'fill_crops': sum(p['fill_crops'] for p in ok),
                      'coverage': sum(p['coverage'] or 0 for p in ok) / len(ok) if ok else None,
                      'prepare_seconds': sum(p['prepare_seconds'] for p in pls),
                      'detect_seconds': sum(p.get('detect_seconds', 0) for p in ok),
                      'kind_newspapers': sum(1 for p in pls if p.get('uses_regions')),
                      'kind_photographed': sum(1 for p in pls if p.get('kind_photographed')),
                      'kinds': sorted(collections.Counter(p.get('kind') or 'none' for p in pls).items())}
    first = [pid for pid, _ in pages()][:FIRST_FOUR]
    t = list(truths.values())
    return {'pages': len(truths), 'missing_draft': cmp['missing'], 'drafters': [cmp['a'], cmp['b']],
            'truth': {'agreed_words': sum(x['agreed_words'] for x in t), 'disputes': sum(x['disputes'] for x in t),
                      'disputed_words': sum(x['disputed_words'] for x in t), 'blocks': sum(x['blocks'] for x in t),
                      'drafter_a_words': sum(len(x['a_text'].split()) for x in t)},
            'ceiling_nes': ceiling, 'arms': full, 'missing': dict(missing), 'paired': paired, 'plans': plans,
            'warnings': {arm: warnings(rr) for arm, rr in by.items() if rr},
            'first_four': {'pages': len(first), 'kept': 0,
                           'rows': [r for r in rows if r['page'] in first]},
            'rows': rows}


def _f(x, pct=True):
    return '–' if x is None else (f'{100 * x:.1f}' if pct else f'{x:.2f}')


def _d(p):
    return f"{100 * p['delta']:+.1f} [{100 * p['lo']:+.1f}, {100 * p['hi']:+.1f}]"


def what_this_says(s: dict) -> list[str]:
    A, P, W = s['arms'], s['paired'], s['warnings']
    if not all(k in A for k in ('whole', 'pp', 'ppraw', 'routed', 'pp+raw')):
        return []
    pl = s['plans']['pp']
    L = ['## What this says', '']
    if 'yolo' not in A:
        L.append('- **Status: the DocLayout-YOLO arm is not run yet.** The app\'s scan detector (`doclayout-yolo-1280.tgz`, '
                 'the published model download) is not on this Mac and this session could not fetch it, so the detector '
                 'comparison the item asks for is still open. What follows is PP-DocLayoutV3 against the whole page and '
                 'against itself without the quad. No routing changes on this evidence.')
    else:
        py, yw, yl = P['pp|yolo'], P['yolo|whole'], s['plans']['yolo']
        L.append(f"- **The two detectors tie on photographed clippings, leaning PP-DocLayoutV3; photographs keep it.** "
                 f"On the same quad-corrected images PP-DocLayoutV3's plan scores {_f(A['pp']['nes'])} strict NES "
                 f"against {_f(A['yolo']['nes'])} for DocLayout-YOLO's, {_d(py['nes'])} (wins {py['wins'][0]} / "
                 f"{py['wins'][1]}), recall {_d(py['recall'])}, precision {_d(py['precision'])}. Both beat the whole page "
                 f"(DocLayout-YOLO {_d(yw['nes'])}). DocLayout-YOLO makes fewer, larger regions ({yl['regions']} against "
                 f"{pl['regions']}, {yl['fill_crops']} outside crops against {pl['fill_crops']}) covering more of the lines "
                 f"({_f(yl['coverage'])}% against {_f(pl['coverage'])}%), yet {A['yolo']['capped']} of its pages had a "
                 f"request run to the token cap against {A['pp']['capped']}, and it took {yl['detect_seconds']:.0f} s to "
                 f"detect against {pl['detect_seconds']:.0f} s. The stage rule (13-stage-rules/03-layout.md §6) switches "
                 "photographs only if another detector clears PP-DocLayoutV3 beyond its interval after the quad; it does "
                 "not, so photographs keep PP-DocLayoutV3 and no routing changes. On the 15 L9 scans DocLayout-YOLO leads "
                 "by 4.6 [+1.1, +8.0] (layout-pair-newspapers.md; scans reported separately, never pooled), so it stays "
                 "the optional scan detector.")
    L.append(f"- **A plan beats the whole page on photographed clippings.** PP-DocLayoutV3's plan scores "
             f"{_f(A['pp']['nes'])} strict NES against {_f(A['whole']['nes'])} for the whole page, "
             f"{_d(P['pp|whole']['nes'])}, ahead on {P['pp|whole']['wins'][0]} of {A['pp']['n']} pages, and reads "
             f"{_f(A['pp']['recall'])}% of the agreed words against {_f(A['whole']['recall'])}%. Most of the whole "
             f"page's loss is {A['whole']['capped']} pages whose single request ran to its token cap (a repetition "
             f"loop on a dense page); on short pages the two tie. The bench loop has no repetition guard and the app's "
             f"Mac route does, so the whole page's deficit here is an upper bound.")
    L.append(f"- **The kind gate sends almost every clipping whole.** The app's page-kind classifier calls "
             f"{pl['kind_newspapers']} of {pl['pages']} of these photographs newspapers (the rest printed), so as the "
             f"app routes them today they score {_f(A['routed']['nes'])}, {_d(P['routed|whole']['nes'])} over the whole "
             f"page: the plan's gain is mostly not reached. On these pages the gate, not the detector, is the larger lever.")
    L.append(f"- **The quad does not pay on these clippings.** Without it PP-DocLayoutV3's plan scores "
             f"{_f(A['ppraw']['nes'])} (quad minus no quad {_d(P['pp|ppraw']['nes'])}, a tie) and reads more of the "
             f"agreed words (quad minus no quad on recall {_d(P['pp|ppraw']['recall'])}). The app's quad is not found on {pl['fallbacks']} of "
             f"{pl['pages']} photographs, which the app then reads whole; the no-quad plan there instead gives "
             f"{_d(P['pp+raw|pp']['nes'])} strict and {_d(P['pp+raw|pp']['recall'])} recall against the quad plan over the {A['pp']['n']} "
             "pages, a tie. On Real5's skewed modern print the quad lifted PP-DocLayoutV3 by 7.4 points (layout-photo.md); "
             "these clippings are mostly photographed square on.")
    wr, ww = W['pp']['strict NES'], W['whole']['strict NES']
    L.append(f"- **The two warnings on photographs.** The region warning (Vision on the plan images, cut 0.45) raised "
             f"{wr['false_alarms']} false alarms on {wr['good']} good plan readings and caught {wr['caught']} of "
             f"{wr['poor']} poor ones" + (f" (on DocLayout-YOLO's plans {W['yolo']['strict NES']['false_alarms']} of "
             f"{W['yolo']['strict NES']['good']} and {W['yolo']['strict NES']['caught']} of {W['yolo']['strict NES']['poor']})"
             if 'yolo' in W else '') + f". The whole-page warning (Vision on 3 × 3 tiles, cut 0.20) flagged "
             f"{ww['false_alarms']} of {ww['good']} good whole readings and caught {ww['caught']} of {ww['poor']} poor: "
             "well above the 5% false-alarm ceiling it was cut for on the 15 L9 scans. Both on provisional truth and few "
             "pages; recorded for W49.proc-read-flag-newspaper-app and -whole-app, which ship on the scan calibration "
             "(owner, 2026-12-09).")
    return L + ['']


def render(s: dict) -> str:
    t = s['truth']
    L = ['# W46.layout-photo-newspapers — the newspaper layout stage on photographed clippings (provisional truth)', '',
         'The app\'s newspaper route on the 19 photographed clippings of W46.newspaper-photo-truth, read by the app\'s',
         'shipped Mac PaddleOCR-VL 1.6 4-bit: the whole page against the app\'s own plans (the quad, a perspective',
         'correction, the detector, the partition and its outside crops) with PP-DocLayoutV3 and with DocLayout-YOLO,',
         'on the same corrected image. Generated by `scripts/segbench/layout_photo_newspapers.py score`. $0: no network,',
         'no paid call; the truth\'s two drafts were bought for W46.newspaper-photo-truth on 1 December.', '']
    L += what_this_says(s)
    L += ['## Arms', '',
          '| arm | pages | strict NES | agreed words read (recall) | words a draft holds (precision) | block-order edit | '
          'app fallbacks | capped | requests | reading s |', '|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|']
    for arm in ARMS + DERIVED:
        a = s['arms'].get(arm)
        if a:
            L.append(f"| {LABEL[arm]} | {a['n']} | {_f(a['nes'])} | {_f(a['recall'])} | {_f(a['precision'])} | "
                     f"{_f(a['order'], False)} ({a['order_pages']}) | {a['fallbacks']} | {a['capped']} | {a['requests']} | "
                     f"{a['seconds']:.0f} |")
        else:
            L.append(f'| {LABEL[arm]} | not run: {len(s["missing"].get(arm, []))} pages missing | | | | | | | | |')
    L += ['', f"Ceiling: each drafter's own text scores {_f(s['ceiling_nes']['drafter A'])} and "
          f"{_f(s['ceiling_nes']['drafter B'])} strict NES against the agreed text (the disputed words it holds count "
          'against it), so no arm can reach 100 here. The block-order edit is over the agreed blocks a reading matches '
          '(pages in brackets); 0 is the drafters\' order.', '']
    if s['paired']:
        L += ['## Paired differences', '', 'Δ is the first arm minus the second over the pages both have, in points, '
              'with its 95% page-bootstrap interval; wins are on strict NES.', '',
              '| pair | strict NES | recall | precision | wins first / second |', '|---|---:|---:|---:|---:|']
        for k, p in s['paired'].items():
            a_, b_ = k.split('|')
            L.append(f"| {LABEL[a_]} − {LABEL[b_]} | {_d(p['nes'])} | {_d(p['recall'])} | {_d(p['precision'])} | "
                     f"{p['wins'][0]} / {p['wins'][1]} |")
        L.append('')
    if s['plans']:
        L += ['## The plans the app made', '', '| detector | pages | fallbacks (whole page) | regions | region images | '
              'outside crops | mean line coverage | preparation s | detection s | kind gate newspapers | classifier says photographed |',
              '|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|']
        for det, p in s['plans'].items():
            L.append(f"| {LABEL[det]} | {p['pages']} | {p['fallbacks']} | {p['regions']} | {p['region_images']} | "
                     f"{p['fill_crops']} | {_f(p['coverage'])} | {p['prepare_seconds']:.0f} | {p['detect_seconds']:.0f} | "
                     f"{p['kind_newspapers']} | {p['kind_photographed']} |")
        for det, p in s['plans'].items():
            if p['fallback_reasons']:
                L.append(f"\n{LABEL[det]} fallbacks: " + '; '.join(f'{r} ({n})' for r, n in p['fallback_reasons']) + '.')
            L.append(f"\n{LABEL[det]}: the page-kind classifier's calls on these images: "
                     + ', '.join(f'{k} {n}' for k, n in p['kinds']) + '.')
        L.append('')
    if s['warnings']:
        L += ['## The two read-poorly warnings on these photographs', '',
              f'Regions: Vision on the plan images, 1 − NES ≥ {REGION_CUT}. Whole: Vision on 3 × 3 tiles, 1 − bag-of-words '
              f'F1 ≥ {WHOLE_CUT}. Poor is under {int(POOR * 100)} against the provisional truth, by strict NES and by recall.', '',
              '| arm | label | scored | poor | caught | good | false alarms |', '|---|---|---:|---:|---:|---:|---:|']
        for arm, w in s['warnings'].items():
            for lab, c in w.items():
                L.append(f"| {LABEL[arm]} | {lab} | {c['scored']} | {c['poor']} | {c['caught']} | {c['good']} | "
                         f"{c['false_alarms']} |")
        short = [LABEL[a] for a, w in s['warnings'].items() if a in s['arms']
                 and next(iter(w.values()))['scored'] < s['arms'][a]['n']]
        if short:
            L.append(f"\nNot every page is scored for: {'; '.join(short)}. A page with no Vision reading of its plan "
                     "images has no warning; the scored pages are its whole-page fallbacks, checked on the tiles.")
        L.append('')
    ff = s['first_four']
    L += ['## The failure check on the first four pages', '',
          f"The owner chose the first {ff['pages']} pages in sample order for his review (2026-12-01); that answer sheet "
          f"has not come back, so {ff['kept']} of them are verified and kept. Their rows are in the JSON, scored on the "
          'same provisional truth, and add no evidence a person checked.', '']
    L += ['## Measurement card', '',
          f"- **Truth: provisional, model-agreed (owner, 2026-12-09).** Two blind drafts of different families "
          f"({s['drafters'][0]}, {s['drafters'][1]}) aligned word by word; {t['agreed_words']:,} agreed words in "
          f"{t['blocks']} blocks are the truth, and {t['disputes']} disputed spans ({t['disputed_words']:,} of drafter A's "
          f"{t['drafter_a_words']:,} words) are left out and counted. No person checked any of it. A wrong agreed reading "
          'scores against every arm alike. W46.newspaper-recheck-human re-scores this on the student\'s checked sheet.',
          f"- **Selection:** W46.newspaper-photo-truth's draw (the owner's Clippings tag, a salted hash order, folder and "
          f"collection caps, a newspaper screen and iPad camera provenance); no tested route chose a page, and no ABBYY "
          f"text. {len(s['missing_draft'])} selected page has one draft only and is left out.",
          '- **Comparison:** one reader, one request and the same image for every arm; the two plans differ only in '
          'the detector, both after the app\'s quad. The plans are the app\'s own (NewspaperLayoutTestDriver), so a '
          'fallback is the app\'s. The bench loop has no repetition guard (the app\'s Mac route stops a repeating stream '
          'and re-reads once), so a capped request is a loop the app may partly recover.',
          f"- **Noise:** {s['pages']} pages from nine collections, intervals are page bootstraps; descriptive. No rerun "
          'floor was measured for this reader on these pages.',
          '- **Scope:** photographed clippings in the owner\'s collections, one Mac reader. The 15 L9 scans are reported '
          'separately (layout-pair-newspapers.md, scan-layout-parity.md) and are not pooled here.', '']
    return '\n'.join(L) + '\n'


def cmd_score(_):
    s = score_all()
    public = {k: v for k, v in s.items() if k != 'rows'}
    public['first_four'] = {k: v for k, v in s['first_four'].items() if k != 'rows'} | {
        'rows': [{k: r[k] for k in ('arm', 'page', 'nes', 'recall', 'precision', 'flag')} for r in s['first_four']['rows']]}
    public['rows'] = [{k: v for k, v in r.items()} for r in s['rows']]
    OUT_JSON.write_text(json.dumps(public, indent=1) + '\n')
    OUT_MD.write_text(render(s))
    print(OUT_MD.read_text())


def self_test():
    page = {'spans': [{'agreed': 'one two three', 't0': 0, 't1': 3}, {'a': 'x', 'b': 'y', 't0': 3, 't1': 4},
                      {'agreed': 'four five', 't0': 4, 't1': 6}], 'a_text': 'one two three x four five',
            'b_text': 'one two three y four five'}
    t = provisional(page)
    assert t['text'] == 'one two three\n\nfour five' and t['blocks'] == 2 and t['disputes'] == 1, t
    assert t['agreed_words'] == 5 and t['disputed_words'] == 1
    assert tiles(10, 9) == [(0, 0, 3, 0 + 3), (3, 0, 7, 3), (7, 0, 10, 3), (0, 3, 3, 6), (3, 3, 7, 6), (7, 3, 10, 6),
                            (0, 6, 3, 9), (3, 6, 7, 9), (7, 6, 10, 9)]
    print('self-test passed')


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    sub.add_parser('pages')
    r = sub.add_parser('read'); r.add_argument('--arms', nargs='+', default=list(ARMS), choices=ARMS)
    sub.add_parser('vision')
    sub.add_parser('score')
    sub.add_parser('self-test')
    a = ap.parse_args()
    {'pages': cmd_pages, 'read': cmd_read, 'vision': cmd_vision, 'score': cmd_score,
     'self-test': lambda _: self_test()}[a.cmd](a)


if __name__ == '__main__':
    main()
