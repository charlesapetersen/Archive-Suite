# W46.newspaper-photo-truth: a small truth set of photographed newspapers

Owner review of the pipeline doc, 2026-11-17: no photographed newspaper with truth exists (L9 is 15 scans), so the staged route on photographed newspapers (W46.layout-photo-newspapers) has nothing to be scored on. Built by `scripts/segbench/newspaper_photo_truth.py`, which runs `owner_set_grow.py`'s drafting, sheet and fold; images, drafts and the sheet stay in the bench cache, since the pages are the owner's.

The earlier 2,000-page draw had 12 pages flagged as newspaper by the sorter. All 12 had the saved photo flag. The independent saved kind labels were 10 printed, one typewritten and one handwritten. The original pilot images are in backup and their PDF map is missing, so this draw uses the Clippings pool.

## The draw

- Pool: 6,285 corpus PDFs carrying the owner's Finder tag Clippings, outside the numbered workflow folders and not tagged Red or Purple.
- Order: sha256 of a fixed salt and the corpus path. Initial caps were 3 per folder and 8 per collection. 60 candidates from 14 collections; 0 passed over as unreadable. Images: 52 original, 8 pdf image.
- Apple Vision words a candidate: median 442, range 15-2,724.
- Vision OCR's page sorter (recorded, does not select): 42 photograph, 8 other, 6 handwriting, 4 newspaper.

## The owner's time, sized before any draft

At the 96's dispute rate between two drafters (10.3 disputed spans a 1,000 words on printed pages, 13.3 on all) and the candidates' mean of 564 Vision words, 20 pages are about 116-150 disputes and 25-31 owner minutes with 24 controls. An estimate, re-sized from the drafts before the sheet is offered.

## The screen and the set

gemini-3.7-flash through the gateway returned 23 magazine, 20 newspaper, 17 other.
13 newspaper classifications have matched iPad camera originals with EXIF timestamps.

Gateway spend accounted against the item cap: $0.0943.

## Measurement card

- **Truth:** not made yet: owner rulings are required after screening and drafting.
- **Selection:** the owner's Clippings tag and a salted hash order, capped by folder and collection; no tested route and no ABBYY text chose a page. gemini-3.7-flash classifies newspaper content, and EXIF on a matched iPad original provides camera provenance. The sheet lists the content classification and the owner can drop a page in a note.
- **Comparison:** a route scored on this set is scored with the same scorer and settings as the 96 (`ocr_panel_score`) and reported beside them, never pooled. A drafter is scored only on owner-ruled spans.
- **Noise:** about 20 pages: enough to see a route fail on newsprint columns, not to separate two close routes; a gap inside the paired interval is a tie.
- **Scope:** photographed clippings in the owner's collections; not scans (L9 covers 15), and microfilm prints only as far as the draw took them.
