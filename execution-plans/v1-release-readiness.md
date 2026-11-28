# Archive Suite 1.0 — Release Readiness Plan (`W50.rc`)

Written and approved by the owner on **2026-11-28**. Covers everything needed after (and in parallel with) the remaining 1.0 / Dec-1 / 1.1 queue items to ship a polished, trustworthy **Archive Suite 1.0** release without burning early users on preventable bugs.

## Locked owner decisions (2026-11-28)

1. **Apple Developer Program (`4.1`):** Enroll in the Apple Developer Program for **Developer ID signing and Apple notarization** of the combined macOS DMG (`release/build-suite-dmg.sh` already supports `SIGN_IDENTITY`, `TEAM_ID`, and `NOTARY_PROFILE`) and **TestFlight / signed distribution** of the iPhone capture companion (`ArchiveCaptureiOS`).
2. **Phone companions ship in 1.0 (`4.2`):** Both **Archive Capture for Android** (signed Release APK attached to the GitHub Release) and **Archive Capture for iPhone** (TestFlight / Apple Developer Program distribution) are part of the first release.
3. **Staged rollout — Closed Beta before Public 1.0 (`4.3`, Option A):**
   - **Stage 1 — Feature drain & freeze:** Complete the remaining 1.0 / Dec-1 items and the finite 1.1 (`W46.nice-to-have`) queue items, then freeze features. The research sweep (`W46.model-sweep`) and standing model evaluation (`W46.eval-new-models`) run independently of release readiness. All `W50.v2-release` items stay deferred to 2.0.
   - **Stage 2 — Release-hardening sprint (`W50.rc-*`):** Independent prep items (`W50.rc-known-issues-audit` through `W50.rc-onboarding-sample`) can run immediately; the convergence items (`W50.rc-docs-sync`, `W50.rc-clean-vm-smoke`, `W50.rc-reverify`, `W50.rc-release-kit`) run once the finite 1.0/1.1 code items finish.
   - **Stage 3 — Owner dogfooding & Release Candidate (`W40.g-sessions`, `W40.i4`, `W40.h3`):** Finish the Processor guided session (`verification/sessions/processor-1.md`), iPhone Part B (`verification/sessions/iphone-1.md`), enroll/provision Developer ID + notarization + TestFlight, cut the signed & notarized `1.0.0-beta.1` DMG + signed Android APK + TestFlight iOS build, and dogfood from `/Applications` on real archival work. *(Crossing into real production use ends the "no production material / no migration paths" premise intentionally before external users depend on file formats.)*
   - **Stage 4 — Closed Beta (`W40.h4`) → Public `1.0.0` → Vision OCR retirement (`W42.int-s7-standalone`):** Share `1.0.0-beta.1` with 3–5 trusted historians/colleagues on other Macs/phones for 1–2 weeks using the Quick Start guide, sample scans, and **Help ▸ Report a Bug / Export Logs…**. Fix every `S1`/`S2` bug and sharp UX edge found in `1.0.0-rc.N`. Publish Public `1.0.0` only once a Release Candidate passes clean-VM verification, owner acceptance with reconciled ledgers, and closed beta with zero open `S1`/`S2` defects. Then run `W42.int-s7-standalone` to retire standalone Vision OCR and point its users to Archive Suite.
4. **Version line starts at `1.0.0` (`4.4`):** Public release line starts at **`1.0.0`** (with `1.0.0-beta.1`, `1.0.0-rc.1`, etc. for the closed beta). *Tagging note:* git currently holds three historical tags (`suite-v1.0.0`, `suite-v1.1.0`, `suite-v1.2.0`) from withdrawn private builds (`README.md`). `W50.rc-release-kit` specifies the exact, non-destructive tagging plan (e.g. a fresh tag namespace such as `v1.0.0-beta.1` / `archive-suite-v1.0.0` or explicit owner-approved retirement of the withdrawn tags) before `W40.h3` tags anything — never force-rewrite tags without owner confirmation.

---

## Work items (`W50.rc-*`)

### Group 1 — Independent release prep (runnable now; not invalidated by 1.1 features)

- **`W50.rc-known-issues-audit` [S]** (`lane: processor,reader,notes`, `uses: build,vm`):
  1. Reproduce and fix the intermittent light-mode contrast failure on Processor's Advisor Range tab (`W49.proc-audit-range-contrast-intermittent`, cited in `ArchiveProcessor/KNOWN_ISSUES.md` but missing from the queue).
  2. Audit all three `KNOWN_ISSUES.md` files for stale `(queued: …)` / `(asked: …)` tags (including already-shipped `W49.proc-gemma-external-switch`, `W49.adoption-nbsp-pairing`, and `W49.proc-audit-range-contrast-intermittent`), close already-fixed `S-025` in `verification/SUSPECTS.md`, and verify `lint-known-issues` passes with zero errors across the suite.

- **`W50.rc-arch-and-notices` [S]** (`lane: processor,suite`, `uses: build`):
  1. Build all three apps in Release via `release/build-suite-dmg.sh` and audit `lipo -archs` and `otool -L` across every `.app` binary and bundled helper (`jbig2`, `qpdf`, `libpdfium.a`, dylibs): zero references to `/opt/homebrew` or `/usr/local`, and verify consistent architecture slices.
  2. Enforce clear **Apple Silicon (M1+) & macOS 14+** requirements (`W49.proc-intel-compression` is deferred to 2.0, and local MLX/VisionOCRKit require Apple Silicon): ensure `project.yml` / Info.plist (`LSArchitecturePriority` / `arm64` build settings or explicit Intel startup guard) prevent Intel Macs from silently writing uncompressed PDFs or crashing on missing libraries.
  3. Audit all bundled third-party licenses/notices across Processor (`PDFium`, `jbig2enc`, `leptonica`, `qpdf`), Reader, and Notes, ensuring complete attribution files ship inside the app bundles and are reachable from the app Help / About or `ThirdParty/` bundle folder.

- **`W50.rc-android-release` [S-M]** (`lane: processor`, `uses: build`):
  1. Add a repeatable signed Release APK script (`release/build-android-apk.sh`) that reads release keystore credentials from environment variables / Keychain (never committed), stamps `versionName` / `versionCode` matching the suite release (starting `1.0.0`), and produces `/tmp/ArchiveCapture-<ver>.apk` plus a documented keystore backup procedure so future releases upgrade in place without uninstalling.
  2. Verify R8/ProGuard keep rules and Release APK behavior (QR scan, LAN, USB, Drive relay, Compose UI, crash-free queue persistence) by installing and running the Release APK through `ArchiveProcessor/scripts/e2e-phone-mac.sh` on the emulator.

- **`W50.rc-ios-release-prep` [S-M]** (`lane: processor`, `uses: build`):
  1. Prepare `ArchiveCaptureiOS` for Apple Developer Program + TestFlight distribution while keeping `ArchiveCaptureiOS/project.yml` unsigned (`CODE_SIGN_IDENTITY: "-"`) so the `ios-build` health gate stays green.
  2. Add `release/build-ios-archive.sh` (accepting `DEVELOPMENT_TEAM`, bundle ID, version `1.0.0`, build number, and export method via env) to produce a signed `.xcarchive` / `.ipa` ready for `xcrun altool` / Xcode Organizer TestFlight upload.
  3. Audit App Store Connect / TestFlight prerequisites: Info.plist usage strings (`NSCameraUsageDescription`, `NSLocalNetworkUsageDescription`, `NSBonjourServices`), `ITSAppUsesNonExemptEncryption`, full app icon set via `release/make-app-icons.swift ios`, and clean Release compilation (`-configuration Release -destination 'generic/platform=iOS'`).

- **`W50.rc-update-check` [S-M]** (`lane: suite`, `uses: build,vm`):
  1. Add a lightweight, zero-tracking **Check for Updates…** menu item in `ArchiveCoreUI` (wired into all three macOS apps beside `DiagnosticsCommands`) that fetches the latest GitHub Release metadata for `charlesapetersen/Archive-Suite`, compares semantic versions (including `-beta.N` / `-rc.N` pre-releases vs `1.0.0`), and offers to open the release download page when a newer version exists (or reports up to date / offline cleanly).
  2. Unit-test version parsing/comparison and mocked HTTP responses (`URLProtocol`), and verify menu wiring and App Sandbox outbound network entitlement behavior across all three apps.

- **`W50.rc-local-seg-gate` [XS]** (`lane: processor`, `uses: build`):
  1. Verify whether `charlesapetersen/archive-suite-seg-qwen3.5-2b-8bit` is live on Hugging Face (`W41.app-local-seg-publish`).
  2. Until those weights are published, ensure fresh 1.0 users cannot select a guaranteed-to-fail local 2B segmentation download: gate/hide the unpublished download route cleanly (or show a clear "not yet published" status and steer to working routes) with a unit test, and remove the gate automatically or via a one-line flip once `W41.app-local-seg-publish` completes.

- **`W50.rc-onboarding-sample` [M]** (`lane: suite`, `uses: build,vm`):
  1. Audit cold first-run states in all three apps when a user starts with **zero** existing archive data (including opening Reader or Notes *before* Processor): confirm every empty state, first-launch notice, and folder/library prompt gives a clear next step with no jargon or dead ends.
  2. Assemble a tiny, verified **public-domain sample mini-archive** (4–6 historical document scans with explicit public-domain provenance/credits, small enough to download in seconds) and a 5-minute **Quick Start Guide** (`docs/QUICK_START.md`) walking a new historian through Processor → Reader → Notes (plus Live Capture) without risking their own files.

### Group 2 — Post-1.1 convergence & verification (blocked on finite 1.0/1.1 code items)

All four items below wait on the finite 1.0/Dec-1/1.1 code-changing items (`W49.proc-remove-segment-json`, `W49.visionocrkit-drop-legacy-source`, `W49.proc-metadata-unified-apply`, `W40.reader-prose-more`, `W49.reader-fuzzy-search`, `W49.notes-editor-constructs`, `W49.proc-review-undo`, `W49.proc-resume-later-steps`, `W49.visionocrkit-swift6-cleanup`, plus `W49.proc-read-flag-newspaper-app` and `W49.proc-read-flag-newspaper-whole-app` for full re-verification).

- **`W50.rc-docs-sync` [S-M]** (`lane: docs,suite`, `uses: light`):
  - Sweep root `README.md`, `ArchiveProcessor/README.md`, `ArchiveReader/README.md`, `ArchiveNotes/README.md`, `ArchiveCapture/README.md`, `ArchiveCaptureiOS/README.md`, and in-app Help / first-launch copy so there are zero contradictions with the shipped 1.0 apps:
    - Remove obsolete Finder-tag writing/mirroring claims (`W49.storage-finder-drop-mirror`) and clearly explain catalogue-native `.archivesuite.json` companions + one-way legacy Finder-tag adoption.
    - Update Processor README for the redesigned 5-tab Settings, app-managed local MLX models, searchable + 2-page PDFs, and unified metadata.
    - Remove stale "in active development ahead of user testing" disclaimers, state Apple Silicon (M1+) & macOS 14+ clearly, document notarized DMG + Android APK + iPhone TestFlight installation, and link to `docs/QUICK_START.md`.

- **`W50.rc-clean-vm-smoke` [M · Tier-2]** (`lane: suite`, `uses: build,vm`):
  - Build `/tmp/ArchiveSuite-1.0.0-beta.1.dmg` in **Release** mode via `release/build-suite-dmg.sh`, transfer it to a **clean Tart VM** (no Xcode, no Homebrew, no local signing cert, no pre-seeded `Application Support` symlinks or caches), mount the DMG, drag all three `.app` bundles into `/Applications`, and verify end to end:
    - All three Release apps launch from `/Applications` with production sandbox + hardened runtime entitlements, zero missing dylibs, and zero `.ips` crash reports.
    - Processor runs Apple Vision + bundled `jbig2enc`/`qpdf`/PDFium on the public-domain sample scans and downloads VisionOCRKit helper models fresh from `visionocrkit-models-1`.
    - Real Launch Services cross-app handoffs from `/Applications`: Reader opens Processor output → triggers `Improve OCR` handoff to Processor; Reader copies `archivereader://` link → Notes creates a fresh `.archivenotes` library, inserts source block, previews PDF, and jumps back to Reader; OS dispatches `archivenotes://` back to Notes.
    - **Help ▸ Copy Diagnostics Info / Export Logs…** and **Check for Updates…** succeed under Release App Sandbox in all three apps.
  - Record evidence under `verification/evidence/core/W50.rc-clean-vm-smoke.md`; file `W40.fix-*` for any failure.

- **`W50.rc-reverify` [M-L · Tier-2]** (`lane: suite`, `uses: build,vm`):
  - Post-1.1 release-candidate verification pass (superseding Nov 26's `W40.h2`, run at RC HEAD by an independent verifier):
    - Re-run every journey (`d1`–`d11`, Android Release APK E2E, iOS simulator E2E), full VM UI suites, layout/visual/accessibility sweeps (`e9`–`e13`), TSan/ASan (`e1`), and crash/leak harvest (`e2`).
    - Reconcile all four feature ledgers (`verification/reader.md`, `notes.md`, `processor.md`, `capture.md`): re-verify and clear the 8 stale `broken` rows (`R-12`, `R-13`, `R-16`, `P-17`, `P-23`, `P-39`, `P-48`, `P-50`), move every `fixed-pending-recheck` row to `works` (or file `W40.fix-*`), and audit remaining `unproven` rows so every 1.0 promise has current evidence or an explicit disposition (`unverifiable-here` / `dropped`).
  - Record evidence under `verification/evidence/core/W50.rc-reverify.md`.

- **`W50.rc-release-kit` [S]** (`lane: suite,docs`, `uses: light`):
  - Deliver the repeatable 1.0 release kit:
    - `release/RELEASE_CHECKLIST.md` (step-by-step for Apple Developer ID notarization, Android Release APK signing, TestFlight iOS upload, SHA-256 checksums, GitHub Release publishing, and post-release Vision OCR retirement `W42.int-s7-standalone`).
    - `release/make-checksums.sh` (generates `SHA256SUMS.txt` for the DMG, Android APK, and sample archive).
    - Draft release notes for **Closed Beta (`1.0.0-beta.1`)** and **Public `1.0.0`**, plus a 1-page beta-tester invite & feedback template pointing testers to **Help ▸ Report a Bug / Export Logs…**.
    - Explicit, non-destructive git tag resolution plan for the existing historical `suite-v1.0.0`–`suite-v1.2.0` tags so `1.0.0-beta.1` and `1.0.0` publish cleanly with owner sign-off.

---

## Owner milestones (`## HOLD QUEUE`)

- **`W40.g-sessions`** — finish `verification/sessions/processor-1.md` (ready 2026-11-28) and any follow-up fixes.
- **`W40.i4`** — finish `verification/sessions/iphone-1.md` Part B on a real iPhone.
- **`W40.h3` (Tier-3 Release Candidate — OWNER)** — blocked on `W40.h2`, `W49.proc-pdfium-notices`, `W40.g-sessions`, `W40.i4`, and `W50.rc-release-kit`. Owner enrolls in Apple Developer Program (Developer ID + notarytool profile + App Store Connect/TestFlight), cuts notarized `1.0.0-beta.1` DMG + signed Android APK + TestFlight iOS build, and installs them in `/Applications` for dogfooding.
- **`W40.h4` (Owner Acceptance + Closed Beta Pass — OWNER)** — blocked on `W40.h3`. Owner completes acceptance pass with the reconciled ledgers, runs the 3–5 person Closed Beta (`1.0.0-beta.1` → `1.0.0-rc.N`), confirms zero open `S1`/`S2` defects, and publishes Public `1.0.0`.
- **`W42.int-s7-standalone` (OWNER)** — blocked on `W40.h4`. Retires standalone Vision OCR once Archive Suite `1.0.0` is live.
