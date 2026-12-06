# December 5 truth corrections on the 96-page OCR panel

W52.ocr-96-rescore-truth-fixes · December 6, 2026 · Offline rescore checkpoint · $0

## Measurement card

- **Truth.** Claude Opus 5.5 and Gemini 3.8 Flash drafted the references. The owner adjudicated disagreements and later verified four more edits in `ocr_truth.py` (`810067fe3`). Comparing the applied cache to `ocr-truth/truth-before-20261205-durable-errors/` found exactly these changes.

  | Page | Owner-verified correction |
  | --- | --- |
  | p018 | Remove the damaged stamp header. |
  | p034 | Remove the archival folder label below the book cover. |
  | p054 | Correct the disputed phrase to “our patterns.” |
  | p076 | Include the scan provenance header and copyright footer. |

- **Selection.** The same 96 frozen photographs. Three agreement-only pages remain outside the accuracy set. The headline also reports the uncorrectable p081 reference separately. These edits correct the cited passages. Other unchecked agreements may still favour a drafter.
- **Comparison.** The first checkpoint (`3391f1d21`) refreshed 43 main-table routes. The second replayed 15 recovered cluster runs through their original parsers, reproduced all 1,485 published page-level NES scores exactly and checked every answer status. The older cluster tables used `truth-before-edits/` for the FarmShare runs and Qwen3.5 9B, and `truth-before-hands/` for the other three Sherlock runs. These snapshots explain the mismatch with the December 5 pre-edit reference. The replay then scored the same readings against `truth-before-20261205-durable-errors/` to establish the December 5 baseline, and used `ocr_panel_score.py` (`4e2e3de25`) for the corrected scores. It checked all 99 frozen JPEG hashes against the panel manifest. Thirteen runs also stored the matching hash and job ID in every reply. The older FarmShare jobs 1849744 and 1855425 stored a job summary and used the kit's pack hash check at run time. Their reply format carries no per-page hash. Coverage, failure labels and costs come from the original runs.
- **Noise.** The four December 5 edits moved strict NES by −0.53 to +0.60 points across the 57 refreshed main-table routes. The earlier identical-input rerun floor was 0.49 NES points. Each route had 96 attempts. The scorer also drops standalone floating-block separators and reports order-free word F1, which counts matching words in any order, including repeated words. Failed readings score as empty. The replay held the readers and their replies fixed.
- **Scope.** The main CSV contains 5,472 current scores from 57 routes and 384 earlier scores from four routes. One of the two table-only FarmShare variants is also current. The on-device Apple model, DeepSeek-OCR-2 and MinerU aggregates were refreshed in the first checkpoint. The 895 public-reference scores and separate image/crop experiments are outside this rescore. Replay cost $0, with no model requests.

## Recovered cluster runs

Strict NES and word F1 are in points over all 96 accuracy pages. December 5 pre-edit NES uses the original scorer. The edits-only change applies the current scorer on both December references.

| Run | Published NES | December 5 pre-edit NES | Corrected NES | December edits only (pp) | Corrected word F1 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `qwen3.5-27b-1855425` | 95.33 | 95.35 | 94.88 | -0.48 | 96.75 |
| `ling3-flash-vl-fp8-1861703` | 93.74 | 93.75 | 94.26 | 0.50 | 96.53 |
| `qwen3-vl-8b-1861701` | 92.52 | 92.54 | 92.05 | -0.49 | 94.82 |
| `qwen3.5-9b-49202328` | 93.10 | 93.14 | 93.20 | 0.07 | 95.01 |
| `qwen3.5-4b-1861700` | 90.95 | 91.01 | 90.61 | -0.40 | 94.42 |
| `glm-ocr-1861696` | 90.90 | 90.93 | 90.71 | -0.23 | 92.39 |
| `lightonocr3-4b-1861698` | 89.38 | 89.43 | 89.98 | 0.44 | 91.58 |
| `lightonocr3-0.8b-1861697` | 88.00 | 88.03 | 87.93 | -0.24 | 90.30 |
| `paddleocr-vl1.5-1861699` | 83.78 | 83.80 | 83.46 | -0.34 | 84.58 |
| `ppocrv6-medium-1861702` | 76.85 | 76.85 | 76.95 | 0.11 | 83.76 |
| `churro-1855420` | 89.09 | 89.11 | 88.87 | -0.24 | 93.25 |
| `qwen3.8-27b-sherlock-49202336` | 93.44 | 93.46 | 93.82 | 0.36 | 96.08 |
| `paddleocr-vl1.6-49202331` | 88.87 | 88.90 | 88.45 | -0.44 | 89.84 |
| `xiaomi-ocr-0-49202334` | 88.67 | 88.70 | 89.07 | 0.37 | 91.12 |
| `qwen3.6-27b-1849744` | 94.97 | 95.03 | 94.54 | -0.49 | 96.10 |

## Coverage still needed

The extracted cache and the locally downloaded December 2 backup ZIP supplied the recovered runs above, including job 1855425 inside the ZIP. Five FarmShare jobs still need their original replies and the frozen input record. The benchmark keeps the earlier-reference label on affected rows and omits paired differences across reference revisions.

| Missing run | Job | Use |
| --- | --- | --- |
| Qwen3.6 27B fp8 KV cache | 1849739 | Main table |
| Qwen3.6 27B fp8 at load | 1849745 | Table-only variant |
| Qwen3.6 35B-A3B | 1850004 | Main table |
| Qwen3.5 122B-A10B | 1850212 | Main table |
| Qwen3.8 27B | 1850053 | Main table |
