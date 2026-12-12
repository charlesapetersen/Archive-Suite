from __future__ import annotations

import hashlib
import io
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
from zipfile import ZipFile

import rolling
import rolling_remote


def page(index, *, kind="typewritten"):
    data = b"\xff\xd8\xff" + str(index).encode()
    return {"sha256": hashlib.sha256(data).hexdigest(), "image": data, "kind": kind}


class Runtime(rolling.LocalTransport):
    cluster = "Simulated runtime"

    def __init__(self, read=lambda *args: "Page text", *, reserve=1, cost=0.5):
        super().__init__(read)
        self.history = []
        self.active = 0
        self.balance = 50
        self.reservation_cost = reserve
        self.cost = cost
        self.fail_start = False
        self.fail_stop = False
        self.capacity_refusals = 0

    def usage(self):
        return rolling.Usage(self.balance, self.active, self.active)

    def reserve(self, route, count):
        return self.reservation_cost

    def start(self, session, route, deadline):
        self.history.append(("start", session, route))
        if self.capacity_refusals:
            self.capacity_refusals -= 1
            raise rolling.CapacityUnavailable("No capacity")
        self.active = 1
        if self.fail_start:
            raise rolling.RollingError("Startup failed")

    def stop(self, session):
        self.history.append(("stop", session))
        if self.fail_stop:
            raise rolling.RollingError("Teardown unavailable")
        self.balance -= self.cost
        self.active = 0
        return self.usage()


class FailingRuntime(Runtime):
    """Report scripted page failures the way the remote worker does: hash and status only."""

    def __init__(self, failures):
        super().__init__()
        self.failures = {key: list(reasons) for key, reasons in failures.items()}

    def process(self, runtime, route, archive, keys, accept):
        with ZipFile(archive) as bundle:
            for sha in keys:
                bundle.read(sha + ".jpg")
                reasons = self.failures.get((sha, route))
                if reasons:
                    accept({"sha256": sha, "failed": reasons.pop(0)})
                else:
                    accept({"sha256": sha, "text": "Page text", "route": route,
                            "cluster": self.cluster, "model": self.model(route)})


class RollingTest(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.state = Path(self.scratch.name) / "private"

    def test_phase1_reads_broadsheets_whole_on_the_hard_route(self):
        self.assertEqual(rolling.route_for({"kind": "newspapers"}), "hard")
        self.assertEqual(rolling.route_for({"route": "broadsheet", "sha256": "a" * 64}), "hard")
        self.assertEqual(rolling.fold_routes({"routine": 5, "hard": 2, "broadsheet": 1}), {"routine": 5, "hard": 3})

    @patch.dict(rolling.PHASE1_FOLD, clear=True)
    def test_routing(self):
        self.assertEqual(rolling.route_for({"kind": "newspapers"}), "broadsheet")
        self.assertEqual(rolling.route_for({"kind": "handwritten"}), "hard")
        self.assertEqual(rolling.route_for({"kind": "mixed", "confidence": 0.79}), "hard")
        self.assertEqual(rolling.route_for({"kind": "mixed", "confidence": 0.81}), "routine")
        self.assertEqual(rolling.route_for({"kind": None}), "hard")

    def test_pack_contains_only_hash_names_and_is_bounded(self):
        pages = [page(i) for i in range(4)]
        archive = Path(self.scratch.name) / "upload.zip"
        batches = rolling.packs(((p, p["image"]) for p in pages), archive, max_pages=5000, max_bytes=600)
        for keys in batches:
            self.assertEqual(len(keys), 2)
            self.assertLessEqual(archive.stat().st_size, 600)
            with ZipFile(archive) as bundle:
                self.assertEqual(bundle.namelist(), [sha + ".jpg" for sha in keys])
                for sha in keys:
                    self.assertEqual(hashlib.sha256(bundle.read(sha + ".jpg")).hexdigest(), sha)

    def test_resume_after_partial_result_and_torn_tail(self):
        pages = [page(i) for i in range(3)]
        visited = []

        def read(sha, image, route):
            visited.append(sha)
            if sha == pages[1]["sha256"] and len(visited) == 2:
                raise RuntimeError("Injected reading error")
            return "Page text"

        runtime = Runtime(read)
        with self.assertRaisesRegex(RuntimeError, "Injected"):
            rolling.run_pages(pages, self.state, runtime)
        self.assertEqual([event[0] for event in runtime.history], ["start", "stop"])
        journal = self.state / "transcripts.jsonl"
        with journal.open("ab") as file:
            file.write(b'{"sha')
        result = rolling.run_pages(pages, self.state, runtime)
        self.assertEqual(list(result), [p["sha256"] for p in pages])
        self.assertEqual(visited.count(pages[0]["sha256"]), 1)
        snapshot = journal.read_bytes()
        self.assertEqual(rolling.run_pages(pages, self.state, runtime), result)
        self.assertEqual(journal.read_bytes(), snapshot)
        self.assertEqual([event[0] for event in runtime.history], ["start", "stop", "start", "stop"])

    def test_runtime_closed_even_when_start_fails(self):
        runtime = Runtime()
        runtime.fail_start = True
        with self.assertRaisesRegex(rolling.RollingError, "Startup failed"):
            rolling.run_pages([page(1)], self.state, runtime)
        self.assertEqual([event[0] for event in runtime.history], ["start", "stop"])
        self.assertEqual(runtime.history[0][1], runtime.history[1][1])

    def test_capacity_refusal_waits_and_requests_a_fresh_runtime(self):
        runtime = Runtime()
        runtime.capacity_refusals = 2
        with patch.object(rolling, "CAPACITY_WAITS", (0, 0, 0)):
            result = rolling.run_pages([page(1)], self.state, runtime)
        self.assertEqual(list(result), [page(1)["sha256"]])
        self.assertEqual([event[0] for event in runtime.history], ["start", "stop"] * 3)
        self.assertEqual(len({event[1] for event in runtime.history}), 3)
        rows = [json.loads(line) for line in (self.state / "usage.jsonl").read_text().splitlines()]
        settled = [row for row in rows if "charge" in row]
        self.assertEqual([row.get("unassigned", False) for row in settled], [True, True, False])
        self.assertEqual([row["variableSeconds"] for row in settled[:2]], [0.0, 0.0])

    def test_capacity_refusals_stop_after_the_last_wait(self):
        runtime = Runtime()
        runtime.capacity_refusals = 5
        with patch.object(rolling, "CAPACITY_WAITS", (0, 0)):
            with self.assertRaises(rolling.CapacityUnavailable):
                rolling.run_pages([page(1)], self.state, runtime)
        self.assertEqual([event[0] for event in runtime.history], ["start", "stop"] * 3)
        self.assertEqual(runtime.active, 0)

    def test_cli_reports_wrapped_capacity_refusal(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        refused = subprocess.CompletedProcess([], 1, "", "ColabRequestError: Failed to issue request POST\n"
                                              "https://colab.research.google.com/tun/m/assign?variant=GPU: Service\n"
                                              "Unavailable\n")
        with patch.object(rolling.subprocess, "run", return_value=refused):
            with self.assertRaises(rolling.CapacityUnavailable):
                transport._call("new", "-s", "as-w49-owned", "--gpu", "L4")
            with self.assertRaises(rolling.RollingError) as other:
                transport._call("exec", "-s", "as-w49-owned")
        self.assertNotIsInstance(other.exception, rolling.CapacityUnavailable)

    def test_journal_only_ocr_refuses_missing_pages_before_reserving_or_connecting(self):
        transport = rolling.ColabTransport(self.state, journal_only=True)
        with patch.object(rolling.subprocess, "run") as run:
            with self.assertRaisesRegex(rolling.RollingError, "requires completed Colab work"):
                rolling.run_pages([page(1)], self.state, transport)
        run.assert_not_called()
        self.assertEqual((self.state / "usage.jsonl").read_bytes(), b"")

    def test_reader_serving_report_retries_without_restarting_the_reader(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        deadline = time.monotonic() + 600
        reply = 'W49_SERVING {"profile":"fp8-weights-32"}\nW49_REMOTE_OK'
        with patch.object(transport, "run_job") as job, patch.object(
            transport, "execute", side_effect=[rolling.RollingError("exec timed out"), reply]
        ) as execute:
            self.assertEqual(transport.start_reader("session", "Reader()", "reader", deadline),
                             {"profile": "fp8-weights-32"})
        job.assert_called_once()
        self.assertEqual(execute.call_count, 2)
        first, second = execute.call_args_list
        self.assertEqual(first, second)

    def test_cli_0_8_1_capacity_messages_are_refusals(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        for text in (
            "[colab] Backend returned HTTP 503 while allocating L4 GPU. If this is a newly entitled or\n"
            "first-time Colab account, open https://colab.research.google.com/ once ...",
            "[colab] Allocation refused (precondition failed). This can mean too many active\nsessions, ...",
        ):
            refused = subprocess.CompletedProcess([], 1, "", text)
            with patch.object(rolling.subprocess, "run", return_value=refused), \
                    self.assertRaises(rolling.CapacityUnavailable):
                transport._call("new", "-s", "as-w49-owned", "--gpu", "L4")
        rejected = subprocess.CompletedProcess([], 1, "", "[colab] Backend rejected accelerator 'L4'.")
        with patch.object(rolling.subprocess, "run", return_value=rejected), \
                self.assertRaises(rolling.RollingError) as other:
            transport._call("new", "-s", "as-w49-owned", "--gpu", "L4")
        self.assertNotIsInstance(other.exception, rolling.CapacityUnavailable)
        self.assertIn("Backend rejected accelerator", (transport.state / "remote-errors.log").read_text())

    def test_stop_on_sigterm(self):
        def read(*args):
            os.kill(os.getpid(), signal.SIGTERM)

        runtime = Runtime(read)
        previous_mask = signal.pthread_sigmask(signal.SIG_BLOCK, (signal.SIGTERM,))
        try:
            with self.assertRaises(KeyboardInterrupt):
                rolling.run_pages([page(1)], self.state, runtime)
            self.assertIn(signal.SIGTERM, signal.pthread_sigmask(signal.SIG_BLOCK, ()))
        finally:
            if signal.SIGTERM in signal.sigpending():
                signal.sigwait((signal.SIGTERM,))
            signal.pthread_sigmask(signal.SIG_SETMASK, previous_mask)
        self.assertEqual([event[0] for event in runtime.history], ["start", "stop"])

    def test_failed_stop_retains_reservation_and_reuses_exact_session(self):
        runtime = Runtime()
        runtime.fail_stop = True
        inputs = [page(1)]
        with self.assertRaisesRegex(rolling.RollingError, "Teardown unavailable"):
            rolling.run_pages(inputs, self.state, runtime)
        runtime.fail_stop = False
        rolling.run_pages(inputs, self.state, runtime)
        self.assertEqual([event[0] for event in runtime.history], ["start", "stop", "stop"])
        self.assertEqual(len({event[1] for event in runtime.history}), 1)
        rows = [json.loads(line) for line in (self.state / "usage.jsonl").read_bytes().splitlines()]
        self.assertGreaterEqual(rows[1]["charge"], rows[0]["reserve"])

    def test_budget_persists_across_metadata_and_ocr(self):
        runtime = Runtime(reserve=1, cost=0.5)
        with rolling.metered_session(self.state, runtime, "metadata-l4", 1, cap=1.50):
            pass
        with self.assertRaisesRegex(rolling.RollingError, "allowance"):
            rolling.run_pages([page(1)], self.state, runtime, cap=1.50)
        self.assertEqual([event[0] for event in runtime.history], ["start", "stop"])

    def test_stop_before_another_batch_after_budget_hit(self):
        runtime = Runtime(reserve=1, cost=0.6)
        with self.assertRaisesRegex(rolling.RollingError, "allowance"):
            rolling.run_pages([page(1), page(2)], self.state, runtime, max_pages=1, cap=1.5)
        self.assertEqual([event[0] for event in runtime.history], ["start", "stop"])
        self.assertEqual(len((self.state / "transcripts.jsonl").read_bytes().splitlines()), 1)

    def test_active_colab_assignment_blocks_new_runtime(self):
        runtime = Runtime()
        runtime.active = 1
        with self.assertRaisesRegex(rolling.RollingError, "active runtime"):
            rolling.run_pages([page(1)], self.state, runtime)
        self.assertFalse(runtime.history)

    def test_bad_hash_and_unexpected_results_are_refused(self):
        runtime = Runtime()
        a = page(1)
        a["image"] = page(2)["image"]
        with self.assertRaisesRegex(rolling.RollingError, "changed"):
            rolling.run_pages([a], self.state, runtime)
        self.assertFalse(runtime.history)

        class WrongResult(Runtime):
            def process(self, runtime, route, archive, keys, accept):
                accept({"sha256": page(3)["sha256"], "text": "Wrong page"})

        with self.assertRaisesRegex(rolling.RollingError, "unexpected"):
            rolling.run_pages([page(1)], self.state, WrongResult())

    def test_git_state_and_symlink_checkpoints_are_rejected(self):
        worktree = Path(self.scratch.name) / "worktree"
        worktree.mkdir()
        (worktree / ".git").write_text("gitdir: example")
        with self.assertRaisesRegex(rolling.RollingError, "outside Git"):
            rolling.run_pages([], worktree / "private", Runtime())
        self.state.mkdir(mode=0o700)
        original = Path(self.scratch.name) / "original"
        original.write_bytes(b"scratch source")
        (self.state / "transcripts.jsonl").symlink_to(original)
        with self.assertRaises(OSError):
            rolling.run_pages([], self.state, Runtime())
        self.assertEqual(original.read_bytes(), b"scratch source")

    def test_parse_cli_meter(self):
        self.assertEqual(
            rolling.parse_usage("Current balance: 88.21 compute units\nUsage rate: 1.62/hr\nActive assignments: 1\n"),
            rolling.Usage(88.21, 1.62, 1),
        )
        with self.assertRaises(rolling.RollingError):
            rolling.parse_usage("unavailable")

    def test_cli_teardown_does_not_accept_unconfirmed_stop(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        calls = []

        def call(*args, **kwargs):
            calls.append(args)
            if args[0] == "usage":
                return "Current balance: 25.00 compute units\nUsage rate: 1.60/hr\nActive assignments: 1\n"
            return "[colab] Session terminated."

        transport._call = call
        with self.assertRaisesRegex(rolling.RollingError, "could not be verified"):
            transport.stop("as-w49-owned")
        self.assertEqual(calls, [("stop", "-s", "as-w49-owned"), ("usage",)] * 2)

    def test_cli_teardown_settles_a_runtime_already_released(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        calls = []

        def call(*args, **kwargs):
            calls.append(args)
            if args[0] == "stop":
                raise rolling.RollingError("Colab stop failed (exit 1)")
            return "Current balance: 25.00 compute units\nUsage rate: 0.00/hr\nActive assignments: 0\n"

        transport._call = call
        self.assertEqual(transport.stop("as-w49-gone"), rolling.Usage(25.0, 0.0, 0))
        self.assertEqual(calls, [("stop", "-s", "as-w49-gone"), ("usage",)])

    def test_download_imports_complete_lines_before_torn_remote_row(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        accepted = []
        row = {"sha256": page(7)["sha256"], "text": "Scratch"}

        def download(session, name, target, deadline):
            target.write_bytes(json.dumps(row).encode() + b'\n{"sha')

        transport.download = download
        transport._harvest("as-w49-owned", "w49-results-0.jsonl", self.state, accepted.append, time.monotonic() + 5)
        self.assertEqual(accepted, [row])
        self.assertFalse((self.state / "w49-results-0.jsonl").exists())


    def test_runtime_creation_arms_watchdog_for_exact_hardware(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        calls = []

        def call(*args, **kwargs):
            calls.append(args)
            if args[0] == "usage":
                return "Current balance: 49.99 compute units\nUsage rate: 2.73/hr\nActive assignments: 1\n"
            if args[0] == "exec":
                code = kwargs["input"]
                compile(code, "<simulated Colab watchdog>", "exec")
                self.assertIn("runtime.unassign", code)
                self.assertIn("TBE_RUNTIME_ADDR", code)
                self.assertIn("expected = 'L4'", code)
                return "W49_REMOTE_OK\n"
            return "[colab] Session READY.\n"

        transport._call = call
        transport.start("as-w49-owned", "hard", time.monotonic() + 100)
        self.assertEqual(calls[0], ("new", "-s", "as-w49-owned", "--gpu", "L4"))
        self.assertEqual([item[0] for item in calls], ["new", "usage", "exec"])

    def test_a_cold_kernel_watchdog_exec_is_retried(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        calls = []

        def call(*args, **kwargs):
            calls.append(args[0])
            if args[0] == "usage":
                return "Current balance: 49.99 compute units\nUsage rate: 2.73/hr\nActive assignments: 1\n"
            if args[0] == "exec":
                self.assertEqual(kwargs["timeout"], 180)
                if calls.count("exec") < 3:
                    raise rolling.RollingError("Colab exec was unavailable or exceeded its time limit")
                return "W49_REMOTE_OK\n"
            return "[colab] Session READY.\n"

        transport._call = call
        transport.start("as-w49-owned", "hard", time.monotonic() + 1000)
        self.assertEqual(calls, ["new", "usage", "exec", "exec", "exec"])
        calls.clear()
        with self.assertRaises(rolling.RollingError):
            transport._call = lambda *a, **k: (calls.append(a[0]), (_ for _ in ()).throw(rolling.RollingError("x")))[1]
            transport._watchdog("as-w49-owned", "L4", time.monotonic() + 1000)
        self.assertEqual(calls, ["exec", "exec", "exec"])

    def test_remote_worker_reports_a_failed_page_and_keeps_reading(self):
        folder = Path(self.scratch.name)
        pages = [page(i) for i in range(4)]
        with ZipFile(folder / "w49-images.zip", "w") as bundle:
            for item in pages:
                bundle.writestr(item["sha256"] + ".jpg", item["image"])

        class FakeReader:
            def read(self, source, timeout):
                if source == pages[1]["image"]:
                    raise RuntimeError("Injected worker error")
                if source == pages[2]["image"]:
                    return None, {"status": "failed", "error": "ImportError('doclayout')"}
                return {"parsed": {"text": "Scratch text"}}, {"status": "ok"}

        worker = rolling_remote.Reader.__new__(rolling_remote.Reader)
        worker.route = "routine"
        worker.model = "Offline model"
        worker.reader = FakeReader()
        # The Mac starts the batch on a kernel thread and polls it; the poll prints the reader's notes.
        with patch.object(rolling_remote, "RUNTIME_ROOT", folder), patch("sys.stdout", new=io.StringIO()) as out:
            job = rolling_remote.Job()
            job.start(lambda: worker.process([item["sha256"] for item in pages], "w49-results-0.jsonl"))
            job.wait(30)
        self.assertEqual(out.getvalue().splitlines()[-2:], ["W49_JOB_DONE", "W49_REMOTE_OK"])
        saved = {row["sha256"]: row for row in map(json.loads, (folder / "w49-results-0.jsonl").read_bytes().splitlines())}
        self.assertEqual(saved[pages[1]["sha256"]], {"sha256": pages[1]["sha256"], "failed": "exception"})
        self.assertEqual(saved[pages[2]["sha256"]], {"sha256": pages[2]["sha256"], "failed": "failed"})
        self.assertIn("W49_PAGE_FAILED failed: ImportError('doclayout')", out.getvalue())
        self.assertIn("W49_PAGE_FAILED exception: RuntimeError", out.getvalue())
        self.assertNotIn("Injected", out.getvalue())
        self.assertEqual(saved[pages[3]["sha256"]]["text"], "Scratch text")

    def test_remote_job_reports_a_failure_and_refuses_a_second_start(self):
        job = rolling_remote.Job()
        gate = __import__("threading").Event()
        job.start(gate.wait)
        with self.assertRaisesRegex(RuntimeError, "already running"):
            job.start(lambda: None)
        with patch("sys.stdout", new=io.StringIO()) as out:
            job.wait(0)
        self.assertEqual(out.getvalue().splitlines(), ["W49_JOB_RUNNING", "W49_REMOTE_OK"])
        gate.set()
        with patch("sys.stdout", new=io.StringIO()):
            job.wait(30)
        # A retried start with the job's token is a no-op; a new token while one runs is refused.
        gate.clear()
        job.start(gate.wait, "token-1")
        job.start(gate.wait, "token-1")
        with self.assertRaisesRegex(RuntimeError, "already running"):
            job.start(gate.wait, "token-2")
        gate.set()
        with patch("sys.stdout", new=io.StringIO()):
            job.wait(30)

        def broken():
            raise ValueError("pack member missing")
        job.start(broken)
        with patch("sys.stdout", new=io.StringIO()) as out:
            job.wait(30)
        self.assertEqual(out.getvalue().splitlines()[-2:], ["W49_JOB_FAILED ValueError", "W49_REMOTE_OK"])

    def test_transport_polls_a_job_and_retries_a_lost_poll(self):
        transport = rolling.ColabTransport.__new__(rolling.ColabTransport)
        replies = iter([RuntimeError, "W49_JOB_RUNNING\nW49_REMOTE_OK", rolling.RollingError("lost"),
                        "W49_PAGE_FAILED unparsed: x\nW49_JOB_DONE\nW49_REMOTE_OK"])
        sent = []

        def execute(session, code, deadline, *, limit=1800):
            sent.append(code)
            reply = next(replies)
            if reply is RuntimeError:
                return "W49_REMOTE_OK"
            if isinstance(reply, Exception):
                raise reply
            return reply
        transport.execute = execute
        output = transport.run_job("as-w49-owned", "w49_reader.process([], 'w49-results-0.jsonl')",
                                   time.monotonic() + 600, limit=600)
        self.assertIn("W49_JOB_DONE", output)
        self.assertIn("JOB.start(lambda: w49_reader.process", sent[0])
        self.assertEqual(len(sent), 4)
        transport.state = rolling.private_state(self.state)
        transport.execute = lambda *args, **kwargs: "Traceback: KeyError\nW49_JOB_FAILED KeyError\nW49_REMOTE_OK"
        with self.assertRaisesRegex(rolling.RollingError, "remote job failed"):
            transport.run_job("as-w49-owned", "None", time.monotonic() + 600, limit=600)
        self.assertIn("Traceback: KeyError", (self.state / "remote-errors.log").read_text())

    def test_pack_join_runs_as_a_polled_job_that_a_lost_start_reply_does_not_repeat(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        content = Path(scratch.name) / "content"
        content.mkdir()
        with ZipFile(content / "w49-support.zip", "w") as support:
            support.write(Path(rolling.__file__).with_name("rolling_remote.py"), "rolling_remote.py")
        for index, part in enumerate((b"first ", b"second")):
            (content / f"w49-part-{index}").write_bytes(part)
        archive = Path(scratch.name) / "pack.zip"
        archive.write_bytes(b"x")
        transport = rolling.ColabTransport.__new__(rolling.ColabTransport)
        transport.profile, sent = None, []
        sys_path = list(sys.path)
        self.addCleanup(lambda: (sys.path.__setitem__(slice(None), sys_path), sys.modules.pop("rolling_remote", None)))
        sys.modules.pop("rolling_remote", None)

        def execute(session, code, deadline, *, limit=1800):
            sent.append(limit)
            code = code.replace("/content", str(content))
            with patch("sys.stdout", new=io.StringIO()) as out:
                exec(code, {})
            if len(sent) == 1:
                raise rolling.RollingError("lost reply")  # The job started; the Mac retries with the same token.
            return out.getvalue()
        transport.execute = execute
        transport.upload_support = lambda *args: None
        transport.upload_parts = lambda *args: 2
        transport.start_reader = lambda *args: (_ for _ in ()).throw(RuntimeError("stop after the join"))
        runtime = rolling.MeteredRuntime("as-w49-owned", time.monotonic() + 600)
        with self.assertRaisesRegex(RuntimeError, "stop after the join"):
            transport.process(runtime, "routine", archive, [], lambda row: None)
        self.assertEqual((content / "w49-images.zip").read_bytes(), b"first second")
        self.assertFalse(any(content.glob("w49-part-*")))
        self.assertTrue(all(limit <= 120 for limit in sent))

    def test_page_failure_reasons_are_kept_after_a_confirmed_batch(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        transport._call = lambda *args, **kwargs: "W49_PAGE_FAILED failed: ImportError('x')\nW49_REMOTE_OK\n"
        transport.execute("as-w49-owned", "pass", time.monotonic() + 100)
        self.assertIn("ImportError('x')", (transport.state / "remote-errors.log").read_text())

    def test_remote_worker_stops_on_an_integrity_error(self):
        folder = Path(self.scratch.name)
        item = page(1)
        with ZipFile(folder / "w49-images.zip", "w") as bundle:
            bundle.writestr(item["sha256"] + ".jpg", b"altered")
        worker = rolling_remote.Reader.__new__(rolling_remote.Reader)
        worker.reader = None
        with patch.object(rolling_remote, "RUNTIME_ROOT", folder), self.assertRaisesRegex(ValueError, "SHA-256"):
            worker.process([item["sha256"]], "w49-results-0.jsonl")

    def test_remote_worker_stops_when_the_server_stops_answering(self):
        folder = Path(self.scratch.name)
        pages = [page(i) for i in range(5)]
        with ZipFile(folder / "w49-images.zip", "w") as bundle:
            for item in pages[:4]:
                bundle.writestr(item["sha256"] + ".jpg", item["image"])

        class DeadServer:
            def read(self, source, timeout):
                return None, {"status": "error"}

        worker = rolling_remote.Reader.__new__(rolling_remote.Reader)
        worker.route, worker.model, worker.reader = "routine", "Offline model", DeadServer()
        with patch.object(rolling_remote, "RUNTIME_ROOT", folder), \
                self.assertRaisesRegex(RuntimeError, "stopped answering"):
            worker.process([item["sha256"] for item in pages[:4]], "w49-results-0.jsonl")
        # No page is charged a failed attempt for the server's outage.
        self.assertEqual((folder / "w49-results-0.jsonl").read_bytes(), b"")
        with patch.object(rolling_remote, "RUNTIME_ROOT", folder), self.assertRaises(KeyError):
            worker.process([pages[4]["sha256"]], "w49-results-1.jsonl")

    def test_remote_worker_keeps_reading_past_slow_pages(self):
        folder = Path(self.scratch.name)
        pages = [page(i) for i in range(5)]
        with ZipFile(folder / "w49-images.zip", "w") as bundle:
            for item in pages:
                bundle.writestr(item["sha256"] + ".jpg", item["image"])

        class SlowServer:
            def read(self, source, timeout):
                if source == pages[4]["image"]:
                    return {"parsed": {"text": "Page text"}}, {"status": "ok"}
                return None, {"status": "error", "error": "TimeoutError('stream ran past 300 s')"}

        worker = rolling_remote.Reader.__new__(rolling_remote.Reader)
        worker.route, worker.model, worker.reader = "routine", "Offline model", SlowServer()
        with patch.object(rolling_remote, "RUNTIME_ROOT", folder):
            worker.process([item["sha256"] for item in pages], "w49-results-0.jsonl")
        rows = [json.loads(line) for line in (folder / "w49-results-0.jsonl").read_text().splitlines()]
        self.assertEqual(sorted(row.get("failed", "") for row in rows), ["", "timeout", "timeout", "timeout", "timeout"])
        # A slow page gets one more try in a later batch before it is given up.
        self.assertFalse(rolling.exhausted(["timeout"]))
        self.assertTrue(rolling.exhausted(["timeout", "timeout"]))

    @patch.dict(rolling.PHASE1_FOLD, clear=True)
    def test_failed_broadsheet_page_escalates_to_hard_in_the_same_run(self):
        pages = [page(0, kind="broadsheet"), page(1, kind="broadsheet"), page(2)]
        runtime = FailingRuntime({(pages[1]["sha256"], "broadsheet"): ["loop"]})
        result = rolling.run_pages(pages, self.state, runtime)
        self.assertEqual(result[pages[1]["sha256"]]["route"], "hard")
        self.assertEqual(result[pages[0]["sha256"]]["route"], "broadsheet")
        self.assertEqual([event[2] for event in runtime.history if event[0] == "start"],
                         ["routine", "broadsheet", "hard"])
        failures = [json.loads(line) for line in (self.state / "failures.jsonl").read_bytes().splitlines()]
        self.assertEqual(failures, [{"sha256": pages[1]["sha256"], "route": "broadsheet", "model": "Local scratch OCR",
                                     "cluster": runtime.cluster, "failed": "loop"}])
        self.assertNotIn("text", failures[0])
        # The resumed run accepts the escalated transcript and starts nothing.
        self.assertEqual(rolling.run_pages(pages, self.state, runtime), result)
        self.assertEqual(len(runtime.history), 6)

    def test_routine_page_the_l4_reader_cannot_read_is_recorded_not_escalated(self):
        # Owner, 2026-12-10: L4/T4 models only, and a page the reader cannot read is recorded, not escalated.
        pages = [page(0), page(1)]
        runtime = FailingRuntime({(pages[1]["sha256"], "routine"): ["unparsed"]})
        result = rolling.run_pages(pages, self.state, runtime)
        self.assertEqual(result[pages[1]["sha256"]], {
            "sha256": pages[1]["sha256"], "text": "", "route": "routine", "model": "Local scratch OCR",
            "cluster": runtime.cluster, "unreadable": "unparsed"})
        self.assertEqual([event[2] for event in runtime.history if event[0] == "start"], ["routine"])
        self.assertEqual(rolling.run_pages(pages, self.state, runtime), result)
        self.assertEqual(len(runtime.history), 2)

    def test_hard_route_runs_on_an_l4_with_the_routine_model(self):
        self.assertEqual(rolling.ROUTES["hard"].gpu, "L4")
        self.assertEqual(rolling.ROUTES["hard"].model, rolling.ROUTES["routine"].model)
        self.assertEqual({route.gpu for route in rolling.RUNTIME_ROUTES.values()}, {"L4"})
        self.assertEqual(set(rolling.RUNTIME_ROUTES), {"routine", "hard", "broadsheet", "metadata-l4", "probe-l4"})

    def test_transient_failure_retries_the_same_route_once(self):
        pages = [page(1)]
        sha = pages[0]["sha256"]
        runtime = FailingRuntime({(sha, "routine"): ["error"]})
        with self.assertRaisesRegex(rolling.RollingError, r"1 pages have no transcript yet \(error 1\)"):
            rolling.run_pages(pages, self.state, runtime)
        self.assertEqual(rolling.run_pages(pages, self.state, runtime)[sha]["route"], "routine")
        runtime = FailingRuntime({(sha, "routine"): ["error", "exception"]})
        other = Path(self.scratch.name) / "other"
        with self.assertRaises(rolling.RollingError):
            rolling.run_pages(pages, other, runtime)
        self.assertEqual(rolling.run_pages(pages, other, runtime)[sha]["unreadable"], "exception")

    def test_page_the_hard_route_cannot_read_is_recorded_and_not_resubmitted(self):
        pages = [page(1, kind="handwritten"), page(2)]
        runtime = FailingRuntime({(pages[0]["sha256"], "hard"): ["blank"]})
        first = rolling.run_pages(pages, self.state, runtime)
        self.assertEqual(first[pages[0]["sha256"]]["unreadable"], "blank")
        self.assertEqual(first[pages[0]["sha256"]]["text"], "")
        starts = len(runtime.history)
        self.assertEqual(rolling.run_pages(pages, self.state, runtime), first)
        self.assertEqual(len(runtime.history), starts)
        transcripts = (self.state / "transcripts.jsonl").read_bytes().splitlines()
        self.assertEqual([json.loads(row)["sha256"] for row in transcripts], [pages[1]["sha256"]])

    def test_another_readers_failures_do_not_escalate_a_page(self):
        pages = [page(1)]
        rolling.private_state(self.state)
        self.state.mkdir(mode=0o700, exist_ok=True)
        fd = os.open(self.state / "failures.jsonl", os.O_WRONLY | os.O_CREAT, 0o600)
        with os.fdopen(fd, "wb") as handle:
            handle.write(json.dumps({"sha256": pages[0]["sha256"], "route": "routine", "model": "Other model",
                                     "cluster": "Google Colab", "failed": "loop"}).encode() + b"\n")
        self.assertEqual(rolling.run_pages(pages, self.state, Runtime())[pages[0]["sha256"]]["route"], "routine")

    def test_failed_remote_exec_saves_its_output(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        failed = subprocess.CompletedProcess([], 1, stdout="setup line\nRuntimeError: injected\n", stderr="")
        with patch.object(rolling.subprocess, "run", return_value=failed), \
                self.assertRaisesRegex(rolling.RollingError, "exec failed"):
            transport._call("exec", "-s", "as-w49-owned", input="print(1)")
        self.assertIn("RuntimeError: injected", (transport.state / "remote-errors.log").read_text())

    def test_failed_upload_is_retried_and_its_output_saved_without_the_token(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        token = "w49-fake-proxy-token." * 5  # Long and unbroken like the real one, and plainly not a credential.
        failed = subprocess.CompletedProcess([], 1, "", (
            "HTTPError: 502 Server Error: Bad Gateway for url: https://8080-gpu-l4.prod.r.colab.dev/api/contents/"
            f"content/w49-part-3?authuser=0&colab-runtime-proxy-\ntoken={token[:30]}\n{token[30:]}\n"))
        done = subprocess.CompletedProcess([], 0, "", "")
        calls = []

        def run(*args, **kwargs):
            calls.append(kwargs["timeout"])
            return failed if len(calls) < 3 else done
        with patch.object(rolling.subprocess, "run", side_effect=run), \
                patch.object(rolling.time, "sleep") as sleep:
            transport.upload("as-w49-owned", self.state / "part", "w49-part-3", time.monotonic() + 600)
        self.assertEqual(len(calls), 3)
        self.assertEqual([call.args[0] for call in sleep.call_args_list], list(rolling.UPLOAD_RETRY_WAITS[:2]))
        log = (transport.state / "remote-errors.log").read_text()
        self.assertIn("502 Server Error", log)
        for piece in (token, token[:30], token[30:], token[40:80]):
            self.assertNotIn(piece, log)

    def test_upload_stops_after_its_last_try_and_at_the_deadline(self):
        transport = rolling.ColabTransport(self.state, colab="offline")
        failed = subprocess.CompletedProcess([], 1, "", "ConnectionError: reset")
        with patch.object(rolling.subprocess, "run", return_value=failed) as run, \
                patch.object(rolling.time, "sleep"), \
                self.assertRaisesRegex(rolling.RollingError, "upload failed"):
            transport.upload("as-w49-owned", self.state / "part", "w49-part-0", time.monotonic() + 600)
        self.assertEqual(run.call_count, len(rolling.UPLOAD_RETRY_WAITS) + 1)
        # A runtime whose deadline passes during the wait ends the retries instead of trying again.
        real_sleep = time.sleep
        with patch.object(rolling.subprocess, "run", return_value=failed) as run, \
                patch.object(rolling.time, "sleep", side_effect=lambda seconds: real_sleep(0.2)), \
                self.assertRaisesRegex(rolling.RollingError, "expired"):
            transport.upload("as-w49-owned", self.state / "part", "w49-part-0", time.monotonic() + 0.1)
        self.assertEqual(run.call_count, 1)

if __name__ == "__main__":
    unittest.main()
