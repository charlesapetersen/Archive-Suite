"""Replay the six clean print draws offline. No inference or network requests."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

import n7_sol as sol
import ext_vision_sweep as vision
import ocr_panel_score as score
from ocr_truth import parse_draft


def hydrogen_replies(root, sid):
    if sid in ('E4', 'E5'):
        folder = root / 'W52.bench-lang-script-expand-20261213-wave2-hydrogen' / 'responses' / sid
        replies = [json.loads(path.read_bytes()) for path in folder.glob('*.json')]
    else:
        wave = {'N23': 7, 'L13': 8}[sid]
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
    scored = []
    for row, _, truth in rows:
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
        text = draft['text'] if draft else ''
        scored.append(dict(page=page, ok=bool(text), chars=len(''.join(text.split())),
                           **score.score(truth.read_text(), text, 'extension-v1')))
    result = score.aggregate(scored)
    summary = dict(stratum=rows[0][0]['stratum'], reader='Gemini 4 Hydrogen (Low, Antigravity subscription)',
                   setting='Whole scan, panel prompt', pages=result['n'], with_text=result['ok'],
                   nes=result['nes'], word_f1=result['word_f1'], chars_read=sum(p['chars'] for p in scored),
                   truth_chars=sum(row['truth_chars'] for row, _, _ in rows), terms_found=0, terms=0)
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
        summary['setting'] = 'German de-DE (macOS 27.2.1)'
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


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', type=Path)
    report(parser.parse_args().stage)
