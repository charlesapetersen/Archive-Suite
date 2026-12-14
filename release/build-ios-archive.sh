#!/bin/bash
# build-ios-archive.sh — build a Release archive (.xcarchive) and optional exported/uploaded .ipa
# for Archive Capture (iPhone companion) ready for TestFlight / App Store Connect or Ad Hoc distribution.
#
# Keeps ArchiveProcessor/ArchiveCaptureiOS/project.yml unsigned (CODE_SIGN_IDENTITY: "-") so the
# Simulator / CI ios-build health gate stays green; signing overrides are passed on the xcodebuild
# command line only.
#
# Usage:
#   release/build-ios-archive.sh [version] [--archive-only | --unsigned-check]
#     [version]         Marketing version (default: 1.0.0; e.g. 1.0.0)
#     --archive-only    Produce the .xcarchive and skip -exportArchive (for Xcode Organizer)
#     --unsigned-check  Compile Release for generic/platform=iOS unsigned (no Apple Developer Program
#                       team required) and audit the resulting .app Info.plist, PrivacyInfo.xcprivacy,
#                       and compiled AppIcon assets.
#
# Environment variables (for signed archive / export):
#   DEVELOPMENT_TEAM     Apple Developer Program 10-character Team ID (required unless --unsigned-check)
#   BUNDLE_ID            PRODUCT_BUNDLE_IDENTIFIER (default: com.archivelabapp.capture.ios)
#   BUILD_NUMBER         CFBundleVersion integer (default: git rev-list --count HEAD)
#   EXPORT_METHOD        ExportOptions.plist method (default: app-store-connect; also supports
#                        release-testing, ad-hoc, development)
#   EXPORT_DESTINATION   "export" (default, writes .ipa to EXPORT_PATH) or "upload" (uploads directly
#                        to App Store Connect / TestFlight during -exportArchive)
#   SIGN_STYLE           Automatic (default, sign during export) or Manual (sign during archive)
#   SIGN_IDENTITY        Manual archive identity (default: "Apple Distribution" for distribution methods,
#                        "Apple Development" for development)
#   ASC_AUTH_KEY_PATH    Optional App Store Connect API .p8 key path (requires ASC_AUTH_KEY_ID and ASC_AUTH_ISSUER_ID)
#   ASC_AUTH_KEY_ID      Optional App Store Connect API Key ID (e.g. 5T2FLVSJF2)
#   ASC_AUTH_ISSUER_ID   Optional App Store Connect API Issuer UUID
#   ARCHIVE_PATH         Output .xcarchive path (default: /tmp/ArchiveCaptureiOS-<ver>-<build>.xcarchive)
#   EXPORT_PATH          Output export directory (default: /tmp/ArchiveCaptureiOS-<ver>-<build>-export)
#
# Build artifacts are written under /tmp by default — never commit them.
set -euo pipefail

usage() {
  sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'
}

VER="1.0.0"
MODE="full" # full | archive-only | unsigned-check

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --archive-only)
      MODE="archive-only"
      shift
      ;;
    --unsigned-check)
      MODE="unsigned-check"
      shift
      ;;
    -*)
      echo "✗ Unknown flag: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      VER="$1"
      shift
      ;;
  esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IOS_DIR="$ROOT/ArchiveProcessor/ArchiveCaptureiOS"
GIT_SHA="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
BUILD_NUMBER="${BUILD_NUMBER:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)}"
BUNDLE_ID="${BUNDLE_ID:-com.archivelabapp.capture.ios}"
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"
EXPORT_METHOD="${EXPORT_METHOD:-app-store-connect}"
EXPORT_DESTINATION="${EXPORT_DESTINATION:-export}"
SIGN_STYLE="${SIGN_STYLE:-Automatic}"
ARCHIVE_PATH="${ARCHIVE_PATH:-/tmp/ArchiveCaptureiOS-${VER}-${BUILD_NUMBER}.xcarchive}"
EXPORT_PATH="${EXPORT_PATH:-/tmp/ArchiveCaptureiOS-${VER}-${BUILD_NUMBER}-export}"

# App Store Connect requires CFBundleShortVersionString to be 1-3 dot-separated non-negative integers
# (no -beta.1 suffix; pre-release tracks use TestFlight + incrementing BUILD_NUMBER).
if ! [[ "$VER" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
  echo "✗ iOS MARKETING_VERSION must be 1-3 dot-separated integers (e.g. 1.0.0), got: $VER" >&2
  echo "  (For Closed Beta on TestFlight, keep MARKETING_VERSION=1.0.0 and increment BUILD_NUMBER.)" >&2
  exit 2
fi
if ! [[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
  echo "✗ BUILD_NUMBER must be a positive integer for App Store Connect, got: $BUILD_NUMBER" >&2
  exit 2
fi

case "$EXPORT_METHOD" in
  app-store-connect|release-testing|ad-hoc)
    DEFAULT_SIGN_IDENTITY="Apple Distribution"
    ;;
  development)
    DEFAULT_SIGN_IDENTITY="Apple Development"
    ;;
  *)
    echo "✗ Unsupported EXPORT_METHOD: $EXPORT_METHOD (expected app-store-connect, release-testing, ad-hoc, or development)" >&2
    exit 2
    ;;
esac
SIGN_IDENTITY="${SIGN_IDENTITY:-$DEFAULT_SIGN_IDENTITY}"

case "$EXPORT_DESTINATION" in
  export|upload) ;;
  *)
    echo "✗ Unsupported EXPORT_DESTINATION: $EXPORT_DESTINATION (expected export or upload)" >&2
    exit 2
    ;;
esac

if [ "$MODE" != "unsigned-check" ] && [ -z "$DEVELOPMENT_TEAM" ]; then
  echo "✗ DEVELOPMENT_TEAM is required for signed archive/export." >&2
  echo "  Example: DEVELOPMENT_TEAM=ABCDE12345 release/build-ios-archive.sh $VER" >&2
  echo "  Or run unsigned Release build + bundle audit: release/build-ios-archive.sh $VER --unsigned-check" >&2
  exit 2
fi

audit_ios_app() {
  local app="$1"
  local plist="$app/Info.plist"
  [ -f "$plist" ] || { echo "✗ Missing Info.plist at $plist" >&2; return 1; }

  local got_ver got_build got_sha got_bid got_enc got_bonjour
  got_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null || true)"
  got_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist" 2>/dev/null || true)"
  got_sha="$(/usr/libexec/PlistBuddy -c 'Print :ArchiveGitSHA' "$plist" 2>/dev/null || true)"
  got_bid="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null || true)"
  got_enc="$(/usr/libexec/PlistBuddy -c 'Print :ITSAppUsesNonExemptEncryption' "$plist" 2>/dev/null || true)"
  got_bonjour="$(/usr/libexec/PlistBuddy -c 'Print :NSBonjourServices:0' "$plist" 2>/dev/null || true)"

  if [ "$got_ver" != "$VER" ] || [ "$got_build" != "$BUILD_NUMBER" ] || [ "$got_sha" != "$GIT_SHA" ]; then
    echo "✗ Info.plist version mismatch: got ($got_ver, $got_build, $got_sha), expected ($VER, $BUILD_NUMBER, $GIT_SHA)" >&2
    return 1
  fi
  if [ "$got_bid" != "$BUNDLE_ID" ]; then
    echo "✗ Info.plist bundle ID mismatch: got $got_bid, expected $BUNDLE_ID" >&2
    return 1
  fi
  if [ "$got_enc" != "false" ]; then
    echo "✗ ITSAppUsesNonExemptEncryption must be false, got: ${got_enc:-<missing>}" >&2
    return 1
  fi
  if [ "$got_bonjour" != "_archivecap._tcp" ]; then
    echo "✗ NSBonjourServices:0 must be _archivecap._tcp, got: ${got_bonjour:-<missing>}" >&2
    return 1
  fi
  for key in NSCameraUsageDescription NSLocalNetworkUsageDescription NSPhotoLibraryAddUsageDescription; do
    local val
    val="$(/usr/libexec/PlistBuddy -c "Print :$key" "$plist" 2>/dev/null || true)"
    if [ -z "$val" ]; then
      echo "✗ Missing required privacy string: $key" >&2
      return 1
    fi
  done
  if [ ! -f "$app/PrivacyInfo.xcprivacy" ]; then
    echo "✗ Missing PrivacyInfo.xcprivacy in app bundle" >&2
    return 1
  fi
  if [ ! -f "$app/Assets.car" ]; then
    echo "✗ Missing compiled Assets.car in app bundle" >&2
    return 1
  fi
  if ! /usr/libexec/PlistBuddy -c 'Print :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName' "$plist" >/dev/null 2>&1; then
    echo "✗ Missing compiled CFBundleIcons AppIcon metadata in Info.plist" >&2
    return 1
  fi
  echo "  ✓ Bundle audit passed ($got_bid v$got_ver build $got_build, sha $got_sha, privacy strings + PrivacyInfo.xcprivacy + AppIcon present)"
}

echo "▸ Generating ArchiveCaptureiOS.xcodeproj via xcodegen…"
( cd "$IOS_DIR" && xcodegen generate >/dev/null )

if [ "$MODE" = "unsigned-check" ]; then
  TMP_DD="$(mktemp -d /tmp/archivecapture-ios-check.XXXXXX)"
  trap 'rm -rf "$TMP_DD"' EXIT
  LOG="/tmp/ios-release-check.log"
  echo "▸ Building ArchiveCaptureiOS (Release, generic/platform=iOS, unsigned check, v$VER build $BUILD_NUMBER, $GIT_SHA)…"
  if ! ( cd "$IOS_DIR" && xcodebuild \
      -project ArchiveCaptureiOS.xcodeproj \
      -scheme ArchiveCaptureiOS \
      -configuration Release \
      -destination 'generic/platform=iOS' \
      -derivedDataPath "$TMP_DD" \
      "PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID" \
      "MARKETING_VERSION=$VER" \
      "CURRENT_PROJECT_VERSION=$BUILD_NUMBER" \
      "ARCHIVE_GIT_SHA=$GIT_SHA" \
      CODE_SIGN_IDENTITY="-" \
      CODE_SIGNING_REQUIRED=NO \
      CODE_SIGNING_ALLOWED=NO \
      build >"$LOG" 2>&1 ); then
    echo "✗ Unsigned Release iOS build failed — see $LOG" >&2
    tail -40 "$LOG" >&2
    exit 1
  fi
  APP="$TMP_DD/Build/Products/Release-iphoneos/ArchiveCaptureiOS.app"
  audit_ios_app "$APP"
  echo "✓ Unsigned iOS Release verification succeeded (log: $LOG)"
  exit 0
fi

AUTH_ARGS=()
if [ -n "${ASC_AUTH_KEY_PATH:-}" ] || [ -n "${ASC_AUTH_KEY_ID:-}" ] || [ -n "${ASC_AUTH_ISSUER_ID:-}" ]; then
  if [ -z "${ASC_AUTH_KEY_PATH:-}" ] || [ -z "${ASC_AUTH_KEY_ID:-}" ] || [ -z "${ASC_AUTH_ISSUER_ID:-}" ]; then
    echo "✗ ASC_AUTH_KEY_PATH, ASC_AUTH_KEY_ID, and ASC_AUTH_ISSUER_ID must all be set together." >&2
    exit 2
  fi
  AUTH_ARGS=(-authenticationKeyPath "$ASC_AUTH_KEY_PATH" -authenticationKeyID "$ASC_AUTH_KEY_ID" -authenticationKeyIssuerID "$ASC_AUTH_ISSUER_ID")
fi

ARCHIVE_SIGN_ARGS=("CODE_SIGN_STYLE=$SIGN_STYLE")
if [ "$SIGN_STYLE" = "Automatic" ]; then
  # Defer signing to export so archiving needs no development profile or registered device.
  ARCHIVE_SIGN_ARGS+=("CODE_SIGN_IDENTITY=" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO)
else
  ARCHIVE_SIGN_ARGS+=("CODE_SIGN_IDENTITY=$SIGN_IDENTITY" CODE_SIGNING_REQUIRED=YES)
fi

rm -rf "$ARCHIVE_PATH"
ARCHIVE_LOG="/tmp/ios-release-archive.log"
echo "▸ Archiving ArchiveCaptureiOS (Release, v$VER build $BUILD_NUMBER, $GIT_SHA, team $DEVELOPMENT_TEAM, $BUNDLE_ID)…"
if ! ( cd "$IOS_DIR" && xcodebuild \
    -project ArchiveCaptureiOS.xcodeproj \
    -scheme ArchiveCaptureiOS \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$ARCHIVE_PATH" \
    -allowProvisioningUpdates \
    ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"} \
    "DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM" \
    "PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID" \
    "MARKETING_VERSION=$VER" \
    "CURRENT_PROJECT_VERSION=$BUILD_NUMBER" \
    "ARCHIVE_GIT_SHA=$GIT_SHA" \
    "${ARCHIVE_SIGN_ARGS[@]}" \
    archive >"$ARCHIVE_LOG" 2>&1 ); then
  echo "✗ Archive failed — see $ARCHIVE_LOG" >&2
  tail -40 "$ARCHIVE_LOG" >&2
  exit 1
fi

ARCHIVED_APP="$ARCHIVE_PATH/Products/Applications/ArchiveCaptureiOS.app"
audit_ios_app "$ARCHIVED_APP"
echo "✓ Archive created: $ARCHIVE_PATH"
# The archive sits in /tmp by default; keep its dSYMs for symbolicating crash files (W50.beta-intake-app).
# TestFlight crashes are also symbolicated by App Store Connect, since the export uploads symbols.
IOS_DSYM_DIR="${IOS_DSYM_DIR:-$HOME/Library/Developer/ArchiveSuite/dSYMs/ios-${VER}-${BUILD_NUMBER}-${GIT_SHA}}"
if [ -d "$ARCHIVE_PATH/dSYMs" ] && [ -n "$(ls -A "$ARCHIVE_PATH/dSYMs")" ]; then
  mkdir -p "$IOS_DSYM_DIR" && ditto "$ARCHIVE_PATH/dSYMs" "$IOS_DSYM_DIR" \
    || { echo "✗ could not keep the archive's dSYMs" >&2; exit 1; }
  dwarfdump --uuid "$ARCHIVED_APP/ArchiveCaptureiOS" >"$IOS_DSYM_DIR/UUIDS.txt" 2>/dev/null || true
  echo "  dSYMs kept in $IOS_DSYM_DIR"
else
  echo "✗ the archive has no dSYMs; crash files from this build could not be symbolicated" >&2
  exit 1
fi

if [ "$MODE" = "archive-only" ]; then
  echo "  Next: open \"$ARCHIVE_PATH\" in Xcode Organizer, or run without --archive-only to export/upload."
  exit 0
fi

EXPORT_OPTS="$(mktemp /tmp/archivecapture-export-options.XXXXXX.plist)"
trap 'rm -f "$EXPORT_OPTS"' EXIT
EXPORT_SIGN_STYLE="$(printf '%s' "$SIGN_STYLE" | tr '[:upper:]' '[:lower:]')"
cat >"$EXPORT_OPTS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>${EXPORT_METHOD}</string>
	<key>destination</key>
	<string>${EXPORT_DESTINATION}</string>
	<key>teamID</key>
	<string>${DEVELOPMENT_TEAM}</string>
	<key>signingStyle</key>
	<string>${EXPORT_SIGN_STYLE}</string>
	<key>stripSwiftSymbols</key>
	<true/>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
EOF

rm -rf "$EXPORT_PATH"
EXPORT_LOG="/tmp/ios-release-export.log"
echo "▸ Exporting archive (method=$EXPORT_METHOD, destination=$EXPORT_DESTINATION)…"
if ! xcodebuild \
    -exportArchive \
    -archivePath "$ARCHIVE_PATH" \
    -exportPath "$EXPORT_PATH" \
    -exportOptionsPlist "$EXPORT_OPTS" \
    -allowProvisioningUpdates \
    ${AUTH_ARGS[@]+"${AUTH_ARGS[@]}"} >"$EXPORT_LOG" 2>&1; then
  echo "✗ Export failed — see $EXPORT_LOG" >&2
  tail -40 "$EXPORT_LOG" >&2
  exit 1
fi

if [ "$EXPORT_DESTINATION" = "upload" ]; then
  echo "✓ Uploaded to App Store Connect / TestFlight (log: $EXPORT_LOG)"
else
  echo "✓ Export complete: $EXPORT_PATH"
  echo "  To upload the .ipa to TestFlight via CLI:"
  echo "    xcrun altool --upload-app -f \"$EXPORT_PATH/ArchiveCaptureiOS.ipa\" -t ios --apiKey <KEY_ID> --apiIssuer <ISSUER_ID>"
  echo "  Or upload directly during export:"
  echo "    DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM EXPORT_DESTINATION=upload release/build-ios-archive.sh $VER"
fi
