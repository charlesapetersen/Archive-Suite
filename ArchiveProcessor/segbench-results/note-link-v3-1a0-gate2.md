# Priority 1A-0 Gate-2 dry-run

## L4 dry-run · 2026-12-13 PT

**The independent Gate-2 v3 fixture passed. The Torch unseen-schema check failed on one of the 60 frozen parity strips.** The run spent **0.42 CU** against the **4.50 CU** cap and the roughly **1.0 CU** projection. The account balance was **480.03 → 479.61 CU**. The L4 allocation reported **2.73 CU/hr**. After teardown, `colab sessions` found zero sessions and `colab usage` reported zero assignments. The GPU phase ran without a Mac heavy-work lock.

### Gate-2 v3 on the frozen fixture

`verify_gate2_v3.py` passed the independent receipt with zero failures. Its inputs came from rescoring the downloaded Torch predictions against the frozen fixture and recomputing the copied-parent control from the parent boxes and shifted crop geometry.

| Check | Required | Measured |
|---|---:|---:|
| Training fixture | 20 strips, ≥4 hard negatives, ≥2 footnote blocks | 20 strips, 16 target boxes, 5 hard negatives including 2 footnote blocks |
| Final training loss | <0.10 | **0.00010** |
| Valid training schema | 100% | **20/20**, no capped outputs |
| Training label / center recall | ≥95% each | **16/16 / 16/16** |
| Training hard-negative false positives | 0 | **0** across 5 strips |
| Positive crop shifts | ≥95% recall | **6/6** markers across 6 strips, **6/6** valid schemas |
| Negative crop shifts | ≥95% recall | **7/7** markers across 6 strips, **6/6** valid schemas |
| Copied-parent control, positive / negative | 0% each | **0/6 / 0/7** |

Each shift moved the crop origin by 38–44 px horizontally and 28–32 px vertically in its assigned direction. The median Euclidean center error was **0.0264 pt** on the training fixture and **1.2800 pt** across both shifted directions, with a **4.7249 pt** shifted maximum. The label and center recall scorer uses the plan's same-label 7 × 5 pt tolerance.

The same greedy Torch decode on all **60/60** held-out parity strips supplied the trainer's unseen check and the quantization reference. It returned **59/60 valid schemas**, with one schema failure at 429 generated tokens and zero token caps. Torch found **54/60 labels**, **53/60 centers**, **86.89%** center precision and **0.876033** center F1. It emitted two false-positive boxes across five hard-negative strips. Median Euclidean center error was **1.6819 pt**. The trainer's legacy gate recorded its sole failure on the 100% unseen-schema requirement.

### L4 sizing and run identity

- `Qwen/Qwen3-VL-4B-Instruct@ebb281ec70b05090aa6165b016eac8ec08e71b17`, native BF16 with no FP16 scaler, `llm_only` LoRA on 252 projections, rank 32, α=64, dropout 0.05, seed 42. Used the dry-run recipe of 20 epochs, gradient accumulation 4 and initial learning rate 0.0001. Completed 100 optimizer steps with zero overflow skips. Torch 2.14.1+cu130, Transformers 5.24.0 and PEFT 0.21.2.
- **822.5 s** wall from dispatch through verified teardown. Approximately **114 s** to start optimization, including allocation, the 4.7 MB pack upload, installation and model setup. Model setup was **40.44 s**. Training took **266.3 s** for 400 strip presentations (**1.50 strips/s**). Held-out generation took **241.82 s** for 60 strips (**0.25 strips/s**), with a 512-token cap. The longest training sequence was **477 tokens**.
- Peak CUDA allocation / reservation was **9.612 / 9.805 GiB** of **22.034 GiB** usable on this L4. The **252.07 MiB** adapter was saved to ephemeral runtime storage before evaluation. Results packaging took about **23 s**, and transfer through the stop request took about **61 s**. Both adapter file digests matched the remote manifest.

| Identity | Value |
|---|---|
| Task / processor | `body_marker_v3` / `qwen3_norm1000`, patch 16, pixel bounds 3,136–500,192, thinking off, slow image processor |
| Remote pack input ID | `668ca0588a95fce0a4f2d44d7e41cb5291576239f65621ec9bbc1f3d3ca70b2b` |
| Prompt SHA-256 | `2b21b79deef1a017422e0a27ee142061a051eb1157094774a3515743c6432917` |
| Processor policy SHA-256 | `c76024f8f397010f0d06a28a320883c2a21b0a8793dd302e4713f784ea838dd8` |
| Adapter weights SHA-256 | `355d4ffb65acc33225d7dc25593283a6e5cc4c5652f9f5281156ad9206e4aac9` |
| Adapter config SHA-256 | `c2dec3a461973150c13edcc65bf2098da40789b7b88a6d400f53bbfa52060558` |
| Frozen 60-row parity JSONL SHA-256 | `febeb92cdc88c74d597f1ac3f91d3380aa0233584aa96d72575f1d398a39cdf4` |
| Torch parity predictions SHA-256 | `e06acc2f271bdb4be76d29fd66ae55bc626525d732a7911d711d350c0015d370` |

### Mac conversion and parity

**8-bit B7 passed. As first scored, both 60-strip `b13_v3_strict` receipts failed. The 2026-12-16 rescore below corrects the 8-bit verdict to a pass: its only failure was a schema error Torch shares on the same strip. The 4-bit receipt still fails. `train_full` stays blocked because Gate 3 has not been measured, not on the 8-bit parity.** Both builds met the 4.0 pt center-displacement cap and matched all 60 Torch image grids. The strict verdicts retain every frozen row, including the schema failures.

**Rescore, 2026-12-16 (W46.p23-mlx-parity-shared-invalid; measurement review pass 23, finding 5).** The scorer counted an invalid status on either side as an MLX failure, so a defect in the Torch reference made the gate impossible to pass. `compare_receipts` now applies one policy in every parity mode. A strip invalid on both sides is left out of the pairing and reported in `shared_invalid_strips`. It still counts towards the 60-strip coverage floor. Status fails the gate only when MLX adds an invalid status that Torch lacks. A strip invalid on Torch alone stays paired, so its box and hard-negative checks still apply. Both saved receipts were rescored from their JSON with the frozen 60 strip IDs, without rerunning anything:

| Saved receipt | Paired / compared strips | Shared invalid | MLX-only invalid | Other checks | Rescored verdict |
|---|---:|---:|---:|---|---|
| 8-bit `b13_v3_strict` | 59 / 60 | 1 (the dense symbol control, `schema` on both) | 0 | Unchanged: 60/60 grids, 0 displacements above 4.0 pt, median / p90 0.000 / 0.492 pt, ΔF1 +0.016529, hard-negative boxes 2 vs 2 | **PASS** |
| 4-bit `b13_v3_strict` | 60 / 60 | 0 | 1 (a worn strip) | Torch-only schema error on the dense symbol control stays paired; 18 additional hard-negative boxes; ΔF1 −0.093424 | **FAIL · MLX-only schema, hard negatives, F1** |

Gate 3 is reported beside this, as the plan requires. Its ≥99.0% valid-schema bar has **not been measured**: it needs the 400-strip unseen validation set, and 72 strips are frozen ([1A-1 full-pack gap](note-link-v3-1a1-primary.md#full-pack-gap)). On this 60-strip dry run, Torch and 8-bit MLX each returned 59/60 valid schemas (98.3%). That would fall short of 99% if the bar applied here, so the shared failure is a model-quality question for Gate 3, not a quantization one. The rescore alone does not unblock `train_full`.

**Gate 3 schema, measured 2026-12-16 (W52.note-link-colab-1a1-and-1b).** The 400-row validation set exists (the 1A-1 pack's `val.jsonl`: the 72 frozen rows plus 328 reviewed additions, 161 works, parity rows byte-identical). The dry-run adapter's 8-bit MLX build read all 400 on the Mac (heavy lock, 0 CU, same processor pins and 512-token cap, no token caps hit): **388/400 valid schemas (97.0%)**, below the 99.0% bar. Ten of the 12 invalid replies are on symbol strips and contain the label `**`, a table significance mark the prompt excludes and the schema rejects; two are on anchor strips (one boxes a year, "1960"). The dense symbol control that Torch and MLX share as invalid in the 60-strip receipt is one of the ten. The same run gave center F1 0.687 and 82 false-positive boxes on 185 hard-negative strips, as expected from a 20-strip overfit adapter; those bars apply to the trained checkpoint. With the shared-invalid rescore, Gate 2 and B7 passing, `train_full`'s receipt check now stops only on this schema bar (`validate_gate_receipts`, `gate3_schema`). Whether the bar binds the dry-run adapter or the trained model (plan §3.5 defines Gate 3 for the trained checkpoint) is asked in the Daemon Report.

| Check on the 60 held-out strips | 8-bit MLX vs Torch | 4-bit MLX vs Torch |
|---|---:|---:|
| Identical image grids | 60/60 | 60/60 |
| Valid MLX schemas | 59/60 | 59/60 |
| GT-anchored displacement pairs | 53 | 52 |
| Median / p90 GT-anchored center delta, limits ≤1.0 / ≤2.5 pt | 0.000 / 0.492 pt | 0.964 / 2.110 pt |
| Worst paired center displacement, limit ≤4.0 pt | **2.788 pt** | **3.812 pt** |
| Catastrophic displacements above 4.0 pt | 0 | 0 |
| Unmatched MLX / Torch predictions | 1 / 1 | 20 / 3 |
| MLX centers recalled / center precision | 54/60 / 88.52% | 54/60 / 69.23% |
| MLX center F1 / delta vs Torch, delta floor −0.015 | 0.892562 / +0.016529 | 0.782609 / **−0.093424** |
| Paired center gains / losses | +1 / 0 | +2 / −1 |
| MLX hard-negative false-positive boxes / additional boxes vs Torch | 2 / 0 | 20 / **18** |
| Strict B13 verdict as first scored | **FAIL · schema** | **FAIL · schema, hard negatives, F1** |
| Rescored 2026-12-16, shared-invalid policy | **PASS** (59 paired, 1 shared invalid) | **FAIL · MLX-only schema, hard negatives, F1** |

Torch and 8-bit MLX each produced an invalid schema on the same dense symbol control. The 4-bit run produced an invalid schema on a worn strip and added 16 boxes to the dense symbol control and two to a footnote-block control. Its one paired center loss was numeric label `36` in the worn stratum. The 8-bit run had zero paired losses by label or layout. None of the three arms hit the token cap.

The 8-bit `b7_strict` run used the 20 training-fixture strips. It matched **20/20** grids and **16/16** ground-truth boxes, with zero unmatched boxes, zero false positives, and **0.000 pt** maximum box delta.

Both builds used direct MLX merge of the verified adapter into the pinned base. Each merged **252** LoRA tensors and used group-size 64 affine quantization. The 8-bit bundle was **4.768 GiB** and converted in **18.70 s**. The 4-bit bundle was **2.895 GiB** and converted in **17.82 s**. Both `preprocessor_config.json` and `processor_config.json.image_processor` serialized the same `Qwen2VLImageProcessor` configuration with patch size 16 and **3,136–500,192** bounds. MLX loaded both bundles with those bounds. The Mac heavy lock covered conversion and parity after Colab teardown. A local launcher error was corrected before inference, using the existing converted bundles.

| Mac held-out run | Cold load | Median / p90 per strip | Evaluation wall | Peak MLX / lifetime process footprint | Peak swap increase during evaluation |
|---|---:|---:|---:|---:|---:|
| 8-bit | 6.47 s | 2.031 / 2.868 s | 140.69 s | 5.736 / 6.307 GiB | 0 GiB |
| 4-bit | 4.48 s | 1.573 / 1.947 s | 105.50 s | 3.770 / 4.333 GiB | 0.346 GiB |

Mac environment was MLX 0.32.4, mlx-vlm 0.7.4 and Transformers 5.24.0. The data, predictions, validation receipts and adapter are under `~/Library/Caches/ArchiveSuiteRehearsal/W52.note-link-v3-1a0/dispatch/`. The bundles are under `/Volumes/Archive Test/ArchiveSuite-W52-mlx/note-link-v3-1a0-668ca0588a95/`. The private CU ledger records the charge, verified teardown and each gate verdict. `W52.proc-note-link-def-and-router` remains open.

| Private receipt | SHA-256 |
|---|---|
| Independent Gate-2 input | `82f9f98712bf610246a294b2fb63297391c13b763ec4f5a17f238854dcf9ded7` |
| Independent Gate-2 verdict | `ce6a1a01b8801712c74d64078dc88e56dd59d7b433f14103f15cb97bf18c14b9` |
| 8-bit B7 summary | `fcc4b6e633585cb274b5343c8db8de4f0c37b6ce4472048a3f6aa7a47066d2c6` |
| 8-bit B13 summary | `326860625e2b8f1ae4ff54f96bb487610ea4900a0f57f03224948747b0101a39` |
| 4-bit B13 summary | `29adddd1fd0fae3f5568be1e03cf692c43d98ec157db06d7bee936e66f4ce027` |
| Both bundles' `preprocessor_config.json` | `62e6ea748b2af496cf3e06541f7d1d2943bd7f6bbe463d5b977e07b02ab6123f` |
| Both bundles' `processor_config.json` | `8b98b30ffed47044751985d8431c7caeb7ab7259e460dd51a02e36c77d5bc3f5` |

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

`test_colab_dec27_preflight.py` passed all 15 tests. The note-link test suite passed 160 tests and 163 subtests, with two skips. `lint-known-issues.sh` passed. The prerequisite freeze used zero Colab compute units. The L4 dry-run, Torch and MLX parity measurements, and `train_full` were pending at that freeze. `W52.proc-note-link-def-and-router` is open.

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

## Original preflight measurement card

- **Truth.** The 18 retained crops use the frozen historical v2 labels. The two new lower-page crops were rendered at 300 dpi and visually checked as footnote blocks. Each is an empty target for the body-marker prompt.
- **Selection.** Replaced two historical hard negatives with the inspected footnote blocks. Retained every historical shift parent. Selected the blocks from registered training works by source pixels before any v3 prediction.
- **Comparison.** The local checks used source-PDF hashes, crop fingerprints and identical crop geometry for the copied-parent baseline. Torch and MLX were unmeasured.
- **Noise.** The fixture has 20 training rows and 12 shifted views. The baseline counts are deterministic geometry checks on 13 shifted markers. There are no paired model predictions for a confidence interval or rerun floor.
- **Scope.** The receipt covers candidate composition and local controls. Gate-2 model behavior, quantization parity, and eligibility to build `train_full` remain open.
