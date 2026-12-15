# GPT-6.2 Sol on E10, Qing vertical Chinese woodblock print

**Historical result.** All 40 pages contribute to CHI-KNOW-PO’s public
training split. The active benchmark shows a coverage gap. Reproduction
uses the [original manifest and runner](https://github.com/charlesapetersen/Archive-Lab/tree/2407692d5).

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **83.03% normalized edit similarity (NES)** and **95.51%
word F1** on the 40 frozen pages. All 40 replies yielded text.

| Edition | Pages | NES | Word F1 |
| --- | ---: | ---: | ---: |
| *Erya yintu*, vols. 1–3 (1801) | 13 | 68.43% | 91.01% |
| *Bowu zhi* (1875) | 14 | 91.87% | 98.10% |
| *Beitang shuchao*, vol. 1 (1888) | 13 | 88.10% | 97.21% |
| **E10 overall** | **40** | **83.03%** | **95.51%** |

*Erya yintu* had the widest gap between character overlap and agreement with the
reference sequence. The gap matters when reading a continuous passage that
includes both large print and narrow commentary columns.

## Measurement card

- **Truth.** The references come from the published CHI-KNOW-PO PAGE XML
  transcriptions. They place main text regions first, then remaining annotated
  regions, and preserve the published line order within each region. The
  transcriptions are CC BY 4.0, and BULAC/BiNA marks the scans as public domain.
  Some visible folio marks have no reference annotation.
  [Source credits, rights and reconstruction](README.md#e10--qing-vertical-chinese-woodblock-print-18011888).
- **Selection.** The frozen draw covers 40 pages of 1801–1888 Classical Chinese
  woodblock print in Traditional Han, including interleaved commentary columns.
  The harness verified every scan and reference SHA-256 before collection.
  [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Exact `gpt-6.2-sol` at low effort through the signed-in Codex
  subscription received one frozen full-size JPEG per request and the shared
  panel prompt. The prompt asks for visible text in natural reading order.
  Differences from the reference's main-text-first convention and coverage
  can affect NES, which measures agreement in the normalized character sequence.
  The shared `extension-v1` scorer gives each page equal weight. Its word F1
  counts Han characters as individual tokens and measures overlap regardless
  of order. Part 7 counts 13,727 output characters without whitespace and 15,664
  reference characters with whitespace. The references contain 13,359
  characters with whitespace removed. E10 has one measured reader and no
  frozen search targets.
- **Noise and timing.** The 95% interval for mean NES was **79.15% to 86.61%**
  from 10,000 page bootstrap samples with seed 0. It reflects variation across
  these pages. Repeat-run variation and uncertainty across a broader draw
  of editions remain unmeasured. Collection took 291.1 seconds with up to four
  requests in flight. The median request took 20.65 seconds. Requests totaled
  14.1 minutes and 33,048 Codex-reported output tokens. The slice used $0 API
  spend, 0 Colab compute units and no Mac-heavy lock.
- **Scope and overlap.** This run scores flat text from the three editions.
  It leaves column geometry, local OCR and other Chinese document types
  unmeasured. All 40 pages contribute crops to the public CHI-KNOW-PO line-level
  training split. The freeze found no matching earlier benchmark scan or
  reference in its hash checks. Sol's training exposure is unknown.
  [E10 freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e10-qing-vertical-chinese-print-freeze--2026-12-13).

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E10
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E10
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E10/`.
A cache-only replay verified all 40 receipts against the model, effort, scan hash
and prompt hash. A second scoring pass reproduced the aggregate byte for byte.
[Aggregate and per-page metrics](ext-e10-gpt-6.2-sol.json).
