# GPT-6.2 Sol on the isiXhosa newspaper Imvo Zabantsundu

On 2026-12-14, exact GPT-6.2 Sol at low effort returned text on **40/40**
newspaper pages from Qonce, South Africa (1884–1885). Mean normalized edit
similarity (NES) was **58.37%** (95% interval 53.54%–63.01%). Mean word F1
was **57.74%** (53.79%–61.56%). The replies contained 4,468 `[illegible]`
markers across the 40 pages.

## Measurement card

- **Truth.** The IsiXhosa Intellectual Traditions Digital Archive’s edited
  digital facsimiles provide 835,661 reference characters. The scorer reads
  the five columns from left to right and preserves headings, notices,
  advertisements and incidental English. The running title and page number
  are omitted. PDF text is ordered by column position. The published text
  can contain spelling and spacing errors.
  [Rights and reconstruction](README.md#l17--isixhosa-newspaper-print-from-qonce-18841885).
- **Selection.** Thirty second pages and ten third pages from 35 issues.
  The inputs are 2,400-pixel grayscale renders from Cory Library facsimiles,
  each cut from its scan frame at the fold to isolate one whole page. An
  offline fragment match checked the scan-to-reference pairing. The
  3 June 1885 reference PDF has the two folios in reverse order. The
  manifest records the correct pairings and both SHA-256s for each page.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l17-qonce-isixhosa-newspaper-freeze--2026-12-14).
- **Comparison.** One response per page from exact `gpt-6.2-sol` at low
  effort on the included ChatGPT subscription. NES measures character
  sequence agreement and word F1 measures word recovery. The extension
  scorer gives every page equal weight. Two offline scoring passes produced
  identical JSON from the same verified replies.
- **Variation.** The intervals resample the 35 issues as clusters 10,000
  times (seed 0), keeping pages from the same issue together. Page NES
  ranged from 25.18% to 93.23%. The lowest-scoring page, 9 December 1885
  folio 2, is dark across much of the lower scan. Its reply includes only
  6,853 nonspace characters, including illegibility markers.
- **Scope.** The result describes these scans of one newspaper. Across
  99,491 pinned CHURRO-DS records in 107 shards, the audit found zero source,
  reference-text or exact image-byte matches. All 2,340 decoded development
  and test scans had zero confirmed image matches. Sol’s training exposure
  to this publicly accessible newspaper is unknown.

The 40 requests took 1,851.2 seconds elapsed with up to four concurrent
requests. Median request time was 145.4 seconds. The replies used 206,098
output tokens. Paid API spend was $0. Gemini and Claude calls, Colab calls
and compute units, and Mac-heavy-lock acquisitions were zero.
[Aggregate and per-page scores](ext-l17-gpt-6.2-sol.json).
