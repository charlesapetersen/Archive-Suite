# Priority 1A-1 · Primary Unified Localizer v3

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

- The orchestrator authorized 1A-1 with the shared dry-run schema miss. Read-back confirmed that Gate-2 and 8-bit B7 passed. The stored strict 8-bit B13 verdict records the same schema failure in both Torch and MLX. The 60 image grids matched, maximum ground-truth-anchored displacement was 2.788 pt, center F1 increased by 0.016529, and there were zero additional hard-negative false positives. The full-training checkpoint still needs its own strict parity and quality measurements. [1A-0 measurements](note-link-v3-1a0-gate2.md)
- The 2026-12-13 owner authorization in `~/Claude/CLAUDE.md` covered sending the pilot images to both signed-in subscriptions. The pilot used zero Colab calls, spent 0.00 CU and acquired the Mac heavy-work lock zero times.
- The local note-link and Colab harness checks passed with 169 tests, 163 subtests and two skips. The merge fixture ran in temporary scratch on Archive Test to meet its disk check. `lint-known-issues.sh` and the policy coherence check passed.

## Measurement card

- **Truth.** Source-pixel checks cover 20 of the 50 pilot crops, including the blind random sample. The frozen validation labels retain their original source-pixel and ink audits.
- **Selection.** Seed 42 sampled 50 crops from 36 works independently of Vision and both teachers. The six groups reflect source and layout candidates. A source marked for symbols can yield a strip with no symbol.
- **Comparison.** The two teachers used the same 50 images and prompt. The 14 px pairing radius and printed-ink checks were applied before scoring pack admission.
- **Scope.** The result measures inter-teacher agreement on this pilot. Train-pack admission and full 400-strip validation verification are pending. `W52.proc-note-link-def-and-router` remains open.
