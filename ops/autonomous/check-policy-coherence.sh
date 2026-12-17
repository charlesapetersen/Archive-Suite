#!/usr/bin/env bash
# check-policy-coherence.sh — assert the repo's PROSE does not contradict its current policy.
#
# WHY THIS EXISTS, and it is worth reading before adding a rule.
# On 2026-08-13 the owner lifted the per-item authorization requirement (TIER-2 IS THE GATE — `AGENTS.md`
# §*Gating baseline*). Four files were edited to say so. The old rule turned out to be restated in **ten more
# places**, including three that fail dangerously:
#   * `.maintenance/AUTONOMOUS_PLAN.md` — read FIRST and IN FULL by every session — still gave the general rule
#     "an item not named in the committed file by tag is still hold-queue";
#   * `ops/autonomous/README.md` — the REFERENCE definition of WS10 that every other doc cites by number —
#     still listed SPEC changes and irreversible-path findings as never-auto-executed;
#   * `SUITE_TODO.md`'s `R13d` entry still said "leave existing stamps alone; only strip them if the owner
#     explicitly asks" — the exact opposite of what he decided that day. That one fails by WRONG SHIP, not by a
#     park, which is the direction that actually costs something.
# Every one of those passed `check-tracker-sync.sh`, `check-todo-stubs.sh`, `check-handoff.sh` and
# `context-budget.sh`, because **all of those inspect checkbox and byte state and none of them reads prose.**
# In a repo where prose IS the instruction set for an unsupervised agent, that is a hole, not a nicety.
#
# The mechanism is deliberately dumb: a list of (forbidden pattern, why, allowed-exception) triples. A rule
# earns its place by having actually gone wrong once. Prose is not parseable, so this cannot be complete — it
# is a ratchet that stops a KNOWN contradiction coming back, not a proof of coherence.
#
# ⛔ NEVER silence a hit by widening an exception. Either the prose is wrong (fix it) or the policy changed
# (change the rule here, in the same commit, and say why in the message).
#
# Usage:  ./ops/autonomous/check-policy-coherence.sh
# Exit:   0 = coherent · 1 = at least one contradiction · 2 = cannot run
set -uo pipefail

git rev-parse --git-dir >/dev/null 2>&1 || { echo "check-policy-coherence: not in a git repo" >&2; exit 2; }
# Check the tree you are STANDING IN, not the primary: this is a check on the CONTENT of a checkout, so run
# from a worktree and it must judge that worktree's prose (otherwise you cannot iterate on a fix).
TREE="$(git rev-parse --show-toplevel 2>/dev/null)"
[ -d "$TREE" ] || { echo "check-policy-coherence: cannot resolve this checkout" >&2; exit 2; }
# ...with ONE exception: the plan is gitignored and exists ONLY in the primary checkout, and it is the most
# load-bearing prose file in the repo, so it is always read from there.
PRIMARY="$(cd "$(dirname "$(git rev-parse --git-common-dir)")" 2>/dev/null && pwd)"
cd "$TREE" || exit 2

fails=0
red()  { printf '\033[31m%s\033[0m' "$*"; }
green(){ printf '\033[32m%s\033[0m' "$*"; }

# Files whose prose instructs an agent. The scratch proof also uses this list to copy its fixtures.
# The gitignored plan is included ON PURPOSE — it is the single most
# load-bearing prose file in the repo and the only one no commit hook can ever see.
TARGETS=(
  AGENTS.md CLAUDE.md REVIEW.md OWNER_AUTHORIZATIONS.md SUITE_TODO.md
  ArchiveProcessor/CLAUDE.md ArchiveProcessor/AGENTS.md ArchiveProcessor/KNOWN_ISSUES.md ArchiveProcessor/TESTING.md
  ArchiveReader/CLAUDE.md ArchiveReader/AGENTS.md ArchiveReader/KNOWN_ISSUES.md
  ArchiveNotes/CLAUDE.md ArchiveNotes/AGENTS.md ArchiveNotes/KNOWN_ISSUES.md
  ops/autonomous/README.md ops/autonomous/resume-prompt.txt ops/autonomous/CODEX_RUNBOOK.md ops/autonomous/codex-preamble.txt
  verification/README.md execution-plans/verification-phase/01-daemon-plan.md
  execution-plans/items/W52.bench-lang-script-expand.md
  execution-plans/colab-dec27-finetune-plan.md execution-plans/colab-access.md
  ArchiveProcessor/scripts/E2E-PHONE-MAC.md
  REFERENCE.md ArchiveProcessor/REFERENCE.md ArchiveReader/REFERENCE.md ArchiveNotes/REFERENCE.md
)
# Absolute, because it never lives in a worktree.
[ -n "${PRIMARY:-}" ] && [ -f "$PRIMARY/.maintenance/AUTONOMOUS_PLAN.md" ] && TARGETS+=("$PRIMARY/.maintenance/AUTONOMOUS_PLAN.md")

# rule <id> <extended-regex> <why> [exception-regex]
# A line matching the exception is allowed — use it ONLY for a line that is explicitly historical
# (struck through, dated as superseded, or quoting the old rule in order to retire it).
# The regex is per-LINE, so it cannot see that a line is the CONTINUATION of a multi-line ~~strikethrough~~.
# For those, put an explicit `policy-ok` marker on the line — a comment in Markdown, e.g.
# `<!-- policy-ok: continuation of the struck-through pre-2026-08-13 rule above -->`. Explicit beats a fuzzy
# proximity window: the marker is greppable, and it forces whoever adds it to say why.
HIST='~~|superseded|SUPERSEDED|no longer|NO LONGER|REMOVED from|was lifted|do NOT put them back|until 2026-08-13|since 2026-08-13|de-gated|DE-GATED|NARROWED|reversed|REVERSED|WITHDRAWN|WAS WRONG|corrected 2026-08-13|historical|used to|check-policy-coherence|policy-ok|obsolete|retained as the record|That is obsolete'

# A long superseded section can be fenced off whole, rather than marking every line (W52.ops-plan-completeness-guard,
# owner 2026-12-17: the original Dec 27 Colab plan text stays as the archive note it is). Lines between a line that
# is only `<!-- policy-historical: begin ... -->` and one that is only `<!-- policy-historical: end -->` are blanked,
# so line numbers still match. Markers inside code fences, or not at the start of their line, do nothing, and a begin
# with no end fails the check below (it would otherwise silence every rule to the end of the file). Keep the fence
# to text that the file itself says is superseded.
# With SKIP_LOGS=1 (one rule's prefix), the plan's Daemon Report and Session Log are blanked too: they are dated
# records of what was asked and done, and a settled question there is not live guidance.
unhistorical() {
  awk -v logs="${SKIP_LOGS:-0}" '
    /^[[:space:]]*(```|~~~)/ { infence = !infence }
    !infence && logs == 1 && /^## / { inlog = ($0 ~ /^## (Daemon Report|Morning Review|Session Log)/) }
    !infence && /^[[:space:]]*<!-- *policy-historical: *begin/ { skip = 1 }
    { print ((skip || inlog) ? "" : $0) }
    !infence && /^[[:space:]]*<!-- *policy-historical: *end/ { skip = 0 }' "$1"
}
unterminated_historical() {
  awk '/^[[:space:]]*(```|~~~)/ { infence = !infence }
    !infence && /^[[:space:]]*<!-- *policy-historical: *begin/ { skip = 1; at = NR }
    !infence && /^[[:space:]]*<!-- *policy-historical: *end/ { skip = 0 }
    END { if (skip) print at }' "$1"
}

rule() {
  local id="$1" pat="$2" why="$3" exc="${4:-$HIST}" hit=0
  for f in "${TARGETS[@]}"; do
    [ -f "$f" ] || continue
    while IFS=: read -r ln text; do
      [ -n "$ln" ] || continue
      printf '%s' "$text" | grep -qE "$exc" && continue
      [ "$hit" = 0 ] && { printf '  %s %s\n' "$(red '✗')" "$id — $why"; hit=1; fails=$((fails+1)); }
      printf '      %s:%s  %s\n' "$f" "$ln" "$(printf '%s' "$text" | cut -c1-110)"
    done < <(unhistorical "$f" | grep -nE "$pat" 2>/dev/null)
  done
  [ "$hit" = 0 ] && printf '  %s %s\n' "$(green '✓')" "$id"
}

echo "check-policy-coherence: $TREE"
printf '\n\033[1m── the 2026-08-13 gating baseline (TIER-2 IS THE GATE) ──\033[0m\n'

rule "no-wholesale-clause" \
  'never authorized wholesale|only item by item|per item, never per category' \
  'the per-item authorization rule was lifted 2026-08-13; this phrasing reinstates it'

rule "no-owner-routing-of-findings" \
  'needs-owner (HOLD|hold) queue' \
  'a HIGH finding on an irreversible path is now an ordinary Tier-2 item, NOT hold-queue'

rule "money-not-gated" \
  'Money paths are unchanged|request the appropriate API key from the user|needs: owner decision' \
  'money was de-gated 2026-08-13 — no per-item grant and no per-run permission step'

rule "spec-not-owner-gated" \
  '(SPEC|tag-format)[^.]{0,60}(HOLD.?QUEUE|owner.?gate|owner hold)|owner hold-queue' \
  'a SPEC/tag-format edit is Tier-2, not owner-gated, since 2026-08-13'

# Added 2026-08-13 after the adversarial review found the FIRST pass of these fixes had cleared the prose
# sentence on an item but left its bolded TITLE and its trailing metadata field saying "NEEDS THE OWNER" /
# "needs: owner" — and resume-prompt.txt defines that literal token as must-not-execute. A gate marker can hide
# in three places in one entry; the earlier rules only looked at one of them.
rule "no-stale-owner-marker" \
  'NEEDS THE OWNER|NEEDS OWNER|\| *needs: owner|owner-gated by default|HOLD QUEUE — money|Do NOT auto-fix|still HOLD-QUEUE' \
  'an item offered as actionable must not carry an owner-gate marker in its title, body or metadata tail'

rule "unlisted-is-not-hold" \
  'not named in the committed file by tag is still hold-queue|is still hold-queue' \
  'OWNER_AUTHORIZATIONS.md is a RECORD now — absence from it means nothing'

printf '\n\033[1m── decisions the owner has already made (a spec must not still ask) ──\033[0m\n'

rule "r13d-strips" \
  'leave existing stamps alone|do-NOT-strip|do NOT strip' \
  'R13d: the owner AUTHORIZED stripping on 2026-08-13; the old default is reversed'

rule "no-stale-decide-first" \
  'Decide first:' \
  'an item still asking the owner to decide something he has decided'

rule "no-stale-relay-model-request" \
  'Newer gateway models need the owner to request access|models are requested for the gateway|request newer Google models on the Stanford gateway|draft the access request for the newer Gemini models' \
  'the 2026-11-28 owner decision uses models already served by the Stanford relay' \
  'SUPERSEDED|[Hh]istorical|policy-ok'

# Added 2026-08-13 after the THIRD instance of one shape: an item whose spec records a decision NOT to do the
# work, sitting in the actionable queue with no owner marker (R13d's no-strip default, W25.retry-backend's
# "Decide first", and W23.m4-fu — caught only by walking the first five items the resolver would offer). The
# daemon reads the one-liner, follows the pointer, and implements something the owner declined.
rule "no-declined-work-offered" \
  'chose to keep the current behaviour|implement it only if|filed as the reversal' \
  'an item recording a decision AGAINST the work must be owner-gated, not offered as actionable'

# Owner, 2026-12-16/17: the Colab 20x plan (2,000 CU expiring 2027-01-15) superseded the Dec 25 last-dispatch /
# Dec 27 hard cutoff. A live line that still schedules work against that cutoff sends a session racing a deadline
# that no longer exists (W52.ops-plan-completeness-guard). The original plan text is fenced as historical.
SKIP_LOGS=1 rule "no-stale-dec25-colab-cutoff" \
  '[Dd]ec(ember)? 25[^|]{0,40}([Cc]utoff|CUTOFF|[Ll]ast normal|LAST NORMAL)|([Ll]ast normal|LAST NORMAL) (GPU )?[Dd](ispatch|ISPATCH)|[Dd]ec(ember)? 27 [Hh]ard.?[Cc]utoff|2026-12-27[^|]{0,30}([Cc]utoff|[Dd]eadline)' \
  'the Dec 25/Dec 27 Colab cutoff was superseded by the 20x plan (2026-12-16); schedule against 2027-01-15' \
  "$HIST|[Ss]upersedes|[Ss]uperseded|originally"

for f in "${TARGETS[@]}"; do
  [ -f "$f" ] || continue
  at="$(unterminated_historical "$f")"
  if [ -n "$at" ]; then
    printf '  %s historical-fence-closed — %s:%s opens <!-- policy-historical: begin --> with no end marker\n' \
      "$(red '✗')" "$f" "$at"
    fails=$((fails+1))
  fi
done

printf '\n\033[1m── gates that MUST survive (the inverse risk: too permissive) ──\033[0m\n'
must_exist() {
  local id="$1" pat="$2" n
  n="$(grep -rlE -- "$pat" "${TARGETS[@]}" 2>/dev/null | wc -l | tr -d ' ')"
  if [ "${n:-0}" -ge "${3:-1}" ]; then printf '  %s %s (%s file(s))\n' "$(green '✓')" "$id" "$n"
  else printf '  %s %s — expected >=%s file(s), found %s\n' "$(red '✗')" "$id" "${3:-1}" "$n"; fails=$((fails+1)); fi
}
# ⚠️ Added 2026-08-13 after the worst error of that day: a byte-budget trim DELETED the whole §Gating baseline
# section from AGENTS.md, leaving four dangling pointers to it and the policy stated nowhere — and THIS CHECKER
# passed, because it only looked for FORBIDDEN phrases. A ratchet that asserts what must be ABSENT and never what
# must be PRESENT cannot notice the authority disappearing. Assert the policy exists before asserting its edges.
must_exist "policy-section-exists" '^## Gating baseline — TIER-2 IS THE GATE' 1
must_exist "three-owner-gates-named" 'Still owner-gated — these three' 1
must_exist "real-corpus-still-gated" 'REAL corpus|real corpus' 5
must_exist "tier3-release-still-gated" 'Tier-3 release|gh release' 2
must_exist "tier2-still-mandatory" 'Tier-2' 8
# Owner, 2026-12-09: a local test DMG is not a release; the one route is release/build-local-test-dmg.sh.
must_exist "local-test-dmg-not-a-release" 'local test DMG is not a release \(owner, 2026-12-09\)' 1
# Owner, 2026-10-25: comparable gateway benchmark uploads must not acquire a new per-run permission gate.
must_exist "benchmark-upload-standing-approval" 'Benchmark uploads are authorized \(owner, 2026-10-25\)' 1

rule "no-mandatory-full-vm-suite" \
  "run a full lane once, at the end|The full lane is the|item.s final proof, run once when the targeted runs pass" \
  "focused VM tests are sufficient for a small fix; full app suites need a specific reason"
must_exist "focused-vm-is-sufficient" 'Focused VM tests are sufficient for small fixes' 1

# Owner, 2026-12-15 (Round 6 audit) & 2026-12-16 (mechanical completion gates):
# UI and speed fixes are ticked only after a VM run or measured real batch, enforced by plan-edit.py,
# and every dogfood build waits behind a dedicated combined in-app check gate.
must_exist "tried-in-app-before-ticked" 'ticked only once (it has been )?tried in the app' 3
must_exist "mechanical-plan-complete-gates" '--verified.*--partial.*--followup' 2
if grep -qF 'Combined in-app check gate (mandatory before every build' ArchiveProcessor/TESTING.md; then
  printf '  %s dogfood-combined-in-app-check\n' "$(green '✓')"
else
  printf '  %s dogfood-combined-in-app-check — restore the mandatory combined in-app check gate in ArchiveProcessor/TESTING.md\n' "$(red '✗')"
  fails=$((fails+1))
fi
must_exist "standing-archive-materials-access" 'standing approval for all access to their Archive Suite materials short of online publication' 1

# The live queue is gitignored. Check its actual membership as well as the written policy.
if [ -f "$PRIMARY/.maintenance/AUTONOMOUS_PLAN.md" ]; then
  if bash ops/autonomous/plan-edit.sh "$PRIMARY/.maintenance/AUTONOMOUS_PLAN.md" check-processor-priority; then
    printf '  %s processor-walkthrough-priority\n' "$(green '✓')"
  else
    printf '  %s processor-walkthrough-priority — reconcile Tier P with plan-edit.sh prioritize-processor\n' "$(red '✗')"
    fails=$((fails+1))
  fi
fi

# W40.root-marker(-auto): the Core Directive must disclose the owner's one root-file exception.
# Pin its presence in the authoritative guide (another file mentioning it cannot substitute).
if grep -qF 'One named exception: choosing a folder' ArchiveReader/CLAUDE.md \
   && grep -qF '`.archive-suite-root.json`' ArchiveReader/CLAUDE.md; then
  printf '  %s reader-root-marker-disclosed\n' "$(green '✓')"
else
  printf '  %s reader-root-marker-disclosed — restore the choosing-a-folder exception in Reader CORE DIRECTIVE\n' "$(red '✗')"
  fails=$((fails+1))
fi

# Owner call 30 (2026-11-21): bug suspects go straight to verification, with phase rule 5a retained.
if grep -qF 'without asking the owner to review them individually' CLAUDE.md \
   && grep -qF 'queue verification for every new bug suspect' verification/README.md \
   && grep -qF 'without an individual walkthrough question' execution-plans/verification-phase/01-daemon-plan.md; then
  printf '  %s bug-suspect-verification-authorized\n' "$(green '✓')"
else
  printf '  %s bug-suspect-verification-authorized — restore owner call 30 in the guides\n' "$(red '✗')"
  fails=$((fails+1))
fi

if grep -qxF '@AGENTS.md' CLAUDE.md \
   && grep -qxF '## Independent verification' AGENTS.md \
   && grep -qF 'separate session on a different model' AGENTS.md \
   && grep -qF 'Follow root AGENTS.md for shared rules' ops/autonomous/resume-prompt.txt \
   && grep -qF 'For an independent check required by AGENTS.md' ops/autonomous/codex-preamble.txt; then
  printf '  %s shared-independent-verification\n' "$(green '✓')"
else
  printf '  %s shared-independent-verification — both agents need the independent-check rule in AGENTS.md\n' "$(red '✗')"
  fails=$((fails+1))
fi
for app in ArchiveProcessor ArchiveReader ArchiveNotes; do
  if grep -qxF '@AGENTS.md' "$app/CLAUDE.md" && grep -qF '](CLAUDE.md)' "$app/AGENTS.md"; then
    printf '  %s %s shared guides\n' "$(green '✓')" "$app"
  else
    printf '  %s %s shared guides — restore the links between CLAUDE.md and AGENTS.md\n' "$(red '✗')" "$app"
    fails=$((fails+1))
  fi
done

# The standing language threshold applies to Wave 5A manuscript options too.
source_threshold='Once any non-European continent has more than 2 European-language sources, all new sources for that continent must come from non-European languages (exceptions may be made for creoles, not for mainstream European languages).'
expansion_plan=execution-plans/items/W52.bench-lang-script-expand.md
# The owner scoped the rule to the public expansion track on 2026-12-16 (walkthrough, baad87832), which
# renamed the CLAUDE.md heading; the rule's core sentence must still appear in both guides.
gt_core='NEVER use an agent or LLM to author, transcribe, check or correct benchmark'
if grep -qF 'ZERO-TOLERANCE — public OCR benchmark expansion ground truth ONLY' CLAUDE.md \
   && grep -qF "$gt_core" CLAUDE.md \
   && grep -qF '5. **ZERO-TOLERANCE — benchmark ground truth' "$expansion_plan" \
   && grep -qF "$gt_core" "$expansion_plan" \
   && grep -qF 'all five checks' "$expansion_plan"; then
  printf '  %s benchmark-ground-truth\n' "$(green '✓')"
else
  printf '  %s benchmark-ground-truth — restore the independent transcription rule in both guides\n' "$(red '✗')"
  fails=$((fails+1))
fi
if grep -qF "$source_threshold" SUITE_TODO.md \
   && grep -qF "$source_threshold" "$expansion_plan" \
   && grep -qF 'Apply the **non-European material rule and standing source threshold** above' "$expansion_plan"; then
  printf '  %s benchmark-source-threshold\n' "$(green '✓')"
else
  printf '  %s benchmark-source-threshold — restore the standing rule in the tracker and expansion plan\n' "$(red '✗')"
  fails=$((fails+1))
fi

printf '\n'
if [ "$fails" -gt 0 ]; then
  printf '%s — %d rule(s) violated. Fix the prose, or change the rule here IN THE SAME COMMIT and say why.\n' \
    "$(red 'POLICY COHERENCE: FAIL')" "$fails"
  exit 1
fi
printf '%s\n' "$(green 'POLICY COHERENCE: OK')"
exit 0
