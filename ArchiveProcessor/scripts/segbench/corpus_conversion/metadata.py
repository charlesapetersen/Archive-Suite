"""Initial catalogue facts from Finder observations and the Phase 1 metadata reading."""

import calendar
import json
import re
from uuid import UUID, uuid4, uuid5

LABELS = (None, "gray", "green", "purple", "blue", "yellow", "red", "orange")
LABEL_TYPES = {"red": "box", "purple": "folder"}
CHECKS = {
    "date": "documentDate", "sent with": "sentWith", "document kind": "documentKind",
    "title": "title", "byline": "byline", "publication": "publication",
    "publication date": "publicationDate", "recipient place": "recipientPlaces",
    "sender": "senders", "recipient": "recipients", "sending place": "sendingPlaces",
}
MODEL_STRINGS = ("documentKind", "title", "publication")
MODEL_LISTS = ("byline", "senders", "recipients", "sendingPlaces", "recipientPlaces")
NEIGHBOURS = ("P3", "P2", "P1", "N1", "N2", "N3")
QUALITY = {"Q1": 1, "Q2": 2, "Q3": 3, "P7": None, "P8": 1, "P9": 2, "P10": 3}
POINT = re.compile(r"(0|-?[1-9][0-9]{0,3})(?:-([0-9]{2})(?:-([0-9]{2}))?|(s))?")
MONTH = re.compile(r"([0-9]{1,2}) (.+)")
DAY = re.compile(r"day +([0-9]{1,2})", re.IGNORECASE | re.ASCII)
LEGACY_YEAR = re.compile(r"[0-9]{3,4}")
LEGACY_DECADE = re.compile(r"[0-9]{2,3}0s")
MONTH_NAMES = (
    "", "january", "february", "march", "april", "may", "june", "july", "august",
    "september", "october", "november", "december",
)


def _point(wire):
    """Return precision and inclusive bounds in the proleptic Gregorian calendar."""
    match = POINT.fullmatch(wire)
    if not match:
        return None
    year, month, day, decade = match.groups()
    y = int(year)
    if decade:
        if y < 100 or y % 10:
            return None
        return 0, (y, 1, 1), (y + 9, 12, 31)
    if month is None:
        return 1, (y, 1, 1), (y, 12, 31)
    m = int(month)
    if not 1 <= m <= 12:
        return None
    last_day = calendar.monthrange(y, m)[1]
    if day is None:
        return 2, (y, m, 1), (y, m, last_day)
    d = int(day)
    if not 1 <= d <= last_day:
        return None
    return 3, (y, m, d), (y, m, d)


def _date(wire):
    if not isinstance(wire, str):
        return None
    pieces = wire.split("..")
    if len(pieces) == 1:
        return _point(wire)
    if len(pieces) == 2:
        start, end = map(_point, pieces)
        if start and end and start[1] <= end[2]:
            return None, start[1], end[2]
    return None


def _colour(value):
    if value is None:
        return None
    if type(value) is int and 0 <= value < len(LABELS):
        return LABELS[value]
    if isinstance(value, str):
        normalized = {"grey": "gray"}.get(value.casefold(), value.casefold())
        if normalized in LABELS:
            return normalized
    raise ValueError("Unrecognized Finder label")


def _legacy_facet(name):
    for field, prefix in (("sentWith", "Sent With "), ("historical", "Date ")):
        if name.startswith(prefix):
            wire = name.removeprefix(prefix)
            parsed = _date(wire)
            if parsed and (field == "sentWith" or parsed[0] is None or parsed[1][0] < 100):
                return field, wire
    if match := MONTH.fullmatch(name):
        m = int(match[1])
        if 1 <= m <= 12 and match[2].casefold() == MONTH_NAMES[m]:
            return "month", m
    if match := DAY.fullmatch(name):
        d = int(match[1])
        if 1 <= d <= 31:
            return "day", d
    if LEGACY_DECADE.fullmatch(name) and _date(name):
        return "decade", name
    if LEGACY_YEAR.fullmatch(name):
        return "year", str(int(name))
    return None


def _observations(tags, colour):
    """Project Finder facets using the adoption grammar and keep the winning spelling."""
    facets, modifiers, checks, duplicates, subjects = {}, {}, {}, {}, []
    for index, token in enumerate(tags):
        name = token.strip()
        lower = name.casefold()
        priority = name.upper() if lower.startswith("p") else name
        if not name:
            continue
        if lower == "date uncertain" or name == "Sent With Date Uncertain":
            field = "documentDate" if lower == "date uncertain" else "sentWith"
            modifiers[field] = token
            continue
        if lower.startswith("checked ") and lower[8:] in CHECKS:
            checks[CHECKS[lower[8:]]] = token
            continue
        if lower in ("read", "unread"):
            facet = ("readState", lower)
        elif lower == "ocr poor":
            facet = ("ocrPoor", True)
        elif name == "OCR Failed":
            facet = ("ocrFailed", True)
        elif priority in QUALITY:
            facet = ("quality", QUALITY[priority])
        elif token in ("Box", "Folder"):
            facet = ("itemType", lower)
        elif colour and token == colour.capitalize():
            continue
        else:
            facet = _legacy_facet(name)
        if facet is None:
            subjects.append((index, token))
            continue
        field, value = facet
        if field in facets:
            previous = facets[field]
            if previous[0] != value:
                duplicates.setdefault(field, []).append(previous[1])
            # DocumentTags demotes the previous parseable token into a subject for these facets.
            if field not in ("readState", "ocrPoor", "ocrFailed"):
                subjects.append((previous[2], previous[1]))
        facets[field] = (value, token, index)
    return facets, modifiers, checks, duplicates, subjects


def _legacy_document_date(facets):
    historical = facets.get("historical")
    legacy = facets.get("year") or facets.get("decade")
    if historical and (legacy is None or historical[2] > legacy[2]):
        return historical[0], [historical[1]], False
    month, day = facets.get("month"), facets.get("day")
    if "year" not in facets:
        if legacy and not (month or day):
            return legacy[0], [legacy[1]], False
        return None, [entry[1] for entry in (legacy, month, day) if entry], bool(month or day)
    wire, quote = legacy[:2]
    tokens = [quote]
    if month:
        wire += f"-{month[0]:02}"
        tokens.append(month[1])
    if day and month and _date(f"{wire}-{day[0]:02}"):
        return f"{wire}-{day[0]:02}", [*tokens, day[1]], False
    return wire, tokens, day is not None


def _text(value):
    return value.strip() if isinstance(value, str) and value.strip() else None


def _date_candidate(value):
    if not isinstance(value, dict):
        return None, None
    wire = value.get("date", value.get("wireValue", value.get("value")))
    uncertain = value.get("uncertain", False)
    if not _date(wire) or type(uncertain) is not bool:
        return None, None
    return {"date": wire, "uncertain": uncertain}, _text(value.get("quote"))


def _evidence(source, value, *, quote=None, route=None):
    evidence = {"source": source, "observedValue": value}
    if quote is not None:
        evidence["quote"] = quote
    if route is not None:
        evidence["route"] = route
    return evidence


def _field(seed, field, value, origin, evidence, *, checked=False):
    revision = str(uuid5(seed, json.dumps([field, value, origin], ensure_ascii=False, sort_keys=True)))
    output = {"state": "cleared" if value is None else "value", "fieldRevision": revision, "origin": origin}
    if value is not None:
        output["value"] = value
    if evidence:
        output["evidence"] = evidence
    if checked:
        output["checkedRevision"] = revision
    return output


def _merge_date(seed, field, imported, candidate, route, *, imported_quote=None, checked=False,
                ambiguous=False, permit_refinement=False):
    model_value, quote = _date_candidate(candidate)
    finder = _evidence("finder-tags", imported, quote=imported_quote) if imported else None
    source = candidate.get("source") if model_value else None
    evidence_source = f"metadata-neighbour:{source}" if source in NEIGHBOURS else "metadata-reading"
    model = _evidence(evidence_source, model_value, quote=quote, route=route) if model_value else None
    conflict = None
    can_use_model = model is not None and quote is not None
    keep_import = imported is not None
    if model and not quote:
        conflict = "model-date-unquoted"
    if imported and can_use_model:
        before, after = _date(imported["date"]), _date(model_value["date"])
        if before[2] < after[1] or after[2] < before[1]:
            conflict = "model-date-conflict"
        elif (
            permit_refinement and not checked and not ambiguous and not model_value["uncertain"]
            and before[0] is not None and after[0] is not None and before[0] < after[0]
            and before[1] <= after[1] and after[2] <= before[2]
        ):
            keep_import = False
    if keep_import:
        envelope = _field(seed, field, imported, "imported", [finder, model] if model else [finder],
                          checked=checked and not ambiguous)
    elif can_use_model and not ambiguous and not checked:
        envelope = _field(seed, field, model_value, "model", [model, finder] if finder else [model])
    else:
        envelope = None
    observation = {"reason": conflict, "field": field, "candidate": model} if conflict else None
    return envelope, observation


def _model_values(model, route, field):
    supplied = model.get(field)
    if field in MODEL_STRINGS:
        proposed = supplied.get("value") if isinstance(supplied, dict) else supplied
        value = _text(proposed)
        quote = _text(supplied.get("quote")) if isinstance(supplied, dict) else None
        return value, [_evidence("metadata-reading", value, quote=quote, route=route)] if value else []
    if not isinstance(supplied, list):
        return [], []
    values, evidence = [], []
    for part in supplied:
        proposed = part.get("name", part.get("value")) if isinstance(part, dict) else part
        if name := _text(proposed):
            values.append(name)
            quote = _text(part.get("quote")) if isinstance(part, dict) else None
            evidence.append(_evidence("metadata-reading", [name], quote=quote, route=route))
    return values, evidence


def merge(finder_tags, finder_colour=None, model=None, *, model_route=None, revision_seed=None):
    """Create Archive Suite schema-1 field envelopes and private conversion observations.

    Pass a stable UUID from the filing ledger for byte-stable replay. The raw Finder tag
    array is a lossless companion extension. Conflict reports stay with private run state.
    """
    if not isinstance(finder_tags, (list, tuple)) or not all(isinstance(value, str) for value in finder_tags):
        raise ValueError("Finder tags must be a sequence of strings")
    if model is not None and not isinstance(model, dict):
        raise ValueError("Metadata reading must be an object")
    model = model or {}
    seed = UUID(str(revision_seed)) if revision_seed is not None else uuid4()
    colour = _colour(finder_colour)
    facets, modifiers, checks, duplicates, subjects = _observations(finder_tags, colour)
    file_fields, document_fields = {}, {}
    result = {
        "fileFields": file_fields, "documentFields": document_fields, "legacyFinderTags": list(finder_tags),
    }
    conflicts = [
        {"reason": "legacy-facet-conflict", "field": field, "setAside": tokens, "kept": facets[field][1]}
        for field, tokens in duplicates.items()
    ]
    for field in ("readState", "quality", "ocrPoor", "ocrFailed"):
        if field in facets:
            value, token, _ = facets[field]
            file_fields[field] = _field(seed, field, value, "imported", [_evidence("finder-tag", value, quote=token)])
    if colour:
        file_fields["colour"] = _field(seed, "colour", colour, "imported", [_evidence("finder-label", colour)])
    explicit_type = facets.get("itemType")
    colour_type = LABEL_TYPES.get(colour)
    observed_subjects = {token for _, token in subjects}
    word_types = {kind for word, kind in LABEL_TYPES.items() if word.capitalize() in observed_subjects}
    item_type = explicit_type[0] if explicit_type else colour_type
    if not item_type and len(word_types) == 1:
        item_type = next(iter(word_types))
    if len(word_types | {kind for kind in (item_type, colour_type) if kind}) > 1:
        conflicts.append({"reason": "legacy-item-type-conflict", "field": "itemType"})
    if item_type:
        label_word = next(word.capitalize() for word, kind in LABEL_TYPES.items() if kind == item_type)
        if explicit_type:
            source, quote = "finder-tag", explicit_type[1]
        elif colour_type:
            source, quote = "finder-label", None
        else:
            source, quote = "finder-colour-word", label_word
        document_fields["itemType"] = _field(seed, "itemType", item_type, "imported",
                                           [_evidence(source, item_type, quote=quote)])
        subjects = [(index, token) for index, token in subjects if token != label_word]
    subject_names = [token for _, token in sorted(subjects)]
    if subject_names:
        document_fields["subjects"] = _field(seed, "subjects", subject_names, "imported",
                                             [_evidence("finder-tags", subject_names)])

    wire, tokens, incomplete = _legacy_document_date(facets)
    if wire is None and "documentDate" in modifiers:
        incomplete = True
    date_ambiguous = incomplete or bool(duplicates.keys() & {"year", "month", "day", "decade", "historical"})
    if incomplete:
        conflicts.append({"reason": "legacy-date-incomplete", "field": "documentDate"})
    for field, current, quotes, ambiguous in (
        ("documentDate", wire, tokens, date_ambiguous),
        ("sentWith", facets["sentWith"][0] if "sentWith" in facets else None,
         [facets["sentWith"][1]] if "sentWith" in facets else [], "sentWith" in duplicates),
        ("publicationDate", None, [], False),
    ):
        current_value = {"date": current, "uncertain": field in modifiers} if current is not None else None
        evidence_tokens = [*quotes, *(modifiers.get(field), checks.get(field))]
        # Only an imported value can inherit a legacy check. A checked but unresolved document
        # date is held for review, rather than filling a value the owner was understood to check.
        checked = field in checks and (current_value is not None or field == "documentDate")
        envelope, conflict = _merge_date(seed, field, current_value, model.get(field), model_route,
                                         imported_quote=" | ".join(filter(None, evidence_tokens)),
                                         checked=checked, ambiguous=ambiguous,
                                         permit_refinement=field == "documentDate")
        if envelope:
            document_fields[field] = envelope
        if conflict:
            conflicts.append(conflict)

    for field in (*MODEL_STRINGS, *MODEL_LISTS):
        value, evidence = _model_values(model, model_route, field)
        if value:
            document_fields[field] = _field(seed, field, value, "model", evidence)
    if label_text := _text(model.get("containerLabel", {}).get("text")
                           if isinstance(model.get("containerLabel"), dict) else model.get("containerLabel")):
        if item_type:
            result["containerLabel"] = {"kind": item_type, "text": label_text}
            if isinstance(model["containerLabel"], dict) and (quote := _text(model["containerLabel"].get("quote"))):
                result["containerLabel"]["quote"] = quote
    if isinstance(cue := model.get("enclosureCue"), dict):
        reviewed = {key: quote for key in ("announcesQuote", "sentWithQuote")
                    if (quote := _text(cue.get(key)))}
        if reviewed:
            result["enclosureCue"] = reviewed
    if conflicts:
        result["conflicts"] = conflicts
    return result


def _unified():
    """Reuse the benchmarked prompt and quote checks, without loading any benchmark data."""
    import sys
    from pathlib import Path

    scripts = str(Path(__file__).resolve().parent.parent)
    if scripts not in sys.path:
        sys.path.insert(0, scripts)
    import metadata_unified
    return metadata_unified


def unified_prompt(text, neighbours=(), *, day_first=False, item_type=None):
    """Render the Suite prompt without a subject field, using only selected OCR excerpts.

    Neighbours are (P3 ... P1, N1 ... N3, text) pairs in folder order. The caller
    obtains them from OCR results for in-scope pages, never from the legacy text layer.
    """
    unified = _unified()
    # Adapt the instructions before interpolating any archival text. The fence
    # and neighbour header in the shared template delimit the placeholders.
    source_slot = "{phase1_source}"
    near_slot = "{phase1_near}"
    rule_slot = "{phase1_rule_dates}"
    template = unified.lead_prompt(source_slot, (), rule_slot, day_first=day_first)
    no_subjects = re.sub(r'^ "subject_tags": .*\n', "", template, count=1, flags=re.M)
    no_subjects, removed = re.subn(r"^- subject_tags: .*?\n(?=- enclosure:)", "", no_subjects, count=1, flags=re.M | re.S)
    if removed != 1 or '"subject_tags"' in no_subjects:
        raise ValueError("The unified metadata subject directive changed")
    template = no_subjects.replace(
        ' "enclosure":',
        ' "sent_with_date": {"value": "YYYY-MM-DD" or "YYYY-MM" or "YYYY", "quote": "..."} or null,\n'
        + (' "container_label": {"value": "...", "quote": "..."} or null,\n' if item_type else "")
        + ' "enclosure":',
        1,
    )
    template += """
- sent_with_date: only report a date printed in P1 and only when the enclosure is
  supported by a quote. Quote P1's printed date. This is independent of the item's date.
- For early historical dates, use the unpadded Gregorian year. Number years BCE
  astronomically (1 BCE is 0, 44 BCE is -43). Quote the original spelling.
"""
    template = template.replace("4-digit number or null", "an astronomical year number or null", 1)
    if item_type in ("box", "folder"):
        template += (
            f"- container_label: transcribe the exact visible {item_type} label without expanding "
            "abbreviations or guessing. Quote the supplied text when it contains the label.\n"
        )
    template = template.replace("(none)\n\nDates a rule found", near_slot + "\nDates a rule found", 1)
    if template.count(near_slot) != 1 or template.count(source_slot) != 1 or template.count(rule_slot) != 1:
        raise ValueError("The unified metadata input slots changed")
    slots = {
        source_slot: unified.cloud_text(text),
        near_slot: unified.near_block(neighbours),
        rule_slot: unified.rule_dates(neighbours),
    }
    # A single substitution prevents a document from being interpreted as template syntax.
    return re.sub("|".join(map(re.escape, slots)), lambda match: slots[match[0]], template)


def _quote_has_year(quote, year):
    if not quote:
        return False
    if year <= 0 and re.search(rf"(?<![0-9]){1 - year}\s*B\.?C\.?(?:E\.?)?(?![A-Za-z])", quote, re.I):
        return True
    return bool(re.search(rf"(?<![0-9-]){year}(?![0-9])", quote))


def normalize_unified_reply(raw, text, neighbours=(), *, has_image=False):
    """Read the no-subject unified reply and keep provenance only for seen quotes."""
    unified = _unified()
    trimmed = re.sub(r"<think>.*?</think>", "", raw, flags=re.S).strip()
    if trimmed.startswith("```"):
        lines = trimmed.splitlines()
        if len(lines) < 3 or lines[-1] != "```":
            raise ValueError("Incomplete metadata reply")
        trimmed = "\n".join(lines[1:-1])
    response = json.loads(trimmed)
    expected = set(unified.FIELDS) - {"subject_tags"} | {"container_label", "sent_with_date"}
    if not isinstance(response, dict) or not response.keys() & expected:
        raise ValueError("Unrecognized metadata reply")

    own = unified.cloud_text(text)
    near = {label: body.strip()[:unified.PREV_CHARS if label == "P1" else unified.NEAR_CHARS]
            for label, body in neighbours}
    result = {}

    def quote_of(value, *excerpts):
        quote = _text(value)
        return quote if quote and any(unified.quote_found(quote, excerpt) for excerpt in excerpts) else None

    def evidence_text(field, *, source=own, allow_unquoted=has_image):
        reported = response.get(field)
        if not isinstance(reported, dict):
            return None
        value, quote = _text(reported.get("value")), quote_of(reported.get("quote"), source)
        return {"value": value, "quote": quote} if value and (quote or allow_unquoted) else None

    for source, target in (("title", "title"), ("publication", "publication"), ("publication_date", "publicationDate")):
        if match := evidence_text(source, allow_unquoted=has_image and source != "publication_date"):
            result[target] = match
    if response.get("kind") in unified.KINDS:
        result["documentKind"] = response["kind"]
    for source, target in (("byline", "byline"), ("sender", "senders"), ("recipient", "recipients"),
                           ("sending_place", "sendingPlaces"), ("recipient_place", "recipientPlaces")):
        candidates = response.get(source)
        if not isinstance(candidates, list):
            continue
        for candidate in candidates:
            if not isinstance(candidate, dict) or not (name := _text(candidate.get("name"))):
                continue
            quote = quote_of(candidate.get("quote"), own)
            if quote or has_image:
                result.setdefault(target, []).append({"name": name, "quote": quote})
    if isinstance(timing := response.get("date"), dict):
        source = timing.get("source")
        source_text = own if source == "self" else near.get(source, "") if isinstance(source, str) else ""
        quote = quote_of(timing.get("quote"), source_text)
        year, month, day = (timing.get(part) for part in ("year", "month", "day"))
        if type(year) is int and _quote_has_year(quote, year):
            wire = str(year)
            if source == "self" and type(month) is int:
                wire += f"-{month:02}"
                if type(day) is int:
                    wire += f"-{day:02}"
            if _date(wire):
                result["documentDate"] = {"date": wire, "quote": quote,
                                          "uncertain": source != "self" or timing.get("date_uncertain") is True,
                                          "source": source}
    if isinstance(cue := response.get("enclosure"), dict):
        evidence = {}
        if cue.get("announces") is True and (quote := quote_of(cue.get("announces_quote"), own)):
            evidence["announcesQuote"] = quote
        if cue.get("sent_with_previous") is True and (quote := quote_of(cue.get("sent_with_quote"), own, near.get("P1", ""))):
            evidence["sentWithQuote"] = quote
            if date := evidence_text("sent_with_date", source=near.get("P1", ""), allow_unquoted=False):
                result["sentWith"] = date
        if evidence:
            result["enclosureCue"] = evidence
    if label := evidence_text("container_label"):
        result["containerLabel"] = {"text": label["value"], "quote": label["quote"]}
    return result
