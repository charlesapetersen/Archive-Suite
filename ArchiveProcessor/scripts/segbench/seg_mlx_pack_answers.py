#!/usr/bin/env python3
"""W46.seg-adapt-second-material-colab-pilot: answer a cluster_seg.py / kit_continuation.py pack with an MLX build on
this Mac, writing the answers.jsonl that `cluster_seg.py run` writes, so `kit_continuation.py rows` and
`train_seg.py check` read it unchanged.

    PY=$(torch-env.sh)
    python3 ops/autonomous/heavy-run.py run -- $PY seg_mlx_pack_answers.py --pack PACK --model MLX_DIR --out RUN [--limit N]

THE REQUEST is the pack's own: each window's rendered prompt (prompt c1) and its page images from PACK/images/<box>/,
temperature 0, the shipped token limit with one retry at twice it when the reply does not parse (cluster_seg.py
read_window). Each line is {cache_key, collection, window, status, result, attempt, wall_s, ...} plus the decision
tokens' log-probabilities for new/continue (seg_local_logprob_cal.extract_decision_logprobs), for a later calibrated
threshold. A rerun skips windows already answered. RUN/meta.json records the build's weights SHA-256.

No calls, no money; writes only RUN.
"""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
import sys
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))


def weights_sha(model_dir):
    """The build's digest as train_seg.py and the kit manifests record it (train_seg.sha256_of)."""
    sys.path.insert(0, str(HERE / "institutional-compute"))
    from train_seg import sha256_of
    return sha256_of(Path(model_dir).resolve())


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pack", type=Path, required=True)
    ap.add_argument("--model", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--limit", type=int, default=0)
    a = ap.parse_args(argv)

    import method_local as L
    import method_window as W
    import seg_local_logprob_cal as C

    windows = [json.loads(x) for x in (a.pack / "windows.jsonl").read_text().splitlines()]
    a.out.mkdir(parents=True, exist_ok=True)
    answers = a.out / "answers.jsonl"
    done = set()
    if answers.exists():
        for line in answers.read_text().splitlines():
            try:
                done.add(json.loads(line)["cache_key"])
            except (ValueError, KeyError):
                pass
    todo = [w for w in windows if w["cache_key"] not in done][:a.limit or None]
    meta_path = a.out / "meta.json"
    if not meta_path.exists():
        meta_path.write_text(json.dumps({"pack": str(a.pack), "model": str(a.model), "weights_sha256": weights_sha(a.model),
                                         "max_tokens": L.MAX_TOKENS, "temperature": 0.0,
                                         "made": time.strftime("%Y-%m-%dT%H:%M:%S")}, indent=1) + "\n")
    print(f"{len(windows)} windows, {len(todo)} to answer", flush=True)
    if not todo:
        return 0

    import mlx.core as mx
    from mlx_vlm import load, stream_generate
    from mlx_vlm.prompt_utils import apply_chat_template
    from mlx_vlm.tokenizer_utils import NaiveStreamingDetokenizer

    mx.set_cache_limit(256 * 2**20)
    t0 = time.time()
    model, processor = load(str(a.model))
    tok = processor.tokenizer
    processor.detokenizer = NaiveStreamingDetokenizer(tok)
    (new_id,), (cont_id,) = tok.encode("new", add_special_tokens=False), tok.encode("continue", add_special_tokens=False)
    print(f"loaded {a.model.name} in {time.time() - t0:.1f}s", flush=True)

    with answers.open("a") as fh:
        for i, w in enumerate(todo, 1):
            imgs = [str(a.pack / "images" / w["box"] / f"{n}.jpg") for n in w.get("images", w["window"])]
            try:
                chat = apply_chat_template(processor, model.config, w["prompt"], num_images=len(imgs),
                                           enable_thinking=False)
            except TypeError:
                chat = apply_chat_template(processor, model.config, w["prompt"], num_images=len(imgs))
            rec = {"cache_key": w["cache_key"], "collection": w["box"], "window": w["window"], "status": "failed"}
            t1 = time.time()
            for attempt, max_tokens in enumerate((L.MAX_TOKENS, 2 * L.MAX_TOKENS)):
                acc, spans, gen = "", [], 0
                for r in stream_generate(model, processor, chat, image=imgs, max_tokens=max_tokens, temperature=0.0):
                    s0 = len(acc)
                    acc += r.text
                    gen += 1
                    token = int(r.token) if r.token is not None else -1
                    if r.logprobs is not None and token in (new_id, cont_id):
                        ln, lc = float(r.logprobs[new_id]), float(r.logprobs[cont_id])
                        if math.isfinite(ln) and math.isfinite(lc):
                            spans.append((s0, len(acc), token, r.text, ln, lc))
                text = L.strip_thinking(acc)
                offset = acc.find(text) if text else 0
                spans = [(s0 - offset, s1 - offset, t, x, ln, lc) for s0, s1, t, x, ln, lc in spans if s1 > offset]
                rec.update(attempt=attempt, result=text, gen_tokens=gen)
                try:
                    W.parse_answer(text, w["window"])
                except (AttributeError, KeyError, TypeError, ValueError):
                    continue
                rec["status"] = "ok"
                rec["logprobs"] = {str(k): v for k, v in C.extract_decision_logprobs(text, spans, w["window"]).items()}
                break
            rec.update(wall_s=round(time.time() - t1, 2), peak_gb=round(mx.get_peak_memory() / 2**30, 2), t=time.time())
            fh.write(json.dumps(rec) + "\n")
            fh.flush()
            if i % 10 == 0 or i == len(todo):
                print(f"[{i}/{len(todo)}] {w['box']} {w['window'][0]}-{w['window'][-1]} {rec['status']} "
                      f"{rec['wall_s']}s peak {rec['peak_gb']} GB", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
