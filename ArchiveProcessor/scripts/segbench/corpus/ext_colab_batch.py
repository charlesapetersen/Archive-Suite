#!/usr/bin/env python3
"""Build a `vllm-ocr-ext` Colab batch pack over frozen extension strata (W52.bench-lang-script-expand batch mode).

  ext_colab_batch.py scan [--strata L17,N14,...] [--search DIR ...]   which strata have every page hash-verified on disk
  ext_colab_batch.py plan [--gpu L4|T4-hm|T4-std] [--limit N] [--json] [--no-queue]
                          rank next highest-value Colab (stratum, reader, gpu, rank) jobs by local/specialist coverage
  ext_colab_batch.py build NAME --strata L17,N14,... --candidates CANDS.json [--pilot STRATUM:RANK ...]
                          [--search DIR ...] [--work DIR]

Selects every frozen row of the named strata from `manifest-ext-v1.jsonl`, finds each page's image and reference in
the bench cache by name and checks both against the manifest's SHA-256 (a page whose hashes do not match is not
packed, and the build fails). Writes `<work>/source/` (images, `ext_manifest.jsonl`, `pilot3.jsonl`,
`candidates.json`, `pack-type.json`) plus `<work>/manifest-ext-v1.jsonl` (the selected frozen lines, byte for byte)
and `<work>/batch.json`, then stages the pack with `colab/colab_pack.py pack`. References stay on the Mac; Colab
receives scans and the runner only.
"""
from __future__ import annotations

import argparse
import collections
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
REPO = HERE.parents[3]
MANIFEST = REPO / 'ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl'
GLOBAL_HTML = REPO / 'ArchiveOCRBench/public/global.html'
COLAB_JOB_BIN = Path.home() / 'Claude/Agent Manager/bin/colab-job'
CACHE = Path.home() / 'Library/Caches/ArchiveSuiteRehearsal'
IMAGE_SUFFIXES = {'.jpg', '.jpeg', '.png', '.tif', '.tiff', '.webp'}
SKIP_DIRS = {'results', 'routes', 'tmp', 'packs', '__pycache__', 'replies', 'scoring-python'}

# Priority-3 sub-priority ranks (lower starts first in Agent Manager colab-job --priority 3 --rank N)
RANK_ZERO_LOCAL = 100
RANK_SPECIALIST = 200
RANK_ONE_LOCAL = 300
RANK_TWO_LOCAL = 400
RANK_CHALLENGER = 500

CORE_COLAB_READERS = (
    ('paddle-vl16', 'T4-std'),
    ('ovisocr3', 'T4-hm'),
    ('lightonocr3-4b', 'L4'),
)

# Verified GPU/Mac specialists by ISO-15924 script code (from script-specialist-catalog.md)
SCRIPT_SPECIALISTS: dict[str, tuple[str, str]] = {
    'Arab': ('qari-ocr-v0.3-vl-2b', 'T4-hm'),
    'Aran': ('urdu-nastaliq-qwen3vl-2b', 'L4'),
    'Beng': ('indic-ocr-0.9b', 'T4-std'),
    'Deva': ('indic-ocr-0.9b', 'T4-std'),
    'Taml': ('indic-ocr-0.9b', 'T4-std'),
    'Mlym': ('indic-ocr-0.9b', 'T4-std'),
    'Telu': ('indic-ocr-0.9b', 'T4-std'),
    'Knda': ('indic-ocr-0.9b', 'T4-std'),
    'Orya': ('indic-ocr-0.9b', 'T4-std'),
    'Guru': ('indic-ocr-0.9b', 'T4-std'),
    'Gujr': ('indic-ocr-0.9b', 'T4-std'),
    'Ethi': ('surya-fidel-hhd-ethiopic', 'L4'),
    'Tibt': ('bdrc-tibetan-ocr', 'L4'),
    'Sinh': ('sinhala-pali-lightonocr-1b', 'L4'),
    'Jpan': ('honkoku-ocr', 'L4'),
    'Hang': ('bandit-ocr', 'L4'),
    'Kore': ('bandit-ocr', 'L4'),
    'Hebr': ('midrash-geniza / tesseract-heb', 'T4-std'),
    'Copt': ('coptic-all-calamari', 'T4-std'),
    'Armn': ('hye-calfa-tesseract', 'T4-std'),
    'Cyrl': ('ppocrv6-russian / old-cyrillic', 'T4-std'),
}

_CLOUD_KEYS = ('gpt-', 'gemini', 'claude', 'hydrogen', 'sol', 'sonnet', 'opus', '27b', '35b', '26b')
_CHALL_KEYS = ('chandra', 'olmocr', 'deepseek', 'xiaomi', 'dots.ocr', 'churro', 'qwen3.5-9b',
               'qwen3-vl-8b', 'glm-ocr', 'surya', 'unlimited-ocr', 'nemotron', 'infinity-parser')


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def slug(row: dict) -> str:
    return (row['source'] + '__' + row['page_id']).replace('/', '_')


def default_search() -> list[Path]:
    import extension_manifest as EM
    kept = EM.kept_root()
    dirs = [kept]
    legacy = CACHE / 'bench-corpus/extension-v1/kept'
    if legacy.resolve() != kept.resolve():
        print(f"[storage-audit] note: legacy fallback search dir added: {legacy}", file=sys.stderr)
        dirs.append(legacy)
    dirs += sorted(p for p in CACHE.glob('W52.bench-lang-script-expand-*') if p.is_dir())
    dirs += sorted(p for p in CACHE.glob('W52.bench-expand-depth*') if p.is_dir())
    dirs += sorted(p for p in CACHE.glob('W52.bench-expand-strata-*') if p.is_dir())
    return dirs


def index_names(dirs: list[Path], wanted: set[str]) -> dict[str, list[Path]]:
    """Every file whose name contains a wanted page id, keyed by that id (names only; hashing comes later)."""
    found: dict[str, list[Path]] = collections.defaultdict(list)
    for top in dirs:
        for dirpath, dirnames, filenames in os.walk(top, followlinks=True):
            dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS and not d.startswith('.')]
            for name in filenames:
                for key in wanted:
                    if key in name:
                        found[key].append(Path(dirpath) / name)
    return found


def find(row: dict, files: list[Path]) -> tuple[Path | None, Path | None]:
    image = text = None
    for path in files:
        suffix = path.suffix.lower()
        if image is None and suffix in IMAGE_SUFFIXES and sha(path) == row['image_sha256']:
            image = path
        elif text is None and suffix == '.txt' and sha(path) == row['truth_sha256']:
            text = path
        if image and text:
            break
    return image, text


def locate(row: dict, files: list[Path]) -> tuple[Path, Path]:
    image, text = find(row, files)
    if image is None or text is None:
        raise SystemExit(f"{row['stratum']} {slug(row)}: no hash-verified {'image' if image is None else 'reference'}"
                         f" among {len(files)} name match(es)")
    return image, text


def jsonl(path: Path, rows: list[dict]) -> None:
    path.write_text(''.join(json.dumps(r, sort_keys=True, ensure_ascii=False) + '\n' for r in rows), encoding='utf-8')


def build(args: argparse.Namespace) -> int:
    strata = [s.strip() for s in args.strata.split(',') if s.strip()]
    work = Path(args.work or CACHE / f'W52.bench-lang-script-expand-{args.name}')
    source = work / 'source'
    if source.exists():
        raise SystemExit(f'{source} exists; choose a new batch name')
    lines = [(line, json.loads(line)) for line in MANIFEST.read_bytes().splitlines(keepends=True) if line.strip()]
    selected = [(line, row) for s in strata for line, row in lines if row['stratum'] == s]
    missing = [s for s in strata if not any(row['stratum'] == s for _, row in selected)]
    if missing:
        raise SystemExit(f'not in the frozen manifest: {missing}')
    rows = [row for _, row in selected]
    if len({slug(r) for r in rows}) != len(rows):
        raise SystemExit('duplicate page slugs in the selection')
    for r in rows:
        if not (r['licence'] and r['contamination'] and r['convention']) or r['publish_image'] is not False:
            raise SystemExit(f"{slug(r)}: frozen row lacks licence/contamination/convention or allows publication")

    dirs = [Path(d) for d in args.search] if args.search else default_search()
    names = index_names(dirs, {r['page_id'] for r in rows} | {slug(r) for r in rows})
    (source / 'images').mkdir(parents=True)
    remote = []
    for r in rows:
        files = list(dict.fromkeys(names.get(slug(r), []) + names.get(r['page_id'], [])))
        image, _ = locate(r, files)
        rel = Path('images') / (slug(r) + image.suffix.lower())
        shutil.copyfile(image, source / rel)
        remote.append({'id': slug(r), 'image': rel.as_posix(), 'sha256': r['image_sha256'], 'stratum': r['stratum']})

    pilot = []
    by_id = {x['id']: x for x in remote}
    for spec in args.pilot or []:
        stratum, rank = spec.split(':')
        ordered = sorted((r['truth_chars'], slug(r)) for r in rows if r['stratum'] == stratum)
        pilot.append(by_id[ordered[int(rank)][1]])
    if len(pilot) != 3 or len({p['id'] for p in pilot}) != 3:
        raise SystemExit('give exactly three distinct --pilot STRATUM:RANK pages')

    cands = json.loads(Path(args.candidates).read_text())
    if not isinstance(cands, list) or not cands:
        raise SystemExit('candidates must be a non-empty list')
    shutil.copyfile(args.candidates, source / 'candidates.json')
    (source / 'pack-type.json').write_text('{"pack_type":"vllm-ocr-ext"}\n', encoding='utf-8')
    jsonl(source / 'ext_manifest.jsonl', remote)
    jsonl(source / 'pilot3.jsonl', pilot)
    (work / MANIFEST.name).write_bytes(b''.join(line for line, _ in selected))
    counts = collections.Counter(r['stratum'] for r in rows)
    image_bytes = sum((source / x['image']).stat().st_size for x in remote)
    batch = {'name': args.name, 'strata': dict(counts), 'pages': len(rows), 'image_bytes': image_bytes,
             'candidates': [c['key'] for c in cands], 'candidates_sha256': sha(source / 'candidates.json'),
             'manifest_sha256': sha(work / MANIFEST.name), 'pilot': [p['id'] for p in pilot]}
    (work / 'batch.json').write_text(json.dumps(batch, indent=2) + '\n', encoding='utf-8')
    subprocess.check_call([sys.executable, str(HERE.parent / 'colab/colab_pack.py'), 'pack', str(source),
                           '--name', args.name])
    print(json.dumps(batch, indent=2))
    return 0


def scan(args: argparse.Namespace) -> int:
    rows = [json.loads(line) for line in MANIFEST.read_bytes().splitlines() if line.strip()]
    if args.strata:
        keep = {s.strip() for s in args.strata.split(',')}
        rows = [r for r in rows if r['stratum'] in keep]
    dirs = [Path(d) for d in args.search] if args.search else default_search()
    names = index_names(dirs, {r['page_id'] for r in rows} | {slug(r) for r in rows})
    tally: dict[str, list[int]] = collections.defaultdict(lambda: [0, 0])
    for r in rows:
        files = list(dict.fromkeys(names.get(slug(r), []) + names.get(r['page_id'], [])))
        image, text = find(r, files)
        tally[r['stratum']][0] += 1
        tally[r['stratum']][1] += bool(image and text)
    for stratum, (total, ok) in sorted(tally.items()):
        print(f"{stratum}\t{ok}/{total}\t{'ready' if ok == total else 'needs reconstruction'}")
    return 0


def _canonical_core_key(reader_name: str) -> str | None:
    rl = reader_name.lower()
    if 'apple vision' in rl:
        return 'apple-vision'
    if 'lightonocr' in rl:
        return 'lightonocr3-4b'
    if 'ovisocr' in rl:
        return 'ovisocr3'
    if 'paddleocr-vl' in rl or 'paddle-vl16' in rl:
        return 'paddle-vl16'
    return None


def _classify_reader(reader_name: str) -> tuple[str, str]:
    """Return (bucket, key) where bucket is cloud|core|challenger|specialist."""
    rl = reader_name.lower()
    if any(k in rl for k in _CLOUD_KEYS):
        return ('cloud', rl)
    core = _canonical_core_key(reader_name)
    if core is not None:
        return ('core', core)
    if any(k in rl for k in _CHALL_KEYS):
        return ('challenger', rl)
    return ('specialist', rl)


def _load_extension_scores(global_html: Path = GLOBAL_HTML) -> list[dict]:
    if not global_html.exists():
        return []
    html = global_html.read_text(encoding='utf-8', errors='replace')
    m = re.search(r'<script[^>]*id="public-data"[^>]*>(.*?)</script>', html, re.S)
    if not m:
        return []
    data = json.loads(m.group(1))
    return data.get('public_corpus', {}).get('extension_scores', [])


def _load_inflight_pairs(cache_dir: Path = CACHE, colab_bin: Path = COLAB_JOB_BIN) -> set[tuple[str, str]]:
    """Return {(stratum, model_key)} currently running or queued in the Colab lane."""
    pairs: set[tuple[str, str]] = set()
    if not colab_bin.exists():
        return pairs
    try:
        out = subprocess.check_output([str(colab_bin), 'status', '--json'], text=True, timeout=10)
        doc = json.loads(out)
    except Exception:
        return pairs
    for bucket in ('running', 'queued'):
        for job in doc.get(bucket, []):
            argv = job.get('argv') or []
            run_name = argv[argv.index('run') + 1] if 'run' in argv and argv.index('run') + 1 < len(argv) else ''
            if run_name:
                bj = cache_dir / f'W52.bench-lang-script-expand-{run_name}' / 'batch.json'
                if bj.exists():
                    try:
                        bd = json.loads(bj.read_text(encoding='utf-8'))
                        for s in bd.get('strata', {}):
                            for c in bd.get('candidates', []):
                                pairs.add((s, c))
                        continue
                    except Exception:
                        pass
            # Fallback: infer from run_name + note
            text = f"{run_name} {job.get('note', '')}"
            strata_found = set(re.findall(r'\b([ELN]\d+[a-z]?)\b', text.upper()))
            model_key = None
            tl = text.lower()
            if '-lo-' in tl or 'lighton' in tl:
                model_key = 'lightonocr3-4b'
            elif '-ov-' in tl or '-ovl-' in tl or 'ovis' in tl:
                model_key = 'ovisocr3'
            elif 'paddle' in tl:
                model_key = 'paddle-vl16'
            if model_key:
                for s in strata_found:
                    pairs.add((s, model_key))
    return pairs


def compute_plan(
    manifest_rows: list[dict],
    scores: list[dict],
    inflight: set[tuple[str, str]],
) -> tuple[dict[str, int], list[dict]]:
    """Compute coverage summary and prioritized next Colab jobs (rank 100..400)."""
    strata_meta: dict[str, dict] = {}
    for r in manifest_rows:
        s = r['stratum']
        if s not in strata_meta:
            strata_meta[s] = {
                'stratum': s,
                'pages': 0,
                'language': r.get('language', ''),
                'script': r.get('script', ''),
                'kind': r.get('kind', ''),
            }
        strata_meta[s]['pages'] += 1

    cov: dict[str, dict] = {
        s: {'core': set(), 'all_local': set(), 'specialist': set(), 'best_local_nes': None}
        for s in strata_meta
    }
    for row in scores:
        s = row.get('stratum')
        if s not in cov:
            continue
        bucket, key = _classify_reader(row.get('reader', ''))
        if bucket == 'cloud':
            continue
        cov[s]['all_local'].add(key)
        if bucket == 'core':
            cov[s]['core'].add(key)
        elif bucket == 'specialist':
            cov[s]['specialist'].add(key)
        nes = row.get('nes')
        if isinstance(nes, (int, float)):
            prev = cov[s]['best_local_nes']
            if prev is None or nes > prev:
                cov[s]['best_local_nes'] = nes

    summary = {
        'active_strata': len(strata_meta),
        'zero_local': sum(1 for s in cov if len(cov[s]['all_local']) == 0),
        'one_local': sum(1 for s in cov if len(cov[s]['all_local']) == 1),
        'two_local': sum(1 for s in cov if len(cov[s]['all_local']) == 2),
        'three_plus_local': sum(1 for s in cov if len(cov[s]['all_local']) >= 3),
        'with_specialist': sum(1 for s in cov if cov[s]['specialist']),
    }

    items: list[dict] = []
    # Rotate 1st-read GPU slot across 0-read strata so L4, T4-hm, and T4-std drain in parallel
    zero_idx = 0
    for s in sorted(strata_meta):
        meta = strata_meta[s]
        n_local = len(cov[s]['all_local'])
        scored_core = cov[s]['core']
        inflight_core = {c for st, c in inflight if st == s and c in {k for k, _ in CORE_COLAB_READERS}}
        effective_local = n_local + len(inflight_core - scored_core)

        # Rank 100: 0 local reads -> schedule 1st core generalist
        if effective_local == 0:
            reader, gpu = CORE_COLAB_READERS[zero_idx % len(CORE_COLAB_READERS)]
            zero_idx += 1
            items.append({
                'rank': RANK_ZERO_LOCAL,
                'tier': '0-local (1st read)',
                'stratum': s,
                'pages': meta['pages'],
                'language': meta['language'],
                'script': meta['script'],
                'reader': reader,
                'gpu': gpu,
                'local_reads': n_local,
                'inflight': len(inflight_core),
            })

        # Rank 200: matching script specialist when none scored yet
        spec = SCRIPT_SPECIALISTS.get(meta['script'])
        if spec and not cov[s]['specialist']:
            spec_reader, spec_gpu = spec
            if (s, spec_reader) not in inflight:
                items.append({
                    'rank': RANK_SPECIALIST,
                    'tier': 'specialist',
                    'stratum': s,
                    'pages': meta['pages'],
                    'language': meta['language'],
                    'script': meta['script'],
                    'reader': spec_reader,
                    'gpu': spec_gpu,
                    'local_reads': n_local,
                    'inflight': len(inflight_core),
                    'best_local_nes': cov[s]['best_local_nes'],
                })

        # Rank 300: 1 local read -> schedule 2nd core generalist (complementary family)
        if effective_local == 1:
            missing = [(k, g) for k, g in CORE_COLAB_READERS if k not in scored_core and k not in inflight_core]
            if missing:
                reader, gpu = missing[0]
                items.append({
                    'rank': RANK_ONE_LOCAL,
                    'tier': '1-local (2nd read)',
                    'stratum': s,
                    'pages': meta['pages'],
                    'language': meta['language'],
                    'script': meta['script'],
                    'reader': reader,
                    'gpu': gpu,
                    'local_reads': n_local,
                    'inflight': len(inflight_core),
                })

        # Rank 400: 2 local reads -> schedule 3rd core generalist
        if effective_local == 2:
            missing = [(k, g) for k, g in CORE_COLAB_READERS if k not in scored_core and k not in inflight_core]
            if missing:
                reader, gpu = missing[0]
                items.append({
                    'rank': RANK_TWO_LOCAL,
                    'tier': '2-local (3rd read)',
                    'stratum': s,
                    'pages': meta['pages'],
                    'language': meta['language'],
                    'script': meta['script'],
                    'reader': reader,
                    'gpu': gpu,
                    'local_reads': n_local,
                    'inflight': len(inflight_core),
                })

    # Within specialist tier, prioritize strata with lowest existing local NES (or None first)
    def sort_key(it: dict) -> tuple:
        nes = it.get('best_local_nes')
        nes_sort = -1.0 if nes is None else float(nes)
        return (it['rank'], nes_sort, it['stratum'])

    items.sort(key=sort_key)
    return summary, items


def plan(args: argparse.Namespace) -> int:
    rows = [json.loads(line) for line in MANIFEST.read_bytes().splitlines() if line.strip()]
    scores = _load_extension_scores()
    inflight = set() if args.no_queue else _load_inflight_pairs()
    summary, items = compute_plan(rows, scores, inflight)
    if args.gpu:
        items = [it for it in items if it['gpu'] == args.gpu]
    shown = items[: args.limit] if args.limit > 0 else items
    if args.json:
        print(json.dumps({'summary': summary, 'items': shown}, indent=2))
        return 0
    print(
        f"Active extension strata: {summary['active_strata']}  "
        f"(0-local: {summary['zero_local']}, 1-local: {summary['one_local']}, "
        f"2-local: {summary['two_local']}, 3+: {summary['three_plus_local']}, "
        f"specialists: {summary['with_specialist']})"
    )
    print(f"{'RANK':>4}  {'TIER':<19}  {'STRATUM':<7}  {'PGS':>3}  {'GPU':<6}  {'READER':<28}  {'SCRIPT/LANG'}")
    for it in shown:
        print(
            f"{it['rank']:>4}  {it['tier']:<19}  {it['stratum']:<7}  {it['pages']:>3}  "
            f"{it['gpu']:<6}  {it['reader']:<28}  {it['script']} · {it['language']}"
        )
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)
    b = sub.add_parser('build')
    b.add_argument('name')
    b.add_argument('--strata', required=True)
    b.add_argument('--candidates', required=True)
    b.add_argument('--pilot', action='append')
    b.add_argument('--search', action='append')
    b.add_argument('--work')
    sc = sub.add_parser('scan')
    sc.add_argument('--strata')
    sc.add_argument('--search', action='append')
    pl = sub.add_parser('plan')
    pl.add_argument('--gpu', choices=['L4', 'T4-hm', 'T4-std'])
    pl.add_argument('--limit', type=int, default=25)
    pl.add_argument('--json', action='store_true')
    pl.add_argument('--no-queue', action='store_true')
    args = ap.parse_args(argv)
    if args.cmd == 'build':
        return build(args)
    if args.cmd == 'scan':
        return scan(args)
    return plan(args)


if __name__ == '__main__':
    raise SystemExit(main())
