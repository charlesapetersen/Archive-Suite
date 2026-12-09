"""Mac-local MLX readers on the N7 Meiji Japanese stratum (W52.bench-lang-script-expand).

  python3 ops/autonomous/heavy-run.py run -- ~/Claude/vision-ocr/ops/ocrlab/run-guarded.sh --label n7-MODEL \
      --need-gb GB -- ~/.local/share/visionocr-ocrlab/venv/bin/python n7_mlx.py run --model MODEL [--minutes N]
  $TORCH_ENV/bin/python3 n7_mlx.py report --model MODEL   # writes segbench-results/bench-corpus/ext-n7-MODEL.json

MODELS lists the readers whose weights are in the shared model cache (Qwen3.5-9B's were moved out; Qwen3-VL 8B
peaks at 7.6 GB, so it needs --need-gb 8; PaddleOCR-VL 1.6 at 2.7 GB, --need-gb 4). Each reads every frozen spread
as it read the OCR panel's 96 (ocr_mac_local.collect, its own prompt and token cap, temperature 0), so its N7
score sits beside its panel score. The answer is scored in the order the model wrote it.
Replies are cached per spread under extension-v1/routes; a rerun reads only spreads with no saved reply.
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import extension_manifest as E   # noqa: E402
from n7_vision import RESULTS, RUN, TERMS, pages   # noqa: E402

MODELS = {  # file name, reader, setting
    'qwen3-vl-8b-mlx4': ('ext-n7-qwen3-vl-8b', 'Qwen3-VL 8B 4-bit (Mac, MLX)', 'Panel prompt, temperature 0'),
    'paddleocr-vl1.6-bf16': ('ext-n7-paddleocr-vl', 'PaddleOCR-VL 1.6 bf16 (Mac, MLX)', 'Card prompt OCR:, temperature 0'),
}


def stem(r):
    return f"{r['source']}__{r['page_id'].replace('/', '_')}"


def run(key, minutes=None):
    import ocr_mac_local as M
    jobs = [{'id': stem(r), 'page': r['page_id'], 'sha256': r['image_sha256']} for r, _, _ in pages()]
    M.collect(key=key, pages=jobs, out=RUN / key, image_of=lambda j: E.kept_root() / 'N7' / f"{j['id']}.jpg",
              minutes=minutes)


def report(key):
    """One summary row (the bench page's extension score table reads every ext-*.json here) and per-page scores,
    with speed. No text leaves the cache."""
    name, reader, setting = MODELS[key]
    import ocr_panel_score as S
    scored, metas = [], []
    truth_chars = sum(r['truth_chars'] for r, _, _ in pages())
    for r, _, truth in pages():
        f = RUN / key / f'{stem(r)}.json'
        got = json.loads(f.read_text()) if f.exists() else {}
        meta = got.get('meta') or {}
        text = (got.get('parsed') or {}).get('text') or ''
        joined = ''.join(text.split())
        s = S.score(truth.read_text(), text, 'extension-v1')
        scored.append({'page': r['page_id'], 'ok': bool(text), 'chars': len(joined), 'finish': meta.get('finish'), **s,
                       'terms': sum(t in joined for p, t in TERMS if p == r['page_id'])})
        if meta:
            metas.append(meta)
    a = S.aggregate(scored)
    walls = sorted(m['wall_s'] for m in metas)
    row = {'stratum': 'N7', 'reader': reader, 'setting': setting,
           'pages': a['n'], 'with_text': a['ok'], 'nes': a['nes'], 'word_f1': a['word_f1'],
           'chars_read': sum(r['chars'] for r in scored), 'truth_chars': truth_chars,
           'terms_found': sum(r['terms'] for r in scored), 'terms': len(TERMS)}
    speed = {'read': len(metas), 'failed': sum(m['status'] != 'ok' for m in metas),
             'finish': {k: sum(m['finish'] == k for m in metas) for k in ('stop', 'length', 'loop')},
             'median_s': walls[len(walls) // 2] if walls else None, 'total_min': round(sum(walls) / 60, 1),
             'peak_gb': max((m['mlx_peak_gb'] for m in metas), default=None)}
    out = {'report': f'bench-corpus/{name}.md', 'rows': [row], 'speed': speed,
           'pages': {key: [{k: r[k] for k in ('page', 'ok', 'chars', 'finish', 'nes', 'word_f1', 'terms')}
                           for r in scored]}}
    (RESULTS / f'{name}.json').write_text(json.dumps(out, ensure_ascii=False, indent=1) + '\n')
    print(f"text on {row['with_text']}/{row['pages']}, NES {100 * row['nes']:.2f}%, word F1 {100 * row['word_f1']:.2f}%, "
          f"{row['chars_read']}/{row['truth_chars']} characters, terms {row['terms_found']}/{row['terms']}; {speed}")


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('command', choices=['run', 'report'])
    ap.add_argument('--model', choices=MODELS, required=True)
    ap.add_argument('--minutes', type=float)
    a = ap.parse_args()
    run(a.model, a.minutes) if a.command == 'run' else report(a.model)
