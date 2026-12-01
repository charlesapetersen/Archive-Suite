#!/usr/bin/env python3
"""Replay W47.wh-cascade-disagree using saved replies and emit aggregate JSON.

Inputs are private benchmark copies, never the source corpus. Run under the
project heavy lock. No OCR engines, network requests or paid calls are made.
"""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass, replace
from hashlib import sha256
import json
from math import isfinite
import os
from pathlib import Path
import random
from statistics import mean, median
import sys
from zipfile import ZipFile

import ocr_panel as panel
import ocr_panel_score as score
from ocr_logprob import token_features
from ocr_mac_local import load_reading
from ovisocr3_report import MAC_TIMING_PAGES
from post_read_flag import vision_text

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "corpus"))
import farmshare_results as farmshare
import routes

TAG = "W47.wh-cascade-disagree"
CACHE = panel.CACHE.parent
RESULTS = HERE.parents[1] / "segbench-results"
LIGHTON = "lightonocr-3-4b-mlx8"
V, L, O = "vision", "lighton", "ovis"
FIT_SHARE = 0.25
PILOT_LIMIT = 5
PILOT_CONFIDENCE = 0.995
GOOD = 0.90
MATERIAL = 0.05
RATIO = 1.5
GRIDS = {
    "disagreement": tuple(i / 20 for i in range(1, 21)),
    "vision-confidence": (0.001, 0.005, 0.01, 0.025, 0.05, 0.10),
    "lighton-confidence": (0.005, 0.01, 0.015, 0.02, 0.035, 0.05, 0.10, 0.20),
}
ARMS = {
    "vision-first": (V, L, O),
    "lighton-first": (L, V, O),
}
CONFIDENCE = {V: "vision-confidence", L: "lighton-confidence"}


@dataclass(frozen=True)
class Read:
    text: str
    nes: float
    seconds: float | None
    words: int
    confidence: float | None = None

    @property
    def ok(self):
        return bool(self.text)


@dataclass(frozen=True)
class Page:
    group: str
    kind: str
    reads: dict[str, Read]
    disagreement: float | None
    identity: str | None = None


@dataclass(frozen=True)
class Decision:
    result: Read
    check: Read | None = None
    retry: Read | None = None


def reading(truth, text, seconds, confidence=None, stratum="S0"):
    opts = score.STRATA[stratum]
    norm = score.normal(text, opts.get("keep", frozenset()), opts.get("hyphens", False))
    reference = score.normal(truth, opts.get("keep", frozenset()), opts.get("hyphens", False))
    if not reference:
        raise ValueError("Empty reference in score panel")
    if seconds is not None and (not isfinite(seconds) or seconds < 0):
        raise ValueError("Invalid read time")
    return Read(norm, score.nes(reference, norm) if norm else 0., seconds, len(text.split()), confidence)


def make_page(group, kind, reads, identity=None):
    vision, lighton = reads.get(V), reads[L]
    disagreement = 1 - score.nes(vision.text, lighton.text) if vision and vision.ok and lighton.ok else None
    return Page(group, kind, reads, disagreement, identity)


def split_owner(pages):
    # Assign by collection name alone, before using any reference scores.
    groups = sorted({p.group for p in pages}, key=lambda g: sha256(f"{TAG}\0{g}".encode()).digest())
    if len(groups) != 33 or len(pages) != 96:
        raise ValueError("Owner panel differs from the frozen 96 pages in 33 collections")
    dev = set(groups[:22])
    return ([p for p in pages if p.group in dev], [p for p in pages if p.group not in dev])


def json_file(path):
    return json.loads(path.read_text())


def mac_reply(path, identity, route):
    meta, parsed = load_reading(path)
    if not meta or meta["job"] != identity or meta["key"] != route or meta.get("cost", 0) != 0:
        raise ValueError("Missing or mismatched Mac reply")
    ok = meta["status"] == "ok" and meta["finish"] == "stop"
    return (parsed or {}).get("text", "") if ok else "", meta["wall_s"]


def load_owner(mac):
    from ovisocr3_mac import REVISION, ROUTE

    time_panel = json_file(CACHE / "W46.ocr-time-like-for-like/arms/vision.json")["pages"]
    vision_median = median(time_panel.values())
    pages = []
    for row in panel.rows():
        page = row["page"]
        if page in panel.AGREEMENT:
            continue
        truth = (panel.TRUTH / "truth" / f"{page}.txt").read_text()
        stem = f"{page}-original"
        vision = (panel.CACHE / "vision" / f"{stem}.txt").read_text()
        lines, confidence = vision_text(CACHE / "colour-dropout/lines/raw" / f"{page}.json")
        # Confidence from a separate recording is usable only if the scored text agrees.
        if score.normal(lines) != score.normal(vision):
            confidence = None
        lighton, lighton_s = mac_reply(panel.CACHE / "local" / LIGHTON / f"{stem}.json", stem, LIGHTON)
        logprob = panel.CACHE / "local" / f"{LIGHTON}-logprob"
        lp_text, _ = mac_reply(logprob / f"{stem}.json", stem, LIGHTON)
        probabilities = json_file(logprob / f"{stem}.raw.json")["logprobs"]
        lp = token_features(probabilities)["mean"] if probabilities and score.normal(lp_text) == score.normal(lighton) else None
        ovis_path = mac / "owner4096" / f"{page}.json"
        if Path(json_file(ovis_path)["meta"]["model"]).name != REVISION:
            raise ValueError("Mac Ovis reply comes from another snapshot")
        ovis, ovis_s = mac_reply(ovis_path, page, ROUTE)
        reads = {
            V: reading(truth, vision, time_panel.get(page, vision_median), confidence),
            L: reading(truth, lighton, lighton_s, lp),
            O: reading(truth, ovis, ovis_s),
        }
        pages.append(make_page(row["collection"], row["kind"], reads, page))
    return pages


def load_managed_probe(folder):
    """Identify the extra managed read beyond the matched timing controls."""
    pages = {path.stem for path in folder.glob("p[0-9][0-9][0-9].json")}
    extra = pages - MAC_TIMING_PAGES
    if not MAC_TIMING_PAGES <= pages or len(extra) != 1:
        raise ValueError("Expected the timing controls and one managed cap probe")
    page = extra.pop()
    reply = json_file(folder / f"{page}.json")
    if reply["finish"] != "stop" or not reply["text"].strip():
        raise ValueError("Managed cap probe did not complete")
    truth = (panel.TRUTH / "truth" / f"{page}.txt").read_text()
    return page, reading(truth, reply["text"], reply["wall_s"])


def replace_capped_attempt(pages, probe):
    identity, managed = probe
    selected = [p for p, choice in zip(pages, pilot_decisions(pages), strict=True)
                if p.identity == identity and choice.retry is not None and not choice.retry.ok]
    if len(selected) != 1 or not managed.ok or managed.seconds is None:
        raise ValueError("Expected one completed managed replacement for a selected standalone failure")
    target = selected[0]
    return [replace(p, reads={**p.reads, O: managed}) if p is target else p for p in pages]


def load_public(colab, farmshare_run):
    whole = colab / "ovis-whole.zip"
    fingerprint = {"sha256": sha256(whole.read_bytes()).hexdigest(), "bytes": whole.stat().st_size}
    if json_file(colab / "verified-local-receipt.json")[whole.name] != fingerprint:
        raise ValueError("Public Ovis archive differs from the verified receipt")
    routes.MANIFEST = RESULTS / "bench-corpus/manifest.jsonl"
    lighton = farmshare.read_records(farmshare_run)
    vision_run = CACHE / "bench-corpus/routes"
    vision_hashes = {j["id"]: j["sha256"] for j in json_file(vision_run / "manifest.json")["jobs"]}
    pages = []
    with ZipFile(whole) as archive:
        members = {p for p in archive.namelist() if p.startswith("public880/")}
        for ref in routes.frozen():
            if ref["stratum"] == "L9":
                continue
            job = routes.job_id(ref)
            member = f"public880/{job}.json"
            members.remove(member)
            ovis = json.loads(archive.read(member))
            l = lighton[job]
            if (ovis["id"] != job or ovis["model"] != "ATH-MaaS/OvisOCR3" or l["id"] != job
                    or ovis["sha256"] != l["sha256"]):
                raise ValueError("Mismatched public reply")
            truth = Path(ref["truth"]).read_text()
            stratum = ref["stratum"]
            reads = {
                L: reading(truth, farmshare.reading(l, "native"), l["wall_s"], stratum=stratum),
                O: reading(truth, farmshare.reading(ovis, "native"), ovis["wall_s"], stratum=stratum),
            }
            vision_path = vision_run / "vision" / f"{job}.txt"
            if vision_path.is_file():
                if vision_hashes[job] != ovis["sha256"]:
                    raise ValueError("Vision used a different public input")
                reads[V] = reading(truth, vision_path.read_text(), None, stratum=stratum)
            pages.append(make_page(ref["source"], stratum, reads))
        if members or len(pages) != 880:
            raise ValueError("Public reply coverage differs from the frozen whole-page panel")
    return pages


def decide(page, first, other, stronger, signal, cut=None):
    primary = page.reads[first]
    if signal == "first":
        return Decision(primary)
    if signal == "always-stronger":
        return Decision(page.reads[stronger])
    secondary = page.reads[stronger]
    if not primary.ok:
        return Decision(secondary, retry=secondary)
    if signal == "failure-only" or cut is None:
        return Decision(primary)

    check = None
    if signal in ("disagreement", "word-count"):
        check = page.reads[other]
        if signal == "disagreement":
            risk = page.disagreement
            triggered = risk is not None and risk >= cut
        else:
            # Processor's existing word-count option. An empty Vision reading supplies no vote.
            a, b = primary.words + 1, check.words + 1
            triggered = check.ok and max(a, b) / min(a, b) > cut
    elif signal == CONFIDENCE[first]:
        confidence = primary.confidence
        risk = (1 - confidence if first == V else -confidence) if confidence is not None else None
        triggered = risk is not None and risk >= cut
    else:
        raise ValueError(f"Unknown signal: {signal}")
    if not triggered:
        return Decision(primary, check=check)
    return Decision(secondary if secondary.ok else primary, check, secondary)


def decisions(pages, arm, signal, cut=None):
    return [decide(p, *arm, signal, cut) for p in pages]


def fit(pages, arm, signal):
    """Choose the highest dev NES at a 25% optional-attempt budget, with no trigger eligible."""
    def rank(cut):
        choices = decisions(pages, arm, signal, cut)
        optional = sum(choice.retry is not None and page.reads[arm[0]].ok
                       for page, choice in zip(pages, choices, strict=True))
        value = sum(choice.result.nes for choice in choices)
        if optional > FIT_SHARE * len(pages):
            return (-1, 0, 0)
        return (value, -optional, cut if cut is not None else float("inf"))

    return max((None, *GRIDS[signal]), key=rank)


def cluster_interval(pages, deltas):
    by_group = defaultdict(list)
    for page, delta in zip(pages, deltas, strict=True):
        by_group[page.group].append(delta)
    clusters = [(sum(d), len(d)) for d in by_group.values()]
    if len(clusters) < 2:
        return None
    rng = random.Random(47)
    draws = []
    for _ in range(4000):
        sums, sizes = zip(*rng.choices(clusters, k=len(clusters)))
        draws.append(100 * sum(sums) / sum(sizes))
    draws.sort()
    return [round(draws[100], 3), round(draws[3899], 3)]


def pilot_decisions(pages, limit=PILOT_LIMIT):
    """One run in the supplied completion order. Only an answered Vision page can use a slot."""
    attempts = 0
    for page in pages:
        primary, secondary = page.reads[V], page.reads[O]
        if (attempts < limit and page.kind in ("printed", "typewritten") and primary.ok
                and primary.confidence is not None and 0 <= primary.confidence <= PILOT_CONFIDENCE):
            attempts += 1
            yield Decision(secondary if secondary.ok else primary, retry=secondary)
        else:
            yield Decision(primary)


def summarize(pages, arm, signal, cut=None, *, baseline="failure-only"):
    first = arm[0]
    if signal == "capped-pilot":
        out = list(pilot_decisions(pages))
    else:
        out = decisions(pages, arm, signal, cut)
    base = decisions(pages, arm, baseline)
    first_reads = [p.reads[first] for p in pages]
    results = [d.result for d in out]
    deltas = [result.nes - d.result.nes for result, d in zip(results, base, strict=True)]
    checks = [d.check for d in out if d.check is not None]
    retries = [d.retry for d in out if d.retry is not None]
    pairs = list(zip(first_reads, results, strict=True))
    # Always-stronger replaces first-reader time. Checks and retry attempts are charged even when they fail.
    if signal == "always-stronger":
        added = results
        removed = first_reads
    else:
        added = checks + retries
        removed = []
    missing_time = sum(r.seconds is None for r in added + removed)
    factor = 1000 / (60 * len(pages))
    metrics = {
        "strict_nes_pct": round(100 * mean(r.nes for r in results), 3),
        "delta_vs_failure_only_points": round(100 * mean(deltas), 3),
        "cluster_95pct_interval": cluster_interval(pages, deltas),
        "failed_pages": sum(not r.ok for r in results),
        "retry_attempts": len(retries),
        "retry_failed": sum(not r.ok for r in retries),
        "optional_attempts": sum(d.retry is not None and r.ok for d, r in zip(out, first_reads, strict=True)),
        "checker_calls": len(checks),
        "initial_failures_recovered": sum(not a.ok and b.ok for a, b in pairs),
        "poor_to_good": sum(a.nes < GOOD <= b.nes for a, b in pairs),
        "good_crossed_below_90": sum(a.nes >= GOOD > b.nes for a, b in pairs),
        "good_degraded_at_least_5_points": sum(a.nes >= GOOD and a.nes - b.nes >= MATERIAL - 1e-12 for a, b in pairs),
        "improved_at_least_5_points": sum(b.nes - a.nes >= MATERIAL - 1e-12 for a, b in pairs),
        "degraded_at_least_5_points": sum(a.nes - b.nes >= MATERIAL - 1e-12 for a, b in pairs),
        "extra_read_minutes_per_1000_vs_first": (
            round(factor * (sum(r.seconds for r in added) - sum(r.seconds for r in removed)), 1)
            if not missing_time else None
        ),
        "unmeasured_read_times": missing_time,
        "retry_read_minutes_per_1000": round(factor * sum(r.seconds for r in retries), 1),
        "api_cost_usd_per_1000": 0,
    }
    if signal == "capped-pilot":
        metrics["accepted_lower_quality"] = sum(
            d.retry is not None and d.retry.ok and d.result.nes < a.nes
            for d, a in zip(out, first_reads, strict=True)
        )
    return metrics


def panel_results(pages, arms, policies):
    return {
        "pages": len(pages),
        "groups": len({p.group for p in pages}),
        "material_counts": dict(sorted(Counter(p.kind for p in pages).items())),
        "confidence_coverage": {r: sum(r in p.reads and p.reads[r].confidence is not None for p in pages) for r in (V, L)},
        "arms": {
            name: {sig: summarize(pages, arm, sig, cut) for sig, cut in policies[name].items()}
            for name, arm in arms.items()
        },
    }


def report(owner, public, managed_probe):
    dev, holdout = split_owner(owner)
    base = {"first": None, "failure-only": None, "always-stronger": None}
    policies = {
        name: {**base, "word-count": RATIO, "disagreement": fit(dev, arm, "disagreement"),
               CONFIDENCE[arm[0]]: fit(dev, arm, CONFIDENCE[arm[0]])}
        for name, arm in ARMS.items()
    }
    external = {name: {s: c for s, c in policy.items() if not s.endswith("-confidence")}
                for name, policy in policies.items()}
    print_holdout = [p for p in holdout if p.kind in ("printed", "typewritten")]
    print_dev = [p for p in dev if p.kind in ("printed", "typewritten")]
    vision_arm = ARMS["vision-first"]

    def capped_panel(pages):
        arms = {}
        for sig in ("first", "capped-pilot", "always-stronger"):
            metrics = summarize(pages, vision_arm, sig, baseline="first")
            metrics["gain_vs_vision_points"] = metrics.pop("delta_vs_failure_only_points")
            arms[sig] = metrics
        return {
            "pages": len(pages),
            "collections": len({p.group for p in pages}),
            "qualifying_pages": sum(r.retry is not None for r in pilot_decisions(pages, limit=len(pages))),
            "arms": arms,
        }

    development = capped_panel(print_dev)
    managed = replace_capped_attempt(print_dev, managed_probe)
    probe_id, managed_read = managed_probe
    probe_page = next(p for p in print_dev if p.identity == probe_id)
    metrics = summarize(managed, vision_arm, "capped-pilot", baseline="first")
    metrics["gain_vs_vision_points"] = metrics.pop("delta_vs_failure_only_points")
    development["arms"]["managed-probe"] = metrics
    development["managed_replacement"] = {
        "page": probe_id,
        "vision_nes_pct": round(100 * probe_page.reads[V].nes, 3),
        "managed_nes_pct": round(100 * managed_read.nes, 3),
        "standalone_attempt_seconds": round(probe_page.reads[O].seconds, 3),
        "managed_attempt_seconds": round(managed_read.seconds, 3),
    }
    return {
        "capped_vision_photo_pilot": {
            "limit_per_run": PILOT_LIMIT, "confidence_at_most": PILOT_CONFIDENCE,
            "holdout": capped_panel(print_holdout), "development_in_panel_order": development,
        },
        "fit_policy": {"optional_attempt_budget": FIT_SHARE, "thresholds": policies},
        "owner_development": panel_results(dev, ARMS, policies),
        "owner_holdout": panel_results(holdout, ARMS, policies),
        "owner_holdout_print_and_typescript": panel_results(
            print_holdout, ARMS, policies),
        "public_three_reader_overlap": panel_results([p for p in public if V in p.reads], ARMS, external),
        "public_whole_pages": panel_results(public, {"lighton-first": ARMS["lighton-first"]}, {"lighton-first": base}),
        "replay_api_cost_usd": 0,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    artifacts = Path(os.environ.get("AGENT_STATE", Path.home() / ".local/state/archive-autonomous")) / "artifacts"
    parser.add_argument("--mac", type=Path, default=artifacts / "w46-ovis-mac/evidence")
    parser.add_argument("--managed", type=Path, help="Saved Processor timing controls and cap probe (default: MAC/processor)")
    parser.add_argument("--colab", type=Path, default=artifacts / "colab-ocr-comparison-20261128")
    parser.add_argument("--farmshare", type=Path, default=Path.home() /
                        "Claude/Long term storage/FarmShare-open-sweep-20261019/outputs/"
                        "lightonocr3-4b/results/ocr/lightonocr3-4b")
    args = parser.parse_args()
    result = report(load_owner(args.mac), load_public(args.colab, args.farmshare),
                    load_managed_probe(args.managed or args.mac / "processor"))
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
