# December 5 truth corrections on the 96-page OCR panel

W52.ocr-96-rescore-truth-fixes · December 6, 2026 · Offline checkpoint · $0

## Measurement card

- **Truth.** Claude Opus 5.5 and Gemini 3.8 Flash drafted the references. The owner adjudicated disagreements and later verified four more edits in `ocr_truth.py` (`810067fe3`). Comparing the applied cache to `ocr-truth/truth-before-20261205-durable-errors/` found exactly these changes.

  | Page | Owner-verified correction |
  | --- | --- |
  | p018 | Remove the damaged stamp header. |
  | p034 | Remove the archival folder label below the book cover. |
  | p054 | Correct the disputed phrase to “our patterns.” |
  | p076 | Include the scan provenance header and copyright footer. |

- **Selection.** The same 96 frozen photographs. Three agreement-only pages remain outside the accuracy set. The headline also reports the uncorrectable p081 reference separately. These edits correct the cited passages. Other unchecked agreements may still favour a drafter.
- **Comparison.** Replayed saved replies through `ocr_panel_score.py` (`4e2e3de25`), with the original route parsers, coverage, failure labels and costs. Reproduced the old page scores on the pre-edit reference and scorer for every refreshed `ocr-pages.csv` route. The current scorer also ignores standalone floating-block separators and reports order-free word F1, the harmonic mean of word precision and recall, with repeated words counted. Failed readings score as empty. There were no new model requests.
- **Noise.** Strict NES changes due to the four truth edits ranged from −0.53 to +0.60 points over the 43 refreshed whole-page routes in `ocr-pages.csv`. The scorer's separator change added a further 0.12 points for LightOnOCR-3 4B on the Mac. Each route had 96 attempts. The earlier identical-input rerun floor was 0.49 NES points. A change here measures the reference or scorer, with the reader's replies held fixed.
- **Scope.** The main CSV has 4,128 refreshed rows from 43 routes. The on-device Apple model, DeepSeek-OCR-2 and MinerU also have refreshed aggregates from local replies. The public 895-page references are outside this rescore.

## Coverage still needed

Eighteen whole-page cluster routes still have their earlier NES in `ocr-pages.csv` and a blank word F1. Their raw replies were unavailable offline. The former FarmShare storage was moved, and the local entries for its OneDrive archive and the older Sherlock/log-probability backup files are cloud-only placeholders. Committed scores and word counts cannot recover the missing text. The remaining legacy whole-page, alternate image and layout results are labelled “earlier truth” in the rebuilt benchmark. These results still need a source-by-source rescore before the full 96-page comparison can use one reference revision.

| Missing original replies | Recorded runs |
| --- | --- |
| FarmShare panel | Qwen3.6 27B (including the two table-only variants), Qwen3.5 27B, Qwen3.6 35B-A3B, Qwen3.5 122B-A10B, Qwen3.8 27B, Ling 3 Flash VL, Qwen3-VL 8B, Qwen3.5 4B |
| FarmShare native and pipeline | GLM-OCR, LightOnOCR-3 4B and 0.8B, PaddleOCR-VL 1.5, PP-OCRv6, CHURRO-3B |
| Older Sherlock | Qwen3.5 9B log-probability run, Qwen3.8 27B, PaddleOCR-VL 1.6, Xiaomi-OCR-0 |

The exact run directories and job IDs are recorded in [the benchmark inputs](../../ArchiveOCRBench/data/inputs.json) and [the cluster summaries](farmshare/truth/). Cache recovery can start with those IDs, then check the frozen image hash, answer status and pre-edit NES before replacing any score. The fresh pairs in the headline use a common reference revision. This item stays open until the earlier rows are reconciled.
