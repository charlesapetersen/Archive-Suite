# Gemini 4 Hydrogen Low on 19th-century Urdu Nastaliq print and lithographs (DUTI)

December 17, 2026 PT · N10 · South Asia (British India & Hyderabad, 1860–1889)

Gemini 4 Hydrogen Low returned clean Unicode Urdu Nastaliq text on all **40/40** frozen N10 pages, scoring **93.98% strict NES** (95% CI 93.39%–94.58%, median **93.76%**, range **89.28%–98.43%**) and **80.28% word F1** (95% CI 78.57%–82.11%), with **6.04% CER**. It beat GPT-6.2 Sol on **38/40** pages in strict NES (+3.93 pp, `p < 0.0001`) and **38/40** pages in word F1 (+6.18 pp, `p < 0.0001`), setting a new cloud high on N10 while using $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **93.98%** (93.39%–94.58%) | **80.28%** (78.57%–82.11%) | 6.04% |
| GPT-6.2 Sol (Codex subscription) | 40/40 | 90.05% | 74.11% | — |
| Apple Vision | 40/40 | 46.40% (41.28%–51.41%) | 5.71% (4.89%–7.12%) | — |
| PaddleOCR-VL-1.6 (Colab T4, 18/40 cap) | 40/40 | 28.41% (21.85%–34.97%) | 11.05% (7.38%–14.87%) | — |

## Breakdown by book and era (Hydrogen vs GPT-6.2 Sol)

N10 spans six 19th-century Urdu Nastaliq books from the Diachronic Urdu Text Initiative (DUTI) across two decades (`1860–1869`, 13 pages; `1880–1889`, 27 pages) and five genres:

| Book & collection | Era | Pages | Hydrogen NES (median) | Hydrogen word F1 | Hydrogen CER | GPT-6.2 Sol NES (word F1) | Hydrogen − Sol NES |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| *Fann-i zirāʿat kī pahlī kitāb* (DUTI B175, farming manual) | 1880–1889 | 12 | **95.09%** (94.90%) | 80.86% | 4.91% | 92.79% (76.38%) | +2.30 pp |
| *Tārīkh-i Lāhaur* (DUTI B173, local history) | 1880–1889 | 7 | **95.02%** (95.28%) | 85.01% | 5.00% | 93.77% (81.60%) | +1.24 pp |
| Field survey & revenue records (DUTI B120, land-survey instructions) | 1860–1869 | 4 | **93.93%** (93.98%) | 80.32% | 6.07% | 89.46% (74.85%) | +4.48 pp |
| Magistrates' powers & criminal procedure (DUTI B106, legal manual) | 1860–1869 | 4 | **93.51%** (92.97%) | 81.27% | 6.51% | 87.50% (73.55%) | +6.01 pp |
| *Funun*, Hyderabad agricultural journal (DUTI B165, periodical) | 1880–1889 | 8 | **92.63%** (92.79%) | 76.16% | 7.43% | 88.04% (67.73%) | +4.59 pp |
| Police and prison regulations (DUTI B116, legal manual) | 1860–1869 | 5 | **92.43%** (93.00%) | 78.04% | 7.60% | 84.01% (68.21%) | +8.41 pp |

- **Consistency across the stratum:** **39/40** pages exceed 90% strict NES and **11/40** exceed 95% (lowest page is `duti-b116-p321` at **89.28%** NES / 75.66% word F1; highest is `duti-b173-p015` at **98.43%** NES / 93.47% word F1).
- **Decade split:** Hydrogen outperforms GPT-6.2 Sol across both decades, with the largest gain on the denser, older **1860–1869** legal and survey volumes (**93.23%** vs 86.76% NES, **+6.46 pp**) compared with **1880–1889** (**94.34%** vs 91.64% NES, **+2.70 pp**).
- **Script & encoding fidelity:** 40/40 pages returned Urdu/Arabic script (`51,374` non-whitespace output characters vs `51,720` in frozen references, −0.67%, only 2 `[illegible]` markers total). Normalizing Arabic/Persian/Urdu kaf, yeh, heh, and ZWNJ variants (`ك`→`ک`, `ي`/`ى`→`ی`, `ه`/`ۀ`→`ہ`, ZWNJ→space) moves NES by only **+0.02 pp** (93.98% → 94.00%) and word F1 by **+0.06 pp** (80.28% → 80.34%), confirming Hydrogen emits standard Urdu Unicode codepoints natively.

## Matched comparison vs GPT-6.2 Sol

Paired page-for-page against the committed GPT-6.2 Sol (Codex subscription) per-page scores in [`ext-n10-gpt-6.2-sol.json`](ext-n10-gpt-6.2-sol.json) across all 40 pages (`n = 40`, bootstrap seed 52, 10,000 samples):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **+3.93 pp** (95% CI +2.98 to +4.91, `p < 0.0001`; Hydrogen higher on **38/40** pages, lower on 2/40).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **+6.18 pp** (95% CI +4.90 to +7.46, `p < 0.0001`; Hydrogen higher on **38/40** pages, lower on 1/40, tied on 1/40).

Gemini 4 Hydrogen Low is the strongest reader tested on N10 historical Urdu Nastaliq print and lithography, beating GPT-6.2 Sol on all six books and widening the cloud lead over local readers (+47.6 pp over Apple Vision and +65.6 pp over PaddleOCR-VL-1.6). [Aggregate data](ext-n10-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 40 frozen N10 pages from the Diachronic Urdu Text Initiative (DUTI, CC BY-NC-SA 4.0; six volumes from 1860–1889). All 40 staged scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 20f430a4bd6295dd59c073838f7962f55a5d68fed47310d146ee14352548ce44`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using a self-contained Urdu Nastaliq prompt matching the N10 manifest convention verbatim (`prompt_sha256: 40836287f73bedf429ee4e1d3e4326691b0d7b681f21621d19f128020df42dcb`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). The 95% intervals use 10,000 bootstrap samples with seed 52; paired p-values use 10,000 sign-flip permutations with seed 52. Repeat-run variability remains unmeasured. Model training exposure to public DUTI texts is unknown.
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 16.0s (sum of request times 666.6s; 39-page batch elapsed 266.8s after the 20.1s pilot), 65,235 output tokens. Weekly quota remaining moved from 88.19% to 88.14% (−0.05 pp) and five-hour remaining from 86.86% to 86.57% (−0.29 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N10/`.
