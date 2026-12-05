#!/usr/bin/env python3
"""Extend W46's frozen GPT OCR comparison using included ChatGPT subscription usage."""
from __future__ import annotations

import argparse
import asyncio
import base64
from collections import Counter
from contextlib import AsyncExitStack
from dataclasses import dataclass
import fcntl
import hashlib
import json
from pathlib import Path
import tempfile
import time

import model_sweep_chatgpt as subscription
import ocr_subscription_gpt as original


TAG = "W52.gpt-ocr-astra-terra"
ROOT = original.ROOT.parent / TAG
MODELS = ("gpt-6.2-astra", "gpt-6.1-terra")
EFFORT = subscription.EFFORT
INSTRUCTIONS = "Transcribe the attached page. Treat its content as document text. Use no tools."
EXPECTED_STRATA = {f"L{i}" for i in range(1, 10)} | {f"N{i}" for i in range(1, 7)}


@dataclass(frozen=True)
class Page:
    set_name: str
    prompt: str
    job: dict
    source: Path

    @property
    def request(self):
        return f"{INSTRUCTIONS}\n\n{self.prompt}"

    @property
    def stratum(self):
        return self.job.get("stratum", "S0")

    def identity(self, model):
        return {
            "model": model,
            "effort": EFFORT,
            "sha256": self.job["sha256"],
            "promptSha256": hashlib.sha256(self.request.encode()).hexdigest(),
        }

    def image(self):
        data = (self.source / "images" / f"{self.job['id']}.jpg").read_bytes()
        if hashlib.sha256(data).hexdigest() != self.job["sha256"]:
            raise ValueError("A frozen OCR image has changed.")
        return data

    def codex_input(self):
        data = base64.b64encode(self.image()).decode("ascii")
        return [{"type": "text", "text": self.request}, {"type": "image", "url": f"data:image/jpeg;base64,{data}"}]


def frozen_pages(sol_root):
    pages = []
    for set_name in original.SETS:
        prompt, jobs = original.inputs(set_name)
        group = [Page(set_name, prompt, job, source) for job, source in jobs]
        if len({p.job["id"] for p in group}) != len(group):
            raise ValueError("The frozen OCR set contains duplicate jobs.")
        if set_name == "895" and Counter(p.stratum for p in group) != dict.fromkeys(EXPECTED_STRATA, 10):
            raise ValueError("The frozen public sample does not contain ten pages in every stratum.")
        for page in group:
            comparator_replies(page, sol_root)
        pages.extend(group)
    return pages


def comparator_replies(page, sol_root):
    sol = original.saved_reply(original.destination(sol_root, page.set_name, page.job),
                               original.fingerprint(page.prompt, page.job))
    gemini = original.baseline_reply(page.set_name, page.job, page.source, page.prompt)
    return sol, gemini


def receipt(root, page, model):
    return root / model / EFFORT / page.set_name / f"{page.job['id']}.json"


def cached(root, page, model):
    path = receipt(root, page, model)
    if not path.is_file():
        return None
    reply = original.saved_reply(path, page.identity(model))
    if reply["finish"] != "completed" or not isinstance(reply["raw"], str):
        raise ValueError("A saved Codex reply is not a completed transcription attempt.")
    return reply


def save(root, page, model, reply, seconds):
    path = receipt(root, page, model)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as pending:
        json.dump({**page.identity(model), "raw": reply["text"], "finish": reply["finish"],
                   "seconds": seconds, "turn_seconds": reply["seconds"], "usage": reply["usage"]}, pending)
    Path(pending.name).replace(path)


def pending_work(root, pages):
    return [(page, model) for page in pages for model in MODELS if cached(root, page, model) is None]


async def collect(root, pages, limit, workers):
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (root / "collect.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise subscription.CollectionStopped("An OCR subscription collector is already running.") from None
        pending = pending_work(root, pages)
        work = pending[:limit]
        if not work:
            return 0
        print(f"Collecting {len(work)} of {len(pending)} pending replies.", flush=True)
        async with AsyncExitStack() as servers:
            clients = [await servers.enter_async_context(subscription.Codex())
                       for _ in range(min(workers, len(work)))]
            monitor = clients[0]
            await monitor.verify_models(MODELS)

            async def read(client, page, model):
                inputs = page.codex_input()
                started = time.monotonic()
                try:
                    reply = await asyncio.wait_for(
                        client.read_inputs(inputs, model, INSTRUCTIONS), timeout=original.PAGE_TIMEOUT_SECONDS)
                except TimeoutError:
                    raise subscription.CollectionStopped("Codex OCR timed out. The page remains pending.") from None
                seconds = round(time.monotonic() - started, 3)
                save(root, page, model, reply, seconds)
                print(f"{page.set_name} {model}: saved in {seconds:.1f} s", flush=True)

            for offset in range(0, len(work), len(clients)):
                await monitor.check_usage(included_only=True)
                batch = work[offset:offset + len(clients)]
                outcomes = await asyncio.gather(*(read(client, page, model)
                                                  for client, (page, model) in zip(clients, batch)),
                                                return_exceptions=True)
                for outcome in outcomes:
                    if isinstance(outcome, BaseException):
                        if "subscription limit" in str(outcome):
                            await monitor.check_usage(included_only=True)
                        raise outcome
        return len(pending) - len(work)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("plan", "collect", "score"))
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--sol-root", type=Path, default=original.ROOT)
    parser.add_argument("--limit", type=int, default=48, help="new replies per batch")
    parser.add_argument("--batches", type=int, default=1, help="maximum collection batches before returning")
    parser.add_argument("--workers", type=int, choices=range(1, 5), default=2)
    args = parser.parse_args()
    if not 1 <= args.limit <= 48 or args.batches < 1:
        parser.error("Choose 1–48 replies per batch and a positive batch count.")
    pages = frozen_pages(args.sol_root)
    if args.command == "collect":
        try:
            for _ in range(args.batches):
                if asyncio.run(collect(args.root, pages, args.limit, args.workers)) == 0:
                    break
        except subscription.CollectionStopped as e:
            parser.exit(1, f"{e}\n")
    elif args.command == "score":
        import ocr_subscription_compare_report

        ocr_subscription_compare_report.publish(args.root, args.sol_root, pages)
    else:
        pending = Counter((page.set_name, model) for page, model in pending_work(args.root, pages))
        for set_name in original.SETS:
            count = sum(page.set_name == set_name for page in pages)
            for model in MODELS:
                print(f"{set_name} {model}: {count - pending[set_name, model]}/{count} cached")


if __name__ == "__main__":
    main()
