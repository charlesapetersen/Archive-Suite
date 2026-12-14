# `ops/gui/` — the sighted GUI-verification loop

Two complementary ways to verify what the apps actually **render**, not just what the
accessibility tree reports. XCUITest (and every XCUI-family driver, incl. Appium mac2) only sees
the a11y tree: an element *exists / is hittable*. It is blind to whether a PDF drew, a thumbnail
is blank, text is clipped, or a colour/layout is wrong — which for these document apps is most of
"is it right?". These tools close that gap.

## 1. Headless pixel guards (no permissions) — the default
`ArchiveReader/macOS/Tests/ArchiveReaderTests/RenderProbe.swift` + `DocumentRenderGuardTests.swift`.
Renders a SwiftUI view (`ImageRenderer`) or a PDF page (ArchiveCore `PDFThumbnailer`) to real
pixels **inside the unit bundle** and asserts on them (`assertRendersNonBlank`, `nonWhiteFraction`,
`meanLuminance`). No app launch, no TCC/Accessibility/automation prompt → runs in the autonomous
health-gate. This guards the shared **2-page PDF SPEC** (page 0 scan / page 1 OCR) — the one
contract an `element.exists` check can never protect. Reference-image diffs: `SnapshotTests.swift`
(pointfreeco/swift-snapshot-testing). Rendered PNGs are written to `$ARCHIVE_TEST_ARTIFACT_DIR`
(else a temp dir) and logged as `ARTIFACT <name>: <path>` — `Read` them to eyeball the result.

## 2. `capture-window.sh` — the live sighted loop (needs GUI-on)
For checks that need the running app (real interaction, a bug repro, whole-window layout). Grabs
the actual on-screen pixels of a window to a PNG you can `Read`. Requires the seeded Accessibility +
Screen-Recording grants (AGENTS.md → *GUI verification*).

```bash
# 1. launch pointed at a SCRATCH copy (never the real corpus — Reader Core Directive)
./launch.sh reader

# 2. drive by coordinate with cliclick (/opt/homebrew/bin/cliclick), keys/menus via osascript
cliclick c:640,400            # click
cliclick t:"hello"            # type

# 3. capture → read the shot → decide the next action → repeat
shot="$(ops/gui/capture-window.sh ArchiveReader)"   # prints the PNG path
#    (then Read "$shot")

# 4. quit when done
osascript -e 'quit app "ArchiveReader"'
```

Optional image ops (ImageMagick `magick` / `compare`, and `sips`) for cropping a region or diffing
two shots when a property check isn't enough.

**Rule of thumb:** reach for #1 (headless) first — it's permission-free and CI-safe. Use #2 for an
interactive check on *this* machine, and #3 (below) for full GUI tests **unattended / in the daemon**.

## 3. Headless Tart VM — full GUI tests off the physical screen (`vm-gui-runner.sh`)
#2 needs the host's one `WindowServer`, so it takes over your screen — unusable unattended. A **Tart**
macOS VM has its *own* virtual display, so XCUITest **and** the sighted pixel loop run entirely off your
monitor. This is the daemon-safe GUI lane.

**Run:** `ops/gui/vm-gui-runner.sh [reader|notes|processor] [xcuitest|sighted|both]` (default `reader both`; the app
argument is optional, so the old `vm-gui-runner.sh xcuitest` form still means "reader"). Artifacts (`.xcresult`, PNGs) land in
`~/.tart-mirror/vm-artifacts/<app>/` — `Read` the PNGs to eyeball renders. Drive the VM with
`tart exec <vm> …` (no SSH — the guest runs the Tart guest agent).

**Targeted runs: keep the guest up (`VM_KEEP=1`, W40.vm-macos27-runtime).** A plain call boots the guest, builds,
tests and shuts it down. `VM_KEEP=1 ONLY_TESTING=<App>UITests/<Class>[/<test>] ops/gui/vm-gui-runner.sh <app> xcuitest`
leaves it booted, and the next call from the same checkout, with the same artifact directory, reuses it: no boot,
and the warm DerivedData makes an unchanged build a few seconds. Measured 2026-11-12 on Notes' `SmokeUITest`: 82 s
of runner time with a boot, 21 s per call on the kept guest. A detached `vm-keep-reaper.sh` stops the guest
(cleanly, under the VM lock, never under a run) after 300 s with no run (`VM_KEEP_IDLE`), at once when the Mac's
memory pressure leaves normal, or when the calling `claude` session exits; `vm-gui-runner.sh stop` stops it now.
Its minute log is `~/.tart-mirror/vm-keep.log`. Between calls the guest's 6 GB sit outside the heavy lock (the
lock waits on every process in a run's session, so the kept guest runs in a session of its own); the pressure stop
is what bounds that. On a busy Mac it fires often: on 2026-11-12 another session's Xcode build took the heavy
lock between three separate calls and the guest was stopped each time at level 2. A plain call takes a kept
guest over and stops it at the end. A call that changes the generated project, mounts another checkout or runs
the sighted lane restarts it.

**Long lanes** (W40.vm-macos27-runtime). The guest's `xcodebuild test` runs through `tart_run_test`, which ends it
with SIGTERM when it sits 180 s idle after XCTest's top-level summary (the macOS 27.2 guest's build tool sat 25 min
there, ignoring SIGINT), or goes 1,500 s without output before one; each end is a `[guard]` line in the log, and
only the summary end can still give a verdict (the summary line's, never a green on failures). `VM_SPLIT=N` runs
the selection as at most N chunks balanced by measured test time, each in a freshly booted guest after one build
(`-enumerate-tests` names the tests, so none is dropped; `ops/gui/vm-chunks.py` plans the chunks from
`ops/gui/vm-test-times.tsv` and the gate's learned times, splitting a class into its tests only when it alone is over
a chunk's share); chunk logs, result bundles, crash reports and `sampler-<chunk>.tsv`
(host and guest load every `VM_SAMPLE` s) sit beside one combined `xcuitest.log`. Why split: the 2026-11-11 Notes lane
in one guest ran its late suites 3–4× slower (NotesGUITests 1,255 → 4,180 s, Smoke 4 → 64 s); the same tests in
4 fresh-guest chunks on 2026-11-12 ran at the baseline's speed (5,650 s against its 5,795 s; NotesGUITests 1,170 s,
Smoke 4 s), so the slowdown is the guest's, over a long run. Run a full lane as `VM_SPLIT=4`. The enumeration lists
the scheme's whole plan whatever `-only-testing` says, so the runner narrows it to the selectors itself; a killed
runner (TERM, INT, HUP) still stops its guest and drops the VM lock.

The load sampler has its own process group in the runner's session. It unblocks only TERM before launching
its shell, transport and sleep, so an inherited engine signal mask cannot hang teardown. `tart_sampler_stop`
verifies the direct child's ownership before signalling that group, gives TERM two seconds, then KILL two
seconds, and waits only after no live member remains. Inspection failures refuse signalling and fail cleanup;
load sampling never supplies or changes a test verdict. Scratch-only signal proof (also in `prove-vm-lane.sh`):
`python3 ops/autonomous/tests/prove-vm-sampler.py` (outside the Codex sandbox for process inspection).

**Index warning / recovery check (W23.m9-fu3):** the opt-in `CORRUPT_INDEX_FIXTURE=1` mode seeds only the
generated Reader or Notes fixture with 1 KiB of invalid SQLite bytes. Run the focused check per app:

```sh
CORRUPT_INDEX_FIXTURE=1 ops/gui/vm-gui-runner.sh reader xcuitest
CORRUPT_INDEX_FIXTURE=1 ops/gui/vm-gui-runner.sh notes xcuitest
```

Each check asserts that the warning appears, repairs only the marker-checked scratch cache, and confirms the
same app session clears the warning and repopulates search results. The ordinary fixture builders stay healthy
by default.

**Screenshots a UITest takes** land in `vm-artifacts/<app>/shots/` as `uitest-<name>.png`. A test **cannot**
write there itself — the XCUITest runner is **sandboxed**, so the `--dir=out:` share is not writable from
inside it (measured 2026-08-09, `W26.docs-fu1`). `FixtureUITestCase.captureScreenshot` therefore writes to the
runner's own temp dir and prints `[shot] <name>: wrote <path>`; `collect_shots` copies those out afterwards
over the *unsandboxed* `tart exec`. Don't route this through the result bundle instead: a failed or killed run
leaves the `.xcresult` **unfinalized**, and `xcresulttool` refuses one with no `Info.plist`.

**Crash and hang reports** (W40.e2). Every VM run — both lanes here and the health gate's — marks the guest
before the run and afterwards copies every `DiagnosticReports` file newer than the mark (user and system) to
`vm-artifacts/<app>/crashes/` (`crashes-sighted/`, or `crashes-attempt<n>/` for the gate). A crash or hang report
from one of our processes (`Archive*`, `xctest`) fails the run **even under `TEST SUCCEEDED`** — an app that dies
after its last assertion is exactly what the marker cannot see; the gate treats it as a failed attempt and retries
once like any other. Other processes' reports and `.diag` resource reports are copied and named, never fatal.
Helpers: `tart_crash_mark` / `tart_crash_harvest` in `tart-lib.sh`; real-guest proof: `vm-crash-harvest-probe.sh`.
Leaks are not a VM job: `ops/verify/leaks-harvest.sh` runs the unit suites under `leaks` on the host.

**Screen video** (W40.e13, measured 2026-10-17). `TRANSIENT_VIDEO=1` records the guest's display with in-guest
`screencapture -v` across the xcuitest lane (the app is built first, so the movie holds only the tests), and
`ops/gui/transient-frames.py vm-artifacts/<app>` scans it for flickers: a region that changes and returns within
250 ms, named by the `transient-mark:` transition it followed (`TransientCheck` prints one per action). It is the
confirmation for the accessibility-tree transient recorder: it sees what was drawn, so it catches an
inconsistency *between* sections that the recorder judges one at a time. Measured: it works under `--no-graphics`
(the agent's Screen Recording grant); variable frame rate, a frame per change, up to 60 fps (Reader median frame gap
16.7 ms, Notes 33.3 ms); ~35–40 MB per 2–3 minute suite. The movie carries no start time and its file appears only
when it is finished, so findings are placed by its whole-second `creation_time` (±0.5 s; transitions are seconds
apart). The planted blink is the largest finding in Reader and Notes (900–1,200 blocks, 100–180 ms). Expect noise
the script cannot tell from a defect: a sheet's crossfade and a sidebar's slide return to earlier pixels too, and
the Dock and the recorder's report panel (bottom 120 px, skipped by default) change constantly. Read the frames
(`--frames N` writes before/during/after PNGs) before filing anything.

**Reader's committed snapshot reference** is also guest-rendered. `SnapshotTests` is included in the default
Reader VM selector and compares there; it intentionally skips on the host because the two renderers differ.
For an intended visual change only, temporarily set its `recordMode` to `.all` and run the Reader VM lane.
The test records a uniquely named PNG in its sandbox-local tmp directory and the runner promotes it to
`__Snapshots__/` only after the VM test reports success. Restore `.missing` and run the lane again to compare;
never copy a reference from the host by hand.

**The guest: macOS 27.2 (26B123) with Xcode 27.2 (27B52), matching the host** (W40.vm-macos27, built
2026-11-06; before that it was Cirrus's `macos-tahoe-xcode:26.3` image, macOS 26.2 with Xcode 26.3). 4 CPUs,
6144 MB, a 100 GB ASIF disk, user `admin`/`admin` with passwordless sudo, SIP off, Spotlight indexing off,
auto-login, `Xcode_27.2.app` selected. Cirrus publishes no macOS 27 Xcode image, so it is built from the IPSW.
Rebuilding it (`tart` on the host, `vncdotool` in a venv at `~/.tart-mirror/vncenv`):
1. `tart create --from-ipsw <the 27.2 UniversalMac IPSW URL> --disk-size 100 --disk-format asif <name>`, then
   `tart set <name> --cpu 4 --memory 6144 --display 1920x1200`. The IPSW is ~25 GB, cached in
   `~/.tart/cache/IPSWs` (delete it afterwards).
2. Boot `--no-graphics --vnc-experimental` and click through the setup assistant over VNC with `vncdotool`,
   reading a capture after each step: no Apple Account, location off, analytics off, FileVault off, updates
   download-only. VNC-typed text loses Shift, so type only unshifted characters. Tart 2.33+ can skip the
   assistant with `--provisioning-opts` (Cirrus's `vanilla-golden-gate.pkr.hcl`); the host's Tart was 2.32.1.
3. From the guest Terminal, run a provisioning script from a `--dir` share: passwordless sudo, no sleep or screen
   lock, auto-login, the two loginwindow defaults below, `mdutil -a -i off`, and `tart-guest-agent` with its two
   launchd plists (`org.cirruslabs.tart-guest-agent` in LaunchAgents, `…-guest-daemon` in LaunchDaemons, binary
   at `/opt/homebrew/Cellar/tart-guest-agent/<ver>/bin`, linked from `/opt/homebrew/bin`). From then on use
   `tart exec`. The Reader and Notes fixture builders also need the `tag` CLI at `/opt/homebrew/bin/tag`; the
   host's Homebrew `Cellar/tag` copies across as is (it links only system frameworks). Without it every
   fixtured UITest fails with `FixtureMissing`. There is no Homebrew in the guest.
4. Xcode: `tar` the host's `/Applications/Xcode.app` into the share and unpack it in the guest as
   `/Applications/Xcode_27.2.app`. Copying the app straight off the virtio share breaks its framework symlinks
   ("Too many levels of symbolic links"), and Gatekeeper then calls it damaged. Then `xcode-select -s`,
   `xcodebuild -license accept`, `-runFirstLaunch`, `DevToolsSecurity -enable`, and
   `automationmodetool enable-automationmode-without-authentication`.
5. Recovery (`tart run --recovery`, Options, Utilities > Terminal): `csrutil disable`. Then seed the TCC grants
   for the agent (Accessibility, ScreenCapture, PostEvent, Microphone, SystemPolicyAllFiles) with Cirrus's
   `scripts/update-tcc-database.sh` (it knows macOS 27's new per-user TCC database location), and check with
   `ops/gui/vm-seed-accessibility.sh --check`.
The XCUITest runner has no Accessibility grant and `click()` posts a mouse event, so to check that assistive
technology can operate a control, run `ops/gui/vm-ax-press.swift` through `tart exec` while a test holds the
screen open. It tries AXPress or a writable expanded state alone (W50.rc2-notes-s217-verify).
`xcodegen` must be on the **host** — the runner generates the `.xcodeproj` into the mounted worktree; the
guest has no xcodegen.

⚠️ **Keep the guest booting to an EMPTY desktop.** macOS's *reopen at login* resume list survives
`tart stop`, so anything left running when the VM goes down is relaunched by `launchd` ~7 s into the next
boot — indefinitely, and invisibly. Measured on a fresh boot 2026-08-10, before any test had run:

```
358  application.com.archivenotes.app…      <- a stale APP-UNDER-TEST
360  VisionReaderGUI   364  VisionOCR   362  TextEdit   359  Terminal
```

Two of those cost real debugging time. The stale `ArchiveNotes` meant `notes:prerun` was deleting a
container out from under a live instance (now prevented by `tart_kill_app`, called before every prerun in
both lanes). The others arrived on 2026-08-08 from an unrelated project that used this VM for its own GUI
testing, and one of them held a 900×552 window in the middle of the screen during Archive Suite runs — it
is visible behind the app in `vm-artifacts/sighted-reader.png`. Disabled in the guest with:

```bash
defaults write com.apple.loginwindow TALLogoutSavesState -bool false
defaults write com.apple.loginwindow LoginwindowLaunchesRelaunchApps -bool false
```

Verified by rebooting: no `application.*` jobs in `launchctl list`, no stray GUI processes. If the guest
ever starts booting into apps again, that pair of defaults is the first thing to check — and note the
tests are only *partly* protected by `tart_kill_app`, which knows the apps in the per-app table and
nothing else.

**2026-11-26 (W49.reader-toolbar-undo): the defaults were still off, and the guest booted into apps anyway.**
A guest kernel panic at 09:01 left `/private/var/db/PanicReporter/current.panic`, so every boot showed
Diagnostics Reporter's "Your computer was restarted because of a problem" in the middle of the screen, and
macOS relaunched what had been open (Photos, Zotero, System Settings, Terminal; `application.*` jobs in
`launchctl list`). Every Reader UI test that clicked the Inspector failed `Not hittable` behind them, on
main as well. The fix, inside the guest: `killall` the strays, then shut down from inside the guest
(`sudo /sbin/shutdown -h now`) rather than `tart stop`, so nothing is relaunched. Move the panic out of the
way: `.contents.panic`, the `panic-full-*.panic` files and the `current.panic` link go into
`/Library/Logs/DiagnosticReports/Retired/`. They were kept there, in
`Retired/panic-acknowledged-20261126/`. Check `launchctl list | grep application.` and that link first
when a test fails `Not hittable` in the middle of the screen.

**2026-11-27 (W49.vm-guest-crash-dialog): it recurs, and the runner and the gate now clear it at every boot.**
The panics are the guest's own shutdown: `panic … Halt/Restart Timed Out @IOPlatformExpert.cpp:900` on 23, 26
and 27 Nov, each under `tart_stop_clean`'s in-guest `shutdown -h`. Almost every shutdown of this guest stalls
(a `shutdown_stall_*.shutdownStall` report per stop, 56 by 27 Nov), and a few run past the kernel's halt timeout.
A hard `tart stop` would avoid the stall but loses unflushed writes (W40.vm-macos27), so the stop stays as it
is. Instead, `tart_clear_panic` (tart-lib.sh; guest half `vm-clear-panic-guest.sh`) runs after the agent
answers on every boot. It copies any pending `panic-full-*.panic` to `vm-artifacts/guest-panics/`, moves the
reports and the link to `Retired/panic-acknowledged-<stamp>/`, and closes Diagnostics Reporter, and the run log
names the panic. Nothing is deleted. Diagnostics Reporter is a launchd `QueueDirectories` job on
`/var/db/PanicReporter/`, so it starts whenever that folder is not empty: that is why the alert returns at every
boot, and an empty folder keeps it away. The fix was proven on the genuine 08:17 panic: the runner cleared it at
boot and the four audit tests that had failed under the alert passed. `vm-clear-panic-probe.sh` checks the
clearing on the real guest: plant, clear, a hard power-off, then a clean restart. It cannot make the alert
itself come back, because the reporter rejects a planted copy ("Invalid launch"); its header has the detail.

**Why VNC for the sighted lane** (not in-VM `screencapture`/`cliclick`): a headless VM has **no capturable
display** until a viewer attaches (in-VM `screencapture` → "could not create image from display"), and in-VM
`cliclick` needs Accessibility TCC that's awkward to grant. So the sighted lane boots with
`--vnc-experimental` (a virtual display served over a local VNC port) and uses `vncdotool` from the host to
grab that framebuffer **and** inject clicks/keys — **VNC-injected input bypasses guest TCC entirely.** It
parses tart's one-shot `vnc://:PASS@127.0.0.1:PORT` from the launch log. (In-guest `screencapture -v` does record
a `--no-graphics` guest since the agent's Screen Recording grant — "Screen video", above; the sighted lane still
uses VNC for input.)

⚠️ **`--vnc-experimental` is not silent, and the boot mode is therefore PER LANE.** `tart run --help`: it uses
"Virtualization.Framework's VNC server **instead of** the built-in UI" — and tart then opens macOS
**Screen Sharing.app** at that endpoint, so a VM window appears on your display. It steals no input, but it is
unasked-for. The owner hit this on 2026-07-30 when a session ran the *xcuitest* lane, which needs no pixels at
all. So:
- **xcuitest → `--no-graphics`** ("Don't open a UI window") — completely silent. The guest still has its own
  virtual display, which is why XCUITest works there; this only suppresses a *host* window. The health gate
  has always booted this way, which is why the gate never showed anything.
- **sighted → `--no-graphics --vnc-experimental`.** The two flags **compose**, which is the clean answer:
  tart still prints `VNC server is running at vnc://…` so `vncdotool` has a framebuffer to grab, and **no
  viewer is ever opened** — better than opening a window and closing it, which flashes. (A scoped
  `close_vm_viewer` remains as a guard in case a future tart reverts that behaviour; it only quits Screen
  Sharing if it was not already running before the boot, so a session of your own is never torn down.)

**Every boot also passes `--no-clipboard` (W9.g4-flake, 2026-10-11).** `tart run` shares the clipboard by
default, and the guest's `tart-guest-agent --run-agent` serves it, so a copy anywhere on the host replaces
the guest's general pasteboard. Tests that seed it and read it back (Notes G4/G5/G13/G16) then see host
text. G4 failed that way with `declined:noImageOnPasteboard`, reproduced on the first try with a host
`pbcopy` loop. `prove-vm-lane.sh` checks the runner and the gate for the flag.

Both verified end to end on 2026-07-30 with no window on the host at any point: `xcuitest` →
ArchiveReaderUITests **15/15** in the VM; `sighted` → `sighted-reader.png`, a real 2048×1536 capture of the
Reader on `AR-GUI-Fixture` (11 documents, tags, parsed dates, OCR-fail badges).

**GUI fixture:** fixtured Reader UITests need `ArchiveReader/scripts/make-gui-fixture.sh` (a tagged scratch
corpus at `~/Library/Application Support/ArchiveReader/AR-GUI-Fixture`). Its default generates 10 small,
text-bearing PDFs (plus one in `Box 2/`, outside the pinned top-level count, so the sidebar has a folder), so it works from a bare worktree mount; `AR_FIXTURE_SRC` is only an explicit optional
read-only sample override, and `AR_FIXTURE_DST` builds somewhere throwaway. Since `W26.scripts` (2026-08-07)
it neither `mdimport`s nor waits on `mdfind`: it reads the tags back off disk and **exits non-zero** if the
fixture is wrong. That matters most here — the guest boots with a cold Spotlight index, so the old poll could
only ever time out and warn. `ArchiveReader/scripts/test-fixture-scripts.sh` proves both Reader and Notes
GUI builders work with no source corpus (and still exercises Reader's separate corpus-backed smoke fixture
when that optional sample is locally present).

**THE GUEST'S SCREEN SIZE IS NOT THE VM'S CONFIGURED ONE (W21.vmgui-c, measured 2026-08-01).** `tart run
--no-graphics` attaches no display, so the guest's WindowServer boots at its headless default **1024×768** —
even though `tart get archive-gui-runner` reports `Display: 1920x1200`. That is small enough to break real
tests: the Notes browser needs ~1084 pt of width, so its window overflowed and ~92 pt was clipped off each
side, and four `ArchiveNotesUITests` failed as "not hittable" for two days while being tracked as product
bugs. **`tart_ensure_display` now raises the guest to `$TART_VM_DISPLAY` (default 1920×1200) right after the
guest-agent wait**, in `tart-lib.sh` so both entry points get it, via the guest-side helper
`ops/gui/vm-set-display.swift` (`CGConfigureDisplayWithDisplayMode`, `.permanently`, so later runs no-op).
It reports what actually took effect and WARNs — loudly, with the consequence named — rather than dying, since
Reader is green at either size. If you ever debug "element is not hittable" in this lane, print
`NSScreen.screens` and the window frame from the test **first**; `tart get` is not evidence about the guest.

**Status (2026-08-27):** the gate covers **every app with a UITest bundle** — Reader, Notes, and Processor.
Processor's new 4-check suite uses only a guest `mktemp` IN/OUT fixture and `ARCHIVEPROC_HEADLESS=1`: no corpus,
no API key, no CLI login, and no guest-Keychain access. It visibly checks the Anthropic wizard, multi-page
auto-re-OCR, and Local Agent wizard/cost panes; `processor sighted` confirms a normal headless launch draws with
no Keychain sheet. **Reader is 29/29 UI checks plus its 1/1 VM-only snapshot comparison, Notes is 21/21, and
Processor is 4/4 in the VM** (the current suite sizes), so the **warn tier**
(`AUTONOMOUS_GUI_VM_WARN_APPS`) is **empty by default** and a UITest failure in any app REDs the gate. Don't
re-add an app to it without a tracked item — a permanent warn tier is a disabled test with extra steps. The gate is **ON by default**
(`AUTONOMOUS_GUI_VM=0` disables); a missing VM / boot failure / guest-agent timeout **skips** (never parks), and
it REDs only on a reproducible `** TEST FAILED **` (retry-once). The daemon's gate runs **one chunk of one app**
per invocation (W40.vm-gate-unpause, 2026-11-13), rotating over app × chunk via its gitignored
`.maintenance/gui-vm-next-app` state (`<app> <chunk> <chunks>`, or `AUTONOMOUS_GUI_VM_STATE`); `AUTONOMOUS_GUI_VM_APPS`
can narrow the pool while diagnosing. On the macOS 27.2 guest no whole lane fits (Notes ~6,250 s of tests, Reader
~3,000 s) in the VM step's budget, so the gate builds once
(`build-for-testing`), enumerates, and runs one chunk of at most `AUTONOMOUS_GUI_VM_CHUNK` (600) estimated seconds
with `test-without-building`; every guest xcodebuild is capped to what is left of the step's
`AUTONOMOUS_GUI_VM_BUDGET` (1,400 s), and an attempt with no time left SKIPs. A cycle's chunk plan
(`.maintenance/gui-vm-plan-<app>`) is made at its chunk 0 and kept to its end, so a cycle runs every test once; a
test added mid-cycle joins the next chunk. The plan uses `ops/gui/vm-test-times.tsv` (measured 2026-11-06/12) and,
over it, the passed tests' times the gate learns (`.maintenance/gui-vm-test-times.tsv`). The retry reruns only the
failed tests' classes, and a RED names the `ONLY_TESTING=… vm-gui-runner.sh` command that reruns its chunk. A full
cycle is about twenty invocations. It retains each app's separate DerivedData,
prunes stale result bundles, and SKIPs before building when the guest has under 6 GiB free. Sessions also verify
view/interaction changes here off-screen — the old `gui-mode` flag was retired, GUI is unattended now
(CLAUDE.md loop step 2 + resume-prompt STEP 3.5), and `.claude/hooks/no-host-gui.sh` now *enforces* that for
unattended runs. VM TCC grants live on the VM's disk (re-apply if the VM is rebuilt).

**VM memory is 6144 MB (W35.vm-mem, measured 2026-10-07; was 8192).** Memory lives only in the VM's own
config — no script passes `--memory` — so `tart get archive-gui-runner` is the source of truth, and changing it
is `tart set archive-gui-runner --memory N` on a **stopped** VM, under `mac-heavy.lock`. The Mac has 18 GB; at
8 GB the VM used all of it while host swap reached 10.7 of 11.2 GB (2026-10-06). Three `xcuitest` runs per app
per size, interleaved, each under the heavy lock (lock wait excluded), 4 CPUs both ways:

| app | 8192 MB wall s (median) | 6144 MB wall s (median) | Δ median | in-guest test s, 8192 / 6144 (median) | result, both sizes |
|---|---|---|---|---|---|
| reader | 542 · 508 · 486 (**508**) | 494 · 2827 · 461 (**494**) | −3% | 422 / 416 | 31 passed + 1 skipped, every run |
| notes | 2114 · 1189 · 1148 (**1189**) | 1328 · 1207 · 1264 (**1264**) | +6% | 1104 / 1129 | **21–22 failed every run at BOTH sizes** (22, 21, 21 / 21, 21, 21); after the W35.vm-mem-fu1 fixes, 0 failed ×3 at 6144 MB (wall median 1046 s) |
| processor | 212 · 136 · 148 (**148**) | 132 · 123 · 116 (**123**) | −17% | 60 / 58 | 7 passed, every run |

Keep rule was "no run fails that passed at 8 GB, median no more than 25% slower" — met. The one 2827 s Reader
run spent its extra ~40 min outside test execution (its tests took 435 s, like the others); with no timestamps
in that log the cause is unknown, and the median absorbs it. Notes was already red at 8 GB (17 of its 21 are
`a seeded note row should populate the list`), so it adds timing but little pass/fail evidence. **Re-checked at
6144 MB once green (W35.vm-mem-fu1, 2026-10-08): three full `notes xcuitest` runs, 38 tests each (37 passed + 1 skipped), 0 failures and exit 0 every run; wall 1046 · 1057 · 1043 s (**1046**), in-guest test 956 · 974 · 968 s.**

**A wedged guest WindowServer looks like an app hang (W35.vm-mem-fu1).** Three full Notes runs on 2026-10-08
stopped at the same point, 13 passed and then G1 timing out on `Failed to get matching snapshots`, with the
next tests failing `does not have a process ID`. The app was not at fault: the guest WindowServer was stuck in
a window capture's Metal submit (`ps` state `U`), every new app launch blocked in `SLSMainConnection`, and the
guest kernel log (`log show --predicate 'sender == "AppleParavirtIOSurface"'`) had `wire_host_mapping failed`
with `0xe00002d6` (kIOReturnTimeout). The **host** stopped servicing the VM's GPU surface mappings while its
swap stood at 4.5 of 5.1 GB. The same tests passed alone and in the next three full runs, with host swap
up to 5.6 GB, so the swap level alone does not predict it and the trigger is still unknown. If a Notes or Reader run
stops partway with snapshot timeouts, sample the guest WindowServer (`tart exec archive-gui-runner sudo -n
/usr/bin/sample <pid> 3`) and read that log before debugging the app. Peak host swap during a run (3.1–7.8 GB)
rose through the day with other machine load at both sizes and is not attributable to the VM. If 6 GB ever
looks like the cause of a failure, `tart set … --memory 8192` and rerun before debugging anything else.

**One table, one wait — `ops/gui/tart-lib.sh`.** The per-app config (project/scheme/test selectors/guest
DerivedData/app bundle/fixture + its builder/launch command/pre-run) and the guest-agent wait are **shared** by
`vm-gui-runner.sh` and `ops/autonomous/gui-vm-gate.sh`. That is load-bearing,
not tidiness: the guest-agent fix below originally landed in the gate *only*, leaving the interactive
runner — the script this README, the resume prompt, CLAUDE.md and AGENTS.md all point people at — broken in
exactly the way the gate had just been fixed. Adding an app is one block in that table.

Bugs found on 2026-07-30 that are worth not re-introducing:

- **The guest-agent race (why the gate silently ran nothing).** `tart ip --wait` returns when the guest has
  *networking*, but `tart exec` talks over a separate vsock control socket served by the Tart Guest Agent, which
  comes up **later**. The gate exec'd immediately and got *"Failed to connect to the VM using its control socket
  … is the Tart Guest Agent running?"*. Every exec in that run failed — including the fixture probe, which is why
  the log also claimed the fixture was missing. The gate now **polls `tart exec true` until the agent answers**
  (`AUTONOMOUS_GUI_VM_AGENTWAIT`, default 240s).
- **Skip ≠ pass.** The gate used to `exit 0` for "skipped" as well as "passed", so `health-gate.sh` printed a
  bare `✓ gui-vm` for a lane that had executed **zero tests**, and the reason went to a temp log shown only on
  RED. It now exits **3 = SKIPPED**, and `health-gate.sh` prints `⊘ … SKIPPED — <reason>` and appends
  `— but NOT VERIFIED: gui-vm` to the summary. Don't collapse that back into a two-state exit.

- **The sighted lane needs `vncdotool`, and its venv is not tracked.** `~/.tart-mirror/vncenv` had gone
  missing by 2026-07-30, so `vm-gui-runner.sh sighted` could not run at all. It is a plain venv — recreate
  with `python3 -m venv ~/.tart-mirror/vncenv && ~/.tart-mirror/vncenv/bin/pip install vncdotool`. The
  runner now fails with that exact command in the message instead of a bare "not found".
- **The guest has no accurate Vision text reader (measured 2026-12-10, S-240).** `VNRecognizeTextRequest` at
  `.accurate` throws `unknownError` on every call in the macOS 27.2 guest (no Neural Engine; the log says
  `IOServiceMatchingfailed for: AppleM2ScalerParavirtDriver`); `.fast` works. So any path that reads a page with
  accurate Vision (Apple Vision OCR, the image page's searchable layer, the printed note-link pass) fails there
  and reports it. Test that path on the host or headlessly, and have a journey check the guest
  (`NamesEstimateJourneyUITests.accurateVisionWorks`) rather than expect a Mac's result.
- **A failed in-VM fixture build is now LOUD.** It used to be `>/dev/null 2>&1 || true`, which is how an
  earlier unmounted source-path bug stayed invisible: the fixtured UITests just XCTSkipped and the suite
  still reported success. Same class as the silent green.

**Fixtures** are built inside the VM on demand (idempotent, scratch-only, persisting on the VM disk):
`ArchiveReader/scripts/make-gui-fixture.sh` → `AR-GUI-Fixture`, `ArchiveNotes/scripts/make-notes-fixture.sh` →
`AN-GUI-Fixture`. Both generate their text-bearing PDF input by default, so the VM mounts only the worktree
and artifact directory — never a real corpus. A deliberately requested real sample remains an optional,
read-only source override outside the normal lane; never mount anything under `~/Desktop/Google Drive`.

## 4. Exploratory VM sessions (`vm-explore.py`)

Use the existing `archive-gui-runner` scratch VM disk. Start with the VM stopped. The harness
boots it with `--no-graphics --vnc-experimental --no-clipboard` and keeps that guest up for the
whole session. It takes the Mac heavy-work lock before the shared GUI VM lock and releases
both after shutdown. Launch adapters are available for Reader, Notes, and Processor.

```sh
python3 ops/gui/vm-explore.py reader --out build/vm-explore/run-1 --limit 30 < actions.jsonl
```

For interactive exploration, omit the input redirection. After `000.png` and `000.ax.json`
appear, inspect them and send one JSON object per line on standard input. Each subsequent
PNG and AX summary shows the guest state after the action. Use a new output directory
under `build/vm-explore/` for each run. A script can close stdin. A live session can send
`{"kind":"finish"}`.

| Action `kind` | Fields besides `kind` and `intent` |
| --- | --- |
| `click`, `double-click`, `right-click` | `x`, `y` in the latest VNC PNG |
| `resize` | `x`, `y` of the window edge or corner, then `to_x`, `to_y` |
| `type` | `text` of up to 160 printable ASCII characters |
| `key` | `key` using vncdotool key names, for example `alt-f` for ⌘F on the pilot guest, or `esc` |

Write the expected user-visible effect in each action's `intent`. Use the paired PNG and
AX summary to check the effect before choosing another action. For example, after opening
a document, check that the document title and page content match before typing into Find.
An optional `settle` field gives slower actions 0.1–5 seconds before the capture (default 0.65).
The harness stops after the configured action or time limit, or when the target loses
foreground, windows or accessibility visibility. A failed action can be partially delivered,
so inspect the artifacts before replaying it. AX summaries are bounded and can omit controls.

The only host mounts are the checkout (read-only) and the new evidence directory. The
guest stages the generated Xcode project on its own disk so Xcode can write SwiftPM state.
It generates a synthetic seed and copies it to a private guest directory. The harness
compares relative PDF paths and SHA-256 hashes before launch and again after the app
stops. Finder tags and other metadata are outside this byte check. Read `result.json` for
the verdict, `actions.jsonl` and numbered artifacts for the trace, and `crash-harvest.txt`
and `crashes/` for diagnostic status and any reports. A clean run removes its guest
fixture. A failed run retains the guest fixture if it was created.

Run the lightweight harness checks with
`python3 -m unittest discover -s ops/gui -p test_vm_explore.py`.
