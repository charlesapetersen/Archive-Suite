#!/bin/bash
# retain-dsyms.sh — keep the debug symbols (dSYMs) of a release build so crash files (.ips) that
# testers send can be symbolicated (W50.beta-intake-app).
#
# Usage:  release/retain-dsyms.sh <dest-dir> <built .app> [<built .app> …]
#   For each app, the matching <App>.app.dSYM must sit beside it (Xcode's Release default,
#   DEBUG_INFORMATION_FORMAT = dwarf-with-dsym). Every architecture UUID of the app's executable
#   must match the dSYM, or the script refuses: a crash file names the executable's UUIDs, and a
#   dSYM from any other build cannot symbolicate it. Matching dSYMs are copied into <dest-dir>
#   with a UUIDS.txt listing app, UUID and architecture.
set -uo pipefail

DEST="${1:-}"
[ -n "$DEST" ] && [ "$#" -ge 2 ] || { echo "Usage: release/retain-dsyms.sh <dest-dir> <app>…" >&2; exit 2; }
shift
mkdir -p "$DEST" || exit 1
: >"$DEST/UUIDS.txt.tmp" || exit 1

uuids() { dwarfdump --uuid "$1" 2>/dev/null | awk '/^UUID:/ {print $2, $3}' | sort; }

for app in "$@"; do
  name="$(basename "$app")"
  dsym="$app.dSYM"
  exe_name="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist" 2>/dev/null)" \
    || { echo "✗ $name: cannot read CFBundleExecutable" >&2; exit 1; }
  exe="$app/Contents/MacOS/$exe_name"
  [ -d "$dsym" ] || { echo "✗ $name: no $name.dSYM beside the built app — crash files could not be symbolicated" >&2; exit 1; }
  want="$(uuids "$exe")"
  got="$(uuids "$dsym")"
  [ -n "$want" ] || { echo "✗ $name: executable has no UUID" >&2; exit 1; }
  if [ "$want" != "$got" ]; then
    echo "✗ $name: dSYM UUIDs do not match the executable (stale dSYM?)" >&2
    echo "  executable: $want" >&2; echo "  dSYM:       ${got:-none}" >&2
    exit 1
  fi
  rm -rf "$DEST/$name.dSYM"
  ditto "$dsym" "$DEST/$name.dSYM" || { echo "✗ $name: copying the dSYM failed" >&2; exit 1; }
  [ "$(uuids "$DEST/$name.dSYM")" = "$want" ] || { echo "✗ $name: retained dSYM does not verify" >&2; exit 1; }
  while read -r uuid arch; do printf '%s\t%s\t%s\n' "$name" "$uuid" "$arch" >>"$DEST/UUIDS.txt.tmp"; done <<<"$want"
  echo "  ✓ $name.dSYM retained ($(wc -l <<<"$want" | tr -d ' ') UUID)"
done
mv "$DEST/UUIDS.txt.tmp" "$DEST/UUIDS.txt"
echo "✓ dSYMs kept in $DEST"
