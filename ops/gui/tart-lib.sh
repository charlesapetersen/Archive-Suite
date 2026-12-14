# tart-lib.sh — shared Tart/VM helpers + the one per-app table for the GUI lane.
# SOURCE this (`. "$(dirname "$0")/tart-lib.sh"`), never execute it.
#
# WHY THIS FILE EXISTS. On 2026-07-30 the guest-agent race was fixed in ops/autonomous/gui-vm-gate.sh and
# NOT in ops/gui/vm-gui-runner.sh — so the interactive entry point, the one resume-prompt STEP 3.5,
# CLAUDE.md and AGENTS.md all tell a session to use, stayed silently broken in exactly the way the gate had
# just been un-broken. Two copies of the same knowledge is how that happens. Everything both scripts need
# lives here, so a fix cannot land in only one of them.
#
# Works under both `set -euo pipefail` (the runner) and `set -uo pipefail` (the gate) — keep it that way:
# no bare `[ ... ]` as the last statement of a function, no unguarded command substitution on failure.

GUEST_REPO="${GUEST_REPO:-/Volumes/My Shared Files/repo}" # --dir=repo:<suite root>
GUEST_HOME="${GUEST_HOME:-/Users/admin}"                   # the guest's user (admin/admin)

# ---------------------------------------------------------------------------------------------------
# `tart` must be FINDABLE before any of the helpers below mean anything (SUITE_TODO W21.vmgui-path).
# A non-login shell — launchd, `claude -p`, a hook — does not inherit Homebrew's bin dir, so an
# unqualified `tart` is simply "command not found". Every downstream check then reads as *"VM
# 'archive-gui-runner' not found — create it first"*, which is a lie: the VM is present and healthy.
# That misdiagnosis cost three daemon sessions (W23.m14, W23.m15, W23.l4) before it was named.
# It bit only ops/gui/vm-gui-runner.sh because ops/autonomous/gui-vm-gate.sh happened to carry its own
# `export PATH=/opt/homebrew/bin:$PATH` — the exact two-copies-of-one-fact split this file exists to end.
# Resolve it HERE, once, so both scripts inherit it, and keep the two failure modes distinguishable.
# One list, used by BOTH the search and the failure message, so the message can never claim to have
# looked somewhere it didn't.
TART_SEARCH_DIRS="${TART_SEARCH_DIRS:-/opt/homebrew/bin /usr/local/bin $HOME/.local/bin}"
if ! command -v tart >/dev/null 2>&1; then
  for _tart_dir in $TART_SEARCH_DIRS; do
    if [ -x "$_tart_dir/tart" ]; then PATH="$_tart_dir:$PATH"; export PATH; break; fi
  done
  unset _tart_dir
fi

# tart_require — 0 if the `tart` binary is usable; else explain WHY on stderr and return 1. Callers turn
# that into their own kind of fatal (the runner dies, the gate skips), but they must not report it as a
# missing VM. Deliberately says nothing about the VM: it cannot know, since it cannot run `tart list`.
tart_require() {
  command -v tart >/dev/null 2>&1 && return 0
  printf '%s\n' \
    "tart is NOT INSTALLED or not on PATH — this is not the same as the VM being missing." \
    "  looked for it on PATH, then in: $TART_SEARCH_DIRS" \
    "  PATH was: $PATH" \
    "  install:  brew install cirruslabs/cli/tart      (setup: ops/gui/README.md §3)" >&2
  return 1
}

# ---------------------------------------------------------------------------------------------------
# archive_app_field APP FIELD — the single per-app config table for the whole GUI lane.
# Adding an app is one block here, not a fork of either script.
#   spec/proj/scheme/tests : xcodegen spec (host, repo-relative), .xcodeproj (repo-relative), scheme,
#                            comma-separated Xcode test identifiers (the UI bundle plus any VM-only unit proof)
#   dd                     : guest DerivedData (one per app, so they can't clobber each other)
#   appbundle              : built .app inside dd — the sighted lane launches this
#   procname               : `pkill -x` name
#   fixture                : guest scratch fixture dir the UITests XCTSkip without
#   mkfixture              : guest command to BUILD that fixture. Evaluated inside a remote `bash -lc`
#                            with $GR = the repo mount — hence single quotes here: it must expand in
#                            the GUEST, not on the host. Both builders synthesize their own PDFs.
#   launchcmd              : guest command that launches the built app against `$GUEST_FIXTURE_PATH`
#                            (Processor also sets ARCHIVEPROC_HEADLESS here; its no-key state is a hard
#                            requirement, not an inherited-shell assumption)
#   prerun                 : guest command to run before each attempt (blank = none)
# ---------------------------------------------------------------------------------------------------
archive_app_field() {
  case "$1:$2" in
    reader:spec)      echo "ArchiveReader/macOS/project.yml" ;;
    reader:proj)      echo "ArchiveReader/macOS/ArchiveReader.xcodeproj" ;;
    reader:scheme)    echo "ArchiveReader" ;;
    reader:tests)     echo "ArchiveReaderUITests,ArchiveReaderTests/SnapshotTests" ;;
    reader:dd)        echo "$GUEST_HOME/dd-reader" ;;
    reader:appbundle) echo "$GUEST_HOME/dd-reader/Build/Products/Debug/ArchiveReader.app" ;;
    reader:procname)  echo "ArchiveReader" ;;
    reader:fixture)   echo "$GUEST_HOME/Library/Application Support/ArchiveReader/AR-GUI-Fixture" ;;
    reader:mkfixture) echo 'bash "$GR/ArchiveReader/scripts/make-gui-fixture.sh"' ;;
    reader:launchcmd) echo 'open "$GUEST_APP_PATH" --args -ARUITestRootPath "$GUEST_FIXTURE_PATH"' ;;
    reader:prerun)    echo "" ;;

    notes:spec)       echo "ArchiveNotes/macOS/project.yml" ;;
    notes:proj)       echo "ArchiveNotes/macOS/ArchiveNotes.xcodeproj" ;;
    notes:scheme)     echo "ArchiveNotes" ;;
    notes:tests)      echo "ArchiveNotesUITests" ;;
    notes:dd)         echo "$GUEST_HOME/dd-notes" ;;
    notes:appbundle)  echo "$GUEST_HOME/dd-notes/Build/Products/Debug/ArchiveNotes.app" ;;
    notes:procname)   echo "ArchiveNotes" ;;
    notes:fixture)    echo "$GUEST_HOME/Library/Application Support/ArchiveNotes/AN-GUI-Fixture" ;;
    notes:mkfixture)  echo 'bash "$GR/ArchiveNotes/scripts/make-notes-fixture.sh"' ;;
    notes:launchcmd)  echo 'open "$GUEST_APP_PATH" --args -ANUITestStorePath "$GUEST_FIXTURE_PATH"' ;;
    # Notes only: wipe the GUEST app container first. organization.json is loaded ONLY when the
    # container's index DB has no folders, so a container left from a previous run shadows the fixture's
    # folder graph and makes the folder-tree UITests (G7/G8) nondeterministic — the INDEX-DB CAVEAT in
    # make-notes-fixture.sh. This is the VM's throwaway container, never the owner's.
    notes:prerun)     echo 'rm -rf "$HOME/Library/Containers/com.archivelabapp.notebook"' ;;

    processor:spec)       echo "ArchiveProcessor/macOS/project.yml" ;;
    processor:proj)       echo "ArchiveProcessor/macOS/ArchiveProcessor.xcodeproj" ;;
    processor:scheme)     echo "ArchiveProcessor" ;;
    processor:tests)      echo "ArchiveProcessorUITests" ;;
    processor:dd)         echo "$GUEST_HOME/dd-processor" ;;
    processor:appbundle)  echo "$GUEST_HOME/dd-processor/Build/Products/Debug/ArchiveProcessor.app" ;;
    processor:procname)   echo "ArchiveProcessor" ;;
    processor:fixture)    echo "$GUEST_HOME/ArchiveProcessor-GUI-Fixture" ;;
    processor:mkfixture)  echo 'bash "$GR/ArchiveProcessor/scripts/make-gui-fixture.sh"' ;;
    # LaunchServices, unlike a direct executable invocation, activates a SwiftUI scene. Set the
    # headless flag in the guest launch environment first: `open` does not reliably inherit a shell's
    # one-command environment assignment. Remove it once LaunchServices has handed the app its process.
    processor:launchcmd)  echo 'launchctl setenv ARCHIVEPROC_HEADLESS 1; open "$GUEST_APP_PATH" --args -NSTreatUnknownArgumentsAsOpen NO -APUITestMode -APUITestInputDirectory "$GUEST_FIXTURE_PATH/IN" -APUITestOutputDirectory "$GUEST_FIXTURE_PATH/OUT"; sleep 1; launchctl unsetenv ARCHIVEPROC_HEADLESS' ;;
    processor:prerun)     echo "" ;;

    # An unknown app must be a loud error, never a silently empty VM run.
    *) echo "" ;;
  esac
}

archive_app_known() { [ -n "$(archive_app_field "$1" scheme)" ]; }

# archive_xcode_test_args SELECTORS — turn the comma-separated table/override value into safe xcodebuild
# `-only-testing:` arguments. Both VM entry points use this helper so the Reader's VM-only unit snapshot
# proof cannot run interactively but silently disappear from the periodic gate (or vice versa).
archive_xcode_test_args() {
  local selectors="$1" selector
  local -a selected=()
  [ -n "$selectors" ] || return 1
  case "$selectors" in ,*|*,|*,,*) return 1 ;; esac
  IFS=',' read -r -a selected <<< "$selectors"
  for selector in "${selected[@]}"; do
    [ -n "$selector" ] || return 1
    [[ "$selector" == *[![:alnum:]_./-]* ]] && return 1
    printf '%s ' "-only-testing:$selector"
  done
}

# ---------------------------------------------------------------------------------------------------
# tart_wait_agent VM [SECONDS] — block until the Tart Guest Agent answers. 0 = ready, 1 = timed out.
# Sets $TART_AGENT_WAITED to the seconds spent.
#
# THE BUG THIS EXISTS FOR: `tart ip --wait` returns as soon as the guest has NETWORKING, but `tart exec`
# talks over a separate vsock control socket served by the guest agent, which comes up LATER. Calling
# `tart exec` right after the IP appears yields
#     "Failed to connect to the VM using its control socket … is the Tart Guest Agent running?"
# and — because callers tend to `|| true` their execs — every command in the run then no-ops silently.
# That is precisely how the health gate reported a green GUI lane that had run zero tests for two days.
# Never call `tart exec` after a boot without going through this first.
tart_wait_agent() {
  local vm="$1" limit="${2:-240}" waited=0
  TART_AGENT_WAITED=0
  until tart exec "$vm" true >/dev/null 2>&1; do
    if [ "$waited" -ge "$limit" ]; then TART_AGENT_WAITED="$waited"; return 1; fi
    sleep 5
    waited=$(( waited + 5 ))
  done
  TART_AGENT_WAITED="$waited"
  return 0
}

# ---------------------------------------------------------------------------------------------------
# tart_build_fixture VM MKFIXTURE [TAIL_LINES] — rebuild the GUI fixture inside the guest and report the
# GUEST COMMAND's own exit status, never `tart exec`'s.
#   returns 0 — the guest build exited 0
#           1 — the guest build exited non-zero (the code is in $TART_FIXTURE_RC)
#           2 — UNKNOWN: the status could not be read back. That is tart/agent trouble, and it is NOT
#               evidence of a failed build — the caller's fixture-presence probe is the real verdict.
# The tail of the guest's build output is left in $TART_FIXTURE_TAIL in all three cases.
#
# THE BUG THIS EXISTS FOR (SUITE_TODO W26.fixwarn; seen on 2 of the 4 VM runs of 2026-08-09/10). Both
# entry points used to infer the build's fate from `tart exec`'s exit status. tart's control channel fails
# INDEPENDENTLY of the command it carries — observed as `Error: StreamClosed(streamID: …
# HTTP2ErrorCode<0x5 Stream Closed>)` and `Error: internal error (13): transport: SendHeader called
# multiple times` — while the fixture built perfectly both times (right mtime, `IMG_PHOTO — Fixture.jpg`
# present, tagged, and discovered by the tests). So the lane cried *"fixture build reported a failure"*
# over a build that had just succeeded. That is worse than silence: `W26.walk1` de-silenced this step
# precisely so a REAL fixture failure could not hide, and a warning that fires on a healthy run trains the
# next session to read past the one signal it was added to give. It is INTERMITTENT, so a green run is not
# evidence that the transport behaved — which is why the fix is structural rather than a retry.
#
# The fix is to stop asking the transport a question only the guest can answer: the guest records its own
# `$?` to a file, and a second, tiny exec reads it back (a few bytes, not a build's worth of output).
# The RUN-UNIQUE token is load-bearing, not decoration — with a fixed path a previous run's status could
# be read as this one's, turning a cried-wolf warning into a silently-swallowed real failure, which is the
# strictly worse direction to fail in.
TART_FIXTURE_TMP="${TART_FIXTURE_TMP:-/tmp/archive-gui-fixture}"

tart_build_fixture() {
  local vm="$1" mk="$2" lines="${3:-5}" tok raw glog grc
  tok="fixrc-$$-$(date +%s)-${RANDOM:-0}"
  glog="$TART_FIXTURE_TMP/$tok.log"; grc="$TART_FIXTURE_TMP/$tok.rc"
  TART_FIXTURE_TAIL=""; TART_FIXTURE_RC=""
  # `|| true` on purpose: THIS exec's status is the exact thing we have learned not to trust.
  # $GR is assigned in the guest so the mkfixture strings (which keep it unexpanded) resolve there.
  # A SUBSHELL around $mk, not a brace group: a builder that ends in `exit N` would otherwise take the
  # guest shell down with it and the status line below would never be written — i.e. a real failure would
  # arrive as "unknown", which is the one classification that must stay reserved for transport trouble.
  tart exec "$vm" bash -lc "
    mkdir -p '$TART_FIXTURE_TMP'
    GR='$GUEST_REPO'
    ( $mk ) > '$glog' 2>&1
    echo '$tok' \$? > '$grc'
  " >/dev/null 2>&1 || true
  raw="$(tart exec "$vm" bash -lc "cat '$grc' 2>/dev/null" 2>/dev/null || true)"
  TART_FIXTURE_TAIL="$(tart exec "$vm" bash -lc "tail -n $lines '$glog' 2>/dev/null" 2>/dev/null || true)"
  tart exec "$vm" bash -lc "rm -f '$glog' '$grc'" >/dev/null 2>&1 || true
  # Only a line carrying THIS run's token counts; anything else is stale or truncated, i.e. unknown.
  case "$raw" in "$tok "*) TART_FIXTURE_RC="${raw#"$tok" }" ;; *) TART_FIXTURE_RC="" ;; esac
  case "$TART_FIXTURE_RC" in ''|*[!0-9]*) TART_FIXTURE_RC=""; return 2 ;; esac
  if [ "$TART_FIXTURE_RC" = 0 ]; then return 0; fi
  return 1
}

# ---------------------------------------------------------------------------------------------------
# tart_prepare_gui_dd VM APP — retain each app's incremental DerivedData but reclaim disposable test
# result bundles before the next run. The guest image has about 33 GB free, and three independent Xcode
# products plus unbounded `.xcresult` bundles can otherwise fill it across a daemon run. Returning a
# distinct status lets callers make disk/transport trouble an honest SKIP rather than a false test RED.
#
#   0 = the named app's DerivedData is ready for reuse
#   1 = guest storage is below TART_GUI_MIN_FREE_KB (default 6 GiB): do not start a build
#   2 = guest command/transport failed: state is unknown
#
# The only recursive removal is an exact, table-derived `*.xcresult` child of the app's own DD tree;
# compiled products and shared caches stay warm. Call only after tart_wait_agent.
TART_GUI_MIN_FREE_KB="${TART_GUI_MIN_FREE_KB:-6291456}"
tart_prepare_gui_dd() {
  local vm="$1" app="$2" dd output rc=0
  dd="$(archive_app_field "$app" dd)"
  [ -n "$dd" ] || return 2
  output="$(tart exec "$vm" bash -lc "
    set -e
    available=\$(df -Pk '$GUEST_HOME' | awk 'NR == 2 { print \$4 }')
    case \"\$available\" in ''|*[!0-9]*) echo 'storage: could not determine free space'; exit 2 ;; esac
    if [ \"\$available\" -lt '$TART_GUI_MIN_FREE_KB' ]; then
      echo \"storage: only \${available} KiB free (need at least $TART_GUI_MIN_FREE_KB KiB)\"
      exit 1
    fi
    mkdir -p '$dd'
    find '$dd' -mindepth 1 -maxdepth 1 -type d -name '*.xcresult' -prune -exec rm -rf {} +
    echo \"storage: reusing $dd (\${available} KiB free)\"
  " 2>&1)" || rc=$?
  TART_GUI_DD_NOTE="$output"
  case "$rc" in
    0) return 0 ;;
    1) return 1 ;;
    *) return 2 ;;
  esac
}

# ---------------------------------------------------------------------------------------------------
# tart_ensure_display VM — raise the guest's screen to $TART_VM_DISPLAY (default 1920x1200). Returns 0
# when the display now meets the target, 1 when it does not; either way the guest helper's own report is
# left in $TART_DISPLAY_NOTE so the caller can print what ACTUALLY took effect rather than what it asked
# for. Needs the guest agent (tart_wait_agent) first, like every other exec.
#
# THE BUG THIS EXISTS FOR (measured 2026-08-01, W21.vmgui-c). `tart run --no-graphics` attaches no
# display, so the guest's WindowServer boots at **1024×768** no matter what the VM's `Display` field says
# (`tart get` reported 1920x1200 while the guest ran 1024×768). The Notes browser shell needs ~1084 pt of
# width for tree+list+detail, so at 1024 it overflowed its window and ~92 pt was clipped off EACH side —
# the sidebar's Add button landed at x = −19, the editor's raw toggle at x = 1033 — and FOUR
# ArchiveNotesUITests failed as "not hittable" / "seam must be drivable". Those were tracked as product
# bugs for two days. The guest advertises modes up to 3840×2400; nobody had asked for one.
# Lives here, not in either script, for the reason at the top of this file.
tart_ensure_display() {
  local vm="$1" target="${TART_VM_DISPLAY:-1920x1200}" w h rc=0
  w="${target%%x*}"; h="${target##*x}"
  TART_DISPLAY_NOTE="$(tart exec "$vm" bash -lc \
    "swift '$GUEST_REPO/ops/gui/vm-set-display.swift' $w $h" 2>&1)" || rc=1
  return "$rc"
}

# ---------------------------------------------------------------------------------------------------
# tart_kill_app VM APP — terminate any running instance of an app in the guest. Always returns 0: a run
# that had nothing to kill is the normal case, not a failure.
#
# CALL IT BEFORE THE PRERUN, NOT AFTER. The prerun is a container wipe, and wiping a container out from
# under a LIVE app is a different test than starting from a fresh one — this suite's own notes record
# that container state decides outcomes here (the 2026-08-04 two-window cascade in ArchiveNotesUITests).
#
# THE BUG THIS EXISTS FOR (measured 2026-08-10). The guest does NOT boot to an empty desktop. macOS
# LaunchServices keeps a "reopen at login" resume list that survives `tart stop`, so whatever was running
# when the VM last went down comes back ~7 s after boot. On a FRESH boot, before any test had run:
#     358  application.com.archivelabapp.notebook…      <- a stale APP-UNDER-TEST, already running
#     360  VisionReaderGUI   364  VisionOCR   362  TextEdit   359  Terminal
# `notes:prerun` was therefore deleting `~/Library/Containers/com.archivelabapp.notebook` while an instance of
# ArchiveNotes held it open. The sighted lane has always killed first (`run_sighted`); the xcuitest lane
# never did, in either entry point — which is precisely the one-copy-fixed asymmetry this file exists to
# prevent, so the kill lives here and both lanes call it.
tart_kill_app() {
  local vm="$1" app="$2" procname
  procname="$(archive_app_field "$app" procname)"
  [ -n "$procname" ] || return 0
  # `sleep 1` so the port/container is actually released before the caller wipes or relaunches; `true`
  # keeps the exit status clean for the gate's `set -uo pipefail` (pkill exits 1 when nothing matched).
  tart exec "$vm" bash -lc "pkill -x '$procname' 2>/dev/null; sleep 1; true" >/dev/null 2>&1
  return 0
}

# ---------------------------------------------------------------------------------------------------
# tart_clear_panic VM — acknowledge a pending guest kernel panic, so macOS's "Your computer was restarted
# because of a problem" alert is not in front of the app under test. Call it after every boot, once the agent
# answers. Returns 0 nothing pending · 1 a panic was pending and is now cleared · 2 one was pending and could
# not be cleared. TART_PANIC_NOTE says which panic it was (its first line) and where the report went.
#
# THE BUG THIS EXISTS FOR (W49.vm-guest-crash-dialog, measured 2026-11-27). The guest panics now and then
# while it shuts down: "Halt/Restart Timed Out @IOPlatformExpert.cpp:900" on 23, 26 and 27 Nov, each time
# under tart_stop_clean's in-guest `shutdown -h`, the stop W40.vm-macos27 chose because `tart stop` loses
# unflushed writes. Almost every shutdown of this guest stalls (a shutdown_stall report per stop, 56 by
# 27 Nov); a few stall past the kernel's halt timeout. The panic leaves /private/var/db/PanicReporter/
# current.panic, and until someone answers the alert, Diagnostics Reporter raises it again at every boot,
# centred over the app. It failed all four AccessibilityAuditUITests on the contrast of the two texts it
# covered, and Reader's Inspector clicks as "Not hittable" (26 Nov, cleared by hand; ops/gui/README.md).
# The panic is the guest's, not a defect of the app under test, so the report is copied to
# $TART_GUEST_OUT/guest-panics/ for the record, retired where the 26 Nov hand fix put it, and the alert closed.
tart_clear_panic() {
  local vm="$1" raw
  TART_PANIC_NOTE=""
  # The guest half is a file on the repo mount (vm-clear-panic-guest.sh says why).
  raw="$(tart exec "$vm" bash "$GUEST_REPO/ops/gui/vm-clear-panic-guest.sh" "$TART_GUEST_OUT/guest-panics" 2>&1)" || true
  case "$(printf '%s\n' "$raw" | tail -n 1)" in
    NONE) return 0 ;;
    CLEARED*)
      TART_PANIC_NOTE="cleared a pending guest kernel panic ($(printf '%s\n' "$raw" | sed -n 's/^PANIC //p' | tr '\n' ' ' | sed 's/ *$//')); report kept in guest-panics/ and ${raw##*CLEARED }"
      return 1 ;;
    *)
      # Also the path taken when the mounted checkout predates the guest half: then nothing was checked.
      TART_PANIC_NOTE="could not check for or clear a pending guest kernel panic (its alert may cover the app): $(printf '%s' "$raw" | tr '\n' ' ' | cut -c1-300)"
      return 2 ;;
  esac
}

# ---------------------------------------------------------------------------------------------------
# tart_crash_mark VM / tart_crash_harvest VM ART_SUBDIR — the crash and hang harvest (W40.e2).
#
# A crash the test runner does not attribute to a test is invisible to both VM entry points: an app that
# dies AFTER its last assertion (a crash on quit, in a deinit, in a late autosave flush) still ends in
# `** TEST SUCCEEDED **`, and the only trace is a report in the guest's DiagnosticReports that nobody
# reads and the next boot buries. So: drop a run-unique marker file in the guest before the run, and
# afterwards copy every report NEWER than it out to the artifact share.
#
#   tart_crash_mark    — sets TART_CRASH_TOKEN (empty if the marker could not be written; the harvest then
#                        reports UNKNOWN rather than "no crashes", which would be a false green).
#   tart_crash_harvest VM ART_SUBDIR [APP]
#                      — returns 0 none · 1 a SUITE process crashed or hung · 2 unknown (no marker, or the
#                        listing never came back intact — tart's transport, not the guest).
#                        Leaves TART_CRASH_SUITE / TART_CRASH_FOREIGN (newline-separated file names) and
#                        copies every new report to $ART/<ART_SUBDIR>/ via the `out` share.
#
# What FAILS the run: a crash (.ips/.crash) or hang (.hang/.spin) report whose process is one of ours —
# the file name starts with Archive (the three apps and their *UITests-Runner hosts) or xctest. Given APP,
# only THAT app's process name (which also prefixes its <App>UITests-Runner) and xctest are fatal: another
# suite app's report is named but does not fail, because the guest reopens whatever was running at its last
# stop and the gate kills only the app it tests — a stale Notes crashing during a Reader run is not Reader's
# defect (adversarial review, 2026-10-15). Everything else is copied and named but does not fail: the guest also runs Zotero, Spotlight workers and Apple's
# daemons, and a lane that goes red for a crash in mdworker cries wolf. `.diag` resource reports (CPU or
# wakeups over budget) are harvested but never fail: a Debug build under XCUITest trips them for reasons
# that are not defects. Both report directories, user and system, are read: hangs land in the system one.
TART_CRASH_DIRS="${TART_CRASH_DIRS:-\$HOME/Library/Logs/DiagnosticReports /Library/Logs/DiagnosticReports}"
TART_CRASH_SETTLE="${TART_CRASH_SETTLE:-5}"   # seconds for ReportCrash to finish writing the last report
TART_GUEST_OUT="${TART_GUEST_OUT:-/Volumes/My Shared Files/out}"   # the guest's view of --dir=out:

tart_crash_mark() {
  local vm="$1" tok
  tok="crashmark-$$-$(date +%s)-${RANDOM:-0}"
  TART_CRASH_TOKEN=""
  if tart exec "$vm" bash -lc "mkdir -p '$TART_FIXTURE_TMP' && touch '$TART_FIXTURE_TMP/$tok'" >/dev/null 2>&1; then
    TART_CRASH_TOKEN="$tok"
  fi
  return 0
}

# tart_crash_is_suite NAME [APP] — 0 if a report file NAME is a crash/hang of one of our processes (of APP's
# process, or xctest, when APP is given).
tart_crash_is_suite() {
  local name="$1" proc="Archive"
  [ -n "${2:-}" ] && proc="$(archive_app_field "$2" procname)"
  [ -n "$proc" ] || proc="Archive"
  case "$name" in
    *.ips|*.crash|*.hang|*.spin) : ;;
    *) return 1 ;;
  esac
  case "$name" in
    "$proc"*|xctest*) return 0 ;;
  esac
  return 1
}

tart_crash_harvest() {
  local vm="$1" sub="$2" app="${3:-}" raw list f
  TART_CRASH_SUITE=""; TART_CRASH_FOREIGN=""
  [ -n "${TART_CRASH_TOKEN:-}" ] || return 2
  [ -n "$sub" ] || return 2   # never `rm -rf` the share root
  # One exec lists AND copies, and ends with the token, so a listing cut short by the transport is never
  # read as "nothing crashed": only output whose last line is END <token> counts.
  raw="$(tart exec "$vm" bash -lc "
    sleep '$TART_CRASH_SETTLE'
    mark='$TART_FIXTURE_TMP/$TART_CRASH_TOKEN'
    dest='$TART_GUEST_OUT/$sub'
    rm -rf \"\$dest\"
    # No marker means no baseline: find -newer would fail quietly and read as 'no crashes'.
    [ -f \"\$mark\" ] || { echo 'NOMARK $TART_CRASH_TOKEN'; exit 0; }
    for d in $TART_CRASH_DIRS; do
      [ -d \"\$d\" ] || continue
      find \"\$d\" -maxdepth 1 -type f -newer \"\$mark\" 2>/dev/null
    done | while IFS= read -r p; do
      mkdir -p \"\$dest\"
      cp \"\$p\" \"\$dest/\" 2>/dev/null || echo \"UNCOPIED \$p\"
      echo \"REPORT \${p##*/}\"
    done
    rm -f \"\$mark\"
    echo 'END $TART_CRASH_TOKEN'
  " 2>/dev/null || true)"
  [ "$(printf '%s\n' "$raw" | tail -n 1)" = "END $TART_CRASH_TOKEN" ] || return 2
  list="$(printf '%s\n' "$raw" | sed -n 's/^REPORT //p')"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if tart_crash_is_suite "$f" "$app"; then
      TART_CRASH_SUITE="${TART_CRASH_SUITE:+$TART_CRASH_SUITE
}$f"
    else
      TART_CRASH_FOREIGN="${TART_CRASH_FOREIGN:+$TART_CRASH_FOREIGN
}$f"
    fi
  done <<< "$list"
  [ -z "$TART_CRASH_SUITE" ] && return 0
  return 1
}

# ---------------------------------------------------------------------------------------------------
# tart_stop_clean VM [SECONDS] — shut the guest down from inside, then `tart stop` only as the fallback.
#
# W40.vm-macos27 (measured 2026-11-06): on the macOS 27.2 guest with Tart 2.32.1, `tart stop` returns in 0 s —
# the graceful request is not honoured, so it is a hard power-off — and writes the guest had not flushed are
# LOST. A file written seconds before the stop was gone at the next boot; an installed CLI vanished the same
# way. That would silently corrupt state the lanes keep on the guest disk (the reused DerivedData, the
# fixtures). So: `sync`, ask the guest to halt, wait for the VM to report stopped, and only then fall back to
# `tart stop`. Safe to call on a VM that is already stopped or whose agent is down (every step is guarded).
tart_stop_clean() {
  local vm="$1" limit="${2:-60}" waited=0
  if tart exec "$vm" true >/dev/null 2>&1; then
    tart exec "$vm" sync >/dev/null 2>&1 || true
    tart exec "$vm" sudo -n /sbin/shutdown -h now >/dev/null 2>&1 || true
    while [ "$waited" -lt "$limit" ]; do
      tart list --format json 2>/dev/null | python3 -c 'import json,sys; v=[x for x in json.load(sys.stdin) if x["Name"]==sys.argv[1]]; sys.exit(0 if v and not v[0]["Running"] else 1)' "$vm" && return 0
      sleep 2; waited=$(( waited + 2 ))
    done
  fi
  tart stop "$vm" >/dev/null 2>&1 || true
}

# tart_lock_acquire [WAIT_SECONDS] / tart_lock_release — one writer at a time for the shared VM.
#
# There is ONE VM name and ONE artifact dir, and both entry points (the health gate and the interactive
# runner) begin by `tart stop`-ing the VM and truncating $ART/gui-vm-<app>-attempt<n>.log. Two runs at
# once — the daemon's gate plus an agent or the owner, which this repo's own worktree/multi-agent doctrine
# makes routine — therefore kill each other's VM mid-xcodebuild and overwrite the very logs the pass/fail
# decision is read from. The loser sees neither TEST marker and reports "inconclusive", laundering away
# whatever it was about to find. mkdir is the atomic primitive here (no flock on stock macOS).
TART_LOCK_DIR="${TART_LOCK_DIR:-$HOME/.tart-mirror/.vm.lock}"
TART_LOCK_STALE="${TART_LOCK_STALE:-5400}"   # 90 min — longer than any legitimate full run

tart_lock_acquire() {
  local limit="${1:-0}" waited=0 age owner
  mkdir -p "$(dirname "$TART_LOCK_DIR")" 2>/dev/null || true
  while ! mkdir "$TART_LOCK_DIR" 2>/dev/null; do
    # Break a lock left behind by a killed run: its published pid is gone; age alone never evicts a live owner.
    owner="$(cat "$TART_LOCK_DIR/pid" 2>/dev/null || echo '')"
    age=$(( $(date +%s) - $(stat -f %m "$TART_LOCK_DIR" 2>/dev/null || echo 0) ))
    if { [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null; } || { [ -z "$owner" ] && [ "$age" -gt "$TART_LOCK_STALE" ]; }; then
      rm -rf "$TART_LOCK_DIR" 2>/dev/null || true
      continue
    fi
    if [ "$waited" -ge "$limit" ]; then TART_LOCK_OWNER="${owner:-unknown}"; return 1; fi
    sleep 10; waited=$(( waited + 10 ))
  done
  echo $$ > "$TART_LOCK_DIR/pid" 2>/dev/null || true
  TART_LOCK_HELD=1
  return 0
}

tart_lock_release() {
  [ "${TART_LOCK_HELD:-0}" = 1 ] || return 0     # never release a lock we don't hold
  rm -rf "$TART_LOCK_DIR" 2>/dev/null || true
  TART_LOCK_HELD=0
  return 0
}

# ---------------------------------------------------------------------------------------------------
# tart_run_test VM LOG GUEST_CMD [MAXRUN] — run a guest `xcodebuild test` (GUEST_CMD, a `bash -lc` string),
# appending its output to LOG, and END it when it will not end itself (W40.vm-macos27-runtime).
#
# THE BUGS THIS EXISTS FOR (macOS 27.2 guest, 2026-11-11). (a) After "Executed 138 tests" the guest's
# xcodebuild sat 25 min idle in its run loop and never printed its `** TEST … **` marker; SIGINT did nothing,
# SIGTERM ended it. A lane must not be able to hang the gate that way. (b) In the full Notes lane the
# accessibility audits stalled testmanagerd and after ~16 silent minutes the runner lost its channel.
# Three guards, checked every TART_TEST_POLL seconds, each recorded as one `[guard] …` line in LOG:
#   summary — every bundle's top-level `Test Suite 'All tests'|'Selected tests' passed|failed at` line is in LOG
#             (TART_TEST_SUMMARIES of them, default 1: each test bundle's runner prints its own, so a Reader run of
#             two bundles needs both) and LOG has not grown for TART_TEST_GRACE s (default 180). Idle, not elapsed:
#             with -test-iterations the next iteration writes at once, so only a run that is really over trips this.
#   stalled — no summary yet and LOG has not grown for TART_TEST_STALL s (default 1500; a UI test prints a
#             `t = …` line every few seconds while it waits, so 25 silent minutes is a stuck run).
#   maxrun  — MAXRUN seconds elapsed (0/absent = no cap; the gate passes its per-app cap).
# Ending: `pkill -TERM -x xcodebuild` in the guest, up to 30 s for it to go, then the host's `tart exec` (TERM,
# then KILL after 10 s more, so a transport stuck in `tart exec` cannot hang the run either).
# TART_TEST_GUARD is left empty (the build tool ended by itself) or names the guard; the return is the
# `tart exec` status. Read the verdict with tart_test_verdict, not with the status.
TART_TEST_POLL="${TART_TEST_POLL:-10}"
TART_TEST_GRACE="${TART_TEST_GRACE:-180}"
TART_TEST_STALL="${TART_TEST_STALL:-1500}"
TART_TEST_SUMMARY_RE="^Test Suite '(All tests|Selected tests)' (passed|failed) at "
tart_run_test() {
  local vm="$1" log="$2" cmd="$3" maxrun="${4:-0}" pid rc=0 start now size last_size last_grow why="" i
  TART_TEST_GUARD=""
  tart exec "$vm" bash -lc "$cmd" >>"$log" 2>&1 &
  pid=$!
  start="$(date +%s)"; last_grow="$start"; last_size=-1
  while kill -0 "$pid" 2>/dev/null; do
    sleep "$TART_TEST_POLL"
    now="$(date +%s)"
    size="$(stat -f %z "$log" 2>/dev/null || echo 0)"
    if [ "$size" != "$last_size" ]; then last_size="$size"; last_grow="$now"; fi
    if [ "$(grep -cE "$TART_TEST_SUMMARY_RE" "$log" 2>/dev/null)" -ge "${TART_TEST_SUMMARIES:-1}" ]; then
      [ $(( now - last_grow )) -ge "$TART_TEST_GRACE" ] && why=summary
    elif [ $(( now - last_grow )) -ge "$TART_TEST_STALL" ]; then
      why=stalled
    fi
    [ -z "$why" ] && [ "$maxrun" -gt 0 ] 2>/dev/null && [ $(( now - start )) -ge "$maxrun" ] && why=maxrun
    [ -n "$why" ] || continue
    TART_TEST_GUARD="$why"
    printf '[guard] %s: the guest xcodebuild was still running %s s after the log last grew (%s s into the run); ending it with SIGTERM\n' \
      "$why" "$(( now - last_grow ))" "$(( now - start ))" >>"$log"
    tart exec "$vm" bash -lc "pkill -TERM -x xcodebuild; true" >/dev/null 2>&1 || true
    for i in 1 2 3 4 5 6; do kill -0 "$pid" 2>/dev/null || break; sleep 5; done
    kill "$pid" 2>/dev/null || true
    for i in 1 2 3 4 5; do kill -0 "$pid" 2>/dev/null || break; sleep 2; done
    kill -KILL "$pid" 2>/dev/null || true
    break
  done
  wait "$pid" 2>/dev/null || rc=$?
  return "$rc"
}

# tart_test_verdict LOG [SUMMARIES] — print `succeeded`, `failed` or `unknown` for one guest test run.
# xcodebuild's own marker decides when it printed one. When the summary guard had to end the build tool, the
# verdict comes from XCTest's own lines instead — the ones xcodebuild would have turned into the marker — and
# is green only when all SUMMARIES (default 1, one per test bundle) top-level summaries are there and say
# `passed`, each `Executed …` line under them reports 0 failures, no test case failed and the runner never
# restarted after an unexpected exit. A stall or a maxrun end is `unknown`: the run did not finish.
tart_test_verdict() {
  local log="$1" want="${2:-1}" tops bad
  # `test-without-building` (VM_SPLIT's chunks) prints `** TEST EXECUTE SUCCEEDED|FAILED **` instead.
  grep -qE '\*\* TEST (EXECUTE )?FAILED \*\*' "$log" 2>/dev/null && { echo failed; return 0; }
  grep -qE '\*\* TEST (EXECUTE )?SUCCEEDED \*\*' "$log" 2>/dev/null && { echo succeeded; return 0; }
  if grep -q '^\[guard\] summary:' "$log" 2>/dev/null; then
    if grep -qE "^Test Suite '(All tests|Selected tests)' failed at |^Test Case .* failed \(" "$log"; then
      echo failed; return 0
    fi
    tops="$(grep -cE "$TART_TEST_SUMMARY_RE" "$log")"
    # The line after each top-level summary is its `Executed …` line.
    bad="$(grep -A1 -E "$TART_TEST_SUMMARY_RE" "$log" | grep -E '^[[:space:]]+Executed ' | grep -vc ' with 0 failures ' || true)"
    if [ "$tops" -ge "$want" ] && [ "$bad" = 0 ] && ! grep -q 'Restarting after unexpected exit' "$log"; then
      echo succeeded; return 0
    fi
  fi
  echo unknown
}

# tart_selector_bundles SELECTORS — how many test bundles a comma-separated selector list runs (each prints
# its own top-level summary: the count tart_run_test's summary guard and tart_test_verdict wait for).
tart_selector_bundles() {
  printf '%s\n' "$1" | tr ',' '\n' | sed '/^$/d; s#/.*##' | sort -u | wc -l | tr -d ' '
}

# ---------------------------------------------------------------------------------------------------
# tart_enumerate_tests VM PROJ SCHEME DD SELECTORS OUT [MAXRUN] — list the tests SELECTORS (comma-separated) run,
# one Bundle/Class/test per line, sorted, into OUT, from a build already made in DD (`build-for-testing`).
# 0 = listed; 1 = failed, with the reason in $TART_ENUM_NOTE. The raw output stays in OUT.raw.
# Shared by the runner's VM_SPLIT and the gate's chunk (W40.vm-gate-unpause), so the two cannot list differently.
# The list is the scheme's whole test plan whatever -only-testing says (measured 2026-11-12, Xcode 27.2), so it is
# narrowed to the selectors here, and a selector that matches nothing is an error, never a silent drop. Disabled
# tests are not listed, so the chunks run what one run would.
TART_VM_CHUNKS="${TART_VM_CHUNKS:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/vm-chunks.py}"
tart_enumerate_tests() {
  local vm="$1" proj="$2" scheme="$3" dd="$4" selectors="$5" out="$6" maxrun="${7:-900}" args erc=0 sel
  TART_ENUM_NOTE=""
  args="$(archive_xcode_test_args "$selectors")" || { TART_ENUM_NOTE="invalid selector list '$selectors'"; return 1; }
  : > "$out.raw"
  TART_TEST_STALL=600 tart_run_test "$vm" "$out.raw" "xcodebuild test-without-building -project '$GUEST_REPO/$proj' -scheme '$scheme' \
      $args -destination 'platform=macOS' -derivedDataPath '$dd' \
      -enumerate-tests -test-enumeration-style flat -test-enumeration-format text -test-enumeration-output-path - \
      CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO" "$maxrun" || erc=$?
  if [ "$erc" != 0 ] || [ -n "$TART_TEST_GUARD" ]; then
    TART_ENUM_NOTE="test enumeration failed (exit $erc${TART_TEST_GUARD:+, $TART_TEST_GUARD guard}; output: $out.raw)"
    return 1
  fi
  grep -oE '^[[:space:]]*[A-Za-z0-9_]+/[A-Za-z0-9_]+/[A-Za-z0-9_]+' "$out.raw" | tr -d ' \t' > "$out.all" || true
  : > "$out"
  for sel in $(printf '%s' "$selectors" | tr ',' ' '); do
    grep -E "^$sel(/|\$)" "$out.all" >> "$out" \
      || { TART_ENUM_NOTE="the enumeration lists no test for selector $sel (output: $out.raw)"; return 1; }
  done
  sort -u -o "$out" "$out"
  return 0
}

# tart_learned_times CHECKOUT — the per-test times the health gate learns from its own runs (gitignored, kept in the
# PRIMARY checkout's .maintenance/, which a worktree shares). The committed seed is ops/gui/vm-test-times.tsv.
tart_learned_times() {
  local common
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  if [ -n "$common" ]; then echo "$(dirname "$common")/.maintenance/gui-vm-test-times.tsv"; else echo "$1/.maintenance/gui-vm-test-times.tsv"; fi
}

# tart_chunk_selectors CHUNK_LINE — a vm-chunks.py chunk line (space-separated) as a comma-separated selector list.
tart_chunk_selectors() { printf '%s\n' "$1" | tr -s ' ' '\n' | sed '/^$/d' | paste -sd, - ; }

# The kept-guest state (VM_KEEP=1, vm-gui-runner.sh); every entry point that boots or stops the guest clears it.
TART_KEEP_STATE="${VM_KEEP_STATE:-$HOME/.tart-mirror/.vm-keep}"

# ---------------------------------------------------------------------------------------------------
# tart_sampler_start VM OUT [SECONDS] / tart_sampler_stop — sample host and guest load across a run
# (W40.vm-macos27-runtime (1): tell guest degradation from host load). One TSV row per SECONDS (default 60):
#   epoch, host load1, host memory-pressure level (1 normal, 2 warn, 4 critical), guest load1, guest free /
#   compressor-held / swapped-out pages, WindowServer %cpu and RSS (KB), testmanagerd %cpu, the app's RSS (KB).
# Cheap (one `tart exec` a minute). Rows the transport drops are simply missing.
TART_SAMPLER_HELPER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/tart-sampler.py"
tart_sampler_start() {
  local vm="$1" out="$2" every="${3:-60}" proc="${4:-Archive}"
  tart_sampler_stop || return 1
  printf 'epoch\thost_load1\thost_pressure\tguest_load1\tguest_free\tguest_compressor\tguest_swapouts\tws_cpu\tws_rss_kb\ttestmanagerd_cpu\tapp_rss_kb\n' >"$out"
  local sample_loop
  IFS= read -r -d '' sample_loop <<'TART_SAMPLE' || true
    set -euo pipefail
    vm="$1"; out="$2"; every="$3"; proc="$4"
    while :; do
      g="$(tart exec "$vm" bash -c "
        l=\$(sysctl -n vm.loadavg | awk '{print \$2}')
        v=\$(vm_stat | awk '/Pages free/{f=\$3} /occupied by compressor/{c=\$5} /Swapouts/{s=\$2} END{gsub(/\\./,\"\",f);gsub(/\\./,\"\",c);gsub(/\\./,\"\",s);print f\"\\t\"c\"\\t\"s}')
        w=\$(ps -axo pcpu=,rss=,comm= | awk '/WindowServer\$/{print \$1\"\\t\"\$2; exit}')
        t=\$(ps -axo pcpu=,comm= | awk '/testmanagerd\$/{print \$1; exit}')
        a=\$(ps -axo rss=,comm= | awk '/\\/$proc\$/{print \$1; exit}')
        printf '%s\t%s\t%s\t%s\t%s\n' \"\$l\" \"\$v\" \"\${w:-\t}\" \"\$t\" \"\$a\"
      " 2>/dev/null | tail -n 1 2>/dev/null)" || g=""
      [ -n "$g" ] && printf '%s\t%s\t%s\t%s\n' "$(date +%s)" "$(sysctl -n vm.loadavg | awk '{print $2}')" \
        "$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)" "$g" >>"$out"
      sleep "$every"
    done
TART_SAMPLE
  # A separate sampler-only process group, with TERM unblocked before bash/transport/sleep inherit it.
  python3 "$TART_SAMPLER_HELPER" run bash -c "$sample_loop" \
    vm-sampler "$vm" "$out" "$every" "$proc" &
  TART_SAMPLER_PID=$!
  return 0
}
tart_sampler_stop() {
  [ -n "${TART_SAMPLER_PID:-}" ] || return 0
  # Never wait on a live child: the helper verifies ownership, bounds TERM/KILL for its entire group,
  # and proves it has stopped first. A refusal retains the PID and fails, without changing a test log.
  python3 "$TART_SAMPLER_HELPER" stop "$TART_SAMPLER_PID" "$$" || return 1
  wait "$TART_SAMPLER_PID" 2>/dev/null || true
  TART_SAMPLER_PID=""
  return 0
}
