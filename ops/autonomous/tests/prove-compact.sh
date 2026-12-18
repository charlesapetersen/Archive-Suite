#!/usr/bin/env bash
# prove-compact.sh — regression harness for compact-plan.sh (Session Log + Daemon Report rotation).
#
# Builds synthetic AUTONOMOUS_PLAN.md fixtures in a sandbox and runs the REAL compact-plan.sh against
# them, asserting: old entries archived / recent kept, every OTHER section byte-identical, live anchors
# survive, idempotency, under-trigger no-ops, and — the WS8 subshell contract — that Daemon Report
# rotates even when the Session Log pass no-ops. No network, no real plan, no daemon.
set -u
# Hermetic: the health gate can itself run under worker-state.py idle upkeep, which exports these; inherited,
# they make every case below take the "coordinated child without a lock fd" branch and skip Pass 4/5
# (gate-fix 2026-12-18). Case R sets them explicitly where it tests that path.
unset AUTONOMOUS_COORDINATED_UPKEEP AUTONOMOUS_PLAN_LOCK_FD PLAN_LOCK_HELD COMPACT_REQUIRE_IDLE

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../compact-plan.sh"
[ -f "$SCRIPT" ] || { echo "FATAL: compact-plan.sh not found at $SCRIPT"; exit 1; }

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); printf '  ok  %s\n' "$1"; }
no(){ FAIL=$((FAIL+1)); printf 'FAIL  %s\n' "$1"; }
chk(){ if eval "$2"; then ok "$1"; else no "$1"; fi; }

# ---- fixture builder: $1=#sessionlog entries  $2=#daemon-report entries  -> writes $SANDBOX/plan.md ----
make_plan(){
  local nlog="$1" nmr="$2" f="$SANDBOX/plan.md" i
  rm -f "$f" "$f.bak"   # fresh fixture — the path is reused across cases
  {
    echo "# AUTONOMOUS_PLAN"
    echo ""
    echo "RUN STATUS: IN_PROGRESS"
    echo ""
    echo "## PRIME DIRECTIVES"
    echo "- never work in the primary checkout"
    echo ""
    echo "## RESUME PROTOCOL"
    echo "1. read this plan"
    echo ""
    echo "## WORK QUEUE"
    echo "- [ ] WS8 rotate daemon report"
    echo "- [x] WS5 status digest"
    echo ""
    echo "## Session Log"
    # newest-FIRST, exactly like the real plan (sessions PREPEND): entry $nlog = newest (top), entry 1 = oldest
    # (bottom) — the same direction the Daemon Report fixture below already uses.
    # ⚠ This emitted OLDEST-first until 2026-08-06. `ce49ead` made Pass 1 newest-first (its bug 2, "PASS 1 RAN
    # BACKWARDS") without updating this fixture, so Case A's three ORDERING assertions went RED at that commit
    # and STAYED red — unnoticed, because nothing in the repo ever ran this harness (its only reference was one
    # sentence in ops/autonomous/README.md). It is a health-gate step now.
    # (`seq 1 0` emits "1 0" on BSD — guard it.)
    [ "$nlog" -ge 1 ] && for i in $(seq "$nlog" -1 1); do echo "- SLOG entry $i"; done
    echo ""
    echo "## Daemon Report"
    echo ""
    echo "(section preamble that must survive)"
    echo ""
    # newest-first: entry 1 = newest (top), entry $nmr = oldest (bottom) — matches real plan
    [ "$nmr" -ge 1 ] && for i in $(seq 1 "$nmr"); do
      echo "**[2026-07-$(printf '%02d' $i)] MR entry $i — headline.**"
      echo "- detail bullet for entry $i"
      echo "sub-line for entry $i"
      echo ""
    done
    # optional 3rd arg: append a section AFTER Daemon Report (exercises the after-region tail splice)
    if [ -n "${3:-}" ]; then
      echo "## E2E findings"
      echo "- trailing section line A"
      echo "- trailing section line B"
    fi
  } > "$f"
  echo "$f"
}

run(){ AUTONOMOUS_PLAN="$1" AUTONOMOUS_SESSION_ARCHIVE="$SANDBOX/slog-arch.md" \
       AUTONOMOUS_DR_ARCHIVE="${MRARCH:-$SANDBOX/mr-arch.md}" \
       KEEP="${KEEP:-12}" TRIGGER="${TRIGGER:-40}" DR_KEEP="${DR_KEEP:-15}" DR_TRIGGER="${DR_TRIGGER:-25}" DR_MAX_BYTES="${DR_MAX_BYTES:-24000}" \
       bash "$SCRIPT" "$SANDBOX" >"$SANDBOX/out.txt" 2>&1; }

section(){ # print lines of a '## X' section (exclusive of next '## ') from file $1, header $2
  awk -v hdr="$2" 'BEGIN{p=0} $0 ~ ("^## " hdr){p=1;next} p&&/^## /{p=0} p' "$1"; }

echo "== compact-plan.sh regression =="

# ---------- Case A: both sections over trigger ----------
PLAN="$(make_plan 60 40)"
cp "$PLAN" "$SANDBOX/pre.md"
run "$PLAN"

chk "A slog archived down to KEEP=12"        "[ \"\$(grep -c '^- SLOG entry ' '$PLAN')\" = 12 ]"
chk "A slog kept the NEWEST (entry 60)"       "grep -q '^- SLOG entry 60$' '$PLAN'"
chk "A slog dropped the OLDEST (entry 1)"     "! grep -q '^- SLOG entry 1$' '$PLAN'"
chk "A slog oldest went to archive"           "grep -q '^- SLOG entry 1$' '$SANDBOX/slog-arch.md'"
chk "A MR archived down to DR_KEEP=15"         "[ \"\$(grep -c '^\\*\\*\\[' '$PLAN')\" = 15 ]"
chk "A MR kept the NEWEST (entry 1, top)"      "grep -q 'MR entry 1 —' '$PLAN'"
chk "A MR dropped an OLD entry (entry 40)"     "! grep -q 'MR entry 40 —' '$PLAN'"
chk "A MR old entry+sublines went to archive"  "grep -q 'MR entry 40 —' '$SANDBOX/mr-arch.md' && grep -q 'sub-line for entry 40' '$SANDBOX/mr-arch.md'"
chk "A MR preamble survived inline"            "grep -q 'section preamble that must survive' '$PLAN'"
# every non-log/non-MR section byte-identical to the pre-image
for s in "PRIME DIRECTIVES" "RESUME PROTOCOL" "WORK QUEUE"; do
  chk "A section '$s' byte-identical" "diff -q <(section '$SANDBOX/pre.md' '$s') <(section '$PLAN' '$s') >/dev/null"
done
chk "A RUN STATUS survived"                    "grep -q '^RUN STATUS: IN_PROGRESS' '$PLAN'"
chk "A .bak was written"                       "[ -f '$PLAN.bak' ]"

# idempotency: a second run is a no-op on both sections
cp "$PLAN" "$SANDBOX/after1.md"
run "$PLAN"
chk "A idempotent (plan unchanged on 2nd run)" "diff -q '$SANDBOX/after1.md' '$PLAN' >/dev/null"

# ---------- Case B: Session Log UNDER trigger, Daemon Report OVER — MR must still rotate ----------
PLAN="$(make_plan 5 40)"
run "$PLAN"
chk "B slog untouched (under trigger)"         "[ \"\$(grep -c '^- SLOG entry ' '$PLAN')\" = 5 ]"
chk "B MR still rotated to 15 (Pass 2 ran)"     "[ \"\$(grep -c '^\\*\\*\\[' '$PLAN')\" = 15 ]"
chk "B slog no-op logged"                      "grep -q 'Session Log entries <= trigger' '$SANDBOX/out.txt'"

# ---------- Case C: both UNDER trigger — total no-op ----------
PLAN="$(make_plan 5 5)"
cp "$PLAN" "$SANDBOX/preC.md"
run "$PLAN"
chk "C total no-op (plan unchanged)"           "diff -q '$SANDBOX/preC.md' '$PLAN' >/dev/null"
chk "C no MR .bak created"                      "[ ! -f '$PLAN.bak' ]"

# ---------- W30.dr-walkthrough-anchor: never archive unwalked owner decisions or the stop marker ----------
# The marker is itself the H3 header for its entry. Test it above, at, and below an ordinary DR_KEEP=3 cut;
# the below-cut case must retain one extra entry. Without any marker, the historical three-entry rotation remains.
mark_walkthrough(){
  local f="$1" ordinal="$2"
  perl -0pi -e "s/^\\*\\*\\[2026-07-0?${ordinal}\\] MR entry ${ordinal} — headline\\.\\*\\*/### ✅ 2026-08-16 — walkthrough done; marker ${ordinal}/m" "$f"
}
assert_anchor_case(){
  local ordinal="$1" kept="$2" label="$3"
  PLAN="$(make_plan 5 10)"; mark_walkthrough "$PLAN" "$ordinal"
  DR_KEEP=3 DR_TRIGGER=5 run "$PLAN"
  chk "O $label marker survives inline"         "grep -q 'walkthrough done; marker $ordinal' '$PLAN'"
  chk "O $label keeps $kept entries"            "[ \"\$(grep -Ec '^\\*\\*\\[|^### ' '$PLAN')\" = $kept ]"
  chk "O $label archives the next oldest entry" "grep -q 'MR entry $((kept + 1)) —' '$SANDBOX/mr-arch.md' && ! grep -q 'MR entry $((kept + 1)) —' '$PLAN'"
}
assert_anchor_case 2 3 "above cut"
assert_anchor_case 3 3 "at cut"
assert_anchor_case 4 4 "below cut"

PLAN="$(make_plan 5 10)"
DR_KEEP=3 DR_TRIGGER=5 run "$PLAN"
chk "O no-marker plan keeps the ordinary three entries" "[ \"\$(grep -c '^\\*\\*\\[' '$PLAN')\" = 3 ]"
chk "O no-marker plan archives entry 4 as before"       "grep -q 'MR entry 4 —' '$SANDBOX/mr-arch.md' && ! grep -q 'MR entry 4 —' '$PLAN'"

PLAN="$(make_plan 5 10)"; mark_walkthrough "$PLAN" 4; cp "$PLAN" "$SANDBOX/preO-budget.md"
DR_KEEP=3 DR_TRIGGER=5 DR_MAX_BYTES=200 run "$PLAN"
chk "O over-budget anchor leaves the plan untouched"    "diff -q '$SANDBOX/preO-budget.md' '$PLAN' >/dev/null"
chk "O over-budget anchor emits a loud alarm"            "grep -q 'ALARM.*walkthrough anchor' '$SANDBOX/out.txt'"

PLAN="$(make_plan 5 10)"; mark_walkthrough "$PLAN" 1; cp "$PLAN" "$SANDBOX/preO-newest-budget.md"
DR_KEEP=3 DR_TRIGGER=5 DR_MAX_BYTES=100 run "$PLAN"
chk "O over-budget newest anchor leaves the plan untouched" "diff -q '$SANDBOX/preO-newest-budget.md' '$PLAN' >/dev/null"
chk "O over-budget newest anchor emits a loud alarm"        "grep -q 'ALARM.*walkthrough anchor' '$SANDBOX/out.txt'"

# ---------- Case D: no Daemon Report header at all — Pass 2 skips cleanly ----------
PLAN="$(make_plan 60 0)"
# make_plan still emits the '## Daemon Report' header; strip it to simulate an old plan
grep -v '^## Daemon Report' "$PLAN" > "$PLAN.tmp" && mv "$PLAN.tmp" "$PLAN"
run "$PLAN"
chk "D slog still compacted without MR header"  "[ \"\$(grep -c '^- SLOG entry ' '$PLAN')\" = 12 ]"
chk "D MR skip logged"                          "grep -q 'no .## Daemon Report. header' '$SANDBOX/out.txt'"

# ---------- Case D2: the LEGACY '## Morning Review' header still rotates (renamed 2026-08-05) ----------
# daemon.sh installs the compactor from the primary checkout while the plan lives on disk, so a new script
# meeting an old plan is an ordinary skew — and a compactor that cannot find its own section silently
# stops bounding the file. The header match is an alternation; this proves it stays one.
PLAN="$(make_plan 5 40)"
perl -pi -e 's/^## Daemon Report$/## Morning Review/' "$PLAN"
run "$PLAN"
chk "D2 legacy header rotated to DR_KEEP=15"    "[ \"\$(grep -c '^\\*\\*\\[' '$PLAN')\" = 15 ]"
chk "D2 legacy header itself survives"          "grep -q '^## Morning Review' '$PLAN'"
chk "D2 legacy rotation was not a skip"         "! grep -q 'header — skip DR' '$SANDBOX/out.txt'"

# ---------- Case E: plan with NO trailing newline — the last line must NOT be lost (HIGH-1 regression) ----------
# slog UNDER trigger so Pass 1 no-ops (its awk mv would otherwise re-terminate the file and mask the bug);
# then strip the file's trailing newline so its final content line ('sub-line for entry 30', the OLDEST entry,
# which belongs in the archived tail) is unterminated — the exact precondition of the wc/sed data-loss bug.
PLAN="$(make_plan 5 30)"
printf '%s' "$(cat "$PLAN")" > "$PLAN.nonl" && mv "$PLAN.nonl" "$PLAN"   # drop the single trailing newline
chk "E precondition: no trailing newline"       "[ \"\$(tail -c1 '$PLAN' | wc -l | tr -d ' ')\" = 0 ]"
run "$PLAN"
chk "E rotated to 15 real entries"              "[ \"\$(grep -c '^\\*\\*\\[2026' '$PLAN')\" = 15 ]"
chk "E last line SURVIVES in the archive"       "grep -q '^sub-line for entry 30\$' '$SANDBOX/mr-arch.md'"
chk "E last line removed from the plan"          "! grep -q '^sub-line for entry 30\$' '$PLAN'"
chk "E no conservation failure"                 "! grep -qi 'conservation FAIL' '$SANDBOX/out.txt'"
chk "E plan re-terminated (trailing newline)"    "[ \"\$(tail -c1 '$PLAN' | wc -l | tr -d ' ')\" = 1 ]"

# ---------- Case F: a section AFTER Daemon Report must survive byte-identical (tail-splice) ----------
PLAN="$(make_plan 5 40 trailing)"
section "$PLAN" "E2E findings" > "$SANDBOX/preF-e2e.txt"
run "$PLAN"
chk "F MR rotated to 15"                         "[ \"\$(grep -c '^\\*\\*\\[2026' '$PLAN')\" = 15 ]"
chk "F trailing section survived byte-identical" "diff -q '$SANDBOX/preF-e2e.txt' <(section '$PLAN' 'E2E findings') >/dev/null"
chk "F trailing section still present"           "grep -q 'trailing section line B' '$PLAN'"

# ---------- Case G: STRUCTURAL header detection (blank-preceded '**[') on the real header zoo ----------
# A purpose-built plan whose newest (kept) entries exercise every case the WS8 reviews raised:
#   * entry 1's body has TWO column-0 '**[' lines that are NOT blank-preceded — a non-date '**[note] …' and a
#     date-SHAPED '**[2026-05-09] …' — both must be treated as body (not counted, not torn from the entry);
#   * entry 2 is a date+QUALIFIER header '**[2026-08-31, GUI-ON session] …' (must count as a real entry);
#   * entry 3 is a NON-date header '**[HISTORICAL — …]' (must count as a real entry).
# 30 real (blank-preceded) headers total, so the cut runs. keep 15 -> entries 1-3 + plain 4-15 inline, plain
# 16-30 archived. If either mid-body line were miscounted, the ordinal would shift and the plain-15/16 boundary
# would move — the boundary assertions pin it exactly.
gplan="$SANDBOX/plan.md"; rm -f "$gplan" "$gplan.bak"
{
  printf '# P\n\nRUN STATUS: IN_PROGRESS\n\n## PRIME DIRECTIVES\n- x\n\n## RESUME PROTOCOL\n1. y\n\n'
  printf '## WORK QUEUE\n- [ ] z\n\n## Session Log\n- SLOG entry 1\n\n## Daemon Report\n\n(preamble)\n\n'
  printf '**[2026-09-01] NEWEST real entry.**\n- normal bullet\n'
  printf '**[note] mid-body not-a-header**\n**[2026-05-09] mid-body date-shaped not-a-header**\nsub A of newest\n\n'
  printf '**[2026-08-31, GUI-ON session] qualifier header entry.**\n- bullet\n\n'
  printf '**[HISTORICAL — superseded] non-date header entry.**\n- bullet\n\n'
  for i in $(seq 4 30); do printf '**[2026-08-%02d] plain entry %d.**\n- bullet for plain entry %d\n\n' "$((i-3))" "$i" "$i"; done
} > "$gplan"
PLAN="$gplan"; run "$PLAN"
chk "G non-date mid-body line kept inline (not torn)"   "grep -q '^\\*\\*\\[note\\] mid-body' '$PLAN'"
chk "G date-shaped mid-body line kept inline (not torn)" "grep -q '^\\*\\*\\[2026-05-09\\] mid-body' '$PLAN'"
chk "G mid-body lines NOT archived"                     "! grep -q 'mid-body' '$SANDBOX/mr-arch.md'"
chk "G date+qualifier header counted+kept"              "grep -q 'qualifier header entry' '$PLAN'"
chk "G non-date header counted+kept"                    "grep -q 'non-date header entry' '$PLAN'"
chk "G boundary: plain entry 15 kept inline"            "grep -q 'plain entry 15\\.' '$PLAN'"
chk "G boundary: plain entry 16 archived"               "grep -q 'plain entry 16\\.' '$SANDBOX/mr-arch.md' && ! grep -q 'plain entry 16\\.' '$PLAN'"
chk "G oldest plain entry 30 archived"                  "grep -q 'plain entry 30\\.' '$SANDBOX/mr-arch.md'"
chk "G no conservation failure"                         "! grep -qi 'conservation FAIL' '$SANDBOX/out.txt'"

# ---------- Case H: archive-write failure aborts BEFORE the mv — plan untouched (MEDIUM-3 + rollback) ----------
PLAN="$(make_plan 5 40)"
cp "$PLAN" "$SANDBOX/preH.md"
mkdir -p "$SANDBOX/mrarch-is-a-dir"   # '>>' onto a directory fails -> archive write cannot succeed
MRARCH="$SANDBOX/mrarch-is-a-dir" run "$PLAN"
chk "H plan UNTOUCHED after archive failure"     "diff -q '$SANDBOX/preH.md' '$PLAN' >/dev/null"
chk "H archive-failure logged"                   "grep -q 'archive write failed' '$SANDBOX/out.txt'"

# ---------- Case I: a mid-body (NON-blank-preceded) '## ' must NOT truncate the region ----------
# Inject a column-0 '## ' into the newest entry's body right after a bullet (so it is NOT blank-preceded). With
# the old "any '## ' ends the region" rule this truncated the count to 1 -> total no-op (30 entries left). The
# blank-preceded region-end rule ignores it, so the rotation proceeds and keeps exactly 15.
PLAN="$(make_plan 5 30)"
perl -0pi -e 's/(^- detail bullet for entry 1\n)/$1## fake heading pasted in a body\n/m' "$PLAN"
run "$PLAN"
chk "I mid-body '## ' did not truncate (kept 15)"  "[ \"\$(grep -c '^\\*\\*\\[2026' '$PLAN')\" = 15 ]"
chk "I mid-body '## ' kept inline with its entry"  "grep -q '^## fake heading pasted' '$PLAN'"
chk "I rotation happened (oldest entry archived)"  "grep -q 'MR entry 30 ' '$SANDBOX/mr-arch.md'"
chk "I no conservation failure"                    "! grep -qi 'conservation FAIL' '$SANDBOX/out.txt'"

# ===== BUG 4 (2026-08-06): a real section header must bound a region even with NO blank line before it =====
# All three cases below FAIL against the pre-fix blank-preceded-only rule. Case J is the incident that parked
# the daemon; K and L are the two sibling data-LOSS paths found while fixing it (J only under-compacts).
noblank(){ perl -0pi -e "s/\n\n(## \Q$2\E)/\n\$1/" "$1"; }   # delete the blank line before header $2 in file $1
isnoblank(){ awk -v hdr="$2" '$0 ~ ("^## " hdr){print (pb?"y":"n")} {pb=($0~/^[[:space:]]*$/)}' "$1" | grep -q '^n$'; }

# ---------- Case J: Pass 1 — '## Daemon Report' with NO preceding blank line ----------
# THE LIVE INCIDENT. Session Log entries are blank-SEPARATED and newest-PREPENDED, so the separator that ends up
# against the NEXT header is exactly the one that goes missing. Old rule => the region ran to EOF, swept the whole
# Daemon Report into the drop set, and aborted on the anchor guard EVERY cycle: plan never corrupted, never
# compacted, 174,152 B = 96% of its context budget while Pass 1 should have been reclaiming ~11 KB a cycle.
PLAN="$(make_plan 60 5)"
noblank "$PLAN" "Daemon Report"
chk "J precondition: DR header NOT blank-preceded"  "isnoblank '$PLAN' 'Daemon Report'"
run "$PLAN"
chk "J Pass 1 did NOT abort"                        "! grep -q 'Daemon Report lost' '$SANDBOX/out.txt'"
chk "J slog compacted to KEEP=12"                   "[ \"\$(grep -c '^- SLOG entry ' '$PLAN')\" = 12 ]"
chk "J kept the NEWEST slog entry (60)"             "grep -q '^- SLOG entry 60\$' '$PLAN'"
chk "J archived the OLDEST slog entry (1)"          "grep -q '^- SLOG entry 1\$' '$SANDBOX/slog-arch.md'"
chk "J Daemon Report header SURVIVED"               "grep -q '^## Daemon Report' '$PLAN'"
chk "J DR entries survived inline"                  "grep -q 'MR entry 1 —' '$PLAN'"
chk "J no DR content leaked into the slog archive"  "! grep -q 'MR entry' '$SANDBOX/slog-arch.md'"
chk "J no conservation failure"                     "! grep -qi 'conservation FAIL' '$SANDBOX/out.txt'"

# ---------- Case K: Pass 2 — a section AFTER Daemon Report with NO preceding blank line ----------
# Case F proves the blank-preceded version survives. WITHOUT the blank, the old rule let Pass 2's region run to
# EOF and sweep that entire section into the Daemon Report ARCHIVE — real data loss, and Pass 2's anchor list
# (compact-plan.sh, the DR VALIDATION loop) does not include 'E2E findings', so nothing caught it. Masked in the
# live plan only because Daemon Report happens to be its LAST section today.
PLAN="$(make_plan 5 40 trailing)"
noblank "$PLAN" "E2E findings"
chk "K precondition: trailing header NOT blank-preceded" "isnoblank '$PLAN' 'E2E findings'"
section "$PLAN" "E2E findings" > "$SANDBOX/preK-e2e.txt"
run "$PLAN"
chk "K DR still rotated to 15"                      "[ \"\$(grep -c '^\\*\\*\\[2026' '$PLAN')\" = 15 ]"
chk "K trailing section header SURVIVED"            "grep -q '^## E2E findings' '$PLAN'"
chk "K trailing section byte-identical"             "diff -q '$SANDBOX/preK-e2e.txt' <(section '$PLAN' 'E2E findings') >/dev/null"
chk "K trailing section NOT swept into DR archive"  "! grep -q 'trailing section line' '$SANDBOX/mr-arch.md'"
chk "K no conservation failure"                     "! grep -qi 'conservation FAIL' '$SANDBOX/out.txt'"

# ---------- Case L: Pass 3 — '## HOLD QUEUE' with NO preceding blank line ----------
# HOLD QUEUE is the OWNER-GATED list the daemon must never execute. With the old rule Pass 3's WORK QUEUE region
# ran straight through it and archived its `[x]` lines out of the plan; Pass 3's own safety check counts only
# `[ ]` open items, so a `[x]` hold item left silently. Needs a SUITE_TODO.md (Pass 3 refuses to archive an item
# whose done-state it cannot independently prove) and a small WQ budget so the pass fires.
qp="$SANDBOX/plan.md"; rm -f "$qp" "$qp.bak"
{ printf '# P\n\nRUN STATUS: IN_PROGRESS\n\n## PRIME DIRECTIVES\n- x\n\n## RESUME PROTOCOL\n1. y\n\n## WORK QUEUE\n'
  for i in $(seq 1 40); do printf -- '- [x] **WQ%d — shipped item %d.** %s\n' "$i" "$i" "$(head -c 200 /dev/zero | tr '\0' 'p')"; done
  printf -- '- [ ] **WQOPEN — still open.**\n'
  printf '## HOLD QUEUE\n- [x] **HOLD1 — owner-gated, ALREADY DONE.**\n- [ ] **HOLD2 — owner-gated, open.**\n\n## Session Log\n- SLOG entry 1\n\n## Daemon Report\n\n(preamble)\n'
} > "$qp"
printf '## Wave\n' > "$SANDBOX/SUITE_TODO.md"
for i in $(seq 1 40); do printf -- '- [x] **WQ%d — shipped item %d.**\n' "$i" "$i" >> "$SANDBOX/SUITE_TODO.md"; done
printf -- '- [x] **HOLD1 — owner-gated, ALREADY DONE.**\n' >> "$SANDBOX/SUITE_TODO.md"
chk "L precondition: HOLD QUEUE NOT blank-preceded" "isnoblank '$qp' 'HOLD QUEUE'"
AUTONOMOUS_PLAN="$qp" AUTONOMOUS_SESSION_ARCHIVE="$SANDBOX/slog-arch2.md" AUTONOMOUS_DR_ARCHIVE="$SANDBOX/mr-arch2.md" \
  AUTONOMOUS_QUEUE_ARCHIVE="$SANDBOX/wq-arch.md" WQ_MAX_BYTES=2000 \
  bash "$SCRIPT" "$SANDBOX" >"$SANDBOX/outL.txt" 2>&1
chk "L Pass 3 ran (did not no-op)"                  "grep -qE 'archived .* WORK QUEUE|WQ ' '$SANDBOX/outL.txt'"
chk "L HOLD QUEUE header SURVIVED"                  "grep -q '^## HOLD QUEUE' '$qp'"
chk "L owner-gated DONE hold item still in plan"    "grep -q 'HOLD1 — owner-gated' '$qp'"
chk "L owner-gated OPEN hold item still in plan"    "grep -q 'HOLD2 — owner-gated' '$qp'"
chk "L no HOLD item leaked into the WQ archive"     "! grep -q 'owner-gated' '$SANDBOX/wq-arch.md'"
chk "L the OPEN work item stayed inline"            "grep -q 'WQOPEN' '$qp'"
chk "L no conservation failure"                     "! grep -qi 'conservation FAIL' '$SANDBOX/outL.txt'"

# ---------- Case M: BUG 5 — the region budgets must ADD UP to the plan's context budget ----------
# The 2026-08-12 failure was not a broken pass. All three passes were CORRECT and all three no-op'd, because
# SL(30000)+DR(30000)+WQ(70000)+~40 KB of unmanageable prose = a ~170 KB ceiling against a 150 KB allowance.
# A compactor that cannot reach its own target looks exactly like one that is switched off, and the same shape
# had already shipped twice (WQ_MAX_BYTES=120000 on 2026-08-10). So the sum is an ASSERTION now, not a comment:
# change either script's numbers and this goes RED in the health gate instead of surfacing as a park weeks later.
CBS="$HERE/../context-budget.sh"
# Pull the DEFAULT out of a `VAR="${VAR:-N}"` (or the nested `${VAR:-${OLD:-N}}`) assignment at column 0.
defval(){ awk -v v="$2" '$0 ~ "^"v"=" { if (match($0, /:-[0-9]+\}/)) print substr($0, RSTART+2, RLENGTH-3); exit }' "$1"; }
M_UNM=$(defval "$SCRIPT" UNMANAGED_ALLOWANCE); M_SL=$(defval "$SCRIPT" SL_MAX_BYTES)
M_DR=$(defval "$SCRIPT" DR_MAX_BYTES);         M_WQ=$(defval "$SCRIPT" WQ_MAX_BYTES)
M_ACT=$(defval "$CBS" ACT_PCT)
M_BUD=$(awk -F'\t' '$1==".maintenance/AUTONOMOUS_PLAN.md"{print $2; exit}' "$CBS" 2>/dev/null)
chk "M all four compactor constants parsed"  "[ -n '$M_UNM' ] && [ -n '$M_SL' ] && [ -n '$M_DR' ] && [ -n '$M_WQ' ]"
chk "M plan budget + ACT_PCT read from context-budget.sh" "[ -n '$M_BUD' ] && [ -n '$M_ACT' ]"
if [ -n "$M_UNM" ] && [ -n "$M_SL" ] && [ -n "$M_DR" ] && [ -n "$M_WQ" ] && [ -n "$M_BUD" ] && [ -n "$M_ACT" ]; then
  M_CEIL=$(( M_UNM + M_SL + M_DR + M_WQ ))
  chk "M CEILING ($M_CEIL) fits the plan budget ($M_BUD)" "[ $M_CEIL -le $M_BUD ]"
  # …and fits it with room to spare: at ACT_PCT the daemon spends a whole SESSION trimming. A ceiling above
  # that line means a legitimately-full plan periodically costs a session for no defect.
  chk "M CEILING is under ACT_PCT ($M_ACT%) so a saturated plan never costs a trim session" \
      "[ $(( M_CEIL * 100 )) -le $(( M_BUD * M_ACT )) ]"
fi

# ---------- Case N: the runtime CEILING RECONCILIATION fires when the UNMANAGED prose outgrows its allowance ----------
# Case M guards the constants; only this can guard the prose, which grows with nobody editing a number.
np="$SANDBOX/plan.md"; rm -f "$np" "$np.bak"
mkdir -p "$SANDBOX/ops/autonomous"
printf '.maintenance/AUTONOMOUS_PLAN.md\t100000\n' > "$SANDBOX/ops/autonomous/context-budget.sh"
{ printf '# P\n\nRUN STATUS: IN_PROGRESS\n\n## PRIME DIRECTIVES\n'
  for i in $(seq 1 300); do printf -- '- directive %d %s\n' "$i" "$(head -c 200 /dev/zero | tr '\0' 'd')"; done
  printf '\n## RESUME PROTOCOL\n1. y\n\n## WORK QUEUE\n- [ ] OPEN1\n\n## Session Log\n- SLOG entry 1\n\n## Daemon Report\n\n(preamble)\n'
} > "$np"
AUTONOMOUS_PLAN="$np" AUTONOMOUS_SESSION_ARCHIVE="$SANDBOX/slog-arch3.md" AUTONOMOUS_DR_ARCHIVE="$SANDBOX/mr-arch3.md" \
  AUTONOMOUS_QUEUE_ARCHIVE="$SANDBOX/wq-arch3.md" \
  bash "$SCRIPT" "$SANDBOX" >"$SANDBOX/outN.txt" 2>&1
chk "N ceiling breach reported"                  "grep -q 'CEILING .* > plan budget' '$SANDBOX/outN.txt'"
chk "N names the UNMANAGED prose as the cause"   "grep -q 'UNMANAGED prose is what overran' '$SANDBOX/outN.txt'"
chk "N says do NOT raise the budget"             "grep -q 'do NOT raise the budget' '$SANDBOX/outN.txt'"
chk "N did not change the exit code (no abort)"  "! grep -q 'ABORTED pass' '$SANDBOX/outN.txt'"
chk "N left the plan's unmanaged prose alone"    "[ \"\$(grep -c '^- directive ' '$np')\" = 300 ]"
# …and it must stay QUIET when the sum does fit, or it is noise on every cycle and nobody reads it.
printf '.maintenance/AUTONOMOUS_PLAN.md\t400000\n' > "$SANDBOX/ops/autonomous/context-budget.sh"
AUTONOMOUS_PLAN="$np" AUTONOMOUS_SESSION_ARCHIVE="$SANDBOX/slog-arch3.md" AUTONOMOUS_DR_ARCHIVE="$SANDBOX/mr-arch3.md" \
  AUTONOMOUS_QUEUE_ARCHIVE="$SANDBOX/wq-arch3.md" \
  bash "$SCRIPT" "$SANDBOX" >"$SANDBOX/outN2.txt" 2>&1
chk "N silent when the ceiling fits"             "! grep -q 'CEILING' '$SANDBOX/outN2.txt'"

# ---------- Case P: Pass 3 — a tracker tag written in backticks (**`W.x`**) still vouches for the item ----------
# 61 lines in SUITE_TODO_DONE.md write the tag as **`W9.b1`**. The SAFE extractor did not strip the backtick
# (check-tracker-sync.sh does), so those shipped items were never archivable and sat in the plan forever. The
# plan side gets the same rule, so a backticked plan line vouched for by a plain tracker line also moves. An
# item the trackers do NOT record must still stay, backticked or not.
op="$SANDBOX/plan.md"; rm -f "$op" "$op.bak" "$SANDBOX/wq-archP.md"
{ printf '# P\n\nRUN STATUS: IN_PROGRESS\n\n## PRIME DIRECTIVES\n- x\n\n## RESUME PROTOCOL\n1. y\n\n## WORK QUEUE\n'
  for i in $(seq 1 12); do printf -- '- [x] **WB.%d — shipped, tracker tag backticked.** %s\n' "$i" "$(head -c 200 /dev/zero | tr '\0' 'p')"; done
  printf -- '- [x] **`WB.plan` — shipped, PLAN tag backticked.** %s\n' "$(head -c 200 /dev/zero | tr '\0' 'p')"
  printf -- '- [x] **`WB.orphan` — shipped, recorded NOWHERE else.**\n'
  printf -- '- [ ] **WBOPEN — still open.**\n'
  printf '\n## Session Log\n- SLOG entry 1\n\n## Daemon Report\n\n(preamble)\n'
} > "$op"
printf '## Wave\n' > "$SANDBOX/SUITE_TODO.md"
for i in $(seq 1 12); do printf -- '- [x] **`WB.%d`** — shipped item %d.\n' "$i" "$i" >> "$SANDBOX/SUITE_TODO.md"; done
printf -- '- [x] **WB.plan** — shipped.\n' >> "$SANDBOX/SUITE_TODO.md"
AUTONOMOUS_PLAN="$op" AUTONOMOUS_SESSION_ARCHIVE="$SANDBOX/slog-archP.md" AUTONOMOUS_DR_ARCHIVE="$SANDBOX/mr-archP.md" \
  AUTONOMOUS_QUEUE_ARCHIVE="$SANDBOX/wq-archP.md" WQ_MAX_BYTES=2000 \
  bash "$SCRIPT" "$SANDBOX" >"$SANDBOX/outP.txt" 2>&1
chk "P backticked tracker tags vouch: all 12 WB.n archived"  "[ \"\$(grep -c 'tracker tag backticked' '$SANDBOX/wq-archP.md' 2>/dev/null)\" = 12 ] && ! grep -q 'tracker tag backticked' '$op'"
chk "P backticked PLAN tag matched a plain tracker tag"      "grep -q 'WB.plan' '$SANDBOX/wq-archP.md' 2>/dev/null && ! grep -q 'WB.plan' '$op'"
chk "P an unrecorded backticked item stayed in the plan"     "grep -q 'WB.orphan' '$op'"
chk "P the OPEN item stayed inline"                          "grep -q 'WBOPEN' '$op'"
chk "P no conservation failure"                              "! grep -qi 'conservation FAIL' '$SANDBOX/outP.txt'"

# ---------- Case Q: Pass 5 (W49.plan-e2e-archive) — E2E findings archival ----------
# Keep newest two PASS reports inline; archive older PASS reports verbatim to AUTONOMOUS_E2E_ARCHIVE.md.
# A FAIL report and its derived fix items stay inline until every derived fix item is shipped in the trackers.
# Use a sandbox path containing a space to mirror the primary checkout (`.../Archive Suite`).
QDIR="$SANDBOX/e2e archive with space"
mkdir -p "$QDIR"
qplan="$QDIR/plan.md"
qarch="$QDIR/AUTONOMOUS_E2E_ARCHIVE.md"
qtodo="$QDIR/SUITE_TODO.md"
qdone="$QDIR/SUITE_TODO_DONE.md"

cat > "$qplan" <<'EOF'
# P

RUN STATUS: IN_PROGRESS

## PRIME DIRECTIVES
- never touch real corpus

## RESUME PROTOCOL
1. read this plan

## WORK QUEUE
- [ ] **W49.e2e-fix1** — fix timeout from E2E fail
- [ ] **W49.e2e-fix2** — fix second failure item
- [x] **W49.e2e-fix0** — already shipped fix

## HOLD QUEUE
- [ ] **W49.gate-ok** — owner gate

## E2E findings (append raw report excerpts + derived fix items here)

### 2026-11-26 · W49.pass-newest-1 · Android LAN

```text
[e2e] RESULT: PASS ✅  (newest 1)
### fake heading inside fence must not split
## Session Log fake inside fence must not close region
```

### 2026-11-25 · W49.fail-open · Android LAN — FAIL

```text
[e2e] RESULT: FAIL (timeout waiting for DONE.txt)
```

Derived fix items:
- [ ] **W49.e2e-fix1** — fix timeout from E2E fail

### 2026-11-24 · W49.pass-newest-2 · Android LAN

Android-to-Mac round trip passed. All phone capture checks passed.

### 2026-11-23 · W49.fail-raw · Android LAN — FAIL

```text
[assert] FAIL — missing token
```

### 2026-11-22 · W49.fail-partial · Android LAN — FAIL

Derived fix: W49.e2e-fix0, W49.e2e-fix2

### 2026-11-21 · W49.fail-shipped · Android LAN — FAIL

```text
[e2e] RESULT: FAIL (old resolved failure)
```

Derived fix items:
- [ ] **W49.e2e-fix0** — already shipped fix

### 2026-11-20 · W49.pass-old-3 · Android LAN

```text
[e2e] RESULT: PASS ✅  (old 3)
```

### 2026-10-11 · W40.a3 · Android-to-Mac round trip passed

```text
[e2e] RESULT: PASS ✅  (old 4)
```
**W1.0 baseline (3 passes, all PASS):**
- Pass 1: PASS — baseline preserved verbatim
## Session Log
- SLOG entry 1

## Daemon Report

(preamble)
EOF

cat > "$qtodo" <<'EOF'
## Open
- [ ] **W49.e2e-fix1** — fix timeout from E2E fail
- [ ] **W49.e2e-fix2** — fix second failure item
EOF
cat > "$qdone" <<'EOF'
## Done
- [x] **W49.e2e-fix0** — already shipped fix
EOF

awk '/^## Session Log$/{p=1;next} p&&/^## /{p=0} p' "$qplan" > "$QDIR/preQ-slog.txt"
section "$qplan" "Daemon Report" > "$QDIR/preQ-dr.txt"
AUTONOMOUS_PLAN="$qplan" AUTONOMOUS_E2E_ARCHIVE="$qarch" \
  AUTONOMOUS_SESSION_ARCHIVE="$QDIR/slog-arch.md" AUTONOMOUS_DR_ARCHIVE="$QDIR/dr-arch.md" \
  AUTONOMOUS_QUEUE_ARCHIVE="$QDIR/wq-arch.md" AUTONOMOUS_SUITE_TODO="$qtodo" AUTONOMOUS_SUITE_TODO_DONE="$qdone" \
  bash "$SCRIPT" "$QDIR" >"$QDIR/outQ1.txt" 2>&1
qrc=$?
chk "Q1 exit 0 on spaced path"                         "[ '$qrc' = 0 ]"
chk "Q1 newest PASS 1 kept inline"                     "grep -q 'W49.pass-newest-1' '$qplan'"
chk "Q1 fenced ### and ## stayed inside newest PASS 1" "grep -q '### fake heading inside fence' '$qplan' && grep -q '## Session Log fake inside fence' '$qplan'"
chk "Q1 newest PASS 2 (prose-only passed) kept inline" "grep -q 'W49.pass-newest-2' '$qplan'"
chk "Q1 older PASS 3 archived verbatim"                "grep -q 'W49.pass-old-3' '$qarch' && ! grep -q 'W49.pass-old-3' '$qplan'"
chk "Q1 oldest PASS 4 + W1.0 baseline archived"        "grep -q 'W40.a3' '$qarch' && grep -q 'W1.0 baseline' '$qarch' && ! grep -q 'W1.0 baseline' '$qplan'"
chk "Q1 FAIL with open fix stays inline"               "grep -q 'W49.fail-open' '$qplan' && ! grep -q 'W49.fail-open' '$qarch'"
chk "Q1 FAIL with no fix item stays inline"            "grep -q 'W49.fail-raw' '$qplan' && ! grep -q 'W49.fail-raw' '$qarch'"
chk "Q1 FAIL with partially shipped fixes stays inline" "grep -q 'W49.fail-partial' '$qplan' && ! grep -q 'W49.fail-partial' '$qarch'"
chk "Q1 FAIL whose derived fix shipped is archived"    "grep -q 'W49.fail-shipped' '$qarch' && ! grep -q 'W49.fail-shipped' '$qplan'"
chk "Q1 non-blank-preceded Session Log survived"       "grep -q '^## Session Log$' '$qplan' && diff -q '$QDIR/preQ-slog.txt' <(awk '/^## Session Log\$/{p=1;next} p&&/^## /{p=0} p' '$qplan') >/dev/null"
chk "Q1 Daemon Report survived byte-identical"         "diff -q '$QDIR/preQ-dr.txt' <(section '$qplan' 'Daemon Report') >/dev/null"

# Q2: idempotency on second run
cp "$qplan" "$QDIR/afterQ1.md"
cp "$qarch" "$QDIR/archQ1.md"
AUTONOMOUS_PLAN="$qplan" AUTONOMOUS_E2E_ARCHIVE="$qarch" \
  AUTONOMOUS_SESSION_ARCHIVE="$QDIR/slog-arch.md" AUTONOMOUS_DR_ARCHIVE="$QDIR/dr-arch.md" \
  AUTONOMOUS_QUEUE_ARCHIVE="$QDIR/wq-arch.md" AUTONOMOUS_SUITE_TODO="$qtodo" AUTONOMOUS_SUITE_TODO_DONE="$qdone" \
  bash "$SCRIPT" "$QDIR" >"$QDIR/outQ2.txt" 2>&1
chk "Q2 idempotent (plan unchanged on 2nd run)"        "diff -q '$QDIR/afterQ1.md' '$qplan' >/dev/null"
chk "Q2 idempotent (archive unchanged on 2nd run)"     "diff -q '$QDIR/archQ1.md' '$qarch' >/dev/null"

# Q3: once W49.e2e-fix1 ships in trackers + WORK QUEUE, W49.fail-open archives verbatim
perl -pi -e 's/- \[ \] \*\*W49\.e2e-fix1\*\*/- [x] **W49.e2e-fix1**/' "$qplan" "$qtodo"
echo "- [x] **W49.e2e-fix1** — fix timeout from E2E fail" >> "$qdone"
# Note: restore the [ ] inside E2E findings to prove shipping in trackers+WQ suffices even if E2E bullet stays [ ]
perl -0pi -e 's/(### 2026-11-25 · W49\.fail-open.*?Derived fix items:\n)- \[x\]/$1- [ ]/s' "$qplan"
AUTONOMOUS_PLAN="$qplan" AUTONOMOUS_E2E_ARCHIVE="$qarch" \
  AUTONOMOUS_SESSION_ARCHIVE="$QDIR/slog-arch.md" AUTONOMOUS_DR_ARCHIVE="$QDIR/dr-arch.md" \
  AUTONOMOUS_QUEUE_ARCHIVE="$QDIR/wq-arch.md" AUTONOMOUS_SUITE_TODO="$qtodo" AUTONOMOUS_SUITE_TODO_DONE="$qdone" \
  bash "$SCRIPT" "$QDIR" >"$QDIR/outQ3.txt" 2>&1
chk "Q3 newly shipped FAIL report archived verbatim"   "grep -q 'W49.fail-open' '$qarch' && ! grep -q 'W49.fail-open' '$qplan'"
chk "Q3 newest two PASS reports still stay inline"     "grep -q 'W49.pass-newest-1' '$qplan' && grep -q 'W49.pass-newest-2' '$qplan'"

# Q4: archive write failure aborts BEFORE modifying plan, exits nonzero
qplan4="$QDIR/plan4.md"
cat > "$qplan4" <<'EOF'
# P

RUN STATUS: IN_PROGRESS

## PRIME DIRECTIVES
- x

## RESUME PROTOCOL
1. y

## WORK QUEUE
- [ ] **W49.open** — open

## E2E findings

### 2026-11-26 · W49.p1
[e2e] RESULT: PASS ✅

### 2026-11-25 · W49.p2
[e2e] RESULT: PASS ✅

### 2026-11-24 · W49.p3
[e2e] RESULT: PASS ✅

## Session Log
- SLOG entry 1
EOF
cp "$qplan4" "$QDIR/preQ4.md"
mkdir -p "$QDIR/e2e-arch-is-dir"
AUTONOMOUS_PLAN="$qplan4" AUTONOMOUS_E2E_ARCHIVE="$QDIR/e2e-arch-is-dir" \
  AUTONOMOUS_SESSION_ARCHIVE="$QDIR/slog-arch.md" AUTONOMOUS_DR_ARCHIVE="$QDIR/dr-arch.md" \
  AUTONOMOUS_QUEUE_ARCHIVE="$QDIR/wq-arch.md" \
  bash "$SCRIPT" "$QDIR" >"$QDIR/outQ4.txt" 2>&1
q4rc=$?
chk "Q4 archive failure exits nonzero"                 "[ '$q4rc' != 0 ]"
chk "Q4 archive failure leaves plan byte-identical"    "diff -q '$QDIR/preQ4.md' '$qplan4' >/dev/null"
chk "Q4 archive failure logs pass5 abort"              "grep -q 'Pass 5 (E2E findings) exited nonzero' '$QDIR/outQ4.txt'"

# Q5: Tier-2 adversarial regressions — hyphenated tags with fail/pass, ANSI FAIL after [assert] PASS,
# trailing period in Derived fix, newest PASS citing shipped fix, ~~~ inside ``` fence, unlisted ## section.
qplan5="$QDIR/plan5.md"
qarch5="$QDIR/e2e-arch5.md"
cat > "$qplan5" <<'EOF'
# P

RUN STATUS: IN_PROGRESS

## PRIME DIRECTIVES
- x

## RESUME PROTOCOL
1. y

## WORK QUEUE
- [x] **W49.e2e-fix0** — shipped fix
- [ ] **W49.open** — open

## E2E findings

### 2026-11-27 · W49.proc-request-failure-codes · Android LAN

Verification re-run for fix item W49.e2e-fix0 — passed.

```text
~~~
[e2e] RESULT: PASS ✅
```

### 2026-11-26 · W40.token-pass · Android LAN

```text
[assert] PASS — tokens OK
^[[35m[e2e]^[[0m FAIL: MISSING screencap for doc2
```

### 2026-11-25 · W49.pass-two · Android LAN

[e2e] RESULT: PASS ✅

### 2026-11-24 · W49.fail-trailing-dot · Android LAN — FAIL

Derived fix: W49.e2e-fix0.

### 2026-11-23 · W49.proc-request-failure-codes · older PASS

[e2e] RESULT: PASS ✅
## UNLISTED CUSTOM SECTION
- custom line must never be archived
## Session Log
- SLOG entry 1

## Daemon Report

(preamble)
EOF
# Replace literal ^[ with real ESC byte (0x1b) for ANSI escape test
perl -pi -e 's/\^\[\[/\x1b[/g' "$qplan5"
AUTONOMOUS_PLAN="$qplan5" AUTONOMOUS_E2E_ARCHIVE="$qarch5" \
  AUTONOMOUS_SESSION_ARCHIVE="$QDIR/slog-arch5.md" AUTONOMOUS_DR_ARCHIVE="$QDIR/dr-arch5.md" \
  AUTONOMOUS_QUEUE_ARCHIVE="$QDIR/wq-arch5.md" AUTONOMOUS_SUITE_TODO="$qtodo" AUTONOMOUS_SUITE_TODO_DONE="$qdone" \
  bash "$SCRIPT" "$QDIR" >"$QDIR/outQ5.txt" 2>&1
q5rc=$?
chk "Q5 exit 0"                                        "[ '$q5rc' = 0 ]"
chk "Q5 newest PASS with failure tag + shipped-fix ref + ~~~ stays inline" "grep -q '2026-11-27 · W49.proc-request-failure-codes' '$qplan5'"
chk "Q5 W40.token-pass with ANSI FAIL after [assert] PASS stays inline"    "grep -q '2026-11-26 · W40.token-pass' '$qplan5' && ! grep -q 'W40.token-pass' '$qarch5'"
chk "Q5 second newest PASS stays inline"               "grep -q '2026-11-25 · W49.pass-two' '$qplan5'"
chk "Q5 shipped FAIL with trailing period archived"    "grep -q 'W49.fail-trailing-dot' '$qarch5' && ! grep -q 'W49.fail-trailing-dot' '$qplan5'"
chk "Q5 older PASS with failure tag archived"          "grep -q '2026-11-23 · W49.proc-request-failure-codes' '$qarch5' && ! grep -q '2026-11-23 · W49.proc-request-failure-codes' '$qplan5'"
chk "Q5 unlisted non-blank ## section survived inline" "grep -q '^## UNLISTED CUSTOM SECTION' '$qplan5' && grep -q 'custom line must never be archived' '$qplan5' && ! grep -q 'UNLISTED CUSTOM SECTION' '$qarch5'"

# ---------- Case R: W52.ops-compact-plan-lock-deadlock — no self-deadlock under worker-state.py idle ----------
# Previously every case above passed $SANDBOX (which has no worker-state.py), so compact-plan.sh never
# entered worker-state.py idle or its busy-slot flock fallback, masking self-deadlocks in Pass 4 & Pass 5.
RDIR="$SANDBOX/r lock dir"
mkdir -p "$RDIR"
r_py_rc=0
python3 - "$HERE/.." "$RDIR" >"$RDIR/outR.txt" 2>&1 <<'PY'
import fcntl, os, signal, subprocess, sys, time
from pathlib import Path

ops_dir = Path(sys.argv[1]).resolve()
rdir = Path(sys.argv[2]).resolve()
compact = ops_dir / "compact-plan.sh"
worker_state = ops_dir / "worker-state.py"
plan_edit = ops_dir / "plan-edit.py"

def make_plan_text():
    return (
        "# P\n\nRUN STATUS: IN_PROGRESS\n\n"
        "## PRIME DIRECTIVES\n- x\n\n"
        "## RESUME PROTOCOL\n1. y\n\n"
        "## WORK QUEUE\n- [ ] **W1.open** — open (blocked-on: W1.ok)\n\n"
        "## HOLD QUEUE\n"
        "- [x] **W1.ok — OWNER GATE: q?** — OWNER ANSWERED: " + ("yes detail " * 20) + "\n\n"
        "## E2E findings\n"
        "### 2026-12-17 · W1.p1\n[e2e] RESULT: PASS\n\n"
        "### 2026-12-16 · W1.p2\n[e2e] RESULT: PASS\n\n"
        "### 2026-12-15 · W1.p3\n[e2e] RESULT: PASS\n\n"
        "## Session Log\n- SLOG 1\n\n"
        "## Daemon Report\n\n(preamble)\n"
    )

def run_bounded(cmd, env, timeout=15):
    p = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)
    try:
        out, err = p.communicate(timeout=timeout)
        return p.returncode, out, err
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        out, err = p.communicate()
        raise AssertionError(f"DEADLOCKED (timed out after {timeout}s): {cmd}\nstdout={out}\nstderr={err}")

def base_env(plan, state, todo):
    e = dict(os.environ,
             AUTONOMOUS_PLAN=str(plan),
             AUTONOMOUS_STATE=str(state),
             AUTONOMOUS_CLAIMS_CMD=str(worker_state),
             AUTONOMOUS_SESSION_ARCHIVE=str(plan.parent / "slog.md"),
             AUTONOMOUS_DR_ARCHIVE=str(plan.parent / "dr.md"),
             AUTONOMOUS_QUEUE_ARCHIVE=str(plan.parent / "wq.md"),
             AUTONOMOUS_E2E_ARCHIVE=str(plan.parent / "e2e.md"),
             AUTONOMOUS_SUITE_TODO=str(todo))
    for k in ("AUTONOMOUS_COORDINATED_UPKEEP", "AUTONOMOUS_PLAN_LOCK_FD", "PLAN_LOCK_HELD", "COMPACT_REQUIRE_IDLE"):
        e.pop(k, None)
    return e

# R1: compact-plan.sh under worker-state.py idle (no claims) with answered HOLD gate (Pass 4) + E2E findings (Pass 5)
d1 = rdir / "r1"
d1.mkdir()
p1 = d1 / "AUTONOMOUS_PLAN.md"
s1 = d1 / "state"; s1.mkdir()
t1 = d1 / "SUITE_TODO.md"; t1.write_text("- [ ] **W1.open** (blocked-on: W1.ok)\n")
p1.write_text(make_plan_text())
rc, out, err = run_bounded(["bash", str(compact), str(d1)], base_env(p1, s1, t1))
assert rc == 0, f"R1 rc={rc}\nout={out}\nerr={err}"
assert "ANSWER ARCHIVED:" in p1.read_text(), "R1 Pass 4 did not archive answered HOLD gate"
assert "W1.p3" in (d1 / "e2e.md").read_text() and "W1.p3" not in p1.read_text(), "R1 Pass 5 did not archive old E2E PASS"
# Lock must be released after compact-plan exits.
with p1.with_name(p1.name + ".lock").open("a+") as lk:
    fcntl.flock(lk, fcntl.LOCK_EX | fcntl.LOCK_NB)
    fcntl.flock(lk, fcntl.LOCK_UN)
print("R1_OK")

# R2: compact-plan.sh busy-slot fallback (active claim -> coord_rc=4 -> inline plan.lock) runs Pass 4 + Pass 5 without deadlock
d2 = rdir / "r2"
d2.mkdir()
p2 = d2 / "AUTONOMOUS_PLAN.md"
s2 = d2 / "state"; (s2 / "claims" / "W9.busy").mkdir(parents=True)
(s2 / "engine.lock").write_text("busy\n")
t2 = d2 / "SUITE_TODO.md"; t2.write_text("- [ ] **W1.open** (blocked-on: W1.ok)\n")
p2.write_text(make_plan_text())
rc, out, err = run_bounded(["bash", str(compact), str(d2)], base_env(p2, s2, t2))
assert rc == 0, f"R2 rc={rc}\nout={out}\nerr={err}"
assert "ANSWER ARCHIVED:" in p2.read_text(), "R2 Pass 4 did not archive answered HOLD gate"
assert "W1.p3" in (d2 / "e2e.md").read_text() and "W1.p3" not in p2.read_text(), "R2 Pass 5 did not archive old E2E PASS"
print("R2_OK")

# R3: arbitrary worker-state.py idle upkeep child calling plan-edit.py directly must not deadlock
# and must preserve the parent's held plan lock across the nested call.
d3 = rdir / "r3"
d3.mkdir()
p3 = d3 / "AUTONOMOUS_PLAN.md"
s3 = d3 / "state"; s3.mkdir()
t3 = d3 / "SUITE_TODO.md"; t3.write_text("")
p3.write_text(make_plan_text())
probe_sh = (
    'python3 "$1" "$2" log "idle-nested-edit" && '
    'python3 -c \'import fcntl, sys; f = open(sys.argv[1], "a+"); '
    'exec("try:\\n fcntl.flock(f, fcntl.LOCK_EX|fcntl.LOCK_NB)\\n raise SystemExit(9)\\nexcept BlockingIOError:\\n pass")\' "$2.lock"'
)
rc, out, err = run_bounded(
    ["python3", str(worker_state), "--state", str(s3), "--repo", str(d3), "--plan", str(p3),
     "idle", "--", "bash", "-c", probe_sh, "_", str(plan_edit), str(p3)],
    base_env(p3, s3, t3),
)
assert rc == 0, f"R3 rc={rc}\nout={out}\nerr={err}"
assert "idle-nested-edit" in p3.read_text(), "R3 nested plan-edit did not persist log line"
print("R3_OK")

# R4: inode check — AUTONOMOUS_PLAN_LOCK_FD for plan A must NOT bypass locking on a different plan B
d4 = rdir / "r4"
d4.mkdir()
pa = d4 / "planA.md"; pa.write_text(make_plan_text())
pb = d4 / "planB.md"; pb.write_text(make_plan_text())
s4 = d4 / "state"; s4.mkdir()
t4 = d4 / "SUITE_TODO.md"; t4.write_text("")
reached = d4 / "reached"
with pb.with_name(pb.name + ".lock").open("a+") as lock_b:
    fcntl.flock(lock_b, fcntl.LOCK_EX)
    p = subprocess.Popen(
        ["python3", str(worker_state), "--state", str(s4), "--repo", str(d4), "--plan", str(pa),
         "idle", "--", "bash", "-c", 'touch "$1"; exec python3 "$2" "$3" log "plan-b-locked"',
         "_", str(reached), str(plan_edit), str(pb)],
        env=base_env(pa, s4, t4), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
    )
    try:
        deadline = time.monotonic() + 5.0
        while not reached.exists() and time.monotonic() < deadline:
            time.sleep(0.02)
        assert reached.exists(), "R4 child never reached plan-edit invocation"
        try:
            p.communicate(timeout=0.5)
            raise AssertionError("R4 plan-edit on plan B bypassed plan B's lock using plan A's fd!")
        except subprocess.TimeoutExpired:
            assert "plan-b-locked" not in pb.read_text(), "R4 plan B was modified while lock_b was held!"
    finally:
        fcntl.flock(lock_b, fcntl.LOCK_UN)
    out, err = p.communicate(timeout=10)
    assert p.returncode == 0, f"R4 rc={p.returncode}\nout={out}\nerr={err}"
assert "plan-b-locked" in pb.read_text(), "R4 plan B edit did not finish after unlock"
print("R4_OK")

# R5: OSError inside the locked body under an inherited lock must propagate immediately (never deadlock)
d5 = rdir / "r5"
d5.mkdir()
p5 = d5 / "AUTONOMOUS_PLAN.md"  # intentionally absent so plan.read_text() raises FileNotFoundError
s5 = d5 / "state"; s5.mkdir()
t5 = d5 / "SUITE_TODO.md"; t5.write_text("")
rc, out, err = run_bounded(
    ["python3", str(worker_state), "--state", str(s5), "--repo", str(d5), "--plan", str(p5),
     "idle", "--", "python3", str(plan_edit), str(p5), "log", "should-fail"],
    base_env(p5, s5, t5),
    timeout=10,
)
assert rc == 2, f"R5 expected rc=2 on missing plan, got rc={rc}\nout={out}\nerr={err}"
print("R5_OK")
PY
r_py_rc=$?
chk "R1 compact-plan under worker-state.py idle (Pass 4 + Pass 5, no deadlock)" "[ '$r_py_rc' = 0 ] && grep -q '^R1_OK$' '$RDIR/outR.txt'"
chk "R2 compact-plan busy-slot fallback (Pass 4 + Pass 5, no deadlock)"         "[ '$r_py_rc' = 0 ] && grep -q '^R2_OK$' '$RDIR/outR.txt'"
chk "R3 arbitrary idle upkeep child calling plan-edit.py preserves held lock"   "[ '$r_py_rc' = 0 ] && grep -q '^R3_OK$' '$RDIR/outR.txt'"
chk "R4 AUTONOMOUS_PLAN_LOCK_FD for plan A never bypasses lock on plan B"       "[ '$r_py_rc' = 0 ] && grep -q '^R4_OK$' '$RDIR/outR.txt'"
chk "R5 OSError inside inherited-lock body propagates cleanly without deadlock" "[ '$r_py_rc' = 0 ] && grep -q '^R5_OK$' '$RDIR/outR.txt'"
[ "$r_py_rc" = 0 ] || cat "$RDIR/outR.txt"

echo ""
echo "=================== $PASS passed, $FAIL failed ==================="
[ "$FAIL" = 0 ]
