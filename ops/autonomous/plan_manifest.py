#!/usr/bin/env python3
"""Plan manifests: every active execution plan names its child items, and none drops out silently.

WHY THIS EXISTS (W52.ops-plan-completeness-guard, owner 2026-12-17). Two parent plans were orphaned on handoff:
`colab-dec27-finetune-plan.md` lost its unqueued stages and `LOCAL_MODEL_INTEGRATION.md` lost its link from the
tracker, and no check noticed, because every existing guard reads checkbox state in SUITE_TODO.md and the plan
and none reads `execution-plans/*.md` at all. This module is the shared parser behind two guards:

  * `check-plan-sync.sh` (warn-only, health gate + upkeep): every active top-level `execution-plans/*.md`
    (not `items/`, not one marked `<!-- plan-status: reference -->` or `<!-- plan-status: retired -->`) is
    linked in SUITE_TODO.md §"Active execution plans", carries a `<!-- plan-manifest ... -->` block naming its
    child tags and a `closeout:` tag, and every listed tag is open in SUITE_TODO.md, `[x]` in
    SUITE_TODO_DONE.md, or marked DONE / SKIPPED / SUPERSEDED / MERGED:<TAG>.
  * plan-edit.py Gate 5 (blocking): a `*-close` / `*-archive-close` item, or one whose entry says
    `closes: execution-plans/<file>.md`, cannot be completed while a manifest child is still unresolved or the
    plan still has an open `[ ]` checkbox, unless closed as `--partial REASON --followup OPEN_TAG`.

MANIFEST FORMAT (an HTML comment, so it renders as nothing):

    <!-- plan-manifest
    plan: execution-plans/<file>.md
    closeout: <TAG>
    items:
      - <stage>: <TAG> (OPEN)            a child item, resolved by its tracker state
      - <stage>: DONE (<commit or note>) finished without its own tracker entry
      - <stage>: SKIPPED (<why>) | SUPERSEDED (<why>) | MERGED:<TAG> (<why>)
      - <stage>: <TAG> (STANDING)        a standing/recurring item: never "done", so Gate 5 ignores it
    -->

Read-only. Python 3 standard library only (system /usr/bin/python3).
"""
import re
import sys
from pathlib import Path

TAG_RE = r"[A-Za-z0-9][A-Za-z0-9_-]*\.[A-Za-z0-9._-]*[A-Za-z0-9]"
STATUS_WORDS = ("DONE", "SKIPPED", "SUPERSEDED")
# Both markers must open their own line, so a quoted or inline mention (`<!-- plan-status: retired -->` in prose)
# neither exempts a plan nor shadows its real manifest.
STATUS_MARK = re.compile(r"^[ \t]*<!--\s*plan-status:\s*(reference|retired)\b", re.I | re.M)
MANIFEST_BLOCK = re.compile(r"^[ \t]*<!--\s*plan-manifest\b(.*?)-->", re.S | re.M)
STANDING_NOTE = re.compile(r"\((?:[^)]*,\s*)?STANDING\s*[,)]")
ACTIVE_HEADING = "## Active execution plans"


def _tracker_tags(text, ticked):
    """Leading tags of column-0 `[ ]` (or `[x]`) bullets, skipping fences and blockquotes."""
    tags = set()
    infence = False
    box = r"\[[xX]\]" if ticked else r"\[ \]"
    for line in (text or "").splitlines():
        if re.match(r"^\s*(```|~~~)", line):
            infence = not infence
            continue
        if infence or re.match(r"^\s*>", line):
            continue
        m = re.match(r"^[-*]\s+" + box + r"\s*", line)
        if not m:
            continue
        rest = re.sub(r"^\*+\s*", "", line[m.end():]).lstrip("`")
        t = re.match(TAG_RE, rest)
        if t:
            tags.add(t.group(0))
    return tags


def open_tags(todo_text):
    return _tracker_tags(todo_text, ticked=False)


def done_tags(done_text):
    return _tracker_tags(done_text, ticked=True)


def _unfenced(text):
    """text with fenced code blocks blanked (line count kept), so a fenced example is never read as a marker."""
    out, infence = [], False
    for line in (text or "").splitlines():
        if re.match(r"^\s*(```|~~~)", line):
            infence = not infence
            out.append("")
            continue
        out.append("" if infence else line)
    return "\n".join(out)


def plan_status(text):
    m = STATUS_MARK.search(_unfenced(text))
    return m.group(1).lower() if m else None


def parse_manifest(text):
    """Return {"closeout": str|None, "plan": str|None, "entries": [(stage, kind, value, raw)]} or None.

    kind is "status" (value DONE/SKIPPED/SUPERSEDED), "merged" (value = target tag), "tag" (value = tag) or
    "bad" (unparseable). A tag entry whose note says STANDING has kind "standing"."""
    m = MANIFEST_BLOCK.search(_unfenced(text))
    if not m:
        return None
    out = {"closeout": None, "plan": None, "entries": []}
    in_items = False
    for raw in m.group(1).splitlines():
        line = raw.strip()
        if not line:
            continue
        kv = re.match(r"^(closeout|plan|deadline|items)\s*:\s*(.*)$", line)
        if kv and not raw.startswith((" ", "\t")) and not line.startswith("-"):
            key, val = kv.group(1), kv.group(2).strip()
            if key == "items":
                in_items = True
            elif key in ("closeout", "plan"):
                t = val.split()[0].strip("`") if val else None
                out[key] = t or None
            continue
        if not in_items:
            continue
        if not line.startswith("-"):
            out["entries"].append(("", "bad", line, line))   # a typo must not hide a child
            continue
        item = line[1:].strip()
        stage = ""
        sm = re.match(r"^([^\s:]+):\s+(.*)$", item)
        if sm and sm.group(1).upper() not in STATUS_WORDS and not sm.group(1).upper().startswith("MERGED"):
            stage, item = sm.group(1), sm.group(2).strip()
        item = item.lstrip("`")
        word = re.match(r"^(DONE|SKIPPED|SUPERSEDED)\b", item, re.I)
        merged = re.match(r"^MERGED:\s*`?(" + TAG_RE + ")", item, re.I)
        tag = re.match(TAG_RE, item)
        if word:
            out["entries"].append((stage, "status", word.group(1).upper(), raw.strip()))
        elif merged:
            out["entries"].append((stage, "merged", merged.group(1), raw.strip()))
        elif tag:
            kind = "standing" if STANDING_NOTE.search(item[tag.end():]) else "tag"
            out["entries"].append((stage, kind, tag.group(0), raw.strip()))
        else:
            out["entries"].append((stage, "bad", item, raw.strip()))
    return out


def active_section(todo_text):
    """The text of SUITE_TODO.md §"Active execution plans", up to the next `## ` heading."""
    lines = (todo_text or "").splitlines()
    for i, line in enumerate(lines):
        if line.startswith(ACTIVE_HEADING):
            j = i + 1
            while j < len(lines) and not lines[j].startswith("## "):
                j += 1
            return "\n".join(lines[i:j])
    return ""


def sync_issues(repo, todo_text=None, done_text=None):
    """List problems for check-plan-sync.sh: [(plan_file, message)]."""
    repo = Path(repo)
    if todo_text is None:
        todo_text = (repo / "SUITE_TODO.md").read_text(encoding="utf-8", errors="replace")
    if done_text is None:
        p = repo / "SUITE_TODO_DONE.md"
        done_text = p.read_text(encoding="utf-8", errors="replace") if p.is_file() else ""
    opened, finished = open_tags(todo_text), done_tags(done_text)
    section = active_section(todo_text)
    issues = []
    for plan in sorted((repo / "execution-plans").glob("*.md")):
        text = plan.read_text(encoding="utf-8", errors="replace")
        if plan_status(text):
            continue
        name = plan.name
        if not re.search(r"(?<![A-Za-z0-9_.-])" + re.escape(name) + r"(?![A-Za-z0-9_-])", section):
            issues.append((name, f'not linked in SUITE_TODO.md §"Active execution plans"'))
        man = parse_manifest(text)
        if man is None:
            issues.append((name, "no <!-- plan-manifest --> block (or mark it <!-- plan-status: reference|retired -->)"))
            continue
        if not man["closeout"]:
            issues.append((name, "plan-manifest has no closeout: tag"))
        elif man["closeout"] not in opened and man["closeout"] not in finished:
            issues.append((name, f"closeout {man['closeout']} is neither open in SUITE_TODO.md nor done in SUITE_TODO_DONE.md"))
        if not man["entries"]:
            issues.append((name, "plan-manifest lists no items"))
        for stage, kind, value, raw in man["entries"]:
            label = f"{stage}: " if stage else ""
            if kind == "bad":
                issues.append((name, f"unrecognised manifest entry '{raw}' (want a TAG, DONE, SKIPPED, SUPERSEDED or MERGED:TAG)"))
            elif kind in ("tag", "standing", "merged") and value not in opened and value not in finished:
                issues.append((name, f"{label}{value} is neither open in SUITE_TODO.md nor done in SUITE_TODO_DONE.md — "
                                     "queue it, or mark it SKIPPED/SUPERSEDED/MERGED:<TAG>"))
    return issues


def close_blockers(plan_text, closing_tag, plan_open_tags, done_set, check_boxes=True):
    """Gate 5: reasons a closeout of this plan must not be ticked yet.

    plan_open_tags: tags still `[ ]` in the plan's WORK QUEUE or SUITE_TODO.md; done_set: tags known done.
    A child resolves only once done, DONE/SKIPPED/SUPERSEDED, or MERGED into a done tag; STANDING children and
    the closeout itself are exempt. A plan with no manifest is a blocker (removing it must not bypass the gate).
    Every open `[ ]` checkbox in the plan file is a blocker as well, unless check_boxes is False (the closing
    commit deleted the plan, per the delete-a-shipped-plan convention: its children are still checked)."""
    reasons = []
    man = parse_manifest(plan_text)
    if man is None or not man["entries"]:
        if not plan_status(plan_text):
            reasons.append("the plan has no plan-manifest listing its children")
    else:
        for stage, kind, value, raw in man["entries"]:
            if kind in ("status", "standing") or value == closing_tag:
                continue
            label = f"{stage}: " if stage else ""
            if kind == "bad":
                reasons.append(f"unrecognised manifest entry '{raw}'")
            elif value in plan_open_tags or value not in done_set:
                reasons.append(f"{label}{value} is not finished")
    if not check_boxes:
        return reasons
    open_boxes = sum(1 for line in _unfenced(plan_text).splitlines() if re.match(r"^\s*[-*]\s+\[ \]", line))
    if open_boxes:
        reasons.append(f"{open_boxes} open [ ] checkbox(es) remain in the plan")
    return reasons


def closes_target(tag, entry_text, plans):
    """The execution plan an item closes, as a repo-relative path, or None.

    Named by `closes: execution-plans/<file>.md` in the item's entry; failing that, a `*-close` item is matched
    to the plan whose manifest names it as `closeout:`. plans: {relative path: text} of the top-level plans at
    the closing commit (or the working tree when there is no commit)."""
    m = re.search(r"closes:\s*`?(execution-plans/[A-Za-z0-9._/-]+\.md)", entry_text or "")
    if m:
        target = m.group(1)
        if any(part in ("", ".", "..") for part in target.split("/")):
            raise ValueError(f"closes: path {target} must name a file under execution-plans/ without . or ..")
        return target
    if not re.search(r"-close$", tag):
        return None
    for rel in sorted(plans):
        man = parse_manifest(plans[rel])
        if man and man["closeout"] == tag:
            return rel
    return None


def main(argv):
    if len(argv) < 2 or argv[1] != "check":
        print("usage: plan_manifest.py check [REPO]", file=sys.stderr)
        return 2
    repo = Path(argv[2]) if len(argv) > 2 else Path(__file__).resolve().parent.parent.parent
    if not (repo / "SUITE_TODO.md").is_file():
        print(f"check-plan-sync: no SUITE_TODO.md under {repo}", file=sys.stderr)
        return 2
    issues = sync_issues(repo)
    if not issues:
        print("  ✓ plan-sync: every active execution plan is linked, has a manifest, and every child is tracked")
        return 0
    print(f"  ⚠ plan-sync: {len(issues)} problem(s) with active execution plans:")
    for name, msg in issues:
        print(f"      {name}: {msg}")
    print("      Fix: link the plan in SUITE_TODO.md §\"Active execution plans\", add or update its plan-manifest,")
    print("      queue each unqueued stage, or mark a reference/retired plan with <!-- plan-status: reference -->.")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
