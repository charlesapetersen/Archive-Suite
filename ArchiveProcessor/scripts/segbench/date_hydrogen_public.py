#!/usr/bin/env python3
"""W46.date-hydrogen-public: Measure Gemini 4 Hydrogen (Low) on the 300 frozen dated public documents
via the Antigravity Gemini subscription (`agy`, $0 real money).

Uses the exact frozen public-document prompts and app parser from `public_dates.py` and `date_tagging.py`
(Library of Congress By the People, seed 41, 300 documents: 150 day / 90 month / 60 year; 257 year-in-text,
43 not-in-text).

Note on thinking levels: `agy` exposes `gemini-4-hydrogen-low`, `medium`, `high`, and `xhigh` (`--effort`
accepts only `low|medium|high|xhigh|max`). Neither `minimal` nor `off` thinking is exposed on the `$0`
subscription CLI, so only the default `Low` arm can be collected on `agy`.

    python3 date_hydrogen_public.py collect [--limit N] [--workers K]
    python3 date_hydrogen_public.py report
"""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import sys
import tempfile
import threading
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import date_tagging as D  # noqa: E402
import public_dates as P  # noqa: E402

MODEL = "gemini-4-hydrogen-low"
LABEL = "gemini4-hydrogen-low"
WRAPPER = "Do not call any tools. Reply with ONLY the requested JSON object.\n\n"
TIMEOUT = 180
RETRIES = 2
LIMIT = re.compile(
    r"usage limit|session limit|rate.limit|out of credits|insufficient.quota|\b429\b|limit reached",
    re.I,
)

RESULTS_DIR = HERE.parents[1] / "segbench-results"
OUT_JSON = RESULTS_DIR / "date-hydrogen-public.json"
OUT_MD = RESULTS_DIR / "date-hydrogen-public.md"


def child_env():
    drop = ("GEMINI_API_KEY", "GOOGLE_API_KEY", "ANTHROPIC_API_KEY", "OPENAI_API_KEY")
    return {k: v for k, v in os.environ.items() if k not in drop}


def sha256(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def test_docs():
    docs = [d for d in P.load() if d.get("test")]
    if len(docs) != P.TEST_N:
        raise SystemExit(f"Expected {P.TEST_N} frozen test documents, found {len(docs)}")
    return docs


def answer_file(doc) -> Path:
    return Path(P.answer_path(doc["prompt"], LABEL))


def ask_agy(prompt: str):
    full_prompt = WRAPPER + prompt
    with tempfile.TemporaryDirectory(prefix="date-h2-") as folder:
        cmd = [
            "agy",
            "--model", MODEL,
            "--output-format", "json",
            "--disable-slash-commands",
            "--dangerously-skip-permissions",
            "--add-dir", folder,
            f"-p={full_prompt}",
        ]
        t0 = time.monotonic()
        r = subprocess.run(
            cmd,
            cwd=folder,
            env=child_env(),
            capture_output=True,
            text=True,
            timeout=TIMEOUT,
        )
        wall_s = time.monotonic() - t0
        raw_out = (r.stdout or "").strip()
        if r.returncode != 0 or not raw_out:
            text = (r.stdout or "")[-2000:] + (r.stderr or "")[-2000:]
            if LIMIT.search(text):
                raise RuntimeError("limit")
            raise RuntimeError(f"agy failed (exit {r.returncode}): {text[:240]}")
        try:
            js = json.loads(raw_out)
        except ValueError:
            lines = [ln for ln in raw_out.splitlines() if ln.strip().startswith("{")]
            js = json.loads(lines[-1]) if lines else None
        if not isinstance(js, dict) or js.get("status") != "SUCCESS":
            text = raw_out[-2000:] + (r.stderr or "")[-2000:]
            if LIMIT.search(text):
                raise RuntimeError("limit")
            raise RuntimeError(f"agy status={(js or {}).get('status')!r}: {str((js or {}).get('error', ''))[:160]}")
        return js.get("response", ""), js.get("usage") or {}, js.get("duration_seconds"), wall_s


def write_json_atomic(path: Path, obj: dict):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(obj, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def cmd_collect(args):
    docs = test_docs()
    out_dir = Path(P.CACHE) / ("answers-" + LABEL)
    out_dir.mkdir(parents=True, exist_ok=True)
    all_todo = [d for d in docs if not answer_file(d).exists()]
    already = len(docs) - len(all_todo)
    todo = all_todo[: args.limit] if args.limit is not None else all_todo
    print(f"Total {len(docs)} docs; {already} already cached; collecting {len(todo)} with {args.workers} workers...", flush=True)
    if not todo:
        return

    stop = threading.Event()
    lock = threading.Lock()
    done_now = [0]
    failures = []
    t_start = time.monotonic()

    def one(doc):
        if stop.is_set():
            return
        last_err = None
        for attempt in range(1, RETRIES + 2):
            if stop.is_set():
                return
            try:
                raw, usage, dur_s, wall_s = ask_agy(doc["prompt"])
                rec = {
                    "candidates": [{"content": {"parts": [{"text": raw}]}}],
                    "id": doc["id"],
                    "prompt_id": D.prompt_id(doc["prompt"]),
                    "prompt_sha256": sha256(doc["prompt"]),
                    "wrapper_sha256": sha256(WRAPPER),
                    "model": MODEL,
                    "route": "agy",
                    "usage": usage,
                    "duration_seconds": dur_s,
                    "wall_s": round(wall_s, 3),
                    "attempt": attempt,
                    "at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
                }
                write_json_atomic(answer_file(doc), rec)
                with lock:
                    done_now[0] += 1
                    n = done_now[0]
                    if n % 25 == 0 or n == len(todo):
                        elapsed = time.monotonic() - t_start
                        print(f"  progress: {n}/{len(todo)} collected ({elapsed:.1f}s elapsed)", flush=True)
                return
            except Exception as exc:  # noqa: BLE001
                last_err = str(exc)
                if last_err == "limit":
                    stop.set()
                    break
                if attempt <= RETRIES:
                    time.sleep(2 * attempt)
        with lock:
            failures.append((doc["id"], (last_err or "unknown")[:180]))

    with ThreadPoolExecutor(max_workers=args.workers) as pool:
        list(pool.map(one, todo))

    cached = sum(answer_file(d).exists() for d in docs)
    print(
        f"Done: {cached}/{len(docs)} cached ({done_now[0]} new); {len(failures)} failed"
        + ("; usage limit reached" if stop.is_set() else ""),
        flush=True,
    )
    for ident, err in failures[:15]:
        print(f"  FAILED {ident}: {err}", flush=True)
    if stop.is_set() or failures:
        sys.exit(2 if stop.is_set() else 1)


def pct(num: int, den: int) -> str:
    return f"{(100.0 * num / den):.1f}%" if den else "—"


def percentile(vals, p):
    if not vals:
        return None
    s = sorted(vals)
    idx = (len(s) - 1) * p
    lo = int(idx)
    hi = min(lo + 1, len(s) - 1)
    frac = idx - lo
    return s[lo] * (1 - frac) + s[hi] * frac


def cmd_report(_args):
    docs = test_docs()
    rows = []
    missing = []
    walls = []
    durs = []
    in_toks = []
    out_toks = []
    think_toks = []
    vis_toks = []
    tot_toks = []
    raw_prompt_chars = []
    attempts = []

    for d in docs:
        p = answer_file(d)
        if not p.exists():
            missing.append(d["id"])
            continue
        resp = json.loads(p.read_text(encoding="utf-8"))
        year, month, du, ok = D.app_parse(resp)
        day = P.reply_day(resp)
        rows.append({
            **d,
            "y": int(year) if year and re.fullmatch(r"\d{4}", year) else None,
            "m": month if isinstance(month, int) else None,
            "d": day,
            "du": bool(du),
            "parsed": ok,
        })
        if isinstance(resp.get("wall_s"), (int, float)):
            walls.append(float(resp["wall_s"]))
        if isinstance(resp.get("duration_seconds"), (int, float)):
            durs.append(float(resp["duration_seconds"]))
        u = resp.get("usage") or {}
        if isinstance(u.get("input_tokens"), (int, float)):
            in_toks.append(int(u["input_tokens"]))
        if isinstance(u.get("output_tokens"), (int, float)):
            out_toks.append(int(u["output_tokens"]))
        if isinstance(u.get("thinking_tokens"), (int, float)):
            think_toks.append(int(u["thinking_tokens"]))
        if isinstance(u.get("output_tokens"), (int, float)) and isinstance(u.get("thinking_tokens"), (int, float)):
            vis_toks.append(max(0, int(u["output_tokens"]) - int(u["thinking_tokens"])))
        if isinstance(u.get("total_tokens"), (int, float)):
            tot_toks.append(int(u["total_tokens"]))
        raw_prompt_chars.append(len(d["prompt"]))
        attempts.append(int(resp.get("attempt", 1)))

    if missing:
        raise SystemExit(f"Cannot report: {len(missing)}/{len(docs)} documents missing (first: {missing[:5]})")

    scores = P.score_rows(rows)

    # Date Uncertain vs cataloguer-supplied truth
    supplied_rows = [r for r in rows if r["truth"]["supplied"]]
    nonsupplied_rows = [r for r in rows if not r["truth"]["supplied"]]
    du_stats = {
        "supplied_total": len(supplied_rows),
        "supplied_marked_du": sum(1 for r in supplied_rows if r["du"]),
        "nonsupplied_total": len(nonsupplied_rows),
        "nonsupplied_marked_du": sum(1 for r in nonsupplied_rows if r["du"]),
        "total_marked_du": sum(1 for r in rows if r["du"]),
    }

    # Update date-tagging-public.json (same schema as existing models)
    pub_json_path = Path(P.RESULTS_JSON)
    pub_data = json.loads(pub_json_path.read_text(encoding="utf-8")) if pub_json_path.exists() else {}
    pub_data.setdefault("models", {})[LABEL] = scores
    pub_json_path.write_text(json.dumps(pub_data, indent=1) + "\n", encoding="utf-8")

    # Token and latency aggregates
    sum_in = sum(in_toks)
    sum_out = sum(out_toks)
    sum_think = sum(think_toks)
    sum_vis = sum(vis_toks)
    think_share = (sum_think / sum_out) if sum_out else 0.0

    # Estimated direct AI Studio cost (Hydrogen list price: $1.50/M input, $7.50/M output incl. thinking)
    # Note: agy input_tokens includes ~13.9k CLI preamble per call; estimate raw prompt tokens at ~chars/4.
    est_raw_in_toks = int(round(sum(raw_prompt_chars) / 4.0))
    est_api_cost_low_usd = (est_raw_in_toks / 1e6) * 1.50 + (sum_out / 1e6) * 7.50
    est_api_cost_nothink_usd = (est_raw_in_toks / 1e6) * 1.50 + (sum_vis / 1e6) * 7.50
    est_thinking_cost_share = ((sum_think / 1e6) * 7.50 / est_api_cost_low_usd) if est_api_cost_low_usd else 0.0

    def stats_block(vals):
        if not vals:
            return {}
        return {
            "count": len(vals),
            "sum": round(sum(vals), 3),
            "mean": round(statistics.mean(vals), 3),
            "median": round(statistics.median(vals), 3),
            "p95": round(percentile(vals, 0.95), 3),
            "min": round(min(vals), 3),
            "max": round(max(vals), 3),
        }

    # Dataset fingerprint (sorted doc IDs + prompt hashes)
    id_sha = sha256("\n".join(sorted(d["id"] for d in docs)))
    prompt_set_sha = sha256("\n".join(sorted(D.prompt_id(d["prompt"]) for d in docs)))

    summary = {
        "item": "W46.date-hydrogen-public",
        "date": time.strftime("%Y-%m-%d"),
        "model": MODEL,
        "label": LABEL,
        "route": "agy (Antigravity Gemini subscription, $0 API)",
        "real_money_spent_usd": 0.0,
        "minimal_or_off_arm": {
            "status": "not_available_on_zero_dollar_routes",
            "reason": (
                "agy exposes only gemini-4-hydrogen-{low,medium,high,xhigh} and --effort accepts only "
                "low|medium|high|xhigh|max; minimal and off thinking levels are rejected by agy and "
                "cannot be run on the $0 subscription route."
            ),
            "colab_ai_minimal_probe": {
                "item": "W46.date-hydrogen-colab-minimal-probe",
                "date": "2026-12-17",
                "runtime": "Colab CPU (google-colab-cli, Python 3.13.18)",
                "real_money_spent_usd": 0.0,
                "colab_ai_exports": ["generate_text", "list_models", "ModelProxyServiceError"],
                "colab_ai_default_model": "google/gemini-3.8-flash",
                "colab_ai_generate_text_signature": "(prompt: str, model_name: str = 'google/gemini-3.8-flash', stream: bool = False)",
                "exposes_thinking_param": False,
                "headless_list_models_error": (
                    "google.colab.userdata.TimeoutException: Requesting secret MODEL_PROXY_API_KEY timed out. "
                    "Secrets can only be fetched when running from the Colab UI."
                ),
                "prior_ui_proxy_probe": {
                    "item": "W46.model-sweep-owner-gemini",
                    "date": "2026-12-03",
                    "models": [
                        "google/gemini-3.1-pro-preview",
                        "google/gemini-3.5-flash-lite",
                        "google/gemini-3.6-flash",
                        "google/gemini-3.8-flash",
                    ],
                    "dropped_params": {"rotation": ["reasoning_effort"]},
                },
                "conclusion": (
                    "Colab CPU google.colab.ai does not serve Gemini 4 Hydrogen with minimal/off thinking "
                    "(no thinking parameter in generate_text, MODEL_PROXY_API_KEY requires browser UI, and the "
                    "UI proxy refused reasoning_effort in W46.model-sweep-owner-gemini). Keep Low as measured "
                    "($0; no paid AI Studio run)."
                ),
            },
        },
        "dataset": {
            "source": "Library of Congress By the People (2026395156_csv.zip), public_dates.py seed 41",
            "documents": len(docs),
            "projects": len({d["collection"] for d in docs}),
            "precision": {"day": 150, "month": 90, "year": 60},
            "year_in_text": sum(1 for d in docs if d["year_in_text"]),
            "year_not_in_text": sum(1 for d in docs if not d["year_in_text"]),
            "supplied": len(supplied_rows),
            "doc_ids_sha256": id_sha,
            "prompt_ids_sha256": prompt_set_sha,
        },
        "scores": scores,
        "date_uncertain": du_stats,
        "attempts": {
            "attempt_1": sum(1 for a in attempts if a == 1),
            "retried": sum(1 for a in attempts if a > 1),
            "max_attempt": max(attempts),
        },
        "latency_wall_s": stats_block(walls),
        "latency_agy_duration_s": stats_block(durs),
        "tokens_agy": {
            "note": "agy input_tokens includes the CLI's ~13.9k-token system preamble; output_tokens includes thinking_tokens.",
            "input_tokens": stats_block(in_toks),
            "output_tokens": stats_block(out_toks),
            "thinking_tokens": stats_block(think_toks),
            "visible_output_tokens": stats_block(vis_toks),
            "total_tokens": stats_block(tot_toks),
            "thinking_share_of_output": round(think_share, 4),
        },
        "api_cost_estimate": {
            "rates_per_m_usd": {"input": 1.50, "output_incl_thinking": 7.50},
            "estimated_raw_prompt_input_tokens": est_raw_in_toks,
            "estimated_low_300_docs_usd": round(est_api_cost_low_usd, 4),
            "estimated_zero_thinking_300_docs_usd": round(est_api_cost_nothink_usd, 4),
            "estimated_thinking_cost_share": round(est_thinking_cost_share, 4),
        },
        "comparators_from_date_tagging_public": {
            k: pub_data["models"][k]
            for k in (
                "fs-date-2b-nothink",
                "mlx-date-2b-8bit-nothink",
                "fs-date-4b-nothink",
                "fs-base-2b-nothink",
                "fs-base-4b-nothink",
            )
            if k in pub_data.get("models", {})
        },
    }

    OUT_JSON.write_text(json.dumps(summary, indent=1) + "\n", encoding="utf-8")

    # Build markdown report + measurement card
    def row_md(name, m):
        ye = m["year"]["exact"]
        y1 = m["year"]["within1"]
        yin = m["year"]["in text"]
        ynot = m["year"]["not in text"]
        me = m["month"]["exact"]
        de = m["day"]["exact"]
        fd = m["day"]["full_date"]
        return (
            f"| {name} | {pct(*ye)} ({ye[0]}/{ye[1]}) | {pct(*yin)} ({yin[0]}/{yin[1]}) "
            f"| {pct(*ynot)} ({ynot[0]}/{ynot[1]}) | {pct(*me)} ({me[0]}/{me[1]}) "
            f"| {pct(*de)} ({de[0]}/{de[1]}) | {pct(*fd)} ({fd[0]}/{fd[1]}) | {m['parse_failures']} |"
        )

    cmp_models = [
        ("Gemini 4 Hydrogen (Low, `agy`)", scores),
        ("trained 2B (GPU, no-think)", pub_data["models"].get("fs-date-2b-nothink")),
        ("trained 2B (Mac 8-bit, no-think)", pub_data["models"].get("mlx-date-2b-8bit-nothink")),
        ("trained 4B (GPU, no-think)", pub_data["models"].get("fs-date-4b-nothink")),
        ("untrained 2B (no-think)", pub_data["models"].get("fs-base-2b-nothink")),
        ("untrained 4B (no-think)", pub_data["models"].get("fs-base-4b-nothink")),
    ]
    table_lines = [
        "| Model | Public year (300) | Year in text (257) | Year not in text (43) | Public month (240) | Public day (150) | Full public date (150) | Parse fail |",
        "|---|---:|---:|---:|---:|---:|---:|---:|",
    ]
    for name, m in cmp_models:
        if m:
            table_lines.append(row_md(name, m))

    ye = scores["year"]["exact"]
    y1 = scores["year"]["within1"]
    yin = scores["year"]["in text"]
    ynot = scores["year"]["not in text"]
    me = scores["month"]["exact"]
    m_none = scores["month"]["none"]
    m_extra = scores["month"]["given_where_source_has_none"]
    de = scores["day"]["exact"]
    fd = scores["day"]["full_date"]
    d_none = scores["day"]["none"]
    d_extra = scores["day"]["given_where_source_has_none"]

    md = f"""# Gemini 4 Hydrogen (Low) on the 300 dated public documents (W46.date-hydrogen-public)

{summary['date']} · Antigravity Gemini subscription (`agy`, `gemini-4-hydrogen-low`, $0 real money) · aggregates in `date-hydrogen-public.json` and `date-tagging-public.json`

`date-model.md` (`W41.date-model`) noted that no Gemini public baseline had been run on the 300 frozen dated public documents from Library of Congress *By the People* (seed 41). Because **Gemini 4 Hydrogen (Low)** is the app's default cloud reader/metadata model, this run measures it on all 300 frozen public documents using the exact app prompt (`date_tagging.build_prompt`, `ocr_poor=False`) and parser (`date_tagging.app_parse` + `public_dates.reply_day`).

## Availability of `minimal`/`off` thinking on `$0` routes

- **Antigravity subscription (`agy`, 2026-12-17):** The Antigravity CLI (`agy`) exposes four thinking tiers for Gemini 4 Hydrogen (`low`, `medium`, `high`, `xhigh`) and `--effort` accepts only `low|medium|high|xhigh|max`. Both `--effort minimal` and `--model gemini-4-hydrogen-minimal` are rejected by `agy`, and the separate `gemini` CLI does not serve Gemini 4 Hydrogen.
- **Colab CPU `google.colab.ai` (`W46.date-hydrogen-colab-minimal-probe`, 2026-12-17):** Live probe on a fresh Colab CPU runtime via `google-colab-cli` (`colab new` + `colab exec`, Python 3.13.18, torn down cleanly, $0 real money / < 0.01 CU). `google.colab.ai` exports only `generate_text`, `list_models`, and `ModelProxyServiceError`. Its `generate_text(prompt: str, model_name: str = 'google/gemini-3.8-flash', stream: bool = False)` does **not** expose any thinking/reasoning parameter (`reasoning_effort`, `thinking_config`, `thinking_budget`, etc.) and forwards only `model`, `messages`, and `stream` to `_OpenAI(base_url=f'{{_get_model_proxy_host()}}/models/openapi', api_key=model_proxy_token)`. Calling `ai.list_models()` (or `ai.generate_text()`) from headless `colab exec` fails with `google.colab.userdata.TimeoutException: Requesting secret MODEL_PROXY_API_KEY timed out. Secrets can only be fetched when running from the Colab UI.` because `MODEL_PROXY_API_KEY` is not populated outside the Colab browser UI. Even in the Colab browser UI (recorded in `W46.model-sweep-owner-gemini` / `probe.json`, 2026-12-03), Colab's OpenAI-compatible model proxy **refused `reasoning_effort`** (`dropped_params: {{"rotation": ["reasoning_effort"]}}`) and offered only `google/gemini-3.1-pro-preview`, `google/gemini-3.5-flash-lite`, `google/gemini-3.6-flash`, and `google/gemini-3.8-flash` (with `google.colab.ai` still defaulting to `google/gemini-3.8-flash` on 2026-12-17).

Because neither `$0` route serves Gemini 4 Hydrogen with `minimal`/`off` thinking, the `minimal`/`off` arm was **not** run; **Low (`agy`) stands as measured** ($0 real money; no paid AI Studio run). The token breakdown below measures how much thinking `Low` actually spends on these 300 text-only dating prompts and estimates what a paid AI Studio `minimal`/`off` follow-up would cost.

## Results

{chr(10).join(table_lines)}

- **Year within ±1 year:** {pct(*y1)} ({y1[0]}/{y1[1]}).
- **Month omitted when catalogue has one:** {pct(*m_none)} ({m_none[0]}/{m_none[1]}) vs. 3/240 (1.2%) for trained 2B/4B; wrong months are {me[1] - me[0] - m_none[0]}/240 ({pct(me[1] - me[0] - m_none[0], me[1])}) vs. 13/240 (5.4%) for trained 2B/4B, so the lower month recall reflects abstaining (`null`) when the month is absent from the text rather than extra month errors. **Month given where catalogue has none:** {m_extra[0]}/{m_extra[1]} (disclosed, not judged: year-only catalogue titles omit dates printed inside documents).
- **Day omitted when catalogue has one:** {pct(*d_none)} ({d_none[0]}/{d_none[1]}). **Day given where catalogue has none:** {d_extra[0]}/{d_extra[1]} (compare trained 2B 96/150, trained 4B 90/150).
- **Date Uncertain (`date_uncertain: true`):** flagged on {du_stats['supplied_marked_du']}/{du_stats['supplied_total']} cataloguer-supplied dates and {du_stats['nonsupplied_marked_du']}/{du_stats['nonsupplied_total']} non-supplied dates ({du_stats['total_marked_du']}/300 total).
- **Parseability:** {300 - scores['parse_failures']}/300 parsed cleanly ({summary['attempts']['attempt_1']}/300 on attempt 1, {summary['attempts']['retried']} retried).

## Latency, tokens, and thinking share (`Low`)

| Metric | Mean | Median | p95 | Total (300 docs) |
|---|---:|---:|---:|---:|
| Wall time (s/doc) | {summary['latency_wall_s']['mean']:.2f} | {summary['latency_wall_s']['median']:.2f} | {summary['latency_wall_s']['p95']:.2f} | {summary['latency_wall_s']['sum']:.1f} |
| `agy` turn duration (s/doc) | {summary['latency_agy_duration_s']['mean']:.2f} | {summary['latency_agy_duration_s']['median']:.2f} | {summary['latency_agy_duration_s']['p95']:.2f} | {summary['latency_agy_duration_s']['sum']:.1f} |
| Output tokens (incl. thinking) | {summary['tokens_agy']['output_tokens']['mean']:.1f} | {summary['tokens_agy']['output_tokens']['median']:.1f} | {summary['tokens_agy']['output_tokens']['p95']:.1f} | {sum_out:,} |
| Thinking tokens | {summary['tokens_agy']['thinking_tokens']['mean']:.1f} | {summary['tokens_agy']['thinking_tokens']['median']:.1f} | {summary['tokens_agy']['thinking_tokens']['p95']:.1f} | {sum_think:,} |
| Visible JSON output tokens | {summary['tokens_agy']['visible_output_tokens']['mean']:.1f} | {summary['tokens_agy']['visible_output_tokens']['median']:.1f} | {summary['tokens_agy']['visible_output_tokens']['p95']:.1f} | {sum_vis:,} |

- **Thinking share of output tokens (Low):** {100.0 * think_share:.1f}% ({sum_think:,} thinking / {sum_out:,} output+thinking tokens).
- **Estimated direct AI Studio API cost** (Hydrogen list price $1.50/M input, $7.50/M output incl. thinking, using raw prompt ~{est_raw_in_toks:,} input tokens excluding `agy`'s ~13.9k-token CLI preamble): **${est_api_cost_low_usd:.3f}** for 300 docs at `Low` (${est_api_cost_low_usd / 300:.5f}/doc) vs. **${est_api_cost_nothink_usd:.3f}** with zero thinking — thinking represents ~**{100.0 * est_thinking_cost_share:.1f}%** of total direct-API dating cost on these 300 documents.

## Measurement card

- **Truth.** Catalogue title dates from the Library of Congress *By the People* comprehensive package (`2026395156_csv.zip`, fetched read-only via `corpus/fetch.sh`), parsed deterministically by `public_dates.py` (bracketed/`ca.`/`?` dates marked supplied; folder-level items, ranges, and undated titles excluded). Year-only or month-only catalogue titles are not full truth about every date printed inside a document, so months/days given where the catalogue has none are disclosed separately, not judged wrong. No scored model drafted the truth.
- **Selection.** The frozen 300-document test sample from `public_dates.py` (seed 41, round-robin across 9 held-out projects within each precision: 150 day, 90 month, 60 year; 257 year-in-text, 43 not-in-text; doc-ID SHA-256 `{id_sha[:16]}…`, prompt-ID SHA-256 `{prompt_set_sha[:16]}…`). Identical split and counts to `date-model.md` / `date-tagging-public.json`.
- **Comparison.** Exact same frozen app prompts (`date_tagging.build_prompt`, `ocr_poor=False`, three 300-char neighbour snippets) and exact same app parser (`date_tagging.app_parse` + `public_dates.reply_day`) as the five Qwen3.5 rows in `date-tagging-public.json`. The `agy` subscription route prepends the CLI's system preamble and one wrapper line (`Do not call any tools. Reply with ONLY the requested JSON object.`); it does not exercise direct API `maxOutputTokens` or temperature `0`. The `minimal`/`off` thinking arm could not be run on `agy` because `agy` does not expose a thinking level below `Low`.
- **Noise.** Single pass on 300 documents; no repeat pass and no paired intervals against the Qwen3.5 rows (whose raw per-document answers are archived off-cache in Long Term Storage / FarmShare). Small differences of 1–3 documents (0.3–1.0 pp on 300, 0.7–2.0 pp on 150) are within single-run noise.
- **Scope.** Measures text-only dating on one public archival transcription collection (LoC *By the People*, predominantly 19th-century US correspondence/papers with human transcriptions rather than raw OCR). Does not measure owner-corpus dating, image-assisted dating, unified metadata extraction, or `minimal`/`off` thinking (which requires a direct API run if the owner wants to test turning thinking below `Low`).

Reproduce scoring from cached replies: `python3 ArchiveProcessor/scripts/segbench/date_hydrogen_public.py report`.
"""
    OUT_MD.write_text(md, encoding="utf-8")
    print(f"Wrote {OUT_JSON}, {OUT_MD}, and updated {pub_json_path}")
    print(json.dumps({
        "year_exact": ye,
        "year_in_text": yin,
        "year_not_in_text": ynot,
        "month_exact": me,
        "day_exact": de,
        "full_date": fd,
        "parse_failures": scores["parse_failures"],
        "thinking_share_of_output": round(think_share, 4),
        "est_thinking_cost_share": round(est_thinking_cost_share, 4),
        "median_wall_s": summary["latency_wall_s"]["median"],
    }, indent=2))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("collect")
    p.add_argument("--limit", type=int, default=None)
    p.add_argument("--workers", type=int, default=6)
    sub.add_parser("report")
    args = ap.parse_args()
    {"collect": cmd_collect, "report": cmd_report}[args.cmd](args)


if __name__ == "__main__":
    main()
