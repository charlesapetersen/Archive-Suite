#!/bin/bash
# shellcheck source-path=SCRIPTDIR
# Windowless scratch tests of Android USB and Wi-Fi Finish through the Mac receiver. No device, network service or API key.
# shellcheck source=require-unsandboxed.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/require-unsandboxed.sh"
set -euo pipefail
cd "$(dirname "$0")/.."

bin="${ARCHIVEPROC_TEST_BINARY:-$PWD/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app/Contents/MacOS/ArchiveProcessor}"
[ -x "$bin" ] || { echo "ArchiveProcessor is not built" >&2; exit 1; }

work=$(mktemp -d /tmp/aoa-test.XXXXXX)
work="$(cd "$work" && pwd -P)"
log="$work/app.log"
report="$work/result.txt"
scratch_token="$(/usr/bin/python3 -c 'import secrets; print("".join(secrets.choice("ABCDEFGHJKMNPQRSTUVWXYZ23456789") for _ in range(32)))')"
# shellcheck source=test-child.sh
source "$PWD/scripts/test-child.sh"
processor_test_init "$work"
ARCHIVEPROC_HEADLESS=1 ARCHIVEPROC_TEST_BACKUP_ROOT="$work/backup" AOA_TEST_ROOT="$work" \
    ANDROID_SERIAL=archive-aoa-test-no-device \
    processor_test_start pid "$bin" -LiveCaptureLANToken "$scratch_token" -LiveCaptureToken "${scratch_token:0:6}" >"$log" 2>&1

for _ in $(seq 1 45); do [ -f "$report" ] && break; sleep 1; done
if [ ! -f "$report" ]; then tail -80 "$log" >&2; exit 1; fi
cat "$report"
grep -q '^ALL PASS$' "$report"
