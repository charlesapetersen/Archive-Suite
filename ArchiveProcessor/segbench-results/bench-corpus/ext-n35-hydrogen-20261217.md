# Gemini 4 Hydrogen Low on late 10th–early 11th-century Old Church Slavonic parchment manuscript

December 17, 2026 PT · N35 · Codex Suprasliensis (Ljubljana, NUK Cod. Kop. 2, late 10th–early 11th century)

Gemini 4 Hydrogen Low returned early Cyrillic Old Church Slavonic transcriptions on all **40/40** frozen N35 parchment folio sides from the *Codex Suprasliensis* (Ljubljana, Cod. Kop. 2; late 10th–early 11th century uncial manuscript), scoring **88.05% strict NES** (95% CI **86.61%–89.37%**, median **88.60%**), **62.35% strict word F1** (95% CI **59.78%–64.98%**, median **62.30%**), and **12.07% CER**, using `$0` API spend, `0` Colab compute units, and zero Mac-heavy-lock acquisitions. Total character length matched the scholarly reference closely (**34,008** non-whitespace characters read vs. **33,851** reference characters, **100.46%**), with **0** content-safety refusals and **1** `[illegible]` marker on 1 page.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures whitespace-delimited token overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Answered NES | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **88.05%** (86.61%–89.37%) | **88.05%** | **62.35%** (59.78%–64.98%) | 12.07% |
| GPT-6.2 Sol (Codex subscription) | 40/40 | 76.24% | 76.24% | 47.63% | — |

## Prompt-matched comparison vs. GPT-6.2 Sol and error profile

> **Prompt-matched comparison.** Both Gemini 4 Hydrogen Low and GPT-6.2 Sol Low used the exact same `N35_PROMPT` from `ArchiveProcessor/scripts/segbench/corpus/n7_sol.py` (`prompt_sha256: c6277eb0…`) and the shared `KIND` / `TABLE` / `TEXT` parser (`ocr_truth.parse_draft`) on identical verified PNG scans and frozen references.

Paired page-for-page against the committed per-page GPT-6.2 Sol scores in [`ext-n35-gpt-6.2-sol.json`](ext-n35-gpt-6.2-sol.json) (`n = 40`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.762422068366` NES and `0.476277124123` word F1 within `1e-12`):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **+11.81 pp** (95% CI **+9.93 to +13.99 pp**, two-sided `p < 0.0001`; **Hydrogen higher on all 40/40 pages**, lower on **0/40**, tied on **0/40**). **39/40** pages exceeded **80% strict NES** (**30/40 ≥ 85%**, **15/40 ≥ 90%**, range **69.99%–93.99%**; peak `f062r` at **93.99% NES** / **75.27% word F1** vs. Sol **86.88% NES**, and `f071r` at **93.78% NES** / **75.62% word F1** vs. Sol **85.85% NES**). On the hardest folio (`f038r`), where Sol dropped to **30.85% NES**, Hydrogen held **69.99% NES** / **49.02% word F1** (**+39.14 pp**).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **+14.73 pp** (95% CI **+12.46 to +17.04 pp**, two-sided `p < 0.0001`; Hydrogen higher on **38/40** pages, lower on **2/40**, tied on **0/40**).
- **Early Cyrillic orthography and *scriptio continua* segmentation:** Case-folding adds **0.00 pp** (**88.05% NES**; both reference and output are lowercase as instructed), diacritic stripping adds **+0.02 pp** (**88.06% NES**), and folding early Cyrillic glyph variants (`ꙁ→з`, `ꙋ→оу`, `ꙗ→я`, `ѥ→е`, `і→и`, `ѡ→о`, `ѕ→з`) recovers only **+0.66 pp** (**88.70% NES**), confirming Hydrogen faithfully emits the requested early Cyrillic Unicode inventory (`ѣ`, `ѧ`, `ѩ`, `ѫ`, `ѭ`, `ꙗ`, `ꙑ`, `ꙁ`, `ѥ`, `і`, `ѵ`, `оу`/`ꙋ`) rather than modernizing. The **25.70 pp** gap between strict NES (**88.05%**) and strict word F1 (**62.35%**) reflects editorial word-boundary placement on continuous uncial parchment (*scriptio continua* with no interword spaces). [Aggregate data](ext-n35-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 1** (`external-human-verified`): scholarly transcription from the Corpus Cyrillo-Methodianum Helsingiense (CCMH, CC BY 1.0) paired with the public-domain National and University Library of Slovenia scan via Wikimedia Commons, with zero LLM authoring or amendment.
- **Truth and selection.** All 40 frozen N35 parchment folio sides (`codex-suprasliensis`, `publish_image: false`). Reconstructed via [`n35_suprasliensis.py`](../../scripts/segbench/corpus/n35_suprasliensis.py) from the pinned PDF (`3a1804ab…`) and CCMH reference (`845fe64f…`), verified byte-for-byte against [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 6a4ed79fa06ffa7f4e0a7132cc8d96a7d137d54db11270bffbb8b52615a14157`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using exact `N35_PROMPT` from `n7_sol.py` (`prompt_sha256: c6277eb0c546b30703bfc3f41d2455f0d2e030f3c2a64fa89ec59ccc3a83b4dc`) and `ocr_truth.parse_draft`.
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). The 95% intervals and paired differences use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured (single pass per page). Model training exposure to public CCMH transcriptions is unknown.
- **Collection and spend.** 40 OCR requests across 3 workers (1-page pilot `f001v` 20.4s + 39-page batch in 318.9s elapsed; 40/40 attempt 1, 0 transport retries, 0 image-read retries, median 19.5s/page, sum 793.0s, 90,440 output tokens; weekly quota 83.30% → 83.22%, 5h quota 92.55% → 92.24% across 16 checks). `$0` API spend, `0` Colab CU, `0` Mac heavy-lock acquisitions.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N35/`.
