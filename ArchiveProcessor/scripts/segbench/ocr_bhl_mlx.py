"""Hash-verified whole-page OCR pilot on Mac MLX. Output contains metrics only.

Use mlx-vlm==0.8.5, docling-core==2.110.0 and ocr-panel-requirements.txt.
The supplied pack contains manifest.json (id and sha256 per image) and images/.
Load an offline snapshot through ops/autonomous/heavy-run.py with HF_HUB_OFFLINE=1.
"""
import argparse
from collections import Counter
import hashlib
from importlib.metadata import version
import json
from pathlib import Path
import re
from statistics import median
import sys
from time import perf_counter

from lxml import html
from markdown_it import MarkdownIt
from PIL import Image

from ocr_mac_local import loop_period
import ocr_panel_score as scorer

ROUTES = {
    'paddle': ('OCR:', 'mlx-community/PaddleOCR-VL-1.8-8bit'),
    'granite': ('<doclang>', 'ibm-granite/granite-docling-v2-2b-mlx'),
    'ovis': ('Extract all readable content in natural reading order. Use Markdown, HTML tables, '
             'and LaTeX formulas. Preserve the original text without translation or paraphrasing.',
             'mlx-community/OvisOCR2-4bit'),
    'minicpm': ('Convert this page to markdown.', 'nativ-community/MiniCPM-OCR-1.0-bf16'),
}
MAX_TOKENS = 4096
MARKDOWN = MarkdownIt('commonmark', {'html': True}).enable('table')


def plain_text(text):
    rendered = MARKDOWN.render(text)
    tree = html.fragment_fromstring(rendered, create_parent=True)
    for node in tree.iter('br', 'p', 'li', 'td', 'th', 'tr', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6'):
        node.tail = ' ' + (node.tail or '')
    return ' '.join(tree.text_content().split())


def read(model, processor, chat, image, key):
    from mlx_vlm import stream_generate

    pieces, tokens = [], []
    last = None
    for part in stream_generate(model, processor, chat, image=[image], max_tokens=MAX_TOKENS,
                                temperature=0.0, skip_special_tokens=(key != 'granite')):
        last = part
        pieces.append(part.text)
        if part.token is not None:
            tokens.append(int(part.token))
            if len(tokens) % 16 == 0 and loop_period(tokens):
                return '', 'loop'
    if last is None:
        return '', 'blank'
    if last.finish_reason == 'length' or last.generation_tokens >= MAX_TOKENS:
        return '', 'cap'
    raw = ''.join(pieces).strip()
    if not raw:
        return '', 'blank'
    if key == 'granite':
        from docling_core.transforms.deserializer.doclang import DocLangDocDeserializer
        raw = DocLangDocDeserializer().deserialize_str(raw).export_to_markdown()
    text = plain_text(raw)
    return text, 'ok' if text else 'blank'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('pack', type=Path)
    parser.add_argument('truth', type=Path)
    parser.add_argument('model', type=Path, help='offline Hugging Face snapshot path')
    parser.add_argument('out', type=Path)
    parser.add_argument('route', choices=ROUTES)
    parser.add_argument('--pilot', action='store_true')
    args = parser.parse_args()

    import mlx.core as mx
    from mlx_vlm import load
    from mlx_vlm.prompt_utils import apply_chat_template

    rows = json.loads((args.pack / 'manifest.json').read_text())
    ids = {row['id'] for row in rows}
    if len(rows) != 12 or len(ids) != 12 or ids & scorer.P.AGREEMENT:
        raise ValueError('expected twelve distinct adjudicated images')
    if any(not re.fullmatch(r'p[0-9]{3}', pid) for pid in ids):
        raise ValueError('unexpected image identifier')
    prompt, repo = ROUTES[args.route]
    expected_repo = 'models--' + repo.replace('/', '--')
    if args.model.parent.parent.name != expected_repo or not re.fullmatch(r'[0-9a-f]{40}', args.model.name):
        raise ValueError('expected the named model snapshot')
    mx.set_cache_limit(256 * 2**20)
    start = perf_counter()
    model, processor = load(str(args.model))
    chat = apply_chat_template(processor, model.config, prompt, num_images=1, enable_thinking=False)
    load_s = perf_counter() - start
    out = []
    selected = rows[:3] if args.pilot else rows
    for row in selected:
        pid = row['id']
        path = args.pack / 'images' / f'{pid}.jpg'
        if hashlib.sha256(path.read_bytes()).hexdigest() != row['sha256']:
            raise ValueError('image digest mismatch')
        with Image.open(path) as source:
            image = source.convert('RGB')
            image.thumbnail((2048, 2048), Image.Resampling.LANCZOS)
        mx.reset_peak_memory()
        start = perf_counter()
        try:
            text, status = read(model, processor, chat, image, args.route)
        except Exception as exc:
            text, status = '', f'error:{type(exc).__name__}'
            print(f'{args.route} {pid} {exc}', file=sys.stderr, flush=True)
        seconds = perf_counter() - start
        reference = (args.truth / f'{pid}.txt').read_text()
        out.append({'seconds': seconds, 'status': status, 'ok': status == 'ok',
                    'memory_gib': mx.get_peak_memory() / 2**30, **scorer.score(reference, text)})
        print(f'{args.route} {len(out)} {status} {seconds:.1f}s', flush=True)
    args.out.write_text(json.dumps({
        'model': repo, 'revision': args.model.name, 'mlx_vlm': version('mlx-vlm'),
        'load_s': load_s, 'score': scorer.aggregate(out),
        'outcomes': dict(Counter(row['status'] for row in out)),
        'seconds_median': median(row['seconds'] for row in out),
        'seconds_total': sum(row['seconds'] for row in out),
        'peak_mlx_gib': max(row['memory_gib'] for row in out),
    }, indent=2) + '\n')


if __name__ == '__main__':
    main()
