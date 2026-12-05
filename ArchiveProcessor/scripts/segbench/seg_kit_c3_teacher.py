"""W47.wh-seg-kit-c3 step 3: which open model is a good enough c3 teacher to relabel the Mac 2B's training windows?

  seg_kit_c3_teacher.py pack  [--out DIR]           # the candidates' c3 requests on the three locked boxes (no calls)
  colab_pack.py pack DIR; colab_cli_run.py run seg-kit-c3-teacher --gpu H100 --tag W47.wh-seg-kit-c3
  seg_kit_c3_teacher.py import --results DIR        # the Colab answers into each candidate's window cache
  seg_kit_c3_teacher.py score                       # -> segbench-results/seg-kit-c3-teacher.{json,md} (no calls)

The relabel needs about 6,000 windows (seg_kit_c3_data.py select), so the teacher has to cost nothing: GLM-5.3 Flash
on OpenRouter would be about $20 and Gemini 3.7 on the gateway about $67, both past the $7 rule. The candidates are
open models served by vLLM on Colab (the subscription's compute units, not money), keys in method_openrouter.FARMSHARE:
Qwen3.5 27B (the c1 teacher), Qwen3.6 27B and Qwen3.8 27B, all FP8 on one GPU. Not the 122B-A10B: models.sh records
it at 84.4% on segmentation, below the 27B.

THE CHECK, fixed before any answer. The boxes are seg_boxes_score's three locked boxes, whole, in method_window's
7-page windows: the Illustrated Review (the owner's article-rule rulings, 146 known gaps; Gemini 3.7 on g2, the same
rule in Gemini's prompt, 93.8%), Sasha (handwritten letters, 175 known gaps; the 27B on c1 67.4%, the shipped 2B
89.7%) and SC0122 (188; the 27B on c1 99.5%). The request is the bench's local-route request (`method_local.request`:
1024 px images, the box's cached Apple Vision text) with rule 10 swapped for c3's (`seg_magazine_c3_refit.c3_prompt`),
sent by `institutional-compute/cluster_seg.py run` (temperature 0, thinking off, one retry at twice the token limit).
Scored with seg_boxes_score.box_record (known gaps, the owner's unsure gaps out) and kit_gate.documents (pages exact).
A candidate is fit to relabel when, on the Illustrated Review and on Sasha each, its gap accuracy is at least the
shipped 2B's (72.6% and 89.7%): a teacher worse than the student it teaches on the rule's own box, or on handwriting,
would teach it errors. The best fit candidate by pooled gap accuracy over the three boxes is the teacher. If none is
fit, the relabel waits and the question goes to the owner.
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import shutil
import sys
import time

import data
import seg_boxes_score as SB

HERE = Path(__file__).resolve().parent
TAG = "W47.wh-seg-kit-c3"
CANDIDATES = ("colab-qwen3.5-27b-c3", "colab-qwen3.6-27b-c3", "colab-qwen3.8-27b-c3")
# per candidate: served context, request concurrency and extra `vllm serve` flags (models.sh's segmentation serving)
VLLM = {k: {"max_model_len": 32768, "concurrency": 16, "args": ["--gpu-memory-utilization", "0.90"]} for k in CANDIDATES}
BOXES = SB.BOXES
PACK = Path.home() / "Library/Caches/ArchiveSuiteRehearsal" / TAG / "seg-kit-c3-teacher"
BAR = {"IllustratedReview": 0.726, "Sasha": 0.897}   # the shipped 2B's gap accuracy (seg-boxes-score-local.md)
RESULTS = SB.RESULTS


@contextmanager
def c3_requests():
    """method_local.request (which method_openrouter's judge and cache keys use) on c3 while inside."""
    SB._mods()
    import method_local as L
    from seg_magazine_c3_refit import c3_prompt
    orig = L.request

    def request(col, a, b):
        prompt, thumbs, nums = orig(col, a, b)
        return c3_prompt(prompt), thumbs, nums
    L.request = request
    try:
        yield L
    finally:
        L.request = orig


def windows():
    """[(col, a, b)] every window of the three boxes."""
    import method_window as W
    return [(c, a, b) for n in BOXES for c in [data.load(n, with_exif=False)] for a, b in W.windows(len(c.pages))]


def support_modules():
    """The bench modules cluster_seg.py imports, as paths relative to segbench (copied into the pack)."""
    sys.path.insert(0, str(HERE / "institutional-compute"))
    import cluster_seg  # noqa: F401
    out = set()
    for m in list(sys.modules.values()):
        f = getattr(m, "__file__", None)
        if f and Path(f).resolve().is_relative_to(HERE) and "site-packages" not in f:
            out.add(Path(f).resolve().relative_to(HERE))
    return sorted(out)


def cmd_pack(a):
    import method_openrouter as R
    out = a.out
    if out.exists():
        raise SystemExit(f"{out} exists; pick a new path")
    tmp = out.with_name(out.name + ".tmp")
    if tmp.exists():
        raise SystemExit(f"{tmp} exists from an interrupted pack; move it to the Trash first")
    with c3_requests() as L:
        reqs = [(col.name, L.request(col, lo, hi)) for col, lo, hi in windows()]
        print(f"{len(reqs)} c3 requests built", flush=True)
    pages = set()
    for box, (prompt, thumbs, nums) in reqs:   # one image set: every candidate is sent the same 1024 px JPEGs
        for n, t in zip(nums, thumbs):
            if (box, n) not in pages:
                p = tmp / "images" / box / f"{n}.jpg"
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(R.image_jpeg(t, L.MAX_SIDE))
                pages.add((box, n))
    cands = []
    for key in CANDIDATES:
        if R.side_of(key) != L.MAX_SIDE:
            raise SystemExit(f"{key} is not sent {L.MAX_SIDE} px images")
        d = tmp / key
        d.mkdir()
        rows = [{"box": box, "window": nums, "cache_key": R.cache_key(key, prompt, thumbs), "prompt": prompt}
                for box, (prompt, thumbs, nums) in reqs]
        (d / "windows.jsonl").write_text("".join(json.dumps(w) + "\n" for w in rows))
        (d / "pack.json").write_text(json.dumps({
            "key": key, "model": R.entry(key)[0], "side": R.side_of(key), "max_tokens": R.MAX_TOKENS,
            "prompt_version": R.PROMPT_VERSION, "prompt_id": "c3", "boxes": list(BOXES), "pages": len(pages),
            "windows": len(rows), "made": time.strftime("%Y-%m-%dT%H:%M:%S")}, indent=1))
        cands.append({"key": key, "model": R.entry(key)[0], **VLLM[key]})
    for rel in support_modules():
        dst = tmp / "segbench" / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(HERE / rel, dst)
    (tmp / "pack-type.json").write_text(json.dumps({"pack_type": "vllm-seg", "tag": TAG, "candidates": cands},
                                                   indent=1) + "\n")
    tmp.rename(out)
    print(f"{len(reqs)} windows x {len(cands)} candidates -> {out}")


def cmd_import(a):
    import method_openrouter as R
    sys.path.insert(0, str(HERE / "institutional-compute"))
    from cluster_seg import answer_lines
    with c3_requests() as L:
        reqs = [L.request(col, lo, hi) for col, lo, hi in windows()]
    for key in CANDIDATES:
        path = a.results / key / "answers.jsonl"
        if not path.exists():
            print(f"{key}: no answers")
            continue
        want = {R.cache_key(key, p, t): nums for p, t, nums in reqs}
        last = {}
        for r in answer_lines(path):
            if r["cache_key"] not in want:
                raise SystemExit(f"{key}: an answer for a request this checkout no longer makes ({r['window']})")
            last[r["cache_key"]] = r
        for k, r in last.items():
            R.cache(key).put(k, {"status": r["status"], "result": r.get("result", ""), "model": R.entry(key)[0],
                                 "provider": R.entry(key)[2]})
        print(f"{key}: {len(last)} of {len(want)} windows imported "
              f"({sum(r['status'] == 'ok' for r in last.values())} ok)")


def fit(rows):
    """{candidate: fit} by the rule fixed above."""
    by = {}
    for r in rows:
        by.setdefault(r["route"], {})[r["box"]] = r
    return {k: all(b in v and v[b]["gap accuracy"] >= bar for b, bar in BAR.items()) for k, v in by.items()}


def score_box(col, judges):
    """Apply the locked-box scorer and return aggregate rows plus paired document records."""
    import kit_gate as K
    rec = SB.box_record(col, judges)
    docs = K.documents(rec)
    pages = sum(d["exact_pages"] for d in docs)
    rows = []
    for key, model in rec["models"].items():
        calls = [(model["gaps"][i][0], g["truth"]) for i, g in enumerate(rec["gaps"])]
        right = sum(c == t for c, t in calls)
        rows.append({"route": key, "box": col.name, "known gaps": len(calls),
                     "right": right, "gap accuracy": right / len(calls),
                     "false splits": sum(c == "new" and t == "continue" for c, t in calls),
                     "false merges": sum(c == "continue" and t == "new" for c, t in calls),
                     "pages exact": sum(d["exact_pages"] for d in docs if d["m"][key][0]) / pages,
                     "failed windows": rec["failed_windows"][key]})
    return rows, docs


def cmd_score(a):
    import method_openrouter as R
    with c3_requests():
        js = {k: R.judge(k) for k in CANDIDATES}
        observed = []
        for b in BOXES:
            col = data.load(b, with_exif=False)
            missing = {k: sum(j(col, lo, hi) is None for c, lo, hi in windows() if c.name == b) for k, j in js.items()}
            use = {k: j for k, j in js.items() if missing[k] == 0}
            if not use:
                continue
            rows, _ = score_box(col, use)
            observed.extend(rows)
    f = fit(observed)
    pooled = {k: sum(r["right"] for r in observed if r["route"] == k) /
              max(1, sum(r["known gaps"] for r in observed if r["route"] == k)) for k in f}
    chosen = max((k for k in f if f[k]), key=lambda k: pooled[k], default=None)
    out = {"tag": TAG, "observed": observed, "fit": f, "pooled": pooled, "teacher": chosen, "bar": BAR}
    (RESULTS / "seg-kit-c3-teacher.json").write_text(json.dumps(out, indent=1) + "\n")
    (RESULTS / "seg-kit-c3-teacher.md").write_text(render(out))
    print(render(out))


def render(out):
    import method_openrouter as R
    lines = ["# W47.wh-seg-kit-c3 — the c3 teacher check on the three locked boxes", "",
             "Generated by `ArchiveProcessor/scripts/segbench/seg_kit_c3_teacher.py score` from cached Colab answers "
             "(no calls). The rule, fixed before any answer, is in that file's header.", "",
             "| candidate | box | known gaps | gap accuracy | false splits | false merges | pages exact | failed windows |",
             "|---|---|---:|---:|---:|---:|---:|---:|"]
    for r in out["observed"]:
        lines.append(f"| {R.entry(r['route'])[1]} | {r['box']} | {r['known gaps']} | {r['gap accuracy']:.1%} | "
                     f"{r['false splits']} | {r['false merges']} | {r['pages exact']:.1%} | {r['failed windows']} |")
    lines += ["", "Bar (the shipped 2B's gap accuracy): " + ", ".join(f"{b} {v:.1%}" for b, v in out["bar"].items()),
              "", "| candidate | pooled gap accuracy | fit |", "|---|---:|---|"]
    for k, ok in out["fit"].items():
        lines.append(f"| {R.entry(k)[1]} | {out['pooled'][k]:.1%} | {'yes' if ok else 'no'} |")
    lines += ["", f"Teacher: **{R.entry(out['teacher'])[1] if out['teacher'] else 'none fit; the relabel waits'}**",
              ""]
    return "\n".join(lines)


def main():
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(required=True)
    p = sub.add_parser("pack")
    p.add_argument("--out", type=Path, default=PACK)
    p.set_defaults(command=cmd_pack)
    q = sub.add_parser("import")
    q.add_argument("--results", type=Path, required=True)
    q.set_defaults(command=cmd_import)
    s = sub.add_parser("score")
    s.set_defaults(command=cmd_score)
    a = cli.parse_args()
    a.command(a)


if __name__ == "__main__":
    main()
