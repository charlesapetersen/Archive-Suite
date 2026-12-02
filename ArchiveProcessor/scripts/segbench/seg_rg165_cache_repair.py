#!/usr/bin/env python3
"""W47.wh-seg-c3-settings: re-link every segmentation route's cached RG165 answers to RG165's rebuilt thumbnails.

Every window request hashes its 1600 px thumbnails' bytes (``data.file_hash``). RG165's were made in October on
macOS 26.6; the bench's thumbnail folder was emptied before 2026-12-01 and ``sips`` on macOS 27.2 rebuilt RG165's
with different bytes (Stanton's came out byte-identical; RG165's photos, Apple Vision text and prompts are
unchanged). So every route's RG165 request key changed and no cached answer hits, although the answers are there.

The old thumbnails are gone (no local snapshot predates the emptying; the FarmShare packs in Long term storage hold
only 1024 px re-encodes), so this finds each missed answer without the old bytes, three ways:
- a route that called from this Mac: its call log (``<namespace>-calls.jsonl``) records the collection, the window's
  page numbers and the time of every successful call, and the answer file is written within a second of that line;
- a cluster run imported by ``cluster_seg.py import``: the log's lines and one batch of answer files pair up in
  write order (``_import_order``), checked against every hit on the unchanged boxes;
- a gateway store: each reply carries its request record (box, span, model, settings).
A miss is re-linked only when exactly one answer matches; it is copied under the new key (the old file stays) and
listed in ``rg165-relinked.json`` in the bench cache. Every route's figures are then recomputed from the re-linked
answers and must equal the settings table's, which ``seg_pair_ties.py`` checks. On 2026-12-02: 296 answers, 37
windows on each of eight routes; every route's figure reproduced.

    python3 ops/autonomous/heavy-run.py run -- python3 seg_rg165_cache_repair.py [--write]

Without ``--write`` it resolves in memory and only reports. No model call, upload or key (``rescore.no_network``).
"""
from __future__ import annotations

import json
import re
import sys
from collections import Counter
from pathlib import Path

import data

BOX = "RG165"
SLACK_S = 1.5          # answer file mtime against its call-log line
PAGE = re.compile(r'\\?"page\\?"\s*:\s*(\d+)')
OK_EVENTS = {"call", "ok"}


def _log_times(ns: str) -> dict[tuple[int, ...], list[float]]:
    p = data.CACHE_DIR / f"{ns}-calls.jsonl"
    out: dict[tuple[int, ...], list[float]] = {}
    if not p.exists():
        return out
    for line in p.read_text().splitlines():
        try:
            r = json.loads(line)
        except ValueError:
            continue
        if r.get("collection") == BOX and r.get("event") in OK_EVENTS and "t" in r:
            out.setdefault(tuple(r["window"]), []).append(float(r["t"]))
    return out


_files: dict[str, list[tuple[float, Path]]] = {}
_logs: dict[str, dict] = {}


_imported: dict[str, dict | None] = {}


def _import_order(ns: str) -> dict | None:
    """{(collection, window): answer file} for a namespace a cluster run was imported into, else None.

    ``cluster_seg.py import`` rewrites the call log from the run and writes the answers in the same order, so the
    log's lines and one batch of answer files (consecutive by mtime, within seconds) pair up one to one. Their call
    times are the node's, not the files'. The batch counts only when every answer names exactly its line's pages."""
    if ns in _imported:
        return _imported[ns]
    _imported[ns] = None
    p = data.CACHE_DIR / f"{ns}-calls.jsonl"
    d = data.CACHE_DIR / "responses" / ns
    if not p.exists() or not d.exists():
        return None
    lines = [json.loads(x) for x in p.read_text().splitlines() if x.strip()]
    if not lines or not all("run" in x for x in lines):
        return None
    fs = sorted((f.stat().st_mtime_ns, f) for f in d.glob("*/*.json"))
    n = len(lines)
    for s in range(len(fs) - n + 1):
        seg = fs[s:s + n]
        if seg[-1][0] - seg[0][0] > 5e9:
            continue
        if all(_pages(f) == set(x["window"]) for x, (_, f) in zip(lines, seg)):
            _imported[ns] = {(x["collection"], tuple(x["window"])): f for x, (_, f) in zip(lines, seg)}
            break
    return _imported[ns]


def _candidates(ns: str, window: tuple[int, ...]) -> list[Path]:
    m = _import_order(ns)
    if m is not None:
        return [m[(BOX, window)]] if (BOX, window) in m else []
    if ns not in _files:
        d = data.CACHE_DIR / "responses" / ns
        _files[ns] = sorted((f.stat().st_mtime, f) for f in d.glob("*/*.json")) if d.exists() else []
        _logs[ns] = _log_times(ns)
    found = set()
    for t in _logs[ns].get(window, []):
        for m, f in _files[ns]:
            if abs(m - t) <= SLACK_S and _pages(f) in (set(window), None):
                found.add(f)
    return sorted(found)


def _pages(f: Path) -> set[int] | None:
    """The page numbers an answer names, or None when its format names none (then the time alone decides)."""
    got = {int(x) for x in PAGE.findall(f.read_text())}
    return got or None


def _context():
    """(collection name, window page numbers) of the request being looked up, from the caller's frames."""
    f = sys._getframe(2)
    while f is not None:
        loc = f.f_locals
        col = loc.get("col")
        nums = loc.get("nums")
        if col is not None and hasattr(col, "name") and isinstance(nums, (list, tuple)) and nums:
            return col.name, tuple(nums)
        f = f.f_back
    return None, None


def _local(name: str):
    f = sys._getframe(2)
    while f is not None:
        if name in f.f_locals:
            return f.f_locals[name]
        f = f.f_back
    return None


_replies: dict[Path, list[tuple[Path, dict]]] = {}


def _gateway_candidates(store: Path, window: tuple[int, ...], body: dict) -> list[Path]:
    """The store's replies to this box, span, model and settings (the prompt is the store's own arm)."""
    if store not in _replies:
        _replies[store] = []
        for f in sorted((store / "replies").glob("*.json")):
            r = json.loads(f.read_text())
            if r.get("request", {}).get("box") == BOX:
                _replies[store].append((f, r["request"]))
    want = {k: body.get(k) for k in ("max_tokens", "reasoning_effort", "response_format")}
    out = []
    for f, req in _replies[store]:
        s = req.get("settings", {})
        if (req.get("span") == [window[0], window[-1]] and req.get("model") == body.get("model")
                and not req.get("whole") and all(s.get(k) == v for k, v in want.items())):
            out.append(f)
    return out


def main() -> None:
    write = "--write" in sys.argv[1:]
    import rescore
    rescore.no_network()
    orig_get = data.ResponseCache.get
    relinked: list[dict] = []
    unresolved: Counter = Counter()
    hits: set = set()

    def get(self, key):
        v = orig_get(self, key)
        name, window = _context()
        if v is not None:
            hits.add((self.dir.name, name, window, key))
            return v
        if name != BOX:
            return None
        ns = self.dir.name
        c = _candidates(ns, window)
        if len(c) != 1:
            unresolved[(ns, len(c))] += 1
            return None
        relinked.append({"namespace": ns, "window": list(window), "from": c[0].name, "to": f"{key}.json"})
        if write:
            self.put(key, json.loads(c[0].read_text()))
            return orig_get(self, key)
        return json.loads(c[0].read_text())

    data.ResponseCache.get = get

    # The gateway routes keep their replies in their own store (seg_lincoln_gateway.cached, STORE swapped per arm),
    # and each reply carries its request record: box, span, model, route and settings. Those decide the match.
    import seg_lincoln_gateway as LG
    orig_cached = LG.cached

    def cached(key):
        v = orig_cached(key)
        if v is not None:
            return v
        name, window = _context()
        body = _local("body")
        if name != BOX or not isinstance(body, dict):
            return None
        store = LG.STORE
        c = _gateway_candidates(store, window, body)
        if len(c) != 1:
            unresolved[(store.name, len(c))] += 1
            return None
        relinked.append({"namespace": store.name, "window": list(window), "from": c[0].name, "to": f"{key}.json"})
        reply = json.loads(c[0].read_text())
        if write:
            dest = store / "replies" / f"{key}.json"
            tmp = dest.with_suffix(".tmp")
            tmp.write_text(json.dumps(reply))
            tmp.replace(dest)
            return orig_cached(key)
        return reply

    LG.cached = cached
    import seg_pair_ties as S
    flags, cols = S.route_labels()
    # The import-order pairing, checked against the boxes whose thumbnails did not change: each of their hits must be
    # the very file the pairing gives that window.
    for ns, m in _imported.items():
        if m is None:
            continue
        seen = [(col, w, k) for (n, col, w, k) in hits if n == ns and col != BOX]
        wrong = [(col, w) for col, w, k in seen if (col, w) in m and m[(col, w)].stem != k]
        if wrong or not seen:
            raise SystemExit(f"{ns}: the import-order pairing disagrees with {len(wrong)} of {len(seen)} hits")
        print(f"{ns}: import-order pairing agrees with all {len(seen)} hits on the unchanged boxes")
    by_ns = Counter(r["namespace"] for r in relinked)
    print(f"re-linked {len(relinked)} RG165 answers{' (written)' if write else ' (dry run)'}: {dict(by_ns)}")
    if unresolved:
        print(f"unresolved misses (namespace, candidates): {dict(unresolved)}")
    if write:
        out = data.CACHE_DIR / "rg165-relinked.json"
        out.write_text(json.dumps(relinked, indent=1))
        print(f"manifest: {out}")


if __name__ == "__main__":
    main()
