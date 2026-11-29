#!/bin/bash
set +x # Signing passwords must stay out of shell traces.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: release/build-android-apk.sh [version [version-code]]
Defaults: 1.0.0, 1. Writes /tmp/ArchiveCapture-<version>.apk.

Set ARCHIVE_ANDROID_KEYSTORE (keystore path) and ARCHIVE_ANDROID_KEY_ALIAS.
Set ARCHIVE_ANDROID_STORE_PASSWORD and ARCHIVE_ANDROID_KEY_PASSWORD, or
store them in macOS Keychain under the services ArchiveCapture.Android.Store
and ArchiveCapture.Android.Key, with the key alias as the account for both.
USAGE
}

die() { printf 'Android release: %s\n' "$*" >&2; exit 2; }

case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ "$#" -le 2 ] || die "expected at most a version and version code"
version="${1:-1.0.0}"
code="${2:-1}"
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]] ||
  die "version must use MAJOR.MINOR.PATCH with an optional prerelease suffix"
[[ "$code" =~ ^[1-9][0-9]{0,9}$ ]] && [ "$code" -le 2100000000 ] || die "version code must be between 1 and 2100000000"

root="$(cd "$(dirname "$0")/.." && pwd)"
. "$root/ops/autonomous/heavy-enter.sh"
app="$root/ArchiveProcessor/ArchiveCapture"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/opt/homebrew/share/android-commandlinetools}}"
tools="$sdk/build-tools/36.0.0"
[ -x "$tools/apksigner" ] && [ -x "$tools/aapt2" ] || die "install Android SDK Build-Tools 36.0.0 or set ANDROID_HOME"
export ANDROID_HOME="$sdk"

[ -f "${ARCHIVE_ANDROID_KEYSTORE:-}" ] || die "set ARCHIVE_ANDROID_KEYSTORE to an existing keystore"
[ -n "${ARCHIVE_ANDROID_KEY_ALIAS:-}" ] || die "set ARCHIVE_ANDROID_KEY_ALIAS"
ARCHIVE_ANDROID_KEYSTORE="$(cd "$(dirname "$ARCHIVE_ANDROID_KEYSTORE")" && pwd)/$(basename "$ARCHIVE_ANDROID_KEYSTORE")"
keychain_password() {
  /usr/bin/perl -e 'alarm 20; exec @ARGV' /usr/bin/security find-generic-password \
    -s "$1" -a "$ARCHIVE_ANDROID_KEY_ALIAS" -w 2>/dev/null
}
if [ -z "${ARCHIVE_ANDROID_STORE_PASSWORD:-}" ]; then
  ARCHIVE_ANDROID_STORE_PASSWORD="$(keychain_password ArchiveCapture.Android.Store)" || die "set the store password in the environment or Keychain"
fi
if [ -z "${ARCHIVE_ANDROID_KEY_PASSWORD:-}" ]; then
  ARCHIVE_ANDROID_KEY_PASSWORD="$(keychain_password ArchiveCapture.Android.Key)" || die "set the key password in the environment or Keychain"
fi
[ -n "$ARCHIVE_ANDROID_STORE_PASSWORD" ] && [ -n "$ARCHIVE_ANDROID_KEY_PASSWORD" ] || die "signing passwords must be nonempty"
export ARCHIVE_ANDROID_KEYSTORE ARCHIVE_ANDROID_KEY_ALIAS ARCHIVE_ANDROID_STORE_PASSWORD ARCHIVE_ANDROID_KEY_PASSWORD

(
  cd "$app"
  ./gradlew --no-daemon --no-configuration-cache -Pkotlin.compiler.execution.strategy=in-process \
    "-ParchiveVersionName=$version" "-ParchiveVersionCode=$code" :app:assembleRelease
)
unset ARCHIVE_ANDROID_STORE_PASSWORD ARCHIVE_ANDROID_KEY_PASSWORD

apk="$app/app/build/outputs/apk/release/app-release.apk"
output="/tmp/ArchiveCapture-$version.apk"
[ ! -d "$output" ] || die "output path is a directory"
tmp="$(mktemp /tmp/.ArchiveCapture-apk.XXXXXX)"
trap 'rm -f "$tmp"' EXIT
cp "$apk" "$tmp"
"$tools/apksigner" verify --print-certs "$tmp"
manifest="$("$tools/aapt2" dump badging "$tmp")"
expected="package: name='com.archiveprocessor.capture' versionCode='$code' versionName='$version'"
[[ "$manifest" == "$expected"* ]] || die "signed APK package or version did not match"
case "$manifest" in *application-debuggable*) die "signed APK is debuggable" ;; esac
chmod 644 "$tmp"
python3 -c 'import os, sys; os.replace(sys.argv[1], sys.argv[2])' "$tmp" "$output"
printf 'Signed Android Release APK: %s (version %s, code %s)\n' "$output" "$version" "$code"
