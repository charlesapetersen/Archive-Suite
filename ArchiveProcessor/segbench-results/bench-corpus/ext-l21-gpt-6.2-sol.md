# GPT-6.2 Sol on James Hassall’s Australian letterbook

On 2026-12-14, exact `gpt-6.2-sol` at low effort returned text on **40/40**
handwritten pages from colonial New South Wales, 1827–1832. Mean normalized
edit similarity (NES) was **93.62%** (95% interval 90.84%–95.96%).
Mean word F1 was **95.59%** (94.62%–96.52%).

## Measurement card

- **Truth.** State Library of New South Wales volunteer transcriptions
  supplied 41,349 reference characters. The draw reads letters,
  dates, signatures, addresses, lists and marginal text. Short, readable
  deletions and the archive’s tentative readings are included. The score can
  reflect differences in ordering marginal lists, as well as recognition errors.
  [Rights and reconstruction](README.md#l21--handwritten-correspondence-from-colonial-new-south-wales-18271832).
- **Selection.** Forty full leaf sides from twenty openings of one letterbook.
  Each scanned opening was split at the binding and its volunteer transcript
  was divided at the beginning of the right-hand page. Faint ink, bleed-through,
  marginal wool figures and abbreviated handwriting remain in the draw. A
  second download and reconstruction reproduced all 80 frozen asset hashes.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l21-australian-letterbook-freeze--2026-12-14).
- **Comparison.** One confirmed exact-model reply per page via the included
  ChatGPT subscription. Codex acknowledged the model and effort for each
  page. Character-sequence agreement (NES) and word recovery (F1) are averaged
  across pages with the standard extension scorer. Two offline scoring passes
  reproduced byte-identical JSON. The median model response time was 8.4
  seconds. The replies contained nine `[illegible]` markers. Paid API spend,
  Gemini and Claude calls, Colab calls and compute units, and Mac-heavy-lock
  acquisitions were zero.
- **Variation.** The intervals resample the 20 scanned openings as clusters
  10,000 times (seed 0). The lowest page score was 61.23%
  (`FL14364043-right`) and the highest was 99.13% (`FL14364035-right`).
- **Scope.** This is one archival letterbook. The pinned CHURRO-DS audit
  found no confirmed overlap. The model’s wider training exposure is unknown.

[Score data](ext-l21-gpt-6.2-sol.json)
