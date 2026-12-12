"""Metered, restartable Stage 3. Requests, replies and caches live outside Git."""

import base64
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import re
import tempfile

import metadata
import metadata_remote
import rolling


BATCH_ITEMS = 500
SLICE_ITEMS = 64  # metadata_remote.SLICE_ITEMS
MAX_SLICE_BYTES = 16 * 1024 * 1024
MAX_REPLY_BYTES = 300_000


@dataclass(frozen=True)
class Request:
    id: str
    text: str
    neighbours: tuple = ()
    item_type: str | None = None
    image: Path | None = None
    ambiguous_date: bool = False
    day_first: bool = False

    def wire(self):
        if not rolling.SHA256.fullmatch(self.id):
            raise rolling.RollingError("Metadata request requires an opaque input ID")
        if self.item_type not in (None, "box", "folder"):
            raise rolling.RollingError("Unknown metadata item type")
        if self.image is not None and not (self.item_type or self.ambiguous_date):
            raise rolling.RollingError("Metadata images require a container label or ambiguous date")
        prompt = metadata.unified_prompt(self.text, self.neighbours, day_first=self.day_first, item_type=self.item_type)
        row = {"id": self.id, "prompt": prompt}
        if self.image is not None:
            with self.image.open("rb") as handle:
                image = handle.read(MAX_SLICE_BYTES // 2)
                if handle.read(1) or not image.startswith(b"\xff\xd8"):
                    raise rolling.RollingError("Metadata expects a bounded, prepared JPEG")
            row["image"] = base64.b64encode(image).decode("ascii")
        wire = json.dumps(row, sort_keys=True, ensure_ascii=False).encode()
        row["requestSHA256"] = hashlib.sha256(wire).hexdigest()
        return row


def _model_matches(route, model):
    # Owner, 2026-12-10: no Gemini; metadata uses the open-weight L4 route only.
    return route == "metadata-l4" and model == metadata_remote.QWEN


def _json_bytes(row):
    return json.dumps(row, ensure_ascii=False, allow_nan=False).encode()


def _slice_rows(batch):
    rows, size = [], 2
    for row in batch:
        stream = _json_bytes(row)
        if len(stream) + 2 > MAX_SLICE_BYTES:
            raise rolling.RollingError("One metadata request exceeds the upload limit")
        if rows and (size + len(stream) + 1 > MAX_SLICE_BYTES or len(rows) == SLICE_ITEMS):
            yield rows
            rows, size = [], 2
        rows.append(row)
        size += len(stream) + 1
    if rows:
        yield rows


def _checked_results(handle, wire_by_id):
    complete = {}
    for row in rolling.read_rows(handle):
        key = row.get("id")
        expected = wire_by_id.get(key)
        if expected is None:
            continue
        if (row.get("requestSHA256") != expected
                or not _model_matches(row.get("route"), row.get("model"))
                or not isinstance(row.get("result"), dict) or key in complete):
            raise rolling.RollingError("Metadata checkpoints do not match the supplied inputs")
        complete[key] = row
    return complete


def _harvest(result_path, batch, requirements, already, handle, route):
    expected = {row["id"]: row["requestSHA256"] for row in batch}
    returned = set()
    invalid, unanswered = [], []
    with result_path.open("r+b") as replies:
        for row in rolling.read_rows(replies):
            key = row.get("id")
            if (key not in expected or key in returned or row.get("requestSHA256") != expected[key]
                    or row.get("route") != route or not _model_matches(route, row.get("model"))):
                raise rolling.RollingError("Unexpected metadata result identity")
            returned.add(key)
            raw = row.get("text")
            if row.get("status") == "request-failed":
                # No answer is not a bad answer: it stays missing so a later run asks again.
                unanswered.append(key)
                continue
            if row.get("status") != "ok" or not isinstance(raw, str) or len(raw) > MAX_REPLY_BYTES:
                invalid.append(key)
                continue
            request = requirements[key]
            try:
                result = metadata.normalize_unified_reply(raw, request.text, request.neighbours,
                                                          has_image=request.image is not None)
            except ValueError:
                invalid.append(key)
                continue
            record = {"id": key, "requestSHA256": expected[key], "result": result,
                      "route": route, "model": row["model"]}
            rolling.append_row(handle, record)
            already[key] = record
    return len(returned) == len(expected), invalid, unanswered


def _quick_exec(transport, session, code, deadline):
    # Both setup execs are instant and safe to repeat. One hung at 04:06 on 2026-12-12 and held the L4 until the
    # default 1,800 s limit, so give each the short limit and retries of run_job's start.
    for attempt in range(3):
        try:
            return transport.execute(session, code, deadline, limit=120)
        except rolling.RollingError:
            if attempt == 2:
                raise


def _run_route(state, transport, route, cap, keys, requirements, wires, complete, handle):
    remote = Path(metadata_remote.__file__)
    for start in range(0, len(keys), BATCH_ITEMS):
        batch = keys[start:start + BATCH_ITEMS]
        with tempfile.TemporaryDirectory(prefix="metadata-", dir=state) as temp_dir, \
             rolling.metered_session(state, transport, route, len(batch), cap=cap) as runtime:
            session, deadline = runtime.session, runtime.deadline
            temp = Path(temp_dir)
            transport.upload(session, remote, "metadata_remote.py", deadline)
            transport.upload(session, Path(rolling.__file__).with_name("rolling_remote.py"),
                             "rolling_remote.py", deadline)
            _quick_exec(transport, session, (
                "import sys\nsys.path.insert(0, '/content')\nimport metadata_remote\n"
                "print('W49_REMOTE_OK', flush=True)\n"
            ), deadline)
            profile = getattr(transport, "profile", None)
            transport.start_reader(session, f"metadata_remote.Reader({route!r}, profile={profile!r})", "w49_metadata",
                                   deadline)
            _quick_exec(transport, session, "w49_metadata.ready()\nprint('W49_REMOTE_OK', flush=True)\n", deadline)
            readiness = temp / "ready.json"
            transport.download(session, "w49-metadata-ready.json", readiness, deadline)
            if not _model_matches(route, json.loads(readiness.read_bytes()).get("model")):
                raise rolling.RollingError("Unexpected Colab metadata model")

            def prepared(keys):
                for key in keys:
                    row = requirements[key].wire()
                    if row["requestSHA256"] != wires[key]:
                        raise rolling.RollingError("Metadata input changed after it was planned")
                    yield row

            runtime.begin_work()
            todo = batch
            # One retry in the same runtime for a reply that would not parse. Owner, 2026-12-10: adequate is
            # enough, so an item that still fails is filed with its existing tags and no model fields.
            for attempt in range(2):
                failed, unanswered = [], []
                for rows in _slice_rows(prepared(todo)):
                    transport.check_rate(route, deadline - 45)
                    upload, download = temp / "input.json", temp / "output.jsonl"
                    upload.write_bytes(b"[" + b",".join(map(_json_bytes, rows)) + b"]")
                    transport.upload(session, upload, "w49-metadata-input.json", deadline)
                    # Clear the prior remote slice from the reused filename before work starts.
                    prelude = "from pathlib import Path\nPath('/content/w49-metadata-results.jsonl').unlink(missing_ok=True)\n"
                    try:
                        transport.run_job(session, "w49_metadata.read_chunk()", deadline - 45, limit=1500,
                                          prelude=prelude)
                    except rolling.RollingError:
                        try:
                            transport.download(session, "w49-metadata-results.jsonl", download, deadline)
                            _harvest(download, rows, requirements, complete, handle, route)
                        except (rolling.RollingError, ValueError, FileNotFoundError):
                            pass
                        raise
                    transport.download(session, "w49-metadata-results.jsonl", download, deadline)
                    all_returned, invalid, no_reply = _harvest(download, rows, requirements, complete, handle, route)
                    download.unlink()
                    if not all_returned:
                        raise rolling.RollingError("The metadata slice did not yield complete replies")
                    if attempt == 0 and len(rows) >= 3 and len(no_reply) == len(rows):
                        raise rolling.RollingError("The metadata server stopped answering")
                    failed.extend(invalid)
                    unanswered.extend(no_reply)
                todo = failed + unanswered
                if not todo:
                    break
            if unanswered:
                raise rolling.RollingError(f"{len(unanswered)} metadata requests got no reply. "
                                           "Completed replies were checkpointed")
            for key in todo:
                record = {"id": key, "requestSHA256": wires[key], "result": {}, "route": route,
                          "model": metadata_remote.QWEN, "unread": True}
                rolling.append_row(handle, record)
                complete[key] = record


def run_metadata(requests, state, transport, *, cap=rolling.CAP):
    """Read requests on the private L4 vLLM service, returning persistent normalized rows by opaque document ID.

    A reply that will not parse is retried once in the same runtime and then filed with no model fields.
    Missing replies, unexpected identities or uncertain teardown stop the run.
    """
    state = rolling.private_state(state)
    requirements = {}
    wires = {}
    for request in requests:
        if request.id in requirements:
            raise rolling.RollingError("Duplicate metadata request")
        requirements[request.id] = request
        # Retain only the digest and request ID. Holding every base64 image and prompt
        # in memory would defeat the rolling bound for a large selection.
        wire = request.wire()
        wires[request.id] = wire["requestSHA256"]
    with rolling.locked(state / "metadata.lock"), rolling.private_file(state / "metadata.jsonl") as handle:
        complete = _checked_results(handle, wires)
        missing = [key for key in requirements if key not in complete]
        _run_route(state, transport, "metadata-l4", cap, missing, requirements, wires, complete, handle)
        return complete
