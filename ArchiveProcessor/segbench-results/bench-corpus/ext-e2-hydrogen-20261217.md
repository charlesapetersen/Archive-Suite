# Gemini 4 Hydrogen Low on 1790–1820 US letterpress ephemera

December 17, 2026 PT · E2 · United States (1790–1820)

Gemini 4 Hydrogen Low returned parseable Latin-script English text on all **39/39** frozen E2 pages (Library of Congress Printed Ephemera Collection, 1790–1820 broadsides, notices, circulars, and reports), scoring **98.81% strict NES** (95% CI 98.40%–99.17%, median **99.13%**) and **99.19% word F1** (95% CI 98.80%–99.51%), with **1.20% CER**. Every single page scored **≥ 95.36% strict NES** (**30/39 ≥ 98%**, **21/39 ≥ 99%**, **3/39** at exact **100.00%**), using $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 39/39 | **98.81%** (98.40%–99.17%) | **99.19%** (98.80%–99.51%) | 1.20% |
| GPT-6.2 Sol (Codex subscription) | 39/39 | **98.12%** | **99.48%** | — |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 38/39 | 90.69% | 89.44% | — |

## Matched comparison vs GPT-6.2 Sol and error profile

Paired page-for-page against the committed per-page GPT-6.2 Sol (Codex subscription) scores on all 39 pages using the exact same `E2_PROMPT` (`n = 39`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.981191916838` NES and `0.994849111357` word F1 within `1e-12`):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **+0.69 pp** (95% CI −0.33 to +2.53 pp, `p = 0.97`; Hydrogen higher on 14/39 pages, lower on 17/39, tied on 8/39). Hydrogen's higher mean is driven by avoiding Sol's single layout-order collapse on `rbpe-1140020a-001` (both models reached **100.00% word F1** and **637/637** non-whitespace chars, but Sol reordered blocks to **61.46% strict NES** while Hydrogen kept the reading order at **95.36% strict NES**, +33.90 pp). Excluding that single outlier (`n = 38`), Hydrogen is within **−0.19 pp** of Sol (median **99.13%** vs Sol **99.42%**; ≥ 99% on **21/39** vs Sol **25/39**; exact **100.00%** on **3/39** vs Sol **4/39**; floor **95.36%** vs Sol **61.46%**).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **−0.30 pp** (95% CI −0.57 to −0.09 pp, `p = 0.0006`; Hydrogen higher on 2/39, lower on 16/39, tied on 21/39).
- **Cloud vs local gap:** Hydrogen widens the cloud lead over local **PaddleOCR-VL 1.6** (90.69% NES / 89.44% word F1, 38/39 with text) to **+8.12 pp strict NES** and **+9.75 pp word F1**, reflecting the layout diversity of 18th/19th-century printed ephemera (multi-column broadsides, notices, and tables).
- **Error breakdown:** Across all 39 pages (`116,068` output vs `114,639` reference non-whitespace chars, +1.25%), **490 of 1,559 (31.4%)** strict grapheme edits were pure letter-case differences (display-type / small-caps headings), lifting case-insensitive mean NES to **99.27%** (**5/39** exact 100.00% match). Word-level diffs across all 39 pages totaled **170** spans: 58 single-char substitutions, 43 multi-char/other, 34 split/merge, 22 pure insertions, and 13 pure deletions. The lowest Hydrogen word F1 page was `rbpe-11200300-001` (97.17% NES / 95.51% word F1, `9,201` output vs `7,982` reference chars, a dense broadside).

## Method & provenance

- **Manifest:** `manifest-ext-v1.jsonl` (`stratum == "E2"`, 39 pages, `selected_manifest_sha256: 4e4390ce5f7dc7b6f0778be59241c4706e792e4d96b43ba664f5ff54730b9084`). All 39 cached scan and reference files in `clean-print-b1/E2/pages/` matched their frozen SHA-256 digests byte-for-byte.
- **Collection:** Exact `gemini-4-hydrogen-low` via `ops/autonomous/bin/agy` (`--sandbox --mode auto --disable-slash-commands --output-format stream-json`), using the identical `E2_PROMPT` from `ArchiveProcessor/scripts/segbench/corpus/n7_sol.py` (`prompt_sha256: 19a7245a73e3db591bec9b94f8425538ccb4bc24d62ec8cc93910ba92ffb4792`). Every receipt verified `init.model == "gemini-4-hydrogen-low"`, `result.status == "SUCCESS"`, and exactly 1 `read_file` call on the staged page image.
- **Throughput & quota:** 39/39 completed on attempt 1 (0 transport retries, 0 image-read retries); median **16.6s/page**, **84,253** output tokens; Gemini subscription weekly remaining 89.28% → 88.68%, five-hour remaining 89.78% → 89.80% across 16 checks.
- **Aggregate data:** [ext-e2-hydrogen-20261217.json](ext-e2-hydrogen-20261217.json) (no scans, reference text, or raw replies in git).
