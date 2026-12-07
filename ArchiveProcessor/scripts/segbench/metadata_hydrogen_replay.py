#!/usr/bin/env python3
"""Replay cached lead-panel replies; print only aggregate data."""
import json
from pathlib import Path
import subprocess
import tempfile

import metadata_gateway_replay as replay
import metadata_gateway_score as score


def main():
    source = replay.ROOT
    docs = replay.panel()
    gateway = {r["id"]: r for r in replay.read(source / "results.json")}
    cached = {(a["stage"], a["id"]): a for a in replay.prior_attempts()}
    arms = ("lead-gemini-4-hydrogen-image", "lead-gemini-3.8-flash-image")

    with tempfile.TemporaryDirectory(prefix="w52-hydrogen-replay-") as scratch:
        replay.ROOT = Path(scratch)
        replay.build()
        results = {}
        for arm in arms:
            answers = {}
            for doc in docs:
                ident = doc["id"]
                rec = replay.read(replay.M.CACHE / "replies" / arm / f"{ident}.json")
                _, _, expected = replay.Lead.identity(doc, arm)
                if any(rec["meta"].get(k) != expected[k] for k in ("prompt_sha256", "route", "model", "images", "effort")):
                    raise SystemExit(f"{arm} cached request identity mismatch")
                answers[ident] = {"unified": rec["raw"], "image": score.get_attempt(cached, "dateImage", ident)}
            reply_path = replay.ROOT / "answers.json"
            out = replay.ROOT / "results.json"
            replay.write(reply_path, answers)
            subprocess.run([replay.ROOT / "replay", "evaluate", source / "docs.json", out, reply_path], check=True)
            results[arm] = {r["id"]: r for r in replay.read(out)}

        truth = {t["id"]: t for t in score.ET.load_truth()}
        features = {"sender": "senders", "recipient": "recipients", "sending_place": "sendingPlaces"}
        def entities(a, b):
            out = {}
            for field, feature in features.items():
                ids = [i for i in sorted(truth.keys() & a.keys() & b.keys())
                       if field not in truth[i].get("unscored", ()) and a[i]["parsed"] and b[i]["parsed"]]
                args = [{i: {field: (arm[i].get("names") or {}).get(feature, [])} for i in ids} for arm in (a, b)]
                data = score.S.P.paired(*args, ids, truth, field)
                data["n"] = len(ids)
                for name, predictions in zip(("baseline", "hydrogen"), args):
                    data[name] = score.S.P.f1(tuple(map(sum, zip(*(score.S.P.doc_counts(truth[i], predictions[i], field)
                                                                  for i in ids)))))
                out[field] = data
            return out

        hydrogen = results[arms[0]]
        for label, baseline in (("Gemini 3.8 AI Studio image arm", results[arms[1]]),
                                ("Production Gemini 3.7 gateway image request", gateway)):
            rows = {i: {**r, "separateDate": baseline[i]["combinedDate"], "separateItem": baseline[i].get("item")}
                    for i, r in hydrogen.items()}
            print(json.dumps({
                "baseline": label,
                "parsed": [sum(r["parsed"] for r in baseline.values()), sum(r["parsed"] for r in hydrogen.values())],
                "dates": score.date_scores(docs, rows),
                "items": score.item_scores(rows, set(rows))[0],
                "entities": entities(baseline, hydrogen),
            }, sort_keys=True), flush=True)


if __name__ == "__main__":
    main()
