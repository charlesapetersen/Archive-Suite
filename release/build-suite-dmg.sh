#!/bin/bash
# build-suite-dmg.sh — build all three Archive Lab apps (Release), stamp consistent versions + git SHA,
# verify signatures and entitlements, and package the apps into one DMG with an Applications shortcut.
# The signed Agent Tools and the verified libusb relink kit are separate ZIPs beside the DMG.
# The libusb notice stays inside the signed Processor bundle.
#
# Usage:  release/build-suite-dmg.sh <version> [--no-build | --audit-only | --audit-apps-only]
#   <version>    e.g. 1.0.0  → produces /tmp/ArchiveLab-1.0.0.dmg, volume "Archive Lab 1.0.0"
#   --no-build   reuse existing Release .app bundles after checking their version, build, and Git SHA.
#   --audit-only      build and audit signed Release apps and Agent Tools, without packaging.
#   --audit-apps-only build and audit signed Release apps for a local test DMG.
#
# Optional environment variables:
#   BUILD_NUMBER     CFBundleVersion integer/string (default: git rev-list --count HEAD)
#   SIGN_IDENTITY    Override CODE_SIGN_IDENTITY (e.g. "Developer ID Application: Name (TEAMID)")
#   TEAM_ID          Optional DEVELOPMENT_TEAM when signing with a Developer ID certificate
#   NOTARY_PROFILE   Keychain profile for `xcrun notarytool submit --wait` + `xcrun stapler staple`
#                    (requires a Developer ID Application SIGN_IDENTITY)
#   LIBUSB_RELINK_KIT  Release-matched ZIP required for DMG packaging (see libusb-relink.md). It is
#                     verified against the signed Processor and copied beside the DMG, not into it.
#                     Audit-only verifies the ZIP when supplied and otherwise checks signing and notices.
#   MCPB_COMMAND, MCPB_SIGN_CERT, MCPB_SIGN_KEY, MCPB_SIGN_INTERMEDIATE   see build-agent-tools.sh
#   DMG_OUT_DIR      Folder for the DMG and both ZIPs (default /tmp; the layout regression uses scratch)
#   DSYM_DIR         Where the apps' matching dSYMs are kept for symbolicating testers' crash files
#                    (default ~/Library/Developer/ArchiveSuite/dSYMs/<version>-<build>-<sha>; retain-dsyms.sh)
#
# The DMG is a build artifact — never commit it. Without SIGN_IDENTITY/NOTARY_PROFILE, builds use
# the local self-signed certificate and are not notarized: on macOS 15+ Sequoia and later, users
# approve first launch via System Settings ▸ Privacy & Security ▸ Open Anyway.
set -uo pipefail

VER="${1:-}"
[ -z "$VER" ] && { echo "Usage: release/build-suite-dmg.sh <version> [--no-build | --audit-only | --audit-apps-only]"; exit 2; }
NO_BUILD=0
AUDIT_ONLY=0
APPS_ONLY=0
case "${2:-}" in
  --no-build) NO_BUILD=1 ;;
  --audit-only) AUDIT_ONLY=1 ;;
  --audit-apps-only) AUDIT_ONLY=1; APPS_ONLY=1 ;;
  "") ;;
  *) echo "Unknown option: $2" >&2; exit 2 ;;
esac
[ "$#" -le 2 ] || exit 2

ROOT="$(cd "$(dirname "$0")/.." && pwd)"        # repo root
REL="Release"
OUT_DIR="${DMG_OUT_DIR:-/tmp}"
DMG="$OUT_DIR/ArchiveLab-${VER}.dmg"
RW_DMG="$OUT_DIR/ArchiveLab-rw.dmg"
VOL="Archive Lab ${VER}"
GIT_SHA="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
BUILD_NUMBER="${BUILD_NUMBER:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)}"
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
TEAM_ID="${TEAM_ID:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
DSYM_DIR="${DSYM_DIR:-$HOME/Library/Developer/ArchiveSuite/dSYMs/${VER}-${BUILD_NUMBER}-${GIT_SHA}}"
LIBUSB_RELINK_KIT="${LIBUSB_RELINK_KIT:-}"
LIBUSB_KIT_NAME="libusb Relink Kit.zip"   # the name the Processor's signed NOTICE.txt gives it
KIT_OUT="$(dirname "$DMG")/$LIBUSB_KIT_NAME"
TOOLS_NAME="ArchiveLab-Agent-Tools-${VER}.zip"
TOOLS_OUT="$OUT_DIR/$TOOLS_NAME"
# The visible top-level entries of the packaged DMG, exactly. Hidden entries (.background, and the
# .DS_Store/.fseventsd/.Trashes/HFS+ journal files a volume carries) are not shown to the user.
DMG_ENTRIES=(Applications ArchiveNotes.app ArchiveProcessor.app ArchiveReader.app)

if [ "$AUDIT_ONLY" != 1 ] && [ -z "$LIBUSB_RELINK_KIT" ]; then
  echo "✗ DMG packaging requires LIBUSB_RELINK_KIT. See release/libusb-relink.md." >&2
  exit 2
fi
if [ -n "$LIBUSB_RELINK_KIT" ] && [ ! -f "$LIBUSB_RELINK_KIT" ]; then
  echo "✗ LIBUSB_RELINK_KIT must point to a release-matched ZIP file." >&2
  exit 2
fi

IS_DEV_ID=0
case "$SIGN_IDENTITY" in
  "Developer ID Application"*) IS_DEV_ID=1 ;;
esac
if [ -n "$NOTARY_PROFILE" ] && [ "$IS_DEV_ID" != 1 ]; then
  echo "✗ NOTARY_PROFILE requires SIGN_IDENTITY starting with 'Developer ID Application'" >&2
  exit 2
fi

# app-key : project-dir : scheme : built-app-name
APPS=(
  "ArchiveProcessor/macOS:ArchiveProcessor:ArchiveProcessor.app"
  "ArchiveReader/macOS:ArchiveReader:ArchiveReader.app"
  "ArchiveNotes/macOS:ArchiveNotes:ArchiveNotes.app"
)

build_one() {  # $1 = "projDir:scheme:appName"
  local projdir scheme appname; IFS=: read -r projdir scheme appname <<<"$1"
  local abs="$ROOT/$projdir"
  if [ "$NO_BUILD" = 1 ] && [ -d "$abs/build/rel/Build/Products/$REL/$appname" ]; then
    echo "  ↺ reusing existing $appname"; return 0
  fi
  echo "  → building $scheme ($REL, v$VER build $BUILD_NUMBER, $GIT_SHA)…"
  local xcargs=(
    -scheme "$scheme"
    -configuration "$REL"
    -destination "platform=macOS,arch=arm64"
    -derivedDataPath ./build/rel
    "MARKETING_VERSION=$VER"
    "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"
    "ARCHIVE_GIT_SHA=$GIT_SHA"
  )
  if [ -n "$SIGN_IDENTITY" ]; then
    xcargs+=("CODE_SIGN_STYLE=Manual" "CODE_SIGN_IDENTITY=$SIGN_IDENTITY")
    if [ "$IS_DEV_ID" = 1 ]; then
      xcargs+=("OTHER_CODE_SIGN_FLAGS=--timestamp")
    fi
  fi
  if [ -n "$TEAM_ID" ]; then
    xcargs+=("DEVELOPMENT_TEAM=$TEAM_ID")
  fi
  local log="$abs/build/release-audit.log"
  mkdir -p "$(dirname "$log")" || return 1
  if ! ( cd "$abs" && xcodegen generate && xcodebuild "${xcargs[@]}" build ) >"$log" 2>&1; then
    echo "  ✗ BUILD FAILED ($scheme) — see $log"; tail -20 "$log"; return 1
  fi
  echo "  ✓ $appname built"
}

echo "▸ Archive Lab $VER (build $BUILD_NUMBER, sha $GIT_SHA) — Apple silicon, macOS 14+"

for a in "${APPS[@]}"; do
  IFS=: read -r projdir scheme appname <<<"$a"
  build_one "$a" || exit 1
  src="$ROOT/$projdir/build/rel/Build/Products/$REL/$appname"
  [ -d "$src" ] || { echo "✗ missing built app: $src"; exit 1; }
  # Verify code signature integrity (deep + strict).
  if ! codesign --verify --deep --strict "$src" >/dev/null 2>&1; then
    echo "✗ codesign --verify --deep --strict failed for $appname"
    codesign --verify --deep --strict --verbose=2 "$src" || true
    exit 1
  fi
  # A Release product must carry neither debug entitlement (root CLAUDE.md, Signing): Xcode injects
  # get-task-allow unless CODE_SIGN_INJECT_BASE_ENTITLEMENTS is NO (W40.release-no-debug-entitlements).
  ents="$(codesign -d --entitlements - --xml "$src" 2>/dev/null | tr -d '[:space:]')" \
    || { echo "✗ cannot read the entitlements of $appname"; exit 1; }
  for bad in com.apple.security.get-task-allow com.apple.security.cs.disable-library-validation; do
    if grep -qF "<key>$bad</key><true/>" <<<"$ents"; then
      echo "✗ $appname carries the debug entitlement $bad — refusing to package it"; exit 1
    fi
  done
  plist="$src/Contents/Info.plist"
  got_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null || true)"
  got_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist" 2>/dev/null || true)"
  got_sha="$(/usr/libexec/PlistBuddy -c 'Print :ArchiveGitSHA' "$plist" 2>/dev/null || true)"
  if [ "$got_ver" != "$VER" ] || [ "$got_build" != "$BUILD_NUMBER" ] || [ "$got_sha" != "$GIT_SHA" ]; then
    echo "✗ $appname version mismatch: got ($got_ver, $got_build, $got_sha), expected ($VER, $BUILD_NUMBER, $GIT_SHA)" >&2
    exit 1
  fi
  audit_inputs=("$src")
  if [ "$scheme" = ArchiveProcessor ]; then
    LIBUSB_NOTICE="$src/Contents/Resources/ThirdParty/libusb/NOTICE.txt"
    audit_inputs+=("$ROOT/$projdir/Vendor/pdfium/lib/libpdfium.a"
      --libusb-library "$ROOT/$projdir/Vendor/libusb/lib/libusb.a"
      --libusb-source "$ROOT/$projdir/Vendor/libusb/libusb-1.0.30.tar.bz2")
    if [ -n "$LIBUSB_RELINK_KIT" ]; then
      audit_inputs+=(--libusb-relink-kit "$LIBUSB_RELINK_KIT")
    fi
  fi
  python3 "$ROOT/release/audit-macos-app.py" "${audit_inputs[@]}" || exit 1
done

# Keep each app's dSYM, checked against its executable's UUIDs, so a tester's crash file can be
# symbolicated later (W50.beta-intake-app). The build folder alone is not a record: it is rebuilt.
built_apps=()
for a in "${APPS[@]}"; do
  IFS=: read -r projdir scheme appname <<<"$a"
  built_apps+=("$ROOT/$projdir/build/rel/Build/Products/$REL/$appname")
done
"$ROOT/release/retain-dsyms.sh" "$DSYM_DIR" "${built_apps[@]}" || { echo "✗ dSYM retention failed" >&2; exit 1; }

# The packaged Processor must carry the same signed libusb notice the audit checked.
verify_dmg_contents() {
  local dir="$1" entry got="" expected
  while IFS= read -r -d '' entry; do
    entry="${entry##*/}"
    case "$entry" in .*) continue ;; esac
    got+="$entry"$'\n'
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -print0)
  expected="$(printf '%s\n' "${DMG_ENTRIES[@]}" | LC_ALL=C sort)"
  if [ "$(printf '%s' "$got" | LC_ALL=C sort)" != "$expected" ]; then
    echo "✗ packaged DMG entries differ from the release layout:" >&2
    printf '%s' "$got" | sed 's/^/    /' >&2
    return 1
  fi
  [ -f "$dir/.background/dmg-background.png" ] || { echo "✗ packaged DMG is missing its background" >&2; return 1; }
  [ "$(readlink "$dir/Applications")" = /Applications ] || { echo "✗ packaged Applications shortcut is invalid" >&2; return 1; }
  cmp -s "$LIBUSB_NOTICE" "$dir/ArchiveProcessor.app/Contents/Resources/ThirdParty/libusb/NOTICE.txt" \
    || { echo "✗ packaged Processor's libusb notice differs from the audited one" >&2; return 1; }
}

[ -s "$LIBUSB_NOTICE" ] || { echo "✗ signed Processor is missing its libusb notice" >&2; exit 1; }
if [ "$APPS_ONLY" = 1 ]; then
  echo "✓ Signed Release app and libusb notice audit passed"
  exit 0
fi

STAGE_PARENT="$(mktemp -d)" || exit 1
trap 'rm -rf "$STAGE_PARENT"' EXIT
TOOLS_STAGE="$STAGE_PARENT/Agent Tools"
if ! SIGN_IDENTITY="$SIGN_IDENTITY" "$ROOT/release/build-agent-tools.sh" "$VER" "$TOOLS_STAGE"; then
  echo "✗ Agent Tools build or signing failed" >&2
  exit 1
fi
CLI_BIN="$TOOLS_STAGE/archivelab"
[ -x "$CLI_BIN" ] || { echo "✗ Agent Tools missing executable archivelab"; exit 1; }
for architecture in arm64 x86_64; do
  lipo "$CLI_BIN" -verify_arch "$architecture" || { echo "✗ archivelab is missing $architecture"; exit 1; }
done
codesign --verify --all-architectures --strict "$CLI_BIN" || { echo "✗ archivelab signature invalid"; exit 1; }
CS_INFO="$(codesign -dvv "$CLI_BIN" 2>&1)" || exit 1
if ! grep -qxF "Identifier=com.archivelab.cli" <<<"$CS_INFO" || ! grep -qE "flags=.*runtime" <<<"$CS_INFO"; then
  echo "✗ archivelab must use the Archive Lab signing identifier and hardened runtime"; exit 1
fi
for file in ArchiveLab.mcpb archive-lab/SKILL.md Notices/ArchiveLab.txt; do
  [ -f "$TOOLS_STAGE/$file" ] || { echo "✗ Agent Tools missing $file"; exit 1; }
done
echo "✓ Signed Release app, libusb notice + Agent Tools audit passed"
if [ "$AUDIT_ONLY" = 1 ]; then
  if [ -z "$LIBUSB_RELINK_KIT" ]; then
    echo "  DMG packaging awaits a release-matched libusb relink kit and clean-machine relink check."
  fi
  exit 0
fi

# ---- stage ---------------------------------------------------------------
STAGE="$STAGE_PARENT/Archive Lab"
mkdir -p "$OUT_DIR" "$STAGE/.background" || exit 1
cp "$LIBUSB_RELINK_KIT" "$STAGE_PARENT/$LIBUSB_KIT_NAME" &&
  cmp -s "$LIBUSB_RELINK_KIT" "$STAGE_PARENT/$LIBUSB_KIT_NAME" \
  || { echo "✗ could not stage the verified relink kit" >&2; exit 1; }
if ! ditto -c -k --keepParent "$TOOLS_STAGE" "$STAGE_PARENT/$TOOLS_NAME" ||
   ! unzip -tq "$STAGE_PARENT/$TOOLS_NAME" >/dev/null; then
  echo "✗ could not create and verify the Agent Tools ZIP" >&2
  exit 1
fi
for a in "${APPS[@]}"; do
  IFS=: read -r projdir scheme appname <<<"$a"
  echo "  ⤷ staging $appname (signed & verified)"
  cp -R "$ROOT/$projdir/build/rel/Build/Products/$REL/$appname" "$STAGE/" || exit 1
done
ln -s /Applications "$STAGE/Applications"
if [ -n "$NOTARY_PROFILE" ]; then
  swift "$ROOT/release/make-dmg-background.swift" --notarized "$STAGE/.background/dmg-background.png" >/dev/null \
    || cp "$ROOT/release/dmg-background.png" "$STAGE/.background/dmg-background.png"
else
  cp "$ROOT/release/dmg-background.png" "$STAGE/.background/dmg-background.png"
fi

# ---- create writable DMG, style it in Finder, then compress --------------
rm -f "$DMG" "$RW_DMG" "$KIT_OUT" "$TOOLS_OUT" || exit 1
hdiutil create -volname "$VOL" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$RW_DMG" >/dev/null || { echo "✗ hdiutil create failed"; exit 1; }

DEV="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" | egrep '^/dev/' | head -1 | awk '{print $1}')"
MNT="/Volumes/$VOL"
sleep 1

style_ok=1
osascript <<EOF 2>/dev/null || style_ok=0
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 100, 960, 420}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 88
    set background picture of opts to file ".background:dmg-background.png"
    set position of item "ArchiveProcessor.app" of container window to {130, 190}
    set position of item "ArchiveReader.app" of container window to {270, 190}
    set position of item "ArchiveNotes.app" of container window to {410, 190}
    set position of item "Applications" of container window to {645, 190}
    update without registering applications
    delay 1
    close
  end tell
end tell
EOF
[ "$style_ok" = 1 ] && echo "  ✓ window styled" || echo "  ⚠ Finder styling skipped (headless?) — DMG is still functional (all apps + Applications)."

sync; sleep 1
hdiutil detach "$DEV" >/dev/null 2>&1 || hdiutil detach "$MNT" -force >/dev/null 2>&1
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null || { echo "✗ hdiutil convert failed"; exit 1; }
rm -f "$RW_DMG"

CHECK_MOUNT="$(mktemp -d)" || exit 1
if ! hdiutil attach "$DMG" -readonly -nobrowse -noautoopen -mountpoint "$CHECK_MOUNT" >/dev/null; then
  rmdir "$CHECK_MOUNT"
  echo "✗ could not inspect the packaged DMG" >&2
  exit 1
fi
contents_ok=0
verify_dmg_contents "$CHECK_MOUNT" && contents_ok=1
hdiutil detach "$CHECK_MOUNT" >/dev/null || exit 1
rmdir "$CHECK_MOUNT" 2>/dev/null || true
[ "$contents_ok" = 1 ] || { echo "✗ packaged DMG failed verification" >&2; exit 1; }

# ---- optional Developer ID DMG signing & notarization --------------------
if [ "$IS_DEV_ID" = 1 ]; then
  echo "▸ Signing DMG with $SIGN_IDENTITY"
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG" || { echo "✗ DMG codesign failed"; exit 1; }
  codesign --verify --strict "$DMG" || { echo "✗ DMG codesign verify failed"; exit 1; }
  if [ -n "$NOTARY_PROFILE" ]; then
    echo "▸ Submitting DMG to Apple notary service (profile: $NOTARY_PROFILE)…"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait || { echo "✗ notarytool submit failed"; exit 1; }
    xcrun stapler staple "$DMG" || { echo "✗ stapler staple failed"; exit 1; }
    xcrun stapler validate "$DMG" || { echo "✗ stapler validate failed"; exit 1; }
    echo "  ✓ notarized and stapled"
  fi
fi

# Publish the two release assets locally once the DMG passes its checks.
cp "$STAGE_PARENT/$LIBUSB_KIT_NAME" "$KIT_OUT" && cmp -s "$STAGE_PARENT/$LIBUSB_KIT_NAME" "$KIT_OUT" \
  || { echo "✗ could not write the verified relink kit beside the DMG: $KIT_OUT" >&2; exit 1; }
mv "$STAGE_PARENT/$TOOLS_NAME" "$TOOLS_OUT" \
  || { echo "✗ could not write the Agent Tools ZIP beside the DMG: $TOOLS_OUT" >&2; exit 1; }

echo "✓ Built: $DMG"
echo "  Optional Agent Tools (release asset, same page as the DMG): $TOOLS_OUT"
echo "  libusb relink kit (release asset, same page as the DMG): $KIT_OUT"
echo "  dSYMs: $DSYM_DIR (keep with the release record)"
hdiutil imageinfo "$DMG" >/dev/null 2>&1 && echo "  (image verified)"
ls -lh "$DMG" | awk '{print "  size:", $5}'
