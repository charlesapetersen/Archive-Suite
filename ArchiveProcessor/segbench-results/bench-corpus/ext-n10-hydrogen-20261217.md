# Gemini 4 Hydrogen Low on 19th-century Urdu Nastaliq print and lithographs (DUTI)

December 17, 2026 PT · N10 · South Asia (British India & Hyderabad, 1860–1889)

Gemini 4 Hydrogen Low returned clean Unicode Urdu Nastaliq text on all **40/40** frozen N10 pages. With its original self-contained prompt (`40836287…`), it scored **93.98% strict NES** (95% CI 93.39%–94.58%, median **93.76%**, range **89.28%–98.43%**) and **80.28% word F1** (95% CI 78.57%–82.11%), with **6.04% CER**. Re-run with **GPT-6.2 Sol's exact `N10_PROMPT`** (`977e485c…`) for a prompt-matched comparison, Hydrogen scored **94.09% strict NES** (95% CI 93.45%–94.70%, median **94.32%**, range **88.06%–98.36%**) and **80.37% word F1** (95% CI 78.61%–82.14%, **5.92% CER**), beating GPT-6.2 Sol on **38/40** pages in strict NES (**+4.04 pp**, `p = 0.0001`) and **38/40** pages in word F1 (**+6.27 pp**, `p = 0.0001`). Both subscription runs used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, matched `N10_PROMPT`, Antigravity subscription) | 40/40 | **94.09%** (93.45%–94.70%) | **80.37%** (78.61%–82.14%) | 5.92% |
| Gemini 4 Hydrogen (Low, self-contained prompt, Antigravity subscription) | 40/40 | **93.98%** (93.39%–94.58%) | 80.28% (78.57%–82.11%) | 6.04% |
| GPT-6.2 Sol (Codex subscription, `N10_PROMPT`) | 40/40 | 90.05% | 74.11% | — |
| Apple Vision | 40/40 | 46.40% (41.28%–51.41%) | 5.71% (4.89%–7.12%) | — |
| PaddleOCR-VL-1.6 (Colab T4) | 40/40 (18 capped) | 28.41% (21.85%–34.97%) | 11.05% (7.38%–14.87%) | — |

## Breakdown by book and era (matched `N10_PROMPT`: Hydrogen vs GPT-6.2 Sol)

N10 spans six 19th-century Urdu Nastaliq books from the Diachronic Urdu Text Initiative (DUTI) across two decades (`1860–1869`, 13 pages; `1880–1889`, 27 pages) and five genres. The table below uses the **matched `N10_PROMPT`** (`977e485c…`) for both readers:

| Book & collection | Era | Pages | Hydrogen NES (median) | Hydrogen word F1 | Hydrogen CER | GPT-6.2 Sol NES (word F1) | Hydrogen − Sol NES |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| *Fann-i zirāʿat kī pahlī kitāb* (DUTI B175, farming manual) | 1880–1889 | 12 | **95.46%** (95.43%) | 82.07% | 4.54% | 92.79% (76.38%) | +2.67 pp |
| *Tārīkh-i Lāhaur* (DUTI B173, local history) | 1880–1889 | 7 | **94.95%** (94.47%) | 83.91% | 5.06% | 93.77% (81.60%) | +1.17 pp |
| Field survey & revenue records (DUTI B120, land-survey instructions) | 1860–1869 | 4 | **94.67%** (94.64%) | 83.52% | 5.33% | 89.46% (74.85%) | +5.21 pp |
| Magistrates' powers & criminal procedure (DUTI B106, legal manual) | 1860–1869 | 4 | **93.85%** (93.37%) | 82.65% | 6.17% | 87.50% (73.55%) | +6.35 pp |
| *Funun*, Hyderabad agricultural journal (DUTI B165, periodical) | 1880–1889 | 8 | **92.36%** (91.99%) | 75.14% | 7.70% | 88.04% (67.73%) | +4.32 pp |
| Police and prison regulations (DUTI B116, legal manual) | 1860–1869 | 5 | **92.11%** (92.81%) | 75.39% | 7.90% | 84.01% (68.21%) | +8.10 pp |

- **Consistency across the stratum:** Under the matched `N10_PROMPT`, Hydrogen ranges from **88.06%** to **98.36%** strict NES (original self-contained prompt: 39/40 ≥ 90%, 11/40 ≥ 95%, range 89.28%–98.43%).
- **Decade split (matched `N10_PROMPT`):** Hydrogen outperforms GPT-6.2 Sol across both decades, with the largest gain on the denser, older **1860–1869** legal and survey volumes (**93.43%** vs 86.76% NES, **+6.67 pp**) compared with **1880–1889** (**94.41%** vs 91.64% NES, **+2.77 pp**).
- **Script & encoding fidelity (original self-contained prompt):** 40/40 pages returned Urdu/Arabic script (`51,374` non-whitespace output characters vs `51,720` in frozen references, −0.67%, only 2 `[illegible]` markers total). Normalizing Arabic/Persian/Urdu kaf, yeh, heh, and ZWNJ variants (`ك`→`ک`, `ي`/`ى`→`ی`, `ه`/`ۀ`→`ہ`, ZWNJ→space) moves NES by only **+0.02 pp** (93.98% → 94.00%) and word F1 by **+0.06 pp** (80.28% → 80.34%), confirming Hydrogen emits standard Urdu Unicode codepoints natively.

## Matched comparison vs GPT-6.2 Sol

> **Different-prompts caveat on the original run.** Hydrogen's first N10 run (`40836287…`, 93.98% NES / 80.28% word F1) used a self-contained Urdu prompt while GPT-6.2 Sol used `n7_sol.py`'s `N10_PROMPT` (`977e485c…`), so the earlier +3.93 pp NES / +6.18 pp word F1 gap compared different prompts. `best_cloud` stays per reader at its own prompt; the paired comparison below uses the **matched `N10_PROMPT`** (`977e485c…`) on both readers.

Paired page-for-page against the committed GPT-6.2 Sol (Codex subscription) per-page scores in [`ext-n10-gpt-6.2-sol.json`](ext-n10-gpt-6.2-sol.json) across all 40 pages (`n = 40`, bootstrap seed 52, 10,000 samples):

- **Strict NES (matched `N10_PROMPT`):** Hydrogen minus GPT-6.2 Sol = **+4.04 pp** (95% CI +3.06 to +5.03, `p = 0.0001`; Hydrogen higher on **38/40** pages, lower on 2/40).
- **Word F1 (matched `N10_PROMPT`):** Hydrogen minus GPT-6.2 Sol = **+6.27 pp** (95% CI +5.01 to +7.60, `p = 0.0001`; Hydrogen higher on **38/40** pages, lower on 2/40).

Gemini 4 Hydrogen Low is the strongest reader tested on N10 historical Urdu Nastaliq print and lithography, beating GPT-6.2 Sol on all six books under the matched prompt and widening the cloud lead over local readers (+47.6 pp over Apple Vision and +65.6 pp over PaddleOCR-VL-1.6). [Aggregate data](ext-n10-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 40 frozen N10 pages from the Diachronic Urdu Text Initiative (DUTI, CC BY-NC-SA 4.0; six volumes from 1860–1889). All 40 staged scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 20f430a4bd6295dd59c073838f7962f55a5d68fed47310d146ee14352548ce44`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages in both runs: the original self-contained Urdu Nastaliq prompt (`prompt_sha256: 40836287f73bedf429ee4e1d3e4326691b0d7b681f21621d19f128020df42dcb`) and the prompt-parity re-run using Sol's exact `n7_sol.N10_PROMPT` (`prompt_sha256: 977e485c5cd6b575cb3f63bb197c368be633da8d9939bce996516e96a6bf13ca`, parsed with `ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). The 95% intervals use 10,000 bootstrap samples with seed 52; paired p-values use 10,000 sign-flip permutations with seed 52. Repeat-run variability remains unmeasured. Model training exposure to public DUTI texts is unknown.
- **Collection and spend.** Original run: 40 OCR requests across 3 parallel workers, 0 retries, median 16.0s (sum 666.6s), 65,235 output tokens. Matched-prompt parity re-run (`W46.p24-hydrogen-sol-prompt-parity`): 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median 14.5s (sum 614.5s; 39-page batch elapsed 254.1s after the 18.6s pilot), 64,612 output tokens; weekly quota remaining moved from 86.67% to 86.59% (−0.08 pp) and five-hour remaining from 93.95% to 93.16% (−0.79 pp) across 16 quota checks ($0 API spend).

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N10/` (self-contained prompt) and `~/Library/Caches/ArchiveSuiteRehearsal/W46.p24-hydrogen-sol-prompt-parity-N10/` (matched `N10_PROMPT`).
