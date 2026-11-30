#!/usr/bin/env python3
"""Score the saved OCR family rerun and export aggregate benchmark data."""
import argparse
from collections import Counter
import csv
from hashlib import sha256
import json
from pathlib import Path
from zipfile import ZipFile

import ocr_rescore as review

S, P, R, F = review.S, review.P, review.R, review.F
RESULTS = review.RESULTS
DEEPSEEK = "deepseek-ocr-2"
MINERU = "mineru25-pro"


def load(path):
    return json.loads(path.read_text())


def check_records(records, jobs, model, job=None):
    if records.keys() != jobs.keys():
        raise ValueError(f"{model}: checkpoint and frozen manifest cover different inputs")
    for key, row in records.items():
        if (row["id"], row["sha256"], row["model"], row["job"]) != (key, jobs[key], model, job):
            raise ValueError(f"{model}: input or run identity mismatch")


def load_zip(path):
    with ZipFile(path) as archive:
        status = json.loads(archive.read("status.json"))
        if status["state"] != "completed_raw":
            raise ValueError(f"Incomplete archive: {path.name}")
        paths = [entry for entry in archive.namelist() if entry.endswith(".json") and entry != "status.json"]
        if len(paths) != len(set(paths)):
            raise ValueError(f"Duplicate record in {path.name}")
        indexed = {entry: json.loads(archive.read(entry)) for entry in paths}
        counts = {name: Counter(row["status"] for key, row in indexed.items() if key.split("/")[0] == name)
                  for name in status["runs"]}
        if (len(paths) != sum(run["n"] for run in status["runs"].values())
                or any(counts[name] != run["counts"] or sum(counts[name].values()) != run["n"]
                       for name, run in status["runs"].items())):
            raise ValueError(f"Archive counts disagree with status: {path.name}")
    return status, indexed


def newspapers(path, l9_jobs):
    status, indexed = load_zip(path)
    plan = status["page_map"]
    if plan.keys() != l9_jobs.keys():
        raise ValueError(f"Wrong newspaper panel in {path.name}")
    used = []
    hashes, readings, outcomes = {}, {}, {}
    for page, arm in plan.items():
        requests = arm["requests"]
        if arm["route"] == "app-regions":
            if not requests or len(set(requests)) != len(requests):
                raise ValueError(f"Empty or duplicated crop order in {path.name}")
            paths = [f"regions/{key}.json" for key in requests]
            for key, entry in zip(requests, paths, strict=True):
                row = indexed[entry]
                if (row["id"], row["page"], row["model"]) != (key, page, status["model_id"]):
                    raise ValueError(f"Wrong region identity in {path.name}")
        elif arm["route"] == "app-gate-whole" and requests == [page]:
            paths = [f"whole-fallback/{page}.json"]
            check_records({page: indexed[paths[0]]}, {page: l9_jobs[page]}, status["model_id"])
        else:
            raise ValueError(f"Unexpected newspaper route in {path.name}")
        used.extend(paths)
        hashes[page] = (arm["route"], [(key, indexed[key]["sha256"]) for key in paths])
        # A blank crop can be background. A capped crop makes its assembled page incomplete.
        replies = [indexed[key] for key in paths]
        capped = any(row["status"] == "cap" for row in replies)
        complete = all(row["status"] == "ok" and row["finish"] == "stop" for row in replies)
        parts = [F.reading(row, "native") for row in replies]
        readings[page] = "\n\n".join(filter(None, parts)) if complete else ""
        outcomes[page] = "ok" if readings[page] else "cap" if capped else "empty"
    if Counter(used) != Counter(indexed.keys()):
        raise ValueError(f"Unused or shared crop in {path.name}")
    return status, hashes, readings, outcomes


def scored(texts, truth, strata, outcomes):
    return {key: {**S.score(truth[key], text, strata[key]), "ok": bool(text), "outcome": outcomes[key]}
            for key, text in texts.items()}


def score_records(records, truth, strata):
    texts = {key: F.reading(row, "native") for key, row in records.items()}
    outcomes = {key: "ok" if texts[key] else "empty" if row["status"] == "ok" else row["status"]
                for key, row in records.items()}
    return scored(texts, truth, strata, outcomes)


def aggregate(rows):
    return {**S.aggregate(rows), "outcomes": dict(sorted(Counter(row["outcome"] for row in rows).items()))}


def group_scores(rows, groups):
    return {key: aggregate([row for page, row in rows.items() if page in selection])
            for key, selection in groups.items()}


def compare(rows, baseline):
    return S.paired([row["nes"] for row in rows.values()], [baseline[page] for page in rows], rounds=2000)


def owner_headline(rows, baseline):
    current = [rr for pp, rr in rows.items() if pp != "p081"]
    summary = aggregate(current)
    failures = summary["outcomes"]
    both = {pp: rr for pp, rr in rows.items() if pp != "p081" and rr["ok"] and baseline[pp][0]}
    interval = compare(both, {pp: rr[1] for pp, rr in baseline.items()})
    return {
        "pages": summary["n"], "answered": summary["ok"],
        "nes_answered": round(100 * summary["nes_answered"], 2), "strict": round(100 * summary["nes"], 2),
        "transport": 0, "model": len(current) - summary["ok"],
        **{key: failures.get(key, 0) for key in ("cap", "refusal", "empty")},
        "vs_baseline": {key: round(100 * interval[key], 2) for key in ("delta", "lo", "hi")} | {"n": len(both)},
        "p081": None, "public_pages": 895,
    }


def mineru(root, jobs, job):
    status = load(root / "status.json")
    prepared = load(root / "prepared.json")
    settings = status["settings"]
    if (status["state"] != "completed_raw" or status["job"] != job or status["terminal"] != len(jobs)
            or prepared["sha_check"] != "matches" or prepared["revision"] != settings["revision"]
            or settings["adapter"] != "mineru" or settings["settings"]["vllm_use_v2_model_runner"] != "0"):
        raise ValueError("Unexpected MinerU run receipt")
    records = F.read_records(root / "results/ocr" / MINERU)
    check_records(records, jobs, settings["model"], job)
    if Counter(row["status"] for row in records.values()) != Counter(status["counts"]):
        raise ValueError("MinerU checkpoint counts disagree with status")
    return status, records


def report(artifacts):
    original = artifacts / "ocr-family-coverage-20261117/scratch"
    public_jobs = {row["id"]: row["sha256"] for row in R.C.read_jsonl(original / "family-895/public895.jsonl")}
    owner_jobs = {row["id"]: row["sha256"] for row in R.C.read_jsonl(original / "family-96/truth99.jsonl")}
    originals = {row["page"]: row["sha256"] for row in load(P.CACHE / "manifest.json")["jobs"]
                 if row["scale"] == "original"}
    if owner_jobs != originals:
        raise ValueError("Owner launch manifest differs from the frozen original images")
    R.MANIFEST = RESULTS / "bench-corpus/manifest.jsonl"
    base_manifest = RESULTS / "bench-corpus/manifest-reference-440.jsonl"
    original440 = {R.job_id(row) for row in R.C.read_jsonl(base_manifest)}
    refs = {R.job_id(row): row for row in R.frozen()}
    if (len(refs) != 895 or refs.keys() != public_jobs.keys() or len(owner_jobs) != 99
            or len(original440) != 440 or not original440 <= refs.keys()):
        raise ValueError("Frozen panel coverage differs from the launch manifests")
    public_truth = {key: Path(row["truth"]).read_text() for key, row in refs.items()}
    public_strata = {key: row["stratum"] for key, row in refs.items()}
    owner_truth = {key: (P.TRUTH / "truth" / f"{key}.txt").read_text() for key in owner_jobs}
    owner_strata = dict.fromkeys(owner_jobs, "S0")
    owner96 = owner_jobs.keys() - P.AGREEMENT
    l9_jobs = {key: value for key, value in public_jobs.items() if public_strata[key] == "L9"}

    local = artifacts / "ocr-family-coverage-rerun-20261126"
    miner_public, public_replies = mineru(local / "895" / MINERU, public_jobs, "53897393")
    miner_owner, owner_replies = mineru(local / "96" / MINERU, owner_jobs, "53897414")
    miner_public_rows = score_records(public_replies, public_truth, public_strata)
    miner_owner_rows = score_records({key: owner_replies[key] for key in sorted(owner96)}, owner_truth, owner_strata)

    colab = artifacts / "colab-ocr-comparison-20261128"
    deep_whole, index = load_zip(colab / "deepseek-whole.zip")
    deep_news, plan, deep_l9_text, deep_l9_outcomes = newspapers(colab / "deepseek-newspapers.zip", l9_jobs)
    pinned = "aaa02f3811945a91062062994c5c4a3f4c0af2b0"
    if any(st["revision"] != pinned or st["model"] != DEEPSEEK for st in (deep_whole, deep_news)):
        raise ValueError("Wrong DeepSeek revision")
    public880 = public_jobs.keys() - l9_jobs.keys()
    deep_owner_replies = {row["id"]: row for entry, row in index.items() if entry.startswith("owner96/")}
    deep_public_replies = {row["id"]: row for entry, row in index.items() if entry.startswith("public880/")}
    check_records(deep_owner_replies, {key: owner_jobs[key] for key in owner96}, deep_whole["model_id"])
    check_records(deep_public_replies, {key: public_jobs[key] for key in public880}, deep_whole["model_id"])
    deep_owner_rows = score_records(deep_owner_replies, owner_truth, owner_strata)
    deep_public_rows = score_records(deep_public_replies, public_truth, public_strata)
    deep_public_rows.update(scored(deep_l9_text, public_truth, public_strata, deep_l9_outcomes))

    app_sets = {
        "newspapers": set(plan),
        "app-regions": {page for page, (arm, _) in plan.items() if arm == "app-regions"},
        "whole-fallback": {page for page, (arm, _) in plan.items() if arm == "app-gate-whole"},
    }
    crop_count = sum(len(plan[page][1]) for page in app_sets["app-regions"])
    if (len(deep_owner_rows), len(deep_public_rows), len(app_sets["app-regions"]),
            len(app_sets["whole-fallback"]), crop_count) != (96, 895, 14, 1, 948):
        raise ValueError("DeepSeek run has changed coverage")
    saved = load(colab / "deepseek-colab-scores.json")
    if deep_whole != saved["status"]["deepseek-whole"] or deep_news != saved["status"]["deepseek-newspapers"]:
        raise ValueError("DeepSeek run disagrees with its saved receipt")
    for key, rows in (("owner96", deep_owner_rows), ("public895", deep_public_rows)):
        previous = {row["page"]: row for row in saved["scores"][DEEPSEEK] if row["set"] == key}
        if rows.keys() != previous.keys() or any(
            row["ok"] != previous[page]["ok"] or abs(row["nes"] - (previous[page]["nes"] if row["ok"] else 0)) > 1e-9
            for page, row in rows.items()
        ):
            raise ValueError(f"Reproduced DeepSeek strict scores disagree on {key}")

    newspaper_rows = {DEEPSEEK: {key: deep_public_rows[key] for key in deep_l9_text}}
    for phase in ("paddle", "ovis"):
        status, other_plan, texts, outcomes = newspapers(colab / f"{phase}-newspapers.zip", l9_jobs)
        if plan != other_plan:
            raise ValueError(f"{phase} did not use the same ordered newspaper crop images")
        newspaper_rows[status["model"]] = scored(texts, public_truth, public_strata, outcomes)

    owner_meta = {row["page"]: row for row in P.rows()}
    owner_groups = {"overall": owner96}
    for kind in sorted({row["kind"] for row in owner_meta.values()}):
        owner_groups[kind] = {key for key in owner96 if owner_meta[key]["kind"] == kind}
    for tag in ("clippings", "tables", "table_form"):
        owner_groups[tag] = {key for key in owner96 if owner_meta[key][tag] == "yes"}
    public_groups = {"overall": set(refs), "without_newspapers": public880}
    public_groups.update({s: {key for key, st in public_strata.items() if st == s}
                          for s in sorted(set(public_strata.values()))})

    benchmarks = {}
    with (RESULTS / "ocr-scorers-pages.csv").open(newline="") as source:
        for row in csv.DictReader(source):
            by_route = benchmarks.setdefault(row["set"], {}).setdefault(row["route"], {}).setdefault(row["family"], {})
            by_route[row["page"]] = (row["ok"] == "True", float(row["nes"]))

    def baseline(panel, label, family=None):
        families = benchmarks[panel][label]
        if family is not None:
            return families[family]
        (pages,) = families.values()
        return pages

    def against(rows, panel, references):
        return {name: compare(rows, {page: values[1] for page, values in baseline(panel, name, family).items()})
                for name, family in references}

    output = {}
    for key, owner_rows, public_rows in ((DEEPSEEK, deep_owner_rows, deep_public_rows),
                                          (MINERU, miner_owner_rows, miner_public_rows)):
        owner_scores = group_scores(owner_rows, owner_groups)
        public_scores = group_scores(public_rows, public_groups)
        for scopes, rows, panel, incumbents in (
            (owner_scores, owner_rows, "owner96",
             (("qwen3.6-27b", "local panel"), ("lightonocr3-4b", None), ("qwen3.5-27b", "FarmShare panel"))),
            (public_scores, public_rows, "public895",
             (("qwen3.6-27b", "FarmShare panel"), ("churro-3b", None), ("lightonocr3-4b", None))),
        ):
            scopes["overall"]["paired"] = against(rows, panel, incumbents)
        output[key] = {"owner": owner_scores, "public": public_scores,
                       "headline": owner_headline(owner_rows, baseline("owner96", "qwen3.6-27b", "local panel"))}
    for stratum, incumbents in (
        ("L9", (("qwen3.5-27b", None), ("gemini3.7-flash-gw", None))),
        ("N5", (("ling3-flash-vl-fp8", None), ("gemini3.7-flash-gw", None))),
    ):
        rows = {page: miner_public_rows[page] for page in sorted(public_groups[stratum])}
        output[MINERU]["public"][stratum]["paired"] = against(rows, "public895", incumbents)
    output[DEEPSEEK]["run"] = {
        "model": deep_whole["model_id"], "revision": pinned, "versions": deep_whole["versions"],
        "owner_s": deep_whole["runs"]["owner96"]["seconds"],
        "public880_s": deep_whole["runs"]["public880"]["seconds"], "whole_load_s": deep_whole["load_s"],
        "newspaper_load_s": deep_news["load_s"], "region_s": deep_news["runs"]["regions"]["seconds"],
        "fallback_s": deep_news["runs"]["whole-fallback"]["seconds"],
    }
    output[MINERU]["run"] = {
        "model": miner_public["settings"]["model"], "revision": miner_public["settings"]["revision"],
        "versions": miner_public["settings"]["versions"],
        "owner99_s": miner_owner["wall_s"], "owner_load_s": miner_owner["load_s"],
        "public895_s": miner_public["wall_s"], "public_load_s": miner_public["load_s"],
        "owner_job": miner_owner["job"], "public_job": miner_public["job"],
    }
    mineru_sweep = []
    for subset, pages in (("full895", set(refs)), ("original440", original440), ("added455", refs.keys() - original440)):
        for stratum in (*sorted(set(public_strata.values())), "all"):
            rows = [row for key, row in miner_public_rows.items()
                    if key in pages and (stratum == "all" or public_strata[key] == stratum)]
            if rows:
                mineru_sweep.append({
                    "subset": subset, "stratum": stratum, "mode": "native", "route": MINERU, **S.aggregate(rows),
                    **{metric: sum(row[metric] for row in rows) / len(rows)
                       for metric in review.X.SECOND if all(metric in row for row in rows)},
                })
    return {
        "models": output, "newspaper_requests": {"regions": crop_count, "fallback": 1},
        "mineru_sweep": mineru_sweep,
        "manifest_sha256": sha256(R.MANIFEST.read_bytes()).hexdigest(),
        "base_sha256": sha256(base_manifest.read_bytes()).hexdigest(),
        "newspapers": {key: group_scores(rows, app_sets) for key, rows in newspaper_rows.items()},
        "newspaper_pairs": {key: compare(newspaper_rows[DEEPSEEK], {page: row["nes"] for page, row in rows.items()})
                            for key, rows in newspaper_rows.items() if key != DEEPSEEK},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifacts", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.write_text(json.dumps(report(args.artifacts), indent=2) + "\n")


if __name__ == "__main__":
    main()
