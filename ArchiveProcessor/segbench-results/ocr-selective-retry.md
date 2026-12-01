# Selective OCR re-reading with Vision, LightOnOCR-3 and OvisOCR3

A rule based on Vision's confidence improved the saved readings of printed and
typewritten photographs on held-out collections. It sent 5 of 21 photographs to
Mac OvisOCR3 and raised average text similarity from 92.02% to 95.70%, at an
estimated 52 extra recognition minutes per 1,000 photographs. Always using Ovis
scored 97.54% at about 210 extra minutes. The sample supports an optional
Mac-only pilot. The owner approved it on 2026-11-29 and Processor now offers
it with a limit of five photographs per run.

## How the replay works

- The [owner's adjudicated reference](ocr-truth.md) has 96 photographs from 33
  collections. A SHA-256 ordering of collection names salted with the item tag
  assigns 22 collections (66 pages) to development and 11 (30 pages) to holdout.
  The holdout includes 21 printed or typed photographs from 10 collections, plus
  eight handwritten and one mixed page. Historical drafting and comparisons on
  this panel predate the split. The holdout is unseen by this fit. The original
  draw replaced 19 pages with fewer than 20 Vision words, so blank and very short
  Vision readings are underrepresented.
- Every photo has saved Vision, Mac LightOnOCR-3 4B 8-bit and Mac OvisOCR3 BF16
  readings. They start from the same photographs and use their established input
  preparation and decoding. Vision uses the panel's plain text and takes
  character-weighted line confidence from the saved colour-dropout control only
  where the normalized text matches (94 of 96). LightOnOCR uses mean token
  log-probability, a measure of how likely its decoder thought the output tokens
  were. All 96 normalized readings match its confidence-recording run. Ovis
  provides no saved confidence and serves as the candidate retry for both arms.
- The fit picks the threshold with highest mean strict normalized edit
  similarity (NES) on development, permitting optional attempts on up to 25%
  of pages. Ties favor fewer attempts, then a higher threshold. The baseline
  that retries only failures can win. Disagreement is the share of edits
  between the two readers' normalized texts. A missing confidence or blank
  checker supplies no vote. A failed retry preserves usable first text. The
  word-count analogue uses Processor's existing 1.5-times formula, including
  its plus-one adjustment. The app currently applies that formula with Vision
  as checker on eligible configured routes. The replay applies it in both
  directions and treats any unusable first reply as a failure.
- Strict NES compares delivered text to the reference. An unusable page scores
  zero. A rescue crosses from below 90% to at least 90%. A good reading made
  worse starts at 90% or above and loses at least 5 points. The aggregate also
  counts any crossing below 90%, all improvements and losses of at least 5
  points, recovered failures, checker calls and failed retry attempts.
  Intervals resample whole collections or public sources and hold each fit
  fixed. They are descriptive intervals for individual comparisons.

## Held-out owner photographs

| First reader and rule | Mean NES | Gain over failure-only (95% interval), points | Optional tries / 30 | Rescues | Good made worse | Failed pages | Extra min/1,000 vs first |
|---|---:|---:|---:|---:|---:|---:|---:|
| Vision alone or failure-only | 82.92% | — | 0 | 0 | 0 | 0 | 0 |
| Vision, word count vs LightOnOCR | 86.87% | +3.95 (0.00 to +7.54) | 3 | 0 | 0 | 0 | 409 |
| Vision, text disagreement vs LightOnOCR | 86.65% | +3.73 (0.00 to +7.11) | 2 | 0 | 0 | 0 | 405 |
| Vision, low line confidence | 90.97% | +8.05 (+1.11 to +14.99) | 12 | 3 | 0 | 0 | 63 |
| Always Ovis, compared with Vision | 93.09% | +10.17 (+3.48 to +16.16) | — | 6 | 0 | 0 | 182 |
| LightOnOCR alone or failure-only | 93.76% | — | 0 | 0 | 0 | 0 | 0 |
| LightOnOCR, word count vs Vision | 92.55% | −1.21 (−2.33 to 0.00) | 3 | 0 | 1 | 0 | 18 |
| LightOnOCR, text disagreement vs Vision | 93.06% | −0.69 (−1.44 to 0.00) | 3 | 1 | 1 | 0 | 17 |
| LightOnOCR, low token confidence | 92.07% | −1.69 (−3.81 to +1.16) | 9 | 1 | 1 | 0 | 38 |
| Always Ovis, compared with LightOnOCR | 93.09% | −0.67 (−2.93 to +2.17) | — | 2 | 1 | 0 | −210 |

All optional Ovis attempts finished on the holdout. On development, Vision
scored 83.14% and the selected confidence rule scored 87.87%, retrying 13 of
66 pages with one capped Ovis reply. Always using Ovis scored 91.60% with that
one failed page. The fitted Vision line-confidence threshold was approximately
0.995. It picked 20% of development and 40% of the full holdout. The development
fit allowance establishes no runtime limit.

**Printed and typed holdout.** With the same threshold, Vision gained 3.68
points over failure-only (+0.45 to +7.92 by collection), with 5 of 21 retries.
One page crossed 90% and four gained at least 5 points. No page lost 5 points,
fell below 90% after starting there, or failed. Always using Ovis gained 5.52
points with two rescues. Always using LightOnOCR scored 96.57% on those same
pages. These figures describe fixed first-reader choices on verified material.
Processor can send handwritten and mixed pages to a different reader.

Time adds saved per-page Mac LightOnOCR and Ovis wall times, including capped
attempts, and charges for every checker invocation. For Vision, it uses the
per-page timing where available and the median of the
[16-page timing panel](ocr-time-like-for-like.md) elsewhere. Estimates are
serial recognition time, with model loading, scheduling and the rest of
Process Files omitted. In the Vision-first disagreement arm, reading every
answered page with LightOnOCR costs more time than choosing Ovis alone.

## External check on public scans

The whole-page archives contain 880 frozen public pages with matching
LightOnOCR and Ovis image hashes. Vision has saved replies for 320 Latin pages
from seven sources, all with matching staged hashes. The other pages have
no comparable Vision measurement. The 15 newspapers use a different crop arm
and stay outside this check. LightOnOCR ran on FarmShare, Ovis on Colab. Their
saved request times describe those requests. Mac and end-to-end timing cannot
be inferred. No new API calls or uploads were made. Replay cost $0 and previous
Colab unit charges were unavailable.

- On the 320, Vision alone scored 39.30% and left 15 failures. Failure-only
  Ovis retry scored 39.91% and rescued nine of those failures. Word-count
  disagreement scored 41.39%, with 100 extra tries on answered pages, and
  the frozen text-disagreement cut scored 41.06%, with 150 extra tries.
  Their optional tries failed 47 and 85 times, respectively. Always Ovis
  scored 34.92% with 113 failures.
- LightOnOCR alone scored 59.84% on the same 320. Failure-only Ovis retry
  scored 60.22%, rescuing seven of 19 failures. Word-count retry reached
  56.40% and text disagreement reached 54.98%. The latter used 154 optional
  attempts, 87 of which failed, and made 52 readings at least 5 points worse
  overall. The saved failed retries kept usable LightOnOCR text.
- Across the full 880, LightOnOCR alone scored 62.38% and left 85 failures.
  Failure-only retry rescued 27 and scored 63.01%. Always Ovis scored
  46.92% with 257 failures. This panel has no matched confidence signal to
  assess the photo confidence rule.

## Five-photo pilot

In Settings › Processing, select Apple Vision and turn on **Re-read hard-to-read
photos**. OvisOCR3 must already be downloaded from Settings › Models. Process
Files uses the pilot with standard US English Vision settings and with cloud
text and image correction off. It rereads an otherwise successful Vision page
at a weighted line confidence of 0.995 or lower when the Mac classifies the
image as a printed or typewritten photograph with at least 0.8 confidence.
An explicit per-page reader choice takes precedence.

Processor reserves up to five photographs in the run journal as the first
readings arrive. A failed or interrupted attempt uses a slot. Resume keeps the
same limit and skips the Ovis attempt for any photo already reserved. A failed
Ovis reply, including a blank or truncated reply, keeps the Vision text. An
accepted reread is labelled OvisOCR3 in the output and preserves Vision's
rotation. Each reread uses the managed local reader with its usual bounded
decoder recovery. The pilot sends no images or text off the Mac. The manual
page choice remains available.

| Printed and typed photo replay | NES | Ovis attempts / pages | Failed rereads | Rescues | Good made worse | Failed delivered pages | Extra recognition min/1,000 vs Vision |
|---|---:|---:|---:|---:|---:|---:|---:|
| Holdout, Vision alone | 92.02% | 0 / 21 | — | 0 | 0 | 0 | 0 |
| Holdout, five-photo pilot | 95.70% | 5 / 21 | 0 | 1 | 0 | 0 | 51.8 |
| Holdout, always Ovis | 97.54% | 21 / 21 | — | 2 | 0 | 0 | 210.0 |
| Development, Vision alone | 86.52% | 0 / 57 | — | 0 | 0 | 0 | 0 |
| Development, five-photo pilot (standalone) | 89.01% | 5 / 57 | 1 | 1 | 0 | 0 | 35.0 |
| Development, five-photo pilot (one managed replacement) | 88.32% | 5 / 57 | 0 | 1 | 0 | 0 | 20.7 |
| Development, always Ovis | 92.87% | 57 / 57 | — | 7 | 0 | 1 | 217.8 |

All five qualifying held-out photos fit within the cap, so their completion
order cannot affect the score. The 57 development photos include six qualifying
pages. The frozen panel order uses the first five slots, skips the sixth and
keeps Vision on the capped Ovis reply. Holdout gain was +3.68 points
(+0.45 to +7.92 by collection). On development this order gained +2.49 points
(0.00 to +6.04). Across the pictured cohorts the pilot incurred $0 in API costs.

**Managed recovery sensitivity.** The saved Processor probe for p025 completed
in 18.87 seconds. Its text scored 48.57% against the same adjudicated reference,
versus 88.16% for Vision. The app would accept the completed text. Substituting
this one reply and its time for the 67.74-second standalone capped attempt,
with the same fit, order and five selected photos, lowers the development gain
over Vision to +1.80 points (paired 95% interval −1.46 to +5.83). Estimated
extra recognition time falls from 35.0 to 20.7 minutes per 1,000 photos.
One accepted reread loses at least five points. Four still gain at least five,
one crosses 90%, and zero initially good readings fall below 90%. All 57
delivered pages have text. The other four attempts still use saved standalone
replies and timings. The held-out replay used five complete standalone replies
and has no managed replacement.

## Measurement card

- **Truth.** The owner-adjudicated reference described above supplies text and
  page kinds. Earlier OCR-assisted drafting and agreement filtering predate the
  collection split. No reader under comparison supplies new truth for the pilot.
- **Selection.** The confidence threshold is frozen from the 22 development
  collections. The cap check uses known printed and typewritten photos from 20
  development and 10 held-out collections. Pages qualify using only the first
  reading's confidence and the recorded kind.
- **Comparison.** The capped rule, Vision and always Ovis use the same saved
  photos and replies. The public scans lack matched Vision confidence and photo
  kinds for this pilot. Their disagreement comparisons are reported above.
- **Noise.** The paired 95% intervals resample collections with the observed
  selections held fixed. The same-route rerun noise and model startup were not
  measured for this pilot. The intervals do not support a small gain on every
  collection; the development interval reaches zero.
- **Scope.** The saved replay uses adjudicated kinds, so it does not validate
  the live kind classifier on unseen collections. Time is serial recognition
  only. The figures per 1,000 scale each sample's retry rate and do not predict
  a single 1,000-photo run, which still caps at five. Cold start, classification
  and the rest of Process Files are outside the timing. A scratch run separately
  tests the production journal and managed-worker path.

Reproduce the [aggregate data](ocr-selective-retry.json) using
`ops/autonomous/heavy-run.py run -- python3 ArchiveProcessor/scripts/segbench/ocr_selective_retry.py`
from the repository root in the OCR panel Python environment
(`ocr-panel-requirements.txt`). The harness takes optional paths for the
private Mac evidence, Colab archive and FarmShare replies. It writes aggregate
JSON to standard output. The Processor probe and timing controls are read
from `MAC/processor` by default. The saved inputs belong to earlier benchmark runs.
This replay created no images, transcripts or model files.
