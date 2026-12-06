#!/usr/bin/env python3
"""W47.wh-seg-magazine-c3-refit: the GLM-5.3 Flash and Mac 2B window voters' levels and figures refit on prompt c3.

  python3 seg_magazine_c3_refit.py plan                     # windows, cached answers, the OpenRouter estimate (no calls)
  heavy-run.py run -- <lab venv>/bin/python seg_magazine_c3_refit.py collect-local dev    # the 2B on this Mac, $0
  <uv python> seg_magazine_c3_refit.py collect-glm dev      # GLM through OpenRouter (paid, capped)
  <uv python> seg_magazine_c3_refit.py freeze               # each voter's level, fitted on the development boxes
  ... collect-local test / collect-glm test                 # the locked test boxes, refused before the freeze
  <uv python> seg_magazine_c3_refit.py score                # options.json's glm and local rows ->
                                                            # segbench-results/seg-magazine-c3-refit.{json,md}

Owner, 2026-12-01 walkthrough (call 13): the ChatGPT, GLM and local 2B voters send c3 (W47.wh-seg-magazine-c3-apply),
c1 with rule 10 replaced by `magazine_rule.RULE10_G2`. This item does for two of them what seg_magazine_rule_app.py
did for Gemini's g2. The third, gpt-6.1-sol through Codex, is a plan route the gateway does not serve; it waits for
the owner (W47.wh-seg-magazine-c3-chatgpt-owner-ok), and its row and the mix row keep their figures note.

THE STEPS, fixed before any answer:
- Each voter's own request, unchanged but for rule 10 (`c3_prompt`, asserted to change exactly that one rule):
  GLM as `method_openrouter`'s `glm5.3-flash` (OpenRouter, Z.AI fp8 pinned, reasoning minimal, 1600 px), the app's
  route; the 2B as `method_local`'s `seg-2b-8bit` (the shipped 8-bit MLX build on this Mac, thinking off, 1024 px),
  the app's build. Their own caches and call logs (`glm5.3-flash-c3`, `seg-2b-8bit-c3`).
- The development boxes (Dean, Deaver, Herrnstein) first. The level is fitted as option_glm fits it (ensemble.fit_level
  on all three, rule min, options.json's 98% bar); the held-out rows use the level fitted on the other two
  (ensemble.loco). `freeze` writes those levels before any test-box call; the test commands refuse without it.
- The test boxes (Stanton + RG165) are scored once at the frozen level with options.py's figures, and those replace
  the rows' figures, the c1 ones kept as `replaces`. Nothing is chosen on the test boxes.
- c1 beside c3 at no cost, from the cached answers: GLM's on all five boxes (the row it replaces), the 2B's 8-bit
  Mac answers on the development boxes (its test-box c1 figures are the FarmShare bf16 run's).
Money: OpenRouter on the owner's personal key is real money. c1's 313 logged five-box calls cost $1.06, so c3 is
about $1.1; CAP stops the run at $2.00, inside the $7 rule. Owner images and text go only to OpenRouter and the
caches, never into git (the repo is public).
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
import datetime as dt
import json
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import data  # noqa: E402

TAG = "W47.wh-seg-magazine-c3-refit"
RESULTS = HERE.parent.parent / "segbench-results"
FROZEN = RESULTS / "seg-magazine-c3-refit-frozen.json"
CAP = 2.00
DEV, TEST = tuple(data.DEV), tuple(data.TEST)
GLM_C1, GLM = "glm5.3-flash", "glm5.3-flash-c3"
LOCAL_C1, LOCAL = "seg-2b-8bit", "seg-2b-8bit-c3"
ROW = {"glm": GLM, "local": LOCAL}
LABEL = {GLM: "GLM-5.3 Flash (OpenRouter, Z.AI fp8, reasoning minimal)", LOCAL: "Mac 2B (8-bit MLX)"}


def c3_prompt(prompt: str) -> str:
    from magazine_rule import RULE10_G1, RULE10_G2
    if prompt.count(RULE10_G1) != 1:
        raise RuntimeError("the c1 request no longer carries rule 10 exactly once")
    return prompt.replace(RULE10_G1, RULE10_G2)


@contextmanager
def c3():
    """method_local and method_openrouter with the c3 keys registered and their shared request on c3 for those keys
    only. `method_local.request` builds both voters' prompts (method_window_cues' codex text, c1); a judge or collect
    for a c3 key calls it inside `on(key)`."""
    import method_local as L
    import method_openrouter as M
    orig = L.request
    L.MODELS[LOCAL] = (L.MODELS[LOCAL_C1][0], L.MODELS[LOCAL_C1][1] + ", prompt c3")
    M.CHEAP[GLM] = M.CHEAP[GLM_C1]
    try:
        yield L, M, orig
    finally:
        L.request = orig
        L.MODELS.pop(LOCAL, None)
        M.CHEAP.pop(GLM, None)


def on_c3(L, orig):
    def request(col, a, b):
        prompt, thumbs, nums = orig(col, a, b)
        return c3_prompt(prompt), thumbs, nums
    L.request = request


def judge(key):
    """The cached-answer judge for any of the four keys (None for a window never asked)."""
    with c3() as (L, M, orig):
        jw = L.judge(key) if key.startswith("seg-") else M.judge(key)
        c3key = key in (GLM, LOCAL)

    def judge_window(col, a, b, allow_call=False):
        with c3() as (L2, _, orig2):
            if c3key:
                on_c3(L2, orig2)
            return jw(col, a, b)
    return judge_window


def jobs(boxes):
    import method_window as W
    return [(c, a, b) for n in boxes for c in [data.load(n, with_exif=False)] for a, b in W.windows(len(c.pages))]


def missing(key, boxes):
    jw = judge(key)
    return [(c.name, a, b) for c, a, b in jobs(boxes) if jw(c, a, b) is None]


def boxes_of(which):
    if which == "dev":
        return DEV
    if not FROZEN.exists():
        raise SystemExit(f"the test boxes are refused until `freeze` has written {FROZEN.name}")
    return TEST


def glm_records():
    import method_openrouter as M
    return M.records(GLM)


def glm_spent():
    return sum(r.get("cost") or 0 for r in glm_records())


def cmd_plan(_a):
    for key in (GLM, LOCAL, GLM_C1, LOCAL_C1):
        print(f"{key}: uncached dev {len(missing(key, DEV))}, test {len(missing(key, TEST))}")
    todo = len(missing(GLM, DEV + TEST))
    print(f"GLM c3: spent ${glm_spent():.4f} of ${CAP:.2f}; about ${0.00341 * todo:.2f} to go at c1's $0.00341 a "
          f"window; frozen: {FROZEN.exists()}")


def cmd_collect_local(a):
    names = boxes_of(a.boxes)
    with c3() as (L, _, orig):
        on_c3(L, orig)
        L.collect(LOCAL, None, frozen_collections=[data.load(n, with_exif=False) for n in names])


def cmd_collect_glm(a):
    names = boxes_of(a.boxes)
    import seg_magazine_c1 as C1
    import method_window as W
    C1.openrouter_key()
    C1.provider_up()
    with c3() as (L, M, orig):
        on_c3(L, orig)
        # method_openrouter.collect, with this item's own ledger and cap: its spend is GLM c3's log alone.
        models_of, cap_of, refuse = M.models_of, M.cap_of, W.refuse_test
        M.models_of = lambda k: {GLM: M.CHEAP[GLM]} if k == GLM else models_of(k)
        M.cap_of = lambda k: CAP if k == GLM else cap_of(k)
        W.refuse_test = lambda n: None if FROZEN.exists() or set(n) <= set(DEV) else refuse(n)
        try:
            M.collect(GLM, list(names))
        finally:
            M.models_of, M.cap_of, W.refuse_test = models_of, cap_of, refuse
    print(f"GLM c3 spent ${glm_spent():.4f} of ${CAP:.2f}")


# --- scoring --------------------------------------------------------------------------------------

def box(name, key):
    import ensemble as E
    import method_window as W
    col = data.load(name, with_exif=False)
    b = E.Box(col, "")
    b.v = {"V": E._from_bounds(col, W.assemble(col, W.combine(col, judge(key)), True))}
    return b


@contextmanager
def scoring():
    import ensemble as E
    import options as O
    bar0 = E.BAR
    E.BAR = json.loads((RESULTS / "options.json").read_text())["bar_after_review"]
    try:
        with O.rule("min"):
            yield E, O
    finally:
        E.BAR = bar0


def fit(key):
    with scoring() as (E, O):
        dev = {n: box(n, key) for n in DEV}
        lo = E.loco(dev, ("V",))
        return {"level": E.fit_level(list(dev.values()), ("V",)), "dev_levels_held_out": lo["levels"],
                "dev_held_out": O.figures(lo["pooled"]), "dev_by_box": {r["name"]: O.figures(r) for r in lo["rows"]},
                "dev_reached": lo["reached"]}


def cmd_freeze(_a):
    import rescore
    rescore.no_network()
    gaps = {k: missing(k, DEV) for k in (GLM, LOCAL)}
    if any(gaps.values()):
        raise SystemExit(f"development windows without an answer: { {k: len(v) for k, v in gaps.items()} }")
    out = {"tag": TAG, "date": dt.date.today().isoformat(), "rule": "min",
           "levels": {k: fit(k)["level"] for k in (GLM, LOCAL)}}
    if any(v is None or not 0 < v < 1 for v in out["levels"].values()):
        raise SystemExit(f"no usable level: {out['levels']}")
    FROZEN.write_text(json.dumps(out, indent=1) + "\n")
    print(json.dumps(out, indent=1))


def test_figures(key, level):
    with scoring() as (E, O):
        per = [E.evaluate(box(n, key), ("V",), level) | {"name": n} for n in TEST]
        return {"test": O.figures(E.pooled(per)), "test_by_box": {r["name"]: O.figures(r) for r in per}}


def failed_windows(recs):
    """Windows whose last attempt did not parse: each votes 0.5 "new" on its gaps (method_local.neutral)."""
    last = {}
    for r in recs:
        last[(r["collection"], tuple(r["window"]))] = r
    return sum(r.get("event") != "ok" for r in last.values())


def tokens(recs, pages):
    return (1000 * sum(r.get("prompt_tokens") or 0 for r in recs) / pages,
            1000 * sum(r.get("gen_tokens") or 0 for r in recs) / pages)


def new_row(old, key, level, figs, dev_held, recs, pages):
    if old.get("replaces"):   # a rerun: rebuild the c1 row this item replaced from its own record
        r = old["replaces"]
        old = {**old, "level": r["level"],
               "figures": {"test": r["test"], "test_by_box": r["test_by_box"], "dev_held_out": r["dev_held_out"]}}
    row = {k: v for k, v in old.items() if k not in ("figures_note", "replaces")}
    row.update(level=level, figures={**figs, "dev_held_out": dev_held},
               replaces={"prompt": "c1", "level": old["level"], "test": old["figures"]["test"],
                         "test_by_box": old["figures"]["test_by_box"],
                         "dev_held_out": old["figures"]["dev_held_out"]})
    code = next(iter(row["tokens_per_1000_pages"]))
    tin, tout = tokens(recs, pages)
    t = {**row["tokens_per_1000_pages"][code], "boxes": sorted(DEV + TEST), "pages": pages, "calls": len(recs),
         "input_per_1000_pages": tin, "output_per_1000_pages": tout}
    if key == GLM:
        t["spent_usd"] = sum(r.get("cost") or 0 for r in recs)
        t["how"] = "the usage OpenRouter returned on every logged c3 call, retries and parse failures included"
        price = row["cost"]["per_model"][code]["prices_usd_per_mtok"]
        usd = (tin * price["in"] + tout * price["out"]) / 1e6
        row["cost"]["per_model"][code]["list_usd_per_1000_pages"] = usd
        row["cost"]["total"]["list_usd_per_1000_pages"] = usd
        row["note"] = (row["note"].split(" Refit on prompt c3")[0] + " Refit on prompt c3 (W47.wh-seg-magazine-c3-refit, "
                       "seg-magazine-c3-refit.md): level and figures are its c3 answers on the same route.")
    else:
        t.update(precision="8-bit MLX (scored at 8-bit)", spent_usd=0,
                 how="the usage mlx-vlm logged on every c3 window of the shipped 8-bit build on this Mac")
        row["note"] = (row["note"].split(" Refit on prompt c3")[0] + " Refit on prompt c3 (W47.wh-seg-magazine-c3-refit, "
                       "seg-magazine-c3-refit.md): level and figures are the shipped 8-bit build's c3 answers on this "
                       "Mac; the c1 figures it replaces were the bf16 FarmShare run's.")
    row["tokens_per_1000_pages"] = {code: t}
    return row


def cmd_score(_a):
    import rescore
    rescore.no_network()
    import method_local as L
    if not FROZEN.exists():
        raise SystemExit("run `freeze` first")
    frozen = json.loads(FROZEN.read_text())
    gaps = {k: len(missing(k, DEV + TEST)) for k in (GLM, LOCAL)}
    if any(gaps.values()):
        raise SystemExit(f"windows without an answer: {gaps}")
    opts = json.loads((RESULTS / "options.json").read_text())
    pages = sum(data.load(n, with_exif=False).pages.__len__() for n in DEV + TEST)
    out = {"tag": TAG, "date": dt.date.today().isoformat(), "rule": "min", "bar": opts["bar_after_review"],
           "voters": {}}
    for row_id, key in ROW.items():
        level = frozen["levels"][key]
        f = fit(key)
        if round(f["level"], 6) != round(level, 6):
            raise SystemExit(f"{key}: the development answers no longer give the frozen level")
        figs = test_figures(key, level)
        k = next(i for i, x in enumerate(opts["approaches"]) if x["id"] == row_id)
        old = opts["approaches"][k]
        c1 = old.get("replaces") or {"level": old["level"], "test": old["figures"]["test"],
                                     "dev_held_out": old["figures"]["dev_held_out"]}
        recs = glm_records() if key == GLM else [json.loads(x) for x in L.log_path(LOCAL).read_text().splitlines()]
        v = {"label": LABEL[key], "level": level, **f, "test": figs, "c1_row": {k2: c1[k2] for k2 in
                                                                              ("level", "test", "dev_held_out")}}
        c1key = GLM_C1 if key == GLM else LOCAL_C1
        c1f = fit(c1key)
        v["c1_same_route"] = {"key": c1key, "level": c1f["level"], "dev_held_out": c1f["dev_held_out"],
                              "dev_by_box": c1f["dev_by_box"]}
        # GLM's c1 test-box answers are cached for Stanton; RG165's requests changed since (its thumbnails were
        # rebuilt, so their hashes differ), so the same-route c1 test figures are Stanton's alone when RG165 misses.
        if key == GLM:
            have = [n for n in TEST if not missing(GLM_C1, (n,))]
            v["c1_same_route"]["test_boxes_cached"] = have
            if have:
                with scoring() as (E, O):
                    for tag, lvl in (("test_at_own_level", c1f["level"]), ("test_at_c3_level", level)):
                        v["c1_same_route"][tag] = {
                            n: O.figures(E.evaluate(box(n, GLM_C1), ("V",), lvl)) for n in have}
                    v["c1_same_route"]["c3_same_boxes"] = {n: v["test"]["test_by_box"][n] for n in have}
            v["openrouter"] = {"calls": len(recs), "spent_usd": sum(r.get("cost") or 0 for r in recs),
                               "invalid": sum(r.get("event") != "ok" for r in recs),
                               "failed_windows": failed_windows(recs)}
        else:
            v["mac"] = {"calls": len(recs), "failed": failed_windows(recs),
                        "seconds_per_window": sum(r["wall_s"] for r in recs) / max(1, len(recs)),
                        "peak_gb": max((r.get("peak_gb") or 0) for r in recs)}
        out["voters"][row_id] = v
        opts["approaches"][k] = new_row(old, key, level, figs, f["dev_held_out"], recs, pages)
    chatgpt = opts.get("c3_refit", {}).get("chatgpt")
    opts["c3_refit"] = {"date": out["date"], "item": TAG, "rows": list(ROW),
                        "not_refit": ["openai", "mix"],
                        "why_not": "gpt-6.1-sol runs through Codex on the ChatGPT plan, which the gateway does not "
                                   "serve; the owner's call is W47.wh-seg-magazine-c3-chatgpt-owner-ok",
                        "result": "segbench-results/seg-magazine-c3-refit.md"}
    if chatgpt:
        opts["c3_refit"].update(rows=[*ROW, "openai", "mix"], not_refit=[], chatgpt=chatgpt)
        opts["c3_refit"].pop("why_not")
    (RESULTS / "seg-magazine-c3-refit.json").write_text(json.dumps(out, indent=1) + "\n")
    (RESULTS / "seg-magazine-c3-refit.md").write_text(render(out))
    (RESULTS / "options.json").write_text(json.dumps(opts, indent=1) + "\n")
    import options as O
    O.render(opts)
    print(json.dumps({r: {"level": v["level"], "test": v["test"]["test"]} for r, v in out["voters"].items()},
                     indent=1)[:3000])


def _p(x):
    return "—" if x is None else f"{100 * x:.1f}%"


def _row(label, f):
    return (f"| {label} | {_p(f['pages_exact_no_review'])} | {f['flagged_per_100_pages']:.1f} | "
            f"{_p(f['pages_exact_after_review'])} | {f['unflagged_errors']} | {f['unflagged_errors_per_500_pages']:.1f} |")


def render(out) -> str:
    import ensemble as E
    import seg_card
    hdr = ["| | pages exact, no checking | checks per 100 pages | pages exact after checking | unflagged errors | "
           "per 500 pages |", "|---|---:|---:|---:|---:|---:|"]
    L = ["# GLM-5.3 Flash and the Mac 2B refit on prompt c3 (W47.wh-seg-magazine-c3-refit)", "",
         "Generated by `ArchiveProcessor/scripts/segbench/seg_magazine_c3_refit.py score` from the caches; no call is "
         "made in scoring.", "",
         "Since W47.wh-seg-magazine-c3-apply the app's ChatGPT, GLM and local 2B window voters send prompt c3, c1 with "
         "rule 10 on the owner's article-within-issue rule (owner, 2026-12-01 walkthrough, call 13). Here the GLM and "
         "2B voters are run on c3 on the five boxes options.py fits and scores on, each on the app's own route, and "
         "their levels and figures replace the c1 ones. The "
         "[ChatGPT refit](seg-magazine-c3-chatgpt.md) covers the ChatGPT and Claude-and-ChatGPT rows.", ""]
    for row_id, v in out["voters"].items():
        d, t, c = v["dev_held_out"], v["test"]["test"], v["c1_same_route"]
        L += [f"## {v['label']}", "",
              f"Level fitted on the development boxes (rule min, {out['bar']:.0%} of pages right after checking): "
              f"**{E.lv(v['level'])}**, against {E.lv(v['c1_row']['level'])} on c1. Held out: "
              + ", ".join(f"{n} {E.lv(x)}" for n, x in v["dev_levels_held_out"].items())
              + f"; {v['dev_reached']} of 3 boxes reach the bar.", ""]
        L += hdr + [_row("c3, development boxes held out (pooled)", d)]
        L += [_row(f"  {n}", r) for n, r in v["dev_by_box"].items()]
        L += [_row(f"c1, same route, held out (level {E.lv(c['level'])})", c["dev_held_out"]),
              _row("c1 row replaced, held out", v["c1_row"]["dev_held_out"])]
        L += ["", f"Test boxes (Stanton + RG165), scored once at the frozen level:", ""] + hdr
        L += [_row(f"c3 at {E.lv(v['level'])} (the app's figures now)", t)]
        L += [_row(f"  {n}", r) for n, r in v["test"]["test_by_box"].items()]
        for n in c.get("test_boxes_cached", []):
            L += [_row(f"  {n}, c1 same route at {E.lv(c['level'])}", c["test_at_own_level"][n]),
                  _row(f"  {n}, c1 same route at the c3 level", c["test_at_c3_level"][n])]
        if "test_boxes_cached" in c and len(c["test_boxes_cached"]) < len(TEST):
            L += [f"| (c1 same route: {', '.join(n for n in TEST if n not in c['test_boxes_cached'])} not cached; "
                  "its requests changed since c1 ran) | | | | | |"]
        L += [_row(f"c1 row replaced, at {E.lv(v['c1_row']['level'])}", v["c1_row"]["test"]), ""]
        if "openrouter" in v:
            o = v["openrouter"]
            L += [f"OpenRouter: {o['calls']} logged calls, ${o['spent_usd']:.4f} of the ${CAP:.2f} cap (OpenRouter's "
                  f"own usage.cost), {o['invalid']} unparsed attempts, {o['failed_windows']} windows unparsed after the retry "
                  "(each votes 0.5 on its gaps).", ""]
            if (RESULTS / "seg-glm-c3-rerun.md").exists():
                L += ["The Stanton gain was 20 exact pages (190 to 210 of 243). The five-page newsletter accounts for "
                      "five of those pages, from zero to five exact. The other 15 net gains were elsewhere in the box. "
                      "Replacing just the two newsletter decisions in the c1 answer reproduces the five-page gain. "
                      "See the [paired attribution and matched c3 repeat](seg-glm-c3-rerun.md).", ""]
        else:
            m = v["mac"]
            L += [f"Mac: {m['calls']} logged attempts, {m['failed']} windows failed, {m['seconds_per_window']:.0f} s a window, "
                  f"peak {m['peak_gb']:.1f} GB, $0.", ""]
    import options as O
    L += O.support_note({f"{r} c3": v["test"]["test"] for r, v in out["voters"].items()})
    # The settings table (settings-routes.json, from 13-stage-rules/07-segmentation.md) cites its figures for these two
    # routes from here, in its own format: the c3 test-box rows above (W47.wh-seg-c3-settings).
    L += ["", "## The settings table's figures", "",
          "The Settings sheet's route table ranks these two routes on their c3 test-box figures (W47.wh-seg-c3-settings).",
          "", "| route | pages exact, no checking | checks per 100 pages | after checking | unflagged per 500 (count) | "
          "list $ / batch $ |", "|---|---:|---:|---:|---:|---:|"]
    costs = {a["id"]: a["cost"]["total"] for a in json.loads(O.OUT_JSON.read_text())["approaches"] if a["id"] in out["voters"]}
    for row_id, v in out["voters"].items():
        t = v["test"]["test"]
        name = ("GLM-5.3 Flash only (budget), z-ai/glm-5.3-flash/minimal" if row_id == "glm" else
                "Corpus-trained Qwen3.5 2B on this Mac (no key), seg-qwen3.5-2b-8bit/off")
        c = costs[row_id]
        cost = (f"${c['list_usd_per_1000_pages']:.2f} / none" if row_id == "glm" else
                f"${c['list_usd_per_1000_pages']:.3f}")
        L.append(f"| {name}, c3 | {_p(t['pages_exact_no_review'])} | {t['flagged_per_100_pages']:.1f} | "
                 f"{_p(t['pages_exact_after_review'])} | {t['unflagged_errors_per_500_pages']:.1f} "
                 f"({t['unflagged_errors']}) | {cost} |")
    L += ["", "## The training kit", "",
          "The 2B was fine-tuned on c1 requests (`institutional-compute/train_seg.py` `PROMPT_ID = \"c1\"`, the packs' "
          "prompt), and the app's manifest check still requires c1. On the development boxes c3 left the c1-trained "
          "build where c1 had it (the same 8-bit build, held out, table above), so the model barely reads the changed "
          "rule. Its training labels are the teacher's c1 answers, which keep a whole magazine as one document, so "
          "moving `PROMPT_ID` to c3 alone would teach it nothing: the kit moves to c3 only with the training windows "
          "relabelled under the article rule and the 2B retrained on a cluster. That is the owner's call "
          "(W47.wh-seg-kit-c3-owner-ok); until then the kit and the manifest check stay on c1.", ""]
    L += seg_card.card(
        truth="The owner's development boxes (Dean, Deaver, Herrnstein) for the level and the test boxes (Stanton with "
              "the owner's newsletter rulings on the article rule, RG165, with his 2026-11-13 fixes), truth photo "
              "labels; no route drafted any of it.",
        selection="The boxes options.py fits and scores on, fixed since 2026-10-11; nothing chosen by a route's "
                  "answers or ABBYY text.",
        comparison="GLM: c1 and c3 on one route (OpenRouter, Z.AI fp8, reasoning minimal, 1600 px), the same windows, "
                   "images, Vision text and scorer; only rule 10 differs. 2B: c1 and c3 on the shipped 8-bit Mac build "
                   "on the development boxes; the replaced test-box figures were the bf16 FarmShare run's (8-bit "
                   "matched bf16 on the development boxes, 90.3% against 90.5%, seg-students.md).",
        noise="These tables use the original runs. Local student repeats moved 1.4-3.2 points of pages exact a box "
              "(seg-boxes-score.md). The [matched GLM c3 repeat](seg-glm-c3-rerun.md) reports that route's observed "
              "movement separately.",
        scope="The five boxes hold almost no magazine issue, so these figures say what c3 costs or gains on the "
              "owner's ordinary boxes; the magazine gain is seg-magazine-c1.md's (Illustrated Review, not held out). "
              "The 2B was trained on c1 requests.")
    return "\n".join(L) + "\n"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("plan")
    for c in ("collect-local", "collect-glm"):
        sub.add_parser(c).add_argument("boxes", choices=("dev", "test"))
    sub.add_parser("freeze")
    sub.add_parser("score")
    a = ap.parse_args()
    {"plan": cmd_plan, "collect-local": cmd_collect_local, "collect-glm": cmd_collect_glm, "freeze": cmd_freeze,
     "score": cmd_score}[a.cmd](a)


if __name__ == "__main__":
    main()
