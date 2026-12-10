#!/usr/bin/env python3
"""Cross-family refute-check for the measurement review (W46.measure-review), through the Stanford gateway.

Owner Decision 3 (2026-12-02): a finding enters the queue only after a *different model family* has tried to
refute it. The engine's non-Claude subscriptions (Codex, Gemini) are often at their weekly limit when the review
falls due (pass 21 waited two days for Codex). This sends the pass's claims packet, a self-contained markdown
file of claims plus the cited evidence excerpts (code, aggregates and plan text only, never a page image or a
page's text), to a non-Claude model on the gateway and stores the reply beside it. It is route 3 of the owner's
routing hierarchy (root CLAUDE.md, 2026-12-05) and is used only when routes 1 and 2 cannot serve.

    python3 ops/agent/measure-review-refute.py PACKET.md [--model gpt-5.6-luna] [--effort high] [--out DIR]

The reply lands in DIR (default: the packet's own folder when it lives under the bench cache, else
~/Library/Caches/ArchiveSuiteRehearsal/measure-review/<packet stem>/) as
<model>.md with a <model>.json beside it holding the usage, the price estimate and the gateway's own cost figure.
Spend is counted against CAP from the returned token usage at PRICE (an estimate: the gateway publishes no
price; its x-litellm-response-cost header is recorded beside it) and appended to calls.jsonl in DIR. The key is
read from the Keychain by gateway_gemini.api_key, never printed or written.
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / 'ArchiveProcessor/scripts/segbench'))

# $ per million tokens (input, output incl. reasoning). Luna's figures are ent_truth.py's; the DeepSeek figure is
# its published list rate. A model not listed here is refused rather than guessed at.
PRICE = {'gpt-5.6-luna': (0.20, 1.20), 'gpt-5.4': (0.20, 1.20), 'DeepSeek-V3.2': (0.28, 0.42)}
FAMILY = {'gpt-5.6-luna': 'OpenAI', 'gpt-5.4': 'OpenAI', 'DeepSeek-V3.2': 'DeepSeek'}
CAP = 1.00            # per pass, far under the $7 rule; a review has never needed more than a few cents
MAX_TOKENS = 16000

SYSTEM = """You are an independent, adversarial reviewer of OCR / document-layout benchmark measurements for an
archival-software project. Another model family (Claude) drafted the numbered CLAIMS below from result reports,
scoring code and tracker text; excerpts of the cited evidence follow each claim. Your job is to try to REFUTE each
claim using only the evidence given and ordinary statistical reasoning. For each claim answer, in this order:
VERDICT: stands | narrowed | withdrawn — then one paragraph of reasons that cites the evidence excerpts by their
labels, states any counter-evidence or missing evidence, and gives the narrower wording if narrowed. Judge the
six flaw classes the review uses: (1) truth weaker than or circular with what it judges; (2) selection by a tested
route or by convenience; (3) noise read as a result; (4) unequal comparisons; (5) a verdict that sets a default,
route or threshold, or closes work, on too little; (6) stale or cyclic dependencies. Be concrete and brief; do not
restate the claims; do not invent figures that are not in the excerpts. End with a line
'MODEL: <your model name as you know it>' and a line 'MISSED: ...' naming any flaw in the evidence that the claims
did not raise, or 'MISSED: none'."""


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('packet', type=Path)
    ap.add_argument('--model', default='gpt-5.6-luna', choices=sorted(PRICE))
    ap.add_argument('--effort', default='high', choices=['low', 'medium', 'high'])
    ap.add_argument('--out', type=Path)
    a = ap.parse_args(argv)

    import gateway_gemini as G
    packet = a.packet.resolve()
    inside = G.REHEARSAL.resolve() in packet.parents
    out = a.out or (packet.parent if inside else G.REHEARSAL / 'measure-review' / packet.stem)
    out.mkdir(parents=True, exist_ok=True)
    ledger = out / 'calls.jsonl'
    spent = sum(json.loads(x).get('cost', 0) for x in ledger.read_text().splitlines()) if ledger.exists() else 0.0
    text = a.packet.read_text()
    pi, po = PRICE[a.model]
    worst = (len(text) / 3 * pi + MAX_TOKENS * po) / 1e6
    if spent + worst > CAP:
        raise SystemExit(f'cap: ${spent:.4f} spent of ${CAP} and the call could cost ${worst:.4f}')

    body = {'model': a.model, 'temperature': 0, 'max_tokens': MAX_TOKENS, 'reasoning_effort': a.effort,
            'messages': [{'role': 'system', 'content': SYSTEM}, {'role': 'user', 'content': text}]}
    t = time.time()
    r = None
    for attempt in range(3):
        r = G.request('/chat/completions', body, timeout=900)
        if r.status_code in (429, 500, 502, 503, 504) and attempt < 2:
            time.sleep(15 * (attempt + 1))
            continue
        break
    got = r.json() if r.headers.get('content-type', '').startswith('application/json') else {'raw': r.text[:2000]}
    usage = got.get('usage') or {}
    cost = ((usage.get('prompt_tokens') or 0) * pi + (usage.get('completion_tokens') or 0) * po) / 1e6
    choice = (got.get('choices') or [{}])[0]
    reply = (choice.get('message') or {}).get('content') or ''
    rec = {'packet': str(a.packet), 'model': got.get('model') or a.model, 'family': FAMILY[a.model],
           'effort': a.effort, 'http': r.status_code, 't': t, 'wall_s': round(time.time() - t, 1),
           'usage': usage, 'cost': round(cost, 6), 'finish': choice.get('finish_reason')}
    rec = G.with_gateway_cost(rec, r)
    with ledger.open('a') as fh:
        fh.write(json.dumps(rec) + '\n')
    (out / f'{a.model}.json').write_text(json.dumps({**rec, 'error': None if reply else got}, indent=1))
    (out / f'{a.model}.md').write_text(reply)
    print(json.dumps(rec, indent=1))
    if not reply:
        print('NO REPLY TEXT; see the .json', file=sys.stderr)
        return 1
    print(f'reply: {out / (a.model + ".md")} ({len(reply)} chars)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
