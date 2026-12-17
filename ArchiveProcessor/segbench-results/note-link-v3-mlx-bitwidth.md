# Note-link localizer v3: 6-bit and mixed-precision MLX builds

## Mac MLX bit-width check on the 1A-1 adapter · 2026-12-17 PT

**The 6-bit build keeps 8-bit parity. Both mixed 4/8-bit builds fail the same way the 4-bit build does.** On the frozen 60 parity strips, 6-bit passes strict B13 (`b13_v3_strict`) with ΔF1 0.000, every box paired with Torch and no newly incorrect hard negatives. On the 400 validation strips it matches Torch's hard-negative behaviour exactly: 20 of 185 strips and 48 boxes. Its only loss is one malformed reply, on a strip with ten dagger notes, where the boxes were right but the JSON did not parse. That one reply costs 3.6 points of recall. 8-bit also changed one reply's status on the 400 strips, at a cost of one box. 6-bit peaks at 5.79 GB (5.40 GiB) lifetime footprint, against 6.80 GB for 8-bit and 4.72 GB for 4-bit, with no swap growth. Every width is far below the 18 GB Mac bar, but 6-bit runs about 1.1 GB above the 4-bit worker that the v3 plan budgets.

Raising attention projections to 8-bit (`4-8attn`) did not help, nor did raising mlx-lm's `mixed_4_8` edge layout (`4-8edge`). Each mixed build kept a 4-bit body and failed B13 with ten newly incorrect hard negatives, as the 4-bit build did. The hard-negative drift therefore comes from the 4-bit body, not from the attention layers or the first and last layers.

### What changed

`note_link_vlm_mlx_eval.py merge-convert` now accepts `--bits 4 6 8`. On the `--direct-mlx-merge` path it also accepts `--mixed 4-8attn 4-8edge`, which writes `mlx-mixed-<recipe>/` with per-module widths in `config.json`. `mlx_vlm.load` reads those widths back, and `conversion_meta.json` and eval summaries record the `quant_recipe`. Vision modules stay unquantized in every build. `4-8attn` keeps every self-attention q/k/v/o projection and the tied embedding at 8-bit (145 modules). `4-8edge` keeps v_proj and down_proj at 8-bit in the first and last eighth of the 36 layers and in every third layer between, plus the embedding (37 modules).

### Quantization parity (frozen 60 strips, `b13_v3_strict`)

| Build | Disk | Paired / grid match | Worst GT-anchored displacement | p90 | ΔF1 vs Torch | Newly incorrect hard negatives | Verdict |
|---|---:|---:|---:|---:|---:|---:|---|
| MLX 8-bit (1A-1) | 4.77 GiB | 58/58 | 0.46 pt | 0.10 pt | +0.017 | 0 | **PASS** |
| MLX 6-bit | 3.83 GiB | 58/58 | 0.55 pt | 0.21 pt | 0.000 | 0 | **PASS** |
| MLX mixed 4/8 attention | 3.52 GiB | 59/59 | 0.68 pt | 0.47 pt | −0.077 | **10** | FAIL |
| MLX mixed 4/8 edge | 3.31 GiB | 59/59 | 0.75 pt | 0.46 pt | −0.086 | **10** | FAIL |
| MLX 4-bit (1A-1) | 2.89 GiB | 59/59 | 0.61 pt | 0.45 pt | −0.086 | **10** | FAIL |

6-bit's raw replies matched Torch byte for byte on 65.5% of paired strips (8-bit 72.4%, 4-bit 22.0%), and its paired box agreement was 1.000.

### 400 validation strips (same strips, prompt and processor as Torch)

| Build | Recall | Precision | F1 | HN strips with FP | HN FP boxes | Valid schema | Median center err | Raw reply = Torch | HN strips newly wrong vs Torch | Lifetime peak footprint | Median s/strip |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Torch epoch 3 | 0.898 | 0.797 | 0.844 | 20/185 | 48 | 391/400 | 0.442 pt | 400/400 | 0 | — | — |
| MLX 8-bit | 0.898 | 0.799 | 0.846 | 20/185 | 48 | 390/400 | 0.436 pt | 306/400 | 0 | 6.80 GB (6.33 GiB) | 1.84 |
| MLX 6-bit | 0.862 | 0.790 | 0.824 | 20/185 | 48 | 390/400 | 0.432 pt | 282/400 | 0 | 5.79 GB (5.40 GiB) | 1.63 |
| MLX mixed 4/8 attention | 0.891 | 0.773 | 0.828 | 20/185 | 57 | 390/400 | 0.467 pt | 198/400 | 1 | 5.45 GB (5.08 GiB) | 1.55 |
| MLX mixed 4/8 edge | 0.873 | 0.777 | 0.822 | 19/185 | 53 | 387/400 | 0.434 pt | 198/400 | 1 | 5.18 GB (4.83 GiB) | 1.50 |
| MLX 4-bit (1A-1) | 0.884 | 0.771 | 0.824 | 19/185 | 54 | 389/400 | 0.394 pt | 201/400 | 1 | 4.72 GB (4.39 GiB) | 1.39 |

Per strip, compared with Torch: 8-bit lost one anchor box and gained one symbol box. 6-bit lost all ten boxes on strip `749063217a…` (ten `†`), where it wrote `[341,612),(359,684]` instead of `[341,612,359,684]` and the reply failed to parse (`malformed`). It lost nothing anywhere else. 4-bit lost four boxes across four strips (three replies broke their JSON with a stray quote, and one read `‡` as `†`). No build had swap growth.

### Archive

- Builds: `/Volumes/Archive Test/ArchiveSuite-W52-mlx/note-link-v3-1a1-e214de59734c-bitwidth/` (`mlx-6bit`, `mlx-mixed-4-8attn`, `mlx-mixed-4-8edge`). The processor sidecars hash identically to the 1A-1 4/8-bit builds' receipt. The builds can be rebuilt from the archived adapter in about 20 s each.
- Receipts, run script and comparison scripts: `~/Models/archive-suite/note-link-v3-1a1-localizer-4b/receipts/mac-bitwidth/` (added to that folder's `SHA256SUMS`), with a checksum-verified copy in the builds folder's `archive-receipts/`.
- The 1A-1 8-bit build in `note-link-v3-1a1-e214de59734c/` gave the 8-bit 400-strip reference, which 1A-1 had not run.

## Measurement card

- **Truth.** The truth is the frozen 1A-1 truth: the 60 parity strips and 400 validation strips that two teachers admitted and that were visually reviewed (see [`note-link-v3-1a1-train.md`](note-link-v3-1a1-train.md)). For parity, the reference is the Torch epoch-3 receipts of the same adapter. No scored build drafted any label. The owner did not check them.
- **Selection.** The strips were fixed before training. No bit width chose them.
- **Comparison.** All builds come from one adapter (`adapter_model.safetensors` `47e7871c…`) by the same direct MLX merge, with affine quantization and group size 64. They use the same `mlx-vlm 0.7.4`, prompt, processor bounds (3,136–500,192 px, patch 16), thinking off, a 512-token cap and greedy decoding, run one at a time under the heavy lock on this Mac.
- **Noise.** n = 60 strips for B13 and 400 strips (275 boxes) for validation, from one seed and one run per build. Decoding is deterministic, so a rerun reproduces each reply. The 6-bit versus 8-bit gap on 400 strips is one malformed reply on one dense strip, against one status change for 8-bit. That is a tie in reply-level stability, not evidence that 6-bit reads daggers worse. The ten-hard-negative B13 failure repeats identically in three builds with a 4-bit body (4-bit, both mixed recipes), and in 1A-0's 4-bit build.
- **Scope.** This is the 1A-1 checkpoint, which is not adopted. A winning 1A-2/3/4 checkpoint can quantize differently (v2's full-trained checkpoint passed 4-bit B13 while its dry run failed). The footprints were measured in the eval process, not in `LocalModelWorker.py` beside the Processor, so they do not settle Gate 6's combined 10.0 GB bar. A mixed recipe with an 8-bit MLP body was not built.
