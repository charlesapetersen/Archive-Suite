"""Replay the saved routes for the third clean-print batch."""
import argparse
import json
from pathlib import Path

from clean_print_b3 import DRAWS, _find_image
from clean_print_scores import cached_score, paddle_text, sol, vision_score
from ext_vision_sweep import bootstrap_ci

REPORT = 'bench-corpus/ext-clean-print-b3.md'


def replay(stage, tamil_root):
    manifest = sol.corpus.read_jsonl(stage / 'manifest.jsonl')
    summaries, pages = [], {}
    for sid in DRAWS:
        root = stage / sid / 'pages'
        frozen = []
        for row in manifest:
            if row['stratum'] != sid:
                continue
            stem = f"{row['source']}__{row['page_id']}"
            image = _find_image(root, stem)
            truth = root / (stem + '.txt')
            if any(sol.corpus.sha256(path) != row[field] for path, field in
                   ((image, 'image_sha256'), (truth, 'truth_sha256'))):
                raise ValueError(f'{sid}/{stem}: staged pair changed')
            frozen.append((row, image, truth))
        if len({row['page_id'] for row, _, _ in frozen}) < sol.extension.gt.MIN_PAGES:
            raise ValueError(f'{sid}: incomplete draw')

        def add(key, measurement):
            summary, scores = measurement
            summary['nes_ci95'] = bootstrap_ci([row['nes'] for row in scores])
            summary['word_f1_ci95'] = bootstrap_ci([row['word_f1'] for row in scores])
            summaries.append(summary)
            pages[f'{sid}/{key}'] = scores

        repo = tamil_root / 'extension-v1' / 'routes' if sid == 'N20' else sol.RUN
        cache = repo / sol.KEY / sid

        def sol_text(row, image):
            dest, job = sol.receipt(cache, row, image)
            reply = sol.sol.saved_reply(dest, sol.sol.fingerprint(sol.PROMPTS.get(sid, sol.PROMPT), job))
            return (sol.sol.gateway.G.parsed(reply) or {}).get('text') or ''

        add('sol', cached_score(frozen, 'GPT-6.2 Sol (Codex subscription)', 'Panel prompt, low effort', sol_text))
        if sid in ('N8', 'N9'):
            add('paddle', cached_score(frozen, 'PaddleOCR-VL 1.6 bf16 (Mac, MLX)',
                                       'Card prompt OCR:, temperature 0', paddle_text))
        if sid != 'N20':
            add('vision-auto', vision_score(frozen, 'vision-auto'))
        if sid == 'N9':
            add('vision-named', vision_score(frozen, 'vision-named'))
    return dict(report=REPORT, rows=summaries, pages=pages)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--tamil-root', type=Path, default=Path(
        '/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/W52.bench-lang-script-expand-20261214-n20'))
    args = parser.parse_args()
    args.output.write_text(json.dumps(replay(args.stage, args.tamil_root), indent=1) + '\n')
