# The broader OCR truth set (W43.corpus-build, W43.corpus-build-more)

Plan: `execution-plans/benchmark-corpus/00-plan.md` (Part 1 is the owner's decision of 2026-10-16). Code:
`ArchiveProcessor/scripts/segbench/corpus/` (`sample.py` draws, checks, freezes and keeps; `routes.py` runs and
scores the reference routes). Scores only: no page image or text is published, whatever its licence.

## What is frozen

895 pages in all fifteen strata, drawn with the original fixed seed (`SEED` in `sample.py`), with a quarter cap
per collection unless a thin stratum requires an exception (`over_cap`). The original 440 pages were frozen on
2026-10-17; the 455-page extension is frozen on 2026-10-18, before any paid reading. Every field of the original
440 manifest rows is unchanged. The kept copies, checked against the manifest's checksums, are in
`~/Library/Application Support/ArchiveSuiteRehearsal/bench-corpus-frozen/`; whether CrashPlan backs that folder
up has not been checked. Images and truth are kept privately; this repository publishes provenance and scores only.

| stratum | pages | sources |
|---|---:|---|
| L1 English handwritten letters and diaries | 80 | Library of Congress By the People |
| L2 English manuscripts, 1700-1850 | 80 | By the People Washington Papers 60, Bentham 20 |
| L3 typescripts and telegrams | 80 | By the People 78, TAPUS French typescripts 2 |
| L4 ledgers, forms and tables | 80 | Smithsonian Freedmen's Bureau, four register projects |
| L5 Dutch and Romance archival hands | 80 | HTR-United Castilian 51, iForal 26, VOC 3 |
| L6 German Kurrent | 80 | 19th-c. Kurrent (Zenodo 17252677) 60, READ 2017 20 |
| L7 charters before 1600 | 80 | Königsfelden |
| L8 early print, incl. Fraktur | 80 | OCR-D `gt_structure_text` |
| L9 newspapers | 15 | NewsBench |
| N1 Arabic manuscripts | 40 | Muharaf, public part |
| N2 Cyrillic | 40 | Digital Peter, full handwritten pages |
| N3 Greek minuscule | 40 | EPARCHOS (30 over the quarter cap: one collection dominates) |
| N4 Hebrew book hands | 40 | BiblIA |
| N5 Chinese print | 40 | OmniDocBench, simplified and traditional Chinese |
| N6 Devanagari print | 40 | heiDATA Naval Kishore Press, full-page ALTO/PAGE pairs |

Original 440-page sanity pass: Apple Vision read the 320 Latin pages; the 46 under half their stratum's median were opened against
their truth, with the shortest truth in each stratum and one page each of N1, N3 and N4. Two were dropped and
replaced (`drops.jsonl`). The hand check also found BiblIA's columns in the wrong order (fixed before the freeze).
The extension adds L1-L4, L9, N2, N5 and N6. L9 is short by 65: BLN600 remains behind Sheffield's bot challenge, and SBB was excluded as a whole after the image/truth audit below.
MTHv2 remains unavailable on the allowed hosts, so N5 has no historical MTHv2 component. PHaEDRA's old export
has no verified full-resolution image mapping on the allowed hosts, so L4 uses the four Freedmen's Bureau
registers only. No substitute source was added.

Checks for the extension (2026-10-18): Smithsonian editorial margin/table labels and malformed
closing tags are removed while the visible words stay. Vision sanity refuses failed OCR jobs or missing output;
an existing empty output remains a legitimate blank reading. By the People kind exclusions and OmniDocBench figure-text omissions
are recorded in `drops.jsonl` and replaced further down the same seeded order; pages are never dropped merely
because Vision reads them poorly. OmniDocBench's invisible Markdown heading markers are removed. Its photo
figures may remain where they omit no visible lettering.

The final extension sanity pass read **655 Latin pages** in all (320 original plus 335 added). The 26
flags in the added strata were visually compared with their truth and retained: difficult hands, layout
and genuine historical endorsements, rather than mismatched transcription. Non-Latin pairs were checked
visually, and N5 figure-bearing pages and their replacements were checked for omitted text. The provenance
record is `sanity-review.json`; there are 133 recorded exclusions and 42 quarter-cap exceptions overall.

**SBB source exclusion.** The [Zenodo record](https://zenodo.org/records/2583866) calls `gt_page.zip` OCR/OLR
ground truth, distinct from `ocr_full.zip`. Visual comparison nevertheless found systematic incorrect words
in legible scan text (00675574, 00675515, 00675581 and 00675590); the PAGE metadata names FineReader Engine 10.
That is evidence that its text is unreliable for this whole-page OCR comparison, regardless of its intended
use. All 41 initially eligible SBB pages are excluded, including those Vision read well. `src_sbb.candidates`
contributes no pages; the parser remains for reproducing the finding. This corrects the initial assumption
that its text was a keyed transcription. No SBB page was frozen or scored by a hosted route.

## Added pages and deferred readings

The original reference run remains bound to `manifest-reference-440.jsonl`, an exact snapshot, rather than
silently reusing its ledger with a larger input set. The table below still reports **only those 440 pages**.
The **455 added pages have no hosted reference scores**: the owner's 2026-10-17 paid-run hold defers both
routes to W43.sweep. The register is `execution-plans/paid-runs-deferred.md`. At the original run's measured
$0.0066 per page for both routes, the extension alone is about **$3.00**, an estimate, not a new charge.
Zero dollars were spent adding the extension; the earlier $3.06 booking and $2.04 remaining cap are unchanged.

To run an extension later, set **both** `BENCH_CORPUS_RUN` (a new run directory) and `BENCH_CORPUS_MANIFEST`
(the extended manifest). `routes.py` refuses setting only one. Keep the original paid run and its readings
separate. W43.sweep prices all deferred runs and obtains the owner's approval first.

## Version 1 extension (W52)

`manifest-ext-v1.jsonl` records later strata alongside the frozen 895. ArchiveOCRBench counts these pages in
its extension coverage table by stratum, language, script, period and document type. The accuracy tables
continue to use their original samples.

For each new stratum, keep the image and UTF-8 transcription in the bench cache and record the licence
for both. For open-license datasets borrowed from external benchmarks, use the published image–reference
pairs and document their transcription conventions and known training use. Verify the SHA-256 hashes of
both cached files. Each work or edition belongs to one stratum and map location. The extension validator
checks source identities, edition URLs, source PDF hashes and exact image and reference hashes against the
baseline and the rest of the extension. For additional overlap checks, `churro_overlap.py` provides exact-byte, exact-pixel and perceptual
comparisons for the CHURRO-DS images it can access.

Supply a JSONL draw with the existing `sample.py` metadata (`source`, `collection`, `page_id`, `stratum`,
`item_url`, `licence`, `convention`, `contamination`, `publish_image`, `script`, `era`, `kind`, `over_cap`),
plus `language` and the local `image` and `truth` paths. Supply `work_url` or `edition_url` for a bibliographic
record when the item URL identifies only a single page. Use a language name, an ISO 15924 script code and a
plain-language period and document type. Include the earlier frozen draw rows when extending the manifest.
The `publish_image` input records whether the licence permits image publication. The bench manifest always
sets its own publication flag to false. The freeze calculates checksums from the input files and preserves
every previously frozen row. Only provenance and checksums go in Git.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/sample.py freeze-extension "$audited_draw"
python3 ArchiveProcessor/scripts/segbench/corpus/sample.py keep-extension "$audited_draw"
python3 ArchiveOCRBench/build.py
```

`keep-extension` makes hash-checked working copies in `bench-corpus/extension-v1/kept` in the bench cache.
To prepare a route run on one stratum, save its frozen JSONL rows under the same filename,
`manifest-ext-v1.jsonl`, in a run-specific cache directory. Point `BENCH_CORPUS_MANIFEST` to that snapshot
and set `BENCH_CORPUS_RUN` to a cache directory unique to the stratum and route settings. Then
`corpus/routes.py prepare` uses the existing image preparation and binds the run to that manifest's SHA-256.
The existing `report` step scores cached replies with `ocr_panel_score.score(..., 'extension-v1')`. That
profile keeps long s and historical ligatures distinct. Extension reports are written to the run directory.
Publish aggregate scores and a measurement card with each completed route slice.

### E1 · English administrative letterpress, 1651–1698

The active draw has 40 long-s pages from four trade pamphlets and a London
municipal broadside. The Internet Archive supplied the microfilm scans and
EEBO-TCP supplied the independently keyed CC0 transcriptions. The references
retain literal long s and cover the main printed text.
[Source and pairing audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e1-administrative-letterpress-replacement--2026-12-14) ·
[Measurement card](ext-e1-gpt-6.2-sol.md).

Save each required Internet Archive PDF and pinned EEBO-TCP XML under its TCP
identifier, such as `A28355.pdf` and `A28355.xml`. The PDF is available from
the manifest's `edition_url`. The exact XML is at `reference_url`. The
reconstruction checks both source hashes and uses Poppler to reproduce the
full-frame 1,800-pixel JPEGs and their UTF-8 references in a scratch directory.
The route runner checks the rebuilt images and references against the active
manifest.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e1_trade_print.py "$e1_inputs" "$e1_stage"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum E1 --stage-root "$e1_stage"
```

#### Recall diagnostic · Bodleian First Folio

The retired E1 draw contains 40 single pages from the 1623 Bodleian First Folio (Arch. G c.7). The JPEGs and
published diplomatic TEI are released by Bodleian Libraries, University of Oxford, under
[CC BY 3.0 Unported](https://creativecommons.org/licenses/by/3.0/). Kept JPEGs and UTF-8
references are in `~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/kept/E1/`.
Original TEI and licence notices are under `extension-v1/sources/E1/` in the same cache.
The [freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e1-first-folio-freeze--2026-12-13)
records the sample, the long-s scoring convention and the CHURRO-DS overlap check.
[Bodleian First Folio project licence and citation](https://firstfolio.bodleian.ox.ac.uk/about.html#licence).

To reconstruct the First Folio diagnostic, save the [pinned TEI ZIP](https://codeload.github.com/pipwillcox/BodleianFirstFolio/zip/c6bb37ad87609ebf303043e342f99f3f1fb4f01b)
as `folio.zip`. In the same directory, save the Bodleian's JPEG ZIPs for
[*Hamlet*](https://firstfolio.bodleian.ox.ac.uk/download/jpegs/F-ham.zip),
[*Macbeth*](https://firstfolio.bodleian.ox.ac.uk/download/jpegs/F-mac.zip) and
[*A Midsummer Night’s Dream*](https://firstfolio.bodleian.ox.ac.uk/download/jpegs/F-mnd.zip)
with their original filenames. The reconstruction verifies the source ZIP hashes and writes
the original JPEGs, the derived references and `draw.jsonl` to a local cache directory.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e1_first_folio.py "$e1_inputs" "$e1_derived"
```

The [diagnostic snapshot](recall-diagnostic/manifest-e1-first-folio.jsonl)
records the checksums for those 40 pages. The [historical result](recall-diagnostic/ext-e1-gpt-6.2-sol.md)
and [recall probe](ext-e1-e2-memorisation-probe.md) retain the original E1
records.

### E2 · English letterpress ephemera, 1790–1820

E2 contains one full image each from 40 distinct American broadsides and
other single-sheet prints. The Library of Congress supplies the facsimiles
and matching American Memory transcriptions. The reference retains printed
headings, imprints and table cells. It uses ordinary s for long s and omits
handwriting and library marks. [Freeze and rights record](../../../execution-plans/items/W52.bench-lang-script-expand.md#e2-letterpress-ephemera-replacement--2026-12-14) ·
[Pinned CHURRO-DS audit](e2-loc-churro-audit.json) · [Measurement card](ext-e2-gpt-6.2-sol.md).

The reconstruction downloads the original JPEG and item XML from the URLs
in the active manifest. It validates their hashes and the derived UTF-8
reference hashes and writes the pairs into the scratch stage.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e2_loc_letterpress.py \
  ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl "$e2_stage"
```

The 1792 Wollstonecraft and 1818 Shelley pages are preserved in the
[diagnostic manifest](recall-diagnostic/manifest-e2-english-classics.jsonl).
For the retired draw's source cache and reconstruction, follow its
[original freeze](../../../execution-plans/items/W52.bench-lang-script-expand.md#e2-english-letterpress-freeze--2026-12-13)
and [measurement card](recall-diagnostic/ext-e2-gpt-6.2-sol.md).

### E3 · Degraded English typescripts, 1934–1979

E3 contains 11 Archive of American Folk-Song pages and 29 Law Library of Congress
pages. The sample includes negative-image fieldwork report copies, weak and
uneven type, fading, paper texture, pencilled edits, and government tables and
indexes. The archive pages come from the [Lomax Papers and their rights statement](https://www.loc.gov/collections/john-a-lomax-and-alan-lomax-papers/about-this-collection/rights-and-access/).
The sample uses public-domain fieldwork and official archive records. The
[Law Library rights statement](https://www.loc.gov/collections/publications-of-the-law-library-of-congress/about-this-collection/rights-and-access/)
identifies its federal works as public domain in the United States and makes them
available under CC0 1.0. The [Lomax dataset](https://www.loc.gov/item/2022482299/)
and [Legal Reports dataset](https://www.loc.gov/item/2023446314) credit the
By the People volunteers, who released the reviewed transcriptions into the
public domain.

To reconstruct a pair, use the dataset number before the slash in `collection`
to choose the ZIP below. Find the CSV row where `Asset` equals `page_id`. Its
`ItemId` identifies the catalogue record and its `DownloadUrl` supplies the full-size
JPEG. Apply `src_btp.truth` to `Transcription` and save the result as UTF-8 with
no final newline. On the two `Government typescript tables` pages, also replace
each run of underscores and each pipe with a space, trim trailing whitespace
from each line, and strip outer whitespace. The references use the volunteers'
reading order and preserve visible footnotes and readable edits as transcribed.
The table pages supply text for OCR scoring. Cell geometry would require its own
reference. The originals and prepared references live under
`bench-corpus/extension-v1/sources/E3` in the bench cache, and the hash-verified
pairs are under `bench-corpus/extension-v1/kept/E3`.

| Source export | SHA-256 |
|---|---|
| [2022482299.zip](https://tile.loc.gov/storage-services/master/gdc/gdcdatasets/2022482299/2022482299.zip) | `d7044d9802c7c341cb3543d4b5ccfdbe064ecb3d2896bf7472a195a1e1f47be9` |
| [2023446314.zip](https://tile.loc.gov/storage-services/master/gdc/gdcdatasets/2023446314/2023446314.zip) | `308aaec4743af46a06e2f1f6391f924542420d33cdae4fd98c132afaa479be77` |

### E4 · French and Italian print, 1789–1904

E4 contains 20 French pages from a 1789 political pamphlet and a 1904 novel, and 20 Italian
pages from an 1881 travel journal. Commons marks the facsimiles public domain. Each reference
uses a pinned Wikisource page revision validated by two contributors. Credit the Wikisource
contributors under CC BY-SA 4.0. The [E4 freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e4-french-and-italian-print-freeze--2026-12-13)
records the page draw, source credits, reference conventions and overlap checks.

The full-leaf PNG and UTF-8 pairs are under `bench-corpus/extension-v1/kept/E4/` in
`~/Library/Caches/ArchiveSuiteRehearsal/`. The source DjVu files, validated revision HTML,
Commons rights records and audit receipts are under `bench-corpus/extension-v1/sources/E4/`.
To reconstruct the source cache, download the originals linked on the three Commons file
records and save them as `sieyes.djvu`, `vigoni.djvu` and `alhaiza.djvu`. Save each E4
manifest row's `item_url` as `<page_id>.html`. The script checks the three source hashes
and verifies each pinned revision, leaf number and validation status. Run with DjVuLibre's
`ddjvu` on PATH, Pillow 12.1.1 and Beautiful Soup 4.14.3.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e4_wikisource_print.py "$e4_inputs" "$e4_derived"
```

Combine the E4 draw with the other frozen draw rows before running `sample.py keep-extension`
to verify the reconstructed assets against the manifest hashes.

### E5 · German Antiqua print, 1878 and 1929

E5 contains 20 pages each from the sixth edition of Liebig’s *Chemische Briefe* (1878) and
the fourth edition of Wegener’s *Die Entstehung der Kontinente und Ozeane* (1929). Commons
marks the scans public domain. Each page has a pinned German Wikisource revision with
two-proofreader validation. Credit the Wikisource contributors under CC BY-SA 4.0.
[E5 freeze audit and source links](../../../execution-plans/items/W52.bench-lang-script-expand.md#e5-german-antiqua-freeze--2026-12-13).

The JPEG and UTF-8 pairs are under `bench-corpus/extension-v1/kept/E5/` in
`~/Library/Caches/ArchiveSuiteRehearsal/`. The Commons renditions, revision receipts and
overlap audits are under `bench-corpus/extension-v1/sources/E5/`.

To reconstruct E5, use the Commons filenames and the page-to-revision map in
[`e5_wikisource_german.py`](../../scripts/segbench/corpus/e5_wikisource_german.py).
Save the original Wikimedia thumbnail response (960 pixels wide for Liebig, 500 for Wegener)
as `<page_id>.jpg`, for example `liebig-008.jpg`. The cached
`commons-rights-and-image-audit.json` lists the exact rendition URLs and hashes.
Fetch each revision using the German Wikisource API with
`action=query&prop=revisions&rvprop=ids|content&rvslots=main&formatversion=2&revids=<revision>`.
Save the returned page object with its `title` and single `revisions` entry as
`<page_id>.wiki.json`. With mwparserfromhell 0.7.3, run

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e5_wikisource_german.py "$e5_inputs" "$e5_derived"
```

Combine the E5 draw with the other frozen draw rows before running `sample.py keep-extension`
to verify the reconstructed pairs against both manifest hashes.

### E6 · Arabic printed books, 1915 and 1926

E6 contains 20 pages each from Muṣṭafā Badawī Shītī's *Iṣlāḥ niẓām al-naqd fī Miṣr* (1915) and
ʿĀdil Zuʿaytir's Arabic translation of Gustave Le Bon's *al-Ārāʾ wa-al-muʿtaqadāt* (1926).
Wikimedia Commons marks both facsimiles as public domain. Arabic Wikisource contributors supplied the
validated, CC BY-SA 4.0 transcriptions. Each manifest row links to the exact transcription revision.
[E6 freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e6-arabic-print-freeze--2026-12-13).

The PNGs and UTF-8 references are under `bench-corpus/extension-v1/kept/E6/` in
`~/Library/Caches/ArchiveSuiteRehearsal/`. Source PDFs, pinned revisions, rights and audit receipts
are under `bench-corpus/extension-v1/sources/E6/` in the same cache.

To reconstruct E6, use the Commons file links in the freeze audit to save the original facsimiles
as `money.pdf` and `opinions.pdf`. Save each E6 row's permanent Wikisource Page as
`<page_id>.html`. A rendered MediaWiki API revision object containing `title` and a single
`revisions` entry with `revid` and `content` also works as `<page_id>.revision.json`.
With Beautiful Soup 4 and Poppler 26.07.0, run:

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e6_wikisource_arabic.py "$e6_inputs" "$e6_derived"
```

Combine the E6 draw with the other frozen draw rows before running `sample.py keep-extension` to
verify the reconstructed assets against the manifest hashes.

### E7 · Pre-reform Russian print, 1893 and 1908

E7 contains 32 pages from Vsevolod Solovyov's *Sovremennaya zhritsa Izidy* (1893) and eight
from Georgy Sedov's *Pravo zhenshchin na more* (1908). Commons marks the facsimiles public domain.
Every row links to a validated CC BY-SA 4.0 Russian Wikisource revision.
[E7 freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e7-russian-print-freeze--2026-12-13).

The PNGs and UTF-8 references are under `bench-corpus/extension-v1/kept/E7/` in
`~/Library/Caches/ArchiveSuiteRehearsal/`. The original PDFs, pinned wikitext and audit receipts
are under `bench-corpus/extension-v1/sources/E7/` in the same cache.

To reconstruct E7, save the original Commons facsimiles linked in the audit as `isis.pdf` and
`sea.pdf`. Use the revision IDs from the manifest's permanent links with the Russian Wikisource
MediaWiki API (`action=query&prop=revisions&rvprop=ids|content&rvslots=main&formatversion=2`,
with `revids`). Save each returned page object with its `title` and single `revisions` entry as
`<page_id>.wiki.json`. With mwparserfromhell 0.7.3 and Poppler 26.07.0, run

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e7_wikisource_russian.py "$e7_inputs" "$e7_derived"
```

Combine the E7 draw with the other frozen draw rows before running `sample.py keep-extension` to
check the reconstructed images and truth against the manifest.

### E8 · Polytonic Greek print, 1899 and 1927

E8 contains 20 pages from Panagiotis Axiotis's 1899 short-story collection and 20 pages
from Kostas Karyotakis's 1927 poetry collection. The public-domain scans come from
the University of Crete's Anemi Digital Library via Commons. The reference uses
pinned Greek Wikisource revisions validated by two contributors and is credited to
those contributors under CC BY-SA 4.0. The
[E8 freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e8-polytonic-greek-print-freeze--2026-12-13)
records the draw, reading order, scan corrections and CHURRO-DS comparisons.

The PNG and UTF-8 pairs are under `bench-corpus/extension-v1/kept/E8/` in
`~/Library/Caches/ArchiveSuiteRehearsal/`. The source facsimiles, pinned revision
responses, source records and audit receipts are under
`bench-corpus/extension-v1/sources/E8/`.

To reconstruct the source cache, download the Commons originals as `axiotis.pdf`
and `karyotakis.djvu`. From the Greek Wikisource API, query the 20 revision IDs
listed per book in `e8_wikisource_greek.py` with `action=query`, `prop=revisions`,
`rvslots=main`, `rvprop=ids|content`, `format=json` and `formatversion=2`.
Pass the IDs as a pipe-delimited `revids` parameter. Save the two responses as
`axiotis.revisions.json` and `karyotakis.revisions.json`. Run with Poppler
`pdftoppm` 26.07.0, DjVuLibre `ddjvu` 3.5.30, Pillow 12.1.1 and
`mwparserfromhell` 0.7.3. The script checks facsimile hashes, revision IDs, leaf
titles and validation markers before writing the pairs.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e8_wikisource_greek.py "$e8_inputs" "$e8_derived"
```

Combine the E8 draw with the other frozen draw rows before running
`sample.py keep-extension` to verify the reconstructed assets against the manifest.

### L10 · Polish Latin-script print, 1891 and 1908

L10 contains 20 pages from Franciszek Kostrzewski's illustrated memoir and 20
from Klemens Junosza's fiction. Both editions were printed in Warsaw. The
public-domain facsimiles come from CBN Polona via Wikimedia Commons. The UTF-8
references credit Polish Wikisource contributors under CC BY-SA 4.0 and use
the exact revisions validated by two proofreaders. The
[L10 freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l10-polish-print-freeze--2026-12-13)
records the draw, transcription conventions, and CHURRO-DS comparison.

The kept PNG and UTF-8 pairs are under `bench-corpus/extension-v1/kept/L10/`
in `~/Library/Caches/ArchiveSuiteRehearsal/`. Source facsimiles, pinned API
responses, source records and local audit receipts are under
`bench-corpus/extension-v1/sources/L10/`.

To reconstruct the source cache, download the two Commons originals named in
`l10_wikisource_polish.py` as `kostrzewski.djvu` and `junosza.djvu`. From
the Polish Wikisource API, query the 20 revision IDs listed per book with
`action=query`, `prop=revisions`, `rvslots=main`, `rvprop=ids|content`,
`format=json` and `formatversion=2`. Pass the IDs as a pipe-delimited
`revids` parameter and save the two responses as `kostrzewski.revisions.json`
and `junosza.revisions.json`. Run with DjVuLibre `ddjvu` 3.5.30, Pillow
12.1.1 and `mwparserfromhell` 0.7.3. The script checks facsimile hashes,
revision IDs, leaf titles and validation markers before writing the pairs.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/l10_wikisource_polish.py "$l10_inputs" "$l10_derived"
```

Combine the L10 draw with the other frozen draw rows before running
`sample.py keep-extension` to check the reconstructed assets against the manifest.

### N8 · Qajar Persian print and handwriting, 1831–1907

N8 contains 18 leaves of *Vaqaye'-e Ettefaqiyeh*, three of *Sharaf*, 18 pages of the 1907 Imperial Press
edition of *Yek Kalameh*, and one 1831 firman. The three print facsimiles are public domain and the
firman photograph is CC BY-SA 3.0. The manifest links each of the 40 pages to its validated
CC BY-SA 4.0 Persian Wikisource revision.
[N8 freeze audit and source links](../../../execution-plans/items/W52.bench-lang-script-expand.md#n8-qajar-persian-freeze--2026-12-13).

The rendered PNGs, original firman JPEG and UTF-8 references are under
`bench-corpus/extension-v1/kept/N8/` in `~/Library/Caches/ArchiveSuiteRehearsal/`. The original
facsimiles, pinned wikitext and audit receipts are in `bench-corpus/extension-v1/sources/N8/`.

To reconstruct N8, save the Commons facsimiles from the audit as `vaqaye.pdf`, `sharaf04.pdf`,
`kalameh.pdf` and `farman.jpg`. Fetch the revision IDs in the manifest using the Persian Wikisource
MediaWiki API (`action=query&prop=revisions&rvprop=ids|content&rvslots=main&formatversion=2`, with
`revids`). Save each returned page object with its `title` and single `revisions` entry as
`<page_id>.wiki.json`. With mwparserfromhell 0.7.3 and Poppler 26.07.0, run

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/n8_wikisource_persian.py "$n8_inputs" "$n8_derived"
```

Combine the N8 draw with the other frozen draw rows before running `sample.py keep-extension` to
check the reconstructed images and truth against the manifest.

### E9 · Hebrew printed books, 1820–1926

E9 has 40 Hebrew-primary leaves from nine printed volumes, including seven bilingual Hebrew–German
leaves. Each leaf has a public-domain facsimile and a pinned, validated Hebrew Wikisource revision.
The bilingual leaves also carry pinned German Wikisource revisions. Wikisource contributors'
transcriptions are CC BY-SA 4.0.
[E9 freeze audit and source links](../../../execution-plans/items/W52.bench-lang-script-expand.md#e9-hebrew-print-freeze--2026-12-13).

The kept PNG and UTF-8 reference pairs are under `bench-corpus/extension-v1/kept/E9/` in
`~/Library/Caches/ArchiveSuiteRehearsal/`. The original PDFs, revision JSON and audit receipts
are in `bench-corpus/extension-v1/sources/E9/`.

To reconstruct E9, save the PDFs from the audit as `<book-key>.pdf` using the keys in
[`e9_wikisource_hebrew.py`](../../scripts/segbench/corpus/e9_wikisource_hebrew.py). Use the
Hebrew and German Wikisource MediaWiki APIs to fetch the corresponding `revids` with
`action=query&prop=revisions&rvprop=ids|content&rvslots=main&formatversion=2`. Save each returned
page object with its `title` and single `revisions` entry as `<page_id>.wiki.json` for Hebrew
or `<page_id>.de.wiki.json` for German. With mwparserfromhell 0.7.3 and Poppler 26.07.0, run

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e9_wikisource_hebrew.py "$e9_inputs" "$e9_derived"
```

Combine the E9 draw with the other frozen draw rows before running `sample.py keep-extension`
to verify the reconstructed pairs against the manifest.

### E10 · Qing vertical Chinese woodblock print, 1801–1888

The active extension records E10 as a coverage gap. The source audit retired
all 40 pages from independent comparisons. See the [replacement search](e10-l16-source-hygiene.md#e10--coverage-gap-after-retirement).

The historical E10 draw contains 40 Classical Chinese pages in Traditional Han script from three
BULAC editions. The catalogue marks the scans as public domain. The matched
PAGE XML transcriptions come from the [CHI-KNOW-PO full-page release](https://doi.org/10.5281/zenodo.14452717)
under CC BY 4.0. Every page contributes lines to the project's separate
public training split, so comparisons should identify readers trained on it.
[E10 freeze audit and source links](../../../execution-plans/items/W52.bench-lang-script-expand.md#e10-qing-vertical-chinese-print-freeze--2026-12-13).

The raw JPEG and XML pairs and derived UTF-8 text live in the rehearsal cache
under `bench-corpus/extension-v1/sources/E10/`. The hash-verified pairs for
scoring are in `bench-corpus/extension-v1/kept/E10/`.

To reconstruct a pair, extract the `<page_id>.jpg` and `<page_id>.xml` members
from `GT-chiknowpo.zip`. Use the JPEG bytes directly. From the XML, take
`TextRegion` elements whose type starts with `MainText` first, preserving XML
order, followed by the other regions in XML order. Within each region, take
each `TextLine/TextEquiv/Unicode` in its published order, trim its outer
whitespace, drop empty values, and join the lines with LF plus a final LF.
Use the line text directly because some region summaries add the literal
marker `TEXT`. Compare both SHA-256 hashes with the frozen E10 row.

### N9 · Historical Korean books, c. 1897–1923

N9 has 40 Korean-primary benchmark scans from four public-domain printed books. Ten are two-page
woodblock spreads and 30 are single pages. The script tags use ISO 15924 `Hang` for Hangul and
`Kore` for mixed Hangul–Hanja in the reference. Every scan has a pinned Korean Wikisource
revision with second-proofreader validation. Credit the contributors under CC BY-SA 4.0.
[N9 freeze audit and source links](../../../execution-plans/items/W52.bench-lang-script-expand.md#n9-historical-korean-print-freeze--2026-12-13).

The kept PNG and UTF-8 pairs are under `bench-corpus/extension-v1/kept/N9/` in
`~/Library/Caches/ArchiveSuiteRehearsal/`. The original PDFs and DjVu files, revision receipts and
overlap audits are in `bench-corpus/extension-v1/sources/N9/`.

To reconstruct N9, save the four facsimiles from the audit as `<book-key>.pdf` or
`<book-key>.djvu`, using the keys and extensions in
[`n9_wikisource_korean.py`](../../scripts/segbench/corpus/n9_wikisource_korean.py). Fetch each
pinned revision using the Korean Wikisource API with
`action=query&prop=revisions&rvprop=ids|content&rvslots=main&formatversion=2&revids=<revision>`.
Save the returned page object with its `title` and single `revisions` entry as
`<page_id>.wiki.json`, for example `kyemong-006.wiki.json`. With Poppler 26.07.0,
DjVuLibre 3.5.30, Pillow 13.0.0 and mwparserfromhell 0.7.3, run

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/n9_wikisource_korean.py "$n9_inputs" "$n9_derived"
```

Combine the N9 draw with the other frozen draw rows before running `sample.py keep-extension`
to verify the reconstructed pairs against the manifest.

### N7 · Meiji Japanese cholera publications

N7 has 40 scans of two-page spreads from three National Diet Library books published in 1877–1884.
They follow cholera across government notices, a hospital guide and a prevention song. The
[source inventory](n7-meiji-candidates.csv) pairs each 2,400-pixel IIIF image with its pinned Minna de
Honkoku transcription. The [freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n7-meiji-freeze--2026-12-06)
records the rights, overlap checks, reference limitations and examples of terms and dates to look for.

For offline reconstruction, save the files from the candidate CSV as `PID-NNN.jpg` and
`PID-NNN.txt`, with the canvas number padded to three digits. Save the per-book IIIF manifests
linked in the audit as `PID.json` and the [pinned release README](https://raw.githubusercontent.com/yuta1984/honkoku-data/61d67b505e316230319512a9281cb2e36625a129/README.md)
as `release.md` in the same input folder. Run from the repository root with a separate output folder in
the bench cache. The first command verifies the source hashes and reconstructs the reference text. The
second verifies the derived files against the frozen manifest and restores the kept copies.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/n7_meiji.py "$n7_inputs" "$n7_derived"
python3 ArchiveProcessor/scripts/segbench/corpus/sample.py keep-extension "$n7_derived/draw.jsonl"
```

### N13 · 16th-century Syriac manuscript

**Coverage gap.** The Gospel pages and their scores are historical.
The Vienna team used the source dataset for Transkribus training.
[Historical manifest](https://github.com/charlesapetersen/Archive-Lab/blob/abb9bd2c3dc053a19cc1fd1b5713a098582442f2/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) · [Source receipt](n13-n21-source-hygiene.md).

N13 contains 40 JPEG page scans from the Austrian National Library's ÖNB Cod. Syr. 1, a single manuscript
in Serto script. The published PAGE XML and scans come from HTR Winter School 2024, version 1.0.0.
The catalogue lists CC BY 4.0 and the project repository supplies CC BY-SA 4.0. The cached files carry
the project's CC BY-SA 4.0 attribution. [Zenodo release](https://doi.org/10.5281/zenodo.14714089) ·
[Project licence](https://github.com/HTR-School-Vienna/2024--Syriac/blob/main/LICENSE.md) ·
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).

In the bench cache, `extension-v1/kept/N13/` holds the original JPEGs, original PAGE XML and the UTF-8
text used for scoring. To reconstruct a pair, take `images/<page_id>.jpg` from `images.zip` and
`page/<page_id>.xml` from `page.zip` at Zenodo record 14714089. The XML names the corresponding JPEG.
Use `corpus/common.py`'s `page_xml_text` on the raw XML bytes and encode the result as UTF-8, with no
added newline. Keep the published region order, line text, punctuation and selected diacritics. The
reference includes annotated marginalia and folio numbers. It omits vowel dots and dots of hardening
and softening. Verify the JPEG and UTF-8 SHA-256 hashes against the N13 rows before scoring.
[N13 freeze record](../../../execution-plans/items/W52.bench-lang-script-expand.md#n13-syriac-manuscript-freeze--2026-12-13).

### N10 — Urdu Nastaliq print

N10 contains 40 nineteenth-century Urdu Nastaliq leaves from six publications
in the Diachronic Urdu Text and Image Corpus (DUTI). The source includes a
Hyderabad agricultural journal, legal and land-survey publications, a Lahore
local history, and a farming manual. The manifest pins the original JPEG
and manually typed UTF-8 reference to the same release and scan ID.
[Freeze and rights](../../../execution-plans/items/W52.bench-lang-script-expand.md#n10-urdu-nastaliq-replacement--2026-12-14) ·
[Pinned CHURRO-DS audit](n10-duti-churro-audit.json) · [Measurement card](ext-n10-gpt-6.2-sol.md).

Reconstruct the SHA-256-checked pairs into scratch storage using the scoring
environment. The script keeps the original full-leaf JPEGs and normalizes
the human text to NFC with joined whitespace and a final newline.

```zsh
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python3" \
  ArchiveProcessor/scripts/segbench/corpus/n10_urdu_print.py \
  ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl "$n10_stage"
```

The original 20 *Bagh-o-Bahar* and 20 *Asbab-e-Baghawat-e-Hind* pages remain
reproducible under their original page IDs and reference convention.
[Historical manifest and score](../../../execution-plans/items/W52.bench-lang-script-expand.md#n10-urdu-nastaliq-print-freeze--2026-12-13).

### N11 — Bengali print, 1887 and 1894

N11 pairs 20 leaves of *Hitadeep* (1887) with 20 leaves of *Katha-chatustay*
(1894), both published in Calcutta. Scans come from the Digital Library of
India via Wikimedia Commons and are marked public domain. The Bengali
Wikisource references are CC BY-SA 4.0. Each page ID ends in the one-based PDF
leaf, and each `item_url` pins that leaf's validated Wikisource revision.
[Freeze audit and source credits](../../../execution-plans/items/W52.bench-lang-script-expand.md#n11-bengali-print-freeze--2026-12-13).

The bench cache keeps the 40 full-page PNG and UTF-8 pairs in
`extension-v1/kept/N11/`. The PDFs, pinned wikitext records, source receipt,
audit summaries and `stage.py` are in `extension-v1/sources/N11/`. Rebuild
from that source folder with Python, `mwparserfromhell`, Pillow and Poppler
26.07.0. Run `python3 stage.py . <output directory outside Git>` with
`pdftoppm` on PATH. The script rasterizes each leaf at 1,280 pixels wide,
flattens the transcription in reading order and writes NFC UTF-8 with a final
newline. Check both SHA-256 hashes against the manifest before scoring.

### N12 — Vietnamese Quốc ngữ administrative survey, 1924

N12 contains 40 full leaves of Henri Cucherousset's *Xứ Bắc-kỳ ngày nay*,
translated by Trần Văn Quang (Éditions de l'Éveil économique, Hanoi, 1924).
The Vietnamese survey covers public health, schools, irrigation, roads and
waterways, commerce, agriculture, forests, mining and village administration.
The public-domain facsimile comes from Wikimedia Commons via Sách Cho Mọi
Người. The National Library of Viet Nam records the edition as M3772(4).
Vietnamese Wikisource supplies the 40 validated page transcriptions under
CC BY-SA 4.0. Each row pins the PDF SHA-256, the one-based PDF leaf, its
Wikisource revision and both frozen asset hashes.
[Facsimile and rights](https://commons.wikimedia.org/wiki/File:Xu_Bac_ky_ngay_nay.pdf) ·
[National Library catalogue](https://sach.nlv.gov.vn/sach/cgi-bin/sach?a=d&d=BVcyZDbkm1924) ·
[Wikisource page index](https://vi.wikisource.org/wiki/Mục_lục:Xu_Bac_ky_ngay_nay.pdf).

[The reconstruction script](../../scripts/segbench/corpus/n12_vietnamese_survey.py)
downloads the fixed facsimile and retrieves the exact revisions. Run it with
the extension manifest and a scratch directory, using Python with Pillow
and `mwparserfromhell` and Poppler 26.07.0. It renders full PNGs at 1,800
pixels on the longer side and emits NFC UTF-8 references in column order.
The reference keeps printed headings, spelling, diacritics and fragments
at the page edges. It omits folios, captions and illustration labels.
Two independent reconstructions matched all 80 hashes.
[Measurement card](ext-n12-gpt-6.2-sol.md) ·
[Pinned dataset audit](n12-tonkin-overlap-audit.json).

### N12 — Vietnamese Quốc ngữ print, 1925 and 1930

Historical record. The two Saigon novel editions contributed 40 leaves
to the original N12. VietAge-OCR includes 34 of them in training and six
in test. The novel input IDs, digests and scores remain reproducible
at the audited revision.
[Historical manifest](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) ·
[Historical Sol card](https://github.com/charlesapetersen/Archive-Lab/blob/2407692d5/ArchiveProcessor/segbench-results/bench-corpus/ext-n12-gpt-6.2-sol.md).

## The reference routes (2026-10-17)

The 96's prompt, 2400 px inputs and scorer, through the panel's write-ahead ledger. NES %, failures scored 0;
"answered" leaves failures out; the second score maps historical letter forms (L5-L8) or drops diacritics (N1,
N3, N4).

| stratum | Gemini 3.8 Flash | answered | 2nd | Qwen3-VL 235B | answered | 2nd | Apple Vision |
|---|---:|---:|---:|---:|---:|---:|---:|
| L5 | 63.2 | 64.0 | 65.6 | 54.1 | 62.7 | 55.7 | 38.4 |
| L6 | 72.9 | 85.7 | 73.7 | 47.7 | 57.0 | 48.2 | 22.4 |
| L7 | 58.0 | 59.4 | 60.0 | 42.5 | 51.6 | 43.7 | 16.3 |
| L8 | 87.8 | 90.0 | 90.7 | 86.7 | 87.8 | 89.6 | 72.8 |
| N1 | 74.7 | 80.7 | 75.8 | 44.8 | 56.0 | 49.5 | – |
| N3 | 88.8 | 91.1 | 90.3 | 47.9 | 51.8 | 54.2 | – |
| N4 | 46.1 | 46.1 | 67.8 | 12.3 | 32.8 | 14.8 | – |
| all | 70.3 (419/440) | 73.8 | | 51.6 (365/440) | 62.1 | | 37.5 (Latin, 320) |

**It separates readers.** Gemini minus Qwen, paired page by page (`routes-paired.json`): 18.7 NES points over
all 440 pages (95% interval 16.1 to 21.5, permutation p 0.0005); clear in six strata, from L5's 9.1 (4.9 to 13.6)
to N3's 40.9; not in L8, early print, where both read well (1.1, interval -2.7 to 4.5, p 0.62). The 96 could not
separate readers 1 NES apart; how small a gap this set resolves is for `W43.sweep`, with more routes.

**Cost.** $3.06 booked, an upper bound: seven calls a tool timeout or a stop cut off are booked at the key's
day-billing ceiling ($0.020 each). Gemini $0.0042 a page (1,443 prompt and 886 completion tokens on average; the
Hebrew pages about $0.010, three times the rest), Qwen $0.0024 (3,600 and 1,944). The plan had assumed $0.0047 a
page for the two together; the measured figure is $0.0066, and the plan's 50% headroom for other scripts was too
little for Hebrew.

**Failures.** Gemini's 21 were provider errors (HTTP 500 mid-reply, not billed); the panel's rule scores them 0
and they were not re-asked. Qwen's 75 ran to the 8,192-token limit, mostly repeating one line: 25 of the 40 Hebrew
pages, and 11-14 in each of L5, L6 and L7.

**Caveats.** Each source keeps its own transcription conventions, so a stratum is comparable across routes, not
with the 96 or with another stratum. N4 understates every route: its truth is the main text only (the prompt asks
for everything, masorah included) and almost all of it carries no vowel points, which Gemini writes; its
second score is the fairer one. Apple Vision runs the app's settings (English, language correction on), so it
reads only the Latin strata, and reads old hands poorly.

Files: `manifest.jsonl` (the frozen pages), `drops.jsonl`, `routes.csv` (by route and stratum),
`routes-pages.csv` (by route and page, public page ids, no text), `routes-paired.json`.

Script specialists (W43.script-specialists): open line models built for these hands, read on the Mac with
kraken, in [`specialists.md`](specialists.md) (`specialists.csv`, `specialists-pages.csv`).

Open-model FarmShare sweep (2026-10-19 runs, scored 2026-10-20, a review baseline): GLM-OCR, LightOnOCR-3 0.8B and
4B, PaddleOCR-VL 1.5, Qwen3-VL 8B, Qwen3.5 4B, Ling 3 Flash VL (4 GPUs) and stock PP-OCRv6 on all 895 pages, beside the Qwen 27B/35B FarmShare rows, in
[`open-sweep-20261019.md`](open-sweep-20261019.md) (`open-sweep-20261019.csv`, `-pages.csv`, `.json`).

The sweep's capped pages read again (W46.ocr-loops, 2026-10-21 to 23): n-gram blocking, half size, a second reader,
kraken PP-OCRv6 and two cascades, on the 895 and the 96, in [`loop-rerun-20261021.md`](loop-rerun-20261021.md)
(`loop-rerun-20261021.csv`, `-pages.csv`, `-tables.md`, `.json`).

### N27 · Popol Wuj colonial manuscript, c. 1701–1703

**Historical draw.** Retired from the active extension on 2026-12-14. Use revision `2407692d5` for reconstruction. [Retirement and candidate checks](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

N27 contains 40 complete folio sides of Newberry Library Ayer MS 1515, with
K’iche’ and historical Spanish in parallel handwritten columns. The Newberry’s
[Open Access Policy](https://www.newberry.org/policies#open-access-policy) permits
lawful reuse of reproductions. The archive’s [research guide](https://www.newberry.org/collection/research-guide/popol-vuh)
identifies the manuscript and the Newberry–Ohio State University digitization.
The source scans and reference texts are already published by their custodians.
The benchmark publishes coverage and hashes.

The rehearsal cache under `bench-corpus/extension-v1/sources/N27/` retains the
40 JPEGs, source TEI, MIT license, folio list, `reconstruct.py` and audit receipts.
The kept scoring copies are under `bench-corpus/extension-v1/kept/N27/`.
Use the `facsimiles/MS1515v2_f<folio>.jpg` bytes from the
[pinned facsimile release](https://github.com/ontoligent/popolwuj/tree/4ae12db85000043a1d16021f0d755b88219c819d/facsimiles)
and `xom-all-flat-mod-pnums.xml` from the
[pinned MIT-licensed Multepal release](https://github.com/Multepal/popolwuj-original/tree/b97020ee7ae2c877e459dcdd3e3ca31162c3f740).
The [freeze record](../../../execution-plans/items/W52.bench-lang-script-expand.md#n27-popol-wuj-manuscript-freeze--2026-12-14)
identifies the 40 folio sides and records the overlap checks.

In each TEI column, start at the `pb` whose `xml:id` (K’iche’) or `corresp`
(Spanish) is `xom-f<folio number>-s1` for recto or `xom-f<folio number>-s2`
for verso. Stop at the next `pb`. Use `lb` breaks and retain text in reading
order. Use only `abbr` for `choice`. Remove `note`, `del`, `gap`, and `expan`
elements and their contents. Collapse whitespace within each line and drop
empty lines. Join the K’iche’ lines with LF, append a blank line, then append the
Spanish lines and a final LF. Encode the result as UTF-8 and compare both
SHA-256 hashes with the frozen N27 row.

### N16 · Armenian poetry in print, 1907

N16 contains the first 40 pages of poetry in Shushanik Kurghinian’s *The Bells
of Dawn*, fascicle I, printed at Serovbe Avagian’s press in Nakhichevan-on-Don.
The National Library of Armenia facsimile is public domain according to its
Wikimedia Commons record. The Armenian Wikisource contributors’ revisions
are available under CC BY-SA 4.0. Every manifest row links to its exact
transcription revision. [Scan and rights record](https://commons.wikimedia.org/wiki/Special:Redirect/page/152364989) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

The rehearsal cache retains the PDF and Wikisource API receipt as
`bench-corpus/extension-v1/sources/N16/kurghinian.pdf` and `pinned-revisions.json`.
To reconstruct the receipt, collect the 40 revision IDs from the N16
`item_url` values in the manifest and request them together using the
Armenian Wikisource MediaWiki API with `action=query`, `format=json`,
`formatversion=2`, `prop=revisions`, `rvprop=ids|content`, `rvslots=main`
and pipe-separated `revids`. To reconstruct the page pairs, pass the PDF,
revision receipt and a scratch output folder to
[`n16_kurghinian.py`](../../scripts/segbench/corpus/n16_kurghinian.py).
Use Poppler 26.07.0 to reproduce the full-page 144 dpi PNGs and verify
both SHA-256 hashes against the manifest. The [freeze record](../../../execution-plans/items/W52.bench-lang-script-expand.md#n16-armenian-print-freeze--2026-12-14)
documents the reference convention and overlap checks.

### N20 · Tamil and English in print, 1840

N20 contains 20 vocabulary pages and 20 pages of dialogues from Innocent
Nicholas’s *A Vocabulary of English and Tamil Words*, published in Madras in
1840. The print places English entries on the left and their Tamil counterparts
on the right. Wikimedia Commons marks Info-farmer’s facsimile public domain.
The Tamil Wikisource contributors’ transcriptions are licensed under CC BY-SA
4.0. Every manifest row links to the exact revision from which its reference
was adapted. [Scan and rights record](https://commons.wikimedia.org/wiki/Special:PermanentLink/948089282) ·
[Pinned Wikisource index](https://ta.wikisource.org/wiki/Special:PermanentLink/1645561) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

For reconstruction, save the original Commons PDF as `nicholas.pdf`. Save
the rendered HTML of each pinned Tamil Wikisource reference as
`pinned-NNN.html`, using the three-digit PDF page number in its manifest ID.
Pass the PDF, the folder of pinned HTML files and a scratch output folder to
[`n20_nicholas.py`](../../scripts/segbench/corpus/n20_nicholas.py). The script
uses Beautiful Soup and Poppler 26.07.0, produces full-page 144 dpi PNGs and
extracts the UTF-8 references. Verify both asset hashes against the manifest.

Read each English entry or dialogue turn followed by its Tamil counterpart.
The references retain the folio and running head, follow the transcribers’
word spacing and punctuation, and omit ornamental rules and dotted leaders.
The extraction restores the pairing at the end of folio 139, the text split
between folios 149 and 150, and a visible omitted word on folio 152. The [freeze record](../../../execution-plans/items/W52.bench-lang-script-expand.md#n20-tamil-and-english-print-freeze--2026-12-14)
documents the audit and local cache.

### E13 · Japanese kuzushiji earthquake reports, 1855 or later

E13 contains 40 full openings of *従往古地震御届書記誌之一*
(*Chronicle of Earthquake Reports*, vol. 1), manuscript L000455. The
University of Tokyo describes it as a handwritten copy from the Ansei era or
later. The sample includes accounts of the 1855 Ansei Edo and 1847 Zenkoji
earthquakes. The Earthquake Research Institute Library, The University of
Tokyo, provides the images under terms it describes as equivalent to
CC BY 4.0. Minna de Honkoku contributors provide the completed transcriptions
under CC BY-SA 4.0. [Catalogue](https://da.dl.itc.u-tokyo.ac.jp/portal/en/assets/91c990e4-3790-1310-23dd-d67478bea5bb) ·
[Scan reuse terms](https://www.lib.u-tokyo.ac.jp/ja/library/contents/archives-top/reuse) ·
[Pinned transcription release](https://github.com/yuta1984/honkoku-data/tree/1784a45287e53f57bd8f5b38d7519f7d87cc95f1/v3/honkokuv1/015174438b5e1069f5f5afa600f2a30e).

Save the [IIIF manifest](https://da.dl.itc.u-tokyo.ac.jp/portal/repo/iiif/91c990e4-3790-1310-23dd-d67478bea5bb/manifest)
and the [pinned Honkoku ZIP](https://codeload.github.com/yuta1984/honkoku-data/zip/1784a45287e53f57bd8f5b38d7519f7d87cc95f1).
For canvases 3–42, use each image service ID with
`/full/3000,/0/default.jpg` and save the resulting JPEG as `NNN.jpg` in
one folder. The IIIF server resizes the complete frame to 3,000 pixels wide.
Pass the manifest, ZIP, JPEG folder and an output folder to
[`e13_earthquake.py`](../../scripts/segbench/corpus/e13_earthquake.py).
The script matches all 40 canvas IDs to completed transcription files.
It keeps the source reading order, flattens split-column notes, drops ruby
readings and proofing markup, and retains the transcribed spelling and
repetition marks. Compare each JPEG and resulting UTF-8 text with its
SHA-256 digest in the manifest.
[Freeze record](../../../execution-plans/items/W52.bench-lang-script-expand.md#e13-japanese-kuzushiji-earthquake-reports-freeze--2026-12-14).

### N21 · Tibetan Uchen woodblock facsimiles

**Coverage gap.** The Old Zhol facsimile pages and their scores are historical.
The source pages are part of the public ALL-BDRC training split.
[Historical manifest](https://github.com/charlesapetersen/Archive-Lab/blob/abb9bd2c3dc053a19cc1fd1b5713a098582442f2/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) · [Source receipt](n13-n21-source-hygiene.md).

N21 has 40 complete scans of *pecha* pages, the long, narrow leaves of Tibetan
books, from Tsongkhapa’s *Collected Works* (BDRC MW635). The copy was published
in New Delhi in 1978–1979 from prints made with the 1897 Old Zhol woodblocks
of Lhasa. BDRC marks this edition public domain. The Buddhist Digital
Resource Center and Asian Legacy Library provide the scan and reference
pairs under CC0 1.0. The Asian Classics Input Project created the references.
They preserve the six main text lines, with occasional source notation
such as `H.`, `.H` and `?`. The scan includes marginal labels and page numbers
outside the reference text.
[Edition catalogue](https://library.bdrc.io/show/bdr:MW635) ·
[Rights and imprint record](https://purl.bdrc.io/resource/MW635.ttl) ·
[Pinned data and license](https://huggingface.co/datasets/BDRC/ALL-BDRC-alignments/tree/3b00426aa9aa3821492a819e7a798e7a5572fa77).

To reconstruct the draw, download the
[pinned Parquet shard](https://huggingface.co/datasets/BDRC/ALL-BDRC-alignments/blob/3b00426aa9aa3821492a819e7a798e7a5572fa77/data/train-00000-of-00032.parquet)
to the external staging directory. With Pillow and PyArrow installed, run the
command below. It checks the shard’s SHA-256, takes ten of the eligible
six-line Uchen pages from each of four volumes, and writes lossless PNGs of
the entire bitonal TIFF frames without rescaling. The output includes
`draw.jsonl` and `source-pairs.jsonl` with the exact Parquet row and SHA-256
digests of the source TIFF, frozen PNG and reference.

```bash
python3 -B ArchiveProcessor/scripts/segbench/corpus/n21_tibetan_woodblock.py \
  "$n21_shard" "$n21_output"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n21-tibetan-woodblock-facsimile-freeze--2026-12-14).

### E15 · Declassified Pentagon Papers typescript (1969)

E15 pairs PDF pages 4–43 of *NATO and SEATO: A Comparison* (Part IV.A.1,
NARA 5890488) with the matching validated English Wikisource pages.
The Pentagon Papers were delivered to the Secretary of Defense in 1969.
The National Archives’ release provides the full scanned frames, including
the declassification stamps, original classification markings and folios.
The scans are public-domain U.S. government works. Wikisource contributions
are available under CC BY-SA 4.0. Each manifest row links to its scan and
pinned transcription revision.
[National Archives release](https://www.archives.gov/research/pentagon-papers) ·
[Scan rights record](https://commons.wikimedia.org/wiki/Special:PermanentLink/911236131) ·
[Wikisource index](https://en.wikisource.org/wiki/Index:Pentagon-Papers-Part_IV._A._1.djvu) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

To reconstruct the 40 pairs, use Poppler’s `pdftoppm` and
[`e15_pentagon_papers.py`](../../scripts/segbench/corpus/e15_pentagon_papers.py).
The source folder contains the [National Archives PDF](https://nara-media-001.s3.amazonaws.com/arcmedia/research/pentagon-papers/Pentagon-Papers-Part-IV-A-1.pdf)
as `part-iv-a-1.pdf`, the [Commons DjVu](https://upload.wikimedia.org/wikipedia/commons/0/0d/Pentagon-Papers-Part_IV._A._1.djvu)
as `part-iv-a-1.djvu`, and `pages.json` with the pinned Wikisource revisions
from the MediaWiki action API (`prop=revisions`, `rvprop=ids|content`,
`rvslots=main`, `formatversion=2`). It checks both source files and renders
the complete PDF frames to PNG at 160 DPI. It flattens the Wikisource
markup, keeps the displayed table cells across each row and the text
within each cell, preserves the visible notes and omits dotted leaders.
The output lists both SHA-256 digests and the revision URL for every pair.

```bash
python3 -B ArchiveProcessor/scripts/segbench/corpus/e15_pentagon_papers.py \
  "$e15_source" "$e15_output"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e15-pentagon-papers-typescript-freeze--2026-12-14).

### E16 · Indonesian newspapers (1960–1965)

E16 pairs 40 full HistoriKorpus scans with 536 published manual article
transcriptions. The sample takes 9 pages of *Bintang Timur*, 13 of *Duta
Masjarakat* and 18 of *Indonesia Merdeka*. It uses newspaper IDs 1–24
and 33–52, excluding IDs 4, 13, 34 and 37 because their article references
were visibly partial or unusually short. The scan credit is National
Library of Indonesia (Perpusnas), Khastara. HistoriKorpus v2 marks the
scans Public Domain Mark 1.0 and licenses the transcriptions by Iis
Afriyanti, Nabil Muhammad Azzam and Adila Krisnadhi under CC BY 4.0.
[Dataset and rights](https://doi.org/10.17632/b6p3jgdx83.2) ·
[Pinned release and transcription rules](https://github.com/histori-id/historikorpus/tree/53ff2176a00ea892cc69c2aba58239cf67244d23).

For reconstruction, stage the `articles.jsonl` and `newspapers.jsonl`
files from that commit's `data/jsonl/` directory. Use the E16 manifest
rows to retrieve the source JPEGs by `item_url`. Save each JPEG under
the basename of `source_image_member` and create `drive-ids.json` mapping
that member path to the file ID in `item_url`. Check each source SHA-256
against `source_image_sha256`. The builder keeps the full image frame
and rescales it to 3,600 pixels on its longest side. The frozen JPEGs
were built with Pillow 12.1.1 and libjpeg-turbo 3.1.3. The references join
article titles and bodies by source article ID after whitespace and
Unicode normalization. The ID order can differ from printed order, and the references
omit ads and image captions. Check the returned image and reference
digests against the frozen manifest.

```bash
python3 -B ArchiveProcessor/scripts/segbench/corpus/e16_histori_korpus.py \
  "$e16_source" "$e16_output"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e16-indonesian-newspaper-freeze--2026-12-14) ·
[GPT-6.2 Sol measurement card](ext-e16-gpt-6.2-sol.md).

### N14 · Ge’ez manuscript handwriting (1837–1839)

N14 uses 40 full folio sides from *The Acts of Lālibalā*, British Library
Or 718. The library identifies the Ethiopian manuscript as out of copyright
under Ethiopian law and asks users to reuse the images respectfully. Nafisa
Valieva, Dorothea Reule, Eugenia Sokolinski and Pietro Maria Liuzzo are
credited in the Beta maṣāḥǝft edition. The pinned TEI transcription is
CC BY-SA 4.0. The public benchmark carries links, hashes and scores.
[British Library catalogue and terms](https://searcharchives.bl.uk/catalog/032-003358963) ·
[Beta maṣāḥǝft catalogue](https://betamasaheft.awhamburg.de/manuscripts/BLorient718/main) ·
[Pinned transcription](https://github.com/BetaMasaheft/Manuscripts/blob/4a87e56e5ed81f0c1c845afa1ccfd61f08d3be88/LondonBritishLibrary/orient/BLorient718.xml).

Save the IIIF manifest as `or718-manifest.json`, the pinned XML as
`BLorient718.xml`, and the manifest rows’ `image_url` downloads as
`images/<folio>.jpg` using the `folio` field. The builder verifies the IIIF
and TEI input digests and extracts each side’s two main-text columns,
retaining the edition’s Ethiopic spelling, punctuation and numerals. Compare
the rebuilt image and reference digests with the N14 extension rows.

```bash
python3 -B ArchiveProcessor/scripts/segbench/corpus/n14_ethiopic_manuscript.py \
  --source "$n14_source" --output "$n14_output" --manifest "$n14_manifest"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n14-ethiopic-manuscript-freeze--2026-12-14) ·
[GPT-6.2 Sol measurement card](ext-n14-gpt-6.2-sol.md).

### N22 · Gujarati book print (1923–1929)

N22 pairs 20 pages each from Mahadevbhai Desai's *Ek Dharmayuddha*,
on the Ahmedabad mill strike, and *Bardoli Satyagrahno Itihas*, on
the Bardoli tax resistance. Wikimedia Commons credits the Gandhi
Heritage Portal and marks the editions as public domain in India
and the United States. Gujarati Wikisource contributors supplied
the validated transcriptions under CC BY-SA 4.0. The public benchmark
provides source links, manifest hashes and scores.
[1923 edition](https://commons.wikimedia.org/wiki/File:Amdavad_na_Milmajuroni_Ladat_no_Itihas.pdf) ·
[1929 edition](https://commons.wikimedia.org/wiki/File:Bardoli_Satyagrahno_Itihas.pdf) ·
[Pinned transcription snapshot](https://huggingface.co/datasets/ramSeraph/indic_wikisource/blob/c4212543644de27c08779061f1b5bbc79715477a/gu.parquet).

Save the Commons originals as `amdavad.pdf` and `bardoli.pdf` and the
pinned snapshot as `gu.parquet`. The builder checks all three source
digests, extracts the original page JPEGs with Poppler `pdfimages -j`,
and flattens markup in the validated body text. It uses PDF page numbers,
which can differ from the printed folios. Compare the rebuilt image
and reference digests with the N22 rows in `manifest-ext-v1.jsonl`.
Use a Python environment with Pillow and PyArrow and put `pdfimages`
on `PATH`. The verified rebuild used Poppler 26.07.0.

```bash
python3 -B ArchiveProcessor/scripts/segbench/corpus/n22_gujarati_print.py \
  --source "$n22_source" --output "$n22_output" --manifest "$n22_manifest"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n22-gujarati-book-print-freeze--2026-12-14) ·
[GPT-6.2 Sol measurement card](ext-n22-gpt-6.2-sol.md).

### E11 · Western Yiddish Vaybertaytsh print (1737)

Forty pages of the Amsterdam Ashkenazi community's printed regulations, drawn
at regular intervals from digitized body pages 8–57. These are the original
page JPEGs and matching corrected text exports from Ronny Reshef and Mirjam
Gutschow's YidTakNL release. The release grants CC BY 4.0 on the paired
dataset. The National Library of Israel lists the historical imprint, from
the Valmadonna Trust collection, as public domain. Credit the community as
the creator, the library as the holder and Reshef and Gutschow as the source
of the digital pairs. [Versioned deposit](https://doi.org/10.6084/m9.figshare.25422844.v1) ·
[Dataset licence](https://figshare.com/articles/dataset/Dataset_for_Transkribus_Vaybertaytsh_HTR_model/25422844) ·
[Catalogue and rights](https://www.nli.org.il/en/books/NNL_ALEPH990012586850205171/NLI).

Download the JPG and TXT addresses from the E11 manifest rows into one
directory, using the filename at the end of each URL. The script preserves
both files byte for byte. The text export includes visible historical letter
marks, headings, folio labels and catchwords as transcribed by the editors.
Compare the resulting image and reference digests with the frozen rows.

```sh
python3 -B ArchiveProcessor/scripts/segbench/corpus/e11_yiddish_print.py \
  --source "$e11_source" --output "$e11_output" --manifest "$e11_manifest"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e11-western-yiddish-print-freeze--2026-12-14) ·
[GPT-6.2 Sol measurement card](ext-e11-gpt-6.2-sol.md).

### L16 · Classical Nahuatl census and land records

The active L16 draw contains 24 sides of the Ocotelolco census (BnF Mexicain
265) and 16 sides of a Teotihuacan land and lordship account (BnF Mexicain 243).
Credit the Bibliothèque nationale de France and CIESAS Amoxcalli. The images
and human transcriptions are used locally. The manifest pins the source URLs,
folio IDs and both file digests. [Pre-freeze source receipt](e10-l16-source-hygiene.md#l16--classical-nahuatl-census-and-land-records).

To reconstruct the 40 pairs, save the two Amoxcalli reference pages as
`amox-paleografia-265.html` and `amox-paleografia-243.html` in your scratch
directory. Save the JPEGs from the `image_url` fields under `amox-images/`
in that directory using their original filenames. The builder checks the raw
reference digests and the digests of all reconstructed pairs.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l16_nahua_records.py \
  ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl "$l16_scratch"
```

### Historical L16 · Florentine Codex handwriting (1577)

Book XII of the Florentine Codex, by Bernardino de Sahagún and Nahua
collaborators, describes the conquest of Mexico. The draw uses both sides
of 20 evenly spaced folios from 2 through 86. Credit Biblioteca Medicea
Laurenziana, Mediceo Palatino 220, via the World Digital Library and Library
of Congress. The Library of Congress records no known restrictions for its
World Digital Library facsimile of the public-domain manuscript. Valery A.
Berthoud F. edited the Nahuatl transcription, released under CC BY 4.0.
[Catalogue and rights](https://www.loc.gov/resource/gdcwdl.wdl_10623/?sp=1&st=list) ·
[Transcription deposit and licence](https://zenodo.org/records/7213020) ·
[Deposit metadata](https://zenodo.org/api/records/7213020).

Download the [World Digital Library PDF](https://tile.loc.gov/storage-services/service/gdc/gdcwdl/wd/l_/10/62/3/wdl_10623/wdl_10623.pdf)
and the deposit's Book XII text file. The builder verifies both source
digests and extracts the PDF's original JPEGs with Poppler. It splits the
deposit at the verified verso starts, strips editorial numeric callouts,
and retains the deposit's spelling and spacing. Each image contains the
whole folio side. The reference covers the right-hand Nahuatl column.

```sh
python3 -B ArchiveProcessor/scripts/segbench/corpus/l16_florentine_codex.py \
  --pdf "$l16_pdf" --transcript "$l16_transcript" \
  --output "$l16_output" --manifest "$l16_manifest"
```

[Historical freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l16-florentine-codex-freeze--2026-12-14) ·
[Historical GPT-6.2 Sol measurement card](ext-l16-gpt-6.2-sol.md).

### N23 · Thai diplomatic print (1923)

N23 pairs scans 9–48 of *Record Regarding the American Envoy Who Arrived
in the Year of the Dog, 2393 BE, During the Reign of King Rama III* with
the corresponding proofread Thai Wikisource pages. The 1923 Bangkok edition
reprints records of negotiations between Siam and U.S. envoy Joseph
Balestier in 1850–1851. Commons records the Thai public-domain status of
the facsimile. The 1923 edition is also public domain in the United States.
Thai Wikisource contributions are available under CC BY-SA 4.0. Each
manifest row links to its scan and pinned transcription revision.
[Scan and attribution](https://commons.wikimedia.org/wiki/Special:PermanentLink/1248026921) ·
[Proofread index](https://th.wikisource.org/wiki/Index:Chotmaihet_Rueang_Thut_Amerikan_2466.djvu) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

Save the [original DjVu](https://upload.wikimedia.org/wikipedia/commons/9/9e/Chotmaihet_Rueang_Thut_Amerikan_2466.djvu)
as `record.djvu` in the external staging source folder. Fetch the revision
IDs from the manifest’s `reference_url` fields using the Thai Wikisource
MediaWiki API (`action=query`, `prop=revisions`, `rvprop=ids|content`,
`rvslots=main`, `formatversion=2`, `revids` joined with `|`). Save the
response as `pinned-references.json`. With DjVuLibre 3.5.30 and Pillow 12.1.1,
run the reconstruction script. It checks the DjVu digest, renders the
entire frames within a 1,920 × 4,000 pixel box, and writes paired PNG and
UTF-8 files. References follow proofread Thai spelling, folios, lists and
printed footnotes. The scan’s library stamp is outside the reference.

```bash
python3 -B ArchiveProcessor/scripts/segbench/corpus/n23_siamese_diplomacy.py \
  "$n23_source" "$n23_output" --renderer ddjvu
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n23-thai-diplomatic-print-freeze--2026-12-14).

### N28 · Medieval Classical Syriac manuscript openings

**Historical draw.** Retired from the active extension on 2026-12-14. Use revision `2407692d5` for reconstruction. [Retirement and candidate checks](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

N28 samples 40 two-page openings of Saint Mark’s Monastery MS 36, dated
approximately to the 12th–14th century by the dataset’s editors. The
script is primarily Estrangelo, with Serto and Eastern features. Saint
Mark’s Monastery in Jerusalem supplied the scans. Ishac, Roughan and
colleagues from the 2025 Vienna HTR Winter School corrected the published
reference in Transkribus. Zenodo lists CC BY 4.0. The authors’ repository
lists CC BY-SA 4.0, so carry their attribution and ShareAlike for
adaptations. [Dataset and creator credits](https://zenodo.org/records/18157525) ·
[Repository licence](https://github.com/HTR-School-Vienna/2025-syriac/blob/c305aae529acc0d710fe986a9f3f847e849888eb/LICENSE.md).

To reconstruct the pairs, download `page.zip` from the deposit and run
`python3 ArchiveProcessor/scripts/segbench/corpus/n28_syriac_openings.py page.zip <scratch>`
with Pillow 12.1.1 and libjpeg-turbo 3.1.3. The helper verifies the PAGE archive SHA-256 and the
Zenodo image ZIP directory SHA-256. It orders the 133 nonblank openings
by source filename and takes the middle opening in each of 40 equal
intervals. It reads individual JPEGs from the pinned GitHub mirror,
checks each image against the Zenodo directory’s size and CRC, and saves
the complete frame at 2,800 pixels on its long side. The reference keeps
each nonblank line in PAGE region and line order, with the published
punctuation and retained diacritics. The annotations omit vowel dots
and hardening and softening dots. Each manifest row includes SHA-256
digests for both frozen assets and their source JPEG and PAGE XML.
[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n28-medieval-syriac-manuscript-freeze--2026-12-14).

### N25 · Javanese book print in Aksara Jawa

N25 samples two illustrated colonial-era books. PDF pages 7–27 of
*Dongeng Kucing Setiwelan* were printed by Balé Poestaka in Weltevreden
(now Jakarta) in 1922. PDF pages 5–23 of *Pamawas Wosing Kawusanan*
come from the 1927 De Bliksem edition from Solo (Surakarta).
The facsimiles are public domain in Indonesia and the United States.
The validated Wikisumber references are CC BY-SA 4.0. Credit the
contributors via each pinned page revision and retain ShareAlike
when distributing an adaptation.
[1922 facsimile](https://commons.wikimedia.org/wiki/Special:PermanentLink/1130014779) ·
[1927 facsimile](https://commons.wikimedia.org/wiki/Special:PermanentLink/1014711471) ·
[Wikisumber project and text terms](https://jv.wikisource.org/wiki/Wikisumber:Kompetisi_Wikisumber_2025/Daftar_buku#Aksara_Jawa) ·
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).

Save the facsimiles as `dong.pdf` and `pam.pdf` in the staging folder.
Save the HTML of each manifest row’s `reference_url` as `<page_id>.html`
in the same folder. Using Poppler 26.07.0, Pillow and Beautiful Soup, run
the reconstruction helper. It checks both source PDF hashes and the
identity and validation status of each pinned transcript. It renders
complete pages at 1,700 pixels on the long side and flattens the
published text, retaining any transcribed folios. Illustrations stay in
the scans. The reference has only published text.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/n25_javanese_print.py \
  "$n25_source" "$n25_output"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n25-javanese-print-freeze--2026-12-14).

### E12 · Nanjing Provisional Government Gazette, 1912

E12 uses ten scans each from issues 1, 2, 11 and 16 of the Nanjing
Provisional Government Gazette (臨時政府公報). It includes handwritten
columns reproduced in the first issue, typeset declarations and telegrams,
and eight full-page tables from issue 16. The original official gazettes
and their mechanical facsimiles are public domain. The 40 page references
are credited to Chinese Wikisource contributors at their pinned revisions
under CC BY-SA 4.0. Ten are validated and thirty are proofread.
[Commons rights record](https://commons.wikimedia.org/wiki/Category:PD-ROC-Provisional_Government_Gazette) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

The local receipt folder is
`~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-e12/source-receipts/`.
It holds the four PDFs, Commons metadata, the draw in `editions.json`, and
`reference-revisions.json`, keyed by Wikisource revision ID with the source
page title and wikitext in each entry. The manifest pins the same Commons
revisions, PDF digests, PDF page numbers and Wikisource revisions. Retrieve
wikitext with the MediaWiki revisions API using `rvprop=ids|content` and
`rvslots=main` if reconstructing without the receipts.

Use Poppler 26.07.0, Pillow and mwparserfromhell 0.7.2. Reconstruction renders
the complete scans at 1,900 pixels on the long side, retains Wikisource's
text sequence, editorial punctuation and table order, and adds printed
running titles and folios from the scans. It expands visible template
text and drops Wiki formatting and editorial notes.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/e12_republican_gazette.py \
  "$e12_source" "$e12_output"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e12-republican-chinese-gazette-freeze--2026-12-14).

### L13 — Buenos Aires scientific periodical (1893)

Forty full-page scans from volume I of Eduardo Ladislao Holmberg's
*Revista del Jardín Zoológico de Buenos Ayres*. The draw takes ten
pages apiece from the January through April 1893 issues. The printed
folios are 5–14, 46–55, 78–87 and 112–121. They include municipal
regulations, site reports, scientific prose, chemical analyses and
zoological inventories. Eight pages contain tables, of which four
are predominantly inventory tables.
[Academy catalogue](https://repositorio.anh.org.ar/handle/anh/15) ·
[Volume and imprint](https://es.wikisource.org/wiki/Revista_del_Jard%C3%ADn_Zool%C3%B3gico_de_Buenos_Ayres/Tomo_I).

The Academia Nacional de la Historia de la República Argentina supplied
the facsimiles to Commons, which marks them public domain.
The validated Spanish Wikisource references carry CC BY-SA 4.0.
Credit contributors through the pinned per-page revisions. The references
preserve historical spellings, printed folios, five printed footnotes,
and table text in row order. Formatting rules and line-wrap hyphens
represented as soft hyphens are removed.
[Issue I rights](https://commons.wikimedia.org/wiki/Special:PermanentLink/1194438577) ·
[Issue II rights](https://commons.wikimedia.org/wiki/Special:PermanentLink/1078554119) ·
[Issue III rights](https://commons.wikimedia.org/wiki/Special:PermanentLink/1078554214) ·
[Issue IV rights](https://commons.wikimedia.org/wiki/Special:PermanentLink/1250772037) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

The private cache holds the four pinned PDFs, validated revision
receipts, and rights records. Each [manifest row](manifest-ext-v1.jsonl)
records the scanned page number, printed folio, licensed sources, and
SHA-256 digests for the PDF, 1,900-pixel-long-edge scan and UTF-8
reference. With Poppler 26.07.0, Pillow and mwparserfromhell installed,
reconstruct from the repository root with

```bash
l13_cache="$HOME/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-l13"
python3 ArchiveProcessor/scripts/segbench/corpus/l13_buenos_ayres.py \
  "$l13_cache/source-receipts" "$l13_cache/extension-v1/kept/L13"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l13-buenos-aires-periodical-freeze--2026-12-14).

### L15 — Danish parish register (1692–1720)

L15 contains 40 complete photographed openings of the Ål parish register,
with one benchmark entry per scan. The register is catalogued as
1691–1726. The selected openings run from entries headed 1692 through
1720 and include baptisms and related parish notes in historical Danish.
The Danish National Archives (Rigsarkivet) releases the scans and the
volunteers' transcriptions as DiEm HTR under CC BY 4.0.
[Pinned DiEm dataset card](https://huggingface.co/datasets/RA-Data-Science/DiEm_HTR/blob/6984292ba5992f039ea8a90b3f0fce709ad63093/README.md) ·
[Denmark's data catalogue and licence](https://sprogteknologi.dk/dataset/diem-htr) ·
[Ål register catalogue](https://denjyskekirkebog.dk/LAV/C554-A.htm).

The sample takes sequences 5–44 of document `0834247701` in the pinned
`data/DiEm_GT_HTR.parquet` (row group 4, zero-based). The release lists
the parquet object's SHA-256 as
`ea90dfc1b5218a8138f9e420ae71cc7ce84c2f532099d73c1a163442d2c9d923`.
Only the needed row group's column ranges were staged. Each
[manifest row](manifest-ext-v1.jsonl) records the sequence, original
filename and SHA-256 for the PAGE XML, original JPEG and UTF-8 reference.
The references follow the PAGE region and line order with spacing
normalized. They retain the source's abbreviations, `##` unclear marks
and `¬` and `=` line-break signs. Reconstruct from the matched
`005.jpg`/`005.xml` through `044.jpg`/`044.xml` source receipts
with Python and Pillow.

```bash
l15_cache="$HOME/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-l15"
l15_replay_dir="$(mktemp -d)"
python3 ArchiveProcessor/scripts/segbench/corpus/l15_danish_parish.py \
  "$l15_cache/source-receipts" "$l15_replay_dir"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l15-danish-parish-register-freeze--2026-12-14).

### N15 — Hausa Ajami poetry

The draw uses original PNGs of forty full pages from Aliyu Namangi’s
*Infiraji 4*, a 20th-century work from northern Nigeria. The copy's exact
date is unknown. The scans and manual ALTO transcriptions are credited to
Oreen Yousuf, Elhadji Djibril Diagne, Abdulmalik Aminu, Musa Salih
Muhamamd, Bashir Usman, Mustapha Kurfi Hashim, Joakim Nivre, Beata
Megyesi and Christian Høgel, *Ajami Handwritten Text Recognition Dataset*
v2, [Zenodo 20392539](https://zenodo.org/records/20392539), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
The catalogue for a different volume documents the Zaria connection.
[Boston University NEH Ajami](https://sites.bu.edu/nehajami/the-four-languages/hausa/hausa-manuscripts/infiraji-1-majidu/).

Fetch only `Hausa/Infiraji 4/manual/` from `Hausa.zip`, whose deposited
MD5 is `16a4453e6a8192c88b6a071bcb79e2d9`. The selected ZIP members
passed the archive's CRC checks. Take scans 3–46 except 5 (absent) and
10, 27 and 32 (nonempty ALTO annotations out of vertical order). Scans
1 and 2 are introductory material. The extraction keeps source spelling,
diacritics and page numerals, omits empty annotations and joins lines
with normalized whitespace. The manifest records the exact member
paths and SHA-256 digests for the PNG, ALTO and extracted UTF-8 reference.
Reconstruct the draw from the cached source members with Python and Pillow.

```bash
n15_cache="$HOME/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-n15"
n15_replay_dir="$(mktemp -d)"
python3 ArchiveProcessor/scripts/segbench/corpus/n15_hausa_ajami.py \
  "$n15_cache/source-receipts" "$n15_replay_dir"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n15-hausa-ajami-poetry-freeze--2026-12-14).

### N29 — Malayalam print, 1868

The draw uses 40 full pages from the second edition of *Keralolpatti
(The Origin of Malabar)*, printed by Stolz & Reuther at the Basel
Mission Press in Mangalore. The scan is public domain and the validated
page transcriptions are by Malayalam Wikisource contributors (CC BY-SA
4.0). The manifest identifies each DjVu leaf and its matching reference.
[Wikimedia Commons scan and rights](https://commons.wikimedia.org/wiki/File:Keralolpatti_The_origin_of_Malabar_1868.djvu) ·
[Wikisource page index](https://ml.wikisource.org/wiki/സൂചിക:Keralolpatti_The_origin_of_Malabar_1868.djvu) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

For reconstruction, place the original Commons file as `keralolpatti.djvu`
and the [pinned Wikisource snapshot](https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/c4212543644de27c08779061f1b5bbc79715477a/ml.parquet)
as `ml.parquet` in a scratch directory. The generator verifies the two
source digests and stages full 1,131 × 1,600 PNGs and UTF-8 references
with page headings and printed footnotes. The frozen renders used
DjVuLibre 3.5.30 and Pillow 12.1.1. With PyArrow and Pillow available,
run the following from the repository root.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/n29_malayalam_print.py \
  --source "$scratch" --output "$scratch/extension-v1/kept/N29" \
  --manifest "$scratch/n29-draw.jsonl"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n29-malayalam-print-freeze--2026-12-14) ·
[Measurement card](ext-n29-gpt-6.2-sol.md).

### N30 — Odia print, 1927

The draw uses 40 pages from the sixth edition of Raghabananda Das’s
*Kathalahari (Folk Tales of Orissa)*. The title page lists H. M. Dutta,
Dutta Press, Cuttack, 1927. Srujanika digitized the book. Wikimedia
Commons lists Odia Bibhaba as the source and CC BY-SA 4.0 as the scan
licence. Odia Wikisource contributors provided the validated page
transcriptions under CC BY-SA 4.0. The manifest links each PDF leaf
to its matching reference.
[Scan and licence](https://commons.wikimedia.org/w/index.php?title=File:Kathalahari_(RN_Das,_1927)_opt.pdf&oldid=1122797328) ·
[Odia Wikisource index](https://or.wikisource.org/wiki/ସୂଚୀ:Kathalahari_(RN_Das,_1927)_opt.pdf) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

Place the original Commons PDF as `kathalahari.pdf` and the pinned
Odia Wikisource snapshot as `or.parquet` in the scratch directory.
The generator verifies both downloads and writes full-page 961 × 1,600
PNGs plus UTF-8 references. The frozen renders used Poppler 26.07.0.
With PyArrow, Pillow and `pdftoppm` available, run from the repository root.
[Pinned Wikisource snapshot](https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/c4212543644de27c08779061f1b5bbc79715477a/or.parquet).

```bash
scratch=/tmp/w52-newstratum2-stage
python3 ArchiveProcessor/scripts/segbench/corpus/n30_odia_print.py \
  --source "$scratch" --output "$scratch/pages" --manifest "$scratch/n30-draw.jsonl"
```

The Sol runner checks the restored pages against the committed manifest.
The optional scratch path puts its receipts alongside the staged data.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N30 --stage-root "$scratch"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N30 --stage-root "$scratch"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n30-odia-print-freeze--2026-12-14) ·
[Measurement card](ext-n30-gpt-6.2-sol.md).

### N31 — Kannada print, 1920

The draw uses 40 pages from the second edition of V. B. Alur’s
*Karnataka Gatavaibhava*. The title page names Alur as author and publisher
and gives Dharwad and 1920. The Osmania University Digital Library scan
reached Wikimedia Commons via the Internet Archive. Commons marks it public
domain. The validated Kannada Wikisource transcriptions carry CC BY-SA 4.0.
[Scan and rights](https://commons.wikimedia.org/w/index.php?title=File:ಕರ್ನಾಟಕ_ಗತವೈಭವ.djvu&oldid=1104200223) ·
[Kannada Wikisource index](https://kn.wikisource.org/wiki/ಪರಿವಿಡಿ:ಕರ್ನಾಟಕ_ಗತವೈಭವ.djvu) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

Place the original Commons DjVu as `karnataka.djvu` and the pinned
Kannada Wikisource snapshot as `kn.parquet` in the scratch source directory.
The generator verifies both inputs and renders full 1,098 × 1,600 pages.
The freeze used Homebrew’s DjVuLibre 3.5.30 bottle and Pillow 12.1.1.
Both hashes and the exact one-based scan and reference page numbers are in the manifest.
[Pinned Wikisource snapshot](https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/c4212543644de27c08779061f1b5bbc79715477a/kn.parquet).

```bash
scratch=/tmp/w52-newstratum3-stage
python3 ArchiveProcessor/scripts/segbench/corpus/n31_kannada_print.py \
  --source "$scratch/source" --output "$scratch/pages" --manifest "$scratch/n31-draw.jsonl"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N31 --stage-root "$scratch"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N31 --stage-root "$scratch"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n31-kannada-print-freeze--2026-12-14) ·
[Measurement card](ext-n31-gpt-6.2-sol.md).

### N32 — Telugu print, 1916

The 40 pages come from V. Sreenivasa Rao’s *Vruksha Sastramu* (*Botany*),
published by the Vijnana Chandrika Mandali in Madras in 1916. Wikimedia
Commons credits Rajasekhar1961 for uploading the Internet Archive scan and
lists it under CC BY-SA 3.0. Telugu Wikisource contributors release their
page transcriptions under CC BY-SA 4.0.
[Scan and rights](https://commons.wikimedia.org/w/index.php?title=File:VrukshaSastramu.djvu&oldid=1122824505) ·
[Telugu Wikisource index](https://te.wikisource.org/w/index.php?title=Index:VrukshaSastramu.djvu&oldid=250174) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

Download the original DjVu as `vruksha.djvu` and the pinned `te.parquet`
snapshot into the scratch directory. The generator verifies both SHA-256s.
The freeze used DjVuLibre 3.5.30 and Pillow 12.1.1. The manifest records
one-based leaf numbers and digests for the full-page PNGs and cleaned
UTF-8 texts. Each is reproducible offline after the two downloads.
[Original DjVu](https://upload.wikimedia.org/wikipedia/commons/5/51/VrukshaSastramu.djvu) ·
[Pinned Wikisource snapshot](https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/c4212543644de27c08779061f1b5bbc79715477a/te.parquet).

```bash
scratch=/tmp/w52-newstratum4-stage
python3 ArchiveProcessor/scripts/segbench/corpus/n32_telugu_print.py \
  --source "$scratch" --output "$scratch/pages" --manifest "$scratch/n32-draw.jsonl"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N32 --stage-root "$scratch"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N32 --stage-root "$scratch"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n32-telugu-print-freeze--2026-12-14) ·
[Measurement card](ext-n32-gpt-6.2-sol.md).

### N33 — Gurmukhi print, 1896

The 40 pages come from *Sabha Shingar* (*Qissa Hatim Tai*), a Hindustani
telling of Hatim Tai's adventures printed in Gurmukhi. The title page (PDF
leaf 2) names the Mufid-i-Am Press and Munshi Gulab Singh & Sons, Lahore,
1896. Punjabi Wikisource credits the Municipal Library, Patiala, for the
scan of the public-domain edition and marks it PD-India. The 1896 edition
is also in the U.S. public domain. The transcriptions on Punjabi
Wikisource are CC BY-SA 4.0.
[Scan and rights](https://pa.wikisource.org/wiki/Special:PermanentLink/242288) ·
[Edition index](https://pa.wikisource.org/wiki/Special:PermanentLink/243361) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content) ·
[U.S. public-domain terms](https://guides.library.cornell.edu/copyright/publicdomain).

Download the original PDF as `sb.pdf` and `pa.parquet` into the scratch
directory. The generator verifies both SHA-256s. The freeze used Poppler
26.07.0 to render the full PDF leaves as PNG at 1,600 pixels on the longer
edge. The manifest records one-based PDF and Wikisource leaf numbers and
the image and cleaned UTF-8 text digests. Each asset is reproducible
offline after the downloads.
[Original PDF](https://upload.wikimedia.org/wikisource/pa/7/72/%E0%A8%B8%E0%A8%AD%E0%A8%BE_%E0%A8%B8%E0%A8%BC%E0%A8%BF%E0%A9%B0%E0%A8%97%E0%A8%BE%E0%A8%B0.pdf) ·
[Pinned Wikisource snapshot](https://huggingface.co/datasets/ramSeraph/indic_wikisource/resolve/c4212543644de27c08779061f1b5bbc79715477a/pa.parquet).

```bash
scratch=/tmp/w52-newstratum5-stage
python3 ArchiveProcessor/scripts/segbench/corpus/n33_gurmukhi_print.py \
  --source "$scratch" --output "$scratch/pages" --manifest "$scratch/n33-draw.jsonl"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N33 --stage-root "$scratch"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N33 --stage-root "$scratch"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n33-gurmukhi-print-freeze--2026-12-14) ·
[Measurement card](ext-n33-gpt-6.2-sol.md).

## N34 · Welsh print (late nineteenth century)

Robert Jones of Rhoslan's *Drych yr Amseroedd* is a history of religious
dissent in Wales. The scan shows the undated H. Humphreys reprint from
Caernarfon. Its bound catalogue advertises verse from the 1880 Caernarfon
Eisteddfod. The work first appeared in 1820. Wikimedia Commons marks the
146-leaf Google Books scan public domain. The Welsh Wikisource contributors'
validated transcriptions carry CC BY-SA 4.0.
[Scan and rights](https://commons.wikimedia.org/wiki/Special:Redirect/page/121926192) ·
[Validated index](https://cy.wikisource.org/wiki/Special:PermanentLink/79872) ·
[Publisher biography](https://www.biography.wales/article/s-HUMP-HUG-1817.html).

The draw takes 40 evenly spaced positions among 69 eligible leaves in PDF
order, within leaves 16–121. Eligibility requires Wikisource validation
level 4, at least 650 letters after formatting cleanup, native Latin
letters and no unresolved markup or inline footnotes. The one-based PDF
leaf number is two greater than the printed folio. References join print
line wraps and retain historical spelling, diacritics, in-body headings
and quotations. Running heads, folios, printer's signatures and
digitization marks are outside the reference. The committed manifest
identifies the exact public revision for every leaf.

To reconstruct, download the PDF to scratch. Fetch the revisions from the
manifest's `reference_url` links via the Welsh Wikisource MediaWiki API
using `action=query&prop=revisions&rvprop=ids|content&rvslots=main&formatversion=2&format=json`
and `revids` in batches of at most 50. Combine the `query.pages` arrays
into `pinned.json`. The script verifies the scan SHA-256, all revision IDs
and every reconstructed manifest row. The recorded renders use Poppler
26.07.0.

```sh
manifest=ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl
python3 ArchiveProcessor/scripts/segbench/corpus/n34_welsh_print.py \
  --scan "$scratch/scan.pdf" --revisions "$scratch/pinned.json" \
  --output "$scratch/pages" --manifest "$scratch/n34-replay.jsonl" --frozen "$manifest"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py run --stratum N34 --stage-root "$scratch"
python3 ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum N34 --stage-root "$scratch"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n34-welsh-print-freeze--2026-12-14) ·
[Measurement card](ext-n34-gpt-6.2-sol.md).

### N26 — Sahidic Coptic print (Cairo, 1919)

Forty pages from Georgy Sobhy’s *Le martyre de Saint Hélias*, issued by
the Institut français d’archéologie orientale in Cairo in 1919. The
University of Toronto scan is available from the Internet Archive,
whose item metadata records the book as out of copyright. The
references are from the CC BY 4.0 Coptic Scriptorium edition of
`urn:cts:copticLit:helias.martyrdom.sobhy_ed`, annotated by Lydia
Bremer-McCollum and Caroline T. Schroeder. The benchmark publishes
source links, hashes and scores.
[Scan](https://archive.org/details/lemartyredesaint00sobhuoft) ·
[Pinned reference release](https://github.com/CopticScriptorium/corpora/tree/6c2acf0ebebf62f40c3834259cf6fd734238e371/helias/helias_TT).

The reference reads the left column first and preserves the original
letter forms, punctuation, abbreviations and supralinear marks using
the release's orthographic groups. Folio labels, line and verse numbers
outside the body, footnotes and printer marks are outside the reference.
The 40 leaves were spaced evenly among 58 complete pages. The cross-check
used the older [working transcription](https://github.com/CopticScriptorium/OCR/tree/05fc2691f3cf3e889b630bc63e3a5c24ced63a42/Processed%20OCR/Sobhy_Helias)
to exclude seven print pages with letter differences. Both versions
come from the same editorial project.

To reproduce the draw, save the linked PDF as `helias.pdf` and the five
pinned `helias_martyrdom_part*.tt` files under a scratch directory, then
run the following from the repository root. The script verifies the scan
and reference-file SHA-256s and compares the 80 rebuilt asset hashes
with the manifest.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n26_coptic_print.py \
  --scan "$scratch/helias.pdf" --source "$scratch" --output "$scratch/pages" \
  --manifest "$scratch/n26.jsonl" \
  --frozen ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n26-sahidic-coptic-print-freeze--2026-12-14) ·
[Measurement card](ext-n26-gpt-6.2-sol.md).

### N35 — Old Church Slavonic in Old Cyrillic

Forty manuscript sides from the *Codex Suprasliensis*, copied in the
late tenth or early eleventh century in the Preslav literary tradition.
The National and University Library of Slovenia holds the sampled
portion as Cod. Kop. 2. The script is Old Cyrillic (`Cyrs`), the
historical variant used in the manuscript, distinct from the modern
Cyrillic (`Cyrl`) rows in the extension.
[Holding record](https://www.dlib.si/details/URN:NBN:SI:DOC-2YSFUWUS) ·
[Codex Suprasliensis Project](https://suprasliensis.obdurodon.org/).

The Commons PDF is marked public domain and contains one photographic
scan per side. The reference is the CC BY 1.0 *Corpus
Cyrillo-Methodianum Helsingiense* release, based on Sergei Severyanov's
edition with some readings checked against the Bulgarian Academy of
Sciences facsimile. Its line IDs specify the manuscript part, folio,
side and line. Folio 38 follows folio 88 in the edition's reading order.
The PDF keeps the folio numbers in ascending order. Every chosen PDF
image was matched to the same named folio image in the Codex
Suprasliensis Project via geometrically consistent visual features.
The project's displayed main text was used as an alignment check.
[Scan and rights](https://commons.wikimedia.org/w/index.php?title=File:Codex_Suprasliensis_(Kopitar%27s_Collection).pdf&oldid=1126410773) ·
[Transcription release and licence](https://research.fi/en/results/dataset/1c14e81e-786d-4735-88f3-2b22b7711741) ·
[Transcription codes](https://www.kielipankki.fi/download/ccmh-src/www/suprasliensis.html) ·
[Folio map](https://suprasliensis.obdurodon.org/foliation.html).

The draw takes 40 evenly spaced positions from 218 eligible interior
sides in edition order. Eligibility requires 29–31 consecutively
numbered lines, at least 600 letters and a body expressible with the
documented transcription keys. The manifest lists the selected sides
in PDF order. Each image uses the full embedded JPEG scan, decoded into
RGB PNG without resampling. The UTF-8 reference preserves historical
letters, abbreviated letter sequences and main-column punctuation.
It keeps editorial word spacing, joins line-end hyphenations within
each page and omits supralinear marks. The ordinary and single-letter
forms of uk are represented as `оу` and `ꙋ`.

Save the pinned PDF as `suprasl.pdf` and the CCMH reference as
`suprasliensis.txt` in the staging directory. Run the reconstruction
from the repository root. The recorded hashes use Poppler 26.07.0 and
Pillow 12.1.1.

```bash
python3 ArchiveProcessor/scripts/segbench/corpus/n35_suprasliensis.py \
  --scan /tmp/w52-newstratum8-stage/suprasl.pdf \
  --reference /tmp/w52-newstratum8-stage/suprasliensis.txt \
  --output /tmp/w52-newstratum8-stage/pages \
  --frozen ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n35-old-cyrillic-manuscript-freeze--2026-12-14) ·
[Measurement card](ext-n35-gpt-6.2-sol.md).

### N36 — Gothic Gospel manuscript

**Historical draw.** Retired from the active extension on 2026-12-14. Use revision `2407692d5` for reconstruction. [Retirement and candidate checks](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

The *Codex Argenteus* was copied in the early sixth century, likely in
Ravenna. Uppsala University Library holds the sampled sides as DG 1.
The benchmarks use the original Gothic alphabet (`Goth`). The input is
David Landau’s digitization of the 1927 Uppsala facsimile, using the
full fluorescence plate JPEG for each folio side. The facsimile carries
the Public Domain Mark. [Uppsala’s account of the facsimile](https://www.uu.se/en/library/visit-and-contact/exhibitions/codex-argenteus/printed-editions-of-codex-argenteus) ·
[Digitized plates and catalogue](https://www.modeemi.fi/~david/Codex_Argenteus/contents.html) ·
[Facsimile rights record](https://www.wulfila.be/gothic/manuscripts/Codex_Argenteus_table.pdf#page=2).

The reference uses Carla Falluomini and Pierandrea Gottardi’s *Archivum
Gothicum*, Volume 1 (2026), chapter 1, DOI 10.30687/979-12-5742-031-4/001.
The publisher releases the digital edition under CC BY 4.0. The archive’s
internal draft header still asks against recirculating the XML. The
benchmark publishes the citation, page identifiers, hashes and scores.
[Published edition and licence](https://doi.org/10.30687/979-12-5742-031-4/001) ·
[TEI archive](https://risorse-esterne.edizionicafoscari.it/evt/Gothic-Bible/Codex%20Argenteus%20%2B%20Speyer/tei.zip).

The draw takes ten evenly spaced eligible sides from each Gospel in
edition order. Eligible sides have at least 15 transcribed lines, an
unambiguous facsimile catalogue entry and defined glyph mappings. The
reference converts the edition’s diplomatic Latin letter values to
Unicode Gothic, keeps abbreviated letters and written punctuation,
omits editorial restorations, erasures, accent and abbreviation marks,
and joins word fragments only within a side. The arches with canon
tables, marginal numbers and later annotations are outside the scoring
target. Project Wulfila’s independent Streitberg-based edition confirmed
the facsimile number and folio for all 40 sides.

To reconstruct the draw in a temporary directory, run the following
from the repository root. The script checks the edition archive digest,
verifies all 80 page and text hashes against the N36 manifest rows and
writes `source-pairs.jsonl` in the staging directory.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n36_argenteus.py "$scratch" \
  --frozen ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n36-gothic-gospel-manuscript-freeze--2026-12-14) ·
[Measurement card](ext-n36-gpt-6.2-sol.md).

### N37 — Balinese palm-leaf manuscript

*Gaguritan Balangtamak* comes from Buleleng, Bali. The Documentation
Center of the Bali Provincial Culture Office holds the scanned copy
as G/II/11/DOKBUD. Its catalogue dates the copy to about 1991. The
World/Eras pin uses Singaraja as the Buleleng regional anchor.
[Catalogue](https://ban.wikisource.org/wiki/Wikisource:Bali_Genah_lontar) ·
[Inventory card and photographed sides](https://palmleaf.org/wiki/gaguritan-balangtamak) ·
[Singaraja coordinates](https://www.geonames.org/1626932/singaraja.html).

Wikimedia Commons marks the scan as public domain in Indonesia. The
proofread page transcriptions from Balinese Wikisource are CC BY-SA 4.0.
The benchmark links to the individual revisions for attribution. It
publishes page IDs, digests and scores. [Scan and rights record](https://ban.wikisource.org/wiki/Berkas:Bali-lontar-gaguritan-balangtamak-300ppi.pdf) ·
[Transcription index](https://ban.wikisource.org/wiki/Ind%C3%A9ks:Bali-lontar-gaguritan-balangtamak-300ppi.pdf) ·
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).

The draw uses 40 evenly spaced PDF pages from the interior span 3–69.
Each uncropped photograph shows two sides and is scored as one page.
The reference joins the four body lines per side, upper side before
lower, preserving Balinese characters and punctuation. It drops the
folio labels, written leaf numbers and invisible formatting controls.
The physical labels on all 80 sides confirm the page pairing. The
reference on PDF page 35 calls its lower side 35B, where the photographed
label reads 35A. The benchmark scores its four body lines in place.

From the repository root, reconstruct the 40 pairs in scratch with
Poppler `pdftoppm` 26.07.0 and Pillow. The script verifies the Commons
PDF, retrieves the pinned Wikisource revisions and compares the 80
derived file hashes with the manifest.

```sh
python3 -B ArchiveProcessor/scripts/segbench/corpus/n37_balangtamak.py "$scratch" \
  --frozen ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n37-balinese-palm-leaf-manuscript-freeze--2026-12-14) ·
[Measurement card](ext-n37-gpt-6.2-sol.md).

### N38 — Sinhala legislative print

Avisha Dilhara and Nevidu Jayatilleke paired scans of Sri Lankan
government acts with manually corrected Sinhala page transcriptions.
The benchmark draws from the 82 pages dated 1981–1989 in the
publisher's test split. It takes one page per act, using the year
and act number in its running title. For each act it uses the
earliest matching source document and page number in that split.
It then samples 40 evenly spaced acts out of 45 in year and act
number order, covering all nine years. The World/Eras pin uses
Colombo as a regional anchor for Sri Lanka.
[Dataset and CC BY 4.0 notice](https://huggingface.co/datasets/avishadilhara/sinhala-ocr-lk-acts-1010/blob/0450d2de3215672fffcdd04de755ba047a686439/README.md) ·
[Transcription method](https://arxiv.org/html/2606.29378v1#S3.SS3) ·
[Colombo coordinates](https://www.geonames.org/1248991/colombo.html).

The benchmark keeps the released PNGs and UTF-8 references byte for
byte, including running titles and folios where the published text
includes them. The manifest gives the zero-based Parquet row and
both file digests. The benchmark publishes metadata, hashes and
scores. To verify the pairs, set `scratch` to an existing scratch
directory and run these commands from the repository root with
PyArrow and Pillow installed.

```sh
curl -fL 'https://huggingface.co/datasets/avishadilhara/sinhala-ocr-lk-acts-1010/resolve/0450d2de3215672fffcdd04de755ba047a686439/data/test-00000-of-00001.parquet' -o "$scratch/acts-test.parquet"
python3 ArchiveProcessor/scripts/segbench/corpus/n38_sinhala_acts.py "$scratch/acts-test.parquet" "$scratch"
rg '"stratum": "N38"' ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl | diff - "$scratch/source-pairs.jsonl"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n38-sinhala-legislative-print-freeze--2026-12-14) ·
[Measurement card](ext-n38-gpt-6.2-sol.md).

### N39 — Tagalog civic history

Forty full scans come from Sofronio G. Calderón's *Pagkatuklas sa ating
lupain*, first printed at El Renacimiento in Manila in 1908. The scan is
the American Philosophical Society Library microfilm digitized by the
University of Michigan. The 1908 print and its mechanical scan are public
domain. Tagalog Wikisource contributors supply the proofread page text,
under CC BY-SA 4.0, with attribution through the pinned revision histories.
The manifest records scan and reference hashes and coordinates are tied to
the imprint. [Scan and rights](https://commons.wikimedia.org/wiki/File:Pagkatuklas_sa_ating_lupain_(microform)_(IA_aqj7886.0001.001.umich.edu).pdf) ·
[Wikisource index](https://tl.wikisource.org/wiki/Indeks:Pagkatuklas_sa_ating_lupain_(microform)_(IA_aqj7886.0001.001.umich.edu).pdf) ·
[Manila coordinates](https://www.geonames.org/1701668/manila.html).

The pages span printed folios 3–62. The scored text keeps body, headings
and inset quotes, with footnotes, their callouts, folios and signatures
omitted. The script joins words wrapped within the page and preserves
fragments at page edges. The original 1911 Rizal draw is historical at
`c8ab9edbc`. [Historical card](https://github.com/charlesapetersen/Archive-Lab/blob/c8ab9edbc03001c194b7a0b20b07a348f796fa26/ArchiveProcessor/segbench-results/bench-corpus/ext-n39-gpt-6.2-sol.md).

To reconstruct all 40 pairs, run from the repository root with Python,
Pillow and Poppler 26.07.0 installed. The script downloads the pinned
facsimile and reference revisions into the supplied scratch directory,
then checks both output hashes for each page.

```sh
python3 -B ArchiveProcessor/scripts/segbench/corpus/n39_tagalog_print.py \
  ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl "$scratch"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n39-tagalog-civic-history-replacement--2026-12-14) ·
[Measurement card](ext-n39-gpt-6.2-sol.md).

### N45 — Wolof Ajami poetry

N45 uses forty full pages from *Yeneen mbindum Serigne Mor Kayre*,
a collection of Wolof Ajami poems whose texts are dated 1903–1907.
The British Library describes 74 copies by an unidentified scribe and
two autograph pages. The pin marks Touba, Senegal, where the Kayre
family holds the manuscript.
[British Library, EAP334/14/1](https://searcharchives.bl.uk/catalog/040-002501009) ·
[GeoNames 2244322](https://www.geonames.org/2244322/touba.html).

Oreen Yousuf and colleagues released the original page images and
manually transcribed ALTO files in the *Ajami Handwritten Text
Recognition Dataset* v2. A Wolof Ajami specialist transcribed the
pages and a second reader reviewed the text. The deposit is CC BY
4.0 and the scans come from the British Library’s Endangered Archives
Programme and the Kayre family. The benchmark publishes the identifiers,
checksums and scores.
[Dataset and licence](https://zenodo.org/records/20392539) ·
[Transcription protocol](https://aclanthology.org/2026.lrec-1.253/).

For reconstruction, extract `Wolof/Yeneen mbindum Serigne Mor Kayre/manual/`
from the deposited `Wolof.zip` (MD5 `94bead235f1ebf305699e89e7c7b1697`).
The directory occupies byte offsets 22,171,612,622 through
22,344,437,522 of the ZIP, so a range-capable ZIP reader can extract
it without downloading the 23.4 GB archive. The ZIP CRC checks apply
to each member. The manifest pins the specific original PNG and ALTO
members by SHA-256.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n45_wolof_ajami.py \
  <manual-folder> <scratch-folder>
```

The draw takes forty evenly spaced positions from the single-column
pages with substantial, vertically ordered manual text. The references
preserve Wolof Ajami letters and vowel marks, numerals, and Arabic
phrases. Blank annotations are omitted. The archived PNGs are used
byte for byte.

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n45-wolof-ajami-poetry-freeze--2026-12-14) ·
[GPT-6.2 Sol measurement](ext-n45-gpt-6.2-sol.md).

### N40 — Maghrebi Arabic manuscript

Forty full folio sides come from *Šarḥ al-Durra al-bayḍāʾ* (BULAC
MS.ARA.609), a commentary on al-Akhḍarī’s poem on inheritance and
arithmetic. The catalogue dates the copy to 1734, identifies Abū
al-Qāsim al-Duraydī as the copyist and marks the manuscript public
domain. The RASAM study places al-Akhḍarī’s birth near Biskra, which
anchors the map pin for the work’s scholarly tradition. The manuscript
catalogue gives no copying location.
[BULAC catalogue](https://bina.bulac.fr/s/bina/ark:/73193/b63z67) ·
[RASAM study](https://doi.org/10.1007/978-3-030-86198-8_19) ·
[GeoNames 2503826](https://www.geonames.org/2503826/biskra.html).

The published RASAM 1 PAGE XML supplies the expert-checked Arabic
reference under Apache License 2.0. The freeze indexes the 101
MS.ARA.609 scan identifiers and their PAGE XML, then takes forty
evenly spaced positions among the 45 eligible sides. An eligible side
has one complete, vertically ordered main-text column with at least
15 transcribed lines and 600 characters, and no annotated table.
The reference preserves spelling, numbers and partial vocalization.
Marginal notes, catchwords and folio labels are outside the score.
[Dataset and licence](https://github.com/calfa-co/rasam-dataset/tree/c670eb6e6b3292899873d8b98c6575b8defce96f).

For reconstruction, extract the pinned RASAM archive and pass the
unpacked directory and a scratch destination to the freeze script.
It joins PAGE XML to the catalogue’s IIIF canvas and image ID, fetches
the full-page 1,800 px JPEG, and emits SHA-256 digests for the image,
PAGE XML and extracted UTF-8 reference. The manifest contains only
identifiers, provenance and hashes.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n40_rasam.py \
  <rasam-source-folder> <scratch-folder>
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#n40-maghrebi-arabic-manuscript-freeze--2026-12-14) ·
[GPT-6.2 Sol measurement](ext-n40-gpt-6.2-sol.md).

### L14 — Hawaiian print from Honolulu

Forty Hawaiian-language pages come from the first series of the
*Fornander Collection of Hawaiian Antiquities and Folk-Lore*, published
in Honolulu by Bishop Museum Press in 1916–1917. The original edition
places Hawaiian text on facing pages with an English translation. The
draw uses only Hawaiian pages. The edition is in the U.S. public domain.
[Publisher's catalogue](https://hbs.bishopmuseum.org/pubs-online/bpbm-memoirs.html) ·
[Internet Archive scans](https://archive.org/details/FornanderCollection4) ·
[Project Gutenberg #72686](https://www.gutenberg.org/ebooks/72686).

Distributed Proofreaders volunteers checked the transcription against
scans before it was published by Project Gutenberg. The freeze script
uses the Hawaiian column and its original page-break markers. It takes
forty evenly spaced positions from 148 eligible prose pages with at
least 1,200 reference characters. The reference keeps body text,
section headings and visible word fragments at page boundaries. It
omits running titles, folios, printer signatures and digitization marks.
Pages marked as verse, tables, illustrations or editorial corrections
are excluded. The script restores five split-word boundaries checked
against the printed scans.
[Proofreading and edition notes](https://blog.pgdp.net/2024/03/01/post-processing-fornander/).

Download the three pinned files into a scratch directory and run the
freeze with Poppler 26.07.0 and Python with Beautiful Soup and Pillow.
The script checks the three source SHA-256s before rendering full scans
at 1,800 px on the long side.

```sh
scratch=/tmp/w52-wave5a-p2-stage
mkdir -p "$scratch"
curl -fL 'https://archive.org/download/FornanderCollection4/Fornander_collection_of_Hawaiian_antiqui4.pdf' -o "$scratch/fornander.pdf"
curl -fL 'https://archive.org/download/FornanderCollection4/Fornander_collection_of_Hawaiian_antiqui4_scandata.xml' -o "$scratch/scandata.xml"
curl -fL 'https://www.gutenberg.org/cache/epub/72686/pg72686-images.html' -o "$scratch/fornander-v1.html"
python3 ArchiveProcessor/scripts/segbench/corpus/l14_fornander.py "$scratch" "$scratch"
```

To reproduce the scores offline, copy the verified L14 receipts to
`$scratch/receipts/` and run the report in the shared benchmark
environment. The benchmark publishes provenance, hashes and scores.

```sh
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python" \
  ArchiveProcessor/scripts/segbench/corpus/n7_sol.py report --stratum L14 --stage-root "$scratch"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l14-hawaiian-print-freeze--2026-12-14) ·
[Measurement card](ext-l14-gpt-6.2-sol.md).

### L27 — Swedish-language essays from Helsinki (1923)

Forty full pages from Carl David Marcus’s *Nordiska essayer*
(Söderström & Co., Helsingfors, 1923). The essays mix Swedish prose,
verse, quotations and footnotes. The title page names Helsingfors
(Helsinki) as the place of publication.
[Commons facsimile](https://commons.wikimedia.org/wiki/File:Nordiska_Essayer.djvu) ·
[Swedish Wikisource index](https://sv.wikisource.org/wiki/Index:Nordiska_Essayer.djvu) ·
[Helsinki coordinates](https://www.geonames.org/658225/helsinki.html).

Commons marks the facsimile public domain. The reference comes from
40 proofread Wikisource pages under
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/),
with credits at the pinned revision links in the manifest. The benchmark
publishes provenance, digests and scores. Source images, reference text
and raw replies stay outside the repository.

To reconstruct, download the [pinned DjVu](https://upload.wikimedia.org/wikipedia/commons/f/f0/Nordiska_Essayer.djvu).
Query the [Wikisource revisions API](https://sv.wikisource.org/w/api.php?action=help&modules=query%2Brevisions)
with the 40 L27 manifest revision IDs joined by pipes in `revids`.
Use `action=query`, `prop=revisions`, `rvprop=ids|content`,
`rvslots=main`, `format=json` and `formatversion=2`.
Save the response’s `query.pages` array as `pinned.json`.
Run the freezer with DjVuLibre `ddjvu` and Pillow 13.0.0.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l27_nordiska_essayer.py \
  nordiska.djvu pinned.json /tmp/w52-wave5a-3000-stage
```

The freezer uses DjVu leaf `printed_page + 7` and renders each
full leaf to a PNG with a long side of 1,800 pixels. It emits
the body followed by the footnotes, with folios, printer signatures
and footnote markers omitted. Check all 80 digests against
`manifest-ext-v1.jsonl`. The
[subscription runner](../../scripts/segbench/corpus/n7_sol.py)
can score the frozen pages offline from the saved replies.

### L17 — isiXhosa newspaper print from Qonce (1884–1885)

L17 covers 40 complete interior newspaper pages from 35 issues of
*Imvo Zabantsundu*, published in Qonce (then King William’s Town).
It uses the Cory Library facsimiles and the converted text of the
IsiXhosa Intellectual Traditions Digital Archive (Jacques P. de Wet,
Amandla Ngwendu and Jonathan Schoots), both curated by the Five Hundred
Year Archive on EMANDULO. The source records specify CC BY-NC-ND 4.0.
The evaluation used working copies and publishes the source identifiers,
hashes and scores. Accessed 2026-12-14. [EMANDULO collection](https://emandulo.apc.uct.ac.za/metadata/Imvo/index.html) ·
[IsiXIT project method](https://aclanthology.org/2023.rail-1.7/) ·
[Licence](https://creativecommons.org/licenses/by-nc-nd/4.0/).

Each row pins both PDF digests, the scan frame, the page rectangle in that
frame, the reference PDF page, and the boundaries used to read the five
reference columns. The 3 June 1885 text PDF has the two interior folios in
reverse order. The manifest identifies them by printed folio and points to
the matching reference PDF page. The reference retains advertisements,
notices and incidental English along with the isiXhosa text. The long side
of each input is 2,400 pixels. The facsimiles show uneven exposure and
sometimes bleed-through. The text edition may also preserve or introduce
spacing and spelling discrepancies.

To reconstruct the evaluation inputs, download each distinct issue pair
using the manifest’s `image_url` and `reference_url` without their page
fragments. Save the PDFs as `source/<issue_date>-scan.pdf` and
`source/<issue_date>-reference.pdf` under the scratch directory. Use
Poppler 26.07.0 and Pillow 13.0.0 to reproduce the renders and check all
80 frozen file digests.

```sh
stage=/tmp/w52-wave5a-africa3-stage
corpus=ArchiveProcessor/scripts/segbench/corpus
python3 "$corpus/l17_imvo_newspaper.py" \
  ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl "$stage"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l17-qonce-isixhosa-newspaper-freeze--2026-12-14) ·
[Sol measurement card](ext-l17-gpt-6.2-sol.md).

### L21 — Handwritten correspondence from colonial New South Wales, 1827–1832

Forty full leaf sides from 20 openings of [James Hassall’s letterbook, Series 12](https://transcripts.sl.nsw.gov.au/section/series-12-james-hassall-letter-book-1827-1846-1862-1870).
The Mitchell Library, State Library of New South Wales digitized the public-domain manuscript.
The State Library’s volunteers transcribed it in [FromThePage](https://fromthepage.com/statelibrarynsw/hassall-family-papers-1793-2000/series-12-james-hassall-letter-book-1827-1846-1862-1870).
[FromThePage’s terms](https://content.fromthepage.com/terms-of-service/) carry the originals’ rights to contributed transcripts.

The benchmark reads each side separately, including the letters and associated numbers, signatures and readable marginal text. It uses the archive transcription’s order for notes and figures beside a letter. The reference omits folio labels and editor-only notes, uses `[illegible]` for unreadable words, and retains the transcribers’ tentative readings where they supply a word. The public benchmark includes source links, digests and scores.

To reconstruct the draw, download the `image_url` and `item_url` for each distinct `scan_id` in the manifest. Save the JPEG as `source/<scan_id>-wide.jpg` and the transcript HTML as `html/<transcript_id>.html` in a scratch directory. The script checks the library image and the line text of the complete spread, then checks the crop and page reference independently. Transcript edits that change those lines cause a hash check to fail.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l21_hassall_letterbook.py \
  ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl \
  "$scratch"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l21-australian-letterbook-freeze--2026-12-14) ·
[Measurement card](ext-l21-gpt-6.2-sol.md).

### L19 — Bambarre field diary (1870)

Forty handwritten pages from David Livingstone’s *1870 Field Diary*,
written in Bambarre (Kabambare), in present-day Maniema, Democratic Republic
of the Congo, 3–15 November 1870. The National Library of Scotland holds
the manuscript (MS. 10703, fols. 3–23). Livingstone Online published a
scholarly transcription and a flipbook of visible-light and raking-light
images. The flipbook and edition materials use CC BY-NC 3.0 Unported.
Livingstone Online lists the National Library of Scotland images under
CC BY-NC-SA 2.5 Scotland. Credit the Livingstone Spectral Imaging Project
Team and National Library of Scotland. [Catalogue](https://livingstoneonline.org/in-his-own-words/catalogue?query=liv_000205) ·
[Edition and downloads](https://livingstoneonline.org/spectral-imaging/1870-edition-guide) ·
[Credits and permissions](https://livingstoneonline.org/behind-the-scenes/credits-and-permissions).

The draw includes 40 of the edition’s 42 pages (XXI–LXI), omitting LII
because part of the diagram lacks a textual reference and LV [v.2] because
the edition transcribes only a short passage on that page. The input is
the full visible-light manuscript page. The first flipbook PDF stores two
views of the same page in one JPEG. Retain the left, visible-light panel.
The later JPEGs selected from the second PDF already contain one
visible-light page. The references follow the TEI page breaks and retain
the original readings and abbreviations. They omit editorial supplies,
later hands, cancelled text, and double counting of letters traced over
in a second ink. Only the handwriting is scored. The printed undertext
remains visible as it does in the archive’s scans.

To reconstruct the draw, download the edition’s
[flipbook PDF archive](https://livingstoneonline.org/sites/default/files/shared/1870-Field-Diary-flipbook-PDF.zip)
and the [complete TEI archive](https://livingstoneonline.org/sites/default/files/shared/Livingstone-Online-Complete-TEI-transcriptions.zip)
to scratch. Extract `liv_000205_TEI.xml` into the scratch root. Extract
`liv_000205_0001-0036_flipbook.pdf` and
`liv_000205_0037-liv_000207_0006_flipbook.pdf`. Create `<scratch>/pdf-objects` and run
`pdfimages -j <pdf> <scratch>/pdf-objects/<pdf-basename-without-extension>`
on each PDF. With Pillow 13.0.0 installed, run
`python3 ArchiveProcessor/scripts/segbench/corpus/l19_livingstone_diary.py <scratch> --manifest ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl`.
The reconstructor checks the embedded JPEG, the page image and the TEI
and reference text hashes. The committed manifest and score data carry
no scans or transcript text.

### L22 — Pacific Indigenous-language coverage gap

The 40-page draw from the 1908 Chamorro Bible translation was retired
from the active extension on 2026-12-14. The archived card preserves the
edition-specific score and reconstruction record. The next draw needs
40 verified pages from non-canonical Pacific Indigenous-language print
or manuscripts.
[Historical measurement card](https://github.com/charlesapetersen/Archive-Lab/blob/b0ccbb7c4691d778870194103b34d3ad84eccda3/ArchiveProcessor/segbench-results/bench-corpus/ext-l22-gpt-6.2-sol.md) ·
[Retirement and replacement search](../../../execution-plans/items/W52.bench-source-memorization-audit.md#l22-retirement-and-replacement-search--2026-12-14).

### E17 — London Swahili print (1870)

Forty Swahili leaves of *Swahili Tales, as Told by Natives of Zanzibar*,
published by Bell & Daldy in London in 1870. Zanzibari storytellers
supplied the tales, which Edward Steere collected and translated. The
World/Eras pin marks the London imprint on the title page. The facing
English translations occupy their own leaves.
[Imprint](https://en.wikisource.org/wiki/Page:Swahili_tales.djvu/7) ·
[National Library of Scotland PDF](https://deriv.nls.uk/dcn23/8212/82127602.23.pdf) ·
[Wikisource page index](https://wikisource.org/wiki/Index:Swahili_tales.djvu).

The edition is public domain. All 40 references are proofread Wikisource
pages under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/),
with contributor attribution via the revision histories linked from the
manifest. Fetch the 40 E17 `reference_revision` values as pipe-separated
`revids` in a [Wikisource API query](https://wikisource.org/w/api.php?action=help&modules=query%2Brevisions)
with `action=query`, `prop=revisions`, `rvprop=ids|content`, `rvslots=main`,
`format=json` and `formatversion=2`. Save the response as `revisions.json`
and the pinned NLS scan as `swahili-tales.pdf`. The NLS leaf number is
the printed page number plus 20. Reconstruct with Poppler 26.07.0 and
Pillow and compare the image and transcription hashes against E17.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/e17_swahili_tales.py \
  swahili-tales.pdf revisions.json /tmp/w52-eu-non-eu-1-stage
```

Coverage includes prose, inset verse and riddles. References retain the
historical spelling and visible parts of split words at the page edge.
Running heads, folios and digitization marks are outside the scoring
scope. An alignment check against the scan's text layer and a check
of the printed folios verified the pairings. The proofread text is the
reference. The public benchmark contains provenance, hashes and scores.

### N48 — Wolof Ajami from Touba

Forty pages of Wolof Ajami from five twentieth-century works. The
handwritten sources document construction of Touba’s mosque and the
city’s public works in the 1980s. The three printed speeches include
the 1972 water-tower inauguration. Boston University’s NEH Ajami
catalogue records Touba as the works’ provenance. The World/Eras entry
uses the GeoNames city anchor. [NEH Ajami catalogue](https://sites.bu.edu/nehajami/the-four-languages/wolof/wolof-manuscripts/) ·
[Mosque construction manuscript](https://searcharchives.bl.uk/catalog/040-002500976) ·
[Public-works manuscript](https://searcharchives.bl.uk/catalog/040-002500992) ·
[GeoNames](https://www.geonames.org/2244322/touba.html).

Oreen Yousuf and colleagues deposited the paired PNGs and reviewed
ALTO under CC BY 4.0. The NEH Ajami catalogue credits the underlying
scans under CC BY-NC 4.0. Extract the five listed `Wolof/*/manual/`
directories from the v2 deposit’s `Wolof.zip`. The manifest lists the
exact archive members and records the SHA-256 of each original scan,
ALTO file, benchmark JPEG and text reference. The converter
checks the link and dimensions, then resizes the full page to a
2,600-pixel maximum side with Pillow 13.0.0 and writes a JPEG at
quality 95. The text preserves the reviewed Ajami body and skips
standalone folio numbers. [Deposit and licence](https://zenodo.org/records/20392539) ·
[Annotation protocol](https://aclanthology.org/2026.lrec-1.253/).

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n48_wolof_touba.py \
  /path/to/extracted-root /tmp/w52-n48-stage
```

GPT-6.2 Sol scoring is pending. The signed-in subscription reached the
standing 75% weekly cutoff before any image was sent.
[Pre-freeze audit and scoring checkpoint](../../../execution-plans/items/W52.bench-lang-script-expand.md#n48-touba-wolof-ajami-freeze--2026-12-14).

### E18 — Paris Japanese dispatches (1912)

Forty pages of Japanese newspaper dispatches written by Yosano Hiroshi
while living in Paris in 1912. He and Akiko Yosano collected their
reports in *Pari yori* (*From Paris*), published by Kanao Bun’endō in
Tokyo in 1914. The draw covers printed pages 114–153 of the first
edition, National Diet Library PID 951380. The Paris pin gives the
city of composition for the dispatches in the draw.
[NDL catalogue](https://ndlsearch.ndl.go.jp/books/R100000002-I000000566568) ·
[Sakai City exhibition record](https://www.city.sakai.lg.jp/shisei/koho/hodo/hodoteikyoshiryo/kakohodo/r7/r706/070617_04.files/0617_04.pdf).

The public-domain scan comes from the NDL via Wikimedia Commons. The
reference is the Aozora Bunko transcription of that edition, entered by
Hideo Takeda and proofread by Masatoshi Matsunaga. The benchmark uses
the body with historical kana and Aozora’s modern kanji forms, omitting
ruby, running heads, folios and illustration captions. The converter
decodes Aozora’s annotations for characters outside its original
encoding and divides each source spread into its two printed leaves.
Both downloads are pinned by SHA-256. The repository carries provenance
and checksums, and the image–text pairs live in the local cache.
[Exact scan file](https://commons.wikimedia.org/wiki/Special:Redirect/page/140746687) ·
[Exact reference version](https://www.aozora.gr.jp/cards/000320/files/2168_42800.html) ·
[Aozora reuse terms](https://www.aozora.gr.jp/guide/kijyunn.html).

Save the original Commons PDF as `paris-dispatches.pdf` and the
Aozora HTML response as `paris-dispatches.html`. With Poppler 26.07.0,
Pillow 13.0.0 and lxml 6.2.1, rebuild and compare the checksums against
E18 in the extension manifest.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/e18_paris_dispatches.py \
  paris-dispatches.pdf paris-dispatches.html /tmp/w52-e18-stage
```

[Pre-freeze audit and scoring checkpoint](../../../execution-plans/items/W52.bench-lang-script-expand.md#e18-paris-japanese-dispatches--2026-12-14).

### L18 — Yoruba newspaper excerpts from Abeokuta, 1864

Eight excerpts from eight different pages of *Ìwé Ìròhìn fún Àwọn
Ará Ẹ̀gbá àti Yorùbá* cover trade, language, a public meeting, roads,
newspaper reporting, slavery and changes in Lagos. The sampled pages
come from the January and February 1864 issues. The publication date
places the newspaper in the public domain. The Library of Parliament
in South Africa holds the scan. The published manifest carries
provenance and digests. [Parliament catalogue](https://archive.parliament.gov.za/handle/123456789/4058) ·
[Nigeria Copyright Act, section 19](https://www.copyright.gov.ng/CopyrightAct/CopyrightAct2023FinalPublication1.pdf).

The reference follows the printed lines within each crop, with original
spelling, visible Yoruba diacritics and line-end hyphens. The draw uses
selected columns and begins or ends mid-article where appropriate.
For an OCR pass, give the reader the crop and score only its contents.

Rebuild the crops and paired references with Poppler and Pillow using
the pinned PDF and checked transcriptions in the private benchmark cache.

```bash
l18_cache="$HOME/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-l18"
l18_stage="$(mktemp -d)"
python3 ArchiveProcessor/scripts/segbench/corpus/l18_abeokuta_newspaper.py \
  "$l18_cache/source.pdf" "$l18_cache/references" "$l18_stage"
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#l18-abeokuta-yoruba-newspaper-freeze--2026-12-14).

### L24 — Papiamento newspaper excerpts from Oranjestad, 1897

Five Papiamento column excerpts from pages 1 and 3 of *De Arubasche
Courant*, 29 July 1897, cover land notices, a Bonaire election, shipping
and a solar eclipse. The public-domain issue is held by the International
Institute of Social History (IISH), Press Museum PM 6815. Biblioteca
Nacional Aruba made the issue available online. Its Internet Archive and
Wikimedia copies use the same facsimile. [National Library announcement](https://www.bibliotecanacional.aw/pages/e-prome-corant-imprimi-na-aruba-ta-online-awo/) ·
[Issue record](https://archive.org/details/BNA-DIG-EXT-IISG-PM6815) ·
[Rights and facsimile](https://commons.wikimedia.org/wiki/File:De_Arubasche_Courant_(29_juli_1897)_(IA_BNA-DIG-EXT-IISG-PM6815).pdf).

The reference follows the printed spelling, visible accents, punctuation
and line breaks within each crop. It represents printed quotation marks
with straight quotes and omits blank separator lines. A check against the
scans corrected differences with the archive text layer. The manifest
records the issue and the crop bounds in the 3,000-pixel renders.

Rebuild the five pairs from the pinned PDF and checked references in the
private benchmark cache with Poppler and Pillow.

```bash
l24_cache="$HOME/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-l24"
l24_stage="$(mktemp -d)"
python3 ArchiveProcessor/scripts/segbench/corpus/l24_arubasche_courant.py \
  "$l24_cache/source.pdf" "$l24_cache/references" "$l24_stage"
```

[Pre-freeze audit and scoring checkpoint](../../../execution-plans/items/W52.bench-lang-script-expand.md#l24-oranjestad-papiamento-newspaper-freeze--2026-12-14).

### N41 — Amharic newspaper excerpts from Addis Ababa, 1925

Three Amharic column excerpts from pages 2 and 3 of *Berhanena Selam*
(*Lumière et Paix*), volume 1, issue 1, January 1, 1925. They cover trade
routes, returning traders and grain in rural districts. The African
Language Materials Archive identifies the digitized newspaper as
public domain. The issue masthead gives Addis Ababa, Ethiopia.
[ALMA newspaper collection](https://africanlanguagematerials.org/newspapers) ·
[Library of Congress collection guide](https://guides.loc.gov/ethiopian-newspaper-articles).

The image-checked references retain historical spelling, Ethiopic
punctuation and printed line breaks. The manifest pins the issue, the
crop bounds in the 2,100-pixel renders and the hashes of each pair.
Rebuild the pairs from the pinned PDF and references in the private
benchmark cache with Poppler and Pillow.

```bash
n41_cache="$HOME/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-n41"
n41_stage="$(mktemp -d)"
python3 ArchiveProcessor/scripts/segbench/corpus/n41_berhanena_selam.py \
  "$n41_cache/source.pdf" "$n41_cache/references" "$n41_stage"
```

[Pre-freeze audit and scoring checkpoint](../../../execution-plans/items/W52.bench-lang-script-expand.md#n41-addis-ababa-amharic-newspaper-freeze--2026-12-14).

### E19 — Persian newspaper excerpts from London, 1890s

Nine single-column excerpts cover taxation and correspondence about
government accountability from all four pages of issue 15 of *Qānun*,
Mirzā Malkom Khan’s Persian-language newspaper published in London.
The issue is undated. The map uses the city of publication.
[Publication history](https://www.iranicaonline.org/articles/journalism-i-qajar-period/) ·
[Issue facsimile](https://commons.wikimedia.org/wiki/File:Law_newspaper_(London)_-_number_15_-_page_1.png) ·
[Pre-freeze audit](../../../execution-plans/items/W52.bench-lang-script-expand.md#e19-london-persian-newspaper-freeze--2026-12-14).

Each manifest row pins the full-page PNG, its SHA-256, pixel bounds and
both excerpt digests. The four Wikimedia Commons files reproduce
public-domain newspaper pages from the Homā Nāteq facsimile edition.
The diplomatic reference credits [Persian Wikisource revision 291013](https://fa.wikisource.org/wiki/Special:PermanentLink/291013)
under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/).
The reference was checked against the print and keeps the printed line
breaks and historical spelling. These excerpts test single-column
recognition on one issue.

Run `python3 ArchiveProcessor/scripts/segbench/corpus/e19_london_qanun.py SCANS REFERENCES STAGE`
with the downloaded files named `page1.png` through `page4.png` in
`SCANS` and the verified `<page_id>.txt` files in `REFERENCES`.
The inputs, staged pairs and audit receipts are in the private bench
cache at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-lang-script-expand-20261214-e19/`.
