# GPT-6.2 Sol on N11, historical Bengali print

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **97.75% normalized edit similarity (NES)** and **96.02% word
F1** on the 40 frozen pages. All 40 parsed replies contained Bengali letters.

| Edition | Pages | NES | Word F1 |
| --- | ---: | ---: | ---: |
| Gurunath Sengupta, *Hitadeep*, Calcutta, 1887 | 20 | 97.57% | 96.93% |
| Rabindranath Tagore, *Katha-chatustay*, Calcutta, 1894 | 20 | 97.93% | 95.12% |
| **N11 overall** | **40** | **97.75%** | **96.02%** |

## Measurement card

- **Truth.** The references come from pinned Bengali Wikisource revisions
  validated by two proofreaders. The freeze checked the folios and page
  layouts and verified the scan-to-reference pairing on all 40 pages. The
  references include running heads, folios, body text and annotated footnotes
  in reading order. Remaining transcription errors can affect the scores.
  The Digital Library of India scans are marked public domain on Wikimedia
  Commons. The Wikisource transcriptions are CC BY-SA 4.0.
  [N11 freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#n11-bengali-print-freeze--2026-12-13).
- **Selection.** The draw was frozen before collection and pairs 20 leaves of
  didactic verse with 20 leaves of short stories from two Calcutta editions.
  The harness verified every scan and reference SHA-256 against the manifest.
  [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Each request used the shared panel prompt and one frozen
  1,280-pixel-wide PNG. Exact `gpt-6.2-sol` ran at low effort through the
  signed-in Codex subscription. The shared `extension-v1` scorer gives each
  page equal weight. NES measures how closely the normalized text matches in
  sequence, counting a letter and its marks together. Word F1 measures word
  overlap regardless of order. N11 has one measured reader and no frozen
  search targets. Part 7's character tally counts output without whitespace
  (26,229 characters) and reference text with whitespace (31,238). With
  whitespace removed, the references contain 26,201 characters. Use NES for
  accuracy.
- **Noise and timing.** The 95% interval for mean NES was **97.33% to 98.15%**
  from 10,000 page bootstrap samples with seed 0. It reflects variation across
  these pages. Variation across reruns and other editions remains unmeasured.
  Collection took 122.1 seconds with up to four requests in flight. The median
  request took 9.13 seconds. Requests totaled 6.6 minutes and 17,402 output
  tokens reported by Codex. The slice used $0 API spend, 0 Colab compute units
  and no Mac-heavy lock.
- **Scope.** The two editions cover late nineteenth-century Bengali book print.
  Bengali newspapers and handwriting remain unmeasured in N11. The freeze
  found no matching scans or text in the audited CHURRO-DS Bengali and REID
  records. Training exposure through other editions or collections remains
  unknown.
  [N11 overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n11-bengali-print-freeze--2026-12-13).

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N11
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N11
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/N11/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. A second scoring pass reproduced the aggregate file byte
for byte.
[Aggregate and per-page metrics](ext-n11-gpt-6.2-sol.json).
