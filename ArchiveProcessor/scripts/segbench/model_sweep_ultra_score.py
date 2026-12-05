#!/usr/bin/env python3
"""W46.model-sweep-owner-gemini: Gemini 3.8 Flash against 3.7 Flash on two owner-page steps, scored from replies in hand.

The 3.8 replies were made on the owner's Google AI Ultra plan in Colab (colab/gemini_ultra_pack.py, $0) to the frozen
requests model_sweep_relay.py builds: the dating route's image step (DU.image_body, 179 documents) and the held-out
rotation cascade's cloud escalations (rotation_routes.gateway_body, 61 turns). `colab/gemini_ultra_pack.py import`
puts them where the two scorers read them; this script only scores, sends nothing and spends nothing.

  dating    step 2 on Gemini 3.7's cached trace replies, 3.8's image reply in place of 3.7's (date_route_pipeline
            ON_GEMINI38U), paired against the 3.7 route; and the two image readers reply for reply on the same requests
  rotation  the Vision/PP-LCNet cascade's cloud rule (vision=paddle>llm1) with 3.8's answers in place of 3.7's, against
            the owner's checked turns (rotation_report.rebase), and the two models answer for answer on the 61 turns

Writes segbench-results/model-sweep-owner-gemini.{json,md}.
"""
from __future__ import annotations

import collections
import json
import math
import re
import statistics
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import date_route_pipeline as DP  # noqa: E402
import rotation_report as REP  # noqa: E402
import rotation_routes as RR  # noqa: E402
from seg_card import card  # noqa: E402

RESULTS = HERE.parent.parent / "segbench-results" / "model-sweep-owner-gemini.md"
RESULTS_JSON = RESULTS.with_suffix(".json")
ARTIFACTS = Path.home() / ".local/state/archive-autonomous/artifacts/model-sweep-gemini-ultra-20261202"
ULTRA_ROT = "gw38u-order0"


def sign_p(up, down):
    n, k = up + down, min(up, down)
    return round(min(1.0, 2 * sum(math.comb(n, i) for i in range(k + 1)) / 2 ** n), 4) if n else 1.0


def _norm(t):
    """A reply's text without whitespace or code fences, to count replies that say the same thing character for character."""
    return re.sub(r"\s+", "", re.sub(r"```(json)?", "", t or ""))


# --- dating ------------------------------------------------------------------------------------------------------

def dating():
    ts = DP.targets()
    gem_image = {d["id"]: DP.load(DP.image_dest(d)) for d in ts}
    rows = {m: DP.score_model(m, ts, gem_image) for m in (DP.GEMINI, DP.ON_GEMINI38U)}
    S = {m: DP.summarise(m, r, ts) for m, r in rows.items()}
    y38 = {r["id"]: r["year"] for r in rows[DP.ON_GEMINI38U]}
    own = [{**r, "y38": y38[r["id"]]} for r in rows[DP.GEMINI]
           if r["set"] == "owner" and r["truth_y"] is not None and r["id"] in y38]
    nit = [r for r in own if r.get("stratum") in ("on the page", "not on the page")]
    route = {"not_in_text": DP.paired(nit, "y38", "year"), "all_owner": DP.paired(own, "y38", "year"),
             "changed": sum(r["y38"] != r["year"] for r in own)}

    # the two image readers on the same requests: every document 3.8 was sent (step 2 and the owner's 122)
    reader = collections.Counter()
    pairs = []
    seconds, out_tokens, finish = [], [], collections.Counter()
    for d in ts:
        u = DP.load(DP.ULTRA38 / (d["id"].replace(":", "_") + ".json"))
        if u is None:
            continue
        g = gem_image.get(d["id"])
        seconds.append(u.get("seconds") or 0)
        out_tokens.append((u.get("tokens") or [None, None])[1] or 0)
        finish[u.get("finish")] += 1
        ok8, own8, _ = DP.DU.own_date(u)
        reader["sent"] += 1
        reader["parsed_38"] += bool(ok8)
        reader["found_38"] += own8 is not None
        if g is None:
            continue
        ok7, own7, _ = DP.DU.own_date(g)
        reader["same_text"] += _norm(u["text"]) == _norm(g.get("text"))
        reader["both"] += 1
        reader["parsed_37"] += bool(ok7)
        reader["found_37"] += own7 is not None
        reader["found_both"] += own7 is not None and own8 is not None
        reader["same_year"] += own7 is not None and own7 == own8
        reader["differ_both_found"] += own7 is not None and own8 is not None and own7 != own8
        truth = (d.get("truth") or {}).get("year")
        if d["set"] == "owner" and truth is not None:
            pairs.append({"id": d["id"], "truth_y": truth, "y37": own7, "y38": own8,
                          "step2": not DP.T.candidates(DP.doc_of(d)["text"])})
    def ow(ps):
        return {"n": len(ps), "right_37": sum(p["y37"] == p["truth_y"] for p in ps),
                "right_38": sum(p["y38"] == p["truth_y"] for p in ps),
                "wrong_37": sum(p["y37"] is not None and p["y37"] != p["truth_y"] for p in ps),
                "wrong_38": sum(p["y38"] is not None and p["y38"] != p["truth_y"] for p in ps),
                "only_38": sum(p["y38"] == p["truth_y"] and p["y37"] != p["truth_y"] for p in ps),
                "only_37": sum(p["y37"] == p["truth_y"] and p["y38"] != p["truth_y"] for p in ps)}
    owner_reader = {"all": ow(pairs), "step2": ow([p for p in pairs if p["step2"]])}
    for v in owner_reader.values():
        v["sign_p"] = sign_p(v["only_38"], v["only_37"])
    # the bench's date-image panel (date_image.score_one, the measures W46.date-image scored 3.7 with) on the owner's
    # 122 sent to 3.7 there, where 3.8 also has a reply (the route's frozen set leaves out the documents it cannot read)
    panel = {"3.7": collections.Counter(), "3.8": collections.Counter()}
    for d in ts:
        g = DP.CACHED_OWNER_IMAGE / ("image|" + d["id"] + ".json")
        u = DP.load(DP.ULTRA38 / (d["id"].replace(":", "_") + ".json"))
        if d["set"] != "owner" or not g.exists() or u is None:
            continue
        req = {"truth": {"year": (d.get("truth") or {}).get("year")}, "doc": d["id"][2:]}
        for k, rec in (("3.7", DP.load(g)), ("3.8", u)):
            sc = DP.DI.score_one(req, rec, {})
            panel[k]["n"] += 1
            for m in ("ok", "exact", "within1", "on_page"):
                panel[k][m] += bool(sc[m])
    keep = ("not_in_text", "step2_paired", "all_owner", "by_class", "du_vs_owner", "undated", "calls", "by_stratum")
    return {"route": {m: {k: S[m][k] for k in keep} for m in S}, "paired": route, "reader": dict(reader),
            "owner_reader": owner_reader, "image_panel": {k: dict(v) for k, v in panel.items()}, "finish": dict(finish),
            "median_s": round(statistics.median(seconds), 2) if seconds else None,
            "median_out_tokens": statistics.median(out_tokens) if out_tokens else None}


# --- rotation ----------------------------------------------------------------------------------------------------

def cloud_rule(a, llm):
    """rotation_report.load_heldout's vision=paddle>llm1 with another model's answers: its answer where Vision and
    PP-LCNet disagree or Vision abstains (Vision's if it abstains too), else the two locals' agreed answer."""
    esc = {k for k, v in a["vision=paddle>flag"].items() if v["escalated"]}
    missing = sorted(k for k in esc if k not in llm)
    if missing:
        raise SystemExit(f"{len(missing)} escalated turns have no answer, first {missing[:3]}")
    m = {}
    for k, v in a["vision"].items():
        if k not in a["paddle"]:
            continue
        if k in esc:
            r = llm[k]
            m[k] = {"found": r["found"] if r["found"] is not None else v["found"], "cost": r.get("cost") or 0.0,
                    "seconds": v["seconds"] + a["paddle"][k]["seconds"] + (r.get("seconds") or 0), "escalated": True}
        else:
            m[k] = {"found": v["found"], "cost": 0.0, "seconds": v["seconds"] + a["paddle"][k]["seconds"],
                    "escalated": False}
    return m, esc


def rotation_summary(pages, answers, owner):
    pids = list(pages)
    groups = {"heldout": pids, "heldout_boxes": [p for p in pids if pages[p]["set"] == "boxes"],
              "heldout_replaced": [p for p in pids if pages[p]["stratum"] == "replaced"]}
    t = REP.rebase(answers, owner)
    return {"bench": {g: REP.score(pages, t, [(p, x) for p in ps for x in RR.TURNS]) for g, ps in groups.items()},
            "pages": REP.page_figures(t, pids), "turns": REP.turn_figures(t, pids),
            "misses": [f"{k[0]}@{k[1]}:{REP.outcome(v['found'], k[1])}" for k, v in sorted(t.items())
                       if REP.outcome(v["found"], k[1]) in ("axis", "flip")]}


def rotation():
    pages, a, _ = REP.load_heldout()
    llm37 = a.pop("_llm")
    RR.use_set("heldout")
    try:
        llm38 = RR.done(ULTRA_ROT)
    finally:
        RR.use_set("main")
    owner = REP.owner_offsets()
    r37, esc = cloud_rule(a, llm37)
    r38, _ = cloud_rule(a, llm38)
    routes = {name: rotation_summary(pages, ans, owner)
              for name, ans in (("3.7", r37), ("3.8", r38), ("flag", a["vision=paddle>flag"]))}
    # answer for answer on the turns both were asked, against the owner's truth
    keys = sorted(set(llm37) & set(llm38))
    l7, l8 = REP.rebase(llm37, owner), REP.rebase(llm38, owner)
    def tally(ks):
        c = collections.Counter()
        for k in ks:
            o7, o8 = REP.outcome(l7[k]["found"], k[1]), REP.outcome(l8[k]["found"], k[1])
            c["n"] += 1
            c["exact_37"] += o7 == "exact"; c["exact_38"] += o8 == "exact"
            c["abstain_37"] += o7 == "abstain"; c["abstain_38"] += o8 == "abstain"
            c["wrong_37"] += o7 in ("axis", "flip"); c["wrong_38"] += o8 in ("axis", "flip")
            c["only_38"] += o8 == "exact" and o7 != "exact"; c["only_37"] += o7 == "exact" and o8 != "exact"
            c["same_answer"] += llm37[k]["found"] == llm38[k]["found"]
        out = dict(c)
        out["sign_p"] = sign_p(c["only_38"], c["only_37"])
        return out
    turned = REP.stored_turned(pages, a)
    agree = {}
    for pid in turned:
        if all((pid, t) in llm38 for t in RR.TURNS):
            agree[pid] = {"local": turned[pid]["offset"], "gemini37": REP.offset(llm37, pid),
                          "gemini38": REP.offset(llm38, pid), "owner": owner.get(pid)}
    s38 = [r.get("seconds") or 0 for r in llm38.values()]
    return {"pages": len(pages), "escalated_turns": len(esc), "asked": len(keys), "routes": routes,
            "answers_all": tally(keys), "answers_escalated": tally(sorted(esc & set(keys))),
            "stored_turned": agree, "owner_checked": len(owner),
            "median_s_38": round(statistics.median(s38), 2) if s38 else None,
            "median_s_37": round(statistics.median(r.get("seconds") or 0 for r in llm37.values()), 2)}


# --- report ------------------------------------------------------------------------------------------------------

def frac(k, n):
    return f"{100 * k / n:.1f}% ({k}/{n})" if n else "–"


def md(out):
    D, R, P = out["dating"], out["rotation"], out["probe"]
    g7, g8 = D["route"][DP.GEMINI], D["route"][DP.ON_GEMINI38U]
    pn, pa = D["paired"]["not_in_text"], D["paired"]["all_owner"]
    o, o2 = D["owner_reader"]["all"], D["owner_reader"]["step2"]
    rd = D["reader"]
    u7, u8 = g7["undated"]["false_year"], g8["undated"]["false_year"]
    rt = {k: R["routes"][k] for k in ("3.7", "3.8", "flag")}
    A, AE = R["answers_all"], R["answers_escalated"]
    L = ["# Gemini 3.8 Flash against 3.7 Flash on owner pages: dating image step and held-out rotation "
         "(W46.model-sweep-owner-gemini)", "",
         f"Gemini 3.8 Flash (revision `{', '.join(P['revisions'])}`, the only one that answered) on the owner's "
         f"Google AI Ultra plan through Colab's model proxy ({P['route']}), {P['saved']} replies, $0 (no API key; the "
         "W46.model-sweep ledger stays at $2.879 of $7). The requests are the frozen ones the 3.7 arms were scored on, "
         "byte for byte, with the model name swapped "
         "(`model_sweep_relay.py`). Colab refused `reasoning_effort` on the rotation request, so 3.8 answered "
         "rotation at its default reasoning; the dating request carries no reasoning setting and went whole. "
         "Scored by `model_sweep_ultra_score.py` from replies in hand.", "",
         "## Verdict", ""]
    L += [f"- **Dating.** With 3.8 as the image step on 3.7's trace replies, the route gets the owner's year on "
          f"{frac(pn['a_exact'], pn['n'])} of the owner documents whose year is not in their own text, against "
          f"{frac(pn['b_exact'], pn['n'])} with 3.7 (3.8 alone right on {pn['a_only']}, 3.7 alone on {pn['b_only']}, "
          f"sign test p = {pn['sign_p']}). On all {pa['n']} scored owner documents: {pa['a_exact']} against "
          f"{pa['b_exact']} (p = {pa['sign_p']}). False explicit years on the undated set: {frac(u8['k'], u8['n'])} "
          f"with 3.8, {frac(u7['k'], u7['n'])} with 3.7.",
          f"- **Rotation.** The held-out cloud rule (Vision and PP-LCNet agree, else the model) with 3.8: "
          f"{rt['3.8']['pages']['right']} of {rt['3.8']['pages']['n']} pages right at all four turns, "
          f"{rt['3.8']['pages']['wrong']} wrong at any turn; with 3.7: {rt['3.7']['pages']['right']} and "
          f"{rt['3.7']['pages']['wrong']}. On the {AE['n']} escalated turns alone 3.8 answers {AE['exact_38']} "
          f"right, 3.7 {AE['exact_37']} (3.8 alone {AE['only_38']}, 3.7 alone {AE['only_37']}, p = {AE['sign_p']}).",
          ""]
    L += ["## Dating: the image step", "",
          "The image request is `date_image`'s prompt on the document's upright 2,400 px pages (temperature 0, "
          "the same output cap). It was sent where the document's own text has no year candidate (step 2) and on the "
          "owner's 122 that W46.date-image-paid sent to 3.7, so the two readers are compared reply for reply.", "",
          "| | Gemini 3.7 route | 3.7 trace, 3.8 image |", "|---|---|---|",
          f"| Owner, year not in text | {DP.pc(g7['not_in_text'])} | {DP.pc(g8['not_in_text'])} |",
          f"| All owner documents | {DP.pc(g7['all_owner'])} | {DP.pc(g8['all_owner'])} |",
          f"| Image-class years right | {DP.pc(g7['by_class']['image']['exact'])} | "
          f"{DP.pc(g8['by_class']['image']['exact'])} |",
          f"| Certain years flagged Date Uncertain | {DP.pc(g7['du_vs_owner']['certain_flagged'])} | "
          f"{DP.pc(g8['du_vs_owner']['certain_flagged'])} |",
          f"| Uncertain years left unflagged | {DP.pc(g7['du_vs_owner']['uncertain_unflagged'])} | "
          f"{DP.pc(g8['du_vs_owner']['uncertain_unflagged'])} |",
          f"| Undated set, false explicit year | {DP.pc(u7)} | {DP.pc(u8)} |",
          f"| Image calls on the set | {g7['calls']['image']} | {g8['calls']['image']} |", "",
          f"Reply for reply ({rd.get('both', 0)} requests both answered; {rd.get('sent', 0)} sent to 3.8): 3.8 gave a "
          f"parseable reply on {rd.get('parsed_38', 0)}, 3.7 on {rd.get('parsed_37', 0)}; each names a quoted own date on "
          f"{rd.get('found_38', 0)} (3.8) and {rd.get('found_37', 0)} (3.7); where both name one they agree on the year "
          f"{rd.get('same_year', 0)} times and differ {rd.get('differ_both_found', 0)} times. {rd.get('same_text', 0)} of the "
          f"{rd.get('both', 0)} replies are the same text character for character once whitespace and code fences "
          f"are set aside; the rest differ in wording (a quote's punctuation, a `where` label) far more often than in "
          f"the year. On the owner documents "
          f"with a tagged year ({o['n']}), the reader's own year matches the tag on {o['right_38']} (3.8) and "
          f"{o['right_37']} (3.7), wrong on {o['wrong_38']} and {o['wrong_37']} (3.8 alone right {o['only_38']}, 3.7 "
          f"alone {o['only_37']}, p = {o['sign_p']}); on the step-2 documents among them ({o2['n']}): "
          f"{o2['right_38']} against {o2['right_37']} (p = {o2['sign_p']}).", "",
          f"3.8's replies: finish {D['finish']}, median {D['median_s']} s a reply through Colab's proxy (not the "
          f"API's latency), median {D['median_out_tokens']} output tokens.", ""]
    ip = D["image_panel"]
    L += [f"On the bench's date-image measures (`date_image.score_one`; the owner's 122 W46.date-image-paid sent to 3.7, "
          f"{ip['3.8']['n']} of them in this frozen set), the reader's own year matches the tag on {ip['3.8']['exact']} "
          f"(3.8) and {ip['3.7']['exact']} (3.7), within a year on {ip['3.8']['within1']} and {ip['3.7']['within1']}, and "
          f"a quote carries the tagged year on {ip['3.8']['on_page']} and {ip['3.7']['on_page']}. (3.7 scores 52, 58 "
          "and 56 on all 122 in date-image.md; the same code reproduces those figures.)", ""]
    L += ["## Rotation: the held-out cascade's cloud escalations", "",
          f"{R['pages']} held-out pages, four turns each. The cloud rule asks the model only on the "
          f"{R['escalated_turns']} turns where Vision abstains or disagrees with PP-LCNet; the {R['asked']} turns asked "
          "also hold every turn of the pages two local routes agree are stored turned (a third-family check). Scored "
          f"against the owner's checked turns ({R['owner_checked']} pages, `rotation-heldout-owner.json`).", "",
          "| Rule (119 pages) | Pages right at all 4 | Pages wrong at any | Turns exact | Turns wrong |",
          "|---|---|---|---|---|"]
    for k, lab in (("flag", "Vision = PP-LCNet, else flag ($0)"), ("3.7", "… else Gemini 3.7 Flash"),
                   ("3.8", "… else Gemini 3.8 Flash (Ultra)")):
        p, t = rt[k]["pages"], rt[k]["turns"]
        L.append(f"| {lab} | {p['right']}/{p['n']} | {p['wrong']}/{p['n']} | {t['exact']['pct']}% "
                 f"({t['exact']['lo']}-{t['exact']['hi']}) | {t['wrong']['pct']}% ({t['wrong']['lo']}-{t['wrong']['hi']}) |")
    L += ["", f"Answer for answer on all {A['n']} turns asked: exact {A['exact_38']} (3.8) and {A['exact_37']} (3.7), "
          f"wrong {A['wrong_38']} and {A['wrong_37']}, abstained {A['abstain_38']} and {A['abstain_37']}; the same answer "
          f"on {A['same_answer']}. 3.8 misses under the rule: {', '.join(rt['3.8']['misses']) or 'none'}; 3.7: "
          f"{', '.join(rt['3.7']['misses']) or 'none'}. Median {R['median_s_38']} s a reply for 3.8 through Colab, "
          f"{R['median_s_37']} s for 3.7 on the gateway.", ""]
    if R["stored_turned"]:
        L += ["Stored-turned pages (two local routes agree), the offset each reads:", "",
              "| Page | Local routes | Gemini 3.7 | Gemini 3.8 | Owner |", "|---|---|---|---|---|"]
        for pid, v in sorted(R["stored_turned"].items()):
            L.append(f"| `{pid}` | {v['local']} | {v['gemini37']} | {v['gemini38']} | {v['owner']} |")
        L.append("")
    L += card(
        "dating: the owner's date tags on his 300 (year, and Date Uncertain for the flag rates), and for the undated "
        "set his page-date rulings where he ruled and the Gemini 3.7 image pass's own reading elsewhere (so 3.7 is "
        "partly its own judge there; reported apart in date-route-pipeline.md). Rotation: the owner's checked "
        "stored turns of the held-out pages, the turn applied being known by construction.",
        "the frozen sets the 3.7 arms were scored on (date_route_pipeline targets: no year candidate in the own text, "
        "or among the owner's 122 sent to 3.7; the held-out rotation set's escalations and stored-turned turns), "
        "never chosen by either model's answers.",
        "the same request bodies byte for byte, the model name swapped; the same trace replies under both dating "
        "rows, so they differ by the image step alone; 3.8 answered rotation without `reasoning_effort` (Colab "
        "refused it), so its rotation arm is 3.8 at its default reasoning against 3.7 at low.",
        "one run each at temperature 0. The dating rerun floor is a same-year rate of 94% between two identical runs "
        "(date-undated.md), so a gap of a few documents is inside it; paired gaps by an exact sign test on the "
        "discordant pairs, Wilson intervals on single rates, page-clustered intervals on turn rates.",
        "3.8 Flash on the Ultra plan's Colab proxy, not the paid API the app calls (the same model name; latency and "
        "any proxy-side settings are not the API's); owner pages only (the public counterparts are not rerun); the "
        "dating trace step stays on 3.7, so the full 3.8 route is not measured end to end. The proxy names the model "
        f"`{', '.join(P['revisions'])}` on every reply and lists it beside 3.6 Flash, 3.5 Flash-Lite and 3.1 Pro (no 3.7), "
        "and the replies differ from 3.7's in wording and timing; that it serves different weights from 3.7 is the "
        "proxy's statement, not something these replies can prove.")
    return "\n".join(L) + "\n"


def main():
    probe = json.loads((ARTIFACTS / "probe.json").read_text())
    out = {"item": "W46.model-sweep-owner-gemini",
           "probe": {k: probe.get(k) for k in ("model", "revisions", "route", "dropped_params", "saved", "checked")},
           "dating": dating(), "rotation": rotation()}
    RESULTS_JSON.write_text(json.dumps(out, indent=1, default=str) + "\n")
    RESULTS.write_text(md(out))
    print(json.dumps({"dating": out["dating"]["paired"], "owner_reader": out["dating"]["owner_reader"],
                      "rotation": {k: v["pages"] for k, v in out["rotation"]["routes"].items()},
                      "escalated": out["rotation"]["answers_escalated"]}, indent=1))
    print(f"-> {RESULTS}")


if __name__ == "__main__":
    main()
