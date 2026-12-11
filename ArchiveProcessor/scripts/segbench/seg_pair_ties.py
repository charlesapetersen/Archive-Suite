#!/usr/bin/env python3
"""W46.seg-truth-audit (part 2): the segmentation tie as paired comparisons at fixed windows.

The settings solver called two segmentation routes tied when their pooled test-box pages exact differed by less than
twice the larger of their window-offset ranges, a route with none borrowing g1's 2.5 points (5.0 or 10.4 points;
07-segmentation.md §3). The owner's review of 2026-11-17 replaced that floor: compare the two routes on the same
windows (offset 0, the cached answers every figure is), page by page, and resample the truth's documents. Two routes
tie when the paired 95% interval of their difference holds 0, as gap accuracy already decides
(seg-boxes-score.md §Paired differences).

For every route in the settings table with a `test-boxes` figure this rebuilds the per-page "in its exact document"
flags from cached answers at the route's own frozen rule and level, checks the count against the table's figure, and
bootstraps every pair over the 325 common-support document pages (the documents touching no unknown gap).

W46.p16-seg-tie-floor (measurement review pass 16, P16-1): the paired interval covers document sampling only. A
byte-identical vLLM rerun of the self-hosted students moved a box's pages exact by 1.4 to 3.2 points (SEG-10,
seg-kit-gate.md, seg-window-modality.md), so each pair also carries `tie_floor`: a tie unless the interval clears 0 and
its near end clears the larger recorded rerun floor of the two routes. The cloud routes have no recorded rerun floor
(an identical-window rerun was never scored for one), which counts as 0 here and is said on the card. The rule in force
(`tie`, which the settings table reads) stays: the owner kept the interval-only rule, the floor reported only
(2026-11-18, W46.p16-seg-floor-apply). `seg11` counts, per differing pair, the
discordant documents whose deciding gaps the owner never re-judged (SEG-11).

    python3 seg_pair_ties.py   # -> segbench-results/seg-pair-ties.{json,md}

No model call, upload or key: `rescore.no_network()` refuses any.
"""
from __future__ import annotations

import datetime as dt
import itertools
import json
from collections import Counter

import data
import rescore

TAG = "W46.seg-truth-audit"
RESULTS = data.HERE.parent.parent / "segbench-results"
OUT_JSON = RESULTS / "seg-pair-ties.json"
ROUNDS, SEED = 10000, 46
# settings table id -> how its test-box figure is made (options.json approach, the gateway offset 0, or a rescore row)
OPTIONS = {"gemini3.8-flash": "gemini", "gemini3.8-flash-text": "gemini-text", "claude-sonnet5.5": "claude",
           "chatgpt-gpt6.2-sol": "openai", "mix-claude-chatgpt": "mix", "glm5.3-flash": "glm",
           "seg-qwen3.5-2b-8bit": "local"}
RESCORE = {"seg-qwen3.5-2b-bf16-cluster": "window-or-fs-seg-2b", "seg-qwen3.5-4b-cluster": "window-or-fs-seg-4b",
           "qwen3.5-27b-teacher": "window-or-fs-qwen3.5-27b"}
GATEWAY = "gemini3.7-flash-gateway"
# The recorded rerun floor, points of pages exact a box: the top of SEG-10's 1.4-3.2 between byte-identical vLLM reruns
# (the 2B on Stanton 75.3, 76.1, 78.6: seg-window-modality.md; seg-kit-gate.md §Reading). Measured on the 2B and the
# teacher; the 4B is the same family on the same server and carries it too. The Mac 2B row's test-box answers are the
# shipped 8-bit build's c3 answers on this Mac (W47.wh-seg-magazine-c3-refit); its floor is still the bf16 run's, the
# only rerun recorded for the 2B.
# The picks that move when the settings table reads `tie_floor`: test-settings-solver and test-settings-sheet on a
# scratch table regenerated that way (2026-11-18, W46.p16-seg-tie-floor; 9 and 6 checks fail, the rest are the pair
# checks themselves). test-segmentation-chooser and test-settings-routes pass. Nothing is changed until the owner answers.
MOVES = [("D1, a Gemini key on a 16 GB Mac", "gemini3.8-flash-text (87.7%, $1.68)", "seg-qwen3.5-2b-8bit (79.4%, $0)"),
         ("D1, Gemini and OpenRouter keys", "glm5.3-flash (82.8%, $1.16)", "seg-qwen3.5-2b-8bit"),
         ("D1, only g2 and the 2B usable", "gemini3.8-flash (87.4%, $3.61)", "seg-qwen3.5-2b-8bit"),
         ("E, a cluster with a Gemini key", "seg-qwen3.5-4b-cluster (82.8%)", "seg-qwen3.5-2b-bf16-cluster (79.4%)"),
         ("an Anthropic key only on a Mac (no test case; by the rule)", "claude-sonnet5.5 (88.9%)",
          "seg-qwen3.5-2b-8bit")]
RERUN_FLOOR = {"seg-qwen3.5-2b-8bit": 3.2, "seg-qwen3.5-2b-bf16-cluster": 3.2, "seg-qwen3.5-4b-cluster": 3.2,
               "qwen3.5-27b-teacher": 3.2}
# The cloud rerun floor (W46.p22-glm-settings-figure): the spread, highest less lowest, of GLM-5.3 Flash's pooled pages
# exact over its matched runs of the same 123 frozen windows (seg-glm-c3-repeats.md). GLM is the only cloud route with
# repeats scored, so every cloud row carries its spread until its own is measured.
CLOUD = ("gemini3.8-flash", "gemini3.8-flash-text", "claude-sonnet5.5", "chatgpt-gpt6.2-sol", "mix-claude-chatgpt",
         "glm5.3-flash", GATEWAY)
GLM_REPEATS = RESULTS / "seg-glm-c3-repeats.json"
GLM = "glm5.3-flash"


def rerun_floors():
    if not GLM_REPEATS.exists():
        return dict(RERUN_FLOOR)
    spread = round(json.loads(GLM_REPEATS.read_text())["spread_points"], 1)
    return RERUN_FLOOR | {k: spread for k in CLOUD}


def exact(x) -> bool:
    """A page counted exact for the sign test and SEG-11: a route's flag, or for a mean over runs (GLM), at least half
    its runs. The figure and the paired interval use the fraction itself."""
    return bool(x) and x >= 0.5


def glm_mean_flags():
    """GLM's per-page exact flags as the mean over its matched c3 runs (each page the share of runs that grouped it
    exactly), the settings table's figure since the owner's call (2026-12-10, W46.p22-glm-settings-figure-owner-ok);
    None before the repeats are scored."""
    if not GLM_REPEATS.exists():
        return None
    return json.loads(GLM_REPEATS.read_text()).get("mean_flags")


def table_routes():
    t = json.loads((RESULTS / "settings-routes.json").read_text())
    st = next(s for s in t["stages"] if s["id"] == "segmentation")
    return {r["id"]: r["figures"]["test-boxes"]["value"] for r in st["routes"] if "test-boxes" in r["figures"]}


def exact_in_support(labels, pred, support):
    import seg_window_gateway as SWG
    return [x if i in support else None for i, x in enumerate(SWG.exact_pages(labels, pred))]


def route_labels():
    """{table id: {box: predicted page labels, no checking}} for every ranked route, from cached answers."""
    rescore.no_network()
    import ensemble as E
    import options as O
    import seg_magazine_rule_app as G2
    import seg_magazine_c3_chatgpt as GPT
    import seg_text_tier_app as T
    import seg_boxes_score as B
    cols = {n: data.load(n, with_exif=False) for n in data.TEST}
    options = json.loads(O.OUT_JSON.read_text())
    opts = {a["id"]: a for a in options["approaches"]}
    model = options["c3_refit"]["chatgpt"]["model"]
    standard = GPT.boxes(GPT.judge(model), data.TEST, "CO")
    import seg_magazine_c3_refit as C3   # W47.wh-seg-magazine-c3-refit: GLM's and the Mac 2B's rows are their c3 answers
    failed = Counter()
    sets = {"claude": (standard, ("C",)), "openai": (standard, GPT.ROWS["openai"]),
            "mix": (standard, GPT.ROWS["mix"]),
            "glm": ({n: C3.box(n, C3.GLM) for n in data.TEST}, ("V",)),
            "local": ({n: C3.box(n, C3.LOCAL) for n in data.TEST}, ("V",)),
            "gemini": ({n: G2.g2_box(n) for n in data.TEST}, ("G",)),
            "gemini-text": ({n: T.box(n, failed) for n in data.TEST}, ("G",))}

    def judged(boxes, voters, level, rule):
        out = {}
        with O.rule(rule):
            for n in data.TEST:
                box = boxes[n]
                j = E.judge(box, voters, level)
                out[n] = list(box.labels_from({i: a for i, (a, _, _, _) in j.items()}))
        return out

    flags = {}
    for tid, aid in OPTIONS.items():
        a = opts[aid]
        boxes, voters = sets[aid]
        flags[tid] = judged(boxes, voters, a["level"], a["rule"])
    # The gateway row: Gemini 3.7 on g1 at offset 0, the shipped route's frozen rule and level (seg-boxes-score.md).
    _, W, _, M = B._mods()
    fz = json.loads((RESULTS / "options-frozen.json").read_text())["approaches"]["gemini"]
    js = B.judges()["gemini"]
    gw = {}
    for n in data.TEST:
        col = cols[n]
        comb = M.combine_units(col, M.spans(len(col.pages), 7, 0), lambda c, a, z: js(c, a, z))
        box = E.Box(col, "")
        box.v = {"G": E._from_bounds(col, W.assemble(col, comb, True))}
        gw[n] = box
    flags[GATEWAY] = judged(gw, tuple(fz["voters"]), fz["level"], fz["rule"])
    srcs = rescore.sources(False)
    for tid, key in RESCORE.items():
        predict, _ = srcs[key]
        flags[tid] = {n: list(predict(cols[n]).labels) for n in data.TEST}
    return flags, cols


def route_flags():
    """{table id: per-page exact flags over Stanton then RG165 (None outside common support)}, the truth documents
    (global page indices)."""
    from score import resolved_documents
    labels, cols = route_labels()
    support = {n: {i for d in resolved_documents(c.labels) for i in d} for n, c in cols.items()}
    docs, off = [], 0
    for n in data.TEST:
        docs += [[k + off for k in sorted(d)] for d in resolved_documents(cols[n].labels)]
        off += len(cols[n].labels)
    flags = {tid: sum((exact_in_support(cols[n].labels, by[n], support[n]) for n in data.TEST), [])
             for tid, by in labels.items()}
    return flags, docs, labels, cols


def bootstrap(fa, fb, docs, floor=0.0):
    """The paired interval (the tie), and beside it, for reference only, gap accuracy's own form: McNemar's exact sign
    test on the documents exactly right in one route and not the other, unweighted by pages."""
    import seg_window_gateway as SWG
    from kit_gate_sherlock import paired_row
    r = SWG.bootstrap([float(x or 0) for x in fa], [float(x or 0) for x in fb], docs, rounds=ROUNDS, seed=SEED)
    sign = paired_row("", "", [(exact(fa[d[0]]), exact(fb[d[0]])) for d in docs])
    return {k: round(100 * r[k], 2) for k in ("delta", "lo", "hi")} | {
        "pages": r["pages"], "documents": r["runs"], "docs_only_a": sign["only first right"],
        "docs_only_b": sign["only second right"], "sign_p": round(sign["sign test p"], 4),
        "tie": r["lo"] <= 0 <= r["hi"],   # on the unrounded interval
        "floor": floor, "tie_floor": r["lo"] <= 0 <= r["hi"] or min(abs(r["lo"]), abs(r["hi"])) * 100 < floor}


def rejudged() -> set[str]:
    """"<box> <left>|<right>" of every test-box gap the owner has looked at again since his capture labels: the 92 the
    app's Gemini route flagged (13 Nov), Stanton's magazine rulings, the 50 agreed gaps of the audit, and the five gaps
    that decided the differing pairs (W46.seg-differing-gaps-sheet, 19 Nov)."""
    import seg_truth_audit as A
    diff = A.RESULTS / "seg-differing-gaps.json"
    later = set(json.loads(diff.read_text()).get("fold", {}).get("keys", [])) if diff.exists() else set()
    return A.answered() | set(json.loads(A.RECORD.read_text())["keys"]) | later


def seg11(a, b, flags, labels, cols, winner):
    """SEG-11 for one pair: the discordant documents (exact in one route only) and those among them decided at a gap the
    owner never re-judged, a gap in or bounding the document where the two routes' calls differ. `neutral` is the
    winner's edge with those documents set to the loser's flags (as if each such gap's truth were wrong)."""
    from score import resolved_documents, segment_ids
    done = rejudged()
    loser = b if winner == a else a
    out = {"discordant": 0, "unrejudged": 0, "unrejudged_for_winner": 0, "gaps": []}
    neutral = list(flags[winner])
    off = 0
    for n in data.TEST:
        col = cols[n]
        ia, ib = segment_ids(labels[a][n]), segment_ids(labels[b][n])
        for d in resolved_documents(col.labels):
            k = sorted(d)
            ea, eb = exact(flags[a][k[0] + off]), exact(flags[b][k[0] + off])
            if ea == eb:
                continue
            out["discordant"] += 1
            open_ = [f"{n} {col.pages[i].n}|{col.pages[i + 1].n}" for i in range(max(k[0] - 1, 0), min(k[-1] + 1,
                     len(col.labels) - 1)) if (ia[i] != ia[i + 1]) != (ib[i] != ib[i + 1])]
            open_ = [g for g in open_ if g not in done]
            if open_:
                out["unrejudged"] += 1
                out["gaps"] += open_
                if (ea if winner == a else eb):
                    out["unrejudged_for_winner"] += 1
                    for i in k:
                        neutral[i + off] = flags[loser][i + off]
        off += len(col.labels)
    return out, neutral


def main():
    want = table_routes()
    flags, docs, labels, cols = route_flags()
    if (mean := glm_mean_flags()) is not None:   # W46.p22-glm-settings-figure: the mean of GLM's matched runs
        if [x is None for x in mean] != [x is None for x in flags[GLM]]:
            raise SystemExit("seg-glm-c3-repeats.json mean_flags do not match the common support; rerun seg_glm_c3_repeats.py")
        flags[GLM] = mean
    if set(flags) != set(want):
        raise SystemExit(f"routes differ from the table: {sorted(set(flags) ^ set(want))}")
    pages = sum(len(d) for d in docs)
    counts = {}
    for tid, f in flags.items():
        n = round(sum(float(x or 0) for x in f), 2)
        n = int(n) if n == int(n) else n
        counts[tid] = {"exact_pages": n, "pct": round(100 * n / pages, 1)}
        if abs(counts[tid]["pct"] - want[tid]) > 0.05:
            raise SystemExit(f"{tid}: {n} of {pages} pages exact ({counts[tid]['pct']}%) against the table's {want[tid]}")
    ids = sorted(flags, key=lambda k: -counts[k]["exact_pages"])
    floors = rerun_floors()
    pairs = []
    for a, b in itertools.combinations(ids, 2):
        p = bootstrap(flags[a], flags[b], docs, max(floors.get(a, 0), floors.get(b, 0)))
        if not p["tie"]:   # the differing pairs: what the owner never re-judged could move
            w = a if p["delta"] > 0 else b
            s11, neutral = seg11(a, b, flags, labels, cols, w)
            l = b if w == a else a
            q = bootstrap(neutral, flags[l], docs, p["floor"])
            s11["neutral"] = {k: q[k] for k in ("delta", "lo", "hi", "tie", "tie_floor")}
            p["seg11"] = s11
        pairs.append({"a": a, "b": b, **p})
    out = {"tag": TAG, "date": dt.date.today().isoformat(), "set": "test-boxes", "pages": pages,
           "documents": len(docs), "rounds": ROUNDS, "seed": SEED, "routes": counts,
           "rule": "a tie when the paired 95% percentile interval of a minus b, resampling truth documents, holds 0",
           "rule_floor": "tie_floor: a tie unless the interval clears 0 and its near end clears the larger recorded "
                         "rerun floor of the two routes (W46.p16-seg-tie-floor; reported only, owner 2026-11-18)",
           "rerun_floor": floors,
           "pairs": pairs}
    options = json.loads((RESULTS / "options.json").read_text())
    if refit := options.get("c3_refit", {}).get("chatgpt"):
        out["chatgpt_model"] = refit["model"]
    OUT_JSON.write_text(json.dumps(out, indent=1) + "\n")
    OUT_JSON.with_suffix(".md").write_text(render(out))
    ties = sum(p["tie"] for p in pairs)
    print(f"{len(ids)} routes, {len(pairs)} pairs, {ties} ties, {sum(p['tie_floor'] for p in pairs)} with the floor; "
          f"{pages} pages in {len(docs)} documents")
    for p in pairs:
        print(f"  {p['a']:28} {p['b']:28} {p['delta']:+6.2f} [{p['lo']:+6.2f}, {p['hi']:+6.2f}] "
              f"{'tie' if p['tie'] else 'differs'} / {'tie' if p['tie_floor'] else 'differs'}")


def render(out) -> str:
    import seg_card
    r = out["routes"]
    import settings_routes as SR
    floor_ties = sum(abs(p["delta"]) < SR.SEG_TIE_FLOOR for p in out["pairs"])
    L = ["# W46.seg-truth-audit — the segmentation tie as paired comparisons at fixed windows", "",
         "> **The tie rule in force changed on 2026-11-24** (owner, `W49.proc-pipeline-prune-ok` 4): a pair ties when "
         f"its gap is under the practical floor of {SR.SEG_TIE_FLOOR} points of pages exact; the interval is shown and "
         f"makes no tie. The settings table applies it (`settings_routes.py` `SEG_TIE_FLOOR`, {floor_ties} of "
         f"{len(out['pairs'])} pairs tie). The interval column records the former rule.", "",
         "GLM's row is the mean of its four matched c3 runs, as the settings table carries it (owner, 2026-12-10 "
         "walkthrough, W46.p22-glm-settings-figure-owner-ok): each page counts the share of runs that grouped it "
         "exactly, so its pairs resample the same documents. The sign test and SEG-11 count a GLM page exact when at "
         "least half its runs had it. [Every matched GLM run](seg-glm-c3-repeats.md).", "",
         f"Offline from cached answers; $0, no model call or upload. Each route's pages in an exact document, no "
         f"checking, on the two test boxes' {out['pages']} common-support document pages ({out['documents']} truth "
         "documents, Stanton and RG165, window offset 0), at its own frozen rule and level. Every pair is compared "
         "page by page on the same windows; the 95% interval resamples the truth's documents "
         f"({out['rounds']:,} rounds, seed {out['seed']}). The former interval rule counted a pair tied when its "
         "interval held 0 (owner review of the pipeline doc, 2026-11-17).", "",
         "**The rerun floor (W46.p16-seg-tie-floor, reported only: the owner kept the interval-only rule, 2026-11-18).** The interval does not "
         "cover a rerun. Byte-identical vLLM reruns of the self-hosted students moved a box's pages exact by 1.4 to "
         "3.2 points (SEG-10; the 2B on Stanton 75.3, 76.1 and 78.6%, seg-window-modality.md; seg-kit-gate.md "
         "§Reading). The column *with the floor* calls a pair different only when its interval clears 0 and its near "
         "end also clears the larger recorded floor of its two routes (" + ", ".join(
             f"{k} {v}" for k, v in out["rerun_floor"].items()) + " points" + (
             "; every cloud route carries GLM-5.3 Flash's spread over its matched c3 runs, the only cloud route with "
             "repeats scored ([GLM repeats](seg-glm-c3-repeats.md), W46.p22-glm-settings-figure)" if any(
                 k in out["rerun_floor"] for k in CLOUD) else "; cloud routes used 0 in that analysis") + ").", "",
         "| route | exact pages | pages exact | rerun floor |", "|---|---:|---:|---:|"]
    for k, v in sorted(r.items(), key=lambda kv: -kv[1]["exact_pages"]):
        fl = out["rerun_floor"].get(k)
        L.append(f"| {k}{' (prompt c3, 8-bit on this Mac)' if k == 'seg-qwen3.5-2b-8bit' else ''} | "
                 f"{v['exact_pages']} | {v['pct']:.1f}% | {fl if fl else 'none recorded'} |")
    L += ["", "The two 2B rows are different answers since W47.wh-seg-magazine-c3-refit: the Mac row is the shipped "
          "8-bit build sending c3 on this Mac (seg-magazine-c3-refit.md), the cluster row the full-precision FarmShare "
          "run on c1. Two changes at once (prompt and precision), so their difference is not rerun noise."]
    if model := out.get("chatgpt_model"):
        L += ["", f"The ChatGPT and mix rows use `{model}` on c3. [ChatGPT refit](seg-magazine-c3-chatgpt.md)."]
    L += ["", "## Every pair, a minus b, in points of pages exact", "",
          "The last two columns are for reference only: gap accuracy's paired form, McNemar's exact sign test, applied "
          "to the documents exactly right in one route and not the other (unweighted by pages). It does not decide.", "",
          "| a | b | a − b | 95% paired interval | interval rule | with the rerun floor | documents only a / only b right | sign test p |",
          "|---|---|---:|---|---|---|---:|---:|"]
    for p in out["pairs"]:
        L.append(f"| {p['a']} | {p['b']} | {p['delta']:+.2f} | [{p['lo']:+.2f}, {p['hi']:+.2f}] | "
                 f"{'tie' if p['tie'] else 'differs'} | {'tie' if p['tie_floor'] else 'differs'} | "
                 f"{p['docs_only_a']} / {p['docs_only_b']} | {p['sign_p']:.3f} |")
    P = out["pairs"]
    n_tie, n_fl = sum(p["tie"] for p in P), sum(p["tie_floor"] for p in P)
    split = sum(p["tie"] and p["sign_p"] < 0.05 for p in P)
    diff = [p for p in P if not p["tie"]]
    unsep = [p for p in diff if p["sign_p"] >= 0.05]
    moved = [p for p in diff if p["tie_floor"]]
    still = [f"{p['a']} over {p['b']} ({p['delta']:+.2f} [{p['lo']:+.2f}, {p['hi']:+.2f}])" for p in diff
             if not p["tie_floor"]]
    L += ["", f"{n_tie} of {len(P)} pairs tie under the interval alone; {n_fl} with the floor. The sign test both ways: "
          f"it separates {split} of the {n_tie} tied pairs, and leaves {len(unsep)} of the {len(diff)} differing pairs "
          f"unseparated (p {', '.join(f'{p['sign_p']:.3f}' for p in sorted(unsep, key=lambda p: p['sign_p']))}), so "
          "the two methods agree on the ties only. It counts documents, so a long document weighs no more than a "
          "one-page letter, while pages exact, the figure the settings show, weighs each document by its pages.", "",
          f"With the floor, {len(moved)} of the {len(diff)} differing pairs become ties: each has a near end inside "
          f"the larger floor of its two routes (at most {max(out['rerun_floor'].values())} points). " + (
          f"{len(still)} still differ: {'; '.join(still)}." if still else "None still differs."), ""]
    edge = [f"{p['a']} against {p['b']}" for p in out["pairs"] if p["tie"] and (p["lo"] == 0 or p["hi"] == 0)
            and p["docs_only_a"] + p["docs_only_b"]]
    if edge:
        L += [f"On the boundary (an end of the interval exactly 0, counted as holding it): {'; '.join(edge)}. A one-document "
              "change in either route or the truth can move such a pair either way.", ""]
    same = [f"{p['a']} and {p['b']}" for p in out["pairs"] if p["docs_only_a"] == p["docs_only_b"] == 0]
    if same:
        L += [f"Pairs with identical page exactness on every supported document: {', '.join(same)}.", ""]
    L += ["## The differing pairs and the gaps no one re-judged (SEG-11)", "",
          "Truth was re-judged only where models disagreed with it: the 92 gaps the app's Gemini route flagged (13 Nov), "
          "Stanton's magazine rulings, the 50 agreed gaps of the audit and the five gaps that decided the differing pairs "
          "(W46.seg-differing-gaps-sheet, 19 Nov). For each pair the interval separates, the "
          "documents exactly right in one route only, and how many of them are decided at a gap the owner never looked "
          "at again (a gap in or bounding the document where the two routes' calls differ). *Neutralised* sets the "
          "winner's flags on those documents to the loser's, as if the truth were wrong at every such gap against "
          "the winner: the pair's edge if none of them counted.", "",
          "| a | b | discordant documents | decided at an un-re-judged gap (for the winner) | neutralised a − b | "
          "interval / with the floor |", "|---|---|---:|---:|---|---|"]
    for p in diff:
        s, q = p["seg11"], p["seg11"]["neutral"]
        sign = 1 if p["delta"] > 0 else -1
        L.append(f"| {p['a']} | {p['b']} | {s['discordant']} | {s['unrejudged']} ({s['unrejudged_for_winner']}) | "
                 f"{sign * q['delta']:+.2f} [{min(sign * q['lo'], sign * q['hi']):+.2f}, "
                 f"{max(sign * q['lo'], sign * q['hi']):+.2f}] | {'tie' if q['tie'] else 'differs'} / "
                 f"{'tie' if q['tie_floor'] else 'differs'} |")
    flip = [f"{p['a']} over {p['b']}" for p in diff if p["seg11"]["neutral"]["tie"]]
    L += ["", (f"Neutralised, {len(flip)} of the {len(diff)} pairs would tie under the interval alone: "
               f"{'; '.join(flip)}." if flip else f"Neutralised, every one of the {len(diff)} pairs still clears 0.")
          + " These are the verdicts an owner look at those gaps could move; no truth is changed here.", ""]
    L += ["## The picks the floor would have moved on 2026-11-18 (c1 figures; not changed: the owner kept the interval-only rule)", "",
          "The settings solver's profile tests run on a scratch table that reads the floor column. Profiles that keep "
          "their pick: D3 (the Claude plan only: Claude), D4, D5 (a Claude plan and a Gemini key: Claude), B1-B4, C "
          "(the 2B already), and any profile with an OpenAI key, where ChatGPT or the mix still differs from the 2B.", "",
          "| profile | pick now | with the floor |", "|---|---|---|"]
    L += [f"| {a} | {b} | {c} |" for a, b, c in MOVES]
    L += [""]
    L += seg_card.card(
        truth="Owner-ruled Stanton and RG165 (truth photo labels), with W46.seg-truth-owner-fixes' eight corrections; "
              "the two unknown RG165 gaps leave 325 of 330 document pages. Truth has been re-judged only where models "
              "disagreed; the agreed-gap audit (seg-truth-audit.md) asks the owner about agreed gaps.",
        selection="The whole frozen test boxes; no gap or document chosen by any route's answers.",
        comparison="Same pages, same windows (offset 0), each route's own frozen rule and level, as in the settings "
                   "table; each route's count is checked against its table figure before any pair is formed.",
        noise="The paired interval covers document sampling on these two boxes. It does not cover window placement "
              "(Gemini 3.7's offsets move pages exact 2.5 points on g1, 5.2 on g2: seg-g2-offsets.md), which pairing on "
              "the same windows takes out of the comparison, nor a rerun: a fixed window does not give a fixed answer. "
              "Byte-identical vLLM reruns of the self-hosted students moved a box 1.4-3.2 points (SEG-10), and the "
              "'with the floor' column carries the historical 3.2 for every pair with a student and, for every cloud "
              f"route, the {out['rerun_floor'].get('glm5.3-flash', 0)}-point spread of GLM-5.3 Flash's matched c3 runs "
              "(seg-glm-c3-repeats.md), the only cloud route with repeats scored.",
        scope="Pages exact with no checking only. Not a forecast for other material; per-box intervals are not formed "
              "(two boxes); checking cost and after-checking figures are compared as before.")
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    main()
