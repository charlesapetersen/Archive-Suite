#!/usr/bin/env python3
"""Build a `vllm-ocr-ext` Colab batch pack over frozen extension strata (W52.bench-lang-script-expand batch mode).

  ext_colab_batch.py scan [--strata L17,N14,...] [--search DIR ...]   which strata have every page hash-verified on disk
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
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
MANIFEST = REPO / 'ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl'
CACHE = Path.home() / 'Library/Caches/ArchiveSuiteRehearsal'
IMAGE_SUFFIXES = {'.jpg', '.jpeg', '.png', '.tif', '.tiff', '.webp'}
SKIP_DIRS = {'results', 'routes', 'tmp', 'packs', '__pycache__', 'replies', 'scoring-python'}


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def slug(row: dict) -> str:
    return (row['source'] + '__' + row['page_id']).replace('/', '_')


def default_search() -> list[Path]:
    dirs = [CACHE / 'bench-corpus/extension-v1/kept']
    dirs += sorted(p for p in CACHE.glob('W52.bench-lang-script-expand-*') if p.is_dir())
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
    args = ap.parse_args(argv)
    return build(args) if args.cmd == 'build' else scan(args)


if __name__ == '__main__':
    raise SystemExit(main())
