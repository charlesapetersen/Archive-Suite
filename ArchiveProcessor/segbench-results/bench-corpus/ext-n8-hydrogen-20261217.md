# Gemini 4 Hydrogen Low on Qajar Persian print, lithographs, and royal decree

December 17, 2026 PT · N8 · Iran (Qajar era, 1831–1907)

Gemini 4 Hydrogen Low returned parseable Perso-Arabic text on all **37/37** frozen N8 pages, scoring **93.39% strict NES** (95% CI 89.77%–95.72%, median **94.91%**) and **83.51% word F1** (95% CI 79.29%–87.26%), with **6.63% CER**. It beat GPT-6.2 Sol on **all 37/37 pages** (+6.11 pp strict NES, `p < 0.0001`), setting a new cloud high on N8 while using $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 37/37 | **93.39%** (89.77%–95.72%) | **83.51%** (79.29%–87.26%) | 6.63% |
| GPT-6.2 Sol (Codex subscription) | 37/37 | 87.28% | 80.21% | — |
| Apple Vision | 37/37 | 55.06% | 16.62% | — |
| Xiaomi-OCR-0 (Colab T4) | 37/37 | 51.42% | 21.28% | — |
| CHURRO-3B (Colab L4) | 37/37 | 50.05% | 42.27% | — |
| PaddleOCR-VL-1.6 (Colab T4) | 37/37 | 40.32% | 21.12% | — |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 37/37 | 35.91% | 20.05% | — |

## Breakdown by material kind (Hydrogen vs GPT-6.2 Sol)

N8 spans four Qajar Persian sources across letterpress print, Naskh/Nastaliq lithography, and a single Shikasta Nastaliq calligraphic royal decree:

| Material kind & source | Pages | Hydrogen NES (median) | Hydrogen word F1 | Hydrogen CER | GPT-6.2 Sol NES (word F1) | Hydrogen − Sol NES |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Letterpress pamphlet (*Yek Kalameh*, 1907) | 18 | **96.89%** (97.77%) | 90.54% | 3.12% | 91.28% (88.41%) | +5.60 pp |
| Illustrated lithographed periodical (*Sharaf*, 1883) | 3 | **94.30%** (94.50%) | 80.78% | 5.73% | 90.03% (77.74%) | +4.26 pp |
| Lithographed newspaper (*Vaqaye'-e Ettefaqiyeh*, 1851) | 15 | **92.48%** (92.73%) | 78.14% | 7.56% | 86.51% (74.06%) | +5.97 pp |
| Shikasta Nastaliq manuscript (Fath 'Ali Shah firman, 1831) | 1 | **41.46%** (41.46%) | 45.93% | 58.54% | 18.63% (32.48%) | +22.83 pp |

- Across the **36 printed and lithographed pages** (excluding the single Shikasta Nastaliq firman), Hydrogen averages **94.84% strict NES**; 35/36 exceed 90% strict NES (the single printed outlier is `kalameh-033` at 79.75% NES, 42.86% word F1).
- On the **Shikasta Nastaliq royal decree** (`farman-001`), Hydrogen more than doubles GPT-6.2 Sol’s character accuracy (41.46% vs 18.63% NES), but calligraphic Shikasta Nastaliq remains far below usable accuracy without human transcription.
- **Script fidelity & Persian glyph normalization:** 37/37 pages returned Perso-Arabic script (`46,125` output characters vs `47,493` reference characters, −2.88%). Normalizing Arabic/Persian yeh/kaf variants (`ي`→`ی`, `ك`→`ک`) and zero-width non-joiners (ZWNJ→space) raises mean NES by **+0.96 pp** (93.39% → 94.35%) and word F1 by **+2.74 pp** (83.51% → 86.26%).

## Matched comparison vs GPT-6.2 Sol

Paired page-for-page against the cached GPT-6.2 Sol (Codex subscription) responses on all 37 pages (`n = 37`, bootstrap seed 52, 10,000 samples; recomputed GPT-6.2 Sol means verified to match the committed `0.872833551204` NES and `0.802148654258` word F1 within `1e-12`):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **+6.11 pp** (95% CI +4.87 to +7.64, `p < 0.0001`; Hydrogen higher on **37/37** pages).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **+3.30 pp** (95% CI +2.38 to +4.30, `p < 0.0001`; Hydrogen higher on **31/37** pages).

Gemini 4 Hydrogen Low is the strongest reader tested on N8 Qajar Persian print and lithography (96.9% NES on 1907 letterpress, 92.5%–94.3% on 1851–1883 lithographs), widening the cloud advantage over local readers (+38.3 pp over Apple Vision and +42.0 pp over Xiaomi-OCR-0) while remaining unusable on calligraphic Shikasta Nastaliq manuscript (`farman-001`). [Aggregate data](ext-n8-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 37 frozen N8 pages from Persian Wikisource verified Qajar collections (*Vaqaye'-e Ettefaqiyeh* 1851, *Sharaf* 1883, *Yek Kalameh* 1907, and Met 1998.6 Fath 'Ali Shah firman 1831). All 37 cached scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: a470910924c1968223630f355c700add8d3a5853df920b6b5cf8919a7ab89895`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 37 pages, using the Qajar Persian prompt recorded in the collector (`prompt_sha256: 099d0924e1df58c37d83bf97c34ac83c728545008d3116ab06aa088fd8b0a106`) and the shared `KIND` / `TABLE` / `TEXT` parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to public Persian Wikisource transcriptions is unknown.
- **Collection and spend.** 37 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 14.6s (sum of request times 570.7s; 36-page batch elapsed 232.2s after the 17.3s pilot), 55,305 output tokens. Weekly quota remaining moved from 89.26% to 89.94% (rolling window) and five-hour remaining from 92.60% to 92.36% (−0.24 pp) across 15 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N8/`.
