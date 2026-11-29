#!/usr/bin/env python3
"""Label frozen Reader rows with a cached Qwen3.5-4B snapshot, entirely offline."""
import argparse
import json
import os
from pathlib import Path
import time

from select_review import read_jsonl
from truth_draft import LABELS, parse


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pages", type=Path)
    parser.add_argument("snapshot", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if not args.snapshot.is_dir():
        parser.error("snapshot must be an existing local directory")
    pages = read_jsonl(args.pages)
    os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["HF_HUB_DISABLE_TELEMETRY"] = "1"
    import mlx.core as mx
    from mlx_vlm import load, stream_generate
    from mlx_vlm.prompt_utils import apply_chat_template

    mx.set_cache_limit(256 * 2**20)
    model, processor = load(str(args.snapshot.resolve()))
    with args.output.open("x", encoding="utf-8") as output:
        for index, page in enumerate(pages, 1):
            rows = page["rows"]
            lines = "\n".join(f"{n}. {row['t'].strip()}" for n, row in enumerate(rows, 1))
            prompt = (
                "Label each numbered OCR line for copying historical prose. Use C when it continues "
                "the paragraph or list item above, P for a new paragraph, H for a standalone heading, "
                "and I1, I2, I3, I4 when a new list item begins at that depth. "
                "Return a single JSON object with one label per line number. "
                "Example response for three lines: {\"1\":\"H\",\"2\":\"P\",\"3\":\"C\"}.\n\n"
                + lines
            )
            chat = apply_chat_template(processor, model.config, prompt, num_images=0, enable_thinking=False)
            start = time.monotonic()
            raw = "".join(part.text for part in stream_generate(
                model, processor, chat, max_tokens=16 * len(rows) + 120, temperature=0.0))
            labels = parse(raw, len(rows), allow_partial=True)
            if labels is None or any(label not in LABELS for label in labels):
                labels = None
            wall = time.monotonic() - start
            record = {"id": page["id"], "labels": labels, "wall": wall, "revision": args.snapshot.name}
            print(json.dumps(record), file=output, flush=True)
            print(f"{index}/{len(pages)}: {wall:.1f}s, {'labels ready' if labels else 'refused'}", flush=True)


if __name__ == "__main__":
    main()
