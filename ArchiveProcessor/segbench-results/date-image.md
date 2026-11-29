# Dating: dates on the page that are not in the text (W46.date-image)

Written by `scripts/segbench/date_image.py score`. B test 2 (`execution-plans/processing-review/B-dating.md`): the owner's unprinted-year documents (the year not in the ABBYY text; classes A to D), 122 of the 131 with a confirmed JPEG original of at least one of their first two pages (the other 9 have none; the corpus PDFs are never sent, owner 2026-10-22). Each model was asked to quote every date on the pages, say where it is and what kind, and give the document's own date; once with the images alone and once with the ABBYY text as well. The owner's year is never in the prompt. The open arms cost $0; Gemini 3.7 Flash (W46.date-image-paid, `date_image_gateway.py`) read the images alone through the Stanford gateway, about $0.34 for the 122 at 3.8's list price taken as a ceiling.

Measures per document. **Assigned year** compares the year in the model's document-date reply to the Finder tag and is scored as exact or within one year. **Quote with tagged year** counts documents where a model quote carries the tag year. **Quote absent from ABBYY** ignores spacing and punctuation. **Vision agrees** counts tagged-year quote cases where Vision text on the same pages contains the year or the quote (cached for 122 of 122 documents). The independent page-year check is reported separately.

## By arm and variant

| arm | variant | parsed | assigned year matches tag | within one | quote with tagged year | quote absent from ABBYY | Vision agrees | median s |
|---|---|---|---|---|---|---|---|---|
| Qwen3.6-27B (Sherlock, vLLM, 2,400 px) | image | 122/122 (100%) | 48/122 (39%) | 55/122 (45%) | 52/122 (43%) | 39/52 (75%) | 36/52 (69%) | 17.5 |
| Qwen3.6-27B (Sherlock, vLLM, 2,400 px) | image+text | 122/122 (100%) | 51/122 (42%) | 58/122 (48%) | 54/122 (44%) | 40/54 (74%) | 36/54 (67%) | 19.1 |
| Qwen3-VL 8B, 4-bit MLX (this Mac, 1,400 px) | image | 122/122 (100%) | 20/122 (16%) | 22/122 (18%) | 39/122 (32%) | 33/39 (85%) | 27/39 (69%) | 12.05 |
| Qwen3-VL 8B, 4-bit MLX (this Mac, 1,400 px) | image+text | 122/122 (100%) | 21/122 (17%) | 25/122 (20%) | 33/122 (27%) | 25/33 (76%) | 24/33 (73%) | 15.28 |
| Gemini 3.7 Flash (gateway, 2,400 px) | image | 122/122 (100%) | 52/122 (43%) | 58/122 (48%) | 56/122 (46%) | 44/56 (79%) | 36/56 (64%) | 5.291 |

## By class (assigned year matches tag / quote with tagged year)

D has no printed carrier anywhere near it; A had a previous document printing the year (the strict class).

| arm | variant | D | C | B | A | A' |
|---|---|---|---|---|---|---|
| Qwen3.6-27B (Sherlock, vLLM, 2,400 px) | image | 10 / 11 of 17 | 10 / 10 of 31 | 15 / 16 of 35 | 11 / 11 of 32 | 2 / 4 of 7 |
| Qwen3.6-27B (Sherlock, vLLM, 2,400 px) | image+text | 11 / 10 of 17 | 10 / 10 of 31 | 16 / 17 of 35 | 11 / 13 of 32 | 3 / 4 of 7 |
| Qwen3-VL 8B, 4-bit MLX (this Mac, 1,400 px) | image | 5 / 9 of 17 | 2 / 9 of 31 | 7 / 10 of 35 | 4 / 7 of 32 | 2 / 4 of 7 |
| Qwen3-VL 8B, 4-bit MLX (this Mac, 1,400 px) | image+text | 6 / 8 of 17 | 4 / 7 of 31 | 8 / 10 of 35 | 3 / 6 of 32 | 0 / 2 of 7 |
| Gemini 3.7 Flash (gateway, 2,400 px) | image | 11 / 11 of 17 | 10 / 10 of 31 | 15 / 17 of 35 | 11 / 13 of 32 | 5 / 5 of 7 |

## What the tagged-year quotes contain

For documents with a tagged-year quote in either variant, these are the kind, location and page number reported by the model for the first such quote.

- **Qwen3.6-27B (Sherlock, vLLM, 2,400 px)**, 55 documents. Kind: typed 22, printed 19, handwritten 9, stamped 5. Where: dateline 15, other 10, body 9, letterhead 8, margin 8, stamp 5. Page: 1 50, 2 5.
- **Qwen3-VL 8B, 4-bit MLX (this Mac, 1,400 px)**, 40 documents. Kind: printed 21, typed 10, handwritten 7, stamped 2. Where: letterhead 17, dateline 8, margin 7, body 5, bottom right 2, stamp 1. Page: 1 40.
- **Gemini 3.7 Flash (gateway, 2,400 px)**, 56 documents. Kind: typed 23, printed 18, handwritten 10, stamped 5. Where: dateline 19, other 12, margin 11, body 6, stamp 5, letterhead 3. Page: 1 53, 2 3.

## Images alone against images with the text

- **Qwen3.6-27B (Sherlock, vLLM, 2,400 px)**, 122 documents: right in both 48, only with images alone 0, only with the text added 3, neither 71.
- **Qwen3-VL 8B, 4-bit MLX (this Mac, 1,400 px)**, 122 documents: right in both 15, only with images alone 5, only with the text added 6, neither 96.

## Against the owner's own reading of the page

27 of these documents are among the owner's 54 dating cases answered as a date on the document's own page (`date-truth-sets.md`); the owner said what kind it is and whether it is legible.

- **Qwen3.6-27B (Sherlock, vLLM, 2,400 px)** quoted the tagged year for 20/27 (74%). The reported kind matched the owner's on 19 of those 20. Cases without a tagged-year quote: d06 (printed or typed, legible), d18 (printed or typed, legible), d20 (printed or typed, legible), a32 (handwritten, legible), a30 (printed or typed, illegible), a16 (printed or typed, legible), a08 (printed or typed, legible).
  Where the owner's tag differs from the year the owner read on the page (d06 tag 1965, read 1967, d18 tag 1935, read 1936, d20 tag 1935, read 1936, a08 tag 1984, read 1985), the model quoted the year the owner read on 4 of 4.
- **Qwen3-VL 8B, 4-bit MLX (this Mac, 1,400 px)** quoted the tagged year for 16/27 (59%). The reported kind matched the owner's on 14 of those 16. Cases without a tagged-year quote: d13 (printed or typed, legible), d06 (printed or typed, legible), d18 (printed or typed, legible), d20 (printed or typed, legible), a06 (stamped, legible), a32 (handwritten, legible), a30 (printed or typed, illegible), a16 (printed or typed, legible), a07 (handwritten, legible), a08 (printed or typed, legible), a17 (printed or typed, legible).
  Where the owner's tag differs from the year the owner read on the page (d06 tag 1965, read 1967, d18 tag 1935, read 1936, d20 tag 1935, read 1936, a08 tag 1984, read 1985), the model quoted the year the owner read on 3 of 4.
- **Gemini 3.7 Flash (gateway, 2,400 px)** quoted the tagged year for 21/27 (78%). The reported kind matched the owner's on 20 of those 21. Cases without a tagged-year quote: d06 (printed or typed, legible), d18 (printed or typed, legible), d20 (printed or typed, legible), a06 (stamped, legible), a32 (handwritten, legible), a30 (printed or typed, illegible).
  Where the owner's tag differs from the year the owner read on the page (d06 tag 1965, read 1967, d18 tag 1935, read 1936, d20 tag 1935, read 1936, a08 tag 1984, read 1985), the model quoted the year the owner read on 3 of 4.

## Look-alike retrieval (B test 6)

Each document takes the year the text rule (`date_traceable.rule_pick`) gives the document whose first page looks most like its own, among the dated documents within 30 either side in the same folder: Apple Vision feature prints of the JPEG originals at 768 px (corpus_pairs's pairing), the print the segmenter features already use, by Euclidean distance. The positional baselines are the same rule's year of the nearest dated document before (what date_traceable propagates) and either side. $0, this Mac.

| class | n | nearest dated before (propagation) | nearest dated either side | most similar page (feature print) | majority of the 3 most similar |
|---|---|---|---|---|---|
| D | 17 | 2 / 7 | 2 / 8 | 1 / 4 | 1 / 3 |
| C | 31 | 3 / 12 | 3 / 12 | 7 / 13 | 7 / 13 |
| B | 35 | 12 / 19 | 17 / 24 | 6 / 14 | 6 / 15 |
| A | 32 | 29 / 30 | 29 / 30 | 11 / 16 | 9 / 14 |
| A' | 7 | 6 / 6 | 3 / 4 | 2 / 4 | 2 / 4 |
| all | 122 | 52 / 74 | 54 / 78 | 27 / 51 | 25 / 49 |

Cells are exact / within one year, of n. 122 of 122 targets have a print; the most similar page is the nearest dated document before on 12 of 121. Its distance in documents from the target: 1 15, 2 8, 3 7, 4 11, 5 8, 6+ 72. Right by look-alike where both positional baselines are wrong: 10; wrong by look-alike where a baseline is right: 44.

## Reading it

(written by hand; a rerun keeps everything below this heading)

**Historical diagnostic.** The 122 were selected because ABBYY missed the Finder-tag year. Gemini quoted that year on
56 documents and assigned it as the document year on 52. Vision contains the tagged year or quote in 36 of the
56 quote cases. The 56 quotes include 23 typed, 18 printed, 10 handwritten and five stamped dates. The independent
page checks cover 27 selected cases, with four page years that differ from the tag. A historical visual check
of 24 Qwen 27B quotes confirmed 23, with one unclear stamp. Gemini's quotes had no comparable visual audit.

**Assigned year on this sample.** Gemini and the 27B both matched the tag on 46 documents. Gemini alone matched on
six and the 27B alone on two. Gemini assigned a different year on nine of its 61 assignments and the 27B on 11 of
59. With historical ABBYY text added to the images the 27B gained three exact matches and lost zero, while the
8B gained six and lost five. The Gemini diagnostic cost about $0.34 at the historical list-price proxy.

The 122 cannot estimate the gain from the app's dating image step after a new OCR reader. The
[paired dating design](../../execution-plans/items/W49.proc-metadata-consolidate-lead.md#paired-dating-image-test)
uses each reader's own automatic trigger, paired final dates and independently checked page and undated evidence.

**The typeface probe (B test 9) brings back something checkable, but nothing that dates.** On 12 crops of documents
the 27B found no date on, Gemini named a typeface or machine with its features and a year range for 11 (one crop was
handwriting), and the owner's year sat inside every range, because the ranges are a median 50 years wide (25 to 90).
Two answers carry a real lower bound (an IBM Selectric, from 1961; Helvetica, from 1957), the kind forensic practice
uses; the rest are "Pica, 1920-1980". A larger test is not worth filing. `date-image-typeface.md` has the twelve.

**What the quotes show.** The 27B's 55 tagged-year quotes included 41 typed or printed, five stamped and nine
handwritten dates. Five were on page 2. This describes the ABBYY-selected diagnostic. It does not bound
handwritten-date recovery under a different OCR reader.

**The Mac image model on this historical comparison.** Its 1,400 px image-only arm quoted a tagged year on 39/122
and proposed the tagged year on 20/122. Across its two variants it quoted the tagged year on 16 of the 27
owner-read cases. Image size and quantization differ from the 27B run. See [the paired Mac dating
replay](date-8b-local.md) for evidence on the app's own local route.

**Look-alike retrieval is worse than position** (27 exact against 52 for the nearest dated document before) and helps
only class C; it is not a route.

The arm that ran is Qwen3.6-27B, not the Qwen3-VL 235B the item names: the owner's Sherlock session packed the 27B,
whose server was already up. A 235B run would only say how much of the 27B's 57% miss a bigger reader recovers.

## Measurement card

- **Truth.** The owner's year tag for each document, from W41.date-tag-measure's 300. For 27 of the 122 there is also his reading of the page itself, from the dating-cases sheet answered 2026-10-21 (`date-truth-sets.md`): which date, what kind, and whether it is legible. On 4 of those 27 (d06, d18, d20, a08) the tag and the year he read on the page differ by one or two years, so the tag is not exact truth for a year written on the page. "Quote with tagged year" is a model quote carrying the Finder tag year. It is checked three ways: against the ABBYY text, against Apple Vision's reading of the same pages (a floor, because Vision misses dates the models read), and by a subagent's eye check of 24 of the 27B's claimed page dates (23 really there, 1 unsure, none invented; a Claude reading of pages of the kind the owner ruled out on 2026-10-30, the day this landed). Gemini's quotes had no eye check. No scored route drafted the truth.
- **Selection.** The owner's unprinted-year documents: the 131 of the 300 whose year is not in the ABBYY text, classed A to D by date_truth on that same text. **The set was chosen by the ABBYY text.** 122 of the 131 are kept because a confirmed JPEG original exists for page 1 or 2; the other 9 have none. Not chosen by any tested route's reply.
- **Comparison.** All three arms read the same 122 documents with the same prompt (Gemini used the 27B's prompt). Qwen3.6-27B (Sherlock vLLM) and Gemini 3.7 Flash (gateway) read 2,400 px images. Qwen3-VL 8B read 1,400 px images with 4-bit weights, and neither of those two causes of its gap was separated. The image+text variant reads ABBYY text, an input banned since 2026-10-30, so Gemini ran images alone and its image+text variant was dropped. Temperature is not stated for any arm. Owner's documents only: a dating test on the owner's tags, with no public-set arm.
- **Noise.** n = 122 (D 17, C 31, B 35, A 32, A' 7); 27 for the owner's own-page cases. Single runs, no intervals, and no rerun floor measured here; W46.date-undated's rerun of Gemini 3.7 Flash on another input (same year 94% between reruns) is a guide only. Paired, Gemini against the 27B on document year: both right 46, 27B alone 2, Gemini alone 6, a 6-to-2 split of 8 documents and a tie. 21 against 20 of the 27 is a tie. The 27B's image+text gain (3 documents gained, 0 lost) and the 8B's (6 gained, 5 lost) are ties. The 27B against the 8B (48 against 20 exact) is beyond noise, as is look-alike retrieval against propagation (27 against 52). The handwritten-reader call rests on 9 handwritten dates (27B) and 10 (Gemini).
- **Scope.** The classes and the "not in ABBYY" test are defined on ABBYY text. W46.date-traceable-vision found 24 of the 131 print their year legibly to Apple Vision, so part of what looks like "off the page" is OCR, not dating. Page-year accuracy and the final document-date decision are separate outcomes. The Qwen3-VL 235B the item named was not run. The 9 documents without JPEGs are not covered. The typeface probe is 12 crops. Gemini's $0.34 is an estimate at 3.8's list price, a ceiling. Nothing here covers other collections or the public set.
