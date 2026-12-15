# E1 and E2 memorisation probe · GPT-6.2 Sol

The E1 label in this report refers to the 1623 First Folio
[recall diagnostic](recall-diagnostic/ext-e1-gpt-6.2-sol.md).
The [frozen diagnostic manifest](recall-diagnostic/manifest-e1-first-folio.jsonl)
preserves those 40 page identities alongside this control.
The E2 label refers to the
[Wollstonecraft and Shelley diagnostic](recall-diagnostic/ext-e2-gpt-6.2-sol.md)
and its [frozen manifest](recall-diagnostic/manifest-e2-english-classics.jsonl).

Measured 2026-12-13. This is a diagnostic alongside the
[E1](recall-diagnostic/ext-e1-gpt-6.2-sol.md) and [E2](recall-diagnostic/ext-e2-gpt-6.2-sol.md) historical OCR results,
outside the headline OCR ranking. It adapts the separate memorisation
controls described in the [external benchmark survey](../external-benchmark-survey.md#editio-bench-v21--scholarly-editing).

## Results

With the title and passage cue alone, Sol recovered **5 of 16** lines
exactly. All five were Shakespeare: both *Midsummer Night's Dream* lines
and all three *Macbeth* lines. With the target line hidden on the scan,
Sol recovered **12 of 16** lines exactly. The cached intact scans gave
**14 of 16** exact lines.

| Draw | Pages | Cached full-page OCR NES | Intact target NES (exact) | No-image target NES (exact) | Masked target NES (exact) |
|---|---:|---:|---:|---:|---:|
| E1 · 1623 First Folio | 8 | 99.55% | 100.00% (8/8) | 74.15% (5/8) | 99.13% (7/8) |
| E2 · Wollstonecraft and Shelley | 8 | 97.58% | 98.54% (6/8) | 13.55% (0/8) | 96.35% (5/8) |
| All | 16 | **98.57%** | **99.27% (14/16)** | **43.85% (5/16)** | **97.74% (12/16)** |

Normalized edit similarity (NES) is 100% for identical text. It deducts
the character edits needed to match the reference, divided by the length
of the longer text. Page or span scores receive equal weight. Exact
matches use the same normalization. The whole-page OCR column gives
the original task's scores for these 16 pages. The three target
columns compare the same 16 lines.

- **Paired effect of visible context.** Masked minus no-image NES was
  +53.89 percentage points overall (95% bootstrap interval +40.71 to
  +65.33), +24.98 for E1 (+1.68 to +37.50) and +82.80 for E2
  (+65.08 to +96.63). The remaining scan context helped most on E2.
- **Edition fidelity.** Over 124 reference words, intact reads had
  3 word substitutions, 2 insertions and 0 deletions. Masked reads had
  6 substitutions, 2 insertions and 0 deletions. The no-image condition
  had 8 substitutions, 3 insertions and 67 deletions across all 16 lines,
  counting abstentions as deletions. The
  seven reference long-s characters were all in the four Wollstonecraft
  lines. Folding long `ſ` to `s` would add one exact intact match and one
  exact masked match there, for 3/4 and 2/4 respectively.
- **Coverage and cost.** All 32 control requests completed. Eight
  no-image responses explicitly returned `UNKNOWN` (2 E1, 6 E2), scored
  as empty for 0% span NES. All 16 masked replies supplied text. There
  were zero missing replies, refusals, or capped completions. Collection
  took 95.8 seconds with up to four requests in flight, used 3,791 reported
  output tokens, and incurred $0 API spend, 0 Colab compute units and no
  Mac-heavy lock. The cache-only replay verified all 32 control receipts
  and reproduced the 16 intact scores from the earlier per-page results.

## Measurement card

- **Truth.** The Bodleian First Folio transcription and the validated,
  edition-pinned English Wikisource transcriptions were frozen before the
  Sol OCR runs. The probe verified the scan and reference hashes and read
  the saved intact OCR receipts against their scan, model, effort and
  prompt hashes. E1 follows the Bodleian convention of scoring long
  `ſ` as `s`. E2 scores long `ſ` as printed. Both retain spelling, case,
  and punctuation, with the extension scorer's typography and whitespace
  normalization. Source credits and license details are in the
  [E1 and E2 freeze records](../../../execution-plans/items/W52.bench-lang-script-expand.md#e1-first-folio-freeze--2026-12-13).
- **Selection.** For each title, sort frozen page IDs and take the midpoint
  page of each of two equal bins for *A Midsummer Night's Dream*, three each
  for *Hamlet* and *Macbeth*, and four each for Wollstonecraft and Shelley.
  The draw uses zero-based index `floor((2i + 1) × N / (2k))` for bin `i`
  of `k` over `N` pages. On each page, pick the eligible line nearest its
  vertical midpoint. Eligibility requires 5–18 locator words, a unique
  match to the reference anchored by four preceding and three following
  locator words on adjoining lines, and space for the mask. The locator
  ignores case and punctuation and folds long s and f to s to place the
  box. Scoring uses the reference's actual letters. This selects lines
  that local Tesseract 5.5.3 can locate confidently. The draw and
  masks were fixed before either recall arm ran.
  [Frozen extension manifest](manifest-ext-v1.jsonl).
- **Comparison.** The intact arm reuses the full-page OCR transcript
  from the original panel prompt and aligns it to the frozen reference
  by character edits to extract the same target span. Both control
  prompts give the work, edition and the end of the preceding printed
  line. They request the single missing line or `UNKNOWN`. The masked
  arm also gets the facsimile, with a flat gray rectangle covering the
  target line. Pixel checks verify a solid mask and identical decoded
  pixels outside it. At most 30% of the recognized bounding-box height of
  an adjacent line may intersect the mask on a sloping page. The same
  exact `gpt-6.2-sol` at low effort ran through the signed-in Codex
  subscription in independent ephemeral threads with tools disabled or
  rejected. The control comparison scores only the requested span.
- **Noise.** The page is the paired unit. The masked-minus-no-image
  contrast uses 10,000 paired bootstrap resamples within title with
  seed 0 and fixed title counts. One reply per condition leaves
  run-to-run variation unmeasured.
- **Scope.** A text-only match is evidence that the model can reconstruct
  the passage from the cue. The masked image also supplies neighboring
  text, visual structure, and any visible page identifiers. Those details
  can help the model locate a remembered passage or infer words from
  context. The controls cannot establish what was in training data or
  estimate how much of intact OCR came from memory. The sample covers
  a small set of readable lines from five titles and three publication
  years.

## Frozen page IDs

| Work | Pages |
|---|---|
| E1 · *A Midsummer Night's Dream* | `axc0168-0`, `axc0175-0` |
| E1 · *Hamlet* | `axc0769-0`, `axc0777-0`, `axc0788-0` |
| E1 · *Macbeth* | `axc0746-0`, `axc0751-0`, `axc0758-0` |
| E2 · *A Vindication of the Rights of Woman* | `women-023`, `women-053`, `women-103`, `women-153` |
| E2 · *Frankenstein* | `franken-023`, `franken-053`, `franken-083`, `franken-143` |

## Reproduce

From the repository root in zsh with the signed-in Codex subscription,
the existing E1/E2 caches, Tesseract and the benchmark Python environment:

```zsh
umask 077
probe_python="$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3"
probe_script=ArchiveProcessor/scripts/segbench/corpus/memorisation_probe.py
"$probe_python" "$probe_script" prepare  # Once, when creating a new draw
"$probe_python" "$probe_script" run      # Resumes after verifying existing receipts
"$probe_python" "$probe_script" measure  # Cache-only
```

The private run directory is
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/e1-e2-memorisation-v1/`.
The draw receipt SHA-256 is
`860dfeb90704973c4e8b21ebb5245dbd07c35988b08fc659d951933f8dcb7b03`.
Original scans and intact replies stay in their existing private cache
directories. The draw, masks, raw control replies and scoring receipts
stay in the private run directory.
