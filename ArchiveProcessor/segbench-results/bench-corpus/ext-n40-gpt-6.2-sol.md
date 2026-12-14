# GPT-6.2 Sol on a Maghrebi Arabic manuscript

On 2026-12-14, exact GPT-6.2 Sol at low effort returned Arabic text
on **40/40** folio sides from the 1734 copy of *Šarḥ al-Durra al-bayḍāʾ*.
Mean normalized edit similarity (NES) was **78.97%** (95% page-bootstrap
interval 77.18%–80.69%). Mean word F1 was **58.20%** (55.44%–61.00%).
The replies used 99 illegibility markers across 32 pages.

## Measurement card

- **Source.** BULAC MS.ARA.609 contains a commentary on al-Akhḍarī’s
  poem on arithmetic and inheritance. RASAM 1 provides the published,
  expert-checked PAGE XML. The 992 reference lines retain historical
  spelling, numbers and partial vocalization. The score covers the
  main column. Catchwords, folio labels and marginalia are outside the
  reference. [BULAC catalogue](https://bina.bulac.fr/s/bina/ark:/73193/b63z67) ·
  [Rights and reconstruction](README.md#n40--maghrebi-arabic-manuscript).
- **Selection.** Forty evenly spaced full-page scans from 45 eligible
  single-column sides with a complete main-text reference and no
  annotated table. A separate download and extraction reproduced
  all eighty image and reference hashes.
- **Comparison.** One response per 1,800 px full-page JPEG from the
  signed-in ChatGPT subscription, using exact `gpt-6.2-sol` and low
  effort. The extension-v1 scorer weights pages equally. NES measures
  character sequence agreement. Word F1 measures word recovery.
  Combining marks contribute to the primary score.
- **Noise.** The 95% intervals use 10,000 page resamples with replacement
  and seed 0. They describe page-to-page variation within this manuscript.
  Two offline scoring passes produced byte-identical score JSON.
- **Scope.** The results cover one copied manuscript and one reader. The
  pinned CHURRO-DS audit found zero source, text or exact image-byte
  matches across 99,491 records, and zero exact-pixel or perceptual
  candidates among 2,340 decoded development and test images. The source
  is public and the reader’s training exposure is unknown.
  [Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n40-maghrebi-arabic-manuscript-freeze--2026-12-14).

Median request time was 22.0 seconds. Collection took 265.7 seconds with
up to four requests in flight. The forty requests used 14.8 request-minutes
and 26,743 output tokens. The run used $0 API spend, zero Gemini or Claude
calls, zero Colab compute units, and zero Mac-heavy-lock acquisitions.
[Aggregate and per-page scores](ext-n40-gpt-6.2-sol.json).
