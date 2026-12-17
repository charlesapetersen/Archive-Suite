# Gemini 4 Hydrogen Low on the 1688 Trinidad Spanish manuscript

December 17, 2026 PT · L33 · San José de Oruña, Trinidad, 1688

Gemini 4 Hydrogen Low returned parseable text on all **33/33** frozen L33 pages, scoring **79.71% strict NES** (95% CI 77.09%–82.35%) and **69.94% word F1** (95% CI 67.38%–72.48%), with **23.13% CER**. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Because Native Bound Unbound’s published transcription expands colonial abbreviations and modernizes capitalization while readers are instructed to preserve original forms, every reader’s score on L33 is a lower bound.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 33/33 | 79.71% (77.09%–82.35%) | 69.94% (67.38%–72.48%) | 23.13% |
| Xiaomi-OCR-0 (Colab T4, float16) | 33/33 | 71.23% (69.61%–72.72%) | 41.60% (39.32%–43.80%) | — |
| PaddleOCR-VL-1.6 (Colab T4, float16, 9/33 capped) | 33/33 | 48.15% (38.78%–56.86%) | 29.03% (24.69%–32.99%) | — |

## Layout split (prose vs register)

L33 comprises **9** prose letters and reports and **24** register pages with marginal names and a tally column (`manifest-ext-v1.jsonl` `layout` field). As required by the L33 admission spec, both subsets are reported separately:

| Subset | Pages | Hydrogen NES (95% CI) | Hydrogen word F1 | Hydrogen CER | Xiaomi-OCR-0 NES (word F1) | PaddleOCR-VL-1.6 NES (word F1) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Prose letters & reports | 9 | 89.42% (87.98%–90.75%) | 72.37% | 10.58% | 70.68% (38.24%) | 65.45% (34.61%) |
| Register (marginal names + tally) | 24 | 76.06% (73.64%–78.40%) | 69.03% | 27.84% | 71.44% (42.86%) | 41.66% (26.94%) |

Hydrogen’s five highest-scoring pages were all prose (`p064` 91.72% NES, `p005` 91.60%, `p002` 91.53%, `p001` 91.38%, `p015` 89.35%), while its five lowest-scoring pages were all register sheets (`p036` 61.27% NES, `p033` 65.55%, `p037` 70.46%, `p047` 70.79%, `p050` 71.84%), where marginal-name placement and tally columns penalize strict sequence alignment even when word recovery stays near 69%.

## Matched comparisons

Paired page-for-page against the committed Colab T4 `b5a-small-20261216` runs on all 33 pages (`n = 33`, bootstrap seed 52, 10,000 samples; per-page baseline means verified to match the committed [Xiaomi-OCR-0](ext-b5a-xiaomi-ocr-0-20261216.json) and [PaddleOCR-VL-1.6](ext-b5a-paddleocr-vl16-20261216.json) aggregates within `1e-9`):

- **vs Xiaomi-OCR-0 (Colab T4):** Hydrogen minus Xiaomi-OCR-0 = **+8.48 pp strict NES** (95% CI +5.86 to +11.16, `p < 0.0001`; Hydrogen higher on **28/33** pages) and **+28.34 pp word F1** (95% CI +25.42 to +31.42, `p < 0.0001`; Hydrogen higher on **33/33** pages).
- **vs PaddleOCR-VL-1.6 (Colab T4):** Hydrogen minus PaddleOCR-VL-1.6 = **+31.56 pp strict NES** (95% CI +24.08 to +39.89, `p < 0.0001`; Hydrogen higher on **33/33** pages) and **+40.91 pp word F1** (95% CI +36.64 to +45.32, `p < 0.0001`; Hydrogen higher on **33/33** pages).

Gemini 4 Hydrogen Low is the first cloud reader scored on L33 and the first reader to reach ~89% strict NES on the prose letters and ~70% word F1 across the full file, making it a strong draft-transcription baseline for early-modern Spanish colonial manuscripts, with human verification still required for marginal-name placement, colonial abbreviations, and register tallies. [Aggregate data](ext-l33-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 33 frozen L33 pages from Archivo General de Indias, Santo Domingo 179, R.1, N.34 (scans via PARES; transcriptions by Native Bound Unbound: Archive of Indigenous Slavery, CC BY-NC 4.0). All 33 cached scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 1f69d2c30dbfb3ae5020073518a44ea337feabf3ff0e5af6822f93284e1d401c`). [Source and admission audit](README.md#l33--handwritten-colonial-spanish-from-trinidad-1688).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged JPEG for each of the 33 pages, using the diplomatic colonial-Spanish prompt recorded in the collector (`prompt_sha256: a66e857c5c5cc88e06e5a4bb908218962c5bda6842e2b8b487c6108044f6e939`, asking to transcribe the full 17th-century Trinidad Spanish page in reading order including headings, dates, signatures, marginal names, and tally/register entries while preserving original spelling, abbreviations, punctuation, hyphenation, and line breaks, without translating or modernizing) and the shared `KIND` / `TABLE` / `TEXT` parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to the public FromThePage transcriptions is unknown.
- **Collection and spend.** 33 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 14.7s (sum of request times 484.4s; 32-page batch elapsed 210.6s after the 15.2s pilot), 41,425 output tokens. Weekly quota remaining moved from 92.4% to 92.3% and five-hour remaining from 83.5% to 82.6% across 14 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-L33/`.
