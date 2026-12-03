#!/usr/bin/env python3
"""W47.wh-seg-magazine-c3-chatgpt: the ChatGPT window voter and the Claude-and-ChatGPT mix refit on prompt c3.

  python seg_magazine_c3_chatgpt.py selfcheck          # no calls: the c1 levels rebuilt from the c1 caches
  python seg_magazine_c3_chatgpt.py plan               # uncached windows per candidate, the Codex reading
  python seg_magazine_c3_chatgpt.py pilot MODEL        # c3 on Deaver alone through `codex exec MODEL`
  python seg_magazine_c3_chatgpt.py choose             # the pilot's rule (below) -> ...-model.json
  python seg_magazine_c3_chatgpt.py collect dev        # the chosen model on Dean, Deaver, Herrnstein
  python seg_magazine_c3_chatgpt.py freeze             # the openai and mix levels, fitted on the development boxes
  python seg_magazine_c3_chatgpt.py collect test       # Stanton + RG165, refused before the freeze is committed
  python seg_magazine_c3_chatgpt.py score              # options.json's openai and mix rows ->
                                                       # segbench-results/seg-magazine-c3-chatgpt.{json,md}
  (uv run --no-project --with numpy --with scipy python ...: method_features needs numpy)

Owner, 2026-12-02 walkthrough (W47.wh-seg-magazine-c3-chatgpt-owner-ok, option a): Codex on the ChatGPT subscription
for this one refit, $0 real money; the GPT model chosen on merit (gpt-6.1-sol, the app's voter, is one candidate
among current ones), with an explicit check of gpt-6.1-sol's verbalized-confidence collapse on c1 (90.3% of answers
at >= 0.99, so 79.1 checks per 100 pages at its level 0.99).

THE STEPS, fixed before any answer:
- The request is the app's: method_window_cues' codex text with rule 10 on c3 (seg_magazine_c3_refit.c3_prompt),
  reasoning low, images attached with -i, read-only sandbox. Each model has its own cache and call log
  (`window-cues-codex-<model>-c3`).
- MODEL PILOT, on Deaver only (a development box; the test boxes play no part in the choice). Candidates:
  gpt-6.1-sol (the app's voter), gpt-6.2-sol (Codex's current default), gpt-6.1-terra (listed for visual
  understanding) and gpt-6.2-astra (listed as the most capable). The rule: the model whose answers need the fewest
  checks per 100 pages at the lowest level that brings Deaver to the 98% bar after checking; a model that cannot
  reach the bar is out; within 3 checks per 100 pages (the rerun floor) the one with fewer Codex tokens a window.
  The share of answers at >= 0.99 is reported beside it, against gpt-6.1-sol's c1 share on the same windows.
- The chosen model on all three development boxes; `freeze` fits the openai level (voter O alone) and the mix level
  (C, window-claude's cached w1 answers, with O; rule min), as options.py's report-openai did on c1, on options.json's
  98% bar, and writes them before any test-box call. `collect test` refuses until the freeze is committed.
- The test boxes are scored once at the frozen levels with options.py's figures; those replace the openai and mix
  rows' figures, the c1 ones kept as `replaces`, their figures note dropped. Nothing is chosen on the test boxes.
Money: none. Plan usage: about 41k Codex tokens a window on c1 (harness included); the pilot is 51 windows a model.
The usage guard is method_window_cues' (stop at 100% of the Codex window; a refusal stops the run). Owner images and
text go only to Codex and the caches, never into git (the repo is public).
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import shutil
import subprocess
import sys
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
CANDIDATES = ("gpt-6.1-sol", "gpt-6.2-sol", "gpt-6.1-terra", "gpt-6.2-astra")
PILOT_BOX = "Deaver"
FLOOR = 3.0   # checks per 100 pages inside which two models tie (seg-boxes-score.md's rerun floor)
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
                out = WC.call_codex(prompt, wd, files)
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


def collect(model, boxes):
    """method_window_cues.collect's loop (usage guard every six calls, a refusal stops the run) for this model."""
    WC = wc()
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

def _options(o_judge):
    """options.py with its voter O on `o_judge` and E.BAR on options.json's bar."""
    import ensemble as E
    import options as O
    O.OPENAI_JUDGE = o_judge
    E.BAR = json.loads((RESULTS / "options.json").read_text())["bar_after_review"]
    return E, O


def boxes(o_judge, names, codes):
    E, _ = _options(o_judge)
    return {n: E.Box(data.load(n), codes) for n in names}


def confident_share(o_judge, names):
    """Share of the voter's gap answers at confidence >= 0.99, and their count."""
    b = boxes(o_judge, names, "O")
    cs = [conf for x in b.values() for _d, conf in x.v["O"].values()]
    return {"answers": len(cs), "at_or_above_0.99": sum(c >= 0.99 for c in cs),
            "share": sum(c >= 0.99 for c in cs) / max(1, len(cs))}


def pilot_figures(o_judge):
    E, O = _options(o_judge)
    b = boxes(o_judge, (PILOT_BOX,), "O")[PILOT_BOX]
    with O.rule("min"):
        v = E.fit_level([b], ("O",))
        r = E.evaluate(b, ("O",), 2.0 if v is None else v)
    return {"level": v, "reaches_bar": v is not None, **O.figures(r)}


def tokens_per_window(model, names):
    recs = [r for r in records(model) if r.get("usage") and r.get("collection") in names]
    return sum(r["usage"]["input_tokens"] + r["usage"]["output_tokens"] for r in recs) / max(1, len(recs))


def fit_rows(o_judge):
    """openai and mix on the development boxes: the level on all three, and held out per box (ensemble.loco)."""
    E, O = _options(o_judge)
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
    for m in CANDIDATES:
        print(f"{m}: uncached {PILOT_BOX} {len(missing(m, (PILOT_BOX,)))}, dev {len(missing(m, DEV))}, "
              f"test {len(missing(m, TEST))}")
    print("chosen:", json.loads(CHOICE.read_text())["model"] if CHOICE.exists() else None,
          "| frozen:", FROZEN.exists(), "|", codex_reading())


def cmd_pilot(a):
    if a.model not in CANDIDATES:
        raise SystemExit(f"not a candidate: {a.model}")
    if CHOICE.exists():
        raise SystemExit(f"the model is already chosen ({CHOICE.name})")
    collect(a.model, (PILOT_BOX,))


def cmd_choose(_a):
    import rescore
    rescore.no_network()
    if CHOICE.exists():
        raise SystemExit(f"already chosen: {CHOICE.read_text()}")
    rows = {}
    for m in CANDIDATES:
        if missing(m, (PILOT_BOX,)):
            raise SystemExit(f"{m}: the pilot on {PILOT_BOX} is not complete")
        rows[m] = {**pilot_figures(judge(m)), "confident": confident_share(judge(m), (PILOT_BOX,)),
                   "codex_tokens_per_window": tokens_per_window(m, (PILOT_BOX,))}
    rows["gpt-6.1-sol c1 (reference)"] = {**pilot_figures(wc().judge("codex")),
                                          "confident": confident_share(wc().judge("codex"), (PILOT_BOX,))}
    ok = [m for m in CANDIDATES if rows[m]["reaches_bar"]]
    if not ok:
        raise SystemExit("no candidate reaches the bar on the pilot box")
    best = min(rows[m]["flagged_per_100_pages"] for m in ok)
    near = [m for m in ok if rows[m]["flagged_per_100_pages"] <= best + FLOOR]
    model = min(near, key=lambda m: rows[m]["codex_tokens_per_window"])
    out = {"tag": TAG, "date": dt.date.today().isoformat(), "box": PILOT_BOX, "rule":
           f"fewest checks per 100 pages at the lowest level reaching the bar; within {FLOOR} of the best, fewest "
           "Codex tokens a window", "model": model, "candidates": rows}
    CHOICE.write_text(json.dumps(out, indent=1) + "\n")
    print(json.dumps(out, indent=1))


def chosen():
    if not CHOICE.exists():
        raise SystemExit("run the pilot and `choose` first")
    return json.loads(CHOICE.read_text())["model"]


def _committed(path):
    git = lambda *a: subprocess.run(["git", *a, "--", str(path)], cwd=RESULTS,  # noqa: E731
                                    capture_output=True, text=True)
    return bool(git("log", "-1", "--format=%H").stdout.strip()) and git("diff", "--quiet", "HEAD").returncode == 0


def cmd_collect(a):
    m = chosen()
    if a.boxes == "test":
        if not FROZEN.exists() or not _committed(FROZEN):
            raise SystemExit(f"commit {FROZEN.name} before the test calls, so the history shows the order")
        names = TEST
    else:
        names = DEV
    collect(m, names)


def cmd_freeze(_a):
    import rescore
    rescore.no_network()
    m = chosen()
    if missing(m, DEV):
        raise SystemExit(f"{len(missing(m, DEV))} development windows without an answer")
    f = fit_rows(judge(m))
    out = {"tag": TAG, "date": dt.date.today().isoformat(), "model": m, "reasoning": wc().CODEX_EFFORT,
           "prompt": "c3", "levels": {r: f[r]["level"] for r in ROWS}}
    if any(v is None or not 0 < v < 2 for v in out["levels"].values()):
        raise SystemExit(f"no usable level: {out['levels']}")
    FROZEN.write_text(json.dumps(out, indent=1) + "\n")
    print(json.dumps(out, indent=1))


def cmd_score(_a):
    raise SystemExit("score: written once the freeze exists (see execution-plans/items/W47.wh-seg-magazine-c3-chatgpt.md)")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for c in ("selfcheck", "plan", "choose", "freeze", "score"):
        sub.add_parser(c)
    sub.add_parser("pilot").add_argument("model")
    sub.add_parser("collect").add_argument("boxes", choices=("dev", "test"))
    a = ap.parse_args()
    {"selfcheck": cmd_selfcheck, "plan": cmd_plan, "pilot": cmd_pilot, "choose": cmd_choose, "collect": cmd_collect,
     "freeze": cmd_freeze, "score": cmd_score}[a.cmd](a)


if __name__ == "__main__":
    main()
