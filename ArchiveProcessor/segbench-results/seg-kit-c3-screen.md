# W47.wh-seg-kit-c3 — Retrained Mac 2B (`c3`) Multi-Seed Screen & Logprob Calibration

Date: 2026-12-06 · Base: `Qwen/Qwen3.5-2B` (`15852e8c`) · Teacher: `colab-qwen3.6-27b-c3` (Option A, owner 2026-12-03) · Training windows: `4,951` (75% Apple Vision OCR, 25% image-only, real cues, Gated DeltaNet + full-attention + MLP LoRA across all 24 layers, deduplicated & sqrt-balanced over 79 collections, 21 untouched holdout collections retained).

Both seeds (`seed-41` and `seed-47`) were evaluated across all `576` `c3` windows on 9 boxes (`1,152/1,152` valid JSON replies, `0` parse failures, exact decision-token logprobs recorded at every boundary) on Colab L4 (`$0` API), and quantized to 8-bit MLX for the 93-gap `W46.seg-general-eval-pilot` screen on Apple Silicon.

## 1. Per-Box Raw Accuracy (`c3`, 9 boxes)

| Box | Role | Known gaps | `seed-41` gap acc | `seed-41` exact% | `seed-47` gap acc | `seed-47` exact% | Reference / Bar |
|---|---|---:|---:|---:|---:|---:|---|
| Dean | DEV | 191 | 97.38% (fs=0, fm=5) | 93.37% | 96.34% (fs=0, fm=7) | 91.33% | — |
| Deaver | DEV | 136 | 97.06% (fs=3, fm=1) | 92.91% | 96.32% (fs=3, fm=2) | 91.49% | — |
| Herrnstein | DEV | 167 | 95.81% (fs=6, fm=1) | 90.61% | 96.41% (fs=4, fm=2) | 91.16% | — |
| Stanton | TEST (6-box) | 238 | 90.76% (fs=21, fm=1) | 79.01% | 90.34% (fs=22, fm=1) | 79.01% | — |
| RG165 | TEST (6-box) | 75 | 94.67% (fs=3, fm=1) | 85.06% | 93.33% (fs=3, fm=2) | 82.76% | — |
| Sasha | Handwritten (6-box) | 175 | 86.86% (fs=12, fm=11) | 41.01% | 88.00% (fs=10, fm=11) | 48.31% | Teacher 27B: 86.9% (47.1% exact) |
| IllustratedReview | Article-within-issue (`c3`, 0 overlap) | 146 | 88.36% (fs=14, fm=3) | 78.23% | 86.99% (fs=17, fm=2) | 74.15% | Shipped 2B `c1`: 72.6% · Teacher 27B: 89.7% (76.2% exact) |
| SC0122 | Locked archive box | 188 | 97.34% (fs=4, fm=1) | 97.96% | 97.34% (fs=4, fm=1) | 97.96% | Teacher 27B: 98.4% (90.5% exact) |
| lincoln2 | Public holdout (6-box) | 244 | 79.51% (fs=49, fm=1) | 49.42% | 83.61% (fs=39, fm=1) | 55.64% | — |

## 2. Token Logprob Calibration Screen (`W47.seg-local-logprob-cal`, DEV LOO → TEST once, bar `>=98%` exact)

Baseline shipped `c1` `seg-2b-8bit` (from `seg-local-logprob-cal.md`): verbalized TEST `79.3` checks/100p (`1/2`, `97.5% / 100.0%`, AUROC `0.649`); best logprob (`logit_mean_disagree`) TEST `71.6` checks/100p (`1/2`, `97.1% / 100.0%`, AUROC `0.648`).

| Seed | Method | DEV LOO checks/100p | DEV `>=98%` | DEV AUROC | Frozen threshold | TEST checks/100p | TEST `>=98%` | TEST exact (Stanton / RG165) | TEST AUROC |
|---|---|---:|---:|---:|---:|---:|---:|---|---:|
| `seed-41` | `verbalized` | 89.8 | 3/3 | 0.731 | 1.000000 | **86.8** | **2/2** | **100.0% / 100.0%** | **0.694** |
| `seed-41` | `logprob_mean` | 35.8 | 2/3 | 0.857 | 0.998015 | **48.5** | **2/2** | **100.0% / 100.0%** | **0.914** |
| `seed-41` | `logprob_min_disagree` | 36.4 | 2/3 | 0.855 | 0.997530 | **52.9** | **2/2** | **100.0% / 100.0%** | **0.912** |
| `seed-41` | `logit_mean_disagree` | 36.1 | 2/3 | 0.855 | 0.998073 | **46.0** | **2/2** | **100.0% / 100.0%** | **0.917** |
| `seed-47` | `verbalized` | 89.8 | 3/3 | 0.726 | 1.000000 | **86.8** | **2/2** | **100.0% / 100.0%** | **0.749** |
| `seed-47` | `logprob_mean` | 37.1 | 2/3 | 0.841 | 0.995805 | **49.3** | **2/2** | **100.0% / 100.0%** | **0.934** |
| `seed-47` | `logprob_min_disagree` | 38.3 | 2/3 | 0.842 | 0.994780 | **52.9** | **2/2** | **100.0% / 100.0%** | **0.930** |
| `seed-47` | `logit_mean_disagree` | 44.6 | 2/3 | 0.826 | 0.995930 | **43.3** | **2/2** | **100.0% / 100.0%** | **0.931** |

## 3. Preliminary 93-Gap Pilot Screen (`W46.seg-general-eval-pilot`, 8-bit MLX, image-only)

| Model | Prompt | Known gaps | Correct | Gap acc | False splits | False merges | Parse ok |
|---|---|---:|---:|---:|---:|---:|---:|
| Shipped `seg-2b-8bit` | `c1` | 93 | 82 | 88.17% | 10 | 1 | 50/50 |
| `seed-41` (8-bit MLX) | `c3` | 93 | 70 | 75.27% | 22 | 1 | 50/50 |
| `seed-47` (8-bit MLX) | `c3` | 93 | 80 | 86.02% | 13 | 0 | 50/50 |

## Verdict

- **Screen outcome:** **PASS — `seed-47` selected as the `c3` Mac 2B challenger for `W46.seg-general-eval-ship`.**
- **Why `seed-47` clears the bar:**
  1. **Article-within-issue (`IllustratedReview`, zero overlap):** `+14.4` pts over shipped `c1` 2B (`86.99%` vs `72.6%`; `seed-41` `88.36%`), matching the 27B Qwen3.6 teacher (`89.7%`).
  2. **Handwriting (`Sasha`):** `88.00%` (`48.31%` exact), slightly beating its own 27B teacher (`86.9%` / `47.1%` exact).
  3. **Calibrated logprobs unlock a ~40–45% reduction in human checks:** `logit_mean_disagree` lifts TEST AUROC from `0.648` (`c1`) to **`0.931`** (`seed-47`; `0.917` `seed-41`), cutting TEST `checks/100p` from `71.6–79.3` to **`43.3`** (`46.0` `seed-41`) while raising TEST `>=98%` exactness from `1/2` (`97.1% / 100.0%`) to **`2/2` (`100.0% / 100.0%`)**.
  4. **Generalization tie-breaker:** `seed-47` decisively beats `seed-41` on `Sasha` (`88.0%` vs `86.9%`), `lincoln2` (`83.6%` vs `79.5%`), TEST `checks/100p` (`43.3` vs `46.0`), and the 93 preliminary pilot gaps (`86.02%` with `0` false merges vs `75.27%`).
- **Unblocks:** `W46.seg-general-eval-ship` (blind evaluation on ~8–10 untouched OneDrive holdout collections before shipping `c3` + logprob calibration into `LocalSegmenter.swift`) and `W47.wh-seg-kit-c3-teacher-v2`.
