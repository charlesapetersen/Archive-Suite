# Gemini 4 Hydrogen Low on Balinese palm-leaf manuscript pages

December 17, 2026 PT · N37 · Bali, Indonesia, c. 1991

Gemini 4 Hydrogen Low returned pure Unicode Balinese script (*Aksara Bali*) on all **40/40** frozen N37 palm-leaf photographs (*Gaguritan Balangtamak*, two leaf sides per photograph), scoring **5.13% strict NES** (95% CI 4.70%–5.54%, median 5.37%), **0.00% word F1**, and **94.92% CER**. Paired page-for-page against **GPT-6.2 Sol Low** (**0.24% NES**, 0/40 Balinese pages, 214 `[illegible]` markers) — **different prompts** (`af51c63b…` for Hydrogen vs `n7_sol.py`'s `N37_PROMPT` for Sol) — Hydrogen scored **+4.89 pp** higher on strict NES (95% CI +4.46 to +5.31 pp, `p = 0.0001`, higher on 40/40 pages), yet **both** frontier cloud readers fail completely on Balinese *lontar* manuscripts — in opposite failure modes: Sol abstained with `[illegible]`, whereas Hydrogen emitted full-length Balinese script (**30,968** non-whitespace characters vs **35,437** in the frozen references, **0** Latin characters, **0** `[illegible]` markers) that was largely hallucinated. The Antigravity subscription run used $0 API spend, 0 Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) under `extension-v1` aligns Unicode grapheme clusters in sequence; whitespace-stripped grapheme NES is virtually identical (**5.12%**), and space-delimited word F1 is uninformative (**0.00%**) on continuous unspaced Balinese *lontar* text. Because Balinese *aksara* stacks multi-codepoint conjuncts (*gantungan*/*gempelan* via *adeg-adeg* `U+1B44`) and vowel signs inside single grapheme clusters, a single wrong diacritic or subjoined consonant invalidates the whole cluster. As a diagnostic, scoring raw NFC codepoints without whitespace raises NES to **21.40%**, and restricting strictly to base consonants (`U+1B05–U+1B33`) yields **22.70% NES** — still near alphabet-frequency chance on a ~33-letter inventory, confirming genuine glyph misreading rather than a Unicode normalization artifact. Strict NES ranged from **1.38%** (`p018`) and **2.68%** (`p050`) up to **8.73%** (`p040`) and **7.14%** (`p042`). Neither cloud reader is usable for draft transcription or keyword search on Balinese palm-leaf manuscripts; plan for human paleographic reading.

| Reader | With text | Target-script pages | Strict NES (95% interval) | Whitespace-stripped NES | Word F1 | CER |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | 40/40 | 5.13% (4.70%–5.54%) | 5.12% | 0.00% | 94.92% |
| GPT-6.2 Sol (Low, Codex subscription) | 40/40 | 0/40 | 0.24% (0.23%–0.24%) | 0.00% | 0.00% | — |

| Diagnostic (Gemini 4 Hydrogen Low, 40 pages) | Mean NES |
| --- | ---: |
| Strict `extension-v1` grapheme NES | 5.13% |
| Whitespace-stripped grapheme NES | 5.12% |
| Codepoint-level (NFC, whitespace-stripped) NES | 21.40% |
| Base-consonant-only (`U+1B05–U+1B33`) NES | 22.70% |

[Aggregate data](ext-n37-hydrogen-20261217.json) · [GPT-6.2 Sol comparator](ext-n37-gpt-6.2-sol.md).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): N37 uses Balinese Wikisource proofread revisions (level 3/4 accepted; not restricted to level-4 Validated).
- **Truth and selection.** All 40 frozen N37 interior photographs (PDF pages 3–69) of *Gaguritan Balangtamak* (Documentation Center of the Bali Provincial Culture Office, Dokbud Bali G/II/11/DOKBUD, c. 1991; Wikimedia Commons public-domain scan; Balinese Wikisource proofread native-script transcriptions CC BY-SA 4.0 at pinned revisions). All 40 cached PNG/TXT pairs in `W52.bench-lang-script-expand-recon-N37_NoBackup/stage/pages/` matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 480ec4921a3a4490f35db3f9c60919209b0d214f34b0337ac2d84d4453a0723a`). [Rights and reconstruction](README.md#n37--balinese-palm-leaf-manuscript).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged PNG for each of the 40 pages, using a self-contained Balinese *lontar* prompt matching the N37 manifest convention verbatim (`prompt_sha256: af51c63ba85ab772f77e95e846a4da421670482ff28db519d5a1a54aa7c753a1`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). The 95% intervals and paired sign-flip permutation p-value use 10,000 samples with seed 52. Repeat-run variability remains unmeasured.
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 27.25s (sum of request times 1,069.6s; 39-page batch elapsed 429.6s after the 22.1s pilot), 186,370 output tokens. Weekly quota remaining moved from 88.36% to 88.27% (−0.09 pp) and five-hour remaining moved from 87.54% to 87.19% (−0.35 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N37/`.
