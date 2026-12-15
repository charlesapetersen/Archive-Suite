"""Native Apple Vision OCR sweep across locally-verified extension strata (W52.bench-lang-script-expand).

Usage:
  python3 ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/corpus/ext_vision_sweep.py run
  /Users/cp1/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python ArchiveProcessor/scripts/segbench/corpus/ext_vision_sweep.py report

Runs VNRecognizeTextRequest (revision 3, .accurate, usesLanguageCorrection = true) with:
  1. automaticallyDetectsLanguage = true across the retained draws
  2. explicit recognitionLanguages = [lang] on the retained languages supported by macOS 27.2.1 Vision
     as a diagnostic comparison (reported in the measurement card and JSON metadata).

All image and truth SHA-256 digests are verified against manifest-ext-v1.jsonl before inference and scoring.
Per-page TSV replies remain in the private ArchiveSuiteRehearsal cache under extension-v1/routes/.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import platform
import random
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
sys.path.insert(0, str(HERE))
import common as C               # noqa: E402
import extension_manifest as E   # noqa: E402

RESULTS = HERE.parents[2] / 'segbench-results' / 'bench-corpus'
RUN = C.CACHE / 'extension-v1' / 'routes'
OUT_JSON = RESULTS / 'ext-wave1-apple-vision-20261214.json'
REPORT_MD = 'bench-corpus/ext-wave1-apple-vision-20261214.md'

TARGET_STRATA = ['E3', 'N11']
NAMED_LANGS = {'E3': 'en-US'}
VERTICAL_STRATA = set()


def _find_image(stratum_dir: Path, stem: str) -> Path:
    for ext in ('.jpg', '.png', '.jpeg', '.tif', '.tiff'):
        cand = stratum_dir / f'{stem}{ext}'
        if cand.exists():
            return cand
    raise FileNotFoundError(f'Missing image for {stratum_dir.name}/{stem}')


def load_verified_pages(strata: list[str] | None = None) -> dict[str, list[tuple[dict, Path, Path]]]:
    want = strata or TARGET_STRATA
    want_set = set(want)
    manifest_rows = [r for r in E.read(RESULTS / E.NAME, C.read_jsonl(RESULTS / 'manifest.jsonl')) if r['stratum'] in want_set]
    by_stratum: dict[str, list[tuple[dict, Path, Path]]] = {s: [] for s in want}
    kept = E.kept_root()
    for r in manifest_rows:
        s = r['stratum']
        stem = f"{r['source']}__{r['page_id'].replace('/', '_')}"
        img = _find_image(kept / s, stem)
        txt = kept / s / f'{stem}.txt'
        if not txt.exists():
            raise FileNotFoundError(f'Missing truth for {s}/{stem}')
        img_sha = hashlib.sha256(img.read_bytes()).hexdigest()
        txt_sha = hashlib.sha256(txt.read_bytes()).hexdigest()
        if img_sha != r['image_sha256']:
            raise ValueError(f'Image SHA-256 mismatch on {s}/{stem}')
        if txt_sha != r['truth_sha256']:
            raise ValueError(f'Truth SHA-256 mismatch on {s}/{stem}')
        by_stratum[s].append((r, img, txt))
    for s in want:
        if len(by_stratum[s]) != 40:
            raise ValueError(f'Expected 40 pages for {s}, found {len(by_stratum[s])}')
    return by_stratum


def run():
    by_stratum = load_verified_pages()
    total_pages = sum(len(v) for v in by_stratum.values())
    print(f'Verified {total_pages} images and {total_pages} truths across {len(by_stratum)} strata (0 mismatches).')

    binary = Path('/tmp/segbench-ocr-auto-boxes')
    subprocess.run(['swiftc', '-O', str(HERE.parent / 'ocr_auto_boxes.swift'), '-o', str(binary)], check=True)

    timing_path = RUN / 'vision-auto' / 'ext-wave1-timing.json'
    timing_path.parent.mkdir(parents=True, exist_ok=True)
    timing = json.loads(timing_path.read_text()) if timing_path.exists() else {'auto': {}, 'named': {}}

    try:
        # 1. Automatic language detection across all 19 strata
        for s in TARGET_STRATA:
            out_dir = RUN / 'vision-auto' / s
            out_dir.mkdir(parents=True, exist_ok=True)
            jobs = out_dir / '_jobs.tsv'
            lines = []
            for _, img, _ in by_stratum[s]:
                lines.append(f'{img}\t{out_dir / (img.stem + ".tsv")}\n')
            jobs.write_text(''.join(lines))
            t0 = time.monotonic()
            subprocess.run([str(binary), str(jobs), 'auto'], check=True)
            dt = time.monotonic() - t0
            timing['auto'][s] = {'total_s': round(dt, 2), 'pages': len(by_stratum[s]),
                                 'mean_s': round(dt / len(by_stratum[s]), 3)}
            timing_path.write_text(json.dumps(timing, indent=2) + '\n')
            print(f'[auto] {s}: {len(by_stratum[s])} pages in {dt:.2f}s ({dt/len(by_stratum[s]):.3f}s/page)')

        # 2. Explicit named-language diagnostic pass on Vision-supported strata
        for s, lang in NAMED_LANGS.items():
            out_dir = RUN / 'vision-named' / s
            out_dir.mkdir(parents=True, exist_ok=True)
            jobs = out_dir / '_jobs.tsv'
            lines = []
            for _, img, _ in by_stratum[s]:
                lines.append(f'{img}\t{out_dir / (img.stem + ".tsv")}\n')
            jobs.write_text(''.join(lines))
            t0 = time.monotonic()
            subprocess.run([str(binary), str(jobs), lang], check=True)
            dt = time.monotonic() - t0
            timing['named'][s] = {'lang': lang, 'total_s': round(dt, 2), 'pages': len(by_stratum[s]),
                                  'mean_s': round(dt / len(by_stratum[s]), 3)}
            timing_path.write_text(json.dumps(timing, indent=2) + '\n')
            print(f'[named:{lang}] {s}: {len(by_stratum[s])} pages in {dt:.2f}s ({dt/len(by_stratum[s]):.3f}s/page)')
    finally:
        if binary.exists():
            binary.unlink()


def reading_horizontal(path: Path) -> str:
    lines = []
    for line in path.read_text().splitlines():
        if not line.strip():
            continue
        parts = line.split('\t', 4)
        if len(parts) == 5:
            s = parts[4].strip()
            if s:
                lines.append(s)
    return '\n'.join(lines)


def reading_vertical(path: Path) -> str:
    """Observations in vertical reading order: right column first, each top to bottom."""
    obs = []
    for line in path.read_text().splitlines():
        if not line.strip():
            continue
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


def bootstrap_ci(values: list[float], seed: int = 52, iters: int = 10000) -> list[float]:
    rng = random.Random(seed)
    n = len(values)
    means = sorted(sum(values[rng.randrange(n)] for _ in range(n)) / n for _ in range(iters))
    return [means[int(0.025 * iters)], means[int(0.975 * iters)]]


def _score_stratum(S, s: str, entries: list[tuple[dict, Path, Path]], tsv_dir: Path) -> tuple[dict, list[dict]]:
    reader_fn = reading_vertical if s in VERTICAL_STRATA else reading_horizontal
    scored = []
    truth_chars = sum(r['truth_chars'] for r, _, _ in entries)
    for r, img, txt in entries:
        tsv = tsv_dir / f'{img.stem}.tsv'
        if not tsv.exists():
            raise FileNotFoundError(f'Missing Vision output {tsv}')
        text = reader_fn(tsv)
        joined = ''.join(text.split())
        sc = S.score(txt.read_text(), text, 'extension-v1')
        scored.append({
            'page': r['page_id'],
            'ok': bool(joined),
            'chars': len(joined),
            **sc,
        })
    agg = S.aggregate(scored)
    nes_ci = bootstrap_ci([p['nes'] for p in scored], seed=52)
    wf1_ci = bootstrap_ci([p['word_f1'] for p in scored], seed=52)
    summary = {
        'stratum': s,
        'reader': 'Apple Vision',
        'setting': 'Automatic language (macOS 27.2.1)',
        'pages': agg['n'],
        'with_text': agg['ok'],
        'nes': agg['nes'],
        'word_f1': agg['word_f1'],
        'chars_read': sum(p['chars'] for p in scored),
        'truth_chars': truth_chars,
        'terms_found': 0,
        'terms': 0,
        'nes_ci95': nes_ci,
        'word_f1_ci95': wf1_ci,
    }
    clean_pages = [{k: p[k] for k in ('page', 'ok', 'chars', 'nes', 'word_f1')} for p in scored]
    return summary, clean_pages


def report(out_path: Path | None = None):
    import ocr_panel_score as S   # noqa: E402
    by_stratum = load_verified_pages()
    timing_path = RUN / 'vision-auto' / 'ext-wave1-timing.json'
    timing = json.loads(timing_path.read_text()) if timing_path.exists() else {}
    timing = {key: {s: value for s, value in times.items() if s in TARGET_STRATA}
              for key, times in timing.items()}

    rows = []
    pages_out = {}
    for s in TARGET_STRATA:
        summary, scored = _score_stratum(S, s, by_stratum[s], RUN / 'vision-auto' / s)
        rows.append(summary)
        pages_out[s] = scored

    named_cmp = {}
    for s, lang in NAMED_LANGS.items():
        summary, _ = _score_stratum(S, s, by_stratum[s], RUN / 'vision-named' / s)
        named_cmp[s] = {
            'lang': lang,
            'with_text': summary['with_text'],
            'nes': summary['nes'],
            'word_f1': summary['word_f1'],
            'chars_read': summary['chars_read'],
            'nes_ci95': summary['nes_ci95'],
            'word_f1_ci95': summary['word_f1_ci95'],
        }

    out = {
        'report': REPORT_MD,
        'runtime': f'Apple Vision VNRecognizeTextRequest rev 3 (.accurate, language correction on), macOS {platform.mac_ver()[0]} (26B131)',
        'rows': rows,
        'named_comparison': named_cmp,
        'timing': timing,
        'pages': pages_out,
    }
    target = out_path or OUT_JSON
    target.write_text(json.dumps(out, ensure_ascii=False, indent=2) + '\n')
    print(f'Wrote {target} ({len(rows)} strata, {sum(r["pages"] for r in rows)} pages)')
    for r in rows:
        s = r['stratum']
        nc = named_cmp.get(s)
        nc_str = f' | named({nc["lang"]}): NES {100*nc["nes"]:.2f}%, WF1 {100*nc["word_f1"]:.2f}%' if nc else ''
        print(f'  {s:4s}: text {r["with_text"]:2d}/{r["pages"]} | NES {100*r["nes"]:6.2f}% '
              f'({100*r["nes_ci95"][0]:.2f}-{100*r["nes_ci95"][1]:.2f}%) | '
              f'WF1 {100*r["word_f1"]:6.2f}% | chars {r["chars_read"]}/{r["truth_chars"]}{nc_str}')


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('command', choices=['run', 'report'])
    ap.add_argument('--out', type=Path, default=None)
    args = ap.parse_args()
    if args.command == 'run':
        run()
    else:
        report(args.out)
