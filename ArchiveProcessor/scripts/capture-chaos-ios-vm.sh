#!/usr/bin/env bash
# Run the iPhone lane on the shared off-screen Tart guest.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/require-unsandboxed.sh"
. "$HERE/../../ops/gui/tart-lib.sh"
ROOT="$(cd "$HERE/../.." && pwd)"
VM=archive-gui-runner
ART="$(mktemp -d /tmp/ap-capture-chaos-ios.XXXXXXXX)"
tart_require
echo "iPhone pilot artifacts: $ART"
for app in macOS ArchiveCaptureiOS; do
    (
        cd "$ROOT/ArchiveProcessor/$app"
        xcodegen generate
        if [ "$app" = macOS ]; then
            xcodebuild -scheme ArchiveProcessor -configuration Debug -derivedDataPath ./build/DD build
        else
            xcodebuild -scheme ArchiveCaptureiOS -destination 'generic/platform=iOS Simulator' \
                -configuration Debug -derivedDataPath ./build/DD build
        fi
    ) >"$ART/build-$app.log" 2>&1 || { tail -35 "$ART/build-$app.log" >&2; exit 1; }
done
tart_lock_acquire 120 || { echo "The off-screen VM is in use" >&2; exit 1; }
booted=0
cleanup() {
    if [ "$booted" = 1 ]; then
        tart_stop_clean "$VM" 20
    fi
    tart_lock_release
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if ! tart list | awk -v vm="$VM" '$2 == vm && $NF == "stopped" { found = 1 } END { exit !found }'; then
    echo "A stopped $VM guest is required" >&2
    exit 1
fi
tart run "$VM" --no-graphics --no-clipboard --dir="chaos-repo:$ROOT:ro" --dir="chaos-results:$ART" \
    >"$ART/tart.log" 2>&1 &
booted=1
tart_wait_agent "$VM" 150 || { echo "The off-screen VM guest agent did not answer" >&2; exit 1; }
remote_status=0
tart exec -i "$VM" /bin/bash -s -- "$@" <<'GUEST' || remote_status=$?
set -euo pipefail
export PATH="/opt/homebrew/bin:$PATH"
export ARCHIVE_UNATTENDED=1
repo="/Volumes/My Shared Files/chaos-repo"
results="/Volumes/My Shared Files/chaos-results"
scratch="$(mktemp -d /tmp/capture-chaos-source.XXXXXXXX)"
cleanup() {
    case "$scratch" in /tmp/capture-chaos-source.*) rm -rf "$scratch";; esac
}
trap cleanup EXIT
# Copy only the app products and harness inputs. This keeps compiler memory and intermediates out
# of the guest, which exclusively hosts the simulator and the scratch relay.
for app in \
    ArchiveProcessor/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app \
    ArchiveProcessor/ArchiveCaptureiOS/build/DD/Build/Products/Debug-iphonesimulator/ArchiveCaptureiOS.app; do
    mkdir -p "$scratch/$(dirname "$app")"
    ditto "$repo/$app" "$scratch/$app"
done
mac_app="$scratch/ArchiveProcessor/macOS/build/DD/Build/Products/Debug/ArchiveProcessor.app"
codesign --force --sign - --preserve-metadata=entitlements "$mac_app"
mkdir -p "$scratch/ArchiveProcessor/scripts"
for input in capture-chaos.py fake-usbmuxd.py e2e-fixtures; do
    ditto "$repo/ArchiveProcessor/scripts/$input" "$scratch/ArchiveProcessor/scripts/$input"
done
set +e
python3 "$scratch/ArchiveProcessor/scripts/capture-chaos.py" --phone ios "$@" 2>&1 | tee "$results/pilot.log"
status=${PIPESTATUS[0]}
set -e
while IFS= read -r run; do
    case "$run" in
        /private/tmp/ap-capture-chaos-*)
            rsync -a "$run/" "$results/${run##*/}/" ;;
    esac
done < <(sed -n 's/^platform=ios .* artifacts=//p' "$results/pilot.log")
printf '%s\n' "$status" > "$results/verdict.pending"
mv "$results/verdict.pending" "$results/verdict"
exit "$status"
GUEST
if [ ! -f "$ART/verdict" ]; then
    echo "The guest did not record a pilot verdict (remote exit $remote_status). See $ART." >&2
    exit 1
fi
case "$(cat "$ART/verdict")" in
    0) exit 0 ;;
    *) exit 1 ;;
esac
