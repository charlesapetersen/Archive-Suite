# Phone↔Mac round-trip E2E (`scripts/e2e-phone-mac.sh`)

Exercises the whole Live Capture round-trip between both real apps, the Android companion and Mac Processor,
end to end. The default Debug run uses fixture injection and Gemini:

```
emulator (identical Android app)  ──LAN──▶  headless Mac (real Gemini OCR)
   inject known documents  ──▶  stream pages  ──▶  OCR → tag → PDF → finalize
                                          ──▶  assert tokens + years survived
```

It is distinct from the two things that already existed and each covers only *half*:
- `android-ui-drive.sh` — drives the phone UI + wire protocol against a **fake** Mac stub (no OCR).
- `LiveCaptureTestDriver` / `test-smoke.sh` — drive the **Mac** pipeline with no phone.

## What it proves
A known document photographed "on the phone" travels the real durable-queue + `(group,seq)` + ack
path to the Mac, is OCR'd by the real provider, tagged, rendered to a PDF, and finalized — by asserting
that each fixture's **unique OCR token** (e.g. `MEMO-ALPHA-4471`) and its **year** appear in the Mac's
finalized output. Both sides are checked (Mac output + per-doc phone screencaps).

The year may land in an output **filename** or a **Finder tag**, and `assert_mac.py` accepts either. ⚠️ Until
`W26.oracle` (2026-08-06) the tag half never actually fired: it read tags via `mdls`, and TESTOUT lives under
`/tmp` (below), which Spotlight does not index — so `mdls` returned `(null)` with exit 0 for correctly tagged
output, in every run. Tags now come from the xattr via `scripts/finder_tags.py`; the oracle **prints the tags
it read**, and if a year is missing while any tag read failed it says the check may be blind rather than
blaming tagging. Guarded by `./scripts/test-finder-tags.sh`, which needs no emulator, key or network.

## Why emulator + inject (not a physical phone)
A physical phone's camera is non-deterministic (framing/lighting/focus) and can't be driven unattended.
The Debug run feeds bundled documents through the real capture path via a debug-only shutter hook.
The signed Release run uses the emulator's camera feed. [Signed Release run](#signed-android-release-apk)

## The three seams it depends on
- **B1 (Android, debug-only):** at the shutter, if `filesDir/test_inject.jpg` exists, its bytes are used
  instead of the camera and routed through the same `addDocumentPhoto`/`captureMarker`; consumed per tap.
 Push the next image with `adb shell run-as com.archivelabapp.capture cp /data/local/tmp/inject.jpg files/test_inject.jpg`.
- **B2 (Mac, env-gated — prod-unchanged when unset), all requiring `LIVECAPTURE_AUTOSTART=1`:**
  - `ARCHIVEPROC_HEADLESS` + `LIVECAPTURE_OCRKEY=<key>` → OCR key for the headless live pipeline (used only if the Keychain is empty).
  - `LIVECAPTURE_AUTOSKIPTAGS=1` → auto-resolve each Mac tag card via the existing `skipMacTags` (LLM tags, no GUI).
  - `LIVECAPTURE_AUTOFINALIZE=1` → on `POST /session/complete` → drain-gated `requestFinish`→`finalize`, then write `DONE.txt`.
  - `LIVECAPTURE_TESTOUT=<dir>` → isolated output dir + where `DONE.txt` lands (never the real corpus).
- **B3:** this orchestrator + `assert_mac.py` + `pdftext.swift` + `e2e-fixtures/` (known docs + `ground_truth.json`).
  The LAN `LIVECAPTURE_READY` line publishes both the listener port and the high-entropy bearer the receiver
  authenticates, so the orchestrator never reads the running app's persisted defaults. It redacts that bearer
  from READY and Mac-log artifacts immediately after pairing; the app's stderr readiness line is redacted too.
  The distinct file-relay READY line intentionally keeps the six-character Drive-relay `token`. The filled
  pairing form is deliberately not screenshot: it contains the persistent LAN bearer.

The companion has **no session-finish UI** (it finishes per-segment; whole-session finalize is a Mac
action), so the harness itself sends `POST /session/complete` over the documented Bearer route.

## When to run
The **Tier-2 functional gate** for `Capture/`/`Net/` and the phone↔Mac protocol — run it after changes
there, and before a release that touches Live Capture. **Not** a per-commit or CI check: it needs a live,
awake Mac + the emulator and spends a little on OCR. For a cheap every-commit gate use `test-smoke.sh`.

## Run
```bash
export OCR_KEY="<gemini-key>"       # optional; falls back to the Keychain Gemini key
caffeinate -di ArchiveProcessor/scripts/e2e-phone-mac.sh
```
Prereqs: `ap_test36` AVD + the android-36 system image installed; the Mac free/awake (it's a live GUI app);
xcodegen on PATH. Artifacts (raw backup, screencaps, `mac.log`, `REPORT.txt`, finalized `out/`) all land in a
new, owner-private `/tmp/ap-e2e-*` dir (`E2E_RUNDIR` must name a nonexistent path with that prefix). Exit 0
= PASS. `KEEP_EMU=always|onfail|never` controls emulator teardown (default `onfail`).

## Signed Android Release APK

Build the signed APK. [Android release instructions](../ArchiveCapture/README.md#release-builds-for-testers)
Run both routes from the suite root, with no other emulator running:

```bash
caffeinate -di ArchiveProcessor/scripts/e2e-phone-mac.sh --android-release /tmp/ArchiveCapture-1.0.0.apk
caffeinate -di ArchiveProcessor/scripts/e2e-phone-mac.sh --android-release /tmp/ArchiveCapture-1.0.0.apk --usb
```

Use an Android emulator that supports the `imagefile:` camera mode.
[Android Emulator command-line options](https://developer.android.com/studio/run/emulator-commandline)
The harness verifies the APK signature and manifest, starts a headless read-only AVD, and feeds a
synthetic pairing QR and a known memo through the actual Android camera. It uses on-device Apple Vision
on the Mac and checks the resulting PDF for the memo's token and year. The USB run drops `adb reverse` before
the shutter, force-stops and relaunches the app, checks that the pending capture is still available, then
restores the tunnel and verifies the PDF. The temporary emulator is stopped after the run.

For the Drive relay smoke test, build with the OAuth client registered to the actual release key's
fingerprint, and use the same test Google account on both apps. In Cloud mode, scan, capture one test
page, finish the segment, and verify the Mac receives and files it with direct phone-to-Mac networking
unavailable. [Google OAuth setup](../ArchiveCapture/README-oauth.md)

## The iPhone companion (`--ios`, W40.i3)
`e2e-phone-mac.sh --ios` runs the same Mac side, fixtures and assertions against the iPhone companion in a
headless iOS simulator (`ios-sim-drive.sh`: `simctl boot`, never Simulator.app). Needs an iOS simulator runtime
(`xcodebuild -downloadPlatform iOS`, about 8 GB). The simulator has no camera and no `adb input`, so the app's
DEBUG-only harness (`ArchiveCaptureiOS/.../Debug/E2EHarness.swift`, absent from Release) supplies B1's twin —
`Documents/test_inject.jpg` at the shutter — plus pairing from a launch payload and a driver that runs shutter,
End segment and Skip per fixture; the script stages the fixtures and follows `Documents/e2e-status.txt`. It does
not tap buttons, so the UI wiring is not covered. The connected shot and each page's shot must all differ, or
the phone side fails (`STALE screencaps`: the app drew no new frame, `W40.i3-fu-shots`). The camera-less
simulator shows "No camera on this device." where the preview would be. Evidence:
`verification/evidence/capture/W40.i3-ios-e2e.md`.

## The iPhone over the cable (`--ios --cable`, W40.i-usb-build)
`e2e-phone-mac.sh --ios --cable` runs the same flow over the iPhone's USB route. `scripts/fake-usbmuxd.py` stands in
for macOS's usbmuxd, reporting one USB device; the Mac's real `USBMuxBridge` is pointed at it (DEBUG-only
`ARCHIVE_USBMUX_SOCKET`), and each `Connect(48628)` it forwards lands in the real app's tunnel listener, because the
simulator shares the Mac's loopback. The app pairs in Cable mode from an empty-host payload (`ARCHIVECAP_E2E_CABLE=1`
through `connectCableFromQR`), so its only way to the Mac is its relay: 48629 → verified tunnel → bridge → server.
The script also fails the run if the fake served no `Connect`. Not covered: the real usbmuxd's forwarding and a
device's network stack. Evidence: `verification/evidence/capture/W40.i-usb-build-cable-e2e.md`.

## The iPhone app's own buttons (`e2e-ios-ui.sh`, W40.i-sim-ui)
`caffeinate -di scripts/e2e-ios-ui.sh` covers what `--ios` does not: it runs `ArchiveCaptureiOSUITests` (XCUITest,
real taps, in the same headless simulator) against the same real headless Mac. Six tests run in order on one install:
manual entry and each connect diagnostic; Box, Folder, two pages, End segment and the tag sheet's Q2 + 1962; Retry and
auto-retry with the Mac stopped and restarted; the app backgrounded and terminated with pages unsent; the Clear and
delete dialogs and Re-pair. The tests ask the script for Mac stops, restarts and finalizes through files in
`$RUN/ctl`. The camera seam is a feed directory (`ARCHIVECAP_UITEST_FEED`, DEBUG only). The script checks the Q2/1962
Finder tags, the heartbeat counts the Mac heard (`LIVECAPTURE_PHONE_PENDING`, headless only), and that every photo
taken was filed but the one deleted. It also ends the Xcode helpers xcodebuild leaves in its session, so the Mac heavy
lock is released (`W40.fix-heavy-run-xcode-helpers` is the real fix). Evidence:
`verification/evidence/capture/W40.i-sim-ui.md`.

## Cost
Tiny — 3 fixtures × `gemini-2.5-flash-lite` (a few cents). Isolated output; never touches the real corpus.

## Seeded capture recovery

Use the Debug builds and the bundled capture fixtures. The Mac runs windowless in Stage for Later, so the
test checks the handoff before OCR or final filing. The Android arm creates a read-only overlay of
`ap_test36`. The iPhone arm runs in the off-screen `archive-gui-runner` Tart guest, which needs
an installed iOS runtime. Both runners take the Mac-wide heavy lock.

```bash
ArchiveProcessor/scripts/capture-chaos.sh --seed 73 --scenario recovery
ArchiveProcessor/scripts/capture-chaos-ios-vm.sh --seed 73 --scenario recovery
```

Build the Mac Debug target using `ArchiveProcessor/macOS/build/DD` and run
`ArchiveProcessor/scripts/android-ui-drive.sh assemble` before the Android command. The iPhone runner
builds both Debug apps on the host, copies them to the guest, and copies reports out before
stopping it. The Android runner verifies the package ID in the Debug APK before starting the
emulator. The iPhone runner reads the bundle ID from the copied app's Info.plist. Run either
command outside the app-launch sandbox.

- `recovery` shuffles the three fixtures and uses the seed to choose when to kill the phone and whether
  to kill the Mac after the first segment. The phone loses its connection and the Mac declines to close
  the session while a page waits. The Mac also refuses a manifest write and a Trash move. Two pages of
  one document arrive out of order and are replayed.
- `queue-damage` corrupts the stopped phone's queue file with an unacknowledged JPEG still on disk. It
  requires the original bytes and a visible review status after relaunch, and checks the Mac never
  accepted that page while the link was down.
- `manifest-damage` damages an already-acknowledged Mac roster with the relay stopped. It checks the
  acknowledged original has a live recovery record after relaunch and reports whether its backup bytes
  still exist if the record is lost.
- `cable` and `cloud` re-pair a phone with a pending Wi-Fi upload and keep that route blocked. The cable
  paths use Android's USB debugging tunnel or the iPhone's real app relay with a fake usbmuxd. Cloud
  uses both apps' Drive relay clients with a local test server supplying the Drive REST responses.

Repeat `--seed` or `--scenario` to run their combinations. Each case gets a fresh phone installation and
backup tree. Its report names the seed, fixture order, observed faults, verdict and private scratch
directory. The receipt checks compare fixture hashes and the phone's saved group and sequence against
the Mac's durable manifest and JPEGs, including extra copies and segment boundaries. Each step has a
deadline. A matrix exits nonzero if any case fails and preserves the corresponding artifacts for replay.
The Cloud arm uses no Google account or credentials, all arms cost $0, and the scratch relay does not
perform OCR.
