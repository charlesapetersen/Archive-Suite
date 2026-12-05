#!/usr/bin/env python3
"""W49.proc-metadata-consolidate: one unified structured metadata call against the app's separate calls, scored on the
item-field set's 299 documents.

    python3 metadata_unified_score.py            # segbench-results/metadata-unified.md and .json (aggregates only)
    python3 metadata_unified_score.py --lead --lead-panel-size 150 --name all-arms

Offline and $0: every reply it scores is already in the bench cache. It reads the corpus's Finder tags with getxattr(2)
(corpus_survey.read_tags, through item_fields_score.owner_tags), nothing else there, and writes nothing in it.

The arms (metadata_unified.PROMPT, the frozen pack's prompt, on the Vision text of the 299 with three neighbours'
openings and the rule dates): every `replies/<arm>/` folder of the metadata-unified cache other than the Mac pilot's,
each reply checked against the prompt as it now renders (a reply to a changed prompt is refused):
`unified-gemini3.8-flash` (metadata_unified_gemini.py: AI Studio, personal key, thinking low) and
`unified-qwen3.6-27b` (metadata_unified.py collect: Sherlock, vLLM, thinking off).

The baselines, the app's separate calls as the bench cache already holds them on the same documents' Vision text:
- tagging: item_fields_retruth's `tagging` replies, the app's tagging prompt of 2026-11-05 on the first 3,000
  characters and three neighbours' 300 (Gemini 3.7 Flash, gateway, no thinking setting); gives the year, month and
  Date Uncertain the app would write before the dating call, the kind (format), and the one-string author, recipient
  and location fields.
- entity: ent_8k_paired's two pairs on the 138 correspondence documents (Gemini 3.8 Flash, AI Studio, no thinking
  setting): `shipped`/`shipped-b` are the historical 3,000; `8k`/`8k-b` match the shipped cloud cap. All are
  Vision-text proposal diagnostics. The Mac retains 3,000 but has no app-matched pair here.
- item: item_fields_retruth's drafter A reading, the item-field prompt on the page images and the 16,000-character
  text (Gemini 3.7 Flash, gateway, low reasoning), which is the app's item-field call's shape (prompts.md §10) and
  also drafted the truth, so it is judged on the owner-checked pairs as item_fields_score judges it.
- the dating trace (prompts.md §9) has no run on this set: its measured set is date_traceable's owner 300
  (segbench-results/date-route-pipeline.md). Its cost and latency enter the per-document baseline from that ledger.

Truth. Entities: ent_truth.load_truth() as it now stands (the owner's answers and the sending-place rule), scored by
ent_truth_owner.scores (edit-distance-2 precision, recall and F1 per field, the place by city) and ent_score_paid's
paired bootstrap. Item fields: item_fields_score's folded truth (every answered sheet), its pairs, stratified
precision, fill verdict and by-part scores, so the unified rows read like item-fields-score.md's. Dates: the owner's
Finder year and month tags on the document's first page (date_tagging.truth_of), exact year, within one, month where
tagged; the unified call's quote is checked as DateRoute.evidenceCheck checks it (in the cited text, carrying the
year). Enclosure proposals have no truth here (the 15 owner cases of date_enclosure are ABBYY text): rates, cue words
and quote validity are reported. Subject tags have no truth: counts only.

Published per-1,000 figures are projections from the indicated ledgers and assumed shares. Matched mixes use actual
dispatch counts on paired documents; there is no such baseline ledger here. See the report for the comparison design.
Run from scripts/segbench.
"""
from __future__ import annotations

import argparse
import collections
import datetime
import json
import math
import os
import re
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import date_scorers as DS  # noqa: E402
import ent_8k_paired as E8  # noqa: E402
import ent_score as ES  # noqa: E402
import ent_score_paid as P  # noqa: E402
import ent_truth as ET  # noqa: E402
import ent_truth_owner as EO  # noqa: E402
import item_fields as IF  # noqa: E402
import item_fields_retruth as IR  # noqa: E402
import item_fields_score as IFS  # noqa: E402
import metadata_unified as M  # noqa: E402
import metadata_unified_gemini as MG  # noqa: E402
import metadata_unified_lead as ML  # noqa: E402

RESULTS = os.path.join(HERE, "..", "..", "segbench-results", "metadata-unified.md")
REHEARSAL = os.path.expanduser("~/Library/Caches/ArchiveSuiteRehearsal")
ARM_NAMES = {
    "unified-gemini3.8-flash": ("Gemini 3.8 Flash, unified call (AI Studio, thinking low)", "gemini", M.HISTORICAL_WINDOW),
    "unified-qwen3.6-27b": ("Qwen3.6 27B FP8, unified call (Sherlock, thinking off)", "qwen", M.HISTORICAL_WINDOW),
}
# W49.proc-metadata-consolidate-lead: the revised lead request on the same Vision text, subscription routes, effort low
LEAD_MODELS = {"fable-5.1": ("Claude Fable 5.1", "claude"), "opus-5.5": ("Claude Opus 5.5", "claude"),
               "gpt-6.2-astra": ("GPT-6.2 Astra", "gpt"),
               "haiku-4.5": ("Claude Haiku 4.5", "claude"), "gpt-6.1-terra": ("GPT-6.1 Terra", "gpt"),
               "gemini-4-hydrogen": ("Gemini 4 Hydrogen", "gemini"),
               "gemini-4-neon": ("Gemini 4 Neon", "gemini"),
               "gemini-3.8-flash": ("Gemini 3.8 Flash", "gemini")}
for _slug, (_label, _family) in LEAD_MODELS.items():
    for _media, _words in (("text", "text only"), ("image", "text and 1,600 px page images")):
        ARM_NAMES[f"lead-{_slug}-{_media}"] = (f"{_label}, lead request, {_words}", _family, M.LEAD_WINDOW)
RESULTS_LEAD = os.path.join(HERE, "..", "..", "segbench-results", "metadata-unified-lead.md")
GPT_COMPARATORS = {
    f"lead-{gpt}-{media}": f"lead-{claude}-{media}"
    for gpt, claude in (("gpt-6.2-astra", "fable-5.1"), ("gpt-6.1-terra", "haiku-4.5"))
    for media in ("text", "image")
}
ITEM_ROUTE_FAMILIES = {"draft-gemini": "gemini", "tagging": "gemini"}
ITEM_REFERENCE = dict.fromkeys(IFS.FIELDS, {
    "gemini": "drafter and adjudicator (Gemini 3.7 Flash)", "gpt": "drafter (GPT 5.6 Luna)",
})
ENTITY_REFERENCE = dict.fromkeys(ET.FIELDS, {
    "gpt": "drafter (GPT 5.6 Luna)", "claude": "drafter and adjudicator (Claude Sonnet 5)",
})
ITEM_PARTS = ("base", "clippings", "handwritten")
TAGGING_LABEL = "Gemini 3.7 Flash, the app's tagging call (gateway)"
ENTITY_WINDOWS = {"shipped": "historical 3k", "shipped-b": "historical 3k repeat",
                  "8k": "shipped cloud cap 8k", "8k-b": "shipped cloud cap 8k repeat"}
ITEM_LABEL = "Gemini 3.7 Flash, the app's item-field call on the page images (gateway; drafter A)"
CUES = (("enclos", "enclose / enclosure"), ("attach", "attach"), ("herewith", "herewith"), ("inclos", "inclose"),
        ("copy", "copy / copies"), ("forward", "forward"), ("send", "send / sending"), ("accompan", "accompany"))


# --- replies ----------------------------------------------------------------------------------------------------

def arms(lead=False):
    """The historical report's arms, or with lead=True those and every lead arm in the cache."""
    root = M.CACHE / "replies"
    found = sorted(x for x in os.listdir(root) if os.path.isdir(root / x) and not x.startswith("pilot-")) \
        if root.is_dir() else []
    return [x for x in found if lead or not x.startswith("lead-")]


def arm_spec(arm):
    if arm not in ARM_NAMES:
        sys.exit(f"unregistered metadata arm {arm!r}: record its model family and prompt window before scoring")
    return ARM_NAMES[arm]


def provenance(family, reference):
    return {field: sources.get(family, "outside reference families") for field, sources in reference.items()}


def load_arm(arm, ds, window=M.HISTORICAL_WINDOW):
    """{doc id: parsed reply or None} for the documents answered; refuses a reply to another prompt."""
    out, unparsed, wall = {}, 0, []
    for d in ds:
        p = M.CACHE / "replies" / arm / f"{d['id']}.json"
        if not p.exists():
            continue
        r = json.loads(p.read_text(encoding="utf-8"))
        if r["meta"].get("prompt_sha256") != M.sha(M.prompt(d, window)):
            sys.exit(f"{p}: answered another prompt; move it aside or rerun")
        js = r.get("parsed")
        if js is None:
            js = M.parse(r.get("raw"))
        if js is None:
            unparsed += 1
        out[d["id"]] = js
        if r["meta"].get("wall_s") is not None:
            wall.append(r["meta"]["wall_s"])
    return out, unparsed, wall


# --- the unified reply in each truth's shape -------------------------------------------------------------------

def value(x):
    return x.get("value") if isinstance(x, dict) else (x if isinstance(x, str) else None)


def ent_pred(js):
    """The entity fields as ent_truth.ent_names reads them: lists of {name, quote}."""
    return {f: [e for e in (js.get(f) or []) if isinstance(e, dict)] for f in ET.FIELDS}


def item_pred(js):
    """The item fields as item_fields.parse gives a reading."""
    return {"kind": js.get("kind") if js.get("kind") in IF.KINDS else ("other" if js.get("kind") else None),
            "title": IF.clean(value(js.get("title"))), "byline": IF.names(js.get("byline")),
            "publication": IF.clean(value(js.get("publication"))),
            "publication_date": IF.date_of(value(js.get("publication_date"))),
            "recipient_place": IF.names(js.get("recipient_place"))}


def date_pred(js):
    """(year, month, date_uncertain, source, quote) from the unified reply's date object."""
    dt = js.get("date") or {}
    y, m = dt.get("year"), dt.get("month")
    y = int(y) if isinstance(y, (int, float)) and not isinstance(y, bool) and 1000 <= int(y) <= 2100 else None
    m = int(m) if isinstance(m, (int, float)) and not isinstance(m, bool) and 1 <= int(m) <= 12 else None
    return y, m, dt.get("date_uncertain") is True, dt.get("source"), dt.get("quote") if isinstance(dt.get("quote"), str) else None


def tagging_date(doc_id):
    """The tagging call's (year, month, date_uncertain), as TagGenerator parses it; None when no reply."""
    import date_tagging as DT
    p = IR.reply_path("tagging", doc_id)
    if not os.path.exists(p):
        return None
    raw = json.load(open(p, encoding="utf-8")).get("raw") or ""
    y, m, du, ok = DT.app_parse({"candidates": [{"content": {"parts": [{"text": raw}]}}]})
    if not ok:
        return None
    return (int(y) if y and str(y).isdigit() else None), (m if isinstance(m, int) else None), du


def tagging_entities(doc_id):
    """The tagging call's one-string name fields, split as the entity reports split them."""
    p = IR.reply_path("tagging", doc_id)
    if not os.path.exists(p):
        return None
    js = P.parse(json.load(open(p, encoding="utf-8")).get("raw"))
    if js is None:
        return None
    joined = lambda v: "; ".join(x for x in v if isinstance(x, str) and x.strip()) or None if isinstance(v, list) else v  # noqa: E731
    return {f: ES.split_names(joined(js.get(k))) if f != "sending_place" else joined(js.get(k))
            for f, k in ES.REPLY_FIELD.items()}


# --- scores -----------------------------------------------------------------------------------------------------

def binom_two_sided(k, n):
    """Exact two-sided sign test: P(at most min(k, n-k) of n at p = 1/2), doubled, capped at 1."""
    if n == 0:
        return None
    lo = min(k, n - k)
    p = sum(math.comb(n, i) for i in range(lo + 1)) / 2 ** n
    return min(1.0, 2 * p)


def date_scores(preds, tags, ds):
    """preds: {id: (year, month, du)}; tags: {id: (year, month, cls)}. Exact year, within one, month where tagged, by
    class, and the Date Uncertain rate on the documents with a year tag."""
    c = collections.Counter()
    by_cls = collections.defaultdict(collections.Counter)
    for d in ds:
        i = d["id"]
        if i not in tags or preds.get(i) is None:
            continue
        ty, tm, cls = tags[i]
        py, pm, du = preds[i]
        c["docs"] += 1
        c["year_given"] += py is not None
        c["year_exact"] += py == ty
        c["year_within_one"] += py is not None and abs(py - ty) <= 1
        c["false_year"] += py is not None and py != ty and not du
        c["uncertain"] += du
        by_cls[cls]["docs"] += 1
        by_cls[cls]["year_exact"] += py == ty
        by_cls[cls]["uncertain"] += du
        if tm is not None:
            c["month_docs"] += 1
            c["month_given"] += pm is not None
            c["month_exact"] += pm == tm
    out = dict(c)
    out["by_class"] = {k: dict(v) for k, v in by_cls.items()}
    return out


def date_paired(a, b, tags, ds, *, month=False):
    """Both right / only a / only b / neither on the exact tagged year or month, with the sign test's p."""
    c = collections.Counter()
    field = 1 if month else 0
    for d in ds:
        i = d["id"]
        if i not in tags or tags[i][field] is None or a.get(i) is None or b.get(i) is None:
            continue
        ra, rb = a[i][field] == tags[i][field], b[i][field] == tags[i][field]
        c["both" if ra and rb else "only_a" if ra else "only_b" if rb else "neither"] += 1
    out = dict(c)
    out["p"] = binom_two_sided(c["only_a"], c["only_a"] + c["only_b"])
    return out


def cited_context(d, window):
    return {"self": M.own_text(d, window),
            **{lab: t.strip()[:M.PREV_CHARS if lab == "P1" else M.NEAR_CHARS]
               for lab, t in M.neighbours(d)}}


def date_evidence(preds_full, ds, window=M.HISTORICAL_WINDOW):
    """Score on the exact request excerpts with DateRoute's bench counterpart; retain the old literal metric."""
    c = collections.Counter()
    for d in ds:
        r = preds_full.get(d["id"])
        if r is None:
            continue
        y, _m, du, src, q = r
        if y is None:
            c["no_year"] += 1
            continue
        kind = "self" if src == "self" else ("neighbour" if isinstance(src, str) and re.fullmatch(r"[PN]\d", src) else "other")
        c[f"source_{kind}"] += 1
        if kind == "neighbour":
            c["neighbour_marked_uncertain"] += du
        context = cited_context(d, window)
        source = "self" if src is None else src
        source = source if isinstance(source, str) else ""
        cited = context.get(source, "")
        literal_text = M.quote_found(q, cited)
        literal_year = bool(q) and str(y) in q
        c["literal_quote_and_year"] += literal_text and literal_year
        c["quote_in_text"] += bool(q and q.strip() and source in context and DS._quote_in(q, cited))
        c["quote_has_year"] += bool(q and DS.year_in_quote(y, q))
        verdict, _ = DS.evidence_check(y, {"neighbour": source, "quote": q} if q else None, context)
        c["evidence_valid"] += verdict == "valid"
    return dict(c)


def enclosure_stats(preds, ds, window=M.HISTORICAL_WINDOW):
    c = collections.Counter()
    cues = collections.Counter()
    conf = []
    for d in ds:
        js = preds.get(d["id"])
        if js is None:
            continue
        e = js.get("enclosure") or {}
        c["docs"] += 1
        context = cited_context(d, window)
        has_p1 = "P1" in context
        c["with_p1"] += has_p1
        own = context["self"]
        if e.get("announces") is True:
            c["announces"] += 1
            q = e.get("announces_quote")
            c["announces_quote_in_text"] += M.quote_found(q, own)
            c["announces_quote_normalized"] += bool(q and DS._norm_text(q) and DS._quote_in(q, own))
            for key, name in CUES:
                if q and key in q.lower():
                    cues[f"announces: {name}"] += 1
                    break
            else:
                cues["announces: other words"] += 1
        if e.get("sent_with_previous") is True:
            c["sent_with_previous"] += 1
            q = e.get("sent_with_quote")
            p1 = context.get("P1", "")
            c["sent_with_quote_in_text"] += M.quote_found(q, own) or M.quote_found(q, p1)
            c["sent_with_quote_normalized"] += bool(q and DS._norm_text(q) and (
                DS._quote_in(q, own) or (has_p1 and DS._quote_in(q, p1))))
            for key, name in CUES:
                if q and key in q.lower():
                    cues[f"sent with P1: {name}"] += 1
                    break
            else:
                cues["sent with P1: other words"] += 1
        if isinstance(e.get("confidence"), (int, float)) and not isinstance(e.get("confidence"), bool):
            conf.append(float(e["confidence"]))
    out = dict(c)
    out["cues"] = dict(cues.most_common())
    out["confidence"] = {"n": len(conf), "median": statistics.median(conf) if conf else None,
                         "at_least_0.5": sum(x >= 0.5 for x in conf), "at_least_0.9": sum(x >= 0.9 for x in conf)}
    return out


def ledger_means(path, pick=lambda r: True):
    rows = [r for r in MG.ledger(path) if pick(r) and r.get("http") == 200]
    if not rows:
        return None
    gw = [r["gateway_cost"] for r in rows if r.get("gateway_cost") is not None]
    return {"n": len(rows), "cost_total": sum(r.get("cost") or 0 for r in rows),
            "gateway_cost_total": sum(gw) if gw else None, "gateway_reported": len(gw), "cost_mean": statistics.mean(r.get("cost") or 0 for r in rows),
            "gateway_cost_mean": statistics.mean(gw) if gw else None,
            "wall_mean": statistics.mean(r.get("wall_s") or 0 for r in rows),
            "wall_median": statistics.median(r.get("wall_s") or 0 for r in rows),
            "prompt_mean": statistics.mean((r.get("usage") or {}).get("promptTokenCount") or
                                           (r.get("usage") or {}).get("prompt_tokens") or 0 for r in rows)}


def item_scores(P_all, frows, skip, routes, error_hi):
    """Apply the canonical bound to folded reference scores, and separately evaluate checked strata."""
    scores, verdicts, strat, by_part, coverage = {}, {}, {}, {}, {}
    for rk, family in routes.items():
        for f in IFS.FIELDS:
            pred = P_all[rk]
            drafter = family in ITEM_REFERENCE[f]
            unchecked = [t for t in frows if not t["owner"].get(f)]
            so = IF.score(IFS.pairs(rk, drafter, pred, frows, f, "owner", skip), f)
            sd = IF.score(IFS.pairs(rk, drafter, pred, frows, f, "drafted", skip), f)
            su = IF.score(IFS.pairs(rk, drafter, pred, unchecked, f, "drafted", skip), f)
            scores[f"{rk}|owner|{f}"] = so
            scores[f"{rk}|drafted|{f}"] = sd
            scores[f"{rk}|draft_only|{f}"] = su
            st = IFS.stratified(pred, P_all["draft-gemini"], frows, f, skip)
            k = f"{rk}|{f}"
            strat[k] = st
            owner = IFS.verdict(so, 0.0, sd, st) if st else "insufficient owner checks"
            drafted = IFS.verdict(sd, error_hi) if error_hi is not None else "no control bound"
            verdicts[k] = {"owner": owner, "drafted": drafted,
                           "assessment": owner if drafter or owner == "fill" else drafted}
            coverage[k] = {}
            for part in ITEM_PARTS:
                part_rows = [t for t in frows if t["part"] == part and t["id"] not in skip
                             and (IF.SCOPE[f] is None or t["label"]["kind"] in IF.SCOPE[f])]
                coverage[k][part] = {
                    "in_scope": len(part_rows),
                    "owner_checked": sum(f not in t["unknown"] and bool(t["owner"].get(f)) for t in part_rows),
                    "answered_owner_checked": sum(pred.get(t["id"]) is not None and f not in t["unknown"]
                                                  and bool(t["owner"].get(f)) for t in part_rows),
                    "unknown": sum(f in t["unknown"] for t in part_rows),
                    "unasked_disputes": sum(f in t["disputed"] and f not in t["unknown"]
                                           and not t["owner"].get(f) for t in part_rows),
                }
                s = IF.score(IFS.pairs(rk, drafter, pred, part_rows, f, "drafted", skip), f)
                if s["docs"]:
                    by_part[f"{rk}|{part}|{f}"] = s
    return scores, verdicts, strat, by_part, coverage


def item_paired(a, b, frows, skip):
    """Per field, on the owner-checked pairs both routes answered: both / only a / only b / neither right (right: the
    ed2 match, or both empty), with the sign test's p."""
    out = {}
    for f in IFS.FIELDS:
        c = collections.Counter()
        for t in frows:
            if a.get(t["id"]) is None or b.get(t["id"]) is None or t["id"] in skip or f in t["unknown"]:
                continue
            ks = IF.SCOPE[f]
            if ks is not None and t["label"]["kind"] not in ks:
                continue
            if not t["owner"].get(f):
                continue
            tv = t["label"][f]

            def right(p):
                pv = p.get(f)
                if not IF.filled(f, pv):
                    return not IF.filled(f, tv)
                return IF.filled(f, tv) and IF.field_match(f, pv, tv, "ed2")
            ra, rb = right(a[t["id"]]), right(b[t["id"]])
            c["both" if ra and rb else "only_a" if ra else "only_b" if rb else "neither"] += 1
        d = dict(c)
        d["p"] = binom_two_sided(c["only_a"], c["only_a"] + c["only_b"])
        out[f] = d
    return out


# --- the report -------------------------------------------------------------------------------------------------

def lead_panel(ds, found, size=None):
    """Use the exact frozen prefix when requested, or the overlap for an exploratory score."""
    if size is not None:
        order, _pilot = ML.order(ds)
        if not 0 < size <= len(order):
            sys.exit(f"lead panel size must be between 1 and {len(order)}")
        ids = order[:size]
        for arm in found:
            missing = sum(not (M.CACHE / "replies" / arm / f"{i}.json").is_file() for i in ids)
            if missing:
                sys.exit(f"{arm}: {missing}/{size} replies missing on the frozen lead panel")
        by_id = {d["id"]: d for d in ds}
        return [by_id[i] for i in ids]
    answered = [{d["id"] for d in ds if (M.CACHE / "replies" / arm / f"{d['id']}.json").is_file()}
                for arm in found if arm.startswith("lead-")]
    panel = set.intersection(*answered) if answered else set()
    if not panel:
        sys.exit("no common lead panel in the bench cache")
    return [d for d in ds if d["id"] in panel]


def build(selected=None, *, report_date=None, lead=False, out_name=None, lead_panel_size=None):
    found = {arm: arm_spec(arm) for arm in (selected or arms(lead))}
    if not found:
        sys.exit("no unified replies in the bench cache")
    ds = M.docs()
    panel = None
    if lead and selected:
        # The historical arms always join a lead score as comparators.
        found.update({arm: arm_spec(arm) for arm in arms() if arm not in found})
    if lead:
        ds = lead_panel(ds, found, lead_panel_size)
        panel = {d["id"] for d in ds}
    by_id = {d["id"]: d for d in ds}
    U = {}
    for arm, (name, family, window) in found.items():
        preds, unparsed, wall = load_arm(arm, ds, window)
        if not preds:
            sys.exit(f"no matching unified replies for {arm}")
        U[arm] = {"preds": preds, "unparsed": unparsed, "wall": wall,
                  "name": name, "family": family, "window": window}

    # entities, the 138
    truth = {r["id"]: r for r in ET.load_truth() if panel is None or r["id"] in panel}
    baseline_rows = list(P.rows())
    E8.validate_replies(ENTITY_WINDOWS, baseline_rows)
    entity_texts = {d["id"]: P.vision_text(d) for _, d in baseline_rows}
    baselines = {key: P.preds(key, E8.CACHE) for key in ENTITY_WINDOWS}
    if panel is not None:
        baselines = {key: ({i: v for i, v in pr.items() if i in truth}, bad) for key, (pr, bad) in baselines.items()}
    tag_ent = {i: tagging_entities(i) for i in truth if i in by_id}
    tag_ent = {i: v for i, v in tag_ent.items() if v is not None}

    def entity_subset(checked):
        return {i: {**t, "unscored": [f for f in ET.FIELDS if f in t.get("unscored", ()) or
                                     (f in t.get("owner_checked", ())) != checked]}
                for i, t in truth.items()}

    owner_entities, draft_entities = entity_subset(True), entity_subset(False)

    def entity_scores(pred, family):
        return {"family": family, "provenance": provenance(family, ENTITY_REFERENCE),
                "scores": EO.scores(pred, truth), "owner_checked": EO.scores(pred, owner_entities),
                "draft_only": EO.scores(pred, draft_entities)}

    def entity_pair(base, candidate):
        ids = sorted(set(base) & set(candidate) & set(truth))
        if not ids:
            return None
        return {**{f: P.paired(base, candidate, ids, truth, f) for f in ET.FIELDS},
                "city": EO.paired_city(base, candidate, truth)["city"]}

    ent = {"truth_docs": len(truth), "baselines": {
        key: {"label": f"Gemini 3.8 Flash entity call (AI Studio), {name}", "answered": len(pr), "unparsed": bad,
              **entity_scores(pr, "gemini"),
              "evidence": P.evidence(pr, truth, entity_texts, E8.LABELS[key], app_rules=True)}
        for key, name in ENTITY_WINDOWS.items() for pr, bad in [baselines[key]]
    }, "rerun_floor": {k: entity_pair(baselines[k][0], baselines[f"{k}-b"][0]) for k in ("shipped", "8k")},
        "arms": {}, "reference": ENTITY_REFERENCE}
    ent["baselines"]["tagging"] = {"label": TAGGING_LABEL, "answered": len(tag_ent), **entity_scores(tag_ent, "gemini")}
    entity_predictions = {}
    for arm, a in U.items():
        pr = {i: ent_pred(js) for i, js in a["preds"].items() if i in truth and js is not None}
        entity_predictions[arm] = pr
        texts = {i: M.own_text(by_id[i], a["window"]) for i in pr}
        ent["arms"][arm] = {"answered": len(pr), **entity_scores(pr, a["family"]),
                            "evidence": P.evidence(pr, truth, texts, None, app_rules=True),
                            "paired_vs_entity": {k: entity_pair(base, pr) for k, (base, _) in baselines.items()},
                            "paired_vs_tagging": entity_pair(tag_ent, pr)}

    # item fields, the 299
    rows, docs, key, answers, fixes = IFS.load()
    frows, chk = IFS.fold(rows, key, answers, fixes)
    controls, open_controls = IFS.truth_error(rows, key, chk)
    if panel is not None:
        frows = [t for t in frows if t["id"] in panel]
    reference_error = {**IFS.error_summary(controls), "open": open_controls}
    skip = {x["doc"] for x in json.load(open(IFS.RETRUTH_JSON, encoding="utf-8"))["counts"]["sideways"]}
    P_all = IFS.predictions(rows, docs)
    routes = dict(ITEM_ROUTE_FAMILIES)
    for arm, a in U.items():
        P_all[arm] = {t["id"]: ({f: IFS.norm(f, v) for f, v in item_pred(a["preds"][t["id"]]).items()}
                                if a["preds"].get(t["id"]) is not None else None) for t in frows}
        routes[arm] = a["family"]
    scores, verdicts, strat, by_part, coverage = item_scores(P_all, frows, skip, routes, reference_error["wilson"][1])
    item = {"docs": len(frows), "sideways": len(skip & by_id.keys()), "routes": {rk: {"family": fam,
        "provenance": provenance(fam, ITEM_REFERENCE), "answered": sum(v is not None for v in P_all[rk].values())}
        for rk, fam in routes.items()}, "scores": scores, "verdicts": verdicts, "reference": ITEM_REFERENCE,
        "reference_error": reference_error, "coverage": coverage,
        "stratified": strat, "by_part": by_part, "shipped_verdicts": {}, "paired": {}}
    try:
        shipped_json = json.load(open(IFS.RESULTS.replace(".md", ".json"), encoding="utf-8"))
        item["shipped_verdicts"] = {k: v for k, v in shipped_json["verdicts"].items()
                                    if k.split("|")[0] in ("draft-gemini", "tagging")}
    except (OSError, KeyError):
        pass
    for arm in U:
        item["paired"][arm] = {"vs_item": item_paired(P_all["draft-gemini"], P_all[arm], frows, skip),
                               "vs_tagging": item_paired(P_all["tagging"], P_all[arm], frows, skip)}

    # dates, the 299
    tags = IFS.owner_tags(docs)
    tag_dates = {d["id"]: tagging_date(d["id"]) for d in ds}
    tag_dates = {i: v for i, v in tag_dates.items() if v is not None}
    dates = {"tagged_docs": sum(1 for d in ds if d["id"] in tags),
             "classes": dict(collections.Counter(tags[d["id"]][2] for d in ds if d["id"] in tags)),
             "baselines": {"tagging": {"label": TAGGING_LABEL, "answered": len(tag_dates),
                                       "scores": date_scores(tag_dates, tags, ds)}}, "arms": {}}
    date_predictions = {}
    for arm, a in U.items():
        full = {i: date_pred(js) for i, js in a["preds"].items() if js is not None}
        pr = {i: v[:3] for i, v in full.items()}
        date_predictions[arm] = pr
        dates["arms"][arm] = {"answered": len(pr), "scores": date_scores(pr, tags, ds),
                              "paired_vs_tagging": date_paired(tag_dates, pr, tags, ds),
                              "evidence": date_evidence(full, ds, a["window"])}

    # enclosure and subject tags
    encl, subj = {}, {}
    for arm, a in U.items():
        encl[arm] = enclosure_stats(a["preds"], ds, a["window"])
        ns = [len(js.get("subject_tags") or []) for js in a["preds"].values() if js is not None]
        subj[arm] = {"docs": len(ns), "mean_tags": statistics.mean(ns) if ns else None,
                     "in_2_to_6": sum(2 <= n <= 6 for n in ns)}

    # cost and latency
    corr_share = len(truth) / len(ds)
    base_calls = {
        "tagging": ledger_means(os.path.join(IR.CACHE, "calls.jsonl"), lambda r: r.get("stage") == "tagging"),
        "trace": ledger_means(os.path.join(REHEARSAL, "date-route-pipeline", "calls.jsonl"),
                              lambda r: str(r.get("id", "")).startswith("trace")),     # the image pass's rows start "image"
        "entity_3k": ledger_means(os.path.join(E8.CACHE, "calls.jsonl"), lambda r: r.get("arm") == "shipped"),
        "entity_8k": ledger_means(os.path.join(E8.CACHE, "calls.jsonl"), lambda r: r.get("arm") == "8k"),
        "entity_8k_repeat": ledger_means(os.path.join(E8.CACHE, "calls.jsonl"), lambda r: r.get("arm") == "8k-b"),
        "item": ledger_means(os.path.join(IR.CACHE, "calls.jsonl"), lambda r: r.get("stage") == "drafts/gemini")}
    historical_mix = {"tagging": 1.0, "trace": 1.0, "entity_3k": corr_share, "item": 1.0}
    cloud_cap_mix = {**historical_mix, "entity_8k": corr_share}
    del cloud_cap_mix["entity_3k"]

    def project(mix):
        if any(base_calls[k] is None for k in mix):
            return None
        return {"shares": mix, "per_1000_usd": 1000 * sum(base_calls[k]["cost_mean"] * share for k, share in mix.items()),
                "wall_s_per_doc_sequential": sum(base_calls[k]["wall_mean"] * share for k, share in mix.items())}

    cost = {"baseline": {"calls": base_calls, "historical_projection": project(historical_mix),
                         "cloud_cap_projection": project(cloud_cap_mix), "matched_profiles": None},
            "arms": {}}
    for arm, a in U.items():
        led = ledger_means(os.path.join(MG.CACHE, "calls.jsonl"), lambda r, arm=arm: r.get("arm") == arm) \
            if arm == MG.ARM else None
        cost["arms"][arm] = {"ledger": led, "per_1000_usd": 1000 * led["cost_mean"] if led else None,
                             "wall_s_per_doc": led["wall_mean"] if led else (statistics.mean(a["wall"]) if a["wall"] else None),
                             "wall_s_median": led["wall_median"] if led else (statistics.median(a["wall"]) if a["wall"] else None),
                             "spent_usd": MG.spent() if arm == MG.ARM else None,
                             "key_spent_usd": MG.key_spent() if arm == MG.ARM else None}

    o = {"item": "W49.proc-metadata-consolidate-lead" if lead else "W49.proc-metadata-consolidate",
         "date": report_date or datetime.date.today().isoformat(),
         "arms": {arm: {"name": a["name"], "answered": len(a["preds"]), "unparsed": a["unparsed"], "window": a["window"]} for arm, a in U.items()},
         "docs": len(ds), "parts": dict(collections.Counter(d["part"] for d in ds)), "entities": ent, "item_fields": item,
         "dates": dates, "enclosure": encl, "subject_tags": subj, "cost": cost,
         "price": {"usd_per_million": list(MG.price()), "note": "Gemini 3.8 Flash list price to 31 Dec 2026, a ceiling for the 3.7 calls"}}
    if lead:
        o["lead"] = True
        if lead_panel_size is not None:
            o["lead_panel_sha256"] = M.sha(json.dumps([d["id"] for d in ds]))
        o["lead_usage"] = lead_usage(found, ds)
        o["gpt_vs_claude"] = {
            gpt: {"comparator": claude,
                  "entities": entity_pair(entity_predictions[claude], entity_predictions[gpt]),
                  "item_fields": item_paired(P_all[claude], P_all[gpt], frows, skip),
                  "exact_year": date_paired(date_predictions[claude], date_predictions[gpt], tags, ds),
                  "exact_month": date_paired(date_predictions[claude], date_predictions[gpt], tags, ds, month=True)}
            for gpt, claude in GPT_COMPARATORS.items() if gpt in U and claude in U
        }
        if lead_panel_size == 150 and o["gpt_vs_claude"].keys() == GPT_COMPARATORS.keys():
            o["item"] += "-gpt"
    out = (RESULTS_LEAD[:-3] + (f"-{out_name}" if out_name else "") + ".md") if lead else RESULTS
    json.dump(o, open(out[:-3] + ".json", "w"), indent=1, sort_keys=True, default=str)
    open(out, "w").write(lead_report(o) if lead else report(o))
    print(out)


def lead_usage(found, ds):
    """Per lead arm: wall time and token use from the saved replies."""
    out = {}
    for arm in found:
        if not arm.startswith("lead-"):
            continue
        rs = [json.loads((M.CACHE / "replies" / arm / f"{d['id']}.json").read_text(encoding="utf-8"))["meta"] for d in ds]
        us = [r.get("usage") or {} for r in rs]
        num = lambda k: [u[k] for u in us if isinstance(u.get(k), (int, float))]  # noqa: E731
        paid = num("est_cost_usd") if rs[0].get("route") == "aistudio" else []
        out[arm] = {"n": len(rs), "wall_mean": statistics.mean(r["wall_s"] for r in rs),
                    "wall_median": statistics.median(r["wall_s"] for r in rs),
                    "output_tokens_mean": statistics.mean(num("output_tokens")) if num("output_tokens") else None,
                    "input_tokens_mean": statistics.mean(num("input_tokens")) if num("input_tokens") else None,
                    "list_usd_mean": statistics.mean(num("list_cost_usd_not_billed")) if num("list_cost_usd_not_billed") else None,
                    "aistudio_estimated_total_usd": sum(paid) if paid else None,
                    "images_mean": statistics.mean(len(r.get("images") or []) for r in rs),
                    "returned": sorted({m for r in rs for m in (r.get("returned_models") or [])})}
    return out


def gpt_claude_report(o):
    L = ["## GPT and Claude on matched inputs", "",
         "Astra is paired with Fable and Terra with Haiku. Each pair uses the same input format. Entity cells show "
         "GPT minus Claude in F1, with a 95% document-bootstrap interval and the number of shared correspondence "
         "documents. Both families helped draft entity truth, so these are agreement measures.", "",
         "| GPT arm | Claude arm | Sender | Recipient | Sending place | City |",
         "|---|---|---|---|---|---|"]
    for gpt, r in o["gpt_vs_claude"].items():
        entities = r["entities"] or {}
        cells = " | ".join(ci(entities.get(f)) for f in (*ET.FIELDS, "city"))
        L.append(f"| {o['arms'][gpt]['name']} | {o['arms'][r['comparator']]['name']} | {cells} |")
    L.extend(["", "Year and month scores use the owner's Finder tags. Item-field scores use the owner-checked pairs, "
              "including checks that confirm an empty field. The exact sign tests are exploratory across fields.", "",
              "| GPT arm | Field | Both right | GPT only | Claude only | Neither | p |",
              "|---|---|---|---|---|---|---|"])
    for gpt, r in o["gpt_vs_claude"].items():
        for field, c in {"exact year": r["exact_year"], "exact month": r["exact_month"], **r["item_fields"]}.items():
            L.append(f"| {o['arms'][gpt]['name']} | {field} | {c.get('both', 0)} | {c.get('only_b', 0)} | "
                     f"{c.get('only_a', 0)} | {c.get('neither', 0)} | {f3(c['p'])} |")
    return L + [""]


def lead_report(o):
    """report(o) on the lead panel, with the lead header, usage, unmeasured arms and measurement card."""
    body = report(o)
    start = body.index("## Arms")
    cut = body.index("## App-matched comparisons")
    body = body[start:cut]
    for historical in ("Pass 19 rescored cached proposals.", "For the original Gemini run,"):
        i = body.index(historical)
        body = body[:i] + body[body.index("\n\n", i) + 2:]
    n = o["docs"]
    selection = ("the prefix of the frozen lead order (the three pilot documents, then a seeded stratified draw "
                 "made before any lead reply)" if "lead_panel_sha256" in o
                 else "the overlap of the documents answered by all included lead arms")
    L = [f"# The unified metadata call on top-end and cost-efficient models ({o['item']}, {o['date']})", "",
         "Generated by `scripts/segbench/metadata_unified_score.py --lead`; replies collected by "
         "`metadata_unified_lead.py` (method in its header). Every arm, the historical Gemini 3.8 Flash and Qwen3.6 "
         f"27B arms and the app's separate calls included, is scored on the same {n} documents "
         f"({', '.join(f'{v} {k}' for k, v in sorted(o['parts'].items()))}), {selection}. "
         "The lead arms send `metadata_unified.LEAD_WINDOW`, the revised request (city then state, "
         "province or country; month-first numeric dates; the cloud 6,000-character head and 2,000-character "
         "tail), on the same Apple Vision text and neighbours as the historical arms, which keep their original "
         "request. Figures are counts and shares; texts and replies stay in the bench cache.", "",
         "Models were chosen on merit before any call (owner, 2026-12-02; [item record]"
         "(../../execution-plans/items/W49.proc-metadata-consolidate-lead.md#models-chosen-on-merit-2026-12-02-written-before-any-call)): "
         "Claude Fable 5.1 and GPT-6.2 Astra as the top end, Claude Haiku 4.5 and GPT-6.1 Terra as the "
         "cost-efficient tier beside the measured Gemini 3.8 Flash.", ""]
    if o.get("gpt_vs_claude"):
        L.extend(gpt_claude_report(o))
    L.append(body)
    L.append("## Route, usage and latency")
    L.append("")
    L.append("Claude and Codex used signed-in subscriptions under the owner-approved exception of 2026-12-02 "
             "at $0 in API charges. Hydrogen and Neon used the Antigravity subscription. Claude list prices are "
             "CLI estimates. Codex input counts include agent instructions (about 18,000 tokens per call), and "
             "the model column for Codex reflects the requested model ID.")
    flash = o["lead_usage"].get("lead-gemini-3.8-flash-image", {})
    if flash.get("aistudio_estimated_total_usd") is not None:
        L.append("")
        L.append(f"The revised Gemini 3.8 Flash image arm used paid AI Studio, estimated at "
                 f"${flash['aistudio_estimated_total_usd']:.4f} for the {flash['n']} scored documents.")
    L.append("")
    L.append("| arm | replies | model ID | images per document | input tokens mean | output tokens mean | "
             "API list price per 1,000 documents (estimate) | wall s mean / median |")
    L.append("|---|---|---|---|---|---|---|---|")
    for arm, u in o["lead_usage"].items():
        lp = f"${1000 * u['list_usd_mean']:.0f}" if u["list_usd_mean"] is not None else "not reported"
        it = f"{u['input_tokens_mean']:.0f}" if u["input_tokens_mean"] is not None else "-"
        ot = f"{u['output_tokens_mean']:.0f}" if u["output_tokens_mean"] is not None else "-"
        L.append(f"| {o['arms'][arm]['name']} | {u['n']} | {', '.join(u['returned'])} | {u['images_mean']:.1f} | "
                 f"{it} | {ot} | {lp} | {u['wall_mean']:.1f} / {u['wall_median']:.1f} |")
    L.append("")
    L.append("Claude input tokens are what the CLI reports after its prompt cache, so they understate the request. "
             "Historical Gemini 3.8 Flash at list price: $3.44 per 1,000 documents (metadata-unified.md).")
    L.append("")
    L.append("## Not measured here")
    L.append("")
    L.append("- Gemini 3.x Pro and the OpenRouter route for the revised Gemini 3.8 Flash request.")
    L.append("- Model-read OCR. Every arm reads Apple Vision text; the cloud-reader and Mac-reader comparisons on "
             "the same reader's Stage 04 output, with EntityRunPolicy and ItemFieldPolicy applied, are missing.")
    L.append("- The paired dating-image test under a VLM reader (the trigger on that reader's own text, the trace held "
             "fixed, images on and off). The 122-document study stays a diagnostic (date-image.md).")
    L.append("- Final dates after the trace and propagation: the date rows compare the call's own year with the "
             "Finder tag.")
    L.append("")
    L.append("## Measurement card")
    L.append("")
    L.append("- **Truth.** As in metadata-unified.md: GPT 5.6 Luna and Claude Sonnet 5 drafted the entity fields (Sonnet "
             "adjudicated), Gemini 3.7 Flash and GPT 5.6 Luna the item fields (Gemini adjudicated), with the owner's "
             "checks and four sheets folded in; dates against the owner's Finder tags. Claude and GPT lead arms are "
             "relatives of those drafters, marked per field in the reference-relationship columns. Owner-checked "
             "rows are the only evidence that clears the fill rule.")
    L.append("- **Selection.** The lead order is a seeded draw within each part of the 299 item-field documents, "
             f"frozen before collection. This score uses {selection}.")
    L.append("- **Comparison.** Identical Vision text and neighbours for every arm. The lead arms share one request and "
             "one effort (low); the image arms add the same JPEGs. The historical arms used the earlier request "
             "and their own settings, and the app's separate calls their own inputs and models.")
    L.append("- **Noise.** Each lead arm ran once. Entity pairs carry document-bootstrap intervals with the entity "
             "call's rerun as the floor; item pairs the exact sign test. A gap inside the rerun floor is a tie.")
    L.append("- **Scope.** One reader (Apple Vision), one owner panel, subscription routes whose server-side settings "
             "are the providers'. It does not settle the app-matched comparison on model OCR or the dating image pass.")
    return "\n".join(L) + "\n"


def pct(k, n):
    return f"{100 * k / n:.1f}%" if n else "-"


def f2(x):
    return "-" if x is None else f"{x:.2f}"


def f3(x):
    return "-" if x is None else f"{x:.3f}"


def ci(p):
    if p is None:
        return "missing"
    return f"{p['diff']:+.3f} ({p['lo']:+.3f} to {p['hi']:+.3f}, n {p['n']})"


def report(o):
    L = [f"# One unified metadata call against the app's separate calls (W49.proc-metadata-consolidate, {o['date']})", "",
         "Generated by `scripts/segbench/metadata_unified_score.py`; method in its header. The prompt is "
         "`metadata_unified.PROMPT` (the frozen Sherlock pack's), on the Vision text of the item-field set's "
         f"{o['docs']} documents ({', '.join(f'{v} {k}' for k, v in sorted(o['parts'].items()))}) with three "
         "neighbours' openings and the rule dates. Figures are counts and shares; the texts and replies stay in the "
         "bench cache.", ""]
    L.append("## Arms")
    L.append("")
    L.append("| arm | request window | documents answered | unparsed replies |")
    L.append("|---|---|---|---|")
    for arm, a in o["arms"].items():
        L.append(f"| {a['name']} | {a['window']} | {a['answered']}/{o['docs']} | {a['unparsed']} |")
    L.append("")
    L.append("Pass 19 rescored cached proposals. Tagging and item fields retain their historical inputs and settings. "
             "The separate entity calls compare the historical 3k cap and shipped cloud 8k cap with independent repeats. "
             "All entity rows use Vision text. Final traced dates on these documents are missing.")
    L.append("")
    L.append("For the original Gemini run, the paired dates and enclosure counts below supersede the counts in "
             "the completion summary for 15074631. The quoted-year total uses all 299 replies, while the "
             "exact-year comparison uses the 272 with a year tag.")
    L.append("")

    # entities
    e = o["entities"]
    L.append(f"## Entity proposals on {e['truth_docs']} correspondence documents")
    L.append("")
    L.append("| route | n | sender P / R / F1 | recipient P / R / F1 | sending place P / R / F1 | place by city F1 |")
    L.append("|---|---|---|---|---|---|")

    def erow(name, s):
        cells = [f"{f3(s[f]['precision'])} / {f3(s[f]['recall'])} / {f3(s[f]['f1'])}" for f in ET.FIELDS]
        return f"| {name} | {s['n']} | " + " | ".join(cells) + f" | {f3(s['city']['f1'])} |"
    for a in e["baselines"].values():
        L.append(erow(a["label"], a["scores"]) if a["answered"] else f"| {a['label']} | missing | - | - | - | - |")
    for arm, a in e["arms"].items():
        L.append(erow(o["arms"][arm]["name"], a["scores"]))
    L.append("")
    L.append("Entity reference coverage by field. Owner checks targeted particular disagreements and sending-place "
             "cases. GPT and Claude results against draft-only fields are agreement diagnostics. The checks do "
             "not support a release decision across the entity panel.")
    L.append("")
    L.append("| route | field | reference relationship | owner-checked n / F1 | draft-only n / F1 |")
    L.append("|---|---|---|---|---|")
    for name, row in [(b["label"], b) for b in e["baselines"].values()] + [
            (o["arms"][arm]["name"], a) for arm, a in e["arms"].items()]:
        for f in ET.FIELDS:
            owner, draft = row["owner_checked"][f], row["draft_only"][f]
            L.append(f"| {name} | {f} | {row['provenance'][f]} | {owner['docs']} / {f3(owner['f1'])} | "
                     f"{draft['docs']} / {f3(draft['f1'])} |")
    L.append("")
    L.append("Paired ed2 F1 differences (candidate minus comparator) with 95% document bootstrap intervals. "
             "The repeat rows show drift for the two entity windows. The historical unified prompt asks for the place as "
             "written, while the separate entity prompt asks for city and state or country.")
    L.append("")
    L.append("| comparison | sender | recipient | sending place | place by city |")
    L.append("|---|---|---|---|---|")

    def pair_row(name, pair):
        return f"| {name} | " + " | ".join(ci(pair.get(f)) if pair else "missing" for f in (*ET.FIELDS, "city")) + " |"

    for k, pair in e["rerun_floor"].items():
        L.append(pair_row(f"{ENTITY_WINDOWS[k]} rerun", pair))
    for arm, a in e["arms"].items():
        for k, pair in a["paired_vs_entity"].items():
            L.append(pair_row(f"{o['arms'][arm]['name']} vs {ENTITY_WINDOWS[k]}", pair))
        L.append(pair_row(f"{o['arms'][arm]['name']} vs tagging", a["paired_vs_tagging"]))
    L.append("")
    L.append("Evidence on each call's actual input. EntityExtractor accepts exact quotes and near quotes within "
             "two edits when there are at least five letters. Cells show right / wrong proposals against named truth, "
             "with matches to inferred truth set aside. The app can retain unsupported names as inferred.")
    L.append("")
    L.append("| route | field | exact quote | near quote | quote not in text | no quote |")
    L.append("|---|---|---|---|---|---|")
    evidence_rows = [(b["label"], b["evidence"]) for b in e["baselines"].values() if b.get("evidence")]
    evidence_rows += [(o["arms"][arm]["name"], a["evidence"]) for arm, a in e["arms"].items()]
    for name, ev in evidence_rows:
        for f in ET.FIELDS:
            g = ev.get(f, {})
            cells = [" / ".join(map(str, g.get(k, (0, 0))))
                     for k in ("quote in text", "near quote", "quote not in the text", "no quote")]
            L.append(f"| {name} | {f} | " + " | ".join(cells) + " |")
    L.append("")

    # item fields
    it = o["item_fields"]
    L.append(f"## Item fields, the {it['docs']} documents ({it['sideways']} sideways documents left out)")
    L.append("")
    err = it["reference_error"]
    hi = err["wilson"][1]
    L.append(f"Canonical random agreed controls: {err['wrong']}/{err['answered']} wrong, {err['open']} open. "
             f"The 95% Wilson upper bound is {f2(hi)}. Apply it to the folded-reference precision interval "
             "before any verdict on that evidence. The controls describe agreed pairs. Unchecked disputes "
             "have weaker support and are excluded from drafter-family agreement scores.")
    if hi is not None and hi + IFS.LOWER > 1:
        L.append(f"At this bound, a drafted-truth fill would require a lower bound of "
                 f"{hi + IFS.LOWER:.2f} before adjustment. Only owner-checked evidence can clear the fill rule.")
    L.append("Owner evidence uses the checked strata and the canonical rule: lower bound at least 0.85 and "
             "point at least 0.90, with at least 40 checked documents that have a true value. Uncovered precision "
             "strata contribute [0, 1] to the interval. These are proposal assessments.")
    L.append("")
    L.append("| route | field | reference relationship | checked true values | checked filled / right | checked "
             "stratified (lo to hi) | checked verdict | folded verdict with allowance | draft-only filled / right |")
    L.append("|---|---|---|---|---|---|---|---|---|")
    releases = []
    for rk, r in it["routes"].items():
        name = {"draft-gemini": ITEM_LABEL, "tagging": TAGGING_LABEL}.get(rk) or o["arms"][rk]["name"]
        for f in IFS.FIELDS:
            so, su = it["scores"][f"{rk}|owner|{f}"], it["scores"][f"{rk}|draft_only|{f}"]
            k = f"{rk}|{f}"
            st = it["stratified"][k]
            stc = f"{st['precision']:.3f} ({st['lo']:.3f} to {st['hi']:.3f})" if st else "-"
            v = it["verdicts"][k]
            L.append(f"| {name} | {f} | {r['provenance'][f]} | {so['truth_filled']} | {so['pred_filled']} / "
                     f"{so['ed2']} | {stc} | {v['owner']} | {v['drafted']} | {su['pred_filled']} / {su['ed2']} |")
        released = [f for f in IFS.FIELDS if it["verdicts"][f"{rk}|{f}"]["assessment"] == "fill"]
        if released:
            releases.append(f"- {name} clears the evidence floor for {', '.join(released)} on the scored proposal panel.")
    L.append("")
    L.extend(releases or ["The checked evidence clears the fill rule for none of these scored arms."])
    L.append("")
    L.append("Checked pairs answered / in scope by panel part for the unified arms. The JSON includes unknown "
             "labels, unchecked disputes and coverage for the comparators as well.")
    L.append("")
    L.append("| arm | field | base | clippings | handwritten | fills in checked-precision strata without a check |")
    L.append("|---|---|---|---|---|---|")
    for arm, a in o["arms"].items():
        for f in IFS.FIELDS:
            k = f"{arm}|{f}"
            cells = [f"{c['answered_owner_checked']} / {c['in_scope']}"
                     for c in (it["coverage"][k][part] for part in ITEM_PARTS)]
            st = it["stratified"][k]
            uncovered = sum(n for n, checked, _correct in st["pool"].values() if not checked) if st else "unestimated"
            L.append(f"| {a['name']} | {f} | " + " | ".join(cells) + f" | {uncovered} |")
    L.append("")
    L.append("Paired on the owner-checked pairs both routes answered (right: the ed2 match, or both empty), unified "
             "against the item-field call and against the tagging call, with the exact sign test's p:")
    L.append("")
    L.append("| arm | against | field | both | only unified | only the other | neither | p |")
    L.append("|---|---|---|---|---|---|---|---|")
    for arm, pr in it["paired"].items():
        for key, other in (("vs_item", "item-field call"), ("vs_tagging", "tagging call")):
            for f in IFS.FIELDS:
                c = pr[key][f]
                L.append(f"| {o['arms'][arm]['name']} | {other} | {f} | {c.get('both', 0)} | {c.get('only_b', 0)} | "
                         f"{c.get('only_a', 0)} | {c.get('neither', 0)} | {f3(c['p'])} |")
    L.append("")
    L.append("By part (drafted truth; filled / right / truth filled):")
    L.append("")
    L.append("| route | field | base | clippings | handwritten |")
    L.append("|---|---|---|---|---|")
    for rk in it["routes"]:
        name = {"draft-gemini": ITEM_LABEL, "tagging": TAGGING_LABEL}.get(rk) or o["arms"][rk]["name"]
        for f in IFS.FIELDS:
            cells = []
            for part in ITEM_PARTS:
                s = it["by_part"].get(f"{rk}|{part}|{f}")
                cells.append(f"{s['pred_filled']} / {s['ed2']} / {s['truth_filled']}" if s else "-")
            L.append(f"| {name} | {f} | " + " | ".join(cells) + " |")
    L.append("")

    # dates
    dt = o["dates"]
    L.append(f"## Dates, the {dt['tagged_docs']} documents with a year tag ({', '.join(f'{v} {k}' for k, v in sorted(dt['classes'].items()))})")
    L.append("")
    L.append("Against the owner's Finder tags on the first page. A false year is a wrong year written without Date "
             "Uncertain. Month where the owner tagged one.")
    L.append("")
    L.append("| route | n | year given | year exact | within one | false year | Date Uncertain | month given / exact (of tagged) |")
    L.append("|---|---|---|---|---|---|---|---|")

    def drow(name, s):
        n = s.get("docs", 0)
        return (f"| {name} | {n} | {pct(s.get('year_given', 0), n)} | {pct(s.get('year_exact', 0), n)} | "
                f"{pct(s.get('year_within_one', 0), n)} | {pct(s.get('false_year', 0), n)} | {pct(s.get('uncertain', 0), n)} | "
                f"{s.get('month_given', 0)} / {s.get('month_exact', 0)} (of {s.get('month_docs', 0)}) |")
    L.append(drow(dt["baselines"]["tagging"]["label"], dt["baselines"]["tagging"]["scores"]))
    for arm, a in dt["arms"].items():
        L.append(drow(o["arms"][arm]["name"], a["scores"]))
    L.append("")
    L.append("By truth class, year exact (Date Uncertain written):")
    L.append("")
    cls = sorted(dt["classes"])
    L.append("| route | " + " | ".join(cls) + " |")
    L.append("|---|" + "---|" * len(cls))
    for name, s in [(dt["baselines"]["tagging"]["label"], dt["baselines"]["tagging"]["scores"])] + \
            [(o["arms"][arm]["name"], a["scores"]) for arm, a in dt["arms"].items()]:
        cells = []
        for c in cls:
            b = s["by_class"].get(c, {})
            cells.append(f"{b.get('year_exact', 0)}/{b.get('docs', 0)} ({b.get('uncertain', 0)})")
        L.append(f"| {name} | " + " | ".join(cells) + " |")
    L.append("")
    L.append("Paired exact years against the tagger, before the separate trace would set the final date. "
             "The evidence check uses the exact self or neighbour excerpt with the app's normalized quote and "
             "year rules (including recognized two-digit forms and OCR damage). Quote support measures traceability.")
    L.append("")
    for arm, a in dt["arms"].items():
        p = a["paired_vs_tagging"]
        ev = a["evidence"]
        yrs = sum(v for k, v in ev.items() if k.startswith("source_"))
        L.append(f"- **{o['arms'][arm]['name']}:** both right {p.get('both', 0)}, only unified {p.get('only_b', 0)}, "
                 f"only tagging {p.get('only_a', 0)}, neither {p.get('neither', 0)}; p {f3(p['p'])}. Years given {yrs}: "
                 f"from the document itself {ev.get('source_self', 0)}, from a neighbour {ev.get('source_neighbour', 0)} "
                 f"(Date Uncertain on {ev.get('neighbour_marked_uncertain', 0)} of them), other source {ev.get('source_other', 0)}; "
                 f"no year {ev.get('no_year', 0)}. Quote in the cited text {ev.get('quote_in_text', 0)}, carrying the year "
                 f"{ev.get('quote_has_year', 0)}, both {ev.get('evidence_valid', 0)} of {yrs} with app rules "
                 f"({ev.get('literal_quote_and_year', 0)} of {yrs} with the older literal check).")
    L.append("")

    # enclosure
    L.append("## Enclosure proposals (no truth on these documents: rates and cues)")
    L.append("")
    for arm, s in o["enclosure"].items():
        c = s["confidence"]
        L.append(f"- **{o['arms'][arm]['name']}:** of {s.get('docs', 0)} documents ({s.get('with_p1', 0)} with a P1), "
                 f"announces an enclosure {s.get('announces', 0)} (literal quote {s.get('announces_quote_in_text', 0)}, "
                 f"normalized quote {s.get('announces_quote_normalized', 0)}); "
                 f"sent with P1 {s.get('sent_with_previous', 0)} (literal quote {s.get('sent_with_quote_in_text', 0)}, "
                 f"normalized quote {s.get('sent_with_quote_normalized', 0)}); "
                 f"confidence median {f2(c['median'])}, at least 0.5 on {c['at_least_0.5']}, at least 0.9 on {c['at_least_0.9']}. "
                 "Cue words in the quotes: " + (", ".join(f"{k} {v}" for k, v in s["cues"].items()) or "none") + ".")
    L.append("")
    L.append("Subject tags (no truth; the prompt asks for 2 to 6): " + "; ".join(
        f"{o['arms'][arm]['name']} mean {f2(s['mean_tags'])} a document, in range on {s['in_2_to_6']} of {s['docs']}"
        for arm, s in o["subject_tags"].items()) + ".")
    L.append("")

    # cost
    c = o["cost"]
    L.append("## Cost and latency")
    L.append("")
    L.append("Separate historical ledgers. The tagging and item calls come from the 299-document study, the trace "
             "from a different Vision-dating study, and the entity calls from the 138-letter window experiment. "
             "The entity ledger includes successful pilot calls alongside the scored runs. "
             "The cost column totals successful calls at the accounting rate in each ledger. "
             "Gateway totals cover only calls with a gateway bill recorded.")
    L.append("")
    L.append("| call | successful calls | prompt tokens mean | accounted total | gateway total (calls) | wall s mean / median |")
    L.append("|---|---|---|---|---|---|")
    for k, v in c["baseline"]["calls"].items():
        if v is None:
            L.append(f"| {k} | missing | - | - | - | - |")
            continue
        gw = f"${v['gateway_cost_total']:.4f} ({v['gateway_reported']})" if v["gateway_reported"] else "-"
        L.append(f"| {k} | {v['n']} | {v['prompt_mean']:.0f} | ${v['cost_total']:.4f} | {gw} | "
                 f"{v['wall_mean']:.1f} / {v['wall_median']:.1f} |")
    L.append("")
    for arm, v in c["arms"].items():
        if v["ledger"]:
            L.append(f"- {o['arms'][arm]['name']}: {v['ledger']['n']} successful calls, ${v['spent_usd']:.4f} "
                     f"accounted at list price, {f2(v['wall_s_per_doc'])} s mean and {f2(v['wall_s_median'])} s median. "
                     f"At that rate, the projected cost is ${v['per_1000_usd']:.2f} per 1,000 calls.")
        else:
            L.append(f"- {o['arms'][arm]['name']}: no matched cost ledger in this score.")
    for key, label in (("historical_projection", "Historical 3k"), ("cloud_cap_projection", "Substituting the cloud 8k rates")):
        p = c["baseline"][key]
        if p:
            L.append(f"- {label}: ${p['per_1000_usd']:.2f} per 1,000 documents, "
                     f"{p['wall_s_per_doc_sequential']:.1f} s of sequential calls per document, both projected. "
                     "Assumes tagging, trace and item fields on every document, and the entity call on 138/299. "
                     "Dating images are outside this scenario.")
    L.append("")
    L.append("## App-matched comparisons")
    L.append("")
    L.append("| reader and profile | shipped comparator | evidence on the same documents |")
    L.append("|---|---|---|")
    L.append("| Apple Vision | Replay actual tagging, trace and item policies, and entity gates. Vision never fills sender. "
             "Known typed/printed pages are needed for the dedicated model entity call with Vision text. | "
             "Raw 3k and 8k entity proposals and repeats, preliminary tagger dates and image-item replies. "
             "No paired final dates or policy-eligible entity outcomes. |")
    L.append("| Cloud model OCR | First 8,000 scalars for the separate entity call. Names must be ranked, enabled "
             "and correspondence for the regular LLM route. Match the selected item and dating policies. | "
             "No unified 6k-head + 2k-tail or shipped-policy pair on identical cloud-reader OCR. |")
    L.append("| Mac model OCR | First 3,000 scalars for the separate entity call on known typed/printed correspondence "
             "when names are ranked and enabled. Optional dating image is manual. | Historical Vision-text 8B "
             "tagging (ent-local-shipped.md) and a separate local dating test (date-8b-local.md). "
             "No unified pair on the same Mac-reader text and profiles. |")
    L.append("")
    L.append("Compare the same documents with the same reader output, page kinds, neighbours, collection settings, "
             "model and reasoning budget where available. Log the invoked routes and any fallback. Report paired "
             "proposal differences, eligible correct/wrong fills and abstentions after EntityRunPolicy and "
             "ItemFieldPolicy, final dates after DateRoute and enclosure link resolution. Include the local "
             "NLTagger separately when low-confidence names are chosen. Show unsupported fields and failed replies "
             "on the attempted denominator. An enclosure quote match alone establishes no link. "
             "For the cloud candidate retain a separate rendered request hash and window ID "
             "`cloud-head-6000-tail-2000-v1` (use the full reader text up to 8,000 scalars, otherwise first 6,000 "
             "and last 2,000 with the omission marker). Report signature evidence by actual reader and signature "
             "location relative to the windows.")
    L.append("")
    L.append("For each profile and arm, count actual dispatches of tagging, trace, entities, item fields and dating "
             "images (including the trigger and manual usage where relevant). Multiply each count by the same "
             "route's measured cost per attempt and divide by all paired documents for that profile. Sum across "
             "calls for cost, and measure elapsed time by document/stage rather than assuming serial execution. "
             "Record total billed spend including retries separately. The matched dispatch counts and prices "
             "required for that calculation are missing here.")
    L.append("")
    L.append("## What it says")
    L.append("")
    L.append("- The longer entity window improved sender proposals on Vision text (ent-8k-paired.md). The historical "
             "unified text arm's comparison with the earlier 3k baseline cannot establish parity with the 8k cap "
             "or the eligible fills delivered on cloud-model or Mac-model OCR.")
    L.append("- The date rows compare preliminary years against Finder tags, before the app's trace and "
             "propagation. The paired counts show which documents change.")
    L.append("- The owner-checked pairs compare historical unified text proposals with the separate image "
             "item-field call. These requests use different media and models. Enclosure rows measure proposals "
             "and citation support. The historical cost projections combine different samples and call settings.")
    L.append("")
    L.append("## The image pass under a VLM reader")
    L.append("")
    L.append("The former population estimate is withdrawn. In the ABBYY-selected 122-document diagnostic "
             "(`date-image.md`), Gemini quoted a date carrying the Finder-tag year on 56 documents and proposed a "
             "matching document year on 52. Vision contained the year or the quote for 36 of the 56. The 56 quote "
             "cases included 23 typed, 18 printed, 10 handwritten and five stamped dates. On four owner-read "
             "cases the page year differs from the tag. These outcomes describe different measurements.")
    L.append("")
    L.append("The 32% call share in `date-route-pipeline.md` belongs to that historical Vision study. "
             "The [paired design](../../execution-plans/items/W49.proc-metadata-consolidate-lead.md#paired-dating-image-test) "
             "uses the actual year-candidate trigger on each reader's output and holds its trace fixed across "
             "the image and no-image decisions. It counts correct dates gained and lost, newly wrong years, "
             "and call frequency. Independently read page dates and confirmed undated cases are required for "
             "the corresponding accuracy claims. A matched VLM-reader result is missing.")
    L.append("")
    L.append("## Measurement card")
    L.append("")
    L.append("- **Truth.** GPT 5.6 Luna and Claude Sonnet 5 drafted the entity fields, with Sonnet also adjudicating. "
             "Owner checks and the sending-place rule are folded in. Gemini 3.7 Flash and GPT 5.6 Luna drafted the item "
             "fields, with Gemini also adjudicating. Four owner sheets are folded in. Sheets 2–4 started from the "
             "Gemini image prompt's value, and the agreed controls cover only a subset of the drafted fields. Dates "
             "here use the owner's Finder year and month tags. Enclosure and subject tags have no reference labels.")
    L.append("- **Selection.** The 219 base documents inherit the historical draws, including 56 correspondence additions "
             "chosen using ABBYY text cues and 60 articles and reports chosen by Gemini 3.8's format call. The "
             "60 clippings and 20 handwritten documents were selected by owner tags. The historical unified calls "
             "used Vision text and neighbours.")
    L.append("- **Comparison.** The same historical Vision text (the first 8 and last 2 pages) and the same neighbours for every "
             "arm of the unified call. The baselines are the app's own calls as the cache holds them, each on its own "
             "input (tagging 3,000 characters and 300 of each neighbour; the entity call 3,000 or 8,000 characters and repeats; the "
             "item-field call the page images and 16,000 characters) and its own model and thinking setting (3.7 on "
             "the gateway for tagging and item fields, 3.8 on AI Studio for the entity call and the unified call; "
             "the unified call at thinking low, the tagging and entity calls with no thinking setting, the item-field "
             "call at low). The Sherlock unified arm used Qwen3.6 27B FP8 on vLLM at temperature zero with thinking "
             "off. Its settings and historical request are distinct from the revised lead pilot.")
    L.append("- **Noise.** Entity and item-field pairs carry document-bootstrap intervals or the exact sign test; the "
             "entity call's rerun gives its floor. Each historical unified arm ran once. A confidence interval "
             "spanning zero leaves the ordering uncertain.")
    L.append("- **Scope.** One OCR source (Apple Vision) and one owner benchmark panel. The date comparison "
             "uses the year before the app's trace and propagation. The [lead trial record]"
             "(../../execution-plans/items/W49.proc-metadata-consolidate-lead.md) tracks the revised requests, "
             "model OCR and paired dating-image test.")
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--arm", action="append", help="score this cached arm; repeat to select several")
    parser.add_argument("--report-date", help="retain the original measurement date when rescoring a stored run")
    parser.add_argument("--lead", action="store_true",
                        help="score every arm on the lead arms' common panel into metadata-unified-lead.md")
    parser.add_argument("--name", help="with --lead: write metadata-unified-lead-<name>.md")
    parser.add_argument("--lead-panel-size", type=int, help="with --lead: require this exact frozen prefix")
    args = parser.parse_args()
    if args.lead_panel_size is not None and not args.lead:
        parser.error("--lead-panel-size requires --lead")
    build(args.arm, report_date=args.report_date, lead=args.lead, out_name=args.name, lead_panel_size=args.lead_panel_size)
