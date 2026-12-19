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

**Admission uses a two-tier Hybrid rule for independently published human text (owner, 2026-12-17).**
- **Tier 1 (`external-human-verified`, default):** peer-reviewed dataset papers, editions with a named
  scholarly editor, reviewed institutional or two-contributor crowdsourcing portals, or Wikisource
  **Validated (level 4, two-contributor)** pages.
- **Tier 2 (`external-human-unreviewed`):** Wikisource single-proofreader **Proofread (level 3)** pages,
  mixed proofread/validated Wikisource strata, and — for very obscure or under-resourced languages/scripts
  where no Tier 1 edition exists — independently published, human-edited sources lacking documented review
  (never raw machine OCR or LLM output), with Tier 2 status disclosed in `gt_review.json`, the measurement
  card, and `ArchiveOCRBench`.

Target 40 full pages per stratum, with a minimum of 20. Use only deterministic extraction from a
pinned edition. Do not fill gaps or change readings. Skip a source without that evidence.
See the [audit and admission procedure](gt-audit.md) and the
[review record](../../scripts/segbench/corpus/gt_review.json) for each
`gt_origin`, publisher, `review_evidence`, reference link field and approved draw digest.

`manifest-ext-v1.jsonl` records later strata alongside the frozen 895. ArchiveOCRBench counts these pages in
its extension coverage table by stratum, language, script, period and document type. The accuracy tables
continue to use their original samples.

For each new stratum, keep verified working copies of the image and UTF-8 transcription and record the licence
for both. For open-license datasets borrowed from external benchmarks, use the published image–reference
pairs and document their transcription conventions and known training use. Verify the SHA-256 hashes of
both cached files. Each work or edition belongs to one stratum and map location. The extension validator
checks source identities, edition URLs, source PDF hashes and exact image and reference hashes against the
baseline and the rest of the extension. For additional overlap checks, `churro_overlap.py` provides exact-byte, exact-pixel and perceptual
comparisons for the CHURRO-DS images it can access.

Supply a JSONL draw with the existing `sample.py` metadata (`source`, `collection`, `page_id`, `stratum`,
`item_url`, `licence`, `convention`, `contamination`, `publish_image`, `script`, `era`, `kind`, `over_cap`),
plus `language`, the published `reference_url` and the derived `image` and `truth` paths. Supply `work_url` or `edition_url` for a bibliographic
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

### Six rebuilt print draws

The [audit](gt-audit.md#batch-1-rebuilt-draws) lists the 32 exclusions. The 208
retained pages use the same facsimiles as the earlier draws. Select only the
page IDs in the active manifest. The [offline builder](../../scripts/segbench/corpus/clean_print.py)
extracts text from publisher files, renders images separately and verifies
both hashes. Keep the source files in one directory per draw outside Git.
Use Python with Beautiful Soup, mwparserfromhell 0.7.3 and Pillow 12.1.1,
Poppler 26.07.0 and DjVuLibre. The Wikisource transcriptions are CC BY-SA 4.0.
Each row credits the edition and links its revision or published text.
The facsimiles are public domain. Only metadata and scores are distributed.

- **L13 · Spanish, 35 pages.** The first four 1893 issues of *Revista del Jardín
  Zoológico de Buenos Ayres* use validated Spanish Wikisource revisions. Save
  the Commons PDFs linked from the issue records as `I_I.pdf` through `I_IV.pdf`
  and the revision responses as `pinned-I.json` through `pinned-IV.json`.
  Keep the published folios and inventory table cells in source order. Render
  the templates and remove discretionary soft hyphens. Exclude pages with notes.
- **L14 · Hawaiian, 35 pages.** The first series of the *Fornander Collection*
  (Honolulu, 1916–1917) uses the [Distributed Proofreaders edition](https://www.gutenberg.org/ebooks/72686).
  Follow the [edition account](https://blog.pgdp.net/2024/03/01/post-processing-fornander/).
  Save the manifest's HTML, [PDF](https://archive.org/details/FornanderCollection4)
  and [leaf index](https://archive.org/download/FornanderCollection4/Fornander_collection_of_Hawaiian_antiqui4_scandata.xml)
  as `fornander-v1.html`, `fornander.pdf` and `scandata.xml`. Take prose
  between the Hawaiian column's page markers without moving any letters.
- **N23 · Thai, 37 pages.** *Record Regarding the American Envoy* (Bangkok,
  1923) uses proofread Thai Wikisource revisions. Save the [Commons DjVu](https://upload.wikimedia.org/wikipedia/commons/9/9e/Chotmaihet_Rueang_Thut_Amerikan_2466.djvu)
  as `record.djvu` and the revision response as `pinned-references.json`.
  Retain the published folios and render Thai list numbering from the template
  style and start value. Exclude pages with notes.
- **E2 · English, 39 pages.** American single-sheet prints, 1790–1820, use
  [Library of Congress American Memory](https://www.loc.gov/collections/broadsides-and-other-printed-ephemera/about-this-collection/)
  XML. Save `reference_url` and `source_image_url` under the source ID with
  `.xml` and `.jpg` extensions. Retain the printed body, headings, imprints and
  table cells in XML order. Omit handwritten material, marginal additions,
  notes and stamps. [Text conversion](https://cool.culturalheritage.org/byorg/lc/etextw/sess4.html).
- **E4 · French and Italian, 35 pages.** Validated Wikisource HTML supplies
  eight pages each of Sieyès (Paris, 1789) and Alhaiza (Paris, 1904) and 19
  of Vigoni (Milan, 1881). Save each revision as `<page_id>.html` and the
  Commons originals as `sieyes.djvu`, `alhaiza.djvu` and `vigoni.djvu`.
  Render running heads and folios only where the revision contains them.
- **E5 · German, 27 pages.** For Liebig (1878, 14 pages) and Wegener (1929,
  13 pages), save the Commons rendition from `source_image_url` as
  `<page_id>.jpg` and the German Wikisource revision's single page object
  as `<page_id>.wiki.json`. Use the twice-proofread body with inline formatting
  flattened and citation templates rendered. Omit headers and folios.

For L13, N23 and E5 use each language's MediaWiki API with `action=query`,
`prop=revisions`, `rvprop=ids|content`, `rvslots=main`, `format=json`,
`formatversion=2` and `revids` from the permanent links, joined with pipes.
Run the following with private input and output roots. The second command
uses already saved reader replies and the new text to regenerate the
[measurements](ext-clean-print.md).

```bash
corpus=ArchiveProcessor/scripts/segbench/corpus
for draw in L13 L14 N23 E2 E4 E5; do
  python3 "$corpus/clean_print.py" "$draw" "$inputs/$draw" "$stage/$draw"
done
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python" "$corpus/clean_print_scores.py" "$stage"
```

### Second batch of rebuilt print draws

The [second audit](gt-audit.md#batch-2-rebuilt-draws) lists the 35 exclusions
from the original 240 leaves. The 205 retained pages use published Wikisource
transcriptions (CC BY-SA 4.0) and public-domain facsimiles. The manifest
credits contributors and image sources. Only provenance, hashes and
measurements are published. Use the [same tools](#six-rebuilt-print-draws)
and the [Wikisource extractor](../../scripts/segbench/corpus/clean_print_wiki.py).
The revision, source filename and leaf must agree. Keep the complete
original Commons file under the page ID prefix before the final hyphen,
with its PDF or DjVu extension. Use the permanent links and MediaWiki API
parameters above. The extraction rules preserve upstream spelling and
punctuation, render formatting and normalize whitespace and Unicode to NFC.

- **E6 · Arabic, 30 pages.** Save each validated Page view as
  `<page_id>.html` or its rendered revision object as
  `<page_id>.revision.json`. Keep published page numbers, text and table
  cells in document order in Shītī (1915) and Le Bon (1926).
- **E7 · Russian, 33 pages.** Save the validated page object as
  `<page_id>.wiki.json`. Use the historical side of each spelling pair
  in Solovyov (1893) and Sedov (1908). Render the chapter numeral and
  word-break templates. Omit folios and printer signatures.
- **E8 · Greek, 35 pages.** Save the validated revision responses as
  `axiotis.revisions.json` and `karyotakis.revisions.json`. Keep the
  explicit folio templates, polytonic marks, verse breaks and the
  printed side of the edition’s sic templates.
- **E9 · Hebrew, 35 pages.** Eight volumes, 1820–1926. Save each validated
  page object as `<page_id>.wiki.json`. Use the body in logical order,
  omitting directional controls, running heads and folios. For the seven
  bilingual leaves of *Sefer ha-Tapuah*, append the validated block from
  `german_reference_url` saved as `<page_id>.de.wiki.json`. Ignore the
  unpaired transclusion tag before the interlanguage link.
- **E12 · Chinese, 32 pages.** For Nanjing’s 1912 Provisional Government
  Gazette, save issues 1, 2, 11 and 16 as `issue-NN.pdf`. In
  `reference-revisions.json`, key each object by revision ID, with the
  Page title in `title` and its unchanged wikitext in `text`. Nine
  validated and 23 proofread bodies retain the published prose and
  table order. No running titles or archive numbers are supplied.
- **L10 · Polish, 40 pages.** Save validated revision responses as
  `kostrzewski.revisions.json` and `junosza.revisions.json`. Render the
  published page-break templates and explicit folios in Junosza’s fiction
  (1908). Use the body alone for Kostrzewski’s memoir (1891).

Rebuild to a separate private staging directory. The [score replay](ext-clean-print-b2.md)
requires the saved reader receipts, including the offloaded Russian L4 results.

```bash
corpus=ArchiveProcessor/scripts/segbench/corpus
for draw in E6 E7 E8 E9 E12 L10; do
  python3 "$corpus/clean_print.py" "$draw" "$inputs/$draw" "$stage/$draw"
done
"$HOME/Library/Caches/ArchiveSuiteRehearsal/torch-env/bin/python" "$corpus/clean_print_scores.py" "$stage" --batch 2
```

### Third batch of rebuilt print draws

The [third batch audit](gt-audit.md#batch-3-rebuilt-draws) records 153
pages from four draws. The active manifest links the pinned Persian,
Korean, Armenian and Tamil Wikisource page revisions (CC BY-SA 4.0).
The published source receipts bind revisions to the matching leaf IDs.
The manifest stores the source receipt digests and rebuilt text digests.

- **N8 · Qajar Persian.** Restore the 37 intact pages from four editions.
  The three newspaper leaves with supplied headers stay outside the draw.
  Use the validated Wikisource page objects in `sources/N8/<page_id>.wiki.json`.
  Preserve the running heads the publisher already includes. The three print
  facsimiles are public domain. The firman photograph is CC BY-SA 3.0 under its
  [Commons record](https://commons.wikimedia.org/wiki/File:Fath_Ali_Shah_Qajar_Firman_in_Shikasta_Nastaliq_script_January_1831.jpg).
- **N9 · Korean historical print.** Restore 40 pages using the validated
  page objects in `sources/N9/<page_id>.wiki.json`. Read the published body.
  The four facsimiles are public domain. The body preserves the Hangul
  and Hanja in the pinned Korean Wikisource revisions.
- **N16 · Armenian poetry.** Restore 40 pages from Shushanik Kurghinian's
  1907 *The Bells of Dawn*. Use `sources/N16/pinned-revisions.json`;
  five revisions are validated and 35 are proofread. The [Commons
  facsimile](https://commons.wikimedia.org/wiki/Special:PermanentLink/921206428)
  is public domain. Keep the published verse and headings.
- **N20 · Tamil and English.** Restore 36 of the 40 vocabulary and dialogue
  pages from Innocent Nicholas's 1840 edition. Use the offloaded item's
  `source/pinned-<leaf>.html` receipts. The [Commons facsimile](https://commons.wikimedia.org/wiki/Special:PermanentLink/948089282)
  is public domain. Four revisions with local changes stay outside the draw.

Reconstruct using the corpus Python environment with
`mwparserfromhell==0.7.2`. The historical manifest supplies only page
identities, rights and original scan digests. All text is extracted from
the pinned publisher files. The [offline measurements](ext-clean-print-b3.md)
use the retained scan bytes and saved reader replies.

```bash
corpus=ArchiveProcessor/scripts/segbench/corpus
git show f9cb764a4:ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl > "$scratch/retired.jsonl"
python3 "$corpus/clean_print_b3.py" "$scratch/retired.jsonl" "$scratch/pairs"
python3 "$corpus/clean_print_scores_b3.py" "$scratch/pairs" "$scratch/scores.json"
```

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
`extension-v1/kept/N11/`. The PDFs, pinned wikitext records, source receipt and
audit summaries are in `extension-v1/sources/N11/`. Rebuild
from that source folder with Python, `mwparserfromhell`, Pillow and Poppler
26.07.0. Run [the converter](../../scripts/segbench/corpus/n11_bengali.py) with arguments `. <output directory outside Git>` with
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

**Historical draw.** Retired from the active extension on 2026-12-14. Use revision `2407692d5` for reconstruction. The active N27 draw is now [Colonial Valley Zapotec](#n27--colonial-valley-zapotec-handwritten-records-oaxaca-16421744). [Retirement and candidate checks](../../../execution-plans/items/W52.bench-source-memorization-audit.md#n27-n28-and-n36-retirements--2026-12-14).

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
The builder rejects either file if it differs from the approved release pair.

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

### L33 — Handwritten colonial Spanish from Trinidad, 1688

Thirty-three full pages from [Archivo General de Indias, Santo Domingo 179, R.1, N.34](https://fromthepage.com/nativeboundunbound/native-bound-unbound-archive-of-indigenous-slavery/agi-santo-domingo-179-r1-n-34): Governor Sebastián de Roteta’s letters from San José de Oruña, the auto declaring some 300 enslaved Indigenous men and women free, the register of the people freed, with their names, ages and origins, and later reports to the king. [Native Bound Unbound: Archive of Indigenous Slavery](https://nativeboundunbound.org/) transcribed the work on FromThePage and publishes the transcriptions under CC BY-NC 4.0. The scans come from the Archivo General de Indias through PARES and are not republished. Credit the Archivo General de Indias, Native Bound Unbound, and the people whose freedom the record documents.

The draw is every page written in Trinidad whose IIIF transcription annotation names two individual contributors besides the project account, less two short fragments. It is 33 pages, below the standard 40. Twenty-four pages are the register, which has names in a left margin and a tally column, and nine are prose letters and reports. The manifest’s `layout` field records which is which, and scores are reported for both. The publisher’s editors expanded abbreviations and modernized capitalization. The reference keeps those readings, so a reader that copies the abbreviations loses points on every page and the stratum’s score is a lower bound. The builder removes the editorial position labels and supplied text in `[*…]`, and keeps the line breaks, hyphens and the transcribers’ `~` mark.

Restore the pairs by passing a scratch directory to the builder. It retrieves each published annotation and scan and verifies the transcription, reference and image hashes.

```sh
corpus=ArchiveProcessor/scripts/segbench/corpus
python3 "$corpus/l33_agi_trinidad.py" \
  ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl "$scratch/pages"
```

[Source audit](../../../execution-plans/items/W52.bench-expand-slices/20261216-W52.bench-expand-strata-americas-oceania-l33-source-audit.md) ·
[Review evidence and exposure](../../../execution-plans/items/W52.bench-expand-slices/20261216-W52.bench-expand-strata-americas-oceania-l33-gate-checks.md) ·
[Freeze](../../../execution-plans/items/W52.bench-expand-slices/20261216-W52.bench-expand-strata-americas-oceania-l33-freeze.md).

### L34 — Handwritten Wiradjuri vocabulary from Wellington Valley, 1837–1840

Forty full leaf sides from *A collection of Words and Phrases of the Wirradhurrei Dialect Commenced 1837*. The draw takes the first 40 pages with a published transcription table in the range 145–188 of [James Günther’s B 505 manuscript](https://archival.sl.nsw.gov.au/Details/archive/110367926). The catalogue records the manuscript as out of copyright. Credit the Mitchell Library, State Library of New South Wales, the [Rediscovering Indigenous Languages volunteers](https://fromthepage.com/statelibrarynsw/rediscovering-indigenous-languages), and the Wiradjuri speakers whose language the manuscript documents. [FromThePage terms](https://content.fromthepage.com/terms-of-service/) carry the original work’s rights to contributed transcriptions.

The publisher marks each selected page complete, and its IIIF transcription annotations list at least two individual contributors on every page. The reference follows the published table row by row, retaining Wiradjuri forms, English glosses and editorial marks. The extraction renders the publisher’s table and line breaks as whitespace and skips the separate page label. The scans and reference text stay in the benchmark cache. The manifest records links and digests for both.

Restore the pairs for an eligible Sol session by passing a scratch directory to the builder. It retrieves the published pages and verifies both hashes.

```sh
corpus=ArchiveProcessor/scripts/segbench/corpus
python3 "$corpus/l34_gunther_wordlist.py" \
  ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl "$scratch/pages"
# Run when the signed-in subscription is below the weekly reserve cutoff.
python3 "$corpus/n7_sol.py" run --stratum L34 --stage-root "$scratch"
python3 "$corpus/n7_sol.py" report --stratum L34 --stage-root "$scratch"
```

[Source, admission audit and scoring checkpoint](../../../execution-plans/items/W52.bench-lang-script-expand.md#l34-wiradjuri-vocabulary-freeze--2026-12-14).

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

### N44 — Arabic poetry printed in Benghazi (1962)

Forty pages from the third volume of *Dīwān shāʿir al-waṭan al-kabīr*,
the poems Aḥmad Rafīq al-Mahdawī wrote between his arrival in Turkey in
1925 and his return to Benghazi in 1946. Libya’s Ministry of Labour and
Social Affairs published the edition in Benghazi in 1962. The pages carry
naskh verse set as hemistich pairs, prose headnotes and printed footnotes.
The World/Eras entry uses the GeoNames city anchor.
[Commons facsimile](https://commons.wikimedia.org/wiki/File:%D8%AF%D9%8A%D9%88%D8%A7%D9%86_%D8%B4%D8%A7%D8%B9%D8%B1_%D8%A7%D9%84%D9%88%D8%B7%D9%86_%D8%A7%D9%84%D9%83%D8%A8%D9%8A%D8%B1-_%D8%A7%D9%84%D9%81%D8%AA%D8%B1%D8%A9_%D8%A7%D9%84%D8%AB%D8%A7%D9%84%D8%AB%D8%A9.pdf) ·
[Arabic Wikisource index](https://ar.wikisource.org/wiki/%D9%81%D9%87%D8%B1%D8%B3:%D8%AF%D9%8A%D9%88%D8%A7%D9%86_%D8%B4%D8%A7%D8%B9%D8%B1_%D8%A7%D9%84%D9%88%D8%B7%D9%86_%D8%A7%D9%84%D9%83%D8%A8%D9%8A%D8%B1-_%D8%A7%D9%84%D9%81%D8%AA%D8%B1%D8%A9_%D8%A7%D9%84%D8%AB%D8%A7%D9%84%D8%AB%D8%A9.pdf) ·
[GeoNames](https://www.geonames.org/88319/benghazi.html).

Each reference is the pinned Arabic Wikisource revision of its page.
Only pages whose current revision is validated (level 4) by a contributor
other than every contributor who marked it proofread (level 3) are
eligible. The builder renders the published markup mechanically: verse
lines with the right hemistich first, centred headings and dates, line
and paragraph breaks, then footnotes in page order. It omits footnote numbers, folios, rules and
ornaments, and keeps printed vowel marks and tatweel. Pages with
markup outside that set, a named footnote, Latin letters or fewer than
200 characters are excluded, never amended. Of the 217 leaves from the
introduction onward, 86 have that second validation and 77 qualify; the
draw takes forty evenly spaced positions. The JPEG embedded in each PDF page is copied byte for byte.

The edition writes final yāʾ without dots in the Egyptian manner.
Contributors usually keep the undotted form but sometimes write the dotted
one, and the score does not fold the two. The facsimile is marked public
domain on Commons; images are not published. Arabic Wikisource text is
CC BY-SA 4.0.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n44_mahdawi_diwan.py fetch /tmp/n44-api.json
python3 ArchiveProcessor/scripts/segbench/corpus/n44_mahdawi_diwan.py freeze \
  /path/to/mahdawi.pdf /tmp/n44-api.json /tmp/w52-n44-stage
```

The fetch saves each page's current revision history; the manifest
records the revision used. [Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261216-W52.bench-expand-strata-africa-n44-freeze.md).

### L31 — Handwritten Dutch Gold Coast manuscripts from Elmina (1702–1865)

Forty full manuscript pages from the Dutch Gold Coast (*Kust van Guinea*,
present-day Ghana), spanning 1702 to 1865: fort journals, incoming letters,
ordinances, estate records, and trade registers from Fort St. George
d’Elmina, Fort Crêvecoeur (Accra), Axim, Butre, Shama, Sekondi, Kumasi,
and Cape Coast. The draw combines 10 pages from Nationaal Archief
`1.05.14` (*Nederlandse Bezittingen ter Kuste van Guinea*), 22 pages from
`1.05.01.02` (*Tweede West-Indische Compagnie*, Kust van Guinea series),
and 8 pages from `2.10.01` (*Ministerie van Koloniën*, Kust van Guinea
inventories `3964`–`4027`). Every inventory number is verified against the
official Nationaal Archief EAD XML catalogues. The World/Eras pin marks
Elmina, Ghana (`5.0847° N, 1.3509° W`).
[Archive 1.05.14](https://www.nationaalarchief.nl/onderzoeken/archief/1.05.14) ·
[Archive 1.05.01.02](https://www.nationaalarchief.nl/onderzoeken/archief/1.05.01.02) ·
[Archive 2.10.01](https://www.nationaalarchief.nl/onderzoeken/archief/2.10.01) ·
[Zenodo 19450810](https://zenodo.org/records/19450810) ·
[Zenodo 19549948](https://zenodo.org/records/19549948).

The Nationaal Archief (The Hague) published the paired JPEG scans and
human-transcribed PAGE XML ground truth under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Because these
two 2026 Zenodo deposits were released as Dutch HTR training sets, any
Nationaal Archief, Loghi, or Transkribus Dutch specialist model trained on
them is excluded from scoring on L31. General frontier and Mac-local
models are unaffected, and the pinned CHURRO-DS audit found zero overlap.
The builder extracts `<TextLine>/<TextEquiv>/<Unicode>` in PAGE XML
document order, skips blank lines, applies Unicode NFC and whitespace
normalization, and copies each JPEG byte for byte. Pages under 200
characters or originating in Amsterdam rather than on the Gold Coast were
excluded, never amended.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l31_gold_coast_manuscripts.py fetch /tmp/l31-raw
python3 ArchiveProcessor/scripts/segbench/corpus/l31_gold_coast_manuscripts.py freeze /tmp/l31-raw /tmp/w52-l31-stage
```

The fetch downloads only the 40 pinned XML and JPEG pairs via HTTP Range
requests with ZIP CRC-32 verification. [Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261216-W52.bench-expand-strata-africa-l31-freeze.md) ·
[CHURRO audit record](l31-gold-coast-churro-audit.json).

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

### N7 — Meiji vertical print: Endō's *Kokkaron* (1905)

Twenty-three pages of Endō Ryūkichi's *Kokkaron* (*On the State*), a
political treatise published by Bunmeidō in Tokyo in July 1905. The draw
replaces the withdrawn Meiji spreads. The colophon names the publisher at
Hongō 4-chōme, Tokyo, and the pin marks that address.
[Work](https://ja.wikisource.org/wiki/%E5%9C%8B%E5%AE%B6%E8%AB%96) ·
[Index revision](https://ja.wikisource.org/w/index.php?oldid=149644) ·
[Colophon revision](https://ja.wikisource.org/w/index.php?oldid=149613).

The public-domain Internet Archive facsimile comes from Wikimedia Commons.
The references are the Japanese Wikisource page revisions linked from each
manifest row: ten validated by two contributors and thirteen proofread by
one (CC BY-SA 4.0). Each reference is the published revision without its
page-status wrapper and the empty `{{nop}}` marker, with HTML entities
decoded. No character is changed. Seventeen leaves of the 40-leaf candidate
pool were left out because they were under 150 characters or carried markup
other than plain text. The upload holds two identical DjVu containers; the
first is rendered.
[Scan record](https://commons.wikimedia.org/wiki/File:Kokkaron1905.djvu) ·
[Wikimedia reuse terms](https://foundation.wikimedia.org/wiki/Policy:Terms_of_Use#7._Licensing_of_Content).

Save the Commons upload as `Kokkaron1905.djvu`. Save the MediaWiki
revisions response for the 23 pinned revisions as `pinned-revisions.json`:
`action=query&prop=revisions&rvprop=ids|content&rvslots=main&format=json&formatversion=2`
with the revision IDs in manifest order. With DjVuLibre 3.5.30 and
Pillow 13.0.0, rebuild and compare the checksums against N7 in the
extension manifest.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n7_kokkaron.py \
  Kokkaron1905.djvu pinned-revisions.json /tmp/w52-n7-stage
```

[Draw audit](gt-audit.md#n7-replacement-draw).

### L26 — Dakota printed book (Santee Agency, Nebraska, 1893)

Twenty-one printed Dakota prose pages (leaves 7–19 and 23–30) from *Abraham Lincoln toni kin, qa Aesop tawoyake kin* (*Life of Abraham Lincoln and Aesop’s Fables*, translated by Rev. James Garvie, Jennie W. Cox, and Eunice Kitto, printed by Indigenous students at the Santee Normal Training School, Santee Agency, Nebraska, 1893). References come from pinned multilingual Wikisource `Page:` revisions (`quality=3`, Proofread, April 2026); page scans are rendered at 300 DPI from the pinned Wikimedia Commons / Internet Archive PDF (`d62568aa…`). Historical Riggs-orthography diacritics (`ś`, `ġ`, `ḣ`, `c̣`) are retained as printed; running heads, folios and decorative rules are omitted. Pinned CHURRO-DS (`cbeaba69`, 107 shards): 0 image-byte matches in 2.09M comparisons, 0 exact 64-char passage hits across 14,512 anchors, 0 metadata hits, and 26 coincidental European-language alias mentions.

```bash
python3 "$corpus/l26_dakota_santee.py" \
  "$pdf" "$revisions_json" "$stage"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-expand-slices/20261216-W52.bench-expand-strata-americas-oceania-l26-dakota-freeze.md) · [CHURRO-DS audit](l26-dakota-churro-audit.json).

### L35 — Mapudungun and Spanish printed bilingual ethnography (Santiago, Chile, 1914)

Forty parallel-column Mapudungun and Spanish pages (leaves 31, 33–34, 36–43, 51, 56, 58–61, 63, 65, 67, 72, 75–79, 81, 83, 86–88, 132–136, 138–139, 145, 147) from Manuel Manquilef’s *Comentarios del Pueblo Araucano II: La Jimnasia Nacional (Juegos, Ejercicios y Bailes)* (Santiago de Chile: Imprenta, Litografia i Encuadernacion Barcelona, 1914; *Revista de Folklore Chileno*, tomo IV / *Anales de la Universidad de Chile*, tomo CXXXIV; Memoria Chilena 8193). References come from pinned Spanish Wikisource `Página:` revisions (`quality=3`, Proofread by Ignacio Rodríguez, 2021–2022, `Modernizacion=N`); page scans are rendered at 300 DPI from the pinned Wikimedia Commons PDF (`5997e646…`). Two-column parallel blocks separated by a vertical rule are read left column top to bottom, then right column top to bottom; running heads, folios and decorative rules are omitted, and the 1914 Mapudungun orthography (`ņ`, `ü`, `ñ`) and Chilean Spanish spelling (*ortografía de Bello*) are retained as published. Pinned CHURRO-DS (`cbeaba69`, 107 shards): 0 image-byte matches in 3.98M comparisons, 0 exact 64-char passage hits across 71,718 anchors, 0 qualified metadata hits, and 1 coincidental English-language mention of the Mapuche in IMPACT.

```bash
python3 "$corpus/l35_manquilef_mapudungun.py" \
  "$pdf" "$revisions_json" "$stage"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-americas-oceania-l35-mapudungun-freeze.md) · [CHURRO-DS audit](l35-mapudungun-churro-audit.json).

### L24 — French Guianese Creole printed novel (*Atipa*, 1885)

Forty Creole prose pages (leaves 14, 17, 22, 28, 34, 38, 44, 50, 54, 57, 65, 68, 74, 77, 82, 86, 89, 97, 100, 108, 111, 118, 124, 133, 137, 141, 147, 151, 159, 165, 170, 177, 187, 198, 202, 205, 217, 220, 228, 232) from Alfred Parépou’s (Pierre Félix Athénodor Météran’s) *Atipa (roman guyanais)* (1885), the first novel written in French Guianese Creole. The scan is the Google Books copy of the University of Texas at Austin Benson Latin American Collection volume, a 238-page Wikimedia Commons DjVu (`68975a96…`), rendered at 300 DPI with `ddjvu`. References come from pinned French Wikisource `Page:` revisions (`quality=3`, *Corrigée*, July 2023, one contributor whose account Darmo117 was renamed Danÿa in 2024). The draw rule was fixed before any reader ran: leaves from chapter I onward at quality 3 or 4 with no template, footnote or link markup and at least 800 characters (136 leaves), taking 40 evenly spaced positions. Running folios and the “Digitized by Google” mark are omitted; line-end hyphenation is joined and the 1885 orthography is retained as published. Pinned CHURRO-DS (`cbeaba69`, 107 shards): 0 image-byte matches in 3.98M comparisons, 0 exact 64-char passage hits across 37,342 anchors, and 0 Atipa or Guianese Creole records (all keyword hits are coincidental substrings or mentions of Guiana and Cayenne in other languages).

```bash
python3 "$corpus/l24_parepou_atipa.py" \
  "$djvu" "$revisions_json" "$stage"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-americas-oceania-l24-atipa-freeze.md) · [CHURRO-DS audit](l24-atipa-churro-audit.json).

### N27 — Colonial Valley Zapotec handwritten records (Oaxaca, 1642–1744)

Twenty-three handwritten pages of Zapotec bills of sale, testaments, a receipt and a petition written by town scribes in the Valley of Oaxaca (Santo Domingo Etla, San Pedro el Alto, San Miguel Etla, San Jerónimo Tlacochahuaya and San Sebastián Teitipac), 1642–1744, with their Spanish notarial lines. They replace the retired Popol Wuj draw in the Mesoamerican slot. Scans and references come from [Ticha](https://ticha.haverford.edu/), the Haverford College digital text explorer for Colonial Zapotec (Lillehaugen, Broadwell, Oudijk, Allen, Plumb and Zarafonetis), CC BY-NC-SA 4.0. The draw rule was fixed from the publisher's metadata before any reader ran: every handwritten document whose language is Zapotec and whose transcription status is *Completed and Checked* (22), kept only when the published transcription is page-aligned (one page, or exactly one `[page]` marker for each page of the range: 13 documents, 24 pages), plus the five pages of the one Ticha digital edition marked *Percent Needs Review 0* (the 1744 Teitipac testament). Pages whose transcription notes untranscribed signatures (`[firmas]`) and pages under 150 characters (a blank page, endorsements) are dropped, leaving 23. Scans are rebuilt at full resolution from Ticha's Deep Zoom tiles. References are rendered diplomatically, as in the retired N27 draw: the editors' bracketed expansions, supplied letters and notes are omitted, superscript letters are written inline, and `#` marks and `|` column rules are dropped. The builder pins the SHA-256 of every transcription fragment and stitched scan; two independent downloads produced identical pins and identical source pairs. Pinned CHURRO-DS (`cbeaba69`, 107 shards): 0 image-byte matches in 2.29M comparisons, 0 exact 64-character passage hits across 23,082 anchors, and no Zapotec-language record (the release's 48 languages include no Indigenous American language; keyword hits are Czech and Polish *zapot-* words and European mentions of Oaxaca).

```bash
python3 "$corpus/n27_ticha_zapotec.py" --download "$ticha_html" "$stage"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-americas-oceania-n27-ticha-freeze.md) · [CHURRO-DS audit](n27-ticha-churro-audit.json).

### L12 — Colombian private letters, Ospina family papers (1849–1879)

Forty handwritten folio pages from 36 private letters of the Ospina family (letters to and from Mariano Ospina Rodríguez), written in Bogotá (16 pages), Medellín (14) and smaller Antioquian and Cundinamarcan places, and one from Saint Thomas in the Danish West Indies, 1849–1879. Most pages are by Enriqueta Vásquez de Ospina (24); the others are by Pastor Ospina Rodríguez, Santiago Ospina Vásquez, Marcelina Ospina Barrientos and Ulpiana Barrientos. The originals are in the EAFIT university archive in Medellín. Scans and references come from [CorColombia](https://grafila.unil.ch/corcolombia/), the *Corpus histórico del español de Colombia* (GRAFILA, Université de Lausanne; director Elena Diez del Corral Areta; CHARTA network), a scholarly paleographic edition whose director edited every manuscript. All rights reserved: `publish_image` is false and no reference text is published. Spanish is a European language; the owner allowed it on 2026-12-17, counting South America apart from the Caribbean for the regional European-language cap. The draw rule was fixed from the edition's markup and metadata before any reader ran: the 55 letters with facsimiles; one page per `<pb facs=…>`; pages dropped when the facsimile does not download, when the edition marks a gap or supplied letters (stain, tear, fold, illegible), when the reference is under 150 characters, or when the facsimile is under 700 pixels on its long side (the publisher serves some letters only as thumbnails); then letters ordered by the SHA-256 of their CorColombia id, taking each letter's first remaining page, then second pages, until 40. References are the edition's paleographic layer rendered diplomatically: the editors' abbreviation expansions (`<ex>`) are omitted, interlinear and overwritten additions kept, struck-out words (which the edition does not transcribe), rubrics and folio numbers omitted; lines follow the edition's line breaks. Facsimiles are small (787 to 2,492 pixels on the long side, most between 900 and 1,100) and carry the EAFIT watermark and archive stamps, which are not in the reference. The builder pins the SHA-256 of every edition fragment and facsimile; two independent downloads produced identical pins and identical source pairs. Pinned CHURRO-DS (`cbeaba69`, 107 shards): 0 image-byte matches in 3.98M comparisons, 0 exact 64-character passage hits across 30,046 anchors, and no CorColombia, Ospina or EAFIT record; saved Transkribus public snapshots list no Colombian or 19th-century Spanish letter set.

```bash
python3 "$corpus/l12_corcolombia_letters.py" --download "$corcolombia_cache" "$stage"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-americas-oceania-l12-corcolombia-freeze.md) · [CHURRO-DS audit](l12-corcolombia-churro-audit.json).

### L23 — Brazilian letters in the Bahian historical archive (1809–1889)

Forty handwritten pages from 40 letters written in Rio de Janeiro (19 letters), Bahia (6) and smaller places in Santa Catarina, Pernambuco, Maranhão, Minas Gerais, Mato Grosso and Rio Grande do Sul, 1809–1889, mostly to Bahian statesmen and kin. The originals are in the Instituto Geográfico e Histórico da Bahia. Scans and references come from *Cartas Brasileiras*, Vol. 1, CD 1 (CE-DOHS, Universidade Estadual de Feira de Santana; organiser Zenaide de Oliveira Novais Carneiro; UEFS Editora, 2011), a scholarly semi-diplomatic edition that sets one facsimile page beside the edition of that page. The references omit the editors' italic expansions of abbreviations, their document descriptions, folio labels and notes. All rights reserved: `publish_image` is false and no reference text is published. Portuguese is South America's third European-language source, allowed once by the owner on 2026-12-17. The facsimiles are small (500–650 px). The builder pins the SHA-256 of the source PDF (an Internet Archive capture, since the publisher's server no longer answers) and of every image and reference.

```bash
python3 "$corpus/l23_cartas_brasileiras.py" "$cedohs/Vol_1-CD_1.pdf" "$l23_images" "$stage"
```

[Freeze and overlap audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-americas-oceania-l23-cartas-freeze.md) · [CHURRO-DS audit](l23-cartas-churro-audit.json).

### L36 — Turkish party yearbook printed for the Republic's fifteenth anniversary (1938)

Twenty-four pages of the *On Beşinci Yıl Kitabı* that the Republican People's Party
(Cümhuriyet Halk Partisi) issued for the fifteenth anniversary of the Turkish Republic
in October 1938. The pages are early Republican Latin-script Turkish in the spelling of the
1930s (*Cümhuriyet*), with circumflexes and much Ottoman vocabulary: the party's history,
programme and People's Houses, the courts, and the Turkish Language Society's
fieldwork and dictionaries. The World/Eras entry anchors the party's seat in Ankara;
the scan names no printer.
[Commons facsimile](https://commons.wikimedia.org/wiki/File:C.H.P._15._Y%C4%B1l_Kitab%C4%B1_(1938).pdf) ·
[Turkish Wikisource index](https://tr.wikisource.org/wiki/Dizin:C.H.P._15._Y%C4%B1l_Kitab%C4%B1_(1938).pdf) ·
[GeoNames](https://www.geonames.org/323786/ankara.html).

Each reference is the pinned Turkish Wikisource revision of its page.
Only pages whose current revision is validated (level 4) by a contributor
other than every contributor who marked it proofread (level 3) are
eligible. The builder renders the published markup mechanically: centred
headings, line and paragraph breaks, and, for a word broken across pages,
the part printed on the page. It drops the soft hyphens that mark line-end
hyphenation, running heads and folios. Pages with numbered lists, images,
tables, footnotes, other markup outside that set or fewer than 200
characters are excluded, never amended. Leaves 3–4, which reprint
Atatürk's 1933 Tenth Anniversary Speech, are excluded as a heavily mirrored
text. Of the 45 leaves at level 4, 24 qualify, and the draw takes all of
them, short of the standard forty. Each page's embedded 300 ppi bilevel
scan is decoded losslessly to PNG.

The facsimile is marked public domain on Commons; images are not
published. Turkish Wikisource text is CC BY-SA 4.0.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l36_chp_yearbook.py fetch /tmp/l36-api.json
python3 ArchiveProcessor/scripts/segbench/corpus/l36_chp_yearbook.py freeze \
  /path/to/chp1938.pdf /tmp/l36-api.json /tmp/w52-l36-stage
```

The fetch saves each listed page's revision history up to the draw cutoff; the manifest
records the revision used. [Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-asia-mena-l36-freeze.md).

### N24 — Burmese military verse narrative with editorial footnotes (c. 1961 edition of a 1769 text)

Forty pages of the *Nandisena pyo* (နန္ဒီသေနပျို့), a verse narrative on statecraft and
military organisation that the Konbaung court official Letwe Thondara (U Myat San) wrote in
1769 (Burmese Era 1131), in the edition prepared by Maung Thuta (Captain Ba Thaung) around
1961. Each page carries numbered verse paragraphs in Myanmar script, set in justified prose
lines with the pyo's internal `၊` and `။` marks, and a two-column block of the editor's
footnotes giving variant readings from another manuscript, marked `(မန်း)`. Burmese is new
to the benchmark. The World/Eras entry anchors Yangon; the photographed copy shows no imprint.
[Commons facsimile](https://commons.wikimedia.org/wiki/File:%E1%80%94%E1%80%94%E1%80%B9%E1%80%92%E1%80%AE%E1%80%9E%E1%80%B1%E1%80%94%E1%80%95%E1%80%BB%E1%80%AD%E1%80%AF%E1%80%B7.pdf) ·
[Burmese Wikisource index](https://my.wikisource.org/wiki/%E1%80%A1%E1%80%8A%E1%80%BD%E1%80%BE%E1%80%94%E1%80%BA%E1%80%B8:%E1%80%94%E1%80%94%E1%80%B9%E1%80%92%E1%80%AE%E1%80%9E%E1%80%B1%E1%80%94%E1%80%95%E1%80%BB%E1%80%AD%E1%80%AF%E1%80%B7.pdf) ·
[GeoNames](https://www.geonames.org/1298824/yangon.html).

Each reference is the pinned Burmese Wikisource revision of its page. Every eligible page is
proofread (level 3); none is validated (level 4). One contributor photographed the book,
uploaded it and transcribed and proofread every page between 2022 and 2025, so these
references have had one careful human pass and no second reader. The builder renders the
published markup mechanically: the verse paragraphs with their printed numbers, then the
footnotes in reference order, one per line. It drops running heads, folios, rules and the
footnote reference numbers. Pages with images, poems, block quotes, other markup outside
that set or fewer than 200 Burmese characters are excluded, never amended: the title page and
preface, an indented passage (leaf 8), a footnote with nested markup (leaf 31) and the last
page, which carries its own footnote list. The cover photograph has no text. Of the 50
proofread pages, 45 qualify, and the draw takes 40 spread evenly through the book.

The images are the contributor's phone photographs, about 470–550 pixels wide (roughly
45 ppi). They are legible but small, which makes this a hard, low-resolution capture. Each
photograph is copied byte for byte from its JPEG stream, and the one page stored
uncompressed (leaf 17) is written losslessly as PNG. The photographs are marked public domain
on Commons (PD-Myanmar); images are not published. Burmese Wikisource text is CC BY-SA 4.0.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n24_nandisena_pyo.py fetch /tmp/n24-api.json
python3 ArchiveProcessor/scripts/segbench/corpus/n24_nandisena_pyo.py freeze \
  /path/to/nandisena.pdf /tmp/n24-api.json /tmp/w52-n24-stage
```

Pinned CHURRO-DS (`cbeaba69`, 107 shards, 99,491 records, text and metadata columns): 48
languages and no Burmese record, 0 hits among 2,683 normalized 64-character passages, and no
Myanmar-script transcription beyond a single stray character in one Latin manuscript record.
The image-byte comparison was not run because the offline image inventory was unavailable;
with no Burmese record in the release, a match would need a mislabelled record.
[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-asia-mena-n24-burmese-freeze.md) · [CHURRO-DS audit](n24-nandisena-churro-audit.json).

### N54 — Jawi Malay volume on the customs of the Malay kings (Singapore, 1837)

Forty pages of a Jawi (Arabic-script Malay) volume titled *The customs of the Malay kings
especially concerning child birth* in the Wikimedia Commons and Malay Wikisource records. Commons
credits the text to Abdullah bin Abdul Kadir and dates the volume to 1837; the Malay Wikisource
index files it among manuscripts copied in Singapore. It is a continuous court narrative in a
careful calligraphic Jawi hand, with the page number written above the text block. Jawi is new to
the benchmark. The World/Eras entry anchors Singapore; the scan shows no imprint.
[Commons file](https://commons.wikimedia.org/wiki/File:The_customs_of_the_Malay_kings_especially_concerning_child_birth.pdf) ·
[Malay Wikisource index](https://ms.wikisource.org/wiki/Indeks:The_customs_of_the_Malay_kings_especially_concerning_child_birth.pdf) ·
[HathiTrust record](https://catalog.hathitrust.org/Record/002121448) ·
[GeoNames](https://www.geonames.org/1880252/republic-of-singapore.html).

Each reference is the pinned Malay Wikisource revision of its page, drawn only from pages at
Validated status (level 4). The page histories show revisions by at least two contributors on every
drawn page; the validators are Agus Damanik (18 pages), Hadithfajri (14), Hakimi97 (6) and Tofeiku (2).
The builder removes the page header, and the transcribers keep each page as one run of text, so the
reference has no line breaks. Pages with other markup, and the eleven pages that stop at Proofread
(level 3), are excluded, never amended; the draw takes 40 of the 69 eligible pages spread evenly
through the volume. The images are the Google scan rendered at 150 ppi from the PDF's
JPEG 2000 streams (1151 × 1561 pixels); they carry the digitiser's banner at the foot, and images
are not published. The text transcriptions are CC BY-SA 4.0; the 1837 scan is public domain.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n54_malay_customs_jawi.py fetch /tmp/n54-api.json
python3 ArchiveProcessor/scripts/segbench/corpus/n54_malay_customs_jawi.py freeze \
  /path/to/customs.pdf /tmp/n54-api.json /tmp/w52-n54-stage
```

Pinned CHURRO-DS (`cbeaba69`, 107 shards, 99,491 records, text and metadata columns): 48 languages, one Malay and 38 Indonesian records and no Jawi book of this kind; 0 hits among 2,833 normalized 64-character passages; 0 exact image matches among 99,177 unique image hashes; 0 perceptual matches against the 2,340 dev and test pages; no overlap among the 40 pages themselves. Eleven identifier hits are the common word "munshi" (scribe) in Hindi press pages and Muharaf Arabic letters, not this text.
[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-asia-mena-n54-jawi-freeze.md) · [CHURRO-DS audit](n54-malay-customs-churro-audit.json).

### N49 — Arabic linguistic lecture printed in Tunis (1931)

Twenty-two body pages (printed pages 3–24, leaves 7–28) of *Ḥayāt al-lugha
al-ʿArabiyya* (*The Life of the Arabic Language*), a lecture delivered by
Shaykh Aḥmad Bayram (former Shaykh al-Islām of Tunisia) at the Congress of
Arabic Language, Literature and Arts in Tunis in December 1931 and printed
as a standalone pamphlet by *al-Maṭbaʿa al-Tūnisiyya* (57 Rue Souk el-Blat,
Tunis). The pages carry Tunisian letterpress prose, quoted classical verse
in hemistich pairs, and a closing colophon by Aḥmad al-Qulaybī of the
newspaper *al-Zuhra*. The World/Eras entry uses the GeoNames city anchor.
[Commons facsimile](https://commons.wikimedia.org/wiki/File:%D8%AD%D9%8A%D8%A7%D8%A9_%D8%A7%D9%84%D9%84%D8%BA%D8%A9_%D8%A7%D9%84%D8%B9%D8%B1%D8%A8%D9%8A%D8%A9_-_%D8%A3%D8%AD%D9%85%D8%AF_%D8%A8%D9%8A%D8%B1%D9%85.pdf) ·
[Arabic Wikisource index](https://ar.wikisource.org/wiki/%D9%81%D9%87%D8%B1%D8%B3:%D8%AD%D9%8A%D8%A7%D8%A9_%D8%A7%D9%84%D9%84%D8%BA%D8%A9_%D8%A7%D9%84%D8%B9%D8%B1%D8%A8%D9%8A%D8%A9_-_%D8%A3%D8%AD%D9%85%D8%AF_%D8%A8%D9%8A%D8%B1%D9%85.pdf) ·
[GeoNames](https://www.geonames.org/2464470/tunis.html).

Each reference is the pinned Arabic Wikisource revision of its page
(transcribed and validated in December 2026). Only pages whose current
revision is validated (level 4) by a contributor other than every
contributor who signed off level 3 (proofread) are eligible. The builder
renders the published markup mechanically: centred headings, Basmala,
verse lines with the right hemistich first, diplomatic printed spellings
from `{{خطأ|printed|sic}}`, and line/paragraph breaks, while dropping
empty `<nowiki/>` markers, page numbers in parentheses, rules and
ornaments. Leaves 5 (title page with penciled library call number) and 6
(portrait plate) are excluded; all 22 body pages (leaves 7–28) qualify and
are taken in full, short of the standard forty. Each page's embedded RGB
JPEG is copied byte for byte.

The 1931 Tunis edition prints unhamzated initial alifs and occasional
undotted final yāʾ/alif maqṣūra; contributors preserved the printed
orthography diplomatically. The facsimile is marked public domain on
Commons; images are not published. Arabic Wikisource text is CC BY-SA 4.0.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n49_tunis_arabic_1931.py fetch /tmp/n49-revs.json
python3 ArchiveProcessor/scripts/segbench/corpus/n49_tunis_arabic_1931.py freeze \
  /path/to/hayat_al_lugha_1931.pdf /tmp/n49-revs.json /tmp/w52-n49-stage
```

The fetch saves each body page's revision history up to the draw cutoff; the manifest
records the revision used. [Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-africa-n49-tunis-freeze.md).

### N50 — Sahidic Coptic codex from the White Monastery (1002–1003)

Twenty-three handwritten parchment pages from Coptic Literary Manuscript
(CLM) 359, a two-column Sahidic Coptic codex from the White Monastery near
Sohag in Upper Egypt. Its colophon dates it to 1002–1003, and its leaves are
now dispersed across several libraries; these pages are the twelve leaves in
the Vatican Library's Borgia Coptic fragments (Borg.copt.109, cass. XXV
fasc. 120, folios 1r–3v, and cass. XXIX fasc. 159, folios 1r–9v). The
codex carries Coptic translations of Greek canonical and conciliar texts.
The World/Eras entry uses the GeoNames point for Sohag as a regional anchor
for the monastery.
[DigiVatLib, fasc. 120](https://digi.vatlib.it/view/MSS_Borg.copt.109.cass.XXV.fasc.120) ·
[DigiVatLib, fasc. 159](https://digi.vatlib.it/view/MSS_Borg.copt.109.cass.XXIX.fasc.159) ·
[SCAM dataset](https://huggingface.co/datasets/blowing-up-groundhogs/scam) ·
[SCAM paper](https://arxiv.org/abs/2606.15987) ·
[GeoNames](https://www.geonames.org/347796/sohag.html).

The references are the diplomatic line transcriptions published with the
SCAM dataset (Quattrini, Zaccagnino, Bianchi, Cascianelli and Cucchiara,
ICDAR 2026), made by an expert Coptologist in CVAT and released under
CC BY 4.0 at the pinned Hugging Face revision. The builder reads the
annotation XML's text lines in label order (left column, then right
column), keeps one reference line per manuscript line, and preserves the
scriptio continua, supralinear strokes, diaereses and raised points as
published. SCAM also publishes a page-level RTF transcription of each
page; a page is eligible only when the two releases agree letter for
letter once whitespace is ignored. Folio 5r of fasc. 159 fails that rule
and is excluded; the other 23 SCAM-A pages are taken in full, short of the
standard forty. The SCAM-B leaves in Naples have no public images and are
not used.

The images are the Vatican Library's IIIF full-size JPEGs, kept byte for
byte. SCAM annotated half-size copies, and the builder confirms each
image's size against the annotation. The images are copyright of the
Biblioteca Apostolica Vaticana and are not published. SCAM is a public HTR
training release: each manifest row records the page's SCAM
train/eval/test role, and models trained on SCAM are excluded from scoring
on N50.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n50_coptic_clm359.py fetch /tmp/n50-raw
python3 ArchiveProcessor/scripts/segbench/corpus/n50_coptic_clm359.py freeze /tmp/n50-raw /tmp/w52-n50-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-africa-n50-coptic-freeze.md).

### N51 — Cairo Geniza Judaeo-Arabic documentary manuscripts (11th–15th century)

Twenty-two handwritten documentary pages in Judaeo-Arabic (medieval Arabic
written in Hebrew script) from the Cairo Geniza deposit of the Ben Ezra
Synagogue in Fustat (Old Cairo), Egypt, preserved in the Taylor-Schechter,
Mosseri and Additional collections at Cambridge University Library (CUDL).
The draw comprises letters, legal deeds, legal queries and a merchant list
spanning the 11th through 15th centuries (explicitly dated items run from
1100 to 1482). The World/Eras entry uses the GeoNames point for Cairo as a
regional anchor for Fustat (Old Cairo).
[Princeton Geniza Project](https://geniza.princeton.edu/) ·
[PGP text archive](https://github.com/princetongenizalab/pgp-text) ·
[Cambridge Digital Library](https://cudl.lib.cam.ac.uk/collections/genizah/1) ·
[GeoNames](https://www.geonames.org/360630/cairo.html).

The references are published, peer-reviewed scholarly transcriptions
(S. D. Goitein, Moshe Gil, Mordechai Akiva Friedman, Eliyahu Ashtor and
Amir Ashur) mirrored in the Princeton Geniza Project (`pgp-text`, pinned
Git commit `89c72c65`, CC BY-NC 4.0) with explicit IIIF `data-canvas`
alignment to Cambridge CUDL manifests. A page is eligible only when its
shelfmark carries a single PGP document, its CUDL IIIF manifest has
exactly two canvases (`1r` and `1v`), its published transcription block
consists solely of `<ol><li>` diplomatic lines aligned to that canvas
with zero brackets, slashes, parentheses, ellipses or question marks,
zero cross-canvas side leakage, and at least 350 characters. All 22 pages
meeting those rules are taken in full, short of the standard forty.

The images are the Cambridge University Digital Library IIIF JPEGs
(`full/full/0/default.jpg`, served at CUDL's 2000 px cap), kept byte for
byte. The images are copyright of the Syndics of Cambridge University
Library (CC BY-NC 3.0) and are not published here. PGP is not an OCR/HTR
training release; Hebrew/Geniza-specialized HTR models trained on
Cambridge Cairo Geniza leaves (such as MiDRASH Geniza 01) should be
excluded on N51 unless shelfmark exclusion is verified.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n51_geniza_judaeo_arabic.py fetch /tmp/n51-raw
python3 ArchiveProcessor/scripts/segbench/corpus/n51_geniza_judaeo_arabic.py freeze /tmp/n51-raw /tmp/w52-n51-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-africa-n51-geniza-freeze.md).

## N52 — Utendi wa Jaʿfar (Swahili Ajami manuscript)

Forty handwritten pages of *Utendi wa Jaʿfar* (*The Ballad of Jaʿfar*,
Manuscript R), an undated Swahili-coast narrative religious ballad in
Arabic script (*Ajami*), copied in a lined red copybook received by Jan
Knappert before 1980 and edited by Kevin Donnelly and Sh. Yahya Ali Omar
(editorial work 1979–80, published 2015, GPL-3.0-or-later). The World/Eras
entry uses the GeoNames point for Mombasa, Kenya as a regional anchor for
the Swahili coast and Sh. Yahya Ali Omar’s Mombasa scholarly tradition.
[Edition page](https://kevindonnelly.org.uk/swahili/jaafari/) ·
[Manuscript R scans](https://kevindonnelly.org.uk/swahili/jaafari/JaafariR_ms.pdf) ·
[Verbatim CSV transcription](https://kevindonnelly.org.uk/swahili/jaafari/JaafariR.csv) ·
[GeoNames](https://www.geonames.org/186301/mombasa.html).

The reference text is 100% verbatim from the published Arabic-script
`arabic` column of `JaafariR.csv` (384 stanzas, 768 ruled lines; right
hemistich before left hemistich across the central gap, one line per
ruled manuscript line, NFC-normalized, omitting Jan Knappert’s red
marginal stanza numerals and tick marks). Because the published CSV
numbers stanzas but not manuscript page breaks, page-start alignment was
read from Jan Knappert’s red Western-Arabic marginal stanza numerals and
tick marks on the full-resolution `JaafariR_ms.pdf` scans under the
owner’s 2026-12-17 narrow exception (different script from the
Arabic-script Swahili text; all 71 text pages tile all 768 half-stanzas
with zero gaps and zero overlaps, 10–11 lines per page). Manuscript page
1 (un-transcribed Arabic *basmala* header) and page 71 (Arabic colophon
at foot) are excluded, and the draw selects 40 of the 69 pure Swahili
Ajami body pages evenly (`p002`–`p070`, 18,390 characters).

The images are the original 300-ppi embedded RGB JPEG streams extracted
byte for byte from `JaafariR_ms.pdf` (~1,900 × 2,400 px, never the
downsampled `_small` PDF).

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n52_swahili_jaafari.py fetch /tmp/n52-raw
python3 ArchiveProcessor/scripts/segbench/corpus/n52_swahili_jaafari.py freeze /tmp/n52-raw/JaafariR_ms.pdf /tmp/n52-raw/JaafariR.csv /tmp/w52-n52-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-africa-n52-jaafari-freeze.md).

## N41 — The History of the Land of Gondar (BnF Éthiopien 616, Amharic manuscript)

Forty handwritten folio sides of *The History of the Land of Gondar*
(*Tārika za-mǝdra Gondar*, Bibliothèque nationale de France, Éthiopien
616 / Griaule 308), a single-column Amharic parchment chronicle
completed in Gondar on 5 September 1932 by *ʾalaqā* Yohannes of Lǝdatā
(recorded in the Mission Dakar-Djibouti notebook 191), narrating the
history of Gondar from Emperor Fasiladas through Emperor Menelik II.
The World/Eras pin uses Gondar, Ethiopia (`precision: "provenance"`).
[BnF Gallica catalogue](https://gallica.bnf.fr/ark:/12148/btv1b53115216c) ·
[BnF OpenAPI IIIF v3 manifest](https://openapi.bnf.fr/iiif/presentation/v3/ark:/12148/btv1b53115216c/manifest.json) ·
[Beta maṣāḥǝft TEI edition](https://github.com/BetaMasaheft/Manuscripts/blob/8fdcf955f9ba4d0cabdf07c422c03ef34a9acbc0/ParisBNF/et/BNFet616.xml).

The reference text is Tier 1 (`external-human-verified`), extracted
verbatim from the Beta maṣāḥǝft scholarly TEI edition by Denis Nosnitsin
et al. (`CC BY-SA 4.0`, pinned commit `8fdcf955f9ba`), which aligns
every folio side via explicit `<pb n="…"/>` milestones matching the BnF
IIIF canvas labels. Folios with inline editorial tags or non-Ethiopic
markup, as well as the concluding regnal-year table (`94r`–`94v`), are
excluded; the draw selects 40 of the 126 pure narrative Amharic folio
sides evenly (`2r`–`93v`, 8,868 characters, NFC-normalized, flattening
line breaks and whitespace, omitting modern European corner foliation).

The images are full-resolution JPEGs fetched directly from BnF’s
official OpenAPI IIIF v3 endpoint (`default.jpg`, ~1,800 × 2,500 px).

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n41_amharic_gondar.py /tmp/n41-raw /tmp/w52-n41-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-africa-n41-gondar-freeze.md).

## L20 — Le Folk-lore de l’Île-Maurice (Charles Baissac, 1888, Mauritian Creole)

Twenty validated recto pages of *Le Folk-lore de l’Île-Maurice (Texte
créole et traduction française)* by Charles Baissac (1831–1892),
published in Paris by Maisonneuve et Ch. Leclerc in 1888 (*Les
Littératures populaires de toutes les nations*, vol. XXVII), with the
preface signed *Port-Louis, île Maurice, ancienne île de France, octobre
1887* (leaf 29, p. XIX). The World/Eras pin uses Port Louis, Mauritius
(`precision: "regional_anchor"`, GeoNames `934154`), matching the `L24`
(*Atipa*) and `E18` composition-and-community anchoring convention while
recording the Paris 1888 imprint.
[Wikimedia Commons DjVu](https://commons.wikimedia.org/wiki/File:Baissac_-_Le_Folk-lore_de_l%E2%80%99%C3%8Ele-Maurice,_1888.djvu) ·
[French Wikisource index](https://fr.wikisource.org/wiki/Livre:Baissac_-_Le_Folk-lore_de_l%E2%80%99%C3%8Ele-Maurice,_1888.djvu) ·
[Internet Archive source `lefolkloredell00baisuoft`](https://archive.org/details/lefolkloredell00baisuoft).

The reference text is Tier 1 (`external-human-verified`) under the
2026-12-17 Hybrid rule: all 20 odd-numbered (Mauritian Creole recto)
leaves in Part I (*Contes et Légendes*, leaves 33–419, excluding the
half-title on leaf 31 and the bilingual riddles and French song notes
from leaf 421 onward) validated at proofread quality 4 (`Validée`) on
French Wikisource by a second distinct contributor (`Newnewlaw` /
`Lorlam` / `Acélan` → `Sixdegrés` / `Khardan`). The draw comprises 5
full-page Mauritian Creole rectos (leaves 35–43, printed pp. 5–13) and
15 end-of-tale Creole rectos carrying a continued French editorial
footnote below the horizontal rule (13,702 reference characters total:
10,665 Mauritian Creole, 77.9%, and 3,022 French footnote characters,
22.1%, plus 15 separating spaces). `{{corr|printed|corrected}}` tags are
expanded to the literal printed form (e.g. `taeé`, `couteur`,
`recréaut`, `tonrnoi`); structural markup (`<section>`, `<ref follow>`,
`<poem>`, `{{Alinéa}}`, `{{bloc centré}}`, spacing templates) and outer
header/footer wrappers are stripped deterministically, while the inner
`<noinclude>` wrapper around visibly printed footnote text on leaf 45 is
unwrapped.

The images are rendered at native DjVu resolution (`1346 × 2258` px)
from the pinned 502-page Wikimedia Commons DjVu (Robarts Library,
University of Toronto copy; SHA-256
`1e350957faf923989c354c70b8de5322a225b73c855bd8e54075c6c8ebc92a52`).

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l20_baissac_mauritian_creole.py /tmp/baissac.djvu /tmp/revisions.json /tmp/w52-l20-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-africa-l20-baissac-freeze.md).

## L37 — Poèmes épars en malgache (Jean-Joseph Rabearivelo, 1925–1928, Malagasy)

Twenty complete single-page archival Malagasy leaves (19 faded/aged
1925–1928 typescripts and 1 cursive handwritten manuscript leaf, `p12` /
poem 20; 21,926 reference characters) from Jean-Joseph Rabearivelo’s
(1901–1937) *Poèmes épars en malgache*, preserved in the Rabearivelo
family’s *Malle de documents* in Antananarivo, Madagascar. The World/Eras
pin uses Antananarivo, Madagascar (`precision: "provenance"`, GeoNames
`1070940`).
[EMAN collection](https://eman-archives.org/francophone/collections/show/2) ·
[Pinned TEI-XML repository (`clement-plancq/rabearivelo`)](https://github.com/clement-plancq/rabearivelo/blob/d6602790a55fb024dbe3dc94538a51b15c66c0c3/poemes-epars-en-malgache.xml).

The reference text is Tier 1 (`external-human-verified`) under the
2026-12-17 Hybrid rule: a scholarly TEI-XML edition edited by Claire
Riffard (ITEM, UMR 8132 CNRS–ENS) and encoded and reviewed by Clément
Plancq (Lattice / Translitterae), published under CC BY-SA 4.0. All 20
leaves were visually inspected to confirm 1-to-1 full-page alignment
between each EMAN scan and its TEI `<div type="mg">` text (two-poem
leaves `p03`, `p06`, and `p11` concatenate their two poems in
top-to-bottom visual order on the leaf; editorial `Sans titre`
placeholders are omitted). Excludes poem 4 (two-page printed spread),
poem 22 (four-column printed newspaper page), poem 3’s crossed-out draft
(using the clean typescript witness shared with poem 17 on `p11`), poem
19 (partial multi-poem witness leaf), and poem 31 (French translation).

Images are the original full-resolution RGB JPEGs (~1,900 × 2,500 px)
fetched byte-for-byte from EMAN (`publish_image: false`; kept locally
for scholarly evaluation only).

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l37_rabearivelo_malagasy.py /tmp/w52-l37-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-africa-l37-rabearivelo-freeze.md).

## N53 — Maghrebi Arabic historical manuscripts from TariMa (BULAC, 19th century)

Twenty full pages from five nineteenth-century Maghrebi Arabic historical
manuscripts held at the BULAC library in Paris: *Tuḥfat al-ikhwān* on the
sharifs of Wazzan (MS.ARA.410), a collection of Tunisian and Libyan
histories (MS.ARA.427), an anonymous history of Tunisia to 1807 copied in
1890 (MS.ARA.436C), the autobiography of Muḥammad Abū Raʾs al-Nāṣirī,
*Fatḥ al-ilāh wa-minnatuh*, copied in 1864 (MS.ARA.453), and a political
history of Ṣāliḥ Bey of Constantine (MS.ARA.794). These are all 22 BULAC
manuscript pages in the TariMa ground truth except two MS.ARA.453 pages
that fail the builder's main-text checks. The World/Eras pin uses Tunis
as a regional anchor (`precision: "regional_anchor"`).
[BULAC BiNA](https://bina.bulac.fr/s/bina/ark:/73193/bb8hbx) ·
[TariMa PAGE XML](https://github.com/calfa-co/tarima/tree/b2ba9b4760b01e753888ec70b65ffa90928ef40d/page/mss) ·
[RASAM 2 paper (CHR 2024)](https://enc.hal.science/hal-04722622).

The reference text is Tier 1 (`external-human-verified`): the TariMa
project's published PAGE XML (CNRS, BULAC, IREMAM, MMSH and Calfa,
supervised by Antoine Perrier; Apache-2.0, pinned commit `b2ba9b47`),
transcribed under the RASAM guidelines and published with the
peer-reviewed RASAM 2 dataset paper. The builder joins the `MainZone`
lines top to bottom by baseline and NFC-normalizes them (25,315
characters). TariMa keeps misspellings, drops vocalization and leaves
margins untranscribed. The images are 1,800-pixel-wide JPEGs from BULAC's
IIIF server, checked against each PAGE XML's aspect ratio.

CHURRO-DS takes TariMa as an upstream source, so `CHURRO-3B`, the
BULAC/Calfa kraken Maghrebi models (Zenodo `7810571`), RASAM 2-trained
models and Calfa Vision models are excluded from scoring on this stratum.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n53_tarima_bulac.py download /tmp/n53-raw
python3 ArchiveProcessor/scripts/segbench/corpus/n53_tarima_bulac.py stage /tmp/n53-raw /tmp/w52-n53-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261217-W52.bench-expand-strata-africa-north-sahel-n53-tarima-freeze.md).

## N55 — Frankfurt am Main Jewish community pinkas (The Pinkas Dataset, 1640–1675)

Twenty-two full pages from the seventeenth-century Ashkenazi Jewish community
minute book (*pinkas*) of Frankfurt am Main (*q"q Vrankburt*), containing
communal enactments, elections, burial-society (*Chevra Kadisha*) minutes,
and administrative records dated 1640–1675 in semi-cursive and cursive Hebrew
script (with early modern Western Yiddish legal and communal phrasing) by
multiple non-professional hands. These are all 22 completely transcribed pages
out of 30 in *The Pinkas Dataset* (B. Kurar Barakat, I. Rabaev, and J. El-Sana,
ICDAR 2019, pp. 732–737), excluding 4 empty/near-empty pages (`Page 107_2`,
`Page 114_1`, `Page 115_2`, `Page 116_1`), 1 page with a corrupted merged line
(`Page 127_1`), and 3 pages with untranscribed empty `TextLine` elements
(`Page 113_1`, `Page 121_2`, `Page 130_2`). Tagged `"track": "depth"` for
Track 2 (`W52.bench-expand-depth`).
[Zenodo deposit (3569694)](https://zenodo.org/records/3569694) ·
[DOI `10.1109/ICDAR.2019.00122_dataset`](https://doi.org/10.1109/ICDAR.2019.00122_dataset) ·
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The reference text is Tier 1 (`external-human-verified`): expert historical
Hebrew manuscript transcriptions published in PAGE XML alongside the
peer-reviewed ICDAR 2019 dataset paper (`pinkas_dataset.zip`, MD5
`802f14fbdb400efab9cb0808c3620be8`, SHA-256
`40857c02c106dcd0e7d7467977c44373dad77a8b680557fbd6f3e560cc42ee6d`). The
builder orders `TextRegion` elements top to bottom by minimum Y and `TextLine`
elements top to bottom by mean Y, then NFC-normalizes the joined lines without
altering any text (59,029 characters across 22 pages). Images are the original
full-color JPEGs (2,492 × 3,976 or 2,732 × 3,976) checked against each PAGE
XML's dimensions.

CHURRO-DS includes `pinkas` as an upstream source (26 rows across dev, test,
and 1 train page), so `CHURRO-3B` and any CHURRO-DS-trained or Pinkas-trained
specialist models are excluded from scoring on `N55`.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n55_pinkas_hebrew.py \
  /path/to/pinkas_dataset.zip /tmp/w52-n55-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-n55-pinkas-hebrew-freeze.md).

## N56 — Norwegian handwritten letters and diaries (NorHand v3 test split, 1830–1940)

Forty full pages of handwritten Norwegian letters and diary entries dated
1830–1940 from the National Library of Norway's Digimanus collection, drawn
from the official test split of *NorHand v3* (Y. Beyer and P. E. Solberg,
National Library of Norway; curated by S. Tarride, Teklia; CC BY 4.0). Each
test page is by a different writer, so the draw holds forty hands (Danish-Norwegian
and Riksmål orthography, pencil and ink, mostly personal correspondence). The
split holds 81 pages; 52 meet the fixed completeness rule (every line
transcribed, at least 15 lines and 400 characters, no line over 200
characters, dated), after setting aside three pages whose Digimanus identifier
also appears as a CHURRO-DS training row. The forty pages are then taken at
evenly spaced ranks of the date-sorted list (a deterministic draw with no
text selection). Tagged `"track": "depth"` for Track 2
(`W52.bench-expand-depth`).
[Zenodo deposit (10255840)](https://zenodo.org/records/10255840) ·
[DOI `10.5281/zenodo.10255840`](https://doi.org/10.5281/zenodo.10255840) ·
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The reference text is Tier 1 (`external-human-verified`): manual transcriptions
published as PAGE XML with Transkribus ground-truth status (`GT`, one page
`FINAL`) alongside the peer-reviewed NorHand dataset paper (M. Maarand et al.,
*A Comprehensive Comparison of Open-Source Libraries for Handwritten Text
Recognition in Norwegian*, DAS 2022). The builder orders `TextRegion`
elements top to bottom by minimum Y and `TextLine` elements top to bottom by
mean Y, then NFC-normalizes the joined lines without altering any text
(31,792 characters across 40 pages). Pages are the original JPEGs, sizes
matched to each PAGE XML.

CHURRO-DS includes `norhand` as an upstream source, so `CHURRO-3B` and any
CHURRO-DS-trained or NorHand-trained specialist models are excluded from
scoring on `N56`. The pinned CHURRO-DS audit found no passage, image-byte or
intra-draw match; its dev/test perceptual step could not run (the archive
volume was offline), so the identifier check stands in for it.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n56_norhand_norwegian.py \
  /path/to/norhand_v3/test /tmp/w52-n56-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-n56-norhand-norwegian-freeze.md).

## E19 — French handwritten WWI soldiers' wills (`CREMMA-AN-TestamentDePoilus` batch-2, 1898–1918)

Forty full pages (one clean page per distinct soldier's will, 40 unique
writers; 23,840 characters) from batch-2 of
[`HTR-United/CREMMA-AN-TestamentsDePoilus`](https://github.com/HTR-United/CREMMA-AN-TestamentsDePoilus)
(Archives nationales / ALMAnaCH Inria Paris / Centre Jean Mabillon;
Chagué, Clérice, Mazoue & Van Kote;
[DOI `10.5281/zenodo.10177106`](https://doi.org/10.5281/zenodo.10177106) ·
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)).
Draw: 43 of 62 unique wills in `batch-2` meet a fixed completeness rule
(>=12 lines, >=300 chars, <=200 chars/line, no empty lines); the 40 are
evenly spaced ranks sorted by will ID. Tagged `"track": "depth"` for Track 2
(`W52.bench-expand-depth`).

The reference text is Tier 1 (`external-human-verified`): edited human
transcriptions from the Archives nationales *Testaments de Poilus* project
with named quality-control editors in `htr-united.yml`. The builder orders
`TextBlock` elements top to bottom (tie-breaking left to right) and `TextLine`
elements top to bottom by `VPOS`, then NFC-normalizes the joined lines
without altering any text. Pages are the original JPEGs, sizes matched to
each ALTO v4 XML.

CHURRO-DS includes `cremma-testament` (187 `train` rows, 0 `dev`/`test`),
so `CHURRO-3B` and any CHURRO-DS-trained or CREMMA-Testaments-trained
specialist models are excluded from scoring on `E19`. The pinned CHURRO-DS
audit (`e19-cremma-testaments-churro-audit.json`) found 40 `image_sha256`
train matches (from the upstream inclusion) and 0 intra-draw or manifest
duplicates.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/e19_cremma_testaments.py \
  /path/to/batch-2-xmls ~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-depth-e19-cremma-testaments
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-e19-cremma-testaments-freeze.md).

## N57 — Zenon Archive Greek documentary papyri (D-Scribes, 3rd century BCE)

Twenty-one Ptolemaic Greek documentary papyri from the Zenon archive
(Philadelphia, Fayum, Egypt; 3rd century BCE, c. 260–240 BCE) — private
letters, accounts, memoranda, and petitions — drawn from the D-Scribes
*Ground-Truthed Data Set of Zenon Papyri for Handwritten Text Recognition*
(Isabelle Marthot-Santaniello and Tobias Hodel, Universities of Basel and Bern;
CC BY 4.0). Of the 27 JPG+PageXML pairs in the deposit (5 additional JPGs have
no XML), the builder deterministically selects all 21 papyri that meet the
80-character floor and contain no Private Use Area (Unicode category `Co`)
numeral glyphs, excluding 2 short fragments (`P.Cair.Zen.III.59411` at 51 chars
and `P.Cair.Zen.III.59420` at 35 chars) and 4 papyri with PUA numeral signs
(`P.Cair.Zen.II.59263r`, `III.59377`, `III.59418`, `III.59433`). This is the
benchmark's first `Pre-0 BCE` (`pre0`) stratum, tagged `"track": "breadth"`
(`W52.bench-expand-strata-africa-north-sahel`).
[Zenodo deposit (6565706)](https://zenodo.org/records/6565706) ·
[DOI `10.5281/zenodo.6565706`](https://doi.org/10.5281/zenodo.6565706) ·
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The reference text is Tier 1 (`external-human-verified`): manual diplomatic
transcriptions by papyrologists published as Transkribus PAGE XML in
original-script Greek Unicode (no transliteration, preserving *scriptio
continua* and lunate sigma `ϲ`, without editorial restorations). The builder
verifies every JPG and XML against its pinned Zenodo MD5, reads regions in
PAGE XML `ReadingOrder` and lines top to bottom, deterministically collapses
per-line multi-space lacuna runs to single spaces, and NFC-normalizes the
joined lines without altering any text (4,941 characters across 258 lines on
21 papyri). Images are the original deposit JPEGs, dimensions matched to each
PAGE XML.

CHURRO-DS includes `papyri` as an upstream source (all 21 papyri appear in
CHURRO-DS: 12 train, 3 dev, 6 test), so `CHURRO-3B` and any CHURRO-DS-trained
or D-Scribes Zenon-trained specialist models are excluded from scoring on
`N57`. The pinned CHURRO-DS audit confirmed zero manifest duplicates and zero
intra-draw perceptual duplicates (210 pairs); dev/test perceptual comparison
was skipped because the archive volume was offline, and membership is already
established by identifier and passage hits.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n57_zenon_papyri.py \
  /path/to/zenodo-6565706 /tmp/w52-n57-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-africa-north-sahel-n57-zenon-freeze.md).

## L38 — Czech WWII & postwar archival typescripts (EHRI Multilingual Dataset, 1938–1946)

Forty full single-page Czech archival typescripts (17 pages from March 1938
*BeGrenzte Flucht* Czechoslovak police and border telex reports on the Austrian
refugee crisis, and 23 pages from 1945–1946 *Early Holocaust Testimony*
protocols from the Documentation Action at the Jewish Museum in Prague) drawn
from the `data/czech` sub-corpus of the EHRI Multilingual Dataset
(European Holocaust Research Infrastructure; Floriane Chiffoleau, Michal
Frankl, Magdalena Sedlická, Daniela Bartáková et al.; CC BY 4.0). Of the 46
Czech pages in the repository, 45 meet a fixed completeness rule (`>=12` lines,
`>=500` chars, `<=140` chars/line, zero empty lines; excluding only the 8-line
trailing page `EHRI-ET-JMP001_03.xml`), and the builder deterministically picks
40 evenly spaced ranks sorted by filename. This is the benchmark's first Czech
stratum, tagged `"track": "depth"` (`W52.bench-expand-depth`).
[GitHub repository](https://github.com/FloChiff/ehri-dataset) ·
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The reference text is Tier 1 (`external-human-verified`): edited human
transcriptions from EHRI Online Editions with 19 named institutional scholars
and archivists in `htr-united.yml`, published as ALTO v4 XML. The builder
reads `TextLine`s top to bottom (tie-breaking left to right) and NFC-normalizes
the joined lines without altering any text (91,064 characters across 1,506
lines on 40 pages). Original Czech diacritics, punctuation, and literal
typewriter `xxxx` overstrikes are preserved as typed; marginal handwritten
additions and crossed-out line ends are excluded per EHRI guidelines. Images
are the original repository JPEGs, dimensions matched to each ALTO XML.

Not a CHURRO-DS upstream corpus: the pinned CHURRO-DS `cbeaba69` audit (all 107
shards, 99,491 rows) confirmed 0 passage hits (3,584 48-char anchors), 0 image
SHA-256 hits, 0 intra-draw perceptual matches (780 pairs), 0 manifest
duplicates, and 0 heldout dev/test perceptual matches (93,600 pairs). Exclude
the EHRI Kraken models trained on this repository (`czech_nfd_9668.mlmodel`,
`ehri_nfd_9720.mlmodel`) and any other EHRI-dataset-trained model from scoring
on `L38`.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l38_ehri_czech_typescripts.py \
  /path/to/ehri-czech-xml /tmp/w52-l38-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-l38-ehri-czech-freeze.md).

## L39 — Hungarian postwar archival typescripts (EHRI Multilingual Dataset, 1945–1946)

Thirty full single-page Hungarian typewritten survivor-testimony protocols
(*DEGOB*, 1945–1946, from the *Early Holocaust Testimony* collection held at the
Hungarian Jewish Archives in Budapest; ten protocols of two to four pages each)
drawn from the `data/hungarian` sub-corpus of the EHRI Multilingual Dataset
(European Holocaust Research Infrastructure; Floriane Chiffoleau, Michal
Frankl, Magdalena Sedlická, Daniela Bartáková et al.; CC BY 4.0). All 30 pages in
the repository meet a fixed completeness rule (`>=12` lines, `>=500` chars,
`<=140` chars/line, zero empty lines), so the builder freezes every page. This
is the benchmark's first Hungarian stratum, tagged `"track": "depth"`
(`W52.bench-expand-depth`). Thirty pages is above the 20-page floor and is the
whole published sub-corpus.
[GitHub repository](https://github.com/FloChiff/ehri-dataset) ·
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The reference text is Tier 1 (`external-human-verified`): edited human
transcriptions from EHRI Online Editions with named institutional scholars and
archivists in `htr-united.yml`, published as ALTO v4 XML. The builder reads
`TextLine`s top to bottom (tie-breaking left to right) and NFC-normalizes the
joined lines without altering any text (74,557 characters on 30 pages). Original
Hungarian orthography, including double-acute ő and ű, is preserved as
transcribed; marginal handwritten additions and struck-out text are excluded per
EHRI guidelines. Images are the original repository JPEGs, dimensions matched
to each ALTO XML.

Not a CHURRO-DS upstream corpus; the pinned CHURRO-DS `cbeaba69` audit record is
`l39-ehri-hungarian-churro-audit.json`. Exclude the EHRI Kraken models trained
on this repository and any other EHRI-dataset-trained model from scoring on
`L39`.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l39_ehri_hungarian_typescripts.py \
  /path/to/ehri-hungarian-xml /tmp/w52-l39-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-l39-ehri-hungarian-freeze.md).

## N58 — 9th–10th century CE Caroline Minuscule Latin manuscripts (CMM)

Forty single-page, non-scriptural Latin parchment manuscript pages (1,189 lines,
48,275 characters, draw digest
`f08b58da1146c9590bb4e483eb51bb84e7040d66d50019664469bb5ba4939f1e`), the
benchmark's first `0–1000 CE` (`0_1000`) stratum, tagged `"track": "breadth"`.
PAGE XML ground truth comes verbatim from *The Caroline Minuscule Model (CMM)*
([Zenodo 16613534](https://zenodo.org/records/16613534),
DOI `10.5281/zenodo.16613534`, CC BY 4.0) by Tim Geelhaar and Leon Pürstinger,
paired with full-resolution institutional IIIF scans from Bayerische
Staatsbibliothek (Munich) and e-codices / Stiftsbibliothek St. Gallen:

- 10 pp `BSB Clm 6417` (*Eutyches: Ars de Verbo*, c. 900 CE, grammar)
- 9 pp `BSB Clm 19437` (*Alcuin: Dialogus de dialectica*, 10th c. CE, logic; excludes `00062` with PUA `U+F1F0`)
- 10 pp `Cod. Sang. 614` (*Ratpert: Casus Sancti Galli*, 9th/10th c. CE, history; excludes `078` title page)
- 11 pp `Cod. Sang. 231` (*Isidore: Etymologiae*, 9th c. CE, encyclopedia; XML `00006`–`00016` → `jp2` `004`–`014`)

Text follows the published *CMM Transcription Guidelines 2025* (original Latin
orthography, expanded abbreviations, `U+2027` punctus elevatus, `U+00AC`
end-of-line hyphenation mark; interlinear glosses, marginalia, and later hands
excluded). Deterministic extraction in PAGE XML `ReadingOrder`, per-line
whitespace collapsed, NFC-normalized; 0 PUA glyphs and 0 inline editorial tags.
Pinned CHURRO-DS `cbeaba69` audit (`n58-cmm-churro-audit.json`): 0 exact image
SHA-256 hits (0/99,491), 0 manifest duplicates, 0/780 intra-draw matches;
CHURRO-DS holds 1 other folio of `Clm 6417` (`caroline/bsb00065409_0035`) and
other Eutyches witnesses (14 normalized passage hits). Exclude Transkribus CMM,
`CHURRO-3B`, and any CHURRO-DS- or CMM-trained model from scoring on `N58`.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n58_cmm_caroline.py \
  /path/to/CMM_Dataset.zip /path/to/iiif-images /tmp/w52-n58-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-ancient-n58-cmm-freeze.md).
## L40 — Danish WWII diplomatic archival typescripts (EHRI Multilingual Dataset, 1941–1944)

Thirty-two full single-page Danish typewritten diplomatic reports and despatches
(1941–1944, from the *Diplomatic Reports* collection held at the Danish National
Archives / *Rigsarkivet* in Copenhagen; ten dated reports from 1941-01-27 to
1944-04-19) drawn from the `data/danish` sub-corpus of the EHRI Multilingual
Dataset (European Holocaust Research Infrastructure; Floriane Chiffoleau, Michal
Frankl, Magdalena Sedlická, Daniela Bartáková et al.; CC BY 4.0). Thirty-two of
36 pages meet a fixed completeness rule (`>=12` lines, `>=500` chars,
`<=140` chars/line, zero empty lines); the four skipped pages are short trailing
or signature pages (3–11 lines, 127–494 chars). This is the benchmark's first
20th-century Danish stratum (complementing the 1692–1720 parish register `L15`),
tagged `"track": "depth"` (`W52.bench-expand-depth`). Thirty-two pages is above
the 20-page floor.
[GitHub repository](https://github.com/FloChiff/ehri-dataset) ·
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The reference text is Tier 1 (`external-human-verified`): edited human
transcriptions from EHRI Online Editions with named institutional scholars and
archivists in `htr-united.yml`, published as ALTO v4 XML. The builder reads
`TextLine`s top to bottom (tie-breaking left to right) and NFC-normalizes the
joined lines without altering any text (49,518 characters across 976 lines on
32 pages). Original pre-1948 Danish orthography (including capitalised nouns,
`aa`, `æ`/`ø`, journal numbers, and `§` notation) is preserved as transcribed;
marginal handwritten additions and struck-out text are excluded per EHRI
guidelines. Images are the original repository JPEGs, dimensions matched to each
ALTO XML.

Not a CHURRO-DS upstream corpus; the pinned CHURRO-DS `cbeaba69` audit record is
`l40-ehri-danish-churro-audit.json` (0 passage hits, 0 image SHA-256 hits, 0
intra-draw perceptual matches, 0 manifest duplicates, 0 heldout dev/test
perceptual matches across 74,880 pairs). Exclude the EHRI Kraken models trained
on this repository (`danish_nfd_9783.mlmodel`, `ehri_nfd_9720.mlmodel`) and any
other EHRI-dataset-trained model from scoring on `L40`.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l40_ehri_danish_typescripts.py \
  /path/to/ehri-danish-xml /tmp/w52-l40-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-l40-ehri-danish-freeze.md).

### L41 — NSW Aboriginal dialects vocabulary (ca. 1908, Sydney)

Forty handwritten vocabulary leaves from *Vocabulary of New South Wales
Aboriginal Dialects*, Box 01 Volume 1 (*Indigenous Australian to English, A–CH*,
ca. 1908; call number MLMSS 5677), compiled at the Mitchell Library, State
Library of New South Wales, by Ida Leeson and Mitchell Library staff from word
lists in *Science of Man* and L. E. Threlkeld’s Awabakal vocabulary. Each leaf
consists of handwritten paper slips pasted onto numbered notebook pages, pairing
headwords from New South Wales Aboriginal languages and dialects (including
Wiradjuri, Kamilaroi, Wailwan, Ngeumba, Wongarbon, Kittabool, Minyung,
Bundjalung, and Awabakal, keyed by dialect number) with English glosses.
[Catalogue record](https://collection.sl.nsw.gov.au/search?search=1001172&scopes=cep) ·
[FromThePage work](https://fromthepage.com/statelibrarynsw/vocabulary-of-new-south-wales-aboriginal-dialects/box-01-volume-1-indigenous-australian-to-english-a-ch-ca-1908-note-from-ida-leeson-17-may-1933).

The reference text is Tier 1 (`external-human-verified`): all 40 pages are
marked `Status: Complete` by the State Library of New South Wales on
FromThePage and list two to four individual human contributors (in addition to
the institutional account) in their published IIIF transcription annotations.
Pages carrying bracketed editorial notes were excluded so every reference
reflects the published line-by-line transcription (13,153 characters across 40
pages; HTML markup consists solely of `<p>` and `<br>` tags). Images are
1600px-wide IIIF JPEGs fetched directly from `iiif.sl.nsw.gov.au`.

Not a CHURRO-DS upstream corpus; the pinned CHURRO-DS `cbeaba69` audit record is
`l41-nsw-aboriginal-vocab-churro-audit.json` (zero passage hits, zero image
SHA-256 hits, zero heldout perceptual matches, zero manifest duplicates).

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l41_nsw_aboriginal_vocab.py \
  ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl \
  /tmp/w52-l41-restore
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-oceania-pacific-l41-nsw-vocab-freeze.md).
## N59 — Medieval Egyptian Arabic-script documentary leaves (Cairo Geniza, CUDL / Princeton Geniza Project, 1012–1259)

Twenty-one single-document, two-canvas (`1r`/`1v`) medieval Egyptian Arabic-script
documentary leaves (12 Fatimid/Ayyubid state documents, 3 legal deeds, and 6 letters;
252 lines, 9,597 characters, draw digest
`6d62c5e095eef158f33765eca81f1c0edf80d8cba7be3b89ca64222dc47a5f0a`) from the Cairo
Geniza at Cambridge University Library (CUDL IIIF, server max 2000 px), paired with
pinned published scholarly diplomatic editions in
[`princetongenizalab/pgp-text`](https://github.com/princetongenizalab/pgp-text/tree/89c72c6537125c6ee46824684781b9fae106c50f)
(Geoffrey Khan, Sabih Aodeh, Oded Zinger, Yusuf Umrethwala, and Alan Elbaum; metadata
revision `dd7c398ad6a26e21f4ac28b332fc5d9ea8a61f9e`). All 21 leaves are disjoint from
`N51` (Judaeo-Arabic, Hebrew script). Images are copyright Syndics of Cambridge
University Library (`CC BY-NC 3.0`; `publish_image: false`); transcriptions are from
the Princeton Geniza Project (`CC BY-NC 4.0`).

Each kept canvas contains pure `<ol><li>` diplomatic Arabic-script lines with zero
editorial brackets, slashes, parentheses, braces, angle brackets, ellipses, question
marks, Hebrew characters, or PUA code points, `>= 7` lines, `>= 250` characters, Arabic
script ratio `>= 0.88`, no `<p>` inside the canvas block, and no cross-canvas side
leakage. Mechanical NFC normalization and whitespace collapsing only; zero scan-based
edits.

Not a CHURRO-DS upstream corpus; the pinned CHURRO-DS `cbeaba69` streaming audit record
is [`n59-geniza-arabic-churro-audit.json`](n59-geniza-arabic-churro-audit.json) (107
shards, 99,491 records: 0 metadata ID hits, 0/338 passage hits, 0/99,491 image SHA-256
hits, 0/210 intra-draw matches, 0 manifest duplicates, 0/49,140 heldout dev/test
perceptual matches; the single `text_identifier_samples` match is an unrelated
`castilian/partidas` record). Exclude Arabic/Geniza-specialized HTR models trained on
Cambridge Cairo Geniza leaves unless shelfmark exclusion is verified.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n59_geniza_arabic.py fetch --raw /tmp/n59-raw
python3 ArchiveProcessor/scripts/segbench/corpus/n59_geniza_arabic.py freeze --raw /tmp/n59-raw --stage /tmp/n59-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-africa-north-sahel-n59-geniza-arabic-freeze.md).

## N60 — Ukrainian archival pen-and-ink and mixed documents (ЦДАВО, 1919–1935)

Twenty-one clean archival Ukrainian pages (17,809 characters, draw digest
`0fe00389ab4d3a7b438eb9845fe07e5e7b87c82c7c15ec11cb6e069cd5efd05a`), the
benchmark's first Ukrainian stratum, tagged `"track": "breadth"`. Drawn from the
official **RUKOPYS v3.0** test split
([UkrainianCatholicUniversity/rukopys](https://huggingface.co/datasets/UkrainianCatholicUniversity/rukopys),
CC BY 4.0; Ukrainian Catholic University, re-annotated 2026-11-21) covering the
Central State Archive of Supreme Bodies of Power and Government of Ukraine
(ЦДАВО, Kyiv; includes Ukrainian émigré correspondence and institutional notices
from Prague and Berlin):

- 10 pure handwritten pen-and-ink archival pages (17–31 handwritten lines, 0 printed lines)
- 9 mixed archival typed/printed and handwritten pages (10–58 lines)
- 2 archival printed/typewritten pages (15–51 lines)

Selection rule (fixed, non-text): every `source == "archive"` record in
`test/metadata.jsonl` (sha256
`05b9d8658a8d382b8af2f6b0621f72af4a63cb38c0d74092df6a6031a44d0147`) with no
illegible region or `[illegible]` token, no `table`/`formula`/`graph` region, no
strikethrough (`~~`) marker, no empty text region, ≥8 text lines, and ≥250
characters (21/51 archive pages qualify). Text regions (`handwritten`, `printed`,
`annotation`) are ordered by `(center_y // 15, center_x)` per the official
RUKOPYS v3.0 evaluation rule, NFC-normalized with zero edits; three German words
on the 1926 Berlin invitation line 34 carry Cyrillic-in-Latin homoglyphs in the
published reference (`Ukrаіnіsсhеs Wіssеnsсhаftlісhеs Instіtut.`), preserved
verbatim and documented as a minor caveat. The `silver` split is auto-annotated
(Gemini-assisted) and is never used.

Pinned CHURRO-DS `cbeaba69` audit (`n60-rukopys-ukrainian-churro-audit.json`):
0 Ukrainian records in CHURRO-DS, 0 metadata identifier hits, 0 text identifier
hits, 0/854 passage hits (NFKD alnum-folded 32-char anchors, stride 16),
0/99,491 exact image SHA-256 hits, 0/210 intra-draw matches, and 0 manifest
duplicates. (Heldout dev/test perceptual check skipped via
`--skip-heldout-perceptual` because plain `python3` lacks `pyarrow`.) Exclude
any model trained on RUKOPYS (e.g. `Hukyl/parseq-b-rukopys`,
`cyrillic-trocr/trocr-ukrainian-handwritten`, or Kaggle Handwritten-to-Data
submissions) from scoring on `N60`.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n60_rukopys_ukrainian.py \
  /path/to/test/metadata.jsonl /path/to/test/images /tmp/w52-n60-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-europe-diaspora-n60-rukopys-ukrainian-freeze.md).
## E20 — German WWII & postwar archival typescripts (EHRI Multilingual Dataset, 1938–1946)

Forty full single-page German archival typescripts (1938–1946, nine documents
spanning *BeGrenzte Flucht* border/security reports, *Die Nisko-Deportationen*
deportation reports, and *Early Holocaust Testimony* eyewitness accounts held at
the Austrian State Archives, IKG Vienna, the Jewish Museum in Prague, and the
Wiener Holocaust Library in London) drawn from the `data/german` sub-corpus of
the EHRI Multilingual Dataset (European Holocaust Research Infrastructure;
Floriane Chiffoleau, Michal Frankl, Wolfgang Schellenbacher, Magdalena Sedlická,
Christine Schmidt, Daniela Bartáková et al.; CC BY 4.0). Of 56 pages in the
repository, 41 meet a fixed completeness and script-purity rule (`>=12` lines,
`>=500` chars, `<=140` chars/line, zero empty lines, pure Latin alphabetic
characters — skipping two short trailing pages and 13 pages whose XML carries
Cyrillic homoglyphs `Ӓ`/`ӓ`/`ӧ` in place of Latin `Ä`/`ä`/`ö`); forty pages are
drawn evenly across the 41 qualifying pages. This is the benchmark's first
20th-century German typescript stratum (complementing `L6` Kurrent handwriting,
`L8` Fraktur early print, and `E5` Antiqua book print), tagged `"track": "depth"`
(`W52.bench-expand-depth`).
[GitHub repository](https://github.com/FloChiff/ehri-dataset) ·
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

The reference text is Tier 1 (`external-human-verified`): edited human
transcriptions from EHRI Online Editions with named institutional scholars and
archivists in `htr-united.yml`, published as ALTO v4 XML. The builder reads
`TextLine`s top to bottom (tie-breaking left to right) and NFC-normalizes the
joined lines without altering any text (96,878 characters across 1,591 lines on
40 pages). Original German orthography (including `ß`, umlauts, typewriter
digraphs `ae`/`oe`/`ue`, and spaced emphasis) is preserved as transcribed;
marginal handwritten additions and struck-out text are excluded per EHRI
guidelines. Images are the original repository JPEGs, dimensions matched to each
ALTO XML.

Not a CHURRO-DS upstream corpus; the pinned CHURRO-DS `cbeaba69` audit record is
`e20-ehri-german-churro-audit.json` (0 passage hits, 0 image SHA-256 hits, 0
intra-draw perceptual matches, 0 manifest duplicates, 0 heldout dev/test
perceptual matches across 93,600 pairs). Exclude the EHRI Kraken models trained
on this repository (`german_nfd_9791.mlmodel`, `ehri_nfd_9720.mlmodel`) and any
other EHRI-dataset-trained model from scoring on `E20`.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/e20_ehri_german_typescripts.py \
  /path/to/ehri-german-xml /tmp/w52-e20-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-e20-ehri-german-freeze.md).

### L42 — Handwritten Dutch Caribbean archival manuscripts (Curaçao, Bonaire, Aruba, St. Eustatius, St. Maarten, Saba, 1755–1845)

Thirty-two archival pages (62,786 reference characters) from four Nationaal
Archief Dutch Caribbean island inventories in Zenodo `19450810`
(`GT_misc_totaal.zip`, CC BY 4.0): `1.05.12.02` (*Archieven van Curaçao,
Bonaire en Aruba, 1828–1845*, 15 pages), `1.05.13.01` (*Archieven van
St. Eustatius, St. Maarten en Saba, 1709–1828*, 12 pages), `1.05.13.02`
(*St. Eustatius en Saba, 1828–1845*, 1 page), and `1.05.13.03` (*St. Maarten,
1828–1845*, 4 pages). All 32 pages meeting the mechanical `>= 200`-character
floor across these four inventories are included; 6 blank or page-number-only
scans (0–3 chars) are excluded. Draw digest
`36eaf7362194117afb9cf77af30face0828aa9153d6bd6066741ede1707ce63e`.

The reference text is Tier 1 (`external-human-verified`): human-transcribed
PAGE XML published by the Nationaal Archief under CC BY 4.0, extracted
deterministically in `TextLine` order and NFC-normalized with zero amendments.
Nationaal Archief, Loghi, and Transkribus Dutch specialist models trained on
Zenodo `19450810` are excluded from scoring on `L42`. The pinned CHURRO-DS
audit (`l42-dutch-caribbean-churro-audit.json`) found 0 metadata-identifier
hits, 0 passage hits across 2,426 anchors, 0 exact image-byte matches across
99,491 shards, 0 heldout dev/test perceptual matches across 74,880 pairs, and
0 intra-draw or manifest duplicates.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/l42_dutch_caribbean_manuscripts.py \
  fetch ~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-strata-americas-oceania/na-caribbean
python3 ArchiveProcessor/scripts/segbench/corpus/l42_dutch_caribbean_manuscripts.py \
  freeze ~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-strata-americas-oceania/na-caribbean \
  ~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-strata-americas-oceania/stage-l42
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-americas-oceania-l42-dutch-caribbean-freeze.md).

## E21 — Medieval & Renaissance Italian manuscripts (`HTRomance`, 14th–16th century)

Thirty full single-page scans from five non-canonical medieval and Renaissance
Italian/Venetian manuscripts held at the Bibliothèque nationale de France
(Gallica), drawn from
[`HTRomance-Project/medieval-italian`](https://github.com/HTRomance-Project/medieval-italian)
([DOI `10.5281/zenodo.8256728`](https://doi.org/10.5281/zenodo.8256728) ·
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)). To satisfy
pre-freeze Check 1 (no heavily mirrored canonical classics), the draw excludes
Dante (`bnf-it-70`, `bnf-it-79`), Boccaccio (`bnf-it-481`, `bnf-it-583`),
Marco Polo (`bnf-it-434`), and Virgil (`bnf-it-590`). Of the 31 remaining pages,
30 pass the completeness filter (`>=8` `MainZone` lines, `>=150` chars, skipping
`bnf-it-912/btv1b52501692k_f14` at 102 chars): *Cataloghi di prezzi delle merci*
(`bnf-it-912`, 14th c., 5 pp.), Andrea Dandolo's *Cronica* (`bnf-it-783`,
14th c., 5 pp.), *El Sinibaldo* (`bnf-it-594`, 15th c., 5 pp.), *Vita di Cola
di Rienzo (et alia)* (`bnf-it-820`, 16th c., 5 pp.), and G.B. Strozzi's *Rime*
(`bnf-it-1534`, 16th c., 10 pp.). This is the benchmark's first Italian
manuscript stratum (complementing `E4b` 1881 book print), tagged
`"track": "depth"` (`W52.bench-expand-depth`).

The reference text is Tier 1 (`external-human-verified`): diplomatic human
transcriptions by Rachele Alba and Giorgia Rubin (supervised by Federico
Boschetti, Franz Fischer, Alix Chagué, and Thibault Clérice), published in
SegmOnto-normalized ALTO v4 XML (`.chocomufin.xml`). The builder scores
`MainZone` lines only in top-to-bottom reading order (NFC-normalized, no-break
spaces replaced with ASCII spaces, zero text edits; 26,150 characters across
30 pages), preserving medieval diplomatic orthography and abbreviations
(e.g. `⁊`, `ꝑ`, combining tildes, `ł`, `đ`, `¶`). `NumberingZone` folio
numbers, `MarginTextZone` marginalia, `QuireMarksZone` catchwords, and
standalone `DropCapitalZone` initials are excluded. Images are the original
Gallica JPEGs deposited in the repository, matched to each ALTO XML's pixel
dimensions.

CHURRO-DS (pinned `cbeaba69`) includes this corpus as upstream `medieval-it`
(30/30 exact `image_byte_sha256` hits: 26 `train` in `train-00062-of-00101`,
2 `dev` in `dev-00000-of-00003`, 2 `test` in `test-00000-of-00003`). The pinned
audit record is `e21-htromance-italian-churro-audit.json` (0 intra-draw
duplicates across 435 pairs, 0 manifest duplicates). Exclude `CHURRO-3B`, any
CHURRO-DS-trained model, and HTRomance-trained Kraken models (including
Generic CREMMA Medieval models if trained with this deposit) from scoring on
`E21`.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/e21_htromance_italian.py \
  /path/to/HTRomance-medieval-italian /tmp/w52-e21-stage
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-e21-htromance-italian-freeze.md).

### N61 — Classical Armenian canon law manuscripts (BnF Arménien 172 & UCLA Armenian MS 72)

Twenty-one clean two-column handwritten Classical Armenian (`xcl`, `Armn`) canon
law manuscript pages (1,034 lines, 16,110 reference characters incl. newlines;
15,097 non-newline characters) transmitting the 7th-century *Armenian Book of
Canons*, from [`nomikos-project/armenian-manuscript-htr`](https://huggingface.co/datasets/nomikos-project/armenian-manuscript-htr)
(NOMOS project, LMU Munich; `data/pages/train-00000-of-00001.parquet`, LFS
SHA-256 `b85c8ee1e46799cc9f68391aa11241da268f555cf6244591d2a2ffc10af9fdd2`):
6 pages from Paris, BnF, Arménien 172, ff. 215v–223v (306 lines, 2479×3508 px)
and 15 pages from Los Angeles, UCLA Library Special Collections, Armenian MS 72,
ff. 64v–73v (728 lines, 3576–3640×4688–4728 px). Fixed non-text filter: keep
every page where all segmented lines are paired (`unpaired == 0`) and no line
contains ASCII letters or stray symbol noise (`[A-Za-z@|&]`) — 21/34 pages.
Draw digest `6b5a917b1efabc25f9ebd8ec46946ab8550e218de57186fee20b3cd350a3a8d8`.

Two-part licence (`nomikos-mixed`): transcriptions, line polygons, baselines,
and PAGE XML are **CC BY 4.0** (credit: `Dr. Federico Alpi, NOMOS project, LMU
Munich`); page images stay under holding-library terms (BnF/Gallica
non-commercial research terms and UCLA Library Special Collections terms), so
`publish_image: false` and `licence_permits_images: false`. Not a CHURRO-DS
upstream corpus; the pinned CHURRO-DS `cbeaba69` audit record is
`n61-nomikos-armenian-churro-audit.json` (0/611 passage hits, 0/99,491 exact
image SHA-256 hits, 0/49,140 heldout dev/test perceptual matches, 0/210
intra-draw matches, 0 manifest duplicates; 3 false-positive metadata substring
hits on `alpi` from `dta/purtscheller_alpinismus_1894`). Exclude
NOMIKOS-project models trained on BnF Arménien 172 / UCLA Armenian MS 72 and
any specialist fine-tuned on `nomikos-project/armenian-manuscript-htr` from
scoring on `N61`.

```sh
/Users/cp1/Library/Caches/ArchiveSuiteRehearsal/kraken-venv/bin/python \
  ArchiveProcessor/scripts/segbench/corpus/n61_nomikos_armenian.py \
  /path/to/train-00000-of-00001.parquet /tmp/w52-n61-stage --keep
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-asia-mena-n61-armenian-freeze.md).

## N62 — 9th-century CE Latin Caroline Minuscule folios of Liber Pontificalis (ÖNB Cod. 473)

Forty single-page, non-scriptural 9th-century CE (c. 869 CE) Latin Caroline
Minuscule parchment folios of the *Liber Pontificalis* (1,103 lines, 75,452
reference characters, draw digest
`a1c8d705ce0acd702e574089bf109f1daf7dcc97390ac3d5749d5bfd3ee40ff7`), drawn from
**Wien, Österreichische Nationalbibliothek, Cod. 473** (Abbey of Saint-Amand
historical compendium; [manuscripta.at ID 12335](https://manuscripta.at/?ID=12335))
via *HTR Winter School 2023/2024 - Carolingian Latin ÖNB 473 and 1239*
(Cinzia Grifoni, Leon Pürstinger, Evina Stein et al., IMAFO / Austrian Academy
of Sciences; [Zenodo 10610704](https://zenodo.org/records/10610704),
DOI `10.5281/zenodo.10610704`, CC BY 4.0).

Forty of 46 `<pb>`-delimited surfaces are kept (`facs_24`–`facs_73`, excluding
`facs_17`–`facs_18` which lack rubricated initials in transcription and
`facs_42`, `facs_51`–`facs_53` which contain `<unclear>` spans). Reference text
is Tier 1 (`external-human-verified`), following the CMM Transcription
Guidelines (original Latin orthography incl. `u`/`v`, `ę` e-caudata, `U+2027`
punctus elevatus, and `U+00AC` end-of-line hyphenation mark; 0 PUA glyphs).
Extracted deterministically from the Transkribus TEI XML (MD5
`0893282631fe6a7da4a3efb52660cde7`) and paired with full-resolution JPEGs from
the pinned zip (MD5 `dd93accb7e242dd6b44f122729ce6dcc`): inline `<add>` text is
kept, `<del>`/`<deletion>` and empty `<expan>` are skipped (keeping `<abbr>`
inside `<choice>`), per-line whitespace is collapsed, and output is
NFC-normalized. Visual folio alignment was verified on `onb473-0024`,
`onb473-0048`, and `onb473-0073`.

The pinned CHURRO-DS `cbeaba69` streaming audit
([`n62-onb473-churro-audit.json`](n62-onb473-churro-audit.json)) scanned 107
shards / 99,491 records: 0/99,491 exact image SHA-256 hits, 0 manifest
duplicates, 0/780 intra-draw matches (22 borderline pairs), 0 actual `ÖNB Cod.
473` / `Liber Pontificalis` / `Saint-Amand` metadata hits, and 1 generic Latin
passage hit (`mbeatorumapostolorumpetrietpauli`). Because CHURRO-DS holds 17
`caroline` collection entries and Transkribus CMM served as the guideline/seed
model, exclude Transkribus CMM, `CHURRO-3B`, and any CHURRO-DS- or CMM-trained
specialist models from scoring on `N62`.

```sh
python3 ArchiveProcessor/scripts/segbench/corpus/n62_onb473_liber_pontificalis.py \
  "$XML" "$ZIP" /tmp/w52-n62-stage --keep
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-ancient-n62-onb473-freeze.md).
## E22 — 19th-century Catalan chapbooks (Barcelona, CORDEL-CA-PRINT-19)

Twenty-four full single-page scans across six distinct non-canonical 18th–19th century
Catalan two-column chapbooks (*pliegos de cordel*) printed in Barcelona, from
[`FoNDUE-HTR/CORDEL-CA-PRINT-19`](https://github.com/FoNDUE-HTR/CORDEL-CA-PRINT-19)
(`data/Barcelona/`, CC BY-SA 4.0; University of Geneva / *Desenrollando El Cordel*
collection): `BCN_023` (Hereus de Joan Jolis), `BCN_024`, `BCN_054` (Hereus de la Viuda
Pla), `BCN_056` (Hereus de la Viuda Pla), `BCN_057` (Hereus de la Viuda Pla), and
`BCN_058` (4 pages each). Duplicate copies (`BCN_055`, `BCN_059`) and scripture-adjacent
items (`BCN_060`, `BCN_065`) were excluded. Tagged `"track": "depth"`
(`W52.bench-expand-depth`).

The `data/Varios/` subset of the same repository was rejected after visual inspection
found uncorrected OCR errors in display headers (e.g. `Varios_201_1.jpg`). The retained
`data/Barcelona/` subset is Tier 1 (`external-human-verified`) SegmOnto ALTO v4 XML:
`MainZone` (`MainZone:columns`) lines only in left-to-right column order, top-to-bottom,
NFC-normalized with no-break spaces mapped to ASCII spaces (1,798 lines, 45,995 chars,
zero text edits), preserving pre-Fabra historical Catalan orthography, accents, and
punctuation. `CustomZone:title`, `MarginTextZone:colophon`, `QuireMarksZone:signature`,
and `GraphicZone:*` are excluded.

Pinned CHURRO-DS `cbeaba69` audit (`e22-cordel-catalan-churro-audit.json`): 0 exact
`image_byte_sha256` hits (99,491 checked), 0 passage hits, 0 heldout perceptual matches
(56,160 pairs across dev/test), 0 intra-draw duplicates (276 pairs), and 0 manifest
duplicates. Sister dataset `fondue-chapbooks` (Spanish `Moreno_*`/`Varios_*` items)
appears in CHURRO-DS, but none of the six drawn `Barcelona/BCN_*` chapbooks appear there.
Exclude any FoNDUE / Desenrollando El Cordel / `CORDEL-CA-PRINT-19`-trained Kraken model
from scoring on `E22`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-e22-cordel-catalan-freeze.md).

## N63 — Medieval Latin & Catalan parchment notarial charters (AMSMB, 1208–1499)

Twenty-eight clean single-page medieval notarial charters on parchment (1208–1499 CE;
938 lines, 179,975 chars, draw digest
`96a9f6d16a9238121d22e3499e49f7c69e26e48bf02e6bae9beb8d68dce1f702`) from the
*Arxiu dels Marquesos de Santa Maria de Barberà* (Catalonia, Spain; digitized via AMVD),
published in **AMSMB HTR** (Coll Ardanuy, Berganzo-Besga, Sarobe & Cuadrada, ICDAR 2025;
BSC Dataverse `perma:BSC/0VB0MC`, **CC BY-SA 4.0**). Tagged `"track": "breadth"`
(`W52.bench-expand-strata-europe-diaspora`).

Only the official `test` (16) and `validation` (12) splits are drawn; the 60-page `train`
split is untouched. Document types span testaments, sales (`Venda`), emphyteuses
(`Establiment`), donations, infeudations, homages, arbitrations, and bilingual
Latin/Medieval Catalan marriage contracts (e.g. `AMSMB_C1-F3-39`, `AMSMB_C1-F1-18`).
Twelve `test`/`validation` charters were excluded by the fixed non-text clean rule:
11 carrying bracketed editorial lacunae/restorations (`[` / `]`) in `MainZone`, and
`AMSMB_C1-F2-04` carrying a stray `U+1455` (`ᑕ`) glyph.

Transcription is Tier 1 human-transcribed and aligned in eScriptorium (semi-diplomatic,
abbreviations expanded, `MainZone` regions ordered `(min_y, min_x)` and lines by
baseline/bbox `(center_y, min_x)`, excluding later endorsement stamps in `MarginTextZone`,
NFC-normalized, 0 PUA chars, 0 empty lines). All 28 JPEGs passed exact byte-size, MD5, and
PAGE-XML dimension checks. Visual alignment checked on `amsmb-1-3-100` (1220 CE Latin
testament) and `amsmb-c1-f3-39` (1454 CE bilingual Latin/Catalan marriage contract).

Pinned CHURRO-DS `cbeaba69` audit (`n63-amsmb-churro-audit.json`, 107 shards / 99,491 rows,
peak RSS 1603.03 MB): **0** metadata identifier hits, **0/99,491** exact image SHA-256 hits,
**0/378** intra-draw matches (0 borderline), **0** manifest duplicates. The 6 passage hits
are generic medieval Latin date/salutation boilerplate (`dominimillesimoquadringentesimot`,
etc.), and the 41 text-identifier hits are unrelated corpora (`lidi`, `europeana`,
`iehhr2017`, `impact`, `codea`, `finlam`) hitting place names. `catalan_language_records`:
158 (disjoint from AMSMB). Exclude AMSMB-trained HTR models from scoring on `N63`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-europe-diaspora-n63-amsmb-freeze.md).

## N64 — Medieval Egyptian Hebrew & Aramaic documentary leaves (Cairo Geniza; CUL/Mosseri/Bodleian/JTS & Princeton Geniza Project, 1007–1184)

Twenty single-document medieval Egyptian Hebrew- and Aramaic-language (`Hebr`) documentary
and occasional leaves (**346 lines, 12,226 reference characters**, draw digest
`eb95811c28a23fd8bf8efeb24c02ead40d8dcf91d0ff2ccd787fef5a74d3b263`) from the Ben Ezra
Synagogue Geniza in Fustat (Old Cairo), Egypt: **17** at Cambridge University Library
(CUL/Mosseri via CUDL IIIF, server max 2000 px), **2** at the Bodleian Library (via
Princeton/Bodleian IIIF v2, requested max width 2000 px), and **1** at the Jewish
Theological Seminary (via Princeton Figgy IIIF v2, requested max width 2000 px). Paired
with pinned published scholarly diplomatic editions in `princetongenizalab/pgp-text`
(`43092628`, metadata `dd7c398a`, CC BY-NC 4.0): **7 legal deeds** (5 Aramaic: 1007, 1079,
1126, 1157, 1176; 1 Aramaic/Hebrew: 1184; 1 Hebrew), **5 letters** (incl. Daniel b. Azarya
ca. 1052, Eli ha-Mumhe ca. 1050, Shelomo b. Yehuda ca. 1025–1051), **3 non-canonical
praise poems** (incl. two by Avraham Ibn Yiju), **3 memorial/genealogical lists**, **1
colophon** (Evyatar ha-Kohen, 1067-07-16), and **1 Gaon's responsum**. Tagged
`"track": "breadth"` (`W52.bench-expand-strata-africa-north-sahel`).

All 20 leaves are strictly disjoint from `N51` (Judaeo-Arabic) and `N59` (Arabic-script):
zero shared PGPIDs, shelfmarks, or IIIF manifests, and distinct languages (`Hebrew`,
`Aramaic`).

Transcription is Tier 1 (`external-human-verified`): published scholarly diplomatic
editions in original-script Hebrew/Aramaic Unicode (Gil, Mann, Friedman, Goitein,
Goitein-Friedman, Ashur & Weiss). Mechanical `<ol><li>` extraction, NFC-normalized and
whitespace-collapsed; zero `lang="jrb"`, zero editorial brackets/slashes/parens/braces/
angle-brackets/ellipses/question marks/double-bracket strikethroughs (`⟦⟧`), zero Arabic
characters, zero PUA glyphs, `>= 9` lines, `>= 250` chars, Hebrew-script ratio `>= 0.88`,
and no contradictory/partial headings. Byte-for-byte reproducible (`stage-1 == stage-2`).
Visual alignment spot-checked on `pgpid1750_1r.jpg` (CUL Aramaic betrothal deed, 1007),
`pgpid19385_39r.jpg` (Bodleian Aramaic bill of divorce, 1126), and `pgpid744_1r.jpg` (JTS
Hebrew letter, ca. 1052). Images are non-redistributed (`publish_image: false`).

Pinned CHURRO-DS `cbeaba69` audit (`n64-geniza-heb-arc-churro-audit.json`, 107 shards /
99,491 records: 97,151 train / 1,170 dev / 1,170 test; peak RSS 2947.03 MB): **0** real
Geniza/Taylor-Schechter/Mosseri/Bodleian-Hebrew/JTS/ENA metadata hits, **0/456** passage
hits, **0/99,491** exact image SHA-256 hits, **0/190** intra-draw matches, **0** manifest
duplicates, and **0/46,800** heldout dev/test perceptual matches (`Archive Test` online).
The 613 broad substring hits are unrelated `castilian`/`dta`/`germany`/`greek-century`/
`valais` records matching `mann`/`gil`/`bodleian`. **Excluded:** Hebrew/Geniza-specialized
HTR models trained on Cambridge, Bodleian, or JTS Cairo Geniza leaves unless shelfmark
exclusion is verified.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-africa-north-sahel-n64-geniza-heb-arc-freeze.md).

## E23 — 19th-century Spanish & Latin American print (FONDUE-ES-PRINT-19, 1816–1879)

Thirty-one full single-page scans across four distinct non-canonical 19th-century
Spanish-language printed works (five repository folders) from
[`FoNDUE-HTR/FONDUE-ES-PRINT-19`](https://github.com/FoNDUE-HTR/FONDUE-ES-PRINT-19)
(CC BY 4.0; transcribed by Carmen Carrasco Luján & Simon Gabay, University of Geneva):
- `valdes_delirio1` (8 pp., `page-0002`–`0009`): Antonio José Valdés, *"Delirio" I* (*La Prensa Argentina*, Buenos Aires: Imprenta de Gandarillas y socios, 1816-06-11)
- `valdes_delirio2` (5 pp.): Antonio José Valdés, *"Delirio" II* (*La Prensa Argentina*, Buenos Aires: Imprenta de Gandarillas y socios, 1816-06-18)
- `sioen_ba2080` (7 pp.): Aquiles Sioen, *Buenos Aires en el año 2080. Historia verosímil* (Buenos Aires: Igon Hermanos Editores, 1879)
- `egana_ocios` (4 pp.): Juan Egaña, *Ocios filosóficos y poéticos en la Quinta de las Delicias*, t. 4 (London: Imp. Manuel Calero, 1829)
- `portillo_lima` (7 pp.): Julián M. del Portillo, *Lima de aquí a cien años* (Lima: Imp. del Comercio, 1843)

Tagged `"track": "depth"` (`W52.bench-expand-depth`). Draw digest
`4f9bad5b6e1f023f15912ce62e60ad4b7cbafdf153f7e37c80b049482f2ad740` (989 lines, 47,139 chars;
`source-pairs.jsonl` sha256 `23d75d01f9df93428c5e6b5b58b22460d8b79f604343d603e4fa622c6135ce25`).
Excluded canonical authors (`perez_galdos_luchana`, `pardo_bazan_de_mi_tierra` [also low-res 599×1017],
`ricardo_palma_apocaliptica_1883`, `eduardo_l_holmberg_horacio`) and `Delirio I page-0010` (8 lines + advertising).

Tier 1 (`external-human-verified`) SegmOnto ALTO v4 XML: `MainZone` lines only in top-to-bottom
order, NFC-normalized, no-break spaces mapped to ASCII spaces, SegmOnto line-end soft-hyphen
encoding `U+00AC` (`¬`) deterministically mapped to printed ASCII hyphen `-` (241 occurrences),
zero manual edits, preserving 19th-century pre-reform Spanish orthography and accents. Excluded
`NumberingZone`, `RunningTitleZone`, `CustomZone:CuratorNumbering`, `CustomZone:Numbering`, and
`CustomZone:advertising`. Original JPEG (13) and PNG (18) bytes preserved; `publish_image: false`.

Pinned CHURRO-DS `cbeaba69` audit (`e23-fondue-es-churro-audit.json`, 107 shards / 99,491 rows,
72,540 heldout dev/test perceptual pairs, peak RSS 2851.7 MB): **`fondue-es-print-19` IS in
CHURRO-DS** (all 31 retained pages present in metadata across `train-00073-of-00101`,
`dev-00001-of-00003`, and `test-00001-of-00003`: 13/13 JPEG pages exact `image_byte_sha256` hits —
9 train, 1 dev, 3 test; remaining 18 PNG pages match perceptually in dev/test and by metadata in
train, re-encoded in CHURRO-DS; 13 passage hits, **0** intra-draw duplicates across 465 pairs,
**0** manifest duplicates). Exclude **`CHURRO-3B`**, any CHURRO-DS-trained model, and any
**FoNDUE / `FONDUE-ES-PRINT-19`-trained Kraken model** from scoring on `E23`.

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/e23_fondue_es_print.py <raw_repo> <out_dir>`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-e23-fondue-es-freeze.md).

## L43 — Bilingual French–Wendat (Huron) dictionary (*Dictionaire de la langue huronne*, 1632 / 1865)

Forty pure two-column bilingual French–Wendat (Huron) dictionary and phrasebook pages from
Gabriel Sagard's *Dictionaire de la langue huronne*, appended to *Le Grand voyage du pays des
Hurons* (Paris: Denys Moreau, 1632; Librairie Tross reprint, Paris, 1865). Rendered from the
pinned 472-page Wikimedia Commons DjVu (`sha256 4022b7a0eb193fcd2153179fc6c7fafcee1b679935b32872022ada9c7d48419c`,
1173 × 1890 PNG).

- Leaves `322–338` (17 pp., of which `322–333` are `q4` double-validated and `334–338` are `q3` proofread)
- Leaves `400–422` (23 pp., all `q3` proofread)
- Excluded: leaf `321` (ornamental headpiece) and leaves `453–467` (French-only *Table des choses* index).

Draw digest `1122792e60e53a4bb5548972afbe06e2f0384a29647e43c3067855965ba04512` (34,046 chars,
682–986 chars/page, 1,105 historical long-s `ſ` occurrences). Public Domain (1632 text; 1865
Librairie Tross reprint) with pinned French Wikisource `q3`/`q4` revisions under CC BY-SA 4.0.
Read left column top to bottom, then right column top to bottom; omit the two-column running
heads (`Al`, `Mo`, `Pl`, etc.); retain historical long s (`ſ`), `u/v`, `i/j`, ligatures,
punctuation, and 17th-century Wendat orthography verbatim.

Pinned CHURRO-DS `cbeaba69` audit (`l43-sagard-huron-churro-audit.json`, 107 shards / 99,491
rows, 18,275 French records, 93,600 heldout dev/test perceptual pairs, peak RSS 3083.1 MB):
**0** true metadata hits (substring `tross` matched unrelated `hisclima/Albatross_*` logbooks),
**0** passage hits across 1,222 48-char anchors (stride 20), **0** exact image-byte hits across
99,491 records, **0** intra-draw matches across 780 pairs, **0** manifest duplicates, and **0**
heldout dev/test perceptual matches (`0` borderline).

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/l43_sagard_huron.py <djvu> <revisions.json> <stage>`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-americas-oceania-l43-sagard-huron-freeze.md).

## L44 — Hawaiian Aliʻi Letters (1836–1850, handwritten)

Twenty-one 19th-century handwritten Hawaiian letters (`1836–1850`, `Latn`, `handwritten`,
`1750_1900`, Oceania / Polynesia) from the Hawaiian Mission Houses Historic Site and Archives
(`hmha.missionhouses.org`, Aliʻi Letters collection) via the held-out `test` (13 pp.) and
`validation` (8 pp.) splits of Hugging Face `Jaxson123/Hawaiian-Alii-Letters-HTR` (pinned
revision `4b1e58b0631ff53f5e4840d1b15bbf3e2c8df324`; `train` split untouched):
- Authors: M. Kekūanaōʻa (12 pp.), Kauikeaouli / King Kamehameha III (8 pp.), Queen Kalama (1 p.).
- Excluded from `validation`: `Kauikeaouli__letter-101_page-004.png` (`[1]` editorial bracket),
  `Kauikeaouli__letter-104_page-001.png` (`[ni]`/`[na]` editorial brackets),
  `Kauikeaouli__letter-104_page-002.png` (`177` chars, below 200-char floor), and
  `Kauikeaouli__letter-115_page-000.png` (clipped final year digit `184` vs `1849` on scan).

Draw digest `18bd769720a8b6d0d9205406237d8ee1fc0d43eb0fbb0aeb8269c0103a40a1c6` (8,897 chars,
209–888 chars/page, 0 editorial brackets, 0 `?` markers). Tier 1 `external-human-verified`
institutional transcriptions from eScriptorium PAGE-XML (`<TextLine>/<TextEquiv>/<Unicode>`),
NFC-normalized, original 19th-century Hawaiian orthography and handwritten insertion carets
(`^`) preserved verbatim. Two swapped eScriptorium XML line-node pairs are reordered
deterministically to match the manuscript's top-to-bottom line sequence
(`Kekuanaoa__letter-161_page-001.png`, `Kekuanaoa__letter-163_page-000.png`).
HMHHSA Digital Archive terms state All Rights Reserved on digital objects; sealed internal
evaluation only (`publish_image: false`, no redistribution, no training).

Pinned CHURRO-DS `cbeaba69` audit (`l44-hawaiian-alii-letters-churro-audit.json`, 107 shards /
99,491 rows, **0** Hawaiian-language records, 49,140 heldout dev/test perceptual pairs, peak RSS
2868.58 MB): **0** metadata identifier hits (38 generic `hawaiian` text mentions in unrelated
English records), **0** passage hits across 289 48-char anchors (stride 20), **0** exact
image-byte hits across 99,491 records, **0** intra-draw matches across 210 pairs, **0** manifest
duplicates, and **0** heldout dev/test perceptual matches (`0` borderline).

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/l44_hawaiian_alii_letters.py ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl <target>`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-oceania-pacific-l44-hawaiian-alii-freeze.md).

## E24 — 20th-century French archival typescripts (Tapuscorpus, 1896–1984)

Twenty-eight full single-page scans of 20th-century French archival typescripts (`1896–1984`, `Latn`,
`1900_present`, Track 2 `"track": "depth"`) from [`HTR-United/tapuscorpus`](https://github.com/HTR-United/tapuscorpus)
(Alix Chagué, 2021; annotations CC BY 4.0) across seven documented works/dossiers held in Paris:
- `bnf_toussaint` (11 pp.): BnF Gallica `btv1b10581912k`, Franz Toussaint, *Le Jardin des caresses* (literary prose poems)
- `an_96ap1` (6 pp.): Archives nationales `96AP/1` dossier 1, 1914–1917 WWI typed diary (`FRAN_0150_0005_L-medium` dropped: overlapped baseline `manifest.jsonl` `L3`)
- `bnf_rapport1984` (4 pp.): BnF Gallica `btv1b53097347b`, *La Bibliothèque Nationale en 1984, Rapport d'activité* (cover `0_f546b_default` skipped)
- `bnf_troisvagues` (3 pp.): BnF Gallica `btv1b52502601r`, *Les Trois Vagues* (musical drama in 3 acts)
- `bljd_dsn` (2 pp.): BLJD Sorbonne DSN literary typescripts (1922–1945)
- `bnf_jammes` (1 p.): BnF Gallica `btv1b10583038c`, Francis Jammes, *Parallélisme* (1896)
- `bnf_delatre` (1 p.): BnF Gallica `btv1b525062185`, typed copy of Auguste Delâtre letter on Méryon (`0_4a125_default` cropped strip skipped)

Skipped `20130043_87` (tabular 1962 recording catalogue; `GT for segmenter? n`, split cells / dropped ditto marks) and
`europeana-random-selection` (missing source URLs), plus any page containing `~~~`, `_`, `^`, or `⟦⟧` markup.
**610 lines, 25,014 characters**; `source-pairs.jsonl` sha256
`66ef55003c75818f9cc21a2dbea747fbd9aa688b3c29799fe5e728e513dd2a5a`. Tier 1 `external-human-verified`,
`MainZone` lines only in top-to-bottom ALTO v4 reading order (NFC-normalized, NBSP→space, zero manual edits),
preserving original typewriter spacing before punctuation and authentic typos (`rendiss`, `aliemands`, `I3 avril I858`).
`publish_image: false`.

Pinned CHURRO-DS `cbeaba69` audit (`e24-tapuscorpus-churro-audit.json`, 107 shards / 99,491 rows,
18,275 French-language records, 67,860 heldout dev/test perceptual pairs, peak RSS 3045.12 MB):
**`tapuscorpus` IS in CHURRO-DS as upstream `tapus`** — 26/28 retained pages match exact
`image_byte_sha256` (25 in `train-00049-of-00101`, 1 in `dev-00000-of-00003`: `bnf_troisvagues__43_61321_default`);
2 retained pages (`bnf_rapport1984__27_02656_default`, `bnf_rapport1984__3_757c9_default`) are not exact SHA hits.
0 intra-draw duplicates across 378 retained pairs; 0 manifest duplicates after dropping `an_96ap1__fran_0150_0005_l_medium` (`L3`).
**Exclude `CHURRO-3B`, any CHURRO-DS-trained model, and any Tapuscorpus-trained Kraken model from scoring on `E24`.**

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-depth-e24-tapuscorpus-freeze.md).

### N65 — Vietnamese Hán-Nôm woodblock imprints (`Aerbote88/nom-ocr-data`)

Twenty-one clean, high-resolution, watermark-free, standard-Unicode Vietnamese
Hán-Nôm (`vie`, `Hani` / Chữ Nôm) woodblock pages (3,757 reference characters
incl. newlines) across five works from
[`Aerbote88/nom-ocr-data`](https://huggingface.co/datasets/Aerbote88/nom-ocr-data)
(Digitizing Vietnam project, Columbia University × Fulbright University Vietnam;
`pages/train-00000-of-00001.parquet`, SHA-256
`88d74e66a9d54e9fd2bd77e0617d8ca1cceceb313896669993ec82d927007dc6`):

- `bao-xich-tien-ngam-molosajc`: **7 pages** (pp. 1, 2, 3, 4, 6, 9, 11; NLV `R.1954`, colophon `龍飛辛丑冬`, c. 1901)
- `chieu-quan-tan-truyen-momaux37`: **1 page** (p. 1; colophon `啓定癸亥夏`, 1923)
- `co-chau-phat-ban-hanh-mpckmzer`: **7 pages** (pp. 1, 4, 8, 10, 14, 21, 22)
- `huong-son-quan-the-am-chan-kinh-tan-dich-mtppsqf5`: **3 pages** (pp. 2, 3, 4)
- `lac-thien-quoc-am-chan-kinh-mozyhxsd`: **3 pages** (pp. 1, 5, 6; colophon `皇朝成泰乙巳年六月望降著`, 1905)

Fixed non-text filter: exclude `thanh-giao-yeu-ly-quoc-ngu-mtr7trnm` (260×413 px
scans with Biblioteca Apostolica Vaticana watermarks), require
`min(width, height) >= 600` px, `len(chars) >= 30`, zero `uncertain` chars, zero
empty labels, zero IDS placeholders (`ids` field or U+2FF0–U+2FFF), zero ASCII
letters, zero PUA codepoints (U+E000–U+F8FF, U+F0000–U+10FFFF), and
`len(raw_text_no_ws) / len(chars) >= 0.90` (drops interlinear commentary pages
where `raw_text` omits commentary). Reading order is traditional right-to-left,
top-to-bottom vertical columns, omitting narrow center-fold binding/running-title
strips on double-folio spreads. Draw digest
`8386312967e1ab1eec9f79ad150ef066490e8b035d8fd3f102f42d8ab817e615`.

Annotations are **CC-BY-4.0** (credit: Albert Errickson, Digitizing Vietnam);
source scans come from Columbia University Libraries' Hán-Nôm Sino-Vietnamese
Digital Collection (VNPF 1999–2018 / National Library of Vietnam), redistributed
with permission; `publish_image: false` and `licence_permits_images: false` are
set conservatively. Not a CHURRO-DS upstream corpus; the pinned CHURRO-DS
`cbeaba69` audit record is `n65-nom-ocr-churro-audit.json` (0/383 passage hits,
0/99,491 image SHA-256 hits, 0/49,140 heldout dev/test perceptual matches,
0/210 intra-draw matches, 0 manifest duplicates; 14 substring hits on `vnpf` in
`nomnaocr/Pages_nlvnpf-0059-*` and 1 text identifier hit, with zero overlap).
Because labels are human-corrected from Kandianguji and Nôm Na Việt first-pass
OCR, exclude Kandianguji, Nôm Na Việt, and any specialist fine-tuned on
`Aerbote88/nom-ocr-data` from scoring on `N65`.

```sh
/Users/cp1/Library/Caches/ArchiveSuiteRehearsal/kraken-venv/bin/python \
  ArchiveProcessor/scripts/segbench/corpus/n65_digitizing_vietnam_nom.py \
  /path/to/train-00000-of-00001.parquet /tmp/w52-n65-stage --keep
```

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-asia-mena-n65-nom-freeze.md).

### N66 — Romanian historical printed books (`ro.wikisource.org` `Category:Validat`, 1891–1945)

Thirty-eight double-validated (ProofreadPage quality level 4 / `Category:Validat`) pages across
fifteen distinct pre-1950 public-domain Romanian printed books (1891–1945; 65,599 chars, 960–1280 px
wide; literary criticism, essays, history, philosophy, travel, ethnography, lectures, and novel;
excluding scripture and post-1950 party texts). First Romanian stratum (largest uncovered European
language, ~24M speakers), tagged `"track": "breadth"` (`W52.bench-expand-strata-europe-diaspora`).
*(Bumped from `N65` after `W52.bench-expand-strata-asia-mena` claimed `N65` concurrently in `676afb196`.)*

Fixed non-text draw: `Category:Validat` pages shuffled deterministically by
`sha256(f"N65:{file}:{page}")` within 16 candidate books, filtered for pure prose (no `<ref>`,
tables, poems, galleries, images, complex layout templates, or leftover markup; >= 500 NFC chars),
and drawn round-robin (1–3 pp. per book). Excluding the 2 low-resolution (`width < 800 px`) scans
from *Din Anglia* (330×531 px) leaves 38 high-resolution pages across 15 books.

Transcriptions preserve original historical orthography (incl. 1891 breve-i/u `ĭ`, `ŭ`, `ĕ` and
1925 Megleno-Romanian phonetic glyphs `tš`, `i̯`, `u̯`, `ł`, `ǫ`), punctuation (`„”`, `«»`, `–`, `—`),
and canonical Unicode comma-below diacritics (`ș`, `ț`; 0 legacy cedilla `ş`/`ţ`). Running headers
and page numbers (`<noinclude>`) excluded. Draw digest
`007c8ed828ac1fcb87de61473c2e994090339315b125d950f7178e3d123afaa7` (`source-pairs.jsonl` sha256
`720e2fb074e7c8c8a0d9da142d90ad8e987cd8a608094e78efe27ac056a3e997`, byte-for-byte reproducible).
Page scans are Public domain (Wikimedia Commons); transcriptions are CC BY-SA 4.0 (pinned
`Special:PermanentLink` revisions on `ro.wikisource.org`). `publish_image: false`.

Pinned CHURRO-DS `cbeaba69` audit (`n66-ro-wikisource-churro-audit.json`, 107 shards / 99,491 rows,
peak RSS 93.77 MB): **0** `metadata_identifier_hits`, **0** `passage_hits` across 2,566 48-char
anchors (stride 20), **0/99,491** exact `image_byte_sha256_hits`, **0/703** `intradraw_matches`
(1 borderline), **0** `manifest_duplicates`, and 19 unrelated `text_identifier_hits` (false-positive
substring matches in `dta`, `germany`, `newseye-aus`, `ocrd`, `laliberte`, `codea`,
`fondue-it-print-20`, `europeana`, `impact`). `romanian_language_records`: 154 (disjoint). Heldout
dev/test perceptual check skipped via `--skip-heldout-perceptual` (plain `python3` lacks `pyarrow`).

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n66_ro_wikisource_print.py <meta_dir> <out_dir>`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-europe-diaspora-n66-ro-wikisource-freeze.md).

## N67 — British Library Or 719 & Or 699 Classical Ethiopic (Geʾez) manuscripts (1431–1434 & 1746–1755)

Twenty two-column Classical Ethiopic (Geʾez, `gez`, `Ethi`, `handwritten`, `east_africa`)
parchment manuscript folio sides from the British Library via `geezorg/emufi-training-set`
(pinned commit `205878a7b80902a61777d39bc14dc075f9655990`, 2023-05-11):
- **BL Or 719** (`1431–1434`, *Gadla Qeddus Lālibalā* / *The Acts of Lālibalā*): 11 folio sides
  (`ff. 7r–12r`, PDF pp. 1–11; 375 lines, 4,392 chars).
- **BL Or 699** (`1746–1755`, *Gadlōmu la-qeddusān Baralām wa-Yewāsef* / *The History of Baralam
  and Yewasef*): 9 folio sides (`ff. 4r–8r`, PDF pp. 1–3, 5–10; 412 lines, 8,435 chars). PDF page
  4 duplicates physical `f005r` (PDF page 3) and is excluded; the single divider-only paragraph
  block (`U+F4DD` × 23) at index 3 of `OR-699-EMUFI.docx` is excluded.

Draw digest `bcaf6d6bf60a4720e0b56fce19e6ad2539d8e79c0e43ecf13f455121225a05db` (787 lines, 12,827
chars, 381–997 chars/page, `2119–2628 × 2361–2717 px` at 150 DPI, Ethiopic ratio `0.995–1.000`,
0 residual PUA). Disjoint from `N14` (BL Or 718, 1837–1839 Amharic) and `N41` (BnF Éth. 616, 1932
Amharic). Tier 1 `external-human-verified` diplomatic transcriptions from EMUFI `.docx` files
(GNU AGPL-3.0; BL Ethiopian manuscript usage statement, `publish_image: false`). The 17 EMUFI
Private Use Area codepoints occurring in these two manuscripts are mapped deterministically to
standard Unicode Ethiopic (`።` for 7 bichromatic full-stop variants, `፣` for `U+F4EF`, `፩`–`፲`
for 5 rubricated numeral codepoints; 4 ornamental border/line-filler marks dropped), verified
against `EMUFI-Simple-Inventory-v1_1.pdf`, `OR-719-EMUFI.pdf`, `OR-699-EMUFI.pdf`, and the scans.

Pinned CHURRO-DS `cbeaba69` audit (`n67-emufi-geez-churro-audit.json`, 107 shards / 99,491 rows,
**0** Geʾez-language records, 1 unrelated Ethiopic-script record, 46,800 heldout dev/test perceptual
pairs, peak RSS `3034.5` MB): **0** metadata identifier hits (1 unrelated VOC text hit:
`arletta/NL-HaNA_1.04.02_8961_0682_proc_rewrite`), **0** passage hits across 441 48-char anchors
(stride 20), **0** exact image-byte hits across 99,491 records (including both source PDFs), **0**
intra-draw matches across 190 pairs (`0` borderline), **0** manifest duplicates, and **0** heldout
dev/test perceptual matches (1 borderline, Hamming `100`, Pearson `r = 0.0998`). Exclude
Ethiopic-specialist HTR models fine-tuned on BL Or 719, Or 699, or EMUFI.

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n67_emufi_geez.py fetch --raw <raw> && python3 ArchiveProcessor/scripts/segbench/corpus/n67_emufi_geez.py freeze --raw <raw> --stage <stage>`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261218-W52.bench-expand-strata-africa-n67-geez-freeze.md).

### `L45` — 16th-century Upper-Rhine Neo-Latin humanist print (`FONDUE-LA-PRINT-16`, 1514–1537)

**Track 2 (`"track": "depth"`):** `Latin · 1500_1750 · early/special print` (`publish_image: false`).
Forty full single-page scans across 5 non-canonical 16th-century Neo-Latin humanist letterpress editions
by Johann Sapidus (1514–1537) from [`FoNDUE-HTR/FONDUE-LA-PRINT-16`](https://github.com/FoNDUE-HTR/FONDUE-LA-PRINT-16)
(DOI `10.5281/zenodo.11526159`, CC BY 4.0 annotations; Simon Gabay, Marie Jeannot-Tirole, Floriane Goy):

- `Ad_Leonem_1514` (6 pp., Strasbourg, Matthias Schürer, 1514; BSB `bsb11220220-4`)
- `Ad_Sodales_1518` (4 pp., Basel, Johann Froben, 1518; ÖNB `+Z178332305`)
- `Epigrammata_1520` (14 evenly spaced pp. of 58 qualifying, Sélestat, Lazare Schürer, 1520; BSB `bsb10203276-3`)
- `In_Fabrum_1526` (2 pp., Strasbourg, Wolfgang Köpfel, 1526; BSB `bsb00027164-7`)
- `Apothesosis_Poculo_1536-7` (14 pp., Basel, Johann Froben, 1536–1537; e-rara `10.3931/e-rara-3884`)

All biblical/religious commentaries in the repository (`Daneau_1-Tim`, `T_M_Daneau_1_Tim_C1/C2`, `Bucer_Eph_b`,
`Aretius_1-Tim`, `Cajetan_Rom`, `Megander_Eph`) are excluded. **1,024 lines, 40,843 characters** across 40 pages;
canonical draw digest `27b8aa0bf2934c2b2745798f3e1240cf7661b4a98aef32fd866dea07d054e34f`
(`source-pairs.jsonl` sha256 `50017f0c2a3b91bb46a6923696b8134634f6bda044e8cc386211bcda5eea5213`).
Text extracted deterministically from SegmOnto ALTO v4 `MainZone` lines (top-to-bottom, tie-breaking left-to-right),
NFC-normalized, NBSP mapped to ASCII space, and the 2 MUFI Private Use Area codepoints mapped deterministically to
standard Unicode (`U+E8BF → qʒ`, `U+E68B → q̃ʒ`; 0 remaining PUA codepoints, 0 manual edits).

Pinned CHURRO-DS `cbeaba69` audit (`l45-fondue-la16-churro-audit.json`, 107 shards / 99,491 rows, 6,754 Latin
records, 93,600 heldout dev/test perceptual pairs, peak RSS `3240.36` MB): **0** metadata identifier hits (88 unrelated
text hits), **0** passage hits across 1,579 48-char anchors (stride 20), **0** exact image-byte hits across 99,491 rows,
**0** intra-draw matches across 780 pairs (`5` borderline), **0** manifest duplicates, and **0** heldout dev/test
perceptual matches (`0` borderline). Exclude any `FONDUE-LA-PRINT-16`-trained Kraken model from scoring on `L45`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-depth-l45-fondue-la16-freeze.md).
## N68 — OCCC MS 197 Bilingual Rule of St. Benedict (c. 970–999 CE, Old English + Latin)

Forty single-page late-10th-century CE (`c. 970–999 CE`, `0_1000`, `Latn`, `handwritten`,
`west_europe_americas`) parchment manuscript folios from **Oxford, Corpus Christi College, MS 197**
(Digital Bodleian object `5d0e482b-2222-455a-b75e-d8ca73e93c6b`), the oldest surviving copy of
Æthelwold's Old English translation of the *Regula Sancti Benedicti* interleaved with Latin chapters.
Third `0–1000 CE` stratum (joining `N58` and `N62`) and first Old English stratum.

- **Source:** *Dataset for the bilingual Rule of St. Benedict (manuscripts: OCCC197, CCCC178, BLCTaiv)*
  (Malamatenia Vlachou Efstathiou, IRHT; Mark Faulkner & Elisabetta Magnanti, Trinity College Dublin;
  [Zenodo 21242748](https://zenodo.org/records/21242748), DOI `10.5281/zenodo.21242748`, published
  `2026-07-07`, **CC BY 4.0**; `publish_image: false`).
- **Pinned archive:** `bilingual_RSB_GT.zip` (`7,055,398,671` bytes, MD5 `3f428eeac889e21b1a76e473f5ee6195`)
  and `BilingualRSB_metadata.csv` (MD5 `e99d9d13a6a59068b76e04538dc3f5c9`).
- **Selection (40 of 86 `OCCC197` folios):** Excludes `CCCC178` and `BL-CTAiv` (mid-11th c., post-1000 CE),
  14 partial/chapter-end folios with `<15` non-empty lines, and 27 `OCCC197` folios containing Private Use Area
  (MUFI) code points. From the 45 clean zero-PUA `>=15`-line folios, keeps **all 10 bilingual folios**,
  **all 10 Latin-only folios**, and the **top 20 Old English-only folios** (preferring zero empty lines and
  highest line count).
- **Draw digest:** `c22801e8d42a23515c99629c94cde35823b45c03fcdb2404d3d8805d8095ff53` (**944 lines**: 616
  Old English + 328 Latin; **37,499 chars**, 596–1,061 chars/page; full-res `5196 × 7520 px` JPEG Q92
  from 300 dpi uncompressed RGB TIFFs; 0 PUA, 0 empty lines, 0 Leiden brackets). Graphemic diplomatic
  transcription preserving `þ`, `ð`, `æ`, `ƿ`, `⁊`, `ꝥ`, `ꝑ`, `ꝓ`, `ꝰ`, combining tildes/macrons, and
  `U+2E4E` punctus elevatus; whitespace/NBSP collapsed per line and NFC-normalized.
- **Tier:** Tier 1 (`external-human-verified`).

Pinned CHURRO-DS `cbeaba69` audit (`n68-occc197-churro-audit.json`, 107 shards / 99,491 rows, **0**
`Old English` language records, **93,600** heldout dev/test perceptual pairs, peak RSS `2980.17` MB):
**0** `metadata_identifier_hits`, **0** `passage_hits` across 1,406 48-char anchors (stride 20),
**0/99,491** exact `image_byte_sha256_hits`, **0/780** `intradraw_matches` (1 borderline), **0**
`manifest_duplicates`, **0/93,600** `heldout_matches` (0 borderline), and 40 unrelated
`text_identifier_hits` (substring matches in `dta` and `fraktur`). Visual alignment verified on `8r`
(Latin-only), `32v` (bilingual), and `20r` (Old English-only). Exclude any model fine-tuned on Zenodo
21242748.

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n68_occc197_rsb.py --zip <bilingual_RSB_GT.zip> --metadata <BilingualRSB_metadata.csv> --out <stage> --keep`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-strata-ancient-n68-occc197-freeze.md).

## N69 — Sinai Arabic 423 Christian Arabic Menologion manuscript (A.D. 1626, Agapet / Zenodo 15473122)

Twenty two-page right-to-left microfilm openings of the 17th-century (A.D. 1626) Christian Arabic
Menologion of Antioch manuscript **Sinai Arabic 423** (St. Catherine's Monastery, Mount Sinai, Egypt),
drawn from the **Agapet (Christian Arabic HTR Model) Training Datasets** (Habib Ibrahim & Giovanni
DiRusso, University of Tübingen / Harvard University; [Zenodo 15473122](https://zenodo.org/records/15473122),
DOI `10.5281/zenodo.15473122`, CC BY 4.0, `Sin423 (17th cent).zip`, MD5 `c27b5ed444d587f27f330dc7684dce85`).
Hagiographical narratives (lives of saints, acts of apostles, martyrdom accounts, and homilies — non-scriptural
historical prose).

Draw digest `fc9658f91c0bec5901de890d2bfd9aa310636d6958fe7fe67ba86c0904ac4287` (893 lines, 59,630
reference characters, `1132 × 800 px`, `publish_image: false`). Deterministically selected evenly across
the 160 eligible openings (frame numbers `10..235`) out of 239 total JPG+PAGE-XML pairs: exact 2 non-empty
text regions in RTL reading order (right page top-to-bottom first, then left page top-to-bottom), `≥18`
lines per page, `≥40` lines and `≥2,000` characters per opening, zero PUA, zero editorial brackets or ASCII
punctuation, zero Latin letters, Arabic letter ratio `≥0.999`, and trailing lines are not bare ASCII
microfilm frame numbers. Tier 1 `external-human-verified` gold-standard expert-corrected transcriptions in
original-script Arabic Unicode (no transliteration); internal line whitespace collapsed to single spaces and
NFC-normalized; folio numbers and catchwords preserved when transcribed as lines. Byte-for-byte reproducible
across independent staging runs (`stage-1 == stage-2`).

Pinned CHURRO-DS `cbeaba69` audit (`n69-agapet-sinai-churro-audit.json`, audited as `N68` before
renumbering to `N69` with identical 20 image/truth byte pairs; 107 shards / 99,491 rows, `2,367`
Arabic-language records, `3,166` Arabic-script records, `46,800` heldout dev/test perceptual pairs,
peak RSS `3119.58` MB): **0** real Sinai/Agapet/Menologion/Catherine/DiRusso/UCL Arabe metadata hits
(all 543 raw hits are bare substring matches on `423` or 2 unrelated German `lohenstein_ibrahim_1673` hits),
**0** passage hits across 2,268 48-char anchors (stride 20), **0** exact image SHA-256 hits across 99,491
records, **0** intra-draw matches across 190 pairs (`9` borderline), **0** manifest duplicates, and **0**
heldout dev/test perceptual matches (`7` borderline). Exclude Agapet and any Christian Arabic HTR model
trained on Sinai Arabic 423 (Zenodo 15473122 / Transkribus Agapet suite).

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n69_agapet_sinai.py --zip <Sin423.zip> --download --stage <stage> --stratum N69`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-strata-africa-north-sahel-n69-agapet-sinai-freeze.md).

### `L46` — 18th-century German Kurrent manuscript (`FONDUE-DE-MSS-18`, 1st half 18th c.)

**Track 2 (`"track": "depth"`):** `German · 1500_1750 · handwriting` (`publish_image: false`).
Forty evenly spaced clean body pages (of 51 qualifying) from the first-half 18th-century German Kurrent
manuscript *Ausführlich Musicalisches Protocoll* (Luzerner Bibliothek; mentions 1725–1726, St. Leodegar in
Luzern, St. Gallen) in [`FoNDUE-HTR/FONDUE-DE-MSS-18`](https://github.com/FoNDUE-HTR/FONDUE-DE-MSS-18)
(commit `ca92a35cca1b89851233fbe29483bbea88d6479b`, v1.0, CC BY 2.0 annotations; Christoph Riedo &
Simon Gabay, University of Geneva).

Title page (`P1120111`), blank pages (`P1120112`, `P1120118`), and 3 pages with draft markers
(`P1120113`, `P1120117`, `P1120138`) are excluded. **1,406 lines, 78,125 characters** across 40 pages
(33–37 lines/page, 1,471–2,678 chars/page); canonical draw digest
`a7daf50bf96827bef76e9c0adf780efd55cfc9b5b51f997bb5b2a2fa57f776e7`
(`source-pairs.jsonl` sha256 `02f1be825bc327163123960af0488c1a8c36fdcd1756f4c89f2f891de309a01e`).
Text extracted deterministically from SegmOnto ALTO v4 XML in reading order (skipping
`QuireMarksZone`/`RunningTitleZone`/`NumberingZone` if tagged), NFC-normalized, NBSP mapped to ASCII space,
0 PUA codepoints, 0 manual edits.

Pinned CHURRO-DS `cbeaba69` audit (`l46-fondue-de18-churro-audit.json`, 107 shards / 99,491 rows,
23,382 German records, 93,600 heldout dev/test perceptual pairs, peak RSS `3162.38` MB): **0** metadata
identifier hits (494 unrelated text hits), **0** passage hits across 3,111 48-char anchors (stride 20),
**0** exact image-byte hits across 99,491 rows, **0** intra-draw matches across 780 pairs (`5` borderline),
**0** manifest duplicates, and **0** heldout dev/test perceptual matches (`2` borderline: `r=0.4857`,
`r=0.0091`). Exclude any `FONDUE-DE-MSS-18`-trained Kraken model from scoring on `L46`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-depth-l46-fondue-de18-freeze.md).

### `N70` — Classical Syriac Gospels (`ÖNB Cod. Syr. 1`, 1545 AD, Serto)

**Track 1 (`"track": "breadth"`):** `Classical Syriac · Syrj (Serto) · 1500_1750 · handwriting` (`publish_image: false`).
First Classical Syriac stratum in ArchiveOCRBench (`mena`, Levant/Mesopotamia literary tradition).
Twenty-nine strictly clean single-page folio sides (**527 MainZone lines, 25,565 characters**, `1953–1999 × 2338–2385 px`)
of Vienna, Österreichische Nationalbibliothek, MS **ÖNB Cod. Syr. 1** (Syriac Gospels copied in 1545 AD by
Moses of Mardin in Vienna), from [`HTR Winter School 2024 — Syriac, ÖNB Cod. Syr. 1`](https://zenodo.org/records/14714089)
(Ephrem Aboud Ishac, Christine Roughan et al.; Institute for Medieval Research, ÖAW; DOI
`10.5281/zenodo.14714089`, `CC BY 4.0` per Zenodo metadata; `CITATION.cff` lists `CC-BY-SA-4.0`).

Source archives verified by MD5: `page.zip` (`1e06e5814a3c08daf4e9158289231dc1`) and `images.zip`
(`a890f61ac5caa1a62c141327be56b696`). Deterministic selection keeps all **29** eligible folios of 140:
`MainZone` + optional `NumberingZone` only (no `MarginTextZone`, `MainZone-gold`, or untyped regions),
zero `unclear` tags, zero Latin/digits/brackets/PUA in `MainZone`, `≥15` `MainZone` lines, and Syriac letter
ratio `≥0.999`. Original-script Syriac Unicode (`MainZone` lines only in PAGE XML `ReadingOrder`, whitespace
collapsed, NFC-normalized, no vowel dots or qushoyo/rukokho dots, preserving syome, homograph/participle/pronoun
dots, and original Syriac punctuation). Canonical `gt_integrity.draw_digest`:
`a251e458f98712de9204a5e30457ad255dd40d6f6d3280d823df4b62c09d1396` (builder `draw_sha256`:
`7094a1a7a830a228b843e7ed7614cfa8d47eadff93081a478dcd49a0a6dacbde`; byte-equal across two staging runs).

Pinned CHURRO-DS `cbeaba69` audit (`n70-syriac-onb1-churro-audit.json`, 107 shards / 99,491 rows,
`0` Syriac-language records, `4` unrelated script-regex hits, `67,860` heldout dev/test perceptual pairs,
peak RSS `3171.91` MB): **0** metadata identifier hits, **0** text identifier hits, **0** passage hits
across 894 48-char anchors (stride 20), **0** exact image SHA-256 hits across 99,491 records, **0**
intra-draw matches across 406 pairs (`8` borderline), **0** manifest duplicates, and **0** heldout
dev/test perceptual matches (`0` borderline). Exclude *Vienna Syriac Gospels* (Transkribus public model)
and any HTR model trained on ÖNB Cod. Syr. 1 / `HTR-School-Vienna/2024--Syriac` (Zenodo `14714089`).

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n70_syriac_onb1.py --page-zip <page.zip> --images-zip <images.zip> --stage <stage> --stratum N70 --count 29`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-strata-asia-mena-n70-syriac-freeze.md).

## N71 — Cherokee Primer (1854, Park Hill, Mission Press; printed Cherokee syllabary)

Twenty secular printed pages (leaves `1–20`) of ***Cherokee Primer*** (Park Hill: Mission Press, Edwin
Archer, Printer, 1854; Cherokee Nation, Indian Territory / Oklahoma; Yale Collection of Western Americana,
Beinecke Rare Book and Manuscript Library, Call Number `Zc15 C5b 854ch`), paired with pinned
multilingual Wikisource (`wikisource.org`) ProofreadPage revisions under CC BY-SA 4.0 and rendered from
Wikimedia Commons [`File:Cherokee_Primer.djvu`](https://commons.wikimedia.org/wiki/File:Cherokee_Primer.djvu)
(5,092,902 bytes, SHA-1 `111582056a643476e967029b01da066d63f41992`, SHA-256
`ae64d4b1b9731b4fb42f88d5e62c812d57107016555d6123859f77ee666dacea`, `publish_image: false`).
Complementary to `N42` (handwritten Cherokee manuscripts).

- **Selection (20 of 24 leaves):** All twenty secular reading-primer pages (`1`: title page, `2`: full
  Cherokee syllabary chart, `3–5`: illustrated vocabulary tables, `6–19`: short reading lessons with
  woodcut illustrations and punctuation guide, `19–20`: Cherokee numerals 1–1000). Four pages (`1, 3, 4, 5`)
  are ProofreadPage quality `4` (double-validated) and sixteen (`2, 6–20`) are quality `3` (proofread).
  Leaves `21–24` (*Catechism* / `ᎠᏛᏛᎲᏍᎩ`) are excluded by Check 1 (non-scriptural/non-doctrinal exposure rule).
- **Draw digest:** `aea88a6ecdf14b704367882d03768a173f648300726728efdfd657a7522351cd` (**7,043** reference
  characters, NFC-normalized; `1600×2700` bounding box RGB PNGs via `ddjvu`). Deterministic extraction
  strips `<noinclude>` running headers/page numbers, `[[image:...]]` woodcut tags, `[[Category:...]]`, and
  `{{rule}}`/`{{nop}}`, unwraps `{{center}}`/`{{uc}}`, and flattens wikitables row by row; zero residual
  `< > { } [ ] |` markup. Two independent runs produced byte-identical `source-pairs.jsonl`
  (`stage-1 == stage-2`). Visual spot-check verified pages `1`, `2`, `5`, `16`, and `20`. Note: on page `2`
  (syllabary chart), the proofreader recorded one ASCII homoglyph `W` for printed Cherokee `Ꮃ` (U+13B3),
  retained verbatim as published on Wikisource.
- **Tier:** Tier 1 (`external-human-verified`).

Pinned CHURRO-DS `cbeaba69` audit (`n71-cherokee-primer-churro-audit.json`, audited as `N70` before
renumbering to `N71` with identical 20 image/truth byte pairs; 107 shards / 99,491 rows, **0** `Cherokee`
language records, **1** `script_regex` record, **46,800** heldout dev/test perceptual pairs, peak RSS
`3100.31` MB): **0** `metadata_identifier_hits`, **0** `passage_hits` across 230 48-char anchors (stride
20), **0/99,491** exact `image_byte_sha256_hits`, **0/190** `intradraw_matches` (`0` borderline), **0**
`manifest_duplicates`, **0/46,800** `heldout_matches` (`4` low-correlation borderline pairs against sparse
vocabulary pages `p03`/`p05`: max corr `0.1319`), and 5,887 unrelated substring `text_identifier_hits`
matching `primer` (e.g. `impact`, `spain`, `aldicam`, `codea`, `notarial`, `salamanca`, `reichsanzeiger`).

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n71_cherokee_primer.py --djvu <Cherokee_Primer.djvu> --revisions <revisions.json> --out <stage> --keep <kept>`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-strata-americas-oceania-n71-cherokee-primer-freeze.md).

### `E25` — 1940s Italian archival typescripts (`FONDUE-IT-PRINT-20`, Facchinetti memoirs)

**Track 2 (`"track": "depth"`):** `Italian · Latn · 1900_present · typescript` (`publish_image: false`).
Twenty body pages (**933 lines, 56,088 characters**, 26–62 lines/page, 1,474–3,747 chars/page) across four non-Pirandello archival typewritten memoirs by Bishop Camillo Vittorino Facchinetti, O.F.M. (*Archivio Storico provinciale dei Frati Minori di Lombardia*, Milan; 1936–1950, predominantly 1944–1950), from [`FoNDUE-HTR/FONDUE-IT-PRINT-20`](https://github.com/FoNDUE-HTR/FONDUE-IT-PRINT-20) (commit `3f8b19ed07146623ea03723745374a64a53b9b1f`, v1.0, CC BY annotations — `htr-united.yml` lists CC BY 4.0, README badge links CC BY 2.0; Maddalena Zaglio transcriber, Simon Gabay QC, University of Geneva).

Visual inspection of 4 pages (one per memoir) confirmed that despite the repository name, the Facchinetti files are authentic **degraded 1940s Italian archival typescripts** with verso show-through, `=` line-break hyphens, typed strike-outs (`[[...]]`), and handwritten author corrections/marginalia. Deterministic extraction from SegmOnto ALTO v4 XML in reading order (retaining `RunningTitleZone` title and `MarginTextZone` author insertions; skipping `NumberingZone` page numbers), horizontal whitespace collapsed (including NBSP), empty lines dropped, NFC-normalized, zero manual edits (~0.06% `I`-for-`l` typewriter/transcription quirk kept as published; occasional `⬪` illegible-character marker). Excludes the 5 Pirandello pages, 2 short title pages (`Come_mi_accadde` p. 2, `Le_mie_disavventure` p. 1), and `Maledizione_alla_guerra` p. 1 (Canadian Syllabics homoglyphs `ᑕ`, `ᗅ`, `ᗞ`). Canonical `gt_integrity.draw_digest`: **`f6179f3dfb778bdb9300e477a64127f320b5e3eec8081690d3459a05d5fd9d28`** (`source-pairs.jsonl` sha256 `8aee0801864a1dae42ee84355ba00f1b23d0695004f83a3670ad0490df9dc693`).

Pinned CHURRO-DS `cbeaba69` audit (`e25-fondue-it20-churro-audit.json`, 107 shards / 99,491 rows, `480` Italian-language records, `46,800` heldout dev/test perceptual pairs, peak RSS `3411.25` MB): `FONDUE-IT-PRINT-20` **is present in `train-00065-of-00101`** (26 metadata hits repo-wide including 5 Pirandello pages and excluded `Maledizione` p. 1; 203 passage hits across 2,200 48-char anchors; 0 exact `image_byte_sha256` hits due to re-encoding), **0** intra-draw matches (190 pairs, 0 borderline), **0** heldout dev/test perceptual matches (1 borderline), **0** manifest duplicates. Exclude **`CHURRO-3B`**, any **CHURRO-DS-trained model**, and any **`FONDUE-IT-PRINT-20`-trained Kraken model** from scoring on `E25`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-depth-e25-fondue-it20-freeze.md).
## N72 — Historical Croatian printed books (`hr.wikisource.org` `Provjereno`, 1889–1908)

Thirty-nine double-validated (ProofreadPage quality level 4 / `Kategorija:Provjereno`) pages across five
pre-1950 public-domain Croatian printed books published in Zagreb (1889–1908; 74,967 chars, all 1280 px wide),
paired with pinned `Special:PermanentLink` revisions from Croatian Wikisource (`hr.wikisource.org`, CC BY-SA 4.0)
and matching DjVu page scans from Wikimedia Commons / `hr.wikisource.org` (Public domain, `publish_image: false`).
First Croatian (and South Slavic Latin) stratum.

- **Selection (39 of 40 round-robin):** All five books with passing pure-prose `Provjereno` pages:
  Milivoj Šrepel, *Ruski pripovjedači* (Zagreb: Matica hrvatska, 1894; 28 pp.),
  Ivan Broz, *Hrvatski pravopis* (Zagreb: Kr. hrv.-slav.-dalm. zemaljska vlada, 1893; 7 pp.),
  Mirko Bogović & Milivoj Šrepel, *Pjesnička djela* (Zagreb, 1894; 2 pp.),
  Ferdo Šišić, *Hrvatska povijest. Drugi dio* (Zagreb: Matica hrvatska, 1908; 1 p.),
  and Tomislav Maretić, *Slaveni u davnini* (Zagreb: Matica hrvatska, 1889; 1 p.).
  Deterministic non-text shuffle (`sha256(f"hr-wikisource-print-1889-1908:{book}:{page}")`), pure-prose
  allowlist (>= 500 NFC chars, zero residual markup). Excludes 1 low-resolution (`width < 800 px`) scan
  (`ruski-pripovjedaci-1894-p010`, 500×789 px).
- **Draw digest:** `649da5ada0c8325f8ada6ff411786f191a62dde5444e1db9958e1450efd4a678` (builder
  `source-pairs.jsonl` SHA-256: `03aabc128a530e6c7d904fe0001083bbb800ce35e37d9bde636f7f4b8f5095a5`;
  byte-equal across two staging runs). NFC-normalized, all 10 Croatian diacritics (`č`, `ć`, `đ`, `š`, `ž`,
  `Č`, `Ć`, `Đ`, `Š`, `Ž`) represented; preserves historical pre-1892 etymological spellings and
  printed cross-page hyphenation fragments.
- **Tier:** Tier 1 (`external-human-verified`).

Pinned CHURRO-DS `cbeaba69` audit (`n72-hr-wikisource-churro-audit.json`, 107 shards / 99,491 rows,
`1` disjoint Croatian record, peak RSS `87.41` MB): **0** `passage_hits` across 2,928 48-char anchors
(stride 20), **0/99,491** exact `image_byte_sha256_hits`, **0/741** `intradraw_matches` (`0` borderline),
**0** `manifest_duplicates`, **6** unrelated substring `metadata_identifier_hits` (`broz`, `matica`),
and **854** unrelated `text_identifier_hits`. Heldout dev/test perceptual skipped via
`--skip-heldout-perceptual` (plain `python3` lacks `pyarrow`).

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n72_hr_wikisource_print.py <meta_dir> <out_dir> --keep`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-strata-europe-diaspora-n72-hr-wikisource-freeze.md).

## E26 — Early 20th-c. Brazilian Portuguese printed books (`pt.wikisource`, 1903–1928)

Track 2 (`"track": "depth"`) stratum **`E26`** (`Portuguese · Latn · 1900_present · standard print`, **40 pages**,
**230 lines/paragraphs, 45,020 chars**; `publish_image: false`; `source-pairs.jsonl` sha256
`49984901fe4c1cedb96586dcdb2d380f7aa03fbfae6328c346686fd698fdab81`):

- *A arte culinária na Bahia: (breves apontamentos)* by Manuel Querino (1928, Salvador, Bahia, *Papelaria Brasileira*, Public domain): 20 evenly spaced clean `q4` body pages (`960×1248 px`).
- *A bandeira nacional* by Eduardo Prado (1903, São Paulo, *Escola typographica salesiana*, Public domain): 20 evenly spaced clean `q4` body pages (`500×831 px`).
- **Source & licence:** Public-domain pre-1930 Brazilian editions on Wikimedia Commons; double-validated transcriptions from Portuguese Wikisource (`!Páginas validadas`, ProofreadPage quality level 4, pinned `Special:PermanentLink`), CC BY-SA 4.0.
- **Tier:** Tier 1 (`external-human-verified`). Zero raw wikitext markup (`{}<>[]`), NFC-normalized, pre-1943 Portuguese orthography preserved verbatim; small `Digitized by Google` margin watermark on `bandeira_1903` excluded by convention.

Pinned CHURRO-DS `cbeaba69` audit (`e26-pt-print-churro-audit.json`, 107 shards / 99,491 rows, `86` Portuguese records,
peak RSS `47.0` MB): **0** `metadata_identifier_hits`, **0** `text_identifier_hits`, **0** `passage_hits` across
1,729 48-char anchors (stride 20), **0/99,491** exact `image_byte_sha256_hits`, **0/780** `intradraw_matches`
(`28` borderline), **0** `manifest_duplicates`. Heldout dev/test perceptual skipped via `--skip-heldout-perceptual`
(plain `python3` lacks `pyarrow`).

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-depth-e26-pt-print-freeze.md).

### N74 — Nana Asmāʾu Hausa Ajami poetry (Sokoto Caliphate, 19th c. compositions)

N74 uses twenty-one full portrait pages (`pp. 2–22`; `349` lines, `23,991` chars, `2149×2665 px`,
Arabic/Ajami script ratio `1.000`) from an undated Sokoto History Bureau offset manuscript edition
(P.M.B. 2180, Sokoto, Nigeria) of three classic 19th-century Hausa Ajami poems by **Nana Asmāʾu bint
al-Shaykh ʿUthmān ibn Fūdī** (1793–1864): *Godaben Gaskiya* (*The Authentic Path*, composed c. 1842;
`pp. 2–10`, 9 pages, excluding the decorative salmon cover page 1), *Tabbat Haqiqan 1* (*The Absolute
Truth 1*; `pp. 11–20`, 10 pages), and *Wa’azi* (*Admonition*; `pp. 21–22`, 2 pages). The pin marks
Sokoto, Nigeria ([GeoNames 2322909](https://www.geonames.org/2322909/sokoto.html)). Completely disjoint
from `N15` (Aliyu Namangi, *Infiraji 4*, 20th c., Zaria).

Oreen Yousuf and colleagues released the original page PNGs and manually transcribed diplomatic ALTO
XML files in the *Ajami Handwritten Text Recognition Dataset* v2 (CC BY 4.0;
[Zenodo 20392539](https://zenodo.org/records/20392539#description); protocol
[LREC 2026](https://aclanthology.org/2026.lrec-1.253/)). The benchmark preserves the original Arabic
script, extended Hausa Ajami Unicode letters and vocalization (e.g. `U+0872`, `U+08BD`), catchwords,
and page numerals in manual ALTO line order, NFC-normalized. Model-scoped exclusion: exclude
Hausa/Ajami HTR models trained on Zenodo `20392539` or `15691686`.

- **Tier:** Tier 1 (`external-human-verified`).
- **Source archive:** `Hausa.zip` (MD5 `16a4453e6a8192c88b6a071bcb79e2d9`, `14,230,555,034` bytes).
  The three `manual/` directories were extracted directly via HTTP Range requests with ZIP CRC32
  validation without downloading the full 14.23 GB archive.

Pinned CHURRO-DS `cbeaba69` audit (`n74-hausa-ajami-churro-audit.json`, audited as `N73` before
renumbering to `N74` with identical 21 image/truth byte pairs; 107 shards / 99,491 rows, **0** `Hausa`
language records, **49,140** heldout dev/test perceptual pairs, peak RSS `3151.08` MB): **0**
`metadata_identifier_hits`, **0** `passage_hits` across 544 48-char anchors (stride 20), **0/99,491**
exact `image_byte_sha256_hits`, **0/210** `intradraw_matches` (`5` borderline), **0**
`manifest_duplicates`, **0/49,140** `heldout_matches` (`1` low-correlation borderline pair:
`waazi_p02` vs `dev-00002-of-00003.parquet` row `785`, Hamming `115`, `r=0.3177`), and 2 unrelated
`text_identifier_hits` (`laliberte/train_1528`, `newseye-fre/18980115_1-0001`).

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n74_hausa_ajami_nana_asmaau.py <raw-dir> <stage-dir>`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-strata-africa-n74-hausa-ajami-freeze.md).

## N73 — 10th-century CE Byzantine Greek minuscule (*Codex Palatinus graecus 23*, *Anthologia Palatina*)

Forty single-page 10th-century CE (c. 900–1000 CE, Constantinople) Byzantine round minuscule parchment folios
of **Codex Heidelbergensis Palatinus graecus 23** (*Anthologia Palatina* / Greek Anthology,
[`doi:10.11588/diglit.3449`](https://doi.org/10.11588/diglit.3449)), paired with manually corrected
eScriptorium ALTO v4 XML transcriptions from
[`htr_cpgr23`](https://gitlab.huma-num.fr/ecrinum/anthologia/htr_cpgr23) (Maxime Guénette, Mathilde Verstraete,
Alix Chagué & Marcello Vitali-Rosati; Canada Research Chair on Digital Textualities, CC BY 4.0;
`htr_cpgr23-master.tar.gz`, `158,648,382` bytes, SHA-256
`36cce469bb493837c4a3b783990d237c288499faee365c6192891f4ed6955d70`; `publish_image: false`).
**First `0–1000 CE` Greek manuscript stratum** (joining `N58`, `N62`, and `N68` in `0_1000`, and `N57` in `pre0`).

- **Selection (40 of 66 paired folios):** Excludes 4 XMLs without paired JPGs
  (`cpgraec23-0174/0189/0190/0191.pdf_page_1`) and 4 folios with 0 `MainZone`-labeled lines (`177`, `235`, `236`, `241`).
  From the 62 remaining folios (`>=20` `MainZone` lines, 0 PUA), selects the **40 folios with the fewest
  `MarginTextZone` lines** (`0–8` excluded margin lines; tie-broken by scan filename) to minimize marginalia noise
  under the `MainZone`-only reading convention. Original JPEG bytes copied verbatim (`3242×5052` / `3269×5080 px`).
- **Stats:** **40 folios**, **1,716 `MainZone` lines** (`139` margin lines excluded), **60,760 chars**;
  **0 PUA**, **0 empty lines**. Preserves diplomatic polytonic Greek (`σ` throughout, never `ς`), unresolved
  abbreviations, normalized middle dot `·` (`U+00B7`), and documented structural symbols (`⁛` `U+205B`,
  `⋇` `U+22C7`, `※` `U+203B`, `∻` `U+223B`).
- **Draw digest (`source-pairs.jsonl` SHA-256):** `39d4909dc6a8c5321899740f2f1a414e8a2815a7b5f70b6439b61a37c47f1501`.
- **Tier:** Tier 1 (`external-human-verified`).

**CHURRO-DS `cbeaba69` overlap & model exclusions (`n73-cpgr23-churro-audit.json`):** Full audit across all
107 shards / 99,491 rows (including heldout dev/test perceptual check via `torch-env/bin/python`; peak RSS
`3065.27` MB) found **40/40 exact `image_byte_sha256_hits`** (**31** `train-00069-of-00101`, **4** `dev-00001-of-00003`,
**5** `test-00001-of-00003`), **9/9 `heldout_matches`**, **24 `metadata_identifier_hits`** (`heidelberg/cpgraec23_*`),
`259` `text_identifier_hits`, `0/2,337` `passage_hits`, `0/780` `intradraw_matches` (`104` borderline),
and **0 `manifest_duplicates`**. Per Rule 6, this stratum uses the original upstream `htr_cpgr23` deposit only.
**Excluded from scoring on N73:** `CHURRO-3B`, any CHURRO-DS-trained model, Meleagre HTR models
(`Meleagre-NFC`, `Meleagre-NFD`, `Meleagre-NFD-finetuned`), and any model trained on `htr_cpgr23` / `CPgr23`.

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n73_cpgr23_anthology.py --archive <tar.gz> --out <out_dir> --keep`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-strata-ancient-n73-cpgr23-freeze.md).

## E27 — Mid-19th-c. Dutch printed books & periodicals (`nl.wikisource`, 1848–1853)

Track 2 (`"track": "depth"`) stratum **`E27`** (`Dutch · Latn · 1750_1900 · standard print`, **40 pages**,
**109 paragraphs, 60,910 chars**; `publish_image: false`; `source-pairs.jsonl` sha256
`4fd2487a82cfcc3e36fa6f92c6e04ce71ca7c5bb840ba8b8cf4cf63cc0446c2c`):

- *Album der Natuur* (1852–1853, Haarlem, *A. C. Kruseman*, Public domain): 20 evenly spaced clean `q4` body pages (`1280×2007–2060 px`, 42,669 chars, 62 paragraphs).
- *Wij leven in de natuur en moeten haar kennen* by Dr. E. H. von Baumhauer (1848, Amsterdam, *Ter Stads-Drukkerij*, Public domain): 20 evenly spaced clean `q4` body pages (`500×784–960×1500 px`, 18,241 chars, 47 paragraphs).
- **Source & licence:** Public-domain mid-19th-c. Dutch editions on Wikimedia Commons; double-validated transcriptions from Dutch Wikisource (`Categorie:Wikisource:Gevalideerd`, ProofreadPage quality level 4, **2 distinct human contributors verified per page**: `Dick Bos` and `WeeJeeVee`; pinned `Special:PermanentLink`), CC BY-SA 4.0.
- **Tier:** Tier 1 (`external-human-verified`). Zero raw wikitext markup (`{}<>[]`), NFC-normalized, pre-1947 Dutch orthography preserved verbatim; small `Digitized by Google` margin watermark on `baumhauer-1848` excluded by convention.

Pinned CHURRO-DS `cbeaba69` audit (`e27-nl-print-churro-audit.json`, 107 shards / 99,491 rows, `6,278` Dutch records,
peak RSS `2,896.27` MiB): **0** `metadata_identifier_hits`, **9** generic `text_identifier_hits` (unrelated `voc`/`arletta`/`laliberte`/`impact` rows), **0** `passage_hits` across
2,425 48-char anchors (stride 20), **0/99,491** exact `image_byte_sha256_hits`, **0/780** `intradraw_matches`
(`1` borderline), **0** `manifest_duplicates`. Perceptual comparison with the 2,340 held-out development and test images found zero matches and zero borderline pairs in 93,600 comparisons.

The periodical also belongs to the Biodiversity Heritage Library bulk collection. Exclude models trained on the full collection or on either selected edition when reporting an independent E27 score.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-depth-e27-nl-print-freeze.md).

## N75 — Newar (Nepal Bhasa) Pracalit Manuscript (*Vetālapañcaviṃśati*, HS. Or. 6414, 1675 CE)

Forty single-page landscape pothi folio sides of **Staatsbibliothek zu Berlin, MS HS. Or. 6414** (*Vetālapañcaviṃśati*, Newar, dated 1675 CE), paired with manually transcribed Transkribus GT PAGE XML from Dr Alexander O'Neill (SOAS University of London), [`OCR model for Pracalit for Sanskrit and Newar MSS 16th to 19th C., Ground Truth`](https://zenodo.org/records/6967421) ([`doi:10.5281/zenodo.6967421`](https://doi.org/10.5281/zenodo.6967421), CC BY 4.0 per Zenodo record metadata; `export_job_3435367.zip`, `503,947,549` bytes, MD5 `76d464a6b656482b7c0594c0cb37fb18`; transcription aided by unpublished materials from Dr Felix Otter, Philipps-Universität Marburg; `publish_image: false`).
**First Newar (`new`) and first Pracalit / Newa (`Newa`) script stratum** in ArchiveOCRBench (`south_asia`, `1500_1750`).

- **Selection (40 of 195 strictly clean folios out of 213 `MS B Vetala 6414-*` pages):** Evenly spaced across the eligible pool. Excludes `Madhyama Svayambhupurana` (2-folio openings, 62/102 pages mixed with Devanagari), `Hitopadesa` (mixed Newar/Sanskrit, 29 pages), and Cambridge `MS Add. 1322` (`p*.jpg`, carries CC BY-NC 3.0 copyright banner and ruler). Filter requires `TranskribusMetadata status="GT"`, single `TextRegion`, exact 6 lines, zero `unclear` tags, and 100% pure Pracalit / Newa Unicode (`U+11400–U+1147F`) plus whitespace (0 Devanagari, 0 Latin, 0 digits, 0 PUA). Original JPEG bytes copied verbatim (`998–999×320–324 px`).
- **Stats:** **40 folios**, **240 lines**, **13,780 chars**; **0 PUA**, **0 empty lines**. Preserves original-script Pracalit / Newa Unicode (*scriptio continua*; marginal folio numerals outside the single main `TextRegion` excluded; internal whitespace collapsed and NFC-normalized).
- **Draw digest (`gt_integrity.draw_digest`):** `5de41aa2c2ed7126b60e4ec8532033717d1e682c51c483f782cc9a02acb05d6c`; builder `draw_sha256`: `c3170678a40bcd162d7c88e4123ffe2d2a1294b5efa33ef4c66fecff3223c8a9`.
- **Tier:** Tier 1 (`external-human-verified`).

**CHURRO-DS `cbeaba69` overlap & model exclusions (`n75-newar-vetala-churro-audit.json`):** Full audit across all 107 shards / 99,491 rows (including heldout dev/test perceptual check via `torch-env/bin/python`, `93,600` pairs; peak RSS `3306.34` MB) found **286 `metadata_identifier_hits`** (`228` train, `28` dev, `30` test; `pracalit` upstream pool), **351 `text_identifier_hits`**, **118 `script_regex_records`** (`U+11400–U+1147F`), **13/40 exact `image_byte_sha256_hits`** (**10** train in `train-00098-of-00101` and `train-00100-of-00101`, **1** dev in `dev-00002-of-00003`, **2** test in `test-00002-of-00003`), **3/3 `heldout_matches`** (`sbb-hsor6414-0086`, `sbb-hsor6414-0140`, `sbb-hsor6414-0160`; `0` borderline), **0/338 `passage_hits`**, **0/780 `intradraw_matches`** (`0` borderline), and **0 `manifest_duplicates`**. Drawn strictly from the original Zenodo `6967421` deposit.
**Excluded from scoring on N75:** `CHURRO-3B`, any CHURRO-DS-trained model, Alexander O'Neill's Transkribus PyLaia model (`model_id=41561`), and any model trained on Zenodo `6967421` / HS. Or. 6414.

Rebuild: `python3 ArchiveProcessor/scripts/segbench/corpus/n75_newar_vetala.py --archive <export_job_3435367.zip> --stage <stage_dir>`.

[Pre-freeze audit](../../../execution-plans/items/W52.bench-expand-slices/20261219-W52.bench-expand-strata-asia-mena-n75-newar-freeze.md).
