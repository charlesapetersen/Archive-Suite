# Gemini 4 Hydrogen Low on 1919 Sahidic Coptic book print

December 17, 2026 PT · N26 · The Martyrdom of Saint Helias (Sobhy edition, 1919)

Gemini 4 Hydrogen Low returned Coptic transcriptions on all **40/40** frozen N26 pages from Georgy Sobhy's 1919 printed edition of *The Martyrdom of Saint Helias* (University of Toronto scan via Internet Archive, paired with Coptic Scriptorium scholarly references), scoring **79.89% strict NES** (95% CI **75.93%–82.40%**, median **81.87%**), **31.31% strict word F1** (95% CI **28.35%–34.12%**, median **32.27%**), and **20.93% CER**, using `$0` API spend, `0` Colab compute units, and zero Mac-heavy-lock acquisitions. Total character length tracked the scholarly reference closely (**21,014** non-whitespace characters read vs. **21,920** reference characters, **95.87%**), with **0** content-safety refusals and **7** `[illegible]` markers across **5** pages.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures whitespace-delimited token overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Answered NES | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| GPT-6.2 Sol (Codex subscription) | 40/40 | **83.07%** | **83.07%** | **36.20%** | — |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | 79.89% (75.93%–82.40%) | 79.89% | 31.31% (28.35%–34.12%) | 20.93% |

## Prompt-matched comparison vs. GPT-6.2 Sol and error profile

> **Prompt-matched comparison.** Both Gemini 4 Hydrogen Low and GPT-6.2 Sol Low used the exact same `N26_PROMPT` from `ArchiveProcessor/scripts/segbench/corpus/n7_sol.py` (`prompt_sha256: f64b1cf2…`) and the shared `KIND` / `TABLE` / `TEXT` parser (`ocr_truth.parse_draft`) on identical verified PNG scans and frozen references.

Paired page-for-page against the committed per-page GPT-6.2 Sol scores in [`ext-n26-gpt-6.2-sol.json`](ext-n26-gpt-6.2-sol.json) (`n = 40`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.830654659921` NES and `0.362038093735` word F1 within `1e-12`):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **−3.17 pp** (95% CI **−6.64 to −1.06 pp**, two-sided `p < 0.0001`; Hydrogen higher on **9/40** pages, lower on **31/40**, tied on **0/40**). **27/40** pages reached **80% strict NES** (**7/40 ≥ 85%**, peak `p040` at **88.22% NES** / **43.18% word F1** vs. Sol **89.05% NES**; `p056` at **87.18% NES** vs. Sol **86.20% NES**). GPT-6.2 Sol retains `best_cloud` on `N26`, though Hydrogen ran ~3.3× faster per page (median **18.9s** vs. Sol **62.4s**).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **−4.89 pp** (95% CI **−6.90 to −3.00 pp**, two-sided `p < 0.0001`; Hydrogen higher on **8/40** pages, lower on **32/40**, tied on **0/40**).
- **Single-page homograph block-drift outlier (`p043`):** On **39/40** pages, Hydrogen emitted proper Coptic Unicode (`U+2C80–U+2CFF`) and averaged **81.58% strict NES** (vs. Sol **83.22%** on those 39 pages, a **−1.64 pp** gap). On `p043` alone, Hydrogen drifted completely out of the Coptic block (**0** `U+2C80–U+2CFF` characters) into all-caps mixed Greek-block (`U+0370–U+03FF`, **240** chars) and Cyrillic-block (`U+0400–U+04FF`, **203** chars) homographs plus **35** Coptic-in-Greek (`U+03E2–U+03EF`) characters, crashing `p043` to **14.09% strict NES** / **0.00% word F1** (vs. Sol **77.23% NES**) and pulling the 40-page mean down by **1.69 pp**. A simple post-OCR Unicode-block check catches this failure mode immediately.
- **Supralinear marks and orthographic spacing:** Case-folding adds **+0.25 pp** (**80.14% NES**) and whitespace-ignoring adds **+1.08 pp** (**80.97% NES**), whereas stripping combining supralinear strokes, overlines, and diaereses adds **+8.13 pp** (**88.02% NES** across all 40 pages; **89.92%** excluding `p043`, and **90.83% / 93.06%** with both diacritics and whitespace ignored) — closely mirroring Hydrogen's `+6.95 pp` supralinear-stroke gap on 11th-century Coptic parchment (`N50`). [Aggregate data](ext-n26-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 1** (`external-human-verified`): Coptic Scriptorium scholarly transcription (`helias_martyrdom_part1..5.tt`, CC BY 4.0) paired with the public-domain 1919 University of Toronto scan via Internet Archive, with zero LLM authoring or amendment.
- **Truth and selection.** All 40 frozen N26 book pages (`coptic-scriptorium`, `publish_image: false`). Reconstructed via [`n26_coptic_print.py`](../../scripts/segbench/corpus/n26_coptic_print.py) (`--frozen`) from the pinned PDF (`d9e3a7da…`) and five pinned TreeTagger files (`6c2acf0e…`), verified byte-for-byte against [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 9991a6c300d26a2f5ceb76ad661a808d98ad2c2cb0f3af4b27d58c9926fe8072`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using exact `N26_PROMPT` from `n7_sol.py` (`prompt_sha256: f64b1cf22c259803a524d35efce7b65e52fdefd9829d63a5dd63f504bd143c92`) and `ocr_truth.parse_draft`.
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). The 95% intervals and paired differences use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured (single pass per page). Model training exposure to public Coptic Scriptorium texts is unknown.
- **Collection and spend.** 40 OCR requests across 3 workers (1-page pilot `p003` 18.8s + 39-page batch in 305.6s elapsed; 40/40 attempt 1, 0 transport retries, 0 image-read retries, median 18.9s/page, sum 774.1s, 103,599 output tokens; weekly quota 83.18% → 82.77%, 5h quota 92.09% → 91.93% across 16 checks). `$0` API spend, `0` Colab CU, `0` Mac heavy-lock acquisitions.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N26/`.
