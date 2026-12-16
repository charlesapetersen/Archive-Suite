#!/usr/bin/env python3
"""Exercise the worker's real handlers with no downloads, sockets or GPU."""
import base64
import importlib.util
import io
import json
import os
from pathlib import Path
import sys
import threading
import unittest
from types import SimpleNamespace
from unittest.mock import MagicMock, Mock, patch

WORKER = Path(__file__).resolve().parents[1] / "macOS/Sources/ArchiveProcessor/LocalModels/LocalModelWorker.py"


class WorkerTests(unittest.TestCase):
    def setUp(self):
        spec = importlib.util.spec_from_file_location("worker", WORKER)
        worker = importlib.util.module_from_spec(spec)
        with patch.dict(os.environ, ARCHIVE_MODEL_REPO="stub", ARCHIVE_MODEL_REVISION="stub"):
            spec.loader.exec_module(worker)
        worker.snapshot = Mock(return_value="stub")
        self.mx = Mock()
        self.events = []
        self.mx.clear_cache.side_effect = lambda: self.events.append("cleared")
        self.template = Mock(return_value="chat")
        model = Mock()
        model.load.return_value = (SimpleNamespace(config={}), None)
        model.stream_generate.side_effect = self.generate
        self.model = model
        self.worker = worker

    def generate(self, *args, **kwargs):
        try:
            yield SimpleNamespace(text="ok", generation_tokens=1)
        finally:
            self.events.append("closed")

    def post(self, path, payload, disconnect=False):
        def handle(server):
            handler = object.__new__(server.RequestHandlerClass)
            body = json.dumps(payload).encode()
            handler.path = path
            handler.headers = {"Authorization": "test", "Content-Length": str(len(body))}
            handler.rfile = io.BytesIO(body)
            handler.wfile = io.BytesIO()
            if disconnect:
                handler.wfile.write = Mock(side_effect=BrokenPipeError)
            handler.send_response = Mock()
            handler.send_header = handler.end_headers = Mock()
            handler.send_error = Mock()
            handler.do_POST()
            self.handler = handler
            self.worker.threading.Event.return_value.set()

        class Server:
            def __init__(self, address, handler):
                self.RequestHandlerClass = handler
                self.server_port = 0

            def __enter__(self):
                return self

            def __exit__(self, *args):
                pass

            handle_request = handle

        self.worker.HTTPServer = Server
        self.worker.threading = Mock()
        self.worker.threading.Event.return_value = threading.Event()
        modules = {"mlx": SimpleNamespace(core=self.mx), "mlx.core": self.mx, "mlx_vlm": self.model,
                   "mlx_vlm.prompt_utils": SimpleNamespace(apply_chat_template=self.template),
                   "PIL": MagicMock()}
        with patch.dict(sys.modules, modules), patch("builtins.print"):
            self.worker.serve("test")
        self.mx.set_cache_limit.assert_called_once_with(128 * 2**20)
        self.mx.clear_cache.assert_called_once()

    def test_label(self):
        self.post("/read", {"image": base64.b64encode(b"photo").decode(), "prompt": "label"})
        self.assertEqual(json.loads(self.handler.wfile.getvalue()), {"text": "ok"})
        self.assertEqual(self.events, ["closed", "cleared"])

    def test_chat_preserves_context_and_limit(self):
        self.post("/v1/chat/completions", {"messages": [{"content": "words"}], "max_tokens": 4096})
        self.assertEqual(self.template.call_args.args[2], "words")
        self.assertEqual(self.model.stream_generate.call_args.kwargs["max_tokens"], 4096)
        self.assertEqual(self.events, ["closed", "cleared"])

    def test_interrupted_stream(self):
        self.post("/v1/chat/completions", {"messages": [{"content": "words"}], "stream": True}, True)
        self.assertEqual(self.events, ["closed", "cleared"])

    def test_bad_request(self):
        self.post("/v1/chat/completions", {"max_tokens": 0})
        self.handler.send_error.assert_called_once_with(400)
        self.model.stream_generate.assert_not_called()


if __name__ == "__main__":
    unittest.main()
