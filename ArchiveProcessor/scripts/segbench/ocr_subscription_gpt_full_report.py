#!/usr/bin/env python3
"""Score the full public Sol OCR run using local receipts and publish aggregates."""
from __future__ import annotations

import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
from statistics import median

import ocr_subscription_gpt as gpt
import ocr_cloud
import ocr_hydrogen_public as hydrogen
import ocr_panel
from ocr_panel_score import paired, score
from ocr_subscription_compare_report import gap, percent, score_reading, seconds, table_row
import routes

RESULTS = Path(__file__).resolve().parents[2] / 'segbench-results'
STEM = 'gpt-subscription-ocr-full'
LABELS = {
    'gpt': 'GPT-6.2 Sol (low)',
    'gemini': 'Gemini 3.7 Flash',
    'hydrogen': 'Gemini 4 Hydrogen (Low)',
    'gemini3.8-flash': 'Gemini 3.8 Flash',
    'qwen3-vl-235b': 'Qwen3-VL 235B',
}


def hydrogen_reply(job):
    reply = json.loads(hydrogen.reply_path(job['id']).read_text())
    meta = reply['meta']
    if (meta['id'], meta['model'], meta['route'], meta['image_sha256']) != (
            job['id'], hydrogen.MODEL, 'agy-subscription', job['sha256']):
        raise SystemExit('A saved Hydrogen receipt does not match the frozen public page.')
    return reply


def reference_prices():
    prices = {}
    for key, (_, provider, precision, _, _) in routes.ROUTES.items():
        catalog = json.loads((routes.RUN / 'catalog' / f'{key}.json').read_text())
        endpoint = next(e for e in catalog['data']['endpoints'] if e['tag'] == provider)
        if endpoint.get('quantization', 'unknown') != (precision or 'unknown'):
            raise SystemExit('A saved reference catalog has a different model precision.')
        prices[key] = endpoint['pricing']
    return prices


def reference_reply(key, job, prices):
    path = routes.RUN / 'responses' / key / f"{job['id']}.json"
    reply = json.loads(path.read_text())
    body = ocr_cloud.body(key, job, prices[key])
    digest = hashlib.sha256(json.dumps(body, sort_keys=True).encode()).hexdigest()
    meta = reply['meta']
    if (meta['job'], meta['model'], meta['request_sha256']) != (job['id'], body['model'], digest):
        raise SystemExit('A saved reference route request has a different page, prompt or model.')
    return reply


def group_result(rows):
    cohorts = defaultdict(list)
    for row in rows:
        for key in row:
            cohorts[key].append(row)
    stats, comparisons = {}, {}
    for key, cohort in cohorts.items():
        values = [row[key][0] for row in cohort]
        times = [row[key][1] for row in cohort]
        stats[key] = {**gpt.summary(values), 'median_seconds': median(times), 'attempt_wall_seconds_sum': sum(times)}
        if key == 'gpt':
            continue
        sol = [row['gpt'][0] for row in cohort]
        both = [(a, b) for a, b in zip(sol, values, strict=True) if a is not None and b is not None]
        comparisons[key] = {
            'strict': paired([a or 0.0 for a in sol], [b or 0.0 for b in values]),
            'both_answered': paired([a for a, _ in both], [b for _, b in both]) if both else None,
        }
    return {'routes': stats, 'pairs': comparisons}


def report(root):
    prompt, jobs = gpt.inputs('895', full_public=True)
    pending = sum(not gpt.destination(root, '895', job).is_file() for job, _ in jobs)
    if pending:
        raise SystemExit(f'{pending} public replies are pending. Complete collection before publishing.')
    if hydrogen.load_manifest()['prompt'] != prompt:
        raise SystemExit('Hydrogen used a different benchmark prompt.')
    truth_paths = gpt.gateway.public_reference()
    prices = reference_prices()
    ocr_panel.CACHE, ocr_panel.MODELS = routes.RUN, routes.ROUTES
    owner = json.loads((RESULTS / 'gpt-subscription-ocr.json').read_text())['sets']['96']
    timing = gpt.FULL / 'collection.log'
    batch_times = ([float(s) for s in re.findall(r'^895: batch wall time ([\d.]+) s$', timing.read_text(), re.M)]
                   if timing.is_file() else [])
    rows, strata = [], defaultdict(list)
    for job, source in jobs:
        sol = gpt.saved_reply(gpt.destination(root, '895', job), gpt.fingerprint(prompt, job))
        gemini = gpt.baseline_reply('895', job, source, prompt)
        hyd = hydrogen_reply(job)
        truth = Path(truth_paths[job['id']]['truth']).read_text()
        stratum = job['stratum']
        row = {
            'gpt': (score_reading(truth, sol, stratum), sol['seconds']),
            'gemini': (score_reading(truth, gemini, stratum), gemini['meta']['wall_s']),
            'hydrogen': (score_reading(truth, hyd, stratum), hyd['meta']['wall_s']),
        }
        if job['images'] == 'reference':
            for key in routes.ROUTES:
                reply = reference_reply(key, job, prices)
                parsed = reply['parsed']
                nes = score(truth, parsed['text'], stratum)['nes'] if parsed else None
                row[key] = (nes, reply['meta']['wall_s'])
        rows.append(row)
        strata[stratum].append(row)
    return {
        'model': gpt.MODEL, 'effort': gpt.EFFORT, 'additional_charges_usd': 0, 'models': LABELS,
        'owner': owner,
        'public': {**group_result(rows), 'strata': {s: group_result(rs) for s, rs in sorted(strata.items())}},
        'timing': {'batches_logged': len(batch_times), 'batch_wall_seconds': round(sum(batch_times), 1)},
    }


def markdown(result):
    public = result['public']
    owner = result['owner']
    timing = result['timing']
    chinese = public['strata']['N5']
    lines = [
        '# GPT-6.2 Sol subscription OCR on the full public benchmark',
        '',
        'GPT read the 895 frozen public pages with the original prompt at low reasoning effort through signed-in '
        'Codex. This run reuses 158 verified public replies, including the original 150-page sample, and the 96 '
        'owner-panel replies. Additional charges were $0.',
        '',
        '| Set | Reader | Usable / attempted | Strict NES | Answered NES | Median seconds |',
        '|---|---|---:|---:|---:|---:|',
    ]

    def route_row(cohort, route, stats):
        return table_row(cohort, LABELS[route], f"{stats['answered']} / {stats['attempted']}",
                         percent(stats['strict_nes']), percent(stats['answered_nes']),
                         seconds(stats.get('median_seconds')))

    lines += [route_row('Owner panel (original results)', key, owner[key]) for key in ('gpt', 'gemini')]
    lines += [route_row('Public 895' if stats['attempted'] == 895 else 'Public reference 440', key, stats)
              for key, stats in public['routes'].items()]
    lines += [
        '',
        'NES is normalized character edit similarity. Strict NES gives unparseable replies zero. Answered NES '
        'averages usable replies. Seconds measure each route’s saved attempt and include its own tool overhead.',
        '',
        f"Sol’s strict gap was {gap(public['pairs']['gemini']['strict'])} points against Gemini 3.7 Flash and "
        f"{gap(public['pairs']['hydrogen']['strict'])} points against Hydrogen, with 95% paired intervals. "
        f"On N5 Chinese print, the strict gap against Hydrogen was "
        f"{gap(chinese['pairs']['hydrogen']['strict'])} points. Hydrogen answered "
        f"{chinese['routes']['hydrogen']['answered']} of {chinese['routes']['hydrogen']['attempted']} pages. "
        f"The gap on pages both answered was {gap(chinese['pairs']['hydrogen']['both_answered'])} points.",
        '',
        f"The Codex attempts sum to {public['routes']['gpt']['attempt_wall_seconds_sum'] / 60:.1f} minutes of individual CLI "
        f"wall time. The {timing['batches_logged']} logged continuation batches took "
        f"{timing['batch_wall_seconds'] / 60:.1f} minutes elapsed, including usage checks and concurrent reads. "
        'These batch logs omit time before collection began and any attempts in unlogged or interrupted batches.',
        '',
        '## Matched differences',
        '',
        'Each difference subtracts the comparator’s score from Sol’s score on the same pages. Intervals are '
        'paired 95% bootstrap intervals in percentage points.',
        '',
        '| Stratum | Comparator | Strict pairs | Strict gap (95% interval) | Both answered | Answered gap (95% interval) |',
        '|---|---|---:|---:|---:|---:|',
    ]
    for name, group in [('All available', public), *public['strata'].items()]:
        for key, pair in group['pairs'].items():
            strict, both = pair['strict'], pair['both_answered']
            lines.append(table_row(name, LABELS[key], strict['n'], gap(strict), both['n'] if both else 0, gap(both)))
    lines += [
        '',
        '## Coverage and accuracy by stratum',
        '',
        '| Stratum | Reader | Usable / attempted | Strict NES | Answered NES | Median seconds |',
        '|---|---|---:|---:|---:|---:|',
    ]
    for name, group in public['strata'].items():
        lines += [route_row(name, key, stats) for key, stats in group['routes'].items()]
    lines += [
        '',
        '## Measurement card',
        '',
        '- **Truth.** Public references are the source datasets’ published transcriptions. The matched owner result '
        'uses the historical truth revision from the [original subscription comparison](gpt-subscription-ocr.md), '
        'which describes drafting, owner adjudication and residual shared-error bias for Gemini.',
        '- **Selection.** Every frozen public page, across all 15 strata. Gemini 3.8 Flash and Qwen3-VL 235B '
        'are paired only on the 440 reference pages where their saved requests match. The historical balanced '
        'sample remains a separate comparison.',
        '- **Comparison.** Codex receipts match the original GPT model, low effort, frozen JPEG hash and prompt '
        'hash. The December continuation used Codex CLI 0.174.0-alpha.17. The Gemini 3.7 Flash, '
        'Gemini 3.8 Flash and Qwen3-VL 235B request hashes verify against the frozen '
        'inputs. Hydrogen receipts match the job, model, route and recorded JPEG hash. Its earlier collector '
        'used the same benchmark prompt after a tool instruction, and its receipts lack a prompt hash. On the '
        'JPEG reconstruction path it recorded the expected digest. All comparisons use the same current public '
        'scorer. The owner figures reuse the historical scoring and references.',
        '- **Noise.** The public intervals use 10,000 matched-page bootstrap resamples. The public run has one '
        'saved Sol reply per page and has no measured rerun floor. The historical owner panel uses its 0.49-point '
        'floor. Treat intervals across zero and owner differences inside that floor as ties.',
        '- **Scope.** These figures cover the selected benchmark images and configured routes. Public '
        'strata differ in size, so the pooled score weights pages equally. The comparisons measure the readers '
        'with their respective harness settings, including tool and generation limits.',
        '',
    ]
    return '\n'.join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=gpt.ROOT)
    args = parser.parse_args()
    result = report(args.root)
    (RESULTS / f'{STEM}.json').write_text(json.dumps(result, indent=2) + '\n')
    (RESULTS / f'{STEM}.md').write_text(markdown(result))


if __name__ == '__main__':
    main()
