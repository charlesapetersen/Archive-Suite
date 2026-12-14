# Priority 1C-1 Colab L4 preparation

2026-12-13 PT · `W46.seg-general-label-expand-gpu` · Local pack preparation used 0 CU.

The two frozen packs are under `~/Library/Caches/ArchiveSuiteRehearsal/W46.seg-general-label-expand-gpu-20261213/packs/`.
Each pack ships its own notebook. Full file hashes are in its `freeze.json`.

| Pack / split | Windows | Vision / image-only | Windows with ≥1 start / all continuations | Start / continuation labels |
|---|---:|---:|---:|---:|
| `seg-1c1-kernel-bench-20261213` | 16 | 12 / 4 | 11 / 5 | 37 / 50 |
| `seg-1c1-arm-a-20261213` train | 1,000 | 750 / 250 | 500 / 500 | 1,276 / 4,456 |
| `seg-1c1-arm-a-20261213` validation | 100 | 75 / 25 | 50 / 50 | 134 / 460 |

The kernel probe uses the byte-identical P0-2 rows and JPEG tar, including its nine masked boundary occurrences.
It times forward and backward work on the same 16 windows and records token counts, peak allocated and reserved CUDA memory,
first-window time and mean time. The comparison is **27.79 s/window** overall, with **31.58 s** for Vision and **16.41 s** for
image-only in P0-2. Installation attempts use a separate package directory and bounded process time. Both model functions must
resolve to the installed kernels before fused training starts. An install or fused run failure starts a fresh PyTorch run
and records the fallback. [Action 2 P0-2](colab-dec27-pilots.md#p0-2-l4-train_segpy-token-percentile-vram--throughput-sizing-193-cu)
· [Qwen fallback dispatch](https://github.com/huggingface/transformers/blob/v5.24.0/src/transformers/integrations/hub_kernels.py)
· [causal-conv1d](https://pypi.org/project/causal-conv1d/1.7.0/)
· [flash-linear-attention](https://pypi.org/project/flash-linear-attention/0.6.1/)

Arm A (`strict-all-v2-c1`) reproduced the Action 3 count of **5,850** strict-old windows after excluding all 21 permanent holdout
collections, the frozen Mac screen and dev inventory, and `box-01..05`. The filter checks collection aliases,
box IDs and every source JPEG SHA-256, including context pages. Removing two duplicate windows and requiring
a matching, non-empty original c1 teacher cue on every agreed gap left **5,636** candidates. A fixed hash assigns
whole collections to train or validation before balancing. The **60 training** and **15 validation** collections
share zero source JPEG hashes or image keys. The largest three training collections account for **24.4%**.
Validation is reserved for later scoring. These checks cover the frozen inventories and exact JPEG copies.
[Action 3 audit](seg-general-label-expand-audit.md)

### Original pack SHA-256

| File | Kernel probe | Arm A |
|---|---|---|
| `freeze.json` | `c0f5e8dc2ab13ee19e05536e97c05387d6b43f243b936a3acd01d29f55c8dd0d` | `7ab9a39bb968af7c870e9c7463d5afdb77c141a0b572d32be3a62b06d2e95b39` |
| `pack-type.json` | `e667679c7bd4652379b80fc89df427b517fcef74ca783a9e2cd2c59c415a8fe1` | `903b4969f132044e65588b233591237a802dfee6be427afd91bf29a40357d04d` |
| `images.tar` | `002a95fdedaf254f2c0d1845aef649ed692ac9fef8650b16d46ef5f45e91ec13` | `491e0f4866438edf310131f9187eb36b8ff74305f881f85d63db5d3c1d96c5ea` |
| `train/train.jsonl` | `5b1f6753070d651e09d11394089900173e37a94ff7b20bb283e02ae155135aa7` | `3add27f48244338007ca68fd977148183bf18dc52da8f04aceaa44bee1b311da` |
| `train/val.jsonl` | — | `ec0406196181dfcc61fda1c8464df3e7c0ed780e13bc4b4045d4756b975c22b4` |
| `run_pack.ipynb` | `3e20e2567d483d97aff556c794960915b550490dea5412e42a79b7ea03eedaee` | `e534074328e53fa6134fbcffe6dde0c205e1f9c72dbd018b34aefa7898c1cfcf` |

### Kernel result and Arm A projection

The L4 probe completed seed 41 on 16 windows. The fused-kernel installation reached its timeout and the
fresh PyTorch fallback averaged **27.81 s/window**, compared with **27.79 s/window** in the P0-2 replay of
the same windows and PyTorch build. The first window took 22.19 s and the other 15 averaged 28.19 s.
Peak CUDA memory was 10.13 GiB allocated and 12.45 GiB reserved. The benchmark phase wrote 852.97 s
to its receipt, including the aborted fused attempt. The Colab meter charged **0.62 CU** for the run.

The private receipt is `results/seg-1c1-kernel-bench-20261213/<probe-freeze-sha256>/seed-41/kernel-benchmark.json`
under the staging root above. Its freeze ID matches the completed `run_status.json` and the probe pack.
[Aggregate bench record](../../ArchiveOCRBench/data/seg-1c1-kernel-sizing.json)

| Arm A training estimate from 27.8125 s/window | Time | At 2.73 CU/h | At the 3.00 CU/h ceiling |
|---|---:|---:|---:|
| One seed, 1,000 windows | 7 h 44 min | 21.09 CU | 23.18 CU |
| Both seeds, 2,000 windows | 15 h 27 min | 42.18 CU | 46.35 CU |
| Both seeds plus the measured probe | | 42.80 CU | 46.97 CU |

The 100 held-out windows are for later scoring and add no training passes. Setup, model loading,
checkpoint transfer, teardown and later scoring are outside the training estimate. At the ceiling,
the measured probe plus projected training leaves **17.03 CU** (about **5 h 41 min of L4 time**) under
the **64.00 CU** cap for all other work. The plan's 28-CU threshold admits only Arm A, with seeds
41 and 47. Forecast about four slices per seed with the command below and reprice using actual
progress, elapsed time and meter change after each slice. Reserve and reconcile through the
[account-wide CU ledger](../../execution-plans/colab-dec27-finetune-plan.md#11-account-wide-atomic-cu-ledger--dispatch-rules).
Allow up to 3 minutes to provision, 20 minutes for input and resume upload, 150 minutes for remote
execution, 2 minutes of CLI timeout tolerance, 15 minutes for collection, and 5 minutes for teardown
and retries. Reserve **9.75 CU** for a full slice against that envelope and shorten later slices when
the remaining window count allows it. Stop dispatching when the forecast and next reservation no
longer fit the remaining cap. Allow for transfer variability, especially when the Contents API falls
back to sending uploads through the kernel.

### Bounded CLI launch on L4

From the Archive Suite checkout, with the original pack still in the private cache, verify or stage the
CLI edition. It reuses the original image archive, rows and configuration byte for byte and freezes the
updated trainer and runner separately. The staged CLI freeze is
`79076de56623ec89c17149f7793931d8fab54451005e4dac50665b3bba6a1e87`.
The installed Colab CLI uses its existing account login.

```sh
pack=seg-1c1-arm-a-20261213
dest="$HOME/Library/Caches/ArchiveSuiteRehearsal/W46.seg-general-label-expand-gpu-20261213/cli"
colab_dir=ArchiveProcessor/scripts/segbench/colab
bench_python="$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python"

"$bench_python" -B "$colab_dir/seg_1c1_pack.py" stage-cli "$pack"
python3 -B "$colab_dir/colab_cli_run.py" check
```

When the account session list is empty and the first slice is reserved, launch seed 41 on a fresh L4.
The default runtime folder is `/content/ArchiveSuite-Colab`, which uses the verified 16 MiB chunked
CLI transfer path without a Drive OAuth prompt.

```sh
python3 -B "$colab_dir/colab_cli_run.py" run "$pack" \
  --dest "$dest" --gpu L4 --no-high-mem --no-release --include-resume \
  --max-wall-s 9000 --env SEG_1C1_MAX_SLICE_SECONDS=7800 --env SEG_1C1_SEED=41
```

For each subsequent allocation, including the first slice of seed 47, upload the downloaded results
along with the same frozen pack. Set `seed=41` while seed 41 is unfinished, then set `seed=47`.
Use the reported `windows_seen` to size a final slice, keeping the trainer limit at least 1,200
seconds below `--max-wall-s` so setup and checkpointing have time to finish.

```sh
seed=41  # Change to 47 after seed 41 has a verified train.json.
python3 -B "$colab_dir/colab_cli_run.py" run "$pack" \
  --dest "$dest" --gpu L4 --no-high-mem --no-release --include-resume --upload-results \
  --max-wall-s 9000 --env SEG_1C1_MAX_SLICE_SECONDS=7800 --env "SEG_1C1_SEED=$seed"
```

The trainer lets the current eight-window optimizer group finish, then saves the adapter, optimizer,
learning-rate schedule, random state and exact row cursor. The wrapper checks the downloaded
checkpoint hash and cursor before replacing the previous Mac copy, then stops Colab and verifies
the account has no active assignments. `PAUSED_SLICE` covers an unfinished epoch or a finished
seed with another outstanding. `completed_seeds` identifies finished seeds and `COMPLETED` means
both adapters verified. If a runtime is forcibly lost, use the last verified Mac copy. Work since
that checkpoint may need replay. [Proven 1B CLI pattern](note-link-1b-def-reader-prep.md#local-preflight-and-later-launch)

Arm A uses Qwen3.5-2B revision `15852e8c16360a2fea060d615a32b45270f8a8fc`, one resumable epoch
per seed, rank 16, alpha 32, learning rate `1e-4`, accumulation 8, a 24,576-token limit and the measured
PyTorch path. Results live in `$dest/results/$pack/<cli-freeze-sha256>/seed-{41,47}/`. After training,
merge each adapter to FP32 on the Mac, outside the synced results folder. The merge verifies the
adapter SHA-256, reloads the model and processor from local files with an empty Hub cache, and
records the merged file hashes and lineage. Use the shared bench Python with compatible PyTorch,
Transformers, PEFT and safetensors installed and keep at least 25 GiB free on the export volume.

```sh
for seed in 41 47; do
  python3 ops/autonomous/heavy-run.py run -- "$bench_python" -B \
    "$colab_dir/seg_1c1_runtime.py" merge-downloaded "$dest/packs/$pack" \
    "$dest/results/$pack" "$seed" "$dest/merged/seed-$seed" || break
done
```

For 1C-2, bind continuation to the exact selected parent by its merge receipt and file hashes. The existing
pre-study also names the original shipped-c1 checkpoint, which is a separate lineage and still requires its
recorded recovery if that parent is used. [1C-2 plan](../../execution-plans/colab-dec27-finetune-plan.md#53-experiment-1c-2-w46seg-adapt-second-material-colab-pilot--non-lincoln-continuation-pre-study-cap-120-cu)
· [Shipped parent audit](seg-adapt-second-material-colab-pilot.md)

### Local verification

Both packs passed `colab_pack.py` staging, per-file SHA-256 verification and full JPEG decode and roster checks
(103 probe images and 6,319 Arm A images). A separate join of the staged rows to the frozen source inventories
confirmed zero overlap. The cached Qwen processor's tokenizer and image-patch counts put the longest sequences
at 12,298 (probe), 20,234 (training) and 11,768 (validation), all below 24,576.

The original preparation's focused unit runs passed 63 tests with three skips. A broader run hit a
pre-existing cloud-scoring test that still expects a threshold value to select logprob scoring.
The scorer now takes that choice explicitly.
A tiny CPU Qwen3.5 fixture verified FP32 tensors, offline reload, and a maximum logit difference of `2.09e-7`
between the active adapter and its merged checkpoint. The sliced workflow passed the Colab Python
test suite, including the download and resume round trip, preservation of the previous checkpoint on
a corrupt download, and identical adapter weights and window order in a small interrupted and
uninterrupted training pair. Arm A training and the actual parent exports are pending.

## Measurement card

- **Truth.** The timers and CUDA counters are from the trainer receipt. The probe measured throughput and memory.
- **Selection.** The probe reused the exact P0-2 set of 16 windows (12 with Vision text and four image-only).
- **Comparison.** Both PyTorch runs used the same L4 shape, frozen rows and Torch 2.14.1+cu130.
- **Noise.** One repeat on 16 windows, with a 0.02 s/window mean difference. There is no measured fused-kernel speedup.
- **Scope.** The timing projects Arm A training time. It does not measure full-pack speed, transfer overhead or segmentation accuracy.
