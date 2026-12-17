# Gemini 4 Hydrogen Low on the Wiradjuri vocabulary manuscript

December 17, 2026 PT · L34 · Wellington Valley, 1837–1840

Gemini 4 Hydrogen Low returned parseable text on all **40/40** frozen L34 leaves, scoring **55.27% strict NES** (95% CI 50.65%–60.09%) and **75.46% word F1** (95% CI 73.45%–77.32%), with **46.23% CER**. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme. Because L34 consists of handwritten multi-column vocabulary tables (Wiradjuri entries with English glosses), reading a column block instead of row-by-row can drop strict sequence NES sharply even when most words are read accurately — for example, on folio `f156` Hydrogen scored 82.49% word F1 alongside 27.99% strict NES, whereas on `f173` it reached 90.11% strict NES and 82.18% word F1.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | 55.27% (50.65%–60.09%) | 75.46% (73.45%–77.32%) | 46.23% |
| Apple Vision, automatic language (macOS 27.2.1) | 40/40 | 32.81% (30.92%–34.67%) | 15.39% (13.81%–17.04%) | — |
| CHURRO-3B (Colab L4, 8,192 tok cap) | 39/40 | 30.31% (27.93%–32.40%) | 52.08% (47.86%–55.52%) | — |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 40/40 | 30.01% (28.30%–31.91%) | 36.14% (32.67%–39.50%) | — |

## Matched comparison

Paired leaf-for-leaf against the committed [cached PaddleOCR-VL 1.6 run](ext-paddle-cached-mlx.md) on all 40 leaves (`n = 40`, bootstrap seed 52, 10,000 samples):

- **Strict NES:** Hydrogen minus PaddleOCR-VL 1.6 = **+25.26 pp** (95% CI +20.85 to +30.01, `p < 0.0001`; Hydrogen higher on **40/40** leaves).
- **Word F1:** Hydrogen minus PaddleOCR-VL 1.6 = **+39.32 pp** (95% CI +36.75 to +42.04, `p < 0.0001`; Hydrogen higher on **40/40** leaves).

Aggregate word F1 also exceeds CHURRO-3B (+23.38 pp) and Apple Vision (+60.07 pp), making Gemini 4 Hydrogen Low the first measured reader on L34 to produce usable draft transcriptions for human review, though manual verification remains required for Wiradjuri orthography and row alignment. [Aggregate data](ext-l34-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 40 frozen L34 leaves from James Günther’s B 505 vocabulary manuscript (State Library of New South Wales / volunteer transcription). All 40 cached scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 1d1451b09578068f4fbb046c99bbdc12c5f79da2ce7833b1c22d7fe8fb98849e`). [Source and admission audit](README.md#l34--handwritten-wiradjuri-vocabulary-from-wellington-valley-18371840).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged JPEG for each of the 40 leaves, using `n7_sol.PROMPTS["L34"]` (`prompt_sha256: b33d964a774245acd31d18e189a61740fc9069fa57863bc037e8c2f7c3fe3e7d`) and the shared `KIND` / `TABLE` / `TEXT` parser (`ocr_truth.parse_draft`). [Prompts](../../scripts/segbench/corpus/n7_sol.py).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Both scores include the English glosses and do not separate Wiradjuri-only error from English-gloss error. Repeat-run variability remains unmeasured. Model training exposure to this public manuscript is unknown.
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 15.8s (sum of request times 651.6s; 39-page batch elapsed 268.2s after the 15.4s pilot), 56,279 output tokens. Weekly quota remaining moved from 92.8% to 92.6% and five-hour remaining from 85.7% to 84.9% across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-L34/`.
