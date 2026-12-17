# Gemini 4 Hydrogen Low on Qajar Persian print, lithographs, and royal decree

December 17, 2026 PT · N8 · Iran (Qajar era, 1831–1907)

Gemini 4 Hydrogen Low returned parseable Perso-Arabic text on all **37/37** frozen N8 pages. With its Qajar Persian prompt (`099d0924…`), it scored **93.39% strict NES** (95% CI 89.77%–95.72%, median **94.91%**) and **83.51% word F1** (95% CI 79.29%–87.26%), with **6.63% CER** (`best_cloud` at each reader's own prompt). Re-run with **GPT-6.2 Sol's exact generic panel prompt** (`ocr_panel.PROMPT`, `2ab7ab03…`) for a prompt-matched comparison, Hydrogen scored **91.91% strict NES** (95% CI 86.18%–95.22%, median **93.78%**) and **81.93% word F1** (95% CI 75.97%–86.38%, **8.13% CER**), beating GPT-6.2 Sol on **36/37 pages** in strict NES (**+4.62 pp**, `p = 0.0001`) while word F1 was a statistical tie (**+1.72 pp**, 95% CI −0.92 to +3.79, `p = 0.16`). Both subscription runs used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Qajar prompt, Antigravity subscription) | 37/37 | **93.39%** (89.77%–95.72%) | **83.51%** (79.29%–87.26%) | 6.63% |
| Gemini 4 Hydrogen (Low, matched panel prompt, Antigravity subscription) | 37/37 | **91.91%** (86.18%–95.22%) | 81.93% (75.97%–86.38%) | 8.13% |
| GPT-6.2 Sol (Codex subscription, panel prompt) | 37/37 | 87.28% | 80.21% | — |
| Apple Vision | 37/37 | 55.06% | 16.62% | — |
| Xiaomi-OCR-0 (Colab T4) | 37/37 | 51.42% | 21.28% | — |
| CHURRO-3B (Colab L4) | 24/37 (13 capped) | 50.05% | 42.27% | — |
| PaddleOCR-VL-1.6 (Colab T4) | 37/37 (18 capped) | 40.32% | 21.12% | — |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 19/37 (18 capped) | 35.91% | 20.05% | — |

## Breakdown by material kind (matched panel prompt: Hydrogen vs GPT-6.2 Sol)

N8 spans four Qajar Persian sources across letterpress print, Naskh/Nastaliq lithography, and a single Shikasta Nastaliq calligraphic royal decree. The table below uses the **matched panel prompt** (`ocr_panel.PROMPT`, `2ab7ab03…`) for both readers:

| Material kind & source | Pages | Hydrogen NES (median) | Hydrogen word F1 | Hydrogen CER | GPT-6.2 Sol NES (word F1) | Hydrogen − Sol NES |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Letterpress pamphlet (*Yek Kalameh*, 1907) | 18 | **96.20%** (97.11%) | 89.51% | 3.83% | 91.28% (88.41%) | +4.92 pp |
| Illustrated lithographed periodical (*Sharaf*, 1883) | 3 | **94.09%** (94.28%) | 81.11% | 5.93% | 90.03% (77.74%) | +4.06 pp |
| Lithographed newspaper (*Vaqaye'-e Ettefaqiyeh*, 1851) | 15 | **92.35%** (92.44%) | 78.37% | 7.70% | 86.51% (74.06%) | +5.84 pp |
| Shikasta Nastaliq manuscript (Fath 'Ali Shah firman, 1831) | 1 | 1.40% (1.40%) | 1.45% | 98.60% | **18.63%** (32.48%) | −17.23 pp |

- Across the **36 printed and lithographed pages** (excluding the single Shikasta Nastaliq firman), Hydrogen averages **94.42% strict NES** under the matched panel prompt (34/36 ≥ 90%, leading Sol on 36/36 printed/lithographed pages) and **94.84% strict NES** under its Qajar Persian prompt (35/36 ≥ 90%, letterpress 96.89%, *Sharaf* 94.30%, *Vaqaye'* 92.48%; single printed outlier `kalameh-033` at 79.75% NES).
- On the **Shikasta Nastaliq royal decree** (`farman-001`), prompt wording mattered sharply: under the generic US-archive panel prompt Hydrogen collapsed to **1.40% NES** (below Sol's 18.63%), whereas under the Qajar Persian prompt it reached **41.46% NES** — still far below usable accuracy without human transcription.
- **Script fidelity & Persian glyph normalization (Qajar prompt run):** 37/37 pages returned Perso-Arabic script (`46,125` output characters vs `47,493` reference characters, −2.88%). Normalizing Arabic/Persian yeh/kaf variants (`ي`→`ی`, `ك`→`ک`) and zero-width non-joiners (ZWNJ→space) raises mean NES by **+0.96 pp** (93.39% → 94.35%) and word F1 by **+2.74 pp** (83.51% → 86.26%).

## Matched comparison vs GPT-6.2 Sol

> **Different-prompts caveat on the original run.** Hydrogen's first N8 run (`099d0924…`, 93.39% NES / 83.51% word F1) used a Qajar Persian prompt while GPT-6.2 Sol (`ext-clean-print-b3.md`) used the generic panel prompt (`ocr_panel.PROMPT`, `2ab7ab03…`), so the earlier +6.11 pp NES / +3.30 pp word F1 gap compared different prompts. `best_cloud` stays per reader at its own prompt; the paired comparison below uses the **matched panel prompt** (`2ab7ab03…`) on both readers.

Paired page-for-page against the cached GPT-6.2 Sol (Codex subscription) responses on all 37 pages (`n = 37`, bootstrap seed 52, 10,000 samples; recomputed GPT-6.2 Sol means verified to match the committed `0.872833551204` NES and `0.802148654258` word F1 within `1e-12`):

- **Strict NES (matched panel prompt):** Hydrogen minus GPT-6.2 Sol = **+4.62 pp** (95% CI +2.86 to +6.29, `p = 0.0001`; Hydrogen higher on **36/37** pages, lower on 1/37 — `farman-001`).
- **Word F1 (matched panel prompt):** Hydrogen minus GPT-6.2 Sol = **+1.72 pp** (95% CI −0.92 to +3.79, `p = 0.1627`, not statistically significant; Hydrogen higher on **30/37** pages, lower on 6/37, tied on 1/37).

Gemini 4 Hydrogen Low is the strongest reader tested on N8 Qajar Persian print and lithography (96.2%–96.9% NES on 1907 letterpress, 92.3%–94.3% on 1851–1883 lithographs), widening the cloud advantage over local readers (+38.3 pp over Apple Vision and +42.0 pp over Xiaomi-OCR-0 at Hydrogen's own prompt) while remaining unusable on calligraphic Shikasta Nastaliq manuscript (`farman-001`). [Aggregate data](ext-n8-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 37 frozen N8 pages from Persian Wikisource verified Qajar collections (*Vaqaye'-e Ettefaqiyeh* 1851, *Sharaf* 1883, *Yek Kalameh* 1907, and Met 1998.6 Fath 'Ali Shah firman 1831). All 37 cached scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: a470910924c1968223630f355c700add8d3a5853df920b6b5cf8919a7ab89895`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 37 pages in both runs: the original Qajar Persian prompt (`prompt_sha256: 099d0924e1df58c37d83bf97c34ac83c728545008d3116ab06aa088fd8b0a106`) and the prompt-parity re-run using Sol's exact generic panel prompt `ocr_panel.PROMPT` (`prompt_sha256: 2ab7ab039a6e42db6734ad7c7e5a168a60856d3bfb27e02f6c2bef08137aee8d`), both parsed with `ocr_truth.parse_draft`.
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). The 95% intervals use 10,000 bootstrap samples with seed 52; paired p-values use 10,000 sign-flip permutations with seed 52. Repeat-run variability remains unmeasured. Model training exposure to public Persian Wikisource transcriptions is unknown.
- **Collection and spend.** Original run: 37 OCR requests across 3 parallel workers, 0 retries, median 14.6s (sum 570.7s), 55,305 output tokens. Matched-prompt parity re-run (`W46.p24-hydrogen-sol-prompt-parity`): 37 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median 14.4s (sum 578.8s; 36-page batch elapsed 240.8s after the 14.3s pilot), 55,377 output tokens; weekly quota remaining moved from 86.83% to 86.72% (−0.12 pp) and five-hour remaining from 94.31% to 93.84% (−0.47 pp) across 15 quota checks ($0 API spend).

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N8/` (Qajar prompt) and `~/Library/Caches/ArchiveSuiteRehearsal/W46.p24-hydrogen-sol-prompt-parity-N8/` (matched panel prompt).
