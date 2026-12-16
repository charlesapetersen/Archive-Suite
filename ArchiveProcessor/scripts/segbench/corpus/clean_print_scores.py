"""Replay the clean print draws offline. No inference or network requests."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

import n7_sol as sol
import ext_vision_sweep as vision
import ocr_panel_score as score
from ocr_truth import parse_draft


def hydrogen_replies(root, sid):
    if sid == 'L10':
        folder = root / 'W52.bench-lang-script-expand-20261214-wave5-hydrogen/responses/L10'
        replies = [reply for path in folder.glob('*.jsonl') for reply in sol.corpus.read_jsonl(path)]
    elif sid in ('E4', 'E5', 'E6', 'E7', 'E8', 'E9'):
        wave = {'E6': 1, 'E8': 3, 'E9': 3}.get(sid, 2)
        folder = root / f'W52.bench-lang-script-expand-20261213-wave{wave}-hydrogen' / 'responses' / sid
        replies = [json.loads(path.read_bytes()) for path in folder.glob('*.json')]
    else:
        wave = {'E12': 7, 'N23': 7, 'L13': 8}[sid]
        folder = root / f'W52.bench-lang-script-expand-20261214-wave{wave}-hydrogen'
        replies = sol.corpus.read_jsonl(folder / 'responses.jsonl')
    selected = {}
    for reply in replies:
        fingerprint = reply['fingerprint']
        if fingerprint['stratum'] != sid:
            continue
        page = fingerprint['page_id']
        if page in selected:
            raise ValueError(f'Duplicate receipt for {sid}/{page}')
        selected[page] = reply
    return selected


def hydrogen_score(rows, replies):
    def reading(row, image):
        page = row['page_id']
        reply = replies[page]
        # The old reference hash identifies the superseded score. Only the image
        # and prompt went to the reader. Rescore its raw reply against the new text.
        fp = reply['fingerprint']
        if (fp['image_sha256'] != row['image_sha256'] or fp['model'] != 'gemini-4-hydrogen-low'
                or fp['model'] != reply['model_reported'] or fp['route'] != 'agy-subscription'
                or fp['prompt_sha256'] != sha256(sol.PROMPT.encode()).hexdigest()
                or reply['status'] not in ('ok', 'unparsed')):
            raise ValueError(f'Unexpected cached Hydrogen input or outcome for {page}')
        draft = parse_draft(reply['raw']) if reply['status'] == 'ok' else None
        return draft['text'] if draft else ''

    return cached_score(rows, 'Gemini 4 Hydrogen (Low, Antigravity subscription)',
                        'Whole scan, panel prompt', reading)


def cached_score(rows, reader, setting, reading):
    scored = []
    truth_chars = 0
    for row, image, truth in rows:
        page = row['page_id']
        text = reading(row, image)
        reference = truth.read_text()
        truth_chars += row.get('truth_chars', len(''.join(reference.split())))
        scored.append(dict(page=page, ok=bool(text), chars=len(''.join(text.split())),
                           **score.score(reference, text, 'extension-v1')))
    result = score.aggregate(scored)
    summary = dict(stratum=rows[0][0]['stratum'], reader=reader, setting=setting,
                   pages=result['n'], with_text=result['ok'],
                   nes=result['nes'], word_f1=result['word_f1'], chars_read=sum(p['chars'] for p in scored),
                   truth_chars=truth_chars, terms_found=0, terms=0)
    return summary, [{k: p[k] for k in ('page', 'ok', 'chars', 'nes', 'word_f1')} for p in scored]


def vision_score(rows, route):
    sid = rows[0][0]['stratum']
    cache = sol.RUN / route / sid
    jobs = {Path(dest): Path(src) for src, dest in
            (line.split('\t') for line in (cache / '_jobs.tsv').read_text().splitlines())}
    # Vision TSVs have no embedded hash. Verify the exact input recorded by the job.
    for row, image, _ in rows:
        original = jobs[cache / (image.stem + '.tsv')]
        if original.name != image.name or sol.corpus.sha256(original) != row['image_sha256']:
            raise ValueError(f'Unexpected Vision job for {image.name}')
    summary, pages = vision._score_stratum(score, sid, rows, cache)
    if route == 'vision-named':
        language = {'E5': 'German de-DE', 'E6': 'Arabic ar-SA', 'E7': 'Russian ru-RU', 'L10': 'Polish pl-PL',
                    'N9': 'Korean ko-KR'}
        summary['setting'] = f'{language[sid]} (macOS 27.2.1)'
    return summary, pages


def report(stage):
    root = sol.corpus.CACHE.parent
    summaries, pages = [], {}
    for sid in ('E2', 'E4', 'E5', 'L13', 'L14', 'N23'):
        rows = sol.frozen_pages(sid, stage / sid / 'pages')
        cache = sol.RUN / sol.KEY / sid
        if sid == 'E2':
            cache = cache.with_name('E2-loc-letterpress-20261214')
        if sid in ('L13', 'L14', 'N23'):
            folder = root / f'W52.bench-lang-script-expand-20261214-{sid.lower()}'
            cache = folder / ('receipts' if sid == 'L14' else f'extension-v1/routes/{sol.KEY}/{sid}')
        sol.report(rows, sid, cache)
        if sid in ('L13', 'N23', 'E4', 'E5'):
            summary, pages[f'{sid}/hydrogen'] = hydrogen_score(rows, hydrogen_replies(root, sid))
            summaries.append(summary)
        if sid in ('E4', 'E5'):
            for route in (['vision-auto', 'vision-named'] if sid == 'E5' else ['vision-auto']):
                summary, pages[f'{sid}/{route}'] = vision_score(rows, route)
                summaries.append(summary)
    out = dict(report='bench-corpus/ext-clean-print.md', rows=summaries, pages=pages)
    (sol.RESULTS / 'ext-clean-print.json').write_text(json.dumps(out, indent=1) + '\n')


def paddle_text(row, image):
    # These MLX records identify jobs by name. Bind the original input bytes
    # independently, as for the Vision job lists.
    sid, page = row['stratum'], row['page_id']
    original = sol.extension.kept_root() / sid / image.name
    if sol.corpus.sha256(original) != row['image_sha256']:
        raise ValueError(f'Mismatched MLX input for {page}')
    return paddle_reply(row, image, sol.RUN / PADDLE_ROUTE)[1]


PADDLE_ROUTE = 'paddleocr-vl1.6-bf16'


def paddle_reply(row, image, cache):
    job = f"{row['stratum']}__{image.stem}"
    reply = json.loads((cache / f'{job}.json').read_bytes())
    meta = reply['meta']
    if (meta['job'] != job or meta['cost'] != 0
            or meta['key'] != PADDLE_ROUTE or meta['page'] != row['page_id'] or meta['scale'] != 'original'
            or meta['runtime'] != 'mlx-vlm 0.7.4' or not meta['model'].endswith(
                '/models--PaddlePaddle--PaddleOCR-VL-1.6/snapshots/c5630abae1d940eafe0697512a0325494b02ab42')):
        raise ValueError(f'Mismatched MLX job for {job}')
    if (meta['status'], meta['finish']) == ('failed', 'length'):
        return meta, ''
    if (meta['status'], meta['finish']) != ('ok', 'stop'):
        raise ValueError(f'Unexpected MLX outcome for {job}')
    return meta, reply['parsed']['text']


def colab_score(root, rows, key):
    sid = rows[0][0]['stratum']
    if sid == 'E7':
        results = Path('/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/colab-l4-80p-packs/results/wave2a-l4')
    else:
        wave = 'wave1-l4a' if sid == 'E6' else 'wave5-l4'
        suffix = '-replacement' if sid == 'E6' and key == 'ovisocr3' else ''
        results = root / f'W52.bench-lang-script-expand-20261213-{wave}/results/{wave}-20261213{suffix}'
    model, reader, setting = {
        'lightonocr3-4b': ('lightonai/LightOnOCR-3-4B', 'LightOnOCR-3 4B (Colab L4)',
                           'Whole page, image only, greedy'),
        'ovisocr3': ('ATH-MaaS/OvisOCR3', 'OvisOCR3 (Colab L4)', 'Whole page, native plain OCR prompt, greedy'),
    }[key]

    def reading(row, image):
        path = results / 'ext' / key / 'results/ocr' / key / f'{image.stem}.json'
        reply = json.loads(path.read_bytes())
        if (reply['id'] != image.stem or reply['sha256'] != row['image_sha256']
                or reply['stratum'] != sid or reply['model'] != model or reply['mode'] != 'native'):
            raise ValueError(f'Mismatched L4 receipt {path.name}')
        return reply['raw'] if reply['status'] == 'ok' else ''

    return cached_score(rows, reader, setting, reading)


def report_wiki(stage):
    root = sol.corpus.CACHE.parent
    summaries, pages = [], {}
    for sid in ('E6', 'E7', 'E8', 'E9', 'E12', 'L10'):
        rows = sol.frozen_pages(sid, stage / sid / 'pages')
        routes = sol.RUN
        if sid == 'E12':
            routes = root / 'W52.bench-lang-script-expand-20261214-e12/extension-v1/routes'
        sol.report(rows, sid, routes / sol.KEY / sid)

        def add(key, measurement):
            summary, pages[f'{sid}/{key}'] = measurement
            summaries.append(summary)

        add('hydrogen', hydrogen_score(rows, hydrogen_replies(root, sid)))
        if sid in ('E7', 'E8', 'E9'):
            add('paddle', cached_score(rows, 'PaddleOCR-VL 1.6 bf16 (Mac, MLX)',
                                       'Card prompt OCR:, temperature 0', paddle_text))
        if sid in ('E6', 'E7', 'L10'):
            for key in ('lightonocr3-4b', 'ovisocr3'):
                add(key, colab_score(root, rows, key))
            add('vision-named', vision_score(rows, 'vision-named'))
        if sid != 'E12':
            add('vision-auto', vision_score(rows, 'vision-auto'))
    out = dict(report='bench-corpus/ext-clean-print-b2.md', rows=summaries, pages=pages)
    (sol.RESULTS / 'ext-clean-print-b2.json').write_text(json.dumps(out, indent=1) + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', type=Path)
    parser.add_argument('--batch', type=int, choices=(1, 2), default=1)
    args = parser.parse_args()
    (report if args.batch == 1 else report_wiki)(args.stage)
