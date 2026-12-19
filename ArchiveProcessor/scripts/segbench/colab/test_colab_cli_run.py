#!/usr/bin/env python3
"""Offline $0 unit tests for colab_cli_run.py (fake google-colab-cli stub)."""
from __future__ import annotations

import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import colab_cli_run
import seg_1c1_runtime as seg_runtime

HERE = Path(__file__).resolve().parent
CLI_RUN = HERE / "colab_cli_run.py"


class ColabCliRunTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.dest = self.root / "ArchiveSuite-Colab"
        self.pack_dir = self.dest / "packs" / "demo-pack"
        self.pack_dir.mkdir(parents=True)
        (self.pack_dir / "candidates.json").write_text('[{"key": "m1", "model": "demo"}]\n')
        self.calls_log = self.root / "colab-calls.log"
        self.fake_results_tar = self.root / "fake-results.tar.gz"
        fake_res_src = self.root / "fake-res-src" / "demo-pack"
        fake_res_src.mkdir(parents=True)
        (fake_res_src / "status.json").write_text('{"state": "done", "done": 3, "total": 3}\n')
        with tarfile.open(self.fake_results_tar, "w:gz") as tf:
            tf.add(fake_res_src, arcname="demo-pack")

        self.stub = self.root / "fake-colab"
        self._write_stub(usage_rc=0, exec_fail_on=None)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def _write_stub(self, usage_rc: int = 0, exec_fail_on: str | None = None) -> None:
        script = f"""#!/usr/bin/env python3
import shutil, sys
from pathlib import Path

args = sys.argv[1:]
with open({str(self.calls_log)!r}, "a") as f:
    f.write(" ".join(args) + "\\n")

cmd = args[0] if args else ""
if cmd == "usage":
    if {usage_rc} != 0:
        sys.stderr.write("OAuth token expired\\n")
        raise SystemExit({usage_rc})
    print("Current balance: 500.00 compute units")
    raise SystemExit(0)
if cmd == "sessions":
    print("[colab] No active sessions found on server.")
    raise SystemExit(0)
if cmd == "download":
    # args: download -s <sess> <remote> <local>
    local_dst = Path(args[-1])
    shutil.copy2({str(self.fake_results_tar)!r}, local_dst)
    raise SystemExit(0)
if cmd == "exec":
    script = Path(args[args.index("-f") + 1])
    if script.name == {exec_fail_on!r}:
        sys.stderr.write("Simulated remote failure\\n")
        raise SystemExit(1)
    source = script.read_text()
    if "UPLOAD_EXTRACT_OK" in source:
        print("UPLOAD_EXTRACT_OK")
    if "UPLOAD_RESULTS_OK" in source:
        print("UPLOAD_RESULTS_OK")
    if "RESULT_CHUNKS:" in source:
        print("RESULT_CHUNKS:1")
raise SystemExit(0)
"""
        self.stub.write_text(script)
        self.stub.chmod(0o755)

    def _run(self, *args: str, env_extra: dict[str, str] | None = None) -> subprocess.CompletedProcess:
        env = dict(os.environ, CLUSTER_COLAB=str(self.stub))
        if env_extra:
            env.update(env_extra)
        return subprocess.run([sys.executable, str(CLI_RUN), *args], capture_output=True, text=True, env=env)

    def test_check_ok_and_fail(self) -> None:
        r = self._run("check")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("500.00 compute units", r.stdout)

        self._write_stub(usage_rc=1)
        r2 = self._run("check")
        self.assertNotEqual(r2.returncode, 0)
        self.assertIn("OAuth token expired", r2.stdout)

    def test_run_full_lifecycle_l4_and_a100(self) -> None:
        r = self._run("run", "demo-pack", "--gpu", "L4", "--dest", str(self.dest))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        calls = self.calls_log.read_text().splitlines()
        self.assertTrue(any(c.startswith("new -s as-demo-pack --gpu L4") and "--high-mem" not in c for c in calls), calls)
        self.assertFalse(any(c.startswith("drivemount ") for c in calls), calls)
        self.assertTrue(any(c.startswith("upload -s as-demo-pack ") for c in calls), calls)
        self.assertTrue(any("--env PACK_NAME=demo-pack --env DRIVE_ROOT=/content/ArchiveSuite-Colab" in c
                            and "run_pack_remote.py" in c for c in calls), calls)
        self.assertTrue(any(c.startswith("download -s as-demo-pack ") for c in calls), calls)
        self.assertEqual(calls[-2:], ["stop -s as-demo-pack", "sessions"], calls)
        self.assertTrue((self.dest / "results" / "demo-pack" / "status.json").is_file())

        # A100 requests High-RAM and mounts Drive when using a Drive pack.
        self.calls_log.unlink()
        r2 = self._run("run", "demo-pack", "--gpu", "A100", "--no-upload", "--no-download",
                       "--drive-root", "/content/drive/MyDrive/ArchiveSuite-Colab", "--dest", str(self.dest))
        self.assertEqual(r2.returncode, 0, r2.stdout + r2.stderr)
        calls2 = self.calls_log.read_text().splitlines()
        self.assertTrue(any("new -s as-demo-pack --gpu A100 --high-mem" == c for c in calls2), calls2)
        self.assertIn("drivemount -s as-demo-pack /content/drive", calls2)

    def test_a_refused_allocation_is_retried_and_other_failures_are_not(self) -> None:
        refused = subprocess.CompletedProcess([], 1, "[colab] Backend returned HTTP 503 while allocating L4.\n", "")
        ok = subprocess.CompletedProcess([], 0, "[colab] Session READY.\n", "")
        sleeps: list[float] = []
        with patch.object(colab_cli_run, "run_cmd", side_effect=[refused, refused, ok]) as rc:
            colab_cli_run.allocate_with_retry(["colab", "new"], sleep=sleeps.append, clock=lambda: 0.0)
        self.assertEqual(rc.call_count, 3)
        self.assertEqual(len(sleeps), 2)

        broken = subprocess.CompletedProcess([], 1, "", "OAuth token expired\n")
        with patch.object(colab_cli_run, "run_cmd", return_value=broken) as rc:
            with self.assertRaises(subprocess.CalledProcessError):
                colab_cli_run.allocate_with_retry(["colab", "new"], sleep=sleeps.append, clock=lambda: 0.0)
        self.assertEqual(rc.call_count, 1)

        ticks = iter(range(0, 100000, 1000))
        with patch.object(colab_cli_run, "run_cmd", return_value=refused) as rc:
            with self.assertRaises(subprocess.CalledProcessError):
                colab_cli_run.allocate_with_retry(["colab", "new"], sleep=lambda s: None, clock=lambda: next(ticks))
        self.assertLess(rc.call_count, 10)

    def test_transient_transport_errors_during_allocation_are_retried(self) -> None:
        ssl_err = subprocess.CompletedProcess(
            [], 1, "", "Caused by SSLError(SSLEOFError(8, '[SSL: UNEXPECTED_EOF_WHILE_READING]'))\n"
        )
        disconnected = subprocess.CompletedProcess([], 1, "", "RemoteDisconnected('Remote end closed connection')\n")
        ok = subprocess.CompletedProcess([], 0, "[colab] Session READY.\n", "")
        sleeps: list[float] = []
        with patch.object(colab_cli_run, "run_cmd", side_effect=[ssl_err, disconnected, ok]) as rc:
            colab_cli_run.allocate_with_retry(["colab", "new"], sleep=sleeps.append, clock=lambda: 0.0)
        self.assertEqual(rc.call_count, 3)
        self.assertEqual(len(sleeps), 2)

    def test_stop_runs_even_on_remote_failure(self) -> None:
        self._write_stub(usage_rc=0, exec_fail_on="run_pack_remote.py")
        r = self._run("run", "demo-pack", "--gpu", "L4", "--dest", str(self.dest))
        self.assertNotEqual(r.returncode, 0)
        calls = self.calls_log.read_text().splitlines()
        self.assertTrue(any(c.startswith("exec ") and "run_pack_remote.py" in c for c in calls), calls)
        self.assertIn("stop -s as-demo-pack", calls)

    def test_run_settles_after_both_extracts_and_retries_only_the_runner(self) -> None:
        args = colab_cli_run.build_parser().parse_args([
            "run", "demo-pack", "--dest", str(self.dest), "--upload-results", "--no-download",
        ])
        events = []
        prologue_error = "    os.chdir('/content')\nRuntimeError: Connection was lost.\n"

        def run(cmd, **kwargs):
            events.append(Path(cmd[-1]).name)
            self.assertEqual(kwargs["timeout"], 9120)
            self.assertTrue(kwargs["capture_stderr"])
            fails = events.count("run_pack_remote.py") < 3
            return subprocess.CompletedProcess(cmd, int(fails), stderr=prologue_error if fails else "")

        with (
            patch.object(colab_cli_run, "find_colab_bin", return_value="colab"),
            patch.object(colab_cli_run, "colab_check", return_value=(True, "ready")),
            patch.object(colab_cli_run, "start_session"),
            patch.object(colab_cli_run, "upload_pack_to_session", side_effect=lambda *args: events.append("pack extracted")),
            patch.object(colab_cli_run, "upload_results_to_session", side_effect=lambda *args: events.append("resume extracted")),
            patch.object(colab_cli_run.time, "sleep", side_effect=events.append),
            patch.object(colab_cli_run, "run_cmd", side_effect=run),
            patch.object(colab_cli_run, "stop_session", side_effect=lambda *args, **kwargs: events.append("stop")),
        ):
            self.assertEqual(colab_cli_run.run_session(args), 0)

        self.assertEqual(events, ["pack extracted", "resume extracted", 5, "run_pack_remote.py",
                                  5, "run_pack_remote.py", 10, "run_pack_remote.py", "stop"])

    def test_remote_startup_retry_limit_and_cutoff(self) -> None:
        cmd = ["colab", "exec", "-f", "run_pack_remote.py"]
        disconnect = "RuntimeError: Connection was lost.\n"
        startup = "os.chdir('/content')\n" + disconnect
        for stderr, elapsed, attempts in ((startup, 1, 3), (startup, 90, 1), (disconnect, 1, 1)):
            with self.subTest(stderr=stderr, elapsed=elapsed):
                failure = subprocess.CompletedProcess(cmd, 1, stderr=stderr)
                times = [0, elapsed] * attempts
                with (
                    patch.object(colab_cli_run, "run_cmd", return_value=failure) as run,
                    patch.object(colab_cli_run.time, "monotonic", side_effect=times),
                    patch.object(colab_cli_run.time, "sleep") as sleep,
                    self.assertRaises(subprocess.CalledProcessError),
                ):
                    colab_cli_run.run_remote_pack(cmd, timeout=300)
                self.assertEqual(run.call_count, attempts)
                self.assertEqual(sleep.call_count, attempts - 1)

    def test_teardown_calls_are_bounded_and_stop_after_timeout(self) -> None:
        args = colab_cli_run.build_parser().parse_args([
            "run", "demo-pack", "--dest", str(self.dest), "--no-upload",
        ])
        for stalled in ("tar", "download", "cleanup"):
            with self.subTest(stalled=stalled):
                calls = []

                def run(cmd, *, timeout, **kwargs):
                    phase = cmd[1]
                    stdout = ""
                    if phase == "exec" and Path(cmd[-1]).name == "step.py":
                        if "RESULT_CHUNKS:" in Path(cmd[-1]).read_text():
                            phase, stdout = "tar", "RESULT_CHUNKS:1\n"
                        else:
                            phase = "cleanup"
                    if phase == "sessions":
                        stdout = "No active sessions found"
                    calls.append(phase)
                    if phase in {"tar", "download", "cleanup"}:
                        self.assertGreater(timeout, 0)
                        self.assertLessEqual(timeout, 180)
                    if phase == stalled:
                        raise subprocess.TimeoutExpired(cmd, timeout)
                    if phase == "download":
                        Path(cmd[-1]).write_bytes(self.fake_results_tar.read_bytes())
                    return subprocess.CompletedProcess(cmd, 0, stdout=stdout)

                with (
                    patch.object(colab_cli_run, "find_colab_bin", return_value="colab"),
                    patch.object(colab_cli_run, "colab_check", return_value=(True, "ready")),
                    patch.object(colab_cli_run.subprocess, "run", side_effect=run),
                    patch.object(colab_cli_run.time, "sleep") as sleep,
                    contextlib.redirect_stderr(io.StringIO()) as stderr,
                ):
                    self.assertEqual(colab_cli_run.run_session(args), 0)
                sleep.assert_not_called()
                phases = ["tar", "download", "cleanup"]
                self.assertEqual(calls, ["new", "exec", *phases[:phases.index(stalled) + 1], "stop", "sessions"])
                self.assertIn("timed out", stderr.getvalue())

    def test_captured_exec_failure_includes_redacted_output_tails(self) -> None:
        captured = subprocess.CalledProcessError(
            7, ["fake-colab", "exec"],
            output="stdout prefix\n" + "a" * 9000 + "\nFinished assembling\n",
            stderr="stderr prefix\n" + "b" * 9000 + "\nProxy failed: colab-runtime-proxy-token=secret\n",
        )
        with patch.object(colab_cli_run, "run_cmd", side_effect=captured):
            with self.assertRaises(subprocess.CalledProcessError) as failure:
                colab_cli_run.exec_code("colab", "demo", "pass", capture=True)

        self.assertEqual(failure.exception.returncode, 7)
        self.assertEqual(failure.exception.cmd, captured.cmd)
        stdout_tail, stderr_tail = str(failure.exception).split("\nColab stdout tail:\n")[1].split(
            "\nColab stderr tail:\n"
        )
        self.assertTrue(stdout_tail.endswith("Finished assembling"))
        self.assertTrue(stderr_tail.endswith("Proxy failed: colab-runtime-proxy-token=[redacted]"))
        self.assertLessEqual(len(stdout_tail), 4096)
        self.assertLessEqual(len(stderr_tail), 4096)

    def test_pack_and_results_extraction_retry_without_reuploading(self) -> None:
        results = self.dest / "results" / "demo-pack"
        results.mkdir(parents=True)
        payload = bytes(range(256)) * 8
        (results / "data.bin").write_bytes(payload)
        (self.pack_dir / "data.bin").write_bytes(payload)

        for kind, upload in (("packs", colab_cli_run.upload_pack_to_session),
                             ("results", colab_cli_run.upload_results_to_session)):
            for interruption in ("assembly", "extraction", "acknowledgment", "missing chunk"):
                with self.subTest(kind=kind, interruption=interruption):
                    content = self.root / f"{kind}-{interruption}"
                    target = content / "ArchiveSuite-Colab" / kind / "demo-pack"
                    target.mkdir(parents=True)
                    (target / "old.txt").touch()
                    uploaded = []

                    def upload_chunk(_bin, _session, chunk):
                        remote_chunk = content / chunk.name
                        if interruption != "missing chunk" or uploaded:
                            remote_chunk.write_bytes(chunk.read_bytes())
                        uploaded.append(remote_chunk)
                        return True

                    original_read_bytes = Path.read_bytes

                    def read_chunk(path):
                        if path == uploaded[1]:
                            raise OSError("interrupted assembling second chunk")
                        return original_read_bytes(path)

                    def run_attempt(cmd, **_kwargs):
                        first = run.call_count == 1
                        code = Path(cmd[-1]).read_text().replace("Path('/content')", f"Path({str(content)!r})")
                        output = io.StringIO()
                        try:
                            with contextlib.redirect_stdout(output), contextlib.ExitStack() as stack:
                                if first and interruption == "assembly":
                                    stack.enter_context(patch.object(Path, "read_bytes", read_chunk))
                                if first and interruption == "extraction":
                                    stack.enter_context(patch.object(tarfile.TarFile, "extractall",
                                                                     side_effect=OSError("extract interrupted")))
                                if not first and interruption == "acknowledgment":
                                    stack.enter_context(patch.object(tarfile.TarFile, "extractall",
                                                                     side_effect=AssertionError("extracted twice")))
                                exec(code, {})
                        except OSError as exc:
                            raise subprocess.CalledProcessError(1, cmd, output.getvalue(), str(exc)) from exc
                        if first and interruption == "acknowledgment":
                            raise subprocess.CalledProcessError(1, cmd, stderr="Proxy disconnected")
                        return subprocess.CompletedProcess(cmd, 0, output.getvalue(), "")

                    with (
                        patch.object(colab_cli_run, "CHUNK_BYTES", 128),
                        patch.object(colab_cli_run, "upload_chunk_via_contents", side_effect=upload_chunk),
                        patch.object(colab_cli_run, "run_cmd", side_effect=run_attempt) as run,
                        patch.object(colab_cli_run.time, "sleep") as sleep,
                    ):
                        args = ("colab", "demo", self.dest, "demo-pack", str(content / "ArchiveSuite-Colab"))
                        if interruption == "missing chunk":
                            with self.assertRaisesRegex(subprocess.CalledProcessError, "Missing uploaded chunk"):
                                upload(*args)
                            self.assertTrue((target / "old.txt").is_file())
                        else:
                            upload(*args)
                            self.assertEqual((target / "data.bin").read_bytes(), payload)
                            self.assertFalse((target / "old.txt").exists())
                            self.assertFalse(any(chunk.exists() for chunk in uploaded))
                            self.assertEqual({p.suffix for p in content.iterdir() if p.is_file()}, {".state"})
                        self.assertGreater(len(uploaded), 1)
                        self.assertEqual(len(set(uploaded)), len(uploaded))
                        self.assertEqual(run.call_count, 2)
                        sleep.assert_called_once_with(2)

    def test_pack_upload_recovers_from_contents_404(self) -> None:
        payload = bytes(range(256)) * 12
        (self.pack_dir / "binary.dat").write_bytes(payload)
        remote_content = self.root / "remote-content"
        remote_content.mkdir()
        remote_root = remote_content / "ArchiveSuite-Colab"

        def exec_in_scratch(_colab_bin, _session, code, **_kwargs):
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                exec(code.replace("Path('/content')", f"Path({str(remote_content)!r})"), {})
            return subprocess.CompletedProcess([], 0, output.getvalue(), "")

        upload_404 = subprocess.CompletedProcess(
            ["colab", "upload", "-s", "demo"], 1,
            "[colab] Upload failed: File or directory not found: content/_up_pk-demo-pack_0000.part\n", "",
        )
        with (
            patch.object(colab_cli_run, "CHUNK_BYTES", 4096),
            patch.object(colab_cli_run, "EXEC_UPLOAD_BYTES", 1024),
            patch.object(colab_cli_run, "run_cmd", return_value=upload_404) as run,
            patch.object(colab_cli_run, "exec_code", side_effect=exec_in_scratch) as remote_exec,
            patch.object(colab_cli_run.time, "sleep"),
        ):
            colab_cli_run.upload_pack_to_session("colab", "demo", self.dest, "demo-pack", str(remote_root))

        run.assert_called_once()
        self.assertEqual(run.call_args.args[0][-1], "content/_up_pk-demo-pack_0000.part")
        self.assertGreater(remote_exec.call_count, 3)
        self.assertEqual((remote_root / "packs" / "demo-pack" / "binary.dat").read_bytes(), payload)
        self.assertEqual(list(remote_content.glob("_up_*")), [])

    def test_upload_pack_failure_does_not_reflush_on_tar_close(self) -> None:
        pack = self.dest / "packs" / "fail-pack"
        pack.mkdir()
        (pack / "binary.dat").write_bytes(b"x" * 10000)
        attempts = 0

        def fail_upload(_bin, _session, _chunk):
            nonlocal attempts
            attempts += 1
            raise subprocess.CalledProcessError(1, ["colab", "upload"])

        with (
            patch.object(colab_cli_run, "CHUNK_BYTES", 4096),
            patch.object(colab_cli_run, "upload_chunk_via_contents", side_effect=fail_upload),
            patch.object(colab_cli_run.time, "sleep"),
            self.assertRaises(subprocess.CalledProcessError),
        ):
            colab_cli_run.upload_pack_to_session("colab", "demo", self.dest, "fail-pack", str(self.root / "remote"))

        self.assertEqual(attempts, 4)

    def test_arm_a_slices_download_and_resume_before_confirmed_teardown(self) -> None:
        name = "seg-1c1-arm-a-20261213"
        staged = self.dest / "packs" / name
        staged.mkdir()
        config = {"mode": "arm-a", "pack_type": "seg-1c1", "model": "pinned", "revision": "rev",
                  "seeds": [41, 47], "splits": {"train": 16}, "train": {"accum": 8, "rank": 16, "lr": 0.0001}}
        (staged / "pack-type.json").write_text(json.dumps(config))
        for source in (HERE / "seg_1c1_runtime.py", HERE / "run_pack_remote.py",
                       HERE.parent / "institutional-compute/train_seg.py"):
            (staged / source.name).write_bytes(source.read_bytes())
        manifest = staged / "freeze.json"
        manifest.write_text(json.dumps({"files": {p.name: seg_runtime.digest(p) for p in staged.iterdir()}}))
        input_id = seg_runtime.digest(manifest)
        remote = self.root / "fake-res-src" / name
        seed = remote / input_id / "seed-41"
        seed.mkdir(parents=True)
        (seed / "resume.pt").write_bytes(b"finished optimizer group 1")
        progress = {"seed": 41, "input_id": input_id, "windows_seen": 8, "step": 1,
                    "sha256": seg_runtime.digest(seed / "resume.pt")}
        seg_runtime.write(seed / "checkpoint.json", progress)
        status = {"seed": 41, "input_id": input_id, "windows_seen": 8, "completed_seeds": [],
                  "state": "PAUSED_SLICE"}
        seg_runtime.write(remote / "run_status.json", status)

        def archive():
            with tarfile.open(self.fake_results_tar, "w:gz") as tf:
                tf.add(remote, arcname=name)

        args = ("run", name, "--dest", str(self.dest), "--gpu", "L4", "--max-wall-s", "9000",
                "--env", "SEG_1C1_MAX_SLICE_SECONDS=7800")
        local = self.dest / "results" / name / input_id / "seed-41"
        archive()
        first = self._run(*args)
        self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
        self.assertEqual((local / "resume.pt").read_bytes(), b"finished optimizer group 1")
        self.assertIn("REMOTE_STATE:PAUSED_SLICE", first.stdout)

        self.calls_log.unlink()
        invalid = self._run(*args)
        self.assertNotEqual(invalid.returncode, 0)
        self.assertFalse(self.calls_log.exists(), "missing --upload-results should fail before Colab")

        # A bad fresh transfer must leave the previous verified checkpoint untouched.
        (seed / "resume.pt").write_bytes(b"corrupted transfer")
        archive()
        failed = self._run(*args, "--upload-results")
        self.assertNotEqual(failed.returncode, 0)
        self.assertEqual((local / "resume.pt").read_bytes(), b"finished optimizer group 1")
        self.assertEqual(self.calls_log.read_text().splitlines()[-2:],
                         ["stop -s as-seg-1c1-arm-a-20261213", "sessions"])

        (seed / "resume.pt").unlink()
        (seed / "checkpoint.json").unlink()
        adapter = seed / "adapter"
        adapter.mkdir()
        for filename in ("adapter_config.json", "adapter_model.safetensors"):
            (adapter / filename).write_bytes(b"adapter fixture")
        seg_runtime.write(seed / "train.json", {
            **config["train"], "model": "pinned", "revision": "rev", "seed": 41, "input_id": input_id,
            "windows": 16, "windows_seen": 16, "device": "cuda", "epochs": 1,
            "adapter_sha256": seg_runtime.inventory(adapter),
        })
        (seed / "train-log.jsonl").write_text('{"step": 2, "loss": 0.5}\n')
        seg_runtime.write(remote / "run_status.json", {**status, "windows_seen": 16, "completed_seeds": [41]})
        archive()
        self.calls_log.unlink()
        resumed = self._run(*args, "--upload-results")
        self.assertEqual(resumed.returncode, 0, resumed.stdout + resumed.stderr)
        self.assertFalse((local / "resume.pt").exists())
        self.assertTrue((local / "train.json").is_file())
        calls = self.calls_log.read_text().splitlines()
        upload = next(i for i, line in enumerate(calls) if "content/_ur_" in line)
        execute = next(i for i, line in enumerate(calls) if "run_pack_remote.py" in line)
        download = next(i for i, line in enumerate(calls) if line.startswith("download "))
        self.assertLess(upload, execute)
        self.assertLess(execute, download)
        self.assertFalse(any(line.startswith("drivemount ") for line in calls))
        self.assertIn("--timeout 9000", calls[execute])
        self.assertEqual(calls[-2:], ["stop -s as-seg-1c1-arm-a-20261213", "sessions"])

    def test_midrun_snapshot_reattach_and_requeue_resume_with_fake_colab(self) -> None:
        remote_fs = self.root / "remote-fs"
        remote_res = remote_fs / "content" / "ArchiveSuite-Colab" / "results" / "demo-pack" / "ext" / "m1" / "results" / "ocr" / "m1"
        local_ocr = self.dest / "results" / "demo-pack" / "ext" / "m1" / "results" / "ocr" / "m1"
        flag_file = self.root / "drop-mode"
        flag_file.write_text("drop")

        fake_bin = self.root / "fake-colab-midrun"
        fake_bin.write_text(
            f"""#!/usr/bin/env python3
import json, shutil, sys, time
from pathlib import Path

args = sys.argv[1:]
with open({str(self.calls_log)!r}, "a") as f:
    f.write(" ".join(args) + "\\n")

cmd = args[0] if args else ""
remote_fs = Path({str(remote_fs)!r})
remote_res = Path({str(remote_res)!r})
local_ocr = Path({str(local_ocr)!r})
mode = Path({str(flag_file)!r}).read_text().strip()

if cmd == "usage":
    print("Current balance: 500.00 compute units")
    raise SystemExit(0)
if cmd == "sessions":
    print("[colab] No active sessions found on server.")
    raise SystemExit(0)
if cmd == "status":
    if mode == "dead":
        print("[colab] Session 'as-demo-pack' not found.", file=sys.stderr)
        raise SystemExit(1)
    print("[as-demo-pack] m-s-demo | Hardware: T4 | Shape: Standard | Variant: GPU | Status: BUSY")
    raise SystemExit(0)
if cmd == "ls":
    rel = args[-1].strip("/")
    target = remote_fs / rel
    if not target.is_dir():
        print(f"[colab] Error: File or directory not found: {{rel}}")
        raise SystemExit(1)
    for child in sorted(target.iterdir(), key=lambda p: (not p.is_dir(), p.name)):
        print(f"{{child.name}}/" if child.is_dir() else child.name)
    raise SystemExit(0)
if cmd == "download":
    rel = args[-2].strip("/")
    local_dst = Path(args[-1])
    src = remote_fs / rel
    if not src.is_file():
        print(f"[colab] Download failed: File or directory not found: {{rel}}")
        raise SystemExit(1)
    shutil.copy2(src, local_dst)
    raise SystemExit(0)
if cmd == "exec":
    script = Path(args[args.index("-f") + 1])
    source = script.read_text()
    if "UPLOAD_EXTRACT_OK" in source:
        print("UPLOAD_EXTRACT_OK")
        raise SystemExit(0)
    if "UPLOAD_RESULTS_OK" in source:
        print("UPLOAD_RESULTS_OK")
        raise SystemExit(0)
    if "RESULT_CHUNKS:" in source:
        if mode in ("drop", "dead"):
            sys.stderr.write("RuntimeError: Connection was lost.\\n")
            raise SystemExit(1)
        print("RESULT_CHUNKS:1")
        raise SystemExit(0)
    if script.name == "run_pack_remote.py":
        remote_res.mkdir(parents=True, exist_ok=True)
        (remote_res / "p001.json").write_text(json.dumps({{"id": "p001", "status": "ok", "raw": "page 1"}}))
        (remote_res / "p002.json").write_text(json.dumps({{"id": "p002", "status": "ok", "raw": "page 2"}}))
        (remote_res / "p003.part").write_text("partial-in-flight")
        (remote_res / "p_corrupt.json").write_text("{{not valid json")
        if mode in ("drop", "dead"):
            # Deterministically wait until the background snapshot thread saves p001 & p002 mid-run.
            deadline = time.monotonic() + 10.0
            while time.monotonic() < deadline:
                if (local_ocr / "p001.json").is_file() and (local_ocr / "p002.json").is_file():
                    break
                time.sleep(0.05)
            (remote_res / "p003.json").write_text(json.dumps({{"id": "p003", "status": "ok", "raw": "page 3"}}))
            sys.stderr.write("RuntimeError: Connection was lost.\\n")
            raise SystemExit(1)
        raise SystemExit(0)
raise SystemExit(0)
"""
        )
        fake_bin.chmod(0o755)

        def run_with_fake(*cli_args: str) -> subprocess.CompletedProcess:
            env = dict(os.environ, CLUSTER_COLAB=str(fake_bin),
                       COLAB_DISCONNECT_POLL_S="0.05", COLAB_DISCONNECT_STALL_S="0.3")
            return subprocess.run([sys.executable, str(CLI_RUN), *cli_args], capture_output=True, text=True, env=env)

        # Run 1: connection drops mid-run; the remote never reports a terminal state, so the post-disconnect
        # wait gives up on a stall; tar download fails; Contents-API snapshots preserve all 3 pages.
        r1 = run_with_fake("run", "demo-pack", "--gpu", "T4", "--dest", str(self.dest), "--snapshot-interval-s", "0.05")
        self.assertNotEqual(r1.returncode, 0)
        self.assertEqual(json.loads((local_ocr / "p001.json").read_text())["raw"], "page 1")
        self.assertEqual(json.loads((local_ocr / "p002.json").read_text())["raw"], "page 2")
        self.assertEqual(json.loads((local_ocr / "p003.json").read_text())["raw"], "page 3")
        self.assertFalse((local_ocr / "p003.part").exists())
        self.assertFalse((local_ocr / "p_corrupt.json").exists())
        self.assertEqual(list(local_ocr.glob("*.snap.tmp")), [])

        calls1 = self.calls_log.read_text().splitlines()
        exec_idx = next(i for i, c in enumerate(calls1) if "run_pack_remote.py" in c)
        status_idx = next(i for i, c in enumerate(calls1) if c == "status -s as-demo-pack")
        stop_idx = next(i for i, c in enumerate(calls1) if c == "stop -s as-demo-pack")
        self.assertLess(exec_idx, status_idx)
        self.assertLess(status_idx, stop_idx)
        self.assertIn("Mid-run snapshot: saved", r1.stdout)
        self.assertIn("Reattached to Colab session 'as-demo-pack' before teardown.", r1.stdout)
        self.assertIn("waiting for the remote pack demo-pack to finish", r1.stdout)
        self.assertIn("Post-disconnect snapshot: ", r1.stdout)
        self.assertIn("giving up on demo-pack", r1.stderr)

        # Run 2: re-queue the same pack WITHOUT passing --upload-results; partial results auto-upload to resume.
        self.calls_log.unlink()
        flag_file.write_text("ok")
        r2 = run_with_fake("run", "demo-pack", "--gpu", "T4", "--dest", str(self.dest), "--no-download",
                           "--snapshot-interval-s", "0")
        self.assertEqual(r2.returncode, 0, r2.stdout + r2.stderr)
        calls2 = self.calls_log.read_text().splitlines()
        ur_idx = next(i for i, c in enumerate(calls2) if "content/_ur_" in c)
        exec2_idx = next(i for i, c in enumerate(calls2) if "run_pack_remote.py" in c)
        self.assertLess(ur_idx, exec2_idx)
        self.assertIn("Found local partial results", r2.stdout)

        # Opt-out: --no-upload-results skips auto-upload even when partial results exist.
        self.calls_log.unlink()
        r3 = run_with_fake("run", "demo-pack", "--gpu", "T4", "--dest", str(self.dest),
                           "--no-upload-results", "--no-download", "--snapshot-interval-s", "0")
        self.assertEqual(r3.returncode, 0, r3.stdout + r3.stderr)
        calls3 = self.calls_log.read_text().splitlines()
        self.assertFalse(any("content/_ur_" in c for c in calls3), calls3)

        # Dead runtime on lost connection: mid-run snapshot pages stay intact and teardown still completes.
        shutil.rmtree(self.dest / "results" / "demo-pack")
        shutil.rmtree(remote_fs)
        self.calls_log.unlink()
        flag_file.write_text("dead")
        r4 = run_with_fake("run", "demo-pack", "--gpu", "T4", "--dest", str(self.dest), "--snapshot-interval-s", "0.05")
        self.assertNotEqual(r4.returncode, 0)
        self.assertTrue((local_ocr / "p001.json").is_file())
        self.assertTrue((local_ocr / "p002.json").is_file())
        calls4 = self.calls_log.read_text().splitlines()
        self.assertIn("status -s as-demo-pack", calls4)
        self.assertIn("stop -s as-demo-pack", calls4)
        self.assertIn("no longer active on server", r4.stderr)

    def test_lost_connection_waits_for_remote_pack_to_finish(self) -> None:
        remote_fs = self.root / "remote-fs"
        remote_pack = remote_fs / "content" / "ArchiveSuite-Colab" / "results" / "demo-pack"
        remote_ocr = remote_pack / "ext" / "m1" / "results" / "ocr" / "m1"
        ls_count = self.root / "ls-count"
        fake_bin = self.root / "fake-colab-continue"
        fake_bin.write_text(
            f"""#!/usr/bin/env python3
import json, shutil, sys, tarfile
from pathlib import Path

args = sys.argv[1:]
with open({str(self.calls_log)!r}, "a") as f:
    f.write(" ".join(args) + "\\n")
cmd = args[0] if args else ""
remote_fs = Path({str(remote_fs)!r})
remote_pack = Path({str(remote_pack)!r})
remote_ocr = Path({str(remote_ocr)!r})
ls_count = Path({str(ls_count)!r})

if cmd == "usage":
    print("Current balance: 500.00 compute units")
elif cmd == "sessions":
    print("[colab] No active sessions found on server.")
elif cmd == "status":
    print("[as-demo-pack] m-s-demo | Hardware: T4 | Shape: Standard | Variant: GPU | Status: BUSY")
elif cmd == "ls":
    n = int(ls_count.read_text()) + 1 if ls_count.exists() else 1
    ls_count.write_text(str(n))
    if n >= 8 and not (remote_ocr / "p002.json").exists():
        # The remote kernel kept working after the websocket dropped.
        (remote_ocr / "p002.json").write_text(json.dumps({{"id": "p002", "status": "ok", "raw": "page 2"}}))
        (remote_pack / "run_status.json").write_text(json.dumps({{"state": "COMPLETED"}}))
    target = remote_fs / args[-1].strip("/")
    if not target.is_dir():
        raise SystemExit(1)
    for child in sorted(target.iterdir(), key=lambda p: (not p.is_dir(), p.name)):
        print(f"{{child.name}}/" if child.is_dir() else child.name)
elif cmd == "download":
    src = remote_fs / args[-2].strip("/")
    if not src.is_file():
        raise SystemExit(1)
    shutil.copy2(src, Path(args[-1]))
elif cmd == "exec":
    script = Path(args[args.index("-f") + 1])
    source = script.read_text()
    if "UPLOAD_EXTRACT_OK" in source:
        print("UPLOAD_EXTRACT_OK")
    elif "RESULT_CHUNKS:" in source:
        with tarfile.open(remote_fs / "content" / "_rs_rs-demo-pack_0000.part", "w:gz") as tf:
            tf.add(remote_pack, arcname="demo-pack")
        print("RESULT_CHUNKS:1")
    elif script.name == "run_pack_remote.py":
        remote_ocr.mkdir(parents=True, exist_ok=True)
        (remote_ocr / "p001.json").write_text(json.dumps({{"id": "p001", "status": "ok", "raw": "page 1"}}))
        (remote_pack / "run_status.json").write_text(json.dumps({{"state": "RUNNING"}}))
        sys.stderr.write("RuntimeError: Connection was lost.\\n")
        raise SystemExit(1)
"""
        )
        fake_bin.chmod(0o755)
        env = dict(os.environ, CLUSTER_COLAB=str(fake_bin),
                   COLAB_DISCONNECT_POLL_S="0.05", COLAB_DISCONNECT_STALL_S="30")
        r = subprocess.run(
            [sys.executable, str(CLI_RUN), "run", "demo-pack", "--gpu", "T4", "--dest", str(self.dest),
             "--snapshot-interval-s", "0", "--no-release"],
            capture_output=True, text=True, env=env, timeout=60,
        )
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("Remote pack demo-pack reached COMPLETED after the lost connection.", r.stdout)
        self.assertIn("Recovered demo-pack in full after the lost connection.", r.stdout)
        local_pack = self.dest / "results" / "demo-pack"
        self.assertEqual(json.loads((local_pack / "run_status.json").read_text())["state"], "COMPLETED")
        local_ocr = local_pack / "ext" / "m1" / "results" / "ocr" / "m1"
        self.assertEqual(json.loads((local_ocr / "p002.json").read_text())["raw"], "page 2")
        calls = self.calls_log.read_text().splitlines()
        self.assertEqual(calls[-2:], ["stop -s as-demo-pack", "sessions"])

    def test_local_results_fingerprint_detects_same_size_status_update(self) -> None:
        res_dir = self.root / "fp-results"
        res_dir.mkdir(parents=True, exist_ok=True)
        status = res_dir / "run_status.json"
        status.write_text(json.dumps({"state": "RUNNING", "steps": 104, "total": 500, "mode": "standalone"}))
        fp1 = colab_cli_run._local_results_fingerprint(res_dir)
        status.write_text(json.dumps({"state": "RUNNING", "steps": 288, "total": 500, "mode": "standalone"}))
        fp2 = colab_cli_run._local_results_fingerprint(res_dir)
        self.assertEqual(fp1[:2], fp2[:2])
        self.assertNotEqual(fp1, fp2)

    def test_definition_reader_recovers_paused_slice_after_lost_connection(self) -> None:
        pack_name = "def-pack"
        pack_dir = self.dest / "packs" / pack_name
        pack_dir.mkdir(parents=True, exist_ok=True)
        (pack_dir / "colab-pack.json").write_text(json.dumps({"pack_type": "note-def-reader"}))
        remote_fs = self.root / "remote-fs"
        remote_pack = remote_fs / "content" / "ArchiveSuite-Colab" / "results" / pack_name
        ls_count = self.root / "ls-count-def"
        fake_bin = self.root / "fake-colab-def-continue"
        fake_bin.write_text(
            f"""#!/usr/bin/env python3
import json, shutil, sys, tarfile
from pathlib import Path

args = sys.argv[1:]
with open({str(self.calls_log)!r}, "a") as f:
    f.write(" ".join(args) + "\\n")
cmd = args[0] if args else ""
remote_fs = Path({str(remote_fs)!r})
remote_pack = Path({str(remote_pack)!r})
ls_count = Path({str(ls_count)!r})

if cmd == "usage":
    print("Current balance: 500.00 compute units")
elif cmd == "sessions":
    print("[colab] No active sessions found on server.")
elif cmd == "status":
    print("[as-def-pack] m-s-demo | Hardware: L4 | Shape: Standard | Variant: GPU | Status: BUSY")
elif cmd == "ls":
    n = int(ls_count.read_text()) + 1 if ls_count.exists() else 1
    ls_count.write_text(str(n))
    if n >= 3:
        (remote_pack / "resume.pt").write_bytes(b"resume-bytes")
        (remote_pack / "run_status.json").write_text(json.dumps({{"state": "PAUSED_SLICE", "steps": 10, "total": 40}}))
    target = remote_fs / args[-1].strip("/")
    if not target.is_dir():
        raise SystemExit(1)
    for child in sorted(target.iterdir(), key=lambda p: (not p.is_dir(), p.name)):
        print(f"{{child.name}}/" if child.is_dir() else child.name)
elif cmd == "download":
    src = remote_fs / args[-2].strip("/")
    if not src.is_file():
        raise SystemExit(1)
    shutil.copy2(src, Path(args[-1]))
elif cmd == "exec":
    script = Path(args[args.index("-f") + 1])
    source = script.read_text()
    if "UPLOAD_EXTRACT_OK" in source:
        print("UPLOAD_EXTRACT_OK")
    elif "RESULT_CHUNKS:" in source:
        with tarfile.open(remote_fs / "content" / "_rs_rs-def-pack_0000.part", "w:gz") as tf:
            tf.add(remote_pack, arcname={pack_name!r})
        print("RESULT_CHUNKS:1")
    elif script.name == "run_pack_remote.py":
        remote_pack.mkdir(parents=True, exist_ok=True)
        (remote_pack / "run_status.json").write_text(json.dumps({{"state": "RUNNING", "steps": 0, "total": 40}}))
        sys.stderr.write("RuntimeError: Connection was lost.\\n")
        raise SystemExit(1)
"""
        )
        fake_bin.chmod(0o755)
        env = {"CLUSTER_COLAB": str(fake_bin), "COLAB_DISCONNECT_POLL_S": "0.05", "COLAB_DISCONNECT_STALL_S": "30"}
        out_buf = io.StringIO()
        real_check_call = colab_cli_run.subprocess.check_call

        def fake_check_call(cmd, *a, **kw):
            if any("note_def_pack.py" in str(part) for part in cmd):
                return 0
            return real_check_call(cmd, *a, **kw)

        with (
            patch.dict(os.environ, env, clear=False),
            patch.object(colab_cli_run, "DISCONNECT_POLL_S", 0.05),
            patch.object(colab_cli_run, "DISCONNECT_STALL_S", 30.0),
            patch.object(colab_cli_run.subprocess, "check_call", side_effect=fake_check_call),
            contextlib.redirect_stdout(out_buf),
        ):
            rc = colab_cli_run.main([
                "run", pack_name, "--gpu", "L4", "--dest", str(self.dest),
                "--max-wall-s", "300", "--env", "W52_MAX_SLICE_SECONDS=120", "--no-release",
            ])
        stdout = out_buf.getvalue()
        self.assertEqual(rc, 0, stdout)
        self.assertIn(f"Remote pack {pack_name} reached PAUSED_SLICE after the lost connection.", stdout)
        self.assertIn(f"Recovered {pack_name} (PAUSED_SLICE) after the lost connection.", stdout)
        self.assertIn("REMOTE_STATE:PAUSED_SLICE", stdout)
        local_pack = self.dest / "results" / pack_name
        self.assertEqual(json.loads((local_pack / "run_status.json").read_text())["state"], "PAUSED_SLICE")
        self.assertEqual((local_pack / "resume.pt").read_bytes(), b"resume-bytes")
        calls = self.calls_log.read_text().splitlines()
        self.assertEqual(calls[-2:], [f"stop -s as-{pack_name}", "sessions"])

    def test_snapshot_is_atomic_incremental_and_clears_stale_error_records(self) -> None:
        remote_fs = self.root / "snap-remote"
        res = remote_fs / "content" / "ArchiveSuite-Colab" / "results" / "demo-pack" / "ext" / "m1"
        ocr = res / "results" / "ocr" / "m1"
        ocr.mkdir(parents=True)
        (res / "status.json").write_text('{"state": "full", "done": 1}\n')
        (ocr / "p001.json").write_text('{"id": "p001", "status": "ok"}\n')
        local_ocr = self.dest / "results" / "demo-pack" / "ext" / "m1" / "results" / "ocr" / "m1"
        local_ocr.mkdir(parents=True)
        (local_ocr / "p001.error.json").write_text('{"id": "p001", "status": "error"}\n')

        downloads: list[str] = []

        def fake_subproc(cmd, **_kwargs):
            if cmd[1] == "ls":
                target = remote_fs / cmd[-1].strip("/")
                if not target.is_dir():
                    return subprocess.CompletedProcess(cmd, 1, "", "not found")
                lines = [f"{p.name}/" if p.is_dir() else p.name for p in sorted(target.iterdir())]
                return subprocess.CompletedProcess(cmd, 0, "\n".join(lines) + "\n", "")
            if cmd[1] == "download":
                rel = cmd[-2].strip("/")
                downloads.append(rel)
                Path(cmd[-1]).write_bytes((remote_fs / rel).read_bytes())
                return subprocess.CompletedProcess(cmd, 0, "", "")
            raise AssertionError(f"Unexpected cmd: {cmd}")

        with patch.object(colab_cli_run.subprocess, "run", side_effect=fake_subproc):
            saved1 = colab_cli_run.snapshot_results_via_contents(
                "colab", "sess", self.dest, "demo-pack", colab_cli_run.DEFAULT_LOCAL_ROOT,
            )
            self.assertEqual(saved1, 2)
            self.assertFalse((local_ocr / "p001.error.json").exists())

            # Corrupt remote status.json on pass 2; existing valid local status.json must survive,
            # and already-verified immutable p001.json must not be re-downloaded.
            downloads.clear()
            (res / "status.json").write_text("{truncated")
            saved2 = colab_cli_run.snapshot_results_via_contents(
                "colab", "sess", self.dest, "demo-pack", colab_cli_run.DEFAULT_LOCAL_ROOT,
            )
            self.assertEqual(saved2, 0)
            self.assertFalse(any(d.endswith("p001.json") for d in downloads), downloads)
            self.assertEqual(
                json.loads((self.dest / "results" / "demo-pack" / "ext" / "m1" / "status.json").read_text())["done"],
                1,
            )
            self.assertEqual(list((self.dest / "results" / "demo-pack").rglob("*.snap.tmp")), [])

    def test_read_remote_status_finds_nested_seed_status(self) -> None:
        res = self.dest / "results" / "seg-1c2-s47"
        seed_dir = res / "seed-47"
        seed_dir.mkdir(parents=True)
        (seed_dir / "run_status.json").write_text('{"state": "COMPLETED"}\n')
        self.assertEqual(colab_cli_run.read_remote_status(res), "COMPLETED")
        self.assertEqual(colab_cli_run._find_remote_status_path(res), seed_dir / "run_status.json")


if __name__ == "__main__":
    unittest.main()
