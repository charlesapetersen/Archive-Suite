# Archive Suite 1.0 — Tier 2 Pre-1.0 Hardening Plan (`W50.rc2`)

<!-- plan-manifest
plan: execution-plans/v1-tier2-hardening.md
closeout: W50.rc2-tier2-signoff
items:
  - A-core: W50.rc2-audit-core (DONE)
  - A-reader: W50.rc2-audit-reader (DONE)
  - A-notes-store: W50.rc2-audit-notes-store (DONE)
  - A-notes-ui: W50.rc2-audit-notes-ui-integrations (DONE)
  - A-processor-legacy: W50.rc2-audit-processor-legacy (DONE)
  - A-companions: W50.rc2-audit-companions (DONE)
  - B-pilot: W50.rc2-vm-explore-pilot (DONE)
  - B-reader: W50.rc2-vm-explore-reader (DONE)
  - B-processor: W50.rc2-vm-explore-processor (DONE)
  - B-notes: W50.rc2-vm-explore-notes (DONE)
  - C-cross-family: W50.rc2-reverify-cross-family (DONE)
  - C-full-vm: W50.rc2-reverify-full-vm-suites (DONE)
  - C-journeys: W50.rc2-reverify-journeys-ledgers (DONE)
  - C-sanitizers: W50.rc2-reverify-sanitizers-leaks (DONE)
  - tier3: W50.rc3-signoff (DONE)
  - signoff: W50.rc2-tier2-signoff (DONE, closeout)
-->

Approved by the owner on **2026-12-06**. Runs in parallel with owner dogfooding of `1.0.0-beta.1` (`W40.h3`) and gates final Closed Beta / Public `1.0.0` acceptance (`W40.h4`) via `W50.rc2-tier2-signoff`.

## Scope & principles

1. **Three additive pillars (upgradeable to Tier 3 later with zero rework):**
   - **Pillar A — Paced cross-family code audit (S1/S2 only):** Finite, bounded subsystem passes covering all unreviewed / non-delta parts of the ~289k-line Suite (`ArchiveCore`, `ArchiveNotesCore`, `ArchiveSuiteCLI`, `ArchiveReader`, `ArchiveNotes`, older non-delta `ArchiveProcessor` + `VisionOCRKit`, and Android/iOS companions), plus closing the pending non-Codex cross-family sign-off for `W50.rc-reverify`. Cross-family pairing accepts **any two distinct model families among Claude, Codex, and Gemini** (e.g., Codex + Gemini while Claude is exhausted, respecting the 90% Gemini weekly pause floor, and Claude + Codex/Gemini once Claude resets). This does **not** re-enable the retired July `lean-review` daemon cadence (`REVIEW_ENABLED_DEFAULT=0` stays off).
   - **Pillar B — Model-driven exploratory VM runs ("AI dogfooding", pilot-first):** A reusable off-screen Tart VM + `vncdotool` + crash-harvest exploratory driver on **scratch copies only** (never the real corpus, never the host screen), starting with a 1-app pilot (`W50.rc2-vm-explore-pilot`) before running 3 personas per Mac app + cross-app handoff chaos.
   - **Pillar C — Deferred scripted `W50.rc-reverify` matrix:** Complete the remaining release sign-off evidence logged in `verification/evidence/core/W50.rc-reverify.md` (fresh `e1`/`e2` sanitizers and leaks, full macOS 27.2 VM UI suites with `VM_SPLIT=4` + `e9`–`e13` sweeps, signed Android Release APK + iOS simulator E2E, deferred `d1`–`d11` journeys, and the 5 still-`broken` ledger rows `R-12`, `R-13`, `P-23`, `P-39`, `P-48` plus S1/S2 triage of remaining `unproven` rows).
2. **Strict S1/S2 bar — no late-stage cosmetic churn:**
   - Focus strictly on **S1/S2 defects**: data loss/corruption, file-safety violations, crashes/hangs, deadlocks/races, broken state machines (e.g., unreachable cancel/frozen finish), silent failures, or broken cross-app contracts.
   - Minor S3/cosmetic observations are logged for a later release rather than churning 1.0 code right before release.
3. **Evidence & failing-test-first discipline:**
   - Every code-audit or exploratory finding is recorded in `verification/SUSPECTS.md` in the same commit and queued as a lean 2-step verify+fix item (write a failing test or deterministic reproduction on unpatched code, then fix in the same session). Never patch speculative code-reading hunches without a reproduction.
4. **Subscriptions first (`$0` marginal API spend) & parallel lanes:**
   - Use Claude Code, ChatGPT/Codex, and Gemini (Antigravity / `agy`) subscriptions (`$0` marginal API spend), pairing **any two distinct model families** (Claude, Codex, or Gemini) on every Pillar A unit so no model family grades its own work. Respect the **90% weekly / 88% 5-hour Gemini pause floor** (`gemini_weekly_stop_below_percent: 90` in Agent Manager, `GEMINI_WEEKLY_CEILING = 90.0` in `ops/agent/gemini-ctl`).
   - Run disjoint lanes (`suite`, `reader`, `notes`, `processor`) concurrently; VM jobs serialize cleanly on `mac-heavy-lock.py`.

---

## Pillar A — Cross-family pre-1.0 code audit (`W50.rc2-reverify-cross-family`, `W50.rc2-audit-*`)

Each `W50.rc2-audit-*` item uses **two independent passes from two distinct model families** (any pair of **Claude**, **Codex**, and **Gemini**, e.g. Codex + Gemini now while Claude is exhausted, or Claude + Codex/Gemini after reset — clean bounded reads, never a monolithic fan-out). Each pass writes a concise report under `old/W50.rc2-<unit>-<date>.md`, files every S1/S2 candidate directly in `verification/SUSPECTS.md`, and queues a lean 2-step verify+fix item in `SUITE_TODO.md` + `.maintenance/AUTONOMOUS_PLAN.md` in the same commit (`check-tracker-sync.sh` enforced).

| Item | Lane | Scope | High-risk focus |
|---|---|---|---|
| `W50.rc2-reverify-cross-family` | `suite` | Pending non-Codex (`!codex`: Gemini or Claude) sign-off for `W50.rc-reverify` | Verify Codex write-surface/fixture lint allowlists, known-issues disposition, and RC matrix in `verification/evidence/core/W50.rc-reverify.md` |
| `W50.rc2-audit-core` | `suite` | `packages/ArchiveCore/Sources/`, `packages/ArchiveNotesCore/Sources/`, `packages/ArchiveSuiteCLI/Sources/` (~41.7k lines) | `CoordinatedTagWriter`, catalogue atomic saves & sync conflict reconciliation, PDF/durable links, `CorpusWalker`/FSEvents, CLI/MCP boundaries. [Codex Pass 1 complete](../verification/evidence/core/W50.rc2-audit-core.md). Independent non-Codex Pass 2 (`!codex`: Gemini or Claude) pending. |
| `W50.rc2-audit-reader` | `reader` | `ArchiveReader/macOS/Sources/` (~41.6k lines) | Core Directive file safety, `TagWriter`/undo/atomic mutations, `ContentIndexer` honest-absence/warm-cache, multi-root workspace, Segment Export, inline edits. [Codex Pass 1 complete](../verification/evidence/reader/W50.rc2-audit-reader.md). Independent Claude Pass 2 awaits the Tuesday reset. |
| `W50.rc2-audit-notes-store` | `notes` | `ArchiveNotes/macOS/Sources/ArchiveNotes/{Store,Index,Core,Models,Editor}/` (19,181 lines) | Atomic store writes, Trash delete, FTS5 prune-gate, org-graph replication, Markdown⇄disk round-trip, autosave/flush-on-switch/force-quit, outside-edit conflict handling. [Codex Pass 1 complete](../verification/evidence/notes/W50.rc2-audit-notes-store.md). Independent Pass 2 (Claude or Gemini) pending. |
| `W50.rc2-audit-notes-ui-integrations` | `notes` | `ArchiveNotes/macOS/Sources/{Views,Zotero,Links,Sources,Intents}/` (~14k lines) | Durable-link resolution & path-traversal safety, Zotero transport/dedup, pasteboard codecs, PDF preview/render state, 100k-note view state desync. [Codex Pass 1 complete](../verification/evidence/notes/W50.rc2-audit-notes-ui-integrations.md). Independent Pass 2 (Claude or Gemini) pending. |
| `W50.rc2-audit-processor-legacy` | `processor` | Non-delta hot paths in `ArchiveProcessor/macOS/Sources/` + `packages/VisionOCRKit/Sources/` | Older `Capture/`, `Net/`, `OCR/`, `Tagging/`, `Models/`, `Views/` state machines not covered by recent `W49.proc-arch-review` deltas; finalize/Trash, cancel/drain/watchdog, recovery, local-model supervisor. [Codex Pass 1 complete](../verification/evidence/processor/W50.rc2-audit-processor-legacy.md). Independent Pass 2 (Claude or Gemini) pending. |
| `W50.rc2-audit-companions` | `processor` | `ArchiveProcessor/ArchiveCapture/` (Android, ~4.4k) + `ArchiveProcessor/ArchiveCaptureiOS/` (iOS, ~4.6k) | Capture durability, durable-ack-before-delete, LAN/USB/AOA/Drive relay state machines, reconnect/drain/background-lifecycle recovery |

---

## Pillar B — Model-driven exploratory VM runs (`W50.rc2-vm-explore-*`)

Runs strictly off-screen inside the Tart VM (`--no-graphics --vnc-experimental`) using `vncdotool` (`~/.tart-mirror/vncenv/bin/vncdotool`) + `tart exec` + `tart_crash_mark`/`tart_crash_harvest` on **isolated scratch copies** (never the real corpus).

1. **`W50.rc2-vm-explore-pilot` (`lane: suite`, `uses: build,vm`):**
   - Build a small, reusable exploratory harness (`ops/gui/vm-explore.py` or `ops/gui/vm-explore.sh`) that boots a scratch Tart VM, launches a target app pointed at a verified scratch copy, captures VNC PNGs + accessibility summaries, accepts bounded model-chosen GUI actions (click, double-click, right-click, type, key shortcut, window resize), checks scratch-input SHA-256 integrity, and harvests `.ips` crash/hang reports + action logs.
   - Run a **1-app, 1-persona (~20–30 action) pilot** on Archive Reader (or Processor) to prove the vision-driving loop is reliable and produces actionable signal rather than coordinate-click noise before scaling.
   - Record pilot evidence in `verification/evidence/core/W50.rc2-vm-explore-pilot.md`.
2. **`W50.rc2-vm-explore-processor` (`lane: processor`, `uses: build,vm`, blocked on pilot):**
   - Run 3 personas (~40–60 actions each) in the VM: (1) *Cold-start historian* (Quick Start, sample archive, tooltips, menus, Light/Dark); (2) *Impatient/clumsy user* (Cancel/Stop mid-OCR or mid-finalize, live Settings changes, window resize/close mid-flow, Live Capture transitions); (3) *Messy-data/recovery user* (weird filenames, interrupted queue/migration wizard, facing-page review, error recovery).
3. **`W50.rc2-vm-explore-reader` (`lane: reader`, `uses: build,vm`, blocked on pilot):**
   - Run 3 personas (~40–60 actions each): (1) *Cold-start & multi-root historian*; (2) *Rapid keyboard triage + Undo/Redo + inline-edit + live-filter user*; (3) *Messy-data + Segment Export + corrupt-index + narrow-window stress user*. Confirm untouched scratch PDF bytes outside authorized metadata paths.
4. **`W50.rc2-vm-explore-notes` (`lane: notes`, `uses: build,vm`, blocked on pilot):**
   - Run 3 personas (~40–60 actions each): (1) *Cold-start library + Zotero + writing*; (2) *Impatient close/⌘Q/undo/outside-edit/replication chaos*; (3) *Long-note/narrow-window/source-block stress* **plus 1 cross-app handoff chaos tour** (Processor → Reader → Notes → Reader deep links & `Improve OCR`).

Every freeze, crash/hang, clipped/unreachable control, silent error, or unexpected file mutation saves its screenshot trace + action log under `verification/evidence/<app>/W50.rc2-vm-explore-*.md`, files a suspect in `verification/SUSPECTS.md`, and queues a lean 2-step failing-test-first fix item.

---

## Pillar C — Deferred scripted `W50.rc-reverify` matrix & ledger reconciliation

Closes the remaining sign-off items tracked in `verification/evidence/core/W50.rc-reverify.md`:

1. **`W50.rc2-reverify-sanitizers-leaks` (`lane: suite`, `uses: build`):** Fresh HEAD runs of `ops/verify/sanitizer-runs.sh` (TSan + ASan across ArchiveCore, Reader, Notes, Processor drivers) and `ops/verify/leaks-harvest.sh`. File/fix any sanitizer or leak regression.
2. **`W50.rc2-reverify-full-vm-suites` (`lane: suite`, `uses: build,vm`):** Full macOS 27.2 Tart VM XCUITest suites (`VM_SPLIT=4`), `W40.e9`–`e13` layout/visual/accessibility/transient-state sweeps across Reader, Notes, and Processor, plus signed Android Release APK and iOS simulator E2E runs.
3. **`W50.rc2-reverify-journeys-ledgers` (`lane: suite`, `uses: build,vm`):** Replay deferred `W40.d1`–`d11` end-to-end journeys at HEAD (where runnable unattended), fix/re-verify all 5 still-`broken` feature-ledger rows (`R-12`, `R-13`, `P-23`, `P-39`, `P-48`), and triage remaining `unproven` rows across all four ledgers for S1/S2 gaps.

---

## Convergence & optional Tier 3 upgrade path

- **`W50.rc2-tier2-signoff` (`lane: suite`, `uses: light`):** **Signed off 2026-12-12** ([evidence](../verification/evidence/core/W50.rc-reverify.md#2026-12-12--tier-2-convergence-sign-off-w50rc2-tier2-signoff)). Was blocked on all 13 Pillar A/B/C execution items (and any S1/S2 fix items they file). Verifies zero open S1/S2 defects, updates `verification/evidence/core/W50.rc-reverify.md` and `execution-plans/v1-release-readiness.md`, confirms `release/build-suite-dmg.sh --audit-only` passes cleanly, and signals readiness for cutting the hardened Beta 2 / RC2 build ahead of Public `1.0.0` (`W40.h4`).
- **Upgrading to Tier 3 later (strictly additive):** Because every review unit, exploratory harness, and verification artifact here is modular, upgrading to Tier 3 at any point simply adds: (a) full line-by-line Processor/`VisionOCRKit` S1–S3 review + third-family adjudication, (b) multi-OS (Sonoma 14 / Sequoia 15 / macOS 27.2) + overnight randomized GUI monkey fuzzing + Android emulator exploratory runs using the same `ops/gui/vm-explore.*` harness, and (c) promoting all remaining `unproven` ledger rows + re-running `W40.e4`/`W40.e7`.

## Post-fix round (rc3)

Owner, 2026-12-08. Queued after the rc2 fixes, and Public `1.0.0` (`W40.h4`) waits on `W50.rc3-signoff`.
Beta 2 / RC2 (`W50.rc2-tier2-signoff`) does not. Like the rc2 Pillar A and B passes, these items are
owner-authorized bug-finding work; the general daemon pause on paced whole-project reviews and proactive finding
hunts (root `CLAUDE.md` step 3) does not apply to them. The strict S1/S2 bar above still applies.

The basis is the 90 suspects S-142 to S-231 raised on 6–8 Dec 2026. At filing, 54 were fixed, 36 were open and
none had been cleared. They fall into recurring kinds, and each item below targets one kind instead of repeating
a broad audit:

- **Check-then-write** (approval checked, write by path later): S-142, S-145, S-146, S-156–S-158, S-165, S-166,
  S-168, S-170, S-201. These held 8 of the 9 open S1s. `W50.rc3-bound-write` replaces the per-site fixes with one
  ArchiveCore primitive and a build check against new path-based writes.
- **Silent success, background races, archive isolation:** a variant sweep each
  (`W50.rc3-variant-silent-success`, `W50.rc3-variant-background-races`, `W50.rc3-variant-archive-isolation`).
  Each starts from the confirmed examples and searches the whole Suite for the same shape.
- **Unusual input:** `W50.rc3-input-fuzz` adds seeded fuzz and property tests to the normal suites.
  Run `bash ops/verify/input-fuzz.sh` on the Mac for 2,048 cases per seeded property under the heavy lock.
  The normal suites run 64 cases per property. Failure messages identify the seed and case so a confirmed
  crash can be filed with the smallest synthetic regression fixture.
- **Phone capture recovery,** the one area still producing new suspects at filing:
  `W50.rc3-capture-chaos-harness` builds a seeded fault-injection harness for the emulator, the simulator and the
  Mac relay. `W50.rc3-capture-chaos-soak` runs it for hours. The soak is the only `long-clock` item in the round,
  because its sessions mostly wait on the run.
- **Convergence:** `W50.rc3-fix-delta-review` reviews the fix commits cross-family and mutates each fix to
  confirm its test fails. `W50.rc3-fresh-audit` is one audit by the family that did neither rc2 pass, with a
  per-area stopping rule. `W50.rc3-signoff` closes the round.

The round is estimated at roughly one weekly Claude window, most of it in bound-write, the chaos harness and the
fresh audit.
