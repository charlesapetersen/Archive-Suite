from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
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


class RollingTest(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.state = Path(self.scratch.name) / "private"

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
        with rolling.metered_session(self.state, runtime, "metadata-cpu", 1, cap=1.50):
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
                return "Current balance: 49.99 compute units\nUsage rate: 7.5/hr\nActive assignments: 1\n"
            if args[0] == "exec":
                code = kwargs["input"]
                compile(code, "<simulated Colab watchdog>", "exec")
                self.assertIn("runtime.unassign", code)
                self.assertIn("TBE_RUNTIME_ADDR", code)
                self.assertIn("expected = 'A100'", code)
                return "W49_REMOTE_OK\n"
            return "[colab] Session READY.\n"

        transport._call = call
        transport.start("as-w49-owned", "hard", time.monotonic() + 100)
        self.assertEqual(calls[0], ("new", "-s", "as-w49-owned", "--gpu", "A100", "--high-mem"))
        self.assertEqual([item[0] for item in calls], ["new", "usage", "exec"])

    def test_remote_worker_keeps_successes_when_a_page_fails(self):
        folder = Path(self.scratch.name)
        pages = [page(i) for i in range(3)]
        with ZipFile(folder / "w49-images.zip", "w") as bundle:
            for item in pages:
                bundle.writestr(item["sha256"] + ".jpg", item["image"])

        class FakeReader:
            def read(self, source, timeout):
                if source == pages[1]["image"]:
                    raise RuntimeError("Injected worker error")
                return {"parsed": {"text": "Scratch text"}}, {"status": "ok"}

        worker = rolling_remote.Reader.__new__(rolling_remote.Reader)
        worker.route = "routine"
        worker.model = "Offline model"
        worker.reader = FakeReader()
        with patch.object(rolling_remote, "RUNTIME_ROOT", folder), self.assertRaisesRegex(RuntimeError, "1 pages"):
            worker.process([item["sha256"] for item in pages], "w49-results-0.jsonl")
        saved = [json.loads(line) for line in (folder / "w49-results-0.jsonl").read_bytes().splitlines()]
        self.assertEqual({row["sha256"] for row in saved}, {pages[0]["sha256"], pages[2]["sha256"]})


if __name__ == "__main__":
    unittest.main()
