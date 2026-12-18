# Gemini 4 Hydrogen Low on the 1870 Bambarre field diary

December 17, 2026 PT · L19 · David Livingstone, 1870 Field Diary, NLS MS. 10703, fols. 3–23 (Bambarre / Kabambare, DR Congo)

Gemini 4 Hydrogen Low returned clean English manuscript transcriptions on all **40/40** frozen L19 pages (David Livingstone’s 1870 Bambarre field diary written in ink over older printed newspaper/book scrap paper, paired with Livingstone Online’s scholarly TEI edition), scoring **75.03% strict NES** (95% CI **69.96%–80.20%**, median **76.94%**), **79.83% strict word F1** (95% CI **75.82%–83.84%**, median **81.99%**), and **25.38% CER**, using `$0` API spend, `0` Colab compute units, and zero Mac-heavy-lock acquisitions. Total non-whitespace character count was **25,577** read vs. **27,209** reference (**94.00%**), with **0** content-safety refusals and **313** `[illegible]` markers across **30/40** pages (vs. **3** in the reference and **357** for GPT-6.2 Sol).

Normalized edit similarity (NES) measures character accuracy in sequence under `extension-v1`. Word F1 measures whitespace-delimited token overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Answered NES | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **75.03%** (69.96%–80.20%) | **75.03%** | **79.83%** (75.82%–83.84%) | **25.38%** |
| GPT-6.2 Sol (Codex subscription) | 40/40 | 65.54% (61.43%–69.70%) | 65.54% | 71.43% (67.86%–74.84%) | — |

## Prompt-matched comparison vs. GPT-6.2 Sol and error profile

> **Prompt-matched comparison.** Both Gemini 4 Hydrogen Low and GPT-6.2 Sol Low used the exact same `L19_PROMPT` from `ArchiveProcessor/scripts/segbench/corpus/n7_sol.py` (`prompt_sha256: d13e85c2…`) and the `TEXT:` transcription parser on identical verified JPEG scans and frozen Livingstone Online TEI references.

Paired page-for-page against the committed per-page GPT-6.2 Sol scores in [`ext-l19-gpt-6.2-sol.json`](ext-l19-gpt-6.2-sol.json) (`n = 40`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.655359834236` NES and `0.714257066875` word F1 within `1e-12`):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **+9.49 pp** (95% CI **+6.88 to +12.29 pp**, two-sided `p < 0.0001`; Hydrogen higher on **37/40** pages, lower on **3/40**, tied on **0/40**). **10/40** Hydrogen pages reached **≥ 90% strict NES**, **19/40 ≥ 80%**, **24/40 ≥ 70%**, and **37/40 ≥ 50%** (range **47.15%–97.14%**; worst page `LVI` / `liv_000205_0037` at **47.15%** vs. Sol `34.10%`; best page `LX` / `liv_000205_0041` at **97.14%** vs. Sol `57.27%`). Gemini 4 Hydrogen Low takes `best_cloud` on `L19` by **+9.49 pp**.
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **+8.40 pp** (95% CI **+6.38 to +10.51 pp**, two-sided `p < 0.0001`; Hydrogen higher on **36/40**, lower on **4/40**, tied on **0/40**; **23/40 ≥ 80%**, **28/40 ≥ 70%**, range **53.33%–97.53%**). Case-folding adds only **+0.30 pp** (**75.33%** vs. **75.03%** strict NES).
- **Resolution stability across the two flipbook PDFs:** On the 34 higher-resolution flipbook pages (`liv_000205_0001-0036_flipbook.pdf`, `1800×1187`), Hydrogen scored **74.98% strict NES** / **80.35% word F1** vs. Sol **67.61%** / **73.38%** (**+7.37 pp NES**). On the 6 lower-resolution flipbook pages (`liv_000205_0037-liv_000207_0006_flipbook.pdf`, `1500×975`), Hydrogen held steady at **75.30% strict NES** / **76.89% word F1** while Sol dropped to **53.78%** / **60.37%** (**+21.52 pp NES**). [Aggregate data](ext-l19-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 1** (`external-human-verified`): Livingstone Online’s independently prepared scholarly TEI edition paired with National Library of Scotland visible-light flipbook scans, with zero LLM authoring or amendment.
- **Truth and selection.** All 40 frozen L19 pages (`livingstone-bambarre-diary`, `publish_image: false`). Reconstructed via [`l19_livingstone_diary.py`](../../scripts/segbench/corpus/l19_livingstone_diary.py) from the pinned Livingstone Online flipbook PDF and TEI zip archives, verified byte-for-byte against [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 2000e9379e6a6b3697e96ba1539fad8a24218188f0f1405f94f231624dba52bf`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using exact `L19_PROMPT` from `n7_sol.py` (`prompt_sha256: d13e85c2fa8e8d5b81cbfba82b7ac1ec8e4b97328c10c9946d7b94067332d101`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). Two independent offline scoring passes produced byte-identical JSON. The 95% intervals and paired differences use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured (single pass per page). Model training exposure to Livingstone Online’s public edition is unknown.
- **Collection and spend.** 40 OCR requests across 3 workers (1-page pilot `liv_000205_0001` 22.7s + 39-page batch in 383.2s elapsed; **40/40 attempt 1**, `0` transport retries, `0` image-read retries, median `17.2s`/page, sum `958.1s`, `42,478` output tokens; weekly quota `82.22% → 81.94%`, 5h quota `88.63% → 88.34%` across 16 checks). `$0` API spend, `0` Colab CU, `0` Mac heavy-lock acquisitions.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-L19/`.
