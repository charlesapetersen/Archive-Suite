#!/usr/bin/env python3
"""Score the private November field panels. Only aggregate numbers go to stdout."""
from __future__ import annotations

import argparse
import json
import math
import re
import statistics
from collections import Counter, defaultdict
from pathlib import Path
from zipfile import ZipFile

import ct_read as labels
import ent_feature
import ent_score
import ent_score_paid as entity
import ent_truth
from local_field_inputs import MODEL, MODES, REVISION, digest, requests, valid_reply

LABEL_FIELDS = ("container", "folder", "collection_number")


def parse(mode, raw):
    if mode == "labels-image":
        return labels.parse(raw)
    obj = entity.parse(raw)
    if obj is None:
        return None
    if mode == "entity-text":
        place = obj.get(ent_score.REPLY_FIELD["sending_place"])
        if isinstance(place, list):
            place = "; ".join(value for value in place if isinstance(value, str))
        return {field: ent_score.split_names(obj.get(ent_score.REPLY_FIELD[field]))
                if field != "sending_place" else place for field in ent_truth.FIELDS}
    return {field: ent_feature.names(obj.get(field)) for field in ent_truth.FIELDS}


def checkpoint_records(path):
    with ZipFile(path) as archive:
        names = archive.namelist()
        if len(names) != len(set(names)):
            raise ValueError(f"{path.name}: duplicate entries")
        status = json.loads(archive.read("status.json"))
        for name in names:
            if name == "status.json":
                continue
            row = json.loads(archive.read(name))
            if name != f"{row['mode']}/{row['id']}.json":
                raise ValueError(f"{path.name}: unexpected member")
            if any(row[key] != status[key] for key in ("model", "revision")):
                raise ValueError(f"{path.name}: inconsistent model or revision")
            yield row


def summarize(records, frozen, route):
    counts = defaultdict(Counter)
    replies = defaultdict(dict)
    timings = defaultdict(list)
    peaks = defaultdict(list)
    for record in records:
        mode, case = record["mode"], record["id"]
        expected = frozen[mode].get(case)
        if expected is None or case in replies[mode]:
            raise ValueError(f"{route}/{mode}: unknown or duplicate case")
        prompt_hash, image_hashes = expected
        # Some model-specific adapters wrap or replace the prompt. Report
        # mismatches instead of silently treating those as matched arms.
        counts[mode]["prompt_match"] += record["prompt_sha256"] == prompt_hash
        counts[mode]["image_match"] += record["image_hashes"] == image_hashes
        if record["image_hashes"] != image_hashes or (
            route == "mac-8b" and record["prompt_sha256"] != prompt_hash
        ):
            raise ValueError(f"{route}/{mode}: request digest mismatch")
        if route == "mac-8b" and (not valid_reply(record) or record.get("model") != MODEL
                                or record.get("revision") != REVISION
                                or record.get("max_tokens") != MODES[mode]):
            raise ValueError(f"{route}/{mode}: invalid Mac response or model settings")
        status = record["status"]
        reply = parse(mode, record["raw"]) if status == "ok" else None
        replies[mode][case] = reply
        counts[mode][status] += 1
        counts[mode]["parsed"] += reply is not None
        if record.get("wall_s") is not None:
            timings[mode].append(record["wall_s"])
        if record.get("mlx_gib") is not None:
            peaks[mode].append(record["mlx_gib"])
    overview = {}
    for mode in replies:
        wall = sorted(timings[mode])
        overview[mode] = dict(counts[mode], received=len(replies[mode]),
                              expected=len(frozen[mode]))
        if wall:
            overview[mode].update(median_s=statistics.median(wall),
                                  p95_s=wall[math.ceil(.95 * len(wall)) - 1],
                                  max_s=wall[-1])
        if peaks[mode]:
            overview[mode]["peak_mlx_gib"] = max(peaks[mode])
    return replies, overview


def label_scores(truth, pred, incumbent=None):
    groups = defaultdict(list)
    for case, row in truth.items():
        reading = pred.get(case) or {}
        eligible = "folder" if row["colour"] == "Purple" else "box"
        for field in LABEL_FIELDS:
            origin = labels.cell_class(row, field)
            if origin.startswith("out"):
                continue
            expected, actual = row["fields"].get(field), reading.get(field)
            triple = (expected, actual, labels.same(field, expected, actual))
            groups["all/" + field].append(triple)
            if (eligible == "folder") == (field == "folder"):
                groups["app/" + field].append(triple)
                if origin == "owner":
                    groups["owner/" + field].append(triple)
                if incumbent is not None:
                    base = (incumbent.get(case) or {}).get(field)
                    if base is None:
                        groups["fallback/" + field].append(triple)
    results = {}
    for group, triples in groups.items():
        t = labels.tally(triples)
        right = t["filled_right"]
        t["wrong_when_written"] = t["filled"] - right - t["filled_missed"]
        t["abstentions"] = sum(actual is None for _, actual, _ in triples)
        proposals = t["n"] - t["abstentions"]
        t["precision"] = right / proposals if proposals else None
        t["precision_ci"] = labels.wilson(right, proposals)
        results[group] = t
    return results


def box_candidate(reading):
    """Only an explicit box or carton type and its own number can fill a gap."""
    value = (reading or {}).get("container")
    if value and re.fullmatch(r"(?:box|carton) +[0-9]+[a-z]?", value, flags=re.IGNORECASE | re.ASCII):
        return labels.CT.canon("container", value)
    return None


def box_fallback(truth, vision, candidate):
    proposals = {case: {"container": box_candidate(candidate[case])}
                 if row["colour"] != "Purple" else {} for case, row in truth.items()}
    hybrid = {}
    for case, proposal in proposals.items():
        baseline = vision[case] or {}
        hybrid[case] = dict(baseline, container=baseline.get("container") or proposal.get("container"))
    return hybrid, proposals


def box_reference_scores(truth, vision, hybrid):
    """Compare the parser and fallback on the same markers, by reference source."""
    groups = {}
    for case, row in truth.items():
        field = "container"
        source = labels.cell_class(row, field)
        if row["colour"] == "Purple" or source.startswith("out:"):
            continue
        if field in row["prompt_example"]:
            source = "prompt_example"
        counts = groups.setdefault(source, dict(markers=0, reference_blanks=0,
                                                parser_right=0, parser_blanks=0,
                                                hybrid_right=0, new_matches=0,
                                                new_wrong_numbers=0, new_false_fills=0,
                                                abstentions=0))
        expected = row["fields"].get(field)
        before = (vision[case] or {}).get(field)
        after = hybrid[case].get(field)
        before_right = labels.same(field, expected, before)
        after_right = labels.same(field, expected, after)
        counts["markers"] += 1
        counts["reference_blanks"] += expected is None
        counts["parser_right"] += before_right
        counts["hybrid_right"] += after_right
        if before is None:
            counts["parser_blanks"] += 1
            counts["abstentions"] += after is None
            counts["new_matches"] += after is not None and after_right
            counts["new_wrong_numbers"] += after is not None and expected is not None and not after_right
            counts["new_false_fills"] += after is not None and expected is None
    for counts in groups.values():
        matches = counts["new_matches"]
        proposals = counts["parser_blanks"] - counts["abstentions"]
        counts["proposal_match_ci"] = labels.wilson(matches, proposals)
    return groups


def entity_scores(truth, preds, texts=None, cap=0, only_ids=None):
    ids = sorted(truth if only_ids is None else only_ids)
    rows = [{"truth": truth[case], "pred": preds.get(case) or {}, "text": ""}
            for case in ids]
    out = ent_truth.score_rows(rows, levels=("exact", "ed2"))
    city_pred, city_truth = entity.by_city({case: preds.get(case) for case in ids},
                                         {case: truth[case] for case in ids})
    city_rows = [{"truth": city_truth[case], "pred": city_pred[case], "text": ""} for case in ids]
    out["sending_place"]["city_ed2"] = ent_truth.score_rows(city_rows, levels=("ed2",))["sending_place"]["ed2"]
    for f, field in out.items():
        field["abstentions"] = sum(not ent_truth.ent_names(row["pred"].get(f)) for row in rows
                                   if f not in row["truth"].get("unscored", ()))
        field.pop("quotes")
        field.pop("quotes_valid")
        field.pop("names_in_text")
    if texts is not None:
        # Two checks distinguish OCR truncation from quotes that aren't in the
        # available OCR at all. Photo inputs do not request a quote.
        for f in ent_truth.FIELDS:
            counts = Counter()
            for case in ids:
                if f in truth[case].get("unscored", ()):
                    continue
                for name in ent_truth.ent_names((preds.get(case) or {}).get(f)):
                    quote = name["quote"]
                    if not ent_feature.norm(quote):
                        counts["no_quote"] += 1
                    else:
                        text = texts[case]
                        evidence, distance, _ = ent_feature.evidence(quote, text, cap)
                        if evidence == "quoted":
                            counts["exact_in_excerpt" if distance == 0 else "near_in_excerpt"] += 1
                        elif ent_feature.evidence(quote, text, len(text))[0] == "quoted":
                            counts["only_beyond_excerpt"] += 1
                        else:
                            counts["absent_from_ocr"] += 1
            out[f]["quote_check"] = dict(counts)
    return out


def paired_entities(base, candidate, truth, ids):
    out = {}
    for field in ent_truth.FIELDS:
        graded = sorted(case for case in ids if field not in truth[case].get("unscored", ()))
        if graded:
            out[field] = entity.paired(base, candidate, graded, truth, field)
    graded = sorted(case for case in ids if "sending_place" not in truth[case].get("unscored", ()))
    if graded:
        gt = {case: truth[case] for case in graded}
        before, cities = entity.by_city({case: base[case] for case in graded}, gt)
        after, _ = entity.by_city({case: candidate[case] for case in graded}, gt)
        out["sending_place_city"] = entity.paired(before, after, graded, cities, "sending_place")
    return out


def sender_quote_windows(truth, texts, ids):
    """Where the reference's written sender quote became available to a text call."""
    counts = Counter()
    for case in ids:
        if "sender" in truth[case].get("unscored", ()):
            continue
        for sender in truth[case].get("sender", ()):
            if sender["class"] != "named":
                continue
            quote = sender.get("quote")
            text = texts[case]
            if not ent_feature.norm(quote):
                counts["no_reference_quote"] += 1
            elif ent_feature.evidence(quote, text, 3000)[0] == "quoted":
                counts["in_first_3000"] += 1
            elif ent_feature.evidence(quote, text, 8000)[0] == "quoted":
                counts["between_3000_and_8000"] += 1
            elif ent_feature.evidence(quote, text, len(text))[0] == "quoted":
                counts["past_8000"] += 1
            else:
                counts["absent_from_ocr"] += 1
    return counts


def report(args):
    identities = json.loads(args.identities.read_text())
    frozen = {mode: {row["id"]: (digest(row["prompt"].encode()),
                                [img["sha256"] for img in row["images"]])
                     for _, row in requests(args.inputs, mode, identities)}
              for mode in MODES}
    # The Colab Gemma, 4B and GLiNER arms also read a different text prompt.
    frozen["entity-text"] = {row["id"]: (digest(row["prompt"].encode()), [])
                             for base in args.inputs.glob("*/requests.jsonl")
                             for line in base.read_text().splitlines()
                             if (row := json.loads(line))["mode"] == "entity-text"}
    if set(frozen["entity-text"]) != set(identities["entity"]):
        raise ValueError("wrong Colab text panel")
    label_rows = {row["id"]: row for row in labels.truth()}
    label_truth = {case: label_rows[orig] for case, orig in identities["labels"].items()}
    if any(not any((Path(directory) / (orig + ".json")).is_file()
                   for directory in (labels.FINAL_LINES, labels.REV_LINES))
           for orig in identities["labels"].values()):
        raise ValueError("missing Vision incumbent input")
    vision = {case: labels.reading(row, "vision") for case, row in label_truth.items()}
    gemma = {case: labels.reading(row, "gemma3-12b-mlx4") for case, row in label_truth.items()}
    if "missing" in gemma.values():
        raise ValueError("missing Gemma incumbent response")
    entity_rows = {row["id"]: row for row in ent_truth.load_truth()}
    entity_truth = {case: entity_rows[orig] for case, orig in identities["entity"].items()}
    typed = {case for case, row in entity_truth.items() if row["hand"] in ("typed", "printed")}
    docs = {doc["id"]: doc for _, doc in entity.rows()}
    texts = {case: entity.vision_text(docs[orig]) for case, orig in identities["entity"].items()}
    out = {"incumbents": {"vision": label_scores(label_truth, vision),
                          "gemma": label_scores(label_truth, gemma)},
           "long_letters_sender_quote_windows": sender_quote_windows(
               entity_truth, texts, frozen["entity-app-text-8k"])}
    archives = {path.stem: checkpoint_records(path) for path in sorted(args.colab.glob("*.zip"))}
    archives["mac-8b"] = (json.loads(path.read_text())
                         for path in sorted(args.output.glob("*/*.json")))
    for route, records in archives.items():
        replies, overview = summarize(records, frozen, route)
        scores = {}
        for mode, predictions in replies.items():
            cases = frozen[mode].keys()
            # A partial run is scored only on its attempted cases. A complete
            # run still counts caps and malformed replies as abstentions.
            cases = cases & predictions.keys()
            if mode == "labels-image":
                labelled = {case: label_truth[case] for case in cases}
                scores[mode] = label_scores(labelled, predictions, vision)
                hybrid, proposals = box_fallback(labelled, vision, predictions)
                scores["parser-first-box"] = label_scores(labelled, hybrid)
                scores["parser-first-box"]["by_reference"] = box_reference_scores(labelled, vision, hybrid)
                scores["parser-first-box"]["new_proposals"] = label_scores(
                    labelled, proposals, vision).get("fallback/container")
                scores["parser-first-box"]["paired_against_vision"] = labels.paired_gap(
                    [cell for cell in labels.cells(list(labelled.values()))[0]
                     if cell[1] == "container" and cell[0]["colour"] != "Purple"],
                    "hybrid", "vision",
                    {"hybrid": {row["id"]: hybrid[case] for case, row in labelled.items()},
                     "vision": {row["id"]: vision[case] or {} for case, row in labelled.items()}})
                continue
            cap = {"entity-app-text": 3000, "entity-app-text-8k": 8000}.get(mode)
            scores[mode] = entity_scores(entity_truth, predictions, texts if cap else None, cap, cases)
        out[route] = {"runs": overview, "fields": scores}
        if route != "mac-8b":
            continue
        compared = {}
        text = replies.get("entity-app-text", {})
        for mode in ("entity-image", "entity-app-text-8k"):
            other = replies.get(mode, {})
            paired_ids = text.keys() & other.keys()
            if paired_ids:
                compared[mode] = {"delta_f1": paired_entities(text, other, entity_truth, paired_ids),
                                  "typed_delta_f1": paired_entities(text, other, entity_truth, paired_ids & typed),
                                  "baseline": entity_scores(entity_truth, text, texts, 3000, paired_ids),
                                  "candidate": entity_scores(entity_truth, other, texts if mode.endswith("-8k") else None,
                                                             8000, paired_ids)}
        out[route]["paired_against_3k"] = compared
        long_text = replies.get("entity-app-text-8k", {})
        photos = replies.get("entity-image", {})
        if len(long_text) == len(frozen["entity-app-text-8k"]) and len(text) == len(frozen["entity-app-text"]):
            combined = text | long_text  # apply the wider window only on long letters
            out[route]["photo_on_typed_text_abstentions"] = {}
            for field in ent_truth.FIELDS:
                blanks = {case for case in typed & photos.keys()
                          if not (combined[case] or {}).get(field)}
                out[route]["photo_on_typed_text_abstentions"][field] = entity_scores(
                    entity_truth, photos, only_ids=blanks)[field]
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("inputs", "identities", "output", "colab"):
        parser.add_argument("--" + name, required=True, type=Path)
    args = parser.parse_args()
    print(json.dumps(report(args), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
