# Gemini 3.8 Flash against 3.7 Flash on owner pages: dating image step and held-out rotation (W46.model-sweep-owner-gemini)

Gemini 3.8 Flash (revision `google/gemini-3.8-flash`, the only one that answered) on the owner's Google AI Ultra plan through Colab's model proxy (google.colab.ai._OpenAI (model proxy, OpenAI-compatible)), 240 replies, $0 (no API key; the W46.model-sweep ledger stays at $2.879 of $7). The requests are the frozen ones the 3.7 arms were scored on, byte for byte, with the model name swapped (`model_sweep_relay.py`). Colab refused `reasoning_effort` on the rotation request, so 3.8 answered rotation at its default reasoning; the dating request carries no reasoning setting and went whole. Scored by `model_sweep_ultra_score.py` from replies in hand.

## Verdict

- **Dating.** With 3.8 as the image step on 3.7's trace replies, the route gets the owner's year on 57.1% (52/91) of the owner documents whose year is not in their own text, against 58.2% (53/91) with 3.7 (3.8 alone right on 0, 3.7 alone on 1, sign test p = 1.0). On all 227 scored owner documents: 183 against 184 (p = 1.0). False explicit years on the undated set: 15.6% (14/90) with 3.8, 15.6% (14/90) with 3.7.
- **Rotation.** The held-out cloud rule (Vision and PP-LCNet agree, else the model) with 3.8: 116 of 119 pages right at all four turns, 3 wrong at any turn; with 3.7: 116 and 3. On the 45 escalated turns alone 3.8 answers 38 right, 3.7 38 (3.8 alone 0, 3.7 alone 0, p = 1.0).

## Dating: the image step

The image request is `date_image`'s prompt on the document's upright 2,400 px pages (temperature 0, the same output cap). It was sent where the document's own text has no year candidate (step 2) and on the owner's 122 that W46.date-image-paid sent to 3.7, so the two readers are compared reply for reply.

| | Gemini 3.7 route | 3.7 trace, 3.8 image |
|---|---|---|
| Owner, year not in text | 58.2% (53/91) | 57.1% (52/91) |
| All owner documents | 81.1% (184/227) | 80.6% (183/227) |
| Image-class years right | 81.8% (9/11) | 77.8% (7/9) |
| Certain years flagged Date Uncertain | 14.9% (27/181) | 16.0% (29/181) |
| Uncertain years left unflagged | 37.5% (15/40) | 37.5% (15/40) |
| Undated set, false explicit year | 15.6% (14/90) | 15.6% (14/90) |
| Image calls on the set | 115 | 115 |

Reply for reply (179 requests both answered; 179 sent to 3.8): 3.8 gave a parseable reply on 179, 3.7 on 179; each names a quoted own date on 68 (3.8) and 69 (3.7); where both name one they agree on the year 67 times and differ 1 times. 120 of the 179 replies are the same text character for character once whitespace and code fences are set aside; the rest differ in wording (a quote's punctuation, a `where` label) far more often than in the year. On the owner documents with a tagged year (119), the reader's own year matches the tag on 51 (3.8) and 52 (3.7), wrong on 9 and 9 (3.8 alone right 0, 3.7 alone 1, p = 1.0); on the step-2 documents among them (55): 12 against 13 (p = 1.0).

3.8's replies: finish {'stop': 179}, median 3.95 s a reply through Colab's proxy (not the API's latency), median 138 output tokens.

On the bench's date-image measures (`date_image.score_one`; the owner's 122 W46.date-image-paid sent to 3.7, 118 of them in this frozen set), the reader's own year matches the tag on 51 (3.8) and 52 (3.7), within a year on 58 and 58, and a quote carries the tagged year on 55 and 56. (3.7 scores 52, 58 and 56 on all 122 in date-image.md; the same code reproduces those figures.)

## Rotation: the held-out cascade's cloud escalations

119 held-out pages, four turns each. The cloud rule asks the model only on the 45 turns where Vision abstains or disagrees with PP-LCNet; the 61 turns asked also hold every turn of the pages two local routes agree are stored turned (a third-family check). Scored against the owner's checked turns (10 pages, `rotation-heldout-owner.json`).

| Rule (119 pages) | Pages right at all 4 | Pages wrong at any | Turns exact | Turns wrong |
|---|---|---|---|---|
| Vision = PP-LCNet, else flag ($0) | 104/119 | 2/119 | 89.5% (83.8-94.5) | 1.1% (0.0-2.9) |
| … else Gemini 3.7 Flash | 116/119 | 3/119 | 97.5% (94.1-100.0) | 2.5% (0.0-5.9) |
| … else Gemini 3.8 Flash (Ultra) | 116/119 | 3/119 | 97.5% (94.1-100.0) | 2.5% (0.0-5.9) |

Answer for answer on all 61 turns asked: exact 50 (3.8) and 50 (3.7), wrong 11 and 11, abstained 0 and 0; the same answer on 61. 3.8 misses under the rule: box:SC0122:002@0:axis, box:SC0122:002@90:axis, box:SC0122:002@180:axis, box:SC0122:002@270:axis, replaced:840dcd77e3a75661@0:axis, replaced:840dcd77e3a75661@90:axis, replaced:840dcd77e3a75661@180:axis, replaced:840dcd77e3a75661@270:axis, replaced:cebc4714d8d8edc7@0:flip, replaced:cebc4714d8d8edc7@90:flip, replaced:cebc4714d8d8edc7@180:flip, replaced:cebc4714d8d8edc7@270:flip; 3.7: box:SC0122:002@0:axis, box:SC0122:002@90:axis, box:SC0122:002@180:axis, box:SC0122:002@270:axis, replaced:840dcd77e3a75661@0:axis, replaced:840dcd77e3a75661@90:axis, replaced:840dcd77e3a75661@180:axis, replaced:840dcd77e3a75661@270:axis, replaced:cebc4714d8d8edc7@0:flip, replaced:cebc4714d8d8edc7@90:flip, replaced:cebc4714d8d8edc7@180:flip, replaced:cebc4714d8d8edc7@270:flip. Median 4.47 s a reply for 3.8 through Colab, 4.73 s for 3.7 on the gateway.

Stored-turned pages (two local routes agree), the offset each reads:

| Page | Local routes | Gemini 3.7 | Gemini 3.8 | Owner |
|---|---|---|---|---|
| `box:IllustratedReview:016` | 180 | 180 | 180 | 180 |
| `box:IllustratedReview:074` | 180 | 180 | 180 | 180 |
| `box:SC0122:002` | 90 | 90 | 90 | 0 |
| `box:SC0122:027` | 90 | 90 | 90 | 90 |
| `box:SC0122:182` | 270 | 270 | 270 | 270 |

## Measurement card

- **Truth.** dating: the owner's date tags on his 300 (year, and Date Uncertain for the flag rates), and for the undated set his page-date rulings where he ruled and the Gemini 3.7 image pass's own reading elsewhere (so 3.7 is partly its own judge there; reported apart in date-route-pipeline.md). Rotation: the owner's checked stored turns of the held-out pages, the turn applied being known by construction.
- **Selection.** the frozen sets the 3.7 arms were scored on (date_route_pipeline targets: no year candidate in the own text, or among the owner's 122 sent to 3.7; the held-out rotation set's escalations and stored-turned turns), never chosen by either model's answers.
- **Comparison.** the same request bodies byte for byte, the model name swapped; the same trace replies under both dating rows, so they differ by the image step alone; 3.8 answered rotation without `reasoning_effort` (Colab refused it), so its rotation arm is 3.8 at its default reasoning against 3.7 at low.
- **Noise.** one run each at temperature 0. The dating rerun floor is a same-year rate of 94% between two identical runs (date-undated.md), so a gap of a few documents is inside it; paired gaps by an exact sign test on the discordant pairs, Wilson intervals on single rates, page-clustered intervals on turn rates.
- **Scope.** 3.8 Flash on the Ultra plan's Colab proxy, not the paid API the app calls (the same model name; latency and any proxy-side settings are not the API's); owner pages only (the public counterparts are not rerun); the dating trace step stays on 3.7, so the full 3.8 route is not measured end to end. The proxy names the model `google/gemini-3.8-flash` on every reply and lists it beside 3.6 Flash, 3.5 Flash-Lite and 3.1 Pro (no 3.7), and the replies differ from 3.7's in wording and timing; that it serves different weights from 3.7 is the proxy's statement, not something these replies can prove.

