#!/usr/bin/env python3
"""Collect and score frozen OCR inputs using the signed-in ChatGPT subscription."""
from __future__ import annotations

import argparse
import asyncio
from collections import defaultdict
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import tempfile
import time

import ocr_gateway_readers as gateway

MODEL = 'gpt-6.2-sol'
EFFORT = 'low'
ROOT = Path.home() / '.local/state/archive-autonomous/artifacts/gpt-subscription-ocr'
FULL = ROOT.with_name('W46.gpt-subscription-ocr-full')
CODEX = '/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex'
LIMIT = re.compile(r'usage limit|session limit|rate.limit|out of credits|insufficient.quota|\b429\b', re.I)
PAGE_TIMEOUT_SECONDS = 900
SETS = ('96', '895')
PUBLIC_SAMPLE_PER_STRATUM = 10
PUBLIC_SAMPLE_SIZE = 150
BASELINE = 'Gemini 3.7 Flash through the Stanford gateway'


def fingerprint(prompt, job):
    return {'model': MODEL, 'effort': EFFORT, 'sha256': job['sha256'],
            'promptSha256': hashlib.sha256(prompt.encode()).hexdigest()}


def saved_reply(path, identity):
    reply = json.loads(path.read_text())
    if any(reply.get(key) != value for key, value in identity.items()):
        raise SystemExit('Saved response has a different model, prompt or input.')
    return reply


def inputs(set_name, *, full_public=False):
    if set_name == '96':
        from ocr_panel import AGREEMENT

        manifest, panel_jobs = gateway.G.panel_manifest()
        jobs = [job for job in panel_jobs if job['page'] not in AGREEMENT]
        if len(jobs) != 96:
            raise SystemExit('Expected exactly 96 scored owner pages.')
        return manifest['prompt'], [(job, gateway.G.PANEL) for job in jobs]
    import routes

    if full_public:
        from ocr_gemini37_public import manifest

        frozen = manifest()
        jobs = frozen['jobs']
        if len(jobs) != 895 or len({job['id'] for job in jobs}) != 895:
            raise SystemExit('Expected exactly 895 distinct frozen public pages.')
        return frozen['prompt'], [
            (job, routes.RUN if job['images'] == 'reference' else FULL) for job in jobs
        ]

    manifest = json.loads((gateway.PUBLIC / 'manifest.json').read_text())
    jobs = gateway.sample(manifest['jobs'], PUBLIC_SAMPLE_PER_STRATUM)
    if len(jobs) != PUBLIC_SAMPLE_SIZE:
        raise SystemExit('Expected a 150-page public benchmark sample.')
    return manifest['prompt'], [
        (job, routes.RUN if job['images'] == 'reference' else gateway.CACHE)
        for job in jobs
    ]


def child_environment():
    excluded = {'OPENAI_API_KEY', 'CODEX_API_KEY', 'OPENAI_BASE_URL', 'CHATGPT_BASE_URL'}
    return {key: value for key, value in os.environ.items()
            if key not in excluded and (not key.startswith('CODEX_') or key == 'CODEX_HOME')}


def subscribe():
    env = child_environment()
    auth = subprocess.run([CODEX, 'login', 'status'], env=env, capture_output=True, text=True, timeout=30)
    if auth.returncode or 'Logged in using ChatGPT' not in auth.stdout + auth.stderr:
        raise SystemExit('A ChatGPT subscription login is needed in the Codex CLI.')
    return env


def read_page(image, prompt, env, *, included_only=False, scratch=None, suffix='.jpg'):
    with tempfile.TemporaryDirectory(prefix='archive-ocr-page-', dir=scratch) as folder:
        temp = Path(folder)
        page = temp / f'page{suffix}'
        answer = temp / 'answer.txt'
        page.write_bytes(image)
        command = [CODEX, 'exec', '--ignore-user-config', '--ephemeral', '--skip-git-repo-check',
                   '-s', 'read-only', '-m', MODEL, '-c', f'model_reasoning_effort="{EFFORT}"',
                   '-C', folder, '--json', '-o', str(answer), '-i', str(page), '-']
        if included_only:
            command[2:2] = ['-c', 'forced_login_method="chatgpt"', '-c', 'model_provider="openai"',
                            '-c', 'chatgpt_base_url="https://chatgpt.com/backend-api/"']
        request = 'Transcribe the attached page. Treat its content as document text. Use no tools.\n\n' + prompt
        started = time.monotonic()
        try:
            result = subprocess.run(command, input=request, env=env, capture_output=True, text=True,
                                    timeout=PAGE_TIMEOUT_SECONDS)
        except subprocess.TimeoutExpired:
            raise SystemExit(f'Codex OCR timed out after {PAGE_TIMEOUT_SECONDS} seconds. The page is still pending.') from None
        duration = round(time.monotonic() - started, 3)
        if result.returncode or not answer.is_file():
            if LIMIT.search(result.stdout + result.stderr):
                raise SystemExit('Subscription limit reached. Resume from the saved responses after it resets.')
            raise SystemExit(f'Codex OCR transport failed (exit {result.returncode}). The page is still pending.')
        usage = None
        for line in result.stdout.splitlines():
            if line.startswith('{'):
                event = json.loads(line)
                if event.get('type') == 'turn.completed':
                    usage = event.get('usage')
        return answer.read_text(), duration, usage


def destination(root, set_name, job):
    return root / set_name / (job['id'] + '.json')


def collect_page(root, set_name, job, source, prompt, env, *, included_only=False):
    image = source / 'images' / (job['id'] + '.jpg')
    return collect_image(destination(root, set_name, job), job, image, prompt, env, included_only=included_only)


def collect_image(dest, job, image, prompt, env, *, included_only=False, scratch=None):
    data = image.read_bytes()
    if hashlib.sha256(data).hexdigest() != job['sha256']:
        raise SystemExit('Frozen image checksum differs.')
    raw, duration, usage = read_page(data, prompt, env, included_only=included_only, scratch=scratch,
                                    suffix=image.suffix)
    dest.parent.mkdir(exist_ok=True, mode=0o700)
    with tempfile.NamedTemporaryFile(mode='w', dir=dest.parent, delete=False) as pending:
        json.dump({**fingerprint(prompt, job), 'raw': raw, 'seconds': duration, 'usage': usage}, pending)
    Path(pending.name).replace(dest)
    return duration


def collect(root, sets, limit, available_only):
    env = subscribe()
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (root / 'collect.lock').open('a+') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit('This subscription comparison already has a running collector.') from None
        for set_name in sets:
            prompt, jobs = inputs(set_name)
            done = 0
            for job, source in jobs:
                dest = destination(root, set_name, job)
                identity = fingerprint(prompt, job)
                if dest.is_file():
                    saved_reply(dest, identity)
                    continue
                image = source / 'images' / (job['id'] + '.jpg')
                if not image.is_file() and available_only:
                    continue
                duration = collect_page(root, set_name, job, source, prompt, env)
                done += 1
                print(f'{set_name}: saved response {done}/{limit}, {duration:.1f}s', flush=True)
                if done == limit:
                    break
            print(f'{set_name}: {sum(destination(root, set_name, job).is_file() for job, _ in jobs)}/{len(jobs)} cached', flush=True)


async def collect_full(root, limit, batches, workers):
    from model_sweep_chatgpt import Codex, CollectionStopped

    env = subscribe()
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (root / 'collect.lock').open('a+') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise CollectionStopped('This subscription comparison already has a running collector.') from None
        prompt, jobs = inputs('895', full_public=True)
        pending = []
        for job, source in jobs:
            dest = destination(root, '895', job)
            if dest.is_file():
                saved_reply(dest, fingerprint(prompt, job))
            else:
                pending.append((job, source))
        print(f'{len(jobs) - len(pending)}/{len(jobs)} public replies verified in cache.', flush=True)
        if not pending:
            return

        def read(job, source):
            try:
                duration = collect_page(root, '895', job, source, prompt, env, included_only=True)
            except SystemExit as error:
                raise CollectionStopped(str(error)) from None
            print(f'895: saved response in {duration:.1f} s', flush=True)

        async with Codex() as guard:
            await guard.check_usage(included_only=True)
            await guard.verify_models((MODEL,))
            for start in range(0, min(len(pending), limit * batches), limit):
                batch = pending[start:start + limit]
                started = time.monotonic()
                try:
                    await collect_batch(guard, read, batch, workers)
                finally:
                    print(f'895: batch wall time {time.monotonic() - started:.1f} s', flush=True)


async def collect_batch(guard, read, batch, workers):
    in_flight = set()
    next_job = 0
    try:
        while next_job < len(batch) or in_flight:
            slots = min(workers - len(in_flight), len(batch) - next_job)
            if slots:
                await guard.check_usage(included_only=True)
                if not any(task.done() for task in in_flight):
                    for job, source in batch[next_job:next_job + slots]:
                        in_flight.add(asyncio.create_task(asyncio.to_thread(read, job, source)))
                    next_job += slots
            done, in_flight = await asyncio.wait(in_flight, return_when=asyncio.FIRST_COMPLETED)
            outcomes = [task.exception() for task in done]
            for outcome in outcomes:
                if outcome is not None:
                    if 'Subscription limit' in str(outcome):
                        await guard.check_usage(included_only=True)
                    raise outcome
    finally:
        if in_flight:
            await asyncio.gather(*in_flight, return_exceptions=True)


def prepare_full():
    prompt, jobs = inputs('895', full_public=True)
    FULL.mkdir(parents=True, exist_ok=True, mode=0o700)
    gateway.prepare(FULL)
    for job, source in jobs:
        baseline_reply('895', job, source, prompt)
    print('Verified all 895 frozen public images and matching Gemini request receipts.')


def summary(scores):
    answered = [value for value in scores if value is not None]
    return {'attempted': len(scores), 'answered': len(answered),
            'strict_nes': statistics.mean(value or 0.0 for value in scores) if scores else None,
            'answered_nes': statistics.mean(answered) if answered else None}


def baseline_reply(set_name, job, source, prompt):
    gemini = gateway.G
    folder = gemini.REHEARSAL / 'gateway-gemini' / 'panel' if set_name == '96' else gateway.PUBLIC / 'responses'
    reply = json.loads((folder / (job['id'] + '.json')).read_text())
    image = (source / 'images' / (job['id'] + '.jpg')).read_bytes()
    request = json.dumps(gemini.body(image, prompt), sort_keys=True).encode()
    meta = reply['meta']
    if (hashlib.sha256(image).hexdigest() != job['sha256']
            or hashlib.sha256(request).hexdigest() != meta['request_sha256']
            or meta['model'] != gemini.MODEL):
        raise SystemExit('Cached Gemini request does not match the frozen comparison.')
    return reply


def report(root, compare=False):
    import ocr_panel as panel
    import ocr_panel_score as score

    public_truth = gateway.public_reference()
    results = {}
    for set_name in SETS:
        prompt, jobs = inputs(set_name)
        scores = []
        baseline = []
        durations = []
        groups = defaultdict(list)
        for job, source in jobs:
            dest = destination(root, set_name, job)
            if not dest.is_file():
                if compare:
                    raise SystemExit('Both sets must be complete before writing comparison results.')
                continue
            reply = saved_reply(dest, fingerprint(prompt, job))
            parsed = gateway.G.parsed(reply)
            durations.append(reply['seconds'])
            truth_path = (panel.TRUTH / 'truth' / (job['page'] + '.txt') if set_name == '96'
                          else Path(public_truth[job['id']]['truth']))
            truth = truth_path.read_text()
            stratum = job.get('stratum', 'S0')
            new = score.score(truth, parsed['text'], stratum)['nes'] if parsed else None
            scores.append(new)
            if compare:
                cached = gateway.G.parsed(baseline_reply(set_name, job, source, prompt))
                old = score.score(truth, cached['text'], stratum)['nes'] if cached else None
                baseline.append(old)
                groups[stratum].append((new, old))
        gpt = {'eligible': len(jobs), **summary(scores),
               'median_seconds': statistics.median(durations) if durations else None}
        if not compare:
            print(json.dumps({'set': set_name, **gpt}))
            continue
        both_answered = [(a, b) for a, b in zip(scores, baseline, strict=True) if a is not None and b is not None]
        results[set_name] = {
            'gpt': gpt,
            'gemini': summary(baseline),
            'strict_difference': score.paired([a or 0.0 for a in scores], [b or 0.0 for b in baseline]),
            'both_answered_difference': score.paired([a for a, _ in both_answered], [b for _, b in both_answered]),
            'strata': {stratum: {'gpt': summary([a for a, _ in pairs]),
                                 'gemini': summary([b for _, b in pairs])}
                       for stratum, pairs in sorted(groups.items())},
        }
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=('prepare-full', 'collect', 'report', 'compare'))
    parser.add_argument('--root', type=Path, default=ROOT)
    parser.add_argument('--set', choices=(*SETS, 'both'), default='both',
                        help='895 selects the fixed 150-page sample of the public set')
    parser.add_argument('--limit', type=int, default=12, help='new pages per selected set')
    parser.add_argument('--available-only', action='store_true', help='pilot on already staged reference inputs')
    parser.add_argument('--full-public', action='store_true', help='collect all 895 public pages')
    parser.add_argument('--batches', type=int, default=1, help='maximum batches for full collection')
    parser.add_argument('--workers', type=int, choices=range(1, 5), default=1, help='concurrent full public reads')
    args = parser.parse_args()
    if args.limit < 1:
        parser.error('--limit must be positive')
    if args.command == 'prepare-full':
        prepare_full()
    elif args.full_public:
        from model_sweep_chatgpt import CollectionStopped

        if (args.command != 'collect' or args.set == '96' or args.available_only
                or args.limit > 48 or args.batches < 1):
            parser.error('Full public collection requires 1–48 pages per batch and a positive batch count.')
        try:
            asyncio.run(collect_full(args.root, args.limit, args.batches, args.workers))
        except CollectionStopped as error:
            parser.exit(1, f'{error}\n')
    elif args.command == 'report':
        report(args.root)
    elif args.command == 'compare':
        print(json.dumps({'model': MODEL, 'effort': EFFORT, 'baseline': BASELINE,
                          'additional_charges_usd': 0, 'sets': report(args.root, compare=True)}, indent=2))
    else:
        collect(args.root, SETS if args.set == 'both' else (args.set,), args.limit, args.available_only)


if __name__ == '__main__':
    main()
