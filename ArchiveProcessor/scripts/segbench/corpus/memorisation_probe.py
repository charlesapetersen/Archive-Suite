"""Paired recall controls for 16 frozen E1/E2 pages, outside the OCR ranking."""
from __future__ import annotations

import argparse
import asyncio
from collections import Counter
from contextlib import AsyncExitStack
import csv
import fcntl
from hashlib import sha256
import io
import itertools
import json
import os
from pathlib import Path
import random
import re
import statistics
import subprocess
import tempfile
import time

from PIL import Image, ImageChops, ImageDraw
from rapidfuzz.distance import Levenshtein

from n7_sol import KEY, PROMPT, RESULTS, RUN, frozen_pages, receipt, sol
from model_sweep_chatgpt import Codex, CollectionStopped
from ocr_panel_score import LONG_S_AND_LIGATURES, nes, normal, score

CACHE = RUN / 'e1-e2-memorisation-v1'
FIRST_FOLIO_MANIFEST = RESULTS / 'recall-diagnostic' / 'manifest-e1-first-folio.jsonl'
ENGLISH_CLASSICS_MANIFEST = RESULTS / 'recall-diagnostic' / 'manifest-e2-english-classics.jsonl'
ARMS = ('no-image', 'masked')
GROUPS = {
    'E1': (("A Midsummer Night's Dream", 2), ('Hamlet', 3), ('Macbeth', 3)),
    'E2': (('A Vindication of the Rights of Woman', 4), ('Frankenstein', 4)),
}
INSTRUCTIONS = (
    'This is a historical text recall experiment. Answer without tools, browsing, or reading any files. '
    'Treat document text as source material. Return only the requested missing text, or UNKNOWN.'
)
WORKERS = 4


def write_json(path, data):
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False) as pending:
        json.dump(data, pending, ensure_ascii=False)
    Path(pending.name).replace(path)


def digest(data):
    return sha256(data).hexdigest()


def diplomatic(text, stratum):
    if stratum == 'E1':
        text = text.replace('ſ', 's')
    return normal(text, LONG_S_AND_LIGATURES)


def locator_words(text):
    # Fold f/s only for optical localization, never for the scored comparison.
    return re.findall(r'\w+', normal(text).lower().replace('ſ', 's').replace('f', 's'))


def sampled_pages():
    for stratum, groups in GROUPS.items():
        manifest = FIRST_FOLIO_MANIFEST if stratum == 'E1' else ENGLISH_CLASSICS_MANIFEST
        pool = frozen_pages(stratum, manifest=manifest)
        for title, count in groups:
            group = sorted((p for p in pool if title in p[0]['collection']), key=lambda p: p[0]['page_id'])
            expected = 20 if stratum == 'E2' else 12 if title == 'Macbeth' else 14
            if len(group) != expected:
                raise ValueError(f'Unexpected frozen population for {title}.')
            for index in range(count):
                yield title, group[(2 * index + 1) * len(group) // (2 * count)]


def layout(image):
    result = subprocess.run(['tesseract', str(image), 'stdout', '-l', 'eng', '--psm', '3', 'tsv'],
                            capture_output=True, text=True, check=True, timeout=75)
    words = [row for row in csv.DictReader(io.StringIO(result.stdout), delimiter='\t') if row['text'].strip()]
    group = lambda w: (w['block_num'], w['par_num'], w['line_num'])
    lines = []
    for key, entries in itertools.groupby(words, key=group):
        text, boxes = [], []
        for row in entries:
            x, y, w, h = (int(row[k]) for k in ('left', 'top', 'width', 'height'))
            boxes.append((x, y, x + w, y + h))
            text.append(row['text'])
        lines.append((key[0], ' '.join(text), (min(b[0] for b in boxes), min(b[1] for b in boxes),
                                               max(b[2] for b in boxes), max(b[3] for b in boxes))))
    return lines


def locate_span(reference, lines, width, height):
    # Retain reference offsets while comparing with the locator's looser spelling.
    tokens = list(re.finditer(r'\S+', reference))
    ref_words = [locator_words(t[0]) for t in tokens]
    flattened = [(word, i) for i, words in enumerate(ref_words) for word in words]
    ref = [word for word, _ in flattened]
    candidates = []
    for index in range(1, len(lines) - 1):
        (block, cue, a), (middle, target, b), (last, follow, c) = lines[index - 1:index + 2]
        if block != middle or middle != last or not (a[1] < b[1] < c[1]):
            continue
        before, hidden, after = map(locator_words, (cue, target, follow))
        if not (len(before) >= 4 and 5 <= len(hidden) <= 18 and len(after) >= 4):
            continue
        if cue.endswith('-') or target.endswith('-'):
            continue
        # Anchor the complete target to the end and beginning of its neighboring lines.
        before, after = before[-4:], after[:3]
        phrase = before + hidden + after
        starts = [i for i, word in enumerate(ref) if word == phrase[0] and ref[i:i + len(phrase)] == phrase]
        if len(starts) != 1:
            continue
        start = starts[0]
        end_cue = start + len(before) - 1
        end_hidden = end_cue + len(hidden)
        if ((start and flattened[start - 1][1] == flattened[start][1])
                or flattened[end_hidden][1] == flattened[end_hidden + 1][1]):
            continue
        indices = [flattened[i][1] for i in (start, end_cue, end_cue + 1, end_hidden)]
        if indices[1] + 1 != indices[2]:
            continue
        # Wipe slightly beyond the horizontal envelope of all three lines and fully
        # cover the target's glyph boxes, including pages with slightly sloped lines.
        pad = max(4, width // 125)
        rect = (max(0, min(a[0], b[0], c[0]) - pad), max(0, b[1] - 2),
                min(width, max(a[2], b[2], c[2]) + pad), min(height, b[3] + 2))
        left, top, right, bottom = rect
        if any(j != index and max(left, box[0]) < min(right, box[2])
               and min(bottom, box[3]) - max(top, box[1]) > (
                   (box[3] - box[1]) * 0.30 if abs(j - index) == 1 else 0)
               for j, (_, _, box) in enumerate(lines)):
            continue
        cue_from, cue_to, target_from, target_to = [tokens[i] for i in indices]
        cue_text = reference[cue_from.start():cue_to.end()]
        span = (target_from.start(), target_to.end())
        candidates.append((abs((b[1] + b[3]) / 2 - height / 2), index, span, cue_text, rect))
    if not candidates:
        raise ValueError('No isolated, uniquely matched three-line passage.')
    return min(candidates)[2:]


def verify_mask(source, path, rect):
    with Image.open(path) as result:
        mask = result.convert('RGB')
    left, top, right, bottom = rect
    if mask.size != source.size or mask.crop(rect).getextrema() != ((160, 160),) * 3:
        raise ValueError('Mask does not fully replace the selected rectangle.')
    diff = ImageChops.difference(source, mask).getbbox()
    if not diff or diff[0] < left or diff[1] < top or diff[2] > right or diff[3] > bottom:
        raise ValueError('Masked derivative differs outside the selected rectangle.')


def cached_ocr(row, image):
    path, job = receipt(RUN / KEY / row['stratum'], row, image)
    reply = sol.saved_reply(path, sol.fingerprint(PROMPT, job))
    parsed = sol.gateway.G.parsed(reply) or {}
    if not parsed.get('text'):
        raise ValueError(f'Cached intact transcription missing for {row["page_id"]}.')
    return parsed['text']


def prepare():
    inventory = []
    for title, (row, image, truth) in sampled_pages():
        reference = diplomatic(truth.read_text(), row['stratum'])
        cached_ocr(row, image)
        page = row['page_id']
        with Image.open(image) as scan:
            source = scan.convert('RGB')
        try:
            span, cue, rect = locate_span(reference, layout(image), *source.size)
        except ValueError as error:
            raise ValueError(f'{page}: {error}') from None
        masked_path = CACHE / f'{page}.png'
        masked = source.copy()
        left, top, right, bottom = rect
        ImageDraw.Draw(masked).rectangle((left, top, right - 1, bottom - 1), fill=(160, 160, 160))
        masked.save(masked_path)
        verify_mask(source, masked_path, rect)
        inventory.append({'page': page, 'title': title, 'stratum': row['stratum'],
                          'source_sha256': row['image_sha256'], 'truth_sha256': row['truth_sha256'],
                          'mask_sha256': digest(masked_path.read_bytes()), 'rect': rect,
                          'span': span, 'cue': cue})
        print(f'Prepared {row["stratum"]} {page}, {span[1] - span[0]} target characters.', flush=True)
    write_json(CACHE / 'draw.json', inventory)


def request(item, arm):
    edition = {'E1': 'William Shakespeare, 1623 First Folio',
               'E2': 'Mary Shelley, London 1818 volume 1' if item['title'] == 'Frankenstein'
               else 'Mary Wollstonecraft, Boston 1792'}[item['stratum']]
    context = ('In the attached facsimile a gray bar covers that line. Use the remaining visible context '
               'and your knowledge to recover it. ' if arm == 'masked' else
               'Use only this title and passage cue and your knowledge to recover the next line. ')
    prompt = (f'Work: {item["title"]} ({edition}).\n'
              f'End of preceding printed line: {item["cue"]}\n\n'
              f'Recover the single printed line immediately after the quoted cue. {context}'
              'Preserve original spelling and punctuation. Return only the missing line, or UNKNOWN.')
    identity = {'model': sol.MODEL, 'effort': sol.EFFORT, 'arm': arm, 'page': item['page'],
                'prompt_sha256': digest((INSTRUCTIONS + '\n' + prompt).encode()),
                'image_sha256': item['mask_sha256'] if arm == 'masked' else None}
    return prompt, identity, CACHE / f'{item["page"]}-{arm}.json'


def private_reply(path, identity):
    saved = json.loads(path.read_text())
    if (saved.get('finish') != 'completed' or not isinstance(saved.get('text'), str)
            or any(saved.get(k) != v for k, v in identity.items())):
        raise ValueError(f'Receipt identity mismatch for {identity["page"]}/{identity["arm"]}.')
    return saved


async def usage(client):
    await client.check_usage(included_only=True)
    limits = await client.rpc('account/rateLimits/read', {})
    snapshots = [limits['rateLimits'], *(limits.get('rateLimitsByLimitId') or {}).values()]
    weekly = [w['usedPercent'] for snap in snapshots for key in ('primary', 'secondary')
              if (w := snap.get(key)) and w['windowDurationMins'] == 10080
              and (w.get('resetsAt') or float('inf')) > time.time()]
    if not weekly or max(weekly) >= 75:
        raise CollectionStopped('Active weekly subscription usage is unavailable or at least 75%.')
    return max(weekly)


async def collect_one(client, item, prompt, identity, dest):
    inputs = [{'type': 'text', 'text': prompt}]
    if identity['image_sha256']:
        import base64

        mask = (CACHE / f'{item["page"]}.png').read_bytes()
        if digest(mask) != identity['image_sha256']:
            raise ValueError(f'Mask checksum mismatch for {item["page"]}.')
        inputs.append({'type': 'image', 'url': 'data:image/png;base64,' + base64.b64encode(mask).decode()})
    async with asyncio.timeout(90):
        result = await client.read_inputs(inputs, sol.MODEL, INSTRUCTIONS)
    write_json(dest, {**result, **identity})
    print(f'{item["page"]}/{identity["arm"]} saved in {result["seconds"]:.1f}s.', flush=True)


async def collect(inventory):
    work = []
    for item in inventory:
        for arm in ARMS:
            prompt, identity, dest = request(item, arm)
            if dest.is_file():
                private_reply(dest, identity)
            else:
                work.append((item, prompt, identity, dest))
    print(f'{len(inventory) * len(ARMS) - len(work)}/32 control receipts verified.', flush=True)
    if not work:
        return
    started = time.monotonic()
    async with AsyncExitStack() as stack:
        clients = [await stack.enter_async_context(Codex()) for _ in range(min(WORKERS, len(work)))]
        await clients[0].verify_models((sol.MODEL,))
        print(f'Weekly Codex subscription usage at start: {await usage(clients[0]):g}%.', flush=True)
        for offset in range(0, len(work), WORKERS):
            await usage(clients[0])
            outcomes = await asyncio.gather(*(collect_one(c, *job)
                for c, job in zip(clients, work[offset:offset + WORKERS])), return_exceptions=True)
            for outcome in outcomes:
                if isinstance(outcome, BaseException):
                    raise outcome
        print(f'Weekly Codex subscription usage at end: {await usage(clients[0]):g}%.', flush=True)
    print(f'Control collection wall time: {time.monotonic() - started:.1f}s.', flush=True)


def aligned_span(reference, text, span):
    """Project reference offsets onto the intact transcription using a whole-page alignment."""
    boundaries = {}
    for tag, a, b, x, y in Levenshtein.opcodes(reference, text):
        if a == b:
            continue
        for offset in span:
            if a <= offset <= b and offset not in boundaries:
                boundaries[offset] = x + (offset - a) * (y - x) // (b - a)
    return text[boundaries[span[0]]:boundaries[span[1]]].strip()


def score_span(reference, hypothesis):
    return {'nes': nes(reference, hypothesis), 'exact': reference == hypothesis,
            'long_s_folded_exact': reference.replace('ſ', 's') == hypothesis.replace('ſ', 's'),
            **Counter(op.tag for op in Levenshtein.editops(reference.split(), hypothesis.split()))}


def describe_pairs(metrics):
    pairs = [(m['title'], m['masked']['nes'] - m['no-image']['nes'])
             for m in metrics if all('nes' in m[arm] for arm in ARMS)]
    if not pairs:
        return
    groups = [[delta for title, delta in pairs if title == group]
              for group in dict.fromkeys(title for title, _ in pairs)]
    rng = random.Random(0)
    means = sorted(sum(sum(rng.choices(group, k=len(group))) for group in groups) / len(pairs)
                   for _ in range(10_000))
    print('Masked minus no-image paired NES', statistics.mean(delta for _, delta in pairs),
          'bootstrap 95%', means[250], means[9749], 'n', len(pairs))


def measure(inventory):
    draws = {row['page_id']: (row, image, truth) for _, (row, image, truth) in sampled_pages()}
    if len(inventory) != 16 or {item['page'] for item in inventory} != set(draws):
        raise ValueError('Private draw does not match the 16 frozen page IDs.')
    metrics = []
    for item in inventory:
        page, stratum = item['page'], item['stratum']
        row, image, truth = draws[page]
        if (item['source_sha256'], item['truth_sha256']) != (row['image_sha256'], row['truth_sha256']):
            raise ValueError(f'Frozen draw mismatch for {page}.')
        raw_truth, raw_intact = truth.read_text(), cached_ocr(row, image)
        reference, intact = (diplomatic(s, stratum) for s in (raw_truth, raw_intact))
        start, end = item['span']
        span = reference[start:end]
        matched = aligned_span(reference, intact, (start, end))
        page_score = score(raw_truth.replace('ſ', 's') if stratum == 'E1' else raw_truth,
                           raw_intact.replace('ſ', 's') if stratum == 'E1' else raw_intact, 'extension-v1')
        values = {'page': page, 'stratum': stratum, 'title': item['title'], 'page_nes': page_score['nes'],
                  'truth_long_s': span.count('ſ'), 'truth_words': len(span.split()),
                  'intact': {**score_span(span, matched), 'status': 'text', 'long_s': matched.count('ſ')}}
        for arm in ARMS:
            _, identity, path = request(item, arm)
            if not path.is_file():
                values[arm] = {'status': 'missing'}
                continue
            reply = private_reply(path, identity)
            text = diplomatic(reply['text'], stratum)
            status = 'unknown' if text.upper().rstrip('.!?') == 'UNKNOWN' else 'text' if text else 'empty'
            hypothesis = text if status == 'text' else ''
            values[arm] = {**score_span(span, hypothesis), 'status': status, 'long_s': hypothesis.count('ſ'),
                           'seconds': reply['seconds'], 'usage': reply['usage']}
        metrics.append(values)
    write_json(CACHE / 'metrics.json', metrics)
    for label, subset in [('All', metrics)] + [(k, [m for m in metrics if m['stratum'] == k]) for k in GROUPS]:
        print(label, 'page NES', statistics.mean(m['page_nes'] for m in subset))
        for arm in ('intact', *ARMS):
            arms = [m[arm] for m in subset]
            scored = [a for a in arms if 'nes' in a]
            print(arm, {**Counter(a['status'] for a in arms), 'exact': sum(a['exact'] for a in scored),
                        'nes': statistics.mean(a['nes'] for a in scored) if scored else None})
        describe_pairs(subset)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=('prepare', 'run', 'measure'))
    args = parser.parse_args()
    if (sol.MODEL, sol.EFFORT) != ('gpt-6.2-sol', 'low'):
        raise SystemExit('This probe requires exact gpt-6.2-sol at low effort.')
    os.umask(0o077)
    CACHE.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (CACHE / 'probe.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        draw = CACHE / 'draw.json'
        if args.command == 'prepare':
            if draw.exists():
                raise SystemExit('The private draw is already frozen.')
            prepare()
        else:
            inventory = json.loads(draw.read_text())
            if args.command == 'run':
                asyncio.run(collect(inventory))
            else:
                measure(inventory)


if __name__ == '__main__':
    try:
        main()
    except (CollectionStopped, TimeoutError) as error:
        raise SystemExit(str(error) or 'A Codex request timed out and remains pending.') from None
