#!/usr/bin/env bash
# check-tracker-sync.sh — the two item lists must agree about what is done.
#
# WHY THIS EXISTS. The same work item is tracked in two places: the daemon's WORK QUEUE in
# `.maintenance/AUTONOMOUS_PLAN.md` (gitignored runtime state, what `next-queue-item.sh` actually offers)
# and `SUITE_TODO.md` (committed, the tracker of record). Nothing enforced that they agree, and on
# 2026-08-01 they didn't: `W21.vmgui-path` had been fixed and ticked in SUITE_TODO on 07-31 but left `[ ]`
# in the plan, so the resolver was offering already-shipped work as the next task. It was caught by hand.
# The harm from duplicated state is that drift is SILENT — this makes it loud.
#
# It is also the equivalence check for the tracker consolidation: "do both sources report the same item
# state?" is exactly the assertion a strangler migration needs while both lists still exist. Both paths are
# overridable so it can outlive the specific files it was written for.
#
# PARSING MIRRORS `next-queue-item.sh` DELIBERATELY — same bullet forms, same code-fence and blockquote
# skipping, same first-occurrence-wins, same region scoping. If this file and the resolver disagree about
# what counts as an item, this check reports phantom drift and becomes noise, which is the exact failure
# mode it exists to prevent. Portable POSIX awk only (macOS /usr/bin/awk has no 3-arg match()).
#
# Read-only. Makes no edits and no commits. Safe to run anytime.
#
# Exit: 0 = in sync (or nothing to compare)   1 = divergence found   2 = bad input
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PLAN="${AUTONOMOUS_PLAN:-$ROOT/.maintenance/AUTONOMOUS_PLAN.md}"
TODO="${AUTONOMOUS_TODO:-$ROOT/SUITE_TODO.md}"
# The completed-item archive is part of the SAME logical tracker and MUST be scanned with it. Splitting the
# done items out (2026-08-01, consolidation phase 2) dropped coverage from 100 shared items to 34 and made the
# very failure this guard was written for invisible: W21.vmgui-path was `[ ]` in the plan and `[x]` in the
# tracker, and once "[x] in the tracker" means "lives in the archive", comparing only SUITE_TODO can never see
# it again. Optional: absent = no-op, so this works before or after the split.
TODO_DONE="${AUTONOMOUS_TODO_DONE:-$ROOT/SUITE_TODO_DONE.md}"
[ -f "$TODO_DONE" ] || TODO_DONE=/dev/null
QUIET="${TRACKER_SYNC_QUIET:-0}"

[ -f "$PLAN" ] || { echo "check-tracker-sync: no plan at $PLAN" >&2; exit 2; }
[ -f "$TODO" ] || { echo "check-tracker-sync: no todo at $TODO" >&2; exit 2; }
grep -qE '^## WORK QUEUE' "$PLAN" || { echo "check-tracker-sync: no '## WORK QUEUE' section in $PLAN — bad plan" >&2; exit 2; }

# $1 = file, $2 = 1 to restrict to the plan's WORK QUEUE region (an item parked in the HOLD QUEUE is not
# offered as work, so it is not the same assertion and must not be compared), 0 to scan the whole file.
items() {
  awk -v region="$2" -v bad="$3" -v source="$4" -v hidden="${5:-}" '
    function emit(  st, t, id) {
      # Anchored checkbox, as next-queue-item.sh reads it: an open item whose TEXT quotes `- [x] **` (this very
      # item, W46.done-header-check, did) read as done here and hid its own drift.
      st = ($0 ~ /^[[:space:]]*[-*][[:space:]]+\[[xX]\]/) ? "x" : " "
      match($0, /^[[:space:]]*[-*][[:space:]]+\[[ xX]\][[:space:]]*/)
      t = substr($0, RLENGTH + 1)
      sub(/^\*+[[:space:]]*/, "", t)          # strip bold markers, as the resolver does
      sub(/^`/, "", t)                        # ...and an optional leading backtick
      if (match(t, /^[A-Za-z0-9][A-Za-z0-9._-]*/)) {
        id = substr(t, 1, RLENGTH)
        if (!(id in seen)) { seen[id] = 1; print id "\t" st }
      } else if (st == " ") {
        # An OPEN checkbox without an alphanumeric tag cannot be mirrored, offered, blocked-on resolved, or
        # archived reliably. Do not discard it before the comparison can say what it saw.
        print source ": " $0 > bad
      } else if (hidden != "" && match(t, /`[A-Za-z][A-Za-z0-9]*\.[A-Za-z0-9._-]+`/)) {
        # W46.done-header-check — a DONE header whose tag sits later in the line, `- [x] ** · §<section> ·
        # <status>` + backticked TAG (fourteen written on 2026-11-04). The shared tag rule cannot read it, so an
        # item blocked on that tag resolves only through the plan [x]. Only a line that HAS an item-shaped tag
        # somewhere is flagged: the archive tagless historical entries name nothing a dependency could wait on.
        print source ": " $0 > hidden
      }
    }
    # ⚠️ W32.fence-order — THE FENCE RULE MUST COME FIRST, exactly as it does in next-queue-item.sh:95-98.
    # This block used to test the region end BEFORE the fence, so a column-0 `## ` inside a fenced example —
    # a normal way to quote the plan own heading grammar, and the shape compact-plan.sh guards as Case I —
    # closed the WORK QUEUE region HERE but not in the resolver. Every queue item below that fence became
    # invisible to this check while the daemon happily went on offering it. Reproduced: the resolver offered
    # an item already [x] in SUITE_TODO (shipped work about to be redone) and one with no tracker entry at
    # all, while this script printed OK-agree-on-all-1-shared-items and exited 0. The header
    # "PARSING MIRRORS next-queue-item.sh DELIBERATELY" claim is only true if the ORDER matches too, and the
    # failure direction is the dangerous one — silence over real drift.
    /^[[:space:]]*(```|~~~)/   { infence = !infence; next }   # backtick OR tilde code fence
    infence                    { next }
    /^[[:space:]]*>/           { next }                       # blockquote: commentary, not an item
    region && /^## WORK QUEUE/ { inq = 1; next }
    region && inq && /^## /    { inq = 0 }
    region && !inq             { next }
    /^[[:space:]]*[-*][[:space:]]+\[[ xX]\]/ { emit() }
  ' "$1"
}

P="$(mktemp)"; T="$(mktemp)"; BP="$(mktemp)"; BT="$(mktemp)"; BD="$(mktemp)"; HD="$(mktemp)"
trap 'rm -f "$P" "$T" "$BP" "$BT" "$BD" "$HD"' EXIT
items "$PLAN" 1 "$BP" "plan WORK QUEUE" | sort > "$P"
# SUITE_TODO first so a live entry wins over a stale archived twin (first-occurrence-wins, as in the resolver).
{ items "$TODO" 0 "$BT" "SUITE_TODO"; items "$TODO_DONE" 0 "$BD" "SUITE_TODO_DONE" "$HD"; } \
  | awk -F'\t' '!seen[$1]++' | sort > "$T"

TAB="$(printf '\t')"
# Compare only items present in BOTH. An item in one file and not the other is NOT drift: the plan mirrors a
# subset of SUITE_TODO on purpose, and SUITE_TODO carries long-tail items the daemon never sees. Flagging
# those would make this noisy enough to ignore — the failure mode this exists to prevent.
both="$(join -t"$TAB" "$P" "$T" 2>/dev/null)"
overlap="$(printf '%s' "$both" | grep -c . || true)"
report="$(printf '%s\n' "$both" | awk -F"$TAB" 'NF==3 && $2 != $3')"

# UNTRACKED ACTIONABLE WORK — a different defect from drift, and invisible to the comparison above.
# An item can be OPEN in the plan's WORK QUEUE (so the daemon will offer it) while having no entry at all in
# SUITE_TODO. Nothing above sees that, because only items present in BOTH files are compared. Found on
# 2026-08-01: `W16.cfg6-fu2` was filed in the plan and missed in the tracker, and FOUR more were live —
# including `W21.vmgui-c`, the head of the queue. Restricted to tags containing a `.` so milestone markers
# ("Waves 13–23 COMPLETE") and other prose bullets, which are legitimately plan-only, stay quiet.
untracked="$(awk -F"$TAB" '$2==" " && $1 ~ /\./ {print $1}' "$P" \
             | while IFS= read -r t; do grep -qxF -- "$t" <(cut -f1 "$T") || echo "$t"; done)"
unparseable="$(cat "$BP" "$BT" "$BD")"
hiddentag="$(cat "$HD")"
# W35.uses-tags: worker-state.py refuses an item whose `(uses: …)` tag is malformed or unknown, and that refusal
# lands only in a worker log, so the item would starve quietly. Make it loud here, on every gate, instead.
baduses="$(python3 -I - "$ROOT/ops/autonomous/worker-state.py" "$PLAN" "$TODO" <<'PY'
import importlib.util, re, sys
spec = importlib.util.spec_from_file_location("worker_state", sys.argv[1])
ws = importlib.util.module_from_spec(spec); spec.loader.exec_module(ws)
for path in sys.argv[2:]:
    fence = False
    for line in open(path, encoding="utf-8"):
        if re.match(r"\s*(\x60\x60\x60|~~~)", line): fence = not fence; continue  # no literal backticks inside $( )
        if fence or not re.match(r"\s*[-*]\s+\[ \]", line): continue
        try: ws.uses(line)
        except ValueError as exc: print(path.rsplit("/", 1)[-1] + ": " + line.strip()[:70] + " — " + str(exc))
PY
)" || baduses="uses audit could not run"

# Owner, 2026-12-05: prevent unqueued bug candidates from being stranded in `old/` review records.
# Use the archive beside the tracker being checked so scratch trackers never audit live review records.
orphancands="$(python3 -I - "$TODO" <<'PY'
import glob, os, re, sys
todo_path = sys.argv[1]
old_dir = os.path.join(os.path.dirname(os.path.abspath(todo_path)), "old")
if not os.path.isdir(old_dir):
    sys.exit(0)
todo = open(todo_path, encoding="utf-8").read()
open_refutes = [line for line in todo.splitlines() if re.match(r"^\s*[-*]\s+\[ \]", line) and "refute" in line.lower()]
marker = re.compile(r"(filed no tracker items|candidates below are for .* to refute|await the next .* refute)", re.I)
closed = re.compile(r"^\s*(Refute-check closed:|All candidates resolved:)", re.M | re.I)
for path in sorted(glob.glob(os.path.join(old_dir, "W49.proc-arch-review-*.md"))):
    text = open(path, encoding="utf-8", errors="replace").read()
    if not marker.search(text) or closed.search(text):
        continue
    rel = "old/" + os.path.basename(path)
    if not any(rel in line or os.path.basename(path) in line for line in open_refutes):
        print(f"{rel}: contains unqueued refute candidates with no open refute item in SUITE_TODO.md")
PY
)" || orphancands="orphan-candidates audit could not run"

if [ -n "$baduses" ]; then
  printf '%s\n' "$baduses" | sed 's/^/  ⚠ BAD USES TAG — /'
  echo "      The claim helper refuses these items, so they never run. Fix the tag in BOTH trackers (README: uses)."
fi

if [ -n "$orphancands" ]; then
  printf '%s\n' "$orphancands" | sed 's|^|  ⚠ UNQUEUED CANDIDATES IN old/ — |'
  echo "      Put pending candidates in verification/SUSPECTS.md or queue an open refute item in SUITE_TODO.md + AUTONOMOUS_PLAN.md (owner, 2026-12-05)."
fi

if [ -n "$hiddentag" ]; then
  printf '%s\n' "$hiddentag" | cut -c1-160 | sed 's/^/  ⚠ DONE HEADER HIDES ITS TAG — /'
  echo "      Start the first line with the tag: - [x] **TAG — <title>** · §<section> · SHIPPED <date> (SUITE_TODO_DONE.md header)."
fi

if [ -z "$report" ] && [ -z "$untracked" ] && [ -z "$unparseable" ] && [ -z "$baduses" ] && [ -z "$hiddentag" ] && [ -z "$orphancands" ]; then
  [ "$QUIET" = 1 ] || echo "  ✓ tracker-sync: plan WORK QUEUE and SUITE_TODO agree on all $overlap shared items"
  exit 0
fi

if [ -n "$unparseable" ]; then
  printf '%s\n' "$unparseable" | while IFS= read -r bad; do
    [ -n "$bad" ] && echo "  ⚠ UNPARSEABLE ITEM — $bad"
  done
  echo "      Give every open checkbox item an alphanumeric tag so the queue and dependency resolver can name it."
fi

if [ -n "$untracked" ]; then
  n_u="$(printf '%s\n' "$untracked" | grep -c .)"
  echo "  ⚠ tracker-sync: $n_u actionable plan item(s) have NO entry in SUITE_TODO — untracked work:"
  printf '%s\n' "$untracked" | sed 's/^/      /'
  echo "      The daemon can pick these up, but the tracker of record does not know they exist."
fi

if [ -z "$report" ]; then exit 1; fi

n="$(printf '%s\n' "$report" | grep -c .)"
echo "  ⚠ tracker-sync: $n of $overlap shared items DISAGREE between the plan and SUITE_TODO:"
printf '%s\n' "$report" | while IFS="$TAB" read -r id ps ts; do
  if [ "$ps" = " " ] && [ "$ts" = "x" ]; then
    echo "      $id — plan says OPEN, SUITE_TODO says DONE  →  the daemon would REDO shipped work"
  elif [ "$ps" = "x" ] && [ "$ts" = " " ]; then
    echo "      $id — plan says DONE, SUITE_TODO says OPEN  →  work looks finished but the record disagrees"
  else
    echo "      $id — plan '[$ps]' vs SUITE_TODO '[$ts]'"
  fi
done
echo "      Fix BOTH files. An item fixed interactively must flip the plan mirror too, not just SUITE_TODO."
exit 1
