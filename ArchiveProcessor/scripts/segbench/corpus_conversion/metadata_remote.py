"""Read scoped OCR excerpts on a private runtime through one of two approved routes."""

import inspect
import json
import os
from pathlib import Path
import re
import urllib.request
from concurrent.futures import ThreadPoolExecutor


GEMINI = "gemini-3.8-flash"
QWEN = "Qwen/Qwen3.5-9B"
ROOT = Path("/content")
PROXY_UNAVAILABLE = {400, 401, 403, 404, 429, 501, 503}


class Reader:
    def __init__(self, route):
        self.route = route
        self.model = None
        if route == "metadata-cpu":
            try:
                from google.colab import ai
                models = [str(model) for model in ai.list_models()]
                matches = [model for model in models if
                           re.fullmatch(GEMINI + r"(?:-\d+)?", model.rsplit("/", 1)[-1])]
                if matches:
                    self.client = self._client(ai)
                    if self.client is not None:
                        self.model = min(matches, key=lambda model: (model.rsplit("/", 1)[-1] != GEMINI, model))
            except Exception:
                # Only this subscription interface is allowed. Report the route
                # unavailable so the Mac can stop this VM before using Qwen.
                pass
        elif route == "metadata-l4":
            from rolling_remote import start_server
            self.url = start_server(QWEN)
            self.model = QWEN
        else:
            raise ValueError("Unrecognized metadata runtime")

    @staticmethod
    def _client(ai):
        # The same client probe as colab/run_gemini_ultra.ipynb.
        names = ("get_openai_client", "_get_openai_client", "get_client", "_get_client", "openai_client", "_client")
        for name in (*names, *(name for name in dir(ai) if "client" in name.lower() and name not in names)):
            getter = getattr(ai, name, None)
            if getter is None or inspect.isclass(getter):
                continue
            try:
                client = getter() if (inspect.isfunction(getter) or inspect.ismethod(getter)) else getter
                if hasattr(getattr(client, "chat", None), "completions"):
                    return client
            except Exception:
                continue
        return None

    def ready(self):
        (ROOT / "w49-metadata-ready.json").write_text(json.dumps({"model": self.model}))

    def _read(self, request):
        result = {"id": request["id"], "requestSHA256": request["requestSHA256"],
                  "model": self.model, "route": self.route}
        if self.model is None:
            return {**result, "status": "proxy-unavailable"}
        image = request.get("image")
        content = request["prompt"]
        if image:
            content = [{"type": "text", "text": content},
                       {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + image}}]
        options = {"model": self.model, "messages": [{"role": "user", "content": content}],
                   "temperature": 0, "max_tokens": 2048}
        try:
            if self.route == "metadata-cpu":
                reply = self.client.chat.completions.create(**options, timeout=90)
                choice = reply.choices[0]
                finish, text = choice.finish_reason, choice.message.content
                actual = getattr(reply, "model", None)
                if actual and not re.fullmatch(GEMINI + r"(?:-\d+)?", actual.rsplit("/", 1)[-1]):
                    return {**result, "status": "proxy-unavailable"}
                if actual:
                    result["model"] = actual
            else:
                options["chat_template_kwargs"] = {"enable_thinking": False}
                query = urllib.request.Request(self.url + "/v1/chat/completions",
                                               json.dumps(options).encode(),
                                               {"Content-Type": "application/json"})
                with urllib.request.urlopen(query, timeout=180) as reply:
                    choice = json.load(reply)["choices"][0]
                finish, text = choice["finish_reason"], choice["message"]["content"]
        except Exception as error:
            proxy = self.route == "metadata-cpu" and getattr(error, "status_code", None) in PROXY_UNAVAILABLE
            return {**result, "status": "proxy-unavailable" if proxy else "request-failed"}
        if finish != "stop" or not isinstance(text, str) or not text.strip():
            return {**result, "status": "incomplete"}
        return {**result, "status": "ok", "text": text}

    def read_chunk(self):
        requests = json.loads((ROOT / "w49-metadata-input.json").read_bytes())
        if not isinstance(requests, list) or len(requests) > 12:
            raise ValueError("Invalid metadata slice")
        with (ROOT / "w49-metadata-results.jsonl").open("wb") as results, ThreadPoolExecutor(max_workers=4) as pool:
            for row in pool.map(self._read, requests):
                results.write(json.dumps(row, ensure_ascii=False).encode() + b"\n")
                results.flush()
                os.fsync(results.fileno())
