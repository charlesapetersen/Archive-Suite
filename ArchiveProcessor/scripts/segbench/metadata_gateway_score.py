#!/usr/bin/env python3
"""Score the frozen-panel gateway replies. Only aggregate counts and fingerprints leave the cache."""
from collections import Counter
import hashlib
import json
from pathlib import Path
import random
import statistics
import subprocess

import date_tagging as DT
import metadata_gateway_replay as R
import metadata_unified_score as S

IFS, IF, ET = S.IFS, S.IF, S.ET
OUT = R.PROCESSOR / "segbench-results/metadata-gateway-replay"
BOOT = 10000


def pair(rows):
    """Accuracy or event rate, paired by document, with a percentile bootstrap."""
    n = len(rows)
    if not n:
        return None
    counts = Counter(rows)
    a = sum(x for x, _ in rows)
    b = sum(y for _, y in rows)
    differences = [y - x for x, y in rows]
    rng = random.Random(4621)
    draws = sorted(sum(rng.choices(differences, k=n)) / n for _ in range(BOOT))
    return {"n": n, "separate": a, "combined": b, "delta": (b - a) / n,
            "lo": draws[int(BOOT * .025)], "hi": draws[int(BOOT * .975) - 1],
            "only_separate": counts[(True, False)], "only_combined": counts[(False, True)]}


def item_reading(reading):
    return {"kind": reading.get("kind"), "title": reading.get("title"), "byline": reading["byline"],
            "publication": reading.get("publication"),
            "publication_date": IF.date_of(reading.get("publicationDate")),
            "recipient_place": reading["recipientPlace"]}


def item_scores(results, d_ids):
    rows, _, key, answers, fixes = IFS.load()
    folded, _ = IFS.fold(rows, key, answers, fixes)
    skip = {x["doc"] for x in R.read(Path(IFS.RETRUTH_JSON))["counts"]["sideways"]}
    universe = [t for t in folded if t["id"] in d_ids - skip]
    out = {}
    for f in IFS.FIELDS:
        owner, drafted, fills, blank_errors = [], [], [], []
        kinds = IF.SCOPE[f]
        for t in universe:
            if f in t["unknown"] or (kinds is not None and t["label"]["kind"] not in kinds):
                continue
            row = results[t["id"]]
            if row.get("separateItem") is None or row.get("item") is None:
                continue
            ta = t["label"][f]
            av, bv = (item_reading(row[k])[f] for k in ("separateItem", "item"))
            present = IF.filled(f, ta)

            def right(v):
                if not IF.filled(f, v) or not present:
                    return not IF.filled(f, v) and not present
                return IF.field_match(f, v, ta, "ed2")

            flags = (right(av), right(bv))
            if t["owner"].get(f):
                owner.append(flags)
                if present:
                    fills.append(flags)
                else:
                    blank_errors.append(tuple(not v for v in flags))
            else:
                drafted.append(flags)
        out[f] = {"owner": pair(owner), "populated": pair(fills), "blank_errors": pair(blank_errors),
                  "draft": pair(drafted)}
    return out, len(d_ids & skip)


def entity_scores(results, d_ids):
    truth = {t["id"]: t for t in ET.load_truth() if t["id"] in d_ids}
    rows = list(S.P.rows())
    S.E8.validate_replies(S.ENTITY_WINDOWS, rows)
    features = {"sender": "senders", "recipient": "recipients", "sending_place": "sendingPlaces"}
    unified = {i: {f: (v["names"] or {}).get(key, []) for f, key in features.items()}
               for i, v in results.items() if i in truth and v.get("names") is not None}
    baselines = {arm: S.P.preds(arm, S.E8.CACHE)[0] for arm in ("8k", "8k-b")}
    baselines["tagging"] = {i: v for i in truth if (v := S.tagging_entities(i)) is not None}

    def compare(a, b):
        out = {}
        for f in ET.FIELDS:
            group = {}
            for label in ("all", "owner", "draft"):
                ids = [i for i in sorted(truth.keys() & a.keys() & b.keys())
                       if f not in truth[i].get("unscored", ())
                       and (label == "all" or (f in truth[i].get("owner_checked", ())) == (label == "owner"))]
                if ids:
                    delta = S.P.paired(a, b, ids, truth, f)
                    for name, p in (("separate", a), ("combined", b)):
                        delta[name] = S.P.f1(tuple(map(sum, zip(*(S.P.doc_counts(truth[i], p[i], f) for i in ids)))))
                    group[label] = delta
            out[f] = group
        return out

    return {"panel": len(truth), "baselines": {arm: compare(p, unified) for arm, p in baselines.items()},
            "repeat_floor": compare(baselines["8k"], baselines["8k-b"])}


def date_scores(docs, results):
    tags = IFS.owner_tags(docs)
    frames = {"exact year": [], "month": [], "exact year and month": [], "false explicit year": [],
              "wrong own-evidence year": [], "any wrong year": [], "Date Uncertain": [],
              "explicit year on a tagless document": [], "any year on a tagless document": []}
    by_class = {}
    evidence = {"separate": Counter(), "combined": Counter()}
    trace = Counter()
    for d in docs:
        i = d["id"]
        a, b = (results[i][k + "Date"] for k in ("separate", "combined"))
        for label, date in (("separate", a), ("combined", b)):
            evidence[label][date["evidence"]] += 1
            trace[label] += date["traceParsed"]
            trace[label + "_sent_with"] += bool(date.get("sentWith"))
        if i not in tags:
            cls, _ = DT.truth_of(R.CS.read_tags(Path(R.CS.CORPUS, d["pages"][0])))
            trace["no_year_tag_" + cls] += 1
            for k, fn in (("explicit year on a tagless document", lambda v: "year" in v and not v["uncertain"]),
                          ("any year on a tagless document", lambda v: "year" in v)):
                frames[k].append((fn(a), fn(b)))
            continue
        year, month, cls = tags[i]

        def wrong(date):
            return date.get("year") is not None and date["year"] != year

        year_pair = tuple(v.get("year") == year for v in (a, b))
        frames["exact year"].append(year_pair)
        by_class.setdefault(cls, []).append(year_pair)
        if month is not None:
            frames["month"].append(tuple(v.get("month") == month for v in (a, b)))
            frames["exact year and month"].append(tuple(v.get("year") == year and v.get("month") == month
                                                        for v in (a, b)))
        frames["false explicit year"].append(tuple(wrong(v) and not v["uncertain"] for v in (a, b)))
        frames["wrong own-evidence year"].append(tuple(wrong(v) and v["evidence"] in ("text", "image")
                                                      for v in (a, b)))
        frames["any wrong year"].append(tuple(map(wrong, (a, b))))
        frames["Date Uncertain"].append(tuple(v["uncertain"] for v in (a, b)))
    return {"pairs": {k: pair(v) for k, v in frames.items()},
            "by_tag_class": {k: pair(v) for k, v in by_class.items()},
            "evidence": evidence, "counts": trace}


def get_attempt(cache, stage, ident):
    record = cache.get((stage, ident))
    return record.get("raw") if record and record.get("status") == 200 else None


def score():
    docs = R.panel()
    requests = R.read(R.ROOT / "images/requests.json")
    attempts = list(R.prior_attempts())
    index = {(a["stage"], a["id"]): a for a in attempts}
    planned = list(R.jobs(R.CAPS))
    expected = {job[:2]: hashlib.sha256(R.payload_for(job)).hexdigest() for job in planned}
    if expected != {k: record["request_sha256"] for k, record in index.items()}:
        raise SystemExit("The frozen panel has missing, extra or mismatched requests")
    answers = {}
    for d in docs:
        i = d["id"]
        item = S.IR.reply_path("drafts/gemini", i)
        tagging = S.IR.reply_path("tagging", i)
        controls = {}
        for label, path, images, prompt, effort in (
            ("item", item, S.IR.images(d), S.IR.prompt_for(d), "low"),
            ("tagging", tagging, [], S.IR.tagging_prompt(d), None),
        ):
            _, settings, digest = S.IR.request_of(R.G.MODEL, images, prompt, effort)
            record = S.IR.cached(path, settings, digest)
            if record is None:
                raise SystemExit(f"Historical {label} comparator does not match its request")
            controls[label] = record.get("raw")
        answers[i] = {"unified": get_attempt(index, "unified", i), "trace": get_attempt(index, "trace", i),
                      "image": get_attempt(index, "dateImage", i), **controls}
    path = R.ROOT / "answers.json"
    R.write(path, answers)
    out = R.ROOT / "results.json"
    subprocess.run([R.ROOT / "replay", "evaluate", R.ROOT / "docs.json", out, path], check=True)
    results = {r["id"]: r for r in R.read(out)}
    ids = set(results)
    item, sideways = item_scores(results, ids)
    date = date_scores(docs, results)
    entity = entity_scores(results, ids)
    meta = {stage: {"attempted": len(rs), "http_200": sum(a.get("status") == 200 for a in rs),
                    "spend_usd": sum(a.get("bill", 0) for a in rs) / 1e9,
                    "accounted_usd": sum(R.charged(a) for a in rs) / 1e9,
                    "finish": dict(Counter(a.get("finish_reason") for a in rs)),
                    "median_seconds": statistics.median(a["wall_s"] for a in rs),
                    "input_tokens": sum(a["usage"]["prompt_tokens"] for a in rs),
                    "output_tokens": sum(max(a["usage"]["completion_tokens"],
                                            a["usage"].get("total_tokens", 0) - a["usage"]["prompt_tokens"]) for a in rs)}
            for stage in R.CAPS if (rs := [a for a in attempts if a["stage"] == stage])}
    result = {"panel_sha256": R.PANEL_SHA, "panel": len(docs), "panel_parts": dict(Counter(d["part"] for d in docs)),
              "combined_images": sum(len(r["unifiedPages"]) for r in requests),
              "date_images": sum(len(r["datePages"]) for r in requests),
              "bill_usd": sum(a.get("bill", 0) for a in attempts) / 1e9,
              "accounted_usd": sum(R.charged(a) for a in attempts) / 1e9, "calls": meta,
              "forecast_usd": R.estimate(planned),
              "summed_reservation_usd": {k: v / 1e9 for k, v in R.reservation(planned).items()},
              "aggregate_request_sha256": R.M.sha(json.dumps(sorted((a["stage"], a["id"], a["request_sha256"])
                                                                   for a in attempts))),
              "route": R.read(R.ROOT / "route.json"),
              "reply_model": sorted({a["response_model"] for a in attempts if a.get("response_model")}),
              "deployments_observed": len({a["deployment"] for a in attempts if a.get("deployment")}),
              "unified_parsed": sum(r["parsed"] for r in results.values()),
              "separate_item_parsed": sum("separateItem" in r for r in results.values()),
              "image_parsed": sum(r.get("imageParsed") is True for r in results.values()),
              "proposed_relations": sum(r["proposedRelation"] for r in results.values()),
              "in_panel_relations": sum("combinedCover" in r for r in results.values()),
              "out_of_panel_proposals_with_own_date": sum(
                  r["proposedRelation"] and "combinedCover" not in r and r["combinedDate"]["evidence"] in ("text", "image")
                  for r in results.values()),
              "dates": date, "items": item, "sideways_excluded": sideways, "entities": entity}
    OUT.with_suffix(".json").write_text(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    print("Scored", result["panel"], "documents. Gateway bill", result["bill_usd"])
