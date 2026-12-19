# Priority 1A-1 localizer v3 training run

## Colab L4 training and Mac conversion · 2026-12-17 PT

**The trained checkpoint fails Gate 3 on both Torch and 4-bit MLX. It is not adopted, and the frozen v2 localizer stays in use.** It fails Gate 3 on F1, precision, hard-negative false positives and valid schema. Strata without symbols are near the bars. The failures are concentrated in the symbol-footnote stratum. Regression-table significance stars and daggers are read as note markers, and the double-asterisk label is outside the schema. Recall of section signs and double daggers is low. The 8-bit build passes strict B13 parity with Torch. The 4-bit build fails it on hard negatives, as the 1A-0 dry-run 4-bit build did.

### Training

- `Qwen/Qwen3-VL-4B-Instruct@ebb281ec70b05090aa6165b016eac8ec08e71b17`, `llm_only` LoRA rank 32, α 64, BF16, 3 epochs, gradient accumulation 8, learning rate 1e-4, negative weight 0.35, seed 42.
- 3,933 training rows: 3,602 admitted crops and the train-only synthetic rare-symbol strips. 400 unseen validation strips and the frozen 60-row parity subset. Pack input ID `e214de59734c221e1a0d9ecbd2b0f75f94403f5e9237b29321195d8d9f4a58a2`.
- 1,476 optimizer steps with zero overflow skips. Peak CUDA memory was 9.72 GiB. The best epoch by validation F1 was epoch 3, which is also the final adapter.
- The job ran on the Agent Manager Colab lane in 45-minute L4 slices, resuming from `resume.pt`. Slice 1 was stopped by the owner's drive-out and booked 0.52 CU. Slices 2–5 booked 3.98, 3.38, 3.39 and 3.47 CU. The total is **14.74 CU** against the 18 CU cap, using the per-slice ceiling estimates. There was no paid API spend.

| Epoch (Torch, 400 strips) | Center recall | Center precision | Center F1 | Valid schema | Hard-negative FP boxes |
|---|---:|---:|---:|---:|---:|
| 1 | 0.869 | 0.759 | 0.810 | 391/400 | 56 |
| 2 | 0.905 | 0.776 | 0.836 | 393/400 | 57 |
| 3 (kept) | 0.898 | 0.797 | **0.844** | 391/400 | 48 |

### Gate 3 (400 unseen strips)

| Bar | Required | Torch epoch 3 | MLX 4-bit |
|---|---:|---:|---:|
| Center F1 | ≥ 0.945 | 0.844 | 0.824 |
| Center precision | ≥ 97.5% | 79.7% | 77.1% |
| Hard-negative strips with a false positive | ≤ 0.5% | 20/185 (10.8%) | 19/185 (10.3%) |
| Valid schema | ≥ 99.0% | 97.75% | 97.25% |
| Median center error | ≤ 0.50 pt | 0.442 pt | 0.394 pt |

| Stratum (Torch / MLX 4-bit) | Strips | Boxes | Recall | Precision | Floor |
|---|---:|---:|---|---|---|
| Anchor (numbered, 1-col) | 220 | 97 | 0.990 / 0.979 | 0.941 / 0.979 | clean 1-col ≥ 95% |
| Symbols | 132 | 131 | **0.809 / 0.794** | **0.650 / 0.598** | ≥ 85% |
| Split two-up | 15 | 15 | 1.000 / 1.000 | 1.000 / 1.000 | inconclusive (< 20 boxes) |
| Multi-column | 14 | 15 | 1.000 / 1.000 | 1.000 / 1.000 | inconclusive |
| Numeric footnotes | 11 | 8 | 1.000 / 0.875 | 1.000 / 1.000 | inconclusive |
| Worn | 8 | 9 | 0.778 / 0.778 | 1.000 / 1.000 | inconclusive |

Symbol recall on Torch: `†` 45/45 (Gate 3's dense-dagger floor is ≥ 75%), `*` 34/39, `‡` 15/25, `§` 11/20. The symbol stratum accounts for 57 of Torch’s 63 false-positive boxes and eight of its nine invalid replies. Seven were schema rejections for the unsupported `**` label, and one was malformed JSON. The ninth invalid reply was a schema rejection in the worn-scan stratum. A pixel check of six false-positive hard negatives showed regression-table significance stars (`0.378*`, `0.20**`) and table daggers (`0.25†`). The validation labels treat those as non-notes.

### Quantization parity (frozen 60 strips, `b13_v3_strict`)

All 60 parity rows are also in the 400-strip Gate 3 validation set.

| Build | Grid match | Worst GT-anchored displacement | p90 | ΔF1 vs Torch | Newly incorrect hard negatives | Verdict |
|---|---:|---:|---:|---:|---:|---|
| MLX 8-bit | 58/58 paired | 0.46 pt | 0.10 pt | +0.017 | 0 | **PASS** |
| MLX 4-bit | 59/59 paired | 0.61 pt | 0.45 pt | −0.086 | **10** | **FAIL** |

The 4-bit build's box geometry stays close to Torch. Its failure comes from ten extra boxes on hard-negative strips. Across all 400 strips, the 4-bit build trails Torch by 0.020 F1. The 4-bit Mac run took a median of 1.39 s per strip. Peak lifetime footprint was 4.39 GiB with no swap growth.

### Archive

- Adapter (epoch 3 = best = final, `adapter_model.safetensors` SHA-256 `47e7871cea938ce1d765f36eb40b0e4f4ac01ae1b97ab36559a1a36dafa82e4b`). Stored with epochs 1–2, all receipts and the exact training pack (`pack/`: train, validation and parity JSONL, `images.tar`, `freeze.json`, gate receipts) in `~/Models/archive-suite/note-link-v3-1a1-localizer-4b/` with a `SHA256SUMS`. The pack and adapter were checksum-verified against the Archive Test originals.
- Archive Test also holds the original results folder under `W52.note-link-colab-1a1-and-1b-review/1a1-train/results/`. It holds the MLX 4-bit and 8-bit bundles, built from that adapter, in `ArchiveSuite-W52-mlx/note-link-v3-1a1-e214de59734c/`.
- No private Google Drive copy was made. Colab runs here use the runtime's local disk, and mounting Drive needs an interactive sign-in.

## Measurement card

- **Truth.** These are the 400 validation strips frozen for v3. They were admitted with two teachers (Sol and Claude Sonnet 5.5) and visually reviewed, from 155 works disjoint from training. Printed context decided whether table marks are notes. No scored route drafted these labels. The owner did not check them.
- **Selection.** The strips were chosen by stratum and rare-symbol coverage before training. The run used those same 400 strips to rank epochs by F1, and the top epoch was also the final epoch. Treat Gate 3 here as validation evidence. Adoption requires independent evidence on the sealed shelf for the chosen checkpoint and the owner’s blind check of about 20 symbol-stratum validation strips.
- **Comparison.** Torch and MLX used the same strips, prompt, processor bounds (3,136–500,192 px, patch 16), thinking off and a 512-token cap. Frozen v2 was not rerun on these strips, so this card does not establish whether v3 is better or worse than v2. Gate 5's split diag-8 replay does that.
- **Noise.** n = 400 strips and 275 boxes, from one seed. The gaps to the bars (F1 −0.10, precision −18 points) are far outside any plausible rerun spread. The 4-bit versus Torch gap of 0.020 F1 on 400 strips is within the range one seed can move.
- **Scope.** This run does not settle the final candidate, which `W52.note-link-vlm-v3-ablate-polish` and `W52.note-link-vlm-v3-confirm` decide. Nor does it settle real `LocalModelWorker.py` parity or Gate 5/6. `W52.note-link-vlm-v3-mac-eval` covers those for the winning checkpoint. Whether a 6-bit or mixed-precision build would hold 8-bit parity at an acceptable Mac footprint is unmeasured.
