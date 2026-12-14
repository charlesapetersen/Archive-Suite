#!/bin/bash
# test-build-local-test-dmg.sh — checks the refusals of build-local-test-dmg.sh: a version that does not
# end in -local.N, a release variable, and (with --no-build) apps that were not built here. Builds nothing.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
S="$HERE/build-local-test-dmg.sh"
LOG="$(mktemp)"; trap 'rm -f "$LOG"' EXIT
fail=0
expect() {  # $1 = description, $2 = wanted exit code, $3 = text the output must contain, rest = command
  local desc="$1" want="$2" text="$3"; shift 3
  "$@" >"$LOG" 2>&1; local rc=$?
  if [ "$rc" = "$want" ] && grep -qF -- "$text" "$LOG"; then echo "ok   $desc"
  else echo "FAIL $desc (rc=$rc)"; cat "$LOG"; fail=1; fi
}
clean=(env -u SIGN_IDENTITY -u TEAM_ID -u NOTARY_PROFILE -u LIBUSB_RELINK_KIT -u MCPB_COMMAND -u MCPB_SIGN_CERT -u MCPB_SIGN_KEY -u MCPB_SIGN_INTERMEDIATE -u MCPB_SIGN_CA_BUNDLE -u XCODE_XCCONFIG_FILE)
expect "a release version is refused"            2 "ending in -local.N" "${clean[@]}" "$S" 1.0.0 --no-build
expect "a beta version is refused"               2 "ending in -local.N" "${clean[@]}" "$S" 1.0.0-beta.2 --no-build
expect "no version is refused"                   2 "ending in -local.N" "${clean[@]}" "$S"
expect "an unknown option is refused"            2 "Unknown option"     "${clean[@]}" "$S" 9.9.9-local.9 --upload
expect "a Developer ID identity is refused"      2 "SIGN_IDENTITY is set" "${clean[@]}" SIGN_IDENTITY="Developer ID Application: X (T)" "$S" 9.9.9-local.9 --no-build
expect "a notary profile is refused"             2 "NOTARY_PROFILE is set" "${clean[@]}" NOTARY_PROFILE=p "$S" 9.9.9-local.9 --no-build
expect "a team id is refused"                    2 "TEAM_ID is set" "${clean[@]}" TEAM_ID=T "$S" 9.9.9-local.9 --no-build
for v in MCPB_COMMAND MCPB_SIGN_CERT MCPB_SIGN_KEY MCPB_SIGN_INTERMEDIATE MCPB_SIGN_CA_BUNDLE XCODE_XCCONFIG_FILE; do
  expect "$v is refused" 2 "$v is set" "${clean[@]}" "$v=/tmp/x" "$S" 9.9.9-local.9 --no-build
done
expect "a relink kit is refused"                 2 "LIBUSB_RELINK_KIT is set" "${clean[@]}" LIBUSB_RELINK_KIT=/tmp/k.zip "$S" 9.9.9-local.9 --no-build
# 9.9.9-local.9 was never built in this checkout, so --no-build must stop before any packaging.
expect "apps not built for this version are refused" 1 "missing built app" "${clean[@]}" "$S" 9.9.9-local.9 --no-build
[ -e /tmp/ArchiveLab-9.9.9-local.9-local-test.dmg ] && { echo "FAIL a DMG was written"; fail=1; }
exit "$fail"
