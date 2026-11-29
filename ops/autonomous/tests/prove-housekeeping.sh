#!/usr/bin/env bash
# prove-housekeeping.sh — proves housekeeping()'s worktree/branch GC scope + safety.
#
# Extracts the REAL housekeeping() from archive-suite-autonomous.sh (no replica) and runs it
# against a scratch repo covering every worktree state, asserting the widened-scope contract:
#   * ANY merged + clean wt/* worktree is reclaimed (autonomous slug OR improvised slug — the
#     fix that stops improvised-slug build/DD from piling up over a multi-day run).
#   * A worktree with uncommitted/untracked-non-ignored content is KEPT (plain remove refuses).
#   * A clean but UNPUSHED worktree is KEPT (merged gate: not an ancestor of origin/main).
#   * The primary checkout is never touched.
# Self-contained, no network, no TCC; safe to run anywhere. Scratch repo is auto-removed.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/../archive-suite-autonomous.sh"
[ -f "$SRC" ] || { echo "cannot find daemon script at $SRC"; exit 2; }
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/prove-hk.XXXXXX")"
trap 'rm -rf "$ROOT"' EXIT
cd "$ROOT"

git init -q --bare origin.git
git clone -q origin.git main 2>/dev/null
cd main
git config user.email t@t; git config user.name t
printf 'build/\n' > .gitignore
git add -A && git commit -qm init
git push -q origin HEAD:main
git branch --set-upstream-to=origin/main "$(git rev-parse --abbrev-ref HEAD)" 2>/dev/null
REPO="$ROOT/main"

mkwt() { git -C "$REPO" worktree add -q "$REPO/../$1" -b "$2" origin/main 2>/dev/null; }
mkwt a-auto        wt/autonomous-x1                                   # merged+clean          -> removed
mkwt b-notes       wt/notes-w3s1                                      # merged+clean (slug)   -> removed (FIX)
mkwt c-buildonly   wt/review-net-y                                    # merged, only build/   -> removed
mkdir -p "$REPO/../c-buildonly/build/DD"; echo x > "$REPO/../c-buildonly/build/DD/art"
mkwt d-dirty       wt/w15tu1-undo                                     # merged+dirty tracked  -> kept
echo mod >> "$REPO/../d-dirty/.gitignore"
mkwt e-unpushed    wt/feature-unpushed                               # clean but unpushed    -> kept
( cd "$REPO/../e-unpushed" && echo n > n.txt && git add -A && git commit -qm wip )
mkwt f-auto-dirty  wt/autonomous-x2                                   # untracked non-ignored -> kept
echo untracked > "$REPO/../f-auto-dirty/new.txt"
# codex/* (2026-09-28): Codex works the queue with the daemon stopped and names its branches codex/<slug>-<stamp>.
mkwt g-codex       codex/w9-d1-x                                      # merged+clean codex    -> removed
mkwt h-codex-dirty codex/w9-d12a-x                                    # merged+dirty codex    -> kept
echo mod >> "$REPO/../h-codex-dirty/.gitignore"
mkwt i-other       feature/keep-me                                    # other namespace       -> kept
mkwt slot-1        wt/slot-1-prev                                     # W35.warm-dd persistent-> kept
mkdir -p "$REPO/../slot-1/build/DD"; echo warm > "$REPO/../slot-1/build/DD/warm.o"
mkwt slot-2        wt/slot-2-dirty                                    # W35.warm-dd dirty     -> kept
echo wip >> "$REPO/../slot-2/.gitignore"
mkwt slot-3        wt/slot-3-unpushed                                 # W35.warm-dd unpushed  -> kept
( cd "$REPO/../slot-3" && echo u > u.txt && git add -A && git commit -qm unpushed )

# extract & source the actual function; stub the daemon logger
awk '/^housekeeping\(\) \{/{f=1} f{print} /^\}/{if(f)exit}' "$SRC" > "$ROOT/hk.fn"
log() { :; }
# shellcheck disable=SC1090
source "$ROOT/hk.fn"
housekeeping

fail=0
gone(){ [ ! -e "$REPO/../$1" ] && echo "PASS: $1 removed ($2)" || { echo "FAIL: $1 STILL PRESENT (want removed: $2)"; fail=1; }; }
kept(){ [ -e "$REPO/../$1" ] && echo "PASS: $1 kept ($2)" || { echo "FAIL: $1 REMOVED (want kept: $2)"; fail=1; }; }
gone a-auto      "autonomous slug, merged+clean"
gone b-notes     "improvised slug, merged+clean — THE FIX"
gone c-buildonly "improvised slug, merged, only gitignored build/"
kept d-dirty     "merged but dirty tracked file"
kept e-unpushed  "clean but unpushed (merged gate)"
kept f-auto-dirty "untracked non-ignored file"
gone g-codex     "codex/* slug, merged+clean"
kept h-codex-dirty "codex/* slug, merged but dirty (Codex's work in progress)"
kept i-other     "a branch outside wt/* and codex/* is never touched"
kept slot-1      "W35.warm-dd persistent slot tree survives housekeeping"
[ -f "$REPO/../slot-1/build/DD/warm.o" ] && echo "PASS: slot-1 build/DD preserved" || { echo "FAIL: slot-1 build/DD lost"; fail=1; }
kept slot-2      "W35.warm-dd dirty slot tree preserved"
kept slot-3      "W35.warm-dd unpushed slot tree preserved"
# W35.warm-dd: clean+published slot-1 moves cleanly to a new origin/main while keeping ./build/DD
( cd "$REPO" && echo adv > adv.txt && git add adv.txt && git commit -qm adv && git push -q origin HEAD:main )
git -C "$REPO/../slot-1" checkout -q -b wt/slot-1-next origin/main \
  && [ "$(git -C "$REPO/../slot-1" rev-parse HEAD)" = "$(git -C "$REPO" rev-parse origin/main)" ] \
  && [ -f "$REPO/../slot-1/build/DD/warm.o" ] \
  && echo "PASS: slot-1 moved cleanly to origin/main keeping build/DD" \
  || { echo "FAIL: slot-1 move failed or lost build/DD"; fail=1; }
housekeeping
git -C "$REPO" rev-parse --verify --quiet refs/heads/wt/slot-1-prev >/dev/null \
  && { echo "FAIL: old merged wt/slot-1-prev branch not deleted"; fail=1; } || echo "PASS: old merged wt/slot-1-prev branch deleted"
kept slot-1      "W35.warm-dd slot-1 still kept after move and second housekeeping"
[ -n "$(git -C "$REPO/../slot-2" status --porcelain)" ] && echo "PASS: slot-2 dirty edits intact" || { echo "FAIL: slot-2 dirty edits lost"; fail=1; }
! git -C "$REPO" merge-base --is-ancestor refs/heads/wt/slot-3-unpushed origin/main 2>/dev/null \
  && echo "PASS: slot-3 unpushed commit intact" || { echo "FAIL: slot-3 unpushed commit lost"; fail=1; }
git -C "$REPO" rev-parse --verify --quiet refs/heads/codex/w9-d1-x >/dev/null \
  && { echo "FAIL: merged codex/* branch not deleted"; fail=1; } || echo "PASS: merged codex/* branch deleted"
git -C "$REPO" rev-parse --verify --quiet refs/heads/feature/keep-me >/dev/null \
  && echo "PASS: feature/* branch kept" || { echo "FAIL: feature/* branch deleted"; fail=1; }
[ -e "$REPO/.git" ] && echo "PASS: primary checkout untouched" || { echo "FAIL: primary checkout gone"; fail=1; }
echo; [ $fail -eq 0 ] && echo "prove-housekeeping: ALL PASSED" || echo "prove-housekeeping: FAILURES"
exit $fail
