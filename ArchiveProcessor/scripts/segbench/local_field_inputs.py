#!/usr/bin/env python3
"""Run the frozen November label and correspondence inputs with cached Qwen 8B.

Use the Mac heavy lock and the installed MLX runtime. All requests, raw replies
and per-document measurements stay in private scratch. A second run can resume
the same output directory and skips only replies with matching request hashes.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import subprocess
import time
from pathlib import Path

MODEL = "mlx-community/Qwen3-VL-8B-Instruct-4bit"
REVISION = "defcdea7cc7a4b0858fea563cbbce171d328e457"
MODES = {"labels-image": 640, "entity-image": 1024, "entity-app-text": 2048,
         "entity-app-text-8k": 2048}
COUNTS = {"labels-image": 135, "entity-image": 138, "entity-app-text": 138}
STATUSES = {"ok", "cap", "blank"}


def digest(data):
    return hashlib.sha256(data).hexdigest()


def valid_reply(row):
    return (row.get("status") in STATUSES and isinstance(row.get("raw"), str)
            and isinstance(row.get("wall_s"), (int, float))
            and isinstance(row.get("mlx_gib"), (int, float))
            and isinstance(row.get("output_tokens"), int))


def requests(inputs, mode, identities):
    source_mode = "entity-app-text" if mode == "entity-app-text-8k" else mode
    rows = [(base.parent, row) for base in sorted(inputs.glob("*/requests.jsonl"))
            for line in base.read_text().splitlines()
            if (row := json.loads(line))["mode"] == source_mode]
    pool = "labels" if source_mode == "labels-image" else "entity"
    expected_ids = identities[pool]
    if (len(rows) != COUNTS[source_mode] or len(set(expected_ids.values())) != len(rows)
            or {row["id"] for _, row in rows} != set(expected_ids)):
        raise ValueError(f"{source_mode}: wrong frozen panel")
    if mode == source_mode:
        return rows

    import ent_score_paid

    texts = {doc["id"]: ent_score_paid.vision_text(doc) for _, doc in ent_score_paid.rows()}
    out = []
    for base, row in rows:
        text = texts[expected_ids[row["id"]]]
        before, separator, rest = row["prompt"].partition("\n---\n")
        excerpt, end, after = rest.rpartition("\n---\n")
        if not separator or not end or excerpt != text[:3000]:
            raise ValueError("Frozen text is not the first 3,000 characters of the cached Vision text")
        if len(text) > 3000:
            out.append((base, dict(row, mode=mode, prompt=before + separator + text[:8000] + end + after)))
    return out


def pressure():
    return int(subprocess.check_output(["/usr/sbin/sysctl", "-n", "kern.memorystatus_vm_pressure_level"]))


def run(args):
    if pressure() != 1:
        raise RuntimeError("Mac is already under memory pressure")
    selected = requests(args.inputs, args.mode, json.loads(args.identities.read_text()))
    limit = MODES[args.mode]
    if args.limit is not None:
        selected = selected[:args.limit]
    dest = args.output / args.mode
    dest.mkdir(parents=True, exist_ok=True, mode=0o700)
    pending = []
    for base, row in selected:
        path = dest / (row["id"] + ".json")
        images = [base / image["path"] for image in row["images"]]
        image_hashes = [digest(path.read_bytes()) for path in images]
        if image_hashes != [image["sha256"] for image in row["images"]]:
            raise ValueError("Frozen image digest changed")
        metadata = {"id": row["id"], "mode": args.mode, "model": MODEL, "revision": REVISION,
                    "max_tokens": limit, "prompt_sha256": digest(row["prompt"].encode()),
                    "image_hashes": image_hashes}
        if path.exists():
            saved = json.loads(path.read_text())
            if not valid_reply(saved) or any(saved.get(key) != value for key, value in metadata.items()):
                raise ValueError(f"{row['id']}: cached response belongs to another request")
            continue
        pending.append((row, images, path, metadata))
    print(f"{args.mode}: {len(pending)} to run of {len(selected)} cases", flush=True)
    if not pending:
        return

    import mlx.core as mx
    from mlx_vlm import load, stream_generate
    from mlx_vlm.prompt_utils import apply_chat_template

    mx.set_cache_limit(256 * 2**20)
    start = time.monotonic()
    model, processor = load(str(args.snapshot), trust_remote_code=False)
    print(f"Model load {time.monotonic() - start:.2f}s", flush=True)
    elapsed = []
    peaks = []
    for index, (row, images, path, metadata) in enumerate(pending, 1):
        if pressure() > 2:
            raise RuntimeError("Mac memory pressure is critical")
        mx.reset_peak_memory()
        start = time.monotonic()
        prompt = apply_chat_template(processor, model.config, row["prompt"],
                                     num_images=len(images), enable_thinking=False)
        pieces, count = [], 0
        for token in stream_generate(model, processor, prompt, image=[str(p) for p in images] or None,
                                     max_tokens=limit, temperature=0):
            pieces.append(token.text)
            count = token.generation_tokens
        raw = "".join(pieces)
        status = "cap" if count >= limit else "ok" if raw.strip() else "blank"
        wall = time.monotonic() - start
        peak = mx.get_peak_memory() / 2**30
        record = dict(metadata, raw=raw, status=status, wall_s=round(wall, 3),
                      mlx_gib=round(peak, 3), output_tokens=count)
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(record, ensure_ascii=False) + "\n")
        tmp.replace(path)
        elapsed.append(wall)
        peaks.append(peak)
        print(f"{index}/{len(pending)} {row['id']} {status} {wall:.2f}s {peak:.2f} GiB", flush=True)
    print(f"{args.mode}: median {statistics.median(elapsed):.2f}s, MLX peak {max(peaks):.2f} GiB", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=MODES)
    parser.add_argument("--inputs", required=True, type=Path)
    parser.add_argument("--identities", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--snapshot", required=True, type=Path)
    parser.add_argument("--limit", type=int)
    args = parser.parse_args()
    if args.snapshot.name != REVISION or not args.snapshot.is_dir():
        parser.error("the pinned model snapshot must be available on disk")
    if args.limit is not None and args.limit < 1:
        parser.error("limit must be positive")
    run(args)


if __name__ == "__main__":
    main()
