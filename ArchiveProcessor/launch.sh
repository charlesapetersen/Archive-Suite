#!/bin/bash
# launch.sh — Launch the Archive Processor macOS app.
#
# Always gets you the CURRENT build in front:
#   • builds first if the selected build is missing or older than the sources;
#   • relaunches if a stale instance or another build is running;
#   • if the up-to-date build is already running, just brings it to the front.
#
# Usage: ./launch.sh [--release]   (defaults to Debug; run from anywhere)
set -uo pipefail
cd -P "$(dirname "$0")" || exit 1

CONFIG="Debug"
DERIVED="./build/DD"
case "${1:-}" in
  --release) CONFIG="Release"; DERIVED="./build/DD-Release" ;;
  "") ;;
  *) echo "Usage: $0 [--release]" >&2; exit 2 ;;
esac
if [ "$#" -gt 1 ]; then
  echo "Usage: $0 [--release]" >&2
  exit 2
fi

APPDIR="macOS"
APP="$APPDIR/${DERIVED#./}/Build/Products/$CONFIG/ArchiveProcessor.app"
EXE="$APP/Contents/MacOS/ArchiveProcessor"
BUILD_LOG="$APPDIR/build/launch-$CONFIG.log"
BUILD_INCOMPLETE="$BUILD_LOG.incomplete"

# Up to date = the built executable exists and is newer than every source input.
need_build=1
if [ ! -e "$BUILD_INCOMPLETE" ] && [ -x "$EXE" ] && [ -z "$(find "$APPDIR/Sources" "$APPDIR/project.yml" \
      ../packages/ArchiveCore/Sources ../packages/ArchiveCore/Package.swift \
      ../packages/VisionOCRKit/Sources ../packages/VisionOCRKit/Package.swift \
      ../packages/UITestSupport/{App,Shared} -newer "$EXE" 2>/dev/null | head -1)" ]; then
  need_build=0
fi

if [ "$need_build" = 1 ]; then
  echo "→ $CONFIG build is missing or out of date — building…"
  mkdir -p "$(dirname "$BUILD_LOG")" || exit 1
  # Xcode can leave an executable behind even when a later build step fails.
  touch "$BUILD_INCOMPLETE" || exit 1
  if ! ( cd "$APPDIR" \
      && xcodegen generate >/dev/null 2>&1 \
      && xcodebuild -scheme ArchiveProcessor -configuration "$CONFIG" -derivedDataPath "$DERIVED" build ) \
    >"$BUILD_LOG" 2>&1; then
    echo "✗ BUILD FAILED — last lines of $BUILD_LOG:"
    tail -25 "$BUILD_LOG"
    exit 1
  fi
  rm "$BUILD_INCOMPLETE" || exit 1
  echo "✓ Build succeeded."
else
  echo "✓ $CONFIG build is up to date."
fi

# Relaunch after rebuilding, or when the running instance is older or from another build path.
pid=$(pgrep -x ArchiveProcessor | head -1)
relaunch=$need_build
if [ "$relaunch" = 0 ] && [ -n "${pid:-}" ]; then
  exe_mtime=$(stat -f %m "$EXE" 2>/dev/null || echo 0)
  proc_start=$(date -j -f "%a %b %e %T %Y" "$(ps -o lstart= -p "$pid" 2>/dev/null)" +%s 2>/dev/null || echo 0)
  [ "$proc_start" -gt 0 ] && [ "$exe_mtime" -gt "$proc_start" ] && relaunch=1
  case "$(ps -ww -o command= -p "$pid" 2>/dev/null)" in
    "$PWD/$EXE"|"$PWD/$EXE "*) ;;
    *) relaunch=1 ;;
  esac
fi

if [ -n "${pid:-}" ] && [ "$relaunch" = 0 ]; then
  osascript -e 'tell application "System Events" to set frontmost of (first process whose name is "ArchiveProcessor") to true' 2>/dev/null
  echo "✓ Already running the current build — brought to the front."
else
  if [ -n "${pid:-}" ]; then
    # Let the app finish its normal quit before opening a build with the same bundle ID.
    osascript -e 'with timeout of 10 seconds' -e 'tell application id "com.archiveprocessor.app" to quit' -e 'end timeout' || exit 1
    for ((attempt = 0; attempt < 20; attempt++)); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.5
    done
    if kill -0 "$pid" 2>/dev/null; then
      echo "✗ Archive Processor is still running. Quit it and run the launcher again." >&2
      exit 1
    fi
  fi
  # Stable code signature so the macOS Keychain "Always Allow" for the API key persists across rebuilds.
  # Ad-hoc rebuilds each get a NEW identity → the Keychain re-prompts every build (blocks unattended runs);
  # re-signing with the stable local dev cert (ops/autonomous/ensure-signing.sh) gives one persistent
  # Designated Requirement. No-op + non-fatal if the cert is absent (falls back to ad-hoc = prior behavior).
  # --preserve-metadata keeps the sandbox/network entitlements + flags intact (verified: identical after).
  DEV_CERT="Archive Suite Dev"
  if [ "$CONFIG" = "Debug" ] && security find-identity -p codesigning 2>/dev/null | grep -q "$DEV_CERT"; then
    if codesign --force --preserve-metadata=entitlements,requirements,flags,runtime --sign "$DEV_CERT" "$APP" >/dev/null 2>&1; then
      echo "✓ Re-signed with stable dev identity ($DEV_CERT) — each provider's Keychain 'Always Allow' now sticks across rebuilds."
    else
      echo "⚠ Stable re-sign failed — launching ad-hoc (Keychain may re-prompt)."
    fi
  fi
  open "$APP" || exit 1
  echo "✓ Launched: $APP"
fi
