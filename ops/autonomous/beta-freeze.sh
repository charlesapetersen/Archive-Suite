#!/usr/bin/env bash
# beta-freeze.sh — W50.beta-freeze-guard: during the Closed Beta only fixes and the named fold-in items change
# app code.
#
# THE RULE (owner, 2026-12-09, SUITE_TODO `W50.beta-freeze-guard`). While the Closed Beta is open, app and
# package source changes only for
#   * an item tied to a suspect or a beta report  (S-NNN, a tag with an `sNNN` part such as
#     W49.comp-s224-verify, or a beta report id such as 20261209T081500Z-1a2b3c4d),
#   * a `W50.rc*` or `W50.beta*` item, or
#   * one of the named former-1.1 items in NAMED below, or the owner's corpus conversion
#     (W49.colab-corpus-convert and its Phase 2, owner, 2026-12-09 walkthrough: its Processor-side tool is
#     used only for his corpus, and Phase 1 must finish for his testing), and W46.p22-glm-settings-figure (owner,
#     2026-12-10 walkthrough: carry GLM's four-run mean and ship the table change with its solver assertions, which
#     live in the Processor's test drivers under Sources/), and W46.newspaper-27b-token-room (owner, 2026-12-11
#     walkthrough: give Qwen3.6 27B whole-page newspaper reads more output room), and W46.newspaper-27b-loop-reread
#     (owner, 2026-12-13 decisions pass: stop Qwen3.6 27B looping whole-page newspaper reads and re-read once with a
#     repetition penalty). The owner also approved
#     W46.settings-table-regen-drift on 2026-12-10 so the regenerated table and solver checks can ship after S-256.
# A `Revert "…"` commit also passes: it takes app source back, which is how a commit that slipped by is undone.
# Tests, harnesses, benchmarks, docs and ops stay free: only the FROZEN paths below are checked.
# A release branch was considered and deferred (`W50.v2-release-branch-decide`).
#
# HOW A COMMIT NAMES ITS ITEM. The reference must be in the commit's SUBJECT line, as every item commit here
# already writes it (`fix(notes): W50.rc2-notes-s230-verify — …`, `fix(notes): … (S-180)`). A body that only
# mentions a suspect in passing ("S-215 filed") does not make a commit a fix for it.
#
# LIFTED (owner, 2026-12-16 decisions pass): "We've been editing a lot of the app with my dogfood changes. I don't
# think we need beta exceptions like this." ACTIVE defaults to 0, so the hook and --since-start pass every commit.
# Setting it back to 1 is an owner call.
#
# WHEN THE BETA CLOSES. Set ACTIVE=0 below (an owner call), in a commit naming the call. There is no per-commit
# escape: the hook is the check, and `--no-verify` is forbidden here as for every hook (~/Claude/CLAUDE.md).
#
# Modes
#   beta-freeze.sh --commit-msg <file>   git commit-msg hook: checks the staged paths against the message
#   beta-freeze.sh --range <a..b>        lists commits in a range that broke the rule (exit 1 if any)
#   beta-freeze.sh --since-start         the same for FREEZE_START..origin/main (check-handoff.sh step 4b)
#   beta-freeze.sh --install             installs the commit-msg hook in the shared git hooks folder (idempotent)
# Exit: 0 = allowed / clean · 1 = refused / violations found · 2 = bad input
set -uo pipefail

ACTIVE="${BETA_FREEZE_ACTIVE:-0}"   # lifted 2026-12-16 (owner)
# The commit that recorded the owner's call; --since-start checks everything after it.
FREEZE_START="96ca27274"
# App and package source. Each is a path prefix from the repo root.
FROZEN_RE='^(ArchiveReader/macOS/Sources/|ArchiveNotes/macOS/Sources/|ArchiveProcessor/macOS/Sources/|ArchiveProcessor/ProcessorCore/Sources/|packages/[^/]+/Sources/|ArchiveProcessor/ArchiveCaptureiOS/Sources/|ArchiveProcessor/ArchiveCapture/app/src/main/)'
NAMED="W52.proc-note-link-def-and-router W52.proc-note-link-vlm-ship W49.proc-read-flag-newspaper-app W49.proc-read-flag-newspaper-whole-app W46.layout-photo-newspapers W46.seg-general-eval-ship W49.corpus-legacy-retire W49.colab-corpus-convert W49.colab-corpus-convert-full W52.newspaper-clipping-column-gate W46.p22-glm-settings-figure W46.newspaper-27b-token-room W46.newspaper-27b-loop-reread W46.settings-table-regen-drift W46.p23-advice-withdrawn-figures"

# frozen_paths: stdin = paths, stdout = the frozen ones.
frozen_paths() { grep -E "$FROZEN_RE" || true; }

# allowed_subject SUBJECT: 0 when the subject names an item the rule lets change app source.
allowed_subject() {
  local s="$1" tok
  # A revert takes app source back to what it was, which is how a commit that slipped past is undone.
  case "$s" in 'Revert "'*) return 0 ;; esac
  printf '%s\n' "$s" | grep -qE '(^|[^A-Za-z0-9])S-[0-9]{3,}([^0-9]|$)' && return 0
  printf '%s\n' "$s" | grep -qE '(^|[^0-9])[0-9]{8}T[0-9]{6}Z-[A-Za-z0-9_-]{8}' && return 0
  # Item tags: W<n>.<name>, trailing punctuation trimmed.
  for tok in $(printf '%s\n' "$s" | grep -oE 'W[0-9]+\.[A-Za-z0-9._-]*[A-Za-z0-9]'); do
    case "$tok" in W50.rc*|W50.beta*) return 0 ;; esac
    case " $NAMED " in *" $tok "*) return 0 ;; esac
    printf '%s\n' "$tok" | grep -qE '[.-]s[0-9]{3,}([.-]|$)' && return 0
  done
  return 1
}

refusal() {  # refusal SUBJECT PATHS
  cat >&2 <<EOF
⛔ W50.beta-freeze-guard: this commit changes app or package source during the Closed Beta.
   Owner, 2026-12-09: while the beta is open, app source changes only for an item tied to a suspect
   (S-NNN) or beta report, a W50.rc* or W50.beta* item, or a named fold-in item:
   $NAMED
   Name that item in the commit SUBJECT line. Tests, harnesses, benchmarks, docs and ops are not checked.
   Subject: $1
   App source in this commit:
$(printf '%s\n' "$2" | sed 's/^/     /')
   Rule and its lifting: ops/autonomous/beta-freeze.sh header. Do not bypass it with --no-verify.
EOF
}

check_range() {  # check_range A..B
  local bad=0 c subj paths
  while read -r c; do
    [ -n "$c" ] || continue
    paths="$(git diff-tree --no-commit-id --name-only -r "$c" | frozen_paths)"
    [ -n "$paths" ] || continue
    subj="$(git log -1 --format=%s "$c")"
    allowed_subject "$subj" && continue
    bad=1
    echo "W50.beta-freeze-guard: $(git log -1 --format=%h "$c") $subj"
    printf '%s\n' "$paths" | sed 's/^/    /'
  done < <(git rev-list --no-merges "$1" 2>/dev/null)
  [ "$bad" = 0 ] && echo "W50.beta-freeze-guard: no app-source commit outside the beta rule in $1"
  return "$bad"
}

install_hook() {
  local common hook marker='# W50.beta-freeze-guard commit-msg hook'
  common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || { echo "beta-freeze: not in a git repo" >&2; return 2; }
  hook="$common/hooks/commit-msg"
  if [ -e "$hook" ] && ! grep -qF "$marker" "$hook"; then
    echo "beta-freeze: $hook exists and is not ours; not replacing it (chain it by hand)" >&2
    return 1
  fi
  mkdir -p "$common/hooks"
  cat > "$hook.tmp.$$" <<EOF
#!/bin/sh
$marker (installed by ops/autonomous/beta-freeze.sh --install).
# Runs the checked-out tree's own copy, so a branch from before the guard existed is not checked.
top="\$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0
[ -f "\$top/ops/autonomous/beta-freeze.sh" ] || exit 0
exec /bin/bash "\$top/ops/autonomous/beta-freeze.sh" --commit-msg "\$1"
EOF
  chmod 755 "$hook.tmp.$$" && mv "$hook.tmp.$$" "$hook"
  echo "beta-freeze: commit-msg hook installed at $hook"
}

case "${1:-}" in
  --commit-msg)
    [ -n "${2:-}" ] && [ -f "$2" ] || { echo "beta-freeze: --commit-msg needs the message file" >&2; exit 2; }
    [ "$ACTIVE" = 1 ] || exit 0
    gitdir="$(git rev-parse --git-dir)"
    [ -f "$gitdir/MERGE_HEAD" ] && exit 0          # a merge brings commits that were each checked
    if git rev-parse --verify -q HEAD >/dev/null; then base=HEAD
    else base="$(git hash-object -t tree /dev/null)"; fi
    paths="$(git diff --cached --no-renames --name-only "$base" | frozen_paths)"
    [ -n "$paths" ] || exit 0
    subject="$(grep -v '^#' "$2" | grep -m1 -E '[^[:space:]]' || true)"
    allowed_subject "$subject" && exit 0
    refusal "$subject" "$paths"; exit 1 ;;
  --range)
    [ -n "${2:-}" ] || { echo "beta-freeze: --range needs A..B" >&2; exit 2; }
    check_range "$2"; exit $? ;;
  --since-start)
    [ "$ACTIVE" = 1 ] || { echo "W50.beta-freeze-guard: inactive (lifted by the owner on 2026-12-16)"; exit 0; }
    check_range "$FREEZE_START..${2:-origin/main}"; exit $? ;;
  --install) install_hook; exit $? ;;
  --allowed) allowed_subject "${2:-}"; exit $? ;;   # for the tests
  *) sed -n '2,27p' "$0" >&2; exit 2 ;;
esac
