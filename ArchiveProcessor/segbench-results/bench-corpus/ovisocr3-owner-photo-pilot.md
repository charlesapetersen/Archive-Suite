# OvisOCR3 on 18 photographed archive pages

November 28, 2026 · W46.model-sweep-photo-layout

OvisOCR3 completed all 18 pages at 80.34% normalized edit similarity (NES). It beat Apple Vision on
16 of 18 pages and missed 295 of 4,069 reference words against Vision's 972. The four selected
forms showed the largest average gain against both cached readers. Apple Vision led on typescript
and LightOnOCR-3 led on handwriting. Keep today's app routing and advance OvisOCR3 to the frozen
public and owner panels as a benchmark, with results broken out by page kind.

| Pilot group | Pages | OvisOCR3 | Apple Vision 27.2 | LightOnOCR-3 4B |
|---|---:|---:|---:|---:|
| All photos | 18 | 80.34 | 61.65 | 71.59 |
| Typescript | 4 | 82.58 | 89.65 | 80.36 |
| Print | 4 | 85.41 | 60.56 | 80.29 |
| Handwriting | 4 | 82.73 | 50.97 | 87.19 |
| Form | 4 | 75.64 | 40.85 | 44.96 |
| Mixed | 2 | 70.31 | 70.84 | 58.72 |
| Sharpness controls | 6 | 93.07 | 73.66 | 93.68 |
| Lower sharpness | 6 | 74.08 | 60.45 | 71.55 |

NES, in percentage points, measures the edits needed to match the reference transcription.
Every route delivered 18 of 18 replies, with zero candidate caps, failures or rejections.
Across the 18 photographs, OvisOCR3 missed 295 words and added 344, Vision missed 972 and added
601, and LightOnOCR-3 missed 397 and added 551. Word counts ignore order, so a route can recover
more words and still need more edits to match the reference. All three routes had zero eligible
reference blocks for the order scorer. The prior [six-page public pilot](colab-model-sweep-pilot.md)
includes order and matched-block coverage for the public pages where the reference supports it.

On the 16 non-mixed pages, a cache-based split using LightOnOCR-3 for handwriting and Vision
for other categories scored 69.56 versus OvisOCR3's 81.59, with 541 missed and 381 added words
versus 260 and 323. The split uses the selection labels and assumes LightOnOCR-3 is available.
It approximates an optional local reading policy. The Processor's classifier, installed-model
choices, preprocessing and fallback were outside this replay.

The interactive Colab log recorded a G4 runtime, 209.6 seconds for model loading and 15.2 seconds
for the 18 reads. The runner's separate post-load timer recorded 11.6 seconds, and per-request
timers summed to 8.51 seconds. The balance fell by 1.86 included Colab units over the observed
session window. The cached LightOnOCR-3 Mac request timers summed to 433.21 seconds. The platforms
and timing boundaries differ, so a like-for-like speed comparison remains unmeasured. This
scoring pass incurred $0 in new charges.

## Measurement card

- **Truth.** The frozen owner panel references were drafted by Claude Opus 5.5 and Gemini 3.8 Flash.
  The owner settled disagreements, checked blind samples of agreed words and checked disagreements
  with LightOnOCR-3 and Qwen3.6 on the handwritten pages with typed controls. Agreed text otherwise
  has limited independent review. The local scorer verified the panel's truth and page-index hashes.
  The three scored readers were independent of the reference drafters. See the [truth record](../ocr-truth.md) and
  [handwriting corrections](../ocr-hands-rescore.md).
- **Selection.** The interactive pilot froze 18 original-size bench JPEGs before inference, with
  six sharpness controls, six lower-sharpness pages and six form or mixed examples. The form category
  is the selection's layout label and may overlap other transcription kinds. The parent owner draw
  replaced pages for which Apple Vision 26.6 read fewer than 20 words. See the
  [unfiltered draw](../ocr-vision-unfiltered.md). No photographed newspapers were in the 18.
- **Comparison.** All 18 SHA-256 values agreed across both local image copies, the frozen panel
  manifest, the pilot input manifest and Colab replies. Recomputed NES agreed with every delivered
  score. OvisOCR3 used revision `5b252386ba615bd464a5a26597560eaba87dae5c`, native plain-text OCR,
  vLLM 0.31.0, temperature zero, 16,384 context tokens and an 8,192-token reply limit. The cached reads
  use their established request settings. Reference text and replies remain in local artifacts.
- **Noise.** OvisOCR3 minus Vision was +18.68 NES points on 18 pairs (95% page-bootstrap interval
  +6.12 to +31.31). OvisOCR3 minus LightOnOCR-3 was +8.75 (−2.03 to +20.38), and minus the 16-page
  cache split was +12.03 (−1.17 to +25.63). Both intervals spanning zero leave those routes tied
  on this evidence. These intervals describe the chosen pages. There was no independent OvisOCR3 rerun.
- **Scope.** The matched images support a whole-page OCR comparison on this photographed subset.
  A separate public pilot covered six document types. The [November 29 full comparison](ovisocr3-full-20261129.md)
  covers the 895 public pages, 96 owner photographs, and the public newspaper crop comparison.
