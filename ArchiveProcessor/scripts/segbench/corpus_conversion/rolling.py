"""Phase 1 page packs, SHA-only OCR checkpoints and the Colab compute-unit breaker."""

from __future__ import annotations

from contextlib import contextmanager
from dataclasses import dataclass
import fcntl
import hashlib
import json
import math
import os
from pathlib import Path
import re
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from zipfile import ZIP_STORED, ZipFile

HERE = Path(__file__).resolve().parent
SHA256 = re.compile(r"[0-9a-f]{64}")
# Owner, 2026-12-10 (W49.colab-corpus-convert-cap2-ok): the Phase 1 cap is raised from 50 to 90 Colab units for
# the whole Unread + P10 set, model metadata included. Owner, 2026-12-11 (W49.colab-corpus-convert-cap3-ok): raised
# again to 110, with the ledger's full-reserve accounting kept.
CAP = 110.0
MAX_BYTES = 950_000_000
MAX_PAGES = 5000
ROUTE_BATCH_PAGES = {"routine": 2500, "hard": 1000, "broadsheet": 1000}
MAX_JPEG = 32_000_000
# A broadsheet page the layout reader cannot read moves to the hard route's whole-page reader. Routine and hard
# pages share one L4 model (owner, 2026-12-10: L4/T4 models only), so a page it cannot read is recorded as
# unreadable rather than escalated. Transient failures get a second try on the same route first.
ESCALATE = {"broadsheet": "hard"}
# `partial` is the layout reader's "some regions got no answer, a rerun reads the page again".
TRANSIENT_FAILURES = {"error", "exception", "partial", "region-error", "region-timeout", "timeout"}
TRANSIENT_ATTEMPTS = 2
FAILURE = re.compile(r"[a-z-]{1,24}")
FAILURE_FIELDS = {"sha256", "route", "model", "cluster", "failed"}
# The CLI sends each part as one base64 JSON body that must leave the Mac within its 30 s write limit, so a 16 MiB
# part needed about 0.73 MB/s and failed on a congested uplink ("The write operation timed out", 2026-12-11 16:49).
# 4 MiB needs about a quarter of that, for about 1 s more per part in CLI start-up.
CHUNK_BYTES = 4 * 1024 * 1024
# Seconds before each further try of a failed upload. On a congested uplink the failures came in runs of three or
# more (2026-12-11 16:49–17:11), and each runtime lost to one cost 0.4–0.7 units of setup; four minutes of waiting
# for one part costs far less.
UPLOAD_RETRY_WAITS = (5, 15, 30, 60, 120)
PROXY_TOKEN = re.compile(r"(token=)[^&\s'\"]+")
SECRET_RUN = re.compile(r"[A-Za-z0-9_.\-]{40,}")
DOWNLOAD_PAGES = 96
STOP_SECONDS = 90
ENTRY_ALLOWANCE = 256
MAX_TRANSCRIPT = 200_000
# Seconds between fresh assignment requests after Colab refuses one for lack of capacity (HTTP 503).
CAPACITY_WAITS = (60, 120, 240, 480, 600, 600)


class RollingError(RuntimeError):
    pass


class CapacityUnavailable(RollingError):
    """Colab refused the assignment for lack of capacity, so no runtime was created."""


@dataclass
class MeteredRuntime:
    session: str
    deadline: float
    variable_seconds: float = 0.0
    work_started: float | None = None

    def begin_work(self):
        self.work_started = time.monotonic()

    def end_work(self):
        if self.work_started is not None:
            self.variable_seconds += time.monotonic() - self.work_started
            self.work_started = None


@dataclass(frozen=True)
class Route:
    gpu: str
    model: str
    units_per_hour: float
    max_units_per_hour: float
    pages_per_hour: int

    def duration(self, pages: int) -> float:
        # Provisional, deliberately padded until the representative live pilot measures each route. A cold L4
        # spent over 1,100 s installing vLLM, fetching 18 GB of weights and starting (2026-12-09), so setup gets 1,800 s.
        return 1800 + 1.25 * 3600 * pages / self.pages_per_hour


# Unit rates are the Colab meter read on this account on 2026-12-09 (L4 2.73/h); the plan's 1.6 was an estimate.
# Each ceiling leaves about 10% for meter rounding. Owner, 2026-12-10: only models that run on an L4 or T4, and
# no Gemini, so the hard route reads with Qwen3.5-9B on an L4 (bench handwriting 91.1 against the 27B's 92.8)
# and metadata uses the open-weight L4 route. Handwritten pages are slower to read, so the hard rate is lower.
# Page rates are the 2026-12-10 probe's on the fp8 profile, rounded down (routine 3.28 s a page with upload, hard
# 6.21 s, metadata 4.01 s an item), so a full pack's deadline holds; duration() still pads them by 25%.
ROUTES = {
    "routine": Route("L4", "Qwen/Qwen3.5-9B", 2.73, 3.0, 1000),
    "hard": Route("L4", "Qwen/Qwen3.5-9B", 2.73, 3.0, 550),
    "broadsheet": Route("L4", "zai-org/GLM-OCR", 2.73, 3.0, 500),
}
RUNTIME_ROUTES = {
    **ROUTES,
    "metadata-l4": Route("L4", "Qwen/Qwen3.5-9B", 2.73, 3.0, 800),
    # One runtime that measures the serving settings (probe.py). Padded for the slow fallback profile.
    "probe-l4": Route("L4", "Qwen/Qwen3.5-9B", 2.73, 3.0, 400),
}


# Phase 1 reads its 16 broadsheet pages whole on the hard route rather than start a GLM-OCR layout runtime whose
# pilot failure was never diagnosed (W49.colab-corpus-convert-approach-review, lever 5; adequate is enough).
PHASE1_FOLD = {"broadsheet": "hard"}


def fold_routes(counts: dict) -> dict:
    folded = {}
    for route, count in counts.items():
        route = PHASE1_FOLD.get(route, route)
        folded[route] = folded.get(route, 0) + count
    return folded


def route_for(page: dict) -> str:
    if "route" in page:
        route = page["route"]
        if route not in ROUTES:
            raise RollingError("Unknown OCR route")
        return PHASE1_FOLD.get(route, route)
    kind = (page.get("kind") or "").lower()
    if kind in {"broadsheet", "newspaper", "newspapers"}:
        return PHASE1_FOLD.get("broadsheet", "broadsheet")
    if kind in {"handwritten", "unknown", ""} or (
        kind == "mixed" and float(page.get("confidence") or 0) < 0.80
    ):
        return "hard"
    return "routine"


def private_state(path: Path) -> Path:
    path = Path(path).resolve()
    if any((parent / ".git").exists() for parent in (path, *path.parents)):
        raise RollingError("OCR state must be outside Git worktrees")
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    if path.stat().st_uid != os.getuid() or path.stat().st_mode & 0o077:
        raise RollingError("OCR state directory must be private to the current user")
    return path


def private_file(path: Path):
    fd = os.open(path, os.O_RDWR | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    handle = os.fdopen(fd, "a+b")
    info = os.fstat(fd)
    if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1
            or info.st_uid != os.getuid() or info.st_mode & 0o077):
        handle.close()
        raise RollingError("OCR checkpoints must be private, regular files")
    return handle


@contextmanager
def locked(path: Path):
    with private_file(path) as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RollingError("Another conversion owns this state directory") from None
        yield


def append_row(handle, row: dict) -> None:
    handle.write(json.dumps(row, ensure_ascii=False, allow_nan=False).encode() + b"\n")
    handle.flush()
    os.fsync(handle.fileno())


def read_rows(handle):
    handle.seek(0)
    while True:
        offset = handle.tell()
        line = handle.readline()
        if not line:
            return
        if not line.endswith(b"\n"):
            handle.truncate(offset)
            handle.flush()
            os.fsync(handle.fileno())
            return
        try:
            row = json.loads(line)
        except (UnicodeError, ValueError):
            raise RollingError("OCR journal has an invalid committed row") from None
        if not isinstance(row, dict):
            raise RollingError("OCR journal has an invalid committed row")
        yield row


def verified_row(row: dict, route: str, transport) -> bool:
    text = row.get("text")
    return (
        set(row) == {"sha256", "text", "route", "model", "cluster"}
        and row.get("route") == route
        and row.get("model") == transport.model(route)
        and row.get("cluster") == transport.cluster
        and isinstance(text, str)
        and 0 < len(text.encode()) <= MAX_TRANSCRIPT
        and bool(text.strip())
    )


def exhausted(reasons) -> bool:
    return any(reason not in TRANSIENT_FAILURES for reason in reasons) or len(reasons) >= TRANSIENT_ATTEMPTS


def effective_route(route: str, failures: dict) -> str:
    """Follow the escalation ladder past each route that has already failed this page."""
    while route in ESCALATE and exhausted(failures.get(route, ())):
        route = ESCALATE[route]
    return route


def image_bytes(page: dict) -> bytes:
    image = page["image"]
    if callable(image):
        image = image()
    if not isinstance(image, bytes):
        with Path(image).open("rb") as handle:
            image = handle.read(MAX_JPEG + 1)
    if len(image) > MAX_JPEG or not image.startswith(b"\xff\xd8\xff"):
        raise RollingError("OCR input must be a bounded JPEG")
    if hashlib.sha256(image).hexdigest() != page["sha256"]:
        raise RollingError("Prepared JPEG changed after it was inventoried")
    return image


def packs(pages, archive: Path, *, max_pages: int, max_bytes: int):
    """Build and yield one bounded ZIP at a time. A pending image stays in memory only."""
    source = iter(pages)
    pending = next(source, None)
    while pending is not None:
        keys = []
        nbytes = 22  # ZIP end-of-directory record
        with ZipFile(archive, "w", compression=ZIP_STORED, allowZip64=False) as bundle:
            while pending is not None and len(keys) < max_pages:
                page, image = pending
                charge = len(image) + ENTRY_ALLOWANCE
                if charge + 22 > max_bytes:
                    raise RollingError("One JPEG exceeds the batch size limit")
                if nbytes + charge > max_bytes:
                    break
                sha = page["sha256"]
                bundle.writestr(sha + ".jpg", image)
                keys.append(sha)
                nbytes += charge
                pending = next(source, None)
        yield keys


@dataclass(frozen=True)
class Usage:
    balance: float
    rate: float
    assignments: int


def parse_usage(stdout: str) -> Usage:
    patterns = (
        r"^Current balance: ([0-9]+(?:\.[0-9]+)?) compute units$",
        r"^Usage rate: ([0-9]+(?:\.[0-9]+)?)/hr$",
        r"^Active assignments: ([0-9]+)$",
    )
    values = [re.findall(pattern, stdout, re.MULTILINE) for pattern in patterns]
    if any(len(matches) != 1 for matches in values):
        raise RollingError("Colab usage response is unavailable or unrecognized")
    balance, rate, count = (matches[0] for matches in values)
    usage = Usage(float(balance), float(rate), int(count))
    if not math.isfinite(usage.balance) or not math.isfinite(usage.rate):
        raise RollingError("Colab usage response is outside the supported range")
    return usage


class LocalTransport:
    """A local scratch reader exercises pack validation, checkpointing and resume with no CU."""

    cluster = "Local scratch pilot"

    def __init__(self, read, model="Local scratch OCR"):
        self.read = read
        self.model_name = model

    def model(self, route):
        return self.model_name

    def usage(self):
        return Usage(CAP, 0.0, 0)

    def reserve(self, route, page_count):
        return 0.0

    def deadline(self, route, page_count):
        return math.inf

    def start(self, session, route, deadline):
        pass

    def stop(self, session):
        return self.usage()

    def process(self, runtime, route, archive, keys, accept):
        runtime.begin_work()
        with ZipFile(archive) as bundle:
            for sha in keys:
                text = self.read(sha, bundle.read(sha + ".jpg"), route)
                accept({"sha256": sha, "text": text, "route": route,
                        "cluster": self.cluster, "model": self.model(route)})


# CLI 0.8.0 surfaced the raw 503; 0.8.1 prints its own text for 502-504 and for a 412 usage or capacity limit.
# The converter only asks after the account shows no active runtime, so a 412 is a limit to wait out too.
CAPACITY_REFUSAL = re.compile(
    r"Service Unavailable|Backend returned HTTP 50[234] while allocating|Allocation refused \(precondition failed\)"
)


class ColabTransport:
    """Stream a bounded pack into one named runtime. Private data only passes through VM-local storage."""

    cluster = "Google Colab"

    def __init__(self, state: Path, *, colab: str | None = None, journal_only: bool = False):
        self.state = private_state(state)
        self.cli = None
        if not journal_only:
            self.cli = [colab or self.find_cli(), "--config", str(self.state / "sessions.json")]
        # Set by the full run to the serving profile its probe measured (rolling_remote.SMALL_CARD_PROFILES).
        self.profile = None

    @staticmethod
    def find_cli():
        # Reuse the established CLI discovery. Its pack helpers target fixed benchmark datasets and log paths.
        sys.path.insert(0, str(HERE.parent / "colab"))
        try:
            from colab_cli_run import find_colab_bin
            return find_colab_bin()
        finally:
            sys.path.pop(0)

    def model(self, route):
        return RUNTIME_ROUTES[route].model

    def _call(self, *args, timeout=25, input=None):
        if self.cli is None:
            raise RollingError("Assembly requires completed Colab work and a settled usage ledger")
        env = dict(os.environ, COLAB_CLI_ASSIGN_RETRIES="0")
        try:
            result = subprocess.run(
                [*self.cli, *args], capture_output=True, text=True, errors="replace",
                input=input, timeout=timeout, check=False, env=env,
            )
        except (OSError, subprocess.TimeoutExpired):
            raise RollingError(f"Colab {args[0]} was unavailable or exceeded its time limit") from None
        if result.returncode:
            if args[0] in {"exec", "new", "upload", "download"}:
                try:
                    self._record_remote_failure(result.stdout + result.stderr)
                except OSError:
                    pass  # The exec failure below matters more than its diagnostic copy.
            # The CLI wraps its error text, so compare with whitespace collapsed.
            if args[0] == "new" and CAPACITY_REFUSAL.search(" ".join((result.stdout + result.stderr).split())):
                raise CapacityUnavailable("Colab had no capacity for the requested runtime")
            raise RollingError(f"Colab {args[0]} failed (exit {result.returncode})")
        return result.stdout

    def usage(self, timeout=25):
        return parse_usage(self._call("usage", timeout=timeout, input=""))

    def reserve(self, route, page_count):
        settings = RUNTIME_ROUTES[route]
        return settings.max_units_per_hour * (settings.duration(page_count) + STOP_SECONDS) / 3600 + 0.05

    def deadline(self, route, page_count):
        return time.monotonic() + RUNTIME_ROUTES[route].duration(page_count)

    @staticmethod
    def _seconds(deadline, limit):
        seconds = min(limit, deadline - time.monotonic())
        if seconds <= 0:
            raise RollingError("The reserved Colab runtime has expired")
        return seconds

    def start(self, session, route, deadline):
        gpu = RUNTIME_ROUTES[route].gpu
        hardware = [] if gpu == "CPU" else ["--gpu", gpu]
        output = self._call("new", "-s", session, *hardware, timeout=self._seconds(deadline, 120), input="")
        if "[colab] Session READY." not in output.splitlines():
            raise RollingError("Colab did not confirm the new runtime")
        self.check_rate(route, deadline)
        self._watchdog(session, gpu, deadline)

    def _watchdog(self, session, gpu, deadline):
        # An independent VM process covers a Mac crash after startup. The CLI stop remains the primary cleanup.
        remaining = self._seconds(deadline, 24 * 3600)
        watchdog = (
            "import time\n"
            "from google.colab import runtime\n"
            f"time.sleep({remaining!r})\n"
            "for attempt in range(2):\n"
            "    try: runtime.unassign(); break\n"
            "    except Exception: time.sleep(5)\n"
        )
        code = (
            "import os, subprocess, sys\n"
            "from google.colab import runtime\n"
            "if not callable(runtime.unassign) or not os.environ.get('TBE_RUNTIME_ADDR'):\n"
            "    raise RuntimeError('Runtime release watchdog unavailable')\n"
            f"subprocess.Popen([sys.executable, '-c', {watchdog!r}], stdin=subprocess.DEVNULL, "
            "stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)\n"
            f"expected = {gpu!r}\n"
            "if expected != 'CPU':\n"
            "    gpu = subprocess.check_output(['nvidia-smi', '--query-gpu=name,memory.total', "
            "'--format=csv,noheader,nounits'], text=True).strip()\n"
            "    name, ram = gpu.split(',')\n"
            "    if expected != name.split()[1].split('-')[0] or int(ram) < 22000:\n"
            "        raise RuntimeError('Allocated GPU differs from the reserved hardware')\n"
            "print('W49_REMOTE_OK', flush=True)\n"
        )
        # A cold kernel took over 25 s to answer its first exec, and over 90 s once (2026-12-10). It passed 180 s four
        # times on 2026-12-11/12, each time ending a granted runtime. A repeat is safe: the GPU check is read-only, and
        # a second watchdog sleeps to the same deadline and releases the same runtime.
        for attempt in range(3):
            try:
                self.execute(session, code, deadline, limit=180)
                return
            except RollingError:
                if attempt == 2:
                    raise

    def check_rate(self, route, deadline):
        usage = self.usage(timeout=self._seconds(deadline, 25))
        if usage.assignments != 1 or not 0 < usage.rate <= RUNTIME_ROUTES[route].max_units_per_hour:
            raise RollingError("Colab usage does not match the reserved runtime")

    def stop(self, session):
        cleanup_deadline = time.monotonic() + STOP_SECONDS
        for _ in range(2):
            try:
                try:
                    self._call("stop", "-s", session, timeout=self._seconds(cleanup_deadline, 20), input="")
                except RollingError:
                    pass  # A runtime already released (watchdog, idle timeout) fails `stop`; the meter decides.
                usage = self.usage(timeout=self._seconds(cleanup_deadline, 25))
                if usage.assignments == 0 and usage.rate == 0:
                    return usage
            except RollingError:
                pass
        raise RollingError("Colab stop could not be verified. Check active runtimes before retrying")

    def execute(self, session, code, deadline, *, limit=1800):
        output = self._call(
            "exec", "-s", session, "--timeout", "0",
            input=code, timeout=self._seconds(deadline, limit),
        )
        if "W49_REMOTE_OK" not in output.splitlines():
            self._record_remote_failure(output)
            raise RollingError("Colab did not confirm the checkpoint")
        kept = [line for line in output.splitlines()
                if line.startswith(("W49_PAGE_FAILED", "W49_SERVING", "W49_JOB_FAILED"))]
        if kept:
            # The batch went on, but the reader's reasons are what show a setup fault behind page failures,
            # and the serving profile that started is what the measured speed belongs to.
            self._record_remote_failure("\n".join(kept))
        return output

    def run_job(self, session, call, deadline, *, limit, prelude=""):
        """Run `call` (an expression over the kernel's globals) on a kernel thread and poll it with short execs.

        See rolling_remote.Job: one long exec can hang after the work is done. A poll that fails is retried twice,
        since each poll is a fresh connection; the job's own failure stops at once.
        """
        token = uuid.uuid4().hex
        start = (prelude + "import rolling_remote\n"
                 f"rolling_remote.JOB.start(lambda: {call}, {token!r})\nprint('W49_REMOTE_OK', flush=True)\n")
        # A short exec can hang too (the probe's metadata start, 2026-12-10). The token makes a retry safe.
        for attempt in range(3):
            try:
                self.execute(session, start, deadline, limit=120)
                break
            except RollingError:
                if attempt == 2:
                    raise
        finish = time.monotonic() + limit
        misses = 0
        while True:
            if time.monotonic() > finish:
                raise RollingError("A remote job exceeded its time limit")
            try:
                output = self.execute(session, "import rolling_remote\nrolling_remote.JOB.wait(45)\n",
                                      deadline, limit=120)
            except RollingError:
                misses += 1
                if misses >= 3:
                    raise
                continue
            misses = 0
            lines = output.splitlines()
            if any(line.startswith("W49_JOB_FAILED") for line in lines):
                try:
                    self._record_remote_failure(output)  # The traceback is the only record of why.
                except OSError:
                    pass
                raise RollingError("The remote job failed")
            if "W49_JOB_DONE" in lines:
                return output

    def start_reader(self, session, constructor, name, deadline):
        """Build a reader (install, model download, server start: 9-17 minutes) as a polled job; return its serving."""
        self.run_job(session, f"globals().update({name}={constructor})", deadline, limit=3000)
        for attempt in range(3):
            try:
                output = self.execute(session, "import json, rolling_remote\n"
                                      "print('W49_SERVING ' + json.dumps(rolling_remote.SERVING, sort_keys=True), flush=True)\n"
                                      "print('W49_REMOTE_OK', flush=True)\n", deadline, limit=120)
                break
            except RollingError:
                if attempt == 2:
                    raise
        return next((json.loads(line.split(" ", 1)[1]) for line in output.splitlines()
                     if line.startswith("W49_SERVING ")), {})

    def _record_remote_failure(self, output):
        # Runtime output names packages and errors, never page text. Keep the tail private on the state volume.
        tail = "\n".join(output.splitlines()[-80:])
        # A failed contents request prints its URL, which carries the runtime's proxy token, and the CLI wraps it
        # across lines. Drop the query value and any long unbroken token-like run.
        tail = SECRET_RUN.sub("<redacted>", PROXY_TOKEN.sub(r"\1<redacted>", tail))
        stamp = time.strftime("%Y-%m-%dT%H:%M:%S%z")
        fd = os.open(self.state / "remote-errors.log",
                     os.O_WRONLY | os.O_CREAT | os.O_APPEND | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as log:
            log.write(f"--- {stamp}\n{tail}\n")

    def upload(self, session, source, remote, deadline):
        # One failed part upload ended two runtimes in a minute on a congested uplink (2026-12-11 16:36 and 16:40).
        # Writing the same bytes to the same remote name again is harmless, so retry inside the runtime's deadline.
        for wait in (*UPLOAD_RETRY_WAITS, None):
            timeout = self._seconds(deadline, 180)  # An expired runtime ends the retries.
            try:
                self._call("upload", "-s", session, str(source), f"content/{remote}", timeout=timeout, input="")
                return
            except RollingError:
                if wait is None:
                    raise
            time.sleep(min(wait, max(0.0, deadline - time.monotonic())))

    def download(self, session, remote, target, deadline):
        self._call("download", "-s", session, f"content/{remote}", str(target),
                   timeout=self._seconds(deadline, 45), input="")

    def upload_support(self, session, temp, deadline):
        support = temp / "support.zip"
        with ZipFile(support, "w", compression=ZIP_STORED) as bundle:
            for source, entry in (
                (HERE / "rolling_remote.py", "rolling_remote.py"),
                (HERE / "metadata_remote.py", "metadata_remote.py"),
                (HERE.parent / "ocr_panel.py", "ocr_panel.py"),
                (HERE.parent / "ocr_truth.py", "ocr_truth.py"),
                (HERE.parent / "corpus_survey.py", "corpus_survey.py"),
                (HERE.parent / "institutional-compute" / "cluster_ocr.py", "institutional/cluster_ocr.py"),
                (HERE.parent / "institutional-compute" / "news_layout.py", "institutional/news_layout.py"),
            ):
                bundle.write(source, entry)
        self.upload(session, support, "w49-support.zip", deadline)
        support.unlink()

    def upload_parts(self, session, archive, temp, deadline, prefix="w49-part"):
        """Send a file in CHUNK_BYTES parts and return the code that joins them at /content/<prefix>.joined."""
        # The Jupyter Contents API accepts small parts reliably. Never create another copy of the whole pack.
        chunk = temp / "part"
        count = 0
        with archive.open("rb") as source:
            while block := source.read(CHUNK_BYTES):
                chunk.write_bytes(block)
                self.upload(session, chunk, f"{prefix}-{count}", deadline)
                count += 1
        chunk.unlink()
        return count

    @staticmethod
    def join_code(count, target, prefix="w49-part"):
        return (
            "import shutil\nfrom pathlib import Path\n"
            f"with Path({target!r}).open('wb') as out:\n"
            f"    for index in range({count}):\n"
            f"        part = Path(f'/content/{prefix}-{{index}}')\n"
            "        with part.open('rb') as src: shutil.copyfileobj(src, out)\n"
            "        part.unlink()\n"
        )

    def process(self, runtime, route, archive, keys, accept):
        session, deadline = runtime.session, runtime.deadline
        with tempfile.TemporaryDirectory(prefix="transfer-", dir=archive.parent) as temp:
            temp = Path(temp)
            self.upload_support(session, temp, deadline)
            runtime.begin_work()
            count = self.upload_parts(session, archive, temp, deadline)
            runtime.end_work()
            # Joining the parts is a polled job too: as one plain exec it hung after the work was done on the first
            # full-run batch (2026-12-10 23:25, 30 minutes on a join of seconds). The prelude only unpacks the support
            # code, so a retried start repeats nothing else.
            self.run_job(session, f"exec({self.join_code(count, '/content/w49-images.zip')!r}, {{}})", deadline,
                         limit=600, prelude=(
                             "import sys, zipfile\n"
                             "with zipfile.ZipFile('/content/w49-support.zip') as support: "
                             "support.extractall('/content/w49-code')\n"
                             "if '/content/w49-code' not in sys.path: sys.path.insert(0, '/content/w49-code')\n"))
            self.start_reader(session, f"rolling_remote.Reader({route!r}, {self.model(route)!r}, "
                              f"profile={self.profile!r})", "w49_reader", deadline)
            runtime.begin_work()
            for offset in range(0, len(keys), DOWNLOAD_PAGES):
                self.check_rate(route, deadline - 45)
                name = f"w49-results-{offset}.jsonl"
                try:
                    self.run_job(session, f"w49_reader.process({keys[offset:offset + DOWNLOAD_PAGES]!r}, {name!r})",
                                 deadline - 45, limit=1500)
                except BaseException:
                    # The remote journal contains complete rows even after a partial failure. Import them before stop.
                    try:
                        self._harvest(session, name, temp, accept, deadline)
                    except RollingError:
                        pass  # Preserve the original failure when the remote journal cannot be read.
                    raise
                else:
                    self._harvest(session, name, temp, accept, deadline)

    def _harvest(self, session, name, temp, accept, deadline):
        result = temp / name
        self.download(session, name, result, deadline)
        with result.open("r+b") as handle:
            for row in read_rows(handle):
                accept(row)
        result.unlink()


def settle(ledger, transport, pending: dict) -> float:
    """Release the exact owned session. Leave its reservation intact if teardown is unconfirmed."""
    after = transport.stop(pending["session"])
    # Balance is reported to hundredths. Retain the full reservation for interrupted sessions.
    elapsed = time.monotonic() - pending["started"] if "started" in pending else None
    observed = max(0.0, pending["balance"] - after.balance)
    charge = max(pending["reserve"], observed + 0.02 if observed else 0)
    if elapsed is not None:
        elapsed_charge = elapsed * pending["rate_ceiling"] / 3600 + 0.02 if pending["reserve"] else 0
        charge = max(elapsed_charge, observed + (0.02 if observed else 0))
    row = {"session": pending["session"], "charge": charge, "observedCU": observed,
           "elapsedSeconds": elapsed, "variableSeconds": pending.get("variableSeconds")}
    if pending.get("unassigned"):
        row["unassigned"] = True
    append_row(ledger, row)
    return charge


def recover_reservation(ledger, transport) -> float:
    spent = 0.0
    pending = None
    for row in read_rows(ledger):
        session = row.get("session")
        if not isinstance(session, str) or not re.fullmatch(r"as-w49-[0-9a-f]{16}", session):
            raise RollingError("Invalid session in the Phase 1 usage ledger")
        if row.get("cluster") == transport.cluster and pending is None:
            if not all(isinstance(row.get(key), (int, float)) and math.isfinite(row[key]) and row[key] >= 0
                       for key in ("reserve", "balance", "rate_ceiling")):
                raise RollingError("Invalid reservation in the Phase 1 usage ledger")
            pending = row
        elif pending and session == pending.get("session") and "charge" in row:
            charge = row["charge"]
            if not isinstance(charge, (int, float)) or not math.isfinite(charge) or charge < 0:
                raise RollingError("Invalid charge in the Phase 1 usage ledger")
            spent += charge
            pending = None
        else:
            raise RollingError("OCR usage ledger is inconsistent or belongs to another transport")
    if pending is not None:
        with handle_termination():
            spent += settle(ledger, transport, pending)
    return spent


@contextmanager
def handle_termination():
    def interrupted(signum, frame):
        raise KeyboardInterrupt

    if threading.current_thread() is not threading.main_thread():
        yield
        return
    signals = (signal.SIGHUP, signal.SIGTERM)
    previous = {signum: signal.signal(signum, interrupted) for signum in signals}
    mask = signal.pthread_sigmask(signal.SIG_BLOCK, ())
    try:
        # Agent launchers can pass down a blocked mask. Deliver stop requests while
        # the ledger has a handler and the runtime can still be released.
        signal.pthread_sigmask(signal.SIG_UNBLOCK, signals)
        yield
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, mask)
        for signum, handler in previous.items():
            signal.signal(signum, handler)


@contextmanager
def reserved_session(ledger, transport, route, count, cap):
    spent = recover_reservation(ledger, transport)
    waits = iter(CAPACITY_WAITS)
    with handle_termination():
        while True:
            usage = transport.usage()
            reserve = transport.reserve(route, count)
            if usage.assignments != 0 or usage.rate != 0:
                raise RollingError("Colab account already has an active runtime")
            if not 0 <= reserve <= min(cap - spent, usage.balance):
                raise RollingError("The next batch would exceed the remaining Colab allowance")
            session = "as-w49-" + uuid.uuid4().hex[:16]
            pending = {"session": session, "reserve": reserve, "balance": usage.balance,
                       "rate_ceiling": RUNTIME_ROUTES[route].max_units_per_hour, "cluster": transport.cluster,
                       "route": route, "count": count}
            append_row(ledger, pending)
            pending["started"] = time.monotonic()
            try:
                deadline = transport.deadline(route, count)
                transport.start(session, route, deadline)
                break
            except CapacityUnavailable:
                # A refused request creates no runtime. Settle verifies that before the next request,
                # and the projection leaves the unassigned wait out of each batch's setup time.
                pending["variableSeconds"], pending["unassigned"] = 0.0, True
                spent += settle(ledger, transport, pending)
                wait = next(waits, None)
                if wait is None:
                    raise
                time.sleep(wait)
            except BaseException:
                pending["variableSeconds"] = 0.0
                spent += settle(ledger, transport, pending)
                raise
        runtime = MeteredRuntime(session, deadline)
        try:
            yield runtime
        finally:
            runtime.end_work()
            pending["variableSeconds"] = runtime.variable_seconds
            spent += settle(ledger, transport, pending)
    if spent > cap:
        raise RollingError("Observed Colab use exceeded the Phase 1 allowance")


@contextmanager
def metered_session(state, transport, route, count, *, cap=CAP):
    """Run a metadata slice against the same lifetime ledger as OCR."""
    if route != "metadata-l4" or not 0 < cap <= CAP or not 0 < count <= MAX_PAGES:
        raise RollingError("Invalid Phase 1 metadata runtime settings")
    state = private_state(state)
    with locked(state / "ocr.lock"), private_file(state / "usage.jsonl") as ledger:
        with reserved_session(ledger, transport, route, count, cap) as runtime:
            yield runtime


def run_pages(pages, state, transport, *, cap=CAP, max_pages=2500, max_bytes=MAX_BYTES) -> dict[str, dict]:
    """Read missing pages and return the requested SHA-to-transcript map.

    Each page has sha256, image (JPEG path, bytes or a lazy callback), and kind/confidence or route.
    Use the same private state for every rolling call so retries share both transcripts and the lifetime cap.
    """
    if not (0 < cap <= CAP and 1 <= max_pages <= MAX_PAGES and 512 <= max_bytes <= MAX_BYTES):
        raise RollingError("Batch settings exceed Phase 1's hard limits")
    state = private_state(state)
    by_sha = {}
    for page in pages:
        sha = page.get("sha256")
        if not isinstance(sha, str) or not SHA256.fullmatch(sha):
            raise RollingError("OCR input requires a lowercase SHA-256")
        route = route_for(page)
        prior = by_sha.setdefault(sha, (route, page))
        if prior[0] != route:
            raise RollingError("The same input SHA has conflicting OCR routes")
    with (
        locked(state / "ocr.lock"),
        private_file(state / "transcripts.jsonl") as journal,
        private_file(state / "failures.jsonl") as failure_log,
        private_file(state / "usage.jsonl") as ledger,
        tempfile.TemporaryDirectory(prefix="pack-", dir=state) as scratch,
    ):
        existing = {}
        for row in read_rows(journal):
            sha = row.get("sha256")
            if not isinstance(sha, str) or not SHA256.fullmatch(sha):
                raise RollingError("Invalid image SHA in the OCR journal")
            if sha in existing and existing[sha] != row:
                raise RollingError("OCR journal has conflicting results for one input")
            existing[sha] = row
        failures = {}
        for row in read_rows(failure_log):
            sha, route, reason = row.get("sha256"), row.get("route"), row.get("failed")
            if (set(row) != FAILURE_FIELDS or not isinstance(sha, str) or not SHA256.fullmatch(sha)
                    or route not in ROUTES or not isinstance(reason, str) or not FAILURE.fullmatch(reason)):
                raise RollingError("Invalid row in the OCR failure journal")
            # Only this reader's own failures count. A scratch run never escalates a Colab page, or the reverse.
            if row["model"] == transport.model(route) and row["cluster"] == transport.cluster:
                failures.setdefault(sha, {}).setdefault(route, []).append(reason)

        def current(sha):
            return effective_route(by_sha[sha][0], failures.get(sha, {}))

        def unreadable(sha):
            route = current(sha)
            return route not in ESCALATE and exhausted(failures.get(sha, {}).get(route, ()))

        if recover_reservation(ledger, transport) > cap:
            raise RollingError("The previous Colab use exceeds the Phase 1 allowance")
        for sha in by_sha:
            if sha in existing and not verified_row(existing[sha], current(sha), transport):
                raise RollingError("Saved transcript provenance does not match the requested route")

        archive = Path(scratch) / "images.zip"
        # Hard runs last so pages escalated from the other routes join its batch in the same run.
        for route in ("routine", "broadsheet", "hard"):
            missing = ((page, image_bytes(page)) for sha, (_, page) in by_sha.items()
                       if sha not in existing and current(sha) == route and not unreadable(sha))
            batch_limit = min(max_pages, ROUTE_BATCH_PAGES[route])
            for keys in packs(missing, archive, max_pages=batch_limit, max_bytes=max_bytes):
                key_set = set(keys)
                failed_now = set()

                def accept(row):
                    sha = row.get("sha256")
                    if not isinstance(sha, str) or sha not in key_set:
                        raise RollingError("Colab returned an unexpected or incomplete transcript")
                    if set(row) == {"sha256", "failed"}:
                        reason = row["failed"]
                        if not isinstance(reason, str) or not FAILURE.fullmatch(reason) or sha in existing or sha in failed_now:
                            raise RollingError("Colab returned an invalid page failure")
                        append_row(failure_log, {"sha256": sha, "route": route, "model": transport.model(route),
                                                 "cluster": transport.cluster, "failed": reason})
                        failures.setdefault(sha, {}).setdefault(route, []).append(reason)
                        failed_now.add(sha)
                        return
                    if not verified_row(row, route, transport):
                        raise RollingError("Colab returned an unexpected or incomplete transcript")
                    if sha in existing:
                        if existing[sha] != row:
                            raise RollingError("Conflicting results for one input")
                        return
                    append_row(journal, row)
                    existing[sha] = row

                with reserved_session(ledger, transport, route, len(keys), cap) as runtime:
                    transport.process(runtime, route, archive, keys, accept)
                if key_set.difference(existing, failed_now):
                    raise RollingError("Some batch pages are incomplete. Completed pages were checkpointed")
        pending = [sha for sha in by_sha if sha not in existing and not unreadable(sha)]
        if pending:
            reasons = {}
            for sha in pending:
                for reason in failures.get(sha, {}).get(current(sha), ["pending"]):
                    reasons[reason] = reasons.get(reason, 0) + 1
            summary = ", ".join(f"{reason} {count}" for reason, count in sorted(reasons.items()))
            raise RollingError(f"{len(pending)} pages have no transcript yet ({summary}). "
                               "Completed pages and failures were checkpointed")
        # Owner, 2026-12-10: a page the last reader cannot read is recorded, not escalated. It is filed with an
        # empty reading (the text page says no text was returned), and its last failure is kept with it.
        return {sha: existing[sha] if sha in existing else unread_row(sha, current(sha), failures, transport)
                for sha in by_sha}


def unread_row(sha, route, failures, transport) -> dict:
    return {"sha256": sha, "text": "", "route": route, "model": transport.model(route),
            "cluster": transport.cluster, "unreadable": failures[sha][route][-1]}
