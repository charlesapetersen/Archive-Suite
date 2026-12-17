# OCR reference integrity audit · 2026-12-14

**Withdrew 21 of 56 extension strata.** The extension went from 2,105 to 1,400 pages.
All 35 remaining strata have 40 pages each. The separate 895-page baseline is unchanged.
The two manifests now cover 2,295 pages. No reader ran during this audit.

## Scope and decision

Starting at `f9cb764a415aa2baafb1b703b60d72ee4db33832`, inventory all manifest rows
by stratum and page, cross-check the full corpus README and review the 161 Python
files under `ArchiveProcessor/scripts/segbench/corpus/` for reference inputs,
including local file reads, embedded substitutions, additions, page-specific
rules and helper imports. Trace downloaded text to its publisher separately from
locally written output, OCR replies and copies used for scoring. Count full strata
before grouping by language, period or format. The four owner-reported strata
were the only extension draws below 20 pages.

A published starting text alone was insufficient. Withdraw the entire draw if the
builder supplied a reading missing from the external transcription, even one
folio or word. A scan may justify excluding a page. It cannot supply the answer.
Keep mechanical rendering of published markup, reading order and Unicode
normalization when they introduce no independent reading. This review checks source
records, extraction code and available cached evidence. It did not re-download every
edition or independently certify the work of every external contributor.

## Withdrawals and evidence

Look up the named modules and symbols at the starting commit. No withdrawn
reference text is distributed here. The first four builders paired PDF excerpts
with locally supplied text files. The owner confirmed agent authorship or correction.

| Draw | Pages | Evidence |
|---|---:|---|
| L24 Papiamento | 5 | `l24_arubasche_courant.py` accepted a reference folder. |
| E19 London Persian | 9 | `e19_london_qanun.py` paired excerpts with local text. |
| L18 Yoruba | 8 | `l18_abeokuta_newspaper.py` read local text for the excerpts. |
| N41 Amharic | 3 | `n41_berhanena_selam.py` used local files as the reference. |

**Fourteen further draws contained local textual changes** (560 pages).
The code establishes the change even where the person or model behind it is unknown.

| Draw | Evidence in the builder |
|---|---|
| E2 English | `e2_loc_letterpress.reference` supplied a reading for an uncertain word on 1490150a. |
| E4 French and Italian | `SCAN_READINGS` substituted four readings. |
| E5 German | `restore_printed_text` changed a name and word divisions. |
| E6 Arabic | `SCAN_CORRECTIONS` changed the published readings. |
| E7 Russian | `SCAN_CORRECTIONS` amended the text including punctuation. |
| E8 Greek | `SCAN_READINGS` altered folio and Latin text. |
| E9 Hebrew | `e9_wikisource_hebrew` restored absent headers and punctuation. |
| E12 Chinese | `scan_furniture` supplied running text and folios from the gazette scans. |
| L10 Polish | `page_truth` supplied running heads for 19 pages. |
| N7 Japanese | `n7_meiji.CORRECTIONS` replaced volunteer readings and inserted missing words. |
| N8 Persian | `VAQAYE_ISSUE_HEADERS` supplied issue headers. |
| N9 Korean | `restore_folio` inserted missing folios. |
| N16 Armenian | `n16_kurghinian.reference` computed a folio when upstream lacked it or differed. |
| N20 Tamil and English | `n20_nicholas.CORRECTIONS` inserted words including a missing negation. |

**Three precautionary withdrawals** (120 pages) involved page-specific decisions
about visible marks. They fail the same independence standard. This evidence alone
does not establish agent transcription of the body text.

| Draw | Evidence in the builder |
|---|---|
| L13 Spanish | `FOOTNOTE_MARKS` supplied five markers absent from Wikisource. |
| L14 Hawaiian | `SPLIT_WORD_SUFFIX_LENGTHS` specified five page-boundary splits and hyphenation. |
| N23 Thai | `n23_siamese_diplomacy.reference` inserted a footnote separator on page 22. |

Removed the associated scores, including the later Greek and Hebrew PaddleOCR
results in `1b8fe5ef9`. Mixed reports retain eligible draws only. Also removed
the already inactive First Folio and English classics diagnostic builders and
results for scan-derived page numbers and Shelley footers. These old uses of
E1 and E2 do not count toward the 705 withdrawn pages. E10, L22, N13, N21,
N27, N28 and N36 had no active rows and remain outside the results.

## Batch 1 rebuilt draws

On 2026-12-14, six new draws readmit **208 of the original 240 images**.
The initial withdrawals above remain the historical record. With the later
40-page L34 addition, the extension now has 1,648 pages in 42 strata.
Together with the unchanged 895 it covers 2,543 pages. The other 15
withdrawn draws remain out.

| Draw | Kept | Excluded from the old draw |
|---|---:|---|
| L13 Spanish | 35 | Folios 6, 53, 55, 85 and 121 have footnotes whose markers were supplied locally. |
| L14 Hawaiian | 35 | Pages 301, 323, 427, 467 and 503 touch the five disputed boundaries. Neither side of those boundaries is retained. |
| N23 Thai | 37 | Pages 18, 19 and 22 contain footnotes. Removing all three avoids supplying numbering or separators. |
| E2 English | 39 | The American Memory XML leaves a letter uncertain on 1490150a. |
| E4 French and Italian | 35 | Sieyès 2 had local note markers. Sieyès 9, Alhaiza 37 and 132 and Vigoni 45 had substitutions. |
| E5 German | 27 | Liebig 17, 88, 108, 128, 137 and 148 and Wegener 53, 77, 113, 130, 157 and 173 had reconstructed word divisions. Wegener 68 had a name change. |

Selection used the original revision and image identifiers and the prior
extraction rules to identify exclusions before scoring. No scan or reader
reply supplied text. [Reconstruction instructions](README.md#six-rebuilt-print-draws)
describe the edition checks, licences and markup handling. All 208 image
hashes match the original draw. The 181 non-German references reproduced
their old hashes from the external editions. All 27 German texts changed.
The builder uses only the Wikisource body, so it supplies neither the page
number nor the running title. The retained body bytes agree with the old
body after the first line is removed. Readers that include headers can
therefore lose points. No page was chosen by its score.

[Offline results](ext-clean-print.md) use matching cached replies. The
draw minimum applies to E4 as a whole. Paris and Milan are separate map
locations within that draw.

## Batch 2 rebuilt draws

On 2026-12-14, **205 of 240 pages** qualified across all six draws.
The extension now covers **1,853 pages in 48 strata**, or **2,748 pages**
with the original 895. Nine of the 21 withdrawn draws remain out.
The initial withdrawal and Batch 1 counts above describe earlier snapshots.

| Draw | Kept | Exclusions by source and page ID suffix |
|---|---:|---|
| E6 Arabic | 30 | Money 005, 007, 014, 026, 032 and 033 and Opinions 024 had local changes. Money 015, 024 and 035 also had notes requiring markers. |
| E7 Russian | 33 | Isis 006, 063, 115 and 117 and Sea 004 and 006 contain notes, including the changed punctuation on Isis 115. Isis 019 has an editorial comma. |
| E8 Greek | 35 | Axiotis 002 and 057 and Karyotakis 055, 072 and 105 had changed readings or folios. |
| E9 Hebrew | 35 | Hyman I 073 had a supplied opening, Luzzatto 003 had reconstructed citations, and Hyman III 251 and Romanelli 020 and 021 have notes. Romanelli 021 also had changed punctuation. |
| E12 Chinese | 32 | Issue 01 page 09 marks missing text. Issue 02 pages 02, 05–08 and issue 11 pages 05 and 09 contain notes or editorial alternatives. |
| L10 Polish | 40 | None. The memoir has complete body text without the 19 supplied running heads. |

The [reconstruction](README.md#second-batch-of-rebuilt-print-draws) selects
pages by source identity and markup before scoring. It reads only published
revisions. All image hashes match the original manifest at `f9cb764a4`.
All 30 Arabic and 35 Greek references, five Hebrew references and 21 Polish
references reproduce their earlier hashes. The other 114 differ after
removing local additions and retaining the published bodies and punctuation.
The seven bilingual Hebrew pages each bind two validated revisions.
Missing furniture alone does not disqualify an intact body, following the
Batch 1 German convention. Readers returning extra material may lose points.

[Offline measurements](ext-clean-print-b2.md) use the retained images and
newly extracted text. No reader output influenced eligibility or supplied
a reference. Earlier scores on the withdrawn draws remain superseded.

## Batch 3 rebuilt draws

On 2026-12-16, **153 pages** from four withdrawn draws qualified. The
extension then contained **2,006 pages in 52 strata**. With N7 it contains
2,029 pages in 53 strata, or 2,924 with the separate 895-page baseline. The initial withdrawal and earlier batch
counts are historical snapshots.

| Draw | Kept | Selection and extraction |
|---|---:|---|
| N8 Persian | 37 | Exclude Vaqaye leaves 063, 065 and 139, whose issue headers were supplied locally. |
| N9 Korean | 40 | Use the published body for all four editions. The old extraction supplied running titles or folios on 29 pages. |
| N16 Armenian | 40 | Keep the published verse and headings. Drop the computed folio on every page. |
| N20 Tamil and English | 36 | Exclude Nicholas PDF leaves 145, 155, 156 and 158, whose published readings were changed locally. |

The rebuild reproduced all 153 historical image digests. Eighty-four
reference digests reproduce the earlier bytes directly from their publisher
revisions. The other 69 differ after taking the Korean and Armenian bodies
without local page furniture. The sources and licences appear in the
[reconstruction instructions](README.md#third-batch-of-rebuilt-print-draws).
No OCR reply or score influenced page selection or extraction.

**N7 was withdrawn on that date** and is replaced by the new draw below.

[Offline results](ext-clean-print-b3.md) cover 387 existing replies.
The cached data continue to describe the original attempt settings.
The scores are calculated on the rebuilt references.

## N7 replacement draw

On 2026-12-16, a new **23-page** N7 draw replaced the withdrawn Meiji
spreads. It comes from Endō Ryūkichi's 1905 *Kokkaron*, a different work and
edition from the retired draw. The [reconstruction](README.md#n7--meiji-vertical-print-endōs-kokkaron-1905)
lists the facsimile, revisions and rules. The pre-freeze checks were:

1. **Source exposure.** A non-canonical political treatise. Web searches for
   the title with the author and for a distinctive passage found the text only on
   Japanese Wikisource. Undisclosed training exposure to Wikisource is
   unknown, as for the other Wikisource draws.
2. **Training splits.** The title, the NDL identifiers `783107` and `868693`
   and `Kokkaron1905` gave no match in the NDL OCR dataset part 1 and part 2
   inventories, the NDL historical metadata, or the CODH 2019 title list.
   The CHURRO overlap checker found no exact or perceptual match among the
   895 baseline images, the 40 retired N7 images and the 512 active extension
   images recoverable from the cache.
3. **Duplicates.** No image digest matches the active manifests or the
   retired N7 manifest. The extension manifest tests pass with the draw
   admitted, including the duplicate-work checks.
4. **Coverage.** A like-for-like Japanese replacement in Japan. The two
   other Japanese strata are different works.
5. **Ground truth.** Unmodified publisher revisions, extracted by script. The
   [review record](../../scripts/segbench/corpus/gt_review.json) pins the draw.

The replacement N7 draw is scored on all 23 pages by CHURRO-3B
([91.84% strict NES / 96.26% word F1](ext-b3-churro-3b-20261216.json)),
PaddleOCR-VL-1.6 ([95.36% strict NES / 97.49% word F1](ext-b7b-paddle-20261217.json)),
and Gemini 4 Hydrogen Low ([95.22% strict NES / 98.67% word F1](ext-n7-hydrogen-20261217.md)).
The saved N7 replies from the retired Meiji spreads remain unused; GPT-6.2 Sol
backfill on the new page images is optional.

## Retained inventory at the initial audit

The [review record](../../scripts/segbench/corpus/gt_review.json) maps each draw
to the publisher, link field, expected host and exact manifest digest. The
[corpus notes](README.md) give the extraction and licensing details.

| Strata | External source |
|---|---|
| E1, E3 | EEBO-TCP administrative print and Library of Congress By the People respectively |
| E11, E13 | Reshef and Gutschow YidTakNL v1 and Minna de Honkoku |
| E16, E18 | HistoriKorpus v2 and Aozora Bunko |
| L15, L16, L17 | Danish National Archives DiEm HTR, CIESAS Amoxcalli and IsiXIT via EMANDULO |
| L19, L21 | Livingstone Online and State Library of New South Wales via FromThePage |
| N10, N14 | Center for Language Engineering DUTI and Beta maṣāḥǝft |
| N15, N45, N48 | Yousuf et al., Ajami HTR v2 |
| N26, N35, N38, N40 | Coptic Scriptorium, Corpus Cyrillo-Methodianum Helsingiense, Dilhara and Jayatilleke Sinhala Acts, RASAM |
| E15, E17, L27 | Wikisource revisions in English, Swahili and Swedish |
| N11, N12, N22, N25 | Wikisource revisions in Bengali, Vietnamese, Gujarati and Javanese |
| N29, N30, N31, N32, N33, N34, N37, N39 | Wikisource revisions in Malayalam, Odia, Kannada, Telugu, Hindustani, Welsh, Balinese and Tagalog |

### File and transformation checks

- E3 reproduced 40 of 40 reference hashes from the two Library of Congress CSV archives.
  E11's 40 kept pairs matched their hashes. The original download directory was unavailable.
  The builder checks the published export filenames, deposit and approved bytes before copying.
- E13 reads completed transcription members from a revision-specific ZIP. It repairs
  an unclosed markup delimiter without changing the words. The builder now checks
  the archive digest. N10 checks raw DUTI text and images against reviewed hashes
  before normalization. N35 uses a single published, hashed Kielipankki text.
  The historical Florentine Codex adapter reads a pinned Zenodo export and supplies
  no active L16 pages.
- N11's reconstruction script was in the private source cache. It is now tracked and
  checks each validated revision link and rendered digest. N11 and E15 render
  footnote markup consistently. E17 and L27 use MediaWiki revision records.
  L17 uses an externally edited typescript. L21 uses the volunteer's reading from
  the published notation. N26 excludes disputed pages without supplying replacements.
- The [baseline table](README.md#what-is-frozen) accounts for L1–L9 and N1–N6.
  The 18 source adapters use external data. L9 alone has fewer than 20 pages
  (15 published NewsBench texts). The minimum applies to the extension.
  Separate model-assisted L4 cell experiments and private Truth96 do not supply
  reference text to either public manifest. This audit does not certify those experiments.

## Admission and publication

1. Establish an independent human transcription from the publisher's documentation.
   Record the edition or revision, link, licence, extraction procedure and hashes.
   If evidence is missing, skip the source. Never have an agent write, check or fix text.
2. Review the builder and compare its deterministic output with the external edition.
   Require 20 distinct pages minimum, normally 40. In `gt_review.json`, record
   `gt_origin` as `external-human-verified`, the publisher, URL field and host,
   and `gt_integrity.draw_digest(rows)` for that stratum. This SHA-256 covers every
   field in the sorted canonical JSON lines including the final image and text hashes.
3. Review changed Python files, including helpers and tests, and the full README.
   Update only the corresponding SHA-256 entries after review. Even innocuous edits
   require review so a renamed reader or a euphemism cannot bypass a phrase check.
   Never bulk-approve a candidate manifest or refresh checksums just to pass tests.
   Hashes detect changes. They cannot establish authorship or protect against a
   reviewer approving false evidence.
4. Run the corpus and ArchiveOCRBench test suites, rebuild with
   `python3 ArchiveOCRBench/build.py`, then run it with `--check`.
   Freeze and publication check the complete registry. Scoring snapshots may
   select whole approved draws. The site test reconciles coverage, score counts
   and map entries with the manifest, and the suite health gate runs it offline.
