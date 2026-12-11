"""Worker for a single rolling OCR pack on a private Colab runtime."""

from concurrent.futures import ThreadPoolExecutor, as_completed
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import threading
import time
import traceback
import urllib.request
from zipfile import BadZipFile, ZipFile

RUNTIME_ROOT = Path("/content")
VLLM = "vllm==0.31.0"
SHA256 = re.compile(r"[0-9a-f]{64}")


# Serving profiles for a card under 40 GB, fastest first. The pilot's bf16 weights left the L4 room for only 8
# sequences in eager mode, about 360 pages an hour, where the same model read 3,899 an hour batched on a larger
# card (W49.colab-corpus-convert-approach-review, lever 1). fp8 weights free about 9 GB for the batch and CUDA
# graphs. If that profile will not start, the measured bf16 settings (58,088 cache tokens) are the fallback.
SMALL_CARD_PROFILES = (
    ("fp8-weights-32", ["--quantization", "fp8", "--max-num-seqs", "32", "--gpu-memory-utilization", "0.92"]),
    ("bf16-eager-8", ["--max-num-seqs", "8", "--gpu-memory-utilization", "0.95", "--enforce-eager"]),
)
SERVING = {}
KV_TOKENS = re.compile(r"GPU KV cache size: ([0-9,]+) tokens")


def _serve(args, url, log_path, offset):
    with log_path.open("ab") as log:
        # Its own process group, so a failed start can stop the engine core child as well as the API server.
        server = subprocess.Popen(args, stdout=log, stderr=log, start_new_session=True)
    deadline = time.monotonic() + 900  # CUDA graph capture adds a few minutes to the start.
    while server.poll() is None and time.monotonic() < deadline:
        try:
            with urllib.request.urlopen(url + "/health", timeout=10) as reply:
                if reply.status == 200:
                    text = log_path.read_bytes()[offset:].decode(errors="replace")
                    found = KV_TOKENS.findall(text)
                    return int(found[-1].replace(",", "")) if found else None
        except OSError:
            time.sleep(5)
    for signum in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(server.pid, signum)
        except ProcessLookupError:
            break
        try:
            server.wait(timeout=60)
            break
        except subprocess.TimeoutExpired:
            continue
    return False


def start_server(model: str, *, layout: bool = False, text_only: bool = False, profile: str | None = None) -> str:
    """Start the same local vLLM interface used by the institutional compute kit, once per runtime."""
    url = "http://127.0.0.1:8000"
    if SERVING:
        if SERVING["model"] != model:
            raise RuntimeError("A different model already serves this runtime")
        return url
    os.environ.update(HF_HOME="/content/hf", XDG_CACHE_HOME="/content/cache",
                      VLLM_WORKER_MULTIPROC_METHOD="spawn")
    install = [sys.executable, "-m", "pip", "install", "-q", VLLM, "pillow"]
    if layout:
        from institutional import news_layout
        install.extend([f"newspaper-ocr=={news_layout.NPO_VERSION}", "doclayout-yolo"])
    args = [
        sys.executable, "-m", "vllm.entrypoints.openai.api_server",
        "--model", model, "--host", "127.0.0.1", "--port", "8000", "--max-model-len", "16384",
        "--limit-mm-per-prompt", '{"image":0}' if text_only else '{"image":1}',
    ]
    if layout:
        profiles = (("layout-24", ["--max-num-seqs", "24", "--gpu-memory-utilization", "0.80",
                                   "--speculative-config", '{"method":"mtp","num_speculative_tokens":1}']),)
    else:
        # An fp8 KV cache, as the institutional kit's Qwen presets that the bench scored use (models.sh).
        args.extend(["--kv-cache-dtype", "fp8"])
        memory = subprocess.check_output(["nvidia-smi", "--query-gpu=memory.total", "--format=csv,noheader,nounits"],
                                         text=True).split()[0]
        if int(memory) < 40000:
            profiles = SMALL_CARD_PROFILES
        else:
            profiles = (("bf16-24", ["--max-num-seqs", "24", "--gpu-memory-utilization", "0.92"]),)
    if profile is not None:
        # The full run uses only the profile its probe measured; a slower fallback would void the projection.
        profiles = tuple(option for option in profiles if option[0] == profile)
        if not profiles:
            raise RuntimeError("The measured serving profile is not available on this card")
    log_path = RUNTIME_ROOT / "w49-engine.log"
    with log_path.open("ab") as log:
        subprocess.run(install, stdout=log, stderr=log, check=True, timeout=600)
    for name, extra in profiles:
        offset = log_path.stat().st_size
        tokens = _serve([*args, *extra], url, log_path, offset)
        if tokens is not False:
            SERVING.update(model=model, profile=name, seqs=int(extra[extra.index("--max-num-seqs") + 1]),
                           kvTokens=tokens)
            print("W49_SERVING " + json.dumps(SERVING, sort_keys=True), flush=True)
            return url
        NOTES.append(f"W49_SERVING_FAILED {name}")
        # The engine core is a child process; let it give the card back before the next profile loads.
        for _ in range(24):
            used = subprocess.check_output(["nvidia-smi", "--query-gpu=memory.used", "--format=csv,noheader,nounits"],
                                           text=True).split()[0]
            if int(used) < 1024:
                break
            time.sleep(5)
        else:
            raise RuntimeError("The card was not released after a failed engine start")
    # The Mac keeps this tail in its private state, so a failed start can be diagnosed without a rerun.
    tail = log_path.read_text(errors="replace").splitlines()[-40:]
    NOTES.append("\n".join(tail))
    raise RuntimeError("Local OCR engine startup failed")


# Reader messages for the Mac. A worker thread's prints may reach no cell, so the next poll prints them.
NOTES = []


class Job:
    """One job on a kernel thread, so each Mac exec is a short poll.

    A long `colab exec` waits for the kernel's idle message with no limit, and a websocket that goes quiet during
    a silent stretch can leave it waiting after the work is done: on 2026-12-10 the probe's 92 pages were all read
    in four minutes and the exec never returned. Each poll is a fresh CLI connection.
    """

    def __init__(self):
        self.thread, self.error, self.token = None, None, None

    def start(self, call, token=None):
        # The Mac retries a start whose reply it lost; the same token means that job is already under way.
        if token is not None and token == self.token:
            return
        if self.thread is not None and self.thread.is_alive():
            raise RuntimeError("A remote job is already running")
        self.error, self.token = None, token

        def run():
            try:
                call()
            except BaseException as error:  # Reported by the next poll.
                self.error = error

        self.thread = threading.Thread(target=run, daemon=True)
        self.thread.start()

    def wait(self, seconds):
        self.thread.join(seconds)
        while NOTES:
            print(NOTES.pop(0), flush=True)
        if self.thread.is_alive():
            print("W49_JOB_RUNNING", flush=True)
        elif self.error is not None:
            print("".join(traceback.format_exception(self.error))[-2000:], flush=True)
            print(f"W49_JOB_FAILED {type(self.error).__name__}", flush=True)
        else:
            print("W49_JOB_DONE", flush=True)
        print("W49_REMOTE_OK", flush=True)


JOB = Job()


def failure(sha: str, reason: str) -> dict:
    """A failed page carries only its hash and a short status, never page text."""
    reason = re.sub(r"[^a-z-]", "", reason.lower())[:24] or "unknown"
    return {"sha256": sha, "failed": reason}


ERROR_STREAK = 3


class Reader:
    def __init__(self, route: str, model: str, profile: str | None = None):
        self.route, self.model = route, model
        layout = route == "broadsheet"
        sys.path.insert(0, str(Path(__file__).resolve().parent / "institutional"))
        if layout:
            from institutional import news_layout
            url = start_server(model, layout=True)
            self.reader = news_layout.LayoutReader(news_layout.build_pipeline(url, model))
        else:
            from institutional.cluster_ocr import BULK_MAX_TOKENS, Server
            url = start_server(model, profile=profile)
            self.reader = Server(url, model, BULK_MAX_TOKENS, thinking_off=True, guard=True)

    def _read(self, bundle, sha: str) -> dict | None:
        if not SHA256.fullmatch(sha):
            raise ValueError("Invalid input SHA")
        image = bundle.read(sha + ".jpg")
        if hashlib.sha256(image).hexdigest() != sha:
            raise ValueError("Uploaded JPEG failed SHA-256 verification")
        reply, meta = self.reader.read(image, timeout=300)
        if meta.get("error"):
            # Readers' error strings are exception reprs and HTTP replies, not page text. The Mac keeps them privately.
            detail = " ".join(str(meta["error"]).split())[:300]
            NOTES.append(f"W49_PAGE_FAILED {meta['status']}: {detail}")
            if meta["status"] == "error" and "stream ran past" in detail:
                # The reader raises this only between streamed lines, so the server was still answering: a slow
                # page, not a dead server. Kept out of the streak below, which stopped two runs on 2026-12-11.
                return failure(sha, "timeout")
        if meta["status"] != "ok" or not reply or not reply.get("parsed"):
            return failure(sha, str(meta["status"]) if meta["status"] != "ok" else "unparsed")
        for status in ("error", "timeout", "repetition"):
            if meta.get("region_status", {}).get(status):
                return failure(sha, "region-" + status)
        text = reply["parsed"].get("text")
        if not isinstance(text, str) or not text.strip():
            return failure(sha, "blank")
        return {"sha256": sha, "text": text, "model": self.model,
                "route": self.route, "cluster": "Google Colab"}

    def process(self, keys: list[str], filename: str) -> None:
        if not re.fullmatch(r"w49-results-[0-9]+\.jsonl", filename):
            raise ValueError("Unexpected checkpoint filename")
        with ZipFile(RUNTIME_ROOT / "w49-images.zip") as bundle, (
            RUNTIME_ROOT / filename
        ).open("xb") as results:
            # Half again the server's sequences keeps its batch full while replies are parsed and written.
            executor = ThreadPoolExecutor(max_workers=max(12, SERVING.get("seqs", 8) * 3 // 2))
            try:
                jobs = {executor.submit(self._read, bundle, sha): sha for sha in keys}
                held = []  # 'error' means no answer. A run of them is a dead server, not a set of bad pages.
                for job in as_completed(jobs):
                    try:
                        row = job.result()
                    except (ValueError, KeyError, BadZipFile):
                        raise  # Hash or upload integrity: the pack itself is wrong, so stop the batch.
                    except Exception as error:
                        # A bad page must not end the runtime's batch. The Mac decides whether to retry or escalate.
                        NOTES.append(f"W49_PAGE_FAILED exception: {type(error).__name__}")
                        row = failure(jobs[job], "exception")
                    if row.get("failed") in {"error", "exception"}:
                        held.append(row)
                        if len(held) >= ERROR_STREAK:
                            raise RuntimeError("The OCR server stopped answering")
                        continue
                    for line in (*held, row):
                        results.write(json.dumps(line, ensure_ascii=False).encode() + b"\n")
                    held = []
                    results.flush()
                    os.fsync(results.fileno())
                for line in held:
                    results.write(json.dumps(line, ensure_ascii=False).encode() + b"\n")
                results.flush()
                os.fsync(results.fileno())
            finally:
                executor.shutdown(wait=True, cancel_futures=True)
