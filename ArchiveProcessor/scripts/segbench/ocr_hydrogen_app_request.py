#!/usr/bin/env python3
"""W46.p22-hydrogen-shipped-routes, half 2: the owner's 96 read with the app's own OCR request on Gemini 4 Hydrogen.

The shipped OpenRouter configuration (`google/gemini-4-hydrogen`, pinned to standard Google AI Studio) sends the app's
classify, rotate and transcribe prompt (`OCRPrompt.build`) with the page as a 2,048 px quality-0.85 JPEG
(`ImageEncoding.loadImageAsJPEG`), Low reasoning, and reads the reply with `OCRPrompt.parseResponse`. The owner asked
for this check on the Google subscription (2026-12-10), so the request goes through `agy` (Gemini 4 Hydrogen (Low),
$0 of real money), not OpenRouter. Two subscription arms on the same frozen 96:

  app    the app's prompt, upload JPEG and parser (ocr_app_request.swift, compiled from the shipped sources)
  panel  the cloud panel's transcription prompt on its frozen 2,400 px JPEG, parsed as the panel parses it

`app - panel` compares two request shapes on one subscription. The cached AI Studio Hydrogen reading
(W46.gemini4-hydrogen-96) supplies a second comparison on the panel request. Gemini 3.8 Flash's cached cloud-panel reading is the incumbent, read with the
panel request; the subscription does not serve 3.8 Flash, so no 3.8 Flash reading with the app's request exists here.

    python3 ocr_hydrogen_app_request.py prepare
    heavy-run.py run -- python3 ocr_hydrogen_app_request.py collect <app|panel> [--limit N] [--workers K]
    uv run --offline --with rapidfuzz --with 'sacrebleu==2.5.1' --with regex --with numpy \\
        python ocr_hydrogen_app_request.py report

Images and replies stay in the bench cache; segbench-results gets scores and counts only.
"""
from __future__ import annotations

import argparse
import csv
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import threading
import time

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "corpus")]
import ocr_hydrogen96 as H96          # noqa: E402
import ocr_hydrogen_public as HP      # noqa: E402

CACHE = H96.REHEARSAL / "W46.p22-hydrogen-shipped-routes" / "ocr96"
BUILD = H96.REHEARSAL / "W46.p22-hydrogen-shipped-routes" / "build"
APP = HERE.parents[1] / "macOS/Sources/ArchiveProcessor"
TOOL = CACHE / "ocr-app-request"
MODEL = HP.MODEL
OUT = H96.RESULTS / "hydrogen-app-request-96"
TIE = 0.49   # ocr-rerun-noise.md's rule, as gemini4-hydrogen-96 applies it
LABEL = "gemini4-hydrogen-app"   # ArchiveOCRBench route id
# The chart price is an estimate: the subscription bills nothing, and agy's own preamble inflates its token counts. It is
# W46.gemini4-hydrogen-96's billed AI Studio rate for the same model at Low on the same pages (gemini4-hydrogen-96.md).
EST_PER_PAGE = 0.01139


def jobs():
    import ocr_panel as P
    _, js = H96.panel_manifest()
    return [j for j in js if j["id"].split("-")[0] not in P.AGREEMENT]


def build_tool():
    product = BUILD / "swift" / "debug"
    if not (product / "libProcessorCore.a").exists() and not any(product.glob("libProcessorCore*")):
        import metadata_gateway_replay as R
        R.ROOT = BUILD
        R.build()
    CACHE.mkdir(mode=0o700, parents=True, exist_ok=True)
    subprocess.run(["swiftc", "-module-cache-path", BUILD / "swift" / "clang-cache", "-I", product, "-L", product,
                    "-lProcessorCore", APP / "OCR/OCRPrompt.swift", APP / "OCR/ImageEncoding.swift",
                    HERE / "ocr_app_request.swift", "-o", TOOL], check=True)


def app_prompt():
    return subprocess.run([TOOL, "prompt"], check=True, capture_output=True, text=True).stdout


def prepare():
    build_tool()
    (CACHE / "images").mkdir(exist_ok=True)
    for j in jobs():
        out = CACHE / "images" / (j["id"] + ".jpg")
        if out.exists():
            continue
        with tempfile.NamedTemporaryFile(suffix=".jpg") as src:
            src.write(H96.image(j))   # the frozen 2,400 px JPEG, checked against the manifest's hash
            src.flush()
            subprocess.run([TOOL, "encode", src.name, out], check=True)
    sizes = []
    from PIL import Image
    for j in jobs():
        with Image.open(CACHE / "images" / (j["id"] + ".jpg")) as im:
            sizes.append(max(im.size))
    (CACHE / "prompt.txt").write_text(app_prompt())
    print(f"{len(sizes)} upload JPEGs, long edge {min(sizes)}-{max(sizes)} px; prompt SHA-256 "
          f"{hashlib.sha256(app_prompt().encode()).hexdigest()[:16]}", flush=True)


def request(arm, j):
    if arm == "app":
        return (CACHE / "images" / (j["id"] + ".jpg")).read_bytes(), (CACHE / "prompt.txt").read_text()
    m, _ = H96.panel_manifest()
    return H96.image(j), m["prompt"]


def collect(arm, limit, workers):
    folder = CACHE / arm
    folder.mkdir(parents=True, exist_ok=True)
    todo = [j for j in jobs() if not (folder / (j["id"] + ".json")).exists()][:limit]
    stop = threading.Event()
    failures = []

    def one(j):
        if stop.is_set():
            return
        image, prompt = request(arm, j)
        t = time.monotonic()
        try:
            raw, usage = HP.ask_agy(image, prompt)
        except Exception as e:  # noqa: BLE001 - one attempt per page, the reason is kept
            if str(e) == "limit":
                stop.set()
            failures.append((j["id"], str(e)[:160]))
            return
        rec = {"id": j["id"], "raw": raw, "usage": usage, "model": MODEL, "route": "agy", "arm": arm,
               "image_sha256": hashlib.sha256(image).hexdigest(), "prompt_sha256": hashlib.sha256(prompt.encode()).hexdigest(),
               "wall_s": time.monotonic() - t, "at": time.strftime("%Y-%m-%dT%H:%M:%S%z")}
        (folder / (j["id"] + ".json")).write_text(json.dumps(rec, ensure_ascii=False))

    with ThreadPoolExecutor(max_workers=workers) as pool:
        list(pool.map(one, todo))
    done = sum((folder / (j["id"] + ".json")).exists() for j in jobs())
    print(f"{arm}: {done}/{len(jobs())} saved; {len(failures)} failed this run"
          + ("; usage limit reached" if stop.is_set() else ""), flush=True)
    for f in failures[:10]:
        print("  failed", f, flush=True)


def app_texts(recs):
    lines = "".join(json.dumps({"id": i, "raw": r["raw"] or ""}) + "\n" for i, r in recs.items())
    out = subprocess.run([TOOL, "parse"], input=lines, check=True, capture_output=True, text=True).stdout
    return {x["id"]: x for x in map(json.loads, out.splitlines())}


def report():
    import ocr_pages_export as E
    import ocr_panel as P
    import ocr_panel_score as S
    import ocr_truth as T
    kinds = {r["page"]: r["kind"] for r in P.rows()}
    js = jobs()
    pages = [j["id"].split("-")[0] for j in js]
    truth = {p: (P.TRUTH / "truth" / (p + ".txt")).read_text() for p in pages}
    hands = set(json.loads((H96.RESULTS / "ocr-hands-rescore.json").read_text())["pages"])
    prompt = app_prompt()
    recs = {}
    for arm in ("app", "panel"):
        recs[arm] = {j["id"]: json.loads((CACHE / arm / (j["id"] + ".json")).read_text()) for j in js}
        for j in js:
            image, sent = request(arm, j)
            r = recs[arm][j["id"]]
            if r["image_sha256"] != hashlib.sha256(image).hexdigest() or \
                    r["prompt_sha256"] != hashlib.sha256(sent.encode()).hexdigest():
                raise SystemExit(f"{arm} {j['id']}: the saved reply answered a different request")
    if (CACHE / "prompt.txt").read_text() != prompt:
        raise SystemExit("The app's OCR prompt changed since collection")
    parsed_app = app_texts(recs["app"])
    readings = {
        "app": {j["id"]: (parsed_app[j["id"]]["text"] if parsed_app[j["id"]]["classification"] else None) for j in js},
        "panel": {j["id"]: ((T.parse_draft(recs["panel"][j["id"]]["raw"]) or {}).get("text")
                            if recs["panel"][j["id"]]["raw"] else None) for j in js},
    }
    for route in ("gemini4-hydrogen", "gemini3.8-flash"):
        readings[route] = {}
        for j in js:
            got, _ = E.reading(route, j["id"]) if route != "gemini4-hydrogen" else (
                H96.parsed(E.load(H96.CACHE / "low" / (j["id"] + ".json"))), None)
            readings[route][j["id"]] = got["text"] if got else None
    names = {"app": "Hydrogen, app request (subscription)", "panel": "Hydrogen, panel request (subscription)",
             "gemini4-hydrogen": "Hydrogen, panel request (AI Studio API)",
             "gemini3.8-flash": "Gemini 3.8 Flash, panel request (OpenRouter)"}
    scored = {r: {j["id"]: S.score(truth[j["id"].split("-")[0]], readings[r][j["id"]] or "") for j in js}
              for r in readings}
    nes = {r: {i: v["nes"] for i, v in scored[r].items()} for r in readings}
    ok = {r: {i: readings[r][i] is not None for i in nes[r]} for r in readings}
    mean = lambda xs: sum(xs) / len(xs) if xs else float("nan")

    def verdict(d):
        if d["lo"] <= 0 <= d["hi"] or abs(100 * d["delta"]) < TIE:
            return "tie"
        return "ahead" if d["delta"] > 0 else "behind"

    def pair(a, b, ids=None, answered=True):
        ids = [j["id"] for j in js] if ids is None else ids
        both = [i for i in ids if not answered or (ok[a][i] and ok[b][i])]
        d = S.paired([nes[a][i] for i in both], [nes[b][i] for i in both])
        return {**d, "verdict": verdict(d)}

    def summary(r, ids):
        ans = [i for i in ids if ok[r][i]]
        return {"pages": len(ids), "answered": len(ans), "nes_answered": mean([nes[r][i] for i in ans]),
                "nes_all": mean([nes[r][i] for i in ids])}

    ids = [j["id"] for j in js]
    hand_ids = [i for i in ids if i.split("-")[0] in hands]
    classes = {}
    for x in parsed_app.values():
        classes[x["classification"] or "none"] = classes.get(x["classification"] or "none", 0) + 1
    use = lambda arm, k: sum((r["usage"] or {}).get(k, 0) for r in recs[arm].values())
    out = {
        "pages": len(ids), "model": MODEL, "route": "agy subscription", "names": names,
        "app_prompt_sha256": hashlib.sha256(prompt.encode()).hexdigest(),
        "app_classifications": classes,
        "app_rotations": dict(sorted({str(x["rotation"]): sum(y["rotation"] == x["rotation"] for y in parsed_app.values())
                                      for x in parsed_app.values()}.items())),
        "all96": {r: summary(r, ids) for r in readings},
        "hands16": {r: summary(r, hand_ids) for r in readings},
        "by_kind": {k: {r: summary(r, [i for i in ids if kinds[i.split("-")[0]] == k]) for r in readings}
                    for k in sorted({kinds[p] for p in pages})},
        "paired": {
            "app_minus_38flash": pair("app", "gemini3.8-flash"),
            "app_minus_38flash_all": pair("app", "gemini3.8-flash", answered=False),
            "app_minus_panel_subscription": pair("app", "panel"),
            "panel_subscription_minus_api": pair("panel", "gemini4-hydrogen"),
            "app_minus_api_panel": pair("app", "gemini4-hydrogen"),
            "hands_app_minus_38flash": pair("app", "gemini3.8-flash", hand_ids, answered=False),
        },
        "tokens": {arm: {k: use(arm, k) for k in ("input_tokens", "output_tokens", "thinking_tokens")}
                   for arm in ("app", "panel")},
        "median_seconds": {arm: statistics.median(r["wall_s"] for r in recs[arm].values()) for arm in ("app", "panel")},
    }
    detail = [{**scored["app"][i], "ok": ok["app"][i], "kind": kinds[i.split("-")[0]], "cost": 0} for i in ids]
    out["app_aggregate"] = S.aggregate(detail)
    with (OUT.parent / (OUT.name + "-groups.csv")).open("w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["route", "attribute", "value", "n", "ok", "nes", "chrf", "miss", "add", "words", "cost"])
        for k in sorted({d["kind"] for d in detail}):
            g = S.aggregate([d for d in detail if d["kind"] == k])
            w.writerow([LABEL, "kind", k, g["n"], g["ok"], g["nes"], g["chrf"], g["miss"], g["add"], g["words"], 0])
    OUT.with_suffix(".json").write_text(json.dumps(out, indent=1, sort_keys=True) + "\n")
    OUT.with_suffix(".md").write_text(markdown(out))
    print(json.dumps({k: out[k] for k in ("all96", "paired", "app_classifications")}, indent=1))


def markdown(o):
    pct = lambda x: f"{100 * x:.2f}"
    iv = lambda d: (f"{100 * d['delta']:+.2f} NES points on {d['n']} pages (95% bootstrap {100 * d['lo']:+.2f} to "
                    f"{100 * d['hi']:+.2f}; permutation p {d['p']:.3f}): **{d['verdict']}**")
    p, g, a = o["paired"], o["all96"], o["app_aggregate"]
    order = ("app", "panel", "gemini4-hydrogen", "gemini3.8-flash")
    short = {"app": "Hydrogen app request, subscription", "panel": "Hydrogen panel request, subscription",
             "gemini4-hydrogen": "Hydrogen panel request, AI Studio", "gemini3.8-flash": "3.8 Flash panel request"}
    typed = o["by_kind"]["typewritten"]
    L = ["# Gemini 4 Hydrogen with the app's OCR request on the owner's 96 (W46.p22-hydrogen-shipped-routes)", "",
         "The shipped OpenRouter configuration sends `google/gemini-4-hydrogen` the app's classify, rotate and "
         "transcribe prompt (`OCRPrompt.build`) with a 2,048 px quality-0.85 JPEG (`ImageEncoding.loadImageAsJPEG`) at "
         "Low reasoning, and keeps the text `OCRPrompt.parseResponse` returns. On the owner's instruction (2026-12-10) "
         "the check ran on the Google subscription: `agy`, Gemini 4 Hydrogen (Low), $0 of real money, with the prompt, "
         "upload JPEG and parser compiled from the shipped sources (`scripts/segbench/ocr_app_request.swift`, "
         "`ocr_hydrogen_app_request.py`). The app encoder received the frozen panel JPEGs. A second subscription arm used "
         "the panel's transcription prompt on the original 2,400 px panel JPEGs.", "",
         "## Verdict", "",
         f"The app's request ties Gemini 3.8 Flash's cloud-panel reading on the pages both answered "
         f"({iv(p['app_minus_38flash'])}). "
         f"On this panel it scored lower than the panel request on the same model and subscription route "
         f"({iv(p['app_minus_panel_subscription'])}), mostly on typewritten pages "
         f"({pct(typed['app']['nes_answered'])} against {pct(typed['panel']['nes_answered'])}). The subscription and "
         f"AI Studio readings of the panel request tie ({iv(p['panel_subscription_minus_api'])}). "
         "The live matched OpenRouter comparison remains unmeasured.", "",
         "| | " + " | ".join(o["names"][r] for r in order) + " |", "|---|---:|---:|---:|---:|",
         "| pages answered | " + " | ".join(f"{g[r]['answered']}/{g[r]['pages']}" for r in order) + " |",
         "| NES on the pages answered | " + " | ".join(pct(g[r]["nes_answered"]) for r in order) + " |",
         "| NES, all 96 (failure = 0) | " + " | ".join(pct(g[r]["nes_all"]) for r in order) + " |",
         "| hand pages, NES (16, failure = 0) | " + " | ".join(pct(o["hands16"][r]["nes_all"]) for r in order) + " |", "",
         f"- App request less 3.8 Flash, failures counted as 0: {iv(p['app_minus_38flash_all'])}.",
         f"- App request less 3.8 Flash on the 16 hand pages: {iv(p['hands_app_minus_38flash'])}.",
         f"- App request less the AI Studio panel reading: {iv(p['app_minus_api_panel'])}.", "",
         "| kind | pages | " + " | ".join(short[r] for r in order) + " |", "|---|---:|---:|---:|---:|---:|"]
    for k, v in o["by_kind"].items():
        L.append(f"| {k} | {v['app']['pages']} | " + " | ".join(f"{pct(v[r]['nes_answered'])} ({v[r]['answered']})"
                                                               for r in order) + " |")
    t = o["tokens"]["app"]
    classes = ", ".join(f"{k} {v}" for k, v in o["app_classifications"].items())
    L += ["", f"The app's header parsed on every page ({classes}; rotation 0 on all, the frozen JPEGs being upright). "
          f"agy reported {t['thinking_tokens']:,} thinking tokens on the 96 and a median of "
          f"{o['median_seconds']['app']:.1f} seconds a page; its token counts include the CLI's own preamble.", "",
          "## Original pages (96, excluding the agreement-only letters)", "",
          "| route | completed / attempted / 96 | NES % | chrF2 % | words missed % | words added % | kind right % | cost / page |",
          "|---|---:|---:|---:|---:|---:|---:|---:|",
          f"| {LABEL} · Antigravity subscription, app OCR request | {a['ok']}/96/96 | {100 * a['nes']:.2f} | "
          f"{100 * a['chrf']:.2f} | {100 * a['miss']:.2f} | {100 * a['add']:.2f} | — | "
          f"${EST_PER_PAGE:.5f} (estimate: the AI Studio Hydrogen rate; $0 billed) |", "",
          "## Measurement card", "",
          "- **Truth.** The adjudicated 96 (`ocr_panel.TRUTH`, with its corrections and the owner's handwriting sheet). "
          "Its drafter is Gemini 3.8 Flash reading the panel's transcription prompt, so its layout conventions (tables as "
          "`|` rows, `*` bullets, no markdown) are the panel request's; the app's request asks for formatting as it "
          "appears and is scored against them. Hydrogen is a drafter's relative.",
          "- **Selection.** The frozen 96; no page chosen by a route or by ABBYY text.",
          "- **Comparison.** One model and route for the two subscription arms; the app arm differs in prompt, upload "
          "size (2,048 against 2,400 px) and JPEG quality (0.85 against 0.90), and the agy wrapper asks the model to "
          "read the image file first. The 3.8 Flash and AI Studio Hydrogen rows are cached panel-request readings. No "
          "3.8 Flash reading with the app's request exists: the subscription does not serve 3.8 Flash, and the owner "
          "ruled out paid API without asking first. The OpenRouter pin, its 8,192-token cap, temperature and refusal "
          "mapping remain untested. Each page was read independently.",
          f"- **Noise.** n = 96, paired page bootstrap (10,000); W46.ocr-rerun-noise's floor, so a gap under {TIE} "
          "points or an interval across 0 is a tie.",
          "- **Scope.** The owner's 96 only: Hydrogen itself is already on both sets (W46.ocr-hydrogen-complete), and "
          "the item asks for the shipped request on the 96. Whether the gap to the panel request comes from the prompt, "
          "the upload size or the truth's conventions is not settled here.", ""]
    return "\n".join(L)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", choices=["prepare", "collect", "report"])
    ap.add_argument("arm", nargs="?", choices=["app", "panel"])
    ap.add_argument("--limit", type=int)
    ap.add_argument("--workers", type=int, default=3)
    a = ap.parse_args()
    if a.command == "collect":
        if not a.arm:
            ap.error("collect needs an arm")
        collect(a.arm, a.limit, a.workers)
    else:
        {"prepare": prepare, "report": report}[a.command]()


if __name__ == "__main__":
    main()
