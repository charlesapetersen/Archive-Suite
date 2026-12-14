# GPT-6.2 Sol on N12, historical Vietnamese Quốc ngữ print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **98.55% normalized edit similarity (NES)** and **95.22%
word F1** on 40 frozen pages. All 40 replies yielded text.

| Edition | Pages | NES | Word F1 |
| --- | ---: | ---: | ---: |
| Hồ Biểu Chánh, *Cay đắng mùi đời*, vol. 1 (Saigon, 1925) | 20 | 99.11% | 97.45% |
| Tân Dân Tử, *Gia Long tẩu quốc*, vol. 5 (Saigon, 1930) | 20 | 97.99% | 92.99% |
| **N12 overall** | **40** | **98.55%** | **95.22%** |

## Measurement card

- **Truth.** The published references come from pinned Vietnamese Wikisource
  revisions with a completed proofreading pass. They preserve historical
  spelling, diacritics, and printed readings in the folio, body and footnote.
  The freeze checked the folio and opening text against each scan. Remaining
  transcription errors can affect the scores. Wikimedia Commons marks the
  BnF scans public domain, and the Wikisource references are CC BY-SA 4.0.
  [N12 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#n12-vietnamese-quốc-ngữ-print-freeze--2026-12-13).
- **Selection.** The frozen draw takes 20 evenly spaced body leaves from each
  of two Saigon editions. The harness verified the SHA-256 hashes of every scan
  and reference against the manifest. [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Each request used the shared panel prompt and one frozen
  1,280-pixel-wide PNG. Exact `gpt-6.2-sol` ran at low effort through the
  signed-in Codex subscription. The shared `extension-v1` scorer weights all
  pages equally. NES measures how closely the normalized text matches in
  sequence, counting a letter and its diacritics together. Word F1 measures word
  overlap regardless of order. N12 has one measured reader and no frozen search
  targets. Part 7 counts 51,036 output characters without whitespace and 65,690
  reference characters with whitespace. The references contain 51,016
  characters with whitespace removed. NES is the accuracy measure.
- **Noise and timing.** The 95% interval for mean NES was **98.30% to 98.77%**
  from 10,000 page bootstrap samples with seed 0. It reflects variation across
  these pages. Uncertainty across reruns or a broader set of editions remains
  unmeasured. Collection took 138.2 seconds with up to four requests in flight.
  The median request took 12.37 seconds. Requests totaled 7.9 minutes and 24,560
  Codex-reported output tokens. The slice used $0 API spend, 0 Colab compute
  units and no Mac-heavy lock.
- **Scope and overlap.** This draw covers early twentieth-century Vietnamese
  Quốc ngữ novels. Thai, Chữ Nôm and manuscripts remain gaps in N12. All 40
  source leaves appear in VietAge-OCR, including 34 in its training split and
  six in its test split. The score applies to this set with known dataset
  overlap. Sol's training exposure is unknown. The freeze found no match in
  the audited Vietnamese-primary CHURRO-DS text and dev/test scans.
  [N12 overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n12-vietnamese-quốc-ngữ-print-freeze--2026-12-13).

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N12
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N12
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/N12/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. A second scoring pass reproduced the aggregate file byte
for byte. [Aggregate and per-page metrics](ext-n12-gpt-6.2-sol.json).
