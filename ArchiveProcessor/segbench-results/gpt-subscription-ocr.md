# GPT-6.2 Sol OCR through the ChatGPT subscription

Each route received the same JPEG bytes and transcription prompt on 96 owner pages and a balanced sample of 150 public pages. GPT ran through the signed-in Codex CLI at low reasoning effort. The run reused eight matching owner pilot replies and collected the remaining 238 replies. The Gemini 3.7 Flash comparison uses previously saved Stanford gateway replies. The subscription run incurred $0 in additional charges.

| Test set | Route | Answered / attempted / selected | Strict NES % | Answered NES % | Median CLI seconds |
|---|---|---:|---:|---:|---:|
| Owner panel | GPT-6.2 Sol (low) | 95 / 96 / 96 | 94.83 | 95.83 | 9.9 |
| Owner panel | Gemini 3.7 Flash | 96 / 96 / 96 | 96.73 | 96.73 | — |
| Public sample | GPT-6.2 Sol (low) | 150 / 150 / 150 | 78.10 | 78.10 | 15.6 |
| Public sample | Gemini 3.7 Flash | 146 / 150 / 150 | 75.13 | 77.18 | — |

NES measures character edit similarity. Strict NES gives failed reads zero. Answered NES averages only the usable replies for that route. CLI time measures the attempt that saved a reply, including Codex startup.

## Matched differences

The tables below preserve the original attempted panel. The [matched accuracy re-score](ocr-scorable-photos.md) uses the 95 scorable photos and 27 scorable prints, with failures and timing still counted here.

The table subtracts Gemini’s score from GPT’s on the same pages. Differences and their paired 95% bootstrap intervals are in percentage points.

| Test set | Strict pairs | Strict difference (95% interval) | Both answered | Answered difference (95% interval) |
|---|---:|---:|---:|---:|
| Owner panel | 96 | -1.90 (-4.57 to -0.17) | 95 | -0.87 (-2.11 to -0.04) |
| Public sample | 150 | +2.98 (+0.54 to +5.54) | 146 | +1.92 (-0.31 to +4.24) |

Gemini had the higher strict score on the owner panel. GPT had the higher strict score on the public sample,
where Gemini failed four reads. The public difference on pages both routes answered remains uncertain.

## Public sample by stratum

| Stratum | Pages | GPT answered | GPT strict NES % | Gemini answered | Gemini strict NES % |
|---|---:|---:|---:|---:|---:|
| L1 | 10 | 10 | 91.62 | 10 | 91.75 |
| L2 | 10 | 10 | 84.28 | 10 | 81.32 |
| L3 | 10 | 10 | 97.08 | 10 | 98.00 |
| L4 | 10 | 10 | 78.37 | 10 | 83.25 |
| L5 | 10 | 10 | 61.19 | 10 | 55.12 |
| L6 | 10 | 10 | 88.60 | 10 | 84.75 |
| L7 | 10 | 10 | 63.80 | 10 | 56.36 |
| L8 | 10 | 10 | 91.71 | 10 | 91.55 |
| L9 | 10 | 10 | 92.34 | 10 | 96.44 |
| N1 | 10 | 10 | 78.08 | 10 | 79.50 |
| N2 | 10 | 10 | 24.08 | 7 | 23.33 |
| N3 | 10 | 10 | 84.65 | 9 | 81.57 |
| N4 | 10 | 10 | 75.68 | 10 | 52.28 |
| N5 | 10 | 10 | 89.61 | 10 | 80.51 |
| N6 | 10 | 10 | 70.41 | 10 | 71.15 |

## Measurement card

- **Truth.** Claude Opus 5.5 and Gemini 3.8 Flash drafted the owner references, and the owner adjudicated their disagreements. The references include the October 29 corrections. Blind checks of agreed readings found four truth errors among 59 places that Qwen3.6-27B read differently. The handwriting review with typed controls found 12 corrections and 10 unresolved places. The Gemini 3.7 comparator shares a model family with a drafter, so shared errors can favor it where the references retain the drafters’ wording. The public references come from the source datasets’ published transcriptions. See [original adjudication](ocr-truth.md), [blind bias check](ocr-truth-bias-score.md) and [handwriting review](ocr-hands-rescore.md).
- **Selection.** All 96 scored owner pages. Every page where Apple Vision (26.6) read fewer than 20 words was replaced at the draw (19 of them, 4 tagged Handwritten; `ocr-truth.md`), so the 96 hold no page Vision reads as empty, and every comparison with Vision on them is on pages Vision could read. By the owner's answers, 15 of the 19 replaced pages were few-word pages, and 19 of 200 drawn owner pages (about 10%) hold only a few words (`ocr-vision-unfiltered.md`). The public sample selects the first ten job IDs in each stratum in the existing seeded hash order, independently of replies. Each public stratum contributes equal weight.
- **Comparison.** Both routes use the same frozen JPEG bytes and benchmark transcription prompt. Saved GPT replies match the model, low effort, image and prompt fingerprints. The matched Gemini requests also verify against the frozen inputs. The GPT collector ran one image per ephemeral, read-only Codex process (continuation CLI 0.171.0-alpha.13), with a transcription-only instruction. The local wait limit rose from 300 to 900 seconds after a Chinese print page timed out and a repeat saved its reply in 297 seconds. Codex controls its system instructions and generation limits. The Gemini gateway used temperature zero, low reasoning and an 8,192-token cap. Both routes use the benchmark parser and the same per-stratum scorer. Run the collector’s `compare` command to rebuild the aggregate from the private caches.
- **Noise.** The owner panel treats differences under 0.49 NES points or with a paired interval across zero as ties. This run scores one saved GPT reply per page. The public sample has no measured rerun threshold. The paired intervals resample pages and reflect page-to-page variation under these test conditions. See [rerun measurements](ocr-rerun-noise.md).
- **Scope.** This comparison measures the two configured routes on the owner panel and the balanced public sample. Full public-set accuracy would require reading the remaining 745 pages. The benchmark tables show subscription accuracy and wall time. There is no metered per-page subscription price for the price charts.

## Reproducing the original sample

Use the original scorer from commit `3c29710ab` and the private owner reference backup
`ocr-truth/truth-before-20261205-durable-errors/` in the rehearsal cache. The current scorer handles standalone
block markers differently, and the owner corrected four transcriptions after this report. The historical
references, scorer and matching saved replies reproduce the original aggregates exactly.

Prepare the public JPEGs offline with `ocr_subscription_gpt.py prepare-full` under the suite’s heavy-work lock.
In a temporary directory, write `ArchiveProcessor/scripts/segbench/ocr_panel_score.py` from that commit as
`ocr_panel_score.py` and make a `truth` symlink to the reference backup. Put the temporary directory ahead of
`ArchiveProcessor/scripts/segbench` on `PYTHONPATH` and run this with the scoring dependencies installed.

```python
from pathlib import Path
import ocr_panel
import ocr_panel_score
import ocr_subscription_gpt as gpt

ocr_panel.TRUTH = Path(ocr_panel_score.__file__).parent
gpt.gateway.CACHE = gpt.FULL
print(gpt.report(gpt.ROOT, compare=True))
```
