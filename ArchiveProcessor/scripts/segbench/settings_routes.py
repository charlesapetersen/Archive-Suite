#!/usr/bin/env python3
"""Build the settings layer's rule table, ArchiveProcessor/segbench-results/settings-routes.json (W46.settings-routes-table).

The schema is execution-plans/processing-review/13-stage-rules/00-index.md §"The table schema". Where the rows come from:

- Reading (stage 04), single routes: computed here from the bench's own files (panel-data.json, ocr-hands-rescore.json,
  ocr-scorers.json, ocr-ppocrv6-hands.json, reader-keeps-lines.json, and the Mac speed and memory tables of ocr-mac-local*.md). No figure is
  computed from other figures; values are rounded to two places from the raw value the `source` holds.
  Advanced route comparisons use the owner96 overall entries in ocr-pair-matrix.json where available.
- Every other row, the reading stage's cascade rows, and the stage objects the notes give: the JSON blocks of each
  stage note's section 4 (13-stage-rules/NN-*.md), each figure carrying its `source`. Stage headers a note gives only in
  prose (01's geometry, 04, 07, 08, 10, 12) are written below from that note's section 3, each rule with its source.
- Normalised on the way: `needs` to one shape (below), the gateway key to one name, figures whose only source was the
  2026-11-04 prototype's hand-entered tables (settings-design/figures.json, build_figures.py) marked as unmeasured
  estimates with `source: null`, since that prototype now reads this table.

`needs` (every row). Access is any one of: a key in `key`, every plan in `plan` (signed-in tools), or `cluster` (a
Slurm cluster, `gpus` a job); a row with none of the three runs on the Mac alone. `mac` true means the route runs on
this Mac, so its memory must fit (`memory.peak_gb` plus the solver's headroom, `mac_gb` the note's stated floor if any);
`built_in` nothing to download.

Usage:
  settings_routes.py            write the table
  settings_routes.py --check    the drift test: regenerate and compare with the committed table, then check every
                                figure against the file its source names (exit 1 on any failure)
"""
import copy, datetime, glob, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
R = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
NOTES = "execution-plans/processing-review/13-stage-rules"
OUT = "ArchiveProcessor/segbench-results/settings-routes.json"
ITEM = "W46.settings-routes-table"
SEARCH = ["", "ArchiveProcessor/segbench-results", "ArchiveProcessor", "execution-plans/processing-review", NOTES,
          "ArchiveOCRBench"]
PROTOTYPE_FILES = ("settings-design/figures.json", "settings-design/build_figures.py")


def resolve(f):
    for d in SEARCH:
        p = os.path.join(R, d, f)
        if os.path.isfile(p):
            return p
    return None


def load(rel):
    return json.load(open(os.path.join(R, rel)))


# ---------------------------------------------------------------- the notes' section 4 blocks
_dec = json.JSONDecoder()


def note_objects(name):
    """Every JSON value in the code blocks of a note's section 4, in order."""
    t = open(os.path.join(R, NOTES, name)).read()
    m = re.search(r"^## 4\..*?(?=^## 5\.|\Z)", t, re.S | re.M)
    out = []
    for b in re.findall(r"^```[a-z]*\n(.*?)^```", m.group(0), re.S | re.M):
        i = 0
        while i < len(b):
            while i < len(b) and b[i] in " \n\t,":
                i += 1
            if i >= len(b):
                break
            o, i = _dec.raw_decode(b, i)
            out.append(o)
    return out


def note_rows(name):
    """(stage objects, route rows, other dicts) of a note."""
    stages, rows, other = [], [], []
    for o in note_objects(name):
        for x in (o if isinstance(o, list) else [o]):
            if "unit" in x or "choice" in x:
                stages.append(x)
            elif "family" in x:
                rows.append(x)
            else:
                other.append(x)
    return stages, rows, other


# ---------------------------------------------------------------- reading stage, from the bench's files
PD = "ArchiveOCRBench/data/panel-data.json"
HR = "ArchiveProcessor/segbench-results/ocr-hands-rescore.json"
SC = "ArchiveProcessor/segbench-results/ocr-scorers.json"
PH = "ArchiveProcessor/segbench-results/ocr-ppocrv6-hands.json"
KL = "ArchiveProcessor/segbench-results/reader-keeps-lines.json"
ML = "ArchiveProcessor/segbench-results/ocr-mac-local-hw.md"
M8 = "ArchiveProcessor/segbench-results/ocr-mac-local.md"
R1F = "ArchiveProcessor/segbench-results/r1-foundation.md"
OT = "ArchiveProcessor/segbench-results/ocr-time-like-for-like.json"   # W46.ocr-time-like-for-like
R6S = "ArchiveProcessor/segbench-results/r6-spot.md"   # W47.wh-readers-lost-vendors-read
PAIRS = "ArchiveProcessor/segbench-results/ocr-pair-matrix.json"
GPT_IMAGE_SWEEP = "ArchiveProcessor/segbench-results/model-sweep-owner-chatgpt.json"
GPT_OCR_COMPARE = "ArchiveProcessor/segbench-results/gpt-ocr-astra-terra.json"
HAR = "ArchiveProcessor/segbench-results/hydrogen-app-request-96.json"   # W46.p22-hydrogen-shipped-routes
HEAR = "ArchiveProcessor/segbench-results/helium-app-request-96.json"    # W52.bench-helium-policy-and-parity


def src(f, route, attr, val):
    return {"file": f, "route": route, "attribute": attr, "value": str(val)}


def r2(x):
    return round(x, 2)


def gpt_image_sweep_rows(stage, report):
    """The subscription replays are measured comparisons for the full bench table."""
    rows = []
    for model, name in (("gpt-6.2-astra", "GPT-6.2 Astra"), ("gpt-6.1-terra", "GPT-6.1 Terra")):
        if stage == "dating":
            rate = report["dating"]["route"][model]["not_in_text"]
            value = f"{rate['pct']}% ({rate['k']}/{rate['n']})"
            figures = {"not_in_text": {"value": rate["pct"], "n": rate["n"], "truth": "owner-tags",
                       "source": src(GPT_IMAGE_SWEEP, model, "dating.route.not_in_text", value)}}
            title = f"Gemini 3.7 Flash trace with {name} dating images"
            caveat = "Only the dating image step was replayed. The text judgment remains Gemini 3.7 Flash."
        else:
            row = report["rotation"]["routes"][model]
            pages, turns = row["pages"], row["turns"]["exact"]
            value = f"{pages['wrong']} of {pages['n']} pages wrong at any turn, {turns['k']}/{turns['n']} turns exact"
            figures = {"owner-heldout": {"value": value, "n": pages["n"], "truth": "owner-checked stored turns",
                       "source": src(GPT_IMAGE_SWEEP, model, "rotation.routes.pages and turns", value)}}
            title = f"Vision and PP-LCNet agree, else {name}"
            caveat = "The GPT fallback was scored on the 45 held-out escalations."
        rows.append({"id": f"{stage}.{model}-chatgpt", "name": title + " (ChatGPT plan, low effort)",
                     "family": "plan", "status": "measured", "needs": {"plan": ["chatgpt"]},
                     "figures": figures, "caveats": [caveat, "The benchmark used Codex. API-key usage is unmeasured."],
                     **({"step": [2]} if stage == "dating" else {})})
    return rows


def mac_speed_memory(f, key):
    """Median seconds a page, MLX peak (max column) and the guard's largest physical footprint, from a Mac
    speed-and-memory section of ocr-mac-local*.md; `key` names the section, or None for the file's only one."""
    t = open(os.path.join(R, f)).read()
    secs = re.split(r"^## ", t, flags=re.M)
    sec = next(s for s in secs if s.startswith("Speed and memory") and (key is None or s.split("\n", 1)[0].strip().endswith(key)))
    med = re.search(r"^\| seconds a page \(prompt \+ generation\) \| ([\d.]+) \|", sec, re.M).group(1)
    peak = re.search(r"^\| MLX peak memory, GB \| [\d.]+ \| [\d.]+ \| ([\d.]+) \|", sec, re.M).group(1)
    guard = sec if key else t  # ocr-mac-local.md keeps its guard rows under a later heading
    foot = max(int(m.group(1)) for m in re.finditer(r"^- \S+ · \d+ · \d+ · \d+ · (\d+) ·", guard, re.M))
    where = "M3 Pro 18 GB, median, one page at a time"
    time = {"per_unit_s": float(med), "measured": True, "measured_on": where,
            "source": src(f, key or "", "seconds a page (prompt + generation), median", med)}
    mem = {"peak_gb": float(peak), "whole_process_gb": round(foot / 1000, 2), "measured_on": "M3 Pro 18 GB",
           "source": src(f, key or "", "MLX peak memory, GB, max", peak),
           "whole_process_source": src(f, key or "", "guard peak physical footprint MB, largest row", foot)}
    return time, mem


def lfl_time(key):
    """A Mac arm's seconds a page from the like-for-like run (ocr_time.py): the same 16 owner pages for every Mac
    reader, one session, load apart; kraken rows are blla plus the line reader."""
    r = load(OT)["mac"][key]
    how = "median, blla + line reader, of" if key.startswith(("kraken", "ppocrv6")) else "median of"
    return {"per_unit_s": r["per_unit_s"], "measured": True, "load_s": r["load_s"],
            "measured_on": f"M3 Pro 18 GB, like for like: {how} the same 16 owner pages as every Mac reader, load apart",
            "source": src(OT, key, f"mac.{key}.per_unit_s", r["per_unit_s"])}


def cloud_time(rid, fallback):
    """A cloud route's wall seconds a call from the scoring run's own log (ocr_time.py cloud), else `fallback`."""
    r = load(OT)["cloud"].get(rid)
    if not r:
        return fallback
    return {"per_unit_s": r["median_s"], "median_96_s": r["median96_s"], "measured": True,
            "measured_on": f"median wall a call on the 16 pages the Mac readers were timed on, from the scoring run's log, {r['in_flight_median']:g} calls in flight",
            "source": src(OT, rid, f"cloud.{rid}.median_s", r["median_s"])}


def reading_rows():
    d = load(PD)
    head = {r["id"]: r for r in d["headline"]["rows"]}
    charts = {c["key"]: c["scores"] for c in d["charts"]}
    routes = {r["id"]: r for r in d["routes"]}
    fsrows = {r["label"]: r for r in d["farmshare"]["truth"]}
    hands = {r["route"]: r for r in load(HR)["routes"]}
    pub = {}
    for r in load(SC)["summary"]:
        if r["set"] == "public895":
            pub.setdefault((r["route"], r["family"]), {})[r["stratum"]] = r
    ph = load(PH)
    l13 = {r["route"]: r for r in ph["public"]}
    ownhand = ph["owner_hand"]
    keeps = {r["reading"]: r for r in load(KL)["rows"] if r["pages"]}
    pairs = {frozenset((e["a"], e["b"])): e for e in load(PAIRS)["pairs"]
             if e["set"] == "owner96" and e["group"] == "all"}

    def paired_accuracy(rid, comparator, name):
        pair = pairs[frozenset((rid, comparator))]
        direction = 1 if pair["a"] == comparator else -1

        def result(basis):
            delta = direction * basis["delta"]
            gap = f"{abs(delta):.2f} points {'higher' if delta > 0 else 'lower'}" if delta else "0.00 points apart"
            return f"tied ({gap}, within {pair['floor']:g} points)" if basis["tie"] else f"scored {gap}"

        answered, strict = pair["answered"], pair["strict"]
        return (f"{name} {result(answered)} on the {answered['n']} benchmark pages both readers answered. "
                f"It {result(strict)} on {strict['n']} pages with failures scored as zero.")

    def figs(hid=None, cid=None, hk=None, pk=None, lk=None, ohk=None):
        F = {}
        if hid and hid in head:
            h = head[hid]
            fail = {k: h[k] for k in ("transport", "model", "cap", "refusal", "empty") if h[k]}
            v = h["vs_baseline"]
            F["overall"] = {"value": h["nes_answered"], "n": f"{h['answered']}/{h['pages']} answered, p081 apart", "strict": h["strict"],
                            "failures": fail, "vs_qwen3.6-27b": (f"{v['delta']} ({v['lo']} to {v['hi']}, n {v['n']})" if v else "baseline"),
                            "truth": "owner-96", "source": src(PD, hid, "headline.rows.nes_answered", h["nes_answered"])}
        if cid and cid in charts["overall"]:
            for k in ("typewritten", "printed", "handwritten"):
                v = charts[k].get(cid)
                if v:  # the bench has strict figures only per kind (no answered NES per kind)
                    F[k] = {"value": r2(v[0]), "answered": v[1], "n": v[2], "basis": "strict, failure as 0", "truth": "owner-96",
                            "source": src(PD, cid, f"charts.{k}.scores[0]", v[0])}
        if hk and hk in hands:
            h = hands[hk]
            F["hands16"] = {"value": r2(h["after"]), "n": 16, "failed": h["failed"], "unresolved_range": f"{r2(h['lo'])} to {r2(h['hi'])}",
                            "truth": "owner-96 after the 2026-10-31 hand sheet (drafter-biased, OCR-1)", "source": src(HR, hk, "routes.after", h["after"])}
        if ohk and ohk in ownhand:
            F["hands16"] = {"value": r2(ownhand[ohk]), "n": 16, "truth": "owner-96 after the hand sheet", "source": src(PH, ohk, "owner_hand", ownhand[ohk])}
        k = keeps.get(F["hands16"]["source"]["route"]) if "hands16" in F else None
        if k:  # W46.reader-keeps-lines: measured line retention across each reader's sample
            F["reflows"] = {"value": k["reflows"], "median_line_share": k["median_ratio"], "pages": k["pages"], "pages_under": k["pages_under"],
                            "basis": "median page's reading lines over kraken blla's detected lines, owner hand pages; reflows under 0.7",
                            "source": src(KL, k["reading"], "rows.reflows", k["reflows"])}
        if lk and lk in l13:
            x = l13[lk]
            F["public_L1-L3"] = {"value": r2(x["nes"]), "n": x["n"], "strata": {k: r2(v) for k, v in x["strata"].items()}, "empty": x["empty"],
                                 "truth": "public (independent)", "source": src(PH, lk, "public.nes", x["nes"])}
        if pk and pk in pub:
            P = pub[pk]
            F["public"] = {"basis": "[NES strict, NES answered, answered/n]", "truth": "public (independent of the routes)",
                           **{st: [r2(x["nes"] * 100), (r2(x["nes_answered"] * 100) if x["nes_answered"] is not None else None), f"{x['ok']}/{x['n']}"] for st, x in sorted(P.items())},
                           "source": src(SC, f"{pk[0]} ({pk[1]})", "summary[set=public895, stratum].nes", {st: round(x["nes"], 4) for st, x in sorted(P.items())})}
        return F

    def cost(cid, money=True):
        r = routes.get(cid)
        if not r:
            return None
        c = {"usd_1000_list": r["std"], "usd_1000_batch": r["batch"], "price_read": "2026-10 (panel run)", "source": src(PD, cid, "routes.std", r["std"])}
        if not money:
            c = {"usd_1000_list": 0.0, "openrouter_equivalent_usd_1000": r["std"] or None,  # 0 in the panel: no OpenRouter route
                 "source": src(PD, cid, "routes.std (OpenRouter rate for the run's tokens)", r["std"])}
            hw = r.get("hw") or {}
            if hw.get("gpu_hours_per_100k"):
                c["gpu_hours_per_100k"] = r2(hw["gpu_hours_per_100k"])
        return c

    def cluster_time(label):
        f = fsrows[label]
        return {"pages_per_hour_per_gpu_set": f["per_hour"], "gpus": f.get("gpus"), "measured": True, "measured_on": "the 96's cluster run, queue wait excluded",
                "source": src(PD, label, "farmshare.truth.per_hour", f["per_hour"])}

    rows = []

    def add(id, name, family, app_route, status, needs, F, cost_, time_, mem, caveats, kind_rules=(), fallback=None, conditions=()):
        app_route = app_route or APP_ROUTES.get(id)
        if app_route:
            status = "shipped"
        rows.append({"id": id, "name": name, "family": family, "app_route": app_route, "status": status, "needs": needs, "figures": F,
                     "cost": cost_, "time": time_, "memory": mem, "caveats": list(caveats), "kind_rules": list(kind_rules), "fallback": fallback, "conditions": list(conditions)})

    # ---- Mac (R1, R2)
    add("apple-vision", "Apple Vision (built in, macOS 27.2)", "mac", None, "shipped", {"mac": True, "built_in": True},
        figs("apple-vision", "apple-vision", "apple-vision", ("apple-vision", "Mac")),
        cost("apple-vision"),
        lfl_time("apple-vision"),
        {"peak_gb": None, "measured_on": "runs in the OS", "source": None},
        ["every figure is the macOS 27.2 reading (vision-27-reread.md)", "the 96 were drawn through a 20-word Vision filter (P8-3, ocr-truth.md); on 200 owner pages drawn without it, one per document, Vision reads under 20 words on 1 of the 181 pages of text (0.6%, 95% 0.1-3.1%) and nothing on none of the 200 with text (ocr-vision-unfiltered.md)",
         "public: Latin-script pages of the 440 only (L5-L8), 305 of 320 answered; empty on 15 of 80 L7 pages (P8-2)", "on 27.2 a few handwritten pages vary run to run, up to 3.7 NES a page (vision-27-reread.md Noise)"],
        ["non-Latin scripts: not measured (the bench ran Vision on the 320 Latin-script pages of the 440 only); figure absent, not zero"], None)
    for rid, nm, f, cav, kr in [
        ("xiaomi-ocr-0-bf16", "Xiaomi-OCR-0 bf16 (Mac)", ML,
         ["public figures are the Sherlock build's (row xiaomi-ocr-0-sherlock); Mac 88.66 against Sherlock 88.67 on the 96 (R-13)", "Markdown output; +2.14 on the 96 if stripped (ocr-scorers.md markup diagnostic)"], []),
        ("paddleocr-vl1.6-bf16", "PaddleOCR-VL 1.6 bf16 (Mac)", ML,
         ["3 of 99 pages hit the 8,192-token cap (ocr-mac-local-hw.md)", "public figures are the Sherlock build's; fails every newspaper (open-sweep-20261019.md)"],
         ["newspapers, ledgers: not without a layout stage (open-sweep: L9 0.0, L4 28.2 for 1.5)"]),
        ("lightonocr-3-4b-mlx8", "LightOnOCR-3 4B 8-bit (Mac)", ML,
         ["0 of 99 failed on the Mac", "public figures are the FarmShare build's (lightonocr3-4b-farmshare): 89.38 there against 89.15 on the Mac, answered, p081 apart", "Markdown output: +2.86 on the 96 if stripped (ocr-scorers.md markup diagnostic)"], []),
        ("qwen3.5-9b-mlx4", "Qwen3.5 9B 4-bit (Mac)", ML, ["96 only: no public reading of this build (P5-1)", "1 of 99 failed (format)"], []),
        ("qwen3-vl-8b-mlx4", "Qwen3-VL 8B 4-bit (Mac)", M8,
         ["3 of 99 looped to the cap at 7.3 minutes each; needs the loop stop (ocr-mac-local.md)", "memory pressure 'warn' on 18 GB with the owner's apps open", "deterministic: two readings 15 days apart byte-identical (ocr-rerun-noise.md)"], []),
    ]:
        _, m = mac_speed_memory(f, rid if f == ML else None)
        t = lfl_time(rid)
        add(rid, nm, "mac", None, "measured", {"mac": True}, figs(rid, rid, rid), cost(rid), t, m, cav, kr)
    # W47.wh-readers-lost (owner call 15, 2026-11-19): offered at Advanced with its figures, never a default or a pick.
    # Its overall figure is r1-foundation.md's, over all 96 (p081 included; no ocr-pages.csv rows, so no pair entries).
    fm = figs(None, "apple-fm-27")
    fm["overall"] = {"value": 65.1, "n": "63/96 answered, all 96 (p081 included)", "strict": 42.7, "failures": {"cap": 33},
                     "truth": "owner-96", "source": src(R1F, "apple-fm-27", "The owner's 96: NES % answered", 65.1)}
    # W47.wh-readers-lost-clients: the app reads with it (`OnDeviceModelClient`, the bench's request and a loop stop).
    add("apple-fm-27", "macOS 27 on-device model", "mac", "apple vision|apple-fm-27", "measured", {"mac": True, "built_in": True},
        fm, cost("apple-fm-27"),
        lfl_time("apple-fm-27"),
        {"peak_gb": None, "measured_on": "runs in the OS", "source": None},
        ["42.7 strict against Vision's 83.2, both 27.2, -40.5 (-48.9 to -32.2); 33 of 96 loop to the 4,096-token cap (r1-foundation.md)", "not in the ranking table (no ocr-pages.csv rows)", "its 100 public pages are L5-L8 of the 440, drawn where Vision is cached (P7-6); off the public tables",
         "the app stops a reply that starts repeating itself and fails the page, as the bench scored a loop: empty"],
        [], None, [lower(f"Apple Vision scored 83.2 on the same 96 pages, against {fm['overall']['strict']:.1f} for the on-device model, "
                        "with failures scored as zero (r1-foundation.md). Both are built into macOS at no extra cost.")])
    add("ppocrv6-kraken-blla", "kraken PP-OCRv6 medium on blla lines (Mac CPU)", "mac", None, "measured", {"mac": True},
        figs(lk="ppocrv6-kraken-blla", ohk="ppocrv6-kraken-blla"), {"usd_1000_list": 0.0, "source": None},
        lfl_time("ppocrv6-kraken-blla"),
        {"peak_gb": 6.0, "measured_on": "2-6 GB a page call on the CPU (ocr-ppocrv6-hands.md Verdict)", "source": src("ArchiveProcessor/segbench-results/ocr-ppocrv6-hands.md", "ppocrv6-kraken-blla", "Verdict", "2-6 GB")},
        ["no typed or printed page of the 96 read; not on the 96 ranking", "Latin script only; cannot loop (CTC)"],
        ["role: loop fallback and low-memory hands reader, not a default"], None)

    # ---- cheap API (R3)
    for rid, nm, pk, cav in [
        ("qwen3.6-35b-a3b", "Qwen3.6 35B-A3B (OpenRouter)", None, ["public figures are the FarmShare bf16 run, a different build (OCR-9)"]),
        ("qwen3.6-27b", "Qwen3.6 27B (OpenRouter, hosted fp8)", None, ["the bench's paired baseline; public figures are the FarmShare run (R-5, R-6)"]),
        ("qwen3-vl-235b", "Qwen3-VL 235B (OpenRouter)", ("qwen3-vl-235b", "reference"), ["public: the 440 only; 25 of 40 Hebrew pages loop (C-ocr §5)"]),
        ("qwen3.8-flash", "Qwen3.8 Flash (OpenRouter)", None, ["96 only; 3 of 96 refused"]),
        ("gemini3.5-flash-lite", "Gemini 3.5 Flash-Lite", None, ["96 only; drafter's family (OCR-1)"]),
        ("gemini3.1-flash-lite", "Gemini 3.1 Flash-Lite", None, ["96 only; drafter's family"]),
        ("gpt5.6-luna", "GPT-5.6 Luna (OpenRouter)", None, ["96 only"]),
        ("qwen3.5-397b", "Qwen3.5 397B (OpenRouter)", None, ["96 only"]),
        # W46.ocr-rows-omitted: the cheap hosted routes priced under every row above
        ("gemma4-31b", "Gemma 4 31B (OpenRouter)", None, ["96 only; 3 of 95 ran to the token cap"]),
        ("qwen3.5-9b", "Qwen3.5 9B (OpenRouter)", None, ["96 only; 4 of 95 ran to the token cap", "the hosted build; the Mac row qwen3.5-9b-mlx4 is 4-bit (93.32)"]),
        ("gemma4-26b-a4b", "Gemma 4 26B-A4B (OpenRouter)", None, ["96 only; 8 of 95 ran to the token cap and 1 lost to a transport error, strict 83.62"]),
        ("mistral-small-24b", "Mistral Small 24B (OpenRouter)", None, ["96 only; 2 of 95 ran to the token cap", "handwritten 79.90 strict, 15 of 16 answered: not a hands reader"]),
    ]:
        keys = ["openrouter"] if not rid.startswith(("gemini", "gpt")) else (["gemini", "openrouter"] if rid.startswith("gemini") else ["openai", "openrouter"])
        add(rid, nm, "cloud", None, "measured", {"key": keys}, figs(rid, rid, rid, pk), cost(rid),
            cloud_time(rid, {"per_unit_s": None, "measured": False, "measured_on": "no call log for the 96 (ocr-time-like-for-like.md)", "source": None}), {"peak_gb": 0, "source": None}, cav)

    # ---- premium API (R4) and vendors (R6)
    add("gemini3.8-flash", "Gemini 3.8 Flash", "cloud", "gemini|gemini-3.8-flash", "shipped", {"key": ["gemini", "openrouter"]},
        figs("gemini3.8-flash", "gemini3.8-flash", "gemini3.8-flash", ("gemini3.8-flash", "reference")), cost("gemini3.8-flash"),
        cloud_time("gemini3.8-flash", None), {"peak_gb": 0, "source": None},
        ["truth drafter (OCR-1): its 96 and hands figures are partly agreement with itself", "2 of 95 refused (a model failure in the bench's split, reprinted text)",
         "16 of its 440 public images matched CHURRO-DS test images. Gemini 2.5 Pro helped clean CHURRO-DS transcriptions. Training membership is unknown (OCR-15)",
         "price doubles 1 January 2027 (J-compute.md §3.1)"])
    add("gemini3.7-flash-gw", "Gemini 3.7 Flash (Stanford gateway)", "cloud", None, "measured", {"key": ["gateway"]},
        figs("gemini3.7-flash-gw", "gemini3.7-flash-gw", "gemini3.7-flash-gw", ("gemini3.7-flash-gw", "gateway"), "gemini3.7-flash-gw"), cost("gemini3.7-flash-gw"),
        {"per_unit_s": 9.43, "measured": True, "measured_on": "median on the 96 (8.195 s on the 895, gemini37-public.md)", "source": src("ArchiveProcessor/segbench-results/gemini37-vs-38.md", "gemini3.7-flash-gw", "median s a page", 9.43)},
        {"peak_gb": 0, "source": None},
        ["relative of a truth drafter (OCR-1)", "the only hosted route on all 895: 879 read, 16 content-filter refusals (gemini37-public.md)",
         "24 of its 895 public images matched CHURRO-DS test images. Gemini 2.5 Pro helped clean CHURRO-DS transcriptions. Training membership is unknown (OCR-15)",
         "price an estimate at 3.8's list (R-7)", "rerun range 0.24 on the 96; twice it, 0.49, is the hosted tie floor (ocr-rerun-noise.md)"])
    for rid, nm, keys, cav in [
        ("gemini3.1-pro", "Gemini 3.1 Pro", ["gemini", "openrouter"], ["2 of 95 refused; drafter's family; 96 only"]),
        ("gemini3.5-flash", "Gemini 3.5 Flash", ["gemini", "openrouter"], ["2 of 95 refused; 96 only"]),
        ("gpt5.4-mini", "GPT-5.4 Mini", ["openai", "openrouter"], ["96 only"]),
        ("mistral-large4", "Mistral Large 4", ["mistral", "openrouter"], ["96 only"]),
        ("mistral-ocr-4-1", "Mistral OCR 4.1 (vendor service)", ["mistral"], ["text only, no kind label; the app's 2,048 px encoding and no prompt (ocr-panel-cloud.md)", "96 only"]),
    ]:
        access = {"key": keys}
        add(rid, nm, "cloud", None, "measured", access, figs(rid, rid, "mistral-ocr" if rid == "mistral-ocr-4-1" else rid), cost(rid),
            cloud_time(rid, {"per_unit_s": None, "measured": False, "measured_on": "no time in its call log (ocr-time-like-for-like.md)", "source": None}), {"peak_gb": 0, "source": None}, cav)

    # W47.wh-readers-lost-vendors-read: the document services on all 96 (r6-spot.md §"All 96"), by the panel's scorer;
    # Both scored below Mistral OCR 4.1 at no less cost. Owner call 25 keeps them as measured comparisons,
    # without Processor clients, and leaves Transkribus on the initial 25-page spot check.
    for rid, nm, keys, ov, gap, kinds, usd, cav in [
        ("azure-di-layout", "Azure Document Intelligence, prebuilt-layout (vendor service)", ["azure"], 90.90, 2.11,
         (95.57, 88.07, 81.77), 10.0, ["read on the F0 free tier ($0); list price $10 per 1,000 pages", "96 only"]),
        ("textract-layout", "AWS Textract, AnalyzeDocument LAYOUT (vendor service)", ["aws"], 88.45, 4.55,
         (94.08, 87.76, 72.92), 4.0, ["lines in LAYOUT block order (+3.2 over raw line order on the 25)", "read with the date QUERY as well ($15 per 1,000 more); the row's price is LAYOUT's", "96 only"]),
    ]:
        F = {"overall": {"value": ov, "n": "95/95 answered, p081 apart", "strict": ov, "failures": {}, "truth": "owner-96",
                         "source": src(R6S, rid, "All 96: answered (n)", f"{ov:.2f}")}}
        for k, v, n in zip(("typewritten", "printed", "handwritten"), kinds, (50, 28, 16)):
            F[k] = {"value": v, "answered": n, "n": n, "basis": "strict, failure as 0", "truth": "owner-96", "source": src(R6S, rid, f"All 96: {k}", f"{v:.2f}")}
        add(rid, nm, "cloud", None, "measured", {"key": keys}, F,
            {"usd_1000_list": usd, "usd_1000_batch": None, "price_read": "2026-11-04 (W46.r6-spot)", "source": src(R6S, rid, "list price", f"${usd:g} per 1,000")},
            {"per_unit_s": None, "measured": False, "measured_on": "no call times recorded", "source": None}, {"peak_gb": 0, "source": None}, cav,
            conditions=[f"lower-scoring: Mistral OCR 4.1 scored {gap:.2f} points higher on the same 95 benchmark pages, "
                        "with every page answered by both readers (r6-spot.md). "
                        f"List prices per 1,000 pages were ${routes['mistral-ocr-4-1']['std']:.2f} for Mistral and ${usd:.2f} for this route.",
                        "not offered: kept as a benchmark comparison (owner call 25)"])

    def hosted_by(rid, comparator):
        name = next(r["name"] for r in rows if r["id"] == comparator)
        return lower(f"{paired_accuracy(rid, comparator, name)} "
                     f"Benchmark prices per 1,000 pages were ${routes[comparator]['std']:.2f} for that reader "
                     f"and ${routes[rid]['std']:.2f} for this route.")

    # W47.wh-readers-lost (owner call 15, 2026-11-19): the hosted routes a row of the same family dominates on the 96
    # (04-reading.md §4, "Not in the table"), offered at Advanced with their figures, never a default or a pick. Each is
    # a pinned OpenRouter route since W47.wh-readers-lost-clients (APP_ROUTES); Mistral Medium 3.5 only through OpenRouter,
    # as the bench read it, since the app's Mistral key sends Mistral OCR alone.
    for rid, nm, keys, hk, dom, cav in [
        ("qwen3-vl-8b", "Qwen3-VL 8B (OpenRouter)", ["openrouter"], "qwen3-vl-8b (local panel)", "qwen3.8-flash", ["96 only: no public run of its own"]),
        ("qwen3-vl-30b-a3b", "Qwen3-VL 30B-A3B (OpenRouter)", ["openrouter"], None, "qwen3.8-flash", ["96 only: no public run of its own"]),
        ("qwen3.5-35b-a3b", "Qwen3.5 35B-A3B (OpenRouter)", ["openrouter"], None, "qwen3.8-flash", ["96 only: no public run of its own", "the second stage of casc-5-fail until the 2026-12-06 truth rescore (now GPT-5.4 Mini)"]),
        ("mistral-medium3.5", "Mistral Medium 3.5 (OpenRouter)", ["openrouter"], None, "mistral-large4", ["96 only: no public run of its own"]),
    ]:
        add(rid, nm, "cloud", None, "measured", {"key": keys}, figs(rid, rid, hk or rid), cost(rid),
            cloud_time(rid, {"per_unit_s": None, "measured": False, "measured_on": "no time in its call log (ocr-time-like-for-like.md)", "source": None}), {"peak_gb": 0, "source": None},
            cav, conditions=[hosted_by(rid, dom)])

    # ---- plans (R5), read by the plan or by key
    # W41.app-claude-plan-reading (owner, 2026-11-19): measured through `claude -p` on the owner's plan, and the app reads
    # it the same way (the Local Agent backend, `claude` at this model), so a Claude plan reaches it at no money, using
    # the plan's five-hour and weekly windows. A key reaches it too: an Anthropic key, or an OpenRouter key on Anthropic's
    # own endpoint (`OpenRouterRoute.makerRoutes`, W41.app-openrouter-claude), carrying the plan route's figures (owner,
    # 2026-11-18: no parity check); by key it is money, the cloud pilot's cost through that endpoint (three pages,
    # extrapolated to 99), at Anthropic's list price ($2/$10, checked 2026-11-18); no batch figure, since OpenRouter has
    # none. The solver prices it at nothing when the plan reaches it, and the sheet's "Read with this" then switches on
    # the plan, never a key (`SettingsSheetModel.Apply.readingByPlan`).
    add("claude-sonnet5.5", "Claude Sonnet 5.5 (your Claude plan, or an Anthropic or OpenRouter key)", "plan",
        "anthropic|claude-sonnet-5-5", "measured", {"key": ["anthropic", "openrouter"], "plan": ["claude"]},
        figs("claude-sonnet5.5", "claude-sonnet5.5", "claude-sonnet5.5"),
        {"usd_1000_list": 19.56, "price_read": "2026-10-15 (cloud pilot)",
         "derived": "the pilot's three pages extrapolated to 99, $1.936, per 1,000 pages",
         "plan_share": "no money on the Claude plan: it uses the plan's five-hour and weekly windows, measured on the user's account (usage.md)",
         "source": src("ArchiveProcessor/segbench-results/ocr-panel-cloud-pilot.md", "claude-sonnet5.5", "99 pages, mean cost", "$1.936"),
         "api_equivalent_usd_1000": routes["claude-sonnet5.5"]["std"],
         "api_equivalent_source": src(PD, "claude-sonnet5.5", "routes.std (estimated API price, data/inputs.json)", routes["claude-sonnet5.5"]["std"])},
        {"per_unit_s": 10.0, "measured": True, "measured_on": "mean, three at once through claude -p", "source": src("ArchiveProcessor/segbench-results/ocr-panel-cloud.md", "claude-sonnet5.5", "mean s a page", 10)},
        {"peak_gb": 0, "source": None},
        ["Claude Opus 5.5 drafted the truth: same family (OCR-1)", "read through claude -p, whose harness may resize the image (ocr-panel-cloud.md)", "96 only"])
    if resolve(GPT_OCR_COMPARE):
        comparison = load(GPT_OCR_COMPARE)

        def subscription_figure(model, row, attribute, truth):
            value = r2(row["answered_nes"] * 100) if row["answered_nes"] is not None else None
            return {"value": value, "n": row["attempted"], "answered": row["answered"],
                    "strict": r2(row["strict_nes"] * 100), "truth": truth,
                    "source": src(GPT_OCR_COMPARE, model, attribute, value)}

        for model in ("gpt-6.2-astra", "gpt-6.1-terra"):
            own = comparison["sets"]["owner95"]
            public = comparison["sets"]["895"]
            owner_truth = "95 scorable owner photographs"
            figures = {
                "overall": subscription_figure(model, own["routes"][model], "sets.owner95.routes", owner_truth),
                "public_sample": subscription_figure(model, public["routes"][model], "sets.895.routes",
                                                     "150 public pages, ten per stratum"),
            }
            for kind, group in own["groups"].items():
                figures[kind] = subscription_figure(model, group[model], f"sets.owner95.groups.{kind}", owner_truth)
            seconds = comparison["sets"]["96"]["routes"][model]["median_seconds"]
            add(model + "-chatgpt", comparison["models"][model] + " (ChatGPT plan, low effort)", "plan", None, "measured",
                {"plan": ["chatgpt"]}, figures, None,
                {"per_unit_s": seconds, "measured": True, "measured_on": "Codex, median over 96 owner attempts, up to four reads in flight",
                 "source": src(GPT_OCR_COMPARE, model, "sets.96.routes.median_seconds", seconds)}, None,
                ["The Codex benchmark used included subscription usage.",
                 "Processor integration and API-key accuracy have not been verified.",
                 "The public sample covers 150 of the 895 pages."],
                conditions=("setup preview only",) if model == "gpt-6.2-astra" else ())
    # W46.p24-wizard-estimate-receipts (measurement review pass 24, finding 5): the Setup Wizard's Gemini subscription
    # estimate reads the app's own OCR request through `agy` (Gemini 4 Hydrogen, Low), measured on the owner's 96 by
    # W46.p22-hydrogen-shipped-routes, instead of borrowing the Gemini 3.5 Flash API row's accuracy and pace.
    if resolve(HAR):
        har = load(HAR)
        truth = "owner-96 (drafted by Gemini 3.8 Flash, a relative of the scored model)"

        def har_figure(row, attribute):
            value = r2(row["app"]["nes_answered"] * 100)
            return {"value": value, "n": row["app"]["pages"], "answered": row["app"]["answered"],
                    "strict": r2(row["app"]["nes_all"] * 100), "truth": truth,
                    "source": src(HAR, "gemini4-hydrogen-app", attribute, value)}

        F = {"overall": har_figure(har["all96"], "all96.app.nes_answered"),
             "hands16": har_figure(har["hands16"], "hands16.app.nes_answered")}
        for kind, row in har["by_kind"].items():
            F[kind] = har_figure(row, f"by_kind.{kind}.app.nes_answered")
        seconds = r2(har["median_seconds"]["app"])
        add("gemini4-hydrogen-app", "Gemini 4 Hydrogen, Low (Antigravity CLI on your Google plan)", "plan", None, "measured",
            {"plan": ["gemini-cli"]}, F, None,
            {"per_unit_s": seconds, "measured": True,
             "measured_on": "agy, median wall a page over the owner's 96, the CLI's own preamble included",
             "source": src(HAR, "gemini4-hydrogen-app", "median_seconds.app", seconds)}, None,
            ["Read through agy on the Google subscription with the app's OCR request, upload size and parser (hydrogen-app-request-96.md).",
             "96 only: no public reading with the app's request.",
             "The 96's truth was drafted by Gemini 3.8 Flash, a relative of the scored model (OCR-1; the report's measurement card).",
             "The Setup Wizard pins `--model gemini-4-hydrogen-low` on agy as the default (W46.p25-helium-quota-and-default reversed the Helium default: no verified 2–3.5x quota discount, and Hydrogen stays inside the 1,000p/8h wizard budget)."],
            conditions=("setup preview only",))
    # W52.proc-gemini-helium-language-routing / W46.p25-helium-quota-and-default: Helium Low through `agy` with the app's
    # OCR request (tie vs hydrogen-app on Owner 96, p=0.214; ~1.22x less weekly quota in quietest paired 4.00x E11 window,
    # NOT 2.5-3.5x; 29.71 s/p puts default 1,000p/8h batches at 8.90-9.48 h).
    if resolve(HEAR):
        hear = load(HEAR)
        truth = "owner-96 (drafted by Gemini 3.8 Flash, a relative of the scored model)"

        def hear_figure(row, attribute):
            value = r2(row["helium_app"]["nes_answered"] * 100)
            return {"value": value, "n": row["helium_app"]["pages"], "answered": row["helium_app"]["answered"],
                    "strict": r2(row["helium_app"]["nes_all"] * 100), "truth": truth,
                    "source": src(HEAR, "gemini-helium-app", attribute, value)}

        F = {"overall": hear_figure(hear["all96"], "all96.helium_app.nes_answered"),
             "hands16": hear_figure(hear["hands16"], "hands16.helium_app.nes_answered")}
        for kind, row in hear["by_kind"].items():
            F[kind] = hear_figure(row, f"by_kind.{kind}.helium_app.nes_answered")
        seconds = r2(hear["median_seconds"]["helium_app"])
        add("gemini-helium-app", "Gemini Helium, Low (Antigravity CLI on your Google plan)", "plan", None, "measured",
            {"plan": ["gemini-cli"]}, F, None,
            {"per_unit_s": seconds, "measured": True,
             "measured_on": "agy, median wall a page over the owner's 96, the CLI's own preamble included",
             "source": src(HEAR, "gemini-helium-app", "median_seconds.helium_app", seconds)}, None,
            ["Read through agy on the Google subscription with the app's OCR request, upload size and parser (helium-app-request-96.md).",
             "96 only: no public reading with the app's request.",
             "The 96's truth was drafted by Gemini 3.8 Flash, a relative of the scored model (OCR-1; the report's measurement card).",
             "Optional on agy for clean print/modern archives; NOT the default after W46.p25-helium-quota-and-default (29.71 s/p exceeds default 1,000p/8h budget; no verified 2–3.5x quota discount)."],
            conditions=("setup preview only",))

    # ---- cluster (R7)
    for rid, nm, hk, pk, lk, label, cav in [
        ("qwen3.6-27b-farmshare", "Qwen3.6 27B fp8 (your cluster)", None, ("qwen3.6-27b", "FarmShare panel"), "qwen3.6-27b", "qwen3.6-27b-1849739", ["the 96 run (fp8 KV) and the 895 run (BF16 KV) are different runs (R-6)"]),
        ("qwen3.5-27b-farmshare", "Qwen3.5 27B (your cluster)", "qwen3.5-27b (FarmShare panel)", ("qwen3.5-27b", "FarmShare panel"), "qwen3.5-27b", "qwen3.5-27b", ["96 and 895 are different runs"]),
        ("qwen3.6-35b-a3b-farmshare", "Qwen3.6 35B-A3B (your cluster)", None, ("qwen3.6-35b-a3b", "FarmShare panel"), "qwen3.6-35b-a3b", "qwen3.6-35b-a3b-1850004", ["96 fp8 KV against 895 BF16 KV (R-6)"]),
        ("infinity-parser2-pro-sherlock", "Infinity-Parser2-Pro 35B-A3B (your cluster)", "infinity-parser2-pro", ("infinity-parser2-pro", "Sherlock native"), "infinity-parser2-pro", "infinity-parser2-pro-50536490", ["two GPUs", "the 96 is run infinity-parser2-pro-50536490; the public figures are the 895 run (ocr-scorers.json, Sherlock native), named apart; whether one job or two is not recorded here (R-6) [?]"]),
        ("lightonocr3-4b-farmshare", "LightOnOCR-3 4B (your cluster)", "lightonocr3-4b", ("lightonocr3-4b", "FarmShare native"), "lightonocr3-4b", "lightonocr3-4b-1861698", ["Markdown output", "the 96 is run lightonocr3-4b-1861698; the public figures are the 895 run (ocr-scorers.json, FarmShare native), a different run (R-6)"]),
        ("paddleocr-vl1.6-sherlock", "PaddleOCR-VL 1.6 (your cluster)", "paddleocr-vl1.6", ("paddleocr-vl1.6", "Sherlock native"), None, "paddleocr-vl1.6-49202331", ["12,327.9 pages an hour, the most of the 96 cluster runs (panel-data farmshare.truth)", "the 96 is run paddleocr-vl1.6-49202331; the public figures are the 895 run (ocr-scorers.json, Sherlock native), named apart; whether one job or two is not recorded here (R-6) [?]"]),
        ("xiaomi-ocr-0-sherlock", "Xiaomi-OCR-0 (your cluster)", "xiaomi-ocr-0", ("xiaomi-ocr-0", "Sherlock native"), "xiaomi-ocr-0", "xiaomi-ocr-0-49202334", ["Markdown output", "the 96 is run xiaomi-ocr-0-49202334; the public figures are the 895 run (ocr-scorers.json, Sherlock native), named apart; whether one job or two is not recorded here (R-6) [?]"]),
        ("qwen3.5-9b-sherlock", "Qwen3.5 9B (your cluster)", None, None, None, "qwen3.5-9b-49202328", ["96 only in the scorer tables"]),
        # W46.ocr-rows-omitted: dominated on the 96 by qwen3.5-9b-sherlock, but the best cluster route on seven strata of the 440
        # W46.ocr-family-coverage: its public figures are the 455 read on Sherlock joined to the FarmShare 440; it leads N6 too
        ("churro-3b-farmshare", "CHURRO-3B (your cluster)", "fs-churro", ("churro-3b", "Sherlock+FarmShare joined"), None, "churro-1855420",
         ["CHURRO trained on CHURRO-DS. Its test split matched 24 of 895 benchmark images (20 identical files and 4 re-encoded matches). The datasets share source collections, including 20 of 80 English-handwriting pages from Bentham. Individual training membership is unknown (OCR-15). Research use only",
          "Devanagari scores use transcriptions supplied with the Naval Kishore Press collection. On all 40 pages, CHURRO scored 91.97, measured runner-up olmOCR-2 scored 79.25, and Xiaomi, next in Settings, scored 78.67. On 32 pages without a test-image match, CHURRO scored 92.91 and runner-up Infinity scored 81.19. Both samples come from one collection",
          "public: the 455 read on Sherlock (job 52765261, W46.ocr-family-coverage) joined to the FarmShare 440 (churro-1855420)", "weights Qwen research licence, CHURRO-DS research use only (C-ocr.md); acceptable in a user's own kit, stated",
          "on the 96 it is dominated: 91.07 answered against qwen3.5-9b-sherlock 95.13, and slower (1,251.0 pages an hour)"]),
    ]:
        add(rid, nm, "cluster", None, "measured", {"cluster": True, "gpus": fsrows[label].get("gpus")}, figs(rid, rid, hk, pk, lk), cost(rid, money=False), cluster_time(label),
            {"peak_gb": None, "measured_on": "GPU memory not tabulated", "source": None}, cav)

    cluster_specs = load("ArchiveOCRBench/data/inputs.json")["own_hardware"]["routes"]

    def cluster_throughput(rid):
        spec = cluster_specs[rid]
        # The aggregate normalises collector throughput by GPU count, including for multi-GPU jobs.
        machine = spec["machine"].split(" (", 1)[0]
        return f"{fsrows[spec['run']]['per_hour']:,.1f} pages per hour per GPU ({machine})"

    def cluster_by(rid, comparator, public_comparison=""):
        name = cluster_specs[comparator]["name"]
        reason = (f"{paired_accuracy(rid, comparator, name)} "
                  f"In their respective runs, {name} processed {cluster_throughput(comparator)} "
                  f"and this reader processed {cluster_throughput(rid)}.")
        return lower(" ".join(filter(None, (reason, public_comparison))))

    # W47.wh-readers-lost (owner call 15, 2026-11-19): the cluster routes a faster cluster row dominates on the 96
    # (04-reading.md §4, "Not in the table"), offered at Advanced with their figures, never a default or a pick.
    Q9, P16 = "qwen3.5-9b-sherlock", "paddleocr-vl1.6-sherlock"
    mineru = load("ArchiveProcessor/segbench-results/bench-corpus/family-coverage-rerun-20261130.json")[
        "models"]["mineru25-pro"]["public"]["N5"]
    mineru_vs_ling = mineru["paired"]["ling3-flash-vl-fp8"]
    chinese_comparison = (
        "On 40 Chinese-print pages (N5), Ling3 scored 82.29% and tied FarmShare Qwen3.6 35B and the "
        "then-leader Gemini 3.7 Flash by the paired intervals. "
        f"MinerU2.5-Pro leads the measured Chinese-print readers with {mineru['nes']:.2%} on {mineru['n']} pages. "
        f"Its Sherlock result is {100 * mineru_vs_ling['delta']:.2f} points above Ling3 "
        f"(paired 95% interval {100 * mineru_vs_ling['lo']:+.2f} to {100 * mineru_vs_ling['hi']:+.2f} points). "
        "MinerU2.5-Pro is benchmark evidence from a cluster and is unavailable as a Processor reader."
    )
    for rid, nm, hk, pk, lk, label, dom, cav in [
        ("qwen3.5-122b-a10b-farmshare", "Qwen3.5 122B-A10B (your cluster)", None, None, None, "qwen3.5-122b-a10b-1850212", Q9, ["four GPUs", "96 only in the scorer tables"]),
        ("ling3-flash-vl-farmshare", "Ling3 Flash VL fp8 (your cluster)", "ling3-flash-vl-fp8", ("ling3-flash-vl-fp8", "FarmShare panel"), "ling3-flash-vl-fp8", "ling3-flash-vl-fp8-1861703", Q9,
         ["four GPUs", chinese_comparison]),
        ("qwen3-vl-8b-farmshare", "Qwen3-VL 8B (your cluster)", "qwen3-vl-8b (FarmShare panel)", ("qwen3-vl-8b", "FarmShare panel"), "qwen3-vl-8b", "qwen3-vl-8b-1861701", Q9, []),
        ("qwen3.8-27b-sherlock", "Qwen3.8 27B (your cluster)", "qwen3.8-27b", ("qwen3.8-27b", "Sherlock panel"), "qwen3.8-27b", "qwen3.8-27b-sherlock-49202336", Q9, []),
        ("qwen3.8-27b-farmshare", "Qwen3.8 27B, FarmShare build (your cluster)", None, None, None, "qwen3.8-27b-1850053", Q9,
         ["96 only: the public and hand figures are the Sherlock run's (row qwen3.8-27b-sherlock)"]),
        ("glm-ocr-farmshare", "GLM-OCR (your cluster)", "glm-ocr", ("glm-ocr", "FarmShare native"), "glm-ocr", "glm-ocr-1861696", Q9,
         ["whole page fails newspapers (29.2 on L9, cap or empty on 9 of 15): needs the layout stage (layout-photo.md); its layout role is note 03's"]),
        ("qwen3.5-4b-farmshare", "Qwen3.5 4B (your cluster)", "qwen3.5-4b", ("qwen3.5-4b", "FarmShare panel"), "qwen3.5-4b", "qwen3.5-4b-1861700", Q9, []),
        ("nemotron-parse-2-sherlock", "Nemotron Parse 2 (your cluster)", "nemotron-parse-2", ("nemotron-parse-2", "Sherlock native"), "nemotron-parse-2", "nemotron-parse-2-50569394", Q9, []),
        ("unlimited-ocr-sherlock", "Unlimited-OCR (your cluster)", "unlimited-ocr", ("unlimited-ocr", "Sherlock native"), "unlimited-ocr", "unlimited-ocr-50550130", Q9, []),
        ("lightonocr3-0.8b-farmshare", "LightOnOCR-3 0.8B (your cluster)", "lightonocr3-0.8b", ("lightonocr3-0.8b", "FarmShare native"), "lightonocr3-0.8b", "lightonocr3-0.8b-1861697", P16, []),
        ("ppocrv6-medium-farmshare", "PP-OCRv6 medium (your cluster)", "ppocrv6-medium", ("ppocrv6-medium", "FarmShare pipeline"), "ppocrv6-medium", "ppocrv6-medium-1861702", P16,
         ["its Mac form is ppocrv6-kraken-blla"]),
    ]:
        comparison = chinese_comparison if rid == "ling3-flash-vl-farmshare" else ""
        add(rid, nm, "cluster", None, "measured", {"cluster": True, "gpus": fsrows[label].get("gpus")}, figs(rid, rid, hk, pk, lk), cost(rid, money=False), cluster_time(label),
            {"peak_gb": None, "measured_on": "GPU memory not tabulated", "source": None}, cav,
            conditions=[cluster_by(rid, dom, comparison)])
    for rid, nm in [("german-handwriting", "kraken German handwriting model"), ("tridis", "kraken TRIDIS"), ("catmus-medieval", "kraken CATMuS Medieval"), ("greek-minuscule", "kraken Greek minuscule"), ("biblia", "kraken BiblIA")]:
        add(f"kraken-{rid}", f"{nm} (script specialist, kraken)", "mac", None, "measured", {"mac": True},
            figs(pk=(rid, "kraken specialist")), {"usd_1000_list": 0.0, "source": None}, lfl_time(f"kraken-{rid}"), {"peak_gb": None, "source": None},
            ["only the strata it was built for; known source overlap with its training data (specialists.md)", "no reading of the 96"], ["its own script stratum only"])
    return rows


# ---------------------------------------------------------------- stage headers the notes give in prose
NOTE_OF = {}  # stage id -> note file, filled by build()

HEADERS = {
 "reading-copy": {"id": "reading-copy", "name": "The reading copy: rotation, straightening, image size", "unit": "pages", "choice": False,
   "metric": {"id": "rotation_pages_wrong", "label": "Rotation: held-out owner pages wrong at any of four turns (turns exact beside it)", "higher_is_better": False},
   "kinds": ["latin-modern", "charters-L7", "nonlatin-N1-N4-N5"],
   "routes_role": "rotation rows; the rotation-by-profile rule picks one by profile and script, the user does not"},
 "reading": {"id": "reading", "name": "Reading: OCR and HTR", "unit": "pages", "choice": True,
   "metric": {"id": "nes_answered", "label": "NES on answered pages, failures beside", "higher_is_better": True},
   "kinds": ["typewritten", "printed", "handwritten", "mixed", "forms", "newspapers", "clippings", "nonlatin", "early_modern_hands", "early_print"],
   "kind_strata": {"handwritten": ["L1", "L2", "L3"], "forms": ["L4"], "newspapers": ["L9"], "nonlatin": ["N1", "N2", "N3", "N4", "N5", "N6"],
                   "early_modern_hands": ["L2", "L5", "L6", "L7"], "early_print": ["L8"], "source": "04-reading.md §3. The rule for the settings layer"},
   "rules": [
    {"id": "rank-answered-or-strict", "text": "Rank on answered NES when a fallback is configured for failed pages; with no fallback rank on strict NES.", "source": "04-reading.md §3. The rule for the settings layer", "switch": None},
    {"id": "hands-ranked-on-hands16", "text": "Handwritten pages are ranked on hands16 and, where the route read them, the public L1-L3; the 16-page chart alone is labelled agreement with the drafters.", "source": "04-reading.md §3. The rule for the settings layer", "switch": None},
    {"id": "nonlatin-not-vision", "text": "Apple Vision is not offered on non-Latin scripts (N1-N6); a route with no reading of a stratum shows not read, never 0.", "source": "vision-27-reread.md", "switch": None},
    {"id": "newspapers-layout-first", "text": "Newspapers and multi-column clippings: the layout stage's regions run first for every reader; required for GLM-OCR and PaddleOCR-VL. Never on handwriting or registers.", "source": "layout-photo.md §Answer", "switch": None},
    {"id": "free-default", "text": "A $0 budget includes local readers that fit this Mac and the time limit. Pick by the selected accuracy, cost, and time preference. Flag handwritten pages if no suitable reader fits.", "source": "14-owner-calls.md §1. The owner's calls", "switch": None},
    {"id": "no-apple-fm", "text": "The macOS 27 on-device model is never the app's pick for reading; it is offered at the Advanced level with its figures (owner call 15).", "source": "r1-foundation.md", "switch": None},
    {"id": "lower-scoring-advanced", "text": "Owner call 15 makes previously withheld readers available at the Advanced level where supported. The app gives their benchmark figures and keeps them out of its automatic picks.", "source": "14-owner-calls.md §1. The owner's calls", "switch": None},
    {"id": "no-post-correction", "text": "Image-grounded correction is off by default and available in Advanced Reading settings. A log-probability score only flags a reading for checking.", "source": "ocr-postcorrect.md", "switch": None},
    {"id": "cascade-as-route", "text": "Each measured cascade is a route row, picked when it beats the single routes within the limits; failure is its only trigger, the Vision word-count trigger opt-in.", "source": "14-owner-calls.md §1. The owner's calls", "switch": None},
    {"id": "loop-fallback", "text": "A local reader's loop falls to a second reader or kraken PP-OCRv6 on lines, never a half-size retry.", "source": "bench-corpus/loop-rerun-20261021.md", "switch": None},
    {"id": "never-skip", "text": "No page kind skips reading; no Vision text is not no text.", "source": "ocr-truth.md", "switch": None}],
   "fallback": "fail-and-flag (CascadeExhausted)"},
 "segmentation": {"id": "segmentation", "name": "Page-stream segmentation", "unit": "pages", "choice": True,
   "metric": {"id": "pages_exact", "label": "Pages in an exact document, no checking, on common resolved documents in the two locked test boxes", "higher_is_better": True},
   "kinds": ["test-boxes", "letters", "magazine", "clippings-mixed", "manuscripts-public", "typed-gov-public"],
   "rules": [
    {"id": "magazine-article-rule", "text": "A magazine figure ranks only for a route whose prompt states the article-within-issue rule (Gemini 3.8 on g2, its figure Gemini 3.7's, since W46.seg-magazine-rule-app); every other route's is shown with ranks nothing yet.", "source": "seg-magazine-rule-app.md", "switch": None},
    {"id": "clippings-owner-weighted", "text": "The clippings-mixed comparison uses the owner-ruled weighted figure, never the all-known diagnostic.", "source": "seg-boxes-score.md §SC0122 on its owner-ruled gaps", "switch": None},
    {"id": "manuscript-warning", "text": "On handwritten manuscripts a local or cluster Qwen route carries the warning that on Lincoln's manuscripts it put 35.6% of pages in the right document; a cloud voter is recommended where feasible.", "source": "seg-lincoln-cloud.md", "switch": None},
    {"id": "window-7-stride-3", "text": "Seven-page windows at stride 3 with images and Vision text, every route; no self-voting, no collection-facts block.", "source": "seg-window-modality.md", "switch": None},
    {"id": "review-rule", "text": "Cloud routes flag by their own frozen level; the local 2B shows the gaps where it and a second model disagree, else its own level.", "source": "options.md", "switch": None},
    {"id": "labels-never-voted", "text": "Box and folder label photos are boundaries by construction and are never voted on.", "source": "options.md", "switch": None},
    {"id": "adaptation-after-200", "text": "After a reviewed box of about 200 corrected gaps of one material, the 2B's LoRA continuation is offered to cluster profiles for that material's next boxes, flagging kept on, only past the kit's gate.", "source": "14-owner-calls.md §1. The owner's calls", "switch": None}],
   "fallback": "manual: every gap is a check"},
 "dating": {"id": "dating", "name": "Dating", "unit": "documents", "choice": True,
   "metric": {"id": "not_in_text", "label": "Exact year where the year is not in the text, among routes whose non-explicit years carry checked evidence", "higher_is_better": True},
   "kinds": ["in_text", "not_in_text", "enclosure", "undated", "decade"],
   "rules": [
    {"id": "steps", "text": "Steps in order: explicit from the text; explicit from the image on documents with no year candidate in the text; inherited from a cover or a dated folder; estimated from neighbours with checked evidence, always Date Uncertain.", "source": "date-image.md", "switch": None},
    {"id": "local-image", "text": "Advanced opt-in for Apple Vision without LLM judgment in Process Files. The local 8B image pass showed no measured gain and stays out of automatic route selection.", "source": "date-8b-local.md", "switch": {"id": "dating.local_image", "label": "Search page images for dates on this Mac (no measured gain)", "default": False}},
    {"id": "image-every-document", "text": "The image pass on documents whose text already has a year is the user's option, off by default; on, it adds stamp dates as second-role dates, about $1.93 more per 1,000 documents (owner, 2026-11-12).", "source": "date-route-pipeline.md", "switch": {"id": "dating.image_every_document", "label": "Search the page image for dates on every document", "default": False}},
    {"id": "numeric-order", "text": "A numeric date reads month first (04/07/1962 is 7 April) unless the collection says its numeric dates are day first (4 July); a first part over 12 is a day either way (owner, 2026-11-24, W49.proc-pipeline-prune-ok 5).", "source": "14-owner-calls.md §3. Pipeline pruning & simplification", "switch": {"id": "dating.day_first", "label": "Numeric dates are written day first (DD/MM/YYYY)", "default": False}},
    {"id": "uncertain-by-evidence", "text": "Date Uncertain is set by the evidence class; the model's own flag may only add it to an explicit text year, never remove it (owner, 2026-11-12).", "source": "date-truth.md", "switch": None},
    {"id": "no-untraceable-guess", "text": "A reply whose evidence fails is not written as a date and not shown as a suggestion.", "source": "date-traceable.md", "switch": None},
    {"id": "no-typeface-dating", "text": "Typeface or paper dating and look-alike retrieval are not steps.", "source": "date-image-typeface.md", "switch": None},
    {"id": "not-on-labels", "text": "Box and folder label segments are not dated as documents; they are inputs to folder inheritance.", "source": "B-dating.md", "switch": None}],
   "fallback": "no year, Date Uncertain; the rule stage's explicit year stands"},
 "kinds": {"id": "kinds", "name": "Page kinds and routing by kind", "unit": "pages", "choice": False,
   "metric": {"id": "pages_right", "label": "Pages right per kind on the owner's 141 and the public 895", "higher_is_better": True},
   "kinds": ["handwritten", "typewritten", "printed", "forms"],
   "routes_role": "the classifier is a rule (kind-vision-lr); atrium-zero-shot is the measured alternative, not offered",
   "rules": [
    {"id": "classifier-shipped", "text": "The shipped classifier (Vision signals and the feature print) labels each page's kind on the Mac and measures the collection's mix from a sample.", "source": "kind-atrium.md §Verdict", "switch": None},
    {"id": "low-confidence-keeps-model", "text": "A page whose top class is under 0.8 keeps the run's model.", "source": "K-kinds.md", "switch": None},
    {"id": "mixed-to-handwritten", "text": "Mixed pages have no class: they go to the handwritten pick.", "source": "kind-classifier.md", "switch": None},
    {"id": "two-way-split", "text": "Routing by kind is a two-way split: typed, printed and form pages keep the run's model, handwritten pages go to the best measured handwriting reader the user can run. The former per-kind matrix and \"Read handwriting on typed pages\" are gone; the latter waits for 2.0 (W46.kinds-mixed-truth).", "source": "14-owner-calls.md §3. Pipeline pruning & simplification", "switch": None},
    {"id": "cascade-breaker", "text": "Escalation is capped after 20 pages at 25% of the run's pages; never on a remote gateway, the Local Agent or Apple Vision as first reader.", "source": "10-kinds-and-routing.md §3. The rule for the settings layer", "switch": None}],
   "fallback": "the run's model (weights fail to load)"},
 "training-kit": {"id": "training-kit", "name": "Training on the user's own material", "unit": "gaps / lines", "choice": True,
   "metric": {"id": "paired_vs_shipped", "label": "Gap accuracy (segmentation) or NES (handwriting), paired against the route it would replace", "higher_is_better": True},
   "kinds": ["per-material", "handwritten-one-hand"],
   "routes_role": "after-training rows: shown only when the fine-tuning answer allows them, selectable only once their condition holds, never a default",
   "rules": [
    {"id": "fine-tuning-answer", "text": "No: no row shown. With a coding agent: only the Mac segmentation row, as not offered. On a cluster: the cluster rows as well.", "source": "12-training-kit.md §3. The rule for the settings layer", "switch": None},
    {"id": "gate", "text": "A segmentation candidate is used only with a manifest that passed the kit's held-out gate (paired interval's low end above -3 points, minimum known-gap support, two scored runs, anchor margin 3.2).", "source": "seg-kit-gate.md §The gate: `train_seg.py check` and the manifest", "switch": None},
    {"id": "label-floors", "text": "No continuation under 200 corrected gaps of one material.", "source": "seg-adapt-lora.md; 14-owner-calls.md §1. The owner's calls", "switch": None},
    {"id": "no-mac-seg-training", "text": "No Mac segmentation training at 16-18 GB.", "source": "kit-mac-lora.md", "switch": None}],
   "fallback": "the route it replaced"},
}

NOISE = {
 "reading-copy": {"metric": "rotation_pages_wrong", "tie": "Wilson page intervals that overlap; a gap of a few turns is a tie", "source": "rotation-routes.md §Noise"},
 "ocr-input": {"metric": "nes", "tie": "paired 95% interval across 0, or a gap under 0.49 NES points", "source": "enh-ocr-input.md §Measurement card"},
 "layout": {"metric": "nes_strict", "tie": "paired 95% page-bootstrap interval across 0, NES points; per-kind groups under 20 pages are descriptive", "source": "layout-photo.md §Measurement card"},
 "reading": {"metric": "nes", "tie": "a paired gap under the practical floor of 0.5 NES points, the same for cloud, plan, cluster and Mac routes, every kind and both sets (owner, 2026-11-24, W49.proc-pipeline-prune-ok 4: practical floor only; the paired 95% interval is shown and makes no tie, so an underpowered interval never hands a pick to the weaker route; it replaced the 2026-11-11 rerun-range floors, hosted 0.49, local greedy 0.00); each pair's entry in ocr-pair-matrix.json, per kind, hands16 and L1-L3", "source": "14-owner-calls.md §3. Pipeline pruning & simplification; ocr-pair-matrix.md §The tie per pair"},
 "placement": {"metric": "line_pass_strict", "tie": "paired page-bootstrap 95% interval holding 0; about 2 points on 20 owner hand pages, about 10 on 14 Bentham pages", "source": "place-print.md §Measurement card"},
 "marks": {"metric": "marks_read_nes08", "tie": "a gap inside the page-bootstrap interval, about 20 marks-read points", "source": "marks-read.md §Measurement card"},
 "segmentation": {"metric": "pages_exact", "tie": "a paired gap of test-box pages exact under the practical floor of 2.0 points (owner, 2026-11-24, W49.proc-pipeline-prune-ok 4: practical floor only); the paired 95% interval, the two routes compared page by page on the same windows (offset 0) and the truth's documents resampled, is shown in each pair's entry (seg-pair-ties.json) and makes no tie. It replaced the interval holding 0 (2026-11-17, W46.seg-truth-audit)", "source": "14-owner-calls.md §3. Pipeline pruning & simplification; seg-pair-ties.md §Every pair, a minus b, in points of pages exact"},
 "dating": {"metric": "not_in_text", "tie": "the rerun floor, same year 94% (85/90), or no paired sign-test difference", "source": "date-undated.md §Rerun"},
 "entities": {"metric": "sender_ed2_f1", "tie": "paired 95% bootstrap interval containing zero, or inside the rerun floor", "source": "ent-place-rule.md §Paired differences in ed2 F1, b minus a (95% bootstrap interval)"},
 "kinds": {"metric": "pages_right", "tie": "paired bootstrap intervals that overlap", "source": "kind-atrium.md §3. The 96: the hand, and what routing by each costs"},
 "capture": {"metric": "delta_nes_strict_paired", "tie": "a change whose 95% bootstrap interval crosses 0 is no effect", "source": "capture-ladder.md §Findings"},
 "training-kit": {"metric": "paired_vs_shipped", "tie": "a paired interval reaching zero (no gap-accuracy floor measured; kraken fixed-weight floor 0)", "source": "seg-kit-gate.md §The gate: `train_seg.py check` and the manifest"},
}

ORDER = [("01-reading-copy.md", "reading-copy"), ("02-ocr-input.md", "ocr-input"), ("03-layout.md", "layout"), ("04-reading.md", "reading"),
         ("05-placement.md", "placement"), ("06-marks.md", "marks"), ("07-segmentation.md", "segmentation"), ("08-dating.md", "dating"),
         ("09-entities.md", "entities"), ("10-kinds-and-routing.md", "kinds"), ("11-capture.md", "capture"), ("12-training-kit.md", "training-kit")]

# The figure key each stage's metric is read from: "<kind>" means the key named for the kind being ranked.
METRIC_FIGURE = {
 "reading-copy": "owner-heldout", "ocr-input": None, "layout": "<kind>", "marks": None, "capture": None,
 "reading": "overall for all pages; <kind> per kind (strict), with hands16 and public_L1-L3 beside handwritten, and reflows (sample median below 70% of detected lines)",
 "placement": "<kind>", "segmentation": "test-boxes", "dating": "not_in_text", "entities": "sender", "kinds": "<kind>",
 "training-kit": "per row: each figure names its own metric",
}

ROW_KEYS = ["id", "name", "family", "app_route", "status", "needs", "figures", "cost", "time", "memory", "caveats", "kind_rules", "fallback", "conditions"]

# W43.app-guide-refresh: the reading rows the Processor offers as the bench read them, `<provider>|<model id>` as
# `ProviderModels.swift` names them (the provider's rawValue, lower-cased). A row here is "shipped". The Gemini and
# OpenAI rows were read through the vendor's own endpoint on OpenRouter (`ocr_cloud.py`), the app calls the vendor
# directly; Mistral OCR through the app's own MistralClient (`ocr_cloud_mistral.py`); each OpenRouter row on the
# provider and precision `OpenRouterRoute.catalog` pins (`ocr_panel.py`, `ocr_cloud.py`, `ocr_cloud_full.py`).
APP_ROUTES = {
 "gemini3.5-flash-lite": "gemini|gemini-3.5-flash-lite",
 "gemini3.1-flash-lite": "gemini|gemini-3.1-flash-lite",
 "gemini3.5-flash": "gemini|gemini-3.5-flash",
 "gemini3.1-pro": "gemini|gemini-3.1-pro",
 "gpt5.4-mini": "openai|gpt-5.4-mini",
 "mistral-ocr-4-1": "mistral|mistral-ocr-latest",
 "qwen3-vl-235b": "openrouter|qwen/qwen3-vl-235b-a22b-instruct",
 "qwen3.6-27b": "openrouter|qwen/qwen3.6-27b",
 "qwen3.8-flash": "openrouter|qwen/qwen3.8-flash",
 "qwen3.5-9b": "openrouter|qwen/qwen3.5-9b",
 # W47.wh-readers-lost-clients: the lower-scoring hosted rows, on the endpoint and precision ocr_panel.py and ocr_cloud.py
 # pinned (Mistral Medium 3.5 on Mistral's own endpoint through OpenRouter, as ocr_cloud.py read it).
 "qwen3-vl-8b": "openrouter|qwen/qwen3-vl-8b-instruct",
 "qwen3-vl-30b-a3b": "openrouter|qwen/qwen3-vl-30b-a3b-instruct",
 "qwen3.5-35b-a3b": "openrouter|qwen/qwen3.5-35b-a3b",
 "mistral-medium3.5": "openrouter|mistralai/mistral-medium-3-5",
}
KEY_NAMES = {"stanford-gateway": "gateway"}


def lower(why):
    """Owner call 15 keeps these routes at Advanced and out of automatic picks. The legacy condition prefix
    is the app's eligibility marker (`SettingsRouteTable.Route.lowerScoring`), independent of the paired verdict."""
    return f"lower-scoring: {why.rstrip('.')}; offered at the Advanced level only, never the app's pick (owner call 15)"


def norm_needs(n, family):
    n = n or {}
    out = {"key": sorted({KEY_NAMES.get(k, k) for k in n.get("key", [])}), "plan": list(n.get("plan", [])),
           "cluster": bool(n.get("cluster", False)), "gpus": n.get("gpus") or None,
           "mac": False, "mac_gb": n.get("mac_gb") or None, "built_in": bool(n.get("built_in", False))}
    # a Mac route, or a row with no other access that states a Mac memory floor (the kit's Mac fine-tune)
    out["mac"] = bool(n.get("mac", family == "mac" or (out["mac_gb"] and not (out["key"] or out["plan"] or out["cluster"]))))
    return out


def is_prototype_source(s):
    return isinstance(s, dict) and any(str(s.get("file", "")).endswith(p) for p in PROTOTYPE_FILES)


def strip_prototype_sources(x):
    """A figure whose only source is the prototype's hand-entered tables becomes an estimate with no source."""
    if isinstance(x, dict):
        if is_prototype_source(x.get("source")):
            s = x["source"]
            x["source"] = None
            x["measured"] = False
            x["estimate"] = f"hand-entered in the 2026-11-04 settings prototype ({s['file'].split('/')[-1]}, {s.get('route', '')}: {s.get('value', '')}); no measuring file"
        for v in x.values():
            strip_prototype_sources(v)
    elif isinstance(x, list):
        for v in x:
            strip_prototype_sources(v)


def norm_row(r):
    r = copy.deepcopy(r)
    strip_prototype_sources(r)
    out = {k: r.get(k) for k in ROW_KEYS}
    for k in ("caveats", "kind_rules", "conditions"):
        out[k] = list(out[k] or [])
    out["figures"] = out["figures"] or {}
    out["needs"] = norm_needs(r.get("needs"), r.get("family"))
    for k, v in r.items():  # fields a note adds beyond the schema: step, stages, trigger, delta ...
        if k not in out:
            out[k] = v
    return out


# The segmentation tie: a paired gap under 2.0 points of test-box pages exact (owner, 2026-11-24,
# W49.proc-pipeline-prune-ok 4: practical floor only; the interval is shown and makes no tie).
SEG_TIE_FLOOR = 2.0


def seg_pairs():
    """seg-pair-ties.json's pairs as the solver reads them: a minus b in points of test-box pages exact, its paired
    95% interval (shown), and whether the gap is under the practical floor (the tie)."""
    m = json.load(open(os.path.join(R, "ArchiveProcessor/segbench-results/seg-pair-ties.json")))
    return [{k: p[k] for k in ("a", "b", "delta", "lo", "hi", "documents")} | {"tie": abs(p["delta"]) < SEG_TIE_FLOOR}
            for p in m["pairs"]]


def check_seg_pairs(table):
    """Every segmentation row with a test-boxes figure is paired with every other, at the figures the table holds."""
    st = next(s for s in table["stages"] if s["id"] == "segmentation")
    have = {r["id"]: r["figures"]["test-boxes"]["value"] for r in st["routes"] if "test-boxes" in r["figures"]}
    m = json.load(open(os.path.join(R, "ArchiveProcessor/segbench-results/seg-pair-ties.json")))
    bad = 0
    got = {frozenset((p["a"], p["b"])) for p in st.get("pairs", [])}
    want = {frozenset((a, b)) for a in have for b in have if a < b}
    if got != want:
        print(f"FAIL segmentation pairs: {len(want - got)} missing, {len(got - want)} extra (rerun seg_pair_ties.py)"); bad += 1
    for k, v in have.items():
        if k not in m["routes"] or abs(m["routes"][k]["pct"] - v) > 0.05:
            print(f"FAIL segmentation pairs: {k} is {v} in the table, {m['routes'].get(k)} in seg-pair-ties.json"); bad += 1
    if not bad:
        print(f"PASS segmentation pairs: {len(have)} rows, each paired with every other ({len(got)} pairs)")
    return bad


def build(built):
    stages = []
    gpt_image_sweep = load(GPT_IMAGE_SWEEP) if resolve(GPT_IMAGE_SWEEP) else None
    for note, sid in ORDER:
        st, rows, other = note_rows(note)
        if sid == "reading":
            rows = reading_rows() + [r for r in rows if r["id"].startswith("casc-")]
        if gpt_image_sweep and sid in ("dating", "reading-copy"):
            rows += gpt_image_sweep_rows(sid, gpt_image_sweep)
        head = copy.deepcopy(st[0]) if st else {}
        head.update({k: v for k, v in HEADERS.get(sid, {}).items() if k not in head})
        for o in other:  # 01's rules-and-fallback block
            for k in ("rules", "fallback"):
                if k in o and k not in head:
                    head[k] = o[k]
        if head.get("id") != sid:
            raise SystemExit(f"{note}: stage id {head.get('id')!r}, expected {sid!r}")
        head["note"] = f"{NOTES}/{note}"
        head["metric"] = dict(head["metric"], figure=METRIC_FIGURE[sid])
        head["routes"] = [norm_row(r) for r in (head.get("routes") or []) + rows]
        if sid == "segmentation":  # W46.seg-truth-audit: the tie is read per pair, from the paired comparisons
            head["pairs"] = seg_pairs()
        for k in ("rules", "kinds"):
            head.setdefault(k, [])
        head.setdefault("fallback", None)
        order = ["id", "name", "note", "unit", "choice", "metric", "kinds", "kind_strata", "rules", "fallback", "routes_role", "routes", "pairs"]
        stages.append({k: head[k] for k in order if k in head} | {k: v for k, v in head.items() if k not in order})
    # W41.app-openrouter-claude: Claude Sonnet 5.5's windows also go through OpenRouter on Anthropic's own endpoint
    # (`OpenRouterClaudeWindowTransport`), at Anthropic's price. Claude alone: the mix's ChatGPT half is not a measured
    # OpenRouter route, so the mix keeps its plans.
    for st in stages:
        for r in st["routes"]:
            if st["id"] == "segmentation" and r["app_route"] == "anthropic|claude-sonnet-5-5" and "openrouter" not in r["needs"]["key"]:
                r["needs"]["key"] = sorted(r["needs"]["key"] + ["openrouter"])
    ids = [r["id"] for s in stages for r in s["routes"]]
    return {"version": 1, "built": built, "item": ITEM, "method": "ArchiveProcessor/scripts/segbench/settings_routes.py",
            "schema": f"{NOTES}/00-index.md §The table schema", "noise": NOISE, "stages": stages}


# ---------------------------------------------------------------- the drift test
NUM = re.compile(r"(?:(?<![\d.])-)?\d[\d,]*(?:\.\d+)?")


def _norm_text(s):
    return s.replace("−", "-").replace("–", "-").replace(" ", " ").replace(" ", " ")


def numbers(s):
    return [n.replace(",", "") for n in NUM.findall(_norm_text(s))]


def _has(n, text):
    return re.search(r"(?<![\d.])" + re.escape(n) + r"(?![\d])", text) is not None


STOP = {"the", "and", "of", "a", "an", "on", "in", "at", "to", "by", "for", "with", "s", "is", "what", "this", "means", "line", "section", "all"}


def route_tokens(route):
    return [w for w in re.findall(r"[a-z0-9]+(?:\.[0-9]+)?", _norm_text(route or "").lower()) if w not in STOP and len(w) > 1]


LOOSE = "loose"


def check_source(s, cache):
    """None when the figure is found in the file its source names, else the reason. The source's numbers must stand
    together on one line, else in one paragraph, else in one section, and that line, paragraph or section must also
    carry a word of the source's route (or its attribute when no route is named); failing that, the route must be named
    somewhere in the file (a result file about one route often names it only in its title or its own table), and
    such a figure is counted apart as matched loosely."""
    p = resolve(s["file"])
    if not p:
        return f"no file {s['file']}"
    if p.endswith(".json"):
        return None  # the reading rows' JSON sources are checked by regenerating them from the file
    if p not in cache:
        t = _norm_text(open(p).read())
        flat = lambda x: x.replace(",", "").replace("\n", " ")
        cache[p] = (flat(t), [l.replace(",", "") for l in t.split("\n")], [flat(b) for b in re.split(r"\n\s*\n", t)],
                    [flat(x) for x in re.split(r"\n(?=#)", t)])
    text, lines, blocks, sections = cache[p]
    val = s.get("value") or s.get("attribute", "")
    toks = route_tokens(s.get("route")) or route_tokens(s.get("attribute"))
    near = lambda u: not toks or any(w in u.lower() for w in toks)
    N = numbers(val)
    if not N:
        v = _norm_text(val)
        hits = [u for u in sections if v in u]
        if not hits:
            return f"text {val!r} not in {s['file']}"
        if any(near(u) for u in hits):
            return None
        return LOOSE if near(text) else f"text {val!r}: neither its section nor {s['file']} names {s.get('route')!r}"
    for level in (lines, blocks, sections):
        hits = [u for u in level if all(_has(n, u) for n in N)]
        if any(near(u) for u in hits):
            return None
    missing = [n for n in N if not _has(n, text)]
    if missing:
        return f"{val!r}: {missing} not in {s['file']}"
    if any(all(_has(n, u) for n in N) for u in sections) and near(text):
        return LOOSE
    return f"{val!r}: not together with {s.get('route') or s.get('attribute')!r} in one line, paragraph or section of {s['file']}"


def same_figure(v, N):
    """v is one of the source's numbers, rounded, or the same quantity in a unit 100 or 1,000 times apart
    (a share against a percentage, dollars a page against dollars per 1,000, MB against GB)."""
    for n in N:
        for f in (1, 100, 0.01, 1000, 0.001):
            m = n * f
            if abs(v - m) <= max(0.006, abs(m) * 0.006):
                return True
    return False


CHECKED_FIELDS = {"source": ("value", "usd_1000_list", "usd_1000_batch", "per_unit_s", "peak_gb", "pages_per_hour_per_gpu_set"),
                  "whole_process_source": ("whole_process_gb",)}


def check_section(ref):
    """A rule's "file.md §section" source (several joined by "; "): each file exists and has the section, as a
    heading ("§Verdict"), a numbered heading ("§3 claim 36" is under "## 3. ...") or a bold card label ("§Noise")."""
    for part in ref.split("; "):
        f, _, sec = part.partition(" §")
        f = f.strip()
        p = resolve(f)
        if not p:
            return f"no file {f}"
        sec = _norm_text(sec.strip())
        if not sec:
            continue
        text = _norm_text(open(p).read())
        heads = [l.lstrip("#").strip() for l in text.split("\n") if l.startswith("#")]
        first = sec.split()[0]
        if not (any(h.startswith(sec) for h in heads) or (first.isdigit() and any(h.startswith(first + ".") for h in heads))
                or f"**{sec}" in text):
            return f"no section {sec!r} in {f}"
    return None


def walk_sources(x, where, out):
    if isinstance(x, dict):
        s = x.get("source")
        if isinstance(s, dict):
            out.append((where, s, x))
        for k, v in x.items():
            if k in ("source",):
                continue
            if k.endswith("_source") and isinstance(v, dict):
                out.append((where + "/" + k, v, x))
                continue
            walk_sources(v, where + "/" + k, out)
    elif isinstance(x, list):
        for v in x:
            walk_sources(v, where, out)


def check_pair_cover(table):
    """W46.pair-matrix-cover: every reading row with per-page scores is paired with every other such row in
    ocr-pair-matrix.json, in each of its groups (the 96's kinds and hands16, the 895's strata and L1-L3)."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import ocr_pair_matrix as M
    path = os.path.join(R, "ArchiveProcessor/segbench-results/ocr-pair-matrix.json")
    m = json.load(open(path))
    want = M.coverage(M.table_routes(table))
    have = {}
    for e in m["pairs"]:
        st = M.HANDS_GROUP if e["group"] == M.HANDS_GROUP else e["set"]
        have.setdefault(st, set()).update((e["a"], e["b"]))
    bad = 0
    for st, ids in want.items():
        gone = [i for i in ids if i not in have.get(st, set()) or i not in m["routes"].get(st, [])]
        if gone:
            print(f"FAIL pair matrix: {st} has no pair entries for {', '.join(gone)} (rerun ocr_pair_matrix.py)"); bad += 1
    groups = {"owner96": ["all", *M.KINDS], M.HANDS_GROUP: [M.HANDS_GROUP]}
    for st, gs in groups.items():
        k = len(want[st])
        for g in gs:
            n = sum(1 for e in m["pairs"] if e["group"] == g and e["set"] == "owner96")
            if n != k * (k - 1) // 2:
                print(f"FAIL pair matrix: owner96/{g} holds {n} pairs, {k * (k - 1) // 2} wanted"); bad += 1
    for g in M.POOLED:
        if not any(e["group"] == g for e in m["pairs"]):
            print(f"FAIL pair matrix: no {g} group on the 895"); bad += 1
    if not bad:
        print(f"PASS pair matrix: {len(want['owner96'])} rows on the 96 ({len(want[M.HANDS_GROUP])} with hands16), "
              f"{len(want['public895'])} on the 895, each paired in every group")
    return bad


def check(table):
    bad = 0
    committed_path = os.path.join(R, OUT)
    if not os.path.isfile(committed_path):
        print(f"FAIL {OUT} is missing; run settings_routes.py")
        return 1
    committed = json.load(open(committed_path))
    fresh = build(committed.get("built"))
    if fresh != committed:
        a = json.dumps(committed, indent=1, ensure_ascii=False).splitlines()
        b = json.dumps(fresh, indent=1, ensure_ascii=False).splitlines()
        import difflib
        print(f"FAIL regenerate: {OUT} differs from what its files give now (run settings_routes.py):")
        for l in list(difflib.unified_diff(a, b, "committed", "regenerated", lineterm="", n=1))[:40]:
            print("    " + l)
        bad += 1
    else:
        print(f"PASS regenerate: {OUT} is what the result files and the stage notes give")
    ids = set()
    srcs, cache, estimates = [], {}, 0
    for st in table["stages"]:
        for r in st["routes"]:
            key = (st["id"], r["id"])
            if key in ids:
                print(f"FAIL duplicate row {key}"); bad += 1
            ids.add(key)
            missing = [k for k in ROW_KEYS if k not in r]
            if missing:
                print(f"FAIL {st['id']}/{r['id']}: missing {missing}"); bad += 1
            walk_sources(r, f"{st['id']}/{r['id']}", srcs)
            estimates += json.dumps(r).count('"estimate":')
        for rule in st.get("rules", []):
            why = check_section(rule["source"])
            if why:
                print(f"FAIL rule {st['id']}/{rule['id']}: {why}"); bad += 1
        if "kind_strata" in st and check_section(st["kind_strata"]["source"]):
            print(f"FAIL kind_strata {st['id']}: {check_section(st['kind_strata']['source'])}"); bad += 1
        if st["id"] not in table["noise"]:
            print(f"FAIL stage {st['id']} has no noise entry"); bad += 1
    for sid, n in table["noise"].items():
        why = check_section(n["source"])
        if why:
            print(f"FAIL noise {sid}: {why}"); bad += 1
    bad += check_pair_cover(table)
    bad += check_seg_pairs(table)
    shared = [r for st in table["stages"] for r in st["routes"] if r["id"] == "seg-2b-lora-k200"]
    if len(shared) == 2 and shared[0] != shared[1]:
        print("FAIL seg-2b-lora-k200 differs between notes 07 and 12 (one row shared)"); bad += 1
    for st in table["stages"]:  # W46.kit-licence-statement: the range view states each one's licence
        for r in st["routes"]:
            if r["status"] == "after-training" and not r.get("licence"):
                print(f"FAIL licence {st['id']}/{r['id']}: an after-training row states no licence"); bad += 1
    nfig = loose = 0
    for where, s, holder in srcs:
        nfig += 1
        why = check_source(s, cache)
        if why == LOOSE:
            loose += 1
        elif why:
            print(f"FAIL source {where}: {why}"); bad += 1
            continue
        if s["file"].endswith(".json"):  # regenerated from the file above
            continue
        if "derived" in holder:  # says how the stated figure becomes the value
            continue
        N = [float(n) for n in numbers(s.get("value", ""))]
        kind = "whole_process_source" if where.endswith("/whole_process_source") else "source"
        pair = "list" in s.get("attribute", "") and "batch" in s.get("attribute", "") and len(N) >= 2
        for k in CHECKED_FIELDS[kind]:
            v = holder.get(k)
            want = [N[0]] if pair and k == "usd_1000_list" else [N[1]] if pair and k == "usd_1000_batch" else N
            if isinstance(v, (int, float)) and not isinstance(v, bool) and N and not same_figure(v, want):
                print(f"FAIL value {where}: {k} {v} in the table, {s.get('value')!r} in {s['file']}"); bad += 1
    print(f"{'PASS' if not bad else 'FAIL'} sources: {nfig} figures checked against their files ({loose} found with the route named elsewhere in the file); {estimates} unmeasured estimates carried with no source; {bad} failures")
    return 1 if bad else 0


# The app's copy (owner, 2026-11-24, W49.proc-pipeline-prune-ok 3): the Processor bundles only the rows it can run or
# use, directly, through the gateway, as a model on this Mac, as a measured cascade, through the institutional import
# (reading on a cluster), as a training kit or as a built-in; every row stays in OUT, the bench's record. A row is kept
# when it is offered and built and has an app route, a built-in, a manual or kit family, or a cluster reading route, or
# when it is in APP_ALLOW: the rows the app runs by another path than `app_route` (each one's code in the comment).
APP_OUT = "ArchiveProcessor/segbench-results/settings-routes-app.json"
APP_ALLOW = {
    ("reading-copy", "rotation.vision"), ("reading-copy", "rotation.agree-else-flag"),      # RotationDetector, RotationLCNet
    ("reading-copy", "rotation.agree-else-llmsingle-gw"), ("reading-copy", "rotation.llmsingle-gw"),  # LLMRotationDetector
    ("layout", "pp-doclayoutv3"), ("layout", "doclayout-yolo-scans"), ("layout", "whole-page"),  # NewspaperLayout downloads
    ("placement", "vision-lines-aligned"), ("placement", "vision-own"), ("placement", "hand-blla-ctc"),
    ("placement", "text-page"),                                                            # TextLayerRule, HandPlacer
    ("kinds", "kind-vision-lr"),                                                           # PageKindClassifier
    ("reading", "qwen3.5-9b-mlx4"), ("reading", "qwen3-vl-8b-mlx4"),                       # LocalModelRoute picks
    ("reading", "lightonocr-3-4b-mlx8"),                 # a model on this Mac behind the gateway field; ReadQualityDisagreement
    ("reading", "gemini3.7-flash-gw"),                                                     # the remote gateway
    ("reading", "gpt-6.2-astra-chatgpt"), ("reading", "gemini4-hydrogen-app"),
    ("reading", "gemini-helium-app"),                                                      # SetupReader subscription estimates
    ("reading", "casc-1-fail"), ("reading", "casc-2-fail"), ("reading", "casc-5-fail"),    # OCRCascade, failure trigger
    ("dating", "gemini3.7-flash-oneshot-vision"), ("dating", "gemini3.7-flash-trace-neigh"),
    ("dating", "gemini3.7-flash-image"), ("dating", "gemini3.7-flash-route"),              # DateRoute's measured route
    ("dating", "qwen3-vl-8b-image-mac"), ("dating", "vision-rules-t3"),                    # DateRoute.runLocal, the rule
    ("entities", "qwen3-vl-8b-mac"), ("entities", "nltagger"), ("entities", "qwen3.6-27b"),  # EntityExtractor, LocalNameFinder
    ("training-kit", "kit-seg-lora-mac"),                                                  # SettingsSolver's kit rows
}


def app_runs(stage, r):
    """Whether the Processor can run or use the row (APP_OUT keeps it)."""
    if (stage, r["id"]) in APP_ALLOW:
        return True
    conds = r.get("conditions") or []
    if any(c.startswith(("not offered", "never offered", "not built")) for c in conds):
        return False
    return bool(r.get("app_route") or r.get("family") in ("manual", "kit") or (r.get("needs") or {}).get("built_in")
                or (r.get("family") == "cluster" and stage == "reading"))


def app_table(t):
    """OUT with only the rows the app runs, and only the pairs between them; the rest of each stage unchanged."""
    out = dict(t)
    out["app_subset"] = ("the Processor's copy: only the rows it can run or use (owner, 2026-11-24, "
                         "W49.proc-pipeline-prune-ok 3); every row is in settings-routes.json and on ArchiveOCRBench")
    stages = []
    for st in t["stages"]:
        st = dict(st)
        st["routes"] = [r for r in st["routes"] if app_runs(st["id"], r)]
        if "pairs" in st:
            kept = {r["id"] for r in st["routes"]}
            st["pairs"] = [p for p in st["pairs"] if p["a"] in kept and p["b"] in kept]
        stages.append(st)
    out["stages"] = stages
    return out


def check_app(table):
    """The app's copy is what OUT gives, a subset of it, and holds every row id the app's code names."""
    path = os.path.join(R, APP_OUT)
    if not os.path.isfile(path):
        print(f"FAIL {APP_OUT} is missing; run settings_routes.py")
        return 1
    app = json.load(open(path))
    bad = 0
    if app != app_table(table):
        print(f"FAIL {APP_OUT} is not what {OUT} gives; run settings_routes.py"); bad += 1
    full = {(st["id"], r["id"]) for st in table["stages"] for r in st["routes"]}
    have = {(st["id"], r["id"]) for st in app["stages"] for r in st["routes"]}
    named = {("reading", "apple-vision"), ("reading", "apple-fm-27"), ("entities", "nltagger"), ("entities", "none"),
             ("dating", "none"), ("segmentation", "manual"), ("segmentation", "seg-qwen3.5-2b-8bit"),
             ("training-kit", "kit-seg-lora-mac"), ("training-kit", "kit-seg-student-tags"),
             ("training-kit", "seg-2b-lora-k200"), ("segmentation", "seg-2b-lora-k200")}
    if not have <= full:
        print(f"FAIL {APP_OUT} holds rows {OUT} does not: {sorted(have - full)}"); bad += 1
    if not named <= have:
        print(f"FAIL {APP_OUT} lacks rows the app's code names: {sorted(named - have)}"); bad += 1
    if not bad:
        print(f"PASS app copy: {len(have)} of {len(full)} rows, every one the app names")
    return bad


def main():
    if "--check" in sys.argv[1:]:
        t = json.load(open(os.path.join(R, OUT)))
        sys.exit(check(t) or check_app(t))
    built = datetime.date.today().isoformat()
    path = os.path.join(R, OUT)
    if os.path.isfile(path):  # keep the date when nothing else changed, so a rebuild is a no-op
        old = json.load(open(path))
        if build(old.get("built")) == old:
            built = old["built"]
    t = build(built)
    with open(path, "w") as f:
        json.dump(t, f, indent=1, ensure_ascii=False)
        f.write("\n")
    n = sum(len(s["routes"]) for s in t["stages"])
    print(f"wrote {OUT}: {len(t['stages'])} stages, {n} rows")
    app = app_table(t)
    with open(os.path.join(R, APP_OUT), "w") as f:
        json.dump(app, f, indent=1, ensure_ascii=False)
        f.write("\n")
    print(f"wrote {APP_OUT}: {sum(len(s['routes']) for s in app['stages'])} rows the app runs")


if __name__ == "__main__":
    main()
