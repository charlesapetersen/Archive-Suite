# N13 and N21 pre-freeze source receipt

2026-12-14 · Incoming manifest at `abb9bd2c3` · N13 and N21 retired pending eligible replacements.

## N13 · Classical Syriac Serto handwriting

1. **Source exposure.** ÖNB Cod. Syr. 1 is a Gospel manuscript. The lead from the Digital Syriac Corpus supplies edited text, but no verified page-aligned reference for an eligible Serto witness was found. The Bar Hebraeus chronography has multiple searchable editions and translations. The new manuscript-based edition is listed as in progress. The openly released Alqosh 65 letter supplies seven pages in East Syriac Madnḥaya, leaving the Serto gap unresolved. [Vienna manuscript and training project](https://www.oeaw.ac.at/imafo/read/winter-school-of-htr-of-medieval-documents-2024-growth-and-vision-for-the-future) · [Digital Syriac Corpus](https://syriaccorpus.org/) · [Chronography editions](https://www.syri.ac/bhchronicles) · [Editions in progress](https://syri.ac/editions/table) · [Alqosh 65 data card](https://huggingface.co/datasets/nomikos-project/syriac-manuscript-htr).
2. **Upstream training splits.** The Vienna team used the source dataset to train and validate its public Transkribus Serto model. The team discloses the manuscript but the evidence here does not assign each sampled N13 page to a training or validation split. The original freeze records no Syriac or Cod. Syr. 1 entry in its CHURRO-DS inventory check. VietAge-OCR, CHI-KNOW-PO and ALL-BDRC cover Vietnamese, Chinese and Tibetan sources respectively. The absence of an eligible new Serto draw leaves page-level overlap checks for a future candidate. [N13 freeze and overlap record](../../../execution-plans/items/W52.bench-lang-script-expand.md#n13-syriac-manuscript-freeze--2026-12-13).
3. **Duplicate works and editions.** No successor was added. The duplicate-work regression and checked-in manifest validation exercised shared source identities, edition URLs and hashes.
4. **Wave 5A and the cap.** Retirement leaves a Serto handwriting gap in Upper Mesopotamia and adds zero sources. A matching successor would retain the language and script of the existing slot. No Wave 5A allocation or European-language allowance is consumed.

## N21 · Tibetan Uchen

1. **Source exposure.** The outgoing forty pages come from Tsongkhapa’s widely circulated *Collected Works*. Digital Tibetan Archives Bonn is the best lead for noncanonical Tibetan legal records. Its catalogue describes licensed scans and some transcriptions, and the indexed Kundeling ID 54 entry confirms that one record has a diplomatic text. Direct requests for the catalogue, API and sampled record pages returned HTTP 403, so the scans and transcripts could not be paired and verified locally. The Tibetan Law resource supplies extracts and translations. Schuh's Ladakh catalogue describes transcriptions and facsimiles, but no openly reusable page-paired draw was established. The separate BDRC OCR test release gives anonymous page IDs without titles or shelfmarks, leaving the source-text and underlying image rights checks unresolved. [CrossAsia collection and licence](https://iiif.crossasia.org/s/dtab/) · [Indexed Kundeling entry](https://iiif.crossasia.org/s/dtab/manifests/821198) · [Tibetan Law texts](https://tibetanlaw.site.ox.ac.uk/texts) · [Schuh's edition record](https://tibetinstitut.de/schuh-ladakhurkunden/) · [BDRC test card](https://huggingface.co/datasets/BDRC/tibetan-ocr-benchmark).
2. **Upstream training splits.** All forty retired pages have source version `MW635` in the single `train` split of the pinned ALL-BDRC release. OTDO pairs transcriptions with BnF and British Library Dunhuang scans, but the published DTDD study names those same holdings and gives no shelfmark-level inventory to clear the candidate leaves. The anonymous BDRC test IDs are reported held out of one BDRC model's training. That report does not establish work and edition independence from the upstream releases. No new candidate reached the page-level check against ALL-BDRC, CHURRO-DS or relevant Transkribus disclosures. VietAge-OCR and CHI-KNOW-PO are out of scope for Tibetan archival records by language and source inventory. [Pinned ALL-BDRC data](https://huggingface.co/datasets/BDRC/ALL-BDRC-alignments/tree/3b00426aa9aa3821492a819e7a798e7a5572fa77) · [OTDO](https://otdo.aa-ken.jp/) · [DTDD study](https://www.preprints.org/manuscript/202610.2885) · [BDRC training disclosure](https://huggingface.co/BDRC/tibetan-ocr#training-data).
3. **Duplicate works and editions.** No successor was added. The manifest remained subject to the same duplicate-work and digest checks against the baseline and the rest of the extension.
4. **Wave 5A and the cap.** Retirement leaves a Tibetan Uchen gap on the Tibetan Plateau. It adds zero sources and leaves the Wave 5A rotation and European-language count unchanged. A documentary manuscript successor would preserve Tibetan language coverage and would need an explicit change of medium.

## Substitution leads

| Stratum | Current blocker |
| --- | --- |
| N27 | The *Título de Totonicapán* has several editions and an extensive mythic origin narrative. The Berlin K’iche’ dictionary offers a more promising non-scriptural manuscript, with a digitized witness and a folio-keyed scholarly transcription. The public reference PDF states all rights reserved. Open reuse of the reference and the overlap of the sampled folios with the other manuscript dictionaries or copied passages remain to be cleared. [Totonicapán editions](https://www.jstor.org/stable/j.ctv30m1f30) · [IAI digitization and edition project](https://www.iai.spk-berlin.de/en/research/projects/project/kolonialzeitliche-sprachmaterialien-aus-mesoamerika-im-bestand-des-iai-phase-2.html) · [Published reference PDF](https://www.iai.spk-berlin.de/fileadmin/dokumentenbibliothek/Estudios_Indiana/Estudios_Indiana_10_online.pdf). |
| N28 | The Syriac Galen Palimpsest has processed images and a collated edition. The available image release and edition do not yet establish diplomatic reference alignment across the proposed sides. [Digital image release](https://git.thedigitalwalters.org/Data/0020/Data/DigitalGalen/0_ReadMe.html) · [Book 6 edition](https://figshare.manchester.ac.uk/articles/dataset/Galen_Simple_Drugs_in_Syriac_Book_6_pdf_/28270211). |
| N36 | The published Gothic portions of the Naples and Arezzo deeds contain only fragments of legal writing. A comparable forty-page draw is unavailable from these sources. [Deeds and transcription](https://www.gotica.de/urkunden.html). |

## Manifest and score disposition

Removed 40 pages per stratum and kept the other 2,120 extension rows byte
for byte and in order. The 895 baseline pages are unchanged. Part 7 and
World/Eras now show 3,015 total pages across the baseline and 53 active
extension strata. World/Eras displays the two coverage gaps without reader
scores. Seven historical reader summaries and their underlying metrics
remain accessible. [Incoming 2,200-row manifest](https://github.com/charlesapetersen/Archive-Lab/blob/abb9bd2c3dc053a19cc1fd1b5713a098582442f2/ArchiveProcessor/segbench-results/bench-corpus/manifest-ext-v1.jsonl) · [N13 historical Sol result](ext-n13-gpt-6.2-sol.md) · [N21 historical Sol result](ext-n21-gpt-6.2-sol.md).

| Manifest | SHA-256 |
| --- | --- |
| Incoming | `e085c682df971790cfb7532f380ff46165111dd94bf08a38832d5110dde55e76` |
| After retirement | `a972ae7751a262f0259c4e7f95594798f9fe13465a1f51fd2d273921a56a6682` |

This pass used zero OCR calls, zero frontier reads, zero Gemini calls, zero
Colab units, no Mac-heavy lock, and $0 API spend.
