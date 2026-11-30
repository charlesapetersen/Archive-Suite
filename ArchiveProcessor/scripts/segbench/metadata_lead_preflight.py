#!/usr/bin/env python3
"""Offline input freeze for W49.proc-metadata-consolidate-lead. Prints aggregates only."""
from collections import Counter
import hashlib
import json
from pathlib import Path

from PIL import Image

import corpus_pairs as CP
import item_fields_score as IFS
import metadata_unified as M
import metadata_unified_score as S


def digest(data):
    return M.sha(json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":")))


def lead_prompt(text, neighbours, rule_dates, *, day_first):
    """Render both arms from one immutable reader snapshot and the collection's date setting."""
    order = "day before month" if day_first else "month before day"
    template = M.PROMPT.replace(
        "The document's OCR text (id \"self\"), with page marks:",
        "The document's OCR text (id \"self\"). When shortened, the omission marker separates two excerpts. "
        "Quote each piece of text evidence from its own excerpt. Read the page images too if they are attached.",
    ).replace(
        "a region, state, province or country",
        "the state or corresponding province, or the country if no state or province is written",
    ).replace(
        "An all-numeric date (day, month and year in figures) is read by the conventions "
        "the document itself shows (its language, its place, its other dates); when they do not settle which part is the "
        "month, give the year alone, with month and day null.",
        f"For an ambiguous all-numeric date, this collection reads {order}. "
        "If only one number can be the month, use that number as the month.",
    ).replace(
        "Use only these texts, not general knowledge.",
        "If attached images supply a value absent from the OCR, leave its OCR quote null. "
        "Use only the supplied evidence, not general knowledge.",
    )
    if order not in template or "if they are attached" not in template or "if no state or province" not in template:
        raise ValueError("The historical prompt changed. Recheck the lead request instructions.")
    return template.format(
        text=M.cloud_text(text), near=M.near_block(neighbours), rule_dates=rule_dates,
        kinds=", ".join(f'"{kind}"' for kind in M.KINDS),
    )


def support(row, entity):
    checked = {}
    for field in IFS.FIELDS:
        kinds = IFS.IF.SCOPE[field]
        if (row["owner"].get(field) and field not in row["unknown"]
                and (kinds is None or row["label"]["kind"] in kinds)):
            checked[field] = IFS.IF.filled(field, row["label"][field])
    for field in entity.get("owner_checked", ()):
        if field not in entity.get("unscored", ()):
            checked[field] = bool(entity[field])
    return checked


def selection(docs, folded, entities, sideways):
    """One letter, one publication and one handwritten document. Rank by owner checks before any lead replies."""
    source = json.loads(Path(M.IR.CACHE, "pages.json").read_text(encoding="utf-8"))
    originals = {pdf: jpg for pdf, jpg, *_ in CP.read_pairs()}
    turns = M.IR.display_turns()
    groups = ("base", "clippings", "handwritten")
    eligible = {group: [] for group in groups}
    for doc in docs:
        ident, group = doc["id"], doc["part"]
        pages = doc["pages"] + doc["near"]
        row = folded[ident]
        kind = row["label"]["kind"]
        if (ident in sideways or len(doc["pages"]) > 2 or len(doc["near"]) > 3
                or not all(p in originals and source.get(p, {}).get("source") == "original"
                           and not turns.get(M.IR.key(p)) for p in pages)):
            continue
        if (group == "base" and kind != "letter") or (group == "clippings" and kind not in IFS.IF.PUBLISHED):
            continue
        checked = support(row, entities.get(ident, {}))
        eligible[group].append((doc, checked))

    seen = set()
    picked = []
    for group in groups:
        def rank(entry):
            doc, checked = entry
            outcomes = set(checked.items())
            return (-len(outcomes - seen), -sum(checked.values()), -len(checked),
                    len(doc["pages"]) + len(doc["near"]), M.sha("20261130:" + doc["id"]))

        doc, checked = min(eligible[group], key=rank)
        seen.update(checked.items())
        picked.append((doc, checked))
    return picked, originals, Counter({group: len(pool) for group, pool in eligible.items()})


def file_sha(path):
    with open(path, "rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def page_asset(page, original, *, with_image):
    # The 1,600 px derivative is for metadata only. Stage 04 must start from the original.
    asset = {"page": M.IR.key(page), "original": file_sha(Path(CP.JPEGS, original))}
    if with_image:
        path = M.IR.send_path(page)
        with Image.open(path) as image:
            if image.format != "JPEG" or max(image.size) > M.IR.SEND_SIDE:
                raise ValueError("Invalid 1,600 px metadata JPEG")
            image.load()
        asset["image"] = file_sha(path)
    return asset


def freeze():
    docs = M.docs()
    rows, _, key, answers, fixes = IFS.load()
    folded, checked = IFS.fold(rows, key, answers, fixes)
    by_id = {r["id"]: r for r in folded}
    entities = {t["id"]: t for t in S.ET.load_truth()}
    sideways = {r["doc"] for r in json.loads(Path(IFS.RETRUTH_JSON).read_text())["counts"]["sideways"]}
    selected, originals, pools = selection(docs, by_id, entities, sideways)
    records = []
    for doc, support_fields in selected:
        ident = doc["id"]
        neighbours = M.neighbours(doc)
        # Smoke the renderer with local reference text. These hashes identify the Vision proxy, never cloud OCR.
        prompt = lead_prompt(M.IR.doc_text(doc, marks=False), neighbours, M.rule_dates(neighbours), day_first=False)
        own = [page_asset(p, originals[p], with_image=True) for p in M.IR.capped(doc["pages"])]
        near = [page_asset(p, originals[p], with_image=False) for p in doc["near"]]
        truth = [by_id[ident], entities.get(ident, {})]
        records.append({"id": ident, "group": doc["part"], "own": own, "near": near,
                        "checked": support_fields, "truth": digest(truth), "vision_proxy_prompt": M.sha(prompt)})
    error = IFS.error_summary(IFS.truth_error(rows, key, checked)[0])
    return docs, records, pools, error


def cached_comparators(docs, records):
    ids = {r["id"] for r in records}
    counts = Counter()
    for doc in docs:
        if doc["id"] not in ids:
            continue
        for stage, images, prompt, effort in (
            ("drafts/gemini", M.IR.images(doc), M.IR.prompt_for(doc), "low"),
            ("tagging", [], M.IR.tagging_prompt(doc), None),
        ):
            _, settings, identity = M.IR.request_of("gemini-3.7-flash", images, prompt, effort)
            counts[stage] += M.IR.cached(M.IR.reply_path(stage, doc["id"]), settings, identity) is not None
    rows = list(S.P.rows())
    S.E8.validate_replies(S.ENTITY_WINDOWS, rows)
    for arm in S.ENTITY_WINDOWS:
        predictions, _ = S.P.preds(arm, S.E8.CACHE)
        counts[f"entity/{arm}"] = len(predictions)
    mac = IFS.IFM.predictions(ids)
    for arm in ("mac-qwen3-vl-8b-image", "mac-qwen3.5-4b-vision"):
        counts[arm] = sum(reading is not None for reading in mac[arm].values())
    return dict(counts)


def main():
    docs, records, pools, error = freeze()
    print(f"Metadata input SHA-256: {digest(records)}")
    print("Eligible strata:", dict(pools))
    print("Selected (stratum, metadata JPEGs, neighbour pages):",
          [(r["group"], len(r["own"]), len(r["near"])) for r in records])
    for name, flag in (("with value", True), ("without value", False)):
        print(f"Owner checks {name}:", dict(sorted(Counter(
            f for r in records for f, present in r["checked"].items() if present == flag).items())))
    print(f"Agreed controls: {error['wrong']}/{error['answered']} errors, upper bound {error['wilson'][1]:.5f}")
    print("Historical comparators:", cached_comparators(docs, records))
    for arm in S.ARM_NAMES:
        replies, unparsed, _wall = S.load_arm(arm, docs)
        print(f"{arm}: {len(replies)}/{len(docs)} prompt hashes matched, {unparsed} unparsed")


if __name__ == "__main__":
    main()
