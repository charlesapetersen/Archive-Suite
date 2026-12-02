#!/usr/bin/env python3
"""W46.model-sweep's A04 arm: Gemini 3.1 Flash-Lite on the whole public TABME++ stream's text windows, via OpenRouter.

  PY=$(segbench/torch-env.sh)
  $PY model_sweep_a04.py plan                 # catalogue, request set, allowance and ledger (no calls)
  $PY model_sweep_a04.py collect --limit 1    # the smoke: one of the largest windows
  $PY model_sweep_a04.py collect              # the rest, resumable; settled calls are never re-sent
  $PY model_sweep_a04.py reconcile            # after a transport failure: keep its charge, free its window
  $PY model_sweep_a04.py score                # no calls -> segbench-results/seg-tabme-a04.{json,md}

WHY THIS ROUTE. The December 1 Stanford relay catalogue lists no Gemini 3.1 Flash-Lite for this account
(bench-corpus/model-sweep-20261128.md), and the owner's rule is to use other supported routes for a model the relay lacks and
never to ask the relay for it (root CLAUDE.md, 2026-11-28). TABME++ is public, so OpenRouter is in scope. One
provider is pinned for the whole run (Google Vertex, global, zero data retention, no fallbacks, data collection
denied), and the provider and model each reply names are checked. The run began on Vertex's standard tier and
continues on AI Studio's Flex tier (ROUTES, below); both serve the same pinned revision.

FIXED BEFORE ANY ANSWER: the request set is model_sweep_relay.a04_requests, the verified November 30 freeze (2,080
stride-three K = 7 text windows over 6,237 pages; the g1 gateway prompt and schema, temperature 0, reasoning low,
JSON mode, 4,096 output tokens), with only the model ID and the OpenRouter routing fields added. Scoring is
seg_tabme's (combine, assemble, boundary F1, a 2,000-draw bootstrap over truth documents, seed 46), against the
Sherlock teacher and students over the whole stream and, on the 504-page cut, against Gemini 3.7 Flash's text arm
(seg_tabme_gateway's gateway replies). No input or limit changes to make the budget fit.

MONEY. The arm's $4.25 allocation from model_sweep_relay.ARMS, inside the shared $7 sweep ceiling. While a collect
runs, the shared ledger holds one row ``openrouter/a04`` reserving the whole allocation; the per-call journal here
is the record (reserve before send, settle at the larger of the token estimate at the pinned price and OpenRouter's
own figure, an unknown outcome stays charged at its reservation). A 429 ran no inference and is waited out; any
other failure stops the run, and no answered request is ever re-sent. Replies stay in the local artifact store.
"""
from __future__ import annotations

import argparse
from collections import Counter
import concurrent.futures as cf
import fcntl
import json
import os
from pathlib import Path
import sys
import threading
import time
import uuid

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import model_sweep_relay as relay  # noqa: E402
import seg_tabme as ST  # noqa: E402

API = "https://openrouter.ai/api/v1"
ENDPOINT = API + "/chat/completions"
MODEL = "google/gemini-3.1-flash-lite"
REVISION = MODEL + "-20260507"
# tag -> (OpenRouter's provider name, $ per million prompt / completion with reasoning billed as completion,
# zero-retention required). The run began on Vertex's standard tier; a 40-window costing sample projected $5.42 for
# the stream, past the arm's allocation, so the rest goes to AI Studio's Flex tier: the same revision at half price.
ROUTES = {"google-vertex/global": ("Google", (0.25, 1.50), True),
          "google-ai-studio/flex": ("Google AI Studio", (0.125, 0.75), False)}
DEFAULT_ROUTE = "google-ai-studio/flex"
PRICE = ROUTES["google-vertex/global"][1]   # the allowance's bound, the dearer route's rates
ARM_CAP = float(relay.ARMS["a04"][1])
SHARED_CAP = float(relay.SHARED_CAP)
CONCURRENCY = 4
SWEEP = relay.ARTIFACTS / "model-sweep-20261128"
STORE = SWEEP / "openrouter-a04"
PACK = relay.ARTIFACTS / ST.PACK_NAME
LEDGER_KEY = "openrouter/a04"
RESULTS = HERE.parents[1] / "segbench-results"
_lock = threading.Lock()
_stop = threading.Event()


def jobs(route=DEFAULT_ROUTE):
    """[(window, body, identity, cache_key, {route: identity})] in the freeze's order, the body and identity those of
    ``route``. The frozen request is the same on every route; only OpenRouter's routing fields differ."""
    keys = {tuple(w["window"]): w["cache_key"]
            for w in map(json.loads, (PACK / "teacher-t/windows.jsonl").read_text().splitlines())}
    out = []
    for window, base in relay.a04_requests(MODEL, PACK):
        bodies = {}
        for tag, (_, price, zdr) in ROUTES.items():
            bodies[tag] = {**base, "usage": {"include": True},
                           "provider": {"order": [tag], "only": [tag], "allow_fallbacks": False,
                                        "require_parameters": True, "data_collection": "deny",
                                        **({"zdr": True} if zdr else {}),
                                        "max_price": {"prompt": price[0], "completion": price[1]}}}
        ids = {tag: relay.fingerprint([ENDPOINT, "a04", window, b]) for tag, b in bodies.items()}
        out.append((window, bodies[route], ids[route], keys[tuple(window)], ids))
    if len({i for j in out for i in j[4].values()}) != len(out) * len(ROUTES):
        raise SystemExit("duplicate request identity")
    return out


def allowance(body):
    """Input: a token a UTF-8 text byte plus 2,048 overhead; output: twice the cap, in case reasoning is billed
    beyond it. A bound to stop on, not a billing figure."""
    text = sum(len(p["text"].encode()) for p in body["messages"][0]["content"])
    return ((text + 2048) * PRICE[0] + 2 * body["max_tokens"] * PRICE[1]) / 1e6


# --- the per-call journal ---------------------------------------------------------------------------

def records():
    p = STORE / "calls.jsonl"
    out = []
    for line in (p.read_text().splitlines() if p.exists() else []):
        try:
            out.append(json.loads(line))
        except json.JSONDecodeError:
            raise SystemExit("journal has a torn line; reconcile it by hand") from None
    return out


def latest():
    out = {}
    for r in records():
        out[r["id"]] = r
    return out


def spent():
    return sum(r["charge"] for r in latest().values())


def append(rec):
    STORE.mkdir(parents=True, exist_ok=True)
    with (STORE / "calls.jsonl").open("a") as f:
        f.write(json.dumps(rec) + "\n"); f.flush(); os.fsync(f.fileno())


def reply(identity):
    p = STORE / "replies" / f"{identity}.json"
    return json.loads(p.read_text()) if p.exists() else None


def state():
    """identity -> 'settled' | 'unknown' from the journal; a reserve with no settle is unknown. An attempt abandoned
    by ``reconcile`` keeps its charge in spent() but no longer holds its window."""
    out = {}
    for r in latest().values():
        if r["event"] != "abandoned":
            out[r["request_sha256"]] = "settled" if r["event"] == "settle" else "unknown"
    return out


# --- the shared sweep ledger ------------------------------------------------------------------------

def shared(entries, status, cost=None):
    row = {"model": MODEL, "revision": REVISION, "endpoint": "openrouter: " + ", ".join(ROUTES), "arm": "a04",
           "journal": str(STORE / "calls.jsonl"), "reserved": ARM_CAP, "status": status}
    if cost is not None:
        row["cost"] = round(cost, 8)
    entries[LEDGER_KEY] = row
    tmp = SWEEP / "spend-ledger.json.tmp"
    tmp.write_text(json.dumps(entries, ensure_ascii=False, indent=2))
    tmp.replace(SWEEP / "spend-ledger.json")


def other_charges(entries):
    total = 0.0
    for key, rec in entries.items():
        if key == LEDGER_KEY:
            continue
        if rec["status"] not in relay.SETTLED:
            raise SystemExit(f"shared ledger row {key} needs reconciliation")
        total += float(rec["cost"])
    return total


# --- the route --------------------------------------------------------------------------------------

def preflight(route):
    import requests
    name, price, zdr_required = ROUTES[route]
    got = requests.get(f"{API}/models/{MODEL}/endpoints", timeout=20, allow_redirects=False)
    if got.status_code != 200:
        raise SystemExit(f"catalogue returned HTTP {got.status_code}")
    offers = [e for e in got.json()["data"]["endpoints"] if e["tag"] == route]
    if len(offers) != 1:
        raise SystemExit("expected exactly one pinned endpoint")
    o = offers[0]
    want = {"max_tokens", "temperature", "reasoning_effort", "response_format"}
    if (o["name"] != f"{name} | {REVISION}" or o["status"] != 0 or o["max_completion_tokens"] < 4096
            or not want <= set(o["supported_parameters"])):
        raise SystemExit("pinned endpoint, revision or parameter check failed")
    p = o["pricing"]
    if (float(p["prompt"]) * 1e6 > price[0] or float(p["completion"]) * 1e6 > price[1]
            or float(p.get("internal_reasoning", 0)) * 1e6 > price[1] or float(p.get("request", 0)) != 0):
        raise SystemExit("endpoint price above the pinned rates")
    if zdr_required:
        zdr = requests.get(f"{API}/endpoints/zdr", timeout=20, allow_redirects=False).json()["data"]
        if not any(e["model_id"] == MODEL and e["tag"] == route for e in zdr):
            raise SystemExit("pinned endpoint is not on the zero-retention list")
    return {"tag": route, "endpoint": o["name"], "pricing": {k: p[k] for k in ("prompt", "completion", "internal_reasoning")}}


def done(job, st):
    """The identity this window was sent under on any route, if it was."""
    return next((i for i in job[4].values() if i in st), None)


def call(job, secret, route):
    import requests
    window, body, identity, _, _ = job
    name, price, _ = ROUTES[route]
    if _stop.is_set():
        return "stopped"
    with _lock:
        st = state()
        if done(job, st):
            return "settled" if st[done(job, st)] == "settled" else "unknown"
        reserve = allowance(body)
        if spent() + reserve > ARM_CAP:
            _stop.set()
            return "skipped"
        rec = {"id": uuid.uuid4().hex, "event": "reserve", "charge": reserve, "window": [window[0], window[-1]],
               "request_sha256": identity, "model": MODEL, "endpoint": route, "t": time.time()}
        append(rec)
    r = None
    for wait in (0, 20, 60, 120, 240):
        time.sleep(wait)
        try:
            r = requests.post(ENDPOINT, json=body, timeout=(15, 300), allow_redirects=False,
                              headers={"Authorization": "Bearer " + secret})
        except requests.RequestException as e:   # usage unknown: the reservation stays charged
            with _lock:
                append({**rec, "event": "unknown", "error": type(e).__name__})
            _stop.set()
            return "unknown"
        if r.status_code != 429:
            break
    try:
        got = r.json()
    except ValueError:
        got = {"raw": r.text[:2000]}
    usage = got.get("usage") or {}
    known = all(isinstance(usage.get(k), int) for k in ("prompt_tokens", "completion_tokens"))
    estimate = (usage["prompt_tokens"] * price[0] + usage["completion_tokens"] * price[1]) / 1e6 if known else None
    cost = usage.get("cost") if isinstance(usage.get("cost"), (int, float)) else None
    choice = (got.get("choices") or [{}])[0]
    raw = (choice.get("message") or {}).get("content") or ""
    finish = choice.get("finish_reason")
    route_ok = r.status_code == 200 and not got.get("error") and got.get("provider") == name \
        and str(got.get("model", "")).startswith(MODEL)
    if not route_ok or (estimate is None and cost is None):
        with _lock:
            dest = STORE / "replies" / f"{identity}.json"
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_text(json.dumps({"request_sha256": identity, "valid": False, "response": got}))
            append({**rec, "event": "unknown", "http": r.status_code, "provider": got.get("provider"),
                    "returned_model": got.get("model"), "error": str(got.get("error"))[:300]})
        _stop.set()
        return "unknown"
    charge = max(estimate or 0.0, cost or 0.0)
    _, _, _, W, _ = ST._seg()
    status = "length" if finish == "length" else "ok"
    try:
        if finish != "stop":
            raise ValueError(f"finish {finish}")
        W.parse_answer(raw, window)
    except (ValueError, KeyError, TypeError, W.ParseError):
        status = "unparsed" if status == "ok" else status
    with _lock:
        dest = STORE / "replies" / f"{identity}.json"
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp = dest.with_suffix(".tmp")
        tmp.write_text(json.dumps({"request_sha256": identity, "window": window, "valid": status == "ok",
                                   "status": status, "raw": raw, "response": got}, ensure_ascii=False))
        tmp.replace(dest)
        append({**rec, "event": "settle", "charge": charge, "estimate": estimate, "openrouter_cost": cost,
                "status": status, "finish": finish, "usage": {k: usage.get(k) for k in
                                                              ("prompt_tokens", "completion_tokens")},
                "reasoning_tokens": (usage.get("completion_tokens_details") or {}).get("reasoning_tokens"),
                "returned_model": got.get("model"), "wall_s": round(time.time() - rec["t"], 1)})
        total = spent()
    if charge > rec["charge"]:
        _stop.set()                       # billed past its own bound: stop and look
    print(f"{window[0]}-{window[-1]} {status} ${charge:.6f} arm ${total:.4f}", flush=True)
    return status


def cmd_reconcile(a):
    """A transport failure (no HTTP reply) leaves usage unknown. Keep its reservation charged, as if billed in full,
    and free its window to be sent once more by the next collect. Any other unknown outcome is left for a person."""
    STORE.mkdir(parents=True, exist_ok=True)
    with (STORE / "collect.lock").open("a") as own:
        fcntl.flock(own, fcntl.LOCK_EX | fcntl.LOCK_NB)
        stuck = [r for r in latest().values() if r["event"] == "unknown"]
        if any("http" in r or r.get("error") not in ("ConnectionError", "ReadTimeout", "ConnectTimeout") for r in stuck):
            raise SystemExit("an unknown outcome had an HTTP reply or another error; reconcile it by hand")
        for r in stuck:
            append({**r, "event": "abandoned", "note": "transport failure; reservation kept as the charge"})
            print(f"{r['window'][0]}-{r['window'][1]}: abandoned, ${r['charge']:.6f} kept charged")


def cmd_plan(a):
    route = preflight(a.route)
    js = jobs(a.route)
    allow = sum(allowance(j[1]) for j in js)
    st = state()
    print(json.dumps({"route": route, "requests": len(js), "request_set_sha256": relay.fingerprint([j[2] for j in js]),
                      "windows_sent": sum(done(j, st) is not None for j in js),
                      "settled": sum(v == "settled" for v in st.values()),
                      "unknown": sum(v == "unknown" for v in st.values()),
                      "arm_spent_usd": round(spent(), 6), "arm_cap_usd": ARM_CAP,
                      "allowance_all_usd": round(allow, 2)}, indent=1))


def cmd_collect(a):
    route = preflight(a.route)
    js = jobs(a.route)
    if a.limit == 1:     # the smoke takes one of the largest windows first
        js = sorted(js, key=lambda j: -allowance(j[1]))
    STORE.mkdir(parents=True, exist_ok=True)
    with (SWEEP / "spend-ledger.lock").open("a") as lk, (STORE / "collect.lock").open("a") as own:
        fcntl.flock(own, fcntl.LOCK_EX | fcntl.LOCK_NB)
        fcntl.flock(lk, fcntl.LOCK_EX | fcntl.LOCK_NB)
        entries = json.loads((SWEEP / "spend-ledger.json").read_text())
        if other_charges(entries) + ARM_CAP > SHARED_CAP:
            raise SystemExit("the shared sweep ceiling cannot hold this arm's allocation")
        if any(v == "unknown" for v in state().values()):
            raise SystemExit("an earlier call's outcome is unknown; reconcile the journal first")
        if not a.limit and not any(r.get("status") == "ok" for r in latest().values()):
            raise SystemExit("a successful smoke is required before expanding")
        shared(entries, "reserved")
        import method_openrouter as router
        secret = router.api_key()
        st = state()
        pending = [j for j in js if not done(j, st)]
        if a.limit and a.limit > 1:   # a costing sample, spread evenly over the stream
            pending = pending[:: max(1, len(pending) // a.limit)][: a.limit]
        elif a.limit:
            pending = pending[:1]
        print(f"{route['endpoint']}: {len(pending)} windows to send, arm ${spent():.4f} of ${ARM_CAP:.2f}", flush=True)
        res = Counter()
        with cf.ThreadPoolExecutor(1 if a.limit else CONCURRENCY) as ex:
            for out in ex.map(lambda j: call(j, secret, a.route), pending):
                res[out] += 1
        st = state()
        clean = not any(v == "unknown" for v in st.values())
        shared(entries, "ok" if clean else "reserved", spent() if clean else None)
        print(f"{dict(res)}; {sum(v == 'settled' for v in st.values())} of {len(js)} settled, "
              f"arm ${spent():.4f}{'' if clean else '; UNKNOWN outcomes hold their reservations'}", flush=True)
        if res["skipped"]:
            print("arm allocation reached: the rest are left unsent", flush=True)


# --- scoring ----------------------------------------------------------------------------------------

def cmd_score(a):
    import rescore
    import seg_tabme_gateway as STG
    rescore.no_network()
    _, _, _, W, SWM = ST._seg()
    freeze = ST.check(PACK)
    col, stream = ST.load(PACK)
    truth = [p.label for p in col.pages]
    spans = W.windows(len(truth))
    js = jobs()
    got, failed = {}, Counter()
    by_route = Counter()
    for window, _, _, key, ids in js:
        h = next((x for x in map(reply, ids.values()) if x is not None), None)
        by_route[next((t for t, i in ids.items() if reply(i) is not None), "none")] += 1
        if h is not None and h.get("status") in relay.SETTLED:
            got[tuple(window)] = {"cache_key": key, "window": window, "result": h["raw"],
                                  "status": "ok" if h["status"] == "ok" else "failed"}
            failed[h["status"]] += 1
    comb = SWM.combine_units(col, spans, ST.judge_from(got))   # RuntimeError: a window never answered
    lite = ST.per_doc(truth, W.assemble(col, comb, True).labels)
    arms, rows = {"flash-lite-t": lite}, []
    rows.append({"arm": "flash-lite-t", "route": f"Gemini 3.1 Flash-Lite ({REVISION}, OpenRouter: {dict(by_route)})",
                 "modality": "t", "failed_windows": failed["unparsed"] + failed["length"], **ST.metrics(lite)})
    for name, p in freeze["packs"].items():
        g, nf = ST.answers(PACK, PACK / "runs", name)
        c = SWM.combine_units(col, spans, ST.judge_from(g))
        arms[name] = ST.per_doc(truth, W.assemble(col, c, True).labels)
        rows.append({"arm": name, "route": f"{p['role']} (Sherlock, W46.seg-tabme)", "modality": p["modality"],
                     "failed_windows": nf, **ST.metrics(arms[name])})
    for name, labels in {"all-new": ["New"] * len(truth), "no-boundaries": ["New"] + ["Cont"] * (len(truth) - 1)}.items():
        rows.append({"arm": name, "route": "baseline", **ST.metrics(ST.per_doc(truth, labels))})
    intervals, paired = ST.bootstrap(arms)
    # The 504-page cut, matched to Gemini 3.7 Flash's text arm through the gateway (seg_tabme_gateway's replies).
    SWG = STG._gw()
    _, sub, _ = STG.subset(PACK)
    st = [p.label for p in sub.pages]
    docs = sum(t == "New" for t in st)
    # Its request keys need the staged OCR text, since cleared from the bench cache, so the saved replies are matched
    # by their recorded arm and span instead; the rebuilt row must reproduce the published one.
    saved = {}
    for f in (SWG.STORE / "replies").glob("*.json"):
        h = json.loads(f.read_text())
        if h["request"]["arm"] == "k7-t":
            lo, hi = h["request"]["span"]
            saved[tuple(range(lo, hi + 1))] = h
    nf37 = Counter()

    def judge37(c, lo, hi):
        nums = [c.pages[i].n for i in range(lo, hi)]
        h = saved.get(tuple(nums))
        if h is None:
            raise RuntimeError(f"no saved Gemini 3.7 reply for {nums[0]}-{nums[-1]}")
        if not h["valid"]:
            nf37["failed"] += 1
            return ST._seg()[1].neutral(nums)
        return SWG.parse(h["raw"], nums, False)
    c37 = SWM.combine_units(sub, W.windows(len(st)), judge37)
    cut = {"gemini-3.7-k7-t": ST.per_doc(st, W.assemble(sub, c37, True).labels),
           "flash-lite-t": lite[:docs], "teacher-t": arms["teacher-t"][:docs]}
    if sum(r["pages"] for r in cut["flash-lite-t"]) != len(st):
        raise SystemExit("the cut documents do not line up with the whole stream's")
    published = next(r for r in json.loads((RESULTS / "seg-tabme-gateway.json").read_text())["rows"]
                     if r["arm"] == "gemini-k7-t")
    if abs(ST.metrics(cut["gemini-3.7-k7-t"])["boundary_f1"] - published["boundary_f1"]) > 1e-9:
        raise SystemExit("the rebuilt Gemini 3.7 text row does not reproduce seg-tabme-gateway.json")
    cut_int, cut_paired = ST.bootstrap(cut)
    ledger = [r for r in latest().values() if r["event"] == "settle"]
    out = {"tag": "W46.model-sweep", "arm": "a04", "stream_sha256": freeze["stream"]["stream_sha256"],
           "windows": len(spans), "answered": len(got), "outcomes": dict(failed), "rows": rows,
           "intervals": intervals, "paired": paired,
           "cut": {"pages": len(st), "documents": docs,
                   "rows": [{"arm": k, **ST.metrics(v)} for k, v in cut.items()],
                   "intervals": cut_int, "paired": cut_paired, "gemini_37_failed": sum(nf37.values())},
           "ledger": {"calls": len(ledger), "charged_usd": round(spent(), 6),
                      "openrouter_usd": round(sum(r.get("openrouter_cost") or 0 for r in ledger), 6),
                      "estimate_usd": round(sum(r.get("estimate") or 0 for r in ledger), 6),
                      "prompt_tokens": sum(r["usage"]["prompt_tokens"] or 0 for r in ledger),
                      "completion_tokens": sum(r["usage"]["completion_tokens"] or 0 for r in ledger),
                      "reasoning_tokens": sum(r.get("reasoning_tokens") or 0 for r in ledger),
                      "cap_usd": ARM_CAP, "revision": REVISION, "windows_by_route": dict(by_route)},
           "bootstrap": {"draws": ST.DRAWS, "seed": ST.SEED, "unit": "truth document"},
           "scored": time.strftime("%Y-%m-%dT%H:%M:%S")}
    (RESULTS / "seg-tabme-a04.json").write_text(json.dumps(out, indent=1) + "\n")
    for r in rows + out["cut"]["rows"]:
        print(f"{r['arm']:16} boundary F1 {r['boundary_f1']:.3f}  pages exact {r['pages_exact']:.3f}  "
              f"doc F1 {r['doc_f1']:.3f}  splits {r['false_splits']} merges {r['false_merges']}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("plan", "collect"):
        p = sub.add_parser(name)
        p.add_argument("--route", choices=ROUTES, default=DEFAULT_ROUTE)
    p.add_argument("--limit", type=int)
    sub.add_parser("reconcile")
    sub.add_parser("score")
    a = ap.parse_args()
    {"plan": cmd_plan, "collect": cmd_collect, "reconcile": cmd_reconcile, "score": cmd_score}[a.cmd](a)


if __name__ == "__main__":
    main()
