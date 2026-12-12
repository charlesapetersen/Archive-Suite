# Gemini 4 Hydrogen's text-only metadata request after the app's rules (W46.p22-hydrogen-shipped-routes)

12 December 2026 · subscription replies, $0 of real money · aggregates in `metadata-hydrogen-textonly.json`

Off the measured gateway (a direct Gemini key or OpenRouter), the app sends the unified metadata prompt as text
only to the run's model, Gemini 4 Hydrogen at Low by default, and `DateRoute.route` then has no date-image pass
(`imageNoRoute`). Item fields are not taken from that reply off the gateway, and names go to their dedicated call.
This replay renders the app's prompt with the current code on the frozen 150-document lead panel (all 150 identical
to the W46.p21 gateway replay's), reads it through the Google subscription (`agy`, Gemini 4 Hydrogen (Low); owner,
2026-12-10), and runs the replies through the same Swift trace, inheritance and sent-with code as
[the gateway replay](metadata-gateway-replay.md), whose replies reproduce its published results exactly under
today's code. All 150 replies parsed.

## Verdict

Exact year and month fell from 72/93 to 67/93 against each comparator. Exact year alone and month alone had
paired intervals spanning zero. The five losses were all on documents where the app found no year candidate
in its scan of the document's own text and requested a date image from the gateway. The direct and OpenRouter
backends lack that image pass. Hydrogen estimated on four of those documents and returned no date on one.
The comparisons change the model or its inputs alongside the available image pass, so they cannot isolate how
much each change contributed. Where the app recognized a year in the text, Hydrogen gave more exact final years
and fewer false explicit years than the gateway's combined request.

| Final result, 135 year tags / 93 month tags | Gateway 3.7 Flash combined (images) | Separate calls (3.7 Flash trace) | Hydrogen text only | Hydrogen less combined [95% interval] | Hydrogen less separate [95% interval] |
|---|---:|---:|---:|---:|---:|
| Exact year | 107 | 112 | 110 | +2.22 [−2.96, +7.41] | −1.48 [−5.93, +2.22] |
| Month | 75 | 75 | 71 | −4.30 [−10.75, +2.15] | −4.30 [−10.75, +2.15] |
| Exact year and month | 72 | 72 | 67 | −5.38 [−10.75, −1.08] | −5.38 [−10.75, −1.08] |
| False explicit year | 18 | 13 | 10 | −5.93 [−10.37, −1.48] | −2.22 [−5.19, +0.00] |
| Wrong own-evidence year | 22 | 16 | 14 | −5.93 [−10.37, −1.48] | −1.48 [−5.19, +2.22] |
| Date Uncertain | 16 | 26 | 31 | +11.11 [+5.93, +16.30] | +3.70 [−1.48, +8.89] |

Differences are percentage points, paired by document. Evidence classes: Hydrogen text 114 text, 30 estimates,
6 none; the combined request 122 text, 9 image, 11 estimates, 8 none.

| Split by the app's own-text rule | Pairs | Combined | Hydrogen text | Difference [95% interval] |
|---|---:|---:|---:|---:|
| Year in own text, exact year | 107 | 87 | 93 | +5.61 [+0.93, +11.21] |
| Year in own text, exact year and month | 77 | 62 | 62 | +0.00 |
| Year in own text, false explicit year | 107 | 16 | 10 | −5.61 [−11.21, −0.93] |
| Date image wanted, exact year | 28 | 20 | 17 | −10.71 [−25.00, +3.57] |
| Date image wanted, exact year and month | 16 | 10 | 5 | −31.25 [−56.25, −12.50] |
| Date image wanted, false explicit year | 28 | 2 | 0 | −7.14 [−17.86, +0.00] |

Against the separate calls, the own-text documents give 92 and 93 exact years (+0.93, −1.87 to +4.67) and 11 and
10 false explicit years. All five exact-year-and-month losses are documents where the date image was wanted: the
gateway read the date from the page and Hydrogen, with no image pass, estimated (four) or gave none (one).

## Fields and names the reply carries

These are descriptive. Off the gateway the app writes the reply's kind and, when no item-field route fills it, its
publication name (`ProcessorCatalogueRecord`); titles, bylines, publication dates and recipient places come only
from an item-field route (the gateway's or this Mac's), and names from the dedicated names call, neither of which
this item measured.

| Owner-checked field | Combined (images) | Hydrogen text | Difference [95% interval] |
|---|---:|---:|---:|
| Kind | 37/39 | 36/39 | −2.56 [−10.26, +5.13] |
| Publication | 36/39 | 31/39 | −12.82 [−23.08, −2.56] |
| Title | 80/85 | 60/85 | −23.53 [−32.94, −15.29] |
| Byline | 23/25 | 20/25 | −12.00 [−28.00, +4.00] |
| Publication date | 25/28 | 20/28 | −17.86 [−32.14, −3.57] |
| Recipient place | 29/29 | 27/29 | −6.90 [−17.24, +0.00] |

The reply's recipient F1 was 0.866 against 0.955 for the separate Gemini 3.8 Flash 8k call (−8.91 F1 points,
−17.49 to −1.76, 67 documents); sender 0.766 against 0.800 (−3.44, −13.05 to +6.35) and sending place 0.806
against 0.818 (−1.22, −6.78 to +4.07). The full paired field comparisons, including the separate item-field calls, are in the aggregate JSON.

## Measurement card

- **Truth.** As the gateway replay: the owner's first-page Finder tags for years and months (his cataloguing,
  estimates included), the adjudicated entity reference with owner rulings, and the amended item-field sheets.
  Hydrogen is outside the entity draft families and a relative of the item-field drafter (Gemini 3.7 Flash).
  [Gateway replay card](metadata-gateway-replay.md#measurement-card).
- **Selection.** The frozen first 150 of the lead order (110 base, 30 clippings, 10 handwritten), order SHA-256
  `f086bad769a6832ecf4032a65cb9f25655d5539bda0327ae68c4e15cbfd6d780`, taken from the W46.p21 replay's frozen inputs:
  the corpus pairing table and upload copies the order is recomputed from are rebuildable scratch cleared since,
  and rebuilding them would re-run Vision over the frozen text. The ids match the p21 attempts, and the p21 replies
  reproduce p21's published per-document results exactly under the current code.
- **Comparison.** The same frozen Apple Vision text, neighbours, month-first dates, default date bounds and
  vocabulary for every arm; the Hydrogen prompt is the Swift-rendered production prompt. The gateway arms used
  images; Hydrogen ran as the direct and OpenRouter backends run, text only and with no image pass. The subscription
  route adds the CLI's own preamble and one line asking for the JSON with no tools; it is not the API request's
  `maxOutputTokens` or OpenRouter pin, which were not exercised. The cached Hydrogen image arm gave 111/135 exact
  years and 72/93 exact year and month through the same code with the shared date-image replies.
- **Noise.** Paired document bootstrap, 10,000 draws for dates and fields and the lead scorer's 2,000 for names.
  No repeat of the Hydrogen arm was run; the gateway replay's only repeat (the 8k recipient call) moved 2.29 F1
  points. The date-image split is small (28 year tags, 16 month tags). All five discordant exact year-and-month
  pairs favor the comparators. A two-sided exact sign test gives p = 0.0625. There is no measured date rerun floor.
- **Scope.** A replay of the shipped request and date code on a selected panel with up to three cached neighbour
  openings. It does not measure the dedicated names call or an item-field route on these backends, a confirmed
  folder date, live OCR text, or the gateway route. Settings that turn on the date image for every document do not
  change a direct or OpenRouter run, which has no image route.

Reproduce from the bench cache with `scripts/segbench/metadata_hydrogen_textonly.py score` (no inference calls).
