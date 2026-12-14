# GPT-6.2 Sol on E2, English letterpress from 1792 and 1818

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol returned text on all 40 pages and scored **98.14% normalized edit
similarity (NES)** and **94.59% word F1**.

| Edition | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| Mary Wollstonecraft, *A Vindication of the Rights of Woman* (Boston, 1792) | 20 / 20 | 97.25% | 92.79% |
| Mary Wollstonecraft Shelley, *Frankenstein* (London, 1818, first edition, vol. 1) | 20 / 20 | 99.03% | 96.38% |
| All E2 | **40 / 40** | **98.14%** | **94.59%** |

## Measurement card

- **Truth.** The frozen reference uses validated English Wikisource
  transcriptions pinned to the revisions for these facsimiles. It follows the
  printed spelling and includes running heads, page numbers, catchwords,
  signatures and printed notes. The freeze restores several visible note marks
  and signatures and documents a source discrepancy on Wollstonecraft p. 102.
  The scans are public domain and the English Wikisource contributors' text is
  CC BY-SA 4.0.
  [E2 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#e2-english-letterpress-freeze--2026-12-13).
- **Selection.** The frozen draw contains four five-page groups from each of
  two editions. The runner verified all 40 scan hashes and all 40 reference
  hashes against the extension manifest.
  [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Each request used the shared panel prompt and one
  1280-pixel-wide, full-page Wikisource JPEG. Exact `gpt-6.2-sol` ran at low
  effort through the signed-in Codex subscription. The shared `extension-v1`
  scorer preserves long `ſ` as distinct from `s` and `f`. Normalized edit
  similarity (NES) measures how closely the text matches in reading order.
  Word F1 measures word overlap, counting repeated words and ignoring order.
  Each page has equal weight. Part 7 counts OCR characters without whitespace
  and reference characters with whitespace. E2 has no frozen search targets.
  [Earlier Sol results](../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES is **97.58% to 98.63%**
  from 10,000 page bootstrap samples with seed 0. The interval estimates
  variation across these pages. Model-to-model differences and rerun variation
  remain unmeasured. Collection took 115.7 seconds with up to four requests in
  flight. The median request took 8.10 seconds. Requests totaled 6.5 minutes
  and 13,968 output tokens reported by Codex. The slice used $0 API spend,
  0 Colab compute units and no Mac-heavy lock.
- **Scope.** The draw covers two single-column book editions. Newspapers,
  broadsides and other editions remain unmeasured. The freeze found no exact
  or eight-word match in the 5,943 English-primary CHURRO-DS transcriptions
  checked and no image match among the 60 English-print dev/test images
  compared. Overlap with undisclosed model training data is unknown.
  [CHURRO-DS audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e2-english-letterpress-freeze--2026-12-13).

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E2
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E2
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E2/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash, and reproduced the score JSON byte for byte.
[Aggregate and per-page metrics](ext-e2-gpt-6.2-sol.json).
