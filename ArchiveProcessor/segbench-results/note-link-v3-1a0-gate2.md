# Priority 1A-0 Gate-2 dry-run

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
