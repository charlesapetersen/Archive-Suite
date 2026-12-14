#!/usr/bin/env python3
"""Whole-work split checks for the private Zotero note-link dataset."""

from collections import defaultdict
from contextlib import closing
import hashlib
import json
from pathlib import Path
import re
import sqlite3
import unicodedata


HOLDOUTS = (
    "zotero-printed-note-holdouts.json",
    "zotero-citation-holdouts.json",
)
OPTIONAL_HOLDOUTS = (
    "zotero-note-link-w52-fresh-test.json",
)
REGISTRY = "zotero-note-link-split.json"
MASTER_INVENTORY = "note-link-master-inventory.v3.json"
ROLES = {"validation", "pilot_test", "final_joint_test"}
OPTIONAL_ROLES = {"w52_fresh_test"}
REQUIRED_MASTER_POOLS = (
    "v2_train",
    "v2_val",
    "prior_diagnostic_5",
    "w52_sealed8_diagnostic_only",
    "def_router_final_7",
    "numbered_endnotes_7",
    "permanent_printed_note_holdouts",
    "permanent_citation_holdouts",
)

ATTACHMENTS = """
    SELECT a.key, a.libraryID, ia.path, ia.parentItemID, t.typeName
    FROM itemAttachments ia
    JOIN items a ON a.itemID = ia.itemID
    LEFT JOIN items p ON p.itemID = ia.parentItemID
    LEFT JOIN itemTypes t ON t.itemTypeID = p.itemTypeID
    WHERE ia.contentType = 'application/pdf' AND ia.path LIKE 'storage:%'
      AND NOT EXISTS (SELECT 1 FROM deletedItems d
                      WHERE d.itemID IN (a.itemID, p.itemID))
"""

FIELDS = """
    SELECT f.fieldName, v.value
    FROM itemData d JOIN fields f ON f.fieldID = d.fieldID
    JOIN itemDataValues v ON v.valueID = d.valueID
    WHERE d.itemID = ?
"""


def load(path):
    return json.loads(path.read_text())


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def title_keys(value):
    if not value:
        return set()
    keys = set()
    for title in (value, re.split(r"[:：]", value, maxsplit=1)[0]):
        folded = unicodedata.normalize("NFKD", title.casefold())
        normalized = " ".join(re.findall(r"[^\W_]+", "".join(
            c for c in folded if not unicodedata.combining(c)
        )))
        if normalized:
            keys.add(normalized)
            keys.add(normalized.removeprefix("the "))
    return keys


def doi_keys(value):
    return set(re.findall(r"10\.\d{4,9}/[^\s<>;,]+", (value or "").casefold()))


def isbn_keys(value):
    keys = set()
    for raw in re.split(r"[,;\s]+(?=\d{9}|97[89])", (value or "").upper()):
        number = re.sub(r"[^0-9X]", "", raw)
        if re.fullmatch(r"\d{9}[0-9X]", number):
            stem = "978" + number[:9]
            number = stem + str(-sum(int(d) * (1 + 2 * (i % 2))
                                     for i, d in enumerate(stem)) % 10)
        if re.fullmatch(r"\d{13}", number):
            keys.add(number)
    return keys


def identities(row):
    keys = {row["attachment_key"]}
    for field in ("other_attachment_keys_for_work", "other_attachment_keys_in_same_work_family",
                  "attachment_aliases"):
        keys.update(row.get(field, []))
    fields = {
        "attachment": keys,
        "sha256": {row["sha256"].lower()} if row.get("sha256") else set(),
        "doi": doi_keys(row.get("doi")),
        "isbn": isbn_keys(row.get("isbn")),
        "title": set().union(*(title_keys(row.get(name)) for name in (
            "title", "normalized_work_title", "parent_title", "normalized_parent_title",
        ))),
    }
    return {(field, value) for field, values in fields.items() for value in values if value}


class Library:
    """Resolve attachment and parent metadata from the local Zotero catalog."""

    def __init__(self, database):
        self.storage = database.parent / "storage"
        wal = database.with_name(database.name + "-wal")
        self.attachments = defaultdict(list)
        self.siblings = defaultdict(set)
        self.metadata = {}
        # Immutable SQLite avoids writing lock/journal files beside the owner's database.
        # Refuse an uncheckpointed catalog rather than silently omitting its updates.
        initial = database.stat()
        if wal.exists() and wal.stat().st_size:
            raise ValueError("Zotero catalog has uncheckpointed updates")
        with closing(sqlite3.connect(database.as_uri() + "?mode=ro&immutable=1", uri=True)) as db:
            for key, library, path, parent, kind in db.execute(ATTACHMENTS):
                self.attachments[key].append((library, path, parent, kind))
                self.siblings[parent].add(key)
                if parent is not None and parent not in self.metadata:
                    self.metadata[parent] = dict(db.execute(FIELDS, (parent,)))
        if (database.stat().st_mtime_ns != initial.st_mtime_ns
                or (wal.exists() and wal.stat().st_size)):
            raise ValueError("Zotero catalog changed during inventory")

    def resolve(self, key):
        rows = self.attachments.get(key, [])
        if len(rows) != 1 or not re.fullmatch(r"[A-Z0-9]{8}", key):
            raise ValueError("Attachment identity is missing or ambiguous")
        _, path, parent, kind = rows[0]
        metadata = self.metadata.get(parent, {})
        filename = path.removeprefix("storage:")
        if Path(filename).name != filename:
            raise ValueError("Unexpected Zotero storage path")
        source = self.storage / key / filename
        if not metadata.get("title"):
            raise ValueError("Attachment lacks a bibliographic title")
        parent_title = next((metadata[f] for f in ("bookTitle", "proceedingsTitle",
                            "encyclopediaTitle", "dictionaryTitle") if metadata.get(f)), "")
        if kind == "bookSection" and not parent_title:
            raise ValueError("Book chapter lacks a parent volume title")
        return source, {
            "attachment_key": key,
            "attachment_aliases": sorted(self.siblings[parent] - {key}),
            "title": metadata["title"],
            "parent_title": parent_title,
            "doi": metadata.get("DOI", ""),
            "isbn": metadata.get("ISBN", ""),
            "kind": kind,
        }


def _collect_holdout_rows(rows, library, reserved):
    for row in rows:
        if not row.get("sha256") or not (row.get("title") or row.get("normalized_work_title")):
            raise ValueError("Reserved inventory has an incomplete identity")
        reserved.update(identities(row))
        # Metadata only. Do not open reserved PDFs even to refresh their stored hashes.
        _, current = library.resolve(row["attachment_key"])
        reserved.update(identities(current))
        for field in ("other_attachment_keys_for_work",
                      "other_attachment_keys_in_same_work_family"):
            for alias in row.get(field, []):
                if alias in library.attachments:
                    _, current = library.resolve(alias)
                    reserved.update(identities(current))


def _extract_rows(doc):
    """Normalize `titles` vs `works` registry schemas."""
    if isinstance(doc, list):
        return doc
    if isinstance(doc, dict):
        if "titles" in doc and isinstance(doc["titles"], list):
            return doc["titles"]
        if "works" in doc and isinstance(doc["works"], list):
            return doc["works"]
    raise ValueError("Registry JSON must contain a 'titles' or 'works' list")


def reserved_identities(directory, library, *, strict=False):
    reserved = set()
    for name in HOLDOUTS:
        path = directory / name
        if not path.is_file():
            raise FileNotFoundError(f"Required reserved holdout registry missing: {path}")
        rows = _extract_rows(load(path))
        if not rows or {row.get("role") for row in rows} != ROLES:
            raise ValueError("Reserved inventory must cover validation and both test splits")
        _collect_holdout_rows(rows, library, reserved)
    for name in OPTIONAL_HOLDOUTS:
        path = directory / name
        if not path.exists():
            if strict:
                raise FileNotFoundError(f"Required holdout registry missing in strict mode: {path}")
            continue
        rows = _extract_rows(load(path))
        if not rows or not {row.get("role") for row in rows} <= OPTIONAL_ROLES:
            raise ValueError(f"Optional reserved inventory {name} has invalid roles")
        _collect_holdout_rows(rows, library, reserved)
    return reserved


def verify_all_pairs_disjoint(pools, *, require_nonempty_pools=()):
    """Enforce complete all-pairs and intra-pool family-level disjointness across named work pools."""
    for req in require_nonempty_pools:
        if req not in pools or not pools[req]:
            raise ValueError(f"Required pool {req!r} is missing or empty")

    seen = {}  # (kind, value) -> (pool_name, work_key)
    collisions = []
    pool_counts = {}
    for pool_name, rows in pools.items():
        pool_counts[pool_name] = len(rows)
        for row in rows:
            wk = str(row.get("attachment_key") or row.get("work_key") or "").strip()
            if not wk:
                raise ValueError(f"Pool {pool_name!r} has row missing attachment_key/work_key")
            row_norm = dict(row)
            row_norm["attachment_key"] = wk
            if not row_norm.get("sha256") and row_norm.get("pdf_sha256"):
                row_norm["sha256"] = row_norm["pdf_sha256"]
            for kind, val in sorted(identities(row_norm)):
                prev = seen.get((kind, val))
                if prev is not None:
                    prev_pool, prev_wk = prev
                    if prev_pool != pool_name or prev_wk != wk:
                        safe_val = hashlib.sha256(val.encode("utf-8")).hexdigest()[:16] if kind == "title" else val
                        collisions.append({
                            "layer": kind,
                            "pool_a": prev_pool,
                            "work_a": prev_wk,
                            "pool_b": pool_name,
                            "work_b": wk,
                            "identifier": safe_val,
                        })
                else:
                    seen[(kind, val)] = (pool_name, wk)

    if collisions:
        preview = "; ".join(
            f"{c['layer']}({c['pool_a']}:{c['work_a']} vs {c['pool_b']}:{c['work_b']} [{c['identifier']}])"
            for c in collisions[:8]
        )
        raise ValueError(f"All-pairs disjointness FAILED with {len(collisions)} collision(s): {preview}")

    return {
        "status": "DISJOINT_OK",
        "pool_counts": pool_counts,
        "pairs_checked": len(pools) * (len(pools) - 1) // 2,
        "collisions": [],
    }


def load_master_inventory(path):
    """Fail-hard loader for `.maintenance/note-link-master-inventory.v3.json`."""
    p = Path(path)
    if not p.is_file():
        raise FileNotFoundError(f"Master exclusion inventory missing: {p}")
    doc = load(p)
    if doc.get("schema_version") != "note-link-master-inventory.v3":
        raise ValueError(f"Unexpected master inventory schema_version: {doc.get('schema_version')!r}")
    if not isinstance(doc.get("disjoint_pools"), dict):
        raise ValueError("Master inventory missing 'disjoint_pools' object")
    return doc


def verify_master_inventory(path):
    """Verify required pools, >=5 diagnostic keys, and complete all-pairs disjointness."""
    doc = load_master_inventory(path)
    pools = doc["disjoint_pools"]
    diag = pools.get("prior_diagnostic_5") or []
    if len(diag) < 5:
        raise ValueError(f"Master inventory must include all 5 prior diagnostic keys, found {len(diag)}")
    report = verify_all_pairs_disjoint(pools, require_nonempty_pools=REQUIRED_MASTER_POOLS)
    report["schema_version"] = doc["schema_version"]
    return report


def require_train(row, reserved):
    if row.get("split") != "train" or not str(row.get("family_review", "")).strip():
        raise ValueError("Source lacks train assignment and work-family review")
    if not row.get("title") or not re.fullmatch(r"[a-f0-9]{64}", row.get("sha256", "")):
        raise ValueError("Training source identity is incomplete")
    matches = reserved & identities(row)
    if matches:
        fields = ", ".join(sorted({field for field, _ in matches}))
        raise ValueError(f"Training source overlaps a reserved work ({fields})")


def checked_sources(rows, library, reserved):
    if not rows:
        raise ValueError("No train sources registered")
    checked = {}
    for row in rows:
        require_train(row, reserved)
        key = row["attachment_key"]
        if key in checked:
            raise ValueError("Duplicate training attachment")
        source, current = library.resolve(key)
        # Check current catalog metadata before opening the PDF. Compare the bytes to
        # the pinned digest, which was itself screened against the reserved inventory.
        require_train({**row, **current}, reserved)
        if digest(source) != row["sha256"]:
            raise ValueError("Registered training attachment bytes have changed")
        checked[key] = (source, row)
    return checked


def page_source(ref, checked):
    """Resolve a page or derivative to its verified original, never to an input path."""
    if set(ref) != {"attachment_key", "source_sha256", "pdf_page"}:
        raise ValueError("Page reference must identify its registered original")
    key = ref["attachment_key"]
    if key not in checked:
        raise ValueError("Page or derivative comes from an unregistered attachment")
    source, row = checked[key]
    if ref["source_sha256"] != row["sha256"]:
        raise ValueError("Page or derivative does not match its original digest")
    if type(ref["pdf_page"]) is not int or ref["pdf_page"] < 1:
        raise ValueError("Expected a one-based physical PDF page")
    return source
