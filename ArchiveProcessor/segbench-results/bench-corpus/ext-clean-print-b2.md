# Cached OCR on the second batch of rebuilt print draws

On 14 December 2026 we rescored 995 saved outputs on 205 pages in six
languages. All six draws met the 20-page minimum. The [audit](gt-audit.md#batch-2-rebuilt-draws)
lists 35 exclusions. The [reconstruction notes](README.md#second-batch-of-rebuilt-print-draws)
identify the published transcriptions.

PaddleOCR-VL 1.6 completed all 35 Greek pages. On Hebrew print it finished
five pages and hit the output limit on 30. Those 30 contribute zero to both
averages. The cache does not establish what caused the long outputs.

Normalized edit similarity (NES) compares character order. Word F1 measures
token overlap regardless of order. Each page has equal weight. The Chinese
gazette includes eight tables, where reading order can strongly affect NES.

| Draw | Reader | With text | NES | Word F1 |
|---|---|---:|---:|---:|
| E6 | [GPT-6.2 Sol](ext-e6-gpt-6.2-sol.md) | 30/30 | 95.26% | 82.12% |
| E6 | Hydrogen | 30/30 | 95.79% | 84.33% |
| E6 | LightOnOCR-3 4B (Colab L4) | 29/30 | 91.38% | 79.18% |
| E6 | OvisOCR3 (Colab L4) | 30/30 | 95.60% | 85.46% |
| E6 | Vision, Arabic | 30/30 | 94.44% | 79.46% |
| E6 | Vision, automatic | 30/30 | 94.44% | 79.46% |
| E7 | [GPT-6.2 Sol](ext-e7-gpt-6.2-sol.md) | 33/33 | 97.01% | 92.14% |
| E7 | Hydrogen | 33/33 | 97.19% | 93.01% |
| E7 | PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 33/33 | 91.40% | 73.41% |
| E7 | LightOnOCR-3 4B (Colab L4) | 33/33 | 96.46% | 88.82% |
| E7 | OvisOCR3 (Colab L4) | 33/33 | 97.42% | 90.00% |
| E7 | Vision, Russian | 33/33 | 91.75% | 62.13% |
| E7 | Vision, automatic | 33/33 | 91.86% | 62.18% |
| E8 | [GPT-6.2 Sol](ext-e8-gpt-6.2-sol.md) | 35/35 | 97.42% | 95.37% |
| E8 | Hydrogen | 35/35 | 97.22% | 93.70% |
| E8 | PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 35/35 | 88.08% | 59.26% |
| E8 | Vision, automatic | 35/35 | 15.64% | 1.04% |
| E9 | [GPT-6.2 Sol](ext-e9-gpt-6.2-sol.md) | 35/35 | 96.14% | 95.35% |
| E9 | Hydrogen | 34/35 | 93.11% | 91.57% |
| E9 | PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 5/35 | 4.13% | 3.26% |
| E9 | Vision, automatic | 35/35 | 14.04% | 7.07% |
| E12 | [GPT-6.2 Sol](ext-e12-gpt-6.2-sol.md) | 32/32 | 75.39% | 93.98% |
| E12 | Hydrogen | 32/32 | 74.16% | 94.66% |
| L10 | [GPT-6.2 Sol](ext-l10-gpt-6.2-sol.md) | 40/40 | 96.32% | 89.14% |
| L10 | Hydrogen | 40/40 | 96.28% | 89.06% |
| L10 | LightOnOCR-3 4B (Colab L4) | 40/40 | 98.61% | 96.00% |
| L10 | OvisOCR3 (Colab L4) | 40/40 | 94.11% | 80.69% |
| L10 | Vision, Polish | 40/40 | 95.44% | 85.68% |
| L10 | Vision, automatic | 40/40 | 95.26% | 85.48% |

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** E12 (9 validated and 23 proofread Chinese Wikisource leaves) is **Tier 2** (`external-human-unreviewed`); E6, E7, E8, E9, and L10 are **Tier 1** (`external-human-verified`, level-4 validated).
- **Truth.** Wikisource contributors proofread or validated the pinned
  revisions. No benchmark reader supplied text. Full-page outputs may
  lose points for including material outside the published body.
- **Selection.** The original image identifiers and the source exclusions
  determine the sample. Every listed reader covers the entire retained
  draw. Incomplete pilots do not contribute scores.
- **Comparison.** The [offline scorer](../../scripts/segbench/corpus/clean_print_scores.py)
  uses extension-v1 for every page. Sol and Hydrogen used the same panel
  prompt. Receipt hashes identify the original prompts and images.
  The L4 receipts identify the native reader and image. Vision job lists
  and MLX job names link to the original images, whose hashes matched the
  rebuilt images. PaddleOCR-VL used MLX bf16, revision
  `c5630abae1d940eafe0697512a0325494b02ab42`, temperature zero and
  the OCR card prompt. Incomplete and unparsed results receive zero.
  Sol timings refer to the original reads. No model ran during scoring.
- **Noise.** Draws contain 30–40 pages. Repeating the offline calculation
  tests reproducibility of the scores. It cannot estimate variation across
  fresh reads. No paired superiority claim is made.
- **Scope.** These are full-page results on these editions. They do not
  measure separate columns, unseen editions or the effect of the reference
  changes alone. Prior exposure during training is unknown.

[Additional reader scores](ext-clean-print-b2.json)
