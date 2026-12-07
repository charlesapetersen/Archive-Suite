# Gemini 3.7 Flash combined metadata on the shipped gateway route

W46.p21-unified-route-measure · 6 December 2026 · app baseline `99412598c`

The combined request is a lower-call option, with a measured accuracy trade-off.
It gave five fewer exact final years and five more false explicit years than
the separate date trace. It also trailed both dedicated recipient runs and gave
three fewer correct publication-date fields. Titles, publication names and
recipient places did better on this panel. Prefer the separate trace when
accurate years matter most, and the dedicated calls when recipients or
publication dates are central. The recipient comparison includes a model and
route change, and the publication-date sample is small.

## Dispatch and price

The replay sent one user message to `https://aiapi-prod.stanford.edu/v1/chat/completions`, requesting
`gemini-3.7-flash`. The authenticated gateway catalogue resolved it to
`vertex_ai/gemini-3.7-flash` across 3 listed deployments.
All 335 requests returned HTTP 200. The responses named `gemini-3.7-flash`
and carried the same gateway deployment ID. All 150 combined replies parsed.
The request sent
`temperature: 0` and `reasoning_effort: low`, with no system message, tools,
streaming, or alternate route. The combined call used an 8,192-token limit and
placed the JPEGs before the prompt. Both date-only calls used a 4,096-token limit.
Vertex counts thinking toward the output cap and does not honor custom
temperature on this model. [Google's generation parameters](https://docs.cloud.google.com/gemini-enterprise-agent-platform/models/capabilities/content-generation-parameters).
[LiteLLM's Gemini settings](https://docs.litellm.ai/docs/providers/gemini).

The authenticated rate catalogue gave $0.75 per million input tokens and $3.75
per million output tokens, including thinking. The preflight forecast was
$2.37. It allowed one input token per three UTF-8 bytes plus
258 tokens per 768 px image tile and 1,500 / 500 / 600 output tokens per combined /
trace / image reply. At the conservative reservation of a token per byte, a 384 px
image grid and the full output limits, all attempts at their ceilings would
sum to $11.00. The collector
reserved each batch before dispatch, carried unsettled calls at their full
reservation, and checked billed and calculated amounts before proceeding.
The pilot billed $0.007228. The entire item billed **$1.123347** and accounted
$1.123347 against the $7 cap. The actual calls used a single attempt
per request. The account allowance could not be read directly (`/key/info` returned 403).
[Google's image token guidance](https://ai.google.dev/gemini-api/docs/tokens).

| Request | HTTP 200 / attempts | Input tokens | Output incl. thinking | Gateway bill | Median seconds |
|---|---:|---:|---:|---:|---:|
| Combined metadata | 150/150 | 821,565 | 43,675 | $0.779955 | 6.28 |
| Separate date trace | 150/150 | 188,280 | 29,072 | $0.250230 | 5.39 |
| Shared date image | 35/35 | 64,131 | 12,017 | $0.093162 | 8.45 |

## Recipient and other names

F1 combines precision and recall using the lead benchmark's name and place
matching rules. Differences and paired 95% intervals are in F1 points.
The report compares the same correspondence documents and leaves each field's
unresolved references out.

| Comparator | Field | Pairs | Separate F1 | Combined F1 | Difference [95% interval] |
|---|---|---:|---:|---:|---:|
| Separate Gemini 3.8 Flash (AI Studio), 8k | Recipient | 67 | 0.955 | 0.882 | −7.29 [−16.51, +1.19] |
| Separate Gemini 3.8 Flash (AI Studio), 8k | Sender | 68 | 0.800 | 0.837 | +3.72 [−7.10, +15.17] |
| Separate Gemini 3.8 Flash (AI Studio), 8k | Sending place | 68 | 0.818 | 0.806 | −1.22 [−8.45, +4.87] |
| Separate Gemini 3.8 Flash (AI Studio), 8k repeat | Recipient | 67 | 0.932 | 0.882 | −5.00 [−14.24, +3.64] |
| Separate Gemini 3.8 Flash (AI Studio), 8k repeat | Sender | 68 | 0.790 | 0.837 | +4.69 [−5.14, +15.32] |
| Separate Gemini 3.8 Flash (AI Studio), 8k repeat | Sending place | 68 | 0.776 | 0.806 | +2.99 [+0.00, +9.84] |
| Separate Gemini 3.7 Flash tagging (gateway) | Recipient | 67 | 0.846 | 0.882 | +3.62 [−3.64, +11.95] |
| Separate Gemini 3.7 Flash tagging (gateway) | Sender | 68 | 0.817 | 0.837 | +1.98 [−7.85, +12.57] |
| Separate Gemini 3.7 Flash tagging (gateway) | Sending place | 68 | 0.675 | 0.806 | +13.06 [−1.83, +28.00] |

| Reference slice and comparator | Pairs | Separate F1 | Combined F1 | Difference [95% interval] |
|---|---:|---:|---:|---:|
| Separate Gemini 3.8 Flash (AI Studio), 8k, owner-checked | 4 | 1.000 | 0.857 | −14.29 [−33.33, +0.00] |
| Separate Gemini 3.8 Flash (AI Studio), 8k, model reference | 63 | 0.953 | 0.884 | −6.94 [−16.78, +2.28] |
| Separate Gemini 3.8 Flash (AI Studio), 8k repeat, owner-checked | 4 | 1.000 | 0.857 | −14.29 [−33.33, +0.00] |
| Separate Gemini 3.8 Flash (AI Studio), 8k repeat, model reference | 63 | 0.929 | 0.884 | −4.54 [−14.33, +4.58] |
| Separate Gemini 3.7 Flash tagging (gateway), owner-checked | 4 | 1.000 | 0.857 | −14.29 [−33.33, +0.00] |
| Separate Gemini 3.7 Flash tagging (gateway), model reference | 63 | 0.839 | 0.884 | +4.50 [−2.82, +13.33] |

The recipient 8k repeat moved from 0.955 to 0.932,
−2.29 [−6.41, +0.00] F1 points on 67 paired documents. The two separate entity arms
use AI Studio and are historical, so this comparison includes a route and model change.
The older tagging call on the same gateway has a different prompt. These are name proposals
on the benchmark correspondence subset. In the app, Settings and the document kind gate
the entity stage, and the Apple Vision policy also withholds certain names.

## Item fields after the app fill rules

Each field is scored on its supported reference kinds. The Swift replay applies
`ItemFieldResult.filled` using each model's own kind. Correct means a match at
the lead benchmark's matching tolerance or a correctly empty field. The last
column counts pairs where only the separate or only the combined call was correct.
For the blank-error rows it counts which call alone filled a field the owner left blank.

| Owner-checked field | Separate | Combined | Difference in pp [95% interval] | Separate only / combined only |
|---|---:|---:|---:|---:|
| Byline | 25/25 | 23/25 | −8.00 [−20.00, +0.00] | 2/0 |
| Kind | 38/39 | 37/39 | −2.56 [−7.69, +0.00] | 1/0 |
| Publication | 34/39 | 36/39 | +5.13 [+0.00, +12.82] | 0/2 |
| Publication date | 28/28 | 25/28 | −10.71 [−25.00, +0.00] | 3/0 |
| Recipient place | 28/29 | 29/29 | +3.45 [+0.00, +10.34] | 0/1 |
| Title | 78/85 | 80/85 | +2.35 [−3.53, +8.24] | 2/4 |

| Owner-checked populated fields and blank errors | Separate | Combined | Difference in pp [95% interval] | Separate only / combined only |
|---|---:|---:|---:|---:|
| Byline, value named | 21/21 | 20/21 | −4.76 [−14.29, +0.00] | 1/0 |
| Byline, filled despite blank reference | 0/4 | 1/4 | +25.00 [+0.00, +75.00] | 0/1 |
| Kind, value named | 38/39 | 37/39 | −2.56 [−7.69, +0.00] | 1/0 |
| Publication, value named | 29/34 | 31/34 | +5.88 [+0.00, +14.71] | 0/2 |
| Publication, filled despite blank reference | 0/5 | 0/5 | +0.00 [+0.00, +0.00] | 0/0 |
| Publication date, value named | 23/23 | 20/23 | −13.04 [−30.43, +0.00] | 3/0 |
| Publication date, filled despite blank reference | 0/5 | 0/5 | +0.00 [+0.00, +0.00] | 0/0 |
| Recipient place, value named | 21/22 | 22/22 | +4.55 [+0.00, +13.64] | 0/1 |
| Recipient place, filled despite blank reference | 0/7 | 0/7 | +0.00 [+0.00, +0.00] | 0/0 |
| Title, value named | 73/79 | 74/79 | +1.27 [−3.80, +7.59] | 2/3 |
| Title, filled despite blank reference | 1/6 | 0/6 | −16.67 [−50.00, +0.00] | 1/0 |

The aggregate JSON also reports draft-only rows. Gemini 3.7 Flash made the
separate item-field drafts and adjudicated disputes. Owner-checked rows are
the primary comparison, with the shared-family draft results descriptive.

## Final dates

The separate path uses the historical tagging reply, a new production trace,
and the production image reply when the app's own-text rule triggers it. The
combined path uses `UnifiedMetadata.trace` with the exact context its prompt sent.
The two paths share the conditional date-image reply. Both run `DateRoute.decide`,
then `DateRoute.Inheritance.resolve` and `Decision.apply` in capture order, and
`EnclosureDates.applySentWith` for an eligible covering letter in the replay.

| Final result | Separate | Combined | Difference in pp [95% interval] | Separate only / combined only |
|---|---:|---:|---:|---:|
| Exact year | 112/135 | 107/135 | −3.70 [−8.15, +0.74] | 7/2 |
| Month | 75/93 | 75/93 | +0.00 [+0.00, +0.00] | 0/0 |
| Exact year and month | 72/93 | 72/93 | +0.00 [+0.00, +0.00] | 0/0 |
| False explicit year | 13/135 | 18/135 | +3.70 [+0.00, +7.41] | 1/6 |
| Wrong own-evidence year | 16/135 | 22/135 | +4.44 [+0.74, +8.89] | 1/7 |
| Any wrong year | 22/135 | 24/135 | +1.48 [−2.96, +5.93] | 4/6 |
| Date Uncertain | 26/135 | 16/135 | −7.41 [−11.85, −2.96] | 10/0 |
| Explicit year on a tagless document | 5/15 | 4/15 | −6.67 [−20.00, +0.00] | 1/0 |
| Any year on a tagless document | 12/15 | 11/15 | −6.67 [−20.00, +0.00] | 1/0 |

| Exact year by Finder tag class | Separate | Combined | Difference in pp [95% interval] | Separate only / combined only |
|---|---:|---:|---:|---:|
| year | 29/38 | 28/38 | −2.63 [−13.16, +7.89] | 3/2 |
| year+DU | 3/9 | 2/9 | −11.11 [−33.33, +0.00] | 1/0 |
| year+month | 80/88 | 77/88 | −3.41 [−7.95, +0.00] | 3/0 |

Of the six false explicit years unique to the combined path, four replaced a
correct estimate with a wrong text year and two chose a wrong text year where
the separate trace chose the correct one. The app's text rule found a year
candidate in all six, so they were outside the default date-image trigger.
The separate path made 23 estimates and used text evidence 108 times, versus
11 and 122 for the combined path. Both traces parsed on all 150 documents.
The 35 date-image calls used 52 JPEGs and all parsed.

A **false explicit year** is a written year that disagrees with the owner's
tag and lacks `Date Uncertain`. A **wrong own-evidence year** disagrees with
the tag and came from text or image evidence, even if flagged. The 15
documents without a single reference year do not establish that no date
appears on the page. Their fill counts are descriptive. None overlaps the
owner-ruled undated sheet by document ID.

Both quote-verified sent-with proposals pointed to covers outside the panel.
Each enclosure had its own text date, which the app retains when a cover has
a date. Neither branch wrote a Sent With date in this replay. A synthetic
cover-and-enclosure pair verified inheritance and the Sent With date using the
same Swift replay. The panel supplies no independent reference for cover,
confirmed folder, or manual phone dates.

## Measurement card

- **Truth.** The 135 years and 93 months are the owner's first-page Finder
  tags, read by the lead benchmark's existing reference code. These reflect the
  owner's cataloguing, including estimates. They can disagree with a visible
  date. The recipient, sender and sending-place references come from GPT
  5.6 Luna and Claude Sonnet 5 drafts, adjudicated by Sonnet 5, with owner
  rulings folded in. Item fields use the amended owner sheets and the Gemini
  3.7 Flash and GPT 5.6 Luna drafts, with Gemini 3.7 Flash resolving disputes.
  The scored Gemini family is outside the entity draft families and inside the
  item-field draft family. The field scorer excludes 3 prior
  orientation exclusions and the reference's unresolved cells. [Entity
  drafts](ent-truth.md), [owner entity rulings](ent-truth-owner.md),
  [item-field reference](item-fields-retruth.md), [lead panel](metadata-unified-lead-all-arms.md).
- **Selection.** The exact first 150 documents of the frozen lead order
  (110 base, 30 clipping and
  10 handwritten). Order SHA-256
  `f086bad769a6832ecf4032a65cb9f25655d5539bda0327ae68c4e15cbfd6d780`. The three seed documents were chosen
  for reference coverage. The rest follow the lead study's seeded draw by stratum.
- **Comparison.** Frozen Apple Vision text and the lead panel's cached
  neighbour openings, with month-first numeric dates, default date bounds and
  vocabulary, and the conditional date-image setting. Swift rendered the
  production prompt and encoded 339 combined image slots
  via `ImageEncoding.uprightJPEG`. The first eight and last two rule caps the
  1,600 px long edge images. The date image branch uses the first two pages at
  2,400 px. Both encodings use upright JPEG at quality 0.9 and never upscale.
  Three slots retain the lead panel's fallback to page-1 rendered pixels after
  the original JPEG pairing was rejected. All other slots use the matched original.
  The cached separate item-field comparator uses the earlier JPEG encoding at the
  same nominal size, and the cached tagging comparator uses the earlier tagging
  prompt. Their request hashes matched before scoring.
  The aggregate request SHA-256 is `834ea4bb7dc8e5ac4e5a006fc74b1f1d7bad864a70092885a5d2ccf34c56cea1`.
- **Noise.** Pairing resamples documents with both arms together. Item and date
  intervals use 10,000 draws. Entity intervals use the lead scorer's 2,000 draws.
  The historical 8k repeat is the only repeat here. A zero-width interval on
  identical rows describes the observed panel. It cannot bound differences on
  new documents. Small field strata and common folder context limit generalization.
- **Scope.** This is a replay of the shipped request and date logic on a selected
  panel, with up to three cached neighbour openings from the original benchmark
  where available. A full folder run can have more neighbours or a confirmed
  folder date. It covers the gateway image path on frozen Vision OCR. It leaves
  live OCR, other backends, other collection policies, and full processing
  latency outside the comparison.

The private cache retains exact prompts, response receipts, and SHA-256 fingerprints.
Use `metadata_gateway_replay.py prepare` to regenerate image derivatives and
`metadata_gateway_replay.py score` to reproduce the aggregate from the local cache
without making inference calls.
