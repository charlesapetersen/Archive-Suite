"""W46.p22-glm-settings-figure: GLM-5.3 Flash c3 over every matched run of the 123 frozen test windows, offline.

The first run (W47.wh-seg-c3-settings) and three matched repeats on the same pinned OpenRouter route (one from
W46.p21-glm-rerun-floor, two from this item), each scored at the frozen `min` rule and 0.900 level. Reports each run's
pages exact with no checking, their mean (the figure rule this item states for the settings table) and spread (the
cloud rerun floor), and the mean's paired gap to the routes the four GLM solver profiles weigh it against.

$0: cached replies only, no model call. The paid replies stay in the private benchmark cache (CACHE_DIRS)."""
from contextlib import contextmanager
from pathlib import Path
import datetime as dt
import json
import statistics

import data
import ensemble as E
import method_openrouter as router
import options
import rescore
import score
import seg_magazine_c3_refit as refit
import seg_pair_ties as pairs
import seg_window_gateway as SWG
from settings_routes import SEG_TIE_FLOOR

TAG = "W46.p22-glm-settings-figure"
BENCH = Path.home() / "Library/Caches/ArchiveSuiteRehearsal"
# run name -> its reply cache (None: the original run's cache in the shared segbench store)
CACHE_DIRS = {"first": None,
              "repeat 1": BENCH / "W46.p21-glm-rerun-floor",
              "repeat 2": BENCH / TAG / "repeat2",
              "repeat 3": BENCH / TAG / "repeat3"}
RESULTS = refit.RESULTS
OUT_JSON = RESULTS / "seg-glm-c3-repeats.json"
LEVEL = json.loads(refit.FROZEN.read_text())["levels"][refit.GLM]
GLM = "glm5.3-flash"
# The routes each GLM solver profile weighs GLM against (SettingsSolverTestDriver: C, C-8, D1-openrouter, D4-keys).
PROFILES = [("C, an OpenRouter key on a 16 GB Mac", ["seg-qwen3.5-2b-8bit"]),
            ("C-8, an OpenRouter key on an 8 GB Mac (the 2B out)", []),
            ("D1-openrouter, Gemini and OpenRouter keys on a 16 GB Mac", ["gemini3.8-flash-text", "seg-qwen3.5-2b-8bit"]),
            ("D4-keys, Anthropic, OpenAI and OpenRouter keys", ["claude-sonnet5.5", "chatgpt-gpt6.2-sol",
                                                                "seg-qwen3.5-2b-8bit"])]


@contextmanager
def run_cache(d):
    if d is None:
        yield
        return
    cache = router.cache(refit.GLM)
    cache.dir = d / "responses"
    original = router.cache
    router.cache = lambda key: cache if key == refit.GLM else original(key)
    try:
        yield
    finally:
        router.cache = original


def run_flags(cols, d):
    """Pooled per-page exact flags (None outside support), no checking and after simulated checking, and checks."""
    with run_cache(d):
        boxes = {n: refit.box(n, refit.GLM) for n in refit.TEST}
    out = {"none": [], "after": [], "checks": 0, "unflagged": 0, "photos": 0, "by_box": {}}
    for n, col in cols.items():
        box = boxes[n]
        with options.rule("min"):
            j = E.judge(box, ("V",), LEVEL)
            ev = E.evaluate(box, ("V",), LEVEL)
        support = {i for doc in score.resolved_documents(col.labels) for i in doc}
        f = pairs.exact_in_support(col.labels, box.labels_from({i: a for i, (a, _, _, _) in j.items()}), support)
        fa = pairs.exact_in_support(col.labels, box.labels_from(
            {i: box.truth[i] if flag else a for i, (a, flag, _, _) in j.items()}), support)
        out["none"] += f
        out["after"] += fa
        out["checks"] += ev["flagged"]
        out["unflagged"] += ev["acc_err"]
        out["photos"] += box.pages
        out["by_box"][n] = {"exact": sum(x is True for x in f), "pages": sum(x is not None for x in f),
                            "checks": ev["flagged"]}
    return out


def calls(d):
    path = d / "calls.jsonl" if d else router.log_path(refit.GLM)
    recs = [r for line in path.read_text().splitlines() if (r := json.loads(line))["collection"] in refit.TEST]
    last = {(r["collection"], tuple(r["window"])): r for r in recs}
    return {"logged": len(recs), "windows": len(last), "unparsed_attempts": sum(r["event"] != "ok" for r in recs),
            "failed_windows": refit.failed_windows(recs), "cost_usd": round(sum(r.get("cost") or 0 for r in recs), 4)}


def gap(a, b, docs):
    p = SWG.bootstrap(a, b, docs, rounds=pairs.ROUNDS, seed=pairs.SEED)
    return {k: round(100 * p[k], 2) for k in ("delta", "lo", "hi")} | {"tie": abs(100 * p["delta"]) < SEG_TIE_FLOOR}


def main():
    rescore.no_network()
    for name, d in CACHE_DIRS.items():
        if d is not None and not (d / "responses").exists():
            raise SystemExit(f"{name}: no replies at {d}")
    cols = {n: data.load(n, with_exif=False) for n in refit.TEST}
    runs = {name: run_flags(cols, d) for name, d in CACHE_DIRS.items()}
    base, docs, *_ = pairs.route_flags()
    assert runs["first"]["none"] == base[GLM], "the first run must be the settings table's GLM answers"
    pages = sum(len(d) for d in docs)
    pct = {k: round(100 * sum(x is True for x in r["none"]) / pages, 2) for k, r in runs.items()}
    after = {k: round(100 * sum(x is True for x in r["after"]) / pages, 2) for k, r in runs.items()}
    n = len(runs)
    mean_flags = [None if r0 is None else sum(r["none"][i] is True for r in runs.values()) / n
                  for i, r0 in enumerate(runs["first"]["none"])]
    mean = round(statistics.mean(pct.values()), 2)
    box_spread = {b: round(max(100 * r["by_box"][b]["exact"] / r["by_box"][b]["pages"] for r in runs.values())
                           - min(100 * r["by_box"][b]["exact"] / r["by_box"][b]["pages"] for r in runs.values()), 2)
                  for b in refit.TEST}
    ref = {k: round(100 * sum(x is True for x in v) / pages, 2) for k, v in base.items() if k != GLM}
    gaps = {k: {"first": gap([bool(x) for x in base[GLM]], [bool(x) for x in base[k]], docs),
                "mean": gap([x or 0 for x in mean_flags], [bool(x) for x in base[k]], docs)}
            for k in sorted({k for _, ks in PROFILES for k in ks})}
    profiles = []
    for name, ks in PROFILES:
        broken = [k for k in ks if gaps[k]["first"]["tie"] != gaps[k]["mean"]["tie"]
                  or (gaps[k]["first"]["delta"] > 0) != (gaps[k]["mean"]["delta"] > 0)]
        profiles.append({"profile": name, "against": ks, "changed_against": broken})
    out = {"tag": TAG, "date": dt.date.today().isoformat(), "pages": pages, "documents": len(docs), "level": LEVEL,
           "tie_floor_points": SEG_TIE_FLOOR, "runs": {k: {"pct": pct[k], "after_check_pct": after[k],
                                                          "checks": runs[k]["checks"], "photos": runs[k]["photos"],
                                                          "unflagged": runs[k]["unflagged"], "by_box": runs[k]["by_box"],
                                                          "calls": calls(CACHE_DIRS[k])} for k in runs},
           "mean_pct": mean, "sd_points": round(statistics.stdev(pct.values()), 2),
           "spread_points": round(max(pct.values()) - min(pct.values()), 2), "box_spread_points": box_spread,
           "mean_after_check_pct": round(statistics.mean(after.values()), 2),
           "reference_pct": ref, "gaps": gaps, "profiles": profiles,
           # The settings table's GLM figure since the owner's call (2026-12-10): seg_pair_ties pairs these page flags.
           "mean_flags": [None if x is None else round(x, 4) for x in mean_flags]}
    OUT_JSON.write_text(json.dumps(out, indent=1) + "\n")
    md = OUT_JSON.with_suffix(".md")
    body = render(out)
    if md.exists() and "<!-- hand-written below -->" in md.read_text():   # keep the hand-written sections
        body += "\n<!-- hand-written below -->" + md.read_text().split("<!-- hand-written below -->", 1)[1]
    md.write_text(body)
    print(json.dumps({k: out[k] for k in ("mean_pct", "sd_points", "spread_points", "box_spread_points")} |
                     {"pct": pct, "profiles": profiles}, indent=1))
    for k, g in gaps.items():
        print(f"  GLM minus {k:24} first {g['first']['delta']:+6.2f} ({'tie' if g['first']['tie'] else 'differs'})"
              f"  mean {g['mean']['delta']:+6.2f} [{g['mean']['lo']:+6.2f}, {g['mean']['hi']:+6.2f}]"
              f" ({'tie' if g['mean']['tie'] else 'differs'})")


NAMES = {"seg-qwen3.5-2b-8bit": "the Mac 2B", "gemini3.8-flash-text": "Gemini text", "claude-sonnet5.5": "Claude Sonnet 5.5",
         "chatgpt-gpt6.2-sol": "ChatGPT GPT-6.2 Sol"}


def render(out) -> str:
    runs, g = out["runs"], out["gaps"]
    changed = [p for p in out["profiles"] if p["changed_against"]]
    head = ("**The mean moves GLM's segmentation pick in "
            f"{len(changed)} of the four solver profiles; the owner chose the mean (2026-12-10).**" if changed else
            "**The mean keeps every GLM solver pick the owner accepted.**")
    L = [f"# GLM-5.3 Flash c3 over {len(runs)} matched runs", "",
         f"`{out['tag']}` · {out['date']} · Stanton and RG165", "",
         head + f" GLM's pages exact with no checking were {', '.join(f'{r['pct']:.1f}' for r in runs.values())}% "
         f"on the same 123 frozen windows (mean {out['mean_pct']:.2f}%, spread {out['spread_points']:.2f} points, "
         f"standard deviation {out['sd_points']:.2f}). The settings table carries the mean, {out['mean_pct']:.1f}% (owner, "
         f"2026-12-10 walkthrough, W46.p22-glm-settings-figure-owner-ok), in place of the first run's {runs['first']['pct']:.1f}%. "
         f"Under the owner's rule a gap ties only when it is strictly under {out['tie_floor_points']} points.", "",
         "## Runs", "",
         "| Run | Stanton exact / 243 | RG165 exact / 82 | Pages exact, no checking | Checks per 100 photos | "
         "After simulated checking | Unflagged errors | Logged replies | Unparsed attempts | Failed windows | OpenRouter cost |",
         "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for k, r in runs.items():
        b, c = r["by_box"], r["calls"]
        L.append(f"| {k} | {b['Stanton']['exact']} | {b['RG165']['exact']} | {r['pct']:.2f}% | "
                 f"{100 * r['checks'] / r['photos']:.1f} | {r['after_check_pct']:.2f}% | {r['unflagged']} | {c['logged']} | "
                 f"{c['unparsed_attempts']} | {c['failed_windows']} of 123 | ${c['cost_usd']:.4f} |")
    L += ["", f"Per box, pages exact moved by up to {out['box_spread_points']['Stanton']:.2f} points on Stanton and "
          f"{out['box_spread_points']['RG165']:.2f} on RG165 across the runs. After simulated checking the mean is "
          f"{out['mean_after_check_pct']:.2f}%.", "",
          "## The mean against the routes the profiles weigh", "",
          "The mean is taken page by page (each page counts the share of runs that grouped it exactly), so the paired "
          "interval resamples the same 142 truth documents as the pair table.", "",
          "| GLM minus | Route's figure | First run, points | Tie on the first run? | Mean of the runs, points [paired 95% interval] | Tie on the mean? |",
          "|---|---:|---:|---|---:|---|"]
    for k, v in g.items():
        L.append(f"| {NAMES.get(k, k)} | {out['reference_pct'][k]:.1f}% | {v['first']['delta']:+.2f} | "
                 f"{'yes' if v['first']['tie'] else 'no'} | {v['mean']['delta']:+.2f} [{v['mean']['lo']:+.2f}, "
                 f"{v['mean']['hi']:+.2f}] | {'yes' if v['mean']['tie'] else 'no'} |")
    L += ["", "| Solver profile | Weighed against | Comparisons that change on the mean |", "|---|---|---|"]
    for p in out["profiles"]:
        L.append(f"| {p['profile']} | {', '.join(NAMES.get(k, k) for k in p['against']) or 'nothing ranked (GLM only)'} | "
                 f"{', '.join(NAMES.get(k, k) for k in p['changed_against']) or 'none'} |")
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    main()
