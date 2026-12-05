#!/usr/bin/env python3
"""Collect W49's frozen development images through the signed-in Codex subscription."""
from __future__ import annotations

import argparse
import asyncio
import base64
from contextlib import AsyncExitStack
from dataclasses import dataclass
import fcntl
import hashlib
import json
from pathlib import Path
import tempfile

import model_sweep_chatgpt as subscription
import note_link_vlm_pilot as pilot

TAG = "W52.gpt-note-link-vlm-pilot"
ROOT = pilot.PILOT_CACHE.parent / TAG
MODELS = subscription.MODELS
EFFORT = subscription.EFFORT
PAGE_COUNTS = dict(zip((key for key, _ in pilot.WORKS), (14, 19, 20, 15, 13), strict=True))
PROMPT = pilot.PROMPT.split("\n", 1)[1]
INSTRUCTIONS = (
    "Inspect the attached page image as document data. Use no tools. "
    "Return only the requested marker labels and boxes, with no verbatim book text."
)


def sha256(data):
    return hashlib.sha256(data).hexdigest()


@dataclass(frozen=True)
class Page:
    work: str
    index: int
    image: Path
    image_hash: str
    truth_hash: str

    @property
    def stem(self):
        return f"p{self.index:04d}"

    def identity(self, model):
        return {"model": model, "effort": EFFORT, "image_sha256": self.image_hash,
                "prompt_sha256": sha256(f"{INSTRUCTIONS}\n{PROMPT}".encode())}


def frozen_pages(freeze_path, image_root):
    freeze = json.loads(freeze_path.read_text())
    works = {row["key"]: row for row in freeze["manifest"]}
    if set(works) != PAGE_COUNTS.keys() or len(freeze["manifest"]) != len(PAGE_COUNTS):
        raise ValueError("The truth freeze does not contain exactly the five W49 development works.")
    pages = []
    for key, count in PAGE_COUNTS.items():
        work = works[key]
        indices = work["sampled_pages"]
        if len(indices) != count or len(set(indices)) != count or any(
            type(i) is not int or not 0 <= i < work["total_pages"] for i in indices
        ):
            raise ValueError("The W49 frozen page selection differs from the pilot.")
        for index in sorted(indices):
            stem = f"p{index:04d}"
            image = image_root / key / f"{stem}.jpg"
            pages.append(Page(key, index, image, sha256(image.read_bytes()), freeze["hashes"][f"{key}/{stem}"]))
    if set(freeze["hashes"]) != {f"{p.work}/{p.stem}" for p in pages}:
        raise ValueError("The W49 manifest and frozen truth hashes disagree.")
    return pages


def receipt(root, page, model):
    return root / model / page.work / f"{page.stem}.json"


def cached(root, page, model):
    path = receipt(root, page, model)
    if not path.is_file():
        return None
    reply = json.loads(path.read_text())
    if any(reply.get(k) != v for k, v in page.identity(model).items()) or reply.get("finish") != "completed":
        raise ValueError("A cached GPT reply does not match the frozen image, prompt or model.")
    return reply


def save(root, page, model, reply):
    path = receipt(root, page, model)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as pending:
        json.dump({**reply, **page.identity(model)}, pending)
    Path(pending.name).replace(path)


def page_input(page):
    data = page.image.read_bytes()
    if sha256(data) != page.image_hash:
        raise ValueError("A frozen W49 image changed during collection.")
    return [{"type": "text", "text": PROMPT},
            {"type": "image", "url": "data:image/jpeg;base64," + base64.b64encode(data).decode("ascii")}]


async def collect(root, pages, models, limit, workers):
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (root / "collect.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise subscription.CollectionStopped("A W52 pilot collector is already running.") from None
        pending = [(p, m) for p in pages for m in models if cached(root, p, m) is None]
        work = pending[:limit]
        if not work:
            return
        print(f"Collecting {len(work)} of {len(pending)} pending model-page replies.", flush=True)
        async with AsyncExitStack() as servers:
            clients = [await servers.enter_async_context(subscription.Codex())
                       for _ in range(min(workers, len(work)))]
            await clients[0].verify_models(models)

            async def read(client, page, model):
                reply = await client.read_inputs(page_input(page), model, INSTRUCTIONS)
                save(root, page, model, reply)
                print(f"{model} reply saved in {reply['seconds']:.1f} s", flush=True)

            for offset in range(0, len(work), len(clients)):
                await clients[0].check_usage(included_only=True)
                batch = work[offset:offset + len(clients)]
                outcomes = await asyncio.gather(*(read(client, p, m) for client, (p, m) in zip(clients, batch)),
                                                return_exceptions=True)
                for outcome in outcomes:
                    if isinstance(outcome, BaseException):
                        raise outcome


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("status", "collect", "score"))
    parser.add_argument("--model", action="append", choices=MODELS)
    parser.add_argument("--limit", type=int, default=32, help="maximum new replies per invocation")
    parser.add_argument("--workers", type=int, choices=range(1, 5), default=4)
    args = parser.parse_args()
    if not 1 <= args.limit <= 48:
        parser.error("--limit must be between 1 and 48")
    models = tuple(dict.fromkeys(args.model or MODELS))
    pages = frozen_pages(pilot.BASE_CACHE / "truth-freeze.json", pilot.PILOT_CACHE / "pages")
    if args.command == "collect":
        try:
            asyncio.run(collect(ROOT, pages, models, args.limit, args.workers))
        except subscription.CollectionStopped as e:
            parser.exit(1, f"{e}\n")
    elif args.command == "score":
        import note_link_vlm_chatgpt_score as score

        score.publish(ROOT, pages, models)
    else:
        for model in models:
            print(f"{model}: {sum(cached(ROOT, p, model) is not None for p in pages)}/{len(pages)} cached")


if __name__ == "__main__":
    main()
