#!/usr/bin/env python3
"""Reusable Gemini Helium / 4 Hydrogen (low effort) collector & scorer for frozen extension strata.

Supports the 2026-12-18 owner-adopted benchmark routing split (`--routing auto`, CLI default):
  - `gemini-helium-low` for clean/ceiling (>=90%), routine print/typescript/East–SE Asian print,
    and mid-difficulty archival sweeps (70–90%)
  - `gemini-4-hydrogen-low` for hard (<70%), Hebrew, multi-column tabular handwriting,
    low-resource non-Latin manuscripts, plus Armenian/faint Persian when word fidelity matters
  - `Low` default; `Medium` paleography-only (`--model gemini-4-hydrogen-medium` /
    `gemini-helium-medium`); `High`/`XHigh` disallowed by policy.

Supports batching 1–5 frozen extension strata in a single session with:
  - `--strata N53,L19,...` or `--next N` (auto-selects unscored strata from manifest-ext-v1.jsonl)
  - `--routing auto|hydrogen|helium` (default `auto`) or explicit `--model <id>`
  - Single `agy usage --json` check before and after the batch
  - Pilot-page check (page 0 of each stratum) before parallel fan-out (`--workers`, default 5)
  - Per-page reply caching under `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-cache/<stratum>/`
  - Automatic shared backoff on HTTP 429 / rate-limit / transient errors
  - Deterministic `extension-v1` scoring and `bench-corpus/` JSON + Markdown measurement cards
  - `--dry-run` and `--score-only` modes for offline verification
"""
from __future__ import annotations

import argparse
import collections
from concurrent.futures import ThreadPoolExecutor
import datetime
import fcntl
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
import extension_manifest as E    # noqa: E402
import n7_sol                     # noqa: E402
import ocr_panel                  # noqa: E402
import ocr_panel_score as scorer  # noqa: E402
from ocr_truth import parse_draft  # noqa: E402

HYDROGEN_MODEL = "gemini-4-hydrogen-low"
HELIUM_MODEL = "gemini-helium-low"
HYDROGEN_MEDIUM_MODEL = "gemini-4-hydrogen-medium"
HELIUM_MEDIUM_MODEL = "gemini-helium-medium"

MODEL_PROFILES: dict[str, dict[str, str]] = {
    HYDROGEN_MODEL: {
        "reader": "Gemini 4 Hydrogen (Low, Antigravity subscription)",
        "short_name": "Gemini 4 Hydrogen Low",
        "card_slug": "hydrogen",
        "effort": "low",
    },
    HELIUM_MODEL: {
        "reader": "Gemini Helium (Low, Antigravity subscription)",
        "short_name": "Gemini Helium Low",
        "card_slug": "helium",
        "effort": "low",
    },
    HYDROGEN_MEDIUM_MODEL: {
        "reader": "Gemini 4 Hydrogen (Medium, Antigravity subscription)",
        "short_name": "Gemini 4 Hydrogen Medium",
        "card_slug": "hydrogen-medium",
        "effort": "medium",
    },
    HELIUM_MEDIUM_MODEL: {
        "reader": "Gemini Helium (Medium, Antigravity subscription)",
        "short_name": "Gemini Helium Medium",
        "card_slug": "helium-medium",
        "effort": "medium",
    },
}

HIGH_EFFORT_RE = re.compile(r"(?:^|-)(?:high|xhigh)(?:$|-)", re.I)
HEBREW_RE = re.compile(r"\bhebr\b|hebrew|judaeo|yiddish", re.I)
ARMENIAN_PERSIAN_RE = re.compile(r"\barmn\b|armenian|persian|farsi|\bfa\b", re.I)
EAST_SE_ASIAN_SCRIPTS = {"Hani", "Hans", "Hant", "Jpan", "Kore", "Thai", "Laoo", "Mymr", "Khmr"}
MANUSCRIPT_KIND_RE = re.compile(r"hand|manuscript|\bms\b|letter|diary|codex|papyrus|scroll|pinkas|ledger|register", re.I)
TABULAR_RE = re.compile(r"table|tabular|multi.?column|multicolumn|column|ledger|register|vocabulary", re.I)

# Backwards-compatible defaults for existing imports and tests.
MODEL = HYDROGEN_MODEL
ROUTE = "agy-subscription"
READER = MODEL_PROFILES[HYDROGEN_MODEL]["reader"]
DEFAULT_WORKERS = 5
MAX_BATCH_STRATA = 5
DEFAULT_TIME_LIMIT_S = 60 * 35
DEFAULT_RETRY_BASE_DELAY_S = 15.0
MAX_ATTEMPTS = 3

RESULTS_DEFAULT = REPO / "ArchiveProcessor/segbench-results/bench-corpus"
PANEL_DATA_DEFAULT = REPO / "ArchiveOCRBench/data/panel-data.json"
CLI_DEFAULT = REPO / "ops/autonomous/bin/agy"
REHEARSAL_CACHE = Path.home() / "Library/Caches/ArchiveSuiteRehearsal"
CACHE_DEFAULT = REHEARSAL_CACHE / "W52.bench-expand-cloud-hydrogen-cache"

IMAGE_SUFFIXES = (".jpg", ".jpeg", ".png", ".tif", ".tiff", ".webp")
SKIP_DIRS = {"results", "routes", "tmp", "packs", "__pycache__", "replies", "scoring-python", "responses", "attempts"}

WRAPPER = (
    "First call read_file on the page image at {page} so you can transcribe it. "
    "Do not call any other tools, delegate, or add commentary.\n\n"
)

HARD_QUOTA_RE = re.compile(
    r"weekly limit|5.hour limit|usage limit|out of credits|quota exhausted|"
    r"quota resets|limit reached|until.*reset|agy shim",
    re.I,
)
RATE_LIMIT_RE = re.compile(
    r"\b429\b|too many requests|rate.limit|resource_exhausted",
    re.I,
)
TRANSIENT_RE = re.compile(
    r"\b429\b|\b503\b|too many requests|rate.limit|resource_exhausted|"
    r"timed?\s*out|deadline exceeded|temporarily unavailable|connection reset",
    re.I,
)
REFUSAL_RE = re.compile(
    r"content safety filters|copyrighted (?:material|works)|"
    r"unable to provide the transcription|cannot complete this transcription",
    re.I,
)
CLOUD_READER_RE = re.compile(
    r"hydrogen|gemini|gpt-|sol\b|claude|sonnet|opus|openai|anthropic",
    re.I,
)


class ImageReadError(RuntimeError):
    """Raised when the CLI does not perform exactly one read_file call on the staged image."""


class RateLimitError(RuntimeError):
    """Raised when a worker encounters HTTP 429 or transient rate limiting."""


class HardQuotaError(RuntimeError):
    """Raised when subscription quota floors or hard limits are reached."""


def _stratum_sort_key(sid: str) -> tuple[str, int, str]:
    m = re.fullmatch(r"([A-Za-z]+)(\d+)(.*)", sid)
    if m:
        return (m.group(1), int(m.group(2)), m.group(3))
    return (sid, 0, "")


def page_slug(row: dict) -> str:
    return f"{row['source']}__{row['page_id']}".replace("/", "_")


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    return sha256_bytes(path.read_bytes())


def extract_text(raw: str) -> str:
    parsed = parse_draft(raw or "")
    if isinstance(parsed, dict) and parsed.get("text") is not None:
        return parsed["text"].strip()
    text = (raw or "").strip()
    text = re.sub(r"^```[^\n]*\n|\n```$", "", text).strip()
    m = re.search(r"(?:^|\n)TEXT:\s*\n(.*)", text, re.S)
    if m:
        return m.group(1).strip()
    return text


def resolve_model(model: str) -> tuple[str, str, str]:
    """Validate and resolve a benchmark Gemini model ID to (model_id, reader_label, card_slug)."""
    if HIGH_EFFORT_RE.search(model):
        raise ValueError(
            f"Model {model!r} is disallowed by benchmark policy (2026-12-18): "
            "use Low (default) or Medium (paleography only), never High/XHigh."
        )
    profile = MODEL_PROFILES.get(model)
    if profile is None:
        allowed = ", ".join(sorted(MODEL_PROFILES))
        raise ValueError(f"Unsupported benchmark Gemini model {model!r}; allowed: {allowed}")
    return model, profile["reader"], profile["card_slug"]


def recommended_model_for_stratum(
    stratum_rows: list[dict],
    *,
    prior_nes: float | None = None,
    word_fidelity_priority: bool = False,
) -> tuple[str, str]:
    """Apply the 2026-12-18 owner-adopted Helium/Hydrogen benchmark routing split.

    Returns (model_id, reason).
    """
    if prior_nes is not None and prior_nes < 0.70:
        return HYDROGEN_MODEL, f"hard (<70% prior NES: {prior_nes * 100:.1f}%)"

    first = stratum_rows[0] if stratum_rows else {}
    lang = str(first.get("language", ""))
    script = str(first.get("script", ""))
    kind = str(first.get("kind", ""))
    convention = str(first.get("convention", ""))
    lang_script = f"{lang} {script}"
    kind_conv = f"{kind} {convention}"

    if HEBREW_RE.search(lang_script):
        return HYDROGEN_MODEL, "Hebrew script"

    is_manuscript = bool(MANUSCRIPT_KIND_RE.search(kind))
    if is_manuscript and TABULAR_RE.search(kind_conv):
        return HYDROGEN_MODEL, "multi-column tabular handwriting"

    script_tokens = {tok.strip() for tok in re.split(r"[,;/\s]+", script) if tok.strip()}
    is_latin = not script_tokens or script_tokens == {"Latn"}
    is_east_se_asian = bool(script_tokens) and script_tokens.issubset(EAST_SE_ASIAN_SCRIPTS | {"Latn"}) and bool(script_tokens & EAST_SE_ASIAN_SCRIPTS)
    if is_manuscript and not is_latin and not is_east_se_asian:
        return HYDROGEN_MODEL, "low-resource non-Latin manuscript"

    if word_fidelity_priority and ARMENIAN_PERSIAN_RE.search(lang_script):
        return HYDROGEN_MODEL, "Armenian/faint Persian word-fidelity priority"

    return HELIUM_MODEL, "clean/ceiling/print/typescript/East-SE Asian/mid sweep"


def best_known_nes(stratum: str, results_dir: Path, panel_data_path: Path | None) -> float | None:
    """Return the highest known non-diagnostic cloud NES for a stratum, if any."""
    scores: list[float] = []
    if panel_data_path and panel_data_path.exists():
        try:
            doc = json.loads(panel_data_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            doc = {}
        for row in (doc.get("public") or {}).get("extension_scores") or []:
            if row.get("stratum") != stratum or row.get("eligibility") == "recall-diagnostic":
                continue
            label = f"{row.get('reader', '')} {row.get('report', '')}"
            if CLOUD_READER_RE.search(label) and isinstance(row.get("nes"), (int, float)):
                scores.append(float(row["nes"]))
    if results_dir.exists():
        pattern = f"ext-{stratum.lower()}-*.json"
        for card_path in sorted(results_dir.glob(pattern)):
            try:
                doc = json.loads(card_path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                continue
            for row in doc.get("rows") or []:
                if row.get("stratum") != stratum or row.get("eligibility") == "recall-diagnostic":
                    continue
                label = f"{row.get('reader', '')} {row.get('report', '')}"
                if CLOUD_READER_RE.search(label) and isinstance(row.get("nes"), (int, float)):
                    scores.append(float(row["nes"]))
    return max(scores) if scores else None


def prompt_for_stratum(stratum: str, *, generic: bool = False) -> tuple[str, str, str]:
    """Return (prompt_text, prompt_name, setting_label) for a stratum."""
    if not generic:
        custom = getattr(n7_sol, f"{stratum}_PROMPT", None)
        if isinstance(custom, str) and custom.strip():
            return (
                custom,
                f"n7_sol.{stratum}_PROMPT",
                f"{stratum} prompt (matched to GPT-6.2 Sol), low effort",
            )
    return (
        ocr_panel.PROMPT,
        "ocr_panel.PROMPT",
        "Panel prompt (matched to GPT-6.2 Sol), low effort",
    )


def build_fingerprint(row: dict, prompt_sha256: str, *, model: str = MODEL) -> dict:
    return {
        "stratum": row["stratum"],
        "page_id": row["page_id"],
        "image_sha256": row["image_sha256"],
        "truth_sha256": row["truth_sha256"],
        "model": model,
        "route": ROUTE,
        "prompt_sha256": prompt_sha256,
        "attachment_instruction": WRAPPER,
    }


def save_json_atomic(path: Path, obj: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f"{path.name}.{os.getpid()}.{threading.get_ident()}.tmp")
    with tmp.open("w", encoding="utf-8") as handle:
        handle.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(tmp, path)


def drain_requested() -> bool:
    state = os.environ.get("AGENT_STATE")
    return bool(state and (Path(state) / "drain-request.json").exists())


def load_extension_manifest(results_dir: Path) -> list[dict]:
    manifest_path = results_dir / E.NAME
    return C.read_jsonl(manifest_path)


def scored_strata_index(results_dir: Path, panel_data_path: Path | None) -> tuple[set[str], set[str]]:
    """Return (hydrogen_scored_strata, any_cloud_scored_strata) across panel-data.json and bench-corpus cards."""
    hydrogen_scored: set[str] = set()
    any_cloud: set[str] = set()

    if panel_data_path and panel_data_path.exists():
        doc = json.loads(panel_data_path.read_text(encoding="utf-8"))
        ext_scores = (doc.get("public") or {}).get("extension_scores") or []
        for row in ext_scores:
            if row.get("eligibility") == "recall-diagnostic":
                continue
            sid = row.get("stratum")
            if not sid:
                continue
            label = f"{row.get('reader', '')} {row.get('report', '')}"
            if "hydrogen" in label.lower():
                hydrogen_scored.add(sid)
                any_cloud.add(sid)
            elif CLOUD_READER_RE.search(label):
                any_cloud.add(sid)

    if results_dir.exists():
        for card_path in sorted(results_dir.glob("ext-*.json")):
            try:
                doc = json.loads(card_path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                continue
            is_h_doc = doc.get("model") == MODEL or "hydrogen" in card_path.name.lower()
            for row in doc.get("rows") or []:
                if row.get("eligibility") == "recall-diagnostic":
                    continue
                sid = row.get("stratum")
                if not sid:
                    continue
                label = f"{row.get('reader', '')} {row.get('report', '')}"
                if is_h_doc or "hydrogen" in label.lower():
                    hydrogen_scored.add(sid)
                    any_cloud.add(sid)
                elif CLOUD_READER_RE.search(label):
                    any_cloud.add(sid)

    return hydrogen_scored, any_cloud


def _gemini_scored_strata(results_dir: Path, panel_data_path: Path | None) -> set[str]:
    """Return strata scored by either Gemini 4 Hydrogen or Gemini Helium."""
    scored: set[str] = set()
    if panel_data_path and panel_data_path.exists():
        doc = json.loads(panel_data_path.read_text(encoding="utf-8"))
        for row in (doc.get("public") or {}).get("extension_scores") or []:
            if row.get("eligibility") == "recall-diagnostic":
                continue
            sid = row.get("stratum")
            label = f"{row.get('reader', '')} {row.get('report', '')}".lower()
            if sid and ("hydrogen" in label or "helium" in label):
                scored.add(sid)
    if results_dir.exists():
        for card_path in sorted(results_dir.glob("ext-*.json")):
            try:
                doc = json.loads(card_path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError):
                continue
            is_g_doc = doc.get("model") in MODEL_PROFILES or "hydrogen" in card_path.name.lower() or "helium" in card_path.name.lower()
            for row in doc.get("rows") or []:
                if row.get("eligibility") == "recall-diagnostic":
                    continue
                sid = row.get("stratum")
                label = f"{row.get('reader', '')} {row.get('report', '')}".lower()
                if sid and (is_g_doc or "hydrogen" in label or "helium" in label):
                    scored.add(sid)
    return scored


def select_next_strata(
    manifest_rows: list[dict],
    results_dir: Path,
    panel_data_path: Path | None,
    count: int,
    *,
    include_helium: bool = False,
) -> list[str]:
    """Select the next `count` frozen extension strata without a Gemini comparator score.

    Prioritizes strata with no cloud score yet, then strata missing a Hydrogen/Helium comparator.
    """
    if count <= 0:
        return []
    all_strata = sorted({r["stratum"] for r in manifest_rows}, key=_stratum_sort_key)
    hydrogen_scored, any_cloud = scored_strata_index(results_dir, panel_data_path)
    already_scored = (
        hydrogen_scored | _gemini_scored_strata(results_dir, panel_data_path)
        if include_helium
        else hydrogen_scored
    )
    unscored = [s for s in all_strata if s not in already_scored]
    no_cloud = [s for s in unscored if s not in any_cloud]
    missing_comparator = [s for s in unscored if s in any_cloud]
    ordered = no_cloud + missing_comparator
    return ordered[:count]


def default_search_dirs(stratum: str) -> list[Path]:
    dirs: list[Path] = []
    kept = E.kept_root() / stratum
    if kept.is_dir():
        dirs.append(kept)
    for pattern in (
        "W52.bench-expand-depth*",
        "W52.bench-expand-strata-*",
        "W52.bench-lang-script-expand-*",
        "W52.bench-source-memorization-audit-*",
        "W52.bench-expand-cloud-hydrogen-*",
    ):
        for p in sorted(REHEARSAL_CACHE.glob(pattern)):
            if p.is_dir():
                dirs.append(p)
    return dirs


def _index_candidate_files(search_dirs: list[Path], wanted_keys: set[str]) -> dict[str, list[Path]]:
    found: dict[str, list[Path]] = collections.defaultdict(list)
    for top in search_dirs:
        if not top.exists():
            continue
        for dirpath, dirnames, filenames in os.walk(top, followlinks=True):
            dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS and not d.startswith(".")]
            for name in filenames:
                for key in wanted_keys:
                    if key in name:
                        found[key].append(Path(dirpath) / name)
    return found


def load_verified_jobs(
    stratum: str,
    manifest_rows: list[dict],
    search_dirs: list[Path] | None = None,
) -> list[tuple[dict, Path, Path]]:
    """Locate and SHA-256 verify all staged (row, image_path, truth_path) tuples for a stratum."""
    rows = [r for r in manifest_rows if r["stratum"] == stratum]
    if not rows:
        raise ValueError(f"Stratum {stratum} not found in {E.NAME}")

    dirs = list(search_dirs) if search_dirs is not None else default_search_dirs(stratum)
    # Fast path: check direct stem lookup in kept/<stratum> or top-level search dirs first.
    jobs: list[tuple[dict, Path, Path]] = []
    unresolved: list[dict] = []
    direct_map: dict[str, tuple[Path, Path]] = {}

    for row in rows:
        stem = page_slug(row)
        img_found = txt_found = None
        for base in dirs:
            for cand_dir in (base, base / stratum, base / "pages"):
                if not cand_dir.is_dir():
                    continue
                if img_found is None:
                    for ext in IMAGE_SUFFIXES:
                        cand = cand_dir / f"{stem}{ext}"
                        if cand.exists() and sha256_file(cand) == row["image_sha256"]:
                            img_found = cand
                            break
                if txt_found is None:
                    cand_txt = cand_dir / f"{stem}.txt"
                    if cand_txt.exists() and sha256_file(cand_txt) == row["truth_sha256"]:
                        txt_found = cand_txt
                if img_found and txt_found:
                    break
            if img_found and txt_found:
                break
        if img_found and txt_found:
            direct_map[stem] = (img_found, txt_found)
        else:
            unresolved.append(row)

    if unresolved:
        wanted = {page_slug(r) for r in unresolved} | {r["page_id"] for r in unresolved}
        indexed = _index_candidate_files(dirs, wanted)
        for row in unresolved:
            stem = page_slug(row)
            candidates = list(dict.fromkeys(indexed.get(stem, []) + indexed.get(row["page_id"], [])))
            img_found = txt_found = None
            for path in candidates:
                suf = path.suffix.lower()
                if img_found is None and suf in IMAGE_SUFFIXES and sha256_file(path) == row["image_sha256"]:
                    img_found = path
                elif txt_found is None and suf == ".txt" and sha256_file(path) == row["truth_sha256"]:
                    txt_found = path
                if img_found and txt_found:
                    break
            if not img_found or not txt_found:
                missing = "image" if not img_found else "truth"
                raise FileNotFoundError(
                    f"{stratum} {stem}: no SHA-256 verified {missing} found in {[str(d) for d in dirs]}"
                )
            direct_map[stem] = (img_found, txt_found)

    for row in rows:
        img, txt = direct_map[page_slug(row)]
        jobs.append((row, img, txt))
    return jobs


def build_agy_env(tmp_dir: Path) -> dict[str, str]:
    env = {k: v for k, v in os.environ.items() if k in {"HOME", "USER", "LOGNAME", "LANG"}}
    env["PATH"] = "/opt/homebrew/bin:/usr/bin:/bin"
    env["TMPDIR"] = str(tmp_dir)
    env["ARCHIVE_REAL_TOOL"] = "/opt/homebrew/bin/agy"
    env["ARCHIVE_UNATTENDED"] = "1"
    return env


def check_usage(
    cli: Path,
    env: dict[str, str],
    quota_log: Path,
    *,
    dispatch: bool = True,
) -> dict:
    """Run a single `agy usage --json` check, log it, and enforce headroom floors."""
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
        raise HardQuotaError("Live Gemini quota windows could not be verified.")

    quota_log.parent.mkdir(parents=True, exist_ok=True)
    with quota_log.open("a", encoding="utf-8") as handle:
        handle.write(
            json.dumps({"at": datetime.datetime.now(datetime.timezone.utc).isoformat(), **windows}) + "\n"
        )

    weekly, session = windows["weekly"], windows["5h"]
    print(
        f"Quota remaining: weekly {weekly['remaining']:.1%}, five-hour {session['remaining']:.1%}.",
        flush=True,
    )
    weekly_floor = 0.12 if dispatch else 0.10
    session_floor = 0.14 if dispatch else 0.12
    if not (weekly_floor < weekly["remaining"] <= 1.0 and session_floor < session["remaining"] <= 1.0):
        raise HardQuotaError(
            f"Subscription usage guard reached. Resets: weekly {weekly['reset']}, 5h {session['reset']}."
        )
    return windows


def decode_agy_stdout(
    stdout: str,
    row: dict,
    attachment: Path,
    prompt_sha256: str,
    wall_s: float,
    attempt: int,
    *,
    model: str = MODEL,
) -> dict:
    events = [json.loads(line) for line in stdout.splitlines() if line.startswith("{")]
    init = next(event["init"] for event in events if "init" in event)
    result = next(event["result"] for event in reversed(events) if "result" in event)
    if result.get("status") != "SUCCESS":
        raise ValueError("CLI did not report SUCCESS.")
    if init.get("model") != model:
        raise RuntimeError(f"CLI initialized different model: {init.get('model')}")
    tools = [
        event["step_update"]
        for event in events
        if event.get("step_update", {}).get("tool_name")
    ]
    if any(step["tool_name"] != "read_file" for step in tools):
        raise RuntimeError("CLI attempted a tool outside the image-reading contract.")
    done = [step for step in tools if step.get("state") == "DONE"]
    if len(done) != 1:
        raise ImageReadError(f"CLI completed {len(done)} reads instead of 1.")
    read_path = Path(done[0]["tool_info"]["parameters"]["Path"])
    allowed_paths = {attachment, attachment.resolve(), Path(attachment.name)}
    if read_path not in allowed_paths:
        raise ImageReadError(f"CLI read unexpected path: {read_path}")
    raw = result.get("response") or ""
    cleaned = extract_text(raw)
    status = "copyright_refusal" if REFUSAL_RE.search(cleaned) else ("ok" if cleaned else "empty")
    return {
        "fingerprint": build_fingerprint(row, prompt_sha256, model=model),
        "raw": raw,
        "usage": result.get("usage") or {},
        "wall_s": wall_s or result.get("duration_seconds"),
        "provider_s": result.get("duration_seconds"),
        "model_reported": init["model"],
        "image_reads": len(done),
        "status": status,
        "attempts": attempt,
    }


def make_agy_runner(
    cli: Path,
    tmp_root: Path,
    env: dict[str, str],
    *,
    model: str = MODEL,
) -> Callable[[dict, Path, str, str, int], dict]:
    """Create the live subprocess runner calling `ops/autonomous/bin/agy --model <model>`."""
    resolve_model(model)
    tmp_root.mkdir(parents=True, exist_ok=True)

    def _run(row: dict, image: Path, prompt: str, prompt_sha256: str, attempt: int) -> dict:
        started = time.monotonic()
        image_bytes = image.read_bytes()
        if sha256_bytes(image_bytes) != row["image_sha256"]:
            raise RuntimeError(f"Scan digest changed after preflight for {page_slug(row)}.")
        with tempfile.TemporaryDirectory(prefix="gemini-ocr-", dir=tmp_root) as scratch:
            page = Path(scratch, "page" + image.suffix)
            page.write_bytes(image_bytes)
            instruction = WRAPPER.format(page=page) + prompt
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
                return decode_agy_stdout(stdout, row, page, prompt_sha256, wall, attempt, model=model)
            except ImageReadError:
                raise
            except (ValueError, KeyError, StopIteration) as exc:
                evidence = stdout + "\n" + stderr
                if HARD_QUOTA_RE.search(evidence):
                    raise HardQuotaError(f"{row['stratum']} {page_slug(row)}: subscription quota reached.") from exc
                if RATE_LIMIT_RE.search(evidence) or TRANSIENT_RE.search(evidence):
                    raise RateLimitError(f"{row['stratum']} {page_slug(row)}: transient parse/transport error.") from exc
                raise RuntimeError(f"{row['stratum']} {page_slug(row)}: invalid stream-json response.") from exc
        evidence = stdout + "\n" + stderr
        if HARD_QUOTA_RE.search(evidence):
            raise HardQuotaError(f"{row['stratum']} {page_slug(row)}: subscription quota or guard refusal.")
        if RATE_LIMIT_RE.search(evidence) or TRANSIENT_RE.search(evidence):
            raise RateLimitError(f"{row['stratum']} {page_slug(row)}: transient/429 error (exit {rc}).")
        raise RuntimeError(f"{row['stratum']} {page_slug(row)}: CLI exit {rc}.")

    return _run


def receipt_path(cache_dir: Path, row: dict, *, model: str = MODEL) -> Path:
    if model == HYDROGEN_MODEL:
        return cache_dir / row["stratum"] / f"{page_slug(row)}.jsonl"
    return cache_dir / model / row["stratum"] / f"{page_slug(row)}.jsonl"


def load_cached_receipt(cache_dir: Path, row: dict, prompt_sha256: str, *, model: str = MODEL) -> dict | None:
    path = receipt_path(cache_dir, row, model=model)
    if not path.exists():
        return None
    rec = json.loads(path.read_text(encoding="utf-8"))
    expected = build_fingerprint(row, prompt_sha256, model=model)
    if rec.get("fingerprint") != expected:
        raise RuntimeError(f"Cached receipt fingerprint differs for {row['stratum']} {page_slug(row)}.")
    return rec


def collect_stratum(
    stratum: str,
    jobs: list[tuple[dict, Path, Path]],
    prompt: str,
    prompt_sha256: str,
    cache_dir: Path,
    *,
    model: str = MODEL,
    runner: Callable[[dict, Path, str, str, int], dict],
    workers: int = DEFAULT_WORKERS,
    time_limit_s: float = DEFAULT_TIME_LIMIT_S,
    retry_base_delay_s: float = DEFAULT_RETRY_BASE_DELAY_S,
    sleep_fn: Callable[[float], None] = time.sleep,
) -> dict:
    """Collect a stratum with pilot-page verification first, then parallel fan-out + 429 backoff."""
    deadline = time.monotonic() + time_limit_s
    halted = threading.Event()
    backoff_lock = threading.Lock()
    backoff_until = 0.0
    stats_lock = threading.Lock()
    stats = {
        "cached_reused": 0,
        "new_requests": 0,
        "transport_retries": 0,
        "image_read_retries": 0,
        "pilot_ran": False,
        "pilot_page_id": jobs[0][0]["page_id"],
    }

    def wait_for_backoff() -> None:
        while True:
            if halted.is_set():
                raise HardQuotaError("Collection halted due to quota/guard error.")
            with backoff_lock:
                remaining = backoff_until - time.monotonic()
            if remaining <= 0:
                return
            sleep_fn(min(remaining, 1.0))

    def bump_backoff(delay: float) -> None:
        nonlocal backoff_until
        with backoff_lock:
            target = time.monotonic() + delay
            if target > backoff_until:
                backoff_until = target

    def process_one(job: tuple[dict, Path, Path]) -> dict:
        row, image, _truth = job
        cached = load_cached_receipt(cache_dir, row, prompt_sha256, model=model)
        if cached is not None:
            with stats_lock:
                stats["cached_reused"] += 1
            return cached

        for attempt in range(1, MAX_ATTEMPTS + 1):
            if halted.is_set():
                raise HardQuotaError("Collection halted.")
            if time.monotonic() >= deadline:
                raise RuntimeError(f"{stratum}: time limit ({time_limit_s}s) reached; cached pages preserved.")
            if drain_requested():
                raise SystemExit(75)
            wait_for_backoff()
            try:
                with stats_lock:
                    stats["new_requests"] += 1
                receipt = runner(row, image, prompt, prompt_sha256, attempt)
                save_json_atomic(receipt_path(cache_dir, row, model=model), receipt)
                print(
                    f"{stratum} {page_slug(row)}: {receipt.get('status', 'ok')}, "
                    f"{receipt.get('wall_s', 0):.1f}s, attempt {attempt}.",
                    flush=True,
                )
                return receipt
            except HardQuotaError:
                halted.set()
                raise
            except ImageReadError:
                with stats_lock:
                    stats["image_read_retries"] += 1
                if attempt >= 2:
                    raise
                continue
            except RateLimitError:
                with stats_lock:
                    stats["transport_retries"] += 1
                if attempt >= MAX_ATTEMPTS:
                    raise
                delay = min(120.0, retry_base_delay_s * (2 ** (attempt - 1)))
                print(
                    f"{stratum} {page_slug(row)}: rate-limited/transient (attempt {attempt}), "
                    f"backing off {delay:.1f}s.",
                    flush=True,
                )
                bump_backoff(delay)
                sleep_fn(delay)
        raise RuntimeError(f"{stratum} {page_slug(row)}: exhausted retry budget.")

    # Step 1: Pilot check on page 0 before fanning out remaining pages.
    pilot_job = jobs[0]
    pilot_was_cached = load_cached_receipt(cache_dir, pilot_job[0], prompt_sha256, model=model) is not None
    pilot_receipt = process_one(pilot_job)
    if not pilot_was_cached:
        stats["pilot_ran"] = True
        if pilot_receipt.get("model_reported") != model or pilot_receipt.get("image_reads") != 1:
            raise RuntimeError(f"{stratum} pilot failed verification: {pilot_receipt}")

    # Step 2: Fan out remaining pages in parallel.
    remaining = jobs[1:]
    if remaining:
        max_w = max(1, min(workers, len(remaining)))
        with ThreadPoolExecutor(max_workers=max_w) as pool:
            list(pool.map(process_one, remaining))

    return stats


def bootstrap_ci95(values: list[float], *, rounds: int = 10_000, seed: int = 52) -> list[float]:
    if not values:
        return [0.0, 0.0]
    if len(values) == 1:
        return [values[0], values[0]]
    rng = random.Random(seed)
    n = len(values)
    samples = sorted(statistics.mean(rng.choices(values, k=n)) for _ in range(rounds))
    return [samples[int(0.025 * rounds)], samples[int(0.975 * rounds) - 1]]


def score_page(text: str, truth: str) -> dict:
    is_refusal = bool(REFUSAL_RE.search(text))
    cleaned = text.strip()
    ok = (not is_refusal) and bool(cleaned)
    scored_text = cleaned if ok else ""
    status = "copyright_refusal" if is_refusal else ("ok" if ok else "empty")
    shared = scorer.score(truth, scored_text, "extension-v1")
    a = scorer.GRAPHEME.findall(scorer.normal(truth, scorer.LONG_S_AND_LIGATURES))
    b = scorer.GRAPHEME.findall(scorer.normal(scored_text, scorer.LONG_S_AND_LIGATURES))
    if not a:
        raise ValueError("Normalized frozen reference is empty.")
    return {
        "ok": ok,
        "status": status,
        "chars": len("".join(scored_text.split())),
        "truth_chars": len("".join(truth.split())),
        "target_script": ok,
        "cer": scorer.Levenshtein.distance(a, b) / len(a),
        "illegible_markers": scored_text.lower().count("[illegible]"),
        **shared,
    }


def _quota_summary(quota_window: dict | None) -> dict | None:
    if not quota_window:
        return None
    return {
        "weekly": quota_window["weekly"]["remaining"],
        "5h": quota_window["5h"]["remaining"],
    }


def _quota_delta(start: dict | None, end: dict | None) -> dict | None:
    if not start or not end:
        return None
    return {
        "weekly_delta": round(end["weekly"]["remaining"] - start["weekly"]["remaining"], 6),
        "5h_delta": round(end["5h"]["remaining"] - start["5h"]["remaining"], 6),
    }


def score_stratum(
    stratum: str,
    jobs: list[tuple[dict, Path, Path]],
    prompt_name: str,
    setting: str,
    prompt_sha256: str,
    cache_dir: Path,
    results_dir: Path,
    *,
    model: str = MODEL,
    date_tag: str,
    workers: int = DEFAULT_WORKERS,
    collection_stats: dict | None = None,
    quota_start: dict | None = None,
    quota_end: dict | None = None,
    quota_checks: int = 0,
    bootstrap_rounds: int = 10_000,
) -> tuple[dict, Path, Path]:
    """Deterministically score cached replies and emit JSON + Markdown measurement cards."""
    model, reader_label, card_slug = resolve_model(model)
    manifest_rows = [row for row, _, _ in jobs]
    selected_manifest_sha256 = hashlib.sha256(
        "".join(json.dumps(r, sort_keys=True, ensure_ascii=False) + "\n" for r in manifest_rows).encode("utf-8")
    ).hexdigest()

    per_page: list[dict] = []
    receipts: list[dict] = []
    for row, _img, txt_path in jobs:
        rec = load_cached_receipt(cache_dir, row, prompt_sha256, model=model)
        if rec is None:
            raise FileNotFoundError(f"Missing cached reply for {stratum} {page_slug(row)}")
        if rec.get("model_reported") != model:
            raise RuntimeError(f"Unexpected model_reported for {page_slug(row)}: {rec.get('model_reported')}")
        if rec.get("image_reads") != 1:
            raise RuntimeError(f"Unexpected image_reads for {page_slug(row)}: {rec.get('image_reads')}")
        receipts.append(rec)

        text = extract_text(rec.get("raw", ""))
        truth = txt_path.read_text(encoding="utf-8")
        sc = score_page(text, truth)
        per_page.append(
            {
                "page": page_slug(row),
                "page_id": row["page_id"],
                "source": row["source"],
                "collection": row["collection"],
                "language": row["language"],
                "script": row["script"],
                "era": row["era"],
                "kind": row["kind"],
                "wall_s": rec.get("wall_s"),
                "attempts": rec.get("attempts", 1),
                **sc,
            }
        )

    agg = scorer.aggregate(per_page)
    nes_vals = [p["nes"] for p in per_page]
    wf1_vals = [p["word_f1"] for p in per_page]
    chrf_vals = [p["chrf"] for p in per_page]
    cer_vals = [p["cer"] for p in per_page]
    walls = [r["wall_s"] for r in receipts if r.get("wall_s") is not None]
    out_tokens = sum((r.get("usage") or {}).get("output_tokens", 0) or 0 for r in receipts)

    card_stem = f"ext-{stratum.lower()}-{card_slug}-{date_tag}"
    report_rel = f"bench-corpus/{card_stem}.md"
    json_path = results_dir / f"{card_stem}.json"
    md_path = results_dir / f"{card_stem}.md"

    row_entry = {
        "stratum": stratum,
        "reader": reader_label,
        "setting": setting,
        "pages": agg["n"],
        "with_text": agg["ok"],
        "nes": agg["nes"],
        "nes_answered": agg["nes_answered"],
        "median_nes": statistics.median(nes_vals),
        "word_f1": agg["word_f1"],
        "chrf": agg["chrf"],
        "cer": statistics.mean(cer_vals),
        "nes_ci95": bootstrap_ci95(nes_vals, rounds=bootstrap_rounds),
        "word_f1_ci95": bootstrap_ci95(wf1_vals, rounds=bootstrap_rounds),
        "chrf_ci95": bootstrap_ci95(chrf_vals, rounds=bootstrap_rounds),
        "chars_read": sum(p["chars"] for p in per_page),
        "truth_chars": sum(p["truth_chars"] for p in per_page),
        "terms_found": 0,
        "terms": 0,
        "target_script_pages": sum(1 for p in per_page if p["target_script"]),
        "status_counts": dict(collections.Counter(p["status"] for p in per_page)),
        "report": report_rel,
    }

    cstats = collection_stats or {}
    total_attempts = sum(r.get("attempts", 1) for r in receipts)
    img_retries = cstats.get("image_read_retries", 0)
    transport_retries = cstats.get("transport_retries", max(0, total_attempts - len(receipts) - img_retries))

    card = {
        "report": report_rel,
        "model": model,
        "route": ROUTE,
        "selected_pages": len(per_page),
        "selected_manifest_sha256": selected_manifest_sha256,
        "rows": [row_entry],
        "diagnostics": {
            "median_word_f1": statistics.median(wf1_vals),
            "median_chrf": statistics.median(chrf_vals),
            "min_nes": min(nes_vals),
            "max_nes": max(nes_vals),
            "pages_ge_95_nes": sum(1 for v in nes_vals if v >= 0.95),
            "pages_ge_90_nes": sum(1 for v in nes_vals if v >= 0.90),
            "pages_ge_80_nes": sum(1 for v in nes_vals if v >= 0.80),
            "pages_lt_80_nes": sum(1 for v in nes_vals if v < 0.80),
            "illegible_markers_total": sum(p["illegible_markers"] for p in per_page),
            "copyright_refusal_pages": [p["page_id"] for p in per_page if p["status"] == "copyright_refusal"],
        },
        "scoring": {
            "prompt_name": prompt_name,
            "prompt_sha256": prompt_sha256,
            "parser": "ocr_truth.parse_draft",
            "profile": "extension-v1",
            "cer": "Levenshtein edits per normalized reference grapheme, equal page weights",
            "nes_ci_rounds": bootstrap_rounds,
            "interval_seed": 52,
        },
        "spend": {
            "api_usd": 0.0,
            "api_cost_fmt": "$0.0000",
            "colab_cu": 0,
            "mac_heavy_lock": False,
        },
        "collection": {
            "ocr_requests": total_attempts,
            "cached_reused": cstats.get("cached_reused", 0),
            "new_requests": cstats.get("new_requests", 0),
            "workers": workers,
            "transport_retries": transport_retries,
            "image_read_retries": img_retries,
            "median_request_s": round(statistics.median(walls), 3) if walls else 0.0,
            "sum_successful_request_s": round(sum(walls), 3) if walls else 0.0,
            "output_tokens": out_tokens,
            "quota_checks": quota_checks,
            "quota_start": _quota_summary(quota_start),
            "quota_end": _quota_summary(quota_end),
            "quota_delta": _quota_delta(quota_start, quota_end),
        },
    }

    # Save private per-page records in cache_dir/<stratum>/ (or cache_dir/<model>/<stratum>/, outside git).
    stratum_cache = cache_dir / stratum if model == HYDROGEN_MODEL else cache_dir / model / stratum
    stratum_cache.mkdir(parents=True, exist_ok=True)
    (stratum_cache / "responses.jsonl").write_text(
        "".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in receipts),
        encoding="utf-8",
    )
    (stratum_cache / "per-page-scores.jsonl").write_text(
        "".join(json.dumps(p, ensure_ascii=False, separators=(",", ":")) + "\n" for p in per_page),
        encoding="utf-8",
    )
    (stratum_cache / "score-aggregate.json").write_text(
        json.dumps(card, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )

    # Save public aggregate measurement card JSON + Markdown in results_dir.
    results_dir.mkdir(parents=True, exist_ok=True)
    json_path.write_text(json.dumps(card, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    md_path.write_text(render_markdown_card(stratum, manifest_rows, card, json_path.name, date_tag), encoding="utf-8")
    return card, json_path, md_path


def render_markdown_card(
    stratum: str,
    manifest_rows: list[dict],
    card: dict,
    json_name: str,
    date_tag: str,
) -> str:
    row = card["rows"][0]
    first = manifest_rows[0]
    lang = first.get("language", "")
    script = first.get("script", "")
    era = first.get("era", "")
    kind = first.get("kind", "")
    diag = card["diagnostics"]
    coll = card["collection"]
    sc = card["scoring"]
    q_delta = coll.get("quota_delta")
    quota_note = (
        f"weekly {q_delta['weekly_delta']:+.1%}, 5h {q_delta['5h_delta']:+.1%}"
        if q_delta
        else "offline/cached"
    )
    short_name = MODEL_PROFILES.get(card["model"], {}).get("short_name", card["model"])
    lines = [
        f"# {short_name} on {era} {lang} {kind} ({stratum})",
        "",
        f"{date_tag} · {stratum} · {lang} (`{script}`) · {era} · {kind} ({row['pages']} pages)",
        "",
        (
            f"{short_name} returned parseable text on **{row['with_text']}/{row['pages']}** frozen "
            f"{stratum} pages using `{sc['prompt_name']}` (`{sc['prompt_sha256'][:8]}…`), scoring "
            f"**{row['nes']*100:.2f}% strict NES** (95% CI {row['nes_ci95'][0]*100:.2f}%–{row['nes_ci95'][1]*100:.2f}%, "
            f"median **{row['median_nes']*100:.2f}%**, range {diag['min_nes']*100:.2f}%–{diag['max_nes']*100:.2f}%), "
            f"**{row['word_f1']*100:.2f}% strict word F1** (95% CI {row['word_f1_ci95'][0]*100:.2f}%–{row['word_f1_ci95'][1]*100:.2f}%), "
            f"**{row['chrf']*100:.2f}% chrF**, and **{row['cer']*100:.2f}% CER**. "
            f"[Aggregate data]({json_name})."
        ),
        "",
        "| Reader | Setting | With text | Strict NES (95% CI) | Word F1 (95% CI) | chrF | CER |",
        "| --- | --- | ---: | ---: | ---: | ---: | ---: |",
        (
            f"| **{row['reader']}** | {row['setting']} | {row['with_text']}/{row['pages']} | "
            f"**{row['nes']*100:.2f}%** ({row['nes_ci95'][0]*100:.2f}%–{row['nes_ci95'][1]*100:.2f}%) | "
            f"**{row['word_f1']*100:.2f}%** ({row['word_f1_ci95'][0]*100:.2f}%–{row['word_f1_ci95'][1]*100:.2f}%) | "
            f"{row['chrf']*100:.2f}% | {row['cer']*100:.2f}% |"
        ),
        "",
        "## Measurement card",
        "",
        f"- **Truth and selection:** All {row['pages']} frozen {stratum} pages in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) (`selected_manifest_sha256: {card['selected_manifest_sha256']}`).",
        f"- **Reader and prompt:** Exact `{card['model']}` via `{card['route']}` (`image_reads == 1` verified on all {row['pages']} receipts), using `{sc['prompt_name']}` (`prompt_sha256: {sc['prompt_sha256']}`) parsed with `{sc['parser']}`.",
        f"- **Scoring and intervals:** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `{sc['profile']}` (equal page weights). 95% intervals use {sc['nes_ci_rounds']:,} bootstrap samples (seed {sc['interval_seed']}).",
        f"- **Collection and spend:** {coll['ocr_requests']} OCR requests ({coll['cached_reused']} cached reused, {coll['new_requests']} new, {coll['transport_retries']} transport retries, {coll['image_read_retries']} image-read retries, median {coll['median_request_s']:.2f}s/page, {coll['output_tokens']:,} output tokens; quota checks: {coll['quota_checks']}, delta: {quota_note}); API spend **{card['spend']['api_cost_fmt']}**, 0 Colab CU, 0 Mac heavy lock.",
        "",
    ]
    return "\n".join(lines)


def run_batch(
    strata: list[str],
    *,
    manifest_rows: list[dict],
    cache_dir: Path,
    results_dir: Path,
    panel_data_path: Path | None = None,
    cli: Path = CLI_DEFAULT,
    search_dirs: list[Path] | None = None,
    workers: int = DEFAULT_WORKERS,
    dry_run: bool = False,
    score_only: bool = False,
    generic_prompt: bool = False,
    date_tag: str | None = None,
    model: str | None = None,
    routing: str = "fixed",
    word_fidelity_priority: bool = False,
    runner: Callable[[dict, Path, str, str, int], dict] | None = None,
    usage_fn: Callable[[bool], dict] | None = None,
    skip_usage_check: bool = False,
    retry_base_delay_s: float = DEFAULT_RETRY_BASE_DELAY_S,
    sleep_fn: Callable[[float], None] = time.sleep,
    bootstrap_rounds: int = 10_000,
) -> list[dict]:
    """Run collection + scoring for a batch of 1–5 frozen extension strata."""
    if not strata:
        raise ValueError("No strata selected.")
    if date_tag is None:
        date_tag = datetime.datetime.now().strftime("%Y%m%d")
    if model is not None:
        resolve_model(model)

    prepared: list[tuple[str, list[tuple[dict, Path, Path]], str, str, str, str, str, str]] = []
    for sid in strata:
        jobs = load_verified_jobs(sid, manifest_rows, search_dirs=search_dirs)
        stratum_rows = [r for r, _, _ in jobs]
        if model is not None:
            sid_model, route_reason = model, "explicit --model"
        elif routing == "auto":
            prior_nes = best_known_nes(sid, results_dir, panel_data_path)
            sid_model, route_reason = recommended_model_for_stratum(
                stratum_rows,
                prior_nes=prior_nes,
                word_fidelity_priority=word_fidelity_priority,
            )
        elif routing == "helium":
            sid_model, route_reason = HELIUM_MODEL, "--routing helium"
        else:
            sid_model, route_reason = HYDROGEN_MODEL, "default hydrogen"
        resolve_model(sid_model)
        prompt_text, prompt_name, setting = prompt_for_stratum(sid, generic=generic_prompt)
        effort = MODEL_PROFILES[sid_model]["effort"]
        if effort != "low":
            setting = setting.replace("low effort", f"{effort} effort")
        p_sha = sha256_bytes(prompt_text.encode("utf-8"))
        prepared.append((sid, jobs, prompt_text, prompt_name, setting, p_sha, sid_model, route_reason))

    if dry_run:
        summary = []
        for sid, jobs, _prompt, prompt_name, _setting, p_sha, sid_model, route_reason in prepared:
            cached = sum(
                1 for r, _, _ in jobs if load_cached_receipt(cache_dir, r, p_sha, model=sid_model) is not None
            )
            item = {
                "stratum": sid,
                "model": sid_model,
                "route_reason": route_reason,
                "pages": len(jobs),
                "cached": cached,
                "remaining": len(jobs) - cached,
                "prompt_name": prompt_name,
                "prompt_sha256": p_sha,
            }
            summary.append(item)
            print(json.dumps(item), flush=True)
        return summary

    quota_start = quota_end = None
    quota_checks = 0
    collection_by_stratum: dict[str, dict] = {}

    if not score_only:
        cache_dir.mkdir(parents=True, exist_ok=True)
        tmp_dir = cache_dir / "tmp"
        tmp_dir.mkdir(parents=True, exist_ok=True)
        env = build_agy_env(tmp_dir)
        active_usage = usage_fn or (
            lambda dispatch: check_usage(cli, env, cache_dir / "quota.jsonl", dispatch=dispatch)
        )

        with (cache_dir / "collect.lock").open("a", encoding="utf-8") as lock_handle:
            fcntl.flock(lock_handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            if not skip_usage_check:
                quota_start = active_usage(True)
                quota_checks += 1
            for sid, jobs, prompt_text, _prompt_name, _setting, p_sha, sid_model, route_reason in prepared:
                print(f"Routing {sid} -> {sid_model} ({route_reason})", flush=True)
                active_runner = runner or make_agy_runner(cli, tmp_dir, env, model=sid_model)
                collection_by_stratum[sid] = collect_stratum(
                    sid,
                    jobs,
                    prompt_text,
                    p_sha,
                    cache_dir,
                    model=sid_model,
                    runner=active_runner,
                    workers=workers,
                    retry_base_delay_s=retry_base_delay_s,
                    sleep_fn=sleep_fn,
                )
            if not skip_usage_check:
                quota_end = active_usage(False)
                quota_checks += 1

    cards: list[dict] = []
    for sid, jobs, _prompt_text, prompt_name, setting, p_sha, sid_model, _route_reason in prepared:
        card, json_path, md_path = score_stratum(
            sid,
            jobs,
            prompt_name,
            setting,
            p_sha,
            cache_dir,
            results_dir,
            model=sid_model,
            date_tag=date_tag,
            workers=workers,
            collection_stats=collection_by_stratum.get(sid),
            quota_start=quota_start,
            quota_end=quota_end,
            quota_checks=quota_checks,
            bootstrap_rounds=bootstrap_rounds,
        )
        row = card["rows"][0]
        print(
            f"Scored {sid} ({sid_model}): NES {row['nes']*100:.2f}% (median {row['median_nes']*100:.2f}%), "
            f"WF1 {row['word_f1']*100:.2f}%, chrF {row['chrf']*100:.2f}%, CER {row['cer']*100:.2f}% -> "
            f"{json_path.name}, {md_path.name}",
            flush=True,
        )
        cards.append(card)
    return cards


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Reusable Gemini Helium / 4 Hydrogen batch collector & scorer for frozen extension strata."
    )
    sel = parser.add_mutually_exclusive_group(required=True)
    sel.add_argument("--strata", help="Comma-separated frozen extension strata (1–5, e.g. N53,L19,L27)")
    sel.add_argument("--next", type=int, metavar="N", help="Auto-select next N unscored frozen extension strata (1–5)")
    parser.add_argument(
        "--routing",
        choices=["auto", "hydrogen", "helium"],
        default="auto",
        help="Model routing policy (default: auto = 2026-12-18 Helium/Hydrogen split)",
    )
    parser.add_argument(
        "--model",
        default=None,
        help="Explicit Gemini model ID override (Low default; Medium paleography-only; High/XHigh rejected)",
    )
    parser.add_argument(
        "--word-fidelity",
        action="store_true",
        help="Prefer Hydrogen on Armenian/faint Persian when word-level fidelity matters",
    )
    parser.add_argument("--workers", type=int, default=DEFAULT_WORKERS, help=f"Parallel workers (default {DEFAULT_WORKERS})")
    parser.add_argument("--max-strata", type=int, default=MAX_BATCH_STRATA, help=f"Max strata per batch (default {MAX_BATCH_STRATA})")
    parser.add_argument("--dry-run", action="store_true", help="Verify staged pages and cache state without calling agy")
    parser.add_argument("--score-only", action="store_true", help="Score cached replies and emit cards without calling agy")
    parser.add_argument("--generic-prompt", action="store_true", help="Force ocr_panel.PROMPT instead of per-stratum prompt")
    parser.add_argument("--skip-usage-check", action="store_true", help="Skip pre/post agy usage --json checks")
    parser.add_argument("--allow-rerun", action="store_true", help="Allow explicit --strata to re-run strata already scored in ext-wave*.json")
    parser.add_argument("--cache-dir", type=Path, default=CACHE_DEFAULT, help="Private reply cache directory")
    parser.add_argument("--results-dir", type=Path, default=RESULTS_DEFAULT, help="bench-corpus results directory")
    parser.add_argument("--panel-data", type=Path, default=PANEL_DATA_DEFAULT, help="ArchiveOCRBench panel-data.json")
    parser.add_argument("--search", type=Path, action="append", help="Extra staged-page search directory (repeatable)")
    parser.add_argument("--cli", type=Path, default=CLI_DEFAULT, help="Path to ops/autonomous/bin/agy")
    parser.add_argument("--date", default=None, help="YYYYMMDD tag for output card filenames (default today)")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    os.umask(0o077)
    args = parse_args(argv)
    if args.model is not None:
        resolve_model(args.model)
    manifest_rows = load_extension_manifest(args.results_dir)
    if args.strata:
        strata = [s.strip() for s in args.strata.split(",") if s.strip()]
        if not args.allow_rerun and not args.score_only and args.results_dir.exists():
            wave_scored: dict[str, str] = {}
            for wave_path in sorted(args.results_dir.glob("ext-wave*.json")):
                try:
                    wdoc = json.loads(wave_path.read_text(encoding="utf-8"))
                except (OSError, json.JSONDecodeError):
                    continue
                for wrow in wdoc.get("rows") or []:
                    if wrow.get("eligibility") == "recall-diagnostic":
                        continue
                    wsid = wrow.get("stratum")
                    wreader = str(wrow.get("reader") or "").lower()
                    if wsid and "hydrogen" in wreader:
                        wave_scored[wsid] = wave_path.name
            dup = [(s, wave_scored[s]) for s in strata if s in wave_scored]
            if dup:
                detail = ", ".join(f"{s} ({fn})" for s, fn in dup)
                raise SystemExit(
                    f"Refusing to re-run Hydrogen on strata already scored in ext-wave*: {detail}. "
                    "Pass --allow-rerun only for an intentional rerun comparison."
                )
    else:
        if args.next <= 0:
            raise SystemExit("--next must be >= 1")
        include_helium = args.routing in ("auto", "helium") and args.model != HYDROGEN_MODEL
        strata = select_next_strata(
            manifest_rows,
            args.results_dir,
            args.panel_data,
            args.next,
            include_helium=include_helium,
        )
        if not strata:
            print("All frozen extension strata already have a Gemini comparator score.", flush=True)
            return 0
    if len(strata) > args.max_strata:
        raise SystemExit(
            f"Requested {len(strata)} strata (max {args.max_strata} per batch); pass --max-strata to override."
        )
    run_batch(
        strata,
        manifest_rows=manifest_rows,
        cache_dir=args.cache_dir,
        results_dir=args.results_dir,
        panel_data_path=args.panel_data,
        cli=args.cli,
        search_dirs=args.search,
        workers=args.workers,
        dry_run=args.dry_run,
        score_only=args.score_only,
        generic_prompt=args.generic_prompt,
        date_tag=args.date,
        model=args.model,
        routing=args.routing,
        word_fidelity_priority=args.word_fidelity,
        skip_usage_check=args.skip_usage_check,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
