#!/usr/bin/env python3
"""W52.proc-mac-item-fields-peak-tradeoff: what Qwen3-VL 8B's item fields lose when the on-Mac image request is
made smaller to lower the tagging worker's ~10 GB peak (W50.beta2-proc-r5-interactive-memory-followup).

    heavy-run.py run -- <lab venv>/bin/python item_fields_peak.py pages      # remake the upload copies if the cache was cleared
    heavy-run.py run -- <lab venv>/bin/python item_fields_peak.py run --arm side1024|pages6 [--limit N]
    python3 item_fields_peak.py score        # the three arms on the owner-checked and drafted truth (JSON)

The arms, each against the shipped request (item_fields_mac's `image` readings: the capped pages' images at 1280 px
on the long side, the first 8 and last 2 pages, with their Vision text):
- side1024: the same pages at 1024 px. Every document is read again.
- pages6: 1280 px, the first 4 and last 2 pages, images and text alike (the app caps both together,
  ItemFieldExtractor.readImageFields), the prompt's opening saying so. Only the documents over six pages change;
  the rest take the shipped reading.

Everything else is item_fields_mac's image run word for word: model, prompt, temperature 0, thinking off, its token
cap. $0: nothing leaves the Mac. Readings stay in the bench cache (the owner's material); the report has counts only.
"""
from __future__ import annotations

import argparse
import collections
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import item_fields as IF  # noqa: E402
import item_fields_mac as IFM  # noqa: E402
import item_fields_retruth as IR  # noqa: E402

MODEL = "qwen3-vl-8b"
ARMS = {"side1024": (1024, IR.HEAD_PAGES, IR.TAIL_PAGES), "pages6": (IFM.IMAGE_SIDE, 4, 2)}
SHIPPED = (IFM.IMAGE_SIDE, IR.HEAD_PAGES, IR.TAIL_PAGES)
OUT = os.path.join(IFM.CACHE, "peak-tradeoff")
RUNS = {**ARMS, "repro": SHIPPED}   # repro: the shipped request again on remade images, compared with its readings


def capped(pages, head, tail):
    return list(pages) if len(pages) <= head + tail else list(pages[:head]) + list(pages[-tail:])


def changes(d, arm):
    _side, head, tail = RUNS[arm]
    return arm in ("side1024", "repro") or len(d["pages"]) > head + tail


def prompt_of(d, arm):
    side, head, tail = RUNS[arm]
    if (head, tail) == SHIPPED[1:]:
        return IFM.prompt_of(d, "image")
    ps = capped(d["pages"], head, tail)
    n = len(d["pages"])
    idx = {p: i + 1 for i, p in enumerate(d["pages"])}
    text = "\n\n".join(f"[page {idx[p]} of {n}]\n{IR.page_text(p).strip()}" for p in ps)
    opening = IFM.IMAGE_OPENING.replace(f"the first {IR.HEAD_PAGES} and the last {IR.TAIL_PAGES}",
                                        f"the first {head} and the last {tail}")
    assert opening != IFM.IMAGE_OPENING
    return IR.PROMPT.replace(IFM.IMAGE_OPENING, opening).replace("{text}", text[:IR.TEXT_CAP])


def reading_path(arm, doc_id):
    return os.path.join(OUT, arm, doc_id + ".json")


def image_at(p, side):
    if side == IFM.IMAGE_SIDE:
        return IFM.shrink(p)
    out = os.path.join(OUT, f"img{side}", IFM.key(p) + ".jpg")
    if not os.path.exists(out):
        os.makedirs(os.path.dirname(out), exist_ok=True)
        from PIL import Image
        im = Image.open(IR.send_path(p))
        im.thumbnail((side, side))
        im.convert("RGB").save(out + ".tmp.jpg", quality=90)
        os.replace(out + ".tmp.jpg", out)
    return out


def cmd_pages(a):
    """Remake the upload copies the shipped readings were drawn from (the bench cache had been cleared), exactly as
    item_fields_retruth.cmd_pages made them: the full upright image (ocr_truth.extract, read-only on the corpus),
    cut to SEND_SIDE at JPEG quality 85, the full image deleted. Vision is not run again: the shipped text is kept.
    A page whose turn differs from the one recorded in pages.json stops the run."""
    import corpus_pairs as CP
    import corpus_survey as CS
    import ocr_truth as OT
    from concurrent.futures import ThreadPoolExecutor
    from pathlib import Path
    from PIL import Image
    pair = {pdf: j for pdf, j, _m, _t in CP.read_pairs()}
    metas = json.load(open(os.path.join(IR.CACHE, "pages.json"), encoding="utf-8"))
    for sub in ("full", "send"):
        os.makedirs(os.path.join(IR.CACHE, sub), exist_ok=True)
    want = list(dict.fromkeys(p for d in IR.load_docs() for p in IR.capped(d["pages"])))
    todo = [p for p in want if not os.path.exists(IR.send_path(p))]
    print(f"{len(todo)} of {len(want)} upload copies to make", flush=True)

    def one(p):
        m, out = metas[p], Path(IR.full_path(p))
        if m.get("source") == "original":
            got = OT.extract("original", Path(CP.JPEGS) / pair[p], out, Path(CS.CORPUS) / p)
        else:
            got = OT.extract("pdf", Path(CS.CORPUS) / p, out)
        if got.get("rotated", 0) != m.get("rotated", 0):
            raise SystemExit(f"{p}: turned {got.get('rotated')}, recorded {m.get('rotated')}")
        with Image.open(out) as im:
            im.thumbnail((IR.SEND_SIDE, IR.SEND_SIDE))
            im.save(IR.send_path(p), "JPEG", quality=85)
        os.remove(out)
        return p

    with ThreadPoolExecutor(4) as ex:
        for k, _p in enumerate(ex.map(one, todo), 1):
            if k % 50 == 0:
                print(f"[{k}/{len(todo)}]", flush=True)
    print("done", flush=True)


def cmd_run(a):
    import model_store
    model_store.use()
    os.environ["HF_HUB_OFFLINE"] = "1"
    side, head, tail = RUNS[a.arm]
    docs = [d for d in IR.load_docs() if changes(d, a.arm)]
    todo = [d for d in docs if not os.path.exists(reading_path(a.arm, d["id"]))]
    assert all(IR.ready(d) for d in todo)
    todo = todo[: a.limit or None]
    print(f"{a.arm}: {len(todo)} of {len(docs)} documents to read", flush=True)
    if not todo:
        return
    import mlx.core as mx
    from mlx_vlm import load, stream_generate
    from mlx_vlm.prompt_utils import apply_chat_template
    mx.set_cache_limit(256 * 2**20)
    model, processor = load(IF.local_snapshot(IFM.MODELS[MODEL][0]))
    for k, d in enumerate(todo, 1):
        imgs = [image_at(p, side) for p in capped(d["pages"], head, tail)]
        prompt = prompt_of(d, a.arm)
        try:
            chat = apply_chat_template(processor, model.config, prompt, num_images=len(imgs), enable_thinking=False)
        except TypeError:
            chat = apply_chat_template(processor, model.config, prompt, num_images=len(imgs))
        mx.reset_peak_memory()
        start, text, last = time.time(), [], None
        for r in stream_generate(model, processor, chat, max_tokens=IFM.MAX_TOKENS, temperature=0.0, image=imgs):
            text.append(r.text)
            last = r
        rec = {"id": d["id"], "raw": "".join(text), "wall_s": round(time.time() - start, 2), "images": len(imgs),
               "tokens": [getattr(last, "prompt_tokens", 0), getattr(last, "generation_tokens", 0)],
               "peak_gb": round(mx.get_peak_memory() / 2**30, 2), "model": IFM.MODELS[MODEL][0],
               "image_side": side, "pages": [head, tail], "max_tokens": IFM.MAX_TOKENS}
        IFM.save(reading_path(a.arm, d["id"]), rec)
        print(f"[{k}/{len(todo)}] {d['id']} {rec['wall_s']}s {len(imgs)} img {rec['tokens']} "
              f"{'ok' if IF.parse(rec['raw']) is not None else 'UNPARSED'}", flush=True)
        mx.clear_cache()


def arm_readings(arm, ids):
    """{doc id: parsed reading or None}: the arm's own reading where it changes the request, else the shipped one."""
    out = {}
    for i in ids:
        p = reading_path(arm, i) if arm != "shipped" else None
        if p is None or not os.path.exists(p):
            out[i] = IFM.reading(MODEL, "image", i)
            continue
        r, _how = IFM.parse_reply(json.load(open(p, encoding="utf-8"))["raw"])
        out[i] = r if r is not None else {f: None for f in IF.FIELDS}
    return out


def cmd_score(a):
    import item_fields_score as S
    rows, docs, key, answers, fixes = S.load()
    frows, _chk = S.fold(rows, key, answers, fixes)
    skip = {x["doc"] for x in json.load(open(S.RETRUTH_JSON, encoding="utf-8"))["counts"]["sideways"]}
    ids = [r["id"] for r in rows]
    by_doc = {d["id"]: d for d in IR.load_docs()}
    P = {}
    for arm in ("shipped", *ARMS):
        P[arm] = {i: ({f: S.norm(f, v.get(f)) for f in IF.FIELDS} if v else v)
                  for i, v in arm_readings(arm, ids).items()}
    out = {"fields": {}, "runs": {}, "paired": {}}
    for arm in P:
        for which in ("owner", "drafted"):
            for f in IF.FIELDS:
                s = IF.score(S.pairs(arm, False, P[arm], frows, f, which, skip), f)
                out["fields"][f"{arm}|{which}|{f}"] = s
    for arm in ARMS:
        changed = {i for i in ids if i in by_doc and changes(by_doc[i], arm)}
        for which in ("owner", "drafted"):
            for f in IF.FIELDS:
                c = collections.Counter()
                for t in frows:
                    i = t["id"]
                    if i not in changed or i in skip or f in t["unknown"]:
                        continue
                    if P["shipped"].get(i) is None or P[arm].get(i) is None:
                        continue
                    ks = IF.SCOPE[f]
                    if ks is not None and t["label"]["kind"] not in ks:
                        continue
                    how = t["owner"].get(f)
                    if which == "owner" and not how:
                        continue
                    tv = t["label"][f]

                    def right(p):
                        pv = p.get(f)
                        if not IF.filled(f, pv):
                            return not IF.filled(f, tv)
                        return IF.filled(f, tv) and IF.field_match(f, pv, tv, "ed2")
                    ra, rb = right(P["shipped"][i]), right(P[arm][i])
                    c["both" if ra and rb else "only shipped" if ra else "only arm" if rb else "neither"] += 1
                out["paired"][f"{arm}|{which}|{f}"] = dict(c)
        got = [json.load(open(reading_path(arm, i), encoding="utf-8")) for i in sorted(changed)
               if os.path.exists(reading_path(arm, i))]
        base = [json.load(open(IFM.reading_path(MODEL, "image", r["id"]), encoding="utf-8")) for r in got]
        out["runs"][arm] = {
            "docs": len(got), "of": len(changed),
            "unparsed": sum(IFM.parse_reply(r["raw"])[1] == "unparsed" for r in got),
            "median_s": IFM.median([r["wall_s"] for r in got]),
            "shipped_median_s": IFM.median([r["wall_s"] for r in base]),
            "median_prompt_tokens": IFM.median([r["tokens"][0] for r in got]),
            "shipped_median_prompt_tokens": IFM.median([r["tokens"][0] for r in base]),
            "max_prompt_tokens": max((r["tokens"][0] for r in got), default=None),
            "shipped_max_prompt_tokens": max((r["tokens"][0] for r in base), default=None),
            "peak_gb": max((r["peak_gb"] for r in got), default=None),
            "shipped_peak_gb": max((r.get("peak_gb") or 0 for r in base), default=None),
            "at_max_tokens": sum(r["tokens"][1] >= IFM.MAX_TOKENS for r in got)}
    print(json.dumps(out, indent=1, sort_keys=True))


def cmd_repro(a):
    """How many `repro` replies match the shipped readings: byte for byte, and on every scored field."""
    out = collections.Counter()
    for f in sorted(os.listdir(os.path.join(OUT, "repro"))):
        r = json.load(open(os.path.join(OUT, "repro", f), encoding="utf-8"))
        s = json.load(open(IFM.reading_path(MODEL, "image", r["id"]), encoding="utf-8"))
        out["docs"] += 1
        out["same_bytes"] += r["raw"] == s["raw"]
        a_, b_ = IFM.parse_reply(r["raw"])[0] or {}, IFM.parse_reply(s["raw"])[0] or {}
        out["same_fields"] += all(a_.get(k) == b_.get(k) for k in IF.FIELDS)
        out["same_prompt_tokens"] += r["tokens"][0] == s["tokens"][0]
    print(json.dumps(out))


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run")
    r.add_argument("--arm", choices=RUNS, required=True)
    r.add_argument("--limit", type=int)
    sub.add_parser("score")
    sub.add_parser("pages")
    sub.add_parser("repro")
    a = ap.parse_args()
    {"run": cmd_run, "score": cmd_score, "pages": cmd_pages, "repro": cmd_repro}[a.cmd](a)


if __name__ == "__main__":
    main()
