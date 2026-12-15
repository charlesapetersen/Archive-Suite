# GPT-6.2 Sol on three retained ArchiveOCRBench strata

Measured December 14, 2026. The first pass sent one read per frozen input
to exact `gpt-6.2-sol` at low effort on the included Codex subscription.

| Stratum | Frozen material | Text returned | NES | Word F1 |
|---|---|---:|---:|---:|
| L16 | [Classical Nahuatl census and land records](../../../execution-plans/items/W52.bench-lang-script-expand.md#l16-classical-nahuatl-records-replacement--2026-12-14) | 40/40 | 87.60% | 70.47% |
| N48 | [Wolof Ajami manuscripts and printed speeches](../../../execution-plans/items/W52.bench-lang-script-expand.md#n48-touba-wolof-ajami-freeze--2026-12-14) | 40/40 | 44.81% | 4.01% |
| E18 | [Japanese vertical print from Paris dispatches](../../../execution-plans/items/W52.bench-lang-script-expand.md#e18-paris-japanese-dispatches--2026-12-14) | 40/40 | 89.68% | 92.70% |

The Wolof Ajami draw scored 43.38% NES on 28 handwritten historical
poetry pages and 48.13% NES on 12 printed speech pages.

## Measurement card

- **Truth and selection.** The linked freeze records document the historical
  sources, independently prepared references, selection and hygiene checks.
  The pass used every input in each active draw. It checked the scan and
  reference SHA-256 against the active extension manifest before reading
  and again during offline scoring.
- **Comparison.** Each request used one scan and a script-specific
  transcription prompt. The `extension-v1` scorer averages pages equally.
  Normalized edit similarity (NES) measures character sequence agreement.
  Word F1 measures the overlap of word counts. Text coverage checks for
  letters in the expected script. The first-pass median was
  12.41 seconds per request over the retained 120 inputs.
- **Noise and scope.** These are descriptive results for fixed historical
  draws.
  Reading order, spacing, historical orthography and diacritics can
  affect the metrics. The source checks are documented for each draw.
  Proprietary model training exposure remains unknown.

N48 scored below 75% NES on the full first pass. The follow-up paired the
first and last frozen pages of each source work, covering all ten selected
pages. With identical images and prompts, low effort scored 47.54% NES and
5.67% word F1. Medium effort scored 50.18% NES and 7.00% word F1. The
mean paired NES change was +2.64 percentage points (95% page-bootstrap
interval +1.24 to +3.94). The map uses the full-stratum low-effort result.

Paid API spend, Gemini calls and Mac-heavy-lock acquisitions were zero.
[Aggregate and page scores](ext-breadth-gpt-6.2-sol-20261214.json).
