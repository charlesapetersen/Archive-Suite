# Priority 1C-1 Colab L4 preparation

2026-12-13 PT · `W46.seg-general-label-expand-gpu` · **0 CU, zero Colab or GPU calls, zero mac-heavy-lock acquisitions.**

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

### SHA-256

| File | Kernel probe | Arm A |
|---|---|---|
| `freeze.json` | `c0f5e8dc2ab13ee19e05536e97c05387d6b43f243b936a3acd01d29f55c8dd0d` | `7ab9a39bb968af7c870e9c7463d5afdb77c141a0b572d32be3a62b06d2e95b39` |
| `pack-type.json` | `e667679c7bd4652379b80fc89df427b517fcef74ca783a9e2cd2c59c415a8fe1` | `903b4969f132044e65588b233591237a802dfee6be427afd91bf29a40357d04d` |
| `images.tar` | `002a95fdedaf254f2c0d1845aef649ed692ac9fef8650b16d46ef5f45e91ec13` | `491e0f4866438edf310131f9187eb36b8ff74305f881f85d63db5d3c1d96c5ea` |
| `train/train.jsonl` | `5b1f6753070d651e09d11394089900173e37a94ff7b20bb283e02ae155135aa7` | `3add27f48244338007ca68fd977148183bf18dc52da8f04aceaa44bee1b311da` |
| `train/val.jsonl` | — | `ec0406196181dfcc61fda1c8464df3e7c0ed780e13bc4b4045d4756b975c22b4` |
| `run_pack.ipynb` | `3e20e2567d483d97aff556c794960915b550490dea5412e42a79b7ea03eedaee` | `e534074328e53fa6134fbcffe6dde0c205e1f9c72dbd018b34aefa7898c1cfcf` |

### L4 launch

Run from the suite checkout containing this prep. The [CU ledger and dispatch rules](../../execution-plans/colab-dec27-finetune-plan.md#11-account-wide-atomic-cu-ledger--dispatch-rules)
apply before allocating L4. Run the probe first. At the P0-2 rate, 1,000 training windows at 27.79 s/window
project to 7.72 training hours per seed, or 46.32 CU for both at the 3.00 CU/h ceiling before setup and merges.
The commands allow up to 36 minutes of probe execution and 9 h 40 min per training seed. With 15 minutes
per allocation for upload, collection and teardown, the three reservations total **62.05 CU** against the
64.00 CU cap. Reconcile actuals before each subsequent allocation.

```sh
dest="$HOME/Library/Caches/ArchiveSuiteRehearsal/W46.seg-general-label-expand-gpu-20261213"
runner=ArchiveProcessor/scripts/segbench/colab/colab_cli_run.py
drive=/content/drive/MyDrive/ArchiveSuite-Colab

python3 "$runner" run seg-1c1-kernel-bench-20261213 \
  --dest "$dest" --drive-root "$drive" --gpu L4 --session seg-1c1-kernels \
  --max-wall-s 2160 --no-release

python3 "$runner" run seg-1c1-arm-a-20261213 \
  --dest "$dest" --drive-root "$drive" --gpu L4 --session seg-1c1-arm-a-41 \
  --env SEG_1C1_SEED=41 --max-wall-s 34800 --no-download --no-release

python3 "$runner" run seg-1c1-arm-a-20261213 \
  --dest "$dest" --drive-root "$drive" --gpu L4 --session seg-1c1-arm-a-47 \
  --env SEG_1C1_SEED=47 --max-wall-s 34800 --no-upload --no-download --no-release
```

For the browser bundle, reveal each staged folder with the commands below and upload it as a folder to
`My Drive/ArchiveSuite-Colab/packs/` in the private account. Open each folder's `run_pack.ipynb` in Colab,
select **L4 GPU** with background execution, then run its cell. Arm A defaults to seed 41. After verifying its
result and ending that session, start a fresh L4 session and change the notebook's `seed = 41` to `seed = 47`.
Disconnect and delete each runtime after the cell finishes.

```sh
open -R "$dest/packs/seg-1c1-kernel-bench-20261213/run_pack.ipynb"
open -R "$dest/packs/seg-1c1-arm-a-20261213/run_pack.ipynb"
```

Arm A uses the pinned Qwen3.5-2B revision `15852e8c16360a2fea060d615a32b45270f8a8fc`, one resumable
epoch per seed, rank 16, alpha 32, learning rate `1e-4`, accumulation 8, length cap 24,576 and the measured
PyTorch path. Drive results live under `ArchiveSuite-Colab/results/seg-1c1-arm-a-20261213/<freeze-sha256>/seed-{41,47}/`.
Each seed must have `adapter/`, `train.json`, `merged-parent/`, and `merged-parent.json`. The runner verifies the
adapter against its receipt, merges into FP32 safetensors, reloads the standalone model and processor offline, then
checks each Drive copy against the verified local file hash before recording completion. Repeat the same seed command
to resume from its Drive checkpoint. The Arm A CLI commands keep both large parents on Drive for later transfer
to the model archive. Allow at least 22 GiB of free Drive space for both FP32 parents, the adapters and staging.

For 1C-2, bind continuation to the exact selected parent by its merge receipt and file hashes. The existing
pre-study also names the original shipped-c1 checkpoint, which is a separate lineage and still requires its
recorded recovery if that parent is used. [1C-2 plan](../../execution-plans/colab-dec27-finetune-plan.md#53-experiment-1c-2-w46seg-adapt-second-material-colab-pilot--non-lincoln-continuation-pre-study-cap-120-cu)
· [Shipped parent audit](seg-adapt-second-material-colab-pilot.md)

### Local verification

Both packs passed `colab_pack.py` staging, per-file SHA-256 verification and full JPEG decode and roster checks
(103 probe images and 6,319 Arm A images). A separate join of the staged rows to the frozen source inventories
confirmed zero overlap. The cached Qwen processor's tokenizer and image-patch counts put the longest sequences
at 12,298 (probe), 20,234 (training) and 11,768 (validation), all below 24,576.

The focused unit runs passed 63 tests with three skips. A broader run hit a pre-existing cloud-scoring test
that still expects a threshold value to select logprob scoring. The scorer now takes that choice explicitly.
A tiny CPU Qwen3.5 fixture verified FP32 tensors, offline reload, and a maximum logit difference of `2.09e-7`
between the active adapter and its merged checkpoint. CUDA kernel timing and the actual trained parent exports
remain for the L4 runs.
