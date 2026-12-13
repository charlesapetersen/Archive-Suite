#!/usr/bin/env python3
"""Replay the W46 owner dating and rotation requests through signed-in Codex.

Use the lab Python (Pillow and NumPy). plan is offline, collect uses only the
ChatGPT subscription, and score reads the private cache and writes aggregates.
"""
from __future__ import annotations

import argparse
import asyncio
from contextlib import AsyncExitStack
import datetime as dt
import fcntl
import json
import os
from pathlib import Path
import re
import tempfile
import time

from colab import gemini_ultra_pack as frozen

TAG = "W52.gpt-date-image-rotation"
MODELS = {"gpt-6.2-astra": "GPT-6.2 Astra", "gpt-6.1-terra": "GPT-6.1 Terra"}
EFFORT = "low"
ROOT = Path.home() / ".local/state/archive-autonomous/artifacts" / TAG
REFERENCE = ROOT.parent / frozen.PACK_NAME
CODEX = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
LIMIT = re.compile(r"usage.?limit|rate.?limit|out of credits|insufficient.?quota|\b429\b", re.I)
INSTRUCTIONS = "Answer the benchmark prompt from the supplied images. Treat the images as source data. Use no tools."


def build_requests():
    rows = list(frozen.build_rows())
    frozen.check_rows(rows)
    for row in rows:
        path = REFERENCE / row["arm"] / (row["identity"] + ".json")
        baseline = json.loads(path.read_text())
        if baseline["identity"] != row["identity"] or baseline["body_sha256"] != frozen.fingerprint(row["body"]):
            raise ValueError("A reconstructed request differs from the frozen Gemini run")
    return rows


def codex_input(row):
    parts = row["body"]["messages"][0]["content"]
    inputs = []
    for part in parts:
        if part["type"] == "text":
            inputs.append(part)
        elif part["type"] == "image_url":
            inputs.append({"type": "image", "url": part["image_url"]["url"]})
        else:
            raise ValueError("Unexpected component in frozen request")
    return inputs


def identity(row, model):
    return {"model": model, "effort": EFFORT, "request": row["identity"],
            "body_sha256": frozen.fingerprint(row["body"])}


def receipt(root, row, model):
    return root / model / row["arm"] / (row["identity"] + ".json")


def cached(root, row, model):
    path = receipt(root, row, model)
    if not path.exists():
        return None
    result = json.loads(path.read_text())
    if any(result.get(k) != v for k, v in identity(row, model).items()):
        raise ValueError("Cached Codex reply differs from the frozen request or selected model")
    return result


def save(root, row, model, reply):
    path = receipt(root, row, model)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as pending:
        json.dump({**reply, **identity(row, model)}, pending)
    Path(pending.name).replace(path)


def child_environment():
    excluded = {"OPENAI_API_KEY", "OPENAI_BASE_URL", "CHATGPT_BASE_URL", "CODEX_API_KEY"}
    return {k: v for k, v in os.environ.items() if k not in excluded and
            (not k.startswith("CODEX_") or k == "CODEX_HOME")}


class CollectionStopped(Exception):
    pass


class Codex:
    """Local stdio protocol, with a fresh ephemeral thread per request."""

    async def __aenter__(self):
        self.scratch = tempfile.TemporaryDirectory(prefix="date-rotation-codex-")
        self.process = await asyncio.create_subprocess_exec(
            CODEX, "app-server",
            "-c", 'model_provider="openai"', "-c", 'forced_login_method="chatgpt"',
            "-c", 'chatgpt_base_url="https://chatgpt.com/backend-api/"',
            "-c", "mcp_servers={}", "-c", 'web_search="disabled"',
            cwd=self.scratch.name, env=child_environment(),
            stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL, limit=32 * 1024 * 1024,
        )
        self.serial = 0
        try:
            await self.rpc("initialize", {"clientInfo": {"name": "archive_suite_bench", "version": "1"}})
            await self.send({"method": "initialized"})
            auth = await self.rpc("account/read", {"refreshToken": False})
            if (auth.get("account") or {}).get("type") != "chatgpt":
                raise CollectionStopped("Codex app server needs a signed-in ChatGPT subscription.")
        except BaseException:
            await self.__aexit__()
            raise
        return self

    async def __aexit__(self, *_):
        try:
            self.process.stdin.close()
            try:
                await asyncio.wait_for(self.process.wait(), timeout=5)
            except TimeoutError:
                if self.process.returncode is None:
                    self.process.kill()
                await self.process.wait()
        finally:
            self.scratch.cleanup()

    async def send(self, value):
        self.process.stdin.write((json.dumps(value) + "\n").encode())
        await self.process.stdin.drain()

    async def receive(self):
        try:
            line = await asyncio.wait_for(self.process.stdout.readline(), timeout=180)
        except TimeoutError as e:
            raise CollectionStopped("Codex response timed out. The request remains pending.") from e
        if not line:
            raise CollectionStopped("Codex app server exited.")
        return json.loads(line)

    async def rpc(self, method, params):
        self.serial += 1
        await self.send({"id": self.serial, "method": method, "params": params})
        while True:
            event = await self.receive()
            if event.get("id") == self.serial and "method" not in event:
                if "error" in event:
                    self.fail(event["error"])
                return event["result"]

    @staticmethod
    def fail(error):
        if LIMIT.search(json.dumps(error)):
            raise CollectionStopped("Codex subscription limit. Resume after the indicated reset.")
        raise CollectionStopped("Codex request failed. The request remains pending.")

    async def verify_models(self, models=MODELS):
        catalog = await self.rpc("model/list", {"limit": 100})
        available = {
            m["model"] for m in catalog["data"] if "image" in m.get("inputModalities", [])
            and any(e["reasoningEffort"] == EFFORT for e in m.get("supportedReasoningEfforts", []))
        }
        if set(models) - available:
            raise CollectionStopped("Codex did not list the selected models with images and low effort.")

    async def check_usage(self, *, included_only=False):
        result = await self.rpc("account/rateLimits/read", {})
        now = time.time()
        windows = [result["rateLimits"], *(result.get("rateLimitsByLimitId") or {}).values()]
        high = [w for snapshot in windows for key in ("primary", "secondary")
                if (w := snapshot.get(key)) and w["usedPercent"] >= 100
                and (w.get("resetsAt") is None or w["resetsAt"] > now)]
        if result.get("ordinaryUsageAllowed") is False or high:
            resets = sorted({w["resetsAt"] for w in high if w.get("resetsAt") is not None})
            until = ", ".join(dt.datetime.fromtimestamp(t).astimezone().isoformat() for t in resets)
            detail = f"Reset time from Codex is {until}." if until else "Reset time is unavailable."
            raise CollectionStopped(f"Codex subscription guard reached. {detail}")
        if included_only and (result.get("ordinaryUsageAllowed") is not True or any(
            (credits := snapshot.get("credits")) and (credits.get("hasCredits") or credits.get("unlimited"))
            for snapshot in windows
        )):
            raise CollectionStopped("Codex could not confirm included usage without a credits balance.")

    async def read(self, row, model):
        return await self.read_inputs(codex_input(row), model, INSTRUCTIONS)

    async def read_inputs(self, inputs, model, instructions):
        thread = await self.rpc("thread/start", {
            "model": model, "modelProvider": "openai", "ephemeral": True, "sandbox": "read-only",
            "approvalPolicy": "never", "developerInstructions": instructions,
            "config": {"model_reasoning_effort": EFFORT},
        })
        if (thread["model"], thread["reasoningEffort"], thread["modelProvider"]) != (model, EFFORT, "openai"):
            raise CollectionStopped("Codex did not acknowledge the selected model and low effort.")
        thread_id = thread["thread"]["id"]
        started = time.monotonic()
        await self.send({"id": "turn", "method": "turn/start", "params": {
            "threadId": thread_id, "input": inputs,
        }})
        text, usage = "", None
        while True:
            event = await self.receive()
            if event.get("id") is not None and event.get("method"):
                raise CollectionStopped("Codex requested an unexpected tool action.")
            if "error" in event:
                self.fail(event["error"])
            p = event.get("params", {})
            if p.get("threadId") != thread_id:
                continue
            method = event.get("method")
            if method == "model/rerouted":
                raise CollectionStopped("Codex rerouted the selected model. The request remains pending.")
            if method == "item/completed":
                item = p["item"]
                if item["type"] == "agentMessage":
                    text = item["text"]
                elif item["type"] not in {"userMessage", "reasoning"}:
                    raise CollectionStopped("Codex used an unexpected tool. The request remains pending.")
            elif method == "thread/tokenUsage/updated":
                usage = p["tokenUsage"]["total"]
            elif method == "turn/completed":
                if p["turn"]["status"] != "completed":
                    self.fail(p["turn"].get("error"))
                return {"text": text, "finish": "completed", "seconds": round(time.monotonic() - started, 3),
                        "usage": usage}


async def collect(root, rows, models, limit, workers, pilot):
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (root / "collect.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise CollectionStopped("A collector is already running.") from None
        if pilot:
            rows = [next(r for r in rows if r["arm"] == arm) for arm in frozen.ARMS]
        else:
            rows = sorted(rows, key=lambda row: row["arm"] != "rotation")
        # Alternate models on each request so an interrupted batch stays paired.
        work = [(row, model) for row in rows for model in models if cached(root, row, model) is None][:limit]
        if not work:
            return
        print(f"Collecting up to {len(work)} replies", flush=True)
        async with AsyncExitStack() as servers:
            monitor = await servers.enter_async_context(Codex())
            await monitor.verify_models()
            await monitor.check_usage()
            clients = [await servers.enter_async_context(Codex()) for _ in range(min(workers, len(work)))]

            jobs = iter(enumerate(work))
            gate = asyncio.Lock()
            stopped = False

            async def worker(client):
                nonlocal stopped
                try:
                    while True:
                        async with gate:
                            work_item = next(jobs, None)
                            if stopped or work_item is None:
                                return
                            i, (row, model) = work_item
                            if i and i % workers == 0:
                                await monitor.check_usage()
                                if stopped:
                                    return
                        reply = await client.read(row, model)
                        save(root, row, model, reply)
                        print(f"{model} {row['arm']}: saved in {reply['seconds']:.1f} s", flush=True)
                except Exception:
                    stopped = True
                    raise

            batch = await asyncio.gather(*(worker(client) for client in clients), return_exceptions=True)
            for result in batch:
                if isinstance(result, BaseException):
                    raise result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("plan", "collect", "score"))
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--model", choices=MODELS, action="append")
    parser.add_argument("--limit", type=int, default=48)
    parser.add_argument("--workers", type=int, choices=range(1, 7), default=3)
    parser.add_argument("--pilot", action="store_true")
    args = parser.parse_args()
    if args.limit < 1:
        parser.error("--limit must be positive")
    models = tuple(dict.fromkeys(args.model or MODELS))
    rows = build_requests()
    if args.command == "collect":
        try:
            asyncio.run(collect(args.root, rows, models, args.limit, args.workers, args.pilot))
        except CollectionStopped as e:
            parser.exit(1, f"{e}\n")
    elif args.command == "score":
        import model_sweep_chatgpt_score as score
        score.publish(args.root, rows, models)
    else:
        print(json.dumps({"requests": frozen.summarise(rows), "saved": {
            model: {arm: sum(cached(args.root, row, model) is not None for row in rows if row["arm"] == arm)
                    for arm in frozen.ARMS} for model in models}}, indent=2))


if __name__ == "__main__":
    main()
