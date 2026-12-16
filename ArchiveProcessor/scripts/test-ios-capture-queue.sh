#!/bin/bash
# test-ios-capture-queue.sh — host tests for the iOS companion's queue and session logic (W40.i-fix-ios-testable-core).
#
# The iOS app has no test target and no simulator runtime to host one, so its UI-free core
# (the shutter, CaptureQueue, CaptureModels and SessionStore) is compiled standalone with
# swiftc against ArchiveCaptureiOS/HostTests/CaptureQueueTests.swift and run on the Mac, as
# test-relay-golden.sh does for the network layer. The compiled files must stay free of UIKit, AVFoundation
# and Photos. The relay format encoder also lets the Processor's offline test read a marker from this queue.
# The reconnect test also runs the real view model with a local stalled transport and scratch settings.
# Both executables run offline with a scratch module cache.
set -uo pipefail
cd "$(dirname "$0")/.."
REPO="$PWD"; CAP="$REPO/ArchiveCaptureiOS/Sources/ArchiveCaptureiOS/Capture"; W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
HOST_TESTS="$REPO/ArchiveCaptureiOS/HostTests"
QUEUE_SOURCES=(
  "$CAP/../Camera/CaptureShutter.swift" "$CAP/CaptureQueue.swift" "$CAP/CaptureModels.swift" "$CAP/SessionStore.swift"
  "$CAP/../Net/"{DriveOAuthConfig,MacEndpoint,RelayObjectFormat}.swift
)
cp "$HOST_TESTS/CaptureQueueTests.swift" "$W/main.swift"

echo "=== iOS CaptureQueue host tests (swiftc standalone) ==="
if ! swiftc -module-cache-path "$W/module-cache" "${QUEUE_SOURCES[@]}" \
     "$CAP/../Net/DriveTokenStore.swift" "$HOST_TESTS/ThrowawayDefaults.swift" "$W/main.swift" \
     -o "$W/run" 2>"$W/swiftc.err"; then
  echo "  [FAIL] swiftc:"; head -20 "$W/swiftc.err"; echo ""; echo "IOS CAPTURE QUEUE: FAIL ❌"; exit 1
fi
if ! "$W/run"; then echo ""; echo "IOS CAPTURE QUEUE: FAIL ❌"; exit 1; fi
if ! swiftc -module-cache-path "$W/module-cache" -parse-as-library "${QUEUE_SOURCES[@]}" \
     "$CAP/CaptureViewModel.swift" "$CAP/../Net/"{DriveClient,DriveRelayTransport,MacClient,SegmentTransport}.swift \
     "$HOST_TESTS/CaptureReconnectDrainTests.swift" "$HOST_TESTS/ThrowawayDefaults.swift" -o "$W/reconnect" 2>"$W/swiftc.err"; then
  echo "  [FAIL] swiftc:"; head -40 "$W/swiftc.err"; echo ""; echo "IOS CAPTURE QUEUE: FAIL ❌"; exit 1
fi
if "$W/reconnect"; then echo ""; echo "IOS CAPTURE QUEUE: PASS ✅"; exit 0
else echo ""; echo "IOS CAPTURE QUEUE: FAIL ❌"; exit 1; fi
