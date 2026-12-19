# Gemini 4 Hydrogen Low on 1849–1879 Colombian Spanish handwritten private letters

December 17, 2026 PT · L12 · Ospina family letters, Colombia (CorColombia / EAFIT archive, Medellín, 1849–1879)

Gemini 4 Hydrogen Low — the **first measured reader on L12** (clearing the only cloud-unscored frozen extension stratum on the benchmark map, bringing coverage to 71/71 frozen extension strata) — returned Spanish transcriptions on all **40/40** frozen L12 handwritten manuscript pages from 36 Ospina family private letters (Bogotá, Medellín, Fredonia, El Diamante, Santa Rosa de Osos, Angostura, Guasca, Puerto Nare, and Saint Thomas, 1849–1879; CorColombia scholarly paleographic edition under CHARTA criteria, rendered diplomatically with editorial expansions omitted), scoring **97.77% strict NES** (95% CI **97.36%–98.16%**, median **97.93%**), **94.42% strict word F1** (95% CI **93.41%–95.39%**, median **94.97%**), and **2.26% CER**, using `$0` API spend, `0` Colab compute units, and zero Mac-heavy-lock acquisitions. Total character length matched the paleographic reference tightly (**27,179** non-whitespace characters read vs. **26,949** reference characters, **100.85%**), with **0** content-safety refusals and **0** `[illegible]` markers.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures whitespace-delimited token overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Answered NES | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **97.77%** (97.36%–98.16%) | **97.77%** | **94.42%** (93.41%–95.39%) | 2.26% |

## Consistency & error diagnostics

- **Near-ceiling fidelity across all 40 pages:** Every page scored above **93.6% strict NES** (range **93.66%–100.00%**, **39/40 ≥ 95%**, **40/40 ≥ 90%**) and above **86.5% strict word F1** (range **86.52%–100.00%**, **37/40 ≥ 90%**, **40/40 ≥ 85%**), including one exact **100.00% NES / 100.00% word F1** page (`CorColombia-0012-1v`, `153/153` chars) and two additional pages at **100.00% word F1** (`CorColombia-0095-1r`, **99.59% NES**; `CorColombia-0055-1r`, **98.98% NES**). The single lowest-scoring page (`CorColombia-0014-1r`, **93.66% NES** / **88.07% word F1**) remained well above 93%.
- **Resilient to low-resolution facsimiles and archive overlays:** Although **38/40** facsimiles are small (`< 1,100 px` on the long side, down to `787 px`) and carry EAFIT diagonal watermarks, FAES archive stamps, and pencilled catalogue numbers not present in the reference, Hydrogen averaged **97.74% strict NES** / **94.23% word F1** (**2.29% CER**) on the 38 `< 1,100 px` scans vs. **98.39% strict NES** / **98.01% word F1** (**1.62% CER**) on the 2 `≥ 1,100 px` scans, ignoring watermarks and archive stamps cleanly.
- **Uniform across all five writers:**
  - Enriqueta Vásquez de Ospina (`24` pages): **97.78% strict NES** / **94.36% word F1** (**2.25% CER**)
  - Santiago Ospina Vásquez (`7` pages): **97.28% strict NES** / **93.73% word F1** (**2.75% CER**)
  - Pastor Ospina Rodríguez (`6` pages): **97.80% strict NES** / **93.36% word F1** (**2.21% CER**)
  - Marcelina Ospina Barrientos (`2` pages): **99.29% strict NES** / **100.00% word F1** (**0.71% CER**)
  - Ulpiana Barrientos (`1` page): **97.79% strict NES** / **96.02% word F1** (**2.23% CER**)
- **Minimal casing or accent drift:** Case-folding recovers only **+0.02 pp** (**97.77% → 97.79% NES**) and diacritic stripping adds **+0.35 pp** (**98.12% NES**), confirming that diplomatic capitalization, historical orthography, abbreviations, and Spanish accent marks were preserved closely.
- **Practical takeaway:** Gemini 4 Hydrogen Low reads 19th-century Latin American cursive Spanish correspondence at **97.77% strict NES** / **94.42% word F1** even on modest ~900–1,000 px watermarked facsimiles, at a median **14.0s/page** and `$0` API spend.

## Collection & provenance

- **Corpus:** Frozen `L12` (`manifest-ext-v1.jsonl`, `selected_manifest_sha256: ac318519e1af0ee932133dbf8c6db141e905bc06764844f60f868bf003156bf3`), 40 `.jpg` + `.txt` pairs verified byte-for-byte against `manifest-ext-v1.jsonl`. Source facsimiles and references are all-rights-reserved (© GRAFILA / CorColombia) and are never published or committed.
- **Model & route:** Exact `gemini-4-hydrogen-low` via `ops/autonomous/bin/agy` (`agy-subscription`, low effort, `prompt_sha256: 30810a8af248d0e0a39dd72c3876dbe217b763800c0e2e1cd700bf514077bd1f`).
- **Execution:** 40/40 requests succeeded on attempt 1 (`0` transport retries, `0` image-read retries, 3 parallel workers, median **14.0s/page**, sum **559.0s**, **40,266** output tokens). Quota remained well within limits across 16 checks (`weekly 82.74% → 82.68%`, `5h 90.79% → 90.82%`).
- **Scoring:** `ocr_panel_score.py` profile `extension-v1`, equal page weights, 10,000 bootstrap samples (seed `52`).

## Measurement card

- **Truth and selection:** Frozen `manifest-ext-v1.jsonl` pages for L12 (40/40 pages, Tier 1 (`external-human-verified`)) (`manifest_sha256: ac318519e1af0ee932133dbf8c6db141e905bc06764844f60f868bf003156bf3`).
- **Reader and runtime:** `Gemini 4 Hydrogen (Low, Antigravity subscription)` (`gemini-4-hydrogen-low`, route `agy-subscription`, setting: 19th c. Colombian Spanish private letter prompt (matching manifest convention), low effort).
- **Scoring and intervals:** Profile `extension-v1` (equal page weights; failed/empty pages scored 0 in strict NES); 95% intervals via 10,000 bootstrap resamples (seed 52).
- **Spend and scope:** API spend $0.0000 (subscription); covers only the listed frozen draw(s) and does not generalize to unmeasured scripts, hands, or eras.
