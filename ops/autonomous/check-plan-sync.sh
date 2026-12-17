#!/usr/bin/env bash
# check-plan-sync.sh — no active execution plan may drop out of the tracker silently (W52.ops-plan-completeness-guard).
#
# WHY THIS EXISTS (owner, 2026-12-17). `colab-dec27-finetune-plan.md` and `LOCAL_MODEL_INTEGRATION.md` were
# orphaned on handoff: stages that were never queued, and a plan the tracker no longer linked. Every other guard
# reads checkbox state in SUITE_TODO.md and the plan; none read `execution-plans/*.md`. This one checks that every
# ACTIVE top-level plan (not `items/`, not marked `<!-- plan-status: reference|retired -->`):
#   1. is linked in SUITE_TODO.md §"Active execution plans";
#   2. carries a `<!-- plan-manifest ... -->` block with its child tags and a `closeout:` tag;
#   3. lists only tags that are open in SUITE_TODO.md, `[x]` in SUITE_TODO_DONE.md, or marked
#      DONE / SKIPPED / SUPERSEDED / MERGED:<TAG>.
# The parser and the manifest format are in plan_manifest.py, shared with plan-edit.py's Gate 5, which refuses to
# tick a plan's closeout item while a child is unfinished.
#
# Read-only. Makes no edits and no commits. Invoked WARN-ONLY by health-gate.sh and upkeep.sh (`|| true`), like
# check-todo-stubs.sh: a docs-hygiene nit must never park a run whose builds and suites are green.
#
# Exit: 0 = clean   1 = problem(s) found   2 = bad input
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
REPO="${AUTONOMOUS_REPO:-$ROOT}"
exec /usr/bin/python3 "$(dirname "$0")/plan_manifest.py" check "$REPO"
