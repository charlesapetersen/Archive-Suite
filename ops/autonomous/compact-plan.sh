#!/usr/bin/env bash
# compact-plan.sh — keep AUTONOMOUS_PLAN.md small by archiving old Session Log entries.
#
# WHY: the plan's "## Session Log" grows one fat line per completed item, forever. Every fresh daemon
# session reads the whole plan to orient, so an un-pruned log silently inflates the per-session startup
# cost (measured ~62k tokens at 243 entries — most of it dead history). This trims the log back to the
# last $KEEP entries and appends the rest to an archive file, so the plan a session reads stays ~20k.
#
# WHEN: the daemon calls this BETWEEN cycles (after a session exits + the lock is released, before the
# next launch) — so NO claude session is active and this can never race a session's Session Log append.
#
# ⚠️ THIS LIST WAS STALE AND SAID THE OPPOSITE OF THE CODE (corrected 2026-08-10). It claimed the Daemon
# Report and WORK QUEUE "are never touched"; both have had their own pass for some time — Pass 2 rotates the
# Daemon Report (DR_KEEP/DR_TRIGGER) and Pass 3 archives completed WORK QUEUE items (WQ_MAX_BYTES). Reading
# the old wording, a session would have concluded the queue bloat was out of scope and gone looking for new
# machinery instead of the unreachable threshold that was actually the bug.
#
# FIVE PASSES, each region-bounded: 1 = Session Log, 2 = Daemon Report, 3 = WORK QUEUE completed items,
# 4 = answered HOLD gates (via plan-edit.py), 5 = E2E findings (keep newest E2E_KEEP=2 PASS reports +
# any FAIL report whose derived fix items have not shipped).
# SAFE BY CONSTRUCTION:
#   * each pass operates ONLY inside its own region (bounded below by the next '## ' header); the
#     DIRECTIVES / RESUME PROTOCOL / open HOLD QUEUE regions are never touched by any pass;
#   * builds the result in a temp file and VALIDATES every live anchor survives (and that the entire
#     pre-log region is byte-identical) BEFORE replacing the plan;
#   * keeps a .bak of the pre-compaction plan; BAILS (leaving the plan untouched) on any anomaly;
#   * idempotent — a no-op once the log is at/under $TRIGGER entries.
# The plan file is gitignored, so .bak + the archive file are the recovery points (not git).
set -u

REPO="${1:-$HOME/Claude/Archive Suite}"
PLAN="${AUTONOMOUS_PLAN:-$REPO/.maintenance/AUTONOMOUS_PLAN.md}"
COORDINATOR="${AUTONOMOUS_CLAIMS_CMD:-$REPO/ops/autonomous/worker-state.py}"
if [ -f "$COORDINATOR" ] && [ "${AUTONOMOUS_COORDINATED_UPKEEP:-}" != 1 ]; then
  python3 "$COORDINATOR" --state "${AUTONOMOUS_STATE:-$HOME/.local/state/archive-autonomous}" \
    --repo "$REPO" --plan "$PLAN" idle -- bash "$0" "$@"
  coord_rc=$?
  if [ "$coord_rc" = 4 ]; then
    # 2026-12-17 (W52.ops-doc-bloat-trim-and-guard): "idle" needs zero claims, but with several
    # engine slots the pool is never idle, so this compactor never ran and the plan grew to 227 KB.
    # Every session writes the plan through plan-edit.sh under this same flock, so holding only the
    # plan lock is enough to keep a compaction from overlapping a tick/report edit.
    [ "${COMPACT_REQUIRE_IDLE:-0}" = 1 ] && { echo "compact-plan: worker in flight — deferred"; exit 0; }
    AUTONOMOUS_COORDINATED_UPKEEP=1 python3 - "$PLAN" bash "$0" "$@" <<'PYEOF'
import fcntl, os, subprocess, sys
from pathlib import Path
plan = Path(sys.argv[1]).resolve()
lock_path = plan.with_name(plan.name + ".lock")
lock_path.parent.mkdir(parents=True, exist_ok=True)
with lock_path.open("a+") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    env = dict(os.environ, AUTONOMOUS_PLAN_LOCK_FD=str(lock.fileno()))
    sys.exit(subprocess.run(sys.argv[2:], env=env, pass_fds=(lock.fileno(),)).returncode)
PYEOF
    exit $?
  fi
  exit "$coord_rc"
fi
ARCHIVE="${AUTONOMOUS_SESSION_ARCHIVE:-$REPO/.maintenance/AUTONOMOUS_SESSION_LOG_ARCHIVE.md}"
KEEP="${KEEP:-6}"           # recent Session Log entries to retain inline
TRIGGER="${TRIGGER:-10}"    # only compact when the log exceeds this many entries (else no-op)
# ===== 2026-08-04 (owner: "token use is the real bottleneck") — THREE BUGS FIXED HERE =====
# The plan had grown to 462 KB / ~115k tokens of per-session orientation cost with this compactor
# reporting "no-op" every cycle. Root causes, all measured on the live plan:
#
#  (1) FORMAT DRIFT SILENTLY DISABLED PASS 1. Sessions write Session Log entries as bare date-led lines
#      ("2026-08-04 W3.cap-r3-fu9 `sha` — result"), not the "- " bullets Pass 1 counted with /^- /. Of 44
#      real entries only 14 were visible; the other 1,059 lines fell BEFORE the first "- " and were treated
#      as untouchable region preamble. 115 KB of dead history the compactor could not see.
#  (2) PASS 1 RAN BACKWARDS. The section is NEWEST-FIRST (sessions prepend; dates ran 08-04 at the top down
#      to 08-02 at the bottom) but Pass 1 was written to "drop the FIRST $CUT entries (oldest), keep the
#      last $KEEP" — correct only for an append-ordered log. The header text still SAID "append", which is
#      how the mismatch survived. Had (1) ever been fixed alone, N=44 > TRIGGER=40 would have fired and
#      archived the 32 NEWEST entries while keeping the oldest. A latent landmine, masked by the no-op.
#  (3) PASS 1 TORE MULTI-LINE ENTRIES. Its split moved only lines matching /^- /, so an entry's
#      continuation lines stayed in the plan while its first line went to the archive (measured: dropping 2
#      entries would have moved 217 bytes and ORPHANED 1,631 bytes). Pass 2 never had this bug.
#
# Pass 1 is now a MIRROR of Pass 2 — newest-first, structural entry detection, whole-entry ordinal split,
# line-conservation check — plus a BYTE BUDGET on both passes so that a future authoring drift can never
# again silently un-bound the file: entry COUNT is a proxy for cost, bytes are the cost.
# ===== 2026-08-12 — BUG 5: THE THREE REGION BUDGETS DID NOT ADD UP TO THE FILE'S BUDGET =====
# This script bounds THREE regions. The plan also holds sections NO pass touches — PRIME DIRECTIVES, the
# standing-premise / DEVONthink / paced-review banners, OWNER AUTHORIZATIONS, RESUME PROTOCOL, GUI
# VERIFICATION, HOLD QUEUE, E2E findings — measured 39,887 B on 2026-08-12. So the LARGEST plan this script
# can ever settle at is
#
#     UNMANAGED  +  SL_MAX_BYTES  +  DR_MAX_BYTES  +  WQ_MAX_BYTES          <- the CEILING
#
# and that has to be SMALLER than the plan's allowance in context-budget.sh, or the compactor cannot satisfy
# the gate no matter how correctly it runs. Nothing checked it. Under the old 30000/30000/70000 the ceiling
# was ~169,900 B against a 180,000 B allowance — it fitted by accident, not by design. On 2026-08-12 `a14c81c`
# re-derived that allowance from 180,000 to 150,000 and these three constants were not revisited, so the
# ceiling was suddenly 20 KB ABOVE the budget. The plan then sat at 144,402 B / 96% while all three passes
# reported a CORRECT no-op (29,969 <= 30,000 — by THIRTY-ONE BYTES; 26,021 <= 30,000; 48,525 <= 70,000), and
# the daemon's doc pre-gate dispatched a session to fix a file its own compactor was configured to be unable
# to fix. Same shape as the WQ_MAX_BYTES=120000 bug one section down: a threshold that cannot be reached is
# indistinguishable from a compactor that is switched off, and BOTH times the visible symptom was a no-op.
#
# THE NUMBERS BELOW ARE NOW DERIVED FROM THAT SUM, not chosen one at a time (all measured 2026-08-12):
#   unmanaged allowance   45,000   39,887 actual + ~13%, for prose the owner adds to the banners
#   SL_MAX_BYTES          20,000   ~5 recent Session Log entries at the measured 3.7 KB each
#   DR_MAX_BYTES          24,000   the 8 entries DR_KEEP ALREADY allows, measured at 23,723 B — so this stops
#                                  being a second, looser cap that silently overrides the count one
#   WQ_MAX_BYTES           8,000   (was 44,000; lowered 2026-09-28) the measured 5,920 B floor + ~2 KB headroom
#   ----------------------------
#   CEILING               97,000 = 65% of the 150,000 allowance, i.e. under context-budget.sh's ACT_PCT (93%),
#                                  so even a fully saturated plan never costs a trim session. (133,000 / 89%
#                                  under the old 44,000.)
# Today's SETTLED size is far under the ceiling: 39,887 + 19,294 + 23,723 + 35,060 = 117,964 B (79%).
# ⚠️ IF YOU CHANGE THE PLAN'S BUDGET IN context-budget.sh, RE-DO THIS SUM. Both halves are now guarded:
# prove-compact.sh asserts the CONSTANTS fit the allowance (health-gate step `compact-proof`), and the CEILING
# RECONCILIATION block at the foot of this script re-measures the UNMANAGED region every cycle — because that
# half is prose, and prose grows without anyone editing a constant.
UNMANAGED_ALLOWANCE="${UNMANAGED_ALLOWANCE:-45000}"  # budgeted size of the sections no pass can touch
SL_MAX_BYTES="${SL_MAX_BYTES:-20000}"   # Session Log region byte budget (~5k tokens); 0 disables
# An entry header in the Session Log is a COLUMN-0 line that is either a "- " bullet or date-led
# (20YY-MM-DD…). Continuations are indented or blank, so — unlike Daemon Report — a preceding blank line is
# NOT required (entries here are not reliably blank-separated; requiring it would under-count). Heuristic
# LIMIT (LOW, conservation-safe): a continuation line starting at column 0 with a date would read as a new
# entry, shifting a boundary; no byte is lost (conservation holds, the archive is the recovery point).
# Daemon Report rotation (WS8) — the '## Daemon Report' section is newest-first, one '**[date]' entry
# per session; it grows unbounded (~1.8k lines observed) and every session reads it. Keep the newest
# $DR_KEEP entries inline, archive the older tail (recoverable — never deleted).
# The section was called "Morning Review" until 2026-08-05. Every match below accepts BOTH spellings:
# daemon.sh installs this script from the primary checkout, so a script/plan version skew is normal, and a
# compactor that cannot find its own header aborts the pass (or, worse, would drop the region).
DR_HEADER_RE='^## (Daemon Report|Morning Review)'
# ===== 2026-08-06 — BUG 4: the plan's top-level SECTION VOCABULARY, used to bound every managed region =====
# Every pass bounds its region with "the next '## ' after my header". That test used to be BLANK-PRECEDED
# ALONE, which is wrong in both directions:
#   * TOO NARROW (the live bug): '## Daemon Report' had no blank line before it, so Pass 1's Session Log region
#     ran to EOF, swept the Daemon Report into the drop set, and aborted on the anchor guard EVERY cycle for
#     weeks. Two sibling latent cases were reproduced on fixtures while fixing it: with '## HOLD QUEUE' not
#     blank-preceded, Pass 3 archives OWNER-GATED HOLD QUEUE items out of the plan (its guard counts only
#     '[ ]', so a '[x]' leaves silently); and with a section following '## Daemon Report' without a blank,
#     Pass 2 sweeps that whole section into the DR archive (it is not in Pass 2's anchor list).
#   * TOO WIDE is the hazard the blank rule was added for: a '## ' pasted INSIDE an entry body must not
#     truncate a region (prove-compact.sh Case I, '## fake heading pasted in a body').
# A real section header is now recognised by NAME as well as by the blank line — the plan is a
# machine-managed file with a small, known set of top-level sections, so enumerating them is a contract, not
# a guess. Measured: across 713 KB of real archived entry bodies there is not ONE column-0 '## ' line, so
# the name test never fires on body text; and Case I's pasted heading matches no name, so it stays body.
# DEGRADES SAFELY: a future section that is neither in this list nor blank-preceded behaves exactly as today
# (region over-runs → the anchor guard aborts the pass, plan untouched) — and the EXIT-CODE CONTRACT below now
# makes that abort LOUD instead of a log line nobody reads. Add new '## ' sections here when the plan grows one.
# Passed to awk via -v, which is safe ONLY because this pattern contains no backslashes (BSD awk strips
# backslashes from -v values — see the note in Pass 2's header).
SEC_HEADER_RE='^## (PRIME DIRECTIVES|RESUME PROTOCOL|WORK QUEUE|HOLD QUEUE|RECURRING|E2E findings|Session Log|Daemon Report|Morning Review|GUI VERIFICATION|OWNER AUTHORIZATIONS)'
DR_ARCHIVE="${AUTONOMOUS_DR_ARCHIVE:-${AUTONOMOUS_MR_ARCHIVE:-$REPO/.maintenance/AUTONOMOUS_DAEMON_REPORT_ARCHIVE.md}}"
DR_KEEP="${DR_KEEP:-${MR_KEEP:-8}}"         # recent Daemon Report entries to retain inline
DR_TRIGGER="${DR_TRIGGER:-${MR_TRIGGER:-12}}" # only rotate when the section exceeds this many entries (else no-op)
# 24000, not 30000, per BUG 5's sum above. It is deliberately set to what DR_KEEP=8 ACTUALLY costs (measured
# 23,723 B on the live plan: 825 B preamble + 8 entries averaging 2.8 KB), so the byte cap and the count cap
# agree instead of the byte one quietly permitting a section 30% larger than the count one ever would.
# ⛔ DO NOT lower this below what DR_KEEP allows without reading the hazard note above Pass 2: the entries this
# section holds are the ones the OWNER has not been walked through yet, and archiving one is how a decision
# never reaches him. On 2026-08-12 the newest `### ✅ … walkthrough done` marker sat at entry 3 of 9, so
# entries 1–2 were unsettled — a keep of 8 is four times the cushion, a keep of 2 would not be.
DR_MAX_BYTES="${DR_MAX_BYTES:-${MR_MAX_BYTES:-24000}}"   # Daemon Report region byte budget (~6k tokens); 0 disables

[ -f "$PLAN" ] || { echo "compact-plan: no plan at $PLAN — skip"; exit 0; }

# ===== 2026-08-06 — EXIT-CODE CONTRACT, so an aborting pass can never again be invisible =====
# A pass that ABORTS leaves the plan un-compacted for good; a pass that legitimately NO-OPs is healthy. Until
# now both were plain stdout and this script always exited 0, so the daemon's `|| true` erased the difference:
# "Daemon Report lost — abort" scrolled past in daemon.log every cycle for weeks, looking like routine output,
# while the plan grew to 96% of its context budget. Each pass runs in a subshell that `exit 0`s for a
# no-op/skip and `exit 1`s ONLY on an abort, so a nonzero subshell IS an abort — record it and report at the end.
#   exit 0 = every pass compacted or legitimately no-op'd    ·    exit 1 = at least one pass ABORTED
# The daemon logs a ⚠⚠ line on nonzero (it no longer swallows it), and health-gate's `compact-proof` step is
# the standing mechanism proof. Callers that only want best-effort compaction may still ignore the code.
ABORTED=""

# ===== Pass 1: Session Log compaction (subshell so its internal `exit`s don't skip Pass 2) =====
(
H=$(grep -nE '^## Session Log' "$PLAN" | head -1 | cut -d: -f1)
[ -n "$H" ] || { echo "compact-plan: no '## Session Log' header — skip"; exit 0; }

# Count entries AND region bytes in one pass. Region = header .. the next SECTION header after it. Entry
# header rule per the note above: column-0 '- ' bullet OR date-led. Regexes are awk-PROGRAM literals, never
# via -v (BSD awk strips backslashes from -v values).
#
# ===== 2026-08-06 — BUG 4 FIXED HERE: the region never closed, so Pass 1 aborted EVERY cycle =====
# The rule used to be BLANK-PRECEDED '## ' alone. In the live plan '## Daemon Report' had NO blank line before
# it (the Session Log's entries are blank-SEPARATED and newest-PREPENDED, so the separator after the OLDEST
# entry — the one that sits against the next header — is exactly the one that goes missing). The region
# therefore ran to EOF and swallowed the whole Daemon Report into the drop set; the anchor guard below caught
# that and aborted, so the plan was never corrupted — and never compacted either. Measured on the live plan:
# the region read as 55,779B/26 entries (the 26 = 11 real entries + 15 Daemon Report '- **[' bullets, which
# match this pass's blank-agnostic '^- ' entry rule) instead of 39,057B/11. Against SL_MAX_BYTES=30000 Pass 1
# should have been reclaiming ~11 KB every cycle; instead it printed "Daemon Report lost — abort" for weeks
# while the plan grew to 96% of its context budget. The `|| true` at the daemon's call site swallowed it.
# The fix keeps the blank-preceded rule (it is load-bearing — prove-compact.sh Case I proves a '## ' pasted
# mid-body must NOT truncate the region) and ADDS the one header that legitimately bounds this region, blank
# or not. A pasted heading cannot match '## Daemon Report'/'## Morning Review', so Case I is unaffected.
# The general backstop for any FUTURE drift of this kind is `--audit` (below) + its health-gate step: it
# reports the outcome (a pass that aborted) instead of requiring anyone to predict the mechanism.
read -r N REGB <<EOF
$(awk -v h="$H" -v sec="$SEC_HEADER_RE" '
  {
    if (NR == h) { inreg=1; prevblank=0; next }
    if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0
    if (inreg) { bytes += length($0) + 1
                 if (/^- / || /^20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) c++ }
    prevblank = ($0 ~ /^[[:space:]]*$/)
  }
  END { print c+0, bytes+0 }' "$PLAN")
EOF

# Fire on COUNT or on BYTES — either exceeding its budget means the section is costing too much context.
OVER_BYTES=0
[ "$SL_MAX_BYTES" -gt 0 ] && [ "$REGB" -gt "$SL_MAX_BYTES" ] && OVER_BYTES=1
if [ "$N" -le "$TRIGGER" ] && [ "$OVER_BYTES" = 0 ]; then
  echo "compact-plan: $N Session Log entries <= trigger $TRIGGER and ${REGB}B <= budget ${SL_MAX_BYTES}B — no-op"; exit 0
fi

# ⚠ ANTI-SILENT-FAILURE ALARM. If the region is over budget but we detected ~no entries, the entry-header
# pattern no longer matches how sessions write this section — which is EXACTLY how this compactor no-op'd
# for weeks before 2026-08-04. Say so loudly; a silent "nothing to cut" is what hid the last two bugs.
if [ "$OVER_BYTES" = 1 ] && [ "$N" -lt 2 ]; then
  echo "compact-plan: ⚠⚠ ALARM — Session Log is ${REGB}B (budget ${SL_MAX_BYTES}B) but only $N entries were DETECTED."
  echo "compact-plan:    The entry-header rule no longer matches the authored format. FIX THE DETECTOR in this"
  echo "compact-plan:    script — do NOT raise the budget. (health-gate's context-budget.sh will fail on the growth.)"
fi

# Effective keep: walk entries NEWEST-FIRST accumulating whole-entry bytes, and keep only those that fit the
# byte budget (clamped to [1, KEEP]). So a single 37 KB entry cannot hold the whole section hostage.
EKEEP="$KEEP"
if [ "$SL_MAX_BYTES" -gt 0 ]; then
  EKEEP=$(awk -v h="$H" -v sec="$SEC_HEADER_RE" -v keep="$KEEP" -v budget="$SL_MAX_BYTES" '
    {
      if (NR == h) { inreg=1; prevblank=0; next }
      if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0   # see BUG 4 above
      if (inreg) {
        if (/^- / || /^20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) e++
        if (e > 0) sz[e] += length($0) + 1
        else       pre  += length($0) + 1   # W32.dr-preamble, same as Pass 2 — see the note there
      }
      prevblank = ($0 ~ /^[[:space:]]*$/)
    }
    END {
      run = pre + 0; fit = 0
      for (i = 1; i <= e && i <= keep; i++) { run += sz[i]; if (run > budget) break; fit++ }
      if (fit < 1) fit = 1
      print fit
    }' "$PLAN")
fi
[ -n "$EKEEP" ] && [ "$EKEEP" -ge 1 ] || EKEEP=1

CUT=$((N - EKEEP))
[ "$CUT" -gt 0 ] || { echo "compact-plan: nothing to cut (N=$N effective KEEP=$EKEEP) — no-op"; exit 0; }

TMP=$(mktemp) || exit 1
DROP=$(mktemp) || { rm -f "$TMP"; exit 1; }

# Split in ONE awk pass keyed on the entry ORDINAL, NEWEST-FIRST (this section is prepend-ordered): the
# header + preamble + entries 1..EKEEP + everything OUTSIDE the region -> kept; entries EKEEP+1..end ->
# archived. Whole entries travel together, so continuation lines can never be orphaned (bug 3).
awk -v h="$H" -v sec="$SEC_HEADER_RE" -v keep="$EKEEP" -v drop="$DROP" '
  {
    if (NR == h) { inreg=1; prevblank=0; print; next }
    if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0   # see BUG 4 above
    if (inreg && (/^- / || /^20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/)) entry++
    if (inreg && entry > keep) print >> drop
    else print
    prevblank = ($0 ~ /^[[:space:]]*$/)
  }
' "$PLAN" > "$TMP" || { rm -f "$TMP" "$DROP"; exit 1; }

# VALIDATE — every live anchor must survive, or abort with the plan untouched.
for a in '^## PRIME DIRECTIVES' '^## RESUME PROTOCOL' '^## WORK QUEUE' '^## Session Log' '^RUN STATUS:'; do
  grep -qE "$a" "$TMP" || { echo "compact-plan: VALIDATION FAIL ($a missing) — abort, plan untouched"; rm -f "$TMP" "$DROP"; exit 1; }
done
# LINE CONSERVATION (kept + dropped == original) — Pass 2 always had this; Pass 1 did not, which is how a
# torn multi-line entry could pass validation. Counts via awk END{NR} so a missing final newline can't skew.
L_ORIG=$(awk 'END{print NR}' "$PLAN"); L_KEPT=$(awk 'END{print NR}' "$TMP"); L_DROP=$(awk 'END{print NR}' "$DROP")
if [ "$((L_KEPT + L_DROP))" != "$L_ORIG" ]; then
  echo "compact-plan: line conservation FAIL (kept $L_KEPT + dropped $L_DROP != orig $L_ORIG) — abort, plan untouched"; rm -f "$TMP" "$DROP"; exit 1
fi
[ "$L_DROP" -gt 0 ] || { echo "compact-plan: nothing dropped — abort, plan untouched"; rm -f "$TMP" "$DROP"; exit 1; }
if grep -qE "$DR_HEADER_RE" "$PLAN"; then
  grep -qE "$DR_HEADER_RE" "$TMP" || { echo "compact-plan: Daemon Report lost — abort, plan untouched"; rm -f "$TMP" "$DROP"; exit 1; }
fi
# The entire pre-log region (everything through the Session Log header) must be byte-identical.
if ! diff -q <(sed -n "1,${H}p" "$PLAN") <(sed -n "1,${H}p" "$TMP") >/dev/null 2>&1; then
  echo "compact-plan: pre-log region changed — abort, plan untouched"; rm -f "$TMP" "$DROP"; exit 1
fi
[ "$L_KEPT" -lt "$L_ORIG" ] || { echo "compact-plan: no line reduction — abort, plan untouched"; rm -f "$TMP" "$DROP"; exit 1; }

# Commit: back up the plan, append the dropped entries to the archive (GUARDED, before the mv, so entries are
# never removed from the plan without a copy landing in the archive), then atomically replace.
cp "$PLAN" "$PLAN.bak" || { rm -f "$TMP" "$DROP"; exit 1; }
{
  echo ""
  echo "<!-- $(date -u +%Y-%m-%dT%H:%MZ) archived $CUT Session Log entries (oldest) from AUTONOMOUS_PLAN.md (kept newest $EKEEP inline; ${REGB}B region vs ${SL_MAX_BYTES}B budget) -->"
  cat "$DROP"
} >> "$ARCHIVE" || { echo "compact-plan: Session Log archive write failed — abort, plan untouched"; rm -f "$TMP" "$DROP"; exit 1; }
mv "$TMP" "$PLAN"
rm -f "$DROP"
echo "compact-plan: archived $CUT Session Log entries (newest $EKEEP kept of $N); plan $L_ORIG -> $L_KEPT lines; archive=$ARCHIVE"
) || { echo "compact-plan: Pass 1 (Session Log) exited nonzero — plan left untouched by Pass 1 (see message above)"; ABORTED="$ABORTED pass1"; }

# ===== Pass 2: Daemon Report rotation (WS8) =====
# '## Daemon Report' is newest-first — each session PREPENDS an entry at the top — so keep the newest $DR_KEEP
# entries inline and archive the older tail. Same safety contract as Pass 1 (region-bounded, validate-before-
# replace, .bak, archive-not-delete, idempotent, trigger-gated), with these hardenings from the WS8 adversarial
# reviews:
#   * The split is a SINGLE awk pass keyed on the entry ORDINAL — never wc/sed line ranges — so a plan whose
#     last line lacks a trailing newline can't silently drop that line (`wc -l` undercounts it; awk's NR/print
#     counts AND re-terminates it). A line-CONSERVATION check (kept + dropped == original) backstops any bug.
#   * An entry HEADER is detected STRUCTURALLY, not by header text: a column-0 '**[' line or a date-led H3 whose
#     PREVIOUS line is blank. Entries are blank-separated and newest-prepended, so this matches every real header
#     shape — plain '**[2026-07-17] …', date+qualifier '**[2026-07-14, GUI-ON session] …', non-date
#     '**[HISTORICAL …]' / '**[owner …]', and the settled `### ✅ … walkthrough done` anchor. A CONTIGUOUS-body
#     mid-line that starts with '**[' (a '**[note]' bullet, a quoted '**[2026-05-09]' cross-ref) is correctly treated as body
#     (not blank-preceded), so the cut doesn't tear the entry. A header written WITHOUT a blank separator merges
#     into the entry above (safe: content stays together). Heuristic LIMIT (LOW, conservation-safe): a body that
#     itself contains a blank line immediately followed by a column-0 '**[' paragraph WOULD be mis-split as a new
#     entry → that logical entry can be torn across plan/archive. No byte is ever lost (conservation holds; the
#     archive is the recovery point). Authoring contract: keep a Daemon Report entry body contiguous (no blank
#     line directly before a column-0 '**[' inside one entry).
#   * ALL regexes are awk-PROGRAM literals, never passed via `-v` — BSD awk strips backslashes from `-v` values
#     (it turned an earlier `-v re='^\*\*\['` into an unanchored pattern that matched dates mid-line), so `-v`
#     for a regex is unsafe here.
#   * The archive append is GUARDED and precedes the mv, so entries are never removed from the plan without a
#     copy first landing in the archive (the archive — not the clobber-prone .bak — is the durable record).
# Region end = the first BLANK-PRECEDED '## ' after the header (real section headers are always blank-separated),
# so a column-0 '## ' pasted mid-body (a quoted H2 / diff hunk, not blank-preceded) can NOT truncate the region
# early. A blank-preceded '## ' inside a body (rare) could still end it → under-rotation, never data loss
# (conservation guarantees every line lands in plan or archive). Same rule mirrored in the count and the split.
(   # subshell: Pass 2's internal `exit`s must not skip Pass 3 (they silently did when Pass 3 landed)
MH=$(grep -nE "$DR_HEADER_RE" "$PLAN" | head -1 | cut -d: -f1)
[ -n "$MH" ] || { echo "compact-plan: no '## Daemon Report' header — skip DR"; exit 0; }

# count entries in the Daemon Report region (region = header .. first '## ' after it, else EOF). A header =
# a column-0 '**[' line preceded by a blank line (see the structural rationale above).
MN=$(awk -v h="$MH" -v sec="$SEC_HEADER_RE" '
  {
    if (NR == h) { inreg=1; prevblank=0; next }
    if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0
    if (inreg && (/^### (✅ )?20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ || /^- \*\*\[/ || /^\*\*\[/) && prevblank) c++
    prevblank = ($0 ~ /^[[:space:]]*$/)
  }
  END { print c+0 }' "$PLAN")
# Region bytes, for the byte budget (same region rule as the count above).
MREGB=$(awk -v h="$MH" -v sec="$SEC_HEADER_RE" '
  {
    if (NR == h) { inreg=1; prevblank=0; next }
    if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0
    if (inreg) bytes += length($0) + 1
    prevblank = ($0 ~ /^[[:space:]]*$/)
  }
  END { print bytes+0 }' "$PLAN")
DR_OVER=0
[ "$DR_MAX_BYTES" -gt 0 ] && [ "$MREGB" -gt "$DR_MAX_BYTES" ] && DR_OVER=1
if [ "$MN" -le "$DR_TRIGGER" ] && [ "$DR_OVER" = 0 ]; then
  echo "compact-plan: $MN Daemon Report entries <= trigger $DR_TRIGGER and ${MREGB}B <= budget ${DR_MAX_BYTES}B — no-op"; exit 0
fi

# ⚠ ANTI-SILENT-FAILURE ALARM (same rationale as Pass 1 — Pass 2 had this exact failure: it wanted a bare
# column-0 '**[' while the real section uses '### <date>' H3 headers and '- **[' bullets, so it saw MN=0
# entries in an 81 KB section and reported a clean no-op).
if [ "$DR_OVER" = 1 ] && [ "$MN" -lt 2 ]; then
  echo "compact-plan: ⚠⚠ ALARM — Daemon Report is ${MREGB}B (budget ${DR_MAX_BYTES}B) but only $MN entries were DETECTED."
  echo "compact-plan:    The entry-header rule no longer matches the authored format. FIX THE DETECTOR in this script."
fi

# Find the newest settled-walkthrough anchor as an ENTRY ordinal. The owner's walkthrough reads newest-first
# and stops here: everything above it is still owed, while archiving the anchor makes a future walkthrough
# re-raise settled decisions. A missing marker deliberately returns 0, preserving the historical rotation rule.
DR_ANCHOR_ORD=$(awk -v h="$MH" -v sec="$SEC_HEADER_RE" '
  {
    if (NR == h) { inreg=1; prevblank=0; next }
    if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0
    if (inreg && (/^### (✅ )?20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ || /^- \*\*\[/ || /^\*\*\[/) && prevblank) {
      e++
      if (anchor == 0 && $0 ~ /^### ✅ 20[0-9][0-9]-[0-9][0-9]-[0-9][0-9].*walkthrough done/) anchor=e
    }
    prevblank = ($0 ~ /^[[:space:]]*$/)
  }
  END { print anchor+0 }' "$PLAN")

# Effective keep from the byte budget, newest-first (this section is already prepend-ordered), clamped to
# [1, DR_KEEP] — so one enormous entry cannot hold the section over budget indefinitely. The walkthrough-anchor
# clamp below may deliberately raise it above DR_KEEP: losing an owner decision is worse than an over-budget plan.
#
# ⚠️ W32.dr-preamble — THE BUDGET MUST BE SPENT ON THE SAME BYTES THE TRIGGER MEASURES. $MREGB (above) is the
# WHOLE region, preamble included; this walk used to start accumulating only at the first entry (`if (e > 0)`),
# so the size it settled on was `preamble + Σ(entries that fit)` — permanently `preamble` bytes ABOVE the cap.
# Once trimmed to DR_KEEP the pass then printed "DR nothing to cut … — no-op", exit 0, no alarm (that needs
# MN<2): a correct-looking no-op that could never resolve the overage. Live when found — the Daemon Report sat
# at 24,816B against a 24,000B budget with that no-op on every cycle. Seeding `run` with the preamble is the
# honest fix: those bytes are real orientation cost, so they must be paid for out of the same budget.
DR_BYTE_EKEEP="$DR_KEEP"
if [ "$DR_MAX_BYTES" -gt 0 ]; then
  DR_BYTE_EKEEP=$(awk -v h="$MH" -v sec="$SEC_HEADER_RE" -v keep="$DR_KEEP" -v budget="$DR_MAX_BYTES" '
    {
      if (NR == h) { inreg=1; prevblank=0; next }
      if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0
      if (inreg) {
        if ((/^### (✅ )?20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ || /^- \*\*\[/ || /^\*\*\[/) && prevblank) e++
        if (e > 0) sz[e] += length($0) + 1
        else       pre  += length($0) + 1   # standing preamble: kept whatever we cut, so it is spent first
      }
      prevblank = ($0 ~ /^[[:space:]]*$/)
    }
    END {
      run = pre + 0; fit = 0
      for (i = 1; i <= e && i <= keep; i++) { run += sz[i]; if (run > budget) break; fit++ }
      if (fit < 1) fit = 1
      print fit
    }' "$PLAN")
fi
[ -n "$DR_BYTE_EKEEP" ] && [ "$DR_BYTE_EKEEP" -ge 1 ] || DR_BYTE_EKEEP="$DR_KEEP"
DR_EKEEP="$DR_BYTE_EKEEP"

# Never split through the newest settled-walkthrough marker. If retaining all still-unwalked entries plus that
# anchor cannot fit the byte budget, leave Pass 2 untouched and fail loudly: the overage needs human trimming,
# whereas an archived owner decision cannot be recovered by a later walkthrough.
if [ "$DR_ANCHOR_ORD" -gt 0 ]; then
  DR_ANCHOR_BYTES=$(awk -v h="$MH" -v sec="$SEC_HEADER_RE" -v anchor="$DR_ANCHOR_ORD" '
    {
      if (NR == h) { inreg=1; prevblank=0; next }
      if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0
      if (inreg && (/^### (✅ )?20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ || /^- \*\*\[/ || /^\*\*\[/) && prevblank) e++
      if (inreg && (e == 0 || e <= anchor)) bytes += length($0) + 1
      prevblank = ($0 ~ /^[[:space:]]*$/)
    }
    END { print bytes+0 }' "$PLAN")
  if [ "$DR_MAX_BYTES" -gt 0 ] && [ "$DR_ANCHOR_BYTES" -gt "$DR_MAX_BYTES" ]; then
    echo "compact-plan: ⚠⚠ ALARM — keeping $DR_ANCHOR_ORD Daemon Report entries through the newest walkthrough anchor costs ${DR_ANCHOR_BYTES}B, above the ${DR_MAX_BYTES}B budget."
    echo "compact-plan:    Pass 2 left the plan untouched; trim prose or raise the retention budget by policy, never archive an unwalked owner decision."
    exit 1
  fi
  if [ "$DR_ANCHOR_ORD" -gt "$DR_EKEEP" ]; then
    DR_EKEEP="$DR_ANCHOR_ORD"
  fi
fi

DR_CUT=$((MN - DR_EKEEP))
[ "$DR_CUT" -gt 0 ] || { echo "compact-plan: DR nothing to cut (MN=$MN effective DR_KEEP=$DR_EKEEP) — no-op"; exit 0; }

MTMP=$(mktemp) || exit 1
MDROP=$(mktemp) || { rm -f "$MTMP"; exit 1; }

# Split in ONE awk pass: within the region, the preamble + entries 1..DR_KEEP + everything OUTSIDE the region
# (including any section AFTER Daemon Report) -> kept ($MTMP); entries DR_KEEP+1..end -> dropped ($MDROP).
# Keyed on the running entry ordinal (same blank-preceded '**[' header rule as the count) — no line-range
# arithmetic, no lost final line.
awk -v h="$MH" -v sec="$SEC_HEADER_RE" -v keep="$DR_EKEEP" -v drop="$MDROP" '
  {
    if (NR == h) { inreg=1; prevblank=0; print; next }   # the header itself is always kept
    if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0             # region ends at the next real SECTION header (BUG 4)
    if (inreg && (/^### (✅ )?20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ || /^- \*\*\[/ || /^\*\*\[/) && prevblank) entry++          # crossing a real entry header advances the ordinal
    if (inreg && entry > keep) print >> drop              # entries DR_KEEP+1..end -> archived
    else print                                            # preamble, kept entries, all after-region lines
    prevblank = ($0 ~ /^[[:space:]]*$/)
  }
' "$PLAN" > "$MTMP" || { rm -f "$MTMP" "$MDROP"; exit 1; }

# VALIDATE — anchors survive, pre-Daemon-Report region byte-identical, real reduction, and LINE CONSERVATION
# (kept + dropped == original), or abort with the plan untouched. Counts via awk END{NR} so a missing final
# newline can't skew them.
for a in '^## PRIME DIRECTIVES' '^## RESUME PROTOCOL' '^## WORK QUEUE' '^## Session Log' "$DR_HEADER_RE" '^RUN STATUS:'; do
  grep -qE "$a" "$MTMP" || { echo "compact-plan: DR VALIDATION FAIL ($a missing) — abort, plan untouched"; rm -f "$MTMP" "$MDROP"; exit 1; }
done
if ! diff -q <(sed -n "1,${MH}p" "$PLAN") <(sed -n "1,${MH}p" "$MTMP") >/dev/null 2>&1; then
  echo "compact-plan: DR pre-region changed — abort, plan untouched"; rm -f "$MTMP" "$MDROP"; exit 1
fi
L_ORIG=$(awk 'END{print NR}' "$PLAN"); L_KEPT=$(awk 'END{print NR}' "$MTMP"); L_DROP=$(awk 'END{print NR}' "$MDROP")
if [ "$((L_KEPT + L_DROP))" != "$L_ORIG" ]; then
  echo "compact-plan: DR line conservation FAIL (kept $L_KEPT + dropped $L_DROP != orig $L_ORIG) — abort, plan untouched"; rm -f "$MTMP" "$MDROP"; exit 1
fi
[ "$L_KEPT" -lt "$L_ORIG" ] || { echo "compact-plan: DR no line reduction — abort, plan untouched"; rm -f "$MTMP" "$MDROP"; exit 1; }
[ "$L_DROP" -gt 0 ] || { echo "compact-plan: DR nothing dropped — abort, plan untouched"; rm -f "$MTMP" "$MDROP"; exit 1; }

# Commit: back up, append the dropped tail to the archive (GUARDED — abort BEFORE the mv if the archive write
# fails, so entries are never removed from the plan without a copy landing in the archive), then atomically mv.
cp "$PLAN" "$PLAN.bak" || { rm -f "$MTMP" "$MDROP"; exit 1; }
{
  echo ""
  echo "<!-- $(date -u +%Y-%m-%dT%H:%MZ) archived $DR_CUT Daemon Report entries from AUTONOMOUS_PLAN.md (kept newest $DR_EKEEP inline; ${MREGB}B region vs ${DR_MAX_BYTES}B budget) -->"
  cat "$MDROP"
} >> "$DR_ARCHIVE" || { echo "compact-plan: DR archive write failed — abort, plan untouched"; rm -f "$MTMP" "$MDROP"; exit 1; }
mv "$MTMP" "$PLAN"
rm -f "$MDROP"
echo "compact-plan: archived $DR_CUT Daemon Report entries (newest $DR_EKEEP kept of $MN); plan $L_ORIG -> $L_KEPT lines; archive=$DR_ARCHIVE"
) || { echo "compact-plan: Pass 2 (Daemon Report) exited nonzero — plan left untouched by Pass 2 (see message above)"; ABORTED="$ABORTED pass2"; }

# ===== Pass 3: WORK QUEUE done-item archival (2026-08-04) =====
# WHY: the queue's job is the ORDER and the checkbox, and a `[x]` item contributes nothing to order — but
# 218 checkbox lines (173 of them `[x]`, with fat DONE write-ups) were sitting inline, 91 KB / ~23k tokens
# that every session read. The convention already says shipped work moves to `SUITE_TODO_DONE.md`; nothing
# enforced it for the plan's mirror.
#
# THE SAFETY RULE, and it is not optional: `next-queue-item.sh` builds its tag->state map from PLAN +
# SUITE_TODO + SUITE_TODO_DONE, and a tag it cannot find AT ALL reads as NOT done — which would block any
# dependent forever. So an item is archived from here ONLY IF its tag is independently recorded `[x]` in
# SUITE_TODO.md or SUITE_TODO_DONE.md. Resolvability is then preserved BY CONSTRUCTION, not by inspection.
# (Verified when this landed: of the 28 `(blocked-on: …)` prerequisites referenced in the queue, ZERO were
# among the 75 items whose done-state existed only in the plan — those 75 are a real tracker gap, and Pass 3
# deliberately LEAVES them rather than stranding a future dependent.)
#
# Same contract as Passes 1-2: region-bounded, whole-span moves, validate-before-replace, .bak, archive-not-
# delete, line conservation, idempotent.
QUEUE_ARCHIVE="${AUTONOMOUS_QUEUE_ARCHIVE:-$REPO/.maintenance/AUTONOMOUS_WORK_QUEUE_ARCHIVE.md}"
# WORK QUEUE region byte budget; 0 disables Pass 3.
# ⚠️ 2026-08-10 — WAS 120000, WHICH THIS PASS COULD NEVER REACH. context-budget.sh then capped the WHOLE plan
# at 180,000 B (it is 150,000 since `a14c81c`), and the non-queue sections ran ~94 KB, so the plan hit its own gate at a queue size around
# 86 KB — well under a 120 KB trigger. Net effect: Pass 3 no-op'd every cycle since it landed (the archive
# file had never been created), the plan drifted to 195,708 B / 108% of budget, and the gate PARKED the run
# instead — the machinery to fix it existed and was simply unreachable.
# Measured on the live plan, queue region 101,990 B:
#   * with the tracker gap still open — 35 lines archived, 39,198 B reclaimed, plan -> 156,510 B, floor 62,792 B;
#   * after the gap was CLOSED in the same session (73 shipped items whose done-state existed only in this
#     gitignored plan were backfilled into SUITE_TODO_DONE.md) — **249 lines archived, 68,157 B reclaimed,
#     plan -> 127,551 B (71% of budget), floor 33,833 B**.
# That second figure is the one that matters, and it is the point of the safety rule above: Pass 3's reach is
# bounded by what the TRACKERS can vouch for, not by this threshold. A tracker gap silently halves it.
# Why not lower: it must sit above the settled floor or Pass 3 re-fires every cycle archiving nothing — a
# cheap no-op (the QD>0 guard exits before the .bak is written) but a pointless one.
# ⚠️ 2026-08-12 — 70000 WAS ITSELF UNREACHABLE, for the SAME reason 120000 had been: not because the number was
# absurd, but because nobody re-checked it against BUG 5's sum when the plan's allowance was re-derived from
# 180,000 to 150,000. The queue region sat at 48,525 B holding 13,465 B of archivable shipped items, and Pass 3
# no-op'd on every cycle while the plan reached 96% of budget. 44000 is the measured floor (35,060 B with
# today's tracker state) plus ~9 KB of growth headroom, and it fires now. That the SAME latent shape recurred
# within two days is why the ceiling is now ASSERTED (prove-compact.sh) rather than re-derived by hand.
# ⚠️ 2026-09-28 — 44000 HAD BECOME UNREACHABLE THE OTHER WAY: the region now sits BELOW it. Measured on a
# scratch copy of the live plan: the WORK QUEUE region was 30,216 B, so Pass 3 no-op'd every cycle
# ("30216B <= budget 44000B") while holding 89 lines of shipped `[x]` items the trackers vouch for. Archiving
# them settles the region at 5,920 B of open items, headings and prose, so 8000 sits just above that floor: it
# fires once ~2 KB of shipped items accumulate and is a cheap no-op otherwise. A threshold far above the floor
# is the same bug as one far above the reachable size — the pass looks switched off.
WQ_MAX_BYTES="${WQ_MAX_BYTES:-8000}"

(
[ "$WQ_MAX_BYTES" -gt 0 ] || { echo "compact-plan: WQ pass disabled (WQ_MAX_BYTES=0)"; exit 0; }
QH=$(grep -nE '^## WORK QUEUE' "$PLAN" | head -1 | cut -d: -f1)
[ -n "$QH" ] || { echo "compact-plan: no '## WORK QUEUE' header — skip WQ"; exit 0; }
TODOF="$REPO/SUITE_TODO.md"; DONEF="$REPO/SUITE_TODO_DONE.md"
[ -f "$TODOF" ] || { echo "compact-plan: no SUITE_TODO.md — skip WQ (cannot prove done-state)"; exit 0; }
[ -f "$DONEF" ] || DONEF=/dev/null

QREGB=$(awk -v h="$QH" -v sec="$SEC_HEADER_RE" '
  { if (NR==h) { inreg=1; prevblank=0; next }
    if (inreg && /^## / && (prevblank || (sec != "" && $0 ~ sec))) inreg=0
    if (inreg) bytes += length($0)+1
    prevblank = ($0 ~ /^[[:space:]]*$/) } END { print bytes+0 }' "$PLAN")
[ "$QREGB" -gt "$WQ_MAX_BYTES" ] || { echo "compact-plan: WORK QUEUE ${QREGB}B <= budget ${WQ_MAX_BYTES}B — no-op"; exit 0; }

# Tags recorded [x] in the trackers (the ONLY items Pass 3 may touch).
#
# ⚠️ W32.pass3-safe-tags — A TAG MUST LOOK LIKE A TAG. This used to accept any `[x]` bullet at ANY indentation
# and take its first token, but the trackers are mostly PROSE, so ~75 of the 325 extracted "tags" were ordinary
# words — Add, The, No, Verify, Remove, Close, Notes, Reader, Wave. Any plan WORK QUEUE `[x]` whose first token
# collided with one was archived even though its done-state was recorded NOWHERE, which is precisely the case
# the header above says Pass 3 must leave behind ("plan-only entries are a tracker gap to fix, not a compaction
# target"). Once archived it is also out of reach of check-handoff.sh and check-tracker-sync.sh, so the gap
# becomes invisible instead of getting fixed, and a `(blocked-on: …)` can resolve off a coincidence. The live
# plan already carries two markers whose whole tag is the bare word `Wave`, surviving only because no tracker
# bullet happens to start with it. Two restrictions, both borrowed from checks that already apply them:
#   * COLUMN-0 bullets only — an indented `- [x]` is a finished SUB-STEP, not an item (check-todo-stubs.sh's rule);
#   * the token must contain a `.` — what check-tracker-sync.sh:85 already requires, to keep prose out.
SAFE=$(awk '
  match($0, /^[-*][[:space:]]+\[[xX]\][[:space:]]*/) {
    rest = substr($0, RLENGTH+1); sub(/^\*+[[:space:]]*/, "", rest)
    sub(/^`/, "", rest)          # **`W9.b1`** is W9.b1 — one leading backtick, the check-tracker-sync.sh rule
    if (match(rest, /^[A-Za-z0-9][A-Za-z0-9._-]*/)) {
      tag = substr(rest, 1, RLENGTH)
      if (tag ~ /\./) print tag
    }
  }' "$TODOF" "$DONEF" | sort -u)
[ -n "$SAFE" ] || { echo "compact-plan: WQ no tracker-recorded done tags — no-op"; exit 0; }

QTMP=$(mktemp) || exit 1; QDROP=$(mktemp) || { rm -f "$QTMP"; exit 1; }
SAFEF=$(mktemp) || { rm -f "$QTMP" "$QDROP"; exit 1; }
printf '%s\n' "$SAFE" > "$SAFEF"

# Move the WHOLE span of each safe [x] item (its line + continuation lines) to the archive.
#
# ⚠️ W32.pass3-overrun — PASS 3'S REGION CLOSES AT ANY COLUMN-0 '## '. The shared rule (blank-preceded OR named
# in SEC_HEADER_RE) is right for Passes 1-2, but for Pass 3 it is unsafe in the one direction that matters: a
# NEW section that is neither listed nor blank-preceded did not close the region, so the pass ran on and
# archived that section's `[x]` items out of the plan — silently. No guard could fire (the anchor list does not
# name it, headers are never dropped, the open-item guard counts only `[ ]`, and line conservation holds
# because the line landed in the archive). Reproduced with a `## OWNER DECISIONS PENDING` section. That is the
# sibling of the BUG 4 hazard above; naming HOLD QUEUE in SEC_HEADER_RE fixed one instance and left the
# mechanism. Closing at any column-0 '## ' makes the bound structural. The cost is only LESS compaction if
# someone pastes a '## ' mid-item — safe in the direction that matters, and Pass 2's Case I (which requires a
# mid-body '## ' NOT to truncate) is untouched, because this rule is local to Pass 3.
#
# ⚠️ W32.pass3-tear — A BLANK LINE NO LONGER ENDS AN ITEM. `dropping` used to clear on any blank line, so only
# the FIRST paragraph of a multi-paragraph write-up travelled: the rest stayed in the plan attached to nothing
# (reading as if it belonged to the next item) while the archive's copy was truncated mid-write-up. Every guard
# passed and the pass exited 0 — Bug 3 ("PASS 1 TORE MULTI-LINE ENTRIES") reintroduced here, contradicting this
# function's own "Move the WHOLE span" claim. Blank lines are now HELD and settled by what follows them: an
# indented continuation means the item goes on (the blanks go with it), anything else ends the span (the blanks
# stay in the plan). Held lines are always flushed to exactly one side, so line conservation still holds.
awk -v h="$QH" -v drop="$QDROP" -v safef="$SAFEF" '
  BEGIN { while ((getline t < safef) > 0) if (t != "") safe[t]=1; nheld = 0 }
  function is_cb(l) { return l ~ /^[[:space:]]*[-*][[:space:]]+\[[ xX]\]/ }
  function flush(to_drop,   i) {
    for (i = 1; i <= nheld; i++) { if (to_drop) print held[i] >> drop; else print held[i] }
    nheld = 0
  }
  {
    if (NR == h) { inreg=1; print; next }
    if (inreg && /^## /) { flush(0); dropping = 0; inreg = 0 }
    if (inreg) {
      if (is_cb($0)) {
        flush(0); dropping = 0
        if ($0 ~ /^[[:space:]]*[-*][[:space:]]+\[[xX]\]/) {
          rest = $0; sub(/^[[:space:]]*[-*][[:space:]]+\[[xX]\][[:space:]]*/, "", rest)
          sub(/^\*+[[:space:]]*/, "", rest); sub(/^`/, "", rest)   # same tag rule as SAFE above
          if (match(rest, /^[A-Za-z0-9][A-Za-z0-9._-]*/)) {
            tag = substr(rest, 1, RLENGTH)
            if (tag ~ /\./ && (tag in safe)) dropping = 1
          }
        }
      } else if (/^### / || /^> /) { flush(0); dropping = 0 }
      else if ($0 ~ /^[[:space:]]*$/) {
        if (dropping) { held[++nheld] = $0; next }   # decide once we see what follows
      }
      else if (dropping) {
        if ($0 ~ /^[[:space:]]/) flush(1)            # indented continuation -> same item, blanks go with it
        else { flush(0); dropping = 0 }              # column-0 prose -> the span ended
      }
      if (dropping) { print >> drop; next }
    }
    print
  }
  END { flush(0) }
' "$PLAN" > "$QTMP" || { rm -f "$QTMP" "$QDROP" "$SAFEF"; exit 1; }

for a in '^## PRIME DIRECTIVES' '^## RESUME PROTOCOL' '^## WORK QUEUE' '^## Session Log' '^RUN STATUS:'; do
  grep -qE "$a" "$QTMP" || { echo "compact-plan: WQ VALIDATION FAIL ($a missing) — abort, plan untouched"; rm -f "$QTMP" "$QDROP" "$SAFEF"; exit 1; }
done
QO=$(awk 'END{print NR}' "$PLAN"); QK=$(awk 'END{print NR}' "$QTMP"); QD=$(awk 'END{print NR}' "$QDROP")
[ "$((QK + QD))" = "$QO" ] || { echo "compact-plan: WQ line conservation FAIL ($QK+$QD != $QO) — abort, plan untouched"; rm -f "$QTMP" "$QDROP" "$SAFEF"; exit 1; }
[ "$QD" -gt 0 ] || { echo "compact-plan: WQ nothing archivable (all remaining [x] are recorded ONLY in the plan) — no-op"; rm -f "$QTMP" "$QDROP" "$SAFEF"; exit 0; }
# Every OPEN item must survive untouched — Pass 3 must never remove actionable work.
OB=$(grep -cE '^[[:space:]]*[-*][[:space:]]+\[ \]' "$PLAN"); OA=$(grep -cE '^[[:space:]]*[-*][[:space:]]+\[ \]' "$QTMP")
[ "$OB" = "$OA" ] || { echo "compact-plan: WQ open-item count changed ($OB -> $OA) — abort, plan untouched"; rm -f "$QTMP" "$QDROP" "$SAFEF"; exit 1; }

cp "$PLAN" "$PLAN.bak" || { rm -f "$QTMP" "$QDROP" "$SAFEF"; exit 1; }
{
  echo ""
  echo "<!-- $(date -u +%Y-%m-%dT%H:%MZ) archived completed WORK QUEUE items from AUTONOMOUS_PLAN.md (done-state recorded in SUITE_TODO/_DONE; ${QREGB}B region vs ${WQ_MAX_BYTES}B budget) -->"
  cat "$QDROP"
} >> "$QUEUE_ARCHIVE" || { echo "compact-plan: WQ archive write failed — abort, plan untouched"; rm -f "$QTMP" "$QDROP" "$SAFEF"; exit 1; }
mv "$QTMP" "$PLAN"; rm -f "$QDROP" "$SAFEF"
echo "compact-plan: archived $QD WORK QUEUE line(s) of completed items; plan $QO -> $QK lines; archive=$QUEUE_ARCHIVE"
) || { echo "compact-plan: Pass 3 (WORK QUEUE) exited nonzero — plan left untouched by Pass 3 (see message above)"; ABORTED="$ABORTED pass3"; }

# ===== Pass 4: answered HOLD gates (2026-11-20, doc-fix) =====
# The HOLD region is unmanaged by Passes 1-3. `plan-edit.py archive-answered` (51b19c73) archives each answered
# gate verbatim to AUTONOMOUS_HOLD_QUEUE_ARCHIVE.md beside the plan, under the plan lock, and leaves a completed
# stub pointing at it. It was only ever run by hand, so by 2026-11-20 35 answered gates had put the plan back
# over budget with Passes 1-3 correctly no-op'ing. Open gates and ambiguous spans are left inline by the helper.
# The same helper drops a stub once neither the plan nor SUITE_TODO.md names its gate (the answer stays archived).
PLAN_EDIT="$REPO/ops/autonomous/plan-edit.py"
[ -f "$PLAN_EDIT" ] || PLAN_EDIT="$(cd "$(dirname "$0")" && pwd)/plan-edit.py"
if [ "${AUTONOMOUS_COORDINATED_UPKEEP:-}" = 1 ] && [ -z "${AUTONOMOUS_PLAN_LOCK_FD:-}" ]; then
  echo "compact-plan: coordinated upkeep active without AUTONOMOUS_PLAN_LOCK_FD (coordinator version skew) — skipping Pass 4 to avoid deadlock"
elif [ -f "$PLAN_EDIT" ] && [ -f "$PLAN" ] && grep -q '^## HOLD QUEUE' "$PLAN"; then
  P4_BEFORE=$(wc -c < "$PLAN")
  if python3 "$PLAN_EDIT" "$PLAN" archive-answered; then
    P4_AFTER=$(wc -c < "$PLAN")
    [ "$P4_AFTER" -lt "$P4_BEFORE" ] && echo "compact-plan: archived answered HOLD gates; plan $((P4_BEFORE)) -> $((P4_AFTER)) B"
  else
    echo "compact-plan: Pass 4 (answered HOLD gates) exited nonzero — plan left untouched by Pass 4 (see message above)"
    ABORTED="$ABORTED pass4"
  fi
fi

# ===== Pass 5: E2E findings archival (W49.plan-e2e-archive, 2026-11-27) =====
# `## E2E findings` accumulates ~2 KB per Live-Capture E2E PASS report (15.5 KB across 8 PASS reports
# by 2026-11-25). Keep the newest $E2E_KEEP (default 2) PASS reports inline and move older PASS reports
# verbatim to gitignored AUTONOMOUS_E2E_ARCHIVE.md beside the plan. A FAIL report and its derived fix
# items stay inline until every derived fix item is independently recorded [x] in SUITE_TODO.md or
# SUITE_TODO_DONE.md (and not open [ ] in WORK QUEUE / HOLD QUEUE / SUITE_TODO.md). Unrecognized entries
# stay inline conservatively. Runs under the same plan lock as plan-edit.py; guarded archive append
# precedes atomic replacement, with anchor + line-conservation + pre/post-region checks.
E2E_ARCHIVE="${AUTONOMOUS_E2E_ARCHIVE:-$(dirname "$PLAN")/AUTONOMOUS_E2E_ARCHIVE.md}"
E2E_KEEP="${E2E_KEEP:-2}"
(
  [ -f "$PLAN" ] || exit 0
  if [ "${AUTONOMOUS_COORDINATED_UPKEEP:-}" = 1 ] && [ -z "${AUTONOMOUS_PLAN_LOCK_FD:-}" ]; then
    echo "compact-plan: coordinated upkeep active without AUTONOMOUS_PLAN_LOCK_FD (coordinator version skew) — skipping Pass 5 to avoid deadlock"
    exit 0
  fi
  grep -qE '^## E2E findings' "$PLAN" || { echo "compact-plan: no '## E2E findings' header — skip E2E"; exit 0; }
  python3 - "$PLAN" "$E2E_ARCHIVE" "$E2E_KEEP" "$REPO" "$SEC_HEADER_RE" "$DR_HEADER_RE" <<'PY'
import contextlib
import datetime
import fcntl
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

plan = Path(sys.argv[1]).resolve()
archive = Path(sys.argv[2])
try:
    e2e_keep = int(sys.argv[3])
except ValueError:
    e2e_keep = 2
if e2e_keep < 1:
    e2e_keep = 2
repo = Path(sys.argv[4])
sec_header_re = re.compile(sys.argv[5])
dr_header_re = re.compile(sys.argv[6], re.M)

ANSI_RE = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
FILE_EXT_RE = re.compile(
    r"\.(?:txt|log|md|sh|py|swift|pdf|jpg|jpeg|png|json|csv|tsv|yml|yaml|bak|"
    r"kt|java|xml|plist|gradle|apk|h|m|c|cpp|rb|js|ts|html|css|dmg|zip|tar|gz|out|err)$",
    re.I,
)
FENCE_OPEN_RE = re.compile(r"^\s*(`{3,}|~{3,})")
CHECKBOX_RE = re.compile(r"^(\s*)[-*]\s+\[([ xX])\]\s*(.*)$")
PROSE_FIX_RE = re.compile(
    r"\b(?:derived\s+fix|fix\s+items?|filed\s+fix|filed\s+as|tracked\s+as)\b", re.I
)
NO_PROSE_FIX_RE = re.compile(r"\bno\s+(?:derived\s+fix|fix\s+items?)\b", re.I)
PROSE_TAG_RE = re.compile(
    r"(?<![A-Za-z0-9._-])[A-Z][A-Za-z0-9_-]*\.[A-Za-z0-9](?:[A-Za-z0-9._-]*[A-Za-z0-9_-])?"
)
WAVE_TAG_PREFIX_RE = re.compile(r"^[A-Z]+[0-9]+\.")
HEADING_TAG_RE = re.compile(
    r"(?<![A-Za-z0-9._-])[A-Za-z][A-Za-z0-9_-]*\.[A-Za-z0-9][A-Za-z0-9._-]*(?![A-Za-z0-9_-])"
)
FAIL_HEADING_RE = re.compile(
    r"(?<![A-Za-z0-9._-])(?:fail|failed|failure)(?![A-Za-z0-9._-])", re.I
)
NEGATED_PASS_RE = re.compile(
    r"\b(?:not|never|did\s+not|didn't|failed\s+to|cannot|can't)\s+pass(?:ed)?\b", re.I
)
FAIL_BODY_RE = re.compile(
    r"\[(?:e2e|assert)\]\s*(?:RESULT:\s*)?FAIL\b|"
    r"\bRESULT:\s*FAIL\b|"
    r"❌|"
    r"\b(?:MISSING\s+screencap|STALE\s+screencaps|NO\s+TUNNELS)\b|"
    r"\b(?:round[- ]trip|e2e|checks?)\s+failed\b",
    re.I,
)
PASS_BODY_RE = re.compile(
    r"\[(?:e2e|assert)\]\s*(?:RESULT:\s*)?PASS\b|\bRESULT:\s*PASS\b"
)
PASS_HEADING_RE = re.compile(
    r"(?<![A-Za-z0-9._-])(?:pass|passed)(?![A-Za-z0-9._-])", re.I
)
PASS_SUMMARY_RE = re.compile(
    r"\b(?:round[- ]trip passed|checks passed|all pass)\b", re.I
)


def update_fence(line, fence_state):
    """Track CommonMark fence delimiter char and length; closing fences have no info string."""
    if fence_state is None:
        m = FENCE_OPEN_RE.match(line)
        if m:
            tok = m.group(1)
            return (tok[0], len(tok)), True
        return None, False
    ch, n = fence_state
    if re.match(r"^\s*" + re.escape(ch) + r"{" + str(n) + r",}\s*$", line):
        return None, True
    return fence_state, False


def extract_checkbox_tag(rest):
    rest = re.sub(r"^\*+\s*", "", rest)
    rest = re.sub(r"^`", "", rest)
    m = re.match(r"[A-Za-z0-9][A-Za-z0-9._-]*", rest)
    if not m:
        return None
    tag = m.group(0).rstrip(".")
    if "." not in tag or FILE_EXT_RE.search(tag):
        return None
    return tag


def collect_tracker_tags(todo_path, done_path, plan_lines):
    done_tags = set()
    open_tags = set()

    for path, collect_open in ((todo_path, True), (done_path, False)):
        if not path or not path.is_file():
            continue
        fence = None
        for line in path.read_text(encoding="utf-8", errors="surrogateescape").splitlines():
            fence, toggled = update_fence(line, fence)
            if toggled or fence is not None:
                continue
            m = CHECKBOX_RE.match(line)
            if not m:
                continue
            indent, state, rest = m.group(1), m.group(2), m.group(3)
            tag = extract_checkbox_tag(rest)
            if not tag:
                continue
            if state in ("x", "X") and indent == "":
                done_tags.add(tag)
            elif state == " " and collect_open:
                open_tags.add(tag)

    # Also scan WORK QUEUE and HOLD QUEUE in the plan for open [ ] items (never E2E findings itself).
    fence = None
    section_name = None
    for line in plan_lines:
        fence, toggled = update_fence(line, fence)
        if toggled or fence is not None:
            continue
        if line.startswith("## "):
            if line.startswith("## WORK QUEUE"):
                section_name = "WQ"
            elif line.startswith("## HOLD QUEUE"):
                section_name = "HOLD"
            else:
                section_name = None
            continue
        if section_name in ("WQ", "HOLD"):
            m = CHECKBOX_RE.match(line)
            if m and m.group(2) == " ":
                tag = extract_checkbox_tag(m.group(3))
                if tag:
                    open_tags.add(tag)

    return done_tags - open_tags, done_tags | open_tags


def count_queue_open(plan_lines):
    fence = None
    section_name = None
    count = 0
    for line in plan_lines:
        fence, toggled = update_fence(line, fence)
        if toggled or fence is not None:
            continue
        if line.startswith("## "):
            if line.startswith("## WORK QUEUE") or line.startswith("## HOLD QUEUE"):
                section_name = "Q"
            else:
                section_name = None
            continue
        if section_name == "Q":
            m = CHECKBOX_RE.match(line)
            if m and m.group(2) == " ":
                count += 1
    return count


def classify_entry(entry_lines, known_tags):
    heading = ANSI_RE.sub("", entry_lines[0])
    heading_notags = HEADING_TAG_RE.sub(" ", heading)
    full_text = ANSI_RE.sub("", "".join(entry_lines))
    derived_tags = []
    has_open_cb = False
    has_untagged_open_cb = False
    fence = None
    for line in entry_lines[1:]:
        fence, toggled = update_fence(line, fence)
        if toggled or fence is not None:
            continue
        m = CHECKBOX_RE.match(line)
        if m:
            state, rest = m.group(2), m.group(3)
            tag = extract_checkbox_tag(rest)
            if tag:
                derived_tags.append(tag)
            elif state == " ":
                has_untagged_open_cb = True
            if state == " ":
                has_open_cb = True
        elif PROSE_FIX_RE.search(line) and not NO_PROSE_FIX_RE.search(line):
            for tok in PROSE_TAG_RE.findall(line):
                tok = tok.rstrip(".")
                if "." not in tok or FILE_EXT_RE.search(tok):
                    continue
                if re.fullmatch(r"[A-Z]\.[A-Z]", tok):
                    continue
                if WAVE_TAG_PREFIX_RE.match(tok) or tok in known_tags:
                    derived_tags.append(tok)

    is_fail = (
        bool(FAIL_HEADING_RE.search(heading_notags))
        or bool(NEGATED_PASS_RE.search(full_text))
        or bool(FAIL_BODY_RE.search(full_text))
        or has_open_cb
    )
    if is_fail:
        return "fail", derived_tags, has_untagged_open_cb
    is_pass = (
        bool(PASS_BODY_RE.search(full_text))
        or bool(PASS_HEADING_RE.search(heading_notags))
        or bool(PASS_SUMMARY_RE.search(full_text))
    )
    if is_pass:
        return "pass", [], False
    return "unknown", [], False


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


with plan_lock_context(plan.with_name(plan.name + ".lock")):
    raw = plan.read_text(encoding="utf-8", errors="surrogateescape")
    lines = raw.splitlines(keepends=True)

    # Locate the `## E2E findings` region (fence-aware; closes at ANY unfenced column-0 `## `).
    fence = None
    hdr_idx = None
    end_idx = len(lines)
    for i, line in enumerate(lines):
        fence, toggled = update_fence(line, fence)
        if toggled or fence is not None:
            continue
        if hdr_idx is None:
            if line.startswith("## E2E findings"):
                hdr_idx = i
        elif line.startswith("## "):
            end_idx = i
            break

    if hdr_idx is None:
        print("compact-plan: no '## E2E findings' header — skip E2E")
        sys.exit(0)

    region = lines[hdr_idx + 1 : end_idx]

    # Split region into preamble + unfenced `### ` report blocks.
    preamble = []
    entries = []
    current = None
    fence = None
    for line in region:
        was_fenced = fence is not None
        fence, toggled = update_fence(line, fence)
        if not was_fenced and not toggled and line.startswith("### "):
            if current is not None:
                entries.append(current)
            current = [line]
        else:
            if current is None:
                preamble.append(line)
            else:
                current.append(line)
    if current is not None:
        entries.append(current)

    if not entries:
        print("compact-plan: E2E findings has 0 report entries — no-op")
        sys.exit(0)

    todo_path = Path(os.environ.get("AUTONOMOUS_SUITE_TODO") or (repo / "SUITE_TODO.md"))
    done_path = Path(os.environ.get("AUTONOMOUS_SUITE_TODO_DONE") or (repo / "SUITE_TODO_DONE.md"))
    shipped_tags, known_tags = collect_tracker_tags(todo_path, done_path, lines)

    kept_entries = []
    dropped_entries = []
    pass_seen = 0
    pass_kept = 0
    pass_archived = 0
    fail_kept = 0
    fail_archived = 0

    for entry in entries:
        kind, derived_tags, has_untagged_open_cb = classify_entry(entry, known_tags)
        if kind == "pass":
            pass_seen += 1
            if pass_seen <= e2e_keep:
                kept_entries.append(entry)
                pass_kept += 1
            else:
                dropped_entries.append(entry)
                pass_archived += 1
        elif kind == "fail":
            if (
                not has_untagged_open_cb
                and len(derived_tags) > 0
                and all(t in shipped_tags for t in derived_tags)
            ):
                dropped_entries.append(entry)
                fail_archived += 1
            else:
                kept_entries.append(entry)
                fail_kept += 1
        else:
            kept_entries.append(entry)

    if not dropped_entries:
        print(
            f"compact-plan: E2E findings has {pass_seen} PASS report(s) (keep {e2e_keep}), "
            f"{fail_kept} active FAIL report(s) — no-op"
        )
        sys.exit(0)

    kept_lines = (
        lines[: hdr_idx + 1]
        + preamble
        + [l for entry in kept_entries for l in entry]
        + lines[end_idx:]
    )
    dropped_lines = [l for entry in dropped_entries for l in entry]

    # VALIDATE before committing anything.
    if len(kept_lines) + len(dropped_lines) != len(lines):
        print(
            f"compact-plan: E2E line conservation FAIL (kept {len(kept_lines)} + "
            f"dropped {len(dropped_lines)} != orig {len(lines)}) — abort, plan untouched"
        )
        sys.exit(1)
    if len(dropped_lines) <= 0 or len(kept_lines) >= len(lines):
        print("compact-plan: E2E no line reduction — abort, plan untouched")
        sys.exit(1)

    kept_text = "".join(kept_lines)
    required_anchors = [
        r"^## PRIME DIRECTIVES",
        r"^## RESUME PROTOCOL",
        r"^## WORK QUEUE",
        r"^## Session Log",
        r"^## E2E findings",
        r"^RUN STATUS:",
    ]
    for pat in required_anchors:
        if not re.search(pat, kept_text, re.M):
            print(f"compact-plan: E2E VALIDATION FAIL ({pat} missing) — abort, plan untouched")
            sys.exit(1)
    if dr_header_re.search(raw) and not dr_header_re.search(kept_text):
        print("compact-plan: E2E Daemon Report lost — abort, plan untouched")
        sys.exit(1)
    if kept_lines[: hdr_idx + 1] != lines[: hdr_idx + 1]:
        print("compact-plan: E2E pre-region changed — abort, plan untouched")
        sys.exit(1)
    tail_len = len(lines) - end_idx
    if tail_len > 0 and kept_lines[-tail_len:] != lines[end_idx:]:
        print("compact-plan: E2E post-region changed — abort, plan untouched")
        sys.exit(1)
    if count_queue_open(kept_lines) != count_queue_open(lines):
        print("compact-plan: E2E open queue count changed — abort, plan untouched")
        sys.exit(1)

    # Commit: back up plan, guarded archive append (before replace), atomic replace.
    try:
        shutil.copyfile(plan, plan.with_name(plan.name + ".bak"))
    except OSError as exc:
        print(f"compact-plan: E2E backup failed ({exc}) — abort, plan untouched")
        sys.exit(1)

    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ")
    dropped_text = "".join(dropped_lines)
    if dropped_text and not dropped_text.endswith("\n"):
        dropped_text += "\n"
    header = (
        f"\n<!-- {stamp} archived {len(dropped_entries)} E2E findings report(s) "
        f"({pass_archived} PASS, {fail_archived} shipped FAIL) from AUTONOMOUS_PLAN.md "
        f"(kept {pass_kept} PASS, {fail_kept} active FAIL inline) -->\n"
    )
    try:
        with archive.open("a", encoding="utf-8", errors="surrogateescape") as out:
            out.write(header)
            out.write(dropped_text)
            out.flush()
            os.fsync(out.fileno())
    except OSError as exc:
        print(f"compact-plan: E2E archive write failed ({exc}) — abort, plan untouched")
        sys.exit(1)

    tmp_path = None
    try:
        fd, tmp_path = tempfile.mkstemp(prefix=plan.name + ".e2e.", dir=plan.parent)
        with os.fdopen(fd, "w", encoding="utf-8", errors="surrogateescape") as out:
            out.write(kept_text)
            out.flush()
            os.fsync(out.fileno())
        os.chmod(tmp_path, plan.stat().st_mode)
        os.replace(tmp_path, plan)
    except OSError as exc:
        if tmp_path and os.path.exists(tmp_path):
            os.unlink(tmp_path)
        print(f"compact-plan: E2E replace failed ({exc}) — abort, plan untouched")
        sys.exit(1)

    print(
        f"compact-plan: archived {len(dropped_entries)} E2E findings report(s) "
        f"({pass_archived} PASS, {fail_archived} shipped FAIL; kept {pass_kept} PASS, "
        f"{fail_kept} active FAIL); plan {len(lines)} -> {len(kept_lines)} lines; archive={archive}"
    )
PY
) || { echo "compact-plan: Pass 5 (E2E findings) exited nonzero — plan left untouched by Pass 5 (see message above)"; ABORTED="$ABORTED pass5"; }

# ===== CEILING RECONCILIATION (2026-08-12, BUG 5) — is this script even CAPABLE of holding the plan? =====
# prove-compact.sh asserts the CONSTANTS half of BUG 5's sum (it runs on fixtures and must not read the real
# plan). This is the other half, and it can only be done here: UNMANAGED is PROSE — the directive banners, the
# hold queue, the resume protocol — and prose grows without anyone touching a constant, so an allowance that
# is honest today is a fiction six weeks from now. Re-measured every cycle against the live plan.
#
# It deliberately does NOT change the exit code. Nothing FAILED in this run — the passes may all have
# compacted perfectly; what this reports is that the NEXT overage will be unfixable BY COMPACTION, which is a
# standing configuration defect rather than a per-run event. The exit code stays what the EXIT-CODE CONTRACT
# above says it is (a pass aborted), so the daemon's ⚠⚠ line keeps meaning exactly one thing. The value of
# printing it here is that it lands in daemon.log directly above the no-op lines that are the symptom — so
# the session the doc pre-gate eventually dispatches reads the diagnosis instead of re-deriving it, which on
# 2026-08-12 was most of the work.
CB="$REPO/ops/autonomous/context-budget.sh"
[ -f "$CB" ] || CB="$(cd "$(dirname "$0")" && pwd)/context-budget.sh"   # $0 may be the ~/.local/bin install
PLAN_ALLOWANCE=$(awk -F'\t' '$1==".maintenance/AUTONOMOUS_PLAN.md" {print $2; exit}' "$CB" 2>/dev/null)
if [ -n "${PLAN_ALLOWANCE:-}" ] && [ -f "$PLAN" ]; then
  # UNMANAGED = every byte outside the three managed regions, incl. the three section headers themselves
  # (no pass can remove those). Same region rule as the passes: a real section header is blank-preceded OR
  # named in $SEC_HEADER_RE, so a '## ' pasted mid-body cannot mis-close a region here either.
  UNMANAGED=$(awk -v sec="$SEC_HEADER_RE" '
    {
      if (/^## / && (prevblank || $0 ~ sec)) {
        man = ($0 ~ /^## Session Log/ || $0 ~ /^## (Daemon Report|Morning Review)/ || $0 ~ /^## WORK QUEUE/)
        unm += length($0) + 1; prevblank = 0; next
      }
      if (!man) unm += length($0) + 1
      prevblank = ($0 ~ /^[[:space:]]*$/)
    }
    END { print unm+0 }' "$PLAN")
  CEILING=$(( UNMANAGED + SL_MAX_BYTES + DR_MAX_BYTES + WQ_MAX_BYTES ))
  if [ "$CEILING" -gt "$PLAN_ALLOWANCE" ]; then
    echo "compact-plan: ⚠⚠ CEILING $CEILING B > plan budget $PLAN_ALLOWANCE B — this compactor CANNOT hold the"
    echo "compact-plan:    plan under budget even when every pass runs perfectly, so a future no-op will be"
    echo "compact-plan:    correct AND useless. unmanaged=${UNMANAGED} (allowance ${UNMANAGED_ALLOWANCE}) +"
    echo "compact-plan:    SL=${SL_MAX_BYTES} + DR=${DR_MAX_BYTES} + WQ=${WQ_MAX_BYTES}. Re-do BUG 5's sum in"
    echo "compact-plan:    this script's header — do NOT raise the budget in context-budget.sh."
    if [ "$UNMANAGED" -gt "$UNMANAGED_ALLOWANCE" ]; then
      echo "compact-plan:    The UNMANAGED prose is what overran ($UNMANAGED > $UNMANAGED_ALLOWANCE): trim a"
      echo "compact-plan:    banner or give a grown section its own pass; shrinking the three caps only defers it."
    fi
  fi
fi

# ===== Final verdict (2026-08-06) — see the EXIT-CODE CONTRACT note above =====
if [ -n "$ABORTED" ]; then
  echo "compact-plan: ⚠⚠ ABORTED pass(es):$ABORTED — the plan was left UNTOUCHED by them, so its orientation"
  echo "compact-plan:    cost is NOT being bounded and will keep growing until this is fixed. Reproduce with"
  echo "compact-plan:    ops/autonomous/tests/prove-compact.sh (health-gate step 'compact-proof')."
  exit 1
fi
exit 0
