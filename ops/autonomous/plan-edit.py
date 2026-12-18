#!/usr/bin/env python3
"""Atomic region-bounded plan edits under the lock also held by idle compaction."""
import contextlib
import fcntl
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.realpath(__file__))


# hooks.py's HOLD_MARK, and the markers a note must not smuggle into a queue line.
HOLD = re.compile(r"\[hold\]|needs:\s*owner", re.I)
MARKERS = re.compile(r"\((?:blocked-on|uses|cluster|lane|needs|effort|agents?|overflow|rotate)\s*:", re.I)
PROCESSOR_PACK = "W40.g3"
REGULAR_QUEUE = "### Regular queue — other work\n"
OPEN_CHECKBOX = re.compile(r"\s*[-*]\s+\[ \]")
ANY_CHECKBOX = re.compile(r"^\s*[-*]\s+\[[ xX]\]", re.M)
WEAK_VERIFICATION = re.compile(
    r"^(?:unit\s+tests?(?:\s+only)?|code\s+read(?:\s+only)?|build(?:\s+only)?|compiles?(?:\s+only)?|"
    r"none|n/?a|skipped|not\s+checked|unverified|no\s+vm(?:\s+run)?)$|"
    r"\b(?:unit\s+tests?\s+only|code\s+read\s+only|build\s+only|no\s+vm\s+run|not\s+run\s+in\s+(?:the\s+)?app)\b",
    re.I,
)
IN_APP_VERIFY_HINT = re.compile(r"\b(?:tart\s+vm|xcuitest|in-app\s+check|real[\s-]+batch|dogfood)\b", re.I)
VERIFY_TAG_HINT = re.compile(r"(?:dogfood-build|combined-app-check|vm-check|vm-verify|vm-verification)", re.I)
MULTI_FINDING_HINT = re.compile(r"\bfindings?\s+\d+\s*(?:,|&|and|–|-)|\bS-\d+/S?-?\d+", re.I)


def _parse_complete_args(values):
    """Parse `complete TAG SHA RESULT [--verified ...] [--receipt-file ...] [--partial ... --followup ...] [--reconciled ...]`."""
    pos = []
    opts = {"verified": None, "receipt_file": None, "partial": None, "followup": None, "reconciled": None}
    flag_map = {
        "--verified": "verified",
        "--receipt-file": "receipt_file",
        "--partial": "partial",
        "--followup": "followup",
        "--reconciled": "reconciled",
    }
    i = 0
    while i < len(values):
        tok = values[i]
        if tok in flag_map:
            if i + 1 >= len(values):
                raise ValueError(f"missing value for {tok}")
            key = flag_map[tok]
            if opts[key] is not None:
                raise ValueError(f"duplicate option {tok}")
            opts[key] = values[i + 1]
            i += 2
        elif tok.startswith("--"):
            raise ValueError(f"unknown option {tok}")
        else:
            pos.append(tok)
            i += 1
    if len(pos) != 3:
        raise ValueError("complete requires TAG SHA RESULT [options]")
    return pos[0], pos[1], pos[2], opts


def _resolve_repo_root(plan):
    env_repo = os.environ.get("AUTONOMOUS_REPO")
    if env_repo:
        return Path(env_repo).expanduser().resolve()
    if plan.parent.name == ".maintenance":
        return plan.parent.parent
    return plan.parent


def _git_has_commit(repo, sha):
    try:
        res = subprocess.run(
            ["/usr/bin/git", "-C", str(repo), "cat-file", "-e", f"{sha}^{{commit}}"],
            capture_output=True, text=True, timeout=5,
        )
        return res.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def _git_show(repo, rev_path):
    try:
        res = subprocess.run(
            ["/usr/bin/git", "-C", str(repo), "show", rev_path],
            capture_output=True, text=True, timeout=5,
        )
        return res.stdout if res.returncode == 0 else None
    except (OSError, subprocess.SubprocessError):
        return None


def _todo_entry(todo_text, tag):
    if not todo_text:
        return ""
    for t, lo, hi in entries(todo_text):
        if t == tag:
            return todo_text[lo:hi]
    return ""


def _uses_tokens(text):
    tokens = set()
    for grp in re.findall(r"\(uses:([^)]*)\)", text or "", re.I):
        for tok in grp.split(","):
            t = tok.strip().lower()
            if t:
                tokens.add(t)
    return tokens


def _needs_verification_receipt(tag, line, todo_entry):
    combined = (line or "") + "\n" + (todo_entry or "")
    uses = _uses_tokens(combined)
    if uses & {"vm", "machine"}:
        return True
    if VERIFY_TAG_HINT.search(tag):
        return True
    if IN_APP_VERIFY_HINT.search(combined):
        return True
    return False


def _is_multipart_item(line, todo_entry, notes_before):
    if notes_before and len(ANY_CHECKBOX.findall(notes_before)) >= 2:
        return True
    combined = (line or "") + "\n" + (todo_entry or "")
    if re.search(r"\(1\)", combined) and re.search(r"\(2\)", combined):
        return True
    if todo_entry and len(re.findall(r"^[ \t]+[-*]\s+\[[ xX]\]", todo_entry, re.M)) >= 2:
        return True
    if MULTI_FINDING_HINT.search(combined):
        return True
    return False


def _validate_complete_gates(plan, body, tag, sha, line, opts):
    """Enforce mechanical completion gates (owner, 2026-12-16):
    1. In-app verification receipt (--verified) or explicit partial/unverified followup (--partial + --followup)
       for (uses: vm|machine), dogfood-build, and explicit UI/VM/real-batch items.
    2. Item-level checklist reconciliation (--reconciled) for multi-part items and refusal on unchecked
       items in execution-plans/items/<TAG>.md unless closed as --partial + --followup.
    3. Dedicated combined-in-app-check gate before closing any dogfood-build item.
    5. A plan closeout (`*-close`, or `closes: execution-plans/<file>.md`) waits for every plan-manifest child and
       every open [ ] checkbox in that plan, unless closed as --partial + --followup (owner, 2026-12-17).
    """
    verified = opts["verified"]
    receipt_file = opts["receipt_file"]
    partial = opts["partial"]
    followup = opts["followup"]
    reconciled = opts["reconciled"]

    for name, val in (("--verified", verified), ("--partial", partial), ("--followup", followup),
                      ("--reconciled", reconciled), ("--receipt-file", receipt_file)):
        if val is not None and ("\n" in val or "\r" in val):
            raise ValueError(f"{name} must be one line")

    if (partial is None) != (followup is None):
        raise ValueError("--partial and --followup must be passed together")

    repo = _resolve_repo_root(plan)
    has_commit = _git_has_commit(repo, sha)
    todo_env = os.environ.get("AUTONOMOUS_SUITE_TODO")
    todo_path = Path(todo_env) if todo_env else (repo / "SUITE_TODO.md")

    todo_at_sha = _git_show(repo, f"{sha}:SUITE_TODO.md") if has_commit else None
    if todo_at_sha is None and todo_path.is_file():
        todo_at_sha = todo_path.read_text(encoding="utf-8", errors="replace")

    todo_before = _git_show(repo, f"{sha}~1:SUITE_TODO.md") if has_commit else None
    if todo_before is None:
        todo_before = todo_at_sha or ""
    todo_entry = _todo_entry(todo_before, tag) or _todo_entry(todo_at_sha, tag)

    rel_notes = f"execution-plans/items/{tag}.md"
    notes_at_sha = _git_show(repo, f"{sha}:{rel_notes}") if has_commit else None
    if not has_commit and (repo / rel_notes).is_file():
        notes_at_sha = (repo / rel_notes).read_text(encoding="utf-8", errors="replace")
    notes_before = _git_show(repo, f"{sha}~1:{rel_notes}") if has_commit else None
    if notes_before is None:
        notes_before = notes_at_sha

    # Validate --verified if provided.
    if verified is not None:
        v = verified.strip()
        if len(v) < 12 or WEAK_VERIFICATION.search(v):
            raise ValueError(
                "--verified requires a concrete in-app/VM or real-batch proof (not unit tests or code read alone); "
                "if unchecked, pass --partial REASON --followup OPEN_TAG instead"
            )
    if receipt_file is not None:
        rf = Path(receipt_file).expanduser()
        if not rf.is_file() or rf.stat().st_size == 0:
            raise ValueError(f"--receipt-file must point to an existing non-empty file: {receipt_file}")

    # Validate --partial + --followup if provided.
    followup_tags = []
    if partial is not None:
        if len(partial.strip()) < 8:
            raise ValueError("--partial must explain what was left unverified or unfinished")
        followup_tags = [t.strip() for t in followup.split(",") if t.strip()]
        if not followup_tags:
            raise ValueError("--followup must name at least one open follow-up tag")
        open_plan_tags = {t for t, _, _ in pending_entries(body)}
        open_todo_tags = {t for t, _, _ in pending_entries(todo_at_sha)} if todo_at_sha is not None else None
        for ft in followup_tags:
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", ft):
                raise ValueError(f"invalid --followup tag: {ft}")
            if ft == tag:
                raise ValueError("--followup cannot name the item being closed")
            if ft not in open_plan_tags:
                raise ValueError(
                    f"--followup tag {ft} must already exist as an open [ ] item in AUTONOMOUS_PLAN.md before closing {tag}"
                )
            if open_todo_tags is not None and ft not in open_todo_tags:
                raise ValueError(
                    f"--followup tag {ft} must already exist as an open [ ] item in SUITE_TODO.md before closing {tag}"
                )

    # Gate 1: Dogfood build requires no open combined-app-check in the queue.
    if "dogfood-build" in tag.lower():
        open_checks = [t for t, _, _ in pending_entries(body) if t != tag and "combined-app-check" in t.lower()]
        if open_checks:
            raise ValueError(
                f"cannot complete dogfood build {tag} while combined in-app check is still open: {', '.join(open_checks)}"
            )

    # Gate 2: Unchecked checklist items still present in execution-plans/items/<TAG>.md at SHA.
    if notes_at_sha and re.search(r"^\s*[-*]\s+\[ \]", notes_at_sha, re.M) and partial is None:
        raise ValueError(
            f"{rel_notes} still has unchecked [ ] checklist items; finish and fold/delete it, "
            f"or close with --partial REASON --followup OPEN_TAG"
        )

    # Gate 3: Verification receipt required for vm/machine/dogfood/in-app items.
    if _needs_verification_receipt(tag, line, todo_entry) and verified is None and partial is None:
        raise ValueError(
            f"{tag} requires an in-app verification receipt before closing: pass --verified '<VM/app/real-batch proof>' "
            f"(or --partial '<what was not checked>' --followup <OPEN_TAG>)"
        )

    # Gate 4: Item-level checklist reconciliation required for multi-part items.
    if _is_multipart_item(line, todo_entry, notes_before):
        if reconciled is None or len(reconciled.strip()) < 12:
            raise ValueError(
                f"{tag} is a multi-part item and requires --reconciled '<itemized accounting of every sub-part>' "
                f"before closing"
            )
    elif reconciled is not None and len(reconciled.strip()) < 8:
        raise ValueError("--reconciled summary is too short")

    # Gate 5 (W52.ops-plan-completeness-guard, owner 2026-12-17): a plan's closeout item cannot be ticked while
    # the plan's manifest still names an unfinished child or the plan keeps an open [ ] checkbox. Everything is read
    # at the closing commit when it exists (never the primary's working tree, which may lag it).
    if partial is None:
        if HERE not in sys.path:
            sys.path.insert(0, HERE)
        import plan_manifest   # lazy: only a completion needs it, so every other subcommand runs without it
        if has_commit:
            listing = subprocess.run(["/usr/bin/git", "-C", str(repo), "ls-tree", "--name-only", sha, "execution-plans/"],
                                     capture_output=True, text=True, timeout=5)
            names = [n for n in listing.stdout.splitlines() if re.fullmatch(r"execution-plans/[^/]+\.md", n)]
            plans = {n: _git_show(repo, f"{sha}:{n}") or "" for n in names}
        else:
            plans = {f"execution-plans/{f.name}": f.read_text(encoding="utf-8", errors="replace")
                     for f in sorted((repo / "execution-plans").glob("*.md"))}
        target = plan_manifest.closes_target(tag, (line or "") + "\n" + (todo_entry or ""), plans)
        if target:
            check_boxes = True
            if has_commit:
                plan_text = _git_show(repo, f"{sha}:{target}")
                if plan_text is None:   # the closing commit deleted the plan: its children still have to be done
                    plan_text = _git_show(repo, f"{sha}~1:{target}")
                    check_boxes = False
                done_text = _git_show(repo, f"{sha}:SUITE_TODO_DONE.md")
            else:
                plan_text = (repo / target).read_text(encoding="utf-8", errors="replace") \
                    if (repo / target).is_file() else None
                done_env = os.environ.get("AUTONOMOUS_SUITE_TODO_DONE")
                done_path = Path(done_env) if done_env else repo / "SUITE_TODO_DONE.md"
                done_text = done_path.read_text(encoding="utf-8", errors="replace") if done_path.is_file() else ""
            if plan_text is None:
                reasons = [f"{target} cannot be read at {sha} or its parent"]
            else:
                still_open = {t for t, _, _ in pending_entries(body)} | plan_manifest.open_tags(todo_at_sha)
                done_set = plan_manifest.done_tags(done_text) | plan_manifest.done_tags(body)
                reasons = plan_manifest.close_blockers(plan_text, tag, still_open, done_set, check_boxes=check_boxes)
            if reasons:
                raise ValueError(
                    f"{tag} closes {target}, which is not finished: {'; '.join(reasons[:6])}"
                    f"{' …' if len(reasons) > 6 else ''}. Finish or resolve each (SKIPPED/SUPERSEDED/MERGED:TAG in "
                    f"the plan-manifest), or close with --partial REASON --followup OPEN_TAG"
                )

    parts = []
    if verified is not None:
        v_text = verified.strip()
        if receipt_file is not None:
            v_text += f"; receipt: {Path(receipt_file).name}"
        parts.append(f"[verified: {v_text}]")
    if reconciled is not None:
        parts.append(f"[reconciled: {reconciled.strip()}]")
    if partial is not None:
        parts.append(f"[PARTIAL/UNVERIFIED: {partial.strip()}; followup: {', '.join(followup_tags)}]")
    return (" " + " ".join(parts)) if parts else ""


def section(text, heading):
    """Use the resolver's fence/blockquote/heading rules, preserving byte spans."""
    offset = 0
    infence = False
    matches = []
    active = None
    for line in text.splitlines(keepends=True):
        start = offset
        offset += len(line)
        if re.match(r"^\s*(```|~~~)", line):
            infence = not infence
            continue
        if infence or re.match(r"^\s*>", line):
            continue
        if line.startswith("## "):
            if active is not None:
                matches.append((active, start))
                active = None
            if line.startswith(heading):
                active = offset
    if active is not None:
        matches.append((active, len(text)))
    if len(matches) != 1:
        raise ValueError("expected exactly one section: " + heading)
    return matches[0]


def pending_entries(body):
    offset = 0
    infence = False
    entries = []
    for line in body.splitlines(keepends=True):
        start = offset
        offset += len(line)
        if re.match(r"^\s*(```|~~~)", line):
            infence = not infence
            continue
        if infence or re.match(r"^\s*>", line):
            continue
        m = re.match(r"^\s*[-*]\s+\[ \]\s*", line)
        if m:
            rest = re.sub(r"^\*+\s*", "", line[m.end():])
            rest = re.sub(r"^`", "", rest)
            tag = re.match(r"[A-Za-z0-9][A-Za-z0-9._-]*", rest)
            entries.append((tag[0] if tag else "?", start, offset))
    return entries


# An answered gate's marker. `approve` writes "OWNER ANSWERED"; gates answered by hand before it existed say
# "ANSWERED by the owner", "AUTHORIZED by the owner", "AUTHORIZED AND SHIPPED" or "ANSWERED <date>". Matching
# only the first left 17 such gates (10 KB) inline for good and put the plan over budget (gate-fix, 2026-11-25).
# A ticked gate with none of these (no answer written in it) stays inline.
ANSWERED = re.compile(r"OWNER ANSWERED|ANSWERED by the owner|AUTHORIZED by the owner|AUTHORIZED AND SHIPPED"
                      r"|ANSWERED \d{4}-\d\d-\d\d")


def entries(body):
    """(tag, start, end-of-item-span) for every checkbox entry, any state, by the resolver's span rule:
    an item runs to the next checkbox, blank line or heading."""
    offset = 0
    infence = False
    out = []
    current = None
    for line in body.splitlines(keepends=True):
        start = offset
        offset += len(line)
        if re.match(r"^\s*(```|~~~)", line):
            infence = not infence
            continue
        if infence or re.match(r"^\s*>", line):
            continue
        m = re.match(r"^\s*[-*]\s+\[[ xX]\]\s*", line)
        if m or not line.strip() or line.startswith("#"):
            current = None
        if m:
            rest = re.sub(r"^`", "", re.sub(r"^\*+\s*", "", line[m.end():]))
            tag = re.match(r"[A-Za-z0-9][A-Za-z0-9._-]*", rest)
            current = [tag[0] if tag else "?", start, offset]
            out.append(current)
        elif current is not None:
            current[2] = offset
    return out


def processor_priority(text):
    """Keep Tier P to the open pack and the queue items it needs, in existing queue order."""
    if not re.search(r"^### TIER P\b", text, re.M):
        return text
    start, end = section(text, "## WORK QUEUE")
    queue = text[start:end]
    heading = re.search(r"^### TIER P\b[^\n]*\n", queue, re.M)
    if not heading:
        return text
    priority_start = heading.end()
    tail = re.search(r"^### ", queue[priority_start:], re.M)
    priority_end = priority_start + tail.start() if tail else len(queue)
    rows = entries(queue)
    open_rows = {tag: queue[lo:hi] for tag, lo, hi in rows if OPEN_CHECKBOX.match(queue[lo:hi])}
    required = set()
    pending = [PROCESSOR_PACK]
    while pending:
        tag = pending.pop()
        if tag in required or tag not in open_rows:
            continue
        required.add(tag)
        for group in re.findall(r"\(blocked-on:([^)]*)\)", open_rows[tag]):
            pending.extend(dep.strip().strip("`") for dep in group.split(","))

    promoted, deferred, remove = [], [], []
    for tag, lo, hi in rows:
        in_priority = priority_start <= lo < priority_end
        row = queue[lo:hi]
        if tag in required and OPEN_CHECKBOX.match(row):
            if tag != PROCESSOR_PACK:
                promoted.append(row)
            remove.append((lo, hi))
        elif in_priority or (lo < priority_start and OPEN_CHECKBOX.match(row)):
            deferred.append(row)
            remove.append((lo, hi))
    if PROCESSOR_PACK in required:
        promoted.append(open_rows[PROCESSOR_PACK])

    for lo, hi in reversed(remove):
        queue = queue[:lo] + queue[hi:]
        if lo < priority_end:
            priority_end -= hi - lo
        if lo < priority_start:
            priority_start -= hi - lo
    priority = queue[priority_start:priority_end].rstrip()
    queue = (queue[:priority_start] + priority + "\n\n" +
             "".join(promoted) + ("\n" if promoted else "") + queue[priority_end:])
    if deferred:
        regular = re.search(r"^" + re.escape(REGULAR_QUEUE), queue, re.M)
        if regular:
            next_section = re.search(r"^### ", queue[regular.end():], re.M)
            offset = regular.end() + next_section.start() if next_section else len(queue)
        else:
            bookkeeping = re.search(r"^### BOOKKEEPING\b", queue, re.M)
            offset = bookkeeping.start() if bookkeeping else len(queue)
            queue = queue[:offset] + REGULAR_QUEUE + queue[offset:]
            offset += len(REGULAR_QUEUE)
        queue = queue[:offset].rstrip("\n") + "\n\n" + "".join(deferred) + "\n" + queue[offset:]
    return text[:start] + queue + text[end:]


@contextlib.contextmanager
def plan_lock_context(lock_path):
    """Acquire an exclusive flock on lock_path, or reuse an inherited held fd for the same inode.

    Children of an upkeep run must not parallelise plan edits (they share one open file description).
    """
    reuse_fd = None
    inherited = os.environ.get("AUTONOMOUS_PLAN_LOCK_FD", "").strip()
    if inherited:
        try:
            fd = int(inherited)
        except ValueError:
            fd = -1
        if fd >= 3:
            try:
                st_fd = os.fstat(fd)
                st_path = os.stat(lock_path)
                if (st_fd.st_dev, st_fd.st_ino) == (st_path.st_dev, st_path.st_ino):
                    reuse_fd = fd
            except OSError:
                pass
    if reuse_fd is not None:
        fcntl.flock(reuse_fd, fcntl.LOCK_EX)
        yield
        return
    with lock_path.open("a+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def edit(plan, action, values):
    plan = plan.resolve()
    with plan_lock_context(plan.with_name(plan.name + ".lock")):
        original = text = plan.read_text()
        if action in ("prioritize-processor", "check-processor-priority"):
            if values:
                raise ValueError(action + " takes no arguments")
            text = processor_priority(text)
            if action == "check-processor-priority":
                if text != original:
                    raise ValueError("Tier P must contain only W40.g3 and its unfinished prerequisites")
                return
        elif action == "archive-answered":
            if values:
                raise ValueError("archive-answered takes no arguments")
            start, end = section(text, "## HOLD QUEUE")
            body = text[start:end]
            archive = plan.with_name("AUTONOMOUS_HOLD_QUEUE_ARCHIVE.md")
            moves = []
            for tag, lo, hi in entries(body):
                original = body[lo:hi]
                if not re.match(r"^[-*]\s+\[[xX]\]", original) or not ANSWERED.search(original):
                    continue
                if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", tag) or tag == "?":
                    raise ValueError("invalid answered gate tag")
                # entries() stops at a blank. A later indented paragraph or fence may
                # still belong to this gate: leave ambiguous spans wholly inline.
                following = body[hi:].lstrip("\r\n")
                if following and not re.match(r"(?:[-*]\s+\[[ xX]\]|#{1,6} )", following):
                    continue
                stub = ("- [x] **" + tag + "** — ANSWER ARCHIVED: read [question, answer and binding constraints]("
                        + archive.name + "#" + tag + ") before dependent work.\n")
                if len(stub.encode()) < len(original.encode()):
                    moves.append((tag, lo, hi, original, stub))
            if moves:
                # Archive first, under the SAME plan lock; a failed append must never
                # remove an answer. An interruption before replacement may duplicate
                # an archive record on retry, but cannot lose one.
                with archive.open("a") as out:
                    for tag, _, _, original, _ in moves:
                        out.write('\n<a id="' + tag + '"></a>\n\n' + original + "\n")
                    out.flush()
                    os.fsync(out.fileno())
                for _, lo, hi, _, stub in reversed(moves):
                    body = body[:lo] + stub + body[hi:]
                text = text[:start] + body + text[end:]
            # A stub only keeps its tag resolvable. Once no line of the plan or SUITE_TODO.md
            # names the gate (its dependants shipped and left both), the stub is dropped; the
            # answer stays in the archive under its anchor (doc-fix, 2026-11-20: 103 stubs, 62
            # unreferenced). A later item citing a dropped gate reads it as missing, which the
            # resolvers treat as unmet: blocked and surfaced, never run out of order.
            todo = Path(os.environ.get("AUTONOMOUS_SUITE_TODO") or plan.parent.parent / "SUITE_TODO.md")
            kept = archive.read_text() if archive.is_file() else ""
            if todo.is_file():
                cited = todo.read_text()
                start, end = section(text, "## HOLD QUEUE")
                body = text[start:end]
                drops = []
                for tag, lo, hi in entries(body):
                    line = body[lo:hi]
                    if not re.fullmatch(r"- \[x\] \*\*" + re.escape(tag) + r"\*\* — ANSWER ARCHIVED: [^\n]*\n", line):
                        continue
                    if '<a id="' + tag + '"></a>' not in kept:
                        continue
                    name = re.compile(r"(?<![A-Za-z0-9._-])" + re.escape(tag) + r"(?![A-Za-z0-9_-]|\.[A-Za-z0-9])")
                    if not name.search(text[:start + lo] + text[start + hi:]) and not name.search(cited):
                        drops.append((lo, hi))
                for lo, hi in reversed(drops):
                    body = body[:lo] + body[hi:]
                text = text[:start] + body + text[end:]
            if text == plan.read_text():
                return
        elif action in ("complete", "block"):
            if action == "complete":
                tag, sha, result, complete_opts = _parse_complete_args(values)
            else:
                tag, sha, result = values
                complete_opts = None
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", tag):
                raise ValueError("invalid tag")
            if action == "complete" and not re.fullmatch(r"[a-f0-9]{7,40}", sha):
                raise ValueError("invalid commit")
            if action == "block" and not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", sha):
                raise ValueError("invalid prerequisite")
            if "\n" in result:
                raise ValueError("result/question must be one line")
            start, end = section(text, "## WORK QUEUE")
            body = text[start:end]
            matches = [(lo, hi) for t, lo, hi in pending_entries(body) if t == tag]
            if len(matches) != 1:
                raise ValueError("expected exactly one unchecked queue item")
            lo, hi = matches[0]
            line = body[lo:hi].rstrip("\n")
            try:
                recurring = section(text, "## RECURRING") if action == "complete" else None
            except ValueError:  # no (unfenced) RECURRING section: nothing can be standing
                recurring = None
            if recurring:
                # A standing item waits on a RECURRING gate and is never ticked: ticking it would end its loop silently.
                r_start, r_end = recurring
                gates = {t for t, _, _ in entries(text[r_start:r_end])}
                waits = {t.replace("`", "").strip() for c in re.findall(r"\(blocked-on:([^)]*)\)", line) for t in c.split(",")}
                if gates & waits:
                    raise ValueError("standing item: it waits on a RECURRING gate; rearm the gate instead of completing it")
            if action == "complete":
                gate_suffix = _validate_complete_gates(plan, body, tag, sha, line, complete_opts)
                line = re.sub(r"^(\s*[-*]\s+)\[ \]", r"\1[x]", line) + " — " + sha + ": " + result + gate_suffix
            else:
                line += " (blocked-on: " + sha + ")"
            body = body[:lo] + line + "\n" + body[hi:]
            text = text[:start] + body + text[end:]
            if action == "block":
                hold_start, _ = section(text, "## HOLD QUEUE")
                entry = "\n- [ ] **" + sha + " — OWNER GATE for " + tag + ": " + result + "**\n"
                text = text[:hold_start] + entry + text[hold_start:]
            elif not pending_entries(body):
                text, n = re.subn(r"(?m)^RUN STATUS:.*$", "RUN STATUS: COMPLETE", text)
                if n != 1:
                    raise ValueError("expected one RUN STATUS marker")
        elif action == "approve":
            # Record the owner's yes on a HOLD QUEUE gate. Ticking it is what unblocks the items that wait on it:
            # next-queue-item.sh counts a prerequisite met once its tag is ticked and open nowhere. Editing only
            # SUITE_TODO.md leaves the gate open and the item waiting (W41.seg-cheap-more, 2026-10-13).
            tag, note = values
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", tag):
                raise ValueError("invalid tag")
            if "\n" in note or not note.strip():
                raise ValueError("note must be one non-empty line")
            start, end = section(text, "## HOLD QUEUE")
            body = text[start:end]
            matches = [(lo, hi) for t, lo, hi in pending_entries(body) if t == tag]
            if len(matches) != 1:
                raise ValueError("expected exactly one unchecked HOLD QUEUE gate")
            lo, hi = matches[0]
            line = re.sub(r"^(\s*[-*]\s+)\[ \]", r"\1[x]", body[lo:hi].rstrip("\n"))
            line += " — OWNER ANSWERED " + time.strftime("%Y-%m-%d") + ": " + note.strip()
            body = body[:lo] + line + "\n" + body[hi:]
            text = text[:start] + body + text[end:]
        elif action == "hold":
            # Hand an item to the owner: append `(needs: owner)` (hooks.py HOLD_MARK) and a dated note, so the queue stops
            # offering it. A Sherlock item's preparing session ends this way (execution-plans/sherlock-access.md).
            tag, note = values
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", tag):
                raise ValueError("invalid tag")
            if "\n" in note or not note.strip():
                raise ValueError("note must be one non-empty line")
            start, end = section(text, "## WORK QUEUE")
            body = text[start:end]
            matches = [(lo, hi) for t, lo, hi in pending_entries(body) if t == tag]
            if len(matches) != 1:
                raise ValueError("expected exactly one unchecked queue item")
            lo, hi = matches[0]
            line = body[lo:hi].rstrip("\n")
            if HOLD.search(line):
                raise ValueError("item is already held for the owner")
            if MARKERS.search(note):
                raise ValueError("note must not carry a queue marker such as (blocked-on: ...)")
            line += " (needs: owner) — HELD " + time.strftime("%Y-%m-%d") + ": " + note.strip()
            body = body[:lo] + line + "\n" + body[hi:]
            text = text[:start] + body + text[end:]
        elif action == "release":
            # Undo a hold once the owner's session has done its part (a Sherlock item's results collected): drop the
            # `(needs: owner)` marker and say why, keeping the HELD note as history.
            tag, note = values
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", tag):
                raise ValueError("invalid tag")
            if "\n" in note or not note.strip() or MARKERS.search(note):
                raise ValueError("note must be one non-empty line without queue markers")
            start, end = section(text, "## WORK QUEUE")
            body = text[start:end]
            matches = [(lo, hi) for t, lo, hi in pending_entries(body) if t == tag]
            if len(matches) != 1:
                raise ValueError("expected exactly one unchecked queue item")
            lo, hi = matches[0]
            line = body[lo:hi].rstrip("\n")
            if not re.search(r" \(needs:\s*owner\)", line, re.I):
                raise ValueError("item is not held with (needs: owner)")
            line = re.sub(r" \(needs:\s*owner\)", "", line, count=1, flags=re.I)
            line += " — RELEASED " + time.strftime("%Y-%m-%d") + ": " + note.strip()
            body = body[:lo] + line + "\n" + body[hi:]
            text = text[:start] + body + text[end:]
        elif action in ("depend", "undepend"):
            # depend: make an open item wait on work or a gate that already has a checkbox line (a rebuilt truth, an
            # existing owner gate such as W46.nice-to-have), without filing the new HOLD gate that `block` would; the
            # prerequisite must exist, so a typo cannot leave an item silently blocked forever. undepend: drop one
            # prerequisite, e.g. a blocker of W46.review-phase4 moved behind W46.nice-to-have, which itself waits on
            # W46.review-phase4. Either acts on a WORK QUEUE item or a HOLD QUEUE gate (hooks.py offers a gate only once
            # its own blocked-on tags are done), and reads the item's whole span, continuation lines included, as
            # next-queue-item.sh does.
            tag, prereq, note = values
            for value in (tag, prereq):
                if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", value):
                    raise ValueError("invalid tag")
            if tag == prereq:
                raise ValueError("an item cannot wait on itself")
            if "\n" in note or not note.strip() or MARKERS.search(note) or HOLD.search(note):
                raise ValueError("note must be one non-empty line without queue or hold markers")
            if action == "depend" and not any(t == prereq for t, _, _ in entries(text)):
                raise ValueError("prerequisite has no checkbox line in the plan")
            matches = []
            for heading in ("## WORK QUEUE", "## HOLD QUEUE"):
                start, end = section(text, heading)
                body = text[start:end]
                matches = [(lo, hi) for t, lo, hi in entries(body)
                           if t == tag and re.match(r"^\s*[-*]\s+\[ \]", body[lo:hi])]
                if matches:
                    break
            if len(matches) != 1:
                raise ValueError("expected exactly one unchecked queue item or gate")
            lo, hi = matches[0]
            item = body[lo:hi]
            first_end = item.index("\n") if "\n" in item else len(item)
            waits = {t.replace("`", "").strip() for c in re.findall(r"\(blocked-on:([^)]*)\)", item) for t in c.split(",")}
            stamp = " — " + time.strftime("%Y-%m-%d") + ": "
            if action == "depend":
                if prereq in waits:
                    raise ValueError("item already waits on that prerequisite")
                item = item[:first_end] + " (blocked-on: " + prereq + ")" + stamp + note.strip() + item[first_end:]
            else:
                if prereq not in waits:
                    raise ValueError("item does not wait on that prerequisite")

                def drop(m):
                    kept = [t for t in m.group(1).split(",") if t.replace("`", "").strip() != prereq]
                    if len(kept) == len(m.group(1).split(",")):
                        return m.group(0)
                    return " (blocked-on:" + ",".join(kept) + ")" if kept else ""

                item = re.sub(r" ?\(blocked-on:([^)]*)\)", drop, item)
                item = re.sub(r"\(blocked-on:\s+", "(blocked-on: ", item)
                first_end = item.index("\n") if "\n" in item else len(item)
                item = item[:first_end] + stamp + "no longer waits on " + prereq + ": " + note.strip() + item[first_end:]
            body = body[:lo] + item + body[hi:]
            text = text[:start] + body + text[end:]
        elif action == "overflow":
            # Move a 2.0-deferred item to the spare-overflow gate (owner, 2026-12-16): drop W50.v2-release if present,
            # add `(overflow: 2.0-spare)` (and optional `(cluster: colab)` when `--colab` is passed), and record note.
            add_colab = False
            rest_vals = []
            for v in values:
                if v == "--colab":
                    add_colab = True
                else:
                    rest_vals.append(v)
            tag, note = rest_vals
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", tag):
                raise ValueError("invalid tag")
            if "\n" in note or not note.strip() or MARKERS.search(note) or HOLD.search(note):
                raise ValueError("note must be one non-empty line without queue or hold markers")
            start, end = section(text, "## WORK QUEUE")
            body = text[start:end]
            matches = [(lo, hi) for t, lo, hi in entries(body)
                       if t == tag and re.match(r"^\s*[-*]\s+\[ \]", body[lo:hi])]
            if len(matches) != 1:
                raise ValueError("expected exactly one unchecked queue item")
            lo, hi = matches[0]
            item = body[lo:hi]
            first_end = item.index("\n") if "\n" in item else len(item)
            head = item[:first_end]
            def _drop_v2(m):
                kept = [t for t in m.group(1).split(",") if t.replace("`", "").strip() != "W50.v2-release"]
                return (" (blocked-on:" + ",".join(kept) + ")") if kept else ""
            head = re.sub(r" ?\(blocked-on:([^)]*)\)", _drop_v2, head)
            head = re.sub(r"\(blocked-on:\s+", "(blocked-on: ", head)
            if add_colab and not re.search(r"\(cluster:\s*colab\)", head, re.I):
                head += " (cluster: colab)"
            if not re.search(r"\(overflow:\s*2\.0-spare\)", head, re.I):
                head += " (overflow: 2.0-spare)"
            head += " — " + time.strftime("%Y-%m-%d") + ": " + note.strip()
            body = body[:lo] + head + item[first_end:] + body[hi:]
            text = text[:start] + body + text[end:]
        elif action in ("due", "rearm"):
            # A machine-ticked gate in `## RECURRING` (W40.token-pass): `due` ticks it, so the standing WORK QUEUE
            # item blocked on it runs; `rearm` unticks it once that item's session has done its pass (or files it unticked). Not a HOLD QUEUE
            # gate: the owner is never asked about it (hooks.py holds reads the HOLD QUEUE only). The section is
            # created after the HOLD QUEUE the first time.
            tag, note = values
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", tag):
                raise ValueError("invalid tag")
            if "\n" in note or not note.strip() or MARKERS.search(note):
                raise ValueError("note must be one non-empty line without queue markers")
            try:
                start, end = section(text, "## RECURRING")
            except ValueError:
                if re.search(r"(?m)^## RECURRING", text):
                    raise
                _, hold_end = section(text, "## HOLD QUEUE")
                head = "## RECURRING (machine-ticked gates of standing items: plan-edit.sh due|rearm, never the owner's)\n\n"
                text = text[:hold_end] + head + "\n" + text[hold_end:]
                start = end = hold_end + len(head)
            body = text[start:end]
            mine = [(lo, hi) for t, lo, hi in entries(body) if t == tag]
            if len(mine) > 1:
                raise ValueError("expected at most one line for the gate")
            line = "- [%s] **%s** — %s %s: %s" % ("x" if action == "due" else " ", tag,
                                                 "DUE" if action == "due" else "rearmed", time.strftime("%Y-%m-%d"),
                                                 note.strip())
            if mine:
                lo, hi = mine[0]
                body = body[:lo] + line + "\n" + body[hi:]
            else:
                body = line + "\n" + body
            text = text[:start] + body + text[end:]
            if action == "due":
                text = re.sub(r"(?m)^RUN STATUS: COMPLETE[ \t]*$", "RUN STATUS: IN_PROGRESS", text)
        elif action == "add":
            # File new work into the WORK QUEUE after AFTER-TAG, so an item filed in SUITE_TODO reaches the resolver.
            tag, after, item = values
            for value in (tag, after):
                if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", value):
                    raise ValueError("invalid tag")
            if "\n" in item or "\r" in item:
                raise ValueError("item text must be one line")
            item = re.sub(r"^\s*[-*]\s+\[[ xX]\]\s*", "", item.strip())
            first = re.match(r"[A-Za-z0-9][A-Za-z0-9._-]*", re.sub(r"^`", "", re.sub(r"^\*+\s*", "", item)))
            if not first or first[0] != tag:
                raise ValueError("item text must begin with its tag")
            if any(t == tag for t, _, _ in entries(text)):
                raise ValueError("tag already has a checkbox line in the plan")
            if "dogfood-build" in tag.lower() and not re.search(r"\(blocked-on:[^)]+\)", item, re.I):
                raise ValueError(
                    "dogfood-build items must carry (blocked-on: <combined-in-app-check-tag>) until the combined in-app check passes"
                )
            start, end = section(text, "## WORK QUEUE")
            body = text[start:end]
            anchors = [hi for t, _, hi in entries(body) if t == after]
            if len(anchors) != 1:
                raise ValueError("expected exactly one queue item to add after")
            hi = anchors[0]
            prefix = "" if body[:hi].endswith("\n") else "\n"
            body = body[:hi] + prefix + "- [ ] " + item + "\n" + body[hi:]
            text = text[:start] + body + text[end:]
            # New open work reopens a finished queue.
            text = re.sub(r"(?m)^RUN STATUS: COMPLETE[ \t]*$", "RUN STATUS: IN_PROGRESS", text)
        else:
            if action == "log":
                heading, content = "## Session Log", values[0]
            elif action == "report":
                heading, content = "## Daemon Report", values[0]
                # A walkthrough-done line is the stop line every reader of the report looks for, and only as a
                # `### ✅ … walkthrough` heading (hooks.py WALKED, status-digest.sh). Seven were written bare from
                # 2026-11-03, and another omitted both `###` and `✅` on 2026-11-25, so the holds hook read each
                # one as a new decision and notified "Needs you: walkthrough done". Normalise any walkthrough-done
                # report line to `### ✅ …` however it was passed.
                if re.match(r"^\s*(?:#+\s*)?✅.*[Ww]alkthrough", content):
                    content = "### " + re.sub(r"^\s*#*\s*", "", content)
                elif re.match(r"^\s*(?:#+\s*)?\d{4}-\d{2}-\d{2}\b[^\n]*?[Ww]alkthrough\s+done\b", content):
                    content = "### ✅ " + re.sub(r"^\s*#*\s*", "", content)
            elif action == "append":
                heading, content = values
            else:
                raise ValueError("unknown action")
            if not heading.startswith("## ") or "\n" in heading:
                raise ValueError("invalid heading")
            pos, _ = section(text, heading)
            # Newest-first, so a report lands above the settled walkthrough anchor.
            text = text[:pos] + "\n" + content.rstrip() + "\n" + text[pos:]
        if action in ("add", "block", "complete", "depend", "undepend") or (
                action == "append" and values[0] == "## WORK QUEUE"):
            text = processor_priority(text)
        if text == original:
            return
        fd, tmp = tempfile.mkstemp(prefix=plan.name + ".", dir=plan.parent)
        try:
            with os.fdopen(fd, "w") as out:
                out.write(text)
                out.flush()
                os.fsync(out.fileno())
            os.chmod(tmp, plan.stat().st_mode)
            os.replace(tmp, plan)
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)


if __name__ == "__main__":
    try:
        edit(Path(sys.argv[1]), sys.argv[2], sys.argv[3:])
    except (OSError, ValueError, IndexError) as exc:
        print("plan-edit: " + str(exc), file=sys.stderr)
        sys.exit(2)
