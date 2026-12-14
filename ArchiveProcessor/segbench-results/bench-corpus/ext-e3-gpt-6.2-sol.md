# GPT-6.2 Sol on E3, degraded English typescripts

Measured 2026-12-13 under W52.bench-lang-script-expand.

GPT-6.2 Sol scored **95.53% normalized edit similarity (NES)** and **97.46%
word F1** on the 40 frozen pages. All 40 replies yielded text.

| Collection | Pages | NES | Word F1 |
| --- | ---: | ---: | ---: |
| Archive of American Folk-Song | 11 | 97.19% | 97.05% |
| Law Library of Congress | 29 | 94.91% | 97.62% |
| **E3 overall** | **40** | **95.53%** | **97.46%** |

The two government tables averaged 71.45% NES and 97.27% word F1. The three
two-column indexes averaged 84.70% NES and 99.77% word F1. The word overlap
remained high on these pages even when the text sequence differed from the
reference.

## Measurement card

- **Truth.** Library of Congress By the People volunteers prepared and reviewed
  the public-domain transcriptions. The freeze checked each page opening or
  header against its scan. The references preserve readable edits and use the
  volunteers' reading order. Remaining transcription or ordering differences
  affect the score, particularly for tables and two-column indexes.
  [Source credits, rights and reference preparation](README.md#e3--degraded-english-typescripts-19341979).
- **Selection.** The draw covers 11 Archive of American Folk-Song pages and
  29 Law Library pages dated 1934–1979. It includes four negative-image copies,
  two landscape tables, three two-column indexes, and pages with weak type or
  annotations. Selection used visible degradation and layout. The harness
  verified the SHA-256 hashes of every scan and reference before collection.
  [Extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** Each request used one frozen full-size JPEG and the shared
  panel prompt. Exact `gpt-6.2-sol` ran at low effort through the signed-in Codex
  subscription, using the same collector and `extension-v1` scorer as the
  earlier extension sweeps. Each page has equal weight. Normalized edit
  similarity (NES) measures how closely the normalized character sequences
  match. Word F1 measures word overlap regardless of order. E3 has one
  measured reader and no frozen search targets. Part 7 counts 46,695 output
  characters without whitespace and 58,609 reference characters with
  whitespace. The references contain 46,521 characters with whitespace removed.
- **Noise and timing.** The 95% interval for mean NES was **92.81% to 97.68%**
  from 10,000 page bootstrap samples with seed 0. It describes variation across
  these pages. Rerun variability and uncertainty across a wider draw of
  documents remain unmeasured. Collection took 134.8 seconds with up to four
  requests in flight. The median request took 10.28 seconds. Requests totaled
  7.0 minutes and 15,178 Codex-reported output tokens. The slice used $0 API
  spend, 0 Colab compute units and no Mac-heavy lock.
- **Scope and overlap.** The scores cover flat text from this draw. Table-cell
  geometry and OCR on confirmed carbon copies, mimeographs and government
  forms remain unmeasured. The freeze found no duplicates in the earlier
  benchmark and no collection-level match in the pinned CHURRO-DS source list.
  The scans and transcriptions are published together. Sol's training
  exposure is unknown.
  [E3 freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e3-degraded-english-typescript-freeze--2026-12-13).

Reproduce from the repository root in zsh with the signed-in Codex CLI and the
project's scoring environment.

```zsh
umask 077
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E3
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E3
python3 ArchiveOCRBench/build.py
```

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E3/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash. A second scoring pass reproduced the aggregate byte for
byte.
[Aggregate and per-page metrics](ext-e3-gpt-6.2-sol.json).
