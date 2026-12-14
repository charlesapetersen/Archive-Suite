# Priority 1A-1 · Primary Unified Localizer v3

**2026-12-13 PT · Data preflight only · 0.00 CU of 18.00 CU**

Prepared 50 unlabelled pilot crops from 36 registered training works to measure labeling throughput and sample the kinds of pages the plan calls for. The 3,200–3,500-strip training pack and 400-strip validation set are pending. Colab L4 training, the raw adapter, synchronized MLX bundles, strict parity, full validation on both bundles, and the checksum archive are pending. [Dec 27 plan](../../execution-plans/colab-dec27-finetune-plan.md)

## Local data checks

The pinned master inventory returned `DISJOINT_OK` across 36 populated pool pairs. Of 66 registered training works, 45 qualified for pilot sampling after screening against the historical exclusions, live numbered-endnotes panel, and frozen v3 validation source list. The 36 sampled PDFs matched their registered SHA-256s. A seeded sample used the rendered source pixels and layout assignments. The nine spread crops stayed within one side of each physical page. The six sampling groups are provisional until the labels and layout are reviewed.

| Candidate group | Crops |
|---|---:|
| Single-column endnotes | 9 |
| Split spreads | 9 |
| Symbol-marker source candidates | 8 |
| Same-page footnote source candidates | 8 |
| Multi-column body | 8 |
| Archival-scan candidates for worn pages | 8 |

The 50 pilot crops returned `DISJOINT_OK` against all 72 frozen validation crops. A second check compared them against 132 sampled crops from eight historical validation and reserved pools. Each of the 6,600 comparisons had coverage for PNG SHA-256, decoded RGB SHA-256, and dHash at distance ≤6. All three checks found zero collisions. The 60 frozen parity rows remain byte-identical members of the 72-row validation set. The inventory has zero registered v3 sealed-shelf works as of this check.

| Private receipt | SHA-256 |
|---|---|
| Pilot JSONL | `15ca3304033f2decaf4ab6352aef73a1c47df38c199931dac0e8a4d0d9b3e7ff` |
| Pilot preparation receipt | `c9698d8ccad625ddf3886f5b39e88bc5f6e3d3e510af4d8f3eeb6086042ccf2b` |
| Pilot versus reserved crops | `09843e60c39b401d2e2bf1a704e7b748139224bedd6e7fa61af2bbe1677300b0` |
| Frozen parity JSONL | `febeb92cdc88c74d597f1ac3f91d3380aa0233584aa96d72575f1d398a39cdf4` |

## Dispatch readiness

- The orchestrator authorized 1A-1 with the shared dry-run schema miss. Read-back confirmed that Gate-2 and 8-bit B7 passed. The stored strict 8-bit B13 verdict records the same schema failure in both Torch and MLX. The 60 image grids matched, maximum ground-truth-anchored displacement was 2.788 pt, center F1 increased by 0.016529, and there were zero additional hard-negative false positives. The full-training checkpoint still needs its own strict parity and quality measurements. [1A-0 measurements](note-link-v3-1a0-gate2.md)
- Both subscription labeling routes returned valid responses on a synthetic crop. Automatic approval review rejected the private pilot transfer because it found authorization for Colab training and private staging, and required explicit approval for sending the crop images to Gemini and Codex. The pilot has no labels or measured agreement on real crops.
- Archive Test had 1.4 TiB free and passed a temporary write and read-back check. The two mounted external volumes are partitions on the same physical USB drive. Internal storage had 14 GiB free. The plan's separate archive disk therefore remains pending.
- `colab usage` reported 479.61 CU before and after preflight with zero active assignments. `colab sessions` confirmed zero sessions. The private compute ledger records the preflight with 0.00 CU charged and no allocation. The Mac heavy-work lock was never acquired.
- The note-link and Colab preflight tests passed with 177 tests, 163 subtests and three skips. `lint-known-issues.sh` passed.

## Measurement card

- **Truth.** The pilot contains unlabelled rendered crops. The 72 existing validation labels come from the frozen 1A-0 cohort and include its original source-pixel and ink audits.
- **Selection.** The pilot sampled one crop per selected page using seed 42, registered layout assignments and a minimum printed-ink check. Selection was independent of Vision detections and both labeling models.
- **Comparison.** The preflight compared training candidates and evaluation fingerprints for collisions. Model comparisons on 1A-1 await a trained checkpoint.
- **Noise.** File and image-overlap checks are deterministic for this sample. The pilot provides zero paired labels or predictions for estimating accuracy, confidence intervals, or a rerun floor.
- **Scope.** The results cover the 50 candidate crops and the sampled reserved pixels. Full-pack admission, the remaining validation rows, training, parity and archival are open. `W52.proc-note-link-def-and-router` is open.
