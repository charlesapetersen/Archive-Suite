#!/usr/bin/env python3
"""Standalone Task B LoRA with periodic optimizer/RNG checkpoints and Torch receipts."""
from __future__ import annotations

import argparse
from collections import defaultdict
import json
import math
import os
from pathlib import Path
import random
import time

import note_def_pack as pack_tools
import note_def_contract as task
import note_link_vlm_v2_train as base


def prompt_inputs(processor, image, task_id):
    messages = [{"role": "user", "content": [{"type": "image", "image": image},
                                           {"type": "text", "text": task.PROMPTS[task_id]}]}]
    prompt = base.apply_chat_template_safe(processor, messages, add_generation_prompt=True)
    return prompt, processor(text=[prompt], images=[image], return_tensors="pt")


def encode(processor, image, targets):
    prompt, prefix = prompt_inputs(processor, image, task.TASK)
    reply = json.dumps(targets, ensure_ascii=False, separators=(",", ":"))
    eos = processor.tokenizer.eos_token
    if not eos:
        raise ValueError("processor tokenizer has no EOS token")
    full = processor(text=[prompt + reply + eos], images=[image], return_tensors="pt")
    n = base.assert_token_prefix_equal(full["input_ids"], prefix["input_ids"])
    if not full["image_grid_thw"].equal(prefix["image_grid_thw"]):
        raise ValueError("image grid changed while encoding the target")
    labels = full["input_ids"].clone()
    labels[:, :n] = -100
    if "attention_mask" in full:
        labels[full["attention_mask"] == 0] = -100
    return full, labels


def score_row(model, processor, image, row, task_id, max_tokens):
    _, inputs = prompt_inputs(processor, image, task_id)
    tokens = inputs["input_ids"].shape[-1]
    kwargs = base.build_torch_greedy_gen_kwargs(model, max_new_tokens=max_tokens)
    output = model.generate(**inputs.to(model.device), **kwargs)[0, tokens:]
    raw = processor.tokenizer.decode(output, skip_special_tokens=True)
    capped = output.shape[-1] >= max_tokens
    expected = task.normalized_targets(row["targets"], image.size) if task_id == task.TASK else []
    if task_id == task.TASK:
        predictions, status = task.parse(raw, image, capped=capped)
    else:
        predictions, status, _ = task.common.parse_vlm_markers(
            raw, coord_mode=task.COORD_MODE, proc_size=image.size, capped=capped,
        )
    return {"id": row["id"], "task_id": task_id, "expected": expected, "predicted": predictions,
            "status": status, "raw": raw, "grid": base._normalize_grid_thw(inputs["image_grid_thw"])}


def shift_metrics(shifted_rows, shifted_results, parent_results, image_sizes):
    """Count matching labels with boxes stable to 4 pixels after undoing the shift."""
    total = stable = 0
    for row, shifted in zip(shifted_rows, shifted_results, strict=True):
        parent = parent_results[row["shift_parent_id"]]
        pm = task.match_lines(parent["expected"], parent["predicted"])
        sm = task.match_lines(shifted["expected"], shifted["predicted"])
        width, height = image_sizes[row["id"]]
        dx, dy = row["shift"]
        for i, expected in enumerate(shifted["expected"]):
            total += 1
            if i not in pm or i not in sm:
                continue
            a, b = parent["predicted"][pm[i]], shifted["predicted"][sm[i]]
            if a["label"] != expected["label"] or b["label"] != expected["label"]:
                continue
            pa, pb = task.pixel_box(a, (width, height)), task.pixel_box(b, (width, height))
            delta = max(abs(y - x - d) for x, y, d in zip(pa, pb, (dx, dy)*2))
            stable += delta <= 4
    return {"stable": stable, "targets": total, "tolerance_px": 4}


def export_adapter(model, processor, out, recipe, input_id):
    adapter = out / "adapter"
    adapter.mkdir(exist_ok=True)
    model.save_pretrained(adapter)
    base.write_adapter_manifest(
        adapter, model_id=task.MODEL, revision=task.REVISION, coord_mode=task.COORD_MODE,
        patch_size=task.PATCH_SIZE, min_pixels=task.MIN_PIXELS, max_pixels=task.MAX_PIXELS,
        enable_thinking=False, lora_scope="llm_only",
    )
    processor_dir = out / "processor"
    processor.save_pretrained(processor_dir)
    files = {p.name: task.sha256(p) for p in sorted(processor_dir.iterdir()) if p.is_file()}
    base.write_json_atomic(out / "definition-reader.json", {
        "input_id": input_id, "recipe": recipe, "prompts": task.PROMPTS,
        "prompt_sha256": task.PROMPT_HASHES, "processor_sha256": files,
        "processor_settings": {"min_pixels": task.MIN_PIXELS, "max_pixels": task.MAX_PIXELS,
                               "patch_size": task.PATCH_SIZE, "use_fast": False, "enable_thinking": False},
    })


def run(pack: Path, out: Path, input_id: str) -> None:
    import torch

    report = pack_tools.preflight(pack)
    recipe = json.loads((pack / "colab-pack.json").read_text())
    if report["input_id"] != input_id:
        raise ValueError("runner input digest differs from the freeze")
    if not torch.cuda.is_available() or "L4" not in torch.cuda.get_device_name(0) or not torch.cuda.is_bf16_supported():
        raise RuntimeError("Priority 1B expects an L4 with CUDA BF16")
    seconds = int(os.environ.get("W52_MAX_SLICE_SECONDS", "0"))
    if seconds <= 0:
        raise ValueError("W52_MAX_SLICE_SECONDS must set a positive slice length")
    deadline = time.monotonic() + seconds
    out.mkdir(parents=True, exist_ok=True)
    resume = out / "resume.pt"
    status = out / "run_status.json"
    if status.is_file():
        prior = json.loads(status.read_text())
        if prior["input_id"] != input_id:
            raise ValueError("results directory belongs to another pack freeze")
        if prior["state"] == "COMPLETED":
            return
        if prior["steps"] and not resume.is_file():
            raise ValueError("incomplete result has no resume checkpoint")
    train = task.load_rows(pack / "train.jsonl")
    val = task.load_rows(pack / "val.jsonl")
    shifted = task.load_rows(pack / "shifted.jsonl")
    model, processor, _ = base._setup_lora_model(
        task.MODEL, revision=task.REVISION, min_pixels=task.MIN_PIXELS, max_pixels=task.MAX_PIXELS,
        lora_scope="llm_only", rank=recipe["rank"], lora_alpha=recipe["lora_alpha"], lora_dropout=0.0,
        seed=recipe["seed"],
    )
    if base.detect_patch_size(model, processor) != task.PATCH_SIZE:
        raise ValueError("processor/model patch size differs from pack")
    trainable = [p for p in model.parameters() if p.requires_grad]
    opt = torch.optim.AdamW(trainable, lr=recipe["learning_rate"], fused=True)
    accum = recipe["grad_accum"]
    per_epoch = math.ceil(len(train) / accum)
    total = recipe["epochs"] * per_epoch
    schedule = torch.optim.lr_scheduler.LambdaLR(opt, lambda s: base.cosine_warmup_lr_multiplier(s, total))
    signature = {"input_id": input_id, "recipe": recipe, "torch": str(torch.__version__)}
    cursor = {"step": 0, "loss_sum": 0.0, "examples": 0}
    if resume.is_file():
        cursor = base.load_resume(resume, model, opt, schedule, signature)
        if not 0 <= cursor["step"] <= total:
            raise ValueError("invalid resume cursor")

    def checkpoint(state):
        base.save_resume(resume, model, opt, schedule, cursor, signature)
        base.write_json_atomic(status, {"state": state, "input_id": input_id, "steps": cursor["step"],
                                        "total": total, "mode": recipe["mode"]})

    model.train()
    opt.zero_grad(set_to_none=True)
    for epoch in range(cursor["step"] // per_epoch, recipe["epochs"]):
        order = list(train)
        random.Random(recipe["seed"] + epoch).shuffle(order)
        for batch in range(max(0, cursor["step"] - epoch*per_epoch), per_epoch):
            if time.monotonic() >= deadline:
                checkpoint("PAUSED_SLICE")
                return
            group = order[batch*accum:(batch+1)*accum]
            loss_sum = 0.0
            for row in group:
                image = task.common.load_image_rgb(pack_tools.resolve_image(pack, row))
                targets = task.normalized_targets(row["targets"], image.size)
                inputs, labels = encode(processor, image, targets)
                loss, scalar = base.compute_reply_loss(model, inputs.to(model.device),
                                                       labels.to(model.device), weight=1/len(group))
                if not math.isfinite(scalar):
                    raise RuntimeError("nonfinite definition loss")
                loss.backward()
                loss_sum += scalar
            torch.nn.utils.clip_grad_norm_(trainable, 1.0, error_if_nonfinite=True)
            opt.step()
            schedule.step()
            opt.zero_grad(set_to_none=True)
            cursor["step"] += 1
            cursor["examples"] += len(group)
            cursor["loss_sum"] += loss_sum
            if cursor["step"] % recipe["save_every"] == 0:
                checkpoint("RUNNING")
    checkpoint("PAUSED_SLICE")
    export_adapter(model, processor, out, recipe, input_id)
    eval_path = out / "torch-predictions.jsonl"
    prior_rows = task.load_rows(eval_path) if eval_path.is_file() else []
    seen = {(r["id"], r["task_id"]): r for r in prior_rows}
    model.eval()
    sizes = {}
    buckets = defaultdict(list)
    controls = [row for row in val if row.get("body_empty_control")]
    parents = [row for row in train if row["id"] in {s["shift_parent_id"] for s in shifted}]
    with torch.inference_mode():
        for label, rows, task_id in (("val", val, task.TASK), ("parents", parents, task.TASK),
                                     ("shifted", shifted, task.TASK), ("identical_crop_body", controls, task.BODY_TASK)):
            for row in rows:
                image = task.common.load_image_rgb(pack_tools.resolve_image(pack, row))
                sizes[row["id"]] = image.size
                key = row["id"], task_id
                if key not in seen:
                    if time.monotonic() >= deadline:
                        return
                    seen[key] = score_row(model, processor, image, row, task_id, recipe["max_new_tokens"])
                    # Atomic rewrite avoids a torn JSONL tail on runtime interruption.
                    temp = eval_path.with_suffix(".tmp")
                    pack_tools.write_rows(temp, list(seen.values()))
                    os.replace(temp, eval_path)
                buckets[label].append(seen[key])
    result = {"task": task.TASK, "task_loss": cursor["loss_sum"] / cursor["examples"],
              "val": task.metrics(buckets["val"]),
              "shift": shift_metrics(shifted, buckets["shifted"], {r["id"]: r for r in buckets["parents"]}, sizes)}
    if controls:
        def_by_id = {r["id"]: r for r in buckets["val"]}
        result["identical_crop"] = {
            "crops": len(controls),
            "passed": sum(r["status"] == "none" and r["grid"] == def_by_id[r["id"]]["grid"]
                          and task.metrics([def_by_id[r["id"]]])["recall"] == 1.0
                          for r in buckets["identical_crop_body"]),
        }
    base.write_json_atomic(out / "training-metrics.json", result)
    base.write_json_atomic(status, {"state": "COMPLETED", "input_id": input_id,
                                    "steps": total, "total": total, "mode": recipe["mode"]})


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pack", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--input-id", required=True)
    a = ap.parse_args()
    run(a.pack, a.out, a.input_id)


if __name__ == "__main__":
    main()
