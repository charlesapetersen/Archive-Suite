#!/usr/bin/env bash
# Unattended Android UI test harness for the Archive Capture companion.
# Drives the app on a HEADLESS emulator via adb (no physical phone, no owner intervention) and verifies
# results on the Mac's backup/manifest files. See execution-plans/android-ui-test-harness.md.
#
# Usage:
#   scripts/android-ui-drive.sh boot                 # create (if needed) + boot the headless AVD
#   scripts/android-ui-drive.sh assemble             # build the debug APK only (no emulator needed)
#   scripts/android-ui-drive.sh install              # build (unless APK_PREBUILT=1) + install to the emulator
#   printf '%s\n' "$token" | scripts/android-ui-drive.sh pair <port>  # secret is stdin-only
#   scripts/android-ui-drive.sh flow                 # run a capture/tag/save flow, screenshotting each step
#   printf '%s\n' "$token" | scripts/android-ui-drive.sh all <port>  # boot+install+pair+flow
#   scripts/android-ui-drive.sh shot <name>          # one screenshot
# The Mac side (headless) is launched separately with LIVECAPTURE_AUTOSTART=1 LIVECAPTURE_READYFILE=… .
# Its LAN READY line supplies both the port and the valid high-entropy bearer; `e2e-phone-mac.sh` reads it
# without logging or screenshotting it. The distinct file-relay READY line intentionally stays on `token`.
set -uo pipefail
. "$(dirname "$0")/../../ops/autonomous/heavy-enter.sh"

SDK="${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}"
export ANDROID_HOME="$SDK"
ADB="$(command -v adb || echo "$SDK/platform-tools/adb")"
# Start a long-lived daemon OUTSIDE this command's heavy-lock session (W40.d5, measured 2026-10-21): heavy-run.py
# counts every process in the child's session, and passes its lock descriptor down, as holding the Mac-wide heavy
# lock. A qemu or adb server started here inherited both, so the lock stayed held for as long as the AVD ran and
# every build on the Mac queued behind it (a following `install` deadlocked on it). New session, fds >2 closed.
# An array, not a function: `func … &` forks a bash subshell that stays in-session, holding the lock, as the
# daemon's parent for its whole life; a simple command backgrounded with & execs python (then the daemon) directly.
DETACHED=(python3 -c 'import os, sys; os.setsid(); os.closerange(3, 65536); os.execv(sys.argv[1], sys.argv[1:])')
"${DETACHED[@]}" "$ADB" start-server >/dev/null 2>&1   # before the first adb call below would fork it in-session
# SAFETY: target ONLY the emulator, never a physical phone that may also be attached (a real device
# could be in use). Pin every adb + gradle call to the emulator serial via ANDROID_SERIAL (both honor it).
# Derived best-effort at load; the strict "exactly one emulator" check is ENFORCED LAZILY by
# require_emulator (below) so that `boot` can cold-start the FIRST emulator — the strict check can't run
# before an emulator exists, but every command that touches a RUNNING emulator still refuses unless one
# is isolated.
EMU_SERIAL="${EMU_SERIAL:-$("$ADB" devices | awk '/^emulator-/{print $1}')}"
[ -n "$EMU_SERIAL" ] && export ANDROID_SERIAL="$EMU_SERIAL"
VALIDATED_EMU_SERIAL=""
EMULATOR="$SDK/emulator/emulator"
AVDMANAGER="$SDK/cmdline-tools/latest/bin/avdmanager"
SDKMANAGER="$SDK/cmdline-tools/latest/bin/sdkmanager"
AVD="${AVD:-ap_test36}"
SYSIMG="${SYSIMG:-system-images;android-36;google_apis;arm64-v8a}"
PKG="com.archivelabapp.capture"
# The installed package and the Kotlin namespace differ.
ACT="$PKG/com.archiveprocessor.capture.MainActivity"
MACHOST="10.0.2.2"                 # emulator's alias for the Mac host loopback (Wi-Fi mode)
OUT="${OUT:-/tmp/ap-ui-shots}"; mkdir -p "$OUT"
HERE="$(cd "$(dirname "$0")/.." && pwd)"   # the Android project root (…/ArchiveCapture)
APPDIR="$HERE/ArchiveCapture"
UI_XML="/data/local/tmp/archive-processor-ui.xml"

log(){ printf '\033[36m[harness]\033[0m %s\n' "$*"; }
die(){ printf '\033[31m[harness] FAIL:\033[0m %s\n' "$*" >&2; exit 1; }

# Enforce the SAFETY invariant lazily: exactly one emulator attached, pinned via ANDROID_SERIAL, never a
# physical phone. Called by every command that drives a RUNNING emulator (NOT by `boot`, which creates it).
require_emulator(){
  EMU_SERIAL="$("$ADB" devices | awk '/^emulator-/{print $1}')"
  [ -n "$EMU_SERIAL" ] || die "no emulator found (adb devices shows nothing matching emulator-*) — run 'boot' first"
  [ "$(printf '%s\n' "$EMU_SERIAL" | grep -c .)" -eq 1 ] || die "multiple emulators: $EMU_SERIAL — set EMU_SERIAL=… explicitly"
  if [ -n "${E2E_CHAOS_EMULATOR_PID:-}" ]; then
    [[ "$E2E_CHAOS_EMULATOR_PID" =~ ^[1-9][0-9]*$ ]] &&
      [ "$EMU_SERIAL" = emulator-5584 ] &&
      /usr/sbin/lsof -nP -a -p "$E2E_CHAOS_EMULATOR_PID" -iTCP:5584 -sTCP:LISTEN >/dev/null ||
      die "could not verify ownership of the capture chaos emulator"
  fi
  [ -z "${E2E_ANDROID_RELEASE_APK:-}" ] || require_release_emulator
  VALIDATED_EMU_SERIAL="$EMU_SERIAL"
  export ANDROID_SERIAL="$EMU_SERIAL"
  # Clear both the old shipped driver's /sdcard artifact and this revision's interrupted temp, if any.
  "$ADB" shell rm -f /sdcard/ui.xml "$UI_XML" >/dev/null 2>&1 || true; }

# --- UI observation / driving --------------------------------------------------------------------
cleanup_ui_dump(){
  # Never let an EXIT path fall back to adb's implicit target: that could be a physical phone if boot or
  # emulator validation failed. Only a serial established by require_emulator() is eligible for cleanup.
  case "$VALIDATED_EMU_SERIAL" in emulator-*) ;; *) return 0;; esac
  "$ADB" -s "$VALIDATED_EMU_SERIAL" shell rm -f "$UI_XML" >/dev/null 2>&1 || true
}
trap cleanup_ui_dump EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
dump(){
  "$ADB" shell uiautomator dump "$UI_XML" >/dev/null 2>&1 || { cleanup_ui_dump; return 1; }
  "$ADB" shell cat "$UI_XML" 2>/dev/null
  local rc=$?
  cleanup_ui_dump
  return "$rc"
}

# center_of "<label>" : print "X Y" of the node whose text or content-desc EQUALS the label (first match).
center_of(){ dump | python3 -c '
import sys,re
target=sys.argv[1]; xml=sys.stdin.read()
for m in re.finditer(r"<node[^>]*>", xml):
    tag=m.group(0)
    def a(n):
        mm=re.search(n+r"=\"([^\"]*)\"", tag); return mm.group(1) if mm else ""
    if a("text")==target or a("content-desc")==target:
        b=re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", tag)
        if b:
            x1,y1,x2,y2=map(int,b.groups()); print((x1+x2)//2,(y1+y2)//2); sys.exit(0)
sys.exit(1)' "$1"; }

# center_of_last "<label>" : print "X Y" of the LAST matching node (prefers foreground dialog over background activity).
center_of_last(){ dump | python3 -c '
import sys,re
target=sys.argv[1]; xml=sys.stdin.read()
last=None
for m in re.finditer(r"<node[^>]*>", xml):
    tag=m.group(0)
    def a(n):
        mm=re.search(n+r"=\"([^\"]*)\"", tag); return mm.group(1) if mm else ""
    if a("text")==target or a("content-desc")==target:
        b=re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", tag)
        if b:
            x1,y1,x2,y2=map(int,b.groups()); last=((x1+x2)//2,(y1+y2)//2)
if last is not None:
    print(last[0], last[1]); sys.exit(0)
sys.exit(1)' "$1"; }

tap_text(){
  local xy="" attempt
  for attempt in 1 2 3 4; do
    if xy=$(center_of "$1"); then break; fi
    sleep 1
  done
  [ -n "$xy" ] || die "element not found: $1"
  log "tap '$1' @ $xy"; "$ADB" shell input tap $xy; sleep 1
}
tap_text_last(){ local xy; xy=$(center_of_last "$1") || die "element not found: $1"; log "tap(last) '$1' @ $xy"; "$ADB" shell input tap $xy; sleep 1; }
# Tap if present; skip (don't fail) if absent — for conditional controls (e.g. "Save to phone" only shows
# while items are still un-sent on the phone).
tap_text_opt(){ local xy; xy=$(center_of "$1") && { log "tap '$1' @ $xy"; "$ADB" shell input tap $xy; sleep 1; } || log "skip '$1' (not shown — nothing pending)"; }
type_into(){ local xy; xy=$(center_of "$1") || die "field not found: $1"; "$ADB" shell input tap $xy; sleep 0.5; "$ADB" shell input text "$2"; sleep 0.3; }
# The current LAN bearer is persistent and high-entropy. Receive it through the driver's stdin and feed it
# to the emulator shell through stdin too, so it never appears in either bash's or adb's process arguments.
validate_lan_token(){
  [ "${#1}" -ge 32 ] || die "LAN token must be a production-length bearer"
  case "$1" in *[!ABCDEFGHJKMNPQRSTUVWXYZ23456789]*) die "LAN token has invalid characters";; esac
}
type_secret_into(){ local x y; read -r x y < <(center_of "$1") || die "field not found: $1"; "$ADB" shell input tap "$x" "$y"; sleep 0.5; printf 'input text %s\n' "$2" | "$ADB" shell >/dev/null 2>&1; sleep 0.3; }
# Dismiss the soft IME IF its window is actually visible. On API 34 the hw-keyboard config suppresses it
# (no-op here), but on API 36 Gboard shows anyway and covers on-screen buttons (e.g. Connect).
# `input_method`'s mInputShown is not the window truth, and KEYCODE_ESCAPE does not dismiss API-36 Gboard.
# Gate BACK on WindowManager's real visibility so it closes the IME without ever navigating when no IME is
# on screen, then wait for the transition instead of racing Compose's relayout.
ime_is_visible(){ "$ADB" shell dumpsys window 2>/dev/null | grep -E 'mIsImeShowing=true|mImeShowing=true' >/dev/null; }
hide_ime(){
  ime_is_visible || return 0
  "$ADB" shell input keyevent 4 >/dev/null 2>&1
  for _ in $(seq 1 20); do ime_is_visible || return 0; sleep 0.1; done
  die "soft keyboard did not dismiss"
}
shot(){ local n="${1:-shot}"; "$ADB" exec-out screencap -p > "$OUT/$n.png" 2>/dev/null && log "screenshot → $OUT/$n.png"; }

# Tap the (unlabeled) shutter: the middle of the Box…Folder row.
tap_shutter(){ local bx by fx fy; read bx by < <(center_of "Box") || die "no Box btn"; read fx fy < <(center_of "Folder") || die "no Folder btn"; log "tap shutter @ $(((bx+fx)/2)) $by"; "$ADB" shell input tap $(((bx+fx)/2)) "$by"; sleep 1; }

# --- Lifecycle -----------------------------------------------------------------------------------
ensure_avd(){ [ -x "$EMULATOR" ] || die "emulator not installed — run: sdkmanager --install emulator '$SYSIMG'"
  "$AVDMANAGER" list avd 2>/dev/null | grep -q "Name: $AVD" || { log "creating AVD $AVD"; echo no | "$AVDMANAGER" create avd -n "$AVD" -k "$SYSIMG" -d pixel_6 || die "avd create failed"; }
  # Force a HARDWARE keyboard so the soft IME never pops (it would cover the Host/Port/Token fields and make
  # field taps miss). Without this, scripted text entry collapses all fields into the first one.
  local cfg="$HOME/.android/avd/$AVD.avd/config.ini"
  if [ -f "$cfg" ] && ! grep -qi '^hw.keyboard=yes' "$cfg"; then
    grep -qi '^hw.keyboard=' "$cfg" && sed -i '' 's/^hw.keyboard=.*/hw.keyboard=yes/' "$cfg" || printf 'hw.keyboard=yes\n' >> "$cfg"
    log "set hw.keyboard=yes in $cfg"
  fi; }
boot(){
  # EMU_MEMORY (MB) overrides the AVD's hw.ramSize for this boot only; vm-gui-runner.sh's live-capture lane sets it so
  # the AVD fits beside the macOS guest under the heavy lock's limit (W40.fix-livecapture-journey-memory).
  local mem=(); [ -n "${EMU_MEMORY:-}" ] && mem=(-memory "$EMU_MEMORY")
  local camera=virtualscene emulator_log=/tmp/ap-emu.log
  if [ -n "${E2E_ANDROID_RELEASE_APK:-}" ]; then
    [ -z "$EMU_SERIAL" ] || die "stop the running emulator before the isolated Release run"
    [ -f "$E2E_CAMERA_FRAME" ] || die "Release camera fixture missing"
    camera="imagefile:$E2E_CAMERA_FRAME"
    emulator_log="$OUT/../emulator.log"
    if /usr/sbin/lsof -nP -iTCP:5584 -iTCP:5585 -sTCP:LISTEN >/dev/null; then
      die "the isolated Release emulator ports 5584–5585 are busy"
    fi
    mem+=(-read-only -port 5584)
  else
    ensure_avd
  fi
  log "booting headless emulator $AVD${EMU_MEMORY:+ (RAM ${EMU_MEMORY} MB)}"; "${DETACHED[@]}" "$EMULATOR" -avd "$AVD" ${mem[@]+"${mem[@]}"} -no-window -no-audio -no-boot-anim -no-snapshot -camera-back "$camera" -gpu swiftshader_indirect >"$emulator_log" 2>&1 &
  if [ -n "${E2E_ANDROID_RELEASE_APK:-}" ]; then
    printf '%s\n' "$!" > "$OUT/../release-emulator"
  fi
  # Wait for an emulator-* serial specifically (adb wait-for-device returns immediately if a physical
  # device is already connected, causing require_emulator to fail before the emulator registers).
  log "waiting for emulator to register with adb…"
  for _ in $(seq 1 120); do
    "$ADB" devices 2>/dev/null | grep -q '^emulator-' && break; sleep 1
  done
  require_emulator   # emulator now exists → pin ANDROID_SERIAL for the calls below
  log "waiting for boot…"
  for _ in $(seq 1 120); do
    [ "$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && break
    sleep 2
  done
  [ "$("$ADB" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] || die "boot did not complete"
  "$ADB" shell input keyevent 82 >/dev/null 2>&1                    # dismiss the keyguard
  "$ADB" shell settings put secure show_ime_with_hard_keyboard 0 >/dev/null 2>&1  # never pop the soft IME (would cover buttons)
  log "booted."; }
# The companion's debug APK. No daemon: it would outlive this command holding the heavy lock (see DETACHED). The
# Kotlin compiler runs inside Gradle's JVM, not as its own daemon, which would otherwise stay up for hours after the
# build and add its heap to the job's memory (W40.fix-livecapture-journey-memory, measured 2026-11-27).
assemble(){ [ -f "$APPDIR/local.properties" ] || echo "sdk.dir=$SDK" > "$APPDIR/local.properties"
  ( cd "$APPDIR" && ./gradlew --no-daemon -Pkotlin.compiler.execution.strategy=in-process :app:assembleDebug ) || die "assemble failed"; }
install(){ [ -f "$APPDIR/local.properties" ] || echo "sdk.dir=$SDK" > "$APPDIR/local.properties"
  # Build the APK, then install to the EMULATOR ONLY with an explicit -s serial. NOT `gradle installDebug`,
  # which can push to every attached device (incl. a physical phone in use). adb -s can only hit the emulator.
  # APK_PREBUILT=1: the caller ran `assemble` before anything else was up (vm-gui-runner.sh's live-capture lane), so
  # no Gradle JVM runs here beside the guest and the AVD (W40.fix-livecapture-journey-memory).
  [ "${APK_PREBUILT:-0}" = 1 ] || assemble
  local apk="$APPDIR/app/build/outputs/apk/debug/app-debug.apk"; [ -f "$apk" ] || die "APK not found: $apk"
  "$ADB" -s "$EMU_SERIAL" install -r "$apk" || die "install to $EMU_SERIAL failed"
  # Clear app data so every run starts at the CONNECT screen (deterministic pairing). `install -r` keeps
  # data, so a saved endpoint from a prior run would launch straight to the capture screen and the pairing
  # taps would miss. (pm clear also revokes CAMERA — re-granted next; pair() re-grants too.)
  "$ADB" -s "$EMU_SERIAL" shell pm clear "$PKG" >/dev/null 2>&1 || true
  "$ADB" -s "$EMU_SERIAL" shell pm grant "$PKG" android.permission.CAMERA >/dev/null 2>&1 || true; }

release_emulator_pid(){
  local pid
  read -r pid < "$OUT/../release-emulator" || return 1
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  printf '%s\n' "$pid"
}

owned_release_emulator(){
  local cmd
  cmd="$(ps -ww -p "$1" -o command=)" || return 1
  [[ "$cmd" == *"$SDK/emulator/"* && "$cmd" == *"imagefile:$E2E_CAMERA_FRAME"* ]]
}

require_release_emulator(){
  local pid
  [ "$EMU_SERIAL" = emulator-5584 ] &&
    pid="$(release_emulator_pid)" && owned_release_emulator "$pid" &&
    /usr/sbin/lsof -nP -a -p "$pid" -iTCP:5584 -sTCP:LISTEN >/dev/null ||
    die "could not verify ownership of the isolated Release emulator"
}

release_stop(){
  local pid
  [ -f "$OUT/../release-emulator" ] || return 0
  pid="$(release_emulator_pid)" || die "invalid Release emulator PID"
  if kill -0 "$pid" 2>/dev/null; then
    owned_release_emulator "$pid" || die "cannot verify Release emulator ownership for teardown"
    kill -TERM "$pid" || die "could not stop the Release emulator"
    for _ in $(seq 1 50); do
      owned_release_emulator "$pid" || break
      sleep 0.2
    done
    owned_release_emulator "$pid" && die "Release emulator did not stop"
  fi
  rm -f "$OUT/../release-emulator"
}

release_install(){
  # A Debug build in the base AVD has a different certificate. This uninstall affects only the
  # new read-only emulator's disposable writable overlay.
  if "$ADB" shell pm path "$PKG" | grep -q '^package:'; then
    "$ADB" uninstall "$PKG" || die "could not remove the APK from the disposable emulator"
  fi
  "$ADB" install "$E2E_ANDROID_RELEASE_APK" || die "Release APK install failed"
  "$ADB" shell pm grant "$PKG" android.permission.CAMERA || die "camera permission grant failed"
}

launch(){ "$ADB" shell am start -n "$ACT" >/dev/null 2>&1; sleep 2; }

release_launch(){
  local result
  result="$("$ADB" shell am start -W -n "$ACT")" || die "could not launch Archive Capture"
  [[ "$result" == *"Status: ok"* ]] || die "Archive Capture launch did not report success"
}

wait_for_label(){
  local label="$1"
  for _ in $(seq 1 12); do
    center_of "$label" >/dev/null && return
  done
  shot release-timeout || true
  "$ADB" logcat -b crash -d > "$OUT/../phone-crash.log"
  die "element did not appear: $label"
}

release_flow(){
  local port="$1" route="$2" mode="Wi-Fi (same network)"
  if [ "$route" = usb ]; then
    mode="Wired with USB debugging"
    "$ADB" reverse "tcp:$port" "tcp:$port" || die "adb reverse failed"
  fi
  release_launch
  wait_for_label "$mode"
  tap_text "$mode"
  wait_for_label "Box"
  log "Release QR scan connected over $route"
  shot 05-connected || die "connected screenshot failed"
  if [ "$route" = usb ]; then
    "$ADB" reverse --remove "tcp:$port" || die "could not interrupt the USB route"
  else
    "$ADB" shell am force-stop "$PKG" || die "force-stop failed"
    release_launch
    wait_for_label "Box"
    log "Saved Wi-Fi pairing reopened without a new scan"
  fi
  tap_shutter
  shot doc1-captured || die "capture screenshot failed"
  if [ "$route" = usb ]; then
    wait_for_label "Retry"
    "$ADB" shell am force-stop "$PKG" || die "force-stop failed"
    release_launch
    wait_for_label "Save to phone"
    shot doc1-restored || die "restored queue screenshot failed"
    log "Unsent capture survived a force-stop and relaunch"
    "$ADB" reverse "tcp:$port" "tcp:$port" || die "could not restore the USB route"
  fi
  tap_text "End segment"
  tap_text "Skip (tag on Mac)"
}

release_check(){
  local crashes
  crashes="$("$ADB" logcat -b crash -d)" || die "could not read emulator crash log"
  [[ "$crashes" != *"$PKG"* ]] || die "Archive Capture crashed during the Release run"
}

pair(){ local port="$1" route="${2:-wifi}" token="${PAIR_TOKEN:-}" connect_x connect_y
  [ -n "$token" ] || IFS= read -r token || die "LAN token missing on stdin"
  validate_lan_token "$token"
  "$ADB" shell pm grant "$PKG" android.permission.CAMERA >/dev/null 2>&1 || true  # pm clear revokes it; the Wi-Fi screen requests it
  launch; shot 01-launch
  if [ "$route" = cable ]; then
    tap_text "Wired with USB debugging"
  else
    tap_text "Wi-Fi (same network)"
  fi
  shot 02-mode
  tap_text "Enter manually instead"; shot 03-manual
  # Resolve the button BEFORE the persistent bearer enters the plain-text field. Keep the secret-bearing
  # form out of later accessibility queries; `dump` removes its private device temp immediately + on exit.
  read -r connect_x connect_y < <(center_of "Connect") || die "element not found before pairing: Connect"
  [ "$route" = cable ] || type_into "Host" "$MACHOST"
  type_into "Port" "$port"; type_secret_into "Token" "$token"
  # Never screenshot the filled form: a real run contains the Mac's long-lived LAN bearer here.
  hide_ime                                    # API 36: Gboard covers the Connect button — dismiss it first
  log "tap 'Connect' @ $connect_x $connect_y"; "$ADB" shell input tap "$connect_x" "$connect_y"; sleep 3
  # Prove pairing reached the capture screen BEFORE taking a screenshot. On 401/network failure the plain
  # form still contains the bearer; never preserve that screen, and clear the companion's saved form state.
  if ! center_of "Box" >/dev/null; then
    "$ADB" shell pm clear "$PKG" >/dev/null 2>&1 || true
    die "pairing did not reach the capture screen"
  fi
  shot 05-connected; }

# A throwaway "fake Mac receiver": returns 200 to every route so the app pairs + thinks uploads succeed,
# exercising the WHOLE UI (incl. the CaptureScreen) with NO real Mac app — fully unattended, no Mac-GUI
# contention. Run it in the background on a port that is NOT the real 48627, e.g.:  scripts/…-drive.sh stub &
# then:  printf '%s\n' AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA | … pair 48628. (For real end-to-end verification,
# pair to the real Mac and check
# its backup/manifest files.)
stub(){ local port="${1:-48628}"; log "stub (fake Mac receiver) on 127.0.0.1:$port — emulator reaches it at 10.0.2.2:$port"
  exec python3 - "$port" <<'PY'
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def _ok(self):
        self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers()
        self.wfile.write(b'{"ok":true,"app":"ArchiveProcessor"}')
    def do_GET(self): self._ok()
    def do_POST(self):
        n=int(self.headers.get('Content-Length',0) or 0)
        if n: self.rfile.read(n)
        self._ok()
    def log_message(self,*a): sys.stderr.write("STUB %s %s\n"%(self.command,self.path)); sys.stderr.flush()
HTTPServer(('127.0.0.1', int(sys.argv[1])), H).serve_forever()
PY
}

# NOTE: `adb screencap` does NOT composite Compose's ModalBottomSheet popup, so the tag-sheet step's PNG
# shows the capture screen behind it — but `uiautomator` DOES see the sheet, so tapping its buttons by text
# works (the flow's "Skip (tag on Mac)" tap fires POST /segment/complete). Assert sheet steps via traffic /
# uiautomator, not the screenshot.
flow(){ log "capture flow"
  tap_text_opt "Save to phone"; shot 05b-save-before   # backup control (shown while pages are still un-sent)
  tap_shutter; tap_shutter; shot 06-two-pages      # 2-page document
  tap_text "End segment"; sleep 2; shot 07-tagsheet   # settle so the tag sheet renders before the shot
  tap_text "Skip (tag on Mac)"; sleep 1; shot 08-after-skip   # ends + sends the segment (→ POST /segment/complete)
  tap_text "Box"; sleep 1; shot 09-box              # a box marker (→ POST /photo)
  tap_text_opt "Save to phone"; shot 10-save; }     # hidden once everything has drained to the Mac

# --- Deterministic capture inject (real phone<->Mac E2E; see e2e-phone-mac.sh) --------------------
# Stage a known document image where the DEBUG-only capture-inject seam picks it up as the next shot
# (files/test_inject.jpg). Requires a DEBUG build (release strips the seam). One tap consumes one image.
inject(){ local fx="$1"; [ -f "$fx" ] || die "inject fixture not found: $fx"
  "$ADB" push "$fx" /data/local/tmp/inject.jpg >/dev/null || die "adb push failed: $fx"
  "$ADB" shell run-as "$PKG" cp /data/local/tmp/inject.jpg files/test_inject.jpg || die "inject cp failed (needs debug build + run-as)"; }

# Drive the REAL capture flow for each doc in a ground_truth.json: inject it as the next shot, capture it
# as a single-page document segment, End segment, then Skip (tags applied by the Mac's LLM). Called by
# e2e-phone-mac.sh AFTER pairing to the REAL Mac; the Mac auto-skips/finalizes and asserts the round-trip.
inject_flow(){ local fixdir="$1" gt="$2" i=0
  # Read the doc list on FD 3, NOT stdin: `adb shell` in the loop body forwards stdin to the device until
  # EOF, so a plain `while read … < <(…)` would let the first adb call swallow the remaining doc lines and
  # the loop would run only once. FD 3 keeps the list out of adb's reach.
  while IFS= read -r f <&3; do
    i=$((i+1)); log "e2e doc $i: inject $f + capture"
    inject "$fixdir/$f"
    tap_shutter; shot "doc$i-captured"
    tap_text "End segment"; sleep 2; shot "doc$i-tagsheet"
    tap_text_opt "Skip (tag on Mac)"; sleep 1
  done 3< <(python3 -c 'import json,sys
for d in json.load(open(sys.argv[1])): print(d["file"])' "$gt")
  tap_text_opt "Save to phone"; shot "zz-drained"; }

case "${1:-all}" in
  boot) boot;;
  assemble) assemble;;
  install) require_emulator
           if [ -n "${E2E_ANDROID_RELEASE_APK:-}" ]; then release_install; else install; fi;;
  release-flow) require_emulator; release_flow "$2" "$3";;
  release-check) require_emulator; release_check;;
  release-stop) release_stop;;
  pair) IFS= read -r PAIR_TOKEN || die "LAN token missing on stdin"; validate_lan_token "$PAIR_TOKEN"
        require_emulator; pair "$2"; unset PAIR_TOKEN;;
  switch-to-cable) IFS= read -r PAIR_TOKEN || die "LAN token missing on stdin"; validate_lan_token "$PAIR_TOKEN"
        require_emulator
        for _ in 1 2 3; do
          tap_text "Re-pair with a Mac"
          center_of "Re-pair with a Mac?" >/dev/null && break
          sleep 1
        done
        center_of "Re-pair with a Mac?" >/dev/null || die "element not found: Re-pair with a Mac?"
        tap_text_last "Re-pair"
        "$ADB" -s "$EMU_SERIAL" reverse "tcp:$2" "tcp:$2" || die "scratch cable tunnel failed"
        pair "$2" cable; unset PAIR_TOKEN;;
  flow) require_emulator; flow;;
  inject) require_emulator; inject "$2";;
  capture-one) require_emulator; inject "$2"; tap_shutter;;
  end-segment) require_emulator; tap_text "End segment"; tap_text "Skip (tag on Mac)";;
  view-state) require_emulator; dump;;
  inject-flow) require_emulator; inject_flow "$2" "$3";;
  shot) require_emulator; shot "${2:-shot}";;
  stub) stub "${2:-48628}";;
  all) IFS= read -r PAIR_TOKEN || die "LAN token missing on stdin"; validate_lan_token "$PAIR_TOKEN"
       boot; require_emulator; install; pair "${2:?port}"; unset PAIR_TOKEN
       flow; log "done — screenshots in $OUT";;
  *) die "unknown cmd: $1";;
esac
