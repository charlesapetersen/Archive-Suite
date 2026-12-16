"""Replay PaddleOCR-VL 1.6 receipts on the 24 active extension draws."""
import argparse
import json
from pathlib import Path
from random import Random
from statistics import median

from clean_print_scores import PADDLE_ROUTE, cached_score, paddle_reply, sol

BATCH_1 = ('E2', 'E4', 'E5', 'L13', 'L14', 'N23')
BATCH_2 = ('E6', 'E12', 'L10')
LOCAL = ('E3', 'E17', 'L34')
OFFLOADED_DRAWS = {
    'E11': 'e11', 'E13': 'next', 'E15': 'next3', 'E16': 'e16',
    'L15': 'l15', 'N14': 'n14', 'N15': 'n15', 'N22': 'n22', 'N25': 'n25',
}
OFFLOADED_PAGES = {'E18': 'e18', 'N48': 'n48'}
READER = 'PaddleOCR-VL 1.6 bf16 (Mac, MLX)'
SETTING = 'Card prompt OCR:, temperature 0'
REPORT = 'bench-corpus/ext-paddle-cached-mlx.md'


def page_roots(cache, offload):
    kept = {sid: cache / 'kept' / sid for sid in LOCAL}
    for batch, draws in ((1, BATCH_1), (2, BATCH_2)):
        kept.update({sid: cache / f'clean-print-b{batch}' / sid / 'pages' for sid in draws})
    prefix = 'W52.bench-lang-script-expand-20261214-'
    kept.update({sid: offload / (prefix + folder) / 'extension-v1' / 'kept' / sid
                 for sid, folder in OFFLOADED_DRAWS.items()})
    kept.update({sid: offload / (prefix + folder) / 'pages'
                 for sid, folder in OFFLOADED_PAGES.items()})
    kept['L16'] = cache.parent.parent / 'W52.bench-source-memorization-audit-20261214-l16' / 'pages'
    return kept


def interval(pages, metric):
    values = [page[metric] for page in pages]
    rng = Random(52)
    n = len(values)
    boot = sorted(sum(rng.choices(values, k=n)) / n for _ in range(10000))
    return [boot[250], boot[9749]]


def replay(cache, offload):
    rows, pages, diagnostics = [], {}, {}
    for sid, root in sorted(page_roots(cache, offload).items(), key=lambda item: (item[0][0], int(item[0][1:]))):
        frozen = sol.frozen_pages(sid, root)
        receipts = []

        def reading(row, image):
            meta, value = paddle_reply(row, image, cache / 'routes' / PADDLE_ROUTE)
            receipts.append(meta)
            return value

        summary, pages[sid] = cached_score(frozen, READER, SETTING, reading)
        rows.append(summary)
        for (row, _, _), page in zip(frozen, pages[sid], strict=True):
            page['source'] = row['source']
        diagnostics[sid] = dict(
            capped=sum(m['finish'] == 'length' for m in receipts),
            median_attempt_s=median(m['wall_s'] for m in receipts),
            total_attempt_s=round(sum(m['wall_s'] for m in receipts), 2),
            peak_mlx_gb=max(m['mlx_peak_gb'] for m in receipts),
            nes_95=interval(pages[sid], 'nes'),
            word_f1_95=interval(pages[sid], 'word_f1'),
        )
    return dict(report=REPORT, rows=rows, pages=pages, diagnostics=diagnostics)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('--cache', type=Path, default=sol.corpus.CACHE / 'extension-v1')
    parser.add_argument('--offload', type=Path, default=Path('/Volumes/Archive Test/ArchiveSuiteRehearsal-offload'))
    args = parser.parse_args()
    args.output.write_text(json.dumps(replay(args.cache, args.offload), indent=1) + '\n')
