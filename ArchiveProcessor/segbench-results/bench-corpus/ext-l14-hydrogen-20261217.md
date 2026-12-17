# Gemini 4 Hydrogen Low on 1916–1917 Hawaiian print

December 17, 2026 PT · L14 · Honolulu (1916–1917)

Gemini 4 Hydrogen Low returned parseable Latin-script Hawaiian text on all **35/35** frozen L14 pages (*Fornander Collection of Hawaiian Antiquities and Folk-Lore, first series*, Bishop Museum Press, 1916–1917), scoring **99.30% strict NES** (95% CI 98.93%–99.64%, median **100.00%**) and **99.95% word F1** (95% CI 99.92%–99.98%), with **0.70% CER**. Hydrogen reached exact **100.00% strict NES** on **19/35** pages (**25/35 ≥ 99%**) and **99.97% case-insensitive NES** (**25/35** exact match), using $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| GPT-6.2 Sol (Codex subscription) | 35/35 | **99.63%** | 99.93% | — |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 35/35 | **99.30%** (98.93%–99.64%) | **99.95%** (99.92%–99.98%) | 0.70% |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 35/35 | 97.93% | 97.87% | — |
| Apple Vision (macOS 27.2.1) | 35/35 | 97.19% (96.75%–97.60%) | 98.63% (98.45%–98.80%) | — |

## Matched comparison vs GPT-6.2 Sol and error profile

Paired page-for-page against the committed per-page GPT-6.2 Sol (Codex subscription) scores on all 35 pages using the exact same `L14_PROMPT` (`n = 35`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.996260945045` NES and `0.999260893172` word F1 within `1e-12`):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **−0.32 pp** (95% CI −0.65 to −0.06 pp, `p = 0.013`; Hydrogen higher on 5/35 pages, lower on 10/35, tied on 20/35). Hydrogen reached **100.00%** strict NES on **19/35** pages (vs Sol **18/35**) and ≥ 99% on **25/35** (vs Sol **29/35**). The lowest Hydrogen page was `p075` at **96.32% strict NES** (**100.00% word F1**).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **+0.03 pp** (95% CI −0.01 to +0.07 pp, `p = 0.22`; Hydrogen higher on 6/35 pages, lower on 3/35, tied on 26/35).
- **Error breakdown:** Across all 35 pages (`72,199` output non-whitespace characters vs `72,217` reference non-whitespace characters, `−0.02%`), **618 of 647 (95.5%)** strict grapheme edits were pure letter-case differences (small-caps section headings and names transcribed in uppercase by Hydrogen vs lowercase/title-case in the Distributed Proofreaders reference). Ignoring case raises Hydrogen’s mean NES from **99.30%** to **99.97%** with only **29** non-case grapheme edits across the entire 35-page draw (**25/35** exact 100.00% case-insensitive match). At the word level, there were only **11** total diff spans across all 35 pages (6 single-character substitutions, 4 pure deletions, 1 split/merge).

Both frontier cloud readers (**99.63%** Sol, **99.30%** strict / **99.97%** case-insensitive Hydrogen; **99.93%** vs **99.95%** word F1) sit at the transcription ceiling on clean early-20th-century Latin-script Hawaiian print, while local PaddleOCR-VL 1.6 (**97.93%** NES) and Apple Vision (**97.19%** NES / **98.63%** word F1) remain local-ready. [Aggregate data](ext-l14-hydrogen-20261217.json).

## Measurement card

- **Truth and selection.** All 35 frozen L14 pages from *Fornander Collection of Hawaiian Antiquities and Folk-Lore, first series* (Bishop Museum Press, Honolulu, 1916–1917; Internet Archive scan, Project Gutenberg #72686 / Distributed Proofreaders public-domain transcription). All 35 cached scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: c64d1bf376ac1a16d22aeb5c843b149e56efcd1e3d1bd46a48d2a16b961936e4`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 35 pages, using the exact `L14_PROMPT` from [`n7_sol.py`](../../scripts/segbench/corpus/n7_sol.py) (`prompt_sha256: 402c591a776cba89a22b292421035840dbf180a7e9c5cc1c8d0641b550d1a496`) and the shared `KIND` / `TABLE` / `TEXT` parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to public Project Gutenberg transcriptions is unknown.
- **Collection and spend.** 35 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 19.3s (sum of request times 690.5s; 34-page batch elapsed 302.8s after the 19.4s pilot), 71,570 output tokens. Weekly quota remaining moved from 88.90% to 89.38% (rolling-window recovery during run) and five-hour remaining from 91.16% to 90.20% (−0.96 pp) across 15 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-L14/`.
