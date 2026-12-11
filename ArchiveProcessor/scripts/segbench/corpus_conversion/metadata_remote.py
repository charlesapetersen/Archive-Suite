"""Read scoped OCR excerpts on a private L4 runtime with the open-weight metadata model."""

import json
import os
from pathlib import Path
import urllib.request
from concurrent.futures import ThreadPoolExecutor


QWEN = "Qwen/Qwen3.5-9B"
ROOT = Path("/content")
SLICE_ITEMS = 64  # metadata_stage.SLICE_ITEMS; this file runs alone on the runtime.


class Reader:
    def __init__(self, route, profile=None):
        # Owner, 2026-12-10: no Gemini; metadata reads on the private L4 vLLM service only.
        if route != "metadata-l4":
            raise ValueError("Unrecognized metadata runtime")
        from rolling_remote import start_server
        self.route = route
        self.url = start_server(QWEN, profile=profile)
        self.model = QWEN

    def ready(self):
        (ROOT / "w49-metadata-ready.json").write_text(json.dumps({"model": self.model}))

    def _read(self, request):
        result = {"id": request["id"], "requestSHA256": request["requestSHA256"],
                  "model": self.model, "route": self.route}
        image = request.get("image")
        content = request["prompt"]
        if image:
            content = [{"type": "text", "text": content},
                       {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + image}}]
        options = {"model": self.model, "messages": [{"role": "user", "content": content}],
                   "temperature": 0, "max_tokens": 2048}
        options["chat_template_kwargs"] = {"enable_thinking": False}
        try:
            query = urllib.request.Request(self.url + "/v1/chat/completions", json.dumps(options).encode(),
                                           {"Content-Type": "application/json"})
            with urllib.request.urlopen(query, timeout=600) as reply:
                choice = json.load(reply)["choices"][0]
            finish, text = choice["finish_reason"], choice["message"]["content"]
        except Exception:
            return {**result, "status": "request-failed"}
        if finish != "stop" or not isinstance(text, str) or not text.strip():
            return {**result, "status": "incomplete"}
        return {**result, "status": "ok", "text": text}

    def read_chunk(self):
        from rolling_remote import SERVING
        requests = json.loads((ROOT / "w49-metadata-input.json").read_bytes())
        if not isinstance(requests, list) or len(requests) > SLICE_ITEMS:
            raise ValueError("Invalid metadata slice")
        # As many requests as the server runs sequences (rolling_remote.start_server). Fewer let a slice of long
        # prompts pass the exec limit (four at a time on 8 sequences, 2026-12-10); more queue past the timeout.
        workers = SERVING.get("seqs", 8)
        with (ROOT / "w49-metadata-results.jsonl").open("wb") as results, ThreadPoolExecutor(max_workers=workers) as pool:
            for row in pool.map(self._read, requests):
                results.write(json.dumps(row, ensure_ascii=False).encode() + b"\n")
                results.flush()
                os.fsync(results.fileno())
