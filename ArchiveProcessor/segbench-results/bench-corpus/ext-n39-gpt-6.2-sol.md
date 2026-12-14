# GPT-6.2 Sol on historical Tagalog print

Measured 2026-12-14 on 40 pages from the 1911 Manila edition of
*Ang Filibusterismo*. Exact GPT-6.2 Sol at low effort returned text on
**40/40** pages. Mean normalized edit similarity (NES) was **99.54%**
(95% page-bootstrap interval 99.44%–99.63%). Mean word F1 was
**98.60%** (98.28%–98.87%).

## Measurement card

- **Truth.** Marie Bartolo’s Project Gutenberg transcription identifies
  Duke University Libraries’ scans as its source and preserves the
  printed folio breaks. All 40 folio numbers were verified on the scans.
  The references keep the historical spelling and diacritics, use the
  editor’s punctuation and omit running titles and folios.
  [Rights and reconstruction](README.md#n39--tagalog-literary-print).
- **Selection.** Forty evenly spaced full pages spanning printed pages
  12–352, selected before OCR from 229 eligible anchors. The selection
  excludes short pages, footnotes and pages with documented word corrections.
- **Comparison.** One signed-in ChatGPT subscription response per page
  with exact `gpt-6.2-sol` at low effort. The extension-v1 scorer weights
  pages equally. NES measures character-sequence agreement and word F1
  measures word overlap. All 40 replies used the historical tilde-g form.
  The replies contained 1,493 tilde-g occurrences compared with 1,519
  in the references. The model supplied zero illegibility markers.
- **Noise.** The intervals come from 10,000 page resamples with
  replacement and seed 0. They describe variation across pages of this
  edition. Two offline scoring passes produced byte-identical JSON.
- **Scope.** These results cover prose in one edition with mostly
  single-column body text. The pinned CHURRO-DS audit found zero
  confirmed overlaps across 99,491 metadata and image-byte records and
  2,340 decoded development and test images. The model’s training
  exposure to this public novel or its transcription is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n39-tagalog-literary-print-freeze--2026-12-14).

The median request took 15.4 seconds. The 40 calls completed in about
three minutes with up to four in flight, totalling 10.2 request-minutes
and 29,837 output tokens. The run spent $0 in API charges and used zero
Gemini or Claude calls, Colab compute units and Mac-heavy-lock
acquisitions. [Aggregate and per-page scores](ext-n39-gpt-6.2-sol.json).
