# W46.newspaper-photo-truth: a small truth set of photographed newspapers

Owner review of the pipeline doc, 2026-11-17: no photographed newspaper with truth exists (L9 is 15 scans), so the staged route on photographed newspapers (W46.layout-photo-newspapers) has nothing to be scored on. Built by `scripts/segbench/newspaper_photo_truth.py`, which runs `owner_set_grow.py`'s drafting, sheet and fold; images, drafts and the sheet stay in the bench cache, since the pages are the owner's.

The earlier 2,000-page draw had 12 pages flagged as newspaper by the sorter. All 12 had the saved photo flag. The independent saved kind labels were 10 printed, one typewritten and one handwritten. The original pilot images are in backup and their PDF map is missing, so this draw uses the Clippings pool.

## The draw

- Pool: 6,285 corpus PDFs carrying the owner's Finder tag Clippings, outside the numbered workflow folders and not tagged Red or Purple.
- Order: sha256 of a fixed salt and the corpus path. Initial caps were 3 per folder and 8 per collection. 99 candidates from 14 collections; 0 passed over as unreadable. Images: 88 original, 11 pdf image.
- Apple Vision words a candidate: median 448, range 7-2,724.
- Vision OCR's page sorter (recorded, does not select): 76 photograph, 11 other, 6 newspaper, 6 handwriting.
- The top-up kept the original candidates in order, exhausted the original caps, then added unseen paths up to 4 per folder and 10 per collection across the full draw.

## The owner's time, sized before any draft

At the 96's dispute rate between two drafters (10.3 disputed spans a 1,000 words on printed pages, 13.3 on all) and the candidates' mean of 591 Vision words, 20 pages are about 121-157 disputes and 26-32 owner minutes with 24 controls. An estimate, re-sized from the drafts before the sheet is offered.

## The screen and the set

gemini-3.7-flash through the gateway screened 80 pages and returned 32 magazine, 27 newspaper, 21 other.
20 newspaper classifications have matched iPad camera originals with EXIF timestamps.
The number of prepared candidates kept local without screening was 19.
The set: the first 20 of 20 screened newspapers with matched iPad camera originals and EXIF timestamps, in the hashed order (target 20). Columns by the screen: 1: 4, 2: 2, 3: 9, 4: 3, 6: 2. Vision OCR's sorter calls 2 of them newspaper.
The selected pages had 16,077 Vision words. Before drafting, this projected 166–214 disputes and 34–42 owner minutes with 24 controls.

## The drafts and the sheet

Drafters, blind: gemini3.7-flash-gw and gpt5.6-luna-gw, through the gateway. 19 pages drafted by both (1 missing). 17,131 words; 679 disputed spans covering 2,644 words; 0 pages with none; 24 agreed controls. Estimated owner time: about 124 minutes.
The sheet compares words after omitting standalone separators ignored by the truth comparison. The original replies are stored unchanged.
The gateway content filter stopped drafts on 1 of the missing pages.

Gateway spend accounted against the item cap: $0.3308.

## The owner’s review scope

20 pages selected, 19 drafted by both readers. The owner requested the first 4 selected pages in sample order. Of those, 4 have both drafts, 0 have all requested answers and 0 are kept for scoring.
The private owner answer export has yet to be folded.

## Measurement card

- **Truth:** two gateway drafters of different families. On each kept page the owner answered every dispute and control using a blind sheet boxed from Apple Vision’s word positions. Only kept pages are eligible for independent whole-page scoring.
- **Selection:** the owner's Clippings tag and a salted hash order, capped by folder and collection; no tested route and no ABBYY text chose a page. gemini-3.7-flash classifies newspaper content, and EXIF on a matched iPad original provides camera provenance. The sheet lists the content classification and the owner can drop a page in a note.
- **Comparison:** a route scored on this set is scored with the same scorer and settings as the 96 (`ocr_panel_score`) and reported beside them, never pooled. A drafter is scored only on owner-ruled spans.
- **Noise:** at most 4 photographed pages, and fewer if any are missing or excluded. Use the actual kept count for a failure check. This sample cannot calibrate a general warning rate.
- **Scope:** photographed clippings in the owner’s collections. Report the 15 L9 scans separately.
