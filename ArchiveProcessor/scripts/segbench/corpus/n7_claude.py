"""Claude through the subscription (`claude -p`) on the N7 Meiji Japanese stratum (W52.bench-lang-script-expand).

  python3 n7_claude.py run [--model sonnet|fable] [--prompt panel|rules] [--concurrency 3]   # resumable; stops at the guard
  $TORCH_ENV/bin/python3 n7_claude.py report [--model sonnet|fable] [--prompt panel|rules]   # ext-n7-claude-<model>[-rules].json

The route and prompt are the OCR panel's subscription route (ocr_cloud_full.call_claude: the Read tool on a copy of
the image, the panel prompt), so the N7 score sits beside that model's panel score. $0 of API money.
Replies are cached per spread under extension-v1/routes; a rerun reads only spreads with no saved reply. A usage
limit stops the run with the spread left open; a harness error is tried once more, then saved as failed.
"""
from __future__ import annotations

import argparse
import concurrent.futures as cf
import json
import shutil
import sys
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import extension_manifest as E   # noqa: E402
from n7_mlx import stem          # noqa: E402
from n7_vision import RESULTS, RUN, TERMS, pages   # noqa: E402

MODELS = {  # --model: cache key, model id, report name, reader label
    'sonnet': ('claude-sonnet5.5', 'claude-sonnet-5-5', 'ext-n7-claude-sonnet', 'Claude Sonnet 5.5 (subscription, claude -p)'),
    'fable': ('claude-fable5.1', 'claude-fable-5-1', 'ext-n7-claude-fable', 'Claude Fable 5.1 (subscription, claude -p)'),
}
SETTING = 'Panel prompt, Read tool'
KEY, MODEL, NAME, READER = MODELS['sonnet']
PROMPT_TEXT = None  # None: the panel prompt unchanged
# --prompt rules: the panel prompt with the N7 reference's reading rules placed first (ledger, "N7 Meiji freeze"). It
# states only what any reader of this material is told; it names no page, word or answer.
RULES = ('This photograph shows two facing leaves of a Japanese book printed in vertical columns. Read the right-hand '
         'leaf first, and each leaf from its rightmost column to its leftmost. Transcribe the main printed text only: '
         'leave out furigana (the small reading kana printed beside characters), the running title repeated at the '
         'edge of each leaf, and folio numbers. Keep every character in the form printed; do not modernize old forms.'
         '\n\n')


def run(concurrency):
    import ocr_cloud_full as F
    import ocr_panel as P
    import ocr_truth as T
    out = RUN / KEY
    out.mkdir(parents=True, exist_ok=True)
    todo = [(r, img) for r, img, _ in pages() if not (out / f'{stem(r)}.json').exists()]
    print(f'{KEY}: {40 - len(todo)} cached, {len(todo)} to read', flush=True)
    stop, count, lock = threading.Event(), [0], threading.Lock()

    def one(item):
        r, img = item
        if stop.is_set():
            return
        with lock:
            count[0] += 1
            check = count[0] % 5 == 1
        if check and (F.usage_percent() or 0) >= F.CLAUDE_GUARD:
            stop.set(); print(f'{KEY}: five-hour window at {F.CLAUDE_GUARD}%+; stopping', flush=True); return
        if P.digest(img.read_bytes()) != r['image_sha256']:
            raise SystemExit('image changed: ' + stem(r))
        errors = []
        for _ in range(2):
            wd = RUN / f'{KEY}-work' / stem(r)
            shutil.rmtree(wd, ignore_errors=True); wd.mkdir(parents=True)
            shutil.copyfile(img, wd / 'page.jpg')
            t0 = time.time()
            try:
                raw, meta = F.call_claude(MODEL, wd, PROMPT_TEXT)
            except F.UsageLimit as e:
                stop.set(); print(f'{KEY}: usage limit, stopping: {str(e)[-200:]}', flush=True); return
            except (RuntimeError, F.subprocess.TimeoutExpired) as e:
                errors.append(str(e)[-300:]); continue
            got = T.parse_draft(raw)
            meta = {**meta, 'model': MODEL, 'wall_s': round(time.time() - t0, 1), 'harness_errors': errors,
                    'status': 'ok' if got else 'failed', 'finish': 'stop', 't': time.time()}
            P.save(out / f'{stem(r)}.json', {'meta': meta, 'parsed': got, 'raw': raw})
            shutil.rmtree(wd, ignore_errors=True)
            print(f"{stem(r)} {'ok' if got else 'failed'} {meta['wall_s']:.0f}s", flush=True)
            return
        P.save(out / f'{stem(r)}.json', {'meta': {'model': MODEL, 'harness_errors': errors, 'status': 'failed',
                                                  'finish': None, 'wall_s': 0, 't': time.time()},
                                         'parsed': None, 'raw': ''})
        print(f'{stem(r)} failed: harness error twice', flush=True)

    with cf.ThreadPoolExecutor(concurrency) as ex:
        list(ex.map(one, todo))


def report():
    """One summary row for the bench page's extension score table and per-spread scores. No text leaves the cache."""
    import ocr_panel_score as S
    scored, metas = [], []
    truth_chars = sum(r['truth_chars'] for r, _, _ in pages())
    for r, _, truth in pages():
        f = RUN / KEY / f'{stem(r)}.json'
        got = json.loads(f.read_text()) if f.exists() else {}
        if got.get('meta'):
            metas.append(got['meta'])
        text = (got.get('parsed') or {}).get('text') or ''
        joined = ''.join(text.split())
        s = S.score(truth.read_text(), text, 'extension-v1')
        scored.append({'page': r['page_id'], 'ok': bool(text), 'chars': len(joined), **s,
                       'terms': sum(t in joined for p, t in TERMS if p == r['page_id'])})
    a = S.aggregate(scored)
    walls = sorted(m['wall_s'] for m in metas if m.get('status') == 'ok')
    row = {'stratum': 'N7', 'reader': READER, 'setting': SETTING,
           'pages': a['n'], 'with_text': a['ok'], 'nes': a['nes'], 'word_f1': a['word_f1'],
           'chars_read': sum(r['chars'] for r in scored), 'truth_chars': truth_chars,
           'terms_found': sum(r['terms'] for r in scored), 'terms': len(TERMS)}
    speed = {'read': len(metas), 'failed': sum(m.get('status') != 'ok' for m in metas),
             'median_s': walls[len(walls) // 2] if walls else None, 'total_min': round(sum(walls) / 60, 1),
             'output_tokens': sum(m.get('output_tokens') or 0 for m in metas)}
    out = {'report': f'bench-corpus/{NAME}.md', 'rows': [row], 'speed': speed,
           'pages': {KEY: [{k: r[k] for k in ('page', 'ok', 'chars', 'nes', 'word_f1', 'terms')} for r in scored]}}
    (RESULTS / f'{NAME}.json').write_text(json.dumps(out, ensure_ascii=False, indent=1) + '\n')
    print(f"text on {row['with_text']}/{row['pages']}, NES {100 * row['nes']:.2f}%, word F1 {100 * row['word_f1']:.2f}%, "
          f"{row['chars_read']}/{row['truth_chars']} characters, terms {row['terms_found']}/{row['terms']}; {speed}")


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('command', choices=['run', 'report'])
    ap.add_argument('--model', choices=sorted(MODELS), default='sonnet')
    ap.add_argument('--prompt', choices=['panel', 'rules'], default='panel')
    ap.add_argument('--concurrency', type=int, default=3)
    a = ap.parse_args()
    KEY, MODEL, NAME, READER = MODELS[a.model]
    if a.prompt == 'rules':
        import ocr_panel as P
        PROMPT_TEXT = RULES + P.PROMPT.replace('including headers, footers, citations, stamps and copyright lines that '
                                               'a database or archive added to the page', 'within the rules above')
        KEY, NAME, SETTING = KEY + '-rules', NAME + '-rules', 'Panel prompt + N7 reading rules, Read tool'
    run(a.concurrency) if a.command == 'run' else report()
