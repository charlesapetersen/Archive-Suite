# Mac segmentation training recipes

Strict-all gave the best pooled result on the frozen Mac screen. Keeping the whole-window agreement rule and
adding 934 eligible windows reduced errors from 127 to 116 and raised exact grouping by 7.81 percentage points
relative to strict-old. Against the shipped 2B it made 11 fewer false splits and three fewer missed starts.
CREST regressed, and the exact-grouping gain against shipped varied with the collection mix.

## Matched Mac screen

All five 8-bit builds completed 403 windows each on the same 1,189 pages across six boxes. Every build answered
all 1,112 known gaps, with zero failed windows. Exact grouping uses the same 1,063 resolved document pages
for all five arms. The [aggregate](seg-general-train.json) and the
[bench panel](../../ArchiveOCRBench/site/index.html#seg-general-train) show each box and all ten pairs.

| 8-bit Mac model | False splits | Missed starts | Gap accuracy | Pages grouped exactly |
|---|---:|---:|---:|---:|
| Shipped 2B | 116 | 14 | 88.31% | 607 / 1,063 (57.10%) |
| Strict-old | 113 | 14 | 88.58% | 593 / 1,063 (55.79%) |
| Strict-all | 105 | 11 | 89.57% | 676 / 1,063 (63.59%) |
| Masked-all | 101 | 27 | 88.49% | 594 / 1,063 (55.88%) |
| Permissive-all | 140 | 5 | 86.96% | 587 / 1,063 (55.22%) |

| Paired comparison, change to second arm | Gap accuracy, points (95% interval) | Exact grouping, points (95% interval) |
|---|---:|---:|
| Shipped → strict-all | +1.26 (+0.11 to +2.67) | +6.49 (−2.33 to +9.52) |
| Strict-old → strict-all | +0.99 (0.00 to +1.87) | +7.81 (−0.46 to +11.64) |
| Strict-all → masked-all | −1.08 (−2.19 to −0.39) | −7.71 (−9.56 to −4.63) |
| Strict-all → permissive-all | −2.61 (−3.52 to −0.47) | −8.37 (−14.82 to +2.92) |

Against shipped, strict-all's exact grouping improved on Stanton (190 → 208 pages), Sasha (65 → 85), Lincoln
(82 → 110) and Lincoln II (102 → 116). RG 165 tied at 76. CREST fell from 92 to 81 of 101 resolved pages,
with missed starts rising from two to four and false splits falling from two to one. Masked-all made four fewer
false splits than strict-all and missed 16 more starts. Permissive-all missed six fewer starts and made 35 more
false splits, 20 of them across Lincoln and Lincoln II.

## Training

All candidates started from Qwen3.5-2B at revision `15852e8c16360a2fea060d615a32b45270f8a8fc`.
One epoch used LoRA rank 16, learning rate 0.0001 and eight windows per optimizer update, including a final partial
group. Training used image-only windows of up to seven pages. The shipped model learned from the original
teacher replies and a mix of image-only and ABBYY-text prompts.

| Recipe | Windows | Updates | Training time | Included Colab units |
|---|---:|---:|---:|---:|
| Strict-old · train only on wholly agreed windows from the original collections | 5,851 | 732 | 2 h 28 min | 20.40 |
| Strict-all · apply the same rule to the expanded collections | 6,785 | 849 | 2 h 51 min | 23.80 |
| Masked-all · train on agreed gaps from the expanded collections and mask disputed gaps inside the window | 15,764 | 1,971 | 6 h 38 min | 53.72 |
| Permissive-all · use complete start-trust windows from the expanded collections | 12,822 | 1,603 | 5 h 25 min | 44.21 |

Start-trust keeps a tagged start unless the teacher is confident it is a continuation. It can also promote a
tagged continuation to a start when the teacher is confident. The [training data audit](seg-general-data.md)
gives the exact eligibility rules and overlap checks. Comparisons among the expanded recipes vary the label rule
and the number of training windows together.

The full run used 142.13 included Colab compute units on one A100 40 GB allocation, plus 2.56 units for setup
and two 96-window pilots. Each pilot ran 12 updates and peaked at 6.82 GiB GPU memory. The masked and permissive
pilots took 307 and 171 seconds. Colab's meter can lag, so allocations to individual arms are approximate. No
separately billed compute or API calls were used. The verifier checked the sealed data, base revision, completed
updates, adapter hashes and allocation records before the matched Mac screen.

## Measurement card

- **Truth.** Stanton and RG 165 use the [owner-ruled labels](ensemble-test.md), including the November 13 corrections.
  Sasha uses the [owner's locked rulings](seg-boxes-score.md). CREST and Lincoln use the
  [audited public scans and owner rulings](public-segmentation.md). Lincoln II uses
  [catalogue starts and a Gemini-screened within-item reference](seg-adapt-lora.md). Gemini is outside the compared
  arms. Twelve possible internal starts were excluded on Lincoln II. Its missed starts are missed catalogue starts,
  and its exact grouping is conditional on that reference.
- **Selection.** The six boxes were frozen before scoring. The training audit screened for exact image hashes and
  known collection aliases. Re-encoded or cropped duplicates could escape that check. Stanford Illustrated Review
  and SC0122 overlap the incumbent's training and were excluded. Lincoln and Lincoln II sit in the same catalogue
  collection.
- **Comparison.** The local 8-bit models received identical sliding requests covering up to seven pages, with Apple Vision text and
  images. Scoring used the known label photos and excluded unsure gaps. The saved aggregate records source and
  request digests and each weight digest. A false split calls a continuation a new document. A missed start
  merges across a known boundary. Exact grouping counts pages whose whole resolved document was grouped correctly.
  The paired error table compares the same known gaps both models answered.
- **Noise.** One training seed per candidate and one inference pass per arm, with all cached replies replayed
  for scoring. The paired 95% resampling intervals draw the same five collections with replacement on both sides,
  keep Lincoln and Lincoln II together and pool the sampled counts. The intervals use the 2.5th and 97.5th
  percentiles across all 3,125 ordered draws. They describe sensitivity to the collection mix. The historical
  per-box exact-grouping rerun floor was 1.4–3.2 percentage points. [Window rerun results](seg-window-modality.md).
  Gap accuracy has no measured rerun floor here, and the Mac cache replay measures scoring repeatability.
- **Scope.** This screen estimates relative performance on the frozen boxes. Blind testing on fresh collections
  and measuring the time spent correcting boundaries remain separate evaluation steps.

## Reproduce the score

The local receipt is in the project state under `artifacts/seg-general-train-results-20261129`. It retains the four
final adapters, their checksums and training and allocation logs. Private Drive retains the sealed pack and
training checkpoints. The pack seal is `a2780d1416b042ac2076b8c30b5cf07f2aa3d9e9e416bc3e0de43884b20dc18f`.
The score cache is under `artifacts/seg-general-screen-20261129`. From the suite root, replay all five arms with
the same frozen inputs and the local MLX environment.

```sh
state="${AGENT_STATE:-$HOME/.local/state/archive-autonomous}"
mlx="$HOME/.local/share/visionocr-ocrlab/venv/bin/python"
python3 ops/autonomous/heavy-run.py run -- env HF_HUB_OFFLINE=1 "$mlx" \
  ArchiveProcessor/scripts/segbench/seg_general_screen.py \
  "$state/artifacts/seg-general-screen-20261129" compare
```

Use the verified adapter with `institutional-compute/train_seg.py merge`, then `train_seg.py mac --bits 8` under
the same lock to rebuild the matching Mac candidate. The warm-up records cover nine windows per candidate.
