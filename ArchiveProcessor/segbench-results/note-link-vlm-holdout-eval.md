# LoRA-400 note links on two reserved books

**W52.proc-note-link-vlm-holdout-eval · 2026-12-06**

On the 55 scored pages, the pinned Apple Vision route linked **1 of 98** references to the exact note. With the same matcher and LoRA-400 body markers, it linked **0 of 98**. Vision emitted one note link across both complete books. The LoRA route emitted three.

| Layout | Source pages | Scored pages | Vision exact | Vision wrong links | LoRA-400 exact | LoRA-400 wrong links |
|---|---:|---:|---:|---:|---:|---:|
| Same-page symbol footnotes | 221 | 23 | 1/10 (10.0%) | 0/1 (0.0%) | 0/10 (0.0%) | 3/3 (100.0%) |
| Backmatter endnotes | 408 | 32 | 0/88 (0.0%) | — (0 emitted) | 0/88 (0.0%) | — (0 emitted) |
| **Combined** | **629** | **55** | 1/98 (1.0%) | 0/1 (0.0%) | 0/98 (0.0%) | 3/3 (100.0%) |

The wrong-link denominator counts all emitted annotations on the 55 scored pages. A dash means that a route emitted zero scored links. Coverage counts distinct references. A second click area for the same reference is counted as a duplicate. A duplicate that lands correctly contributes no wrong link.

| Layout and detector | Correct label and nearby position before matching | Emitted in complete PDF | Wrong scan | Wrong note on correct scan | Non-note or ambiguous hit | Duplicates on scored pages |
|---|---:|---:|---:|---:|---:|---:|
| Same-page symbol footnotes, Vision | 1/10 | 1 | 0 | 0 | 0 | 0 |
| Same-page symbol footnotes, LoRA-400 | 0/10 | 3 | 0 | 0 | 3 | 0 |
| Backmatter endnotes, Vision | 57/88 | 0 | 0 | 0 | 0 | 0 |
| Backmatter endnotes, LoRA-400 | 0/88 | 0 | 0 | 0 | 0 | 0 |

LoRA-400 returned the printed label on the correct page for 98/98 references. The strict location check also requires the box center to land near the printed glyph. Across the single same-label predictions, the horizontal center correlations were 0.33 for footnotes and 0.10 for endnotes. Vertical correlations were 1.00 and 0.99. This diagnostic used the original geometry and supplied no corrections to the replay.

## Why Vision’s 57 recovered endnotes stayed unlinked

The pinned Processor reproduced all 57 correct number-and-position detections in the 408-scan book and emitted zero links. It read all 408 scan positions, seven of which supplied empty text evidence. The unread-page safeguard received zero unread scan positions.

1. `pageRangeEndnotes` found 80 running headings with printed page ranges and 206 usable body folios. It compared each printed folio with a physical PDF index. In this paired archival output, each scan was followed by its OCR companion, so the index advanced by two while the printed folio generally advanced by one. The rule requires at least 40% of the offsets to fall within one of their median. It got **2/206** and stopped before matching any numbers. Using consecutive scan positions in that calculation alone agreed on **201/206** in the same evidence.
2. `findBackmatterOpener` found the sole qualifying Notes heading. The chapter route then detected 20 body chapter candidates and eight note blocks. The `bareChapterOpener` path mistook an isolated Arabic numeral followed by title-sized text for a chapter start. It assigned the same numbered key as a genuine chapter whose title matched the corresponding Notes block. The duplicate’s title had zero token overlap with that block. `hasContraryTitle` treats any such same-key disagreement as a reason to clear the **entire** alignment. All 57 recovered markers belonged to body slices and were left without an aligned block. The per-chapter marker-sequence and 55% agreement gates were never reached.

[Matcher source](../ProcessorCore/Sources/ProcessorCore/PrintedNoteLinks.swift)

## Runtime and memory

| Layout | A100 rendering | A100 inference | A100 total | Median / 90th percentile per page | Vision replay on Mac | LoRA replay on Mac |
|---|---:|---:|---:|---:|---:|---:|
| Same-page symbol footnotes | 1.5 min | 2.4 min | 3.9 min | 0.91 / 0.92 s | 1.78 s | 1.72 s |
| Backmatter endnotes | 2.1 min | 42.6 min | 44.7 min | 5.76 / 15.49 s | 4.56 s | 4.96 s |

The joint Apple Vision Process Files run took **32.6 min** to process and write both books. The replay columns time the matcher and the writer using cached evidence. The A100 columns sum page rendering and inference from the checkpoint. They exclude model load, uploads, checkpoint transfers and the separate Vision prepass needed for note text and destination evidence.

Colab completed **629/629 pages** over two A100 High-RAM assignments, resuming from the first assignment's local checkpoint. The peak Torch allocation was **8.00 GB**. The account balance fell by **10.80 compute units** over both assignments and paid inference API spend was **$0**. The runtime stopped after final sync and Colab reported **0 active assignments**. One page reached the generation cap, and the parser flagged one crop as malformed.

**Mac probe.** The saved 4-bit MLX package took **3.09 GB on disk**. On an 18 GB M3 Pro it used **4.80 GB peak MLX allocation** and **2.29 GB peak process resident memory**. These measure different parts of memory use and can overlap. Model initialization in a fresh process took 2.21 s. The first one-crop generation took 23.0 s. The four warmed development pages took **19.2 s median** and **14.5–22.4 s** across single- and two-crop pages. The first probe measured 19.2 s median per page and 4.80 GB peak MLX allocation. Both probes used the same four pages and settings.

## Measurement card

**Truth.** The independent W49 reference records the printed glyph and the start of its exact note entry. Before inference, the original W49 selection, extraction and freeze scripts rebuilt all 98 rows from the two hash-verified source PDFs. The 89-line archived W49 draft trace matched in full. The original final checksum was unavailable for byte verification. The regenerated reference was frozen before the first inference page. Codex produced the reference in W49 without owner adjudication. [W49 measurement card](note-link-final-check.md#measurement-card)

**Selection.** Both books came from the W49 final-test split. Its split check found zero overlapping works with the 21-work development inventory. The original 55 scored pages include 33 with reference markers and 22 control pages. Both arms supplied whole-book evidence to the linker. The four Mac timing pages came from development data and covered low, median and high marker counts among one-crop pages and a median-count two-crop page.

**Comparison.** The pinned W49 Processor candidate (`71716e467efd3f479f025ee0b9ec36d972c6d567`) used Vision accurate OCR in en-US, a 1.5 MB image budget, no rotation and paired archival output. The replay reproduced the 629 reads, 13 empty OCR results, one exact footnote and zero endnote links. The saved LoRA-400 adapter (`Qwen/Qwen2.5-VL-3B-Instruct`, base revision `66285546d2b821cf421d4f5eb2576359d3770cd3`) ran at BF16 with the original marker prompt, greedy decoding, a 512-token output cap and a 1,048,576-pixel limit. Both layouts used one crop per source page rendered at 300 DPI. LoRA predictions replaced the body marker list after conversion from source crop geometry to Processor output geometry. Vision lines, note starts and the pinned matcher and PDF writer supplied destinations in both arms. [Development run](note-link-train-next.md)

**Scoring.** The audit reopened each output and checked whether the click rectangle covers exactly one reference glyph center and reaches the correct scan and note start. It applied the W49 viewer-offset correction and the same five-point vertical and thirteen-point horizontal tolerances. A wrong scan, wrong note start, or a click without a unique reference glyph counts as a wrong link. The pre-matching marker count checks both the label and the center position using the W49 seven-point horizontal and five-point vertical tolerances. All four replays passed qpdf. The page boxes, raw content and resource streams, and pre-existing annotations matched their captured inputs.

**Noise.** The LoRA-minus-Vision coverage difference was **−1.0 percentage points**, with a 95% paired page-bootstrap interval of **[−3.3, 0.0]** points. The 10,000 draws resampled the 33 positive pages within their books, keeping markers on a page together. W49's repeated Vision run reproduced the same link geometry and destinations. A LoRA rerun floor would require a second full holdout pass. With one book per layout, the interval describes variation across these pages and gives limited evidence about other books.

**Scope.** These results cover exact destinations in the pinned archival rerendering path and two layouts. The standard owner and public OCR transcription panels lack exact note destinations. The Mac probe measures the existing quantized package using four pre-rendered images. Its holdout accuracy and whole-book Mac runtime remain unmeasured. The aggregate counts and runtime are the Git record. The source books and predictions passed through a temporary Colab assignment. Reference labels and scoring stayed on the Mac.

[Aggregate data](note-link-vlm-holdout-eval.json)
