"""Screen the PaddleOCR checkpoints on frozen public pages under the heavy lock.

Use mlx-vlm==0.8.5 and ocr-panel-requirements.txt with a pinned offline snapshot.
Run the six-page pilot before the 30-page development screen. The JSONL contains
scores and timings only. Invoke from the repository root.
"""
import argparse
from hashlib import sha256
from importlib.metadata import version
from io import BytesIO
import json
from pathlib import Path
from time import perf_counter

from PIL import Image, __version__ as pillow_version

from ocr_bhl_mlx import read
from ocr_panel_score import score

RESULTS = Path('ArchiveProcessor/segbench-results/bench-corpus')
PILOT = Path('ArchiveProcessor/scripts/segbench/colab/model-sweep-pilot/pilot-public.json')
FROZEN = Path.home() / 'Library/Application Support/ArchiveSuiteRehearsal/bench-corpus-frozen'
STRATA = ('L1', 'L3', 'L4', 'L8', 'L9', 'N6')
SEED = 'W46.eval-new-models:2026-12-16:'
PILOT_IMAGES = (Path.home() / 'Library/Caches/ArchiveSuiteRehearsal/W46.eval-new-models'
                / 'ocria-1/images')


def rows(path):
    return [json.loads(line) for line in path.read_text().splitlines()]


def select(split):
    manifest = rows(RESULTS / 'manifest.jsonl')
    index = {r['key']: r for r in rows(FROZEN / 'index.jsonl')}
    by_id = {}
    for row in manifest:
        key = row['source'] + ':' + row['page_id']
        files = index[key]
        row.update(image=files['image'], truth=files['truth'])
        row['id'] = Path(row['image']).stem
        by_id[row['id']] = row
    pilot = json.loads(PILOT.read_text())
    if len(manifest) != 895 or len(by_id) != 895 or len(pilot) != 6:
        raise ValueError('Unexpected frozen corpus or pilot size')
    if split == 'pilot':
        return [dict(by_id[row['id']], pilot_sha256=row['sha256']) for row in pilot]
    held_out = {row['id'] for row in pilot}
    result = []
    for stratum in STRATA:
        eligible = [r for r in manifest if r['stratum'] == stratum and r['id'] not in held_out
                    and not r['over_cap']]
        eligible.sort(key=lambda r: sha256((SEED + r['image_sha256']).encode()).hexdigest())
        unique = {}
        for row in eligible:
            unique.setdefault(row['collection'], row)
        first = list(unique.values())[:5]
        keys = {r['image_sha256'] for r in first}
        first += [r for r in eligible if r['image_sha256'] not in keys][:5 - len(first)]
        if len(first) != 5:
            raise ValueError(f'Too few eligible pages in {stratum}')
        result.extend(first)
    if len({r['image_sha256'] for r in result}) != 30:
        raise ValueError('Development screen contains duplicate images')
    return result


def verified(path, digest):
    data = path.read_bytes()
    if sha256(data).hexdigest() != digest:
        raise ValueError('Frozen input checksum mismatch')
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('split', choices=('pilot', 'screen'))
    parser.add_argument('model', type=Path)
    parser.add_argument('out', type=Path)
    args = parser.parse_args()
    import mlx.core as mx
    from mlx_vlm import load
    from mlx_vlm.prompt_utils import apply_chat_template

    selected = select(args.split)
    runtime = dict(split=args.split, model=args.model.parent.parent.name, revision=args.model.name,
                   mlx_vlm=version('mlx-vlm'), mlx=version('mlx'), pillow=pillow_version,
                   transformers=version('transformers'))
    previous = rows(args.out) if args.out.exists() else []
    done = {record['image_sha256'] for record in previous}
    expected = {record['image_sha256'] for record in selected}
    if (len(done) != len(previous) or not done <= expected
            or any(record['runtime'] != runtime for record in previous)):
        raise ValueError('Existing scores belong to a different run')
    mx.set_cache_limit(256 * 2**20)
    model, processor = load(str(args.model))
    chat = apply_chat_template(processor, model.config, 'OCR:', num_images=1, enable_thinking=False)
    with args.out.open('a') as out:
        for row in selected:
            digest = row['image_sha256']
            if digest in done:
                continue
            raw = verified(FROZEN / row['image'], digest)
            if args.split == 'pilot':
                raw = verified(PILOT_IMAGES / (row['id'] + '.jpg'), row['pilot_sha256'])
            truth = verified(FROZEN / row['truth'], row['truth_sha256']).decode()
            with Image.open(BytesIO(raw)) as source:
                image = source.convert('RGB')
                image.thumbnail((2048, 2048), Image.Resampling.LANCZOS)
            mx.reset_peak_memory()
            start = perf_counter()
            text, status = read(model, processor, chat, image, 'paddle')
            elapsed = perf_counter() - start
            record = dict(id=row['id'], collection=row['collection'], image_sha256=digest,
                          stratum=row['stratum'], status=status, seconds=elapsed, runtime=runtime,
                          ok=status == 'ok', peak_gib=mx.get_peak_memory() / 2**30,
                          **score(truth, text, row['stratum']))
            print(json.dumps(record), file=out, flush=True)
            print(args.split, status, f'{elapsed:.2f}s', flush=True)


if __name__ == '__main__':
    main()
