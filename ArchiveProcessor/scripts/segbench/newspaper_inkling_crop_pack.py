"""Freeze the single public W46.model-sweep-photo-layout crop request pack offline.

Run after the Processor's NewspaperLayoutTestDriver dumps its PP-DocLayoutV3 plan.
The output contains the resized crop PNGs and request hashes. No network or provider key is used.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import io
import json
from pathlib import Path

from PIL import Image

import ocr_panel
from ocr_truth import parse_draft

PAGE = 'newsbench__mss3413200223-28'
PAGE_SHA = '7ed2d873197c822fba560ba5b7eaab05b342e2a04d9e34b64465a0c0fc205a1a'
MODEL = 'thinkingmachines/inkling-2-mini'
REVISION = f'{MODEL}-20261120'
PROVIDER = 'deepinfra/fp4'
INPUT_PRICE = 0.075
OUTPUT_PRICE = 0.30
CONTEXT_TOKENS = 1_048_576
CROP_TOKENS = 4096
MAX_SIDE = 2048


def crop_payload(png: bytes) -> dict:
    """Same hosted route and OCR instructions as the earlier whole-page pilot."""
    return {
        'model': MODEL, 'temperature': 0, 'max_tokens': CROP_TOKENS,
        'reasoning': {'effort': 'minimal', 'exclude': True}, 'usage': {'include': True},
        'provider': {
            'order': [PROVIDER], 'only': [PROVIDER], 'allow_fallbacks': False,
            'quantizations': ['fp4'], 'require_parameters': True, 'data_collection': 'deny',
            'zdr': True,
            'max_price': {'prompt': INPUT_PRICE, 'completion': OUTPUT_PRICE, 'image': 0, 'request': 0},
        },
        'messages': [{'role': 'user', 'content': [
            {'type': 'image_url', 'image_url': {'url': 'data:image/png;base64,' + base64.b64encode(png).decode('ascii')}},
            {'type': 'text', 'text': ocr_panel.PROMPT},
        ]}],
    }


def parse_crop_reply(reply: dict) -> tuple[str, str | None]:
    choices = reply.get('choices')
    if reply.get('error') is not None or not isinstance(choices, list) or len(choices) != 1:
        return 'error', None
    choice = choices[0]
    if not isinstance(choice, dict) or choice.get('error') is not None:
        return 'error', None
    finish = choice.get('finish_reason')
    if finish == 'length':
        return 'cap', None
    message = choice.get('message')
    if finish != 'stop' or not isinstance(message, dict) or message.get('refusal'):
        return 'error', None
    body = message.get('content')
    parsed = parse_draft(body) if isinstance(body, str) else None
    return ('ok', parsed['text']) if parsed else ('unparsed', None)


def freeze(source: Path, plan_dir: Path, output: Path) -> dict:
    if source.name != f'{PAGE}.jpg' or hashlib.sha256(source.read_bytes()).hexdigest() != PAGE_SHA:
        raise ValueError('Expected the exact public newspaper JPEG from the original Inkling pilot')
    plan_bytes = (plan_dir / 'plan.json').read_bytes()
    plan = json.loads(plan_bytes)
    names = plan['images']
    region_count = plan['region_images']
    fill_count = plan['fill_crops']
    if (plan['id'] != PAGE or not plan['uses_regions'] or not names or len(names) != len(set(names))
            or not 0 < region_count <= len(names) or len(names) != region_count + fill_count
            or any(Path(name).name != name or not name.endswith('.png') for name in names)
            or any(name.startswith('outside-') != (i >= region_count) for i, name in enumerate(names))
            or 'outside-regions.png' in names):
        raise ValueError('Expected the app’s ordered regions followed by its outside line crops')
    output.mkdir(parents=True, exist_ok=False)
    requests = []
    for index, name in enumerate(names):
        with Image.open(plan_dir / name) as image:
            image = image.convert('RGB')
            image.thumbnail((MAX_SIDE, MAX_SIDE), Image.Resampling.LANCZOS)
            buffer = io.BytesIO()
            image.save(buffer, format='PNG')
        png = buffer.getvalue()
        file = f'{index:03d}.png'
        (output / file).write_bytes(png)
        encoded_payload = json.dumps(crop_payload(png), sort_keys=True).encode()
        requests.append({
            'file': file, 'plan_image': name, 'width': image.width, 'height': image.height,
            'sha256': hashlib.sha256(png).hexdigest(), 'request_sha256': hashlib.sha256(encoded_payload).hexdigest(),
        })
    manifest = {
        'page': PAGE, 'page_sha256': PAGE_SHA, 'plan_sha256': hashlib.sha256(plan_bytes).hexdigest(),
        'model': MODEL, 'revision': REVISION, 'provider': PROVIDER, 'context_tokens_for_reservation': CONTEXT_TOKENS,
        'max_output_tokens': CROP_TOKENS, 'input_usd_per_million': INPUT_PRICE, 'output_usd_per_million': OUTPUT_PRICE,
        'region_count': region_count, 'outside_line_crop_count': fill_count, 'requests': requests,
        'total_reservation_usd': round(len(requests) * (CONTEXT_TOKENS * INPUT_PRICE + CROP_TOKENS * OUTPUT_PRICE)
                                       / 1_000_000, 8),
    }
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    return manifest


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('public_jpeg', type=Path)
    parser.add_argument('processor_plan_dir', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    manifest = freeze(args.public_jpeg, args.processor_plan_dir, args.output)
    print(f"Frozen {len(manifest['requests'])} public crop requests")


if __name__ == '__main__':
    main()
