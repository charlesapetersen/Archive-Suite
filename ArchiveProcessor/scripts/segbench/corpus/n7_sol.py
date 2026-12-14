"""Collect or score one frozen N7 arm using the signed-in Codex subscription."""
from __future__ import annotations

import argparse
import asyncio
import fcntl
import hashlib
import json
import statistics
import time

from n7_vision import RESULTS, RUN, TERMS, pages
import ocr_subscription_gpt as sol
from model_sweep_chatgpt import Codex, CollectionStopped
from ocr_panel import PROMPT

STEM = 'ext-n7-gpt-6.2-sol'
KEY = 'gpt-6.2-sol-low-panel'
CACHE = RUN / KEY / 'N7'
SPREADS = 40
WORKERS = 4


def frozen_pages():
    rows = list(pages())
    if len(rows) != SPREADS or len({row['page_id'] for row, _, _ in rows}) != SPREADS:
        raise SystemExit(f'Expected {SPREADS} distinct frozen N7 spreads.')
    for row, image, truth in rows:
        for path, key in ((image, 'image_sha256'), (truth, 'truth_sha256')):
            if hashlib.sha256(path.read_bytes()).hexdigest() != row[key]:
                raise SystemExit(f'Frozen N7 {key} differs for {row["page_id"]}.')
    return rows


def receipt(row, image):
    return CACHE / f'{image.stem}.json', {'sha256': row['image_sha256']}


async def run(rows):
    CACHE.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (CACHE / 'collect.lock').open('a+') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise CollectionStopped('An N7 Sol collector is already running.') from None
        pending = []
        for row, image, _ in rows:
            dest, job = receipt(row, image)
            if dest.is_file():
                sol.saved_reply(dest, sol.fingerprint(PROMPT, job))
            else:
                pending.append((job, (dest, image)))
        print(f'{SPREADS - len(pending)}/{SPREADS} N7 receipts verified.', flush=True)
        if not pending:
            return
        env = sol.subscribe()

        def read(job, paths):
            dest, image = paths
            try:
                duration = sol.collect_image(dest, job, image, PROMPT, env, included_only=True, scratch=CACHE)
            except SystemExit as error:
                raise CollectionStopped(str(error)) from None
            print(f'{dest.stem}: saved reply, {duration:.1f} s', flush=True)

        started = time.monotonic()
        async with Codex() as guard:
            await guard.verify_models((sol.MODEL,))
            for start in range(0, len(pending), WORKERS):
                limits = await guard.rpc('account/rateLimits/read', {})
                snapshots = [limits['rateLimits'], *(limits.get('rateLimitsByLimitId') or {}).values()]
                if any(window['usedPercent'] >= 75
                       for snapshot in snapshots for key in ('primary', 'secondary')
                       if (window := snapshot.get(key)) and window['windowDurationMins'] == 10080
                       and (window.get('resetsAt') or float('inf')) > time.time()):
                    raise CollectionStopped('N7 Sol paused at the 75% weekly usage guard.')
                await sol.collect_batch(guard, read, pending[start:start + WORKERS], WORKERS)
        print(f'N7 collection finished in {time.monotonic() - started:.1f} s.', flush=True)


def report(rows):
    import ocr_panel_score as score

    scored, receipts = [], []
    for row, image, truth in rows:
        dest, job = receipt(row, image)
        if not dest.is_file():
            raise SystemExit('Complete the 40-spread cache before publishing an aggregate.')
        reply = sol.saved_reply(dest, sol.fingerprint(PROMPT, job))
        receipts.append(reply)
        text = (sol.gateway.G.parsed(reply) or {}).get('text') or ''
        joined = ''.join(text.split())
        page = row['page_id']
        scored.append({'page': page, 'ok': bool(text), 'chars': len(joined),
                       'terms': sum(term in joined for target, term in TERMS if target == page),
                       **score.score(truth.read_text(), text, 'extension-v1')})
    result = score.aggregate(scored)
    times = [reply['seconds'] for reply in receipts]
    row = {'stratum': 'N7', 'reader': 'GPT-6.2 Sol (Codex subscription)',
           'setting': 'Panel prompt, low effort', 'pages': result['n'], 'with_text': result['ok'],
           'nes': result['nes'], 'word_f1': result['word_f1'],
           'chars_read': sum(page['chars'] for page in scored),
           'truth_chars': sum(row['truth_chars'] for row, _, _ in rows),
           'terms_found': sum(page['terms'] for page in scored), 'terms': len(TERMS)}
    speed = {'read': len(receipts), 'failed': SPREADS - result['ok'], 'median_s': statistics.median(times),
             'total_min': round(sum(times) / 60, 1),
             'output_tokens': sum((reply['usage'] or {}).get('output_tokens', 0) for reply in receipts)}
    fields = ('page', 'ok', 'chars', 'nes', 'word_f1', 'terms')
    out = {'report': f'bench-corpus/{STEM}.md', 'rows': [row], 'speed': speed,
           'pages': {KEY: [{field: page[field] for field in fields} for page in scored]}}
    (RESULTS / f'{STEM}.json').write_text(json.dumps(out, indent=1) + '\n')
    print(json.dumps({'row': row, 'speed': speed}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=('run', 'report'))
    args = parser.parse_args()
    if sol.MODEL != 'gpt-6.2-sol' or sol.EFFORT != 'low':
        raise SystemExit('N7 requires exact gpt-6.2-sol with low effort.')
    rows = frozen_pages()
    try:
        if args.command == 'run':
            asyncio.run(run(rows))
        else:
            report(rows)
    except CollectionStopped as error:
        raise SystemExit(str(error)) from None
