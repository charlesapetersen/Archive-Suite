# ArchiveOCRBench

What the bench has measured, as one page you can read and share. It has seven parts:

1. **OCR.** The W41 OCR panel: twenty-five hosted routes read the same 96 adjudicated truth pages, and each is
   scored for accuracy (NES) against its price per 1,000 pages, overall and separately for typewritten, printed and
   handwritten pages, plus tag-subset charts (`tag_charts`) for clippings (13 pages), tables (12 pages) and table
   forms (4 pages; mixed pages at 2 of 96 stay too few to chart). Four more routes ran the same pages on our own hardware: Qwen3-VL 8B at 4-bit, LightOnOCR-3-4B at 8-bit and
   Qwen3.5-9B at 4-bit on the owner's Mac, drawn in the free column, and Qwen3.6 27B at fp8 on one L40S on Stanford
   FarmShare, which is too large for the Mac and so is priced at OpenRouter's rate for the same model. Every other
   FarmShare run of the 96 pages in `farmshare/truth/` is on the same four charts (added 2026-10-21): □ when
   OpenRouter sells the model, priced at its rate for the run's tokens; ✶ when it does not (GLM-OCR, LightOnOCR-3,
   PaddleOCR-VL 1.5, PP-OCRv6, CHURRO-3B, Qwen3.5 4B), drawn in the free column as having no hosted price, free on
   a university cluster, with its GPU-hours in the tables. Part 1 opens with the ranking table (W46.ocr-rescore-
   offline, 2026-10-30): NES on the pages each route answered, the headline, with its failures beside it (provider
   or the model's own: caps, refusals, empty answers), strict NES, the paired difference from Qwen3.6 27B on pages
   both answered, p081 apart (the owner cannot correct its truth) and "96 only" for each route that has not read the
   895 itself. Part 5's difficulty fit, rankings and cascades keep the 29 routes they were built on (`build.py`
   passes them to `difficulty.analyse`), so Gemini 3.7 and the cluster runs other than FarmShare's Qwen3.6 27B are not in part 5.
2. **Segmentation.** How well each approach splits a box of photographs into documents, on the two locked test
   boxes (Stanton and RG 165, 363 pages): pages in the exact document with no checking, against price; and, in a
   checking chart (`#seg-check-canvas`, `W49.bench-seg-check-chart`, grouping and labelling coincident routes such
   as Claude only and Claude with ChatGPT) and table, the checks per 100 pages each needs, the pages right after
   checking, and the errors left unflagged.
   [One matched GLM c3 repeat](../ArchiveProcessor/segbench-results/seg-glm-c3-rerun.md) measures run-to-run
   movement at the frozen level. The charts use the original run and show the repeat figures beside them.
3. **Handwriting on the Mac.** The on-device handwriting readers the Vision OCR lab measured on its own 19
   handwritten truth pages, as missed and added words. A different truth set and score from part 1; the pick and
   runner-up are also on part 1's charts as Mac routes, scored by NES (W41.mac-local-hw).
4. **FarmShare.** Open-weight models served on Stanford's FarmShare GPUs, one L40S each: the same 96 truth pages
   scored as part 1 scores them, with photos an hour and, for each model too large for the Mac, its price at OpenRouter's rate; NewsBench's
   newspaper pages read whole and through a layout detector, scored by NewsBench; and a 2,000-page run on the real
   corpus. Read from `ArchiveProcessor/segbench-results/farmshare/` (`build.py` → `farmshare()`).
5. **Difficulty and cascades.** Part 1's routes ranked on the pages they answered, apart from their failures, with a
   page-difficulty measure that never reuses the route being judged; where failures fall; cheap-first cascades
   simulated from the measured readings, with a split-half check on choosing them; and the signals that flag an
   answered page that is wrong (W41.bench-difficulty). With it, the Vision OCR lab's page sorter (newspaper,
   photograph, handwriting, other, from Apple Vision's reading; no model, no paid call) on the panel's pages and the
   bulk pilot's, as a label that does not depend on the route being judged and as a routing rule
   (W41.bench-vision-kind). The full report is `difficulty.md`. Beside it, a page-kind classifier for the Processor
   (hand, forms and tables, low resolution) measured on 184 labelled page images, with the reading accuracy a wrong
   kind costs under the model guide, read from `ArchiveProcessor/segbench-results/kind-classifier.json`
   (W41.bench-kind-classifier; the full report is `kind-classifier.md` there).
6. **Dating.** How well the tagging call dates a document: the app's `generateTags` prompt and default model on 300
   whole corpus documents, scored against the owner's own year, month and Date Uncertain tags. Read from
   `ArchiveProcessor/segbench-results/date-tagging.json` (W41.date-tag-measure; the full tables are
   `date-tagging.md` there). Beside it, the staged pipeline (rule candidates, a chooser, propagation, the residue
   to Qwen3.6 27B with a quote checked) against one shot, from `date-traceable.json` (W46.date-traceable;
   `date-traceable.md`).
   The [unified metadata benchmark](../ArchiveProcessor/segbench-results/metadata-unified-lead-all-arms.md)
   reports dates proposed before the trace and propagation, along with entities and item fields. It compares
   GPT‑6.2 Astra and GPT‑6.1 Terra with the Claude arms on the same frozen 150 documents, with and without page
   images alongside the Apple Vision text. On its separate 135-document year-tagged panel, with images,
   Astra matched 121 years exactly (Fable 119) and Terra matched 122 (Haiku 115).
   The [shipped gateway replay](../ArchiveProcessor/segbench-results/metadata-gateway-replay.md) uses the
   same frozen 150 documents and reports final date tags, false explicit years, and paired comparisons
   with the separate recipient and item-field calls.
7. **Public truth sets.** The reference routes (Gemini 3.8 Flash, Qwen3-VL 235B, and Apple Vision on the
   Latin-script pages) on 440 pages of published transcriptions in seven strata: Dutch and Romance archival hands,
   German Kurrent, charters before 1600, early print with Fraktur, Arabic manuscripts, Greek minuscule and Hebrew
   book hands. Scored by stratum with the 96's prompt, image size and scorer; scores only, no page images. Read
   from `ArchiveProcessor/segbench-results/bench-corpus/` (`routes.csv`, `routes-paired.json`, `manifest.jsonl`),
   written by `scripts/segbench/corpus/routes.py report` (W43.corpus-build). The frozen inventory now has
   **895 pages in fifteen strata**, adding English handwriting, typescripts, registers, newspapers, Cyrillic,
   Chinese and Devanagari (W43.corpus-build-more). The original hosted reference routes cover 440 pages.
   Gemini 3.7 Flash, Gemini 4 Hydrogen, GPT-6.2 Sol and GPT-6 Luna attempted all 895. Part 7 shows the inventory separately
   from the original results. Below it, the open-weight models read on FarmShare on all 895 pages, native-prompt and panel-prompt routes
   labelled apart, a review baseline (`open-sweep-20261019.csv`, written by `corpus/farmshare_expanded_report.py`;
   receipts in `data/open-sweep-20261019.json`), and the open models built for the hardest scripts (`specialists.csv`, written by
   `corpus/specialists.py report`, W43.script-specialists). Page-level image-hash overlap between CHURRO-DS's
   1,170 test pages and the 895 (`bench-corpus/churro-overlap.json` / `.md`, `W46.ocr-churro-overlap`, 24/895:
   16/440 and 8/455) is attached to the Gemini and Churro public rows. The
   [Devanagari comparison](../ArchiveProcessor/segbench-results/bench-corpus/family-coverage-20261126.md#n6-after-excluding-churro-ds-test-image-matches)
   gives scores before and after excluding eight test-image matches from the Naval Kishore Press sample.
   Both `site/` (Part 7 `#pub-world-era`) and `public/` (the **Global Scripts & Eras** tab) also render an interactive
   region-by-era coverage and local-vs-cloud performance pane built from `panel-data.json` (`W52.bench-world-era-pane`),
   showing mapped strata from the frozen 895 and the active extension manifest (`manifest-ext-v1.jsonl`).
   The [expansion plan](../execution-plans/items/W52.bench-lang-script-expand.md#open-replacements-for-retired-strata)
   tracks replacement targets for retired draws.
   The [script-specialist catalog](../ArchiveProcessor/segbench-results/bench-corpus/script-specialist-catalog.md)
   records the weak map strata, open-weight candidates, training overlap and evaluation queue.

   Map placement is maintained separately in [`data/world_era_provenance.json`](data/world_era_provenance.json), the
   single source of truth for each stratum's coordinates, human-readable place, precision tier, and auditable basis.
   Run `python3 -m unittest discover -s ArchiveOCRBench -p "test_world_era_provenance.py"` after changing a manifest or
   adding a stratum. The gate checks map coverage against the registry and active inventory. It also checks
   coordinates, public field content, and that every mapped stratum has a documented location or regional anchor.

It is kept current: a change that commits a measured OCR or segmentation result updates the bench in the same
commit (owner, 2026-10-15; the rule is in the root [`CLAUDE.md`](../CLAUDE.md)). Presentation ideas not yet
built are in [`POTENTIAL_FEATURES.md`](POTENTIAL_FEATURES.md).

The typed placement table compares ways of retaining words missed by the Apple Vision layer. It reports
PDFKit line selection, page 1 Find recall, and recall with the highlight at the word, on the same cached
pages and readings. [Measurement card](../ArchiveProcessor/segbench-results/place-print-vision-hybrid.md).

Part 2 also reports the public/easier CREST and Lincoln segmentation boxes separately, from their frozen
`public-segmentation/*-scores.json` files. Every supplied page was audited before collection; source gaps
and ambiguous wrappers are disclosed beside the figures. W46.seg-lincoln-cloud-paid adds the completed
Claude cue arm's gateway holes, Gemini windows and whole streams on both boxes, and GLM windows on CREST.
Lincoln GLM failed the unchanged gap validator twice at pages 163–169; its remaining windows stopped and
the table shows the failure and attempted-call cost without a numeric full-box score. Lincoln's whole reply
required a SHA-specific repair of two opening array brackets, with all decisions unchanged. Whole-stream
images use JPEG quality 45, so the window comparison also changes encoding and photo assumptions.
`seg-lincoln-gateway.json` joins each completed public route's field metrics, additional gateway calls,
mean response time and estimated token cost into that table. Gateway costs use checked list rates,
including reasoning, because the gateway supplies no bill; they are explicitly estimates. The Claude cue
row combines plan replies and 9 gateway windows on CREST (2 more on Deaver are in the full report).
GPT-6.2 Sol uses the c3 window prompt at low reasoning effort through the ChatGPT subscription.
Its row covers all 44 CREST and 88 Lincoln windows and reports median time per valid CLI reply.
[GPT-6.2 Sol measurement card](../ArchiveProcessor/segbench-results/seg-public-c3-chatgpt.md).
The collection-facts panel (W46.seg-context) reads `seg-context.json`: the 27B teacher and trained 2B on
CREST, Lincoln and the two test boxes, each window with and without a COLLECTION FACTS block, beside the
gap votes a plain rerun flips (the noise floor).
The window panel (W46.seg-window-modality) reads `seg-window-modality.json`'s `pooled` rows: the trained 2B at
window sizes 3 to 10 and the whole folder, with images and text-only, on the development boxes, and the 2B, 4B
and teacher voting over six runs on the test boxes and Lincoln. A whole-folder cell the 2B never answered
parseably stays blank; any other incomplete cell stops the build.

The Mac training comparison (W46.seg-general-train) reads the completed aggregate from
`segbench-results/seg-general-train.json`. Its panel covers the shipped 8-bit 2B and four training recipes
on the same six boxes, with coverage, false splits, missed starts, and exact grouping on resolved pages.
The paired table counts each model's errors on the known gaps both models answered.
The shared-error table reads the cached-reply replay counts from `segbench-results/seg-general-scale.json`.

The sealed five-box replay (W46.seg-general-eval-ship) reads `segbench-results/seg-general-eval-ship.json`.
It compares the shipped c1 weights, the shipped weights with the c3 prompt, and the seed-47 c3 challenger
against agreement between private GPT-6.2 Sol and Gemini 4 Hydrogen subscription replays. Seed 47 cut the
simulated checking load from 64.35 to 30.09 per 100 test-shelf pages and reached 100% after-review exactness,
but its raw exact grouping fell from 100% to 84.6% on the historical-papers box and added one false split.
The explicit no-material-regression bar therefore keeps shipped c1 as the default; see the [measurement card](../ArchiveProcessor/segbench-results/seg-general-eval-ship.md)
for the per-collection table, bootstrap interval and Mac resource audit.

The teacher check in part 2 reads `seg-kit-c3-chatgpt.json` and `seg-kit-c3-gemini.json`.
Sol, Astra and Gemini answered the same 179 c3 windows per model across Sasha, the Illustrated
Review, and SC0122. The [GPT-6.2 measurement card](../ArchiveProcessor/segbench-results/seg-kit-c3-chatgpt.md)
and the [Gemini measurement card](../ArchiveProcessor/segbench-results/seg-kit-c3-gemini.md) give the
relabel-screen targets, the historical references, and paired document intervals.

The December 5 reference corrections are reflected in NES and word F1 for all 61 routes in `ocr-pages.csv` and both table-only FarmShare variants. Separate experiments scored on an older reference retain the “earlier truth” label. [Measurement card and offline replay results](../ArchiveProcessor/segbench-results/ocr-96-rescore-truth-fixes.md).

The LayoutLMv3 comparison in part 7 reads `licence-freed-rest.json`. It shows ink coverage and retained
Vision words for LayoutLMv3 and PP-DocLayoutV3, including a replay of the outside-region newspaper fallback.
HunyuanOCR-1.5's historical points remain in the OCR charts with its retirement recorded in the table note.
[Results and measurement card](../ArchiveProcessor/segbench-results/licence-freed-rest.md).

## Gemini 4 Hydrogen

The Processor 1.1 Cloud preset recommends Gemini 4 Hydrogen for Gemini and OpenRouter accounts.
When no model has been selected for the provider, the app uses Hydrogen for page OCR and the
text-only unified metadata request. Saved selections continue to choose their own model.
Gemini 3.8 Flash remains the faster, lower-cost option. In the 96-page API comparison, the median
was 6.3 seconds per page with Hydrogen and 4.8 with Flash. The reported usage at the then-current
list prices cost $11.39 and $3.22 per 1,000 pages, respectively. The app's pre-run estimate uses its
own page size assumptions and assumes uncached input. [96-page AI Studio measurement](../ArchiveProcessor/segbench-results/gemini4-hydrogen-96.md).

| Configuration | Model and request | Rates per million tokens |
|---|---|---|
| Measured public OCR, 3 December 2026 | Antigravity CLI subscription, Gemini 4 Hydrogen (Low). The CLI opened each frozen JPEG and received the benchmark transcription prompt. | $0 in marginal API charges |
| Processor direct Gemini | Google AI Studio Gemini API, `gemini-4-hydrogen`, `generateContent` for interactive OCR and metadata. OCR uses the app's prompt and image settings. Unified metadata sends text. Low is the default, and OCR offers High. Direct batch is supported. | $1.50 input, $7.50 output including thinking, $0.075 cached input. Batch is half of each. |
| Processor OpenRouter | `google/gemini-4-hydrogen`, pinned to standard Google AI Studio with fallbacks off. It uses the app's OCR prompt and image settings, and sends text for unified metadata. Low is the default, and OCR offers High. | $1.50 input, $7.50 output including thinking, $0.075 cached input at catalog rates. |

Both API configurations have a 1,048,576-token context. The standalone dating image step and the
gateway's combined metadata image request continue using their existing gateway model.
[Google model and pricing](https://aistudio.google.com/docs/models/gemini-4-hydrogen#pricing)
· [OpenRouter endpoint catalog](https://openrouter.ai/api/v1/models/google/gemini-4-hydrogen/endpoints).

### Public OCR measurement card

| Result | Pages | Text similarity |
|---|---:|---:|
| All fixed public pages, counting unparsed replies as zero | 895, of which 891 parsed | 79.83% |
| Answered pages only | 891 | 80.19% |
| Hydrogen vs Gemini 3.8 Flash where both answered | 418 matches within the 440-page reference subset | +3.63 points, 95% interval +2.45 to +4.85, permutation p = 0.0001 |
| Hydrogen vs Gemini 3.7 Flash where both answered | 875 matches within the full 895 pages | +2.12 points, 95% interval +1.37 to +2.88, permutation p = 0.0001 |

- **Truth and selection.** All fifteen strata from the frozen public manifest, including the original
  440 pages and the 455-page extension. Readings use the existing source transcriptions. Their
  punctuation, diacritics and layout conventions vary across strata.
  [Corpus and reference provenance](../ArchiveProcessor/segbench-results/bench-corpus/README.md).
- **Comparison.** The paired figures compare the same page IDs and frozen JPEGs where both routes
  returned parseable text. Gemini 3.8 Flash is the cached 440-page cloud-panel reference, and Gemini
  3.7 Flash is the cached full public-panel API result. The all-page 3.7 score was 77.17%.
- **Scoring and uncertainty.** Normalized edit similarity (NES) measures closeness to the reference
  text. The paired intervals resample pages and the permutation test swaps scores within pairs.
  The study compared observed configurations with different serving routes and request settings.
  Four Hydrogen replies did not parse. Some strata favored Gemini 3.7 Flash, including the 15
  newspapers (96.81% vs 92.57%). The public result supports the model choice and leaves app-route
  accuracy to a matched evaluation of the actual API requests.
  [Per-stratum results](../ArchiveProcessor/segbench-results/ocr-hydrogen-complete.md)
  · [Scoring script](../ArchiveProcessor/scripts/segbench/ocr_hydrogen_public.py).

### Unified metadata evidence

The lead panel's Hydrogen arm used Antigravity at Low with text and 1,600 px page images.
It answered all 150 documents. The published proposal scores were 0.906 sender F1, 0.940
recipient F1, 0.882 city F1 and 123/135 exact proposed years (91.1%). Recipient F1 was
0.015 lower than the first separate 8k Gemini 3.8 Flash call (paired 95% interval −0.080 to +0.049)
and 0.008 higher than its repeat (−0.051 to +0.070), on the matched correspondence panel.
[Lead panel](../ArchiveProcessor/segbench-results/metadata-unified-lead.md)
· [Pass 21 review](../execution-plans/processing-review/measure-reviews/2026-12-06.md).

On the same 150 documents, the production Gemini 3.7 Flash gateway replay scored dates after the
app's evidence checks and propagation. The combined image request gave 107/135 exact final years
and 18/135 false explicit years, versus 112/135 and 13/135 for separate calls. Both gave 75/93
correct months and 72/93 exact year and month. The paired exact-year difference was −3.70 points
(95% interval −8.15 to +0.74). Recipient F1 was 0.882 for the combined request against 0.955
and 0.932 in the separate 3.8 Flash runs on 67 matched documents. Both intervals crossed zero.
Publication dates and bylines favored the separate item call. Publication names, titles and
recipient places favored the combined call on this panel.
[Final dates and matched fields](../ArchiveProcessor/segbench-results/metadata-gateway-replay.md).

An offline replay on 6 December used the same frozen documents, Swift evidence checks, inheritance
rules and conditional 3.7 Flash date-image replies for all arms. Hydrogen and the Gemini 3.8 Flash
lead arm supplied cached 1,600 px combined-image replies. The Gemini 3.7 gateway comparison used the
production combined-image replies. All three parsed on 150/150 documents. The replay added $0 in
API charges.

| Final field | Hydrogen subscription image | 3.8 Flash API image, lead arm | 3.7 Flash API image, production gateway |
|---|---:|---:|---:|
| Exact year | 111/135 | 107/135 | 107/135 |
| False explicit year | 18/135 | 17/135 | 18/135 |
| Month | 75/93 | 76/93 | 75/93 |
| Exact year and month | 72/93 | 73/93 | 72/93 |
| Sender F1, 68 matched | 0.906 | 0.868 | 0.837 |
| Recipient F1, 67 matched | 0.940 | 0.879 | 0.882 |
| Sending-place F1, 68 matched | 0.794 | 0.758 | 0.806 |
| Kind, owner-ruled cells | 37/39 | 37/39 | 37/39 |
| Title, owner-ruled cells | 80/85 | 80/85 | 80/85 |
| Byline, owner-ruled cells | 23/25 | 23/25 | 23/25 |
| Publication, owner-ruled cells | 35/39 | 36/39 | 36/39 |
| Publication date, owner-ruled cells | 25/28 | 25/28 | 25/28 |
| Recipient place, owner-ruled cells | 29/29 | 28/29 | 29/29 |

The Hydrogen final-year difference was +2.96 points against each combined route (paired 95% intervals
0.00 to +6.67 vs 3.8 and +0.74 to +5.93 vs 3.7). Recipient F1 was higher by 0.061
(0.024 to 0.109) and 0.058 (0.006 to 0.132), respectively. Sending-place F1 was lower than the
production gateway's. Final dates are measured against the owner's tags, including estimates.
The replay applies the app's rules to image-based replies. The new text-only Hydrogen API requests
have no matched accuracy measurement, so the benchmark does not assign these gains to either API route.
[Offline replay and pair scoring](../ArchiveProcessor/scripts/segbench/metadata_hydrogen_replay.py).

## Completeness rule

Owner, 2026-10-21: when the bench page is updated, everything measured that a chart can take goes on it. A route
enters every chart whose metric it was measured on, on the same pages and settings that chart uses; page sets are
never mixed (96-page figures on the 96-page charts, the 895/440/455 public figures on the public tables, the locked
test boxes on the segmentation test chart). Hosted routes sit at their measured price and Mac routes are free. A
FarmShare or other cluster run of a model OpenRouter sells is priced at OpenRouter's rate for its own measured
tokens (`data/inputs.json` → `openrouter_open_weights`, or a route's own `price`, each with the date read); a run of
a model OpenRouter does not sell is drawn in the free column with its own marker, labelled as having no hosted
price (free on a university cluster), with its GPU-hours shown, never as a free equivalent of a hosted route. The
page says what each marker means. Where a chart cannot take a measured route (it lacks the per-kind scores or the
per-page answers the chart needs), the route stays off and the page or this README says which and why. New FarmShare
truth runs are added as `own_hardware.routes` entries in `data/inputs.json`; `ocr_pages_export.py` then adds their
pages to `ocr-pages.csv`, and a new route that has read the 895 gets a `PUBLIC_TWIN` entry in `build.py`. Known gaps
today: part 5 (rankings, difficulty curves, cascades) covers the 29 routes it was fitted on, not Gemini 3.7 Flash or the cluster runs
other than FarmShare's Qwen3.6 27B. W46.ocr-ppocrv6-hands' line routes (kraken PP-OCRv6 on blla and on Vision lines, and
Vision's text of its own lines) read only the public L1-L3 and the owner's 21 hand and mixed pages, scored on the 18 of
the 96 (16 handwritten, 2 mixed; the three agreement-only letters are left out, as everywhere else, W46.hands-owner-pages):
they join part 7's stratum table as L1-L3 columns, but not the 895 table (no other stratum read), not the 96's four
charts, the ranking table or part 5 (no typed or printed page read), so their owner figures stay in their own panel.

The Apple Vision language-detection comparison in part 7 uses a paired table for the
562 non-English public pages and the owner cohorts. The two settings were compared
for this experiment, with the remaining English public strata outside its scope.
See [the measurement card](../ArchiveProcessor/segbench-results/vision-language-auto.md).

The printed OCR pilot in part 7 keeps the 22 selected public pages and the 96 owner
photographs in their own table. It includes six pre-reform Russian pages beyond the
895 and reports text accuracy, missing words, failures and reading order by material.
The two Tesseract readings of the 96 also appear on the accuracy charts, tag-subset
charts and headline ranking. Part 5 keeps its original fitted routes.
See [the measurement card](../ArchiveProcessor/segbench-results/bench-corpus/printed-panel-results.md).

The ChatGPT subscription panel compares GPT-6.2 Astra, GPT-6.1 Terra and GPT-6.2 Sol at low effort with
Gemini 3.7 Flash on the 96 owner attempts and a matched public sample of 150 pages, ten from each stratum.
It shows answer counts, accuracy, paired gaps and Codex timing. The subscription runs incurred $0 in
additional charges. The 150-page sample stays in its own table, and the Codex runs have no metered price
for the price charts. [Measurement card](../ArchiveProcessor/segbench-results/gpt-ocr-astra-terra.md)

The full public comparison in part 7 uses all 895 frozen pages. It shows Sol’s coverage and timing,
strict and answered NES, and paired differences against Gemini 3.7 Flash and Gemini 4 Hydrogen.
Gemini 3.8 Flash and Qwen3-VL 235B use the matched 440-page reference subset. The public accuracy
chart and heatmap include the full Sol run. [Measurement card and group scores](../ArchiveProcessor/segbench-results/gpt-subscription-ocr-full.md)

The full Luna comparison pairs GPT-6 Luna at low effort with GPT-6.2 Sol and Gemini 3.7 Flash
on the same 895 public pages and 96 owner pages. It includes coverage, strict and answered NES,
paired differences and attempt timing by group. The public chart and heatmap include Luna’s full
public run. [Measurement card and group scores](../ArchiveProcessor/segbench-results/gpt-6-luna-subscription-ocr.md)

The printed note reference pilot in part 3 compares GPT-6.2 Astra, GPT-6.1 Terra and Gemini 4 Neon on the
same 81 development pages. It reports marker recall and links that match by source page and destination type
after the same Archive Processor linker replays all three detectors' boxes. The GPT replies used included
ChatGPT subscription usage with $0 in additional charges. The [measurement card](../ArchiveProcessor/segbench-results/gpt-note-link-vlm-pilot.md)
gives the per-layout results and paired intervals.

The printed note holdout panel scores exact destinations in reopened Process Files PDFs from the
two reserved books. It shows how often the candidate located the printed markers, how many links
reached the exact footnote or endnote, and how many jumped to a wrong destination or put a link
on ordinary text. [Measurement card](../ArchiveProcessor/segbench-results/note-link-final-check.md)

The LoRA-400 follow-up uses the same reserved books and the same matcher, with LoRA supplying the
printed marker labels and positions. The table shows exact destinations, wrong-link rates on the
scored pages and full-book rendering and inference time on an A100. A separate four-page Mac probe
measures the 4-bit package's size, latency and memory. [Results and measurement card](../ArchiveProcessor/segbench-results/note-link-vlm-holdout-eval.md)

The strip-crop comparison reuses those two books as diagnostics. It shows exact links and wrong links
for corrected Vision, the raw LoRA-400 boxes, and the 300 DPI crop arms on the same scored pages.
[Crop results and measurement card](../ArchiveProcessor/segbench-results/note-link-vlm-localize.md)

The archive-label table gives per-field results for the external mlx-vlm Gemma route beside in-process Gemma and Apple
Vision with the benchmark parser. It keeps the 135 photos encoded by the Processor separate from the 60-photo Pillow
pilot. The raw-reader results, modeled proposals and measured app proposals have separate tables. The app-path table counts distinct box and folder labels as well as repeated turns. See [the label measurement card](../ArchiveProcessor/segbench-results/ct-gemma-route-fields.md).

W46.r1-foundation's Apple on-device model (macOS 27, `segbench-results/r1-foundation.json`) is on the 96's four charts
and the speed table as a free Mac route, with no app memory figure (the model runs in the OS). The speed table shows
its median, 9.5 s a page; the mean is 32 s, because the third of pages that loop to the 4,096-token cap take about 80 s
each. It is not in the ranking table, which reads `ocr-pages.csv` and has no per-page row for it. Its public figures
are 100 Latin pages drawn from the 440 reference set's four Latin-script strata (25 from each of L5-L8, where Vision's
readings are cached), not from the 895's nine strata, so they stay off the 895 and stratum tables and are reported
only in `r1-foundation.md`; it is not in part 5 (no per-page fit).

W46.ocr-ppocrv6-hands-paid's 0/8/16-line prompting panel is scaffolded but hidden while its run is
incomplete. The reservation guard stopped at $2.427833 against the $2.50 cap after 207 conditions
(195 successes, two content-filter refusals, ten retained old gateway failures); six Blackwell conditions
remain untouched. `segbench-results/ocr-ppocrv6-hands-paid.{md,json}` records cost/support and the cap
question, with no accuracy verdict. Its 71-page subsets support only this panel, not whole-96/895 rankings.

W46.ocr-new-open-boxes adds Unlimited-OCR and Nemotron-Parse 2.0 on both sets (one Sherlock card,
their in-process transformers routes) and the complete granite-docling-258M Mac arm on the 96. They join all
four OCR charts, the headline, speed tables and applicable scorer tables; the two cluster readers also join
part 7's 895/440/455 and stratum tables. They stay outside part 5's frozen fit. Granite's cluster pilot failed,
so it has no numerical public-set row. Its saved element boxes and the other readers' semantic block boxes
are inputs for W46.place-print, not measured line-selection results. Full report and provenance:
`ArchiveProcessor/segbench-results/bench-corpus/new-open-boxes-20261031.md`.

W46.seg-kit-truth-provenance qualifies the kit's SC0122 all-known rows as diagnostics against
partly teacher-drafted truth. Its separate owner-supported gap table reuses the committed local box
rescore: 30 known disputed gaps and 60 owner controls weighted to 158 agreed document gaps. These
are stratified-sample point estimates on a box the students trained on; the controls do not establish
owner-supported document-exact accuracy. Refresh without inference or pack access with
`python3 ArchiveProcessor/scripts/segbench/kit_gate_sherlock.py refresh`, then rebuild this page.
The writer validates route rows, support and estimator arithmetic and records the source SHA-256;
the builder rejects stale provenance. Sasha's held-out comparison is unchanged.

W46.ocr-family-coverage adds one reader from each of three families never measured, olmOCR-2 7B, Chandra-2 and
dots.ocr, on both sets (one Sherlock card each, vLLM in process), and CHURRO-3B's reading of the 455 public pages its
FarmShare run skipped: CHURRO's public row is now the full 895 (the 455 joined to the FarmShare 440). They join the OCR
charts, headline, speed and scorer tables and part 7's tables, outside part 5's frozen fit. The completed DeepSeek-OCR-2 and MinerU2.5-Pro rerun adds both readers' owner-photo
kind and tag charts and headline ranks using aggregate data. MinerU joins the public open-model sweep and leads
Chinese print. DeepSeek's public table shows its combined result, its 880 whole pages and its newspaper crop route
alongside the same-crop comparators. It uses a GPU marker with no comparable OpenRouter price. The frozen difficulty
fit and its per-page diagnostics use their existing inputs.
[Family rerun report](../ArchiveProcessor/segbench-results/bench-corpus/family-coverage-20261126.md#completed-rerun).

The [November document-reader survey](../ArchiveProcessor/segbench-results/bench-corpus/model-sweep-20261128.md)
records the new open and hosted candidates, provider revisions and first pilot panel. The
[Inkling 2 hosted pilot](../ArchiveProcessor/segbench-results/bench-corpus/inkling-2-hosted-pilot.md) compares
the pinned Small and Mini endpoints on six public pages. The
[Colab pilot](../ArchiveProcessor/segbench-results/bench-corpus/colab-model-sweep-pilot.md)
scores the same six-page panel. Part 7 shows both pilots' coverage and scores, with billed cost for Inkling
and load time for Colab.

Part 7 also shows the [Soma and OCRia reading follow-ups](../ArchiveProcessor/segbench-results/bench-corpus/colab-benchmark-gaps-20261129.md).
The rows give matched scores, coverage and paired intervals for each sample. OCRia's 96 owner photographs
are the full owner set. Both public samples are partial, and Soma's owner sample has 18 photographs.

Part 1 shows the [full OvisOCR3 comparison](../ArchiveProcessor/segbench-results/bench-corpus/ovisocr3-full-20261129.md)
on 96 owner photographs and 895 public pages, with cached local baselines and the matched newspaper crop
comparison. The [18-photo pilot](../ArchiveProcessor/segbench-results/bench-corpus/ovisocr3-owner-photo-pilot.md)
remains available under the full comparison.
Part 7 shows the [local newspaper crop pilot](../ArchiveProcessor/segbench-results/bench-corpus/paddleocr-newspaper-crop-pilot.md)
on the one public scan that capped in both whole-page Inkling runs.


The [PaddleOCR-VL-1.8 Mac screen](../ArchiveProcessor/segbench-results/bench-corpus/paddleocr-vl18-screen-20261216.md)
records the six-page smoke, a 30-page comparison across six strata, and the December release inventory.

## What is here

| Path | What it is |
|---|---|
| `build.py` | Builds both pages, panel data, and the difficulty report from committed results. `--check` verifies all four outputs. |
| `rebuild_generated.py` | Commits the generated outputs on their own, rebuilt from origin/main, and installs the pre-commit guard against mixing them with sources (see Rebuilding). `test_rebuild_generated.py` covers it. |
| `data/inputs.json` | The figures the panel reports do not hold, each with its source: route display names, the API price for Claude Sonnet 5.5 (input tokens counted, output from the subscription run), which routes have a batch price, and the names and machines of the routes on our own hardware (`own_hardware`). |
| `data/vision-ocr-handwriting.json` | The Vision OCR lab's handwriting figures, entered by hand from its repository with the file and commit they came from. |
| `difficulty.py` | Part 5's analysis, called by `build.py`: rankings, difficulty, cascades, flags. Standard library only; `test_difficulty.py` checks its statistics. |
| `difficulty.md` | Built. Part 5 as a readable report, every table included. |
| `data/panel-data.json` | Built. Every OCR route's score, answered pages and price for the four charts; every segmentation approach's test-box figures; the handwriting readers. |
| `site/template.html` | The chart page, with a `__DATA__` placeholder. |
| `site/index.html` | Built. The internal engineering page. |
| `public_export.py` | Selects aggregate measures and gives private labels public names using the same built data as the engineering page. |
| `public/template.html` and `public/index.html` | The public preview template and its built, self-contained page. |

## Where the data comes from

The scores and measured costs are not copied here. `build.py` reads them where the panel's scripts write them,
in [`ArchiveProcessor/segbench-results/`](../ArchiveProcessor/segbench-results/), so those files stay the one
record:

- `ocr-panel-cloud.md` and `ocr-panel-local.md`: the reports, with the overall scores, answered pages, the
  measured cost per page, and the scoring method and its limits.
- `ocr-panel-cloud-groups.csv` and `ocr-panel-local-groups.csv`: scores per page attribute. The page kinds come
  from the `kind` rows.
- `ocr-mac-local.md` and `ocr-mac-local-groups.csv`: Qwen3-VL 8B at 4-bit through MLX on the 18 GB M3 Pro
  (W41.mac-local-measure). The CSV holds its scores overall and per kind; the report's speed table gives the
  seconds a page and peak memory shown in the tables.
- `ocr-mac-local-hw.md`: LightOnOCR-3-4B (8-bit, its card's settings) and Qwen3.5-9B (4-bit, the panel's prompt)
  on the same Mac (W41.mac-local-hw). Their scores are in the same groups CSV; each has its own speed table,
  named in `data/inputs.json` (`report`, `speed`).
- `ocr-time-like-for-like.json` (W46.ocr-time-like-for-like): Apple Vision and every Mac reader timed on the same 16
  owner pages in one session, model load apart. The speed text of each Mac route adds this "like for like" figure
  beside its own report's 96-page median (the 16 are not the 96's page mix, so the two differ), and it is Apple
  Vision's only seconds a page. Qwen3.5-9B's figure is its own earlier reading of those 16 pages, labelled so.
- `farmshare/truth/<run>/summary.json` and `pages.csv`: Qwen3.6 27B on Stanford FarmShare. The charts use the
  fp8-KV run (`qwen3.6-27b-1849739`); the bf16-KV and fp8-at-load (`dyn`) runs are in the tables only. Scores
  per kind are averaged from `pages.csv` over the 96 accuracy pages (the agreement-only letters are read from
  `ocr_panel.py`), and `build.py` stops if that average stops matching `summary.json`. GPU-hours per 100,000
  photos come from its photos an hour. The newspaper results in `farmshare/news/` are charted and tabulated
  in part 4 (`#fs-news`, `W49.bench-news-chart`), plotting overall, broadsheet and page `1 − CER` across all
  FarmShare runs and published NewsBench references.
- `ocr-pages.csv` and `ocr-pages-agree.csv`: every whole-page route's score on every one of the 96 pages (kind, the
  kind the route said, Vision OCR's page kind, answered, why a failed page failed, NES, measured cost, word counts;
  the panels, the Mac, Gemini 3.7 through the gateway and every FarmShare and Sherlock run), and the NES between two cheap
  readers' texts on the same page. `scripts/segbench/ocr_pages_export.py` writes them from the panels' private
  caches; rerun it when a route is added or rerun, then `build.py`. Part 5 reads only these, and FarmShare's
  `bulk/summary.json`, `bulk/pages.csv` and `bulk/vision-kind.csv` for the bulk pages' failures and kinds.
- The Vision kind comes from `scripts/segbench/vision_kind/run.sh`, which builds a small tool against a vision-ocr
  checkout's `Sources/` (read only; the commit is printed) and writes into the private cache's `vision-kind/`;
  then rerun `ocr_pages_export.py`. The bulk pages' images are the bulk pilot's 2,400 px renders, kept on the Mac.
- `ocr-scorers.json` (`scripts/segbench/ocr_rescore.py`, W46.fix-ocr-scorers): every saved reading of the 96 and
  the 895 re-scored with the processing review's scorer additions (added and rewritten words, cMER, NewsBench's
  bag-of-words F1 and gap, the two-reader suspect check, OmniDocBench's reading-order edit). The page shows the
  whole-set rows of every route that answered; the strata, preservation, markup and restoration-only tables are in
  `ocr-scorers.md` only. `chaos-probe.json` (`chaos_probe.py`) is the altered-word probe on 20 typed owner pages.
- `gemini37-vs-38.md` and `-groups.csv` (`scripts/segbench/gateway_gemini.py report`, W46.fix-ocr-scorers-paid):
  Gemini 3.7 Flash through the Stanford gateway on the 96, in the cloud panel's two formats, so `build.py` draws it
  on the 96's charts. Its price is an estimate (the gateway returns no cost), and the route's name says so. Its
  pages are in `ocr-pages.csv` for the ranking table; the difficulty and cascade analysis leaves it out.
  `gemini37-public.md` (`scripts/segbench/ocr_gemini37_public.py report`, W46.ocr-gemini37-895-paid) is the same
  route on the 895, with the same settings and the reference routes' images; `ocr_rescore.py` scores it on both
  sets (family `gateway`), and its `PUBLIC_TWIN` entry gives the ranking table its 895 count.
  `ocr-truth-bias.json` (`ocr_truth_bias.py`, W46.fix-ocr-truth-bias) splits each route's word accuracy on the 96
  into the words both drafters agreed on and the words the owner adjudicated, strict and with line-end hyphen joins
  forgiven; the page shows it under the same section, with the blind owner check it feeds. That check's score is
  `ocr-truth-bias-score.json` (`ocr_truth_bias_score.py`, W46.fix-ocr-truth-bias-score), read into the same note.
- `ocr-panel-cloud-pilot.md`: the three-page pilot that came before the full cloud run.
- `enh-dewarp.json` (`scripts/segbench/enh_dewarp.py report`, W46.enh-dewarp): crop, dewarp or nothing before
  reading, and the app's own encoder, each image against the plain photograph on the 96, per reader (Apple
  Vision now; the three FarmShare readers when their run is fetched). The page shows its rows as a table; the
  round trip, curvature and hand-crop tables are in `enh-dewarp.md`, the UVDoc benchmark check in
  `enh-dewarp-uvdoc-bench.md`.
- `enh-ocr-input.json` (`scripts/segbench/enh_ocr_input.py report`, W46.enh-ocr-input): content-removing
  enhancement (shading division, GCDRNet, SBB, DocRes appearance and deshadow) before Apple Vision, PP-OCRv6,
  Qwen3-VL 8B, GLM-OCR on PP-DocLayoutV3 regions and Gemini 3.7 Flash through the Stanford gateway
  (W46.enh-ocr-input-paid, priced from its estimated tokens), on the 96, and the two-seed ResShift/NAF-DPM probe on the 30
  hardest pages. The page shows its summary rows as a table with a page-group picker; every arm read on all 96
  enters the four OCR charts (`enh-` ids, kept out of the difficulty analysis). Tag, repair-by-tag and gate tables
  are in `enh-ocr-input.md`.
- `capture-ladder.json` (`scripts/segbench/capture_ladder.py report`, W46.capture-ladder): the 96 under 16
  synthetic capture defects (Augraphy, motion, defocus, tilt, JPEG), read by Qwen3.6-27B and LightOnOCR-3 4B on
  Sherlock and Apple Vision on the Mac, each paired against its own plain image, and the capture-time signals' AUC
  against a 5-point loss. A section of its own with a reader picker; the defect images are degraded inputs, not
  routes, so none enters the OCR charts. Group tables are in `capture-ladder.md`.
- `rotation-routes.json` (`scripts/segbench/rotation_routes.py report`, W46.rotation-routes): every rotation route
  on the 96 and 20 pages each of six public strata, each turned four ways. The routes are local Vision as shipped,
  llmSingle and llmMajority (Gemini 3.7 Flash through the gateway), PP-LCNet doc_ori, Tesseract OSD and Qwen3-VL 8B
  and Qwen3.5 2B through mlx, plus the cascades scored from the same answers. A section of its own with a page-set
  picker; rotation is not OCR, so nothing enters the OCR charts. Stratum and error tables are in
  `rotation-routes.md`.
- `ocr-logprob.json` (`scripts/segbench/ocr_logprob.py report`, W46.ocr-logprob): LightOnOCR-3 4B and Qwen3.5-9B
  read again with token log-probabilities (mlx-vlm on the Mac for the 96, vLLM on Sherlock for the 96 and the 895).
  Part 5 shows each signal's AUC against an answered page under 90 NES and the 455's 20%-budget cascade into
  Qwen3.6-27B. Three of its four readings rerun routes already on the charts (same settings, NES within about a
  point) and add no chart route. The fourth, Qwen3.5-9B through vLLM on Sherlock with the panel prompt, is new: its
  96 are `farmshare/truth/qwen3.5-9b-49202328` (scored by `corpus/farmshare_truth96.py`), on the four OCR charts as
  `qwen3.5-9b-sherlock` at OpenRouter's DeepInfra bf16 rate. Its 895 (NES 48.3; 31.2 on the 440, 64.9 on the 455;
  237 caps) stay off the public tables, which are the open sweep's report (`open-sweep-20261019.*`), not a list
  routes can join; the figures are in `ocr-logprob.md`. Calibration, threshold and invariance tables are there too.
- `ocr-postcorrect.json` (`scripts/segbench/postcorrect.py score --results`, W46.ocr-postcorrect): Qwen3.6-27B on
  Sherlock correcting cheap readings in the NES 70-90 band of the 96 and of L1, L2, L4 and L6, with the image and as
  text only, trimmed and cap-guarded, beside the same model's direct reading from `ocr-scorers-pages.csv`; part 5's
  post-correction panel. A table panel, not chart routes: a corrector is a stage on another reader's text, not a
  reader. The figures are in `ocr-postcorrect.md`.
- `bench-corpus/regions-20261021.json` (`corpus/regions.py report`, W46.ocr-regions): whole page against
  DocLayout-YOLO regions, PP-DocLayoutV3 regions and overlapping tiles, four readers on L9/L4/L3/L1 (255
  public pages) and the 96. Its experiment section selects public strata and overlapping annotation groups;
  all twelve crop routes also enter the four eligible OCR charts using the exact panel-kind groups, including
  capped crop costs in Qwen's own-token OpenRouter-rate prices. Other readers have no hosted price and use
  the free-cluster marker. These crops ran on Sherlock, with 38 reused GLM pilot crops from FarmShare.
  Per-arm speed is unknown: concurrent job summaries combine all arms and both sets. Part 5 excludes them
  because they are absent from `ocr-pages.csv`. The JSON also holds a separate table-markup diagnostic;
  strict NES stays unchanged. `regions-20261021.md` gives provenance, limits and the unmeasured L4 cell arm.
- `bench-corpus/regions-orderfree-20261030.json` (`corpus/regions_orderfree.py`, W46.ocr-rescore-offline): the same
  stitched readings of the open readers and of Gemini 3.7 (`regions-gateway-20261028`) rescored with NewsBench's
  order-free bag-of-words F1, its order gap and the missed and added word rates, each arm paired with its own
  whole page; the regions table's order-free column. The 96's truth has no reading order, so the order-free loss is
  the one to quote there.
- `ocr-ppocrv6-hands.json` (`scripts/segbench/ocr_ppocrv6_hands.py report`, W46.ocr-ppocrv6-hands): kraken's port of
  PP-OCRv6 medium on kraken blla lines and on Apple Vision's line boxes, and Vision's own text of those lines, on the
  Mac's CPU, on the public L1-L3 (240 pages) and the owner's 18 hand and mixed pages of the 96 (`sets.owner_left_out`
  names the three agreement-only letters read but not scored), and fine-tuned on one hand. Part
  7's panel shows the item's own routes (the comparators in the file are already on the page; `build.py` stops if their
  L1-L3 figures part from the open sweep's), their paired differences, and every fine-tune row. Owner-hand rows are
  agreement with the drafters: that truth was drafted by models and only its hand places were owner-checked.
- `kind-atrium.json` / `.md` (`scripts/segbench/kind_atrium.py report`, W46.kind-mixed-support): part 5's
  mixed-signal panel. Point recall/precision cover 1,881 of the 2,000 bulk pages; the full-call sensitivity
  includes all calls in the 105 agreed-handwritten and 14 unsettled pages, with assumptions explicit. Finite
  completion bounds keep all 170 owner answers, fixed pattern quotas and the 39-page census intact; these are
  partial-identification bounds, not confidence intervals. The 25 singleton patterns include six one-page
  censuses and 19 with unjudged pages. The separate mixed-share estimate remains unchanged. ATRIUM TEXT is a
  candidate signal; the shipped hand/form classifier stays preferred.
- `mixed-switch-score.json` / `.md` (`scripts/segbench/mixed_switch_score.py`, W46.p18-mixed-switch-score):
  the Settings switch replay on the same 2,000 pages. Uses saved Vision features to apply the form decision and
  confidence floor, then the saved ATRIUM flag. The panel reports additional handwriting-reader candidates,
  eligible-page and full-draw recall, and the combined kind-plus-switch rule, using the original owner checks and
  completion bounds. The separate standalone signal is in `kind-atrium.json`.
- `options.md`: the segmentation approaches on the test boxes (manual, Claude, Gemini, ChatGPT, Claude and
  ChatGPT together), each at the flag level frozen on the development boxes, with their API cost.
- [ChatGPT c3 refit](../ArchiveProcessor/segbench-results/seg-magazine-c3-chatgpt.md): GPT-6.2 Sol at low effort
  through signed-in Codex, alone and with Claude's cached w1 answers. API prices are estimates from usage.
- `seg-boxes-score.json` (`seg_boxes_score.py score`, W46.seg-boxes-score): Gemini 3.7 Flash through the
  gateway, the shipped 8-bit Mac 2B, its bf16 source, the 4B and the 27B teacher on Sasha, Illustrated Review
  and SC0122, and the cloud route at three window offsets on Stanton and RG165. SC0122's draft diagnostics and
  owner-supported weighted gap estimates stay separate, with common mask/support counts and student training
  status. These are three different boxes from the 363-page segmentation test chart, so the figures stay in
  their own panel. The offset table gives all five ranges, including charged dollars per 1,000 input pages:
  each standalone offset counts its window attempts and retained allowances; shared windows count in each
  offset but only once in total experiment spend. The 3.8 cost alongside is a reference list estimate.
  `seg-boxes-score-local.json` (`score --local-only`) is kept as the SHA-pinned SC0122 owner-estimator source
  for `seg-kit-gate-sherlock.json`; the panel reads it only when the full file is absent.
- `cheap-models.md`: the three cheap segmentation finalists (GLM-5.3 Flash, GPT-5.6 Luna, Qwen3.5 Flash) at the
  98% bar's frozen level, and their cost over five boxes. `build.py` stops if its Gemini row stops matching
  `options.md`, which the report says it reproduces.

The handwriting part comes from another repository, so it cannot be read in place. Its figures are copied into
`data/vision-ocr-handwriting.json` from `HW-PANEL-2026-10-15.tsv` in
[vision-ocr](https://github.com/charlesapetersen/vision-ocr) at commit `bbf4370`; re-enter them if that file is
rerun.

The scripts that produced them are in `ArchiveProcessor/scripts/segbench/` (`ocr_panel.py`,
`ocr_panel_score.py`, `ocr_cloud_full.py` and their neighbours); each report ends with its reproduction steps.

## Rebuilding

```bash
python3 ArchiveOCRBench/build.py
```

Run it after any result it reads changes. The build and its `--check` mode need only the Python standard library.

**Generated outputs are committed on their own (owner, 2026-12-17; `W52.bench-ocrbench-decouple-generated-html`).**
`data/panel-data.json`, `site/index.html`, `difficulty.md`, `public/{index,global,collections,appendix}.html` and
`public/samples/` (about 9 MB) are built, not written by hand. When every bench slice committed them beside its
results, workers finishing together collided on them at each rebase. So a change commits only its sources (result
files and measurement cards, manifests, `data/world_era_provenance.json`, `build.py`, the templates), and the outputs
follow in a separate commit:

```bash
python3 ArchiveOCRBench/build.py                       # build locally and run the tests against it
python3 ArchiveOCRBench/rebuild_generated.py --discard # put the generated files back before staging
git commit … && publish                                # sources only
python3 ArchiveOCRBench/rebuild_generated.py           # rebuild from origin/main, publish a generated-only commit
```

`rebuild_generated.py` takes a lock so one rebuilder runs at a time, builds in a throwaway detached worktree of
origin/main (so nothing uncommitted in the caller's worktree reaches the site, and that worktree is left alone), and
publishes through `agent-workflow publish-main`. If main moves first, it drops its own commit and builds again from
the new main, so it never merges a generated file; any other refusal stops it. It does nothing when the outputs
already match, `--dry-run` lists what would change, and it refuses to run without the public-sample cache in
`~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/routes/`, since the build would otherwise drop the samples. A
pre-commit guard (`rebuild_generated.py --install`, also installed by every rebuild) refuses any commit that mixes
generated outputs with other files, an amend included; finishing a merge, cherry-pick, revert or rebase is exempt. Between a source commit and its rebuild, `build.py --check` reports the outputs
stale; that window is normally a minute, and the next rebuild by anyone closes it.

Open [the public preview](public/index.html) directly in a browser to review it offline. It embeds its
aggregate data, Chart.js 4.4.1, and Latin font subsets of Bitter, Source Sans 3, and JetBrains Mono.
The build uses the checked-in copies in `public/vendor/`, with their MIT and SIL Open Font License notices.
The History of Capitalism Archives parchment theme is the default. The masthead toggle remembers a dark
theme preference when the browser allows local storage.

The public page opens on Reading-Room Photographs, with a separate tab for Published Historical Collections.
The extension coverage table appears when the [extension manifest](../ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl)
contains pages. It shows page counts by language, script, period and document type alongside the original
895-page benchmark. Extension scores use independently published human transcriptions under a two-tier Hybrid rule:
Tier 1 (`external-human-verified`: peer-reviewed dataset papers, named scholarly editions, reviewed institutional or
two-contributor portals, and Wikisource Validated level-4 pages) and Tier 2 (`external-human-unreviewed`: Wikisource
single-proofreader Proofread level-3 pages, mixed proofread/validated strata, and human-edited obscure-script editions
lacking documented review, disclosed per stratum). The [ground truth audit](../ArchiveProcessor/segbench-results/bench-corpus/gt-audit.md)
lists the retained sources and explains the exclusions. The build checks provenance before generating either site.
Detailed tables open below their charts. By default the photograph chart includes scores of 75% and higher,
or 60% and higher for handwriting. The model table always includes the full range for the selected
material. For a timed open model with no cloud service price, the public page estimates the rental cost per
1,000 pages from the recorded GPU time at $1.20 per GPU-hour. This is a planning rate. The preview also labels
prices based on a cloud provider’s published rates and reports when timing is missing.

## How to read the page

- **NES** is normalized edit similarity: one minus the character edit distance divided by the longer text's
  length, averaged over pages. A failed page scores 0, which is why routes with failures fall further than
  their good readings suggest.
- **Prices** are the measured charge per page, times 1,000: OpenRouter's on the panel's pinned endpoint, and
  Mistral's published rate for Mistral OCR. The local panel's costs include its reports' conservative ceilings
  for calls with no billing record. Apple
  Vision runs on the device and is drawn in a "free" column, as are the three routes on our Mac (◇). Models too
  large for the 18 GB Mac are not free even when they ran on FarmShare, which bills nothing: each is priced at
  OpenRouter's catalogue list rate for the same open-weight model applied to the run's own measured tokens
  (`data/inputs.json` → `openrouter_open_weights`, read 2026-10-20). That covers the FarmShare route (□) on the
  charts, part 4's Qwen tables and the 2,000-page pilot, the segmentation teacher and the dating runs. Models that
  fit on the Mac (CHURRO-3B, GLM-OCR, the 2B and 4B fine-tunes) stay free, except a FarmShare run of one OpenRouter
  sells (Qwen3-VL 8B, at $0.25/$0.75 read 2026-10-21), which the completeness rule below prices at that rate. Claude Sonnet 5.5 ran on the subscription, so its
  price uses input tokens counted by Anthropic's free count_tokens call on 99 panel images and the subscription run's output tokens
  (`data/inputs.json` → `sonnet_api_price`).
- **Batch points** sit at half the measured cost, for routes whose batch price is half their standard price.
  A dotted line joins the two points.
- **The best-value line** links the points that no other point beats on both price and score. It is worked out
  across standard and batch prices together.
- **The kind charts** price each route at what that kind's pages cost it (`charts[].prices` in `panel-data.json`,
  per 1,000): for the cloud and local panels, the gateway's Gemini 3.7 Flash and Gemini 4 Hydrogen, the `cost`
  column of their groups CSVs over the group's pages (the last two are list-price estimates from each page's
  billed tokens). A whole-page FarmShare or Sherlock run OpenRouter sells uses the recorded tokens of that kind's
  scored attempts in `pages.csv`, including capped and other unanswered metered replies. The build flags missing
  usage for a priced kind by run, page and token field. An explicit zero counts as recorded usage. The overall
  whole-page cluster estimate uses the collector's answered-only token means across the 99-image panel, including
  any answered agreement-only images. Claude Sonnet 5.5 keeps its overall list-price estimate across kinds, and
  routes that are free stay free.
  A chart whose cheapest paid point is under $0.25 moves its free column left with it.
- **Segmentation's "no checking"** is the share of document pages that land in exactly the right document if
  nobody checks anything. Its "checks per 100 pages" counts every page photographed, box and folder photos
  included. Each approach is at the flag level frozen on the development boxes for the 98% bar (`options-frozen.json`,
  `options-frozen-openai.json`, `cheap-finalists.json` and `cheap-models.md`), so the table
  shows what checking costs and buys at that level. Prices come from tokens measured over all five boxes, not
  only the test boxes. Claude's and ChatGPT's are what the same requests would cost on the API; both ran on
  subscriptions. Gemini 3.8 Flash is at an introductory price until 31 Dec 2026, after which its list price doubles.
- **Handwriting's missed words** are truth words a reader did not produce, per 1,000; added words are words it
  produced that match no truth word. These do not compare with NES.

## Limits

For the OCR panel, from its reports. One corpus of about 100 pages. Claude Opus 5.5 and Gemini 3.8
Flash drafted the truth; the owner adjudicated their disagreements. Blind checks of agreed words found
corrections, but agreement unchallenged by a third-family reader remains unchecked, and ten hand places
remain unresolved (`ocr-hands-rescore.md`). Scores can still favour a drafter family. The "local panel"
chose models small enough to run on a Mac, and ran hosted on OpenRouter; of those, Qwen3-VL 8B and Qwen3.5-9B have
been measured on the Mac itself (Qwen3-VL 8B −2.15 NES strict, −0.17 on the pages both finished; Qwen3.5-9B +2.48,
because the hosted route failed four pages, and −3.00 on handwritten pages). A difference of a point or two is not a ranking, and the handwritten chart rests on about 2,200 words.
Segmentation's error counts are small (zero to three on the test boxes for most approaches), so one or two either
way is noise, and the boxes are from one archive. The handwriting part rests on 19 pages and one archive's hands.

The published copy of the page is the private artifact
<https://claude.ai/artifact/LGb43P7kewBvqXJ6Kiwd41>, built from the same data.
