#!/usr/bin/env python3
"""W47.wh-seg-magazine-c3-chatgpt: the ChatGPT window voter and the Claude-and-ChatGPT mix refit on prompt c3.

  python seg_magazine_c3_chatgpt.py selfcheck          # no calls: the c1 levels rebuilt from the c1 caches
  python seg_magazine_c3_chatgpt.py plan               # uncached windows and the Codex usage reading
  python seg_magazine_c3_chatgpt.py choose             # record model and evidence before collection
  python seg_magazine_c3_chatgpt.py measure-harness    # three one-word subscription calls for the price estimate
  python seg_magazine_c3_chatgpt.py collect dev        # the chosen model on Dean, Deaver, Herrnstein
  python seg_magazine_c3_chatgpt.py freeze             # the openai and mix levels, fitted on the development boxes
  python seg_magazine_c3_chatgpt.py collect test       # Stanton + RG165, refused before the freeze is committed
  python seg_magazine_c3_chatgpt.py score              # options.json's openai and mix rows ->
                                                       # segbench-results/seg-magazine-c3-chatgpt.{json,md}
  python seg_magazine_c3_chatgpt.py render             # rebuild tables from the saved score without rescoring
  (uv run --no-project --with numpy --with scipy python ...: method_features needs numpy)

Owner, 2026-12-02 walkthrough (W47.wh-seg-magazine-c3-chatgpt-owner-ok, option a): Codex on the ChatGPT subscription
for this one refit, $0 real money; the GPT model chosen on merit (gpt-6.1-sol, the app's voter, is one candidate
among current ones), with an explicit check of gpt-6.1-sol's verbalized-confidence collapse on c1 (90.3% of answers
at >= 0.99, so 79.1 checks per 100 pages at its level 0.99).

THE STEPS, fixed before any answer:
- The request is the app's: method_window_cues' codex text with rule 10 on c3 (seg_magazine_c3_refit.c3_prompt),
  reasoning low, images attached with -i, read-only sandbox. Each model has its own cache and call log
  (`window-cues-codex-<model>-c3`).
- Select the model on published capability and prior archival-image evidence before collecting c3 answers. Use the
  development boxes to measure the share of gap answers at >= 0.99 against gpt-6.1-sol c1 on the same boxes.
- The chosen model on all three development boxes; `freeze` fits the openai level (voter O alone) and the mix level
  (C, window-claude's cached w1 answers, with O; rule min), as options.py's report-openai did on c1, on options.json's
  98% bar, and writes them before any test-box call. `collect test` refuses until the freeze is committed.
- The test boxes are scored once at the frozen levels with options.py's figures; those replace the openai and mix
  rows' figures, the c1 ones kept as `replaces`, their figures note dropped. Nothing is chosen on the test boxes.
Money: none. Plan usage: about 41k Codex tokens a window on c1 (harness included).
The usage guard is method_window_cues' (stop at 100% of the Codex window; a refusal stops the run). Owner images and
text go only to Codex and the caches, never into git (the repo is public).
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import data  # noqa: E402

TAG = "W47.wh-seg-magazine-c3-chatgpt"
RESULTS = HERE.parent.parent / "segbench-results"
CHOICE = RESULTS / "seg-magazine-c3-chatgpt-model.json"
FROZEN = RESULTS / "seg-magazine-c3-chatgpt-frozen.json"
REPORT = RESULTS / "seg-magazine-c3-chatgpt.json"
MODEL = "gpt-6.2-sol"
DEV, TEST = tuple(data.DEV), tuple(data.TEST)
ROWS = {"openai": ("O",), "mix": ("C", "O")}

_WC = None


def wc():
    global _WC
    if _WC is None:
        import method_window_cues as WC
        _WC = WC
    return _WC


def route(model):
    return f"codex-{model}-c3"


def cache(model):
    return data.ResponseCache(f"window-cues-{route(model)}")


def log_path(model):
    return data.CACHE_DIR / f"window-cues-{route(model)}-calls.jsonl"


_lock = threading.Lock()


def _log(model, rec):
    with _lock, open(log_path(model), "a") as fh:
        fh.write(json.dumps(rec) + "\n")


def records(model):
    p = log_path(model)
    return [json.loads(x) for x in p.read_text().splitlines()] if p.exists() else []


def request(col, a, b):
    from seg_magazine_c3_refit import c3_prompt
    prompt, thumbs, nums = wc().build_request("codex", col, a, b)
    return c3_prompt(prompt), thumbs, nums


def judge(model):
    """method_window_cues.judge for one Codex model on c3; `codex exec` runs with WC.CODEX_MODEL = model."""
    WC = wc()
    import method_window as W
    rc = cache(model)
    mid = f"{model}/{WC.CODEX_EFFORT}"

    def judge_window(col, a, b, allow_call=False):
        prompt, thumbs, nums = request(col, a, b)
        key = data.response_cache_key(mid, "c3", prompt, [data.file_hash(t) for t in thumbs])
        hit = rc.get(key)
        if hit is not None:
            return W.parse_answer(hit["result"], nums)
        if not allow_call:
            return None
        if WC.CODEX_MODEL != model:
            raise RuntimeError(f"codex is set to {WC.CODEX_MODEL}, not {model}")
        wd = W.WORK / f"cues-{route(model)}" / col.name / f"{nums[0]:04d}-{nums[-1]:04d}"
        shutil.rmtree(wd, ignore_errors=True)
        wd.mkdir(parents=True)
        files = []
        for n, t in zip(nums, thumbs):
            shutil.copyfile(t, wd / W.fname(n))
            files.append(wd / W.fname(n))
        last = None
        for attempt in range(3):
            try:
                out = WC.call_codex(prompt, wd, files, subscription_only=True)
            except W.UsageLimit:
                _log(model, {"collection": col.name, "window": nums, "event": "usage-limit", "t": time.time()})
                raise
            except Exception as e:  # noqa: BLE001 - logged and retried with back-off
                last = e
                _log(model, {"collection": col.name, "window": nums, "event": "error", "attempt": attempt,
                             "error": str(e)[:400], "t": time.time()})
                time.sleep(30 * (attempt + 1) ** 2)
                continue
            rec = {"collection": col.name, "window": nums, "event": "call", "attempt": attempt, "model": mid,
                   "wall_s": round(out["_wall_s"], 1), "t": time.time()}
            if out.get("_usage"):
                rec["usage"] = out["_usage"]
            try:
                parsed = W.parse_answer(out.get("result") or "", nums)
            except W.ParseError as e:
                last = e
                rec.update(event="parse-failure", error=str(e)[:300])
                _log(model, rec)
                continue
            _log(model, rec)
            rc.put(key, {"result": out["result"], "model": mid, "wall_s": out["_wall_s"]})
            shutil.rmtree(wd, ignore_errors=True)
            return parsed
        raise RuntimeError(f"{col.name} {nums}: gave up after 3 attempts: {last}")
    return judge_window


def jobs(boxes):
    import method_window as W
    return [(c, a, b) for n in boxes for c in [data.load(n, with_exif=False)] for a, b in W.windows(len(c.pages))]


def missing(model, boxes):
    jw = judge(model)
    return [(c.name, a, b) for c, a, b in jobs(boxes) if jw(c, a, b) is None]


def require_subscription():
    WC = wc()
    env = {k: v for k, v in os.environ.items() if k not in {"OPENAI_API_KEY", "OPENAI_BASE_URL"}
           and (not k.startswith("CODEX_") or k == "CODEX_HOME")}
    auth = subprocess.run([WC.CODEX_BIN, "login", "status"], env=env, capture_output=True, text=True, timeout=30)
    if auth.returncode or "Logged in using ChatGPT" not in auth.stdout + auth.stderr:
        raise SystemExit("A ChatGPT subscription login is required before collection.")


def collect(model, boxes):
    """method_window_cues.collect's loop (usage guard every six calls, a refusal stops the run) for this model."""
    WC = wc()
    require_subscription()
    WC.CODEX_MODEL = model
    jw = judge(model)
    todo = [j for j in jobs(boxes) if jw(*j) is None]
    print(f"{route(model)}: {len(todo)} windows to call on {list(boxes)}", flush=True)
    import concurrent.futures as cf
    import method_window as W
    stop, done, t0 = threading.Event(), [0], time.time()

    def work(job, delay):
        time.sleep(delay)
        if stop.is_set():
            return
        if done[0] % 6 == 0 and (u := WC.used_pct("codex")) >= WC.GUARD["codex"]:
            stop.set()
            print(f"USAGE GUARD: Codex window {u}% >= {WC.GUARD['codex']}%, stopping", flush=True)
            return
        col, a, b = job
        try:
            jw(col, a, b, allow_call=True)
        except W.UsageLimit as e:
            stop.set()
            print(f"USAGE LIMIT, stopping: {str(e)[:300]}", flush=True)
            return
        except Exception as e:  # noqa: BLE001
            print(f"FAILED {col.name} {col.pages[a].n}-{col.pages[b - 1].n}: {str(e)[:200]}", flush=True)
            return
        done[0] += 1
        print(f"[{done[0]}/{len(todo)} {time.time() - t0:.0f}s] {col.name} {col.pages[a].n}-{col.pages[b - 1].n}",
              flush=True)

    with cf.ThreadPoolExecutor(WC.CONCURRENCY) as ex:
        futs = [ex.submit(work, j, WC.STAGGER_S * k if k < WC.CONCURRENCY else 0) for k, j in enumerate(todo)]
        for f in cf.as_completed(futs):
            f.result()
    left = len(missing(model, boxes))
    print(f"{route(model)}: {left} windows still without an answer", flush=True)
    return left


# --- scoring (no calls) ---------------------------------------------------------------------------

def _options():
    import ensemble as E
    import options as O
    E.BAR = json.loads((RESULTS / "options.json").read_text())["bar_after_review"]
    return E, O


def boxes(o_judge, names, codes):
    E, O = _options()
    original = O.OPENAI_JUDGE
    O.OPENAI_JUDGE = o_judge
    try:
        return {n: E.Box(data.load(n, with_exif=False), codes) for n in names}
    finally:
        O.OPENAI_JUDGE = original


def confident_share(o_judge, names):
    """Share of the voter's gap answers at confidence >= 0.99, and their count."""
    b = boxes(o_judge, names, "O")
    return confidence_counts([conf for x in b.values() for _d, conf in x.v["O"].values()])


def confidence_counts(confidences):
    high = sum(c >= 0.99 for c in confidences)
    return {"answers": len(confidences), "at_or_above_0.99": high, "share": high / len(confidences)}


def confidence_before_combining(o_judge, names):
    confidences = []
    for col, start, end in jobs(names):
        reply = o_judge(col, start, end, allow_call=False)
        if reply is None:
            raise SystemExit(f"Missing a cached confidence answer on {col.name}.")
        window = col.pages[start:end]
        confidences.extend(reply["boundaries"][a.n]["confidence"] for a, b in zip(window, window[1:])
                           if a.label not in data.PHOTO_LABELS and b.label not in data.PHOTO_LABELS)
    return confidence_counts(confidences)


def fit_rows(o_judge):
    """openai and mix on the development boxes: the level on all three, and held out per box (ensemble.loco)."""
    E, O = _options()
    dev = boxes(o_judge, DEV, "CO")
    out = {}
    with O.rule("min"):
        for row, S in ROWS.items():
            lo = E.loco(dev, S)
            out[row] = {"voters": list(S), "rule": "min", "level": E.fit_level(list(dev.values()), S),
                        "dev_levels_held_out": lo["levels"], "dev_held_out": O.figures(lo["pooled"]),
                        "dev_by_box": {r["name"]: O.figures(r) for r in lo["rows"]}, "dev_reached": lo["reached"]}
    return out


def cmd_selfcheck(_a):
    """The scoring path on the c1 caches must give the c1 freeze (options-frozen-openai.json: O 0.99, CO 0.85)."""
    import rescore
    rescore.no_network()
    fz = json.loads((RESULTS / "options-frozen-openai.json").read_text())["approaches"]
    got = fit_rows(wc().judge("codex"))
    for row in ROWS:
        print(f"{row}: c1 rebuilt {got[row]['level']}, frozen {fz[row]['level']}")
        if round(got[row]["level"], 6) != round(fz[row]["level"], 6):
            raise SystemExit(f"{row}: the scoring path does not rebuild the c1 level")
    print("c1 gpt-6.1-sol >= 0.99 on the development boxes:", confident_share(wc().judge("codex"), DEV))
    print("ok")


def codex_reading():
    r = subprocess.run(["bash", str(wc().USAGE_SH), "--codex-latest"], capture_output=True, text=True)
    return (r.stdout or r.stderr).strip()


def cmd_plan(_a):
    print(f"{MODEL}: uncached dev {len(missing(MODEL, DEV))}, test {len(missing(MODEL, TEST))}")
    print("chosen:", json.loads(CHOICE.read_text())["model"] if CHOICE.exists() else None,
          "| frozen:", FROZEN.exists(), "|", codex_reading())


def cmd_choose(_a):
    if CHOICE.exists():
        raise SystemExit(f"already chosen: {CHOICE.read_text()}")
    out = {"tag": TAG, "date": dt.date.today().isoformat(), "model": MODEL, "reasoning": wc().CODEX_EFFORT,
           "basis": "Published model capabilities and prior archival-image results, before any c3 answers. "
                    "The signed-in Codex catalog listed text, image and low effort for the three candidates.",
           "candidates": {
               "gpt-6.1-sol": "The current voter and historical c1 reference. Its saturated confidence makes it a "
                              "weaker choice for selective review.",
               "gpt-6.2-sol": "The current successor for multi-step work. Its low-effort OCR run on scanned archive "
                              "pages answered 95/96 owner pages and 150/150 public pages. Reading text and seeing "
                              "page layout together are prerequisites for the boundary task. The refit measures its "
                              "confidence separately.",
               "gpt-5.6-luna": "The faster legacy model. Through the Stanford gateway, c3 reached 95.2% gap "
                               "accuracy on the magazine that informed rule 10. Its c1 run on the five-box panel "
                               "needed about 86 test checks per 100 pages at the 98% target. That review load counts "
                               "against it for this five-box refit.",
           },
           "sources": ["https://developers.openai.com/api/docs/guides/model-selection",
                       "https://help.openai.com/en/articles/9624314-model-release-notes",
                       "https://help.openai.com/en/articles/20001354-gpt-6-and-other-models-in-chatgpt",
                       "gpt-subscription-ocr.md", "options.md", "seg-magazine-c1.md", "cheap-models.md"]}
    CHOICE.write_text(json.dumps(out, indent=1) + "\n")
    print(json.dumps(out, indent=1))


def chosen():
    if not CHOICE.exists():
        raise SystemExit("run `choose` first")
    return json.loads(CHOICE.read_text())["model"]


def cmd_measure_harness(_a):
    WC = wc()
    model = chosen()
    require_subscription()
    WC.CODEX_MODEL = model
    runs = []
    for _ in range(3):
        if WC.used_pct("codex") >= WC.GUARD["codex"]:
            raise SystemExit("Codex subscription usage guard reached.")
        with tempfile.TemporaryDirectory(prefix="seg-c3-harness-") as temp:
            out = WC.call_codex("Reply with the single word OK.", Path(temp), [], subscription_only=True)
        if not out["_usage"]:
            raise SystemExit("The Codex rollout did not report token usage.")
        runs.append(out["_usage"]["input_tokens"])
    choice = json.loads(CHOICE.read_text())
    choice["harness_input_tokens"] = {"runs": runs, "median": statistics.median(runs)}
    CHOICE.write_text(json.dumps(choice, indent=1) + "\n")
    print(choice["harness_input_tokens"])


def _committed(path):
    git = lambda *a: subprocess.run(["git", *a, "--", str(path)], cwd=RESULTS,  # noqa: E731
                                    capture_output=True, text=True)
    return bool(git("log", "-1", "--format=%H").stdout.strip()) and git("diff", "--quiet", "HEAD").returncode == 0


def frozen():
    if not FROZEN.exists() or not _committed(FROZEN):
        raise SystemExit(f"commit {FROZEN.name} before opening the test boxes")
    out = json.loads(FROZEN.read_text())
    if (out["model"], out["reasoning"], out["prompt"]) != (chosen(), wc().CODEX_EFFORT, "c3"):
        raise SystemExit("The frozen model, effort or prompt differs from the configured request.")
    return out


def cmd_collect(a):
    m = chosen()
    if a.boxes == "test":
        if REPORT.exists():
            raise SystemExit("The test boxes have already been scored.")
        frozen()
        names = TEST
    else:
        names = DEV
    if collect(m, names):
        raise SystemExit("Collection paused with unanswered windows. Resume from the cache.")


def cmd_freeze(_a):
    import rescore
    rescore.no_network()
    m = chosen()
    if FROZEN.exists() or any(r["collection"] in TEST for r in records(m)):
        raise SystemExit("The development freeze can only be written once, before test collection.")
    if left := missing(m, DEV):
        raise SystemExit(f"{len(left)} development windows without an answer")
    c3 = judge(m)
    rows = fit_rows(c3)
    out = {"tag": TAG, "date": dt.date.today().isoformat(), "model": m, "reasoning": wc().CODEX_EFFORT,
           "prompt": "c3", "dev_boxes": list(DEV), "dev_windows": len(jobs(DEV)),
           "bar": _options()[0].BAR, "levels": {r: rows[r]["level"] for r in ROWS}, "approaches": rows,
           "confidence": {"c1": confident_share(wc().judge("codex"), DEV), "c3": confident_share(c3, DEV)}}
    if any(v is None for v in out["levels"].values()):
        raise SystemExit(f"The development review target cannot be reached: {out['levels']}")
    FROZEN.write_text(json.dumps(out, indent=1) + "\n")
    print(json.dumps(out, indent=1))


def usage(model, calls, pages, harness):
    metered = [r["usage"] for r in calls if "usage" in r]
    if len(metered) != len(calls) or not metered:
        raise SystemExit("Missing Codex usage for a scored request.")
    per_1000 = 1000 / pages
    return {"model": model, "reasoning": wc().CODEX_EFFORT, "route": "codex exec, ChatGPT subscription",
            "boxes": sorted(DEV + TEST), "pages": pages, "calls": len(calls), "spent_usd": 0,
            "input_per_1000_pages": sum(u["input_tokens"] for u in metered) * per_1000,
            "cached_input_per_1000_pages": sum(u["cached_input_tokens"] for u in metered) * per_1000,
            "output_per_1000_pages": sum(u["output_tokens"] for u in metered) * per_1000,
            "reasoning_per_1000_pages": sum(u["reasoning_output_tokens"] for u in metered) * per_1000,
            "harness_input_per_call": harness,
            "input_excluding_harness_per_1000_pages":
                sum(max(0, u["input_tokens"] - harness) for u in metered) * per_1000,
            "how": "Codex session token totals include parse failures and reasoning. The list and batch cost "
                   "estimates subtract the median input of three one-word requests for the Codex harness."}


def replaced_c1(row):
    return {"prompt": "c1", "voters": [v.replace("prompt c3", "prompt c1") for v in row["voters"]],
            "level": row["level"], "rule": row["rule"], **row["figures"],
            "tokens_per_1000_pages": row["tokens_per_1000_pages"], "cost": row["cost"],
            **({"replaces": row["replaces"]} if "replaces" in row else {})}


def cmd_score(_a):
    import rescore
    rescore.no_network()
    if REPORT.exists():
        raise SystemExit(f"The test boxes are scored once. See {REPORT.name}.")
    fz = frozen()
    m = fz["model"]
    if left := missing(m, TEST):
        raise SystemExit(f"{len(left)} test windows without an answer")
    all_jobs = jobs(DEV + TEST)
    calls = [r for r in records(m) if r["event"] in ("call", "parse-failure")]
    completed = {(r["collection"], tuple(r["window"])) for r in calls if r["event"] == "call"}
    expected = {(c.name, tuple(p.n for p in c.pages[a:b])) for c, a, b in all_jobs}
    if completed != expected or len(completed) != 310:
        raise SystemExit("The log does not cover the frozen five-box panel of 310 windows.")
    E, O = _options()
    if E.BAR != fz["bar"]:
        raise SystemExit("The review target changed after the development freeze.")
    opts = json.loads(O.OUT_JSON.read_text())
    previous = {a["id"]: a for a in opts["approaches"]}
    choice = json.loads(CHOICE.read_text())
    pages = sum(len(data.load(n, with_exif=False).pages) for n in DEV + TEST)
    use = {"O": usage(m, calls, pages, choice["harness_input_tokens"]["median"]),
           "C": previous["mix"]["tokens_per_1000_pages"]["C"]}
    c1 = wc().judge("codex")
    c3 = judge(m)
    confidence = {"development": fz["confidence"],
                  "test": {"c1": confident_share(c1, TEST), "c3": confident_share(c3, TEST)}}
    raw_confidence = {key: {"c1": confidence_before_combining(c1, names),
                            "c3": confidence_before_combining(c3, names)}
                      for key, names in (("development", DEV), ("test", TEST))}
    test = boxes(c3, TEST, "CO")
    voter = f"window-openai (OpenAI {m} through Codex, reasoning {fz['reasoning']}, prompt c3)"
    updated = {}
    for row_id, refit in fz["approaches"].items():
        if refit["level"] != fz["levels"][row_id]:
            raise SystemExit(f"{row_id}: inconsistent frozen level")
        row = O.approach_entry(row_id, refit, test, use, refit["dev_held_out"])
        row["voters"] = [voter if c == "O" else O.VOTER_NAMES[c] for c in refit["voters"]]
        updated[row_id] = {**row, "replaces": replaced_c1(previous[row_id])}
    out = {"tag": TAG, "date": dt.date.today().isoformat(), "model": m, "reasoning": fz["reasoning"],
           "bar": fz["bar"], "freeze": FROZEN.name, "model_choice": CHOICE.name,
           "dev_windows": fz["dev_windows"], "test_windows": len(jobs(TEST)),
           "photographed_pages": pages, "call_attempts": len(calls), "invalid": sum(r["event"] != "call" for r in calls),
           "median_window_seconds": statistics.median(r["wall_s"] for r in calls if r["event"] == "call"),
           "spent_usd": 0, "development": fz["approaches"], "approaches": updated,
           "confidence": confidence, "confidence_before_combining": raw_confidence}
    temp = REPORT.with_suffix(".tmp")
    temp.write_text(json.dumps(out, indent=1) + "\n")
    temp.replace(REPORT)
    cmd_render(_a)


def cmd_render(_a):
    _, O = _options()
    out = json.loads(REPORT.read_text())
    choice = json.loads(CHOICE.read_text())
    opts = json.loads(O.OUT_JSON.read_text())
    opts["approaches"] = [out["approaches"].get(a["id"], a) for a in opts["approaches"]]
    opts["c3_refit"].update(rows=["glm", "local", *ROWS], not_refit=[])
    opts["c3_refit"].pop("why_not", None)
    opts["c3_refit"]["chatgpt"] = {"date": out["date"], "item": TAG, "model": out["model"], "freeze": out["freeze"],
                                   "result": REPORT.with_suffix(".md").name}
    md = render(out, choice)
    REPORT.with_suffix(".md").write_text(md)
    O.OUT_JSON.write_text(json.dumps(opts, indent=1) + "\n")
    O.render(opts)
    print(md)


def render(out, choice):
    import ensemble as E
    import options as O
    import seg_card
    from seg_magazine_c3_refit import _row

    hdr = ["| | pages exact, no checking | checks per 100 pages | pages exact after checking | unflagged errors | "
           "per 500 pages |", "|---|---:|---:|---:|---:|---:|"]
    lines = ["# ChatGPT and the Claude–ChatGPT mix refit on prompt c3", "",
             f"GPT-6.2 Sol ran at low reasoning effort through the signed-in Codex CLI. The refit used "
             f"{out['dev_windows']} windows from Dean, Deaver and Herrnstein to set the review levels. "
             f"The levels were committed before collecting {out['test_windows']} windows from "
             f"Stanton and RG165. The two test boxes were scored once at those levels. The mix adds Claude Sonnet "
             "5.5's cached w1 answers and sends a gap to review whenever the voters disagree or the lowest "
             f"confidence is at or below the level. The refit cost $0 in additional charges. "
             f"[Frozen levels]({out['freeze']}).", "",
             "## Model choice", "",
             "The signed-in Codex catalog listed image input and low effort for all three candidates. "
             "GPT-6.2 Sol was selected before collection on the strength of its image support, OpenAI's current "
             "guidance for multi-step work, and its prior archival-image OCR run. The choice used those existing "
             "results and the records below. The benchmark measures a single c3 subscription arm.", ""]
    lines += [f"- **{model}.** {reason}" for model, reason in choice["candidates"].items()]
    lines += ["", "[Model selection record](seg-magazine-c3-chatgpt-model.json), "
              "[OpenAI model guide](https://developers.openai.com/api/docs/guides/model-selection), "
              "[Sol OCR results](gpt-subscription-ocr.md), [Luna magazine results](seg-magazine-c1.md), "
              "[Luna five-box results](cheap-models.md).", "",
              "## Confidence and checking workload", "",
              "Share of confidence values at or above 0.99 for gaps between document pages. The review rule uses "
              "the confidence after combining overlapping windows.", "",
              "| Boxes and confidence values | GPT-6.1 Sol c1 | GPT-6.2 Sol c3 |", "|---|---:|---:|"]
    def share(entry):
        return f"{entry['share']:.1%} ({entry['at_or_above_0.99']}/{entry['answers']})"

    for split, v in out["confidence"].items():
        raw = out["confidence_before_combining"][split]
        lines.append(f"| {split.title()}, each window's answers | {share(raw['c1'])} | {share(raw['c3'])} |")
        lines.append(f"| {split.title()}, one combined answer per gap | {share(v['c1'])} | {share(v['c3'])} |")
    openai = out["approaches"]["openai"]
    now, old = openai["figures"]["test"], openai["replaces"]["test"]
    test_conf = out["confidence"]["test"]
    delta = test_conf["c3"]["share"] - test_conf["c1"]["share"]
    concentration = ("GPT-6.2 Sol still concentrated its confidence at the top of the scale on the test boxes."
                     if delta >= 0 else
                     "GPT-6.2 Sol's confidence concentration eased on the test boxes and increased on development.")
    lines += ["", f"The historical audit reported 90.3% at or above 0.99 and 79.1 checks per 100 pages. "
              f"On the matching test boxes the c3 share changed by {delta * 100:+.1f} percentage points. "
              f"{concentration} "
              f"At the frozen level of {E.lv(openai['level'])}, c3 needed {now['flagged_per_100_pages']:.1f} checks "
              f"per 100 pages against {old['flagged_per_100_pages']:.1f} for c1, reaching "
              f"{now['pages_exact_after_review']:.1%} after ideal checking against "
              f"{old['pages_exact_after_review']:.1%}. Both comparisons change the model and prompt rule 10.", ""]
    if openai["level"] == openai["replaces"]["level"] == 0.99:
        old_on_cutoff = test_conf["c1"]["at_or_above_0.99"] - (old["gaps"] - old["flagged"])
        new_on_cutoff = test_conf["c3"]["at_or_above_0.99"] - (now["gaps"] - now["flagged"])
        lines += [f"Exactly 0.99 occurred on {old_on_cutoff} combined test gaps in c1 and {new_on_cutoff} in c3. "
                  "Those gaps contribute to the high-confidence share and still go to review. Gaps above 0.99 "
                  "are accepted without a check.", ""]
    for row_id, row in out["approaches"].items():
        dev, fig, c1 = out["development"][row_id], row["figures"], row["replaces"]
        lines += [f"## {row['label']}", "",
                  f"Frozen level **{E.lv(row['level'])}**, previously {E.lv(c1['level'])}. In development, "
                  f"{dev['dev_reached']} of 3 held-out boxes reached the {out['bar']:.0%} target. "
                  + ", ".join(f"{n} {E.lv(v)}" for n, v in dev["dev_levels_held_out"].items()) + ".", ""]
        lines += hdr + [_row("c3 with each development box held out", fig["dev_held_out"]),
                        _row("c1 development reference", c1["dev_held_out"])]
        lines += ["", "Stanton and RG165 at the frozen levels.", ""] + hdr
        lines += [_row("c3 pooled", fig["test"]), *(_row(n, v) for n, v in fig["test_by_box"].items()),
                  _row("c1 pooled", c1["test"]), ""]
    lines += O.support_note({row["label"]: row["figures"]["test"] for row in out["approaches"].values()})
    use = openai["tokens_per_1000_pages"]["O"]
    lines += ["", "## Subscription usage", "",
              f"{out['call_attempts']} metered window replies included {out['invalid']} that were retried after a "
              f"parse failure. All {out['dev_windows'] + out['test_windows']} windows have valid replies. "
              f"Median successful request time was {out['median_window_seconds']:.1f} seconds. Over "
              f"{out['photographed_pages']} photos, Codex reported "
              f"{use['input_per_1000_pages'] * out['photographed_pages'] / 1000:,.0f} input tokens including cached "
              f"input, and {use['output_per_1000_pages'] * out['photographed_pages'] / 1000:,.0f} output tokens. "
              f"The three text-only harness probes had a median of {use['harness_input_per_call']:,} input tokens. "
              "The API figures are list and batch estimates based on the subscription "
              "token counts with that harness estimate deducted. Claude's existing token estimate is reused for "
              "the mix. [Cost comparison](options.md), [OpenAI pricing](https://developers.openai.com/api/docs/pricing).", ""]
    lines += seg_card.card(
        truth="Owner-ruled boxes and truth photo labels. The two unresolved RG165 gaps exclude five document pages "
              "from exactness. The voters did not draft the labels.",
        selection="The five boxes, 310 windows and development/test split from options.py. The model was chosen "
                  "before c3 collection and the levels were fixed using development boxes only.",
        comparison="Same seven-page windows at stride three, with thumbnails and cached Vision text for ChatGPT. "
                   "The historical comparison changes both GPT model and prompt rule 10. The mix reuses the same "
                   "Claude w1 answers and the same minimum-confidence rule.",
        noise="One run per window. Paired document-resampling intervals are in seg-pair-ties.md. They describe "
              "uncertainty from the document sample. The project has no measured ChatGPT rerun floor.",
        scope="The test boxes chiefly contain ordinary archival documents. These figures estimate their review "
              "workload under the article-within-issue prompt. The Illustrated Review supplies separate evidence "
              "for the prompt on a magazine, using other models.")
    return "\n".join(lines).rstrip() + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for c in ("selfcheck", "plan", "choose", "measure-harness", "freeze", "score", "render"):
        sub.add_parser(c)
    sub.add_parser("collect").add_argument("boxes", choices=("dev", "test"))
    a = ap.parse_args()
    {"selfcheck": cmd_selfcheck, "plan": cmd_plan, "choose": cmd_choose, "measure-harness": cmd_measure_harness,
     "collect": cmd_collect,
     "freeze": cmd_freeze, "score": cmd_score, "render": cmd_render}[a.cmd](a)


if __name__ == "__main__":
    main()
