#!/usr/bin/env python3
"""W46.model-sweep-owner-gemini: the sweep's two owner-page Gemini 3.8 Flash comparisons as a Colab pack.

Owner, 2026-12-02 walkthrough: the 179 frozen dating image requests and the 61 held-out rotation escalations go to
Gemini 3.8 Flash on the owner's Google AI Ultra subscription (Colab's built-in Gemini, `google.colab.ai`), not
OpenRouter and no API key, so no money is spent (OWNER_AUTHORIZATIONS.md, "November model-sweep Gemini comparisons").
No engine session drives Colab: this script stages the pack on the Mac, the owner's session runs
`run_gemini_ultra.ipynb`, and `fetch` verifies the returned replies against the frozen request identities.

    python3 colab/gemini_ultra_pack.py pack              # build + stage the pack ($0, offline; lab venv for numpy)
    python3 colab/gemini_ultra_pack.py verify DIR        # check a downloaded results folder ($0)
    python3 colab/gemini_ultra_pack.py fetch DIR         # verify, copy no-clobber into artifacts, release the item
    python3 colab/gemini_ultra_pack.py import            # replies -> the dating and rotation caches for scoring

The request bodies are model_sweep_relay's frozen OpenAI-form bodies, byte for byte: the same images, prompts and
settings as the Gemini 3.7 arms, so the scorers compare reader against reader. Each keeps its relay identity
(`model_sweep_relay.request_identity`). The notebook substitutes the model name Colab lists and records the
revision that answered and any parameter Colab refused.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SEGBENCH = HERE.parent
REPO = HERE.parents[3]
PACK_NAME = "model-sweep-gemini-ultra-20261202"
TAG = "W46.model-sweep-owner-gemini"
STAGING = Path.home() / "Library" / "Application Support" / "Archive Suite" / "ArchiveSuite-Colab"
ARTIFACTS = Path(os.environ.get("AGENT_STATE", Path.home() / ".local/state/archive-autonomous")) / "artifacts"
ARMS = {"dating": 179, "rotation": 61}
LABELS = "ABCD"
ORDERINGS = ([0, 90, 180, 270], [90, 270, 0, 180], [180, 0, 270, 90])   # rotation_routes.ORDERINGS (a test checks)
# Where `import` puts the replies for the scorers (date_route_pipeline, rotation_routes held-out set).
DATING_DIR = "image-38-ultra"
ROTATION_ANSWERS = "gw38u-order0"


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def fingerprint(value) -> str:
    return sha(json.dumps(value, sort_keys=True).encode())


def build_rows():
    """The frozen requests, from model_sweep_relay's own generators (which check the selections are unchanged)."""
    sys.path.insert(0, str(SEGBENCH))
    import model_sweep_relay as relay
    model = relay.ARMS["dating"][0]
    assert relay.ARMS["rotation"][0] == model == "gemini-3.8-flash"
    gens = {"dating": relay.dating_requests(model), "rotation": relay.rotation_requests(model)}
    for arm, jobs in gens.items():
        for job, body in jobs:
            yield {"arm": arm, "job": job, "identity": relay.request_identity(arm, job, body), "body": body}


def summarise(rows) -> dict:
    arms = {}
    for arm in ARMS:
        ids = [r["identity"] for r in rows if r["arm"] == arm]
        arms[arm] = {"requests": len(ids), "request_set_sha256": fingerprint(ids)}
    return arms


def check_rows(rows) -> None:
    ids = [r["identity"] for r in rows]
    if len(set(ids)) != len(ids):
        raise ValueError("duplicate request identity")
    for arm, n in ARMS.items():
        got = [r for r in rows if r["arm"] == arm]
        if len(got) != n:
            raise ValueError(f"{arm}: {len(got)} requests, expected {n}")
        for r in got:
            parts = r["body"]["messages"][0]["content"]
            images = sum(p["type"] == "image_url" for p in parts)
            if images < 1 or (arm == "rotation" and images != 4):
                raise ValueError(f"{arm}: request has unexpected image count")


def write_pack(rows, dest: Path) -> dict:
    check_rows(rows)
    if dest.exists():
        raise SystemExit(f"{dest} exists; a staged pack is never overwritten")
    tmp = dest.with_name(dest.name + ".partial")
    if tmp.exists():
        shutil.rmtree(tmp)
    tmp.mkdir(parents=True)
    lines = [json.dumps(r, sort_keys=True) for r in rows]
    data = ("\n".join(lines) + "\n").encode()
    (tmp / "requests.jsonl").write_bytes(data)
    manifest = {"pack": dest.name, "item": TAG, "model_wanted": "gemini-3.8-flash", "route": "google.colab.ai",
                "requests_sha256": sha(data), "arms": summarise(rows)}
    (tmp / "manifest.json").write_text(json.dumps(manifest, indent=1) + "\n")
    shutil.copy2(HERE / "run_gemini_ultra.ipynb", tmp / "run_gemini_ultra.ipynb")
    tmp.rename(dest)
    return manifest


def load_pack(pack: Path):
    data = (pack / "requests.jsonl").read_bytes()
    manifest = json.loads((pack / "manifest.json").read_text())
    if sha(data) != manifest["requests_sha256"]:
        raise ValueError("requests.jsonl does not match its manifest")
    rows = [json.loads(x) for x in data.decode().splitlines()]
    if summarise(rows) != manifest["arms"]:
        raise ValueError("pack request sets do not match the manifest")
    return manifest, {r["identity"]: r for r in rows}


def rotation_found(row, text):
    """The app's parse (rotation_routes.ask_gateway): the reply's first character, upper-cased, names a label."""
    order = ORDERINGS[row["job"][2]]
    t = (text or "").strip()
    return order[LABELS.index(t[0].upper())] if t and t[0].upper() in LABELS else None


def verify(results: Path, pack: Path) -> dict:
    """Every saved reply names a frozen request; one model revision answered; the probe passed."""
    manifest, rows = load_pack(pack)
    probe = json.loads((results / "probe.json").read_text())
    if probe.get("status") not in ("pilot-ok", "complete"):
        raise ValueError(f"probe status {probe.get('status')!r}")
    got = {arm: {} for arm in ARMS}
    for arm in ARMS:
        for f in sorted((results / arm).glob("*.json")) if (results / arm).is_dir() else []:
            rec = json.loads(f.read_text())
            row = rows.get(rec.get("identity"))
            if row is None or row["arm"] != arm or f.stem != rec["identity"]:
                raise ValueError(f"{f.name}: reply does not match a frozen {arm} request")
            if rec.get("body_sha256") != fingerprint(row["body"]):
                raise ValueError(f"{f.name}: reply was made from a different request body")
            got[arm][rec["identity"]] = rec
    every = [r for a in got.values() for r in a.values()]
    revisions = sorted({r.get("model_answered") or "unreported" for r in every})
    dropped = {arm: sorted({json.dumps(r.get("dropped_params") or []) for r in got[arm].values()}) for arm in ARMS}
    missing = {arm: ARMS[arm] - len(got[arm]) for arm in ARMS}
    problems = [f"{arm}: {n} replies missing" for arm, n in missing.items() if n]
    problems += [f"{arm}: replies made with different dropped settings {d}" for arm, d in dropped.items() if len(d) > 1]
    for field in ("route", "model"):
        seen = sorted({str(r.get(field)) for r in every})
        if len(seen) > 1 or (every and seen[0] != str(probe.get(field))):
            problems.append(f"{field} differs across replies or from the probe: {seen}")
    if len(revisions) > 1:
        problems.append(f"more than one model revision answered: {revisions}")
    if any(r.get("finish") not in ("stop", "STOP") for r in every):
        problems.append(f"{sum(r.get('finish') not in ('stop', 'STOP') for r in every)} replies did not finish "
                        "normally (cut off or unreported): the scorer counts them, check before scoring")
    return {"pack": manifest["pack"], "model_requested": probe.get("model"), "revisions": revisions,
            "dropped_params": {arm: [json.loads(x) for x in d] for arm, d in dropped.items()},
            "route": probe.get("route"), "saved": {arm: len(got[arm]) for arm in ARMS},
            "answered": {arm: sum(bool(r.get("text")) for r in got[arm].values()) for arm in ARMS},
            "missing": missing, "problems": problems}


def copy_no_clobber(src: Path, dst: Path):
    copied, conflicts = 0, []
    for p in src.rglob("*"):
        if not p.is_file():
            continue
        target = dst / p.relative_to(src)
        if target.exists():
            if sha(p.read_bytes()) != sha(target.read_bytes()):
                conflicts.append(str(p.relative_to(src)))
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(p, target)
        copied += 1
    return copied, conflicts


def import_replies(results: Path, pack: Path, dating_cache: Path, rotation_answers: Path) -> dict:
    """Write the replies where the scorers read them: date_route_pipeline's call38 reply shape per document, and a
    rotation_routes answer file for the held-out set. Existing files are left alone."""
    _, rows = load_pack(pack)
    n = {"dating": 0, "rotation": 0}
    lines = []
    have = set()
    if rotation_answers.exists():
        have = {(r["id"], r["turn"]) for r in map(json.loads, rotation_answers.read_text().splitlines())}
    for arm in ARMS:
        for f in sorted((results / arm).glob("*.json")):
            rec = json.loads(f.read_text())
            row = rows[rec["identity"]]
            if not rec.get("text"):
                continue
            if arm == "dating":
                doc = row["job"][1]
                dest = dating_cache / (doc.replace(":", "_") + ".json")
                if dest.exists():
                    continue
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_text(json.dumps({"id": "image|" + doc, "text": rec["text"], "finish": rec.get("finish"),
                                            "seconds": rec.get("seconds"), "tokens": rec.get("tokens"),
                                            "model": rec.get("model_answered") or rec.get("model")},
                                           ensure_ascii=False, indent=1))
            else:
                page, turn, order_i = row["job"]
                if (page, turn) in have:
                    continue
                lines.append(json.dumps({"id": page, "turn": turn, "order": order_i, "reply": rec["text"].strip()[:40],
                                         "found": rotation_found(row, rec["text"]), "seconds": rec.get("seconds"),
                                         "cost": 0.0, "model": rec.get("model_answered")}))
            n[arm] += 1
    if lines:
        rotation_answers.parent.mkdir(parents=True, exist_ok=True)
        with rotation_answers.open("a") as fh:
            fh.write("\n".join(lines) + "\n")
    return n


def cmd_pack(a):
    rows = list(build_rows())
    m = write_pack(rows, Path(a.dest) / "packs" / PACK_NAME)
    print(json.dumps(m, indent=1))
    print(f"staged {Path(a.dest) / 'packs' / PACK_NAME}")


def cmd_verify(a):
    print(json.dumps(verify(Path(a.results), Path(a.pack)), indent=1))


def cmd_fetch(a):
    if os.environ.get("ARCHIVE_UNATTENDED") == "1":
        raise SystemExit("Refused under ARCHIVE_UNATTENDED=1: the owner's session fetches Colab results")
    src = Path(a.results).expanduser().resolve()
    v = verify(src, Path(a.pack))
    print(json.dumps(v, indent=1))
    blocking = [p for p in v["problems"] if "did not finish" not in p]
    if blocking:
        raise SystemExit("not released: " + "; ".join(blocking) + " (rerun the notebook's full cell, or report)")
    dst = ARTIFACTS / PACK_NAME
    copied, conflicts = copy_no_clobber(src, dst)
    if conflicts:
        raise SystemExit(f"blocked: {len(conflicts)} differing files already exist (first 5: {conflicts[:5]})")
    print(f"copied {copied} new files into {dst}")
    if not a.no_release:
        plan = REPO / ".maintenance" / "AUTONOMOUS_PLAN.md"
        subprocess.run(["bash", str(REPO / "ops/autonomous/plan-edit.sh"), str(plan), "release", TAG,
                        f"Colab Gemini results in {dst}"], check=True)


def cmd_import(a):
    sys.path.insert(0, str(SEGBENCH))
    import date_route_pipeline as dating
    import rotation_routes as rotation
    rotation.use_set("heldout")
    answers = rotation.ANSWERS / (rotation.answer_name(ROTATION_ANSWERS) + ".jsonl")
    print(json.dumps(import_replies(Path(a.results), Path(a.pack), dating.CACHE / DATING_DIR, answers)))


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("pack"); p.add_argument("--dest", default=str(STAGING)); p.set_defaults(func=cmd_pack)
    staged = str(STAGING / "packs" / PACK_NAME)
    for name, func in (("verify", cmd_verify), ("fetch", cmd_fetch), ("import", cmd_import)):
        p = sub.add_parser(name)
        p.add_argument("results", nargs="?", default=str(ARTIFACTS / PACK_NAME))
        p.add_argument("--pack", default=staged)
        if name == "fetch":
            p.add_argument("--no-release", action="store_true")
        p.set_defaults(func=func)
    a = ap.parse_args(argv)
    a.func(a)


if __name__ == "__main__":
    main()
