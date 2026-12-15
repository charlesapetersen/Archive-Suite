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

## Retained inventory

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
