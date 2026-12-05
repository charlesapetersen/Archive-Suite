#!/usr/bin/env python3
"""Aggregate the W52 replay with the W46 dating and rotation scorers."""
from __future__ import annotations

from collections import Counter, defaultdict
from itertools import combinations
import json
import random
import statistics

import model_sweep_chatgpt as run
import model_sweep_ultra_score as ultra
from model_sweep_ultra_score import DP, REP, RR, frac
from seg_card import card

RESULT = ultra.RESULTS.with_name("model-sweep-owner-chatgpt.json")
BASE37 = "gemini-3.7-flash"
BASE38 = "gemini-3.8-flash"
FLAG = "local-flag"
LABELS = {BASE37: "Gemini 3.7 Flash", BASE38: "Gemini 3.8 Flash", FLAG: "Vision + PP-LCNet, else flag",
          **run.MODELS}


def load_replies(root, rows, models):
    dating = {m: {} for m in models}
    rotation = {m: {} for m in models}
    stats = {}
    for model in models:
        times, usage = defaultdict(list), Counter()
        for row in rows:
            rec = run.cached(root, row, model)
            if rec is None:
                raise ValueError(f"{model}: collect all {len(rows)} replies before scoring.")
            arm = row["arm"]
            times[arm].append(rec["seconds"])
            usage.update(rec.get("usage") or {})
            if arm == "dating":
                dating[model][row["job"][1]] = rec
            else:
                page, turn, _ = row["job"]
                rotation[model][page, turn] = {"found": run.frozen.rotation_found(row, rec["text"]),
                                              "seconds": rec["seconds"], "cost": 0}
        stats[model] = {"median_seconds": {arm: round(statistics.median(v), 2) for arm, v in times.items()},
                        "replies": {arm: len(v) for arm, v in times.items()}, "codex_tokens": dict(usage)}
    return dating, rotation, stats


def compare_flags(new, old):
    """Linked binary outcomes, with an exact two-sided test on the discordant pairs."""
    pairs = list(zip(new, old, strict=True))
    wins = sum(a and not b for a, b in pairs)
    losses = sum(b and not a for a, b in pairs)
    return {"n": len(pairs), "new": sum(a for a, _ in pairs), "old": sum(b for _, b in pairs),
            "new_only": wins, "old_only": losses, "sign_p": ultra.sign_p(wins, losses)}


def paired_dating(new, old):
    result = compare_flags(new, old)
    result["delta_pp_ci"] = clustered_difference(dict(enumerate(new)), dict(enumerate(old)), lambda i: i)
    return result


def date_arms(dating):
    ts = DP.targets()
    gem37 = {d["id"]: DP.load(DP.image_dest(d)) for d in ts}
    jobs = list(next(iter(dating.values())))
    gem38 = {doc: DP.load(DP.ULTRA38 / (doc.replace(":", "_") + ".json")) for doc in jobs}
    if any(gem37.get(doc) is None or gem38[doc] is None for doc in jobs):
        raise ValueError("Missing a paired Gemini dating baseline")
    arms = {BASE37: {doc: gem37[doc] for doc in jobs}, BASE38: gem38, **dating}
    route, reader, panel = {}, {}, {}
    reader_flags, route_flags = {}, {}
    for model, replies in arms.items():
        scored = DP.score_model(DP.GEMINI, ts, gem37, image_replies=replies)
        summary = DP.summarise(DP.GEMINI, scored, ts)
        route[model] = {k: summary[k] for k in ("not_in_text", "all_owner", "du_vs_owner", "undated", "calls")}
        owner = [r for r in scored if r["set"] == "owner" and r["truth_y"] is not None]
        near = [r for r in owner if r.get("stratum") in ("on the page", "not on the page")]
        route_flags[model] = {k: [r["year"] == r["truth_y"] for r in rs]
                              for k, rs in (("owner", owner), ("not_in_text", near))}

        reader[model], panel[model] = Counter(), Counter()
        reader_flags[model] = []
        for d in ts:
            doc = d["id"]
            if doc not in replies:
                continue
            rec = replies[doc]
            ok, own, _ = DP.DU.own_date(rec)
            reader[model].update({"n": 1, "parsed": bool(ok), "quoted_own_year": own is not None})
            truth = (d.get("truth") or {}).get("year")
            if d["set"] != "owner":
                continue
            if truth is not None:
                reader_flags[model].append(own == truth)
                reader[model].update({"owner_n": 1, "owner_exact": own == truth,
                                      "owner_wrong": own is not None and own != truth})
            if (DP.CACHED_OWNER_IMAGE / ("image|" + doc + ".json")).exists():
                req = {"truth": {"year": truth}, "doc": doc[2:]}
                result = DP.DI.score_one(req, rec, {})
                panel[model].update({"n": 1, **{k: bool(result[k]) for k in ("ok", "exact", "within1", "on_page")}})
    pairs = {}
    for a, b in comparisons(dating):
        pairs[a + " vs " + b] = {
            "quoted_own_year": paired_dating(reader_flags[a], reader_flags[b]),
            **{k: paired_dating(route_flags[a][k], route_flags[b][k]) for k in ("owner", "not_in_text")},
        }
    return {"route": route, "reader": reader, "image_panel": panel, "paired": pairs}


def comparisons(candidates):
    for a in candidates:
        for b in (BASE37, BASE38):
            yield a, b
    yield from combinations(candidates, 2)


def clustered_difference(new, old, key_page, seed=46, rounds=4000):
    """Paired 95% bootstrap interval, drawing whole pages with all their observed turns."""
    by_page = defaultdict(lambda: [0, 0])
    for key, exact in new.items():
        page = by_page[key_page(key)]
        page[0] += exact - old[key]
        page[1] += 1
    clusters = list(by_page.values())
    rng = random.Random(seed)
    estimates = []
    for _ in range(rounds):
        sample = rng.choices(clusters, k=len(clusters))
        estimates.append(sum(d for d, _ in sample) / sum(n for _, n in sample))
    estimates.sort()
    return [round(100 * estimates[i], 2) for i in (int(0.025 * rounds), int(0.975 * rounds) - 1)]


def paired_rotation(new, old, key_page):
    keys = sorted(new)
    if new.keys() != old.keys():
        raise ValueError("Rotation comparison must use identical support")
    result = compare_flags([new[k] for k in keys], [old[k] for k in keys])
    result.pop("sign_p")  # the four turns of a page are correlated
    result["delta_pp_ci"] = clustered_difference(new, old, key_page)
    return result


def rotation_arms(answers):
    pages, local, _ = REP.load_heldout()
    llm37 = local.pop("_llm")
    original = RR.SET
    RR.use_set("heldout")
    try:
        llm38 = RR.done(ultra.ULTRA_ROT)
    finally:
        RR.use_set(original)
    owner = REP.owner_offsets()
    arms = {BASE37: llm37, BASE38: llm38, **answers}
    if any(arm.keys() != llm37.keys() for arm in arms.values()):
        raise ValueError("Rotation arm differs from the frozen request support")
    esc = {k for k, v in local["vision=paddle>flag"].items() if v["escalated"]}
    pids = list(pages)
    route = {FLAG: ultra.rotation_summary(pages, local["vision=paddle>flag"], owner)}
    direct, paired = {}, {}
    exact, correct_pages, wrong_pages = {}, {}, {}
    for model, arm in arms.items():
        cascade, _ = ultra.cloud_rule(local, arm)
        route[model] = ultra.rotation_summary(pages, cascade, owner)
        rebased = REP.rebase(arm, owner)
        outcomes = {k: REP.outcome(v["found"], k[1]) for k, v in rebased.items()}
        direct[model] = {name: Counter(outcomes[k] for k in keys) for name, keys in
                         (("asked", outcomes), ("escalated", esc), ("check_only", outcomes.keys() - esc))}
        exact[model] = {k: v == "exact" for k, v in outcomes.items()}
        whole = REP.rebase(cascade, owner)
        page_outcomes = {pid: [REP.outcome(whole[pid, turn]["found"], turn) for turn in RR.TURNS] for pid in pids}
        correct_pages[model] = {pid: all(o == "exact" for o in v) for pid, v in page_outcomes.items()}
        wrong_pages[model] = {pid: any(o in ("axis", "flip") for o in v) for pid, v in page_outcomes.items()}

    for a, b in comparisons(answers):
        paired[a + " vs " + b] = {
            "asked": paired_rotation(exact[a], exact[b], lambda k: k[0]),
            "escalated": paired_rotation({k: exact[a][k] for k in esc}, {k: exact[b][k] for k in esc}, lambda k: k[0]),
            "all_turns_exact": paired_rotation(correct_pages[a], correct_pages[b], lambda k: k),
            "any_turn_wrong": paired_rotation(wrong_pages[a], wrong_pages[b], lambda k: k),
        }
        paired[a + " vs " + b]["asked"]["same_answer"] = sum(
            arms[a][k]["found"] == arms[b][k]["found"] for k in llm37)
    for row in route.values():
        del row["misses"]  # only aggregate results leave the private cache
    turned = REP.stored_turned(pages, local)
    return {"routes": route, "direct": direct, "paired": paired, "escalated_turns": len(esc), "asked": len(llm37),
            "owner_checked": len(owner), "stored_turned_check": {
                model: {"n": sum(pid in owner and all((pid, t) in flags for t in RR.TURNS) for pid in turned),
                        "matches_owner": sum(all(flags.get((pid, t), False) for t in RR.TURNS)
                                             for pid in turned if pid in owner)}
                for model, flags in exact.items()}}


def rate(x):
    return frac(x["k"], x["n"])


def markdown(out):
    date, rot = out["dating"], out["rotation"]
    lines = [
        "# GPT-6.2 Astra and GPT-6.1 Terra on owner-page dating and rotation",
        "",
        f"Both models answered the 179 dating and 61 rotation requests through the signed-in Codex app server "
        f"at low effort. API spend was ${out['spent_usd']}. The prompt fragments and JPEG bytes and their order "
        "match every request in the Gemini replay.",
        "",
        "The paired results show a small dating gap from Gemini, with too few documents separating the routes to "
        "rank them confidently. The rotation choices match across all four models. Terra was faster than Astra "
        "on both tasks through Codex at the observed accuracy.",
        "",
        "The settings route table records the two GPT variants as subscription measurements. The Processor's "
        "dating image step uses a remote gateway. Direct OpenAI key rotation uses the run's OCR model, and "
        "Local Agent rotation uses the local fallback.",
        "",
        "## Dating",
        "",
        "The dating route keeps Gemini 3.7 Flash's cached OCR-text judgments and substitutes only the image answer. "
        "The image-reader scores below also show what the model returned before the route used it.",
        "",
        "| Model | Parsed image replies | Quoted own year matches tag | Route correct, year absent from text | "
        "Route correct, all tagged years | False explicit year on undated set |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for model, row in date["route"].items():
        r = date["reader"][model]
        lines.append(f"| {LABELS[model]} | {r['parsed']}/{r['n']} | {r['owner_exact']}/{r['owner_n']} | "
                     f"{rate(row['not_in_text'])} | {rate(row['all_owner'])} | {rate(row['undated']['false_year'])} |")
    lines += ["", "The original date-image panel overlaps on 118 documents.", "",
              "| Model | Exact assigned year | Within one year | Quote carries tagged year |",
              "|---|---:|---:|---:|"]
    for model, r in date["image_panel"].items():
        lines.append(f"| {LABELS[model]} | {r['exact']}/{r['n']} | {r['within1']}/{r['n']} | {r['on_page']}/{r['n']} |")
    lines += ["", "### Paired dating comparisons", "",
              "Each cell shows cases only the first model got right, cases only the second got right, the "
              "two-sided exact sign-test p-value, and the paired 95% bootstrap interval in percentage points.", "",
              "| First vs second | Quoted own year | Route, year absent from text | Route, all tagged years |",
              "|---|---:|---:|---:|"]
    for pair, r in date["paired"].items():
        cells = [f"{v['new_only']} / {v['old_only']} (p={v['sign_p']}) [{v['delta_pp_ci'][0]}, {v['delta_pp_ci'][1]}]"
                 for v in (r["quoted_own_year"], r["not_in_text"], r["owner"])]
        lines.append(f"| {pair} | {' | '.join(cells)} |")
    lines += ["", "## Held-out rotation", "",
              f"The cascade uses the model on {rot['escalated_turns']} disagreements or Vision abstentions. "
              f"The {rot['asked']} model requests also include the separate check on pages that two local routes "
              f"read as stored turned. The full cascade scores all four turns of 119 pages.",
              "",
              "| Fallback | Exact on all 61 requested turns | Exact on 45 escalations | Pages right at all four turns | "
              "Pages wrong at any turn |",
              "|---|---:|---:|---:|---:|"]
    for model, r in rot["routes"].items():
        direct = rot["direct"].get(model)
        asked = f"{direct['asked'].get('exact', 0)}/{rot['asked']}" if direct else "—"
        escalated = f"{direct['escalated'].get('exact', 0)}/{rot['escalated_turns']}" if direct else "—"
        p = r["pages"]
        lines.append(f"| {LABELS[model]} | {asked} | {escalated} | {p['right']}/{p['n']} | {p['wrong']}/{p['n']} |")
    lines += ["", "| Model | Wrong axis or flip on 61 requests | Abstentions | Stored-turned checks matching the owner |",
              "|---|---:|---:|---:|"]
    for model, direct in rot["direct"].items():
        asked = direct["asked"]
        checks = rot["stored_turned_check"][model]
        lines.append(f"| {LABELS[model]} | {asked.get('axis', 0) + asked.get('flip', 0)} | "
                     f"{asked.get('abstain', 0)} | {checks['matches_owner']}/{checks['n']} |")
    lines += ["", "### Paired rotation comparisons", "",
              "Each cell gives the first-only and second-only counts and the 95% interval for the difference "
              "in percentage points. The interval resamples whole pages.", "",
              "| First vs second | Exact, all requested turns | Exact, escalations | Pages exact at all four turns | "
              "Pages wrong at any turn | Same answer on requested turns |",
              "|---|---:|---:|---:|---:|---:|"]
    for pair, r in rot["paired"].items():
        cells = [f"{v['new_only']} / {v['old_only']} [{v['delta_pp_ci'][0]}, {v['delta_pp_ci'][1]}]"
                 for v in r.values()]
        lines.append(f"| {pair} | {' | '.join(cells)} | {r['asked']['same_answer']}/{rot['asked']} |")
    lines += ["", "## Subscription latency", "",
              "| Model | Median dating reply | Median rotation reply |", "|---|---:|---:|"]
    for model, row in out["collection"].items():
        t = row["median_seconds"]
        lines.append(f"| {LABELS[model]} | {t['dating']} s | {t['rotation']} s |")
    lines += ["", *card(
        "Dating matches the owner's Finder year tags. On the undated set, the scorer uses owner rulings where "
        "available and Gemini 3.7's image reading elsewhere. Rotation uses the applied turn and the owner's "
        f"stored-turn corrections on {rot['owner_checked']} pages.",
        "The frozen W46 replay selected readable documents with no year candidate in their own text plus readable "
        "documents from the original 122-document image pass. Rotation uses the same held-out disagreements, Vision "
        "abstentions and stored-turned checks established before the GPT runs.",
        "All 240 request hashes match the saved Gemini replay. The Codex transport preserves the prompt fragments, "
        "JPEG bytes and ordering as submitted to the app server. Codex adds its own instructions and does not expose "
        "the Gemini runs' temperature or output cap. Both GPT models used low effort.",
        "One completed turn per model and request. Dating uses the existing W46 scorer and exact sign tests. "
        "The prior dating rerun returned the same year on 85/90 documents. The paired comparisons are exploratory. "
        "Rotation bootstrap intervals resample whole pages because turns of a page are correlated. If two arms "
        "agree on every page, the resampled difference is zero throughout this sample.",
        "Owner pages and the ChatGPT subscription route. The selected model IDs and low effort were acknowledged "
        "by Codex. Paid OpenAI API behavior, public-set generalization and an end-to-end GPT dating pipeline "
        "require their own measurements.",
    )]
    lines += ["Run `model_sweep_chatgpt.py score` with the lab Python and the private cache to reproduce this "
              "report. [Collector and score entry point](../scripts/segbench/model_sweep_chatgpt.py)"]
    return "\n".join(lines) + "\n"


def publish(root, rows, models):
    if set(models) != run.MODELS.keys():
        raise ValueError("Collect both GPT arms before publishing this report")
    dating, rotation, stats = load_replies(root, rows, models)
    out = {"item": run.TAG, "route": "signed-in Codex app server (ChatGPT subscription)", "effort": run.EFFORT,
           "spent_usd": 0, "requests": run.frozen.summarise(rows), "collection": stats,
           "dating": date_arms(dating), "rotation": rotation_arms(rotation)}
    report = markdown(out)
    RESULT.write_text(json.dumps(out, indent=1) + "\n")
    RESULT.with_suffix(".md").write_text(report)
    print(f"Wrote {RESULT.name} and {RESULT.with_suffix('.md').name}")
