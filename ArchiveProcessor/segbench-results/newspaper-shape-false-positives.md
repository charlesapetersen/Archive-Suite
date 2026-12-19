# The newspaper plan on pages the shape rule wrongly calls newspapers (W46.p24-newspaper-shape-false-positives)

Measurement review pass 24 (P24-2): since `W52.newspaper-clipping-column-gate` (cec7a723a) a printed page with 60–199 lines whose widest lines reach 0.15 to under 0.31 of the page is called a newspaper, and `page-kinds.json` (W49.proc-s297-verify) pins 17 of 104 ordinary pages, 5 of 11 clippings and 5 of 31 owner printed pages that way. A page called a newspaper (at the region floor) is read in regions: PP-DocLayoutV3 finds them and the reader reads each crop (`NewspaperPageReader`); any other printed page is read whole. These 27 pages were read both ways with the same Apple Vision request (`VisionClient`'s defaults), the regions being the exact images the app's own plan hands a reader (`newspaper_shape_reads.sh`).

## What the newspaper plan does to them

- **3 of the 27 are read whole anyway**: p003, p083, f17, photographed owner pages whose plan cannot be prepared (no page outline found: `NewspaperPagePlan.Failure.geometry`), so the app falls back to the whole-page read. Their reading does not change.
- **24 are read in regions** (17 other, 5 clippings, 2 owner printed), 18.0 Vision requests a page at the median.

| Pages | n | Text similarity, median (range) | Words in common, median | Lines both reads hold | Of those, out of the other's order | Hyphen joins kept, whole → regions |
|---|---:|---:|---:|---:|---:|---:|
| other | 17 | 88.4 (9.5–99.3) | 99.0 | 2102 | 204 | 256/382 → 284/401 |
| clippings | 5 | 74.8 (62.7–81.6) | 95.1 | 482 | 57 | 54/87 → 58/99 |
| printed | 2 | 97.8 (96.4–99.3) | 97.0 | 204 | 0 | 36/58 → 39/68 |
| all | 24 | 87.3 (9.5–99.3) | 98.6 | 2788 | 261 | 346/527 → 381/568 |

Text similarity is 1 − the edit distance between the two reads over the longer one (spacing collapsed); "words in common" is the order-free word F1 between them, so the gap between the two is reading order. A hyphen join is a line ending in a word broken by a hyphen whose next line completes a dictionary word: a read that jumps between columns breaks them.

**Recognition is the same; the order differs, and the regions' order is the column order.** Word F1 between the reads is 91.6–99.8 on every page but one, while text similarity falls to 35–77 on the pages whose whole-page read Vision orders across the columns (xm05, xm19, s42, s41, xm09, xn09, s17, s11). On the three pages looked at against their images (xm19, xm05, s65), the whole read interleaves the two columns line by line and the region read follows each column down. The region read keeps more hyphen joins in total and loses one or more only on s41 and s42 (clippings). One page differs in recognition, in the regions' favour: on **s65** Vision's whole-page read returned 296 characters of a clean two-column page, and the region read about 3,100.

## Against truth

| Page | Character error, whole | Character error, regions | Word F1, whole | Word F1, regions | Truth lines out of order, whole / regions |
|---|---:|---:|---:|---:|---:|
| p072 | 1.4% | 2.9% | 99.2 | 96.6 | 0 / 0 |
| p084 | 0.8% | 0.8% | 97.8 | 97.5 | 0 / 0 |

Only 2 of the region-read pages have truth text (the owner's OCR truth set; p003 and p083 have it too but are read whole). The region read is +0.75 points of character error at the median, none worse by 2 points or more: p072 loses 1.5 points (misreadings inside its crops, which are cut from the perspective-corrected photograph, not words lost at crop edges; its word F1 down 2.6), p084 ties. Neither has a line out of the truth's order. Read as character error over the truth pages, the item's bar (a fix item if the banded read is 2 points or more worse on these pages) is not met, so no fix is filed; on one page and one metric (p072's word F1) the gap passes 2, which is a single photographed page.

## Time

Whole page: median 0.29 s of Vision (the first page, s10, 16.2 s, carries Vision's first load). Regions: median 0.69 s of Vision over the crops, plus 3.23 s at the median to prepare the plan (the detector), so about 3.8 s a page against 0.29 s: the plan's cost on these pages is time, about 4 s a page, on an M3 Pro 18 GB beside other sessions.

## Bounds for the human re-fit (`W46.newspaper-recheck-human`)

The 22 false calls in the newspaper set have 63–197 lines and widest lines 0.222–0.309 (page-kinds' cache, the run behind the pin); the owner's five 99–181 lines and 0.257–0.287. The 32 whole newspaper pages need the rule; the shape edge that admits these pages is the 60–199-line, 0.15–0.31 addition alone. On this evidence the cost of a false call to a Vision reader is about 4 s a page and a column-ordered reading rather than a worse one (though clipping `xn12` dropped to `0.83` coverage and lost `6.1%` of characters, and `p072`'s CER rose `1.4% → 2.9%`); for every non-Vision reader except `qwen/qwen3.6-27b`, `NewspaperPageReader` issues a median of `18` (`11–31`) crop requests per false-call page at unmeasured latency/cost/quota (`W46.p25-newspaper-false-pos-and-box-4turn`). A re-fit that drops them trades that for the clippings the addition was made to catch.

## Measurement card

- **Truth.** Character truth only for p072 and p084: the owner's OCR truth set (`ocr-truth/truth`, adjudicated, not drafted by either read compared here). The column-order judgement on xm19, xm05 and s65 is a session's look at the page images, not truth; the hyphen-join count is a proxy that needs none.
- **Selection.** Every page page-kinds' cache (the run behind the regenerated pin, 2026-12-16) calls a newspaper whose truth is not a whole newspaper page: chosen by the call under study, not by either read.
- **Comparison.** One Vision request (accurate, language correction, en-US, no confidence floor) on the same image both ways; the region images are those the Debug Processor's `NewspaperPagePlan.prepare` makes (`NEWSPAPER_PLAN_DUMP`), joined as `NewspaperPageReader.combine` joins them. PDF pages rendered as `PDFToImageConverter.renderPageImage` does (PNG here). The detector ran the lab's PP-DocLayoutV3 MLX weights (tensors equal to the app's pin) under the lab venv's mlx_vlm, because the shared runtime is not on this Mac; an mlx_vlm version difference could move region boxes slightly.
- **Noise.** Vision is deterministic on one Mac and OS; with two truth pages there is no interval, and the 1.5-point loss on p072 is one page's figure.
- **Scope.** Apple Vision only: a model reader reads crops differently and is not measured here. Whether these pages should be called newspapers is `W46.newspaper-recheck-human`'s question. The three photographed owner pages fall back because no page outline was found; that is the app's behaviour, not settled here as right.

Data: `newspaper-shape-false-positives.json` (per page; its `tolerance` lists are the pin's named tolerance, read by `page_kinds.py pin`). Page ids and aggregates only: the repo is public.
