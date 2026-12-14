# Priority 1A-0 Gate-2 dry-run

## Mac-local prerequisite receipt · 2026-12-13 PT · 0.00 CU

Froze a new 72-row validation cohort and its 60-row parity subset for `body_marker_v3`. Each parity line matches the validation JSONL byte for byte and points to the same SHA-256-verified image. The cohorts cover 17 and 16 works, respectively. Six previously registered validation works supplied crop or box proposals, and 11 additional works passed the inventory exclusion checks. The local review used fresh 300 dpi renders, source pixels and ink checks. The freeze has a new input ID and its own audit.

| Stratum | Validation rows | Parity rows | Parity target boxes |
|---|---:|---:|---:|
| Clean single-column anchor | 13 | 10 | 11 |
| Pre-split 2-up endnotes and footnotes | 15 | 12 | 12 |
| Symbol markers and distractors | 11 | 10 | 10 |
| Same-page footnotes and footnote-block hard negatives | 11 | 10 | 7 |
| Multi-column body text | 14 | 10 | 11 |
| Worn scans | 8 | 8 | 9 |
| **Total** | **72** | **60** | **60** |

The parity set has 55 positive rows and five hard negatives, including three footnote blocks and a dense table of statistical significance symbols. Its 12 split-spread rows use Tier-B3 tiles on visually checked sides, four left and eight right. Row lineage pins the original PDF digest, physical page, side, crop bounds, geometry and rendering policy. Decoded boxes landed on all three inspected glyphs, with a maximum coordinate round-trip error of 0.096 pt across validation. The parity set contains seven real `*` targets, three explanatory table `†` targets and one explanatory table `§` target. It has zero positive `‡` targets. Support for a rare-symbol recall verdict remains `INCONCLUSIVE` under the plan's 20-box minimum. The full unseen-work validation set remains a later gate.

### Reserved-panel coverage

The pinned master inventory returned `DISJOINT_OK` across 36 pool pairs. The live numbered-endnotes panel shares three works with the pinned seven-work roster and adds four replacements. The audit covered both rosters and the `final` panel. With verified local PDF digests, the live panel additions and the new validation works included, the work-family check returned `DISJOINT_OK` across 55 pairs, with zero collisions. The v3 sealed shelf has zero registered works.

| Pixel comparison | Verified coverage | Result |
|---|---|---|
| Comparable source crops across all nine populated inventory and reserved-panel pools | 288 crops spanning all 123 works and 36 pool pairs. Both current seven-work panels contributed 16 crops each. 28,156 image pairs checked for each fingerprint. | `DISJOINT_OK`, zero PNG SHA-256, decoded-RGB SHA-256 or dHash ≤6 collisions, zero `UNVERIFIED`. |
| Actual 20 training crops, 12 shifted crops and 72 validation crops | 23 comparisons across input sets and the reserved pools. 13,848 image pairs checked for each exact hash and 13,457 comparable pairs for dHash. | `DISJOINT_OK`, zero collisions, zero `UNVERIFIED`. |
| Validation crops from 11 newly registered works against sampled historical train and validation crops | 32 validation crops vs 177 source crops, 5,664 image pairs checked for each fingerprint. | `DISJOINT_OK`, zero collisions, zero `UNVERIFIED`. |
| Supplemental whole-page screen | 246 images, two fixed page positions per work, 20,688 image pairs, zero missing coverage. | Zero PNG or decoded-RGB matches. Eight dHash ≤6 flags. Seven pairs had different page text and the eighth was a near-blank pair with different aspect ratios. The raw dHash flags remain in the audit. |

The comparable-crop audit sampled fixed body-strip positions on the same physical pages as the whole-page screen, using both sides on wide spreads. Eight low-ink samples were excluded from the comparable-crop count. Every populated pool and every work still contributed images. The coverage figures describe the sampled source material and all staged fixture and validation crops.

### Freeze digests

Private artifacts are in `~/Library/Caches/ArchiveSuiteRehearsal/W52.note-link-v3-1a0/local-preflight/`. The validation and pixel-audit freezes were read back and verified against their file digests.

| Artifact | SHA-256 |
|---|---|
| Master inventory | `89868b6bff8d05417462723e1c562be18a74c019291c19f67207394f48b6504a` |
| New validation input ID | `5bdec5c78e51f9231f1474447958ff192d0bcac68707d8bece432e1bbfab2313` |
| `validation-freeze/val.jsonl` | `cad1c38547c64bf489f9dc8c05a6ef7056b2df7f2e6e0b9c16c412eb29347f6b` |
| `validation-freeze/parity.jsonl` | `febeb92cdc88c74d597f1ac3f91d3380aa0233584aa96d72575f1d398a39cdf4` |
| `validation-freeze/freeze.json` | `e6cc6a22439bbd3e5cdce1f7adfb10076bebf99b6876fd4bab0d43b0af693e99` |
| `pixel-audit-freeze/freeze.json` | `d716d7563d165d4e39085bbc1aa02c9e5ce767b0cbfbf49d994e871445b77145` |
| Fresh validation vs historical sampled crops receipt | `a22081cd5d1ae15c1af252471bab70c5f8ae7954ab4b326d057819dc6a7f281f` |

`test_colab_dec27_preflight.py` passed all 15 tests. The note-link test suite passed 160 tests and 163 subtests, with two skips. `lint-known-issues.sh` passed. This run used zero Colab compute units. The L4 dry-run, Torch and MLX parity measurements, and `train_full` remain pending. `W52.proc-note-link-def-and-router` is open.

## Original preflight receipt

**2026-12-13 PT · INCONCLUSIVE at data admission · 0.00 CU spent**

The [Dec 27 plan](../../execution-plans/colab-dec27-finetune-plan.md#35-strict-gate-sequence-upgraded-parity-metrics--production-worker-checks) requires a frozen 60-strip subset of the v3 validation set before Colab training. The 70 distinct historical v2 validation crops found locally have no audited six-stratum v3 validation manifest. The reserved-panel receipts for `final` and `numbered-endnotes` also each report zero page images checked. The inventory's metadata comparison returned `DISJOINT_OK`, with five prior diagnostic entries present and the v3 sealed shelf empty. The metadata comparison leaves the required reserved-panel pixel audit unverified.

| Step | Result |
|---|---|
| Freeze the 60 v3 parity strips | Blocked on the audited v3 validation manifest and reserved-panel pixel coverage. |
| Assemble the fixture and train on L4 | Prepared a local candidate with 20 rows, 15 positive rows carrying 16 targets, and 5 hard negatives including 2 footnote blocks. Checked source PDF SHA-256s against the master inventory. The 90-image candidate-train versus historical-validation comparison found zero PNG, decoded-RGB or dHash overlaps at distance ≤6. No Colab dispatch. |
| Generate Torch predictions and verify Gate-2 v3 | Candidate geometry verified for six positive and six negative shifts. The unchanged-parent baseline scored 0/6 and 0/7 markers, respectively. Coordinate round-trip error was at most 0.105 pt, and decoded boxes landed on the intended glyph on the first three rows. Model loss, schema, recall, hard-negative false positives and shift recall remain unmeasured. |
| Convert and compare on Mac | Pending a verified Gate-2 run and its adapter. The 8-bit and 4-bit `b13_v3_strict` receipts, including the ≤4.0 pt maximum-displacement check, are pending. |
| Build `train_full` and repeat parity on the winning checkpoint | Subsequent plan stages depend on the qualifying dry-run receipts. |

The live account reported **483.56 → 483.56 CU**, zero active assignments, and `colab sessions` confirmed zero sessions. The private ledger records the 0.00 CU attempt against the 4.50 CU cap. The projected 0.96 CU from the [L4 pilot](colab-dec27-pilots.md#3-updated-cu-projections-live-measured-l4-273-cuhr-ceiling-300-cuhr) is an estimate. Private fixture files and hashes are in `~/Library/Caches/ArchiveSuiteRehearsal/W52.note-link-v3-1a0/candidate/`. Local tests reported 177 passed, 3 skipped and 163 subtests passed, including the validator's rejection of 90% shifted recall and the parity check's rejection of a 100 pt displacement.

## Measurement card

- **Truth.** The 18 retained crops use the frozen historical v2 labels. The two new lower-page crops were rendered at 300 dpi and visually checked as footnote blocks. Each is an empty target for the body-marker prompt.
- **Selection.** Replaced two historical hard negatives with the inspected footnote blocks. Retained every historical shift parent. Selected the blocks from registered training works by source pixels before any v3 prediction.
- **Comparison.** The local checks used source-PDF hashes, crop fingerprints and identical crop geometry for the copied-parent baseline. Torch and MLX were unmeasured.
- **Noise.** The fixture has 20 training rows and 12 shifted views. The baseline counts are deterministic geometry checks on 13 shifted markers. There are no paired model predictions for a confidence interval or rerun floor.
- **Scope.** The receipt covers candidate composition and local controls. Gate-2 model behavior, quantization parity, and eligibility to build `train_full` remain open.
