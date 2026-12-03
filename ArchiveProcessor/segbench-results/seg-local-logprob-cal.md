# W47.seg-local-logprob-cal — Local 2B Token Logprob Calibration

Date: 2026-12-03 · Model: `seg-2b-8bit` (Qwen3.5-2B 8-bit MLX) · Cost: `$0` (Mac-only)
DEV boxes: Dean, Deaver, Herrnstein · TEST boxes (scored once): Stanton, RG165 · Bar: 98% exact docs after review.

## Results (DEV leave-one-box-out + TEST scored once at pooled DEV threshold)

| Method | DEV LOO checks/100p | DEV LOO >=98% | DEV AUROC | Frozen threshold | TEST checks/100p | TEST >=98% | TEST after-review exact (Stanton / RG165) | TEST AUROC |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Verbalized JSON confidence (baseline) | 74.0 | 3/3 | 0.771 | 0.995000 | 79.3 | 1/2 | 97.5% / 100.0% | 0.649 |
| Verbalized + window disagreement | 74.0 | 3/3 | 0.768 | 0.995000 | 79.3 | 1/2 | 97.5% / 100.0% | 0.650 |
| Token logprob mean P(new) | 70.2 | 2/3 | 0.720 | 0.999865 | 73.8 | 1/2 | 97.1% / 100.0% | 0.659 |
| Token logprob mean + window disagreement | 70.2 | 2/3 | 0.753 | 0.999865 | 73.8 | 1/2 | 97.1% / 100.0% | 0.674 |
| Token logprob min + window disagreement | 70.8 | 2/3 | 0.812 | 0.999842 | 76.0 | 1/2 | 97.1% / 100.0% | 0.690 |
| Mean logit_diff + window disagreement | 64.8 | 2/3 | 0.831 | 0.999869 | 71.6 | 1/2 | 97.1% / 100.0% | 0.648 |

## Verdict (W47.seg-local-logprob-cal)

- **Decision:** **Do not wire token logprobs into `LocalSegmenter.swift` for the shipped `c1` `seg-2b-8bit` checkpoint.**
- **Why:** Although `logprob_min_disagree` improves error-detection AUROC (`0.771 → 0.812` on DEV, `0.649 → 0.690` on TEST), the shipped `seg-2b-8bit` model saturates its decision-token softmax (`P > 0.9998`) even on wrong boundaries (`frozen_threshold = 0.999842–0.999869`). As a result, token logprobs cut TEST checks/100p only modestly (`79.3 → 71.6–76.0`), regress DEV leave-one-box-out `>=98%` from `3/3` to `2/3`, and lower TEST `Stanton` after-review exactness from `97.5%` to `97.1%`.
- **Next step:** Keep `seg_local_logprob_cal.py` as the calibration harness and proceed to `W47.wh-seg-kit-c3` (retraining the Mac 2B with fixed Gated DeltaNet LoRA targets, Vision OCR, real cues, and balanced data) where logprob calibration can be re-evaluated on the retrained checkpoint.
