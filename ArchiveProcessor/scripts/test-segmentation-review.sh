#!/bin/bash
# Key-free ($0) self-test of the W36 review of flagged boundaries: who segments for every tagging mode and
# approach, keep/split/join into classifications, the run manifest's segmentation progress, and the window stage
# driven end to end (box/folder confirmation, the windows, the flagged pass, the skim, resume, a usage limit) on
# synthetic pages. Runs SegmentationReviewTestDriver headless, with recorded transports and a loopback stand-in
# for the local segmenter's Process Files/Resume check. No real models, no window, never the corpus.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/require-unsandboxed.sh"   # no app launch inside the Codex sandbox
set -euo pipefail
cd "$(dirname "$0")/.."

bin="$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor"
if [ ! -x "$bin" ]; then
    echo "ArchiveProcessor is not built; run the documented Debug build first." >&2
    exit 1
fi

work=$(mktemp -d)
source "$PWD/scripts/test-child.sh"
processor_test_init "$work"
report="$work/result.txt"
log="$work/app.log"
cat >"$work/segmenter.py" <<'PY'
import json
import re
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

root = Path(sys.argv[1])

class Segmenter(BaseHTTPRequestHandler):
    interrupted = False

    def reply(self, status, value):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(value).encode())

    def do_GET(self):
        self.reply(200, {"data": []})

    def do_POST(self):
        endpoint = self.path.split("/")[1]
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        model = Path(body["model"]).name
        warmup = body["max_tokens"] == 1
        pages = [] if warmup else list(map(int, re.findall(
            r"^--- page (\d+) ---$", body["messages"][0]["content"][-1]["text"], re.M
        )))
        with (root / "requests").open("a") as log:
            print(endpoint, model, ",".join(map(str, pages)) or "warm-up", file=log)
        if endpoint == "A" and pages == [1, 2, 3, 4, 5] and not Segmenter.interrupted:
            Segmenter.interrupted = True
            self.reply(400, {"error": "Fixture interruption after the first answer"})
            return
        text = "OK" if warmup else json.dumps({
            "pages": [{"page": n, "kind": "document"} for n in pages],
            "boundaries": [{"between": [n, n + 1], "decision": "continue" if endpoint == "A" else "new",
                            "confidence": 0.99, "cue": model} for n in pages[:-1]],
        })
        self.reply(200, {"choices": [{"message": {"content": text}, "finish_reason": "stop"}]})

with HTTPServer(("127.0.0.1", 0), Segmenter) as server:
    (root / "port").write_text(str(server.server_port))
    server.serve_forever()
PY
processor_test_start server_pid /usr/bin/python3 "$work/segmenter.py" "$work" >"$work/server.log" 2>&1
for _ in $(seq 1 50); do
    [ -s "$work/port" ] && break
    sleep 0.1
done
if [ ! -s "$work/port" ]; then
    cat "$work/server.log" >&2
    exit 1
fi

ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$work/backup" \
    SEGMENTATION_REVIEW_TEST=1 SEGMENTATION_REVIEW_TEST_OUT="$report" \
    SEGMENTATION_REVIEW_TEST_STATE="$work/state" \
    SEGMENTATION_REVIEW_LOCAL_PORT="$(cat "$work/port")" \
    processor_test_start pid "$bin" >"$log" 2>&1

for _ in $(seq 1 90); do
    [ -f "$report" ] && break
    sleep 1
done

if [ ! -f "$report" ]; then
    echo "Segmentation review test timed out." >&2
    tail -40 "$log" >&2
    tail -20 "$work/server.log" >&2
    if [ -f "$work/requests" ]; then
        tail -20 "$work/requests" >&2
    fi
    exit 1
fi

cat "$report"
grep -q '^ALL PASS$' "$report"
