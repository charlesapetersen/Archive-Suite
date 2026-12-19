#!/usr/bin/env python3
"""Paired Gemini Helium vs Gemini 4 Hydrogen benchmark and thinking-effort ablation.

Runs strictly over the $0 Antigravity subscription CLI (`ops/autonomous/bin/agy`).
Reuses cached `gemini-4-hydrogen-low` replies from both:
  - ~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-cache/<S>/*.jsonl
  - ~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-<S>/responses.jsonl
and cached `gemini-helium-low` pilot replies from:
  - ~/Library/Caches/ArchiveSuiteRehearsal/gemini-helium-pilot/ext/gemini-helium-low/<S>/*.json

For legacy strata whose `responses.jsonl` used a stratum-specific PROMPT from
`collect_<stratum>.py`, that exact prompt is loaded and SHA-256 verified against
the cached Hydrogen fingerprint so every Helium/Hydrogen and Low/Medium/High
comparison is strictly prompt-matched.
"""
from __future__ import annotations

import argparse
import ast
import collections
from concurrent.futures import ThreadPoolExecutor
import datetime
import hashlib
import json
import os
from pathlib import Path
import random
import re
import statistics
import subprocess
import sys
import tempfile
import threading
import time
from typing import Callable

HERE = Path(__file__).resolve().parent
SEGBENCH = HERE.parent
REPO = HERE.parents[3]
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
if str(SEGBENCH) not in sys.path:
    sys.path.insert(0, str(SEGBENCH))

import common as C                # noqa: E402
import ext_cloud_hydrogen as H    # noqa: E402
import ocr_panel_score as scorer  # noqa: E402

REHEARSAL = Path.home() / "Library/Caches/ArchiveSuiteRehearsal"
NEW_H_CACHE = REHEARSAL / "W52.bench-expand-cloud-hydrogen-cache"
PILOT_HELIUM_EXT = REHEARSAL / "gemini-helium-pilot/ext/gemini-helium-low"
DEFAULT_OUT_CACHE = REHEARSAL / "W52.bench-helium-vs-hydrogen-effort"
DEFAULT_CLI = REPO / "ops/autonomous/bin/agy"

# Hard floors kept well above ext_cloud_hydrogen's minimums to leave headroom for other sessions.
WEEKLY_FLOOR = 0.20
SESSION_FLOOR = 0.20

ILLEGIBLE_RE = re.compile(r"\[illegible\]|\[\?\]|\u2026{2,}", re.I)
ILLEGIBLE_EXACT_RE = re.compile(r"\[illegible\]", re.I)

# Default Part 1 map (reuses 60 pilot pages + 200 new across 20 diverse strata = 260 paired pages / 24 strata)
PART1_PILOT_STRATA = ["L23", "L38", "N55", "N56"]
PART1_NEW_STRATA = [
    "E17", "L39", "E19", "N7", "N8", "N10", "N24", "N54", "N42", "N57",
    "E18", "L35", "N50", "N60",
    "E22", "L34", "N41", "N51", "N58", "N61",
]
PART1_ALL_STRATA = PART1_PILOT_STRATA + PART1_NEW_STRATA

# Default Part 2 hard-script effort ablation (6 difficult strata: N55 n=10 + 5 others n=5 = 35 paired pages × 6 arms)
PART2_HARD_STRATA = ["N55", "N57", "N42", "N54", "E19", "L34"]
PART2_MODELS = [
    "gemini-4-hydrogen-low",
    "gemini-4-hydrogen-medium",
    "gemini-4-hydrogen-high",
    "gemini-helium-low",
    "gemini-helium-medium",
    "gemini-helium-high",
]

# Stratum taxonomy for Part 1 grouped analyses (script family, genre, historical period)
STRATUM_TAXONOMY: dict[str, tuple[str, str, str]] = {
    "E17": ("Latin", "Print", "19th c."),
    "L35": ("Latin", "Multi-col Print/News", "20th c."),
    "E22": ("Latin", "Multi-col Print/News", "19th c."),
    "L38": ("Latin", "Typescript", "20th c."),
    "L39": ("Latin", "Typescript", "20th c."),
    "L23": ("Latin", "Handwriting (Latin)", "19th c."),
    "N56": ("Latin", "Handwriting (Latin)", "19th–20th c."),
    "E19": ("Latin", "Handwriting (Latin)", "20th c."),
    "N58": ("Latin", "Handwriting (Latin)", "Ancient/Medieval"),
    "L34": ("Latin", "Tabular Handwriting", "19th c."),
    "N60": ("Cyrillic", "Mixed Archival", "20th c."),
    "N7":  ("East/SE Asian", "Print", "20th c."),
    "E18": ("East/SE Asian", "Multi-col Print/News", "20th c."),
    "N24": ("East/SE Asian", "Print", "20th c."),
    "N8":  ("Arabic/Perso-Urdu/Jawi", "Print/Litho/MS", "19th c."),
    "N10": ("Arabic/Perso-Urdu/Jawi", "Print/Litho/MS", "19th c."),
    "N54": ("Arabic/Perso-Urdu/Jawi", "Non-Latin MS/Calligraphy", "19th c."),
    "N55": ("Hebrew script", "Non-Latin MS/Calligraphy", "Early Modern"),
    "N51": ("Hebrew script", "Non-Latin MS/Calligraphy", "Ancient/Medieval"),
    "N50": ("Ancient/Early Non-Latin", "Non-Latin MS/Calligraphy", "Ancient/Medieval"),
    "N57": ("Ancient/Early Non-Latin", "Ancient Papyrus", "Ancient/Medieval"),
    "N41": ("African/Caucasian Non-Latin", "Non-Latin MS/Calligraphy", "20th c."),
    "N61": ("African/Caucasian Non-Latin", "Non-Latin MS/Calligraphy", "Early Modern/Med"),
    "N42": ("Indigenous Syllabary", "Non-Latin MS/Calligraphy", "20th c."),
}


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def _extract_prompt_constant_from_script(py_path: Path) -> str | None:
    """Safely extract a top-level string constant named PROMPT via AST (no code execution)."""
    try:
        tree = ast.parse(py_path.read_text(encoding="utf-8"))
    except (OSError, SyntaxError):
        return None
    for node in tree.body:
        if isinstance(node, ast.Assign):
            for tgt in node.targets:
                if isinstance(tgt, ast.Name) and tgt.id == "PROMPT":
                    try:
                        val = ast.literal_eval(node.value)
                    except (ValueError, TypeError):
                        return None
                    if isinstance(val, str) and val.strip():
                        return val
    return None


def load_hydrogen_low_cache(stratum: str) -> tuple[dict[str, dict], str | None]:
    """Return (slug -> receipt, cached_prompt_sha256) from new or legacy Hydrogen Low caches."""
    out: dict[str, dict] = {}
    prompt_sha: str | None = None

    new_dir = NEW_H_CACHE / stratum
    if new_dir.is_dir():
        for p in sorted(new_dir.glob("*.jsonl")):
            try:
                rec = json.loads(p.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                continue
            fp = rec.get("fingerprint") or {}
            if fp.get("model") != "gemini-4-hydrogen-low":
                continue
            slug = p.stem
            out[slug] = rec
            if prompt_sha is None and fp.get("prompt_sha256"):
                prompt_sha = fp["prompt_sha256"]
        if out:
            return out, prompt_sha

    old_path = REHEARSAL / f"W52.bench-expand-cloud-hydrogen-20261217-{stratum}" / "responses.jsonl"
    if old_path.exists():
        for line in old_path.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            try:
                rec = json.loads(line)
            except json.JSONDecodeError:
                continue
            fp = rec.get("fingerprint") or {}
            if fp.get("model") != "gemini-4-hydrogen-low":
                continue
            # Recover slug from filename convention using page_id suffix match later if needed.
            pid = fp.get("page_id")
            if pid:
                out[pid] = rec
            if prompt_sha is None and fp.get("prompt_sha256"):
                prompt_sha = fp["prompt_sha256"]
    return out, prompt_sha


def resolve_stratum_prompt(stratum: str) -> tuple[str, str, str]:
    """Return (prompt_text, prompt_name, prompt_sha256) matched to cached Hydrogen Low."""
    _h_map, cached_sha = load_hydrogen_low_cache(stratum)
    prompt, pname, _setting = H.prompt_for_stratum(stratum)
    psha = sha256_text(prompt)
    if cached_sha is None or psha == cached_sha:
        return prompt, pname, psha

    # Fallback: check legacy collect_*.py for the exact cached prompt SHA-256.
    old_dir = REHEARSAL / f"W52.bench-expand-cloud-hydrogen-20261217-{stratum}"
    if old_dir.is_dir():
        for py in sorted(old_dir.glob("collect*.py")):
            cand = _extract_prompt_constant_from_script(py)
            if cand and sha256_text(cand) == cached_sha:
                return cand, f"{py.parent.name}/{py.name}:PROMPT", cached_sha
    raise RuntimeError(
        f"{stratum}: cannot match cached Hydrogen prompt_sha256={cached_sha} "
        f"(current {pname} has {psha})."
    )


def select_jobs_for_stratum(
    stratum: str,
    manifest: list[dict],
    limit: int | None,
    *,
    prefer_pilot: bool = True,
    stride: int = 1,
) -> list[tuple[dict, Path, Path]]:
    """Select deterministic verified jobs for a stratum.

    If `prefer_pilot` is True and cached pilot pages exist for this stratum,
    select those exact pilot pages first (sorted by slug), then fill if limit > pilot count.
    Otherwise select evenly spaced deterministic indices across the sorted stratum.
    If `stride > 1`, return `selected[::stride]` (always a strict subset of `selected`).
    """
    jobs = sorted(H.load_verified_jobs(stratum, manifest), key=lambda t: H.page_slug(t[0]))
    if limit is None or limit >= len(jobs):
        return jobs[::stride] if stride > 1 else jobs

    pilot_dir = PILOT_HELIUM_EXT / stratum
    if prefer_pilot and pilot_dir.is_dir():
        pilot_slugs = {p.stem for p in pilot_dir.glob("*.json")}
        pilot_jobs = [j for j in jobs if H.page_slug(j[0]) in pilot_slugs]
        if pilot_jobs:
            if limit <= len(pilot_jobs):
                out = pilot_jobs[:limit]
            else:
                rest = [j for j in jobs if H.page_slug(j[0]) not in pilot_slugs]
                out = pilot_jobs + rest[: limit - len(pilot_jobs)]
            return out[::stride] if stride > 1 else out

    # Deterministic evenly spaced slice across the stratum.
    if limit == 1:
        return [jobs[0]]
    idxs = [round(i * (len(jobs) - 1) / (limit - 1)) for i in range(limit)]
    # Ensure uniqueness
    seen: set[int] = set()
    picked: list[tuple[dict, Path, Path]] = []
    for idx in idxs:
        if idx not in seen:
            seen.add(idx)
            picked.append(jobs[idx])
    for idx in range(len(jobs)):
        if len(picked) >= limit:
            break
        if idx not in seen:
            seen.add(idx)
            picked.append(jobs[idx])
    out = sorted(picked, key=lambda t: H.page_slug(t[0]))
    return out[::stride] if stride > 1 else out


def build_fp(row: dict, model: str, prompt_sha256: str) -> dict:
    return {
        "stratum": row["stratum"],
        "page_id": row["page_id"],
        "image_sha256": row["image_sha256"],
        "truth_sha256": row["truth_sha256"],
        "model": model,
        "route": H.ROUTE,
        "prompt_sha256": prompt_sha256,
        "attachment_instruction": H.WRAPPER,
    }


def model_receipt_path(cache_root: Path, model: str, row: dict) -> Path:
    return cache_root / model / row["stratum"] / f"{H.page_slug(row)}.jsonl"


def load_any_cached_receipt(
    cache_root: Path,
    model: str,
    row: dict,
    prompt_sha256: str,
    h_low_map: dict[str, dict] | None = None,
) -> dict | None:
    slug = H.page_slug(row)

    # 1. Own run cache
    own = model_receipt_path(cache_root, model, row)
    if own.exists():
        rec = json.loads(own.read_text(encoding="utf-8"))
        if rec.get("fingerprint") == build_fp(row, model, prompt_sha256):
            return rec

    # 2. Existing Hydrogen Low cache
    if model == "gemini-4-hydrogen-low" and h_low_map is not None:
        rec = h_low_map.get(slug) or h_low_map.get(row["page_id"])
        if rec is not None:
            fp = rec.get("fingerprint") or {}
            if (
                fp.get("image_sha256") == row["image_sha256"]
                and fp.get("truth_sha256") == row["truth_sha256"]
                and fp.get("prompt_sha256") == prompt_sha256
                and fp.get("model") == model
            ):
                return rec

    # 3. Existing Helium Low pilot cache
    if model == "gemini-helium-low":
        pilot_p = PILOT_HELIUM_EXT / row["stratum"] / f"{slug}.json"
        if pilot_p.exists():
            pdoc = json.loads(pilot_p.read_text(encoding="utf-8"))
            if pdoc.get("model") == model and pdoc.get("raw") is not None:
                raw = pdoc["raw"]
                cleaned = H.extract_text(raw)
                return {
                    "fingerprint": build_fp(row, model, prompt_sha256),
                    "raw": raw,
                    "usage": pdoc.get("usage") or {},
                    "wall_s": pdoc.get("wall_s"),
                    "provider_s": pdoc.get("wall_s"),
                    "model_reported": model,
                    "image_reads": 1,
                    "status": "copyright_refusal" if H.REFUSAL_RE.search(cleaned) else ("ok" if cleaned else "empty"),
                    "attempts": 1,
                    "source_cache": "gemini-helium-pilot",
                }
    return None


def check_live_quota(
    cli: Path,
    env: dict[str, str],
    quota_log: Path,
    *,
    dispatch: bool = True,
    label: str = "",
) -> dict:
    result = subprocess.run(
        [str(cli), "usage", "--json"],
        env=env,
        capture_output=True,
        text=True,
        timeout=45,
        check=True,
    )
    document = json.loads(result.stdout)
    windows: dict[str, dict] = {}
    for group in document["command"]["data"]["groups"]:
        if group["name"] == "Gemini Models":
            windows = {
                b["window"]: {"remaining": b["remaining_fraction"], "reset": b["reset_time"]}
                for b in group["buckets"]
            }
            break
    if not {"weekly", "5h"} <= windows.keys():
        raise H.HardQuotaError("Live Gemini quota windows could not be verified.")
    quota_log.parent.mkdir(parents=True, exist_ok=True)
    entry = {"at": datetime.datetime.now(datetime.timezone.utc).isoformat(), **windows}
    if label:
        entry["label"] = label
    with quota_log.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(entry) + "\n")
    weekly, session = windows["weekly"], windows["5h"]
    prefix = f"[{label}] " if label else ""
    print(
        f"{prefix}Quota remaining: weekly {weekly['remaining']:.3%}, five-hour {session['remaining']:.3%}.",
        flush=True,
    )
    w_floor = WEEKLY_FLOOR if dispatch else 0.12
    s_floor = SESSION_FLOOR if dispatch else 0.14
    if not (w_floor < weekly["remaining"] <= 1.0 and s_floor < session["remaining"] <= 1.0):
        raise H.HardQuotaError(
            f"Safety quota floor reached (floor w={w_floor:.0%}/5h={s_floor:.0%}). "
            f"Resets: weekly {weekly['reset']}, 5h {session['reset']}."
        )
    return windows


def decode_stdout(
    stdout: str,
    model: str,
    row: dict,
    attachment: Path,
    prompt_sha256: str,
    wall_s: float,
    attempt: int,
) -> dict:
    events = [json.loads(line) for line in stdout.splitlines() if line.startswith("{")]
    init = next(event["init"] for event in events if "init" in event)
    result = next(event["result"] for event in reversed(events) if "result" in event)
    if result.get("status") != "SUCCESS":
        raise ValueError(f"CLI did not report SUCCESS: {result.get('status')}")
    if init.get("model") != model:
        raise RuntimeError(f"CLI initialized different model: {init.get('model')} != {model}")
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
    raw = result.get("response") or ""
    cleaned = H.extract_text(raw)
    status = "copyright_refusal" if H.REFUSAL_RE.search(cleaned) else ("ok" if cleaned else "empty")
    return {
        "fingerprint": build_fp(row, model, prompt_sha256),
        "raw": raw,
        "usage": result.get("usage") or {},
        "wall_s": wall_s or result.get("duration_seconds"),
        "provider_s": result.get("duration_seconds"),
        "model_reported": init["model"],
        "image_reads": len(done),
        "status": status,
        "attempts": attempt,
    }


def make_runner(
    cli: Path,
    model: str,
    tmp_root: Path,
    env: dict[str, str],
    print_timeout_s: int = 240,
) -> Callable[[dict, Path, str, str, int], dict]:
    tmp_root.mkdir(parents=True, exist_ok=True)
    sub_timeout = print_timeout_s + 45

    def _run(row: dict, image: Path, prompt: str, prompt_sha256: str, attempt: int) -> dict:
        started = time.monotonic()
        image_bytes = image.read_bytes()
        if H.sha256_bytes(image_bytes) != row["image_sha256"]:
            raise RuntimeError(f"Scan digest changed for {H.page_slug(row)}.")
        with tempfile.TemporaryDirectory(prefix=f"{model}-", dir=tmp_root) as scratch:
            page = Path(scratch, "page" + image.suffix)
            page.write_bytes(image_bytes)
            instruction = H.WRAPPER.format(page=page) + prompt
            cmd = [
                str(cli),
                "--model",
                model,
                "--sandbox",
                "--mode",
                "auto",
                "--disable-slash-commands",
                "--add-dir",
                scratch,
                "--output-format",
                "stream-json",
                "--print-timeout",
                f"{print_timeout_s}s",
                f"-p={instruction}",
            ]
            try:
                proc = subprocess.run(
                    cmd,
                    cwd=scratch,
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=sub_timeout,
                )
                stdout, stderr, rc = proc.stdout, proc.stderr, proc.returncode
            except subprocess.TimeoutExpired:
                stdout, stderr, rc = "", "local subprocess timeout", -1
        wall = round(time.monotonic() - started, 3)
        if rc == 0:
            try:
                return decode_stdout(stdout, model, row, page, prompt_sha256, wall, attempt)
            except H.ImageReadError:
                raise
            except (ValueError, KeyError, StopIteration) as exc:
                evidence = stdout + "\n" + stderr
                if H.HARD_QUOTA_RE.search(evidence):
                    raise H.HardQuotaError(f"{model} {row['stratum']} {H.page_slug(row)}: quota reached.") from exc
                if H.RATE_LIMIT_RE.search(evidence) or H.TRANSIENT_RE.search(evidence):
                    raise H.RateLimitError(f"{model} {row['stratum']} {H.page_slug(row)}: transient error.") from exc
                raise RuntimeError(f"{model} {row['stratum']} {H.page_slug(row)}: invalid stream-json.") from exc
        evidence = stdout + "\n" + stderr
        if H.HARD_QUOTA_RE.search(evidence):
            raise H.HardQuotaError(f"{model} {row['stratum']} {H.page_slug(row)}: quota/guard refusal.")
        if H.RATE_LIMIT_RE.search(evidence) or H.TRANSIENT_RE.search(evidence):
            raise H.RateLimitError(f"{model} {row['stratum']} {H.page_slug(row)}: transient/429 (exit {rc}).")
        raise RuntimeError(f"{model} {row['stratum']} {H.page_slug(row)}: CLI exit {rc}: {stderr[-300:]}")

    return _run


def collect_pair(
    model: str,
    stratum: str,
    jobs: list[tuple[dict, Path, Path]],
    prompt: str,
    prompt_sha256: str,
    cache_root: Path,
    *,
    runner: Callable[[dict, Path, str, str, int], dict],
    workers: int = 5,
    h_low_map: dict[str, dict] | None = None,
) -> dict:
    halted = threading.Event()
    backoff_lock = threading.Lock()
    backoff_until = 0.0
    stats_lock = threading.Lock()
    stats = {"cached": 0, "new": 0, "errors": 0, "retries": 0}

    def wait_backoff() -> None:
        while True:
            if halted.is_set():
                raise H.HardQuotaError("Collection halted due to quota/guard error.")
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

    def process_one(job: tuple[dict, Path, Path]) -> dict | None:
        row, image, _truth = job
        cached = load_any_cached_receipt(cache_root, model, row, prompt_sha256, h_low_map)
        if cached is not None:
            with stats_lock:
                stats["cached"] += 1
            return cached

        for attempt in range(1, 4):
            if halted.is_set():
                raise H.HardQuotaError("Collection halted.")
            if H.drain_requested():
                raise SystemExit(75)
            wait_backoff()
            try:
                rec = runner(row, image, prompt, prompt_sha256, attempt)
                H.save_json_atomic(model_receipt_path(cache_root, model, row), rec)
                u = rec.get("usage") or {}
                with stats_lock:
                    stats["new"] += 1
                print(
                    f"[{model}] {stratum} {H.page_slug(row)}: {rec.get('status')} "
                    f"{rec.get('wall_s', 0):.1f}s out={u.get('output_tokens', 0)} "
                    f"think={u.get('thinking_tokens', 0)} (a{attempt})",
                    flush=True,
                )
                return rec
            except H.HardQuotaError:
                halted.set()
                raise
            except H.ImageReadError as exc:
                with stats_lock:
                    stats["retries"] += 1
                if attempt >= 2:
                    print(f"[{model}] {stratum} {H.page_slug(row)}: SKIP image_read error: {exc}", flush=True)
                    with stats_lock:
                        stats["errors"] += 1
                    return None
            except H.RateLimitError as exc:
                with stats_lock:
                    stats["retries"] += 1
                if attempt >= 3:
                    print(f"[{model}] {stratum} {H.page_slug(row)}: ERROR after retries: {exc}", flush=True)
                    with stats_lock:
                        stats["errors"] += 1
                    return None
                delay = min(120.0, 15.0 * (2 ** (attempt - 1)))
                print(f"[{model}] {stratum} {H.page_slug(row)}: backoff {delay:.0f}s ({exc})", flush=True)
                bump_backoff(delay)
                time.sleep(delay)
            except Exception as exc:
                with stats_lock:
                    stats["errors"] += 1
                print(f"[{model}] {stratum} {H.page_slug(row)}: ERROR: {exc}", flush=True)
                return None
        return None

    # Heartbeat thread so long high-effort calls emit periodic progress without appearing stalled.
    hb_stop = threading.Event()
    t_start = time.monotonic()

    def _heartbeat() -> None:
        while not hb_stop.wait(45.0):
            with stats_lock:
                c, n, e = stats["cached"], stats["new"], stats["errors"]
            elapsed = time.monotonic() - t_start
            print(
                f"[heartbeat] {model} {stratum}: elapsed={elapsed:.0f}s "
                f"done={c + n}/{len(jobs)} (cached={c}, new={n}, err={e})",
                flush=True,
            )

    hb_thread = threading.Thread(target=_heartbeat, daemon=True)
    hb_thread.start()
    try:
        # Pilot check on first uncached job only when no cached receipts exist yet for this slice
        uncached_jobs = [
            j for j in jobs
            if load_any_cached_receipt(cache_root, model, j[0], prompt_sha256, h_low_map) is None
        ]
        cached_jobs = [j for j in jobs if j not in uncached_jobs]
        for cj in cached_jobs:
            process_one(cj)
        if not cached_jobs and uncached_jobs:
            process_one(uncached_jobs[0])
            rest = uncached_jobs[1:]
        else:
            rest = uncached_jobs

        if rest:
            with ThreadPoolExecutor(max_workers=max(1, min(workers, len(rest)))) as pool:
                list(pool.map(process_one, rest))
    finally:
        hb_stop.set()
        hb_thread.join(timeout=2.0)

    return stats


def score_page(text: str, truth: str) -> dict:
    """Compute exact extension-v1 ocr_panel_score metrics plus [illegible] counts and no-illegible NES."""
    scored_text = text or ""
    shared = scorer.score(truth, scored_text, "extension-v1")
    a = scorer.GRAPHEME.findall(scorer.normal(truth, scorer.LONG_S_AND_LIGATURES))
    b = scorer.GRAPHEME.findall(scorer.normal(scored_text, scorer.LONG_S_AND_LIGATURES))
    cer = scorer.Levenshtein.distance(a, b) / len(a) if a else (0.0 if not b else 1.0)
    illeg = len(ILLEGIBLE_EXACT_RE.findall(scored_text))
    stripped = re.sub(r"\s+", " ", ILLEGIBLE_EXACT_RE.sub("", scored_text)).strip()
    no_illeg_nes = scorer.score(truth, stripped, "extension-v1")["nes"] if illeg > 0 else shared["nes"]
    return {
        "nes": shared["nes"],
        "nes_no_illegible": no_illeg_nes,
        "word_f1": shared["word_f1"],
        "cer": cer,
        "chrf": shared.get("chrf"),
        "pred_chars": len(scored_text.strip()),
        "truth_chars": len((truth or "").strip()),
        "illegible_count": illeg,
    }


def paired_perm_test(deltas: list[float], n_perm: int = 10000, seed: int = 20261218) -> dict:
    """Two-sided paired sign-flip permutation p-value + bootstrap 95% CI on mean delta."""
    n = len(deltas)
    if n == 0:
        return {"n": 0, "delta": None, "p": None, "lo": None, "hi": None}
    obs = sum(deltas) / n
    rng = random.Random(seed)
    ge = 0
    for _ in range(n_perm):
        s = sum(d if rng.random() < 0.5 else -d for d in deltas) / n
        if abs(s) >= abs(obs) - 1e-12:
            ge += 1
    p = (ge + 1) / (n_perm + 1)
    # Bootstrap 95% CI
    boots = sorted(
        sum(rng.choice(deltas) for _ in range(n)) / n
        for _ in range(2000)
    )
    lo = boots[int(0.025 * len(boots))]
    hi = boots[int(0.975 * len(boots))]
    return {
        "n": n,
        "delta": round(obs, 5),
        "p": round(p, 5),
        "lo": round(lo, 5),
        "hi": round(hi, 5),
    }


def summarize_records(records: list[dict]) -> dict:
    n = len(records)
    if n == 0:
        return {"n": 0}
    nes_vals = [r["nes"] for r in records]
    nes_no_illeg_vals = [r.get("nes_no_illegible", r["nes"]) for r in records]
    ans = [r for r in records if r["status"] == "ok" and r["pred_chars"] > 0]
    wf1_vals = [r["word_f1"] for r in records]
    cer_vals = [r["cer"] for r in records]
    walls = [r["wall_s"] for r in records if isinstance(r.get("wall_s"), (int, float))]
    # Note: agy stream-json usage.output_tokens ALREADY includes thinking_tokens
    # (verified: total_tokens == input_tokens + output_tokens and output_tokens >= thinking_tokens).
    out_t = [r["output_tokens"] for r in records if r.get("output_tokens") is not None]
    thk_t = [r["thinking_tokens"] for r in records if r.get("thinking_tokens") is not None]
    inp_t = [r["input_tokens"] for r in records if r.get("input_tokens") is not None]
    vis_t = [
        max(0, (r["output_tokens"] or 0) - (r["thinking_tokens"] or 0))
        for r in records
        if r.get("output_tokens") is not None
    ]
    illeg_total = sum(r["illegible_count"] for r in records)
    illeg_pages = sum(1 for r in records if r["illegible_count"] > 0)
    pred_chars_total = sum(r["pred_chars"] for r in records)
    return {
        "n": n,
        "with_text": len(ans),
        "empty": sum(1 for r in records if r["status"] == "empty" or r["pred_chars"] == 0),
        "refusals": sum(1 for r in records if r["status"] == "copyright_refusal"),
        "nes": round(statistics.mean(nes_vals), 5),
        "nes_pct": round(100.0 * statistics.mean(nes_vals), 2),
        "nes_no_illegible_pct": round(100.0 * statistics.mean(nes_no_illeg_vals), 2),
        "nes_answered_pct": round(100.0 * statistics.mean([r["nes"] for r in ans]), 2) if ans else 0.0,
        "median_nes_pct": round(100.0 * statistics.median(nes_vals), 2),
        "word_f1_pct": round(100.0 * statistics.mean(wf1_vals), 2),
        "cer_pct": round(100.0 * statistics.mean(cer_vals), 2),
        "illegible_markers": illeg_total,
        "illegible_pages": illeg_pages,
        "illegible_per_1k_chars": round(1000.0 * illeg_total / max(1, pred_chars_total), 2),
        "median_wall_s": round(statistics.median(walls), 2) if walls else None,
        "mean_wall_s": round(statistics.mean(walls), 2) if walls else None,
        "mean_input_tokens": round(statistics.mean(inp_t), 1) if inp_t else None,
        "mean_output_tokens_total": round(statistics.mean(out_t), 1) if out_t else None,
        "mean_visible_output_tokens": round(statistics.mean(vis_t), 1) if vis_t else None,
        "mean_thinking_tokens": round(statistics.mean(thk_t), 1) if thk_t else None,
    }


def cmd_collect(args: argparse.Namespace) -> int:
    results_dir = REPO / "ArchiveProcessor/segbench-results/bench-corpus"
    manifest = H.load_extension_manifest(results_dir)
    cache_root = Path(args.cache_dir)
    cache_root.mkdir(parents=True, exist_ok=True)
    quota_log = cache_root / "quota.jsonl"
    cli = Path(args.cli)
    models = [m.strip() for m in args.models.split(",") if m.strip()]
    strata = [s.strip() for s in args.strata.split(",") if s.strip()]

    with tempfile.TemporaryDirectory(prefix="hvsh-agy-") as tmp_str:
        tmp_root = Path(tmp_str)
        env = H.build_agy_env(tmp_root)

        if not args.dry_run:
            check_live_quota(cli, env, quota_log, dispatch=True)

        total_cached = 0
        total_new = 0
        total_errors = 0
        for model in models:
            runner = make_runner(cli, model, tmp_root, env, print_timeout_s=args.print_timeout)
            for stratum in strata:
                prompt, pname, psha = resolve_stratum_prompt(stratum)
                jobs = select_jobs_for_stratum(stratum, manifest, args.limit, prefer_pilot=not args.no_prefer_pilot, stride=args.stride)
                h_map, _ = load_hydrogen_low_cache(stratum)
                uncached = sum(
                    1
                    for row, _, _ in jobs
                    if load_any_cached_receipt(cache_root, model, row, psha, h_map) is None
                )
                print(
                    f"--- [{model}] {stratum}: {len(jobs)} pages ({len(jobs) - uncached} cached, "
                    f"{uncached} to run), prompt={pname} ({psha[:10]}) ---",
                    flush=True,
                )
                if args.dry_run:
                    total_cached += len(jobs) - uncached
                    total_new += uncached
                    continue
                if uncached == 0:
                    total_cached += len(jobs)
                    continue
                check_live_quota(cli, env, quota_log, dispatch=True, label=f"before:{model}:{stratum}:{uncached}p")
                st = collect_pair(
                    model,
                    stratum,
                    jobs,
                    prompt,
                    psha,
                    cache_root,
                    runner=runner,
                    workers=args.workers,
                    h_low_map=h_map,
                )
                check_live_quota(cli, env, quota_log, dispatch=False, label=f"after:{model}:{stratum}:new={st['new']}:err={st['errors']}")
                total_cached += st["cached"]
                total_new += st["new"]
                total_errors += st["errors"]

        if not args.dry_run:
            check_live_quota(cli, env, quota_log, dispatch=False)

    print(
        f"DONE collect: cached={total_cached}, new={total_new}, errors={total_errors}, "
        f"dry_run={args.dry_run}",
        flush=True,
    )
    return 0


def cmd_score(args: argparse.Namespace) -> int:
    results_dir = REPO / "ArchiveProcessor/segbench-results/bench-corpus"
    manifest = H.load_extension_manifest(results_dir)
    cache_root = Path(args.cache_dir)
    strata = [s.strip() for s in args.strata.split(",") if s.strip()]
    models = [m.strip() for m in args.models.split(",") if m.strip()]

    # Collect per-(model, stratum, slug) scored records.
    all_rows: dict[tuple[str, str], list[dict]] = collections.defaultdict(list)
    by_slug: dict[tuple[str, str, str], dict] = {}
    stratum_meta: dict[str, dict] = {}

    for stratum in strata:
        prompt, pname, psha = resolve_stratum_prompt(stratum)
        jobs = select_jobs_for_stratum(stratum, manifest, args.limit, prefer_pilot=not args.no_prefer_pilot, stride=args.stride)
        h_map, _ = load_hydrogen_low_cache(stratum)
        r0 = jobs[0][0]
        stratum_meta[stratum] = {
            "language": r0.get("language"),
            "script": r0.get("script"),
            "era": r0.get("era"),
            "kind": r0.get("kind"),
            "source": r0.get("source"),
            "prompt_name": pname,
            "prompt_sha256": psha[:12],
            "pages_selected": len(jobs),
        }
        for model in models:
            for row, _img, truth_path in jobs:
                rec = load_any_cached_receipt(cache_root, model, row, psha, h_map)
                if rec is None:
                    continue
                truth = truth_path.read_text(encoding="utf-8")
                pred_text = H.extract_text(rec.get("raw") or "")
                sc = score_page(pred_text, truth)
                u = rec.get("usage") or {}
                item = {
                    "stratum": stratum,
                    "slug": H.page_slug(row),
                    "model": model,
                    "status": rec.get("status", "ok"),
                    "wall_s": rec.get("wall_s"),
                    "input_tokens": u.get("input_tokens"),
                    "output_tokens": u.get("output_tokens"),
                    "thinking_tokens": u.get("thinking_tokens"),
                    "cache_read_tokens": u.get("cache_read_tokens"),
                    "total_tokens": u.get("total_tokens"),
                    "source_cache": rec.get("source_cache", cache_root.name),
                    **sc,
                }
                all_rows[(model, stratum)].append(item)
                by_slug[(model, stratum, item["slug"])] = item

    summary: dict = {
        "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "models": models,
        "strata": strata,
        "stratum_meta": stratum_meta,
        "per_stratum": {},
        "paired_comparisons": {},
    }

    for s in strata:
        summary["per_stratum"][s] = {
            m: summarize_records(all_rows.get((m, s), []))
            for m in models
            if all_rows.get((m, s))
        }

    def pair_compare(m_a: str, m_b: str, target_strata: list[str], label: str) -> dict:
        deltas: list[float] = []
        no_illeg_deltas: list[float] = []
        wf1_deltas: list[float] = []
        cer_deltas: list[float] = []
        illeg_deltas: list[float] = []
        ot_deltas: list[float] = []
        thk_deltas: list[float] = []
        wall_deltas: list[float] = []
        by_s: dict[str, dict] = {}
        for s in target_strata:
            sd: list[float] = []
            sni: list[float] = []
            swf: list[float] = []
            scer: list[float] = []
            sil: list[float] = []
            sot: list[float] = []
            sthk: list[float] = []
            swall: list[float] = []
            for (mm, ss, slug), a in by_slug.items():
                if mm != m_a or ss != s:
                    continue
                b = by_slug.get((m_b, s, slug))
                if b is None:
                    continue
                d = 100.0 * (a["nes"] - b["nes"])
                sd.append(d)
                sni.append(100.0 * (a.get("nes_no_illegible", a["nes"]) - b.get("nes_no_illegible", b["nes"])))
                swf.append(100.0 * (a["word_f1"] - b["word_f1"]))
                scer.append(100.0 * (a["cer"] - b["cer"]))
                sil.append(a["illegible_count"] - b["illegible_count"])
                # output_tokens already includes thinking_tokens in agy usage
                aot = a.get("output_tokens") or 0
                bot = b.get("output_tokens") or 0
                sot.append(aot - bot)
                sthk.append((a.get("thinking_tokens") or 0) - (b.get("thinking_tokens") or 0))
                if isinstance(a.get("wall_s"), (int, float)) and isinstance(b.get("wall_s"), (int, float)):
                    swall.append(a["wall_s"] - b["wall_s"])
            if sd:
                t = paired_perm_test(sd)
                t["delta_nes_no_illegible_pts"] = round(statistics.mean(sni), 2)
                t["delta_wf1_pts"] = round(statistics.mean(swf), 2)
                t["delta_cer_pts"] = round(statistics.mean(scer), 2)
                t["delta_illegible_per_page"] = round(statistics.mean(sil), 2)
                t["delta_output_tokens_total"] = round(statistics.mean(sot), 1)
                t["delta_thinking_tokens"] = round(statistics.mean(sthk), 1)
                t["delta_wall_s"] = round(statistics.mean(swall), 2) if swall else None
                if t["delta_output_tokens_total"] > 0:
                    t["nes_pts_per_1k_extra_tokens"] = round(
                        t["delta"] / (t["delta_output_tokens_total"] / 1000.0), 3
                    )
                by_s[s] = t
                deltas.extend(sd)
                no_illeg_deltas.extend(sni)
                wf1_deltas.extend(swf)
                cer_deltas.extend(scer)
                illeg_deltas.extend(sil)
                ot_deltas.extend(sot)
                thk_deltas.extend(sthk)
                wall_deltas.extend(swall)
        agg = paired_perm_test(deltas)
        agg["label"] = label
        agg["model_a"] = m_a
        agg["model_b"] = m_b
        if deltas:
            agg["delta_nes_no_illegible_pts"] = round(statistics.mean(no_illeg_deltas), 2)
            agg["delta_wf1_pts"] = round(statistics.mean(wf1_deltas), 2)
            agg["delta_cer_pts"] = round(statistics.mean(cer_deltas), 2)
            agg["delta_illegible_per_page"] = round(statistics.mean(illeg_deltas), 2)
            agg["delta_output_tokens_total"] = round(statistics.mean(ot_deltas), 1)
            agg["delta_thinking_tokens"] = round(statistics.mean(thk_deltas), 1)
            agg["delta_wall_s"] = round(statistics.mean(wall_deltas), 2) if wall_deltas else None
            if agg["delta_output_tokens_total"] > 0:
                agg["nes_pts_per_1k_extra_tokens"] = round(
                    agg["delta"] / (agg["delta_output_tokens_total"] / 1000.0), 3
                )
        agg["by_stratum"] = by_s
        return agg

    if "gemini-helium-low" in models and "gemini-4-hydrogen-low" in models:
        summary["paired_comparisons"]["helium_low_vs_hydrogen_low"] = pair_compare(
            "gemini-helium-low", "gemini-4-hydrogen-low", strata, "Helium Low − Hydrogen Low"
        )
    if "gemini-4-hydrogen-high" in models and "gemini-4-hydrogen-low" in models:
        summary["paired_comparisons"]["hydrogen_high_vs_low"] = pair_compare(
            "gemini-4-hydrogen-high", "gemini-4-hydrogen-low", strata, "Hydrogen High − Hydrogen Low"
        )
    if "gemini-helium-high" in models and "gemini-helium-low" in models:
        summary["paired_comparisons"]["helium_high_vs_low"] = pair_compare(
            "gemini-helium-high", "gemini-helium-low", strata, "Helium High − Helium Low"
        )
    if "gemini-helium-high" in models and "gemini-4-hydrogen-high" in models:
        summary["paired_comparisons"]["helium_high_vs_hydrogen_high"] = pair_compare(
            "gemini-helium-high", "gemini-4-hydrogen-high", strata, "Helium High − Hydrogen High"
        )
    if "gemini-4-hydrogen-medium" in models and "gemini-4-hydrogen-low" in models:
        summary["paired_comparisons"]["hydrogen_med_vs_low"] = pair_compare(
            "gemini-4-hydrogen-medium", "gemini-4-hydrogen-low", strata, "Hydrogen Medium − Hydrogen Low"
        )
    if "gemini-helium-medium" in models and "gemini-helium-low" in models:
        summary["paired_comparisons"]["helium_med_vs_low"] = pair_compare(
            "gemini-helium-medium", "gemini-helium-low", strata, "Helium Medium − Helium Low"
        )

    if "gemini-helium-medium" in models and "gemini-4-hydrogen-medium" in models:
        summary["paired_comparisons"]["helium_med_vs_hydrogen_med"] = pair_compare(
            "gemini-helium-medium", "gemini-4-hydrogen-medium", strata, "Helium Medium − Hydrogen Medium"
        )
    if "gemini-4-hydrogen-high" in models and "gemini-4-hydrogen-medium" in models:
        summary["paired_comparisons"]["hydrogen_high_vs_med"] = pair_compare(
            "gemini-4-hydrogen-high", "gemini-4-hydrogen-medium", strata, "Hydrogen High − Hydrogen Medium"
        )
    if "gemini-helium-high" in models and "gemini-helium-medium" in models:
        summary["paired_comparisons"]["helium_high_vs_med"] = pair_compare(
            "gemini-helium-high", "gemini-helium-medium", strata, "Helium High − Helium Medium"
        )

    out_path = Path(args.out_json) if args.out_json else cache_root / "score-summary.json"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(summary, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Wrote {out_path}")

    for k, v in summary["paired_comparisons"].items():
        if v["n"] == 0:
            continue
        print(
            f"\n=== {v['label']} (n={v['n']}) ===\n"
            f"  overall ΔNES={v['delta']:+.2f} pts [{v['lo']:+.2f}, {v['hi']:+.2f}] p={v['p']:.4f} "
            f"| ΔNES(no-illeg)={v.get('delta_nes_no_illegible_pts'):+.2f} "
            f"| ΔWF1={v.get('delta_wf1_pts'):+.2f} | Δ[illegible]/p={v.get('delta_illegible_per_page'):+.2f} "
            f"| Δout_tok={v.get('delta_output_tokens_total'):+.1f} | Δthk_tok={v.get('delta_thinking_tokens'):+.1f}"
        )
        for s, sv in v["by_stratum"].items():
            print(
                f"    {s:<4} n={sv['n']:>2} ΔNES={sv['delta']:+6.2f} [{sv['lo']:+6.2f}, {sv['hi']:+6.2f}] "
                f"p={sv['p']:.4f} ΔNESni={sv['delta_nes_no_illegible_pts']:+6.2f} ΔWF1={sv['delta_wf1_pts']:+6.2f} "
                f"Δilleg={sv['delta_illegible_per_page']:+5.2f} Δout={sv['delta_output_tokens_total']:+7.1f}"
            )
    return 0


def _build_pair_stats(
    pairs_list: list[tuple[dict, dict]],
    label: str,
    model_a: str,
    model_b: str,
) -> dict:
    """Compute full paired delta stats (model_a - model_b) from matched (rec_a, rec_b) scored items."""
    if not pairs_list:
        return {"n": 0, "label": label, "model_a": model_a, "model_b": model_b}
    d_nes = [100.0 * (a["nes"] - b["nes"]) for a, b in pairs_list]
    d_ni = [100.0 * (a["nes_no_illegible"] - b["nes_no_illegible"]) for a, b in pairs_list]
    d_wf1 = [100.0 * (a["word_f1"] - b["word_f1"]) for a, b in pairs_list]
    d_cer = [100.0 * (a["cer"] - b["cer"]) for a, b in pairs_list]
    d_ill = [a["illegible_count"] - b["illegible_count"] for a, b in pairs_list]
    d_out = [(a.get("output_tokens") or 0) - (b.get("output_tokens") or 0) for a, b in pairs_list]
    d_thk = [(a.get("thinking_tokens") or 0) - (b.get("thinking_tokens") or 0) for a, b in pairs_list]
    d_wall = [
        a["wall_s"] - b["wall_s"]
        for a, b in pairs_list
        if isinstance(a.get("wall_s"), (int, float)) and isinstance(b.get("wall_s"), (int, float))
    ]
    t = paired_perm_test(d_nes)
    t_wf1 = paired_perm_test(d_wf1)
    t_ni = paired_perm_test(d_ni)
    out = {
        "label": label,
        "model_a": model_a,
        "model_b": model_b,
        "n": len(pairs_list),
        "a_nes_pct": round(100.0 * statistics.mean(a["nes"] for a, _ in pairs_list), 2),
        "b_nes_pct": round(100.0 * statistics.mean(b["nes"] for _, b in pairs_list), 2),
        "delta_nes_pts": round(t["delta"], 2),
        "ci95_lo": round(t["lo"], 2),
        "ci95_hi": round(t["hi"], 2),
        "p_value": t["p"],
        "delta_nes_no_illegible_pts": round(t_ni["delta"], 2),
        "p_nes_no_illegible": t_ni["p"],
        "a_wf1_pct": round(100.0 * statistics.mean(a["word_f1"] for a, _ in pairs_list), 2),
        "b_wf1_pct": round(100.0 * statistics.mean(b["word_f1"] for _, b in pairs_list), 2),
        "delta_wf1_pts": round(t_wf1["delta"], 2),
        "p_wf1": t_wf1["p"],
        "delta_cer_pts": round(statistics.mean(d_cer), 2),
        "delta_illegible_per_page": round(statistics.mean(d_ill), 2),
        "delta_output_tokens_total": round(statistics.mean(d_out), 1),
        "delta_thinking_tokens": round(statistics.mean(d_thk), 1),
        "delta_wall_s": round(statistics.mean(d_wall), 2) if d_wall else None,
        "a_wins": sum(1 for d in d_nes if d > 0.49),
        "ties": sum(1 for d in d_nes if abs(d) <= 0.49),
        "b_wins": sum(1 for d in d_nes if d < -0.49),
    }
    if out["delta_output_tokens_total"] > 0:
        out["nes_pts_per_1k_extra_out_tokens"] = round(
            out["delta_nes_pts"] / (out["delta_output_tokens_total"] / 1000.0), 3
        )
    return out


def cmd_report(args: argparse.Namespace) -> int:
    results_dir = REPO / "ArchiveProcessor/segbench-results/bench-corpus"
    manifest_path = results_dir / "manifest-ext-v1.jsonl"
    manifest = H.load_extension_manifest(results_dir)
    cache_root = Path(args.cache_dir)

    # Load gt_review.json tiers for measurement card provenance
    gt_review_path = HERE / "gt_review.json"
    gt_tiers: dict[str, dict] = {}
    if gt_review_path.exists():
        gdoc = json.loads(gt_review_path.read_text(encoding="utf-8"))
        entries = gdoc.get("strata") if isinstance(gdoc, dict) else gdoc
        if isinstance(entries, dict):
            for k, v in entries.items():
                if isinstance(v, dict):
                    origin = v.get("gt_origin")
                    gt_tiers[k] = {
                        "gt_origin": origin,
                        "tier": "Tier 1" if origin == "external-human-verified" else ("Tier 2" if origin == "external-human-unreviewed" else None),
                        "publisher": v.get("publisher"),
                    }

    def score_one(model: str, stratum: str, row: dict, truth_path: Path, psha: str, h_map: dict[str, dict]) -> dict:
        rec = load_any_cached_receipt(cache_root, model, row, psha, h_map)
        if rec is None:
            raise RuntimeError(f"Missing cached receipt: {model} {stratum} {H.page_slug(row)}")
        truth = truth_path.read_text(encoding="utf-8")
        pred_text = H.extract_text(rec.get("raw") or "")
        sc = score_page(pred_text, truth)
        u = rec.get("usage") or {}
        return {
            "stratum": stratum,
            "slug": H.page_slug(row),
            "model": model,
            "status": rec.get("status", "ok"),
            "wall_s": rec.get("wall_s"),
            "provider_s": rec.get("provider_s"),
            "input_tokens": u.get("input_tokens"),
            "output_tokens": u.get("output_tokens"),
            "thinking_tokens": u.get("thinking_tokens"),
            "cache_read_tokens": u.get("cache_read_tokens"),
            "total_tokens": u.get("total_tokens"),
            "image_reads": rec.get("image_reads"),
            "source_cache": rec.get("source_cache", cache_root.name),
            **sc,
        }

    # --- PART 1: 24 strata, 260 paired pages (4 pilot x 15 + 20 new x 10) ---
    p1_limits = {s: (15 if s in PART1_PILOT_STRATA else 10) for s in PART1_ALL_STRATA}
    p1_pairs_all: list[tuple[dict, dict]] = []  # (helium, hydrogen)
    p1_per_stratum: dict[str, dict] = {}
    p1_by_stratum_pairs: dict[str, list[tuple[dict, dict]]] = {}

    n7_ws_h, n7_ws_he = [], []
    shared_refusals: list[dict] = []

    for s in PART1_ALL_STRATA:
        prompt, pname, psha = resolve_stratum_prompt(s)
        jobs = select_jobs_for_stratum(s, manifest, p1_limits[s], prefer_pilot=True, stride=1)
        h_map, _ = load_hydrogen_low_cache(s)
        r0 = jobs[0][0]
        sp_pairs: list[tuple[dict, dict]] = []
        for row, _img, tp in jobs:
            item_h = score_one("gemini-4-hydrogen-low", s, row, tp, psha, h_map)
            item_he = score_one("gemini-helium-low", s, row, tp, psha, h_map)
            sp_pairs.append((item_he, item_h))
            p1_pairs_all.append((item_he, item_h))
            if item_h["status"] != "ok" or item_he["status"] != "ok":
                shared_refusals.append({
                    "stratum": s,
                    "slug": item_h["slug"],
                    "hydrogen_status": item_h["status"],
                    "helium_status": item_he["status"],
                })
            if s == "N7":
                truth = tp.read_text(encoding="utf-8")
                rh = load_any_cached_receipt(cache_root, "gemini-4-hydrogen-low", row, psha, h_map)
                rhe = load_any_cached_receipt(cache_root, "gemini-helium-low", row, psha, h_map)
                th = H.extract_text((rh or {}).get("raw") or "")
                the = H.extract_text((rhe or {}).get("raw") or "")
                n7_ws_h.append(100.0 * scorer.score(re.sub(r"\s+", "", truth), re.sub(r"\s+", "", th), "extension-v1")["nes"])
                n7_ws_he.append(100.0 * scorer.score(re.sub(r"\s+", "", truth), re.sub(r"\s+", "", the), "extension-v1")["nes"])

        p1_by_stratum_pairs[s] = sp_pairs
        h_sum = summarize_records([b for _, b in sp_pairs])
        he_sum = summarize_records([a for a, _ in sp_pairs])
        sg, gg, pg = STRATUM_TAXONOMY[s]
        tier_label = (
            "Ceiling (>=90%)" if h_sum["nes_pct"] >= 90.0
            else ("Mid (70-90%)" if h_sum["nes_pct"] >= 70.0 else "Hard (<70%)")
        )
        p1_per_stratum[s] = {
            "stratum": s,
            "language": r0.get("language"),
            "script": r0.get("script"),
            "era": r0.get("era"),
            "kind": r0.get("kind"),
            "script_group": sg,
            "genre_group": gg,
            "period_group": pg,
            "difficulty_tier": tier_label,
            "is_pilot_reused": s in PART1_PILOT_STRATA,
            "gt_review": gt_tiers.get(s),
            "prompt_name": pname,
            "prompt_sha256": psha,
            "pages": len(sp_pairs),
            "hydrogen_low": h_sum,
            "helium_low": he_sum,
            "paired_helium_minus_hydrogen": _build_pair_stats(
                sp_pairs, f"{s}: Helium Low - Hydrogen Low", "gemini-helium-low", "gemini-4-hydrogen-low"
            ),
        }

    def group_part1(key_name: str) -> dict[str, dict]:
        buckets: dict[str, list[tuple[dict, dict]]] = collections.defaultdict(list)
        bucket_strata: dict[str, list[str]] = collections.defaultdict(list)
        for s in PART1_ALL_STRATA:
            k = p1_per_stratum[s][key_name]
            buckets[k].extend(p1_by_stratum_pairs[s])
            bucket_strata[k].append(s)
        out = {}
        for k in sorted(buckets):
            st = _build_pair_stats(buckets[k], f"{k}: Helium Low - Hydrogen Low", "gemini-helium-low", "gemini-4-hydrogen-low")
            st["strata"] = sorted(bucket_strata[k], key=H._stratum_sort_key)
            st["strata_count"] = len(bucket_strata[k])
            out[k] = st
        return out

    macro_deltas = [p1_per_stratum[s]["paired_helium_minus_hydrogen"]["delta_nes_pts"] for s in PART1_ALL_STRATA]
    p1_excl_n55 = [pair for s in PART1_ALL_STRATA if s != "N55" for pair in p1_by_stratum_pairs[s]]
    p1_new20 = [pair for s in PART1_NEW_STRATA for pair in p1_by_stratum_pairs[s]]
    p1_pilot4 = [pair for s in PART1_PILOT_STRATA for pair in p1_by_stratum_pairs[s]]

    # --- PART 2: Thinking-effort ablation ---
    # Balanced 30: 6 strata x 5 pages (limit=10, stride=2) x 6 arms = 180 runs
    # N55 deep dive: 10 pages (limit=10, stride=1) x 6 arms = 60 runs (35 unique pages / 210 runs total)
    p2_balanced_by_model: dict[str, list[dict]] = collections.defaultdict(list)
    p2_balanced_by_stratum_model: dict[tuple[str, str], list[dict]] = collections.defaultdict(list)
    p2_balanced_lookup: dict[tuple[str, str, str], dict] = {}
    p2_prompts: dict[str, dict] = {}

    for s in PART2_HARD_STRATA:
        prompt, pname, psha = resolve_stratum_prompt(s)
        jobs = select_jobs_for_stratum(s, manifest, 10, prefer_pilot=True, stride=2)
        h_map, _ = load_hydrogen_low_cache(s)
        p2_prompts[s] = {"prompt_name": pname, "prompt_sha256": psha, "slugs": [H.page_slug(r) for r, _, _ in jobs]}
        for m in PART2_MODELS:
            for row, _img, tp in jobs:
                item = score_one(m, s, row, tp, psha, h_map)
                p2_balanced_by_model[m].append(item)
                p2_balanced_by_stratum_model[(s, m)].append(item)
                p2_balanced_lookup[(m, s, item["slug"])] = item

    # N55 n=10 deep dive
    n55_prompt, n55_pname, n55_psha = resolve_stratum_prompt("N55")
    n55_jobs10 = select_jobs_for_stratum("N55", manifest, 10, prefer_pilot=True, stride=1)
    n55_hmap, _ = load_hydrogen_low_cache("N55")
    n55_10_by_model: dict[str, list[dict]] = collections.defaultdict(list)
    n55_10_lookup: dict[tuple[str, str], dict] = {}
    for m in PART2_MODELS:
        for row, _img, tp in n55_jobs10:
            item = score_one(m, "N55", row, tp, n55_psha, n55_hmap)
            n55_10_by_model[m].append(item)
            n55_10_lookup[(m, item["slug"])] = item

    contrasts = [
        ("helium_low_vs_hydrogen_low", "gemini-helium-low", "gemini-4-hydrogen-low", "Helium Low - Hydrogen Low"),
        ("hydrogen_med_vs_low", "gemini-4-hydrogen-medium", "gemini-4-hydrogen-low", "Hydrogen Medium - Hydrogen Low"),
        ("hydrogen_high_vs_low", "gemini-4-hydrogen-high", "gemini-4-hydrogen-low", "Hydrogen High - Hydrogen Low"),
        ("hydrogen_high_vs_med", "gemini-4-hydrogen-high", "gemini-4-hydrogen-medium", "Hydrogen High - Hydrogen Medium"),
        ("helium_med_vs_low", "gemini-helium-medium", "gemini-helium-low", "Helium Medium - Helium Low"),
        ("helium_high_vs_low", "gemini-helium-high", "gemini-helium-low", "Helium High - Helium Low"),
        ("helium_high_vs_med", "gemini-helium-high", "gemini-helium-medium", "Helium High - Helium Medium"),
        ("helium_med_vs_hydrogen_med", "gemini-helium-medium", "gemini-4-hydrogen-medium", "Helium Medium - Hydrogen Medium"),
        ("helium_high_vs_hydrogen_high", "gemini-helium-high", "gemini-4-hydrogen-high", "Helium High - Hydrogen High"),
    ]

    p2_paired_balanced: dict[str, dict] = {}
    for ck, ma, mb, clab in contrasts:
        all_p = []
        by_s = {}
        for s in PART2_HARD_STRATA:
            sp = [
                (p2_balanced_lookup[(ma, s, slug)], p2_balanced_lookup[(mb, s, slug)])
                for slug in p2_prompts[s]["slugs"]
            ]
            by_s[s] = _build_pair_stats(sp, f"{s}: {clab}", ma, mb)
            all_p.extend(sp)
        agg = _build_pair_stats(all_p, clab, ma, mb)
        agg["by_stratum"] = by_s
        p2_paired_balanced[ck] = agg

    n55_slugs10 = [H.page_slug(r) for r, _, _ in n55_jobs10]
    n55_slugs9 = [slug for slug in n55_slugs10 if n55_10_lookup[("gemini-4-hydrogen-low", slug)]["status"] == "ok"]
    p2_paired_n55_10 = {
        ck: _build_pair_stats(
            [(n55_10_lookup[(ma, slug)], n55_10_lookup[(mb, slug)]) for slug in n55_slugs10],
            f"N55 (n=10): {clab}", ma, mb,
        )
        for ck, ma, mb, clab in contrasts
    }
    p2_paired_n55_9 = {
        ck: _build_pair_stats(
            [(n55_10_lookup[(ma, slug)], n55_10_lookup[(mb, slug)]) for slug in n55_slugs9],
            f"N55 answered (n=9, excl p121-1): {clab}", ma, mb,
        )
        for ck, ma, mb, clab in contrasts
    }

    # Parse quota.jsonl labeled before/after windows for empirical subscription-burn observations
    quota_obs: list[dict] = []
    qpath = cache_root / "quota.jsonl"
    if qpath.exists():
        qentries = [json.loads(l) for l in qpath.read_text(encoding="utf-8").splitlines() if l.strip()]
        for i in range(len(qentries) - 1):
            a, b = qentries[i], qentries[i + 1]
            la, lb = a.get("label", ""), b.get("label", "")
            if la.startswith("before:") and lb.startswith("after:"):
                parts = la.split(":")
                model, stratum = parts[1], parts[2]
                p_new = int([x for x in lb.split(":") if x.startswith("new=")][0].split("=")[1])
                dw = round((a["weekly"]["remaining"] - b["weekly"]["remaining"]) * 100.0, 4)
                d5 = round((a["5h"]["remaining"] - b["5h"]["remaining"]) * 100.0, 4)
                ratio = round(d5 / dw, 2) if dw > 0.005 else None
                # Match files modified between before and after timestamps when possible, else stratum mean * p_new
                arm_dir = cache_root / model / stratum
                files = sorted(arm_dir.glob("*.jsonl")) if arm_dir.is_dir() else []
                t_a = datetime.datetime.fromisoformat(a["at"]).timestamp() - 5.0
                t_b = datetime.datetime.fromisoformat(b["at"]).timestamp() + 5.0
                in_win = [f for f in files if t_a <= f.stat().st_mtime <= t_b]
                if len(in_win) == p_new:
                    recs = [json.loads(f.read_text(encoding="utf-8")) for f in in_win]
                    tok_exact = True
                else:
                    recs = [json.loads(f.read_text(encoding="utf-8")) for f in files]
                    tok_exact = False
                if recs:
                    scale = 1.0 if tok_exact else (p_new / len(recs))
                    out_sum = round(sum((r.get("usage") or {}).get("output_tokens") or 0 for r in recs) * scale)
                    thk_sum = round(sum((r.get("usage") or {}).get("thinking_tokens") or 0 for r in recs) * scale)
                    in_sum = round(sum((r.get("usage") or {}).get("input_tokens") or 0 for r in recs) * scale)
                else:
                    out_sum = thk_sum = in_sum = 0
                quota_obs.append({
                    "at_before": a["at"],
                    "at_after": b["at"],
                    "model": model,
                    "stratum": stratum,
                    "new_pages": p_new,
                    "delta_weekly_pct": dw,
                    "delta_5h_pct": d5,
                    "ratio_5h_to_weekly": ratio,
                    "clean_4x_window": bool(ratio is not None and 3.5 <= ratio <= 4.5 and dw > 0),
                    "tokens_exact_window": tok_exact,
                    "input_tokens": in_sum,
                    "output_tokens_total": out_sum,
                    "thinking_tokens": thk_sum,
                    "weekly_pct_per_page": round(dw / p_new, 5) if p_new > 0 else None,
                    "weekly_pct_per_100k_out_tokens": round(dw / (out_sum / 100_000.0), 4) if out_sum > 0 else None,
                })

    # Owner 96 pilot summary
    owner96_path = REHEARSAL / "gemini-helium-pilot/owner96-gemini-helium-low-summary.json"
    owner96 = json.loads(owner96_path.read_text(encoding="utf-8")) if owner96_path.exists() else None

    # Count total newly collected receipts in cache_root
    new_receipts_by_arm: dict[str, int] = {}
    for arm_dir in sorted(cache_root.iterdir()):
        if arm_dir.is_dir() and arm_dir.name.startswith("gemini-"):
            new_receipts_by_arm[arm_dir.name] = sum(1 for _ in arm_dir.rglob("*.jsonl"))

    report = {
        "item": "W52.bench-helium-vs-hydrogen-effort",
        "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "scoring_profile": "extension-v1",
        "manifest": "ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl",
        "manifest_sha256": H.sha256_file(manifest_path),
        "route": H.ROUTE,
        "paid_api_spend_usd": 0.0,
        "rerun_tie_floor_nes_pts": 0.49,
        "owner96_pilot": owner96,
        "part1_broad_map": {
            "strata_count": len(PART1_ALL_STRATA),
            "pages_total": len(p1_pairs_all),
            "pilot_strata": PART1_PILOT_STRATA,
            "new_strata": PART1_NEW_STRATA,
            "overall_all_24": _build_pair_stats(
                p1_pairs_all, "All 24 extension strata (n=260): Helium Low - Hydrogen Low",
                "gemini-helium-low", "gemini-4-hydrogen-low",
            ),
            "overall_excl_n55_23": _build_pair_stats(
                p1_excl_n55, "23 extension strata excl. N55 (n=245): Helium Low - Hydrogen Low",
                "gemini-helium-low", "gemini-4-hydrogen-low",
            ),
            "overall_new_20": _build_pair_stats(
                p1_new20, "20 new extension strata (n=200): Helium Low - Hydrogen Low",
                "gemini-helium-low", "gemini-4-hydrogen-low",
            ),
            "overall_pilot_4": _build_pair_stats(
                p1_pilot4, "4 pilot extension strata (n=60): Helium Low - Hydrogen Low",
                "gemini-helium-low", "gemini-4-hydrogen-low",
            ),
            "macro_24_strata": {
                "mean_delta_nes_pts": round(statistics.mean(macro_deltas), 2),
                "median_delta_nes_pts": round(statistics.median(macro_deltas), 2),
                "helium_ahead_gt_0p49": sum(1 for d in macro_deltas if d > 0.49),
                "ties_within_0p49": sum(1 for d in macro_deltas if abs(d) <= 0.49),
                "hydrogen_ahead_gt_0p49": sum(1 for d in macro_deltas if d < -0.49),
            },
            "by_difficulty_tier": group_part1("difficulty_tier"),
            "by_script_group": group_part1("script_group"),
            "by_genre": group_part1("genre_group"),
            "by_period": group_part1("period_group"),
            "per_stratum": p1_per_stratum,
            "diagnostics": {
                "n7_whitespace_stripped": {
                    "n": len(n7_ws_h),
                    "hydrogen_ws_nes_pct": round(statistics.mean(n7_ws_h), 2),
                    "helium_ws_nes_pct": round(statistics.mean(n7_ws_he), 2),
                    "delta_ws_nes_pts": round(statistics.mean(he - h for he, h in zip(n7_ws_he, n7_ws_h)), 2),
                    "note": "Vertical column line-break joining explains ~1.34 pp of the +1.67 pp strict NES lead on N7; +0.33 pp is kanji/kana fidelity.",
                },
                "non_ok_pages": shared_refusals,
            },
        },
        "part2_effort_ablation": {
            "strata": PART2_HARD_STRATA,
            "models": PART2_MODELS,
            "balanced_panel_pages": 30,
            "total_unique_pages_with_n55_10": 35,
            "total_page_arm_observations": 210,
            "prompts": p2_prompts,
            "balanced_30_arm_summaries": {m: summarize_records(p2_balanced_by_model[m]) for m in PART2_MODELS},
            "balanced_30_by_stratum": {
                s: {m: summarize_records(p2_balanced_by_stratum_model[(s, m)]) for m in PART2_MODELS}
                for s in PART2_HARD_STRATA
            },
            "balanced_30_paired_comparisons": p2_paired_balanced,
            "n55_deep_dive_10_arm_summaries": {m: summarize_records(n55_10_by_model[m]) for m in PART2_MODELS},
            "n55_deep_dive_10_paired_comparisons": p2_paired_n55_10,
            "n55_deep_dive_9_answered_paired_comparisons": p2_paired_n55_9,
            "quota_observations": quota_obs,
        },
        "collection_audit": {
            "new_receipts_by_arm": new_receipts_by_arm,
            "total_new_receipts": sum(new_receipts_by_arm.values()),
            "reused_pilot_helium_ext_pages": 60,
            "reused_hydrogen_low_pages": len(p1_pairs_all),
            "collection_errors": 0,
            "paid_api_spend_usd": 0.0,
            "colab_cu": 0.0,
        },
    }

    out_path = Path(args.out_json)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Wrote complete report JSON: {out_path} ({out_path.stat().st_size:,} bytes)")
    print(f"Part 1: {report['part1_broad_map']['strata_count']} strata, {report['part1_broad_map']['pages_total']} paired pages")
    print(f"  All 24: {report['part1_broad_map']['overall_all_24']}")
    print(f"  Excl N55: {report['part1_broad_map']['overall_excl_n55_23']}")
    print(f"Part 2 balanced 30 arm summaries:")
    for m in PART2_MODELS:
        sm = report["part2_effort_ablation"]["balanced_30_arm_summaries"][m]
        print(
            f"  {m:<26} NES={sm['nes_pct']:5.2f}% NI={sm['nes_no_illegible_pct']:5.2f}% "
            f"WF1={sm['word_f1_pct']:5.2f}% CER={sm['cer_pct']:5.2f}% "
            f"ill/p={sm['illegible_markers']/sm['n']:5.1f} med_w={sm['median_wall_s']:5.1f}s "
            f"mean_w={sm['mean_wall_s']:5.1f}s out={sm['mean_output_tokens_total']:7.1f} "
            f"thk={sm['mean_thinking_tokens']:7.1f} vis={sm['mean_visible_output_tokens']:6.1f}"
        )
    print(f"Part 2 N55 (n=10) arm summaries:")
    for m in PART2_MODELS:
        sm = report["part2_effort_ablation"]["n55_deep_dive_10_arm_summaries"][m]
        print(
            f"  {m:<26} NES={sm['nes_pct']:5.2f}% NI={sm['nes_no_illegible_pct']:5.2f}% "
            f"WF1={sm['word_f1_pct']:5.2f}% CER={sm['cer_pct']:5.2f}% "
            f"ill/p={sm['illegible_markers']/sm['n']:5.1f} med_w={sm['median_wall_s']:5.1f}s "
            f"mean_w={sm['mean_wall_s']:5.1f}s out={sm['mean_output_tokens_total']:7.1f} "
            f"thk={sm['mean_thinking_tokens']:7.1f}"
        )
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_col = sub.add_parser("collect", help="Collect uncached model replies over agy subscription")
    p_col.add_argument("--models", required=True, help="Comma-separated model IDs")
    p_col.add_argument("--strata", required=True, help="Comma-separated stratum IDs")
    p_col.add_argument("--limit", type=int, default=10, help="Pages per stratum (default 10)")
    p_col.add_argument("--stride", type=int, default=1, help="Take every Nth page of the selected limit subset")
    p_col.add_argument("--workers", type=int, default=5, help="Parallel agy workers")
    p_col.add_argument("--print-timeout", type=int, default=240, help="agy --print-timeout seconds")
    p_col.add_argument("--cache-dir", default=str(DEFAULT_OUT_CACHE))
    p_col.add_argument("--cli", default=str(DEFAULT_CLI))
    p_col.add_argument("--no-prefer-pilot", action="store_true")
    p_col.add_argument("--dry-run", action="store_true")
    p_col.set_defaults(func=cmd_collect)

    p_sc = sub.add_parser("score", help="Score cached paired results and compute stats")
    p_sc.add_argument("--models", required=True, help="Comma-separated model IDs")
    p_sc.add_argument("--strata", required=True, help="Comma-separated stratum IDs")
    p_sc.add_argument("--limit", type=int, default=15, help="Max pages per stratum")
    p_sc.add_argument("--stride", type=int, default=1, help="Take every Nth page of the selected limit subset")
    p_sc.add_argument("--cache-dir", default=str(DEFAULT_OUT_CACHE))
    p_sc.add_argument("--out-json", default="")
    p_sc.add_argument("--no-prefer-pilot", action="store_true")
    p_sc.set_defaults(func=cmd_score)

    p_rep = sub.add_parser("report", help="Generate complete helium-vs-hydrogen-effort.json aggregate from cached receipts")
    p_rep.add_argument("--cache-dir", default=str(DEFAULT_OUT_CACHE))
    p_rep.add_argument(
        "--out-json",
        default=str(REPO / "ArchiveProcessor/segbench-results/bench-corpus/helium-vs-hydrogen-effort.json"),
    )
    p_rep.set_defaults(func=cmd_report)

    args = ap.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
