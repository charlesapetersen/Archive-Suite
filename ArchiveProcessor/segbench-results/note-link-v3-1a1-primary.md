# Priority 1A-1 · Primary Unified Localizer v3

## Resumed L4 pack preparation · 2026-12-14 PT

The unseen validation archive reached **400/400 reviewed crops** from 155 works. This pass added **151** crops, retained all 249 prior rows, and verified the **60 frozen parity rows byte for byte**. The pack has **323/3,500 reviewed training crops** from all 45 eligible training works, an increase of 177. The checkpoint remains `PARTIAL_NOT_DISPATCHABLE`.

| Rare validation label | Distinct printed marks | Source works | More needed to reach 20 |
|---|---:|---:|---:|
| `*` | 37 | 20 | 0 |
| `†` | 38 | 9 | 0 |
| `‡` | 12 | 4 | 8 |
| `§` | 3 | 3 | 17 |

The 45 eligible works are reserved for training. Validation additions came from the separate validation roster. The 400-row selection kept the earlier rows and prioritized scarce symbols, layout coverage, and seeded audit crops. The private reserve retains 22 additional reviewed rows. Repeated appearances of the same mark on one physical page count once. Printed source context distinguishes explanatory table notes from regression significance marks and ordinary section citations.

The intake verified the registered source SHA-256 values and work-family separation. The candidate firewall covered 449 training and 750 validation crops and quarantined 10 crops whose parent pages matched the training pilot. PNG SHA-256, decoded RGB SHA-256 and perceptual dHash at Hamming distance ≤6 cleared all **129,200** reviewed train–validation comparisons and **48,924** comparisons of each new validation crop against the earlier rows and other additions. The available exports include 70 recovered historical v2 strips and the reserved pool fingerprints. The complete 177-strip v2 export remains unavailable and the sealed v3 shelf has no registered works.

The archive checksum and trainer input preflight passed. The Qwen3 coordinate round trip checked 115 training and 252 validation boxes. A separate re-render reproduced the parent and crop hashes for 180 reviewed rows, including all 151 validation additions. 35 of those additions contain a rare symbol. The focused CPU dataset suite passed 32 tests and 31 subtests. The offline resume check verified 1,189 eligible candidate checkpoints with 212 pending teacher calls. `lint-known-issues.sh` passed.

Signed-in `gpt-6.2-sol` and `gemini-4-hydrogen-medium` made 886 calls this pass, yielding 439 valid Sol replies and 438 valid Hydrogen replies. Measured Gemini weekly use was 52% at the start, peaked at **54%**, and ended at 54% across 120 observations. The lowest recorded internal free space during labeling was 50.4 GB. Pack data and scratch files stayed on Archive Test. The pass used **0.00 CU, zero Colab calls, and zero Mac heavy-lock acquisitions**.

The full pack still needs 3,177 reviewed training crops, the remaining rare validation marks, the sealed holdout, a passing strict 8-bit B13 receipt, and a second verified archive location. The full training pack ID has yet to be issued. `W52.proc-note-link-def-and-router` stays open. [Gate 2 and B13 results](note-link-v3-1a0-gate2.md)

| Private receipt | SHA-256 |
|---|---|
| Resumed crop and split verification | `20a28e158e9888951f1ee040acd5090c081a2724c8ced1d0ebd9bd4e125a2959` |
| Candidate work and image firewall | `100cbc967d362931549fea9e32cb8779cf6828f008d12857667aa6e60dc45af2` |
| Source-pixel reproduction | `37591e7313ca8512cb7a76b416698d4e3f8a6edbc52e419a4a2e65cb3cf4a23c` |
| Reviewed archive checksum manifest | `914bc43597ddad713d0fc7838be969acecaa14fbe4b6b352a2e46ce1da4f8fc7` |
| Teacher and quota receipt | `5317fb977632c762c8cc7f0a0c66d5b8cdecdb5f1fe7467ef47b528a68e8c779` |

## First L4 pack preparation pass · 2026-12-14 PT

**The 3 pt component calibration passed. The full scale-up gate remains open.** The offline checkpoint contains **146 reviewed training crops**, **249/400 reviewed validation crops** and the exact **60-row parity subset**. The training count includes 48 audited Pass 2 crops. The validation count includes the original 72 and 177 additions. The training volume and rare-symbol coverage remain below the full-pack requirements. The checkpoint is marked `PARTIAL_NOT_DISPATCHABLE`.

| Stage | Training | Additional unseen validation |
|---|---:|---:|
| Rendered candidates | 310 from 45 works | 550 from 149 works |
| Two replies saved | 121 | 272 |
| Two valid replies | 121 | 264 |
| Passed automatic consensus before pixel review and final quarantine | 104 | 221 |
| Reviewed and admitted this slice | 98 | 177 |
| Remaining to fresh-cohort floor | 3,354 to 3,500 | 151 to 400 |

| Rare symbol | Distinct reviewed train marks | Original validation | Reviewed validation additions | Validation total | Still needed |
|---|---:|---:|---:|---:|---:|
| `*` | 2 | 7 | 7 | 14 | 6 |
| `†` | 0 | 3 | 3 | 6 | 14 |
| `‡` | 1 | 0 | 4 | 4 | 16 |
| `§` | 0 | 1 | 0 | 1 | 19 |

The sampler used independent seeded body crops, PDF text geometry and raster proposals. Parent-page review established whether table symbols linked to explanations and distinguished section-sign references from section citations. True marks outside the 3 pt pairing limit remained in the review ledger. Regression significance symbols, section citations, footnote openers and rotated table fragments did not count as positive examples. Repeated appearances of the same mark on one physical page were counted once.

| Validation stratum | Reviewed total | Additions |
|---|---:|---:|
| anchor | 146 | 133 |
| footnote | 11 | 0 |
| multicol | 14 | 0 |
| split | 15 | 0 |
| symbols | 55 | 44 |
| worn | 8 | 0 |

The intake verified all 45 eligible training works and the registered identities and source SHA-256s of the newly sampled validation works. Image read-back checked PNG SHA-256, decoded RGB SHA-256 and dHash at distance ≤6. It covered the frozen validation sets, 70 recovered historical validation strips, both teacher pilots, the dry-run fixture and the exported fingerprints from nine populated source pools. It quarantined **10 candidate crops** after the pilot parent-page screen. The reviewed archive covers **45 training works** and **93 validation works**. It passed all **36,354** training–validation image-pair comparisons and the trainer's input preflight. The original `cc83b3fd` pack with all 177 historical v2 validation strips was unavailable to this slice. The sealed v3 shelf had zero registered works. The full pack still needs the remaining independently reviewed validation and training rows, rare-symbol support, and final gate receipts.

`gpt-6.2-sol` and `gemini-4-hydrogen-medium` used signed-in subscriptions for **786 calls**, yielding **387 valid Sol** and **385 valid Hydrogen** replies. Gemini weekly use started at 47%, peaked at **51%**, and ended at 51% across 133 measurements in 2,817 seconds. The labeling run ended at 01:23 PT after reaching the time reserved for final verification. This slice used **0.00 CU, zero Colab calls, and zero Mac heavy-lock acquisitions**. All new large artifacts stayed on Archive Test. The internal SSD measurements remained above 45 GB and the final split audit recorded 58.3 GB free.

The frozen independent Gate 2 validator passed. The prior strict 8-bit B13 receipt recorded a schema failure that Torch shares on the same strip. Under the shared-invalid policy (W46.p23-mlx-parity-shared-invalid, 2026-12-16), its rescore from the saved JSON passes, with 59 paired strips and the shared strip reported. This offline stage did not issue a replacement receipt. Gate 3's ≥99% valid-schema result has not been measured yet: the 400-strip validation set is not built, and the dry run's 59/60 is 98.3%. The rescore alone does not unblock `train_full`. The CPU note-link suite recorded **163 tests and 172 subtests passed, one skipped**. A separate source re-render reproduced the parent and crop hashes for 36 reviewed crops across the sampled strata. The Qwen3 `norm1000` round trip reconstructed 57 training and 149 validation target boxes. The largest edge errors were 0.086 pt and 0.096 pt respectively. The first three decoded training targets were checked against the source pixels. `lint-known-issues.sh` passed. [Gate 2 and B13 results](note-link-v3-1a0-gate2.md)

The private checkpoint at `/Volumes/Archive Test/ArchiveSuiteRehearsal-offload/W52.note-link-v3-1a1-pack/` contains the audited image tar, exact parity rows, model replies, completion and split audits, review sheets, pinned L4 recipe, trainer and resume commands. The image tar is local and has a verified checksum manifest. Full-pack identity and two-location archival remain pending. `W52.proc-note-link-def-and-router` stays open.

| Private receipt | SHA-256 |
|---|---|
| Frozen Pass 2 replay summary | `5e6256d45ac2bce1f4a2e2bbc38b5e56ec24f846075da97759f8721a73c9b970` |
| Final candidate manifest | `a3713445a30fdd99f2ad1ca0dd5879b7b057e851668895e9eef1458944d8446f` |
| Work and image verification | `574cbec1ded2f61280e6c173ed912c5d743d03a45a629ebfd13fe5a51cf59d06` |
| Source-pixel reproduction | `47e071fa6c2aadb9acb0d6529097d7621d9f71d1c87d43eaec430873dfcff1ac` |
| Offline checkpoint receipt | `0e79cb4578cf6203836372fb0b9803d6ca9abd634e84e07947d22e88c2fdda59` |
| Reviewed archive checksum manifest | `3ce34ac2293637b617613a578de3efb7791e045cfc4b505659bd30d5a1816340` |
| Gemini quota measurements | `5f629debbebc43708d47e2d2a0b3475110e098e39b3d1a7acf4ead0152f4a822` |
| Teacher-run receipt | `d9b62e2299e7ed311a36f2ea6d1bd21edbe22801e22e758b285ca862ba573103` |
| Initial teacher-run receipt | `c4bda9eb02f168be1d2b22112ddc4f61e1aeaa10b840dd669b5c686741452988` |

## Pass 2 replay · Connected-component ink boxes · 2026-12-14 PT

**The pixel check passed for the 3 pt consensus subset. Full scale-up remains open.** The frozen replies contain 38 correctly read marks. Twenty-four same-label pairs meet the 3 pt center limit and produce complete ink boxes in 23 of the 35 positive crops. Inspection of all 24 overlays confirmed that the consensus box landed on the intended mark. The other 14 pairs remain outside the center limit. Whole-crop agreement remains 48/60, including 25 empty pairs.

| Geometry check on the same 24 center-qualified marks | Raw teacher boxes | Teachers snapped independently |
|---|---:|---:|
| Both produced a box | 24 | 24 |
| IoU ≥0.50 | 16 | 23 |
| Identical boxes | 0 | 22 |
| Median IoU | 0.690 | 1.000 |

The independent comparison starts each snap at its own teacher's center. The production of a single consensus target starts at the midpoint, so comparing both teachers to that same output would make post-snap agreement automatic. The midpoint gave 21 numbered boxes, two asterisks and one double dagger. No dagger pair met the center limit and no section-sign note reference was present. The replay used the 60 input rows and the pre-reply pixel audit pinned below. [Dec 27 data admission rules](../../execution-plans/colab-dec27-finetune-plan.md#32-strict-contamination--holdout-firewall-repaired-validators--dec-13)

The optional `label-strips --snap-to-component` path pairs matching labels before measuring ink. It applies an adaptive grayscale threshold to a fixed neighborhood around the pair's midpoint at the crop's effective DPI. It selects the nearest complete 8-connected component, or aligned components for a multi-digit label, and returns their exclusive pixel bounds. Ambiguous, clipped and out-of-size components go to review. The v2.0 ink-width floor is 1.2 pt.

## Pass 2 · Positive-enriched teacher pilot · 2026-12-14 PT

**Scale-up remains inconclusive.** Both teachers agreed with the pixel-reviewed labels on all 60 crops. Their boxes agreed on **23/35 positive crops (65.7%)**, up from 7/12 (58.3%) in Pass 1. The pilot used 60 crops from all 45 eligible training works. The pixel review found printed note references in 35/60 crops, including 34/36 selected to challenge the teachers. [Dec 27 plan](../../execution-plans/colab-dec27-finetune-plan.md#32-strict-contamination--holdout-firewall-repaired-validators--dec-13)

### Teacher agreement

Gemini Hydrogen Medium (`gemini-4-hydrogen-medium`) and Codex Sol (`gpt-6.2-sol`) returned 60/60 valid replies each. Each found all 38 visible marks by label and returned `[]` on all 25 pixel-reviewed negatives. Whole-cohort exact agreement including empty pairs was **48/60 (80.0%)**. Exact positive agreement requires identical labels and counts and a one-to-one box-center match within 14 px (3.36 pt at 300 dpi) on every mark. The 23 matching positive crops passed the ink and box-size checks. The descriptive 95% Wilson interval for 23/35 is 49.2–79.2%. The crops were deliberately enriched and the interval describes the pilot sample.

| Stratum | Crops | Both empty | Exact positive | Box-placement disagreement | All marks at IoU ≥0.50 |
|---|---:|---:|---:|---:|---:|
| Single-column anchor | 9 | 2 | 5 | 2 | 5 |
| Split spreads | 10 | 3 | 6 | 1 | 4 |
| Symbol and lettered challenges | 15 | 5 | 4 | 6 | 1 |
| Same-page footnote sources | 8 | 2 | 4 | 2 | 3 |
| Multi-column | 5 | 4 | 1 | 0 | 1 |
| Worn-scan sources | 7 | 3 | 3 | 1 | 1 |
| No-notes controls | 6 | 6 | 0 | 0 | 0 |
| **Total** | **60** | **25** | **23** | **12** | **15** |

Centers matched for **24/38 marks (63.2% symmetric marker F1)**. Across all 38 same-label pairs, including the disagreements, center distance was **1.38 pt median, 20.16 pt p90 and 37.86 pt maximum**. Fifteen pairs were within 1 pt. For the 24 pairs within the 14 px cutoff, median center distance was 0.65 pt and median intersection over union (IoU) was 0.690. Across all same-label pairs, median IoU was **0.429**, and **16/38** reached IoU ≥0.50.

All 12 disagreements involved box placement. Overlays on the source pixels showed no clipped target or misread label. All 14 over-limit box pairs had a larger horizontal than vertical error, and Gemini was rightward of Sol in 12. The center gaps on those pairs spanned **16.7–157.7 px**. These pairs explain why accurate reading alone did not clear the gate.

| Glyph class | Pixel-reviewed marks | Correct labels, each teacher | Center match | IoU ≥0.50 |
|---|---:|---:|---:|---:|
| Numbered | 29 | 29 | 21 | 15 |
| Asterisk | 5 | 5 | 2 | 0 |
| Dagger | 1 | 1 | 0 | 0 |
| Double dagger | 1 | 1 | 1 | 1 |
| Section sign | 0 | 0 | 0 | 0 |
| Paragraph sign | 0 | 0 | 0 | 0 |
| Lettered | 2 | 2 | 0 | 0 |

The four evaluated symbol classes had **3/7 center matches** and **1/7 IoU matches** on the seven visible symbol marks. Both teachers excluded the section and paragraph citation distractors. The plan requires source-pixel confirmation and agreement for data admission. It has no separate numeric pilot-wide threshold. Coverage improved, but the symbol and multi-column samples are too small to support scaling and the tighter prompt did not resolve the placement errors.

### Selection and isolation

Embedded PDF text geometry and simple image-component scouting proposed targets. The source-pixel review checked them before seeing any teacher reply. The 60 crops include 36 targeted strips, 12 set aside randomly with two from each of the six strata, and 12 to cover the remaining works. All 12 random audit crops were empty of note references. The targeted strips include body and explanatory table symbols, split-spread and multi-column crops, and faint and worn scans. The review confirmed five asterisks, one dagger and one double dagger. It also found two lettered translator's notes and verified their adjacent numbered reference marks. Section and paragraph signs were present as citation distractors. The scout did not establish positives for either sign. The current localizer schema accepts numbers and `*`, `†`, `‡`, `§`. Lettered and paragraph-marker results are exploratory.

The 300 dpi crops retained at least 157 px horizontally and 132 px vertically around every targeted region. Vertical edges were placed near quiet scan rows. The split-spread stratum contains eight left-side and two right-side crops. Pixel review found all targeted glyphs and their immediate context fully visible. Each teacher received the same ruler image without the scouting proposals. The tightened prompt calls for integer `[left,top,right,bottom]` coordinates in clean-crop pixels, with exclusive right/bottom edges. It tells the teachers to place each edge just outside the mark's ink, verify the box center, and return a bare JSON array of objects with exactly `label` and `bbox_2d`.

All 45 source PDFs matched their registered SHA-256. The work-family audit passed across 36 pool pairs, with additional exclusions for the live numbered-endnotes replacements and the frozen v3 validation sources. The selected crops use 60 distinct physical pages outside Pass 1's 50 page references. Every clean PNG and ruler was read back and hash-verified. Each comparison checked PNG SHA-256, decoded RGB SHA-256 and dHash at distance ≤6.

| Comparison | Image pairs | Collisions |
|---|---:|---:|
| Pilot crops against all 72 current v3 validation crops | 4,320 | 0 |
| Pilot crops against all 70 locally recovered historical v2 validation crops | 4,200 | 0 |
| Pilot crops against all 72 crops from the earlier v3 freeze | 4,320 | 0 |
| Pilot crops against 132 sampled crops from eight populated validation and reserved pools | 7,920 | 0 |
| Pilot parent pages against 113 sampled pages from those pools | 6,780 | 0 |

Six candidates were excluded by the reserved parent-page fingerprint screen. Reserved image checks cover the frozen exports, which sample each registered work. The complete original 177-strip v2 validation pack was unavailable for crop-by-crop read-back. The sealed v3 shelf has zero of the plan's 12 works registered. The 60 frozen parity rows were verified byte-for-byte inside the current validation manifest.

### Run and receipts

The subscriptions used **0.00 CU, zero Colab calls and zero Mac heavy-work lock acquisitions**. The 120 crop calls took 446 s wall time with at most three concurrent calls per teacher. Median latency was 15.67 s for Gemini and 8.24 s for Codex. Gemini's weekly usage read **46%** before each batch and after the run, below the 75% ceiling. The pilot used signed-in subscriptions with paid API keys stripped. The 23 offline dataset and split tests, ten strict JSON parser fixtures, `lint-known-issues.sh` and the policy coherence check passed.

The private `ArchiveSuiteRehearsal/W52.note-link-v3-1a1/pass2/` cache holds the clean scans, rulers, review sheets, raw replies, per-work and per-label audits and aggregate receipts. A second read-back verified all 250 files in the digest list.

| Private receipt | SHA-256 |
|---|---|
| Input manifest | `61284ed4491d4dcffb58f6db365c6ccee4c6e8ed52718fc626f09ab767c853b3` |
| Input verification | `8bb656625e7a681a70c67b52239121874a2f7e98f57ec1faf5551ee071b18dfa` |
| Pre-reply pixel review | `80b42424a6f406f9a2e4a9ef912d6b32a029546f4290fc80c4bb6186af63de69` |
| Agreement summary | `1ef48adac1c76ad8ce79c8f50fa3471a974dff8f56602c0c7374b0bdd6823b13` |
| Pixel-review comparison | `9546dcea702a4136caefc5b408f0b59df31088bf34e9d1e5c301a5bfb2901a66` |
| Quota log | `8d0a77547f31fe32fd96fd9a876e6171dc504fbc95151ba6c469bcc913579727` |
| Checksum manifest | `49b973f8588e7336f39dc5652212c7e103540837f4948a830076d13ca19794a0` |

### Full-pack gap

Gate 3 calls for 400 unseen validation strips. The frozen set has 72, a gap of **328**. The four rare classes in the plan each need at least 20 real unseen boxes.

| Evaluated class | Frozen real validation boxes | Additional boxes needed |
|---|---:|---:|
| Asterisk (`*`) | 7 | 13 |
| Dagger (`†`) | 3 | 17 |
| Double dagger (`‡`) | 0 | 20 |
| Section sign (`§`) | 1 | 19 |

The pilot crops are training sources and contribute zero to these validation counts. No `train_full` input ID, training manifest, 400-row validation manifest, archive or two-location receipt was issued. The fresh-cohort plan calls for at least 3,500 audited training strips if the historical v2 anchor cannot be hash-verified. The 20-row Gate-2 fixture includes 18 rows from currently eligible training works. It is a dry-run fixture with its own audit. [Data composition and validation gates](../../execution-plans/colab-dec27-finetune-plan.md#33-content-addressed-data-composition--persistent-page-identity-contract)

## Pass 1 · Blind sampling · 2026-12-13 PT

**2026-12-13 PT · Teacher pilot complete · Scale-up inconclusive · 0.00 CU of 18.00 CU**

Gemini Hydrogen Medium and Codex Sol labeled all 50 frozen pilot crops. They agreed on 45 crops, including 38 where both returned no marker. They agreed on seven positive crops and on zero symbol markers. The pilot did not establish coverage for the full six-stratum dataset, so `train_full` build and dispatch remain pending. [Dec 27 plan](../../execution-plans/colab-dec27-finetune-plan.md)

## Teacher agreement

| Sampling group | Valid pairs | Both empty | Agreed positive | Disagreed | Pixel audits |
|---|---:|---:|---:|---:|---:|
| Single-column endnotes | 9 | 6 | 2 | 1 | 4 |
| Split spreads | 9 | 4 | 4 | 1 | 3 |
| Symbol-marker sources | 8 | 8 | 0 | 0 | 3 |
| Same-page footnote sources | 8 | 6 | 0 | 2 | 3 |
| Multi-column body | 8 | 8 | 0 | 0 | 3 |
| Worn-scan candidates | 8 | 6 | 1 | 1 | 4 |
| **Total** | **50** | **38** | **7** | **5** | **20** |

Whole-crop agreement was **45/50 (90.0%)**. On the **12 crops with at least one proposed marker**, agreement was **7/12 (58.3%)**. Agreement required the same set of labels and one-to-one box-center matches within 14 px at 300 dpi (about 3.4 pt). The seven matching crops also passed the printed-ink and box-size checks. Gemini proposed 11 boxes and Codex proposed 12. Seven matched, for a symmetric marker F1 of **60.9%**. Each returned 50 valid replies. Median latency was 10.15 s on Gemini and 7.26 s on Codex. The run took 281.02 s with up to three crops in flight per provider and quota checks between batches.

A blind review sampled two clean crops in each stratum before comparing teacher replies. Eleven of the 12 crops were classifiable from the crops alone, and both teachers gave the correct labels on those 11. Review covered all five disagreements and six sampled unanimous negatives, with 20 unique crops inspected in total. Four disputes involved a correctly read label with box centers **21.0–50.0 px** apart. The fifth was a clipped context case. The verified parent scan showed that it was a body marker above the footnote rule, which Codex found and Gemini missed. All six sampled unanimous negatives were confirmed.

## Pack decision

The plan requires agreement and source-pixel review at admission, independent sampling across the intended strata, and at least 20 real unseen validation boxes for each evaluated rare class. It sets no separate numeric pilot-wide agreement threshold. The **90.0%** aggregate is dominated by empty crops. Symbol-source, same-page footnote and multi-column groups yielded zero agreed positives, and the one visually confirmed asterisk was a box disagreement. The existing 72 validation crops contain seven asterisks, three daggers, zero double daggers and one section sign. All four classes are below the rare-class validation support floor. Scale-up is **inconclusive** on this pilot.

The phase therefore has no new pack input ID, training manifest, 400-row validation manifest, image tarball or two-location pack receipt. The frozen 72 validation rows and 60 parity rows are available for the next admission pass. The owner designated Archive Test (also backed up via CrashPlan) and the owner's private Google Drive under `My Drive/ArchiveSuite-Colab/` as the two durable archive locations.

## Local data checks

Read-back reverified the 50 pilot images and 72 frozen validation images against their PNG SHA-256, decoded RGB SHA-256 and dHash. The pinned master inventory returned `DISJOINT_OK` across 36 populated pool pairs. Of 66 registered training works, 45 qualified for pilot sampling after screening against the historical exclusions, live numbered-endnotes panel, and frozen v3 validation source list. The 36 sampled PDFs matched their registered SHA-256s. A seeded sample used the rendered source pixels and layout assignments. The nine spread crops stayed within one side of each physical page. The six sampling groups are provisional until the labels and layout are reviewed.

| Candidate group | Crops |
|---|---:|
| Single-column endnotes | 9 |
| Split spreads | 9 |
| Symbol-marker source candidates | 8 |
| Same-page footnote source candidates | 8 |
| Multi-column body | 8 |
| Archival-scan candidates for worn pages | 8 |

The 50 pilot crops returned `DISJOINT_OK` on all 3,600 image-pair comparisons against the 72 frozen validation crops. A second check compared them against 132 sampled crops from eight historical validation and reserved pools. Each of the 6,600 comparisons had coverage for PNG SHA-256, decoded RGB SHA-256, and dHash at distance ≤6. All three checks found zero collisions. The 60 frozen parity rows remain byte-identical members of the 72-row validation set. The inventory has zero registered v3 sealed-shelf works as of this check.

| Private receipt | SHA-256 |
|---|---|
| Pilot JSONL | `15ca3304033f2decaf4ab6352aef73a1c47df38c199931dac0e8a4d0d9b3e7ff` |
| Pilot preparation receipt | `c9698d8ccad625ddf3886f5b39e88bc5f6e3d3e510af4d8f3eeb6086042ccf2b` |
| Pilot versus reserved crops | `09843e60c39b401d2e2bf1a704e7b748139224bedd6e7fa61af2bbe1677300b0` |
| Frozen parity JSONL | `febeb92cdc88c74d597f1ac3f91d3380aa0233584aa96d72575f1d398a39cdf4` |

Pilot crops, raw replies and per-work and per-label audit records are in the private `ArchiveSuiteRehearsal/W52.note-link-v3-1a1/` cache. Git carries the aggregate receipt and digests.

| Pilot receipt | SHA-256 |
|---|---|
| Agreement summary | `eb34221bae61ba3adca9889c2aad8d8ccc25a782bc7d842277587efd4d4d8c9e` |
| Scale-up decision and pixel audit | `bbeaf034682836f7575afc4edd456648928502f46a05c6406961be61ea712150` |
| Input hash and overlap reverification | `f8ff595dcc2f477d285849edf07ab4ab1e45c2b8371dd71d33fec9def204800f` |

## Prerequisites and verification

- The orchestrator authorized 1A-1 with the shared dry-run schema miss. Read-back confirmed that Gate-2 and 8-bit B7 passed. The stored strict 8-bit B13 verdict records the same schema failure in both Torch and MLX. The 2026-12-16 rescore leaves that shared strip out of the pairing and passes the receipt, with Gate 3 still unmeasured. The 60 image grids matched, maximum ground-truth-anchored displacement was 2.788 pt, center F1 increased by 0.016529, and there were zero additional hard-negative false positives. The full-training checkpoint still needs its own strict parity and quality measurements. [1A-0 measurements](note-link-v3-1a0-gate2.md)
- The 2026-12-13 owner authorization in `~/Claude/CLAUDE.md` covered sending the pilot images to both signed-in subscriptions. The pilot used zero Colab calls, spent 0.00 CU and acquired the Mac heavy-work lock zero times.
- The local note-link and Colab harness checks passed with 169 tests, 163 subtests and two skips. The merge fixture ran in temporary scratch on Archive Test to meet its disk check. `lint-known-issues.sh` and the policy coherence check passed.

## Measurement card

- **Truth.** Source-pixel checks cover 20 of the 50 pilot crops, including the blind random sample. The frozen validation labels retain their original source-pixel and ink audits.
- **Selection.** Seed 42 sampled 50 crops from 36 works independently of Vision and both teachers. The six groups reflect source and layout candidates. A source marked for symbols can yield a strip with no symbol.
- **Comparison.** The two teachers used the same 50 images and prompt. The 14 px pairing radius and printed-ink checks were applied before scoring pack admission.
- **Scope.** The result measures inter-teacher agreement on this pilot. Train-pack admission and full 400-strip validation verification are pending. `W52.proc-note-link-def-and-router` remains open.
