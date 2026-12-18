#!/usr/bin/env python3
"""compact-item-notes.py — archive old checkpoint history out of execution-plans/items/<TAG>.md.

WHY (owner, 2026-12-18; W52.ops-item-notes-compaction-and-guard): item notes of 50-120 KB are read whole by
every session that continues the item, and median tokens per item rose 6.72M -> 11.47M (W40.token-fix).

A "checkpoint section" is a `## ` section whose heading carries a date (2026-12-09, 12-10, Dec 9 ...). Undated
sections (spec, standing rules) and the preamble are always kept. The newest KEEP dated sections stay; older
ones are APPENDED, verbatim, to execution-plans/items-archive/<TAG>.md and replaced by one pointer line.
If the note is still over TARGET bytes, KEEP is lowered (down to 1) until it fits.

  compact-item-notes.py [--check] [--apply] [--keep N] [--target BYTES] [--limit BYTES] [FILE ...]
  --check   report notes over --limit (default 30000); exit 1 if any is over. Never writes. (default mode)
  --apply   compact every note over --limit (or the FILEs given).
Archives are not read by sessions; item-brief.py and the budget guard ignore items-archive/.
"""
import argparse, glob, os, re, sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ITEMS = os.path.join(ROOT, "execution-plans", "items")
ARCH = os.path.join(ROOT, "execution-plans", "items-archive")
DATE = re.compile(r"\b(20\d\d-\d\d-\d\d|\d\d-\d\d|(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]* \d{1,2})\b")
MARK = "<!-- archived-checkpoints:"

def split(text):
    """Return (preamble, [section strings]) split at `## ` headings outside code fences."""
    parts, cur, fence = [], [], False
    for line in text.splitlines(keepends=True):
        if line.startswith("```"):
            fence = not fence
        if not fence and line.startswith("## ") and cur is not None and (cur or parts or True):
            parts.append("".join(cur)); cur = []
        cur.append(line)
    parts.append("".join(cur))
    return parts[0], parts[1:]

def compact(path, keep, target):
    text = open(path, encoding="utf-8").read()
    pre, secs = split(text)
    dated = [i for i, s in enumerate(secs) if DATE.search(s.splitlines()[0]) and not s.startswith(MARK)]
    for k in range(keep, 0, -1):
        old = dated[:-k] if len(dated) > k else []
        if not old:
            return None
        drop = set(old)
        kept = [s for i, s in enumerate(secs) if i not in drop]
        note = "%s %d older checkpoint sections moved to execution-plans/items-archive/%s -->\n\n" % (
            MARK, len(old), os.path.basename(path))
        out = pre + note + "".join(kept)
        if len(out.encode()) <= target or k == 1:
            break
    tag = os.path.basename(path)
    os.makedirs(ARCH, exist_ok=True)
    ap = os.path.join(ARCH, tag)
    hdr = "" if os.path.exists(ap) else "# %s — archived checkpoint history (not read by sessions)\n\n" % tag[:-3]
    with open(ap, "a", encoding="utf-8") as f:
        f.write(hdr + "".join(secs[i] for i in old))
    with open(path, "w", encoding="utf-8") as f:
        f.write(out)
    return len(text.encode()), len(out.encode()), len(old)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="*")
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--keep", type=int, default=3)
    ap.add_argument("--target", type=int, default=20000)
    ap.add_argument("--limit", type=int, default=30000)
    a = ap.parse_args()
    files = a.files or sorted(glob.glob(os.path.join(ITEMS, "*.md")))
    over = [f for f in files if os.path.getsize(f) > a.limit]
    if not a.apply:
        for f in over:
            print("item-notes OVER %d > %d: %s" % (os.path.getsize(f), a.limit, os.path.relpath(f, ROOT)))
        if over:
            print("  fix: python3 ops/autonomous/compact-item-notes.py --apply")
        return 1 if over else 0
    for f in over:
        r = compact(f, a.keep, a.target)
        print("%s: %s" % (os.path.basename(f), "nothing archivable (no dated sections beyond keep)" if r is None
              else "%d -> %d bytes, %d sections archived" % (r[0], r[1], r[2])))
    return 0

sys.exit(main())
