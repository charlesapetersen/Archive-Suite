#!/usr/bin/env python3
"""W46.newspaper-27b-token-room: PAID, about $0.04, capped at $0.10 (owner gate W46.newspaper-27b-token-room-diagnostic-ok,
2026-12-12). One request: Qwen3.6 27B reads one of the two public NewsBench L9 scans that ran out of output room, on the
app's deployed route (OpenRouter `qwen/qwen3.6-27b` pinned to chutes/fp8 with fallbacks off and the catalogue's price
ceiling, reasoning off, temperature 0, the app's OCR prompt read verbatim from `OCRPrompt.swift`, the page as a JPEG of
at most 2,048 pixels on the long edge at quality 0.85, as `ImageEncoding.loadImageAsJPEG` sends it) with the 16,384
output tokens the app experiment gave it. The app discards a cut-off reply; this keeps it, in scratch only, so it can be
compared with the public transcription to tell a model that is still reading from one that has begun to repeat itself.

    scripts/segbench/diag_27b_cutoff.py run [--paid]   # under heavy-run.py; without --paid prints the estimate
    scripts/segbench/diag_27b_cutoff.py report         # $0: scores the kept reply against the truth

The key comes from the Keychain and is never printed. The reply and the request's usage stay in
$CACHE/read-flag-newspaper-27b-token-room/diagnostic/; only the figures go to
segbench-results/diag-newspaper-27b-cutoff.json.
"""
import json
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CACHE = Path.home() / 'Library/Caches/ArchiveSuiteRehearsal'
FROZEN = Path.home() / 'Library/Application Support/ArchiveSuiteRehearsal/bench-corpus-frozen/L9'
PAGE = 'newsbench__mss3413201417-29'
DIR = CACHE / 'read-flag-newspaper-27b-token-room' / 'diagnostic'
OUT = ROOT / 'segbench-results' / 'diag-newspaper-27b-cutoff.json'
MAX_TOKENS = 16384
CATALOGUE_IN, CATALOGUE_OUT = 0.25, 2.00   # per million, the bench's frozen price (ProviderModels.swift)
CAP = 0.10
SHINGLE = 5
CHUNK = 500                           # reply words per row of the trace


def app_prompt() -> str:
    """OCRPrompt.build with no previous page and no custom prompt, as a one-scan Process Files run sends it."""
    src = (ROOT / 'macOS/Sources/ArchiveProcessor/OCR/OCRPrompt.swift').read_text()
    m = re.search(r'var prompt = """\n(.*?)\n([ \t]*)"""', src, re.S)
    indent = m.group(2)
    return '\n'.join(l[len(indent):] if l.startswith(indent) else l.lstrip() for l in m.group(1).split('\n'))


def page_jpeg() -> bytes:
    with tempfile.TemporaryDirectory() as t:
        out = Path(t) / 'p.jpg'
        subprocess.run(['/usr/bin/sips', '-Z', '2048', '-s', 'format', 'jpeg', '-s', 'formatOptions', '85',
                        str(FROZEN / f'{PAGE}.jpg'), '--out', str(out)], check=True, capture_output=True)
        return out.read_bytes()


def listed_price() -> tuple[float, float]:
    """The pinned row's listed price, which the app takes as the request's ceiling (`OpenRouterPrices`, at most 3x the
    bench's); the bench's price when the listing does not answer."""
    try:
        with urllib.request.urlopen('https://openrouter.ai/api/v1/models/qwen/qwen3.6-27b/endpoints', timeout=30) as r:
            rows = [e for e in json.loads(r.read())['data']['endpoints'] if e.get('tag') == 'chutes/fp8']
        p_in, p_out = (float(rows[0]['pricing'][k]) * 1e6 for k in ('prompt', 'completion'))
        if len(rows) == 1 and 0 < p_in <= 3 * CATALOGUE_IN and 0 < p_out <= 3 * CATALOGUE_OUT:
            return round(p_in, 6), round(p_out, 6)
    except Exception:
        pass
    return CATALOGUE_IN, CATALOGUE_OUT


def run(paid: bool) -> None:
    PRICE_IN, PRICE_OUT = listed_price()
    worst = 6000 * PRICE_IN / 1e6 + MAX_TOKENS * PRICE_OUT / 1e6
    print(f'One request, {PAGE}, max_tokens {MAX_TOKENS}, ceiling in ${PRICE_IN}/M out ${PRICE_OUT}/M: '
          f'at most about ${worst:.3f}; cap ${CAP}')
    prior = json.loads((DIR / 'usage.json').read_text()) if (DIR / 'usage.json').exists() else None
    # A request OpenRouter refused before any provider (HTTP 4xx, nothing read, nothing billed) is not the reading.
    if prior and not prior.get('refused_before_provider'):
        sys.exit('already run once: the owner allowed one diagnostic request (see usage.json)')
    if worst > CAP:
        sys.exit('worst case passes the cap')
    if not paid:
        print('Not run: pass --paid to spend it.')
        return
    key = subprocess.run(['/usr/bin/security', 'find-generic-password', '-s', 'com.archiveprocessor.app', '-a',
                          'OpenRouter', '-w'], capture_output=True, text=True).stdout.strip()
    if not key:
        sys.exit('no OpenRouter key in the Keychain')
    import base64
    body = {
        'model': 'qwen/qwen3.6-27b',
        'messages': [{'role': 'user', 'content': [
            {'type': 'image_url', 'image_url': {'url': 'data:image/jpeg;base64,' + base64.b64encode(page_jpeg()).decode()}},
            {'type': 'text', 'text': app_prompt()}]}],
        'max_tokens': MAX_TOKENS, 'temperature': 0, 'reasoning': {'enabled': False}, 'usage': {'include': True},
        'provider': {'order': ['chutes/fp8'], 'allow_fallbacks': False, 'quantizations': ['fp8'],
                     'max_price': {'prompt': PRICE_IN, 'completion': PRICE_OUT}},
    }
    DIR.mkdir(parents=True, exist_ok=True)
    # Written before the call, so a crash mid-request still counts as the one allowed request.
    (DIR / 'usage.json').write_text(json.dumps({'started': time.strftime('%Y-%m-%dT%H:%M:%S%z')}) + '\n')
    req = urllib.request.Request('https://openrouter.ai/api/v1/chat/completions', json.dumps(body).encode(),
                                 {'Authorization': f'Bearer {key}', 'Content-Type': 'application/json'})
    del key
    t0 = time.time()
    try:
        with urllib.request.urlopen(req, timeout=900) as r:
            j = json.loads(r.read())
    except urllib.error.HTTPError as e:
        refused = {'status': e.code, 'body': e.read().decode(errors='replace')[:2000],
                   'refused_before_provider': e.code in (400, 402, 404), 'ceiling': [PRICE_IN, PRICE_OUT]}
        (DIR / 'usage.json').write_text(json.dumps({**refused, 'earlier': prior}, indent=1) + '\n')
        sys.exit(json.dumps(refused, indent=1))
    choice = (j.get('choices') or [{}])[0]
    text = (choice.get('message') or {}).get('content') or ''
    (DIR / 'reply.txt').write_text(text)
    usage = {'wall_s': round(time.time() - t0, 1), 'provider': j.get('provider'), 'model': j.get('model'),
             'finish_reason': choice.get('finish_reason'), 'native_finish_reason': choice.get('native_finish_reason'),
             'usage': j.get('usage'), 'error': j.get('error'), 'ceiling': [PRICE_IN, PRICE_OUT],
             'earlier_attempts': prior}
    (DIR / 'usage.json').write_text(json.dumps(usage, indent=1) + '\n')
    print(json.dumps(usage, indent=1))


def words(s: str) -> list[str]:
    return re.findall(r"[a-z0-9]+(?:'[a-z]+)?", s.lower())


def report() -> None:
    truth = (FROZEN / f'{PAGE}.txt').read_text()
    reply = (DIR / 'reply.txt').read_text()
    usage = json.loads((DIR / 'usage.json').read_text())
    tw, rw = words(truth), words(reply)
    tsh = {tuple(tw[i:i + SHINGLE]) for i in range(len(tw) - SHINGLE + 1)}
    seen, trace, covered = set(), [], set()
    for start in range(0, len(rw), CHUNK):
        sh = [tuple(rw[i:i + SHINGLE]) for i in range(start, min(start + CHUNK, len(rw) - SHINGLE + 1))]
        if not sh:
            break
        in_truth = sum(s in tsh for s in sh)
        repeat = sum(s in seen for s in sh)
        new_truth = len({s for s in sh if s in tsh} - covered)
        trace.append({'words': f'{start}-{start + len(sh)}', 'in_truth': round(in_truth / len(sh), 3),
                      'repeats_earlier_reply': round(repeat / len(sh), 3), 'new_truth_shingles': new_truth})
        covered |= {s for s in sh if s in tsh}
        seen |= set(sh)
    lines = [l.strip() for l in reply.splitlines() if l.strip()]
    top = Counter(lines).most_common(5)
    # Where the reply first enters a stretch it never leaves: the first chunk from which every chunk is mostly repeats.
    loop_from = next((t['words'] for i, t in enumerate(trace)
                      if all(u['repeats_earlier_reply'] >= 0.8 for u in trace[i:])), None)
    res = {'page': PAGE, 'route': 'OpenRouter qwen/qwen3.6-27b pinned chutes/fp8, reasoning off, temperature 0',
           'max_tokens': MAX_TOKENS, **{k: usage.get(k) for k in ('finish_reason', 'native_finish_reason',
                                                                    'provider', 'wall_s')},
           'usage': usage.get('usage'), 'truth_words': len(tw), 'truth_chars': len(truth),
           'reply_words': len(rw), 'reply_chars': len(reply), 'reply_lines': len(lines),
           'distinct_lines': len(set(lines)), 'truth_shingle_recall': round(len(covered) / max(1, len(tsh)), 3),
           'loop_from_words': loop_from,
           'most_repeated_lines': [{'count': c, 'line': l[:120]} for l, c in top],
           'shingle': SHINGLE, 'chunk_words': CHUNK, 'trace': trace}
    OUT.write_text(json.dumps(res, indent=1) + '\n')
    print(json.dumps({k: v for k, v in res.items() if k != 'trace'}, indent=1))
    for t in trace:
        print(t)


if __name__ == '__main__':
    if sys.argv[1:2] == ['run']:
        run('--paid' in sys.argv)
    elif sys.argv[1:2] == ['report']:
        report()
    else:
        sys.exit(__doc__)
