#!/usr/bin/env python3
"""W46.eval-new-models, first candidate: OCRia-1 (LlamaIndex, open weights 2026-11-24) on this Mac.

  heavy-run.py run -- python3 ocr_ocria1.py collect --set pilot6            # the sweep's six public pilot pages
  heavy-run.py run -- python3 ocr_ocria1.py collect --set owner96 [--minutes M]
  uv run --with rapidfuzz --with 'sacrebleu==2.5.1' python3 ocr_rescore.py --merge ocria-1-q8-gguf   # the 96's rows
  uv run --with rapidfuzz --with 'sacrebleu==2.5.1' python3 ocr_ocria1.py report

OCRia-1 is a Qwen3.5-4B fine-tune for document parsing (custom OCRia-1 licence on AI Pubs Open RAIL-M: research,
teaching and personal use free; benchmark use permitted). The route is the publisher's own Mac route, its Q8_0 GGUF
and f16 vision projector (llamaindex/OCRia-1-GGUF at REVISION, the files Ollama's Modelfile names), served by
Homebrew llama.cpp's llama-server on 127.0.0.1, one page at a time (1.1.0 or later: 0.5.0 cannot load the GGUF's
fused `ssm_beta_alpha` tensors). Settings follow the card: its prompt.txt
unchanged as the system message (the card warns other prompts change the output format), the page image alone as
the user message, temperature 0, context 32,768; thinking off, as for every reader on this bench. Two deviations,
both the bench's: the frozen 2,400 px JPEG q90 inputs every route reads (the card asks ~4.1 MP; a 2,400 x 1,800
page is 4.3 MP), and an 8,192-token cap (the card allows 24,576) so it is cut where the other Mac and cluster
readers are cut. The reply's outer ```markdown fence is removed; the rest (HTML tables, page-furniture tags) is
scored as written, the scorer's markup columns reporting it. A reply cut off at the cap fails, as everywhere.
No network beyond 127.0.0.1, no money. Readings stay in the private bench cache; the report holds aggregates.
Resumable: a page with a saved reading is not read again.
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import socket
import statistics
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / 'corpus')]
import model_store          # noqa: E402
import ocr_panel as P       # noqa: E402

KEY = 'ocria-1-q8-gguf'
REPO, REVISION = 'llamaindex/OCRia-1-GGUF', '95798d024f7142f49de8ac9806cf7610b1d41c75'
SNAP = model_store.snapshot(REPO, REVISION)
WEIGHTS = {'OCRia-1-Q8_0.gguf': '559d048ff7051ee6c9a6358e55637e0a1d882a0ded1b86e805665e4e3dfa0420',
           'mmproj-OCRia-1-f16.gguf': '14ce448b6433c9261a749899c511ebe30b3945cbd8f6a5da27113a66bc0b1205'}
WEIGHT_BYTES = 5157830528 + 672423040        # the two files' sizes, so the report runs after the weights are moved
SERVER = '/opt/homebrew/bin/llama-server'
CTX, MAX_TOKENS = 32768, 8192
ITEM = P.CACHE.parent / 'W46.eval-new-models'
OUT = {'owner96': P.CACHE / 'local' / KEY,          # where ocr_rescore.owner_sources finds Mac-local readers
       'pilot6': ITEM / 'ocria-1' / 'pilot6'}
PILOT = HERE / 'colab/model-sweep-pilot/pilot-public.json'
RESULTS = HERE.parents[1] / 'segbench-results'
REPORT_MD, REPORT_JSON = RESULTS / 'ocr-ocria1.md', RESULTS / 'ocr-ocria1.json'
GROUPS = RESULTS / 'ocr-ocria1-groups.csv'     # per-kind aggregates over the 96, read by ArchiveOCRBench/build.py
FOOTPRINT = ITEM / 'footprint.tsv'             # epoch, pid, `footprint -p` of llama-server every 5 s during collect
# (from the --cache-ram 0 restart on; the samples taken with the RAM prompt cache on are footprint-cache-on.tsv)
SPEED = f'## Speed and memory: {KEY}'


def prompt():
    return (SNAP / 'prompt.txt').read_text()


def check_weights():
    import hashlib
    for name, want in WEIGHTS.items():
        h = hashlib.sha256()
        with (SNAP / name).open('rb') as f:
            for block in iter(lambda: f.read(1 << 24), b''):
                h.update(block)
        if h.hexdigest() != want:
            raise SystemExit('weights changed: ' + name)


def owner_jobs():
    return [{'id': j['id'], 'page': j['page'], 'sha256': j['sha256'], 'image': P.CACHE / 'images' / (j['id'] + '.jpg')}
            for j in P.manifest()['jobs'] if j['scale'] == 'original']


def pilot_jobs():
    """The sweep's six precommitted public JPEGs, made as every public route's inputs and checked by hash."""
    import ocr_gemma3_public as G
    import routes as R
    R.MANIFEST = R.RESULTS / 'manifest.jsonl'
    by = {R.job_id(r): r for r in R.frozen()}
    out = []
    for p in json.loads(PILOT.read_text()):
        r = by[p['id']]
        dest = OUT['pilot6'].parent / 'images' / (p['id'] + '.jpg')
        if not dest.exists():
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(G.image_bytes(r))
        out.append({'id': p['id'], 'sha256': p['sha256'], 'image': dest, 'stratum': r['stratum'], 'truth': r['truth']})
    return out


def free_port():
    with socket.socket() as s:
        s.bind(('127.0.0.1', 0))
        return s.getsockname()[1]


def post(url, body, timeout):
    req = urllib.request.Request(url, json.dumps(body).encode(), {'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


def start_server(log):
    port = free_port()
    cmd = [SERVER, '-m', str(SNAP / 'OCRia-1-Q8_0.gguf'), '--mmproj', str(SNAP / 'mmproj-OCRia-1-f16.gguf'),
           '--host', '127.0.0.1', '--port', str(port), '-c', str(CTX), '-np', '1', '-ngl', '99', '--temp', '0',
           '--no-ui', '--jinja', '--reasoning', 'off',
           # No RAM prompt cache: its default 8 GiB kept ~320 MiB a page, and 32 pages in the heavy lock stopped the
           # job at 10.8 GB. Pages share nothing but the system prompt, which the slot's own KV still reuses.
           '--cache-ram', '0']
    proc = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT)
    t0 = time.time()
    while time.time() - t0 < 300:
        if proc.poll() is not None:
            raise SystemExit(f'llama-server exited {proc.returncode}; see {log.name}')
        try:
            with urllib.request.urlopen(f'http://127.0.0.1:{port}/health', timeout=5) as r:
                if r.status == 200:
                    return proc, port, time.time() - t0
        except Exception:
            pass
        time.sleep(2)
    proc.terminate()
    raise SystemExit('llama-server did not become ready in 300 s')


def unfence(raw):
    s = raw.strip()
    if s.startswith('```markdown'):
        s = s[len('```markdown'):]
        s = s[:s.rfind('```')] if s.rstrip().endswith('```') else s
    return s.strip()


def collect(which, limit=None, minutes=None):
    jobs = owner_jobs() if which == 'owner96' else pilot_jobs()
    out = OUT[which]
    todo = [j for j in jobs if not (out / (j['id'] + '.json')).exists()][: limit or None]
    print(f'{KEY} {which}: {len(todo)} pages to read', flush=True)
    if not todo:
        return
    check_weights()
    version = subprocess.run([SERVER, '--version'], capture_output=True, text=True).stderr.strip().splitlines()[0]
    ITEM.mkdir(parents=True, exist_ok=True)
    with (ITEM / 'llama-server.log').open('a') as log:
        proc, port, load_s = start_server(log)
        t0 = time.time()
        try:
            for k, job in enumerate(todo, 1):
                if minutes and time.time() - t0 > 60 * minutes:
                    print(f'stopping after {minutes} min: {len(todo) - k + 1} pages left', flush=True)
                    break
                b = job['image'].read_bytes()
                if P.digest(b) != job['sha256']:
                    raise SystemExit('image changed: ' + job['id'])
                body = {'messages': [{'role': 'system', 'content': prompt()},
                                     {'role': 'user', 'content': [{'type': 'image_url', 'image_url': {
                                         'url': 'data:image/jpeg;base64,' + base64.b64encode(b).decode()}}]}],
                        'temperature': 0, 'max_tokens': MAX_TOKENS, 'stream': False}
                start = time.time()
                try:
                    r = post(f'http://127.0.0.1:{port}/v1/chat/completions', body, timeout=1800)
                    err = None
                except Exception as exc:  # a failed request is a failed page, kept with its reason
                    r, err = {}, f'{type(exc).__name__}: {exc}'[:300]
                wall = time.time() - start
                choice = (r.get('choices') or [{}])[0]
                raw = (choice.get('message') or {}).get('content') or ''
                finish = choice.get('finish_reason') or 'error'
                text = unfence(raw)
                usage, timings = r.get('usage') or {}, r.get('timings') or {}
                ok = finish == 'stop' and bool(text)
                meta = {'key': KEY, 'job': job['id'], 'page': job.get('page'), 'scale': 'original',
                        'model': f'{REPO}@{REVISION[:12]} Q8_0 + mmproj f16', 'runtime': version,
                        'status': 'ok' if ok else 'failed', 'finish': finish, 'cost': 0, 'wall_s': round(wall, 2),
                        'prompt_tokens': usage.get('prompt_tokens', 0),
                        'completion_tokens': usage.get('completion_tokens', 0),
                        'prompt_tps': round(timings.get('prompt_per_second', 0.0), 1),
                        'gen_tps': round(timings.get('predicted_per_second', 0.0), 1),
                        'load_s': round(load_s, 1), 't': time.time(), **({'error': err} if err else {})}
                P.save(out / (job['id'] + '.raw.json'), {'text': raw})
                P.save(out / (job['id'] + '.json'), {'meta': meta, 'parsed': {'kind': None, 'table': None, 'text': text}
                                                     if ok else None})
                print(f"[{k}/{len(todo)}] {job['id']} {meta['status']} {finish} {meta['wall_s']}s "
                      f"{meta['prompt_tokens']}+{meta['completion_tokens']} tok {meta['gen_tps']} tok/s", flush=True)
        finally:
            proc.terminate()
            try:
                proc.wait(30)
            except subprocess.TimeoutExpired:
                proc.kill()


def reading(path):
    got = json.loads(path.read_text()) if path.exists() else {}
    return got.get('meta') or {}, got.get('parsed')


# The routes each set is paired with: the app's Mac readers and its gateway default on the 96, and on the six the
# incumbents the sweep's pilot table names (model-sweep-20261128.md), with the gateway default.
COMPARE = {
    'owner96': [('apple-vision', 'Apple Vision (Mac)'), ('lightonocr-3-4b-mlx8', 'LightOnOCR-3 4B 8-bit (Mac)'),
                ('qwen3.5-9b-mlx4', 'Qwen3.5-9B 4-bit (Mac)'), ('qwen3.5-4b', 'Qwen3.5-4B, its base (FarmShare)'),
                ('infinity-parser2-pro', 'Infinity-Parser2-Pro (Sherlock)'),
                ('gemini3.7-flash-gw', 'Gemini 3.7 Flash (gateway, cloud)')],
    'pilot6': [('qwen3.6-27b', 'Qwen3.6 27B'), ('lightonocr3-4b', 'LightOnOCR-3 4B'),
               ('infinity-parser2-pro', 'Infinity-Parser2-Pro'), ('churro-3b', 'CHURRO-3B'),
               ('gemini3.7-flash-gw', 'Gemini 3.7 Flash (gateway)')],
}


def bench_scores(which):
    """{route: {page: nes}} from the bench's per-page file (failed pages count 0, as there)."""
    import csv
    want = 'owner96' if which == 'owner96' else 'public895'
    out = {}
    with (RESULTS / 'ocr-scorers-pages.csv').open(newline='') as f:
        for r in csv.DictReader(f):
            if r['set'] == want:
                out.setdefault(r['route'], {})[r['page']] = float(r['nes']) if r['ok'] == 'True' else 0.0
    return out


def report():
    import ocr_panel_score as S
    import ocr_rescore as X
    bench = bench_scores('owner96')
    sets = {}
    # The six: scored here with the bench's own page scorer (ocr_rescore.page_row), as the Inkling pilot was.
    pilot, public = [], bench_scores('pilot6')
    for j in pilot_jobs():
        meta, parsed = reading(OUT['pilot6'] / (j['id'] + '.json'))
        if not meta:
            continue
        text = parsed['text'] if parsed else ''
        row = X.page_row(Path(j['truth']).read_text(), text, j['stratum'], None) if text else {'nes': 0.0}
        pilot.append({'page': j['id'], 'stratum': j['stratum'], 'nes': row['nes'] if parsed else 0.0,
                      'finish': meta['finish'], 'wall_s': meta['wall_s'], 'completion_tokens': meta['completion_tokens'],
                      **{route: public.get(route, {}).get(j['id']) for route, _ in COMPARE['pilot6']}})
    sets['pilot6'] = pilot
    # The 96: the rows ocr_rescore.py --merge wrote for this route.
    mine = bench.get(KEY, {})
    owner = []
    for j in owner_jobs():
        if j['page'] in mine:
            meta, _ = reading(OUT['owner96'] / (j['id'] + '.json'))
            owner.append({'page': j['page'], 'nes': mine[j['page']], 'finish': meta.get('finish'),
                          'wall_s': meta.get('wall_s'), 'completion_tokens': meta.get('completion_tokens'),
                          'gen_tps': meta.get('gen_tps')})
    pairs = {}
    for route, _ in COMPARE['owner96']:
        other = bench.get(route, {})
        rows = [r for r in owner if r['page'] in other]
        if rows:
            pairs[route] = {**S.paired([r['nes'] for r in rows], [other[r['page']] for r in rows]), 'mine': statistics.mean(
                r['nes'] for r in rows), 'theirs': statistics.mean(other[r['page']] for r in rows)}
    sets['owner96'] = owner
    data = {'key': KEY, 'model': f'{REPO}@{REVISION}', 'max_tokens': MAX_TOKENS, 'ctx': CTX, 'sets': sets,
            'owner96_pairs': pairs}
    REPORT_JSON.write_text(json.dumps(data, indent=1) + '\n')
    pct = lambda x: '—' if x is None else f'{100 * x:.2f}'
    md = ['# OCRia-1 on this Mac (W46.eval-new-models)', '',
          f'LlamaIndex\'s OCRia-1 (a Qwen3.5-4B document-parsing fine-tune; open weights 2026-11-24) read through the '
          f'publisher\'s Q8_0 GGUF and f16 vision projector (`{REPO}` at `{REVISION[:12]}`) in Homebrew llama.cpp '
          f'{runtime()}, '
          f'the card\'s prompt as the system message, temperature 0, thinking off, an {MAX_TOKENS:,}-token cap. '
          'No money. Script: `scripts/segbench/ocr_ocria1.py`; per-page aggregates: `ocr-ocria1.json`.', '']
    if pilot:
        md += ['## The sweep\'s six public pilot pages', '',
               'NES strict, 100 = identical after the bench\'s normalisation; a reading cut off at the cap is 0.', '',
               '| Page | OCRia-1 | finish | ' + ' | '.join(n for _, n in COMPARE['pilot6']) + ' |',
               '|---|---:|---|' + '---:|' * len(COMPARE['pilot6'])]
        for r in pilot:
            md.append(f"| {r['stratum']} | {pct(r['nes'])} | {r['finish']} | "
                      + ' | '.join(pct(r[route]) for route, _ in COMPARE['pilot6']) + ' |')
        md.append(f"| **Mean** | **{pct(statistics.mean(r['nes'] for r in pilot))}** | | " + ' | '.join(
            pct(statistics.mean(r[route] or 0 for r in pilot)) for route, _ in COMPARE['pilot6']) + ' |')
        md.append('')
    if owner:
        ok = [r for r in owner if r['finish'] == 'stop']
        md += ["## The owner's 96", '',
               f"{len(owner)} pages read, {len(ok)} answered within the cap. Mean NES strict "
               f"{pct(statistics.mean(r['nes'] for r in owner))}. Median {statistics.median(r['wall_s'] for r in owner):.0f} s "
               f"a page; generation {statistics.median(r['gen_tps'] or 0 for r in owner):.0f} tokens/s (median).", '',
               '| Compared with | n | OCRia-1 | Other | Difference (95% interval) |', '|---|---:|---:|---:|---|']
        for route, name in COMPARE['owner96']:
            if route in pairs:
                p = pairs[route]
                md.append(f"| {name} | {p['n']} | {pct(p['mine'])} | {pct(p['theirs'])} | "
                          f"{100 * p['delta']:+.2f} [{100 * p['lo']:+.2f}, {100 * p['hi']:+.2f}] |")
        md.append('')
        lion, base = pairs.get('lightonocr-3-4b-mlx8'), pairs.get('qwen3.5-4b')
        if lion and base and lion['delta'] < 0 and base['hi'] < 0:
            md += ['**Verdict: not promoted.** It does not beat the Mac reader the app already offers at this size '
                   '(LightOnOCR-3 4B) and it is below its own base, Qwen3.5-4B, on the same pages, so the 895-page '
                   'public run that a promoted route gets is not made.', '']
    if owner:
        md += speed_memory()
        md += groups()
    from ocr_card import card, TRUTH_96, NOISE_96
    md += card(TRUTH_96 + ' The six public pages are scored against their own public ground truth, as in the sweep.',
               "All 96 accuracy pages (the three agreement-only letters excluded, as on the panel), one reading each, and "
               "the sweep's six precommitted public pilot pages (`model-sweep-20261128.md`); none chosen by a route's "
               'reading or by ABBYY text.',
               'The same frozen 2,400 px JPEG q90 inputs, 8,192-token cap and temperature 0 as the compared routes, one '
               "scorer (`ocr_rescore.py`), failed or cut-off readings empty on both sides. The prompt is the card's own "
               '(it warns other prompts change the output format), not the panel prompt, so the gap mixes model and '
               'prompt. Speed and memory are one Apple M3 Pro with 18 GB, one page at a time, other sessions\' work '
               'possible beside it.',
               f'n = {len(owner)} pages, paired on the same pages. ' + NOISE_96 + ' The six are a screen: n = 6 settles '
               'nothing alone.',
               'One quantisation (the publisher\'s Q8_0) in one runtime (llama.cpp) on this Mac. Not run on the 895 '
               'public pages: a Mac-local screen; the 895 would be a cluster run if the 96 promote it. Markup '
               '(HTML tables, page-furniture tags) is scored as written. The sweep inventory asks for a check of '
               "OCRia-1's training data against the Library of Congress and Internet Archive pages before full public "
               'scoring; it was not made, so the six public figures may be flattered. The owner\'s 96 are private '
               'and cannot have been trained on.')
    REPORT_MD.write_text('\n'.join(md) + '\n')
    print('report ->', REPORT_MD)


def runtime():
    """The llama-server version the saved readings record (one version across them, or each named)."""
    seen = sorted({reading(f)[0].get('runtime', '?').removeprefix('version: ') for d in OUT.values() if d.exists()
                   for f in d.glob('*.json') if not f.name.endswith('.raw.json')})
    return ' and '.join(seen) or '(no readings)'


def owner_readings():
    """The 96 accuracy pages with this route's reading, scored as ocr_mac_local.hw_pairs scores a Mac route."""
    import ocr_panel_score as S
    kinds = {r['page']: r['kind'] for r in P.rows()}
    rows = []
    for j in owner_jobs():
        if j['page'] in P.AGREEMENT:
            continue
        meta, parsed = reading(OUT['owner96'] / (j['id'] + '.json'))
        if not meta:
            continue
        truth = (P.TRUTH / 'truth' / (j['page'] + '.txt')).read_text()
        rows.append({'page': j['page'], 'kind': kinds[j['page']], 'meta': meta,
                     'local': {**S.score(truth, parsed['text'] if parsed else ''), 'ok': bool(parsed)}})
    return rows


def groups():
    """ocr_mac_local.write_groups's rows for this route: every page over the 96, then each kind."""
    import csv
    import ocr_panel_score as S
    done = owner_readings()
    with GROUPS.open('w', newline='') as f:
        w = csv.writer(f, lineterminator='\n')
        w.writerow(['model', 'attribute', 'value', 'n', 'ok', 'nes', 'chrf', 'miss', 'add', 'words'])
        for attr, value, rr in [('all', 'accuracy-96', done)] + [
                ('kind', k, [p for p in done if p['kind'] == k]) for k in sorted({p['kind'] for p in done})]:
            a = S.aggregate([{**r['local'], 'cost': 0} for r in rr])
            w.writerow([KEY, attr, value, a['n'], a['ok']] + [repr(a[k]) for k in ('nes', 'chrf', 'miss', 'add')] + [a['words']])
    return [f'Per-kind aggregates: [`{GROUPS.name}`]({GROUPS.name}).', '']


def speed_memory():
    """Seconds a page and memory over every owner original read (agreement-only letters included, as timed).
    Memory per page is the largest `footprint -p` sample of llama-server inside the page's request, plus the weights
    file sizes: Metal maps the GGUFs from disk, and footprint counts only the dirty memory, not those clean pages."""
    metas = [reading(OUT['owner96'] / (j['id'] + '.json'))[0] for j in owner_jobs()]
    metas = [m for m in metas if m]
    weights_gb = WEIGHT_BYTES / 1e9
    samples = []
    if FOOTPRINT.exists():
        for line in FOOTPRINT.read_text().splitlines():
            t, _pid, *mb = line.split('\t')
            if mb and mb[0]:
                v, unit = mb[0].split()
                samples.append((float(t), float(v) / (1 if unit == 'GB' else 1000)))
    peaks = []
    for m in metas:
        got = [gb for t, gb in samples if m['t'] - m['wall_s'] - 5 <= t <= m['t']]
        if got:
            peaks.append(max(got) + weights_gb)
    walls = sorted(m['wall_s'] for m in metas)
    p90 = lambda xs: xs[min(len(xs) - 1, int(0.9 * len(xs)))]
    tps = [m['gen_tps'] for m in metas if m.get('gen_tps')]
    rows = [f'{SPEED}', '',
            f'{len(metas)} of the 99 originals read, one at a time, one server load per collect invocation '
            f"({statistics.median(m['load_s'] for m in metas):.1f} s median recorded load time). Memory: the largest "
            f'5-second `footprint` sample of llama-server during each page, plus the {weights_gb:.2f} GB of weights it '
            f'maps from disk; {len(peaks)} pages had a sample (those read after llama-server\'s RAM prompt cache was '
            'turned off; with it on, the first 32 pages climbed to 9.8 GB of footprint and the heavy lock stopped '
            'the job).', '',
            '| measure | median | 90th percentile | max |', '|---|---:|---:|---:|',
            f'| seconds a page (prompt + generation) | {statistics.median(walls):.1f} | {p90(walls):.1f} | {walls[-1]:.1f} |',
            f'| generation tokens/s | {statistics.median(tps):.1f} | – | – |']
    slow = [m for m in metas if m['wall_s'] > 5 * statistics.median(walls)]
    if slow:
        took = ', '.join(f"{m['wall_s']:.0f} s" for m in slow)
        rows[2] += (f' {len(slow)} pages took over five times the median ({took}), their prompt or generation '
                    'rate a small fraction of every other page\'s, most likely because another heavy job was sharing '
                    'the GPU (the Mac had 17% of its memory free during one of them); the max reflects that, not the '
                    'model.')
    if peaks:
        peaks.sort()
        rows.append(f'| peak memory, GB (footprint + mapped weights) | {statistics.median(peaks):.2f} | '
                    f'{p90(peaks):.2f} | {peaks[-1]:.2f} |')
    return rows + ['']


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('command', choices=['collect', 'status', 'report'])
    ap.add_argument('--set', choices=['owner96', 'pilot6'], default='pilot6')
    ap.add_argument('--limit', type=int)
    ap.add_argument('--minutes', type=float, help='stop before a new page once this long has passed')
    a = ap.parse_args()
    if a.command == 'collect':
        collect(a.set, a.limit, a.minutes)
    elif a.command == 'report':
        report()
    else:
        metas = [reading(f)[0] for f in sorted(OUT[a.set].glob('*.json')) if not f.name.endswith('.raw.json')]
        walls = [m['wall_s'] for m in metas if m.get('status') == 'ok']
        print(f"{a.set}: {len(metas)} read, {len(walls)} ok, finishes "
              f"{ {f: sum(m.get('finish') == f for m in metas) for f in {m.get('finish') for m in metas}} }, "
              f"median wall {statistics.median(walls) if walls else 0:.1f}s")


if __name__ == '__main__':
    main()
