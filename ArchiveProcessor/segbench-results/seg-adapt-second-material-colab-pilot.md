# Second-material segmenter continuation on Colab

**`W46.seg-adapt-second-material-colab-pilot` · 2026-12-13 PT · Priority 1C-2**

**Verdict: inconclusive at preflight.** The exact full-precision `merged-shipped-c1` checkpoint and its reference SHA-256 inventory were unavailable. No second-material box pair had verified exclusion coverage and independent boundary judgments. Colab training, Mac evaluation, and the promotion gate remain pending.

## Launch checks and compute units

| Check | Preflight result |
|---|---|
| Colab balance, before and after | 483.56 → 483.56 CU |
| Active assignments, before and after | 0 → 0, independently confirmed with `colab sessions` |
| GPU allocations, spend, and reservation | 0 allocations, 0.00 CU spent, 0.00 CU reserved |
| L4 forecast and cap | 9.3–10.2 CU projected, 12.00 CU hard cap |
| Training input and results | 0/200 admitted training windows, 0/2 seeds trained and scored |
| Mac 8-bit replay and promotion gate | Pending. There is no candidate manifest or `gate.passed` value. |

The [sizing pilot](colab-dec27-pilots.md) measured 27.79 seconds per training window on L4, about 1.55 hours of training per seed and 3.09 hours across the two seeds. The 12.00 CU cap allows at most four hours of total allocation at the 3.00 CU/hour planning ceiling. Reprice setup, parent upload and verification, scoring, adapter download and teardown before reserving. The live CU ledger has an `INCONCLUSIVE` preflight attempt. The 1C-2 allocation remains available for a verified input set.

## Checkpoint provenance and SHA-256 inventory

| Artifact | SHA-256 and availability |
|---|---|
| Full-precision merged shipped parent | Unavailable. The earlier [continuation merge job](../scripts/segbench/sherlock/seg-adapt-lora/merge-job.sh) names this build `seg-2b-merged`. The November 5 submission record points to `seg-adapt-lora-20261105/runtime/merge-2b-51209102.json` for its expected file hashes. The local `seg-merged` cache is empty, and the December 2 local backup inventory contains other 8-bit builds. |
| Shipped 8-bit Mac inference build | `e4e00067fe029b179a7d184695b5871a2abbd26e3e879493fc2061b3682b4463`, from the [shipped manifest](seg-kit-manifest-shipped.json). This digest identifies the quantized inference artifact. |
| Continuation adapters, seeds 41 and 47 | Pending. No adapter files or hashes were produced. |

The merged checkpoints on the Archive Test volume belong to the [c3 challenger screen](seg-kit-c3-screen.md). The [Sherlock handoff](../../execution-plans/sherlock-access.md) documents the original FarmShare training artifacts on Sherlock. An owner-started recovery session can export the earlier `seg-2b-merged` directory with its merge receipt. If that directory has expired, recovery starts from the original adapter, `train.json`, and pinned base revision, with the resulting bytes checked against the earlier merge receipt. Before training, verify every parent file and materialize it under `/Volumes/Archive Test/ArchiveSuite-W52-mlx/ModelArchive-202612/1C-2/`. The archive must retain the exact parent, the original training receipts and raw seed adapters to support a later offline `train_seg.py merge`.

## Measurement card

- **Truth.** Box B requires independently judged internal starts, catalogue starts and continuations. The existing five-box references belong to the general segmenter screen. No eligible second-material reference was frozen. If model consensus supplies provisional truth, record that provenance and keep the result scoped to the provisional intervention.
- **Selection.** Use consecutive non-Lincoln boxes outside the training, screen and permanent holdout sets. The prior kit-gate cache covers existing dev/test boxes and the public Lincoln and CREST references. The sealed five-box shelf and the six-box Mac screen are reserved. Verify membership exclusions before selecting A and B, then freeze 200 corrections-only training windows from A, A's untrained tail and at least 200 judged gaps from B.
- **Comparison.** Use seeds 41 and 47, rank 16, learning rate `1e-4`, max length 20,480 and a validated resumable one-epoch recipe. Give each `(parent_digest, arm, seed, input_id)` its own pack and result directory. Freeze `prompt_id=c1`, the verified `model_digest`, `quantization_bits=8` for Mac evaluation, and an explicit `calibration_method`, with any threshold fixed before Box B scoring. Pair the two candidates with shipped c1 on identical Box B, Box A tail and Lincoln anchor inputs.
- **Noise.** There are no transfer estimates or paired intervals yet. Require exactly two independently scored seed runs (`RUNS_NEEDED=2`), a successful `train_seg.py check` exit and `manifest["gate"]["passed"] is True`. Both seeds must reduce Box B errors by at least 5.0 per 100 gaps, lose at most one internal and one catalogue start after flagged review, and trail the Lincoln anchor by less than 3.2 percentage points. Report unresolved gaps and failed windows alongside the scores.
- **Scope.** This is the GPU pre-study. The separate 2.0 human-reviewed `W46.seg-adapt-second-material` remains open.
