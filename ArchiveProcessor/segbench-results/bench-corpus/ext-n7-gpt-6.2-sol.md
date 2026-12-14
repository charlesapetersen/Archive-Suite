# GPT-6.2 Sol on N7, Meiji Japanese vertical print

Measured 2026-12-13 under W52.bench-lang-script-expand.

Sol returned text on all 40 spreads, scored **82.70% NES** and found **all four**
scan-checked search terms. Its score was 0.22 percentage points above Claude Sonnet 5.5
with the same panel prompt. The paired 95% interval (−5.96 to +6.55 points) spans zero.
Sol scored 7.58 points above the Mac-local PaddleOCR-VL reader (paired interval +1.20
to +14.06). Both readers found all four search terms. [Sonnet card](ext-n7-claude-sonnet.md) ·
[PaddleOCR-VL card](ext-n7-paddleocr-vl.md).

| Reader | Spreads with text | NES | Word F1 | Characters read | Search terms found |
|---|---:|---:|---:|---:|---:|
| GPT-6.2 Sol, low effort | 40 / 40 | 82.70% | 88.61% | 16,554 of 15,347 | 4 / 4 |
| Claude Sonnet 5.5, panel prompt | 40 / 40 | 82.48% | 89.13% | 14,965 of 15,347 | 3 / 4 |
| PaddleOCR-VL 1.6 bf16, Mac MLX | 39 / 40 | 75.11% | 79.67% | 13,789 of 15,347 | 4 / 4 |

| Volume | Spreads | Sol mean NES | Sonnet mean NES | PaddleOCR-VL mean NES |
|---|---:|---:|---:|---:|
| 1877 government notices (`835181`) | 14 | 87.9% | 85.3% | 81.6% |
| 1884 household guide and prevention song (`836957`) | 13 | 84.6% | 88.7% | 83.9% |
| 1878 hospital guide (`837084`) | 13 | 75.2% | 73.3% | 59.3% |

The four spreads below 50% NES all returned substantially more characters than the
main-text reference. On the lowest, hospital guide `837084/10`, Sol returned 833
characters against 305 in the reference and scored 30.7%. The hospital guide remained
Sol’s weakest volume and accounted for most of its lead over PaddleOCR-VL.

## Measurement card

- **Truth.** The frozen Minna de Honkoku volunteer transcriptions follow main-text reading order,
  right leaf first and columns right to left. They exclude ruby, repeated running titles and folios.
  The reference has scan-checked corrections and awaits a full scholarly proofread. Its partial
  modernization of character forms and normalization of variant kana can lower the score of a
  faithful reading. [N7 freeze and provenance](../../../execution-plans/items/W52.bench-lang-script-expand.md#n7-meiji-freeze--2026-12-06).
- **Selection.** All 40 frozen spreads from the three National Diet Library volumes (1877–1884).
  The draw predates all reader output. Both the scan and reference SHA-256 were verified for every
  spread. The owner selected exact `gpt-6.2-sol` at low effort for this one slice.
- **Comparison.** The original 2,400-pixel-wide JPEGs and the unchanged OCR panel prompt, with the
  same image attachment, request prefix, response parser and cache fingerprint as
  [W46.gpt-subscription-ocr](../gpt-subscription-ocr.md). The signed-in Codex CLI sent whole spreads
  through the ChatGPT subscription. The `extension-v1` scorer keeps the order of the reply and
  counts each CJK character as a word. The character score is the mean normalized edit similarity
  (NES) over all 40 spreads. Word F1 measures token overlap. Search counts exact hits for the same
  four scan-checked targets as the other N7 cards.
- **Noise and timing.** With 10,000 spread bootstrap draws (seed 0), the 95% interval for mean
  NES is 77.57% to 87.01%. The paired intervals resample the same spread across both readers.
  Median request time was 16.24 seconds. The 40 requests took 203.7 seconds of elapsed collection
  time with up to four in flight, 10.7 minutes summed across requests and 28,050 output tokens
  reported by Codex. All receipts parsed. API spend was $0.
- **Scope.** One reader, one prompt, one reading per spread. The comparison covers these three
  editions and this reference convention. Overlap with undisclosed model training data is unknown.
  [Original N7 measurement card](ext-n7-claude-sonnet.md).

Reproduce from the repository root in zsh with the signed-in Codex CLI and the project's scoring
environment.

```zsh
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report
python3 ArchiveOCRBench/build.py
```

The resumable replies sit under
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/routes/gpt-6.2-sol-low-panel/N7/`.
The runner verifies an existing reply against the model, effort, image hash and prompt hash before
reusing it. [Aggregate and per-spread metrics](ext-n7-gpt-6.2-sol.json).
