#!/usr/bin/env python3
"""W49.proc-metadata-consolidate-lead: the unified metadata call on the top-end and cost-efficient models, through the
Claude and ChatGPT subscriptions (owner, 2026-12-02: a one-item exception to the plan-route rule; $0 of real money).

    python3 metadata_unified_lead.py order                     # the frozen document order (pilot first), aggregates
    heavy-run.py run -- python3 metadata_unified_lead.py collect <arm> [--limit N] [--workers K]

Arms (ARMS): `lead-<model>-text` and `lead-<model>-image` for Claude Fable 5.1, GPT-6.2 Astra (top end), Claude Haiku
4.5 and GPT-6.1 Terra (cost-efficient). Every arm sends metadata_unified.prompt(d, LEAD_WINDOW): the revised lead
request (city then state, province or country; month-first numeric dates; the cloud 6,000-head, 2,000-tail window) on
the historical Apple Vision text and neighbours that the Gemini 3.8 Flash and Qwen3.6 27B arms read, so every arm is
paired on the same input. The image arm adds the document's 1,600 px JPEGs (item_fields_retruth.send_path), first
eight and last two pages (IR.capped), in page order, as the historical item-field image arms sent them.

Order. The preflight's three frozen pilot documents first, then the rest by a seeded hash within each part, the parts
interleaved by their share of the 299, so every prefix is a stratified draw made before any lead reply was read.

Claude: `claude -p` with no tools, no settings, no MCP, the request as one stream-json user message (text, then the
JPEGs as base64 blocks), effort low, ANTHROPIC_API_KEY removed so the subscription answers (apiKeySource is checked).
GPT: `codex exec`, read-only sandbox, ephemeral, user config ignored, reasoning low, the JPEGs as `-i` in page order,
OpenAI keys removed. One attempt per request; a usage-limit reply stops the arm, its finished replies kept.
Replies go to metadata-unified/replies/<arm>/<id>.json in the metadata_unified_score.load_arm shape. Texts, images and
replies stay in the bench cache.
"""
from __future__ import annotations

import argparse
import base64
import concurrent.futures as CF
import fcntl
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import metadata_unified as M  # noqa: E402

IR = M.IR
CODEX = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
EFFORT = "low"
SYSTEM = "You catalogue archival documents. Reply with the requested JSON only."
TIMEOUT = 900
LIMIT = re.compile(r"usage limit|session limit|rate.limit|out of credits|insufficient.quota|\b429\b|limit reached", re.I)
MODELS = {   # slug: (route, model id, label)
    "fable-5.1": ("claude", "claude-fable-5-1", "Claude Fable 5.1"),
    "opus-5.5": ("claude", "claude-opus-5-5", "Claude Opus 5.5"),
    "gpt-6.2-astra": ("codex", "gpt-6.2-astra", "GPT-6.2 Astra"),
    "haiku-4.5": ("claude", "claude-haiku-4-5-20251001", "Claude Haiku 4.5"),
    "gpt-6.1-terra": ("codex", "gpt-6.1-terra", "GPT-6.1 Terra"),
    "gemini-4-hydrogen": ("agy", "Gemini 4 Hydrogen (Low)", "Gemini 4 Hydrogen"),
    "gemini-4-neon": ("agy", "Gemini 4 Neon (Low)", "Gemini 4 Neon"),
    "gemini-3.8-flash": ("aistudio", "gemini-3.8-flash", "Gemini 3.8 Flash"),
}
ARMS = {f"lead-{slug}-{media}": (slug, media) for slug in MODELS for media in ("text", "image")}
PILOT_SEED = "20261130"
ORDER_SEED = "20261202"


def order(ds):
    """Pilot documents first, then each part by seeded hash, interleaved by the part's share."""
    import metadata_lead_preflight as PF
    _docs, records, _pools, _error = PF.freeze()
    pilot = [r["id"] for r in records]
    by_part = {}
    for d in ds:
        if d["id"] not in pilot:
            by_part.setdefault(d["part"], []).append(d["id"])
    for part in by_part:
        by_part[part].sort(key=lambda i: M.sha(f"{ORDER_SEED}:{i}"))
    total = sum(len(v) for v in by_part.values())
    out, taken = list(pilot), {p: 0 for p in by_part}
    while len(out) < len(pilot) + total:
        # the part furthest behind its share goes next
        part = min((p for p in by_part if taken[p] < len(by_part[p])),
                   key=lambda p: ((taken[p] + 1) / len(by_part[p]), p))
        out.append(by_part[part][taken[part]])
        taken[part] += 1
    return out, pilot


def images(d):
    out = []
    for p in IR.capped(d["pages"]):
        path = IR.send_path(p)
        data = Path(path).read_bytes()
        if data[:2] != b"\xff\xd8":
            raise SystemExit(f"{d['id']}: {path} is not a JPEG")
        out.append((IR.key(p), data))
    return out


def child_env(route):
    drop = {"claude": ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL"),
            "codex": ("OPENAI_API_KEY", "CODEX_API_KEY", "OPENAI_BASE_URL"),
            "agy": ("GEMINI_API_KEY", "GOOGLE_API_KEY", "ANTHROPIC_API_KEY", "OPENAI_API_KEY")}[route]
    return {k: v for k, v in os.environ.items() if k not in drop}


def ask_claude(model, prompt, jpegs):
    content = [{"type": "text", "text": prompt}] + [
        {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg",
                                     "data": base64.b64encode(b).decode()}} for _, b in jpegs]
    message = json.dumps({"type": "user", "message": {"role": "user", "content": content}})
    with tempfile.TemporaryDirectory(prefix="metadata-lead-") as folder:
        cmd = ["claude", "-p", "--model", model, "--tools", "", "--system-prompt", SYSTEM, "--effort", EFFORT,
               "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
               "--no-session-persistence", "--strict-mcp-config", "--setting-sources", ""]
        r = subprocess.run(cmd, input=message + "\n", cwd=folder, env=child_env("claude"),
                           capture_output=True, text=True, timeout=TIMEOUT)
    result, source, returned = None, None, None
    for line in r.stdout.splitlines():
        try:
            e = json.loads(line)
        except ValueError:
            continue
        if e.get("type") == "system" and e.get("subtype") == "init":
            source = e.get("apiKeySource")
            returned = e.get("model")
        if e.get("type") == "result":
            result = e
    if source not in (None, "none"):
        raise SystemExit(f"claude answered with apiKeySource={source!r}, not the subscription; stopping")
    if result is None or result.get("is_error") or result.get("subtype") != "success":
        text = (r.stdout[-2000:] + r.stderr[-2000:])
        if LIMIT.search(text):
            raise RuntimeError("limit")
        raise RuntimeError(f"claude failed (exit {r.returncode}): {(result or {}).get('subtype')}")
    usage = result.get("usage") or {}
    models = list((result.get("modelUsage") or {}).keys())
    return result.get("result"), {"input_tokens": usage.get("input_tokens"), "output_tokens": usage.get("output_tokens"),
                                  "thinking_tokens": (usage.get("output_tokens_details") or {}).get("thinking_tokens"),
                                  "list_cost_usd_not_billed": result.get("total_cost_usd")}, models or [returned]


def ask_codex(model, prompt, jpegs):
    with tempfile.TemporaryDirectory(prefix="metadata-lead-") as folder:
        paths = []
        for i, (_, b) in enumerate(jpegs):
            p = Path(folder, f"page-{i + 1:02d}.jpg")
            p.write_bytes(b)
            paths.append(str(p))
        answer = Path(folder, "answer.txt")
        cmd = [CODEX, "exec", "--ignore-user-config", "--ephemeral", "--skip-git-repo-check", "-s", "read-only",
               "-m", model, "-c", f'model_reasoning_effort="{EFFORT}"', "-C", folder, "--json", "-o", str(answer)]
        for p in paths:
            cmd += ["-i", p]
        cmd.append("-")
        lead = ("Use no tools. The attached images are the document's pages in order. " if jpegs else "Use no tools. ")
        r = subprocess.run(cmd, input=lead + "\n\n" + prompt, env=child_env("codex"),
                           capture_output=True, text=True, timeout=TIMEOUT)
        if r.returncode or not answer.is_file():
            if LIMIT.search(r.stdout + r.stderr):
                raise RuntimeError("limit")
            raise RuntimeError(f"codex failed (exit {r.returncode})")
        usage = None
        for line in r.stdout.splitlines():
            if line.startswith("{"):
                e = json.loads(line)
                if e.get("type") == "turn.completed":
                    usage = e.get("usage")
        return answer.read_text(), usage, [model]


def ask_agy(model, prompt, jpegs):
    """Run Gemini via Antigravity CLI subscription (`agy`, $0 real money). Stages any 1,600 px page JPEGs in a
    private temp directory and instructs the model to inspect them via `read_file` in page order before replying."""
    with tempfile.TemporaryDirectory(prefix="metadata-lead-agy-") as folder:
        paths = []
        for i, (_, b) in enumerate(jpegs):
            p = Path(folder, f"page-{i + 1:02d}.jpg")
            p.write_bytes(b)
            paths.append(str(p))
        if paths:
            img_lines = "\n".join(f"- Page {i + 1}: {p}" for i, p in enumerate(paths))
            full_prompt = (
                "First call `read_file` on EVERY attached page image below (in parallel if possible, in page order) "
                "so you can read the actual photographs alongside the OCR text, then reply with ONLY the requested "
                "JSON object and no other text or tool calls.\n\n"
                f"Page images:\n{img_lines}\n\n{prompt}"
            )
        else:
            full_prompt = "Do not call any tools. Reply with ONLY the requested JSON object.\n\n" + prompt
        cmd = [
            "agy", "--model", model, "--output-format", "json", "--disable-slash-commands",
            "--dangerously-skip-permissions", "--add-dir", folder, f"-p={full_prompt}",
        ]
        r = subprocess.run(cmd, cwd=folder, env=child_env("agy"), capture_output=True, text=True, timeout=TIMEOUT)
        raw_out = (r.stdout or "").strip()
        if r.returncode != 0 or not raw_out:
            text = (r.stdout[-2000:] + r.stderr[-2000:])
            if LIMIT.search(text):
                raise RuntimeError("limit")
            raise RuntimeError(f"agy failed (exit {r.returncode}): {text[:200]}")
        try:
            js = json.loads(raw_out)
        except ValueError:
            # Handle trailing/leading log lines if any
            lines = [ln for ln in raw_out.splitlines() if ln.strip().startswith("{")]
            js = json.loads(lines[-1]) if lines else None
        if not isinstance(js, dict) or js.get("status") != "SUCCESS":
            text = raw_out[-2000:] + (r.stderr or "")[-2000:]
            if LIMIT.search(text):
                raise RuntimeError("limit")
            raise RuntimeError(f"agy status={(js or {}).get('status')!r}")
        return js.get("response"), js.get("usage"), [model]


_aistudio_key = None


def _get_aistudio_key():
    global _aistudio_key
    if _aistudio_key is None:
        r = subprocess.run(
            ["/usr/bin/security", "find-generic-password", "-s", "com.archiveprocessor.app", "-a", "Gemini", "-w"],
            capture_output=True, text=True,
        )
        if r.returncode != 0 or not r.stdout.strip():
            raise RuntimeError("no Gemini key in Keychain (com.archiveprocessor.app / Gemini)")
        _aistudio_key = r.stdout.strip()
    return _aistudio_key


def ask_aistudio(model, prompt, jpegs):
    """Run Gemini 3.8 Flash via personal AI Studio key (`com.archiveprocessor.app / Gemini`), low thinking,
    temperature 0, images then text (~$0.65 total for 150 docs, well within $7 cap)."""
    import ssl
    import urllib.error
    import urllib.request
    parts = [{"inlineData": {"mimeType": "image/jpeg", "data": base64.b64encode(b).decode()}} for _, b in jpegs]
    parts.append({"text": prompt})
    body = {
        "contents": [{"role": "user", "parts": parts}],
        "generationConfig": {
            "temperature": 0,
            "maxOutputTokens": M.MAX_TOKENS,
            "thinkingConfig": {"thinkingLevel": "low"},
        },
    }
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
    req = urllib.request.Request(
        url,
        data=json.dumps(body).encode("utf-8"),
        headers={"Content-Type": "application/json", "x-goog-api-key": _get_aistudio_key()},
        method="POST",
    )
    ctx = ssl.create_default_context(cafile="/etc/ssl/cert.pem") if os.path.exists("/etc/ssl/cert.pem") else None
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT, context=ctx) as resp:
            data = json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        err_text = e.read().decode("utf-8", errors="replace")[:500]
        if e.code in (402, 429) or LIMIT.search(err_text):
            raise RuntimeError("limit")
        raise RuntimeError(f"aistudio HTTP {e.code}: {err_text[:200]}")
    cands = data.get("candidates") or []
    text = "".join(p.get("text", "") for p in ((cands[0].get("content") or {}).get("parts") or [])
                   if not p.get("thought")) if cands else ""
    u = data.get("usageMetadata") or {}
    in_tok = u.get("promptTokenCount") or 0
    out_tok = (u.get("candidatesTokenCount") or 0) + (u.get("thoughtsTokenCount") or 0)
    est_usd = round((in_tok * 0.75 + out_tok * 3.75) / 1e6, 6)
    usage = {
        "input_tokens": in_tok,
        "output_tokens": u.get("candidatesTokenCount") or 0,
        "thinking_tokens": u.get("thoughtsTokenCount") or 0,
        "est_cost_usd": est_usd,
    }
    return text, usage, [data.get("modelVersion") or model]


def identity(d, arm):
    slug, media = ARMS[arm]
    route, model, _ = MODELS[slug]
    jpegs = images(d) if media == "image" else []
    p = M.prompt(d, M.LEAD_WINDOW)
    meta = {"prompt_sha256": M.sha(p), "window": M.LEAD_WINDOW, "model": model, "route": route, "effort": EFFORT,
            "media": media, "images": [{"page": k, "sha256": hashlib.sha256(b).hexdigest()} for k, b in jpegs],
            "image_px": IR.SEND_SIDE if jpegs else None, "temperature": "route default"}
    return p, jpegs, meta


def cmd_order(a):
    ds = M.docs()
    out, pilot = order(ds)
    part = {d["id"]: d["part"] for d in ds}
    print(f"{len(out)} documents; pilot {len(pilot)}; order SHA-256 {M.sha(json.dumps(out))}")
    for n in (3, 30, 60, 100, 150, 299):
        sub = out[:n]
        print(n, {p: sum(part[i] == p for i in sub) for p in ("base", "clippings", "handwritten")})


def cmd_collect(a):
    if a.arm not in ARMS:
        sys.exit(f"unknown arm {a.arm}; one of {sorted(ARMS)}")
    slug, _media = ARMS[a.arm]
    route, model, _ = MODELS[slug]
    ds = {d["id"]: d for d in M.docs()}
    ids, _pilot = order(list(ds.values()))
    ids = ids[: a.limit]
    dest = M.CACHE / "replies" / a.arm
    dest.mkdir(parents=True, exist_ok=True)
    lock = open(dest / ".collect.lock", "a+")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit(f"{a.arm}: a collector is already running")
    todo = []
    for i in ids:
        f = dest / f"{i}.json"
        p, jpegs, meta = identity(ds[i], a.arm)
        if f.exists():
            saved = json.loads(f.read_text())["meta"]
            if any(saved.get(k) != meta[k] for k in ("prompt_sha256", "model", "images", "effort")):
                sys.exit(f"{f}: saved for another request; move it aside")
            continue
        todo.append((i, p, jpegs, meta))
    print(f"{a.arm}: {len(ids) - len(todo)} saved, {len(todo)} to ask", flush=True)
    ask = {"claude": ask_claude, "codex": ask_codex, "agy": ask_agy, "aistudio": ask_aistudio}[route]
    stop = threading.Event()
    log = M.CACHE / "lead-calls.jsonl"
    log_lock = threading.Lock()

    def one(job):
        i, p, jpegs, meta = job
        if stop.is_set():
            return None
        t0 = time.monotonic()
        try:
            raw, usage, returned = ask(model, p, jpegs)
        except RuntimeError as e:
            if str(e) == "limit":
                stop.set()
            with log_lock, open(log, "a") as fh:
                fh.write(json.dumps({"arm": a.arm, "id": i, "error": str(e), "at": time.time()}) + "\n")
            return f"{i}: {e}"
        except subprocess.TimeoutExpired:
            return f"{i}: timeout"
        wall = round(time.monotonic() - t0, 2)
        rec = {"meta": {**meta, "returned_models": returned, "wall_s": wall, "usage": usage},
               "raw": raw, "parsed": M.parse(raw)}
        tmp = dest / f".{i}.tmp"
        tmp.write_text(json.dumps(rec, ensure_ascii=False, indent=1))
        tmp.replace(dest / f"{i}.json")
        with log_lock, open(log, "a") as fh:
            fh.write(json.dumps({"arm": a.arm, "id": i, "wall_s": wall, "usage": usage,
                                 "parsed": rec["parsed"] is not None, "at": time.time()}) + "\n")
        return None

    failures = []
    with CF.ThreadPoolExecutor(a.workers) as pool:
        for n, err in enumerate(pool.map(one, todo), 1):
            if err:
                failures.append(err)
            if n % 10 == 0:
                print(f"{a.arm}: {n}/{len(todo)}", flush=True)
    done = sum(1 for i in ids if (dest / f"{i}.json").exists())
    print(f"{a.arm}: {done}/{len(ids)} saved; {len(failures)} failed{'; usage limit reached' if stop.is_set() else ''}")
    for f in failures[:5]:
        print("  ", f)
    if stop.is_set():
        sys.exit(3)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("order")
    c = sub.add_parser("collect")
    c.add_argument("arm")
    c.add_argument("--limit", type=int, default=3)
    c.add_argument("--workers", type=int, default=2)
    a = ap.parse_args()
    {"order": cmd_order, "collect": cmd_collect}[a.cmd](a)


if __name__ == "__main__":
    main()
