#!/bin/bash
# launch.sh — Launch the Archive Notes macOS app. (Mirrors Archive Reader's launch.sh.)
#
# Always gets you the CURRENT build in front:
#   - builds first if the selected build is missing or older than the sources;
#   - relaunches if a stale instance or another build is running;
#   - if the up-to-date build is already running, just brings it to the front.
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
APP="$APPDIR/${DERIVED#./}/Build/Products/$CONFIG/ArchiveNotes.app"
EXE="$APP/Contents/MacOS/ArchiveNotes"
BUILD_LOG="$APPDIR/build/launch-$CONFIG.log"
BUILD_INCOMPLETE="$BUILD_LOG.incomplete"

# Up to date = the built executable exists and is newer than every source input.
need_build=1
if [ ! -e "$BUILD_INCOMPLETE" ] && [ -x "$EXE" ] && [ -z "$(find "$APPDIR/Sources" "$APPDIR/project.yml" \
      ../packages/ArchiveCore/Sources ../packages/ArchiveCore/Package.swift \
      ../packages/ArchiveNotesCore/Sources ../packages/ArchiveNotesCore/Package.swift \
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
      && xcodebuild -scheme ArchiveNotes -configuration "$CONFIG" -derivedDataPath "$DERIVED" build ) \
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
pid=$(pgrep -x ArchiveNotes | head -1)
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
  osascript -e 'tell application "System Events" to set frontmost of (first process whose name is "ArchiveNotes") to true' 2>/dev/null
  echo "✓ Already running the current build — brought to the front."
else
  if [ -n "${pid:-}" ]; then
    # Let Notes finish saving before opening a build with the same bundle ID.
    osascript -e 'with timeout of 10 seconds' -e 'tell application id "com.archivenotes.app" to quit' -e 'end timeout' || exit 1
    for ((attempt = 0; attempt < 20; attempt++)); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.5
    done
    if kill -0 "$pid" 2>/dev/null; then
      echo "✗ Archive Notes is still running. Quit it and run the launcher again." >&2
      exit 1
    fi
  fi
  open "$APP" || exit 1
  echo "✓ Launched: $APP"
fi
