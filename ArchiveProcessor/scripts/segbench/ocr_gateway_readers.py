#!/usr/bin/env python3
"""W46.gateway-gpt-claude-readers. Claude OCR through the Stanford gateway on the frozen OCR sets.

  python3 ocr_gateway_readers.py models                 # every gateway model, frozen; picks each family's reader
  python3 ocr_gateway_readers.py estimate               # projected cost per route and set, from cached token usage
  python3 ocr_gateway_readers.py prepare                # the 895's 455 non-reference images, rebuilt and checked
  python3 ocr_gateway_readers.py probe ROUTE            # first public pilot page, to check the request and billing
  python3 ocr_gateway_readers.py run ROUTE 96           # 20 frozen owner pages, selected by kind
  python3 ocr_gateway_readers.py run ROUTE 895          # 45 frozen public pages, three per stratum
  uv run --offline --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy \
      python ocr_gateway_readers.py report              # -> segbench-results/gateway-gpt-claude.{md,json}

ROUTE is claude. Owner review of the pipeline doc, 2026-11-17: GPT had been read only through OpenRouter on the
96 (GPT-5.6 Luna 93.56, GPT-5.4 Mini 94.81) and neither family had a public-set figure. The settings are the gateway
default's (gateway_gemini.body: the panel prompt, temperature 0, low reasoning, 8,192 output tokens); the images are the
ones every other route read: the cloud panel's 2,400 px JPEGs for the 96, and for the 895 the inputs
ocr_gemini37_public.py prepared (the 440 reference images byte for byte, the 455 made alike), checksums checked.

The GPT benchmark moved to the ChatGPT subscription on November 29 (`ocr_subscription_gpt.py`). The existing
GPT rates and model IDs below retain the basis of the historical estimate and can interpret older cached data.
The command-line gateway runner accepts paid requests for Claude only.

Real money on the Stanford PTA. CAP is this item's total over both sets (the $7 rule; the ledger is
CACHE/calls.jsonl, one for the item). Each call counts the larger of the token estimate at the route's list price
and the gateway's own figure (gateway_gemini.charge), and none starts unless a worst-case page still fits.
"""
from __future__ import annotations

import argparse
import collections
import fcntl
import hashlib
import json
import os
import re
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / 'corpus')]
import gateway_gemini as G  # noqa: E402

GEMINI_MODEL = G.MODEL
CACHE = G.REHEARSAL / 'gateway-gpt-claude'
PUBLIC = G.REHEARSAL / 'gemini37-public'     # ocr_gemini37_public.py's prepared 895: manifest and the 455 images
RESULTS = HERE.parents[1] / 'segbench-results'
CAP = 7.00          # the item's total, both routes and both sets; the $7 rule without asking
SETS = ('96', '895')
SAMPLE = 10         # the 895 sample's pages a stratum (L9 has 15), when the whole set is over the cap
PILOT_MODEL = 'claude-sonnet-5-5'
PILOT_PRICE_CEILING = (2.00, 10.00)  # Anthropic list rates, twice the Stanford model metadata on Dec 1
PILOT_PUBLIC_PER_STRATUM = 3
PILOT_OWNER_BY_KIND = {'typewritten': 10, 'printed': 6, 'handwritten': 3, 'mixed': 1}
PILOT_INPUT_ALLOWANCE = 10000

# Each family's readers, strongest first: the first one the gateway lists is the route. $ per million tokens (input,
# output incl. reasoning) are list prices, labelled estimates (the gateway publishes none; its per-call figure is
# recorded beside them). Sources: OpenRouter's catalog cached by W41.ocr-panel-cloud (ocr-panel-cloud/catalog,
# 2026-10) for GPT-5.6 Sol and Luna, GPT-5.4 Mini and Claude Sonnet 5.5; the others are Anthropic's and OpenAI's
# published rates as last recorded, ceilings until the probe's gateway figure replaces them.
FAMILIES = {
    'gpt': [('gpt-5.6-sol', (2.00, 10.00)), ('gpt-5.6', (2.00, 10.00)), ('gpt-5.5', (1.25, 10.00)),
            ('gpt-5.4', (1.25, 10.00)), ('gpt-5.2', (1.25, 10.00)), ('gpt-5.6-luna', (0.10, 0.60)),
            ('gpt-5.4-mini', (0.75, 4.50)), ('gpt-5', (1.25, 10.00))],
    'claude': [('claude-opus-5-5', (5.00, 25.00)), ('claude-opus-5', (5.00, 25.00)),
               ('claude-sonnet-5-5', (2.00, 10.00)), ('claude-sonnet-5', (3.00, 15.00)),
               ('claude-opus-4-6', (5.00, 25.00)), ('claude-sonnet-4-5', (3.00, 15.00))],
}
FAMILY_RE = {'gpt': re.compile(r'gpt', re.I), 'claude': re.compile(r'claude|anthropic', re.I)}
# The estimate's basis on the 96: the OpenRouter panel's billed calls for the same model or its nearest kin, with
# that kin's list price, so a different model's figure is the kin's bill scaled by the price ratio.
PANEL_KIN = {'gpt': ('openai/gpt-5.6-sol', (2.00, 10.00)), 'claude': ('anthropic/claude-sonnet-5.5', (2.00, 10.00))}
EXACT_KIN = {'gpt-5.6-sol': 'openai/gpt-5.6-sol', 'gpt-5.6-luna': 'openai/gpt-5.6-luna',
             'gpt-5.4-mini': 'openai/gpt-5.4-mini', 'claude-sonnet-5-5': 'anthropic/claude-sonnet-5.5'}


def pick(ids, family):
    """The family's strongest reader among the gateway's model ids, with its price; None when it serves none."""
    have = set(ids)
    return next(((m, p) for m, p in FAMILIES[family] if m in have), None)


def configure(route=None):
    G.CACHE = CACHE
    G.CAP = CAP
    if route:
        r = chosen()[route]
        G.MODEL, G.PRICE, G.LABEL = r['model'], tuple(r['price']), r['label']


def chosen():
    f = CACHE / 'routes.json'
    if not f.exists():
        raise SystemExit('run `models` first: no route chosen')
    return json.loads(f.read_text())


def models():
    configure()
    r = G.request('/models', timeout=60)
    r.raise_for_status()
    ids = sorted(m['id'] for m in r.json().get('data', []))
    CACHE.mkdir(parents=True, exist_ok=True)
    (CACHE / 'models.json').write_text(json.dumps(r.json(), indent=1))
    routes = {}
    for fam in ('claude',):
        listed = [i for i in ids if FAMILY_RE[fam].search(i)]
        print(f'{fam}: {", ".join(listed) or "none listed"}')
        unknown = [i for i in listed if i not in dict(FAMILIES[fam])]
        if unknown:
            print(f'  not in the {fam} preference list, so not chosen (add it there if it is stronger): {unknown}')
        got = pick(ids, fam)
        if got:
            routes[fam] = {'model': got[0], 'price': list(got[1]), 'label': got[0] + '-gw'}
    print(f'{len(ids)} models; chosen: {json.dumps(routes)}')
    (CACHE / 'routes.json').write_text(json.dumps(routes, indent=1))


def per_page(family, model, price):
    """Projected $ a page on the 96 and on the 895. The 96: the kin's mean billed cost a call (OpenRouter's bill runs
    2-3 times its token count at list price, so the bill is the basis), times the price ratio when the model is not the
    kin. The 895: the same, times how much more Gemini 3.7 wrote a page there than on the 96 (gemini37-public
    against gateway-gemini), applied to the output share of the bill."""
    calls = [json.loads(x) for x in (G.PANEL / 'calls.jsonl').read_text().splitlines()]
    kin_id, kin_price = PANEL_KIN[family]
    if model in EXACT_KIN:
        kin_id, kin_price = EXACT_KIN[model], price
    kin = [c for c in calls if c.get('model') == kin_id and c.get('status') == 'ok']
    tin = sum(c['prompt_tokens'] for c in kin) / len(kin)
    tout = sum(c['completion_tokens'] for c in kin) / len(kin)
    bill = sum(c['cost'] for c in kin) / len(kin)
    ratio = (tin * price[0] + tout * price[1]) / (tin * kin_price[0] + tout * kin_price[1])

    def mean_out(f):
        rows = [json.loads(x) for x in f.read_text().splitlines()] if f.exists() else []
        rows = [r for r in rows if r.get('http') == 200]
        return sum((r.get('usage') or {}).get('completion_tokens') or 0 for r in rows) / len(rows) if rows else None
    o96, o895 = mean_out(G.REHEARSAL / 'gateway-gemini' / 'calls.jsonl'), mean_out(PUBLIC / 'calls.jsonl')
    scale = o895 / o96 if o96 and o895 else 1.75
    share = tout * price[1] / (tin * price[0] + tout * price[1])
    c96 = bill * ratio
    return {'basis': f'{len(kin)} billed calls of {kin_id}, ${bill:.4f} each', 'per_page_96': c96,
            'per_page_895': c96 * (1 - share + share * scale), 'out_scale_895': round(scale, 2)}


def estimate():
    configure()
    try:
        routes = {f: r for f, r in chosen().items() if f == 'claude'}
    except SystemExit:
        routes = {f: {'model': FAMILIES[f][0][0], 'price': list(FAMILIES[f][0][1])} for f in ('claude',)}
        print('no gateway listing yet: estimating the historical Claude preference')
    total, n = 0.0, len(sample(json.loads((PUBLIC / 'manifest.json').read_text())['jobs'], SAMPLE))
    for fam, r in routes.items():
        e = per_page(fam, r['model'], r['price'])
        a, b = 99 * e['per_page_96'], 895 * e['per_page_895']
        total += a + b
        print(f"{fam} {r['model']} at ${r['price'][0]}/${r['price'][1]} per M ({e['basis']}; 895 output "
              f"x{e['out_scale_895']}): 96 ${a:.2f} (${e['per_page_96']:.4f} a page), 895 ${b:.2f}, "
              f"{SAMPLE} a stratum ({n} pages) ${b * n / 895:.2f}")
    print(f'Claude on both sets about ${total:.2f}; CAP ${CAP:.2f}, spent ${G.spent():.4f}')


def prepare(cache=None):
    """The 895's 455 non-reference images, rebuilt into this item's own cache by ocr_gemini37_public's code and checked
    against its frozen checksums (its own copies were removed when that item finished, W40.cache-budget). The 440
    reference images are read where the reference routes keep them."""
    import ocr_gemini37_public as O
    import routes as R
    cache = CACHE if cache is None else cache
    O.configure()
    want = {j['id']: j['sha256'] for j in json.loads((PUBLIC / 'manifest.json').read_text())['jobs']
            if j['images'] != 'reference'}
    made = 0
    for r in R.frozen():
        jid = R.job_id(r)
        if jid not in want:
            continue
        dest = cache / 'images' / (jid + '.jpg')
        if dest.exists() and hashlib.sha256(dest.read_bytes()).hexdigest() == want[jid]:
            continue
        b = O.image_bytes(r)
        if hashlib.sha256(b).hexdigest() != want[jid]:
            raise SystemExit('rebuilt image differs from the frozen checksum: ' + jid)
        dest.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        dest.write_bytes(b)
        made += 1
    print(f'{len(want)} non-reference images in {cache / "images"}; {made} made now')


def panel_jobs():
    m, jobs = G.panel_manifest()
    out = []
    for j in jobs:
        image = (G.PANEL / 'images' / (j['id'] + '.jpg')).read_bytes()
        if hashlib.sha256(image).hexdigest() != j['sha256']:
            raise SystemExit('image changed: ' + j['id'])
        out.append({'id': j['id'], 'page': j['page'], 'image': image})
    return m['prompt'], out


def sample(jobs, n):
    """n a stratum (every one of a smaller stratum), drawn by a hash of the job id: never by a route's reading."""
    by = collections.defaultdict(list)
    for j in jobs:
        by[j['stratum']].append(j)
    keep = set()
    for s, js in by.items():
        js = sorted(js, key=lambda j: hashlib.sha256(('gateway-gpt-claude|' + j['id']).encode()).hexdigest())
        keep |= {j['id'] for j in js[:n]}
    return [j for j in jobs if j['id'] in keep]


def public_reference():
    import routes as R

    return {R.job_id(row): row for row in R.frozen(R.RESULTS / 'manifest.jsonl')}


def public_jobs(n=None):
    m = json.loads((PUBLIC / 'manifest.json').read_text())
    import routes as R
    jobs = m['jobs'] if n is None else sample(m['jobs'], n)
    out = []
    for j in jobs:
        f = (R.RUN if j['images'] == 'reference' else CACHE) / 'images' / (j['id'] + '.jpg')
        b = f.read_bytes()
        if hashlib.sha256(b).hexdigest() != j['sha256']:
            raise SystemExit('image changed: ' + j['id'])
        out.append({'id': j['id'], 'stratum': j['stratum'], 'image': b})
    return m['prompt'], out


def reply_path(route, set_name, jid):
    return CACHE / route / set_name / (jid + '.json')


def pilot_jobs(set_name):
    if set_name == '895':
        prompt, jobs = public_jobs(PILOT_PUBLIC_PER_STRATUM)
        counts = collections.Counter(job['stratum'] for job in jobs)
        if len(counts) != 15 or set(counts.values()) != {PILOT_PUBLIC_PER_STRATUM}:
            raise SystemExit('The public selection must have three pages in each of 15 strata.')
        return prompt, jobs
    import ocr_panel as panel

    prompt, jobs = panel_jobs()
    kinds = {row['page']: row['kind'] for row in panel.rows() if row['page'] not in panel.AGREEMENT}
    groups = collections.defaultdict(list)
    for job in jobs:
        if job['page'] in kinds:
            groups[kinds[job['page']]].append(job)
    if sum(map(len, groups.values())) != 96 or groups.keys() != PILOT_OWNER_BY_KIND.keys():
        raise SystemExit('The owner selection must come from the 96 scored pages and cover all four kinds.')
    keep = set()
    for kind, count in PILOT_OWNER_BY_KIND.items():
        ranked = sorted(groups[kind], key=lambda job: hashlib.sha256(
            ('gateway-gpt-claude|' + job['id']).encode()).digest())
        if len(ranked) < count:
            raise SystemExit('The owner selection cannot fill its quota.')
        keep.update(job['id'] for job in ranked[:count])
    return prompt, [job for job in jobs if job['id'] in keep]


def run(route, set_name, probe_only=False):
    configure(route)
    if G.MODEL != PILOT_MODEL or G.PRICE != PILOT_PRICE_CEILING:
        raise SystemExit('The pilot requires the verified Sonnet 5.5 route and price ceiling.')
    with (CACHE / 'pilot.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if any(not model_outcome(row) for row in G.ledger()):
            raise SystemExit('An earlier request has an unresolved provider failure.')
        prompt, jobs = pilot_jobs(set_name)
        for job in jobs[:1] if probe_only else jobs:
            pilot_call(route, set_name, job, prompt)


def model_outcome(meta):
    """A billed reading or model failure from the intended OCR route."""
    return (meta['http'] == 200 and not meta.get('provider_error') and meta['model'] == PILOT_MODEL
            and meta['finish'] in ('stop', 'length', 'content_filter', 'refusal'))


def pilot_call(route, set_name, job, prompt):
    """A single paid attempt under the item lock. Stop on uncertainty and retain its reservation."""
    body = G.body(job['image'], prompt)
    digest = hashlib.sha256(json.dumps(body, sort_keys=True).encode()).hexdigest()
    dest = reply_path(route, set_name, job['id'])
    pending = CACHE / 'pilot-pending.json'
    if pending.exists():
        raise SystemExit('An earlier unresolved request still reserves spend. Reconcile it before continuing.')
    if dest.exists():
        meta = json.loads(dest.read_text())['meta']
        if meta['request_sha256'] != digest or not model_outcome(meta) or meta not in G.ledger():
            raise SystemExit('Saved response does not match a settled pilot request.')
        label = 'response' if meta['ok'] else 'failed reading'
        print(f'{set_name}: verified saved {label}', flush=True)
        return
    if any(row['set'] == f'{route}-{set_name}' and row['job'] == job['id'] for row in G.ledger()):
        raise SystemExit('This page already has a billed attempt. Resolve it before another request.')
    reservation = (PILOT_INPUT_ALLOWANCE * G.PRICE[0] + G.MAX_TOKENS * G.PRICE[1]) / 1e6
    if G.spent() + reservation > CAP:
        raise SystemExit('The next request would exceed the item cap.')
    rec = {'set': f'{route}-{set_name}', 'job': job['id'], 'request_sha256': digest}
    with pending.open('x') as journal:
        json.dump({**rec, 'reservation': reservation}, journal)
        journal.flush()
        os.fsync(journal.fileno())
    start = time.monotonic()
    response = G.request('/chat/completions', body)
    reply = response.json()
    usage = reply.get('usage') or {}
    price = G.gateway_cost(response)
    if (not all(type(usage.get(key)) is int and 0 < usage[key] <= limit
                for key, limit in (('prompt_tokens', PILOT_INPUT_ALLOWANCE),
                                   ('completion_tokens', G.MAX_TOKENS)))
            or price is None or not 0 < price <= reservation
            or G.cost(usage) > reservation):
        raise SystemExit(f'{set_name}: HTTP {response.status_code}, billing unconfirmed. Reservation retained.')
    choice = (reply.get('choices') or [{}])[0]
    raw = (choice.get('message') or {}).get('content')
    reading = G.parsed({'raw': raw}) if isinstance(raw, str) else None
    rec.update(http=response.status_code, model=reply.get('model'), finish=choice.get('finish_reason'),
               provider_error=bool(reply.get('error')), usage=usage, cost=G.cost(usage), gateway_cost=price,
               wall_s=round(time.monotonic() - start, 3))
    rec['ok'] = model_outcome(rec) and rec['finish'] == 'stop' and bool(reading and reading['text'].strip())
    with (CACHE / 'calls.jsonl').open('a') as ledger:
        ledger.write(json.dumps(rec) + '\n')
        ledger.flush()
        os.fsync(ledger.fileno())
    dest.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    dest.write_text(json.dumps({'meta': rec, 'raw': raw}))
    pending.unlink()
    if not model_outcome(rec):
        raise SystemExit(f'{set_name}: unexpected provider response. Paid attempts stopped.')
    label = 'response' if rec['ok'] else 'failed reading'
    print(f'{set_name}: verified paid {label}, billed ${price:.5f}, {rec["wall_s"]:.1f}s', flush=True)


def report():
    import statistics

    import ocr_panel as panel
    import ocr_panel_score as score
    import ocr_subscription_gpt as gpt

    configure()
    G.MODEL = GEMINI_MODEL
    model = chosen()['claude']['model']
    ledger = G.ledger()
    if (CACHE / 'pilot-pending.json').exists() or any(not model_outcome(row) for row in ledger):
        raise SystemExit('Resolve provider failures or unaccounted paid attempts before reporting.')
    public_truth = public_reference()
    results = {'model': model, 'sets': {}, 'owner_pending': True, 'cost': G.billed(ledger)}
    for set_name in SETS:
        prompt, jobs = pilot_jobs(set_name)
        paths = [reply_path('claude', set_name, job['id']) for job in jobs]
        if set_name == '96' and not any(path.exists() for path in paths):
            continue
        if not all(path.is_file() for path in paths):
            raise SystemExit(f'{set_name}: the pilot selection is incomplete.')
        matched_prompt, matched_jobs = gpt.inputs(set_name)
        if matched_prompt != prompt:
            raise SystemExit('GPT and gateway OCR prompts do not match.')
        matched = {job['id']: (job, source) for job, source in matched_jobs}
        metrics = collections.defaultdict(list)
        durations = []
        groups = collections.defaultdict(list)
        kinds = {row['page']: row['kind'] for row in panel.rows()} if set_name == '96' else {}
        for page, path in zip(jobs, paths, strict=True):
            job, source = matched[page['id']]
            claude = json.loads(path.read_text())
            request = G.body(page['image'], prompt) | {'model': model}
            digest = hashlib.sha256(json.dumps(request, sort_keys=True).encode()).hexdigest()
            if claude['meta'] not in ledger or claude['meta']['request_sha256'] != digest:
                raise SystemExit('Saved Claude response does not match the frozen request and ledger.')
            replies = {
                'claude': claude,
                'gemini': gpt.baseline_reply(set_name, job, source, prompt),
                'gpt': gpt.saved_reply(gpt.destination(gpt.ROOT, set_name, job), gpt.fingerprint(prompt, job)),
            }
            if set_name == '96':
                truth_path = panel.TRUTH / 'truth' / (job['page'] + '.txt')
                group = kinds[job['page']]
            else:
                truth_path = Path(public_truth[job['id']]['truth'])
                group = job['stratum']
            truth = truth_path.read_text()
            groups[group].append(len(durations))
            durations.append(claude['meta']['wall_s'])
            for route, reply in replies.items():
                reading = None if route == 'claude' and not claude['meta']['ok'] else G.parsed(reply)
                metrics[route].append(score.score(truth, reading['text'], job.get('stratum', 'S0'))['nes']
                                      if reading else None)
        claude_stats = gpt.summary(metrics['claude'])
        claude_stats['median_seconds'] = statistics.median(durations)
        comparisons = {r: score.paired([x or 0.0 for x in metrics['claude']], [x or 0.0 for x in metrics[r]])
                       for r in ('gemini', 'gpt')}
        results['sets'][set_name] = {
            'claude': claude_stats,
            'gemini': gpt.summary(metrics['gemini']),
            'gpt': gpt.summary(metrics['gpt']),
            'strict_differences': comparisons,
            'groups': {group: {r: gpt.summary([values[i] for i in indices])
                               for r, values in metrics.items()} for group, indices in sorted(groups.items())},
        }
    if '895' not in results['sets']:
        raise SystemExit('The public pilot must be complete before reporting.')
    results['owner_pending'] = '96' not in results['sets']

    names = {'claude': 'Claude Sonnet 5.5', 'gemini': 'Gemini 3.7 Flash', 'gpt': 'GPT-6.2 Sol (low)'}
    cohort_names = {'96': 'Owner sample', '895': 'Public sample'}
    lines = ['# Claude OCR through the Stanford AI API Gateway', '',
             '| Set | Reader | Answered / attempted | Strict NES | Answered NES |',
             '|---|---|---:|---:|---:|']
    for set_name, data in results['sets'].items():
        for route, name in names.items():
            stats = data[route]
            answered = f"{stats['answered_nes']:.2%}" if stats['answered_nes'] is not None else '—'
            lines.append(f"| {cohort_names[set_name]} | {name} | {stats['answered']} / {stats['attempted']} | "
                         f"{stats['strict_nes']:.2%} | {answered} |")
    lines.extend(['', '## Paired strict NES differences', '',
                  '| Set | Claude minus | Difference (points) | 95% interval |',
                  '|---|---|---:|---:|'])
    for set_name, data in results['sets'].items():
        for route, interval in data['strict_differences'].items():
            lines.append(f"| {cohort_names[set_name]} | {names[route]} | {100 * interval['delta']:+.2f} | "
                         f"{100 * interval['lo']:+.2f} to {100 * interval['hi']:+.2f} |")
    cost = results['cost']
    lines.extend(['', f"Stanford billed ${cost['gateway']:.5f} across {cost['gateway_calls']} paid requests. "
                  f"The item ledger accounts for ${cost['charged']:.5f} at the higher of the list-rate estimate "
                  'and the reported charge for each call. The first probe is included.'])
    for set_name, data in results['sets'].items():
        lines.append(f"Median Sonnet request time on the {cohort_names[set_name].lower()} was "
                     f"{data['claude']['median_seconds']:.1f} seconds.")
    if results['owner_pending']:
        lines.extend(['', 'The owner sample is pending.'])
    lines.extend(['', '## Measurement card', '',
                  '- **Truth.** Public transcriptions are independent of these runs. Claude Opus 5.5 and Gemini '
                  '3.8 Flash drafted the owner reference. The owner adjudicated their disagreements. Sonnet and '
                  'the Gemini comparator each share a drafter family. The owner later checked 59 selected places '
                  'on 20 pages and disagreements with third-family readers on 16 handwritten pages, with 19 typed '
                  'controls. These checks cover selected spans across the parent panel. Agreed words can still '
                  'carry a shared error into the pilot scores. [Reference construction and audits](ocr-truth.md)',
                  '- **Selection.** Public pages are the first three by frozen job-ID hash in each of 15 strata. '
                  'The owner pilot selected 10 typed, six printed, three handwritten and one mixed photograph '
                  'by hash within kind. Its parent draw replaced 19 pages where Apple Vision read fewer than '
                  '20 words. The 96-page frame excludes three extra agreement-only letters and still includes '
                  'words the drafters agreed on within the selected pages.',
                  '- **Comparison.** Readers share the frozen JPEGs and OCR prompt. Claude and Gemini request low '
                  'reasoning and an 8,192-token ceiling through Stanford. GPT uses low effort through Codex CLI, '
                  'which adds a transcription instruction. Strict NES scores failed reads as zero. All 45 public '
                  'pages and their saved GPT and Gemini replies are reused from the '
                  '[150-page GPT subscription study](gpt-subscription-ocr.md), which took the first ten per stratum '
                  'under the same hash rule. The pilot adds Sonnet readings on those pages.',
                  '- **Noise.** Paired 95% bootstrap intervals resample the matched pages against the fixed '
                  'references. They quantify variation within each sampled panel. Drafter-family effects, Vision '
                  'screening and dependence on the larger public study are outside those intervals. One Claude '
                  'request per page. The 0.24-point Gemini full owner rerun spread is context for the owner panel.',
                  '- **Scope.** Results describe the 20 Vision-screened photographs and 45 public pages. '
                  'The public GPT–Gemini comparison is a subset of the larger study.'])
    (RESULTS / 'gateway-gpt-claude.json').write_text(json.dumps(results, indent=2, allow_nan=False) + '\n')
    (RESULTS / 'gateway-gpt-claude.md').write_text('\n'.join(lines) + '\n')
    print('\n'.join(lines))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('command', choices=['models', 'estimate', 'prepare', 'probe', 'run', 'report'])
    ap.add_argument('route', nargs='?', choices=['claude'])
    ap.add_argument('set', nargs='?', choices=SETS)
    a = ap.parse_args()
    if a.command in ('probe', 'run') and not a.route:
        ap.error('a route is needed')
    if a.command == 'run' and not a.set:
        ap.error('a set is needed')
    {'models': models, 'estimate': estimate, 'prepare': prepare, 'report': report,
     'probe': lambda: run(a.route, '895', probe_only=True),
     'run': lambda: run(a.route, a.set)}[a.command]()


if __name__ == '__main__':
    main()
