# Gemini 4 Hydrogen Low on 1870 Zanzibar Swahili print

December 17, 2026 PT · E17 · Zanzibar / London (1870)

Gemini 4 Hydrogen Low returned parseable Latin-script Swahili text on all **40/40** frozen E17 pages (*Swahili Tales, as Told by Natives of Zanzibar*, Edward Steere, 1870), scoring **99.54% strict NES** (95% CI 99.44%–99.63%, median **99.57%**) and **97.98% word F1** (95% CI 97.48%–98.44%), with **0.46% CER**. All **40/40** pages exceeded **98.9% strict NES** (**38/40 ≥ 99%**, **4/40 at 100.00%** exact match), using $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures word overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| GPT-6.2 Sol (Codex subscription) | 40/40 | **99.67%** | **98.87%** | — |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **99.54%** (99.44%–99.63%) | **97.98%** (97.48%–98.44%) | 0.46% |
| Xiaomi-OCR-0 (Colab T4) | 40/40 | 99.46% | 98.49% | — |
| PaddleOCR-VL-1.6 (Colab T4) | 40/40 | 97.33% | 94.71% | — |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | 40/40 | 97.32% | 94.65% | — |
| Apple Vision | 40/40 | 97.07% | 92.28% | — |

## Comparison vs GPT-6.2 Sol (different prompts) and error profile

> **Different prompts.** Hydrogen used the Swahili body-text prompt recorded in its collector (`prompt_sha256: 66d04221…`) while GPT-6.2 Sol used `n7_sol.py`'s `E17_PROMPT`; the paired difference below compares different prompts rather than a prompt-matched test.

Paired page-for-page against the committed per-page GPT-6.2 Sol (Codex subscription) scores on all 40 pages (`n = 40`, bootstrap seed 52, 10,000 samples; per-page Sol means verified to match committed `0.996719342215` NES and `0.988650087360` word F1 within `1e-12`):

- **Strict NES:** Hydrogen minus GPT-6.2 Sol = **−0.13 pp** (95% CI −0.24 to −0.02 pp, `p = 0.023`; Hydrogen higher on 12/40 pages, lower on 19/40, tied on 9/40). Hydrogen reached ≥ 99% strict NES on **38/40** pages (vs Sol **37/40**) and 100.00% on **4/40** (`p058`, `p118`, `p200`, `p282`; vs Sol 6/40). The lowest Hydrogen page was `p426` at **98.92% NES** (`p388` was 98.96% vs Sol 98.84%).
- **Word F1:** Hydrogen minus GPT-6.2 Sol = **−0.88 pp** (95% CI −1.38 to −0.42 pp, `p = 0.0014`; Hydrogen higher on 6/40, lower on 18/40, tied on 16/40).
- **Error breakdown:** Across all 40 pages (`45,039` output characters vs `44,954` reference characters, `+0.19%`), there were **104** total word-level difference spans: **88/104 (84.6%)** were pure word split/merge differences with identical joined character sequences (chiefly line-break hyphenation preserved as printed versus joined in Wikisource), **3** were case-only differences, **10** were single-character substitutions, and **0** were pure insertions or deletions.

Both frontier cloud readers (**99.67%** Sol, **99.54%** Hydrogen) and the strongest open reader (**99.46%** Xiaomi-OCR-0) sit at the transcription ceiling on clean 19th-century Latin-script Swahili letterpress, with Hydrogen’s remaining error almost entirely hyphenation/word-boundary formatting rather than character misreads. [Aggregate data](ext-e17-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): all 40 E17 Swahili Wikisource revisions are single-proofreader Proofread (level 3), not Validated (level 4).
- **Truth and selection.** All 40 frozen E17 pages from Edward Steere’s *Swahili Tales, as Told by Natives of Zanzibar* (London, 1870; National Library of Scotland mirror of the Internet Archive scan, Wikisource CC BY-SA 4.0 transcriptions). All 40 cached scan and reference files matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 70338c694ded5a2ae3ffa3506e367a7a0317957d00ae533350a36175d22db3fe`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using the Swahili body-text prompt recorded in the collector (`prompt_sha256: 66d042214e6174a213a669c0d0dcd9daba9e2d7dcdfd834a0d6a039fc42406c2`) and the shared `KIND` / `TABLE` / `TEXT` parser (`ocr_truth.parse_draft`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights, historical letter forms retained). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to public Wikisource transcriptions is unknown.
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 14.3s (sum of request times 559.7s; 39-page batch elapsed 227.5s after the 14.4s pilot), 49,331 output tokens. Weekly quota remaining moved from 89.11% to 89.02% (−0.09 pp) and five-hour remaining from 91.99% to 91.65% (−0.34 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-E17/`.
