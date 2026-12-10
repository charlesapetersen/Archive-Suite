#!/bin/bash
# build-local-test-dmg.sh — package a LOCAL TEST DMG: self-signed, never notarized, never uploaded or tagged.
#
# Owner, 2026-12-09: engine (unattended) sessions may build a local test DMG; publishing, tagging,
# notarizing and Developer ID signing stay with the owner (Tier-3). This script is the only route an
# unattended session uses for that. It is not a release tool: `release/build-suite-dmg.sh` cuts releases.
#
# Usage:  release/build-local-test-dmg.sh <version> [--no-build]
#   <version>    must end in -local.N (e.g. 1.0.0-local.1), so the About box and the file name both say
#                what it is. Produces /tmp/ArchiveSuite-<version>-local-test.dmg.
#   --no-build   reuse the Release apps `build-suite-dmg.sh <version> --audit-only` already built here.
#
# It refuses when a signing or release variable is set (SIGN_IDENTITY, TEAM_ID, NOTARY_PROFILE,
# LIBUSB_RELINK_KIT, the MCPB_* overrides, XCODE_XCCONFIG_FILE) and when a built app or the command-line
# tool is not signed by the local self-signed "Archive Suite Dev" certificate with no team. The DMG holds the three apps, the Applications shortcut and Agent Tools,
# the layout W50.beta-dmg-kit-off-dmg gives the release DMG; the libusb relink kit is a release asset and
# is not part of a DMG that is never distributed.
#
# hdiutil is called by its full path: the unattended sessions' deny rule and the Codex PATH shim block
# the bare command, which stays blocked for everything else. With ARCHIVE_UNATTENDED=1 the image is
# attached with -nobrowse and the Finder window styling is skipped, so nothing opens on the owner's screen.
# The dSYMs go to the staging folder and are removed with it: a local test build keeps no release record.
set -uo pipefail

VER="${1:-}"
NO_BUILD=0
case "${2:-}" in --no-build) NO_BUILD=1 ;; "") ;; *) echo "Unknown option: $2" >&2; exit 2 ;; esac
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ] || [[ ! "$VER" =~ ^[0-9]+\.[0-9]+\.[0-9]+-local\.[0-9]+$ ]]; then
  echo "Usage: release/build-local-test-dmg.sh <version ending in -local.N> [--no-build]" >&2
  exit 2
fi
for v in SIGN_IDENTITY TEAM_ID NOTARY_PROFILE LIBUSB_RELINK_KIT MCPB_COMMAND MCPB_SIGN_CERT MCPB_SIGN_KEY MCPB_SIGN_INTERMEDIATE XCODE_XCCONFIG_FILE; do
  if [ -n "${!v:-}" ]; then
    echo "✗ $v is set: that is a release, which is the owner's (Tier-3). Unset it for a local test DMG." >&2
    exit 2
  fi
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HDIUTIL=/usr/bin/hdiutil
DMG="/tmp/ArchiveSuite-${VER}-local-test.dmg"
VOL="Archive Suite ${VER}"
GIT_SHA="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
APPS=(ArchiveProcessor ArchiveReader ArchiveNotes)
UNATTENDED="${ARCHIVE_UNATTENDED:-0}"
[ -e "/Volumes/$VOL" ] && { echo "✗ a volume named '$VOL' is already mounted: eject it first" >&2; exit 1; }

STAGE_PARENT="$(mktemp -d)" || exit 1
DEV=""
cleanup() {
  [ -n "$DEV" ] && "$HDIUTIL" detach "$DEV" -force >/dev/null 2>&1
  rm -rf "$STAGE_PARENT"
}
trap cleanup EXIT

# local_signed PATH LABEL: the local self-signed certificate, no team, no Developer ID.
local_signed() {
  local info; info="$(/usr/bin/codesign -dvv "$1" 2>&1)" || { echo "✗ cannot read the signature of $2" >&2; return 1; }
  if ! grep -q '^Authority=Archive Suite Dev$' <<<"$info" || ! grep -q '^TeamIdentifier=not set$' <<<"$info" \
     || grep -q 'Developer ID' <<<"$info"; then
    echo "✗ $2 is not signed by the local 'Archive Suite Dev' certificate: not a local test build" >&2; return 1
  fi
}

if [ "$NO_BUILD" != 1 ]; then
  DSYM_DIR="$STAGE_PARENT/dSYMs" "$ROOT/release/build-suite-dmg.sh" "$VER" --audit-only \
    || { echo "✗ Release build or audit failed" >&2; exit 1; }
fi
for app in "${APPS[@]}"; do
  src="$ROOT/$app/macOS/build/rel/Build/Products/Release/$app.app"
  [ -d "$src" ] || { echo "✗ missing built app: $src" >&2; exit 1; }
  /usr/bin/codesign --verify --deep --strict "$src" >/dev/null 2>&1 || { echo "✗ signature invalid: $app.app" >&2; exit 1; }
  got_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$src/Contents/Info.plist" 2>/dev/null || true)"
  got_sha="$(/usr/libexec/PlistBuddy -c 'Print :ArchiveGitSHA' "$src/Contents/Info.plist" 2>/dev/null || true)"
  if [ "$got_ver" != "$VER" ] || [ "$got_sha" != "$GIT_SHA" ]; then
    echo "✗ $app.app is ($got_ver, $got_sha), expected ($VER, $GIT_SHA): build it here first" >&2; exit 1
  fi
  local_signed "$src" "$app.app" || exit 1
  ents="$(/usr/bin/codesign -d --entitlements - --xml "$src" 2>/dev/null | tr -d '[:space:]')" \
    || { echo "✗ cannot read the entitlements of $app.app" >&2; exit 1; }
  for bad in com.apple.security.get-task-allow com.apple.security.cs.disable-library-validation; do
    if grep -qF "<key>$bad</key><true/>" <<<"$ents"; then
      echo "✗ $app.app carries the debug entitlement $bad" >&2; exit 1
    fi
  done
done

STAGE="$STAGE_PARENT/Archive Suite"
mkdir -p "$STAGE/.background"
"$ROOT/release/build-agent-tools.sh" "$VER" "$STAGE/Agent Tools" || { echo "✗ Agent Tools build or signing failed" >&2; exit 1; }
local_signed "$STAGE/Agent Tools/archivesuite" "Agent Tools/archivesuite" || exit 1
for app in "${APPS[@]}"; do
  cp -R "$ROOT/$app/macOS/build/rel/Build/Products/Release/$app.app" "$STAGE/" || exit 1
done
ln -s /Applications "$STAGE/Applications"
cp "$ROOT/release/dmg-background.png" "$STAGE/.background/dmg-background.png"

RW="$STAGE_PARENT/rw.dmg"
rm -f "$DMG"
"$HDIUTIL" create -volname "$VOL" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW" >/dev/null || { echo "✗ hdiutil create failed" >&2; exit 1; }
attach_opts=(-readwrite -noverify -noautoopen)
[ "$UNATTENDED" = 1 ] && attach_opts+=(-nobrowse)
DEV="$("$HDIUTIL" attach "${attach_opts[@]}" "$RW" | egrep '^/dev/' | head -1 | awk '{print $1}')"
[ -n "$DEV" ] || { echo "✗ hdiutil attach failed" >&2; exit 1; }
sleep 1
style_ok=1
if [ "$UNATTENDED" = 1 ]; then
  style_ok=0
else
osascript <<EOF 2>/dev/null || style_ok=0
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 100, 960, 620}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 88
    set background picture of opts to file ".background:dmg-background.png"
    set position of item "ArchiveProcessor.app" of container window to {130, 190}
    set position of item "ArchiveReader.app" of container window to {270, 190}
    set position of item "ArchiveNotes.app" of container window to {410, 190}
    set position of item "Applications" of container window to {645, 190}
    set position of item "Agent Tools" of container window to {380, 395}
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF
fi
[ "$style_ok" = 1 ] && echo "  ✓ window styled" || echo "  ⚠ Finder styling skipped (unattended or headless): the DMG still holds every item."
sync; sleep 1
"$HDIUTIL" detach "$DEV" >/dev/null 2>&1 || "$HDIUTIL" detach "$DEV" -force >/dev/null 2>&1 \
  || { echo "✗ could not detach $DEV" >&2; exit 1; }
DEV=""
"$HDIUTIL" convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null || { echo "✗ hdiutil convert failed" >&2; exit 1; }
"$HDIUTIL" imageinfo "$DMG" >/dev/null 2>&1 || { echo "✗ the packaged DMG does not verify" >&2; exit 1; }

echo "✓ LOCAL TEST DMG: $DMG"
echo "  Self-signed and not notarized. Never upload, tag or send it; delete it when the test is done."
ls -lh "$DMG" | awk '{print "  size:", $5}'
