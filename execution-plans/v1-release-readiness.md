# Archive Suite 1.0 — Release Readiness Plan (`W50.rc`)

Written and approved by the owner on **2026-11-28**. Covers everything needed after (and in parallel with) the remaining 1.0 / Dec-1 / 1.1 queue items to ship a polished, trustworthy **Archive Suite 1.0** release without burning early users on preventable bugs.

## Locked owner decisions (2026-11-28)

1. **Apple Developer Program (`4.1`):** Enroll in the Apple Developer Program for **Developer ID signing and Apple notarization** of the combined macOS DMG (`release/build-suite-dmg.sh` already supports `SIGN_IDENTITY`, `TEAM_ID`, and `NOTARY_PROFILE`) and **TestFlight / signed distribution** of the iPhone capture companion (`ArchiveCaptureiOS`).
2. **Phone companions ship in 1.0 (`4.2`):** Both **Archive Capture for Android** (signed Release APK attached to the GitHub Release) and **Archive Capture for iPhone** (TestFlight / Apple Developer Program distribution) are part of the first release.
3. **Staged rollout — Closed Beta before Public 1.0 (`4.3`, Option A):**
   - **Stage 1 — Feature drain & freeze:** Complete the remaining 1.0 / Dec-1 items and the finite 1.1 (`W46.nice-to-have`) queue items, then freeze features. The research sweep (`W46.model-sweep`) and standing model evaluation (`W46.eval-new-models`) run independently of release readiness. All `W50.v2-release` items stay deferred to 2.0.
   - **Stage 2 — Release-hardening sprint (`W50.rc-*`):** Independent prep items (`W50.rc-known-issues-audit` through `W50.rc-onboarding-sample`) can run immediately; the convergence items (`W50.rc-docs-sync`, `W50.rc-clean-vm-smoke`, `W50.rc-older-macos-smoke`, `W50.rc-reverify`, `W50.rc-release-kit`) run once the finite 1.0/1.1 code items finish.
   - **Stage 3 — Owner dogfooding & Release Candidate (`W40.g-sessions`, `W40.i4`, `W40.h3`):** Finish the Processor guided session (`verification/sessions/processor-1.md`), iPhone Part B (`verification/sessions/iphone-1.md`), enroll/provision Developer ID + notarization + TestFlight, cut the signed & notarized `1.0.0-beta.1` DMG + signed Android APK + TestFlight iOS build, and dogfood from `/Applications` on real archival work. *(Crossing into real production use ends the "no production material / no migration paths" premise intentionally before external users depend on file formats.)*
   - **Stage 4 — Closed Beta (`W40.h4`) → Public `1.0.0` → Vision OCR retirement (`W42.int-s7-standalone`):** Share `1.0.0-beta.1` with 3–5 trusted historians/colleagues on other Macs/phones for 1–2 weeks using the Quick Start guide, sample scans, and **Help ▸ Report a Bug / Export Logs…**. Fix every `S1`/`S2` bug and sharp UX edge found in `1.0.0-rc.N`. Publish Public `1.0.0` only once a Release Candidate passes clean-VM verification, owner acceptance with reconciled ledgers, and closed beta with zero open `S1`/`S2` defects. Then run `W42.int-s7-standalone` to retire standalone Vision OCR and point its users to Archive Suite.
4. **Version line starts at `1.0.0` (`4.4`):** Public release line starts at **`1.0.0`** (with `1.0.0-beta.1`, `1.0.0-rc.1`, etc. for the closed beta). *Tagging note:* git currently holds three historical tags (`suite-v1.0.0`, `suite-v1.1.0`, `suite-v1.2.0`) from withdrawn private builds (`README.md`). `W50.rc-release-kit` specifies the exact, non-destructive tagging plan (e.g. a fresh tag namespace such as `v1.0.0-beta.1` / `archive-suite-v1.0.0` or explicit owner-approved retirement of the withdrawn tags) before `W40.h3` tags anything — never force-rewrite tags without owner confirmation.

---

## Work items (`W50.rc-*`)

### Group 1 — Independent release prep (runnable now; not invalidated by 1.1 features)

- **`W50.rc-known-issues-audit`** — Complete. The Advisor Range audit fix shipped in `cb909b93`. The three-app issue audit removed its stale queue pointer and confirmed the Gemma switch and no-break-space pairing entries already record their shipped fixes. The suspect ledger now records the S-025 fix (`5a0375d8`). See [SUITE_TODO_DONE.md](../SUITE_TODO_DONE.md) for verification.

- **`W50.rc-arch-and-notices`** — Complete. All three signed Release apps passed the Apple silicon,
  macOS 14, dylib and third-party notice audit. Processor's signed PDF helpers are built from pinned
  sources for the same target. See [SUITE_TODO_DONE.md](../SUITE_TODO_DONE.md) for verification.

- **`W50.rc-android-release` [S-M]** (`lane: processor`, `uses: build`):
  1. Add a repeatable signed Release APK script (`release/build-android-apk.sh`) that reads release keystore credentials from environment variables / Keychain (never committed), stamps `versionName` / `versionCode` matching the suite release (starting `1.0.0`), and produces `/tmp/ArchiveCapture-<ver>.apk` plus a documented keystore backup procedure so future releases upgrade in place without uninstalling.
  2. Verify R8/ProGuard keep rules and Release APK behavior (QR scan, LAN, USB, Drive relay, Compose UI, crash-free queue persistence) by installing and running the Release APK through `ArchiveProcessor/scripts/e2e-phone-mac.sh` on the emulator.

- **`W50.rc-ios-release-prep`** — Complete. `release/build-ios-archive.sh`, App Store Connect / TestFlight metadata, usage descriptions, and icon set are in place while keeping `ArchiveCaptureiOS/project.yml` unsigned for the `ios-build` gate. See [SUITE_TODO_DONE.md](../SUITE_TODO_DONE.md).

- **`W50.rc-update-check`** — Complete. Help ▸ Check for Updates… checks public GitHub releases on demand in all three Mac apps.
  Stable builds look for stable releases. Preview builds can also find published betas and RCs.
  The signed 1.0.0-rc.1 builds reached GitHub from the headless VM under their production entitlements,
  including App Sandbox for Reader and Notes. See [SUITE_TODO_DONE.md](../SUITE_TODO_DONE.md) for verification.

- **`W50.rc-local-seg-gate`** — Complete. Unpublished local 2B segmentation weights are cleanly gated until `W41.app-local-seg-publish` ships. See [SUITE_TODO_DONE.md](../SUITE_TODO_DONE.md).

- **`W50.rc-onboarding-sample`** — Complete. The [Quick Start](../docs/QUICK_START.md) uses the
  [sample ZIP](../docs/sample-mini-archive.zip), which contains five Library of Congress scans and credits.
  Use that ZIP for the clean-machine smoke and release kit. The cold-start audit is recorded in
  [SUITE_TODO_DONE.md](../SUITE_TODO_DONE.md).

### Group 2 — Post-1.1 convergence & verification (updated 2026-12-02 Neon review)

Owner updates (2026-11-30 and **2026-12-02**):
- **Done:** `W46.model-sweep-owner-gemini` (2026-12-03: 3.8 Flash ties 3.7 on owner-page dating and held-out rotation, `segbench-results/model-sweep-owner-gemini.md`). `W49.proc-remove-segment-json`, `W49.visionocrkit-drop-legacy-source`, `W40.reader-prose-more`, `W49.reader-fuzzy-search`, `W49.notes-editor-constructs`, `W49.proc-review-undo`, `W49.proc-resume-later-steps`, `W49.visionocrkit-swift6-cleanup`, `W49.proc-intel-compression`, `W49.proc-footnote-links-build`, and `W49.migration-kit-verify` are all complete.
- **Remaining in 1.0 RC scope:** `W49.proc-metadata-unified-apply` (unblocked once `W49.proc-metadata-consolidate-lead` completes on Claude + partial GPT; full GPT coverage split to `W49.proc-metadata-consolidate-lead-gpt` on Sat 2026-12-05), `W50.rc-android-release` (final 1-page Drive smoke after owner release-key sign-in), the 7 deep-dive S1/S2 audit fixes (`W49.reader-catalogue-undo-guard`, `W49.manual-review-processor-record-fix`, `W49.migration-kit-safety-and-scale`, `W49.notes-preview-s055`, `W49.notes-editor-typing-attrs`, `W49.reader-catalogue-edit-patch`, `W49.reader-segment-export-budget`), and **`Agent Tools` in the 1.0 DMG (owner Option B, 2026-12-02):** `W51.agent-scale-and-cancel` + `W51.agent-dmg-audit-and-version` (requires `npm install -g @anthropic-ai/mcpb@2.1.2` on the DMG build host; `W50.rc-clean-vm-smoke` verifies `Agent Tools` alongside the three `.app`s and `W50.rc-release-kit` documents `.mcpb` distribution signing).
- **Decoupled to next release (owner, 2026-12-02):** `W46.newspaper-photo-truth`, `W49.proc-read-flag-newspaper-app`, and `W49.proc-read-flag-newspaper-whole-app` no longer block `W50.rc-reverify`.
- **Cross-family pre-RC review (owner, 2026-12-02, Decision 3):** Pair two different model families for the pre-RC delta architecture review (`W49.proc-arch-review`) and `W50.rc-reverify` sign-off; require a failing test or cross-family refute-check for every finding.

- **`W50.rc-docs-sync`** — Complete. The suite and five app READMEs, Processor’s Settings
  Handbook, and onboarding copy describe the catalogue workflow, one-way legacy adoption, and
  1.0 install paths. The [Quick Start](../docs/QUICK_START.md) follows the current screens.
  Processor’s Settings uses six searchable tabs since Appearance moved into Processing.
  See [SUITE_TODO_DONE.md](../SUITE_TODO_DONE.md) for verification.

- **`W50.rc-clean-vm-smoke` [M · Tier-2]** (`lane: suite`, `uses: build,vm`):
  - Build `/tmp/ArchiveSuite-1.0.0-beta.1.dmg` in **Release** mode via `release/build-suite-dmg.sh`, transfer it to a **clean Tart VM** (no Xcode, no Homebrew, no local signing cert, no pre-seeded `Application Support` symlinks or caches), mount the DMG, drag all three `.app` bundles into `/Applications`, and verify end to end:
    - All three Release apps launch from `/Applications` with production sandbox + hardened runtime entitlements, zero missing dylibs, and zero `.ips` crash reports.
    - Processor runs Apple Vision + bundled `jbig2enc`/`qpdf`/PDFium on the public-domain sample scans and downloads VisionOCRKit helper models fresh from `visionocrkit-models-1`.
    - Real Launch Services cross-app handoffs from `/Applications`: Reader opens Processor output → triggers `Improve OCR` handoff to Processor; Reader copies `archivereader://` link → Notes creates a fresh `.archivenotes` library, inserts source block, previews PDF, and jumps back to Reader; OS dispatches `archivenotes://` back to Notes.
    - **Help ▸ Copy Diagnostics Info / Export Logs…** and **Check for Updates…** succeed under Release App Sandbox in all three apps.
  - Record evidence under `verification/evidence/core/W50.rc-clean-vm-smoke.md`; file `W40.fix-*` for any failure.

- **`W50.rc-older-macos-smoke` [M · Tier-2]** (`lane: suite`, `uses: build,vm`, added by owner **2026-12-03**):
  - After `W50.rc-clean-vm-smoke` passes on the current macOS clean VM, run the Release DMG smoke test in a clean older-macOS **Tart VM** — targeting **macOS 14 Sonoma** (the declared `LSMinimumSystemVersion` floor; or **macOS 15 Sequoia** if a Sonoma image/IPSW is unavailable on this host, recording the exact version tested and why) once disk space allows, and removing the temporary VM afterwards:
    - Mount the unpublished self-signed `/tmp/ArchiveSuite-1.0.0-beta.1.dmg` (deleted afterwards, matching the 2026-12-03 clean-VM authorization), drag all three `.app` bundles into `/Applications`, and confirm zero `.ips` crashes or missing-symbol/dyld failures under Release App Sandbox + hardened runtime (confirming weak-linked `FoundationModels` loads cleanly on macOS 14–15).
    - Verify Processor Apple Vision (`VNRecognizeTextRequestRevision3`) + bundled `jbig2`/`qpdf`/PDFium + fresh `visionocrkit-models-1` download on `docs/sample-mini-archive.zip`.
    - Verify graceful degradation of newer-OS features: `PageKindClassifier` / Settings Advisor "Measure document kinds" cleanly reports the macOS 26+ requirement, and `OnDeviceModelClient` (`apple-fm-27`) cleanly reports the macOS 27+ requirement.
    - Check app-managed local MLX runtime (`LocalModelSupervisor` / `mlx-vlm==0.7.4`) install/import on the older macOS version so any higher OS floor is caught before 1.0 and either guarded or documented.
    - Verify real Launch Services cross-app handoffs (`Reader ↔ Processor`, `Reader → Notes → Reader`, `archivereader://`, `archivenotes://`), **Diagnostics / Export Logs / Check for Updates** in Release sandbox, and `Agent Tools` (`archivesuite` CLI smoke).
  - Record evidence under `verification/evidence/core/W50.rc-older-macos-smoke.md`; file `W40.fix-*` for any failure, or feed any OS-floor / feature-availability findings into `W50.rc-docs-sync` and `W50.rc-release-kit` before Closed Beta (`1.0.0-beta.1`).

- **`W50.rc-older-macos-functional` [M · Tier-2]** (`lane: suite`, `uses: build,vm`, added by owner **2026-12-04**):
  - Follow-up to the launch-only `W50.rc-older-macos-smoke` while `TART_HOME="/Volumes/Archive Test/tart"` is attached: run the full functional pipeline (`docs/sample-mini-archive.zip` Apple Vision + `visionocrkit-models-1` + PDFium `Improve OCR` → Reader → Notes + real cross-app handoffs + Release-sandbox Diagnostics/Export Logs/Check for Updates), test `LocalModelSupervisor`'s `uv` + `mlx-vlm==0.7.4` (`--only-binary :all:`) wheel resolution & import on macOS 14 Sonoma, and perform a sighted Light/Dark screenshot audit of real windows (Processor main + 7-tab Settings + Settings Advisor macOS 26+/27+ notices, Reader collection/viewer/inspector, Notes browser/editor/preview) for pre-Liquid-Glass layout, toolbar chrome, contrast, and clipping. Record evidence in `verification/evidence/core/W50.rc-older-macos-functional.md`.

- **`W50.rc-sequoia-vm-smoke` [M · Tier-2]** (`lane: suite`, `uses: build,vm`, added by owner **2026-12-04**):
  - Clean **macOS 15 Sequoia** (`macos-sequoia-vanilla`) Tart VM verification on `TART_HOME="/Volumes/Archive Test/tart"` covering the same Release DMG install, functional `docs/sample-mini-archive.zip` pipeline, `mlx-vlm==0.7.4` wheel resolution/import, Release-sandbox checks, and sighted Light/Dark UI screenshot audit across all three apps. Record evidence in `verification/evidence/core/W50.rc-sequoia-vm-smoke.md`.

- **`W50.rc-reverify` [M-L · Tier-2]** (`lane: suite`, `uses: build,vm`):
  - Post-1.1 release-candidate verification pass (superseding Nov 26's `W40.h2`, run at RC HEAD with cross-family review sign-off):
    - Re-run every journey (`d1`–`d11`, Android Release APK E2E, iOS simulator E2E), full VM UI suites, layout/visual/accessibility sweeps (`e9`–`e13`), TSan/ASan (`e1`), and crash/leak harvest (`e2`).
    - Reconcile all four feature ledgers (`verification/reader.md`, `notes.md`, `processor.md`, `capture.md`): re-verify and clear the 7 stale `broken` rows (`R-12`, `R-13`, `R-16`, `P-17`, `P-23`, `P-39`, `P-48`), move every `fixed-pending-recheck` row to `works` (or file `W40.fix-*`), and audit remaining `unproven` rows so every 1.0 promise has current evidence or an explicit disposition (`unverifiable-here` / `dropped`).
  - **2026-12-06 checkpoint at product baseline `38456873f`.** The host test matrix, signed Release
    audit, Reader 4/4 and Notes 11/11 are recorded. Processor's focused run passed the keyboard,
    Quick Start, image sizing, migration and spread-split checks. The cloud-folder warning passed
    on isolated retry after the first run stopped in the file picker. All six Settings tabs
    passed the standalone Light and Dark tours. The cold Settings test failed twice after
    navigating to Appearance through search. A diagnostic with one extra test-only scroll
    passed the full sequence. R-16 and P-17 cleared their ledger re-checks.
  - **Still open.** Complete the remaining macOS 27.2 checks and ledger cases above, the phone
    journeys, and cross-family sign-off. The current RC also needs its clean Sonoma and Sequoia
    re-checks of Notes' first-launch library actions, Processor's onboarding, and the sample
    workflow. Earlier clean-guest smoke passes used an older build.
  - [RC verification evidence, counts and remaining checks](../verification/evidence/core/W50.rc-reverify.md).

- **`W50.rc-release-kit` [S]** (`lane: suite,docs`, `uses: light`):
  - Deliver the repeatable 1.0 release kit:
    - `release/RELEASE_CHECKLIST.md` (step-by-step for Apple Developer ID notarization, Android Release APK signing, TestFlight iOS upload, SHA-256 checksums, GitHub Release publishing, and post-release Vision OCR retirement `W42.int-s7-standalone`).
    - `release/make-checksums.sh` (generates `SHA256SUMS.txt` for the DMG, Android APK, and sample archive).
    - Draft release notes for **Closed Beta (`1.0.0-beta.1`)** and **Public `1.0.0`**, plus a 1-page beta-tester invite & feedback template pointing testers to **Help ▸ Report a Bug / Export Logs…**, and a 1-page cold-install student dogfooding rubric (`S1`, for `W50.rc-student-dogfood`).
    - Explicit, non-destructive git tag resolution plan for the existing historical `suite-v1.0.0`–`suite-v1.2.0` tags so `1.0.0-beta.1` and `1.0.0` publish cleanly with owner sign-off.

- **`W50.rc-student-dogfood` [S · OWNER]** (`lane: docs,suite`, `uses: light`, blocked on `W40.h3`, added 2026-12-04):
  - Once `W40.h3` cuts the notarized RC DMG + signed Android APK + TestFlight build, owner hands the 1-page cold-install dogfooding rubric (from `W50.rc-release-kit`) and RC builds to a history/humanities student (~6–8 hrs) to install cold from `docs/QUICK_START.md` and run a real mini-collection end-to-end (Capture → Processor → Reader → Notes → Zotero), feeding their friction log into Closed Beta fixes before Public `1.0.0` (`W40.h4`).

---

## Owner milestones (`## HOLD QUEUE`, updated 2026-12-02)

- **`W40.g-sessions`** — **CLOSED (2026-12-02, Decision 4):** Reader, Notes, and both parts of `processor-1` were returned and all 20 follow-ups shipped; remaining Mac re-checks fold into `1.0.0-beta.1` dogfooding.
- **`W40.h3` (Tier-3 Release Candidate — OWNER)** — blocked on `W40.h2`, `W49.proc-pdfium-notices`, and `W50.rc-release-kit`. Owner enrolls in Apple Developer Program (Developer ID + notarytool profile + App Store Connect/TestFlight), cuts notarized `1.0.0-beta.1` DMG + signed Android APK + TestFlight iOS build, and installs them in `/Applications` for dogfooding.
- **`W40.i4` (Real-iPhone Part B on TestFlight — OWNER)** — moved after `W40.h3` (blocks `W40.h4`) so Wi-Fi + Drive relay are verified directly on the TestFlight `1.0.0-beta.1` build.
- **`W40.h4` (Owner Acceptance + Closed Beta Pass — OWNER)** — blocked on `W40.h3` and `W40.i4`. Owner completes acceptance pass with the reconciled ledgers, runs the 3–5 person Closed Beta (`1.0.0-beta.1` → `1.0.0-rc.N`), confirms zero open `S1`/`S2` defects, and publishes Public `1.0.0`.
- **`W42.int-s7-standalone` (OWNER)** — blocked on `W40.h4`. Retires standalone Vision OCR once Archive Suite `1.0.0` is live.
