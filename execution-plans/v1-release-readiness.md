# Archive Suite 1.0 — Release Readiness Plan (`W50.rc`)

<!-- plan-manifest
plan: execution-plans/v1-release-readiness.md
closeout: W40.h4
items:
  - gemini-sweep: W46.model-sweep-owner-gemini (DONE)
  - ios-prep: W50.rc-ios-release-prep (DONE)
  - android-apk: W50.rc-android-release-apk-build (DONE)
  - clean-vm-smoke: W50.rc-clean-vm-smoke (DONE)
  - reverify: W50.rc-reverify (DONE)
  - docs-sync: W50.rc-docs-sync (DONE)
  - release-kit: W50.rc-release-kit (DONE)
  - beta2-cut: W50.beta2-cut (DONE)
  - tier2-signoff: W50.rc2-tier2-signoff (DONE)
  - tier3-signoff: W50.rc3-signoff (DONE)
  - iphone-pass: W40.i4 (OPEN, owner)
  - student-dogfood: W50.rc-student-dogfood (OPEN)
  - note-link-router: W52.proc-note-link-def-and-router (OPEN)
  - note-link-ship: W52.proc-note-link-vlm-ship (OPEN)
  - beta-triage: W50.beta-triage (STANDING)
  - arch-review: W49.proc-arch-review (STANDING)
  - public-1.0: W40.h4 (OPEN, closeout, owner)
-->

Written and approved by the owner on **2026-11-28**. Covers everything needed after (and in parallel with) the remaining 1.0 / Dec-1 / 1.1 queue items to ship a polished, trustworthy **Archive Suite 1.0** release without burning early users on preventable bugs.

## Locked owner decisions (2026-11-28)

1. **Apple Developer Program (`4.1`):** Enroll in the Apple Developer Program for **Developer ID signing and Apple notarization** of the combined macOS DMG (`release/build-suite-dmg.sh` already supports `SIGN_IDENTITY`, `TEAM_ID`, and `NOTARY_PROFILE`) and **TestFlight / signed distribution** of the iPhone capture companion (`ArchiveCaptureiOS`).
2. **Phone companions ship in 1.0 (`4.2`):** Both **Archive Capture for Android** (signed Release APK attached to the GitHub Release) and **Archive Capture for iPhone** (TestFlight / Apple Developer Program distribution) are part of the first release.
3. **Staged rollout — Closed Beta before Public 1.0 (`4.3`, Option A):**
   - **Stage 1 — Feature drain & freeze:** Complete the remaining 1.0 / Dec-1 items and the finite 1.1 (`W46.nice-to-have`) queue items, then freeze features. The research sweep (`W46.model-sweep`) and standing model evaluation (`W46.eval-new-models`) run independently of release readiness. All `W50.v2-release` items stay deferred to 2.0.
   - **Stage 2 — Release-hardening sprint (`W50.rc-*`):** Independent prep items (`W50.rc-known-issues-audit` through `W50.rc-onboarding-sample`) can run immediately; the convergence items (`W50.rc-docs-sync`, `W50.rc-clean-vm-smoke`, `W50.rc-older-macos-smoke`, `W50.rc-reverify`, `W50.rc-release-kit`) run once the finite 1.0/1.1 code items finish.
   - **Stage 3 — Owner dogfooding & Release Candidate (`W40.g-sessions`, `W40.i4`, `W40.h3`):** Enroll and provision Developer ID, notarization and TestFlight. Cut the notarized `1.0.0-beta.1` DMG with its matching libusb relink kit, the signed Android APK and TestFlight Beta 1. Dogfood from `/Applications` on owner-authorized working copies, finish the Mac re-checks from the guided sessions, then run iPhone Part B on TestFlight. *(Crossing into real production use ends the "no production material / no migration paths" premise intentionally before external users depend on file formats.)*
   - **Stage 4 — Closed Beta (`W40.h4`) → Public `1.0.0` → Vision OCR retirement (`W42.int-s7-standalone`):** Share `1.0.0-beta.1` with 3–5 trusted historians/colleagues on other Macs/phones for 1–2 weeks using the Quick Start guide, sample scans, and **Help ▸ Report a Bug / Export Logs…**. Fix every `S1`/`S2` bug and sharp UX edge found in `1.0.0-rc.N`. Publish Public `1.0.0` only once a Release Candidate passes clean-VM verification, owner acceptance with reconciled ledgers, and closed beta with zero open `S1`/`S2` defects. Then run `W42.int-s7-standalone` to retire standalone Vision OCR and point its users to Archive Suite.
4. **Version line starts at `1.0.0` (`4.4`):** Public release line starts at **`1.0.0`** (with `1.0.0-beta.1`, `1.0.0-rc.1`, etc. for the closed beta). The [tag plan](../release/TAG_PLAN.md) uses `archive-suite-v1.0.0-beta.1`, `archive-suite-v1.0.0-rc.N` and `archive-suite-v1.0.0` with owner approval at each cut. The withdrawn `suite-v1.0.0`, `suite-v1.1.0` and `suite-v1.2.0` refs retain their original targets.

5. **Closed Beta scope and operations (owner, 2026-12-09).** These calls update the staging above.
   - **The 1.1 label is dropped.** The former-1.1 app items start now in rough form and are part of the beta:
     `W52.proc-note-link-def-and-router`, `W49.proc-read-flag-newspaper-app`,
     `W49.proc-read-flag-newspaper-whole-app`, `W46.layout-photo-newspapers` and `W46.seg-general-eval-ship`.
     They use scan-only or model-agreed evidence, recorded in the bench results and not shown to users.
     Human-checked versions follow behind the 2.0 gate (`W46.newspaper-recheck-human`,
     `W46.seg-general-eval-human-recheck`).
   - **The beta cut waits for them.** `W50.beta2-cut` is the notarized build for the owner's testing and the
     Closed Beta. It waits for the rc2 sign-off, the beta operations items below and the five fold-in items.
     `W40.h3` was closed on 2026-12-06 with a local self-signed `1.0.0-beta.1` bundle that predates the rc2 fixes.
   - **Only fixes and named items change app code during the beta** (`W50.beta-freeze-guard`); lifted by the owner
     on 2026-12-16, so any item may change app code under the normal review rules. A release
     branch was considered and deferred to after Public 1.0 (`W50.v2-release-branch-decide`).
   - **Beta reports arrive through a private form** on the owner's personal Drive, with email as the
     fallback (`W50.beta-intake-app`, `W50.beta-triage`). Beta builds stop sending Report a Bug to the public
     GitHub page (`W50.beta-report-button`).
   - **Corpus-specific app code is retired now** (`W49.corpus-legacy-retire`). The owner tests with the
     Phase 1 converted slice; Phase 2 of the conversion stays behind its gate.
   - **The local note-linking model ships as an optional download** if it clears its recorded bars
     (`W52.proc-note-link-vlm-ship`). It does not block the cut.
   - **Notes' structure is confirmed settled.** The DEVONthink import is held until the owner says to start.
   - **First-run experience.** `W50.rc-first-run-owner-build` prepares a completely fresh install so the owner
     can see what a first-time user sees.

---

## Work items (`W50.rc-*`)

### Group 1 — Independent release prep (runnable now; not invalidated by 1.1 features)

- **`W50.rc-known-issues-audit`** — Complete. The Advisor Range audit fix shipped in `cb909b93`. The three-app issue audit removed its stale queue pointer and confirmed the Gemma switch and no-break-space pairing entries already record their shipped fixes. The suspect ledger now records the S-025 fix (`5a0375d8`). See [SUITE_TODO_DONE.md](../SUITE_TODO_DONE.md) for verification.

- **`W50.rc-arch-and-notices`** — Complete. All three signed Release apps passed the Apple silicon,
  macOS 14, dylib and third-party notice audit. Processor's signed PDF helpers are built from pinned
  sources for the same target. See [SUITE_TODO_DONE.md](../SUITE_TODO_DONE.md) for verification.

- **`W50.rc-android-release`** — Complete. The signed build path, release-key backup
  instructions and emulator tests are in place. The release-signed `1.0.0` smoke build passed
  the owner’s Pixel 9 Drive sign-in and one-page relay test. Rebuild and verify with the assigned
  version and code for each release. The physical accessory-mode test is tracked separately.
  [Signed Android release evidence](items/W50.rc-android-release.md)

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
- **Dec 2 scope snapshot:** `W49.proc-metadata-unified-apply` (unblocked once `W49.proc-metadata-consolidate-lead` completes on Claude + partial GPT; full GPT coverage split to `W49.proc-metadata-consolidate-lead-gpt` on Sat 2026-12-05), `W50.rc-android-release` (final 1-page Drive smoke after owner release-key sign-in), the 7 deep-dive S1/S2 audit fixes (`W49.reader-catalogue-undo-guard`, `W49.manual-review-processor-record-fix`, `W49.migration-kit-safety-and-scale`, `W49.notes-preview-s055`, `W49.notes-editor-typing-attrs`, `W49.reader-catalogue-edit-patch`, `W49.reader-segment-export-budget`), and **`Agent Tools` in the 1.0 DMG (owner Option B, 2026-12-02):** `W51.agent-scale-and-cancel` + `W51.agent-dmg-audit-and-version` (requires `npm install -g @anthropic-ai/mcpb@2.1.2` on the DMG build host; `W50.rc-clean-vm-smoke` verifies `Agent Tools` alongside the three `.app`s and `W50.rc-release-kit` documents `.mcpb` distribution signing).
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

- **`W50.rc-reverify` — Worktree pass complete (2026-12-06).** The host matrix and focused
  macOS 27.2 runs at product baseline `38456873f` recorded Reader 4/4, Notes 11/11 and
  Processor's selected workflow and Settings results. The one-line test scroll fixed the cold
  Settings journey, which passed through all six tabs in Light and Dark. R-16 and P-17 cleared
  their ledger re-checks.
  - The signed Release audit passed at worktree revision `15a5971fb` (build `4738`). Clean
    Sonoma 14.8.7 and Sequoia 15.7.7 guests passed the two first-launch re-checks and the
    Quick Start sample from Processor OCR through Reader to a Notes source block, preview
    and Reveal. All sample source hashes matched and both guests reported zero Suite crashes
    or hangs. Screenshots were inspected and every disposable clone was deleted.
  - **Remaining release sign-off evidence.** Full macOS 27.2 UI suites and `e9`–`e13` sweeps,
    full `d1`–`d11` replay, signed Android APK and iOS simulator E2E, `e1` sanitizers, `e2`
    leak harvest, remaining ledger dispositions (including R-12, R-13, P-23, P-39 and P-48),
    and cross-family sign-off. Physical-device checks sit under `W40.h3`, `W40.i4` and
    `W52.capture-android-aoa-smoke` below.
  - [RC verification matrix, screenshots and coverage limits](../verification/evidence/core/W50.rc-reverify.md).

- **`W50.rc-release-kit` — Complete (2026-12-06).**
  The [release checklist](../release/RELEASE_CHECKLIST.md) covers signing, libusb relink,
  Agent Tools, TestFlight, verification, GitHub Releases and owner-approved benchmark Pages
  publication. It links the [checksum script](../release/make-checksums.sh), both release notes,
  the beta invitation, the [student packet](../release/RELEASE_CHECKLIST.md#prepare-the-student-packet)
  and the [tag plan](../release/TAG_PLAN.md). The owner gates below carry the release actions.

- **`W50.rc-student-dogfood` [S · OWNER]** (`lane: docs,suite`, `uses: light`, blocked on `W40.h3`, added 2026-12-04):
  - Once `W40.h3` cuts the notarized RC DMG + signed Android APK + TestFlight build, owner hands the [offline student trial packet](../release/RELEASE_CHECKLIST.md#prepare-the-student-packet) and RC builds to a history/humanities student (~6–8 hrs) to install cold from `docs/QUICK_START.md` and run a real mini-collection end-to-end (Capture → Processor → Reader → Notes → Zotero), feeding their friction log into Closed Beta fixes before Public `1.0.0` (`W40.h4`).

- **Tier 2 Pre-1.0 Hardening Sprint (`W50.rc2-*`, owner-approved 2026-12-06):**
  - **Signed off 2026-12-12** (`W50.rc2-tier2-signoff`, [evidence](../verification/evidence/core/W50.rc-reverify.md#2026-12-12--tier-2-convergence-sign-off-w50rc2-tier2-signoff)): every rc2 suspect is closed, no ledger row is `broken`, and `release/build-suite-dmg.sh 1.0.0-beta.2 --audit-only` passed at `2b85acf8e`. The rc3 round subsequently closed S-261 and S-262.
  - Ran in parallel with owner dogfooding of `1.0.0-beta.1` and gates Public `1.0.0` (`W40.h4`) via `W50.rc2-tier2-signoff`. Covers three additive pillars (upgradeable to Tier 3 later): (A) paced cross-family S1/S2 code audit across all unreviewed/non-delta subsystems (any two distinct families among Claude, Codex, and Gemini) plus closing the pending non-Codex `W50.rc-reverify` sign-off; (B) pilot-first off-screen Tart VM model-driven exploratory runs across Processor, Reader, Notes, and cross-app handoffs; and (C) completing the deferred scripted `W50.rc-reverify` matrix (sanitizers/leaks, full macOS 27.2 VM suites + `e9`–`e13`, Android Release APK + iOS simulator E2E, `d1`–`d11` journeys, and the 5 remaining `broken` ledger rows). Full plan: [v1-tier2-hardening.md](v1-tier2-hardening.md).

- **RC3 post-fix hardening (`W50.rc3-signoff`) — Signed off 2026-12-14.** All 16 prerequisites are complete. The sign-off found zero open S1/S2, both write-surface gates active with reviewed allowlists, and seeded fuzz tests passing in the unit suites. The consecutive Android and iOS capture soaks passed all 100 probes, and the fresh audit reached READY in all four areas. The RC3 gate for `W40.h4` is cleared. [RC3 sign-off record](../verification/evidence/core/W50.rc-reverify.md#2026-12-14--rc3-post-fix-hardening-sign-off-w50rc3-signoff)

---

## Owner milestones (`## HOLD QUEUE`, updated 2026-12-06)

- **`W40.g-sessions`** — **CLOSED (2026-12-02, Decision 4):** Reader, Notes, and both parts of `processor-1` were returned and all 20 follow-ups shipped; remaining Mac re-checks fold into `1.0.0-beta.1` dogfooding.
- **`W40.h3` (Tier-3 Release Candidate — OWNER)** — **Closed 2026-12-06** with a local self-signed `1.0.0-beta.1` bundle so that downstream items could proceed. The notarized cut is now `W50.beta2-cut` below. Original scope: owner enrolls in Apple Developer Program (Developer ID + notarytool profile + App Store Connect/TestFlight), cuts the notarized `1.0.0-beta.1` DMG with its matching libusb relink kit, signed Android APK and TestFlight Beta 1, and installs the Mac apps in `/Applications` on physical hardware for dogfooding and the remaining Mac re-checks from `W40.g-sessions`.
- **`W40.i4` (Real-iPhone Part B on TestFlight — OWNER)** — after `W40.h3` and before `W40.h4`, verify camera capture, Wi-Fi pairing and signed-in Drive relay on a physical iPhone with TestFlight Beta 1 (`1.0.0` plus its recorded build number). The earlier Part A covered cable pairing and full-resolution JPEGs on a development build.
- **`W52.capture-android-aoa-smoke` (Physical Android cable capture — OWNER)** — on a handset with the signed APK and a signed Mac build, check accessory pairing with debugging and networking off, photo upload and Finish, interrupted-upload recovery, and the explicit ADB and Wi-Fi fallbacks. [Device checklist](items/W52.capture-android-aoa-smoke.md).
- **`W50.rc-branding-trademark-icons` (Naming and icons — OWNER)** — **CLOSED (2026-12-13):** Owner confirmed **Archive Lab** (suite), **Archive Capture**, **Archive Processor**, **Archive Reader**, **Archive Notebook** (replacing *Archive Notes*), and **I1 Cut Corner** icons across Mac, Android, and iPhone. Applied to icons, display names, UI copy, DMG assets, and docs; verified before Public `1.0.0`.
- **`W50.beta2-cut` (Hardened Beta 2 — OWNER, Tier-3)** — added 2026-12-09. After `W50.rc2-tier2-signoff` (done 2026-12-12), the beta operations items (`W50.beta-intake-app`, `W50.beta-report-button`, `W50.beta-freeze-guard`), `W49.corpus-legacy-retire` and the five fold-in items in decision 5, the owner cuts the notarized DMG, libusb relink kit, signed Android APK and TestFlight build from one recorded `main` commit, dogfoods it from `/Applications`, then sends the Closed Beta invitations. The rc3 round does not block this cut.
- **`W40.h4` (Owner Acceptance + Closed Beta Pass — OWNER)** — after `W40.h3`, `W40.i4`, `W50.rc2-tier2-signoff`, `W50.rc3-signoff` and `W50.beta2-cut`, complete acceptance against the reconciled ledgers and the 3–5 person Closed Beta (`1.0.0-beta.1` → `1.0.0-rc.N`). Before Public `1.0.0`, record Android device and branding sign-offs, triage the student feedback, clear all open `S1`/`S2` defects, and approve the final artifacts. Review and publish the ArchiveOCRBench Pages site as part of the public release checklist.
- **`W42.int-s7-standalone` (OWNER)** — blocked on `W40.h4`. Retires standalone Vision OCR once Archive Suite `1.0.0` is live.
