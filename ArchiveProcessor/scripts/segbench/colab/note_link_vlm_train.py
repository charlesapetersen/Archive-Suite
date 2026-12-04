#!/usr/bin/env python3
"""Colab GPU trainer + evaluator for W49.note-link-tuning-pilot.

Fine-tunes Qwen2.5-VL-3B-Instruct (LoRA) on 300-DPI scanned pages to emit structured JSON
[{"label":"14","box_2d":[ymin,xmin,ymax,xmax]}] matching PrintedNoteLinks.find(in:).

Compares on the 5-work (81-page) validation split:
  - zero_shot: base Qwen2.5-VL-3B-Instruct
  - lora_100:  LoRA trained on 100 pages (16 non-overlapping works)
  - lora_200:  LoRA trained on 200 pages (16 non-overlapping works)
"""
from __future__ import annotations

import argparse
import gc
import json
import os
import time
from pathlib import Path

import torch
from PIL import Image
from peft import LoraConfig, get_peft_model
from transformers import AutoProcessor, Qwen2_5_VLForConditionalGeneration

MODEL_ID = "Qwen/Qwen2.5-VL-3B-Instruct"
MAX_PIXELS = 1024 * 1024  # Safe for 3B LoRA on L4 (24 GB) while preserving 6pt superscript legibility

PROMPT = (
    "Find every printed body-text superscript footnote or endnote reference marker on this scanned page "
    "(small raised numbers like 1, 2, 14 or symbols *, †, ‡, § attached to body text). "
    "Return ONLY a JSON array: [{\"label\":\"14\",\"box_2d\":[ymin,xmin,ymax,xmax]}] "
    "with integer coordinates in [0, 1000]. Exclude footnote/endnote text, page numbers, headers, and dates. "
    "Return [] if none."
)


def load_jsonl(path: Path) -> list[dict]:
    return [json.loads(line) for line in path.read_text().splitlines() if line.strip()]


def parse_markers(text: str) -> list[dict]:
    t = text.strip()
    if t.startswith("```"):
        t = t.split("\n", 1)[1] if "\n" in t else t[3:]
        if t.endswith("```"):
            t = t[:-3].strip()
    try:
        arr = json.loads(t)
        if isinstance(arr, list):
            return arr
    except ValueError:
        s, e = t.find("["), t.rfind("]")
        if s != -1 and e > s:
            try:
                arr = json.loads(t[s : e + 1])
                if isinstance(arr, list):
                    return arr
            except ValueError:
                pass
    return []


def eval_model(model, processor, val_rows: list[dict], pack_dir: Path, out_path: Path) -> dict:
    model.eval()
    preds = []
    t0 = time.time()
    for i, row in enumerate(val_rows, 1):
        img = Image.open(pack_dir / row["image_rel"]).convert("RGB")
        messages = [
            {
                "role": "user",
                "content": [
                    {"type": "image", "image": img},
                    {"type": "text", "text": PROMPT},
                ],
            }
        ]
        text = processor.apply_chat_template(messages, tokenize=False, add_generation_prompt=True)
        inputs = processor(text=[text], images=[img], return_tensors="pt").to(model.device)
        with torch.no_grad():
            gen = model.generate(**inputs, max_new_tokens=512, do_sample=False)
        trimmed = gen[:, inputs.input_ids.shape[1] :]
        out_text = processor.batch_decode(trimmed, skip_special_tokens=True)[0]
        markers = parse_markers(out_text)
        preds.append({
            "key": row["key"],
            "page_index": row["page_index"],
            "markers": markers,
            "raw_text": out_text[:300],
        })
        if i % 20 == 0 or i == len(val_rows):
            print(f"    eval {i}/{len(val_rows)} ({time.time() - t0:.1f}s)", flush=True)
    out_path.write_text(json.dumps(preds, indent=2) + "\n")
    return {"pages": len(preds), "elapsed_s": round(time.time() - t0, 1)}


def train_lora(train_rows: list[dict], pack_dir: Path, save_dir: Path, epochs: int = 3, lr: float = 2e-4):
    processor = AutoProcessor.from_pretrained(MODEL_ID, max_pixels=MAX_PIXELS)
    model = Qwen2_5_VLForConditionalGeneration.from_pretrained(
        MODEL_ID, torch_dtype=torch.bfloat16, device_map="auto"
    )
    model.gradient_checkpointing_enable()
    model.enable_input_require_grads()
    lora_cfg = LoraConfig(
        r=16,
        lora_alpha=32,
        lora_dropout=0.05,
        target_modules=["q_proj", "k_proj", "v_proj", "o_proj", "gate_proj", "up_proj", "down_proj"],
        bias="none",
        task_type="CAUSAL_LM",
    )
    model = get_peft_model(model, lora_cfg)
    model.print_trainable_parameters()

    optimizer = torch.optim.AdamW(model.parameters(), lr=lr, weight_decay=0.01)
    model.train()
    grad_accum = 4
    t0 = time.time()
    for ep in range(1, epochs + 1):
        tot_loss = 0.0
        optimizer.zero_grad()
        for step, row in enumerate(train_rows, 1):
            img = Image.open(pack_dir / row["image_rel"]).convert("RGB")
            target_json = json.dumps(row["markers"], separators=(",", ":"))
            user_msgs = [{"role": "user", "content": [{"type": "image", "image": img}, {"type": "text", "text": PROMPT}]}]
            full_msgs = user_msgs + [{"role": "assistant", "content": [{"type": "text", "text": target_json}]}]
            prompt_text = processor.apply_chat_template(user_msgs, tokenize=False, add_generation_prompt=True)
            full_text = processor.apply_chat_template(full_msgs, tokenize=False, add_generation_prompt=False)

            prompt_ids = processor(text=[prompt_text], images=[img], return_tensors="pt").input_ids
            inputs = processor(text=[full_text], images=[img], return_tensors="pt").to(model.device)
            labels = inputs.input_ids.clone()
            prompt_len = min(prompt_ids.shape[1], labels.shape[1] - 1)
            labels[:, :prompt_len] = -100

            loss = model(**inputs, labels=labels).loss / grad_accum
            loss.backward()
            tot_loss += loss.item() * grad_accum

            if step % grad_accum == 0 or step == len(train_rows):
                torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
                optimizer.step()
                optimizer.zero_grad()
            if step % 25 == 0 or step == len(train_rows):
                print(f"    ep {ep}/{epochs} step {step}/{len(train_rows)} loss={tot_loss / step:.4f} ({time.time() - t0:.1f}s)", flush=True)

    save_dir.mkdir(parents=True, exist_ok=True)
    model.save_pretrained(str(save_dir))
    return model, processor


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pack", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--epochs", type=int, default=3)
    args = ap.parse_args()

    pack_dir = Path(args.pack)
    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    val_rows = load_jsonl(pack_dir / "val_81.jsonl")
    train_100 = load_jsonl(pack_dir / "train_100.jsonl")
    train_200 = load_jsonl(pack_dir / "train_200.jsonl")

    summary = {"model_id": MODEL_ID, "max_pixels": MAX_PIXELS, "runs": {}}

    # 1. Zero-shot baseline
    print("=== 1/3: Zero-shot evaluation ===", flush=True)
    proc = AutoProcessor.from_pretrained(MODEL_ID, max_pixels=MAX_PIXELS)
    base = Qwen2_5_VLForConditionalGeneration.from_pretrained(MODEL_ID, torch_dtype=torch.bfloat16, device_map="auto")
    summary["runs"]["zero_shot"] = eval_model(base, proc, val_rows, pack_dir, out_dir / "preds_zero_shot.json")
    del base, proc
    gc.collect(); torch.cuda.empty_cache()

    # 2. LoRA on 100 examples
    print("=== 2/3: LoRA-100 training & evaluation ===", flush=True)
    m100, p100 = train_lora(train_100, pack_dir, out_dir / "adapter_100", epochs=args.epochs)
    summary["runs"]["lora_100"] = eval_model(m100, p100, val_rows, pack_dir, out_dir / "preds_lora_100.json")
    del m100, p100
    gc.collect(); torch.cuda.empty_cache()

    # 3. LoRA on 200 examples
    print("=== 3/3: LoRA-200 training & evaluation ===", flush=True)
    m200, p200 = train_lora(train_200, pack_dir, out_dir / "adapter_200", epochs=args.epochs)
    summary["runs"]["lora_200"] = eval_model(m200, p200, val_rows, pack_dir, out_dir / "preds_lora_200.json")
    del m200, p200
    gc.collect(); torch.cuda.empty_cache()

    summary["state"] = "done"
    (out_dir / "status.json").write_text(json.dumps(summary, indent=2) + "\n")
    print("DONE:", json.dumps(summary), flush=True)


if __name__ == "__main__":
    main()
