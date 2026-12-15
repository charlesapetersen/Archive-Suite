# GPT-6.2 Sol on N27, the Popol Wuj manuscript

**Historical result.** The 40 *Popol Wuj* pages are retired from the active extension. Multiple editions and a complete searchable transcription of this witness raise recall risk. [Retirement and candidate checks](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

Measured 2026-12-14 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **89.64% normalized edit similarity (NES)** and **68.45%
word F1** across 40 bilingual manuscript pages, with text on **40/40**.
The page-level 95% bootstrap interval for mean NES was **89.23% to 90.05%**.

## Measurement card

- **Truth.** The reference reads each folio’s K’iche’ column followed by its
  historical Spanish column. It preserves the published transcription’s
  spellings and abbreviations and omits marginalia, cancelled text, and
  editorial expansions. The original folio images come from Newberry
  Library Ayer MS 1515. The TEI transcription is from the pinned Multepal
  edition. [Rights and reconstruction](README.md#n27--popol-wuj-colonial-manuscript-c-17011703).
- **Selection.** Twenty rectos and twenty versos from the same colonial copy,
  dated c. 1701–1703. The runner verified every image and reference SHA-256
  before collection. [Frozen manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d52935849c42ccc5ddfe2295eceb79d5d/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort through the signed-in
  Codex subscription received the original JPEG and the shared OCR panel
  prompt. `extension-v1` measures agreement with the normalized reference
  sequence and gives each page equal weight. Word F1 measures word overlap
  regardless of order. Both metrics combine the two columns and cover
  full-page text without measuring text location. Part 7 counts
  102,303 output characters without whitespace and
  124,418 reference characters with whitespace.
- **Noise and timing.** The interval uses 10,000 resamples of the 40 pages
  with seed 0. It describes variation across those folios. Variation across
  repeat runs and across manuscripts remains unmeasured. Collection took
  294.2 seconds with up to four requests in flight. The median request took
  25.84 seconds. Requests totaled 17.3 minutes
  and 45,290 Codex-reported output tokens. API spend was $0,
  Colab compute use was 0 CU, and the run used no Mac-heavy lock.
- **Overlap.** The manuscript and the paired transcription are publicly
  available. Training exposure for this reader is unknown. The freeze audit
  checks earlier benchmark pairs and the pinned CHURRO-DS release and records
  its image coverage. [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n27-popol-wuj-manuscript-freeze--2026-12-14).

Check out the original manifest revision `2407692d5` to verify the cached receipts and reproduce the score with the signed-in runner
and the project’s scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N27
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N27
python3 ArchiveOCRBench/build.py
```
