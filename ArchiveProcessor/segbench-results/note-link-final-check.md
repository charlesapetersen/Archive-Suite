# Printed note links on two reserved books

**W49.note-link-final-check · Process Files runs recorded on 2026-12-06**

The baseline and candidate each linked **1 of 10 same-page footnotes** and **0 of 88 backmatter endnotes** to the exact printed entry. They linked the same asterisk. Each emitted one note annotation across both complete books, with no wrong destinations, wrong-chapter jumps, duplicate annotations or non-note hits on the scored pages. The zero-wrong result covers one emitted link per run.

| Layout | Source pages processed | Pages scored | Reference markers | Baseline exact | Candidate exact | Candidate skipped |
|---|---:|---:|---:|---:|---:|---:|
| Same-page asterisk footnotes | 221 | 23 | 10 | 1 (10.0%) | 1 (10.0%) | 9 |
| Numbered backmatter endnotes | 408 | 32 | 88 | 0 | 0 | 88 |
| Combined | 629 | 55 | 98 | 1 (1.0%) | 1 (1.0%) | 97 |

## Where the links were lost

Candidate evidence contained the correct label and nearby position for **1 of 10 footnote markers** and **57 of 88 endnote markers** before note matching. All 98 reference markers were on scans with readable line evidence. The footnote with the recovered marker linked correctly. The endnote linker emitted no links even with those 57 markers available. Improving glyph recognition can address part of the measured gap. A marker-only improvement still has to clear the backmatter matching rules on this layout.

A fresh Apple Vision fast probe read the missed-marker pages at the production raster size and let through all supported labels with a returned box. It compared nearby glyphs before production filtering.

| Where a missed link stopped | Footnotes | Endnotes |
|---|---:|---:|
| No supported glyph located by the raw probe | 7 | 23 |
| Different number or symbol near the mark in the raw probe | 0 | 5 |
| Correct glyph in the raw probe, absent after production marker filtering or reconciliation | 2 | 3 |
| Correct marker in production evidence, still skipped | 0 | 57 |

An absent or differently labelled glyph is evidence of a recognition or localization gap. A nearby box can belong to adjacent text, so the probe cannot always distinguish substitution from omission. The source/output raster spot checks confirmed that the printed marks and their note starts were present in both versions of the pages.

For `W52.proc-note-link-vlm-ship-owner-ok`, the local 3B LoRA-400 has a separate development-set result of 73/84 endnote links and zero wrong links with the original recovery rules. The subsequent development replay reached 82/84 with the expanded rules. The two reserved books in this report were scored only with the deterministic route. A comparable end-to-end VLM result for those books is still unknown. Coverage, wrong destinations and whole-book runtime on this layout are the measurements relevant to the owner's packaging decision. [LoRA-400 development run](note-link-train-next.md) · [Later development replay](note-link-neon-fixes.md)

## PDF and Reader checks

- **Six holdout PDFs passed.** qpdf 12.3.2 checked syntax and structure. veraPDF 1.30.0 reported PDF/A-2b compliance for both baseline books, both candidate books and both repeat books. The baseline run emitted Type 1 font-parser warnings with zero failed conformance rules or checks.
- **Four before/after stream comparisons matched.** The candidate and repeat each retained every raw compressed page-content and resource stream, including embedded scan images and OCR text. A direct raw-stream extraction also matched on the linked image and its OCR text companion. The holdouts had no prior annotations to preserve. A separate Processor writer control kept its existing same-page annotation while adding a cross-page one, preserved its streams byte for byte and passed PDF/A-2b and qpdf.
- **Reader stripped the cross-page link, then refused the Processor exports.** Neither holdout emitted a cross-page link, so the removal check used the four-pair book from the Processor writer contract. Reader removed one `archivesuite-note-*` link from the in-memory body-only copy with and without a neighboring same-page link. `SegmentPDFExport.samePage` then rejected the PDFKit round trip because the copied scan's extracted OCR text differed even after whitespace was removed. The linked holdout scan hit the same check. All three retained their verified page boxes and rendered appearance. The refusal came before publication, so preserving the remaining footnote or rebinding the included endnote in a published Processor-PDF export could not be verified. Reader's eight existing Segment Export tests passed, including the synthetic case that publishes after stripping a note link and refuses an ordinary link to an omitted page. The independent Reader follow-up is `W49.reader-segment-processor-text-check`.

## Measurement card

**Truth.** A Codex audit session read the two local source scans and froze a source-glyph box and exact entry-start box for each of 98 notes before scoring a reopened Processor output. The original PDFs' embedded text helped locate and box candidates. The source pixels established the printed marks and note starts, with corrections for OCR substitutions, lost digits and competing chapter entries. Processor and its Apple Vision output supplied no labels to the reference. The owner did not adjudicate these rows. The closeout rechecked representative matching and missed glyphs and their note starts on the source and reopened output rasters.

**Selection.** Both entries marked for the final joint test in the reserved manifest were included, in manifest order. The local split check found zero overlaps with the 21-row development split inventory. The fixed sample used source page position and printed page roles. It spans the body, front matter, backmatter and other controls. There were 33 pages with reference markers and 22 control pages. Both full books were processed before scoring, so the sequence of chapters and note pages was available to the linker. This report publishes aggregate counts. Title identifiers, page coordinates and source pages were kept private.

**Comparison.** Baseline `f31666f331d14e63b2bd23d5bc742e6a0e4e2321` includes evidence reuse and precedes the two recovery changes. Candidate `71716e467efd3f479f025ee0b9ec36d972c6d567` includes the recovery and later changes. Both revisions were pinned before the reserved inputs were opened. Both used Process Files' multipage re-OCR route, Apple Vision accurate recognition in en-US, a 1.5 MB image budget, no tagging or straightening, paired archival output and printed note links enabled. The private Debug harness launched the normal processor, isolated settings and captured the candidate PDF and marker evidence before link insertion. Each first run recorded 629 page reads with the same 13 empty OCR results. Reopened objects were checked against the glyph center and expected note page and first line. The scorer adjusted for the viewer offset and allowed up to 5 PDF points vertically and 13 horizontally. Wrong entry on the right page, wrong page, wrong chapter, repeated annotations and clicks without an unambiguous reference had separate counters.

**Noise.** The paired page bootstrap resampled positive pages within each book, preserving all markers from a page together (10,000 draws over 33 positive pages). The candidate-minus-baseline exact-link change was 0 percentage points, with a 95% paired interval of [0, 0] on these pages because their outcomes were identical. The full candidate repeat reproduced the same link rectangles, destinations, and compressed page streams for both books. The reproducibility floor for this repeat was zero observed changes. With one book per layout, the page interval says little about the next book.

**Scope.** This measures printed note links for two specific layouts in the archival rerendering route. The standard owner and public OCR transcription panels have no exact note destinations for this experiment. The results leave search-layer-only export, other book layouts, citation links and local-model coverage on new books unmeasured. The full-book comparison uses complete revisions, which also differ in PDF and OCR code outside note recovery. Whole-run times are completion receipts and include OCR and PDF writing.

**Agent provenance.** The implementation commits for the reuse, footnote and endnote steps are `f31666f33`, `af268c31c` and `170cf0b58`. The Gemini Antigravity build logs record all three implementation commits. Codex prepared the reserved-book reference and ran the end-to-end comparison. This continuation used Codex to reopen the resulting PDFs, check the evidence and complete the independent holdout report.

[Aggregate data](note-link-final-check.json)
