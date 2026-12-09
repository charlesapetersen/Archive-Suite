#!/bin/bash
# test-retain-dsyms.sh — checks retain-dsyms.sh on tiny compiled apps: a matching dSYM is kept with
# its UUID, and a missing or stale (other build's) dSYM is refused.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
fail=0

mk() {  # $1 = app name, $2 = exit code (makes each binary differ), $3 = "dsym" to write its dSYM
  mkdir -p "$T/$1.app/Contents/MacOS"
  printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>%s</string></dict></plist>' \
    "$1" >"$T/$1.app/Contents/Info.plist"
  echo "int main(void){return $2;}" >"$T/$1.c"
  # Compile and link separately so the object file stays for dsymutil to read.
  clang -g -arch arm64 -c -o "$T/$1.o" "$T/$1.c" && clang -arch arm64 -o "$T/$1.app/Contents/MacOS/$1" "$T/$1.o" || exit 1
  [ "${3:-}" = dsym ] && { dsymutil "$T/$1.app/Contents/MacOS/$1" -o "$T/$1.app.dSYM" || exit 1; }
  return 0
}
expect() {  # $1 = description, $2 = wanted exit code, rest = command
  local want="$2" desc="$1"; shift 2
  "$@" >"$T/log" 2>&1; local rc=$?
  if [ "$rc" = "$want" ]; then echo "ok   $desc"; else echo "FAIL $desc (rc=$rc)"; cat "$T/log"; fail=1; fi
}

mk Good 0 dsym
mk Missing 1
mk Stale 2
cp -R "$T/Good.app.dSYM" "$T/Stale.app.dSYM"

expect "a matching dSYM is retained" 0 "$HERE/retain-dsyms.sh" "$T/out" "$T/Good.app"
want="$(dwarfdump --uuid "$T/Good.app/Contents/MacOS/Good" | awk '{print $2}')"
if grep -q "^Good.app	$want	(arm64)$" "$T/out/UUIDS.txt" && [ -d "$T/out/Good.app.dSYM" ]; then
  echo "ok   UUIDS.txt names the executable's UUID"
else
  echo "FAIL UUIDS.txt"; cat "$T/out/UUIDS.txt"; fail=1
fi
expect "a missing dSYM is refused" 1 "$HERE/retain-dsyms.sh" "$T/out2" "$T/Missing.app"
expect "another build's dSYM is refused" 1 "$HERE/retain-dsyms.sh" "$T/out3" "$T/Stale.app"
expect "one bad app fails the whole set" 1 "$HERE/retain-dsyms.sh" "$T/out4" "$T/Good.app" "$T/Stale.app"
[ ! -f "$T/out4/UUIDS.txt" ] && echo "ok   no UUIDS.txt for a failed set" || { echo "FAIL UUIDS.txt written for a failed set"; fail=1; }

mv "$T" "$HOME/.Trash/test-retain-dsyms-$(date +%s)-$$"
[ "$fail" = 0 ] && echo "ALL PASSED"
exit "$fail"
