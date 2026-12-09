"""Apple Vision control on the N7 Meiji Japanese stratum (W52.bench-lang-script-expand).

  python3 ops/autonomous/heavy-run.py run -- python3 n7_vision.py run   # both settings, resumable by page
  $TORCH_ENV/bin/python3 n7_vision.py report   # needs regex + sacrebleu (segbench/torch-env.sh's environment);
                                               # writes segbench-results/bench-corpus/ext-n7-apple-vision.json

Two settings: Japanese named (ja-JP) and automatic language detection, both accurate with language correction.
The helper (../ocr_auto_boxes.swift) writes each observation's box, so the report can rebuild vertical reading
order: columns right to left, each top to bottom. Replies are cached per page under extension-v1/routes.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import common as C               # noqa: E402
import extension_manifest as E   # noqa: E402

RESULTS = HERE.parents[2] / 'segbench-results' / 'bench-corpus'
RUN = C.CACHE / 'extension-v1' / 'routes'
SETTINGS = {'vision-ja': 'ja-JP', 'vision-auto': 'auto'}
# Scan-checked literal targets from the N7 freeze (ledger, "Scoring checkpoint").
TERMS = [('835181/4', 'コレラ'), ('835181/4', '虎列刺'), ('837084/9', 'コレラ'), ('836957/16', '虎列刺退治')]


def pages():
    rows = [r for r in C.read_jsonl(RESULTS / E.NAME) if r['stratum'] == 'N7']
    for r in rows:
        stem = f"{r['source']}__{r['page_id'].replace('/', '_')}"
        yield r, E.kept_root() / 'N7' / f'{stem}.jpg', E.kept_root() / 'N7' / f'{stem}.txt'


def run():
    binary = Path('/tmp/segbench-ocr-auto-boxes')
    subprocess.run(['swiftc', '-O', str(HERE.parent / 'ocr_auto_boxes.swift'), '-o', str(binary)], check=True)
    for key, lang in SETTINGS.items():
        (RUN / key).mkdir(parents=True, exist_ok=True)
        jobs = RUN / f'{key}-jobs.tsv'
        jobs.write_text(''.join(f'{img}\t{RUN / key / (img.stem + ".tsv")}\n' for _, img, _ in pages()))
        subprocess.run([str(binary), str(jobs), lang], check=True)


def reading(path):
    """Observations in vertical reading order: right column first, each top to bottom (Vision's origin is
    bottom left). An observation's column is its horizontal centre; two within half a median width share one."""
    obs = []
    for line in path.read_text().splitlines():
        x, y, w, h, text = line.split('\t', 4)
        obs.append((float(x) + float(w) / 2, float(y) + float(h), float(w), text))
    if not obs:
        return ''
    width = sorted(o[2] for o in obs)[len(obs) // 2] / 2
    obs.sort(key=lambda o: -o[0])
    columns = []
    for o in obs:
        if columns and abs(columns[-1][0][0] - o[0]) <= width:
            columns[-1].append(o)
        else:
            columns.append([o])
    return '\n'.join(''.join(o[3] for o in sorted(c, key=lambda o: -o[1])) for c in columns)


def report():
    """Writes ext-n7-apple-vision.json: one summary row per setting (the bench page's extension score table,
    ArchiveOCRBench/build.py reads every ext-*.json here) and per-page scores. No text leaves the cache."""
    import ocr_panel_score as S   # needs sacrebleu, which the MLX venv importing pages() lacks
    rows, per_page = [], {}
    truth_chars = sum(r['truth_chars'] for r, _, _ in pages())
    for key, lang in SETTINGS.items():
        scored = []
        for r, _, truth in pages():
            f = RUN / key / f"{r['source']}__{r['page_id'].replace('/', '_')}.tsv"
            text = reading(f)
            joined = ''.join(text.split())
            s = S.score(truth.read_text(), text, 'extension-v1')
            scored.append({'page': r['page_id'], 'ok': bool(text), 'chars': len(joined), **s,
                           'terms': sum(t in joined for p, t in TERMS if p == r['page_id'])})
        a = S.aggregate(scored)
        rows.append({'stratum': 'N7', 'reader': 'Apple Vision', 'setting': 'Japanese named' if lang != 'auto'
                     else 'Automatic language', 'pages': a['n'], 'with_text': a['ok'], 'nes': a['nes'],
                     'word_f1': a['word_f1'], 'chars_read': sum(r['chars'] for r in scored),
                     'truth_chars': truth_chars, 'terms_found': sum(r['terms'] for r in scored), 'terms': len(TERMS)})
        per_page[key] = [{k: r[k] for k in ('page', 'ok', 'chars', 'nes', 'word_f1')} for r in scored]
    out = {'report': 'bench-corpus/ext-n7-apple-vision.md', 'rows': rows, 'pages': per_page}
    (RESULTS / 'ext-n7-apple-vision.json').write_text(json.dumps(out, ensure_ascii=False, indent=1) + '\n')
    for r in rows:
        print(f"{r['setting']}: text on {r['with_text']}/{r['pages']}, NES {100 * r['nes']:.2f}%, "
              f"word F1 {100 * r['word_f1']:.2f}%, {r['chars_read']}/{r['truth_chars']} characters, "
              f"terms {r['terms_found']}/{r['terms']}")


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('command', choices=['run', 'report'])
    {'run': run, 'report': report}[ap.parse_args().command]()
