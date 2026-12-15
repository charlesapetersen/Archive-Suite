# GPT-6.2 Sol on E1, seventeenth-century English administrative letterpress

Measured 2026-12-14 under W52.bench-source-memorization-audit.
GPT-6.2 Sol returned text on **40/40 pages** and scored
**99.85% normalized edit similarity (NES)** and **99.58%
word F1**.

| Source | Pages with text | Mean NES | Mean word F1 |
| --- | ---: | ---: | ---: |
| Bland, *Trade Revived* (1659) | 18/18 | 99.88% | 99.61% |
| London Commissioners for Sewers and Pavements (1671) | 1/1 | 99.53% | 98.98% |
| Potter, *Humble Proposalls* (1651) | 11/11 | 99.88% | 99.41% |
| *Reasons of the Decay of the Clothing-Trade* (1691) | 7/7 | 99.69% | 99.70% |
| *Considerations on the Trade of Africa* (1698) | 3/3 | 99.98% | 100.00% |
| **All E1** | **40/40** | **99.85%** | **99.58%** |

## Measurement card

- **Truth.** EEBO-TCP independently keyed the original imprints and dedicated
  the text under CC0. Internet Archive microfilm supplies the page images.
  The reference follows the original spelling and punctuation, with literal
  long s, headings and printed signatories in main-text reading order. It
  excludes page furniture, marginal notes, neighboring leaves and imprints.
  [Source and pairing record](../../../execution-plans/items/W52.bench-lang-script-expand.md#e1-administrative-letterpress-replacement--2026-12-14).
- **Selection.** Forty pages from four trade pamphlets and a municipal
  broadside printed in London from 1651 to 1698. The draw was fixed before
  reading, and the runner validated all 40 image and 40 reference hashes.
  Nine pages exceed ten from a single edition. The E1-only manifest SHA-256
  is `2d33192820effc4a51d7906eceb8ad5b5a3af67fb9fa004258741299cbe29295`.
  [Active manifest](manifest-ext-v1.jsonl).
- **Comparison.** One full-frame JPEG per request and one read per page with
  exact `gpt-6.2-sol` at low effort through the signed-in Codex subscription.
  The same title-free instructions were used for every page. The
  `extension-v1` scorer keeps `ſ`, `s` and `f` distinct. NES measures
  character agreement in reading order. Word F1 measures agreement in
  counts of whole words, irrespective of order. Each page has equal weight
  and the draw has no frozen search targets.
  [Aggregate and per-page metrics](ext-e1-gpt-6.2-sol.json).
- **Noise and timing.** The mean NES 95% interval was **99.79% to
  99.90%** from 10,000 page resamples with seed 0. It describes
  variation over the sampled pages. Reader rerun variation is unmeasured.
  The collection took 159.5 seconds with up to four requests in flight.
  Median request time was 12.88 seconds, summed request
  time was 8.0 minutes and Codex reported
  27,147 output tokens. API spend, Gemini calls,
  Claude calls, Colab compute units and Mac-heavy-lock acquisitions were zero.
- **Scope.** The measurement covers English administrative print under a
  literal long-s convention. The First Folio's prior scores used a different
  draw and folded long s to ordinary s for the Sol reading. Its scores
  remain available for [recall research](recall-diagnostic/ext-e1-gpt-6.2-sol.md).
  The CHURRO-DS revision check found zero matching sources or English-primary
  passages, and zero matches in the 60 English-print development and test
  images. Training images and undisclosed training sources remain unverified.
  [Pinned overlap results](e1-trade-churro-audit.json).

To replay the score, follow the [reconstruction steps](README.md#e1--english-administrative-letterpress-16511698)
and place the private receipts in the reconstructed stage's `receipts/`
directory. Run the report command under the scoring environment. It verifies
the model, effort, prompt and image fingerprints before scoring. A cache-only
replay on the rebuilt inputs reproduced the result byte for byte.

```zsh
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum E1 --stage-root "$e1_stage"
python3 ArchiveOCRBench/build.py
```

Private receipts are under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/E1-trade-20261214/`.
