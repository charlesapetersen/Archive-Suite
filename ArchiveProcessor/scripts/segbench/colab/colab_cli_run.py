#!/usr/bin/env python3
"""Click-free Google Colab CLI orchestrator for Archive Suite packs.

Owner-authorized 2026-12-02 (Option B: interactive Gemini orchestration + unattended
Agent Manager sessions via official `google-colab-cli`).

Commands:
  colab_cli_run.py check
      Verify `google-colab-cli` (`colab`) is installed and authenticated (`colab usage`).

  colab_cli_run.py run PACK_NAME [--gpu L4|A100|H100|T4|none] [--high-mem|--no-high-mem]
                                 [--session NAME] [--dest DIR] [--tag TAG]
                                 [--artifact DIR] [--no-upload] [--no-download]
                                 [--no-release] [--keep-session]
      1. Provision a named Colab runtime (`colab new`), using /content unless a Drive root was selected.
      2. Upload `<dest>/packs/<PACK_NAME>` in chunks (unless `--no-upload`).
      3. Execute `run_pack_remote.py` with `PACK_NAME` and the `--max-wall-s` bound.
      4. Download `results/<PACK_NAME>` to `<dest>/results/<PACK_NAME>` via `colab download`
         (unless `--no-download`).
      5. Always stop the Colab runtime (`colab stop`) in `finally:` unless `--keep-session`.
      6. If `--tag TAG` is supplied, invoke `colab_pack.py fetch` to import results and release TAG.

  colab_cli_run.py upload PACK_NAME [--dest DIR] [--session NAME]
      Upload `<dest>/packs/<PACK_NAME>` to `My Drive/ArchiveSuite-Colab/packs/<PACK_NAME>`
      using a short-lived CPU session (no GPU compute units burned).

  colab_cli_run.py download PACK_NAME [--dest DIR] [--session NAME] [--tag TAG] [--no-release]
      Download `My Drive/ArchiveSuite-Colab/results/<PACK_NAME>` to `<dest>/results/<PACK_NAME>`
      using a short-lived CPU session, and optionally run `colab_pack.py fetch`.
"""
from __future__ import annotations

import argparse
import base64
from contextlib import contextmanager
from contextvars import ContextVar
import fcntl
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_DEST = Path.home() / "Library" / "Application Support" / "Archive Suite" / "ArchiveSuite-Colab"
DEFAULT_LOCAL_ROOT = "/content/ArchiveSuite-Colab"
DEFAULT_DRIVE_ROOT = "/content/drive/MyDrive/ArchiveSuite-Colab"
VALID_GPUS = ("L4", "A100", "H100", "T4", "G4", "none")
SINGLE_SHAPE_GPUS = {"L4", "G4"}
CHUNK_BYTES = 4 * 1024 * 1024  # 4 MiB chunks keep base64 JSON Contents API uploads/downloads reliable.
EXEC_UPLOAD_BYTES = 4 * 1024 * 1024  # Bound each base64-encoded kernel message.
EXEC_ERROR_TAIL_CHARS = 4096  # Per output stream.
UPLOAD_SETTLE_S = 5
STARTUP_RETRY_WINDOW_S = 90
RESULTS_CALL_TIMEOUT_S = 180
DEFAULT_SNAPSHOT_INTERVAL_S = 900  # 15 min Contents-API mid-run snapshot interval (0 disables)
SNAPSHOT_CALL_TIMEOUT_S = 60
REATTACH_TIMEOUT_S = 30
SNAPSHOT_ALLOWED_SUFFIXES = (".json", ".jsonl")
SNAPSHOT_SKIP_DIRS = frozenset({"images", "__pycache__", ".ipynb_checkpoints"})
SNAPSHOT_MUTABLE_NAMES = frozenset({
    "status.json",
    "run_status.json",
    "summary.json",
    "pilot-summary.json",
    "cache-contract.json",
    "prepared.json",
    "sweep-contract.json",
})
PROXY_TOKEN = re.compile(r"(colab-runtime-proxy-token=)[^&\s]+")
COMMAND_DEADLINE = ContextVar("command_deadline", default=None)


@contextmanager
def command_budget(seconds: int):
    deadline = time.monotonic() + seconds
    outer_deadline = COMMAND_DEADLINE.get()
    token = COMMAND_DEADLINE.set(deadline if outer_deadline is None else min(deadline, outer_deadline))
    try:
        yield
    finally:
        COMMAND_DEADLINE.reset(token)


def find_colab_bin() -> str:
    env_bin = os.environ.get("CLUSTER_COLAB") or os.environ.get("COLAB_BIN")
    if env_bin:
        return env_bin
    found = shutil.which("colab")
    if found:
        return found
    local_bin = os.path.expanduser("~/.local/bin/colab")
    if os.path.isfile(local_bin) and os.access(local_bin, os.X_OK):
        return local_bin
    return "colab"


def sanitize_session(pack_name: str, prefix: str = "as") -> str:
    slug = re.sub(r"[^a-zA-Z0-9-]+", "-", pack_name).strip("-").lower()
    return f"{prefix}-{slug[:24] or 'pack'}"


def run_cmd(
    cmd: list[str], *, check: bool = True, capture: bool = False, capture_stderr: bool = False,
    timeout: int | None = None,
) -> subprocess.CompletedProcess:
    deadline = COMMAND_DEADLINE.get()
    if deadline is not None:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError("Colab phase exhausted its wall-time budget")
        timeout = remaining if timeout is None else min(timeout, remaining)
    print(f"+ {' '.join(cmd)}", flush=True)
    return subprocess.run(
        cmd,
        check=check,
        text=True,
        capture_output=capture,
        stderr=subprocess.PIPE if capture_stderr else None,
        timeout=timeout,
    )


def colab_check(colab_bin: str) -> tuple[bool, str]:
    if not (os.path.isfile(colab_bin) and os.access(colab_bin, os.X_OK)) and shutil.which(colab_bin) is None:
        return False, f"google-colab-cli not found at {colab_bin}; install with `uv tool install google-colab-cli`"
    try:
        proc = subprocess.run(
            [colab_bin, "usage"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=25,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        return False, f"colab usage failed: {type(exc).__name__}"
    if proc.returncode != 0:
        tail = " ".join((proc.stderr or proc.stdout).split())[-160:]
        return False, f"colab usage exited {proc.returncode}" + (f": {tail}" if tail else "")
    summary = " ".join(proc.stdout.split())[:160]
    return True, summary or "colab usage ok"


class ColabExecError(subprocess.CalledProcessError):
    def __str__(self) -> str:
        message = super().__str__()
        for stream, output in (("stdout", self.stdout), ("stderr", self.stderr)):
            if output and (redacted := PROXY_TOKEN.sub(r"\1[redacted]", output).rstrip()):
                message += f"\nColab {stream} tail:\n{redacted[-EXEC_ERROR_TAIL_CHARS:]}"
        return message


def exec_code(
    colab_bin: str,
    session: str,
    code: str,
    *,
    timeout: int = 300,
    check: bool = True,
    capture: bool = False,
) -> subprocess.CompletedProcess:
    with tempfile.TemporaryDirectory(prefix="colab-exec-") as tmpdir:
        script_path = Path(tmpdir) / "step.py"
        script_path.write_text(code, encoding="utf-8")
        sub_timeout = (timeout + 45) if timeout and timeout > 0 else None
        try:
            return run_cmd(
                [colab_bin, "exec", "-s", session, "--timeout", str(timeout), "-f", str(script_path)],
                check=check,
                capture=capture,
                timeout=sub_timeout,
            )
        except subprocess.CalledProcessError as exc:
            if not capture:
                raise
            raise ColabExecError(exc.returncode, exc.cmd, exc.stdout, exc.stderr) from None


DEFAULT_MAX_WALL_S = 9000  # 2.5 h bounded slice default (replaces unbounded --timeout 0)


def run_remote_pack(cmd: list[str], *, timeout: int | None) -> None:
    for delay in (5, 10, None):
        started = time.monotonic()
        proc = run_cmd(cmd, check=False, capture_stderr=True, timeout=timeout)
        elapsed = time.monotonic() - started
        stderr = proc.stderr or ""
        if stderr:
            print(PROXY_TOKEN.sub(r"\1[redacted]", stderr), end="", file=sys.stderr, flush=True)
        if proc.returncode == 0:
            return
        # The CLI submits the pack only after its working-directory prologue succeeds.
        # A lost connection later can leave training running in the remote kernel.
        if (delay is None or elapsed >= STARTUP_RETRY_WINDOW_S
                or "RuntimeError: Connection was lost." not in stderr
                or "os.chdir('/content')" not in stderr):
            proc.check_returncode()
        print(f"WARN: Colab disconnected before submitting the pack. Retrying in {delay}s.",
              file=sys.stderr, flush=True)
        time.sleep(delay)


# Colab refuses an allocation when the accelerator has no free capacity (HTTP 503) or when this account already holds
# a session of that type ("precondition failed"). Both clear on their own: on 16 Dec 2026 L4 was refused at 13:57,
# 14:11 and 14:53 and allocated at 14:34. Each refusal used to end the job, so queued jobs were spent one by one with
# nothing run. Retry the allocation instead, for up to COLAB_ALLOC_RETRY_S seconds (default 45 minutes).
ALLOC_REFUSED = re.compile(
    r"HTTP 503|Allocation refused|precondition failed|SSLError|SSLEOFError|"
    r"UNEXPECTED_EOF_WHILE_READING|RemoteDisconnected|ConnectionResetError|Read timed out",
    re.I,
)
ALLOC_RETRY_S = int(os.environ.get("COLAB_ALLOC_RETRY_S", "2700"))
ALLOC_RETRY_WAIT_S = 120


def allocate_with_retry(cmd: list[str], *, sleep=time.sleep, clock=time.monotonic) -> None:
    give_up = clock() + ALLOC_RETRY_S
    attempt = 1
    while True:
        proc = run_cmd(cmd, check=False, capture=True)
        out = (proc.stdout or "") + (proc.stderr or "")
        sys.stdout.write(out)
        sys.stdout.flush()
        if proc.returncode == 0:
            return
        if not ALLOC_REFUSED.search(out) or clock() + ALLOC_RETRY_WAIT_S > give_up:
            raise subprocess.CalledProcessError(proc.returncode, cmd, output=proc.stdout, stderr=proc.stderr)
        print(f"Colab allocation refused (attempt {attempt}); retrying in {ALLOC_RETRY_WAIT_S} s", flush=True)
        sleep(ALLOC_RETRY_WAIT_S)
        attempt += 1


def start_session(
    colab_bin: str,
    session: str,
    gpu: str,
    high_mem: bool,
    drive_root: str = DEFAULT_LOCAL_ROOT,
    *,
    on_allocated=None,
) -> None:
    cmd = [colab_bin, "new", "-s", session]
    if gpu and gpu.lower() != "none":
        cmd += ["--gpu", gpu.upper()]
        if high_mem and gpu.upper() not in SINGLE_SHAPE_GPUS:
            cmd.append("--high-mem")
    elif high_mem:
        cmd.append("--high-mem")
    allocate_with_retry(cmd)
    # Mark session allocated IMMEDIATELY after `colab new` succeeds, BEFORE drivemount can raise.
    if on_allocated is not None:
        on_allocated(session)
    if drive_root.startswith("/content/drive"):
        run_cmd([colab_bin, "drivemount", "-s", session, "/content/drive"])


def session_is_active(colab_bin: str, session: str | None) -> bool:
    """When no name is supplied, require a positively empty account session list."""
    try:
        proc = run_cmd([colab_bin, "sessions"], check=False, capture=True, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return True
    if proc.returncode != 0:
        return True  # Conservative: assume active if query failed
    out = (proc.stdout or "") + "\n" + (proc.stderr or "")
    if "no active" in out.lower() or "0 active" in out.lower():
        return False
    if session is None:
        return True
    return bool(re.search(rf"(?:^|\s){re.escape(session)}(?:\s|$)", out, flags=re.MULTILINE))


def stop_session(colab_bin: str, session: str, *, verify_retries: int = 3, poll_sleep_s: float = 2.0,
                 require_empty: bool = False) -> bool:
    """Stop `session` and positively verify it disappears from `colab sessions`."""
    for attempt in range(max(1, verify_retries)):
        try:
            run_cmd([colab_bin, "stop", "-s", session], check=False, timeout=60)
        except Exception as exc:
            print(f"WARN: failed to stop session {session} (attempt {attempt + 1}): {exc}", file=sys.stderr, flush=True)
        if not session_is_active(colab_bin, None if require_empty else session):
            return True
        if attempt + 1 < verify_retries:
            time.sleep(poll_sleep_s * (attempt + 1))
    print(
        f"ALERT: Colab session {session!r} still active after {verify_retries} stop attempts! "
        "Run `colab stop` manually to prevent CU leakage.",
        file=sys.stderr,
        flush=True,
    )
    return False


def reattach_session(
    colab_bin: str,
    session: str,
    *,
    retries: int = 2,
    retry_delay_s: float = 3.0,
    timeout: int = REATTACH_TIMEOUT_S,
) -> bool:
    """Refresh session proxy state (`colab status -s <session>`) after a lost connection.

    `colab status` syncs against the Colab backend and refreshes the runtime proxy token/URL
    if the VM is still alive, or prunes it if gone. Returns True if the runtime is reachable.
    """
    for attempt in range(max(1, retries)):
        try:
            proc = run_cmd(
                [colab_bin, "status", "-s", session],
                check=False,
                capture=True,
                timeout=timeout,
            )
            if proc.returncode == 0:
                print(f"Reattached to Colab session {session!r} before teardown.", flush=True)
                return True
            out = PROXY_TOKEN.sub(r"\1[redacted]", (proc.stdout or "") + (proc.stderr or "")).strip()
            if "not found" in out.lower():
                print(f"WARN: Colab session {session!r} is no longer active on server: {out}", file=sys.stderr, flush=True)
                return False
        except (OSError, TimeoutError, subprocess.TimeoutExpired) as exc:
            print(f"WARN: reattach attempt {attempt + 1} for {session!r} failed: {exc}", file=sys.stderr, flush=True)
        if attempt + 1 < retries:
            time.sleep(retry_delay_s)
    return False


def verify_snapshot_file(path: Path, target_name: str) -> None:
    """Validate a downloaded snapshot file before atomically committing it into local results."""
    data = path.read_bytes()
    if not data:
        raise ValueError(f"Empty snapshot file: {target_name}")
    text = data.decode("utf-8")
    if target_name.endswith(".json"):
        parsed = json.loads(text)
        if not isinstance(parsed, (dict, list)):
            raise ValueError(f"Unexpected JSON root type in {target_name}: {type(parsed).__name__}")
    elif target_name.endswith(".jsonl"):
        non_empty = 0
        for line in text.splitlines():
            if line.strip():
                json.loads(line)
                non_empty += 1
        if non_empty == 0:
            raise ValueError(f"Empty JSONL snapshot file: {target_name}")


def has_resumable_local_results(local_results: Path) -> bool:
    """Return True when `local_results` contains at least one non-empty result file to resume from."""
    if not local_results.is_dir():
        return False
    for path in local_results.rglob("*"):
        if not path.is_file():
            continue
        name = path.name
        if name.startswith(".") or name.endswith((".part", ".tmp")):
            continue
        if path.suffix in SNAPSHOT_ALLOWED_SUFFIXES and path.stat().st_size > 0:
            return True
    return False


def _remote_contents_results_root(drive_root: str, pack_name: str) -> str:
    return f"{drive_root.strip('/')}/results/{pack_name}"


def _list_remote_contents_dir(
    colab_bin: str,
    session: str,
    remote_dir: str,
    *,
    timeout: int = SNAPSHOT_CALL_TIMEOUT_S,
) -> list[str] | None:
    """List a remote directory via `colab ls` (Jupyter Contents API). Returns None if missing/unreachable."""
    proc = subprocess.run(
        [colab_bin, "ls", "-s", session, remote_dir],
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        errors="replace",
        timeout=timeout,
    )
    if proc.returncode != 0:
        return None
    entries: list[str] = []
    for raw_line in (proc.stdout or "").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("[colab]"):
            continue
        entries.append(line)
    return entries


def _is_immutable_snapshot_file(rel_path: str) -> bool:
    name = Path(rel_path).name
    if name in SNAPSHOT_MUTABLE_NAMES or name.endswith(".error.json") or name.endswith(".jsonl"):
        return False
    return name.endswith(".json")


def snapshot_results_via_contents(
    colab_bin: str,
    session: str,
    dest: Path,
    pack_name: str,
    drive_root: str,
    *,
    stop_event: threading.Event | None = None,
    call_timeout: int = SNAPSHOT_CALL_TIMEOUT_S,
) -> int:
    """Incrementally download per-page result files via Contents API (`colab ls` + `colab download`).

    Safe while `colab exec` occupies the kernel: Contents API requests go over HTTP and do not
    queue behind the busy kernel. Each file is downloaded to a sibling temp file, verified
    (non-empty + valid JSON/JSONL), and atomically committed via `os.replace`.
    Returns the number of files written in this pass.
    """
    local_root = dest / "results" / pack_name
    remote_root = _remote_contents_results_root(drive_root, pack_name)
    pending_dirs: list[str] = [""]
    saved = 0

    while pending_dirs:
        if stop_event is not None and stop_event.is_set():
            break
        rel_dir = pending_dirs.pop(0)
        remote_dir = f"{remote_root}/{rel_dir}" if rel_dir else remote_root
        try:
            entries = _list_remote_contents_dir(colab_bin, session, remote_dir, timeout=call_timeout)
        except (OSError, subprocess.TimeoutExpired):
            continue
        if entries is None:
            continue

        for entry in entries:
            if stop_event is not None and stop_event.is_set():
                break
            is_dir = entry.endswith("/")
            name = entry.rstrip("/")
            if not name or "/" in name or name in (".", "..") or name.startswith("."):
                continue
            rel_child = f"{rel_dir}/{name}" if rel_dir else name
            if is_dir:
                if name not in SNAPSHOT_SKIP_DIRS:
                    pending_dirs.append(rel_child)
                continue
            if name.endswith((".part", ".tmp")) or Path(name).suffix not in SNAPSHOT_ALLOWED_SUFFIXES:
                continue

            local_dst = local_root / rel_child
            if _is_immutable_snapshot_file(rel_child) and local_dst.is_file():
                try:
                    verify_snapshot_file(local_dst, name)
                    continue
                except Exception:
                    pass

            local_dst.parent.mkdir(parents=True, exist_ok=True)
            fd, tmp_name = tempfile.mkstemp(prefix=f".{name}.", suffix=".snap.tmp", dir=local_dst.parent)
            os.close(fd)
            tmp_path = Path(tmp_name)
            try:
                proc = subprocess.run(
                    [colab_bin, "download", "-s", session, f"{remote_root}/{rel_child}", str(tmp_path)],
                    stdin=subprocess.DEVNULL,
                    capture_output=True,
                    text=True,
                    errors="replace",
                    timeout=call_timeout,
                )
                if proc.returncode != 0:
                    continue
                verify_snapshot_file(tmp_path, name)
                os.replace(tmp_path, local_dst)
                saved += 1
                if name.endswith(".json") and not name.endswith(".error.json"):
                    local_dst.with_name(f"{local_dst.stem}.error.json").unlink(missing_ok=True)
            except (OSError, ValueError, json.JSONDecodeError, subprocess.TimeoutExpired):
                pass
            finally:
                tmp_path.unlink(missing_ok=True)

    return saved


def upload_chunk_via_contents(colab_bin: str, session: str, local_chunk: Path) -> bool:
    """Upload a /content chunk, returning False if the CLI reports a Contents API 404."""
    proc = run_cmd(
        [colab_bin, "upload", "-s", session, str(local_chunk), f"content/{local_chunk.name}"],
        check=False,
        capture=True,
        timeout=180,
    )
    if proc.returncode == 0:
        print(proc.stdout, end="", flush=True)
        return True
    # The CLI prints the runtime proxy URL, including its token, on other HTTP errors.
    output = "\n".join((proc.stdout, proc.stderr)).strip()
    output = PROXY_TOKEN.sub(r"\1[redacted]", output)
    if output:
        print(output, file=sys.stderr, flush=True)
    if any(line.startswith("[colab] Upload failed: File or directory not found:") for line in output.splitlines()):
        return False
    raise subprocess.CalledProcessError(proc.returncode, proc.args, output=output)


def upload_chunk_via_exec(colab_bin: str, session: str, chunk_name: str, data: bytes) -> None:
    """Write a tar chunk to /content through the kernel when the Contents API returns 404."""
    for offset in range(0, len(data), EXEC_UPLOAD_BYTES):
        encoded = base64.b64encode(data[offset:offset + EXEC_UPLOAD_BYTES]).decode("ascii")
        # Overwrite at fixed offsets so a retry can safely replay a partially written chunk.
        mode = "r+b" if offset else "wb"
        code = (
            "from base64 import b64decode\n"
            "from pathlib import Path\n"
            f"with (Path('/content') / {chunk_name!r}).open({mode!r}) as out:\n"
            f"    out.seek({offset})\n"
            f"    out.write(b64decode({encoded!r}))\n"
            "print('UPLOAD_CHUNK_OK', flush=True)\n"
        )
        proc = exec_code(colab_bin, session, code, timeout=45, capture=True)
        if "UPLOAD_CHUNK_OK" not in proc.stdout.splitlines():
            raise RuntimeError(f"Colab kernel did not confirm writing {chunk_name} at byte {offset}")


def extract_uploaded_chunks(
    colab_bin: str, session: str, chunk_names: list[str], archive_name: str,
    destination: Path, pack_name: str, success_marker: str,
) -> None:
    extract_code = f"""\
import fcntl, shutil, tarfile
from pathlib import Path

chunks = [Path('/content') / n for n in {chunk_names!r}]
remote_tar = Path('/content') / {archive_name!r}
destination = Path({str(destination)!r})
target = destination / {pack_name!r}

# The CLI can lose its connection while this extraction is still running.
with remote_tar.with_suffix('.state').open('a+') as state:
    fcntl.flock(state, fcntl.LOCK_EX)
    state.seek(0)
    if not state.read(1):
        if not remote_tar.is_file():
            for chunk in chunks:
                if not chunk.is_file():
                    raise FileNotFoundError(f'Missing uploaded chunk: {{chunk}}')
            partial = remote_tar.with_suffix('.partial')
            with partial.open('wb') as out:
                for idx, chunk in enumerate(chunks, 1):
                    out.write(chunk.read_bytes())
                    if idx % 50 == 0:
                        print(f'assembled {{idx}}/{{len(chunks)}}', flush=True)
            partial.replace(remote_tar)
        # A fully assembled archive can replay extraction even after chunk cleanup.
        for chunk in chunks:
            chunk.unlink(missing_ok=True)
        destination.mkdir(parents=True, exist_ok=True)
        if target.exists():
            shutil.rmtree(target)
        print('extracting tar...', flush=True)
        with tarfile.open(remote_tar, 'r:*') as tf:
            tf.extractall(destination, filter='data')
        state.write('1')
        state.flush()
    remote_tar.unlink(missing_ok=True)
print({success_marker!r}, target, flush=True)
"""
    try:
        proc = exec_code(colab_bin, session, extract_code, timeout=600, capture=True)
    except subprocess.CalledProcessError:
        time.sleep(2)
        proc = exec_code(colab_bin, session, extract_code, timeout=600, capture=True)
    if success_marker not in proc.stdout:
        raise RuntimeError(f"Remote extraction to {destination / pack_name} failed:\n{proc.stdout}\n{proc.stderr}")


def upload_pack_to_session(colab_bin: str, session: str, dest: Path, pack_name: str, drive_root: str) -> None:
    local_pack = dest / "packs" / pack_name
    if not local_pack.is_dir():
        raise SystemExit(f"ERROR: Staged pack folder not found: {local_pack}")

    slug = sanitize_session(pack_name, "pk")
    with tempfile.TemporaryDirectory(prefix="colab-upload-") as tmpdir:
        chunk_names: list[str] = []
        total_bytes = 0
        buf = bytearray()
        use_contents_api = True
        upload_failed = False

        def flush_chunk(data: bytes) -> None:
            nonlocal total_bytes, use_contents_api, upload_failed
            idx = len(chunk_names)
            chunk_name = f"_up_{slug}_{idx:04d}.part"
            chunk_local = Path(tmpdir) / chunk_name
            if use_contents_api:
                chunk_local.write_bytes(data)
            try:
                for attempt in range(4):
                    try:
                        if use_contents_api:
                            use_contents_api = upload_chunk_via_contents(colab_bin, session, chunk_local)
                            if not use_contents_api:
                                # The CLI uses server-relative Contents paths. exec starts the kernel
                                # and writes to the absolute /content path the extractor reads.
                                print("Colab Contents upload returned 404. Sending remaining chunks through the kernel.",
                                      flush=True)
                        if not use_contents_api:
                            upload_chunk_via_exec(colab_bin, session, chunk_name, data)
                        break
                    except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                        if attempt == 3:
                            upload_failed = True
                            raise
                        time.sleep(5 * (attempt + 1))
            finally:
                chunk_local.unlink(missing_ok=True)
            chunk_names.append(chunk_name)
            total_bytes += len(data)

        class _ChunkStream:
            def write(self, b: bytes) -> int:
                if upload_failed:
                    return len(b)
                buf.extend(b)
                while len(buf) >= CHUNK_BYTES:
                    flush_chunk(bytes(buf[:CHUNK_BYTES]))
                    del buf[:CHUNK_BYTES]
                return len(b)

        # Stream an uncompressed tar directly into 4 MiB chunks (peak temp disk = 4 MiB, fast for JPEGs).
        with tarfile.open(fileobj=_ChunkStream(), mode="w|") as tf:
            tf.add(local_pack, arcname=pack_name)
        if not upload_failed and (buf or not chunk_names):
            flush_chunk(bytes(buf))
            buf.clear()
        print(f"Uploaded {total_bytes / 1e6:.1f} MB in {len(chunk_names)} chunk(s)", flush=True)

        extract_uploaded_chunks(
            colab_bin, session, chunk_names, f"{Path(tmpdir).name}.tar",
            Path(drive_root) / "packs", pack_name, "UPLOAD_EXTRACT_OK",
        )


def upload_results_to_session(colab_bin: str, session: str, dest: Path, pack_name: str, drive_root: str) -> None:
    """Sync local `<dest>/results/<pack_name>` into remote `<drive_root>/results/<pack_name>` for `--resume`."""
    local_results = dest / "results" / pack_name
    if not local_results.is_dir():
        return

    slug = sanitize_session(pack_name, "ur")
    with tempfile.TemporaryDirectory(prefix="colab-upload-res-") as tmpdir:
        chunk_names: list[str] = []
        total_bytes = 0
        buf = bytearray()
        use_contents_api = True
        upload_failed = False

        def flush_chunk(data: bytes) -> None:
            nonlocal total_bytes, use_contents_api, upload_failed
            idx = len(chunk_names)
            chunk_name = f"_ur_{slug}_{idx:04d}.part"
            chunk_local = Path(tmpdir) / chunk_name
            if use_contents_api:
                chunk_local.write_bytes(data)
            try:
                for attempt in range(4):
                    try:
                        if use_contents_api:
                            use_contents_api = upload_chunk_via_contents(colab_bin, session, chunk_local)
                        if not use_contents_api:
                            upload_chunk_via_exec(colab_bin, session, chunk_name, data)
                        break
                    except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                        if attempt == 3:
                            upload_failed = True
                            raise
                        time.sleep(5 * (attempt + 1))
            finally:
                chunk_local.unlink(missing_ok=True)
            chunk_names.append(chunk_name)
            total_bytes += len(data)

        class _ChunkStream:
            def write(self, b: bytes) -> int:
                if upload_failed:
                    return len(b)
                buf.extend(b)
                while len(buf) >= CHUNK_BYTES:
                    flush_chunk(bytes(buf[:CHUNK_BYTES]))
                    del buf[:CHUNK_BYTES]
                return len(b)

        def _upload_filter(ti: tarfile.TarInfo) -> tarfile.TarInfo | None:
            base = Path(ti.name).name
            if base.endswith((".snap.tmp", ".part")):
                return None
            return ti

        with tarfile.open(fileobj=_ChunkStream(), mode="w|gz") as tf:
            tf.add(local_results, arcname=pack_name, filter=_upload_filter)
        if not upload_failed and (buf or not chunk_names):
            flush_chunk(bytes(buf))
            buf.clear()
        print(f"Uploaded resume results {total_bytes / 1e6:.1f} MB in {len(chunk_names)} chunk(s)", flush=True)

        extract_uploaded_chunks(
            colab_bin, session, chunk_names, f"{Path(tmpdir).name}.tar.gz",
            Path(drive_root) / "results", pack_name, "UPLOAD_RESULTS_OK",
        )


def download_results_from_session(
    colab_bin: str,
    session: str,
    dest: Path,
    pack_name: str,
    drive_root: str,
    *,
    exclude_resume: bool = True,
    verify=None,
) -> Path:
    slug = sanitize_session(pack_name, "rs")
    pack_code = (
        "import tarfile\n"
        "from pathlib import Path\n"
        f"res_dir = Path({drive_root!r}) / 'results' / {pack_name!r}\n"
        "if not res_dir.is_dir():\n"
        "    raise SystemExit(f'Missing results dir: {res_dir}')\n"
        f"exclude_resume = {bool(exclude_resume)!r}\n"
        "def _filter(ti):\n"
        "    if ti.name.endswith('/resume.tmp') or (exclude_resume and ti.name.endswith('/resume.pt')):\n"
        "        return None\n"
        "    return ti\n"
        f"remote_tar = Path('/content') / {f'_rs_{slug}.tar.gz'!r}\n"
        "with tarfile.open(remote_tar, 'w:gz') as tf:\n"
        f"    tf.add(res_dir, arcname={pack_name!r}, filter=_filter)\n"
        f"chunk_bytes = {CHUNK_BYTES}\n"
        "count = 0\n"
        "with remote_tar.open('rb') as fh:\n"
        "    while True:\n"
        "        buf = fh.read(chunk_bytes)\n"
        "        if not buf and count > 0:\n"
        "            break\n"
        f"        (Path('/content') / f'_rs_{slug}_{{count:04d}}.part').write_bytes(buf)\n"
        "        count += 1\n"
        "        if not buf:\n"
        "            break\n"
        "remote_tar.unlink()\n"
        "print(f'RESULT_CHUNKS:{count}', flush=True)\n"
    )
    proc = None
    for attempt in range(3):
        try:
            with command_budget(RESULTS_CALL_TIMEOUT_S):
                proc = exec_code(colab_bin, session, pack_code, timeout=RESULTS_CALL_TIMEOUT_S, capture=True)
            break
        except subprocess.CalledProcessError:
            if attempt == 2:
                raise
            time.sleep(5 * (attempt + 1))
    assert proc is not None
    m = re.search(r"RESULT_CHUNKS:(\d+)", proc.stdout)
    if not m:
        raise RuntimeError(f"Failed to pack remote results (stdout={proc.stdout!r}, stderr={proc.stderr!r})")
    chunk_count = int(m.group(1))

    local_results_root = dest / "results"
    local_results_root.mkdir(parents=True, exist_ok=True)
    chunk_names = [f"_rs_{slug}_{i:04d}.part" for i in range(chunk_count)]
    with tempfile.TemporaryDirectory(prefix="colab-download-") as tmpdir:
        local_tar = Path(tmpdir) / f"{pack_name}-results.tar.gz"
        with local_tar.open("wb") as out:
            for chunk_name in chunk_names:
                local_chunk = Path(tmpdir) / chunk_name
                for attempt in range(4):
                    try:
                        run_cmd(
                            [colab_bin, "download", "-s", session, f"content/{chunk_name}", str(local_chunk)],
                            timeout=RESULTS_CALL_TIMEOUT_S,
                        )
                        break
                    except subprocess.CalledProcessError:
                        if attempt == 3:
                            raise
                        time.sleep(5 * (attempt + 1))
                out.write(local_chunk.read_bytes())
        with tarfile.open(local_tar, "r:gz") as tf:
            if verify is None:
                tf.extractall(local_results_root, filter="data")
            else:
                # Keep the previous Mac checkpoint until the entire replacement is verified.
                with tempfile.TemporaryDirectory(prefix=".incoming-", dir=local_results_root) as incoming:
                    stage = Path(incoming)
                    tf.extractall(stage, filter="data")
                    candidate = stage / pack_name
                    verify(candidate)
                    target = local_results_root / pack_name
                    backup = target.with_name(f".{target.name}.previous")
                    if backup.exists():
                        shutil.rmtree(backup)
                    try:
                        if target.exists():
                            target.rename(backup)
                        candidate.rename(target)
                    except BaseException:
                        if backup.exists() and not target.exists():
                            backup.rename(target)
                        raise
                    if backup.exists():
                        shutil.rmtree(backup)

    cleanup_code = (
        "from pathlib import Path\n"
        f"for n in {chunk_names!r}:\n"
        "    (Path('/content') / n).unlink(missing_ok=True)\n"
    )
    if verify is None:
        try:
            exec_code(colab_bin, session, cleanup_code, timeout=60, check=False)
        except (TimeoutError, subprocess.TimeoutExpired) as exc:
            print(f"WARN: remote result chunk cleanup timed out: {exc}", file=sys.stderr, flush=True)
    # Sliced Arm A tears down the runtime immediately. Leave its temp chunks to teardown.
    return local_results_root / pack_name


def maybe_fetch(results_dir: Path, tag: str | None, artifact: Path | None, no_release: bool) -> None:
    if not tag:
        return
    cmd = [sys.executable, str(HERE / "colab_pack.py"), "fetch", str(results_dir), tag]
    if artifact:
        cmd += ["--artifact", str(artifact)]
    if no_release:
        cmd.append("--no-release")
    run_cmd(cmd)


def cmd_check(args: argparse.Namespace) -> int:
    colab_bin = find_colab_bin()
    ok, msg = colab_check(colab_bin)
    print(msg)
    return 0 if ok else 1


DISCONNECT_POLL_S = float(os.environ.get("COLAB_DISCONNECT_POLL_S", "120"))
DISCONNECT_STALL_S = float(os.environ.get("COLAB_DISCONNECT_STALL_S", "1800"))


def is_connection_lost(exc: BaseException | None) -> bool:
    """True for a `colab exec` that failed only because the CLI's websocket dropped."""
    stderr = getattr(exc, "stderr", None) or ""
    # A drop inside the working-directory prologue means the pack was never submitted.
    return (isinstance(exc, subprocess.CalledProcessError) and "RuntimeError: Connection was lost." in stderr
            and "os.chdir('/content')" not in stderr)


def _local_results_fingerprint(local_results: Path) -> tuple[int, int, str]:
    count = size = 0
    digest = hashlib.sha256()
    if local_results.is_dir():
        files = sorted(
            (p for p in local_results.rglob("*") if p.is_file() and not p.name.startswith(".")),
            key=lambda p: p.relative_to(local_results).as_posix(),
        )
        for path in files:
            rel = path.relative_to(local_results).as_posix()
            file_hash = hashlib.sha256()
            file_size = 0
            with path.open("rb") as fh:
                for chunk in iter(lambda: fh.read(1 << 20), b""):
                    file_size += len(chunk)
                    file_hash.update(chunk)
            count += 1
            size += file_size
            digest.update(f"{rel}\0{file_size}\0{file_hash.hexdigest()}\n".encode("utf-8"))
    return count, size, digest.hexdigest()


def await_remote_after_disconnect(
    colab_bin: str,
    session: str,
    dest: Path,
    pack_name: str,
    drive_root: str,
    *,
    deadline: float,
    poll_s: float = DISCONNECT_POLL_S,
    stall_s: float = DISCONNECT_STALL_S,
    sleep=time.sleep,
    clock=time.monotonic,
) -> str | None:
    """Keep snapshotting after a lost `colab exec` connection while the remote kernel works on.

    A dropped websocket does not stop the kernel: the pack keeps running (and a results exec
    queues behind it), so tearing down at once throws away the rest of the run. Poll the
    Contents API until the remote `run_status.json` leaves RUNNING, the results stop growing
    for `stall_s`, or `deadline` passes. Returns the terminal state, or None on give-up.
    """
    local_results = dest / "results" / pack_name
    wait_started = time.time()
    print(f"Connection lost; waiting for the remote pack {pack_name} to finish (snapshot every {poll_s:g}s).",
          flush=True)
    last_change = clock()
    last_print = None
    fingerprint = _local_results_fingerprint(local_results)
    while True:
        try:
            saved = snapshot_results_via_contents(colab_bin, session, dest, pack_name, drive_root)
        except Exception as snap_exc:
            saved = 0
            print(f"WARN: post-disconnect snapshot failed for {pack_name}: {snap_exc}", file=sys.stderr, flush=True)
        # Trust only a status file this wait fetched, never one left by an earlier run.
        status_path = _find_remote_status_path(local_results)
        fresh = status_path is not None and status_path.stat().st_mtime >= wait_started - 1
        state = read_remote_status(local_results) if fresh else None
        now = clock()
        new_fingerprint = _local_results_fingerprint(local_results)
        if new_fingerprint != fingerprint:
            fingerprint, last_change = new_fingerprint, now
        if saved and fingerprint != last_print:
            print(f"Post-disconnect snapshot: {fingerprint[0]} file(s) held locally.", flush=True)
            last_print = fingerprint
        if state and state != "RUNNING":
            print(f"Remote pack {pack_name} reached {state} after the lost connection.", flush=True)
            return state
        if now >= deadline:
            print(f"WARN: wall limit reached while waiting for {pack_name} after the lost connection.",
                  file=sys.stderr, flush=True)
            return None
        if now - last_change >= stall_s:
            print(f"WARN: no new results for {stall_s:g}s after the lost connection; giving up on {pack_name}.",
                  file=sys.stderr, flush=True)
            return None
        sleep(max(0.0, min(poll_s, deadline - now)))


def _find_remote_status_path(results_dir: Path | None) -> Path | None:
    """Locate `run_status.json` (or legacy `status.json`) at pack root or one subdir deep (e.g. `seed-47/`)."""
    if results_dir is None or not results_dir.is_dir():
        return None
    for fname in ("run_status.json", "status.json"):
        p = results_dir / fname
        if p.is_file():
            return p
    nested: list[Path] = []
    for fname in ("run_status.json", "status.json"):
        nested.extend(p for p in results_dir.glob(f"*/{fname}") if p.is_file())
    if nested:
        return max(nested, key=lambda p: p.stat().st_mtime)
    return None


def read_remote_status(results_dir: Path | None) -> str | None:
    """Inspect downloaded `run_status.json` (or legacy `status.json`) for explicit terminal state."""
    p = _find_remote_status_path(results_dir)
    if p is None:
        return None
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
        state = str(data.get("state") or "").strip().upper()
        if state:
            return state
    except Exception:
        pass
    return None


def cmd_run(args: argparse.Namespace) -> int:
    staged = args.dest / "packs" / args.pack_name
    if args.pack_name.startswith("seg-1c1-arm-a-") and not Path(args.drive_root).is_relative_to(Path("/content/drive")):
        if Path(args.drive_root) != Path(DEFAULT_LOCAL_ROOT):
            raise ValueError(f"Use {DEFAULT_LOCAL_ROOT} for Arm A CLI slices")
        # A second invocation with the same staging root could replace the first one's checkpoint.
        with (args.dest / f".{args.pack_name}.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            verify = arm_a_preflight(args, staged)
            previous_handler = signal.signal(signal.SIGTERM, signal.default_int_handler)
            try:
                return run_session(args, verify=verify)
            finally:
                signal.signal(signal.SIGTERM, previous_handler)
    return run_session(args)


def arm_a_preflight(args, staged):
    from seg_1c1_runtime import (SETUP_MARGIN_S, SLICE_ENV, TRAIN_DRAIN_S,
                                 checkpoint_progress, completed_training, digest, read)

    if args.gpu != "L4" or args.no_upload or args.no_download or args.keep_session or args.reuse_session:
        raise ValueError("Arm A requires a fresh L4, upload/download and teardown")
    if args.tag and not args.no_release:
        raise ValueError("Use --no-release when fetching slices from this open item")
    parameters = dict(item.split("=", 1) for item in args.env)
    if len(parameters) != len(args.env) or set(parameters) - {SLICE_ENV, "SEG_1C1_SEED"}:
        raise ValueError("Arm A accepts one value each for the seed and slice length")
    seconds = int(parameters.get(SLICE_ENV, "0"))
    if not 0 < seconds <= args.max_wall_s - SETUP_MARGIN_S - TRAIN_DRAIN_S or args.max_wall_s > DEFAULT_MAX_WALL_S:
        raise ValueError("Arm A requires a positive slice length with at least 1200 seconds of --max-wall-s headroom")
    seed = int(parameters.get("SEG_1C1_SEED", "41"))
    manifest = staged / "freeze.json"
    input_id = digest(manifest)
    files = read(manifest)["files"]
    for source in (HERE / "seg_1c1_runtime.py", HERE / "run_pack_remote.py",
                   HERE.parent / "institutional-compute/train_seg.py"):
        if files.get(source.name) != digest(source) or digest(staged / source.name) != files[source.name]:
            raise ValueError("Stage the current Arm A CLI pack before launch")
    config_path = staged / "pack-type.json"
    if digest(config_path) != files["pack-type.json"]:
        raise ValueError("Arm A configuration digest mismatch")
    cfg = read(config_path)
    if cfg["pack_type"] != "seg-1c1" or cfg["mode"] != "arm-a" or seed not in cfg["seeds"]:
        raise ValueError("Arm A seed must be in the frozen Arm A pack")

    def progress(root):
        found = {}
        complete = []
        folder = root / input_id
        if any(item.name != input_id for item in root.iterdir() if item.is_dir()):
            raise ValueError("Arm A results belong to a different freeze")
        for number in cfg["seeds"]:
            out = folder / f"seed-{number}"
            if (out / "train.json").is_file():
                found[number] = completed_training(out, cfg, number, input_id)["windows_seen"]
                complete.append(number)
            elif (out / "resume.pt").is_file():
                found[number] = checkpoint_progress(out, cfg, number, input_id)
        return found, complete

    previous = args.dest / "results" / args.pack_name
    backup = previous.with_name(f".{previous.name}.previous")
    if backup.is_dir() and not previous.exists():
        backup.rename(previous)
    if previous.exists() != args.upload_results:
        raise ValueError("Use --upload-results exactly when there are downloaded Arm A results")
    before = {}
    before_complete = []
    if args.upload_results:
        before, before_complete = progress(previous)
        if not before or seed in before_complete:
            raise ValueError("Resume requires a verified checkpoint or adapter and an unfinished selected seed")

    def verify_download(candidate):
        status = read(candidate / "run_status.json")
        if status.get("input_id") != input_id or status.get("seed") != seed:
            raise ValueError("Arm A result does not match the active seed and freeze")
        after, complete = progress(candidate)
        advanced = after.get(seed, 0) > before.get(seed, 0) or seed in complete
        if (any(after.get(s, 0) < n for s, n in before.items())
                or not set(before_complete).issubset(complete) or not advanced):
            raise ValueError("Arm A result regressed or contains no newly verified progress")
        state = status["state"]
        if state in {"COMPLETED", "PAUSED_SLICE"}:
            expected = "COMPLETED" if complete == cfg["seeds"] else "PAUSED_SLICE"
            if (state != expected or status["completed_seeds"] != complete
                    or status["windows_seen"] != after[seed]):
                raise ValueError("Arm A slice status disagrees with downloaded progress")
        elif state not in {"FAILED", "RUNNING"}:
            raise ValueError(f"Unexpected Arm A result state: {state}")
        print(f"Verified downloaded Arm A seed {seed}: {after[seed]}/{cfg['splits']['train']} windows", flush=True)

    return verify_download


def run_session(args: argparse.Namespace, *, verify=None) -> int:
    staged = args.dest / "packs" / args.pack_name
    meta_path = staged / "colab-pack.json"
    definition_reader = (meta_path.is_file()
                         and json.loads(meta_path.read_text()).get("pack_type") == "note-def-reader")
    if definition_reader:
        if args.gpu != "L4" or args.no_upload or args.no_download or args.keep_session or args.reuse_session:
            raise ValueError("Definition reader requires a fresh L4, verified upload/download and teardown")
        subprocess.check_call([sys.executable, "-B", str(HERE / "note_def_pack.py"), "preflight", str(staged)])
        slice_times = [int(kv.partition("=")[2]) for kv in args.env if kv.startswith("W52_MAX_SLICE_SECONDS=")]
        if len(slice_times) != 1 or not 0 < slice_times[0] < args.max_wall_s <= 9000:
            raise ValueError("Definition reader requires a bounded execution slice shorter than --max-wall-s")
        previous = args.dest / "results" / args.pack_name
        if previous.exists() and not args.upload_results:
            raise ValueError("Results already exist. Use --upload-results to resume this pack")
        if args.upload_results and not (previous / "resume.pt").is_file():
            raise ValueError("Definition reader resume requires a downloaded resume.pt")
    colab_bin = find_colab_bin()
    ok, msg = colab_check(colab_bin)
    if not ok:
        print(f"ERROR: {msg}", file=sys.stderr)
        return 1
    print(f"Colab preflight ok: {msg}", flush=True)

    session = args.session or sanitize_session(args.pack_name)
    if verify is not None and session_is_active(colab_bin, None):
        raise RuntimeError("Arm A requires an empty Colab session list before allocating")
    runner_script = HERE / "run_pack_remote.py"
    if not runner_script.is_file():
        raise SystemExit(f"ERROR: Missing remote runner script: {runner_script}")

    high_mem = args.high_mem if args.high_mem is not None else (args.gpu.upper() not in SINGLE_SHAPE_GPUS)
    max_wall_s = int(getattr(args, "max_wall_s", DEFAULT_MAX_WALL_S))
    include_resume = bool(getattr(args, "include_resume", False))
    no_upload_results = bool(getattr(args, "no_upload_results", False))
    if args.upload_results and no_upload_results:
        raise ValueError("Cannot combine --upload-results with --no-upload-results")
    should_upload_results = bool(args.upload_results)
    if (
        not should_upload_results
        and not no_upload_results
        and verify is None
        and not definition_reader
        and not args.no_upload
        and not args.drive_root.startswith("/content/drive")
        and has_resumable_local_results(args.dest / "results" / args.pack_name)
    ):
        should_upload_results = True
        print(
            f"Found local partial results in {args.dest / 'results' / args.pack_name}; "
            "uploading them so the remote runner resumes instead of restarting.",
            flush=True,
        )
    snapshot_interval_s = float(getattr(args, "snapshot_interval_s", DEFAULT_SNAPSHOT_INTERVAL_S))
    started = False
    succeeded = False
    exec_error: BaseException | None = None
    exec_started: float | None = None
    recovered_state: str | None = None
    results_dir: Path | None = None

    def _mark_allocated(_sess: str) -> None:
        nonlocal started
        started = True

    try:
        if verify is not None:
            # An interrupted allocation can succeed server-side before the CLI returns.
            started = True
            with command_budget(180):
                start_session(colab_bin, session, args.gpu, high_mem, args.drive_root)
            with command_budget(1200):
                upload_pack_to_session(colab_bin, session, args.dest, args.pack_name, args.drive_root)
                if args.upload_results:
                    upload_results_to_session(colab_bin, session, args.dest, args.pack_name, args.drive_root)
        elif not args.reuse_session:
            start_session(
                colab_bin,
                session,
                args.gpu,
                high_mem,
                args.drive_root,
                on_allocated=_mark_allocated,
            )
            started = True
        else:
            started = True
        if verify is None and not args.no_upload:
            upload_pack_to_session(colab_bin, session, args.dest, args.pack_name, args.drive_root)
        if verify is None and should_upload_results:
            upload_results_to_session(colab_bin, session, args.dest, args.pack_name, args.drive_root)
        exec_cmd = [
            colab_bin,
            "exec",
            "-s",
            session,
            "--timeout",
            str(max_wall_s),
            "--env",
            f"PACK_NAME={args.pack_name}",
            "--env",
            f"DRIVE_ROOT={args.drive_root}",
        ]
        for kv in (args.env or []):
            exec_cmd.extend(["--env", kv])
        exec_cmd.extend(["-f", str(runner_script)])
        snap_stop: threading.Event | None = None
        snap_thread: threading.Thread | None = None
        try:
            if not args.no_upload or should_upload_results:
                time.sleep(UPLOAD_SETTLE_S)
            if verify is None and not definition_reader and not args.no_download and snapshot_interval_s > 0:
                snap_stop = threading.Event()

                def _snapshot_loop() -> None:
                    assert snap_stop is not None
                    while not snap_stop.wait(snapshot_interval_s):
                        try:
                            saved = snapshot_results_via_contents(
                                colab_bin,
                                session,
                                args.dest,
                                args.pack_name,
                                args.drive_root,
                                stop_event=snap_stop,
                            )
                            if saved > 0:
                                print(
                                    f"Mid-run snapshot: saved {saved} file(s) to {args.dest / 'results' / args.pack_name}",
                                    flush=True,
                                )
                        except Exception as snap_exc:
                            print(
                                f"WARN: mid-run snapshot failed for {args.pack_name}: {snap_exc}",
                                file=sys.stderr,
                                flush=True,
                            )

                snap_thread = threading.Thread(target=_snapshot_loop, name="colab-midrun-snapshot", daemon=True)
                snap_thread.start()
            sub_timeout = (max_wall_s + 120) if max_wall_s > 0 else None
            exec_started = time.monotonic()
            run_remote_pack(exec_cmd, timeout=sub_timeout)
        except BaseException as exc:
            exec_error = exc
        finally:
            if snap_stop is not None:
                snap_stop.set()
            if snap_thread is not None:
                snap_thread.join(timeout=30)
            # Always attempt verified partial-result + resume download BEFORE teardown destroys /content.
            if started and not args.no_download:
                reattached = True
                if exec_error is not None:
                    reattached = reattach_session(colab_bin, session)
                if (reattached and exec_started is not None and is_connection_lost(exec_error)
                        and verify is None):
                    recovered_state = await_remote_after_disconnect(
                        colab_bin, session, args.dest, args.pack_name, args.drive_root,
                        deadline=exec_started + (max_wall_s + 120 if max_wall_s > 0 else 86400),
                    )
                if reattached or verify is not None:
                    try:
                        # Include resume.pt automatically on failure/interruption or when --include-resume is set.
                        if verify is not None:
                            with command_budget(900):
                                results_dir = download_results_from_session(
                                    colab_bin, session, args.dest, args.pack_name, args.drive_root,
                                    exclude_resume=False, verify=verify,
                                )
                        else:
                            results_dir = download_results_from_session(
                                colab_bin, session, args.dest, args.pack_name, args.drive_root,
                                exclude_resume=not (include_resume or definition_reader or exec_error is not None),
                            )
                    except Exception as dl_exc:
                        print(
                            f"WARN: download before teardown failed for {args.pack_name}: {dl_exc}",
                            file=sys.stderr,
                            flush=True,
                        )
                        if verify is None and not definition_reader and exec_error is not None and reattached:
                            try:
                                saved = snapshot_results_via_contents(
                                    colab_bin, session, args.dest, args.pack_name, args.drive_root,
                                )
                                if saved > 0:
                                    print(
                                        f"Recovered {saved} file(s) via Contents API before teardown.",
                                        flush=True,
                                    )
                            except Exception as snap_exc:
                                print(
                                    f"WARN: Contents-API recovery before teardown failed for {args.pack_name}: {snap_exc}",
                                    file=sys.stderr,
                                    flush=True,
                                )
        if recovered_state == "COMPLETED" and read_remote_status(results_dir) == "COMPLETED":
            print(f"Recovered {args.pack_name} in full after the lost connection.", flush=True)
            exec_error = None
        elif recovered_state == "PAUSED_SLICE" and read_remote_status(results_dir) == "PAUSED_SLICE":
            print(f"Recovered {args.pack_name} (PAUSED_SLICE) after the lost connection.", flush=True)
            exec_error = None
        if exec_error is not None:
            raise exec_error
        remote_state = read_remote_status(results_dir)
        if remote_state:
            print(f"REMOTE_STATE:{remote_state}", flush=True)
        if remote_state == "FAILED":
            raise RuntimeError(f"Remote pack {args.pack_name} reported terminal state FAILED")
        if definition_reader and remote_state not in {"COMPLETED", "PAUSED_SLICE"}:
            raise RuntimeError(f"Missing verified definition-reader results for {args.pack_name}")
        if verify is not None and remote_state not in {"COMPLETED", "PAUSED_SLICE"}:
            raise RuntimeError(f"Missing a verified terminal Arm A slice for {args.pack_name}")
        succeeded = True
    finally:
        if started and (not args.keep_session or not succeeded):
            stopped = stop_session(colab_bin, session, require_empty=verify is not None)
            if (definition_reader or verify is not None) and not stopped:
                raise RuntimeError(f"Colab teardown could not be verified for {session}")

    if results_dir is not None:
        maybe_fetch(results_dir, args.tag, args.artifact, args.no_release)
    return 0


def cmd_upload(args: argparse.Namespace) -> int:
    colab_bin = find_colab_bin()
    ok, msg = colab_check(colab_bin)
    if not ok:
        print(f"ERROR: {msg}", file=sys.stderr)
        return 1
    session = args.session or sanitize_session(args.pack_name, "up")
    started = False
    try:
        start_session(colab_bin, session, "none", False, args.drive_root)
        started = True
        upload_pack_to_session(colab_bin, session, args.dest, args.pack_name, args.drive_root)
    finally:
        if started:
            stop_session(colab_bin, session)
    return 0


def cmd_download(args: argparse.Namespace) -> int:
    colab_bin = find_colab_bin()
    ok, msg = colab_check(colab_bin)
    if not ok:
        print(f"ERROR: {msg}", file=sys.stderr)
        return 1
    session = args.session or sanitize_session(args.pack_name, "dl")
    started = False
    results_dir: Path | None = None
    try:
        start_session(colab_bin, session, "none", False, args.drive_root)
        started = True
        results_dir = download_results_from_session(colab_bin, session, args.dest, args.pack_name, args.drive_root)
    finally:
        if started:
            stop_session(colab_bin, session)
    if results_dir is not None:
        maybe_fetch(results_dir, args.tag, args.artifact, args.no_release)
    return 0


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)

    p_check = sub.add_parser("check", help="Verify google-colab-cli is installed and authenticated")
    p_check.set_defaults(func=cmd_check)

    p_run = sub.add_parser("run", help="Upload, execute, download, stop runtime, and optionally fetch a pack")
    p_run.add_argument("pack_name", help="Exact staged pack folder name under packs/")
    p_run.add_argument("--gpu", default="L4", choices=VALID_GPUS, help="GPU variant (default: L4; use A100/H100 for 27B)")
    p_run.add_argument("--high-mem", dest="high_mem", action="store_true", default=None, help="Request High-RAM shape")
    p_run.add_argument("--no-high-mem", dest="high_mem", action="store_false", help="Do not request High-RAM shape")
    p_run.add_argument("--session", default=None, help="Named Colab session (default derived from pack name)")
    p_run.add_argument("--dest", type=Path, default=DEFAULT_DEST, help="Local ArchiveSuite-Colab staging folder")
    p_run.add_argument("--drive-root", default=DEFAULT_LOCAL_ROOT, help="Remote staging root on Colab (default: /content/ArchiveSuite-Colab, no Drive OAuth needed)")
    p_run.add_argument("--tag", default=None, help="Item tag for automatic `colab_pack.py fetch` after download")
    p_run.add_argument("--artifact", type=Path, default=None, help="Optional artifact dir override for fetch")
    p_run.add_argument("--no-upload", action="store_true", help="Skip uploading local pack (reuse Drive pack)")
    p_run.add_argument("--no-download", action="store_true", help="Skip downloading Drive results")
    p_run.add_argument("--no-release", action="store_true", help="Pass --no-release to colab_pack.py fetch")
    p_run.add_argument("--keep-session", action="store_true", help="Leave Colab runtime running after clean exit")
    p_run.add_argument("--reuse-session", action="store_true", help="Reuse an already-running named Colab session")
    p_run.add_argument("--upload-results", action="store_true", help="Sync existing local results/<pack> to Colab before exec for --resume")
    p_run.add_argument("--no-upload-results", action="store_true", help="Do not auto-upload existing local partial results before exec")
    p_run.add_argument("--include-resume", action="store_true", help="Include resume.pt in downloaded results even on clean exit")
    p_run.add_argument(
        "--snapshot-interval-s",
        type=float,
        default=DEFAULT_SNAPSHOT_INTERVAL_S,
        help=f"Seconds between Contents-API mid-run result snapshots while colab exec runs (default: {DEFAULT_SNAPSHOT_INTERVAL_S}; 0 disables)",
    )
    p_run.add_argument("--max-wall-s", type=int, default=DEFAULT_MAX_WALL_S, help=f"Hard wall-clock timeout seconds for colab exec (default: {DEFAULT_MAX_WALL_S})")
    p_run.add_argument("--env", action="append", default=[], help="Extra KEY=VAL env var passed to colab exec (repeatable)")
    p_run.set_defaults(func=cmd_run)

    p_up = sub.add_parser("upload", help="Upload a staged pack to Drive using a CPU session")
    p_up.add_argument("pack_name")
    p_up.add_argument("--session", default=None)
    p_up.add_argument("--dest", type=Path, default=DEFAULT_DEST)
    p_up.add_argument("--drive-root", default=DEFAULT_DRIVE_ROOT)
    p_up.set_defaults(func=cmd_upload)

    p_dl = sub.add_parser("download", help="Download Drive results using a CPU session and optionally fetch")
    p_dl.add_argument("pack_name")
    p_dl.add_argument("--session", default=None)
    p_dl.add_argument("--dest", type=Path, default=DEFAULT_DEST)
    p_dl.add_argument("--drive-root", default=DEFAULT_DRIVE_ROOT)
    p_dl.add_argument("--tag", default=None)
    p_dl.add_argument("--artifact", type=Path, default=None)
    p_dl.add_argument("--no-release", action="store_true")
    p_dl.set_defaults(func=cmd_download)

    return p


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
