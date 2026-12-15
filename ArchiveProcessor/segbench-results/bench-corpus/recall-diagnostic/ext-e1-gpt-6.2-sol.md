# GPT-6.2 Sol on the 1623 First Folio (recall diagnostic)

Measured 2026-12-13 under W52.bench-lang-script-expand. This frozen draw
was retired from active E1 after the cue-only recall control recovered
5 of 8 lines exactly. [Recall control](../ext-e1-e2-memorisation-probe.md).

GPT-6.2 Sol returned text on all 40 pages and scored **99.54% normalized edit
similarity (NES)** and **98.98% word F1**.

| Play | Pages with text | Mean NES | Mean word F1 |
|---|---:|---:|---:|
| *A Midsummer Night's Dream* | 14 / 14 | 99.53% | 98.99% |
| *Hamlet* | 14 / 14 | 99.48% | 99.28% |
| *Macbeth* | 12 / 12 | 99.60% | 98.60% |
| All E1 | **40 / 40** | **99.54%** | **98.98%** |

## Measurement card

- **Truth.** The reference is the Bodleian Libraries' published diplomatic
  transcription, pinned to its TEI release. The freeze checked each scan's
  page number, opening text and the end of its right column. The reference
  uses original spelling and includes printed heads, catchwords and signatures
  in left-to-right column order. It omits handwritten annotations and editorial
  insertions. The reference was published independently of the scored reader.
  Credit Bodleian Libraries, University of Oxford, Arch. G c.7, CC BY 3.0 Unported.
  [E1 freeze audit and source credits](../../../../execution-plans/items/W52.bench-lang-script-expand.md#e1-first-folio-freeze--2026-12-13).
- **Selection.** The frozen draw has 14 pages each from *Hamlet* and *A Midsummer
  Night's Dream* and 12 from *Macbeth*. It excludes pages with major damage or
  transcription gaps. The draw predates the Sol run and the runner verified all
  40 scan hashes and all 40 reference hashes against the manifest.
  [Extension manifest](manifest-e1-first-folio.jsonl).
- **Comparison.** Each request sent one original full-page Bodleian JPEG with
  the shared panel prompt to exact `gpt-6.2-sol` at low effort through the signed-in
  Codex subscription. Following the edition's convention, the runner maps `ſ`
  to `s` in both texts before passing them to the `extension-v1` scorer. It keeps
  `f` distinct. Normalized edit similarity (NES) measures how closely the text
  matches in reading order. Word F1 measures word overlap, counting repeated
  words and ignoring order. Each page has equal weight. In Part 7's character
  counts, the OCR count excludes whitespace and the reference count includes it.
  E1 has no frozen search targets. The same model and effort have results on the
  895-page public benchmark and 96 owner pages.
  [Earlier Sol results](../../gpt-subscription-ocr-full.md).
- **Noise and timing.** The 95% interval for mean NES is **99.43% to 99.63%**
  from 10,000 page bootstrap samples with seed 0. The interval estimates
  variation across these pages. Model-to-model differences and rerun variation
  remain unmeasured. Collection took 275.5 seconds with up to four requests in
  flight. The median request took 24.56 seconds. Requests totaled 16.3 minutes
  and 60,563 output tokens reported by Codex. The slice used $0 API spend,
  0 Colab compute units and no Mac-heavy lock.
- **Scope.** E1 samples readable two-column print from one copy of one edition.
  The result measures reading accuracy under the Bodleian convention. It leaves
  literal long-s recognition and other Early Modern material unmeasured. The freeze
  found no page-level match among 5,943 English-primary CHURRO-DS transcriptions
  or the 60 English-print dev/test images checked. Overlap with undisclosed
  model training data is unknown.
  [CHURRO-DS audit](../../../../execution-plans/items/W52.bench-lang-script-expand.md#e1-first-folio-freeze--2026-12-13).

The original runner and full extension snapshot are available at
[`e9408fcbc`](https://github.com/charlesapetersen/Archive-Lab/tree/e9408fcbc).
Use that snapshot to replay this intact read from the original receipts.
The current recall runner reads this directory's First Folio manifest.

The private resumable receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E1/`.
A cache-only replay verified all 40 receipts against the model, effort, scan
hash and prompt hash.
[Aggregate and per-page metrics](ext-e1-gpt-6.2-sol.json).
