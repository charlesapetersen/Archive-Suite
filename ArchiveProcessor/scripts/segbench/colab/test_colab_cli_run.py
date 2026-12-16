#!/usr/bin/env python3
"""Offline $0 unit tests for colab_cli_run.py (fake google-colab-cli stub)."""
from __future__ import annotations

import contextlib
import io
import json
import os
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


if __name__ == "__main__":
    unittest.main()
