# Gemini 4 Hydrogen Low on seventeenth-century English administrative letterpress

December 17, 2026 PT · E1 · Four London trade pamphlets and a municipal broadside (1651–1698)

Gemini 4 Hydrogen Low returned clean Early Modern English transcriptions on all **40/40** frozen E1 pages (five London imprints from 1651 to 1698, Internet Archive microfilm paired with CC0 EEBO-TCP keyboarded references), scoring **99.73% strict NES** (95% CI **99.63%–99.81%**, median **99.84%**), **99.18% strict word F1** (95% CI **98.80%–99.49%**, median **99.50%**), and **0.27% CER**, using `$0` API spend, `0` Colab compute units, and zero Mac-heavy-lock acquisitions. Total non-whitespace character count matched the reference nearly identically (**76,987** read vs. **76,978** reference, **100.01%**), with **0** content-safety refusals and **0** `[illegible]` markers.

Normalized edit similarity (NES) measures character accuracy in sequence while keeping literal long `ſ`, `s`, and `f` distinct (`extension-v1`). Word F1 measures whitespace-delimited token overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Answered NES | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: | ---: |
| GPT-6.2 Sol (Codex subscription) | 40/40 | **99.85%** (99.79%–99.90%) | **99.85%** | **99.58%** | — |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | 99.73% (99.63%–99.81%) | 99.73% | 99.18% (98.80%–99.49%) | 0.27% |

## Prompt-matched comparison vs. GPT-6.2 Sol and error profile

> **Prompt-matched comparison.** Both Gemini 4 Hydrogen Low and GPT-6.2 Sol Low used the exact same `E1_PROMPT` from `ArchiveProcessor/scripts/segbench/corpus/n7_sol.py` (`prompt_sha256: af51f54a…`) and the shared `KIND` / `TABLE` / `TEXT` parser (`ocr_truth.parse_draft`) on identical verified 1,800-px JPEG scans and frozen EEBO-TCP references.

Paired page-for-page against the committed per-page GPT-6.2 Sol scores in [`ext-e1-gpt-6.2-sol.json`](ext-e1-gpt-6.2-sol.json) (`n = 40`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.998459380437` NES and `0.995837039909` word F1 within `1e-12`):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **−0.12 pp** (95% CI **−0.21 to −0.04 pp**, two-sided `p = 0.0004`; Hydrogen higher on **9/40** pages, lower on **20/40**, tied on **11/40**). Both cloud readers are near-ceiling: **39/40** Hydrogen pages reached **≥ 99% strict NES** (**40/40 ≥ 98%**, range **98.61%–100.00%**, with **3** exact **100.00%** pages: `a28355-pdf042`, `a55526-pdf009`, `a95508-pdf003`). GPT-6.2 Sol retains `best_cloud` on `E1` by **0.12 pp** and ran ~2× faster per page (median **12.9s** vs. Hydrogen **26.4s**).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **−0.40 pp** (95% CI **−0.77 to −0.12 pp**, two-sided `p = 0.0002`; Hydrogen higher on **5/40**, lower on **16/40**, tied on **19/40**; **39/40 ≥ 95%**, **40/40 ≥ 90%**). Most of the word-F1 gap came from word-boundary / line-wrap joins in Potter's *Humble Proposalls* (`98.31%` WF1 vs. Sol `99.41%`, notably `a55526-pdf017` at `99.29%` NES / `94.62%` WF1 with only 11 fewer characters than reference).
- **Long `ſ` and casing fidelity:** Hydrogen emitted **2,463** literal `ſ` characters against **2,469** in the reference (**99.76%**). Folding `ſ → s` adds only **+0.001 pp** (**99.7276%** vs. **99.7267%** strict NES), and case-folding adds only **+0.002 pp** (**99.7289%**), confirming virtually zero long-`ſ`/modern-`s`/`f` confusion.
- **By imprint:** Bland, *Trade Revived* (1659, 18p) **99.81% NES** / **99.42% WF1** (Sol `99.88%` / `99.61%`); London Commissioners for Sewers and Pavements (1671, 1p) **99.59% NES** / **98.98% WF1** (Sol `99.53%` / `98.98%`); Potter, *Humble Proposalls* (1651, 11p) **99.66% NES** / **98.31% WF1** (Sol `99.88%` / `99.41%`); *Reasons of the Decay of the Clothing-Trade* (1691, 7p) **99.56% NES** / **99.61% WF1** (Sol `99.69%` / `99.70%`); D. T., *Considerations on the Trade of Africa* (1698, 3p) **99.94% NES** / **100.00% WF1** (Sol `99.98%` / `100.00%`). [Aggregate data](ext-e1-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 1** (`external-human-verified`): EEBO-TCP independently keyboarded CC0 references paired with public-domain Internet Archive microfilm scans, with zero LLM authoring or amendment.
- **Truth and selection.** All 40 frozen E1 pages (`ia-eebo-tcp-trade`, `publish_image: false`). Reconstructed via [`e1_trade_print.py`](../../scripts/segbench/corpus/e1_trade_print.py) from the five pinned IA PDFs and five pinned EEBO-TCP XML revisions, verified byte-for-byte against [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 2d33192820effc4a51d7906eceb8ad5b5a3af67fb9fa004258741299cbe29295`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using exact `E1_PROMPT` from `n7_sol.py` (`prompt_sha256: af51f54a3a6a4a3f1a5a9551b5ec3a7de2eb11147524b021d34e30d88ce2b102`) and `ocr_truth.parse_draft`.
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights; `ſ`, `s`, and `f` kept distinct). The 95% intervals and paired differences use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured (single pass per page). Model training exposure to public EEBO-TCP texts is unknown.
- **Collection and spend.** 46 OCR requests across 3 workers (1-page pilot `a28355-pdf024` 20.2s + 39-page batch in 1016.1s elapsed; 37/40 attempt 1, 3 pages recovered on attempt 3 after transient rate-limit retries, 6 transport retries, 0 image-read retries, median 26.4s/page, sum 1,301.2s, 66,599 output tokens; weekly quota 82.43% → 82.33%, 5h quota 89.69% → 89.00% across 22 checks). `$0` API spend, `0` Colab CU, `0` Mac heavy-lock acquisitions.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-E1/`.
