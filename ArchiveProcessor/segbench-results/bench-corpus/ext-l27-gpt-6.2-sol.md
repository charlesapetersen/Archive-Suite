# GPT-6.2 Sol on Swedish-language essays from Helsinki

On 2026-12-14, exact GPT-6.2 Sol at low effort returned Swedish text
on **40/40** full pages of Carl David Marcus’s *Nordiska essayer*
(Helsinki, 1923). Mean normalized edit similarity (NES) was
**99.76%** (95% page-bootstrap interval 99.43%–99.96%).
Mean word F1 was **99.82%** (99.72%–99.91%). The replies used zero
illegibility markers.

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 2** (`external-human-unreviewed`): all 40 L27 Swedish Wikisource revisions are single-proofreader Proofread (level 3), not Validated (level 4).
- **Truth.** Forty proofread Swedish Wikisource revisions, with
  58,012 reference characters. The references include headings,
  verse, quotations, and footnotes following the body. Folios,
  printer signatures and footnote markers are omitted. The
  post-read formatting review removed 14 Wikisource indentation
  characters from page 285 and reproduced the reference digest.
  Both scoring replays used the original model replies.
  [Rights and reconstruction](README.md#l27--swedish-language-essays-from-helsinki-1923).
- **Selection.** The draw takes the middle page of each seven-page
  block across printed pages 9–288. The 40 full scans have an
  1,800-pixel long side. Two downloads and renders reproduced all
  80 image and reference digests.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l27-helsinki-swedish-print-freeze--2026-12-14).
- **Comparison.** One response per page from exact `gpt-6.2-sol`
  at low effort through the signed-in Codex subscription. The
  extension-v1 scorer weights pages equally. NES measures character
  sequence agreement. Word F1 measures word recovery.
- **Noise.** The intervals use 10,000 page resamples with replacement
  and seed 0. They describe page variation within this edition.
  Two offline scoring passes produced identical JSON. Page 250
  had the lowest NES at 94.15%. The reply omitted three printed
  rows of dashes within the quoted verse.
- **Scope.** The result covers one printed edition and one reader.
  The pinned CHURRO-DS audit found zero source, text or exact
  image-byte matches over 99,491 records and zero confirmed
  pixel or perceptual matches in 2,340 decoded development and
  test scans. The edition and references are publicly available.
  Sol’s training exposure is unknown.

Forty requests ran with up to four in flight and took 117.7 seconds
in total. Median request time was 9.96 seconds, for 6.4 summed
request-minutes and 17,178 output tokens. Paid API spend was $0.
Gemini or Claude calls, Colab calls or compute units, and
Mac-heavy-lock acquisitions were zero.
[Aggregate and per-page scores](ext-l27-gpt-6.2-sol.json).
