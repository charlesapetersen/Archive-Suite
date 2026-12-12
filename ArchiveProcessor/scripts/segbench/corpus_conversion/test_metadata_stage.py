from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from metadata_stage import Request, run_metadata
import metadata_remote
import rolling


class FakeColab(rolling.LocalTransport):
    cluster = "Scratch metadata transport"

    def __init__(self, fail=None):
        self.started = []
        self.stopped = []
        self.fail = fail
        self.requests = []

    def start(self, session, route, deadline):
        self.started.append(route)
        self.route = route

    def stop(self, session):
        self.stopped.append(self.route)
        return self.usage()

    def check_rate(self, route, deadline):
        pass

    def upload(self, session, source, name, deadline):
        if name == "w49-metadata-input.json":
            self.requests = json.loads(source.read_bytes())

    def execute(self, session, code, deadline, *, limit=1800):
        if "import metadata_remote" in code or "ready()" in code:
            self.limits = getattr(self, "limits", []) + [limit]
            if self.fail == "setup-hang" and len(self.limits) == 1:
                raise rolling.RollingError("Colab exec was unavailable or exceeded its time limit")
        if self.fail == "timeout" and "read_chunk" in code:
            raise rolling.RollingError("Sandbox simulation interrupted")

    def start_reader(self, session, constructor, name, deadline):
        return {}

    def run_job(self, session, call, deadline, *, limit, prelude=""):
        return self.execute(session, prelude + call, deadline, limit=limit)

    def download(self, session, name, target, deadline):
        model = metadata_remote.QWEN
        if name == "w49-metadata-ready.json":
            target.write_text(json.dumps({"model": model}))
            return
        if self.fail == "timeout":
            raise rolling.RollingError("Remote result was unavailable")
        self.slices = getattr(self, "slices", 0) + 1
        with target.open("w") as output:
            for index, request in enumerate(self.requests):
                status, text = "ok", '{"title":{"value":"Synthetic report","quote":"Synthetic report"}}'
                if self.fail == "dead" or (self.fail == "garbled" and index == 0 and self.slices <= 2):
                    status = "request-failed" if self.fail == "dead" else "ok"
                    text = None if self.fail == "dead" else "not json"
                output.write(json.dumps({
                    "id": request["id"], "requestSHA256": request["requestSHA256"],
                    "route": self.route, "model": model, "status": status, "text": text,
                }) + "\n")


def request(n, **kwargs):
    return Request(sha256(str(n).encode()).hexdigest(), "Synthetic report", **kwargs)


class StageTests(unittest.TestCase):
    def test_metadata_reads_on_the_l4_and_resume_burns_zero(self):
        with TemporaryDirectory() as scratch:
            run = FakeColab()
            requests = [request(0), request(1)]
            result = run_metadata(requests, scratch, run)
            # Owner, 2026-12-10: no Gemini; the open-weight L4 route is the only metadata route.
            self.assertEqual(run.started, ["metadata-l4"])
            self.assertEqual(run.started, run.stopped)
            self.assertEqual({row["route"] for row in result.values()}, {"metadata-l4"})
            self.assertEqual(result[requests[1].id]["result"]["title"]["value"], "Synthetic report")
            mark = (Path(scratch) / "metadata.jsonl").read_bytes()
            scratch_replay = FakeColab()
            self.assertEqual(result, run_metadata(requests, scratch, scratch_replay))
            self.assertEqual(scratch_replay.started, [])
            self.assertEqual(mark, (Path(scratch) / "metadata.jsonl").read_bytes())
            with self.assertRaisesRegex(rolling.RollingError, "do not match"):
                run_metadata([Request(requests[0].id, "Changed OCR")], scratch, scratch_replay)
            self.assertEqual(scratch_replay.started, [])

    def test_a_hung_setup_exec_is_cut_short_and_retried(self):
        with TemporaryDirectory() as scratch:
            run = FakeColab("setup-hang")
            requests = [request(0)]
            result = run_metadata(requests, scratch, run)
            # 2026-12-12: the instant import exec hung for the default 1,800 s with the L4 held.
            self.assertEqual(run.limits, [120, 120, 120])
            self.assertEqual(run.started, ["metadata-l4"])
            self.assertEqual(result[requests[0].id]["result"]["title"]["value"], "Synthetic report")

    def test_unparsable_reply_is_retried_once_then_filed_without_model_fields(self):
        with TemporaryDirectory() as scratch:
            run = FakeColab("garbled")
            requests = [request(0), request(1)]
            result = run_metadata(requests, scratch, run)
            self.assertEqual(run.started, ["metadata-l4"])
            self.assertEqual(run.slices, 2)
            self.assertEqual(result[requests[0].id]["result"], {})
            self.assertTrue(result[requests[0].id]["unread"])
            self.assertNotIn("unread", result[requests[1].id])
            replay = FakeColab()
            self.assertEqual(result, run_metadata(requests, scratch, replay))
            self.assertEqual(replay.started, [])

    def test_a_request_with_no_reply_stays_missing_for_a_later_run(self):
        with TemporaryDirectory() as scratch:
            run = FakeColab("dead")
            requests = [request(0)]
            with self.assertRaisesRegex(rolling.RollingError, "1 metadata requests got no reply"):
                run_metadata(requests, scratch, run)
            self.assertEqual(run.slices, 2)
            self.assertFalse((Path(scratch) / "metadata.jsonl").read_bytes())
            result = run_metadata(requests, scratch, FakeColab())
            self.assertEqual(result[requests[0].id]["result"]["title"]["value"], "Synthetic report")

    def test_dead_server_and_unknown_failure_stop(self):
        for fail, message in (("dead", "stopped answering"), ("timeout", "interrupted")):
            with TemporaryDirectory() as scratch:
                run = FakeColab(fail)
                with self.assertRaisesRegex(rolling.RollingError, message):
                    run_metadata([request(n) for n in range(3)], scratch, run)
                self.assertEqual(run.started, ["metadata-l4"])
                self.assertEqual(run.started, run.stopped)
                self.assertFalse((Path(scratch) / "metadata.jsonl").read_bytes())

    def test_private_paths_are_omitted_and_images_are_gated(self):
        with TemporaryDirectory() as scratch:
            path = Path(scratch) / "local scratch label.jpg"
            path.write_bytes(b"\xff\xd8test")
            make = request(0, item_type="box", image=path)
            row = make.wire()
            self.assertNotIn(str(path), json.dumps(row))
            self.assertIn("image", row)
            self.assertNotIn("subject_tags", row["prompt"])
            with self.assertRaisesRegex(rolling.RollingError, "ambiguous date"):
                request(0, image=path).wire()


if __name__ == "__main__":
    unittest.main()
