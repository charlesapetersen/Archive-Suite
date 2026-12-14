#!/usr/bin/env python3
"""Collect the frozen Sol OCR inputs with GPT-6 Luna under included Codex usage."""
from __future__ import annotations

import argparse
import asyncio
from contextlib import AsyncExitStack
import fcntl
import json
from pathlib import Path
import secrets
import tempfile
import time

import model_sweep_chatgpt as subscription
from ocr_subscription_compare import Page, comparator_replies
import ocr_subscription_gpt as sol


MODEL = "gpt-6-luna"
ROOT = sol.gateway.G.REHEARSAL / "W46.gpt-6-luna-subscription-ocr"


def pages():
    result = []
    for set_name in sol.SETS:
        prompt, jobs = sol.inputs(set_name, full_public=True)
        result.extend(Page(set_name, prompt, job, ROOT if source == sol.FULL else source)
                      for job, source in jobs)
    if len({receipt(page) for page in result}) != len(result):
        raise ValueError("Two frozen pages have the same image and prompt.")
    return result


def receipt(page):
    identity = page.identity(MODEL)
    return ROOT / MODEL / sol.EFFORT / identity["sha256"] / (identity["promptSha256"] + ".json")


def cached(page):
    path = receipt(page)
    return sol.saved_reply(path, page.identity(MODEL)) if path.is_file() else None


def save(page, reply, seconds):
    path = receipt(page)
    path.parent.mkdir(parents=True, mode=0o700, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as pending:
        json.dump({**page.identity(MODEL), "raw": reply["text"], "seconds": seconds, "usage": reply["usage"]}, pending)
    Path(pending.name).replace(path)


async def read(client, image, request, timeout=sol.PAGE_TIMEOUT_SECONDS):
    with tempfile.TemporaryDirectory(prefix="archive-ocr-page-") as folder:
        path = Path(folder) / "page.jpg"
        path.write_bytes(image)
        inputs = [{"type": "text", "text": request}, {"type": "localImage", "path": str(path)}]
        return await asyncio.wait_for(client.read_inputs(inputs, MODEL, None), timeout)


async def probe(client):
    from io import BytesIO

    from PIL import Image, ImageDraw, ImageFont

    code = secrets.token_hex(4).upper()
    image = Image.new("RGB", (480, 100), "white")
    ImageDraw.Draw(image).text((15, 20), code, fill="black", font=ImageFont.load_default(size=50))
    jpeg = BytesIO()
    image.save(jpeg, "JPEG")
    await client.check_usage(included_only=True)
    reply = await read(client, jpeg.getvalue(), "Read the code in the attached image. Return only the code.")
    if reply["text"].strip().upper() != code:
        raise subscription.CollectionStopped("The synthetic image transcription did not match.")
    print("Verified exact gpt-6-luna, low effort, and live JPEG transcription.", flush=True)


def status(frozen):
    for set_name in sol.SETS:
        selected = [page for page in frozen if page.set_name == set_name]
        replies = [reply for page in selected if (reply := cached(page)) is not None]
        usable = sum(sol.gateway.G.parsed(reply) is not None for reply in replies)
        print(f"{set_name}: {len(replies)}/{len(selected)} cached, {usable} usable", flush=True)


async def collect(frozen, limit, batches, workers, max_seconds):
    deadline = time.monotonic() + max_seconds if max_seconds is not None else float("inf")
    ROOT.mkdir(parents=True, mode=0o700, exist_ok=True)
    with (ROOT / "collect.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise subscription.CollectionStopped("Luna collection is already running.") from None
        work = [page for page in frozen if cached(page) is None][:limit * batches]
        if not work:
            return
        async with AsyncExitStack() as servers:
            monitor = await servers.enter_async_context(subscription.Codex())
            await monitor.verify_models((MODEL,))
            await probe(monitor)
            clients = [await servers.enter_async_context(subscription.Codex())
                       for _ in range(min(workers, len(work)))]
            queue = iter(enumerate(work))
            gate = asyncio.Lock()
            stopped = False
            completed = 0
            logged = 0
            started = time.monotonic()

            def checkpoint():
                nonlocal started, logged
                now = time.monotonic()
                with (ROOT / "collection.log").open("a") as log:
                    print(f"Batch wall seconds {now - started:.3f}", file=log)
                status(frozen)
                started, logged = now, completed

            async def worker(client):
                nonlocal stopped, completed
                try:
                    while not stopped:
                        async with gate:
                            if stopped or time.monotonic() >= deadline:
                                return
                            entry = next(queue, None)
                            if entry is None:
                                return
                            index, page = entry
                            if index % len(clients) == 0:
                                await monitor.check_usage(included_only=True)
                            if stopped or time.monotonic() >= deadline:
                                return

                        image = page.image()
                        call_started = time.monotonic()
                        timeout = min(sol.PAGE_TIMEOUT_SECONDS, max(0.0, deadline - call_started))
                        reply = await read(client, image, page.request, timeout)
                        save(page, reply, round(time.monotonic() - call_started, 3))
                        completed += 1
                        if completed % limit == 0:
                            checkpoint()
                except BaseException:
                    stopped = True
                    raise

            try:
                outcomes = await asyncio.gather(*(worker(client) for client in clients), return_exceptions=True)
                for outcome in outcomes:
                    if isinstance(outcome, BaseException):
                        if "subscription limit" in str(outcome):
                            await monitor.check_usage(included_only=True)
                        if isinstance(outcome, TimeoutError) and time.monotonic() >= deadline:
                            continue
                        raise outcome
            finally:
                if logged < completed or stopped:
                    checkpoint()
            if time.monotonic() >= deadline:
                print("Collection time limit reached. Unfinished pages remain pending.", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("prepare", "probe", "status", "collect"))
    parser.add_argument("--limit", type=int, choices=range(1, 49), default=24, help="replies per checkpoint")
    parser.add_argument("--batches", type=int, default=1, help="maximum checkpoint-sized groups of new requests")
    parser.add_argument("--workers", type=int, choices=range(1, 7), default=4)
    parser.add_argument("--max-seconds", type=int, help="stop after this much collection wall time")
    args = parser.parse_args()
    if args.batches < 1 or (args.max_seconds is not None and args.max_seconds < 1):
        parser.error("--batches and --max-seconds must be positive")

    async def run_probe():
        async with subscription.Codex() as client:
            await client.verify_models((MODEL,))
            await probe(client)

    if args.action == "probe":
        asyncio.run(run_probe())
        return
    frozen = pages()
    if args.action == "prepare":
        sol.gateway.prepare(ROOT)
        for page in frozen:
            comparator_replies(page, sol.ROOT)
        print("Verified 96 owner and 895 public JPEGs and matching Sol/Gemini receipts.")
    elif args.action == "collect":
        try:
            asyncio.run(collect(frozen, args.limit, args.batches, args.workers, args.max_seconds))
        except KeyboardInterrupt:
            parser.exit(130, "Collection interrupted. Saved replies remain available.\n")
        except (subscription.CollectionStopped, TimeoutError) as error:
            parser.exit(1, f"{error or 'OCR request timed out; the page remains pending.'}\n")
    else:
        status(frozen)


if __name__ == "__main__":
    main()
