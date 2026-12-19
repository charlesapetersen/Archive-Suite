#!/usr/bin/env python3
"""W52.bench-helium-policy-and-parity: Owner 96 app-request parity check for Gemini Helium (Low).

Reuses the exact frozen Owner 96 upload JPEGs (2,048 px, JPEG quality 0.85), prompt (`OCRPrompt.build`),
and compiled Swift response parser (`ocr-app-request` -> `OCRPrompt.parseResponse`) from
`W46.p22-hydrogen-shipped-routes`, running strictly over the $0 Antigravity subscription CLI
(`ops/autonomous/bin/agy --model gemini-helium-low`).

Compares `gemini-helium-low` (app request) head-to-head against:
  - `hydrogen_app`: cached `gemini-4-hydrogen-low` app request (subscription, `W46.p22-hydrogen-shipped-routes`)
  - `hydrogen_panel_sub`: cached `gemini-4-hydrogen-low` panel request (subscription)
  - `hydrogen_panel_api`: cached `gemini-4-hydrogen-low` panel request (AI Studio API)
  - `gemini3.8-flash`: cached Gemini 3.8 Flash panel request (OpenRouter)

Usage:
    python3 ocr_helium_app_request.py collect [--limit N] [--workers K]
    uv run --offline --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy \\
        python ocr_helium_app_request.py report

Images and raw replies stay in ~/Library/Caches/ArchiveSuiteRehearsal/; segbench-results gets scores and counts only.
"""
from __future__ import annotations

import argparse
import csv
from concurrent.futures import ThreadPoolExecutor
import datetime
import hashlib
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import threading
import time

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "corpus")]
import ext_cloud_hydrogen as H        # noqa: E402
import ocr_hydrogen96 as H96          # noqa: E402
import ocr_hydrogen_app_request as HAR  # noqa: E402

REPO = HERE.parents[2]
MODEL = "gemini-helium-low"
LABEL = "gemini-helium-app"
ROUTE = "agy-subscription"
TIE = 0.49  # ocr-rerun-noise.md's rule, matching hydrogen-app-request-96.md

SRC_CACHE = HAR.CACHE
TOOL = HAR.TOOL
CACHE = H96.REHEARSAL / "W52.bench-helium-policy-and-parity" / "ocr96"
APP_CACHE = CACHE / "app"
OUT = H96.RESULTS / "helium-app-request-96"
CLI_DEFAULT = REPO / "ops/autonomous/bin/agy"

MAX_ATTEMPTS = 3
RETRY_BASE_DELAY_S = 15.0
DEFAULT_WORKERS = 5


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _load_app_request(j: dict) -> tuple[bytes, str]:
    image = (SRC_CACHE / "images" / (j["id"] + ".jpg")).read_bytes()
    prompt = (SRC_CACHE / "prompt.txt").read_text(encoding="utf-8")
    return image, prompt


def _decode_stream_json(stdout: str, attachment: Path, wall_s: float, attempt: int) -> tuple[str, dict, str, int]:
    events = [json.loads(line) for line in stdout.splitlines() if line.startswith("{")]
    init = next(event["init"] for event in events if "init" in event)
    result = next(event["result"] for event in reversed(events) if "result" in event)
    if result.get("status") != "SUCCESS":
        raise ValueError(f"CLI status={result.get('status')!r}")
    if init.get("model") != MODEL:
        raise RuntimeError(f"CLI initialized different model: {init.get('model')!r}")
    tools = [
        event["step_update"]
        for event in events
        if event.get("step_update", {}).get("tool_name")
    ]
    if any(step["tool_name"] != "read_file" for step in tools):
        raise RuntimeError("CLI attempted a tool outside the image-reading contract.")
    done = [step for step in tools if step.get("state") == "DONE"]
    if len(done) != 1:
        raise H.ImageReadError(f"CLI completed {len(done)} reads instead of 1.")
    read_path = Path(done[0]["tool_info"]["parameters"]["Path"])
    allowed_paths = {attachment, attachment.resolve(), Path(attachment.name)}
    if read_path not in allowed_paths:
        raise H.ImageReadError(f"CLI read unexpected path: {read_path}")
    return result.get("response") or "", result.get("usage") or {}, init["model"], len(done)


def _ask_helium(cli: Path, tmp_root: Path, env: dict[str, str], image: bytes, prompt: str, attempt: int) -> dict:
    started = time.monotonic()
    with tempfile.TemporaryDirectory(prefix="helium-app96-", dir=tmp_root) as scratch:
        page = Path(scratch, "page.jpg")
        page.write_bytes(image)
        instruction = H.WRAPPER.format(page=page) + prompt
        cmd = [
            str(cli),
            "--model",
            MODEL,
            "--sandbox",
            "--mode",
            "auto",
            "--disable-slash-commands",
            "--add-dir",
            scratch,
            "--output-format",
            "stream-json",
            "--print-timeout",
            "150s",
            f"-p={instruction}",
        ]
        try:
            proc = subprocess.run(
                cmd,
                cwd=scratch,
                env=env,
                capture_output=True,
                text=True,
                timeout=180,
            )
            stdout, stderr, rc = proc.stdout, proc.stderr, proc.returncode
        except subprocess.TimeoutExpired:
            stdout, stderr, rc = "", "local subprocess timeout", -1
    wall = round(time.monotonic() - started, 3)
    if rc == 0:
        try:
            raw, usage, model_reported, image_reads = _decode_stream_json(stdout, page, wall, attempt)
            return {
                "raw": raw,
                "usage": usage,
                "model_reported": model_reported,
                "image_reads": image_reads,
                "wall_s": wall,
                "attempts": attempt,
            }
        except H.ImageReadError:
            raise
        except (ValueError, KeyError, StopIteration) as exc:
            evidence = stdout + "\n" + stderr
            if H.HARD_QUOTA_RE.search(evidence):
                raise H.HardQuotaError("subscription quota reached") from exc
            if H.RATE_LIMIT_RE.search(evidence) or H.TRANSIENT_RE.search(evidence):
                raise H.RateLimitError("transient parse/transport error") from exc
            raise RuntimeError(f"invalid stream-json response: {exc}") from exc
    evidence = stdout + "\n" + stderr
    if H.HARD_QUOTA_RE.search(evidence):
        raise H.HardQuotaError("subscription quota or guard refusal")
    if H.RATE_LIMIT_RE.search(evidence) or H.TRANSIENT_RE.search(evidence):
        raise H.RateLimitError(f"transient/429 error (exit {rc})")
    raise RuntimeError(f"CLI exit {rc}: {evidence[-200:]}")


def collect(limit: int | None, workers: int, cli: Path, skip_usage_check: bool) -> None:
    if not (SRC_CACHE / "prompt.txt").exists() or not (SRC_CACHE / "images").is_dir():
        raise SystemExit(f"Missing frozen Owner 96 app cache at {SRC_CACHE}; run ocr_hydrogen_app_request.py prepare first.")
    APP_CACHE.mkdir(parents=True, exist_ok=True)
    tmp_root = CACHE / "tmp"
    tmp_root.mkdir(parents=True, exist_ok=True)
    env = H.build_agy_env(tmp_root)

    # Verify prompt matches compiled app binary.
    live_prompt = HAR.app_prompt()
    cached_prompt = (SRC_CACHE / "prompt.txt").read_text(encoding="utf-8")
    if live_prompt != cached_prompt:
        raise SystemExit("OCRPrompt.build output changed since W46.p22-hydrogen-shipped-routes cache was prepared.")

    all_jobs = HAR.jobs()
    todo = [j for j in all_jobs if not (APP_CACHE / (j["id"] + ".json")).exists()]
    if limit is not None:
        todo = todo[:limit]
    if not todo:
        print(f"All {len(all_jobs)}/{len(all_jobs)} Owner 96 replies already cached in {APP_CACHE}.", flush=True)
        return

    quota_start = quota_end = None
    if not skip_usage_check:
        quota_start = H.check_usage(cli, env, CACHE / "quota.jsonl", dispatch=True)

    halted = threading.Event()
    backoff_lock = threading.Lock()
    backoff_until = 0.0
    stats_lock = threading.Lock()
    stats = {"new": 0, "retries": 0, "image_retries": 0, "failures": []}

    def wait_backoff() -> None:
        while True:
            if halted.is_set():
                raise H.HardQuotaError("halted")
            with backoff_lock:
                rem = backoff_until - time.monotonic()
            if rem <= 0:
                return
            time.sleep(min(rem, 1.0))

    def bump_backoff(delay: float) -> None:
        nonlocal backoff_until
        with backoff_lock:
            target = time.monotonic() + delay
            if target > backoff_until:
                backoff_until = target

    def one(j: dict) -> None:
        jid = j["id"]
        out_path = APP_CACHE / (jid + ".json")
        if out_path.exists():
            return
        image, prompt = _load_app_request(j)
        img_sha = _sha256(image)
        p_sha = _sha256(prompt.encode("utf-8"))
        for attempt in range(1, MAX_ATTEMPTS + 1):
            if halted.is_set():
                return
            wait_backoff()
            try:
                with stats_lock:
                    stats["new"] += 1
                res = _ask_helium(cli, tmp_root, env, image, prompt, attempt)
                rec = {
                    "id": jid,
                    "raw": res["raw"],
                    "usage": res["usage"],
                    "model": MODEL,
                    "model_reported": res["model_reported"],
                    "image_reads": res["image_reads"],
                    "route": ROUTE,
                    "arm": "app",
                    "image_sha256": img_sha,
                    "prompt_sha256": p_sha,
                    "wall_s": res["wall_s"],
                    "attempts": res["attempts"],
                    "at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                }
                H.save_json_atomic(out_path, rec)
                print(f"{jid}: ok, {res['wall_s']:.1f}s, attempt {attempt}.", flush=True)
                return
            except H.HardQuotaError as exc:
                halted.set()
                with stats_lock:
                    stats["failures"].append((jid, str(exc)))
                return
            except H.ImageReadError as exc:
                with stats_lock:
                    stats["image_retries"] += 1
                if attempt >= 2:
                    with stats_lock:
                        stats["failures"].append((jid, str(exc)))
                    return
            except H.RateLimitError as exc:
                with stats_lock:
                    stats["retries"] += 1
                if attempt >= MAX_ATTEMPTS:
                    with stats_lock:
                        stats["failures"].append((jid, str(exc)))
                    return
                delay = min(120.0, RETRY_BASE_DELAY_S * (2 ** (attempt - 1)))
                print(f"{jid}: rate-limit/transient (attempt {attempt}), backing off {delay:.1f}s.", flush=True)
                bump_backoff(delay)
                time.sleep(delay)
            except Exception as exc:  # noqa: BLE001
                with stats_lock:
                    stats["failures"].append((jid, str(exc)[:200]))
                return

    # Pilot check on page 0 first before fanning out.
    pilot = todo[0]
    one(pilot)
    pilot_file = APP_CACHE / (pilot["id"] + ".json")
    if not pilot_file.exists():
        raise RuntimeError(f"Pilot page {pilot['id']} failed: {stats['failures']}")
    pilot_rec = json.loads(pilot_file.read_text(encoding="utf-8"))
    if pilot_rec.get("model_reported") != MODEL or pilot_rec.get("image_reads") != 1:
        raise RuntimeError(f"Pilot verification failed for {pilot['id']}: {pilot_rec}")

    rest = todo[1:]
    if rest and not halted.is_set():
        with ThreadPoolExecutor(max_workers=max(1, min(workers, len(rest)))) as pool:
            list(pool.map(one, rest))

    if not skip_usage_check:
        quota_end = H.check_usage(cli, env, CACHE / "quota.jsonl", dispatch=False)
        delta = H._quota_delta(quota_start, quota_end)
        meta = {
            "at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "quota_start": H._quota_summary(quota_start),
            "quota_end": H._quota_summary(quota_end),
            "quota_delta": delta,
            "stats": {k: v for k, v in stats.items() if k != "failures"},
            "failure_count": len(stats["failures"]),
        }
        (CACHE / "last_collect_meta.json").write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")

    done = sum((APP_CACHE / (j["id"] + ".json")).exists() for j in all_jobs)
    print(f"app ({MODEL}): {done}/{len(all_jobs)} saved; {len(stats['failures'])} failed.", flush=True)
    for f in stats["failures"][:10]:
        print("  failed", f, flush=True)


def report() -> None:
    import ocr_pages_export as E
    import ocr_panel as P
    import ocr_panel_score as S
    import ocr_truth as T

    kinds = {r["page"]: r["kind"] for r in P.rows()}
    js = HAR.jobs()
    pages = [j["id"].split("-")[0] for j in js]
    truth = {p: (P.TRUTH / "truth" / (p + ".txt")).read_text(encoding="utf-8") for p in pages}
    hands = set(json.loads((H96.RESULTS / "ocr-hands-rescore.json").read_text(encoding="utf-8"))["pages"])
    prompt = HAR.app_prompt()
    if (SRC_CACHE / "prompt.txt").read_text(encoding="utf-8") != prompt:
        raise SystemExit("The app's OCR prompt changed since collection.")

    recs_he_app = {j["id"]: json.loads((APP_CACHE / (j["id"] + ".json")).read_text(encoding="utf-8")) for j in js}
    recs_h_app = {j["id"]: json.loads((SRC_CACHE / "app" / (j["id"] + ".json")).read_text(encoding="utf-8")) for j in js}
    recs_h_panel = {j["id"]: json.loads((SRC_CACHE / "panel" / (j["id"] + ".json")).read_text(encoding="utf-8")) for j in js}

    for j in js:
        image, sent = _load_app_request(j)
        img_sha, p_sha = _sha256(image), _sha256(sent.encode("utf-8"))
        r = recs_he_app[j["id"]]
        if r["image_sha256"] != img_sha or r["prompt_sha256"] != p_sha:
            raise SystemExit(f"helium_app {j['id']}: saved reply answered a different request")
        if r.get("model_reported") != MODEL or r.get("image_reads") != 1:
            raise SystemExit(f"helium_app {j['id']}: bad receipt metadata")

    parsed_he_app = HAR.app_texts(recs_he_app)
    parsed_h_app = HAR.app_texts(recs_h_app)

    readings = {
        "helium_app": {j["id"]: (parsed_he_app[j["id"]]["text"] if parsed_he_app[j["id"]]["classification"] else None) for j in js},
        "hydrogen_app": {j["id"]: (parsed_h_app[j["id"]]["text"] if parsed_h_app[j["id"]]["classification"] else None) for j in js},
        "hydrogen_panel_sub": {
            j["id"]: ((T.parse_draft(recs_h_panel[j["id"]]["raw"]) or {}).get("text") if recs_h_panel[j["id"]]["raw"] else None)
            for j in js
        },
    }
    for route in ("gemini4-hydrogen", "gemini3.8-flash"):
        readings[route] = {}
        for j in js:
            got, _ = E.reading(route, j["id"]) if route != "gemini4-hydrogen" else (
                H96.parsed(E.load(H96.CACHE / "low" / (j["id"] + ".json"))), None
            )
            readings[route][j["id"]] = got["text"] if got else None

    names = {
        "helium_app": "Helium, app request (subscription)",
        "hydrogen_app": "Hydrogen, app request (subscription)",
        "hydrogen_panel_sub": "Hydrogen, panel request (subscription)",
        "gemini4-hydrogen": "Hydrogen, panel request (AI Studio API)",
        "gemini3.8-flash": "Gemini 3.8 Flash, panel request (OpenRouter)",
    }

    scored = {
        r: {j["id"]: S.score(truth[j["id"].split("-")[0]], readings[r][j["id"]] or "") for j in js}
        for r in readings
    }
    nes = {r: {i: v["nes"] for i, v in scored[r].items()} for r in readings}
    ok = {r: {i: readings[r][i] is not None for i in nes[r]} for r in readings}
    mean = lambda xs: sum(xs) / len(xs) if xs else float("nan")

    def verdict(d: dict) -> str:
        if d["lo"] <= 0 <= d["hi"] or abs(100 * d["delta"]) < TIE:
            return "tie"
        return "ahead" if d["delta"] > 0 else "behind"

    def pair(a: str, b: str, ids: list[str] | None = None, answered: bool = True) -> dict:
        ids = [j["id"] for j in js] if ids is None else ids
        both = [i for i in ids if not answered or (ok[a][i] and ok[b][i])]
        d = S.paired([nes[a][i] for i in both], [nes[b][i] for i in both])
        return {**d, "verdict": verdict(d)}

    def summary(r: str, ids: list[str]) -> dict:
        ans = [i for i in ids if ok[r][i]]
        return {
            "pages": len(ids),
            "answered": len(ans),
            "nes_answered": mean([nes[r][i] for i in ans]),
            "nes_all": mean([nes[r][i] for i in ids]),
        }

    ids = [j["id"] for j in js]
    hand_ids = [i for i in ids if i.split("-")[0] in hands]
    classes: dict[str, int] = {}
    for x in parsed_he_app.values():
        key = x["classification"] or "none"
        classes[key] = classes.get(key, 0) + 1
    rotations = dict(sorted({str(x["rotation"]): sum(y["rotation"] == x["rotation"] for y in parsed_he_app.values()) for x in parsed_he_app.values()}.items()))

    use = lambda recs, k: sum((r.get("usage") or {}).get(k, 0) or 0 for r in recs.values())
    collect_meta = {}
    meta_path = CACHE / "last_collect_meta.json"
    if meta_path.exists():
        collect_meta = json.loads(meta_path.read_text(encoding="utf-8"))

    detail = [{**scored["helium_app"][i], "ok": ok["helium_app"][i], "kind": kinds[i.split("-")[0]], "cost": 0} for i in ids]
    out = {
        "pages": len(ids),
        "model": MODEL,
        "route": "agy subscription",
        "api_usd": 0.0,
        "names": names,
        "app_prompt_sha256": _sha256(prompt.encode("utf-8")),
        "app_classifications": classes,
        "app_rotations": rotations,
        "all96": {r: summary(r, ids) for r in readings},
        "hands16": {r: summary(r, hand_ids) for r in readings},
        "by_kind": {
            k: {r: summary(r, [i for i in ids if kinds[i.split("-")[0]] == k]) for r in readings}
            for k in sorted({kinds[p] for p in pages})
        },
        "paired": {
            "helium_app_minus_hydrogen_app": pair("helium_app", "hydrogen_app"),
            "helium_app_minus_hydrogen_app_all": pair("helium_app", "hydrogen_app", answered=False),
            "helium_app_minus_38flash": pair("helium_app", "gemini3.8-flash"),
            "helium_app_minus_38flash_all": pair("helium_app", "gemini3.8-flash", answered=False),
            "helium_app_minus_hydrogen_panel_sub": pair("helium_app", "hydrogen_panel_sub"),
            "helium_app_minus_api_panel": pair("helium_app", "gemini4-hydrogen"),
            "hands_helium_app_minus_hydrogen_app": pair("helium_app", "hydrogen_app", hand_ids, answered=False),
            "hands_helium_app_minus_38flash": pair("helium_app", "gemini3.8-flash", hand_ids, answered=False),
            "typewritten_helium_app_minus_hydrogen_app": pair(
                "helium_app", "hydrogen_app", [i for i in ids if kinds[i.split("-")[0]] == "typewritten"], answered=False
            ),
            "printed_helium_app_minus_hydrogen_app": pair(
                "helium_app", "hydrogen_app", [i for i in ids if kinds[i.split("-")[0]] == "printed"], answered=False
            ),
        },
        "tokens": {
            "helium_app": {k: use(recs_he_app, k) for k in ("input_tokens", "output_tokens", "thinking_tokens")},
            "hydrogen_app": {k: use(recs_h_app, k) for k in ("input_tokens", "output_tokens", "thinking_tokens")},
        },
        "median_seconds": {
            "helium_app": round(statistics.median(r["wall_s"] for r in recs_he_app.values()), 3),
            "hydrogen_app": round(statistics.median(r["wall_s"] for r in recs_h_app.values()), 3),
        },
        "collection_meta": collect_meta,
        "app_aggregate": S.aggregate(detail),
    }

    with (OUT.parent / (OUT.name + "-groups.csv")).open("w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["route", "attribute", "value", "n", "ok", "nes", "chrf", "miss", "add", "words", "cost"])
        for k in sorted({d["kind"] for d in detail}):
            g = S.aggregate([d for d in detail if d["kind"] == k])
            w.writerow([LABEL, "kind", k, g["n"], g["ok"], g["nes"], g["chrf"], g["miss"], g["add"], g["words"], 0])

    OUT.with_suffix(".json").write_text(json.dumps(out, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    OUT.with_suffix(".md").write_text(markdown(out), encoding="utf-8")
    print(json.dumps({k: out[k] for k in ("all96", "paired", "app_classifications", "tokens", "median_seconds")}, indent=1))


def markdown(o: dict) -> str:
    pct = lambda x: f"{100 * x:.2f}"
    iv = lambda d: (
        f"{100 * d['delta']:+.2f} NES points on {d['n']} pages (95% bootstrap {100 * d['lo']:+.2f} to "
        f"{100 * d['hi']:+.2f}; permutation p {d['p']:.3f}): **{d['verdict']}**"
    )
    p, g, a = o["paired"], o["all96"], o["app_aggregate"]
    order = ("helium_app", "hydrogen_app", "hydrogen_panel_sub", "gemini4-hydrogen", "gemini3.8-flash")
    short = {
        "helium_app": "Helium app (sub)",
        "hydrogen_app": "Hydrogen app (sub)",
        "hydrogen_panel_sub": "Hydrogen panel (sub)",
        "gemini4-hydrogen": "Hydrogen panel (API)",
        "gemini3.8-flash": "3.8 Flash panel",
    }
    qdelta = (o.get("collection_meta") or {}).get("quota_delta")
    quota_str = (
        f"weekly {qdelta['weekly_delta']:+.1%}, 5h {qdelta['5h_delta']:+.1%}"
        if qdelta
        else "not recorded"
    )
    t_he = o["tokens"]["helium_app"]
    t_hy = o["tokens"]["hydrogen_app"]
    classes = ", ".join(f"{k} {v}" for k, v in sorted(o["app_classifications"].items()))
    he_vs_hy = p["helium_app_minus_hydrogen_app"]

    L = [
        "# Gemini Helium (Low) with the app's OCR request on the owner's 96 (W52.bench-helium-policy-and-parity)",
        "",
        "Owner-requested `$0` subscription parity check (2026-12-18) running **`gemini-helium-low`** through `agy` "
        "with the exact same app classify/rotate/transcribe prompt (`OCRPrompt.build`), 2,048 px quality-0.85 JPEG "
        "(`ImageEncoding.loadImageAsJPEG`), and Swift parser (`OCRPrompt.parseResponse`) used by "
        "[`hydrogen-app-request-96.md`](hydrogen-app-request-96.md). Compares directly against the cached "
        "`gemini-4-hydrogen-low` app-request and panel-request readings.",
        "",
        "## Verdict", "",
        f"**App-request parity (`gemini-helium-low` vs. `gemini-4-hydrogen-low`):** {iv(he_vs_hy)}. "
        f"Against Gemini 3.8 Flash's cloud-panel reading on pages both answered: {iv(p['helium_app_minus_38flash'])}. "
        f"Against Hydrogen's subscription panel request: {iv(p['helium_app_minus_hydrogen_panel_sub'])}. "
        f"Against Hydrogen's AI Studio panel reading: {iv(p['helium_app_minus_api_panel'])}.",
        "",
        "| | " + " | ".join(o["names"][r] for r in order) + " |",
        "|---|---:|---:|---:|---:|---:|",
        "| pages answered | " + " | ".join(f"{g[r]['answered']}/{g[r]['pages']}" for r in order) + " |",
        "| NES on the pages answered | " + " | ".join(pct(g[r]["nes_answered"]) for r in order) + " |",
        "| NES, all 96 (failure = 0) | " + " | ".join(pct(g[r]["nes_all"]) for r in order) + " |",
        "| hand pages, NES (16, failure = 0) | " + " | ".join(pct(o["hands16"][r]["nes_all"]) for r in order) + " |",
        "",
        f"- Helium app less Hydrogen app, failures counted as 0: {iv(p['helium_app_minus_hydrogen_app_all'])}.",
        f"- Helium app less 3.8 Flash, failures counted as 0: {iv(p['helium_app_minus_38flash_all'])}.",
        f"- Helium app less Hydrogen app on the 16 hand pages: {iv(p['hands_helium_app_minus_hydrogen_app'])}.",
        f"- Helium app less 3.8 Flash on the 16 hand pages: {iv(p['hands_helium_app_minus_38flash'])}.",
        f"- Helium app less Hydrogen app on typewritten pages: {iv(p['typewritten_helium_app_minus_hydrogen_app'])}.",
        f"- Helium app less Hydrogen app on printed pages: {iv(p['printed_helium_app_minus_hydrogen_app'])}.",
        "",
        "| kind | pages | " + " | ".join(short[r] for r in order) + " |",
        "|---|---:|---:|---:|---:|---:|---:|",
    ]
    for k, v in o["by_kind"].items():
        L.append(f"| {k} | {v['helium_app']['pages']} | " + " | ".join(f"{pct(v[r]['nes_answered'])} ({v[r]['answered']})" for r in order) + " |")
    L += [
        "",
        f"The app's header parsed on **{sum(o['app_classifications'].values()) - o['app_classifications'].get('none', 0)}/96** "
        f"pages ({classes}; rotations: {o['app_rotations']}).",
        f"Speed & tokens: Helium app median **{o['median_seconds']['helium_app']:.1f}s/page** "
        f"({t_he['thinking_tokens']:,} thinking tokens, {t_he['output_tokens']:,} output tokens) vs. "
        f"Hydrogen app median **{o['median_seconds']['hydrogen_app']:.1f}s/page** "
        f"({t_hy['thinking_tokens']:,} thinking tokens, {t_hy['output_tokens']:,} output tokens). "
        f"Quota delta across the shared Antigravity bucket: {quota_str}. Paid API spend: **$0.0000**.",
        "",
        "## Original pages (96, excluding the agreement-only letters)",
        "",
        "| route | completed / attempted / 96 | NES % | chrF2 % | words missed % | words added % | cost / page |",
        "|---|---:|---:|---:|---:|---:|---:|",
        f"| {LABEL} · Antigravity subscription, app OCR request | {a['ok']}/96/96 | {100 * a['nes']:.2f} | "
        f"{100 * a['chrf']:.2f} | {100 * a['miss']:.2f} | {100 * a['add']:.2f} | $0.0000 (subscription; no published API price) |",
        "",
        "## Measurement card",
        "",
        "- **Truth.** The adjudicated 96 (`ocr_panel.TRUTH`, with its corrections and the owner's handwriting sheet). Its drafter is Gemini 3.8 Flash (panel prompt); both Hydrogen and Helium are drafter relatives.",
        "- **Selection.** The frozen 96; exact same 2,048 px q=0.85 JPEGs and `OCRPrompt.build` SHA-256 as `W46.p22-hydrogen-shipped-routes`.",
        "- **Verification.** Every receipt verified `model_reported == 'gemini-helium-low'` and `image_reads == 1` with `read_file`-only tool contract.",
        f"- **Noise.** n = 96, paired page bootstrap (10,000); `W46.ocr-rerun-noise` floor ({TIE} NES points).",
        "- **Scope.** Owner 96 app-request parity check only (unlocks downstream `W52.proc-gemini-helium-language-routing`). Does not add Helium to `ArchiveOCRBench` main tables (895-page public baseline skipped per owner 2026-12-18).",
        "",
    ]
    return "\n".join(L)


def main() -> None:
    os.umask(0o077)
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", choices=["collect", "report"])
    ap.add_argument("--limit", type=int)
    ap.add_argument("--workers", type=int, default=DEFAULT_WORKERS)
    ap.add_argument("--cli", type=Path, default=CLI_DEFAULT)
    ap.add_argument("--skip-usage-check", action="store_true")
    a = ap.parse_args()
    if a.command == "collect":
        collect(a.limit, a.workers, a.cli, a.skip_usage_check)
    else:
        report()


if __name__ == "__main__":
    main()
