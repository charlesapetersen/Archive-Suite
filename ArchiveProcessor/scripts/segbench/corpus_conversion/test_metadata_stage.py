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
        if self.fail == "timeout" and "read_chunk" in code:
            raise rolling.RollingError("Sandbox simulation interrupted")

    def download(self, session, name, target, deadline):
        cpu = self.route == "metadata-cpu"
        model = metadata_remote.GEMINI if cpu else metadata_remote.QWEN
        if name == "w49-metadata-ready.json":
            target.write_text(json.dumps({"model": None if self.fail == "proxy" and cpu else model}))
            return
        if self.fail == "timeout":
            raise rolling.RollingError("Remote result was unavailable")
        with target.open("w") as output:
            for index, request in enumerate(self.requests):
                status = "proxy-unavailable" if self.fail == "partial" and cpu and index else "ok"
                output.write(json.dumps({
                    "id": request["id"], "requestSHA256": request["requestSHA256"],
                    "route": self.route, "model": model, "status": status,
                    "text": '{"title":{"value":"Synthetic report","quote":"Synthetic report"}}',
                }) + "\n")


def request(n, **kwargs):
    return Request(sha256(str(n).encode()).hexdigest(), "Synthetic report", **kwargs)


class StageTests(unittest.TestCase):
    def test_partial_proxy_failure_falls_back_for_missing_items_and_resume_burns_zero(self):
        with TemporaryDirectory() as scratch:
            run = FakeColab("partial")
            requests = [request(0), request(1)]
            result = run_metadata(requests, scratch, run)
            self.assertEqual(run.started, ["metadata-cpu", "metadata-l4"])
            self.assertEqual(run.started, run.stopped)
            self.assertEqual(result[requests[0].id]["route"], "metadata-cpu")
            self.assertEqual(result[requests[1].id]["route"], "metadata-l4")
            self.assertEqual(result[requests[1].id]["result"]["title"]["value"], "Synthetic report")
            mark = (Path(scratch) / "metadata.jsonl").read_bytes()
            scratch_replay = FakeColab()
            self.assertEqual(result, run_metadata(requests, scratch, scratch_replay))
            self.assertEqual(scratch_replay.started, [])
            self.assertEqual(mark, (Path(scratch) / "metadata.jsonl").read_bytes())
            with self.assertRaisesRegex(rolling.RollingError, "do not match"):
                run_metadata([Request(requests[0].id, "Changed OCR")], scratch, scratch_replay)
            self.assertEqual(scratch_replay.started, [])

    def test_cpu_unavailable_before_send_and_unknown_failure_stops(self):
        with TemporaryDirectory() as scratch:
            run = FakeColab("proxy")
            result = run_metadata([request(1)], scratch, run)
            self.assertEqual(run.started, ["metadata-cpu", "metadata-l4"])
            self.assertEqual(run.started, run.stopped)
            self.assertEqual(next(iter(result.values()))["route"], "metadata-l4")
        with TemporaryDirectory() as scratch:
            run = FakeColab("timeout")
            with self.assertRaisesRegex(rolling.RollingError, "interrupted"):
                run_metadata([request(1)], scratch, run)
            self.assertEqual(run.started, ["metadata-cpu"])
            self.assertEqual(run.started, run.stopped)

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
