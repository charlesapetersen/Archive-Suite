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
      1. Provision a named Colab runtime (`colab new`) and mount Drive (`colab drivemount`).
      2. Upload `<dest>/packs/<PACK_NAME>` to Drive via `colab upload` (unless `--no-upload`).
      3. Execute `run_pack_remote.py` with `PACK_NAME` (`colab exec --timeout 0`).
      4. Download Drive `results/<PACK_NAME>` to `<dest>/results/<PACK_NAME>` via `colab download`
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
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_DEST = Path.home() / "Library" / "Application Support" / "Archive Suite" / "ArchiveSuite-Colab"
DEFAULT_LOCAL_ROOT = "/content/ArchiveSuite-Colab"
DEFAULT_DRIVE_ROOT = "/content/drive/MyDrive/ArchiveSuite-Colab"
VALID_GPUS = ("L4", "A100", "H100", "T4", "G4", "none")
SINGLE_SHAPE_GPUS = {"L4", "G4"}
CHUNK_BYTES = 16 * 1024 * 1024  # 16 MiB chunks keep Jupyter Contents API uploads/downloads reliable.
EXEC_UPLOAD_BYTES = 4 * 1024 * 1024  # Bound each base64-encoded kernel message.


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


def run_cmd(cmd: list[str], *, check: bool = True, capture: bool = False, timeout: int | None = None) -> subprocess.CompletedProcess:
    print(f"+ {' '.join(cmd)}", flush=True)
    return subprocess.run(
        cmd,
        check=check,
        text=True,
        capture_output=capture,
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
        return run_cmd(
            [colab_bin, "exec", "-s", session, "--timeout", str(timeout), "-f", str(script_path)],
            check=check,
            capture=capture,
            timeout=sub_timeout,
        )


DEFAULT_MAX_WALL_S = 9000  # 2.5 h bounded slice default (replaces unbounded --timeout 0)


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
    run_cmd(cmd)
    # Mark session allocated IMMEDIATELY after `colab new` succeeds, BEFORE drivemount can raise.
    if on_allocated is not None:
        on_allocated(session)
    if drive_root.startswith("/content/drive"):
        run_cmd([colab_bin, "drivemount", "-s", session, "/content/drive"])


def session_is_active(colab_bin: str, session: str) -> bool:
    """Return True if `session` is still listed by `colab sessions`."""
    proc = run_cmd([colab_bin, "sessions"], check=False, capture=True, timeout=30)
    if proc.returncode != 0:
        return True  # Conservative: assume active if query failed
    out = (proc.stdout or "") + "\n" + (proc.stderr or "")
    if "no active" in out.lower() or "0 active" in out.lower():
        return False
    return bool(re.search(rf"(?:^|\s){re.escape(session)}(?:\s|$)", out, flags=re.MULTILINE))


def stop_session(colab_bin: str, session: str, *, verify_retries: int = 3, poll_sleep_s: float = 2.0) -> bool:
    """Stop `session` and positively verify it disappears from `colab sessions`."""
    for attempt in range(max(1, verify_retries)):
        try:
            run_cmd([colab_bin, "stop", "-s", session], check=False, timeout=60)
        except Exception as exc:
            print(f"WARN: failed to stop session {session} (attempt {attempt + 1}): {exc}", file=sys.stderr, flush=True)
        if not session_is_active(colab_bin, session):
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
    output = re.sub(r"(colab-runtime-proxy-token=)[^&\s]+", r"\1[redacted]", output)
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

        def flush_chunk(data: bytes) -> None:
            nonlocal total_bytes, use_contents_api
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
                            raise
                        time.sleep(5 * (attempt + 1))
            finally:
                chunk_local.unlink(missing_ok=True)
            chunk_names.append(chunk_name)
            total_bytes += len(data)

        class _ChunkStream:
            def write(self, b: bytes) -> int:
                buf.extend(b)
                while len(buf) >= CHUNK_BYTES:
                    flush_chunk(bytes(buf[:CHUNK_BYTES]))
                    del buf[:CHUNK_BYTES]
                return len(b)

        # Stream an uncompressed tar directly into 16 MiB chunks (peak temp disk = 16 MiB, fast for JPEGs).
        with tarfile.open(fileobj=_ChunkStream(), mode="w|") as tf:
            tf.add(local_pack, arcname=pack_name)
        if buf or not chunk_names:
            flush_chunk(bytes(buf))
            buf.clear()
        print(f"Uploaded {total_bytes / 1e6:.1f} MB in {len(chunk_names)} chunk(s)", flush=True)

        extract_code = (
            "import os, shutil, tarfile\n"
            "from pathlib import Path\n"
            f"chunks = [Path('/content') / n for n in {chunk_names!r}]\n"
            f"remote_tar = Path('/content') / {f'_up_{slug}.tar'!r}\n"
            "with remote_tar.open('wb') as out:\n"
            "    for idx, c in enumerate(chunks, 1):\n"
            "        out.write(c.read_bytes())\n"
            "        c.unlink()\n"
            "        if idx % 50 == 0:\n"
            "            print(f'assembled {idx}/{len(chunks)}', flush=True)\n"
            f"drive_packs = Path({drive_root!r}) / 'packs'\n"
            "drive_packs.mkdir(parents=True, exist_ok=True)\n"
            f"target = drive_packs / {pack_name!r}\n"
            "if target.exists():\n"
            "    shutil.rmtree(target)\n"
            "print('extracting tar...', flush=True)\n"
            "with tarfile.open(remote_tar, 'r:') as tf:\n"
            "    tf.extractall(drive_packs)\n"
            "remote_tar.unlink()\n"
            "print('UPLOAD_EXTRACT_OK', target, flush=True)\n"
        )
        proc = exec_code(colab_bin, session, extract_code, timeout=0, capture=True)
        if "UPLOAD_EXTRACT_OK" not in proc.stdout:
            raise RuntimeError(f"Remote pack extraction failed:\n{proc.stdout}\n{proc.stderr}")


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

        def flush_chunk(data: bytes) -> None:
            nonlocal total_bytes
            idx = len(chunk_names)
            chunk_name = f"_ur_{slug}_{idx:04d}.part"
            chunk_local = Path(tmpdir) / chunk_name
            chunk_local.write_bytes(data)
            try:
                for attempt in range(4):
                    try:
                        run_cmd(
                            [colab_bin, "upload", "-s", session, str(chunk_local), f"content/{chunk_name}"],
                            timeout=180,
                        )
                        break
                    except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                        if attempt == 3:
                            raise
                        time.sleep(5 * (attempt + 1))
            finally:
                chunk_local.unlink(missing_ok=True)
            chunk_names.append(chunk_name)
            total_bytes += len(data)

        class _ChunkStream:
            def write(self, b: bytes) -> int:
                buf.extend(b)
                while len(buf) >= CHUNK_BYTES:
                    flush_chunk(bytes(buf[:CHUNK_BYTES]))
                    del buf[:CHUNK_BYTES]
                return len(b)

        with tarfile.open(fileobj=_ChunkStream(), mode="w|gz") as tf:
            tf.add(local_results, arcname=pack_name)
        if buf or not chunk_names:
            flush_chunk(bytes(buf))
            buf.clear()
        print(f"Uploaded resume results {total_bytes / 1e6:.1f} MB in {len(chunk_names)} chunk(s)", flush=True)

        extract_code = (
            "import shutil, tarfile\n"
            "from pathlib import Path\n"
            f"chunks = [Path('/content') / n for n in {chunk_names!r}]\n"
            f"remote_tar = Path('/content') / {f'_ur_{slug}.tar.gz'!r}\n"
            "with remote_tar.open('wb') as out:\n"
            "    for c in chunks:\n"
            "        out.write(c.read_bytes())\n"
            "        c.unlink()\n"
            f"drive_res = Path({drive_root!r}) / 'results'\n"
            "drive_res.mkdir(parents=True, exist_ok=True)\n"
            f"target = drive_res / {pack_name!r}\n"
            "if target.exists():\n"
            "    shutil.rmtree(target)\n"
            "with tarfile.open(remote_tar, 'r:gz') as tf:\n"
            "    tf.extractall(drive_res)\n"
            "remote_tar.unlink()\n"
            "print('UPLOAD_RESULTS_OK', target, flush=True)\n"
        )
        proc = exec_code(colab_bin, session, extract_code, timeout=600, capture=True)
        if "UPLOAD_RESULTS_OK" not in proc.stdout:
            raise RuntimeError(f"Remote results extraction failed:\n{proc.stdout}\n{proc.stderr}")


def download_results_from_session(
    colab_bin: str,
    session: str,
    dest: Path,
    pack_name: str,
    drive_root: str,
    *,
    exclude_resume: bool = True,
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
        "    if exclude_resume and (ti.name.endswith('/resume.pt') or ti.name.endswith('/resume.tmp')):\n"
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
            proc = exec_code(colab_bin, session, pack_code, timeout=600, capture=True)
            break
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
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
                            timeout=180,
                        )
                        break
                    except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                        if attempt == 3:
                            raise
                        time.sleep(5 * (attempt + 1))
                out.write(local_chunk.read_bytes())
        with tarfile.open(local_tar, "r:gz") as tf:
            # Safe extraction: refuse path traversal outside local_results_root.
            root_resolved = local_results_root.resolve()
            for member in tf.getmembers():
                member_path = (local_results_root / member.name).resolve()
                if not str(member_path).startswith(str(root_resolved) + os.sep) and member_path != root_resolved:
                    raise RuntimeError(f"Refusing unsafe archive member: {member.name}")
            tf.extractall(local_results_root)

    cleanup_code = (
        "from pathlib import Path\n"
        f"for n in {chunk_names!r}:\n"
        "    (Path('/content') / n).unlink(missing_ok=True)\n"
    )
    exec_code(colab_bin, session, cleanup_code, timeout=60, check=False)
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


def read_remote_status(results_dir: Path | None) -> str | None:
    """Inspect downloaded `run_status.json` (or legacy `status.json`) for explicit terminal state."""
    if results_dir is None or not results_dir.is_dir():
        return None
    for fname in ("run_status.json", "status.json"):
        p = results_dir / fname
        if p.is_file():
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
    runner_script = HERE / "run_pack_remote.py"
    if not runner_script.is_file():
        raise SystemExit(f"ERROR: Missing remote runner script: {runner_script}")

    high_mem = args.high_mem if args.high_mem is not None else (args.gpu.upper() not in SINGLE_SHAPE_GPUS)
    max_wall_s = int(getattr(args, "max_wall_s", DEFAULT_MAX_WALL_S))
    include_resume = bool(getattr(args, "include_resume", False))
    started = False
    succeeded = False
    exec_error: BaseException | None = None
    results_dir: Path | None = None

    def _mark_allocated(_sess: str) -> None:
        nonlocal started
        started = True

    try:
        if not args.reuse_session:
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
        if not args.no_upload:
            upload_pack_to_session(colab_bin, session, args.dest, args.pack_name, args.drive_root)
        if args.upload_results:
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
        try:
            sub_timeout = (max_wall_s + 120) if max_wall_s > 0 else None
            run_cmd(exec_cmd, timeout=sub_timeout)
        except BaseException as exc:
            exec_error = exc
        finally:
            # Always attempt verified partial-result + resume download BEFORE teardown destroys /content.
            if started and not args.no_download:
                try:
                    # Include resume.pt automatically on failure/interruption or when --include-resume is set.
                    want_resume = include_resume or definition_reader or (exec_error is not None)
                    results_dir = download_results_from_session(
                        colab_bin,
                        session,
                        args.dest,
                        args.pack_name,
                        args.drive_root,
                        exclude_resume=not want_resume,
                    )
                except Exception as dl_exc:
                    print(
                        f"WARN: download before teardown failed for {args.pack_name}: {dl_exc}",
                        file=sys.stderr,
                        flush=True,
                    )
        if exec_error is not None:
            raise exec_error
        remote_state = read_remote_status(results_dir)
        if remote_state:
            print(f"REMOTE_STATE:{remote_state}", flush=True)
        if remote_state == "FAILED":
            raise RuntimeError(f"Remote pack {args.pack_name} reported terminal state FAILED")
        if definition_reader and remote_state not in {"COMPLETED", "PAUSED_SLICE"}:
            raise RuntimeError(f"Missing verified definition-reader results for {args.pack_name}")
        succeeded = True
    finally:
        if started and (not args.keep_session or not succeeded):
            stopped = stop_session(colab_bin, session)
            if definition_reader and not stopped:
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
    p_run.add_argument("--include-resume", action="store_true", help="Include resume.pt in downloaded results even on clean exit")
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
