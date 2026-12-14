"""Run the frozen W46 general segmentation comparison in private scratch storage."""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from itertools import batched
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from threading import Lock
import time

from PIL import Image

import data
import method_local as local
import method_window as window
import method_window_cues as cues
from seg_general_eval import checksum, encoded, private, read, write
from seg_magazine_c3_refit import c3_prompt

CODEX = "gpt-6.2-sol"
GEMINI = "gemini-4-hydrogen-low"
LOCAL_ARMS = ("shipped-c1", "shipped-c3", "seed-47")
SHIPPED_DIGEST = "e4e00067fe029b179a7d184695b5871a2abbd26e3e879493fc2061b3682b4463"
THUMBNAIL_LOCK = Lock()


def collections(panel, with_text=False):
    for box in read(panel / "panel.json")["boxes"]:
        label = box["id"]
        root = panel / "photos" / label
        pages = []
        for index, expected in enumerate(box["pages"], 1):
            image = root / f"{index:04}.jpg"
            if checksum(image) != expected:
                raise ValueError(f"changed source photo in {label}")
            text = data.ocr_cache_path(label, index).read_text() if with_text else None
            pages.append(data.Page(index, "New" if index == 1 else "Cont", image, _text=text))
        yield data.Collection(label, root, pages)


def ocr(panel):
    import vision_guard
    tool = data.build_ocr_tool()
    if tool is None:
        raise RuntimeError("Apple Vision helper could not be built")
    jobs = panel / "vision-jobs.tsv"
    jobs.write_text("".join(
        f"{page.path}\t{data.ocr_cache_path(col.name, page.n)}\n"
        for col in collections(panel) for page in col.pages
    ))
    vision_guard.run(tool, jobs)


def gemini(prompt, directory, files):
    res = subprocess.run(
        ["agy", "-p", prompt, "--model", GEMINI, "--effort", "low", "--mode", "plan",
         "--sandbox", "--output-format", "stream-json", "--print-timeout", "120s"],
        cwd=directory, text=True, capture_output=True, check=False, timeout=135,
    )
    if res.returncode:
        raise RuntimeError(f"Gemini subscription request exited {res.returncode}")
    events = [json.loads(line) for line in res.stdout.splitlines() if line.strip()]
    if not events or events[0].get("init", {}).get("model") != GEMINI:
        raise RuntimeError("Gemini did not acknowledge the pinned subscription model")
    observed = set()
    for event in events:
        step = event.get("step_update", {})
        if step.get("state") != "DONE" or step.get("step_type") != "tool":
            continue
        params = step.get("tool_info", {}).get("parameters", {})
        path = params.get("Path") or params.get("path")
        if step.get("tool_name") in ("read_file", "view_file") and path:
            observed.add((directory / path).resolve())
    if observed != {file.resolve() for file in files}:
        raise RuntimeError("Gemini did not read exactly the frozen window images")
    envelope = events[-1].get("result", {})
    if envelope.get("status") != "SUCCESS":
        raise RuntimeError("Gemini subscription did not complete the request")
    return envelope["response"]


def request_cloud(panel, route, col, start, end):
    # Adjacent windows share thumbnails. Finish caching them before another worker can open them.
    with THUMBNAIL_LOCK:
        prompt, thumbs, nums = cues.build_request("codex" if route == "codex" else "claude", col, start, end)
    prompt = c3_prompt(prompt)
    if route == "gemini":
        prompt += "\nUse only the listed files."
    receipt = panel / "cloud" / route / col.name / f"{nums[0]:04}-{nums[-1]:04}.json"
    with tempfile.TemporaryDirectory(prefix="cloud-window-", dir=panel) as temp:
        directory = Path(temp)
        files = []
        for thumb, num in zip(thumbs, nums, strict=True):
            path = directory / window.fname(num)
            with Image.open(thumb) as original:
                Image.frombytes("RGB", original.size, original.convert("RGB").tobytes()).save(
                    path, "JPEG", quality=92
                )
            files.append(path)
        model = CODEX if route == "codex" else GEMINI
        identity = data.response_cache_key(route, model, prompt, [checksum(path) for path in files])
        if receipt.exists():
            if read(receipt)["identity"] != identity:
                raise ValueError(f"changed cloud request {col.name} {nums}")
            return False
        then = time.monotonic()
        if route == "codex":
            raw = cues.call_codex(prompt, directory, files, subscription_only=True)["result"]
        else:
            raw = gemini(prompt, directory, files)

    try:
        answer = window.parse_answer(raw, nums)
    except (KeyError, TypeError, ValueError):
        answer = None
    receipt.parent.mkdir(parents=True, exist_ok=True)
    record = {"identity": identity, "window": nums, "answer": answer,
              "wall_seconds": time.monotonic() - then}
    with tempfile.NamedTemporaryFile(dir=receipt.parent) as staged:
        staged.write(encoded(record) + b"\n")
        staged.flush()
        os.link(staged.name, receipt)
    if answer is None:
        print(f"{route}: invalid reply on {col.name} pages {nums[0]}–{nums[-1]}", flush=True)
    return True


def cloud(panel, routes, pilot):
    cues.CODEX_MODEL = CODEX
    cues.CODEX_EFFORT = "low"
    cols = list(collections(panel, with_text=True))
    if pilot:
        for route in routes:
            check_usage(route)
            for col in cols[:2]:
                lo, hi = window.windows(len(col.pages))[1]
                request_cloud(panel, route, col, lo, hi)
                receipt = panel / "cloud" / route / col.name / f"{lo + 1:04}-{hi:04}.json"
                if not receipt.exists() or not read(receipt)["answer"]:
                    raise ValueError(f"{route} image pilot did not return a valid segmentation reply")
            print(f"{route} pilot passed", flush=True)
        return

    for route in routes:
        check_usage(route)
        with ThreadPoolExecutor(max_workers=2) as pool:
            done = 0
            for col in cols:
                check_usage(route)
                for batch in batched(window.windows(len(col.pages)), 2):
                    done += sum(pool.map(lambda job: request_cloud(panel, route, col, *job), batch))
                print(f"{route}: {col.name} complete, {done} new windows", flush=True)


def check_usage(route):
    if route == "gemini":
        lines = subprocess.run(["agy", "usage"], check=True, text=True, capture_output=True).stdout.splitlines()
        readings = [line.split("\t") for line in lines if line.startswith("Gemini Models\t")]
        if not readings or any(float(row[2].strip("%")) <= 10 for row in readings):
            raise RuntimeError("Gemini subscription is at its pause floor or quota could not be verified")
    else:
        from seg_magazine_c3_chatgpt import codex_reading
        used = [float(value) for value in re.findall(r"(\d+(?:\.\d+)?)% used", codex_reading())]
        if not used or max(used) >= 100:
            raise RuntimeError("Codex subscription is exhausted or quota could not be verified")


ARM_DEFAULTS = {
    "shipped-c1": {"prompt_id": "c1", "expected_digest": SHIPPED_DIGEST, "quantization_bits": 8},
    "shipped-c3": {"prompt_id": "c3", "expected_digest": SHIPPED_DIGEST, "quantization_bits": 8},
    "seed-47": {"prompt_id": "c3", "expected_digest": None, "quantization_bits": 8},
}
VALID_PROMPT_IDS = ("c1", "c3")


@contextmanager
def local_prompt(prompt_id):
    if prompt_id not in VALID_PROMPT_IDS:
        raise ValueError(f"Unsupported prompt_id {prompt_id!r}; expected one of {VALID_PROMPT_IDS}")
    original = local.request
    if prompt_id == "c3":
        def request(col, start, end):
            prompt, thumbs, numbers = original(col, start, end)
            return c3_prompt(prompt), thumbs, numbers
        local.request = request
    try:
        yield
    finally:
        local.request = original


def replay_local(
    panel,
    arm,
    model,
    *,
    prompt_id=None,
    expected_digest=None,
    quantization_bits=8,
):
    import seg_local_logprob_cal as logprobs
    sys.path.insert(0, str(data.HERE / "institutional-compute"))
    from train_seg import sha256_of

    defaults = ARM_DEFAULTS.get(arm, {})
    eff_prompt_id = prompt_id if prompt_id is not None else defaults.get("prompt_id")
    if eff_prompt_id not in VALID_PROMPT_IDS:
        raise ValueError(
            f"Arm {arm!r} requires an explicit prompt_id in {VALID_PROMPT_IDS} (got {eff_prompt_id!r})"
        )
    eff_expected_digest = expected_digest if expected_digest is not None else defaults.get("expected_digest")
    eff_bits = int(quantization_bits)

    model = model.resolve(strict=True)
    weight_digest = sha256_of(model)
    if eff_expected_digest is not None and weight_digest != eff_expected_digest:
        raise ValueError("weights differ from the expected frozen digest")
    config = read(model / "config.json")
    if (config.get("quantization") or {}).get("bits") != eff_bits:
        raise ValueError(f"comparison requires the {eff_bits}-bit build")
    weights = panel / f"{arm}-weights.json"
    identity = {
        "arm": arm,
        "prompt_id": eff_prompt_id,
        "model_digest": weight_digest,
        "weights_sha256": weight_digest,
        "quantization_bits": eff_bits,
    }
    if weights.exists():
        prev = read(weights)
        if prev.get("weights_sha256") != weight_digest or (
            "prompt_id" in prev and prev["prompt_id"] != eff_prompt_id
        ):
            raise ValueError("weights or prompt_id changed since this local replay started")
    else:
        write(weights, identity)
    logprobs.CACHE_PATH = panel / f"{arm}.jsonl"
    local.MODELS[arm] = (str(model), arm)
    with local_prompt(eff_prompt_id):
        logprobs.collect([], model_key=arm, frozen_collections=list(collections(panel, with_text=True)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("panel", type=Path)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("ocr")
    cloud_parser = commands.add_parser("cloud")
    cloud_parser.add_argument("routes", choices=("codex", "gemini"), nargs="+")
    cloud_parser.add_argument("--pilot", action="store_true")
    local_parser = commands.add_parser("local")
    local_parser.add_argument("arm")
    local_parser.add_argument("weights", type=Path)
    local_parser.add_argument("--prompt-id", choices=VALID_PROMPT_IDS, default=None)
    local_parser.add_argument("--expected-digest", default=None)
    local_parser.add_argument("--quantization-bits", type=int, default=8)
    args = parser.parse_args()
    panel = private(args.panel)
    data.CACHE_DIR = panel / "cache"
    data.OCR_BIN = data.CACHE_DIR / "bin" / "segbench-ocr"
    os.umask(0o077)
    if args.command == "ocr":
        ocr(panel)
    elif args.command == "cloud":
        cloud(panel, args.routes, args.pilot)
    else:
        replay_local(
            panel,
            args.arm,
            args.weights,
            prompt_id=args.prompt_id,
            expected_digest=args.expected_digest,
            quantization_bits=args.quantization_bits,
        )


if __name__ == "__main__":
    main()
