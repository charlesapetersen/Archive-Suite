#!/usr/bin/env python3
"""W47.wh-seg-magazine-c3-apply: the app's ChatGPT, GLM and local 2B window voters move to prompt c3.

  uv run -q --python 3.12 --with numpy --with requests python seg_magazine_c3_app.py   # options.json + options.md

Owner, 2026-12-01 walkthrough (21:51 report), call 13: switch the ChatGPT, GLM and local 2B voters to c3. c3 is c1
with rule 10 replaced by `magazine_rule.RULE10_G2`, the rewrite that made g2 from g1 (`seg_magazine_c1.prompt_text`).
No call and no refit: the voters' levels and figures in options.json stay their c1 answers, and the record says so.
The evidence is the Illustrated Review alone (seg-magazine-c1.md): GPT 5.6 Luna through the gateway and GLM 5.3 Flash
on the app's OpenRouter route; the app's ChatGPT voter is gpt-6.1-sol, the 2B was trained on c1 requests, and the box
informed the rule, so it is not held out for it.

Idempotent. Rerun it after anything that rewrites those rows from the c1 strings (options.py final-openai,
method_openrouter.py), or the app's voter check fails on the prompt id.
"""
from __future__ import annotations

import json
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

TAG = "W47.wh-seg-magazine-c3-apply"
DATE = "2026-12-02"
OWNER = "owner's call, 2026-12-01 walkthrough"
RESULTS = HERE.parent.parent / "segbench-results"
VOTERS = ("window-openai", "window-openrouter-glm-5.3-flash", "window-local-seg-2b")
EVIDENCE = ("c3 is measured only on the Illustrated Review, a magazine box that informed the rule, against c1: GPT 5.6 "
            "Luna through the Stanford gateway 69.2% to 95.2% of gaps right and 20.4% to 87.8% of pages in an exact "
            "document, and GLM-5.3 Flash on the app's OpenRouter route (Z.AI fp8) 67.1% to 93.2% and 17.7% to 83.7% "
            "(seg-magazine-c1.md). Not measured: gpt-6.1-sol, which the app's ChatGPT voter calls, and the Mac 2B, "
            "which was trained on c1 requests.")
# The chooser shows a row's figures_note under its figures (SegmentationChooser), as it does Gemini's 3.7 note.
FIGURES_NOTE = ("These figures were measured with the earlier instructions, which keep a whole magazine as one "
                "document. The approach now splits a magazine or newsletter issue by article, which has not been "
                "measured on these boxes.")


def c3(voter: str) -> str:
    """A c1 voter string with its prompt id moved to c3; any other voter unchanged."""
    if voter.split(" (")[0] in VOTERS and voter.count("prompt c1") == 1:
        return voter.replace("prompt c1", "prompt c3")
    return voter


def apply(opts: dict) -> dict:
    # W47.wh-seg-magazine-c3-refit: a row refit on c3 has c3 figures, so it gets no note.
    refit = set(opts.get("c3_refit", {}).get("rows", ()))
    for ap in opts["approaches"]:
        moved = [c3(v) for v in ap["voters"]]
        if ap["id"] in refit:
            ap["voters"] = moved
            continue
        if any(v.split(" (")[0] in VOTERS for v in moved):
            if ap.get("figures_note") not in (None, FIGURES_NOTE):
                raise SystemExit(f"{ap['id']} already carries a figures note: {ap['figures_note']}")
            ap["voters"], ap["figures_note"] = moved, FIGURES_NOTE
    left = [v for ap in opts["approaches"] for v in ap["voters"] if "prompt c1" in v]
    if left:
        raise SystemExit(f"a c1 voter is not one this item moves: {left}")
    opts["c3_switch"] = {"date": DATE, "item": TAG, "owner": OWNER, "voters": list(VOTERS), "evidence": EVIDENCE,
                         "result": "segbench-results/seg-magazine-c1.md"}
    return opts


def main() -> int:
    import options as O
    path = RESULTS / "options.json"
    opts = apply(json.loads(path.read_text()))
    path.write_text(json.dumps(opts, indent=1) + "\n")
    O.render(opts)   # options.md
    print("moved to c3:", sorted({v for ap in opts["approaches"] for v in ap["voters"] if "prompt c3" in v}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
