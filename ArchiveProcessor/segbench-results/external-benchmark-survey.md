# External historical OCR benchmarks

Pass 1 · 2026-12-13 · Pass 2 (zero-audit synthesis & intake routing) · 2026-12-13 · [ArchiveOCRBench](../../ArchiveOCRBench/README.md) · [W52 extension ledger](../../execution-plans/items/W52.bench-lang-script-expand.md) · [Historian OCR guide](../../docs/HISTORICAL_OCR_GUIDE.md)

Pass 1 considered the 16th-century Syriac manuscript ÖNB Cod. Syr. 1. The [coverage record](bench-corpus/README.md#n13--16th-century-syriac-manuscript) tracks its withdrawal and the need for a fresh draw. Pass 2 shifts focus to **zero-audit borrowing**: extracting published rankings, script-coverage limits, failure taxonomies, and product lessons from external benchmarks that we can apply immediately to Archive Processor's intake wizard, user documentation, and `ArchiveOCRBench` context **without** downloading or hash-auditing raw images. The rankings below are published results. Compare directions and failure patterns within similar strata. Character error rate (CER), ArchiveOCRBench’s normalized edit similarity (NES), layout metrics, unit-test pass rates, and editorial grades use different inputs and scoring rules.

## Benchmarks and decisions

### Paleo-Bench · Byzantine Greek handwriting

Seven folio/side samples from five New Testament witnesses of Romans, including three lectionary samples and two sides of one microfilm spread. The holdings include 12th-century GA 1 and 15th-century GA 2523. In the 2026-10-24 snapshot, Gemini 4 Argon scored **1.51% CER** with a draft and three verification passes, 1.60% at high effort and 2.23% at low effort. Gemini 3.8 Flash low scored 4.60%, versus Sonnet 5.5 low at 24.88%, each reading all seven samples. Compare the Gemini advantage with N3, where Gemini 3.8 Flash scored 88.8% NES versus Qwen3-VL 235B at 47.9%, using different pages and settings. [Paleo-Bench](https://d-flood.github.io/paleo-bench/) · [Published scores](https://d-flood.github.io/paleo-bench/site-data/summary.json) · [GA 1](https://manuscripts.csntm.org/manuscript/View/GA_1) · [GA 2523](https://manuscripts.csntm.org/manuscript/View/GA_2523) · [N3 results](bench-corpus/specialists.md#which-strata-the-reference-routes-read-worst)

**Borrow** side-by-side review of the image, reference and model output by scribal hand, with a separate color/microfilm breakdown. Record the IIIF canvas or image-service ID, crop and folio. For a formal hand-comparison probe, use expert-labelled same-hand/different-hand pairs with different passages and group splits by manuscript. Also report a diplomatic score alongside the more forgiving score that folds Greek glyph variants and expands abbreviations. **Skip** importing these scans and references. The repository supplies no blanket open data license, manuscript holders control image reuse, and the familiar biblical passages warrant recall probes. Check the shelfmarks and paired crops against CHURRO-DS Greek sources before treating a new witness as independent. EPARCHOS already overlaps. [Source and scoring](https://github.com/d-flood/paleo-bench) · [CSNTM image rights](https://staging.csntm.org/archiving-and-post-production/) · [Local overlap audit](bench-corpus/churro-overlap.md)

### Editio-Bench v2.1 · scholarly editing

One late antique Greek uncial folio, Codex Marchalianus (Vat. gr. 2125, p. 175, Isaiah 1:16b–24a). The suite has 3 unaided knowledge tasks, 10 source-based reasoning tasks, 12 TEI encoding tasks and 2 memorisation probes (text and translation). The editorial grade averages the first 25. Runs need 25 of 27 scorable tasks to appear on the chart. In the provisional December 9 results, Claude Fable 5.2 led the editorial grade at **88.82**. Muse Ember 1.1 scored **81.98** and had the lowest published combined loss for quality, modeled answer cost and latency. The source reports a likely roughly two-point benefit from judge-family bias for that Muse run. Use the deterministic transcription checks as the OCR comparison, with first-hand and corrected manuscript readings scored separately. The older three-witness RESAC suite has a different task set and judges. [v2.1 methods and ground-truth notice](https://kmpenner.hcommons.org/2026/12/09/what-editio-bench-v2-1-measures-and-how-to-read-it/) · [v2.1 frontier](https://kmpenner.hcommons.org/2026/12/09/a-free-vision-model-joins-the-editio-bench-frontier/) · [Earlier suite and rights](https://github.com/kmpenner/dse-ai-benchmarks)

**Borrow** separate scores for image transcription, reading order and editorial tasks. Version the reference and scorer, flag provisional ground truth on affected results, and disclose refusals, caps and missing replies alongside paired scores. For a separate diagnostic on well-known editions, compare the same route on an intact scan, a title or passage cue alone, and a scan with a short span masked. Count agreement with the edition on the no-image and masked spans as recall signals. On intact pages, score edition-specific spelling, omissions and substitutions as evidence of reading. Score the controls outside the OCR ranking. **Skip** the Vatican image import (the replication package allows non-commercial scholarly use of its crops, with CC BY 4.0 for its data/documentation). The image-level CHURRO-DS status of this folio is unverified. The old First Folio and Shelley candidates are withdrawn. The [active extension manifest](bench-corpus/manifest-ext-v1.jsonl) identifies the replacement editions.

### HTR-United · dataset catalogue

Collections span antiquity through modern print and handwriting, including Latin, Fraktur, Greek, Arabic, Hebrew, Syriac, Devanagari, Malayalam and traditional Chinese. There is no catalogue-wide model ranking. The Malayalam contributor’s own five-page validation reports **2.29% CER for HTR+ and 3.20% for PyLaia**. It is a specialist reference and an example of why source and split need to travel with a score. [Catalogue and contributor notes](https://htr-united.github.io/catalog.html) · [Malayalam deposit](https://doi.org/10.11588/data/L2KRZO)

**Borrow** its language, script, era, hand-count and PAGE/ALTO metadata. Audit **ÖNB Cod. Syr. 1** first for N13 (16th-century Syriac, images and transcription distributed with CC BY-SA 4.0). The reference omits vowel dots and retains selected other marks. No Syriac language or named ÖNB Cod. Syr. 1 source appears in the CHURRO paper’s inventories. Audit page IDs and images before admission and label the sample as one manuscript. **Skip** Malayalam as an independent CHURRO check (CC BY 4.0, already a CHURRO-DS source) and NZZ blackletter for E5 (the publisher specifies CC BY-NC 4.0 despite the catalogue’s CC BY label, and CHURRO-DS includes it). [Syriac deposit](https://zenodo.org/records/14714089) · [Syriac license](https://github.com/HTR-School-Vienna/2024--Syriac/blob/main/LICENSE.md) · [NZZ terms](https://github.com/impresso/NZZ-black-letter-ground-truth) · [CHURRO-DS Appendix E](https://aclanthology.org/2025.emnlp-main.1763.pdf)

### ICDAR historical tracks · Bentham, READ and medieval handwriting

ICDAR 2015 HTRtS covers varied hands and deletions in Bentham’s English papers. ICDAR 2017 READ uses chiefly German letters, with some French and Italian, and varies how much geometry is supplied. Its winning approach used a convolutional/recurrent recognizer with a character language model. The 2026 multilingual medieval competition samples European Latin-script manuscripts from the 8th–16th centuries. On supplied-line recognition, PERO led the published French/Latin/Spanish table (**7.71% macro CER**, versus Kraken/CATMuS **9.30%**) and the unseen-language Czech task (**10.27%** versus **25.92%**). École nationale des chartes led on Occitan (**5.01%** versus **7.92%**). These specialist results inform L5/L7, with medieval Czech relevant to a future expansion beyond L10’s planned modern-era sample. [Bentham release](https://zenodo.org/records/248733) · [READ release](https://zenodo.org/records/835489) · [Competition history](https://pmc.ncbi.nlm.nih.gov/articles/PMC10817575/#table7) · [2026 data](https://cmmhwr26.inria.fr/dataset/) · [2026 official results](https://cmmhwr26.inria.fr/results/)

**Borrow** the supplied-line versus full-page contrast and related-language versus cross-family tests. Audit the 2026 Czech/Occitan test manuscripts (CC BY 4.0) for an external specialist comparison. CHURRO-DS includes Czech archival sources and multiple medieval corpora, so check shelfmarks, page identity and source aliases. **Skip** recycling Bentham and READ 2017 as independent extension material despite their CC BY 4.0 releases. Both already appear in CHURRO-DS and the 895. [2026 test deposit](https://zenodo.org/records/19134646) · [Local source overlap](bench-corpus/churro-overlap.md)

### OmniDocBench · layout and document parsing

Mainly Chinese and English documents across papers, textbooks, reports, newspapers, handwritten notes and some historical print. The 2025 v1.5 release improved newspaper/note resolution and added 374 pages. The 2026 v1.6 full set has **1,651 pages**, including 296 added for hard tables, formulas and layouts. It adapts prediction matching while keeping the reference fixed. The v1.7 project update adds skills-based evaluation. In the official **v1.6_full** table, PaddleOCR-VL 1.8 scores **97.43** overall and Ki-OCR **97.27**. Ki-OCR has lower text edit distance (0.0241 vs 0.0259). Compare that split with N5 and use a fresh historical sample to test vertical reading. The composite also rewards table and formula recognition. [Updates and leaderboard](https://github.com/opendatalab/OmniDocBench) · [Dataset terms](https://huggingface.co/datasets/opendatalab/OmniDocBench#copyright-statement)

**Borrow** separate scores for text, regions, reading order and table structure. Preserve a hard vertical/multicolumn slice, with whole-page versus region-crop runs on identical images. **Skip** importing the updated pages. The code is Apache 2.0 and the data is non-commercial research only. N5 already uses OmniDocBench material, with zero CHURRO-DS test-image matches in the local audit. That audit did not check CHURRO-DS training images. [N5 overlap audit](bench-corpus/churro-overlap.md#overlap-by-bench-source)

### Other 2025–2026 results worth cross-checking

| Benchmark | Scope and published comparison | Borrow / Skip |
|---|---|---|
| **CHURRO-DS** (EMNLP 2025) | 155 historical corpora spanning 22 centuries and 46 language clusters, including Latin, Arabic, Greek, Hebrew, Cyrillic, Indic and East Asian scripts in manuscripts, books and newspapers. CHURRO-3B scored **82.3% print / 70.1% handwriting** normalized similarity, versus Gemini 2.5 Pro’s **80.9% / 63.6%**. Even the best output available per page yielded only 14.4% on the Chinese print slice, which includes vertical newspaper spreads. Cross-check E10 and treat specialist gains on shared sources as exposure-sensitive. [Paper](https://aclanthology.org/2025.emnlp-main.1763/) · [Dataset](https://huggingface.co/datasets/stanford-oval/churro-dataset) | **Borrow** its source inventory and script/layout breakdown. **Skip** its research-only pages as an open or independent CHURRO-3B evaluation set. CHURRO-3B trained on its train split and Gemini 2.5 Pro helped clean its references. |
| **MS-Bench** (NeurIPS 2025) | Chinese Dunhuang scrolls, fragments and related images, 4th–14th centuries. In the paper’s recognition table, SenseNova scored **82.88% character accuracy** and Gemini 2.0 Flash **74.80%**. Their ranking reverses on the reported edit distance, with 113.30 vs 60.05. Historical character variants and vertical order matter for E10. [Paper, Table 2](https://proceedings.neurips.cc/paper_files/paper/2025/file/31d65e0cba993df510df351414cb7646-Paper-Datasets_and_Benchmarks_Track.pdf#page=6) · [Release](https://github.com/ianeong/MS-Bench) | **Borrow** separate glyph recognition, historical-variant normalization and column-order tests. **Skip** its multi-source images pending item-level licenses and CHURRO-DS Chinese source/crop checks. No blanket open image license was verified. |
| **Kurrent Pages** (2026) | 53 German pages (1565–1948), mainly Kurrent/Sütterlin, with degraded Fraktur and mixed pages. LightOnOCR-HGH led at **7.5% median normalized CER**, CHURRO-3B was best among reported zero-shot routes at **25.8%**, and two human keys differed by **6.4%** on 36 double-keyed pages. Cross-check specialist performance on L6. [Leaderboard](https://kurrentpages.org/) · [Selection and terms](https://13fragments.com/blog/kurrent-pages-benchmark/) | **Borrow** sealed human references, independent double keying and document-level uncertainty. **Skip** import. Originals carry PDM, CC0 or CC BY 4.0, but benchmark access is evaluation-only and references are sealed. Audit any fresh selections from the same archives against READ and other CHURRO-DS German sources. |
| **FineBooks BHL OCR** (2026) | 2,165 pages of 18th–19th-century natural-history print in English, French, German and Latin with aligned regions, tables and plates. Its open-weight release snapshot gives **2.4% aggregate CER** for dots.mocr, **3.1%** for OvisOCR2 and **3.9%** for PaddleOCR-VL 1.6. Relevant to E2/E4/E5 book print and table layout. [Published evaluation](https://huggingface.co/blog/finebooks/historical-books-ocr-leaderboard) · [Data and rights](https://huggingface.co/datasets/finebooks/bhl-impact-gt#sources--license) | **Borrow** a candidate 40-page French/German Antiqua slice across volumes. Ground truth is CC BY 3.0, and scans require per-item rights checks. Check BHL PageIDs and scan matches against CHURRO-DS’s PRImA IMPACT source before admission. The shared project label alone does not establish image overlap. **Skip** treating it as Fraktur or independent by default. |
| **Reading the Archive by Machine** (2026) | English archival print, multicolumn newspapers and a handwriting panel, 1612–1921. On early print, Gemini 3.5 Flash scored **2.15% CER**, Chandra 2 about **2.6%**, and GLM-OCR **10.03%**. For the smaller hard-manuscript panel, Infinity and Gemini scored **7.0% and 7.1%**. Compare early print with E1/E2 and multicolumn failures with L9. [Working paper and per-page outputs](https://working-papers-in-critical-search.github.io/paper-004-ocr-benchmark/) | **Borrow** explicit spelling-modernization and invented-text counts alongside CER. **Skip** a blanket data import. The paper is CC BY 4.0. Verify each scan/reference pair’s rights and compare editions and newspaper issue IDs against CHURRO-DS, including the IMPACT/news sources. |

## Admission checks for the extension

Keep the 895-page baseline frozen. For each candidate, record the holding institution, shelfmark or edition/issue, leaf or canvas, separate scan and transcription terms, both SHA-256 hashes, and the language, script, era and document kind. Compare the identifiers and normalized transcription against the [pinned CHURRO-DS release](https://huggingface.co/datasets/stanford-oval/churro-dataset/tree/cbeaba69179d5de122fbbc9e97b2a7d97942f688). Use byte, decoded-pixel and perceptual comparisons for re-encodes, crops and alternate scans against available train, development and test images. Record the splits checked and flag known shared source corpora even when no page matches. The existing audit found **24/895** matches against CHURRO-DS test alone. No candidate was admitted or newly image-hashed in this survey. [Local audit and coverage](bench-corpus/churro-overlap.md)

---

## Pass 2 · Zero-audit external benchmarks (2026-12-13)

> **Model-vintage caveat (owner, 2026-12-13):** Published external benchmarks typically lag frontier models by **6–18 months** (e.g., CHURRO-DS and KITAB-Bench evaluated 2025 Gemini 2.5 / GPT-4-era models; GlotOCR Bench, METATR, and WildHandBench evaluated early/mid-2026 Gemini 3.1 / GPT-4.1-era models). Frontier models in late 2026 (Gemini 4, Claude 5.5, GPT-6.2) have improved substantially on many of these tasks. **Do not treat external benchmarks' absolute accuracy figures as current frontier ceilings.** Borrow their *durable failure taxonomies, script-risk flags, and evaluation designs*, and rely on `ArchiveOCRBench` to measure today's frontier and Mac-local routes directly.
>
> **Global & temporal scope (owner, 2026-12-13):** Do not assume historians only work with 25–30 major scripts. Historians work with materials from around the world, including extremely obscure scripts and any written language. Covering the first 25–30 scripts is a starting wave, not a ceiling. Prioritize **actual historical documents**—including late-20th-century materials (e.g., 1950s–1990s newspapers, pamphlets, typescripts, and handwriting in any written language)—over synthetic rendered fonts. `ArchiveOCRBench` stays 100% real documents (`W52.bench-glotocr-screen` dropped, 2026-12-13); use `cis-lmu/GlotOCR-bench` only on demand as an ad-hoc negative screen when an obscure script has no real ground truth yet.

The benchmarks below are surveyed specifically for **zero-audit borrowing**: we do **not** import their images into `ArchiveOCRBench`, so no license clearing or CHURRO-DS hash audit is required. Instead, we borrow their published findings, failure taxonomies, script-coverage maps, and evaluation ideas (with citation) to strengthen Archive Processor's intake wizard, user guidance, and `ArchiveOCRBench` design.

| Benchmark | Scope & published findings | Zero-audit Borrow / Skip |
|---|---|---|
| **METATR** (May 2026, Boillet, Tarride & Kermorvant) | 17 public sources across **29 languages**, **63% handwritten / 37% printed** (historical manuscripts, administrative records, multi-column newspapers, personal correspondence). Compares specialized HTR engines, open-weight OCR VLMs, general VLMs, and proprietary models under uniform prompting and text normalization. Closest academic sibling to `ArchiveOCRBench`. [Paper (`arXiv:2605.26712`)](https://arxiv.org/abs/2605.26712) | **Borrow** its cross-script handwriting-vs-print routing conclusions, uniform VLM prompt hygiene, and evolving benchmark framing. **Skip** bulk dataset import (overlaps HTR-United/public HTR pools already audited separately). |
| **socOCRbench** (2026, Noah Dasanaike, Harvard) | Private benchmark for messy social-science and historical administrative records: **handwritten census sheets, historical logbooks, degraded forms, and handwritten tables**. Combines **NES**, **`chrF`**, and **`TEDS`** (Tree Edit Distance Similarity for table structure). [Overview & tools](https://noahdasanaike.github.io/) · [GitHub](https://github.com/noahdasanaike) | **Borrow** its published model rankings for historical tables/ledgers/forms and its NES + `TEDS` scoring split. **Skip** dataset import (private by design; zero audit needed). |
| **WildHandBench** (Aug 2026) | 500 real-world handwritten documents (including historical archives) across free text, tables, and formulas in 4 languages. Best model reached **71.85%** vs. **77.09%** human baseline; handwritten tables showed **~40% TEDS structural mismatch**. Introduces **Prior-Driven Error (PDE)**: The authors classify **about 63–79%** of errors among functioning models as prior-driven under their metric, versus **49.27%** for humans. [Paper (`arXiv:2608.22959`)](https://arxiv.org/abs/2608.22959) | **Borrow** the PDE concept and human-vs-model gap to warn historians about "fluent hallucinations" on degraded handwriting and to design a diplomatic/prior-sensitivity check. **Skip** image import. |
| **GlotOCR Bench** (Apr 2026, CIS LMU) | **158 Unicode scripts** (>2,000 languages; ~16,375 clean and aged/degraded rendered images). Finds that even frontier proprietary and open-weight models generalize well to **fewer than 10–30 scripts**, dropping to single-digit accuracy or cross-script hallucinations on low-resource/historical scripts. [Paper (`arXiv:2604.12978`)](https://arxiv.org/abs/2604.12978) | **Borrow** its script-capability boundaries to power Archive Processor's intake warnings for lower-resource scripts without building 40-page strata for all 158 scripts. **Skip** synthetic rendered images for `ArchiveOCRBench`. |
| **KITAB-Bench** (Findings of ACL 2025) & **Misraj-DocOCR** | **KITAB-Bench** covers **8,809 Arabic samples** across 9 domains and 36 sub-domains (handwriting, tables, calligraphy, footnotes/marginalia, PDF-to-Markdown). VLMs beat classic OCR, but complex Arabic layout/PDF-to-Markdown still stalls near **~65%** due to elongation, numerals, and table structure. [KITAB-Bench (`arXiv:2502.14949`)](https://arxiv.org/abs/2502.14949) | **Borrow** Arabic layout, marginalia, and numeral failure caveats for `N1`/`E6` and intake guidance. **Skip** image import. |
| **olmOCR-bench** (Allen AI / Ai2) | 1,400+ PDFs with **7,010–8,413 deterministic pass/fail unit-test assertions** checking old scans, multi-column reading order, tables (~84.9% for olmOCR-2), headers/footers, and tiny text. [Dataset & bench](https://huggingface.co/datasets/allenai/olmOCR-bench) | **Borrow** the unit-test assertion paradigm (cheap pass/fail checks for header/footer leakage, column order, and table integrity) alongside NES. **Skip** importing modern PDFs. |
| **AncientDoc / AncientBench / MCHDoc** (2026) & **NDL Kotenseki OCR** | Pre-modern Chinese (vertical columns, archaic glyphs, proofreading marks, bamboo/silk/stone) and Japanese *Kuzushiji* / *komonjo*. Shows sharp drops for general VLMs on extreme cursive and non-standard historical layouts compared with domain pipelines. | **Borrow** candidate specialist readers for separate Chinese vertical and Japanese cursive pilots. **Skip** image import. |
| **HF Community Historical Leaderboards** | Dedicated Hugging Face Spaces for **Icelandic historical OCR**, **Tibetan OCR** (OpenPecha woodblock-to-print), **slOCR** (Slovenian), **Hebrew Handwriting**, and **Persian OCR**. | **Borrow** quick directional model rankings for lower-resource historical scripts when advising users or picking candidate models for `W52.bench-lang-script-expand`. **Skip** bulk import. |
| **Practitioner HTR evaluations** (*Generative History*, Mark Humphries) | Qualitative and quantitative historian evaluations documenting the **"normalization trap"**: general VLMs silently modernize archaic spelling and punctuation even when CER appears strong. | **Borrow** explicit diplomatic-mode prompting guidance and user-facing disclosures in [HISTORICAL_OCR_GUIDE.md](../../docs/HISTORICAL_OCR_GUIDE.md). |
| **HistBench** (late 2025) & **TimeTravel** (ACL 2025) | Downstream historical reasoning benchmarks (**HistBench**: 29 languages, primary-source analysis; **TimeTravel**: 10,250 expert-verified samples across 266 cultures). Show that foundation models struggle on historical interpretation without grounded archival retrieval and citation. [TimeTravel](https://github.com/mbzuai-oryx/TimeTravel) | **Borrow** as product validation for Archive Reader and Archive Notebook's provenance-first design (keep OCR linked to source scans rather than relying on model memory). **Skip** for Processor OCR scoring. |

---

## Goal 1 · Simple intake-wizard routing matrix for Archive Processor

Archive Processor's intake flow has two layers: **Quick Start** (`GeneralInterviewView.swift`: *Fast & Free on this Mac*, *Higher Accuracy on this Mac*, *Cloud AI*) and the per-collection **Accuracy & Cost Advisor** (`SettingsAdvisor.swift` / `CollectionInterviewAnswers` in `SettingsInterviews.swift`), which asks about **document kinds (`mix`)**, **scripts (`CollectionScript`)**, **time period (`periodFrom`–`periodTo`)**, **languages**, and **privacy/budget (`staysOnMac`, `noTraining`, `batchCeilingUSD`)**.

Combining `ArchiveOCRBench` (the 96-page panel, 895-page public corpus, and the active extension draws) with the Pass 1–2 external benchmarks yields a simple decision matrix keyed directly to those wizard answers:

| Wizard inputs (Script · Material · Era) | If `staysOnMac` (private / \$0) | If Cloud AI / subscription allowed | Key caveat to surface at intake |
|---|---|---|---|
| **Latin · Clean print / crisp typescript · 1850–present** (`E2`, `E4`, `E5`, `L10`) | **Apple Vision** (*Fast & Free*) — upgrade to **Qwen3.5 9B** if faded/skewed | **Apple Vision** (still \$0/fast) or **Gemini / GPT-6.2 Sol** (97–99% NES) | Watch for silent long-`ſ` modernization on pre-1820 print (`E1`, `E2`, FineBooks BHL). |
| **Latin · Early print / Fraktur / degraded typescripts** (1500–1950; `E1`, `E3`, `L8`) | **Qwen3.5 9B** (4-bit) or **LightOnOCR-3 4B** (*Higher Accuracy on this Mac*) | **Gemini 4 Hydrogen / 3.8 Flash** or **GPT-6.2 Sol** | Apple Vision drops on Fraktur and carbon copies; cloud/local VLMs may modernize archaic spelling unless prompted diplomatically. |
| **Latin · Multi-column newspapers & clippings** (1800–1950; `L9`, `E2`) | **Qwen3.5 9B** + newspaper layout mode | **Gemini / Claude / GPT** + newspaper layout mode | Text accuracy and reading order diverge (OmniDocBench, olmOCR-bench, `L9`); spot-check column breaks on 3–5 pages. |
| **Any script · Tables, ledgers, census sheets, printed forms** (`L4`, socOCRbench, WildHandBench) | **Qwen3.5 9B** (verify column alignment) | **Cloud VLM** (Gemini / GPT / Claude) | Handwritten tables still see ~40% structural mismatch (WildHandBench); warn users to verify column alignment before quantitative export. |
| **Latin · Modern cursive handwriting** (1850–present; `L1`, `L2`) | **Qwen3.5 9B** (91.95 NES on the 96-page panel vs. Apple Vision 83.07) | **Gemini 4 Hydrogen / 3.8 Flash** or **GPT-6.2 Sol** | High Prior-Driven Error shares (about 63–79% among functioning models on WildHandBench); verify proper nouns and dates. |
| **Latin · Pre-1900 handwriting** (Kurrent, English secretary hand, Romance and Dutch hands, charters; `L5`, `L6`, `L7`, METATR, Kurrent Pages) | **Qwen3.5 9B** (for triage only) — **flag specialist HTR** (Kraken `german_handwriting` / `CATMuS` beat generic open VLMs by 11–25 NES pts on Mac CPU) | **Gemini 4 Hydrogen / 3.8 Flash** (best zero-shot) | Even humans disagree by ~6.4% CER on Kurrent (Kurrent Pages); for large single-archive runs, note specialist HTR (Kraken / Transkribus). |
| **Non-Latin · Printed books & newspapers (horizontal)** (Arabic `E6`, Cyrillic `E7`, Greek `E8`, Hebrew/Yiddish `E9`, Devanagari `N6`, Korean `N9`) | **Qwen3.5 9B** (usable on clean print; weak on degraded/calligraphic) | **Cloud VLM** (`GPT-6.2 Sol` 95–98% NES on `E6`–`E9`, 73.64% on [rebuilt `N9`](bench-corpus/ext-clean-print-b3.md); `Gemini` strong across scripts) | Arabic marginalia/tables remain hard (KITAB-Bench ~65% PDF-to-MD); check RTL ordering and diacritic expectations. |
| **East Asian · Vertical print or pre-modern cursive** | Compare a script-specific reader and a general local reader on a small sample from the collection. | Compare any cloud route on those same pages. | Check column order and historical letter forms. The [withdrawn Meiji draw](bench-corpus/gt-audit.md#batch-3-rebuilt-draws) supplies no routing recommendation. |
| **Non-Latin · Historical manuscripts & low-resource scripts** (Arabic MSS `N1`, Cyrillic 1700s `N2`, Greek minuscule `N3`, Hebrew book hands `N4`, Syriac `N13`, Ottoman/Persian `N8`, Urdu, Tibetan, etc.) | **Warn: local generic VLMs struggle** (GlotOCR Bench: <10–30 scripts supported well; `specialists.md`: open VLMs trail Gemini by 30–75 pts) | **Cloud VLM** (`Gemini` leads on Paleo-Bench & `N1`–`N4`; `GPT-6.2 Sol` 87.28% on [rebuilt `N8`](bench-corpus/ext-clean-print-b3.md)) | Mandatory 5-page pilot before batch run; watch for cross-script hallucinations (GlotOCR Bench). |

### Concrete gaps in the current intake wizard (`SettingsInterviews.swift`)
1. **Expand `CollectionScript`:** Today's enum lists `latin`, `kurrent`, `fraktur`, `greek`, `hebrew`, `arabic`, `cyrillic`, `chinese`, `devanagari`. Add explicit options (or sub-flags) for **Japanese (vertical / pre-modern)**, **Korean (Hangul / Hanja)**, **Persian / Ottoman / Urdu**, and **Other historical script** (triggering the GlotOCR 5-page pilot warning).
2. **Add two high-leverage material flags:** (a) **Vertical text layout** (prompts a collection-specific pilot and a reading-order check) and (b) **Diplomatic spelling matters** (surfaces the Prior-Driven Error / normalization warning and selects diplomatic prompting when available).
3. **Surface table/ledger alignment caveat:** `CollectionInterviewAnswers` already asks about registers/forms (`L4`), so the Advisor can immediately attach a one-line warning citing `socOCRbench` / `WildHandBench` whenever tables or registers are ≥20% of the mix.

---

## Goal 2 · Written introduction for users

Published as a standalone plain-language guide at [`docs/HISTORICAL_OCR_GUIDE.md`](../../docs/HISTORICAL_OCR_GUIDE.md). It explains the six major historical OCR/HTR failure modes with cited evidence, maps them to Archive Processor's actual Quick Start and Advisor choices, and gives historians a 4-step pilot-and-verify workflow.

---

## Goal 3 · Informing `ArchiveOCRBench` and driving future work

### A. What `ArchiveOCRBench` can cite and integrate *without* auditing external images
1. **Add an "External Evidence & Known Limits" sidebar/section in `ArchiveOCRBench`** (citing Pass 1–2 benchmarks beside our own charts):
   - Beside **Handwriting (`L1`, `L2`, `L5`–`L7`)**: cite **WildHandBench** (about 63–79% Prior-Driven Error among functioning models vs. 49% human) and **Kurrent Pages** (6.4% inter-human CER floor) so readers understand *why* raw NES hides silent normalization and where human agreement ceilings sit.
   - Beside **Tables & Forms (`L4` / Part 1 tag charts)**: cite **socOCRbench** (NES + `TEDS`) and **WildHandBench** (~40% handwritten table mismatch) to clarify that text-only NES overstates table usability.
   - Beside **Part 7 (Non-Latin & Extension Strata)**: cite **GlotOCR Bench** (158-script drop-off), **METATR** (29-language HTR-vs-print spread), and **KITAB-Bench** (Arabic layout/marginalia ceiling) to situate our 40-page strata in the wider global landscape.
2. **Borrow external reporting conventions directly:**
   - **Provisional ground-truth badges** and **diplomatic vs. normalized dual scoring** (from Editio-Bench v2.1, Paleo-Bench, FineBooks BHL).
   - **Looping / hallucination rate** reported explicitly next to empty/capped failures (from FineBooks BHL).

### B. Engineering & benchmark work driven by Pass 2 findings
1. **Prior-Driven Error & memorisation probe (high value, low cost):** Run the paired intact-scan / no-image / masked-span probe (Editio-Bench + WildHandBench PDE idea) on a separately identified canonical-print control plus a small active `L2` handwriting slice to quantify how much top cloud and Mac-local models modernize or guess from memory.
2. **Structural pass/fail assertions (`olmOCR-bench` style):** Add a lightweight suite of deterministic layout assertions (column ordering, header/footer non-leakage, table row/column integrity) to `ArchiveProcessor`'s newspaper (`L9`) and ledger (`L4`) test harnesses.
3. **Table structure metric (`TEDS`):** Add `TEDS` alongside NES on the 12 table / 4 form pages of the 96-page panel and future `E3` ledger slices so Processor's table-mode improvements are measured on structure, not just bag-of-words text.
4. **Keep a lightweight specialist HTR escape hatch in mind:** Both `specialists.md` and `METATR` confirm that 16–25 MB Kraken/PyLaia models still tie or beat much larger open-weight VLMs on homogeneous pre-1900 hands (`L5`, `L6`). Keep documenting when historians should pair Archive Suite with a corpus-specific HTR model.

---

## Pass 2 · Global scripts, 20th-century records and compact OCR · 2026-12-14

Use published findings and open scan–transcription pairs directly under the December 13 owner decision. At freeze, pin the release, select about 40 eligible scans, record each source ID and both SHA-256 hashes, and retain attribution and known training exposure. Use the published reference as supplied. The survey checked release metadata and source rights. The [extension ledger](../../execution-plans/items/W52.bench-lang-script-expand.md) records the actual freezes.

### First sources to freeze

| Stratum | Source and draw |
|---|---|
| **Wave 2 or 4 · Syriac follow-on to N13** | **Borrow** 40 nonblank openings from **SMMJ 00036**, a 12th–14th-century manuscript in primarily Estrangelo with Serto and Eastern features. Pair the release's `images.zip` with `page.zip` by basename. Keep the two-leaf order and the published rules for vowel dots. ÖNB Cod. Syr. 1 was the earlier N13 draw and is withdrawn. Both images and transcriptions are released under CC terms. Zenodo lists CC BY 4.0 and the authors' repository lists CC BY-SA 4.0, so carry attribution and ShareAlike. [Paired deposit, DOI 10.5281/zenodo.18157525](https://doi.org/10.5281/zenodo.18157525) · [Repository licence](https://github.com/HTR-School-Vienna/2025-syriac/blob/main/LICENSE.md) |
| **20th-century ledgers and filled forms · L4 follow-on** | **Borrow** 40 single pages from the **1926 Paris census** POPP Generic dataset, one per writer. Use its 16 test pages first and identify the additional 24 pages by their published splits. Join the page TIFFs to ALTO line coordinates and row transcriptions. Retain row boundaries for scoring and report any future cell-matching test separately. Scans and annotations are CC BY 4.0. [POPP release, splits and licence](https://github.com/constum-thomas-m/POPP-datasets#terms-of-use-and-citation-request) |
| **Early 20th-century newspapers · E5/L9 follow-on** | **Borrow** early-1900s openings from the **Reichsanzeiger-GT** PAGE-XML release with the linked scan URLs. The 64-opening collection spans 1820–1906 and includes market tables and multicolumn text. Use the eligible 1900–1906 issues first, then date-label any earlier openings used to reach 40. The annotations are CC0 and the edition links identify the corresponding historical scans. **Skip** Chronicling Germany for this draw. Its release is CC BY-NC 4.0 and it is a known CHURRO-DS source. [Reichsanzeiger data and licence](https://github.com/UB-Mannheim/reichsanzeiger-gt) · [Ground-truth date range](https://tboenig.github.io/reichsanzeiger-gt/metadata) · [Chronicling Germany terms](https://gitlab.uni-bonn.de/digital-history/Chronicling-Germany-Dataset) · [CHURRO-DS source inventory](https://aclanthology.org/2025.emnlp-main.1763.pdf) |
| **Earlier newspaper control · E5/L9** | **Borrow** a 40-of-50 draw from the Berlin State Library's Europeana Newspapers deposit. Both the bitonal page scans and paired region-level references are CC0. Preserve region order and label the 18th–19th-century Fraktur date range. [Deposit, DOI 10.5281/zenodo.2583866](https://doi.org/10.5281/zenodo.2583866) · [Paired Parquet mirror and licence](https://huggingface.co/datasets/biglam/europeana-newspapers-ground-truth) |

### Remaining script and era gaps

| Stratum | Borrow or skip |
|---|---|
| **N14 · Ethiopic/Geʽez** | **Borrow** HHD-Ethiopic Test II for an 18th-century **line-crop** comparison. The CC BY 4.0 release pairs line PNGs and exact reference CSVs, and Test II comes from a different period than training. **Hold** the full-page freeze. The release cites 1,746 source pages, but distributes the cropped recognition inputs. The newer PP-OCRv6 Geʽez model deposit keeps its PAGE XML and scans private. [HHD-Ethiopic, DOI 10.5281/zenodo.7978722](https://doi.org/10.5281/zenodo.7978722) · [Files and licence](https://huggingface.co/datasets/OCR-Ethiopic/HHD-Ethiopic) · [PP-OCRv6, DOI 10.5281/zenodo.22757232](https://doi.org/10.5281/zenodo.22757232) |
| **N17 · Georgian** | **Borrow** DeLiCaTe's distinction between manually keyed manuscript pages and pages aligned to an edition. The paper reports 292 manually transcribed pages and 3,812 aligned pages with varying correction status. **Hold** the draw. The deposit is the paper. The Wardrop digital editions are manuscript leads, and the National Parliamentary Library's 19th-century *Iveria* is a Mkhedruli press lead. An openly licensed page-matched diplomatic reference release is still missing. [DeLiCaTe paper, DOI 10.62235/dk.3.2024.8508](https://doi.org/10.62235/dk.3.2024.8508) · [Wardrop editions](https://manuscript.iliauni.edu.ge/) · [Example Iveria issue](https://dspace.nplg.gov.ge/handle/1234/51224) |
| **N24 · Khmer and Burmese** | **Borrow** Khmer **SleukRith Set 1.00** as the first palm-leaf source. The authors link scans and annotations for 657 pages. The SEACrowd release records the dataset licence as unknown. Hold the full-page draw until the files have an open reuse grant and complete leaf text. The benchmark also supports a character or layout slice when full-leaf text is missing. **Skip** the 495-page Burmese Surya release for the open freeze. Its manually reviewed annotations are CC BY-NC-SA 4.0 and the scan rights statement mixes public-domain and noncommercial material. The Burma Library line set derives its labels from Google Document AI, so use it for discovery. [SleukRith files](https://github.com/donavaly/SleukRith-Set) · [SEACrowd rights record](https://huggingface.co/datasets/SEACrowd/sleukrith_ocr#dataset-license) · [Khmer paper, DOI 10.1145/3151509.3151510](https://doi.org/10.1145/3151509.3151510) · [Burmese Surya terms](https://huggingface.co/datasets/pndaza/surya-ocr-burmese-books#license) · [Burma Library line set](https://huggingface.co/datasets/alexbeatson/burmese_ocr_data) |
| **N12 follow-on · Vietnamese Hán–Nôm** | **Borrow** the Digitizing Vietnam Nôm OCR corpus for a vertical, historical-script pilot. Its CC BY 4.0 annotations include corrected characters, reading-order polygons and uncertainty flags. The `pages` export gives full images and transcripts. Freeze only from the subset whose holding record confirms scan reuse, keeping commentary and main-text columns distinct. The existing N12 Quốc ngữ pages already occur in VietAge-OCR. [Nôm data and rights](https://huggingface.co/datasets/Aerbote88/nom-ocr-data#licensing) · [N12 freeze](../../execution-plans/items/W52.bench-lang-script-expand.md#n12-vietnamese-quốc-ngữ-print-freeze--2026-12-13) |
| **N25 · Javanese and late print** | **Borrow** page references from the validated **Aksara Jawa** section of Wikisumber’s 2025 list. Start with *Macatiti, Basa lan Carita* (76 indexed pages) and *Wasita Adi* (42), checking the underlying file rights before freezing 20 body pages per book. Wikisumber publishes contributor text under CC BY-SA. The separately indexed *Serat Kancil 1* is a 1986 late-print lead with an Indonesian government-publication public-domain claim on the scan. Use native-script index pages for the `Java` draw. **Skip** the rendered PaddleOCR training pages. [Validated indices and text terms](https://jv.wikisource.org/wiki/Wikisumber:Kompetisi_Wikisumber_2025/Daftar_buku#Aksara_Jawa) · [1986 scan and rights](https://commons.wikimedia.org/wiki/File:Serat_Kancil_1.pdf) · [PaddleOCR Javanese data](https://github.com/setilanaji/paddleocr-aksara-jawa) |
| **N18 · Ottoman Turkish** | **Borrow** the 16-image **Osmanlıca Ekmek ve Nişasta Kitabı** (1915) as a CC BY 4.0 transliteration pilot. Its Latin-script references include modern Turkish glosses in parentheses. Hold the native-script 40-page freeze. **Skip** the 62-volume Ottoman Turkish Printed Pages release (CC BY-NC 4.0), OpenITI MAKHZAN (CC BY-NC-SA 4.0), and the Osmanlica.com test downloads for intake until an open grant is established for the latter. Borrow Osmanlica.com's published benchmark comparison below. [16-image release](https://huggingface.co/datasets/dijitaltarimkutuphanesi/OsmanlicaEkmekveNisastaKitabi) · [Printed Pages licence record](https://bilalabic.github.io/awesome-turkish-datasets/d/ottoman-turkish-printed-pages/) · [MAKHZAN terms, DOI 10.5281/zenodo.19861912](https://doi.org/10.5281/zenodo.19861912) · [Osmanlica.com tests](https://osmanlica.com/test) |
| **Judeo-Spanish · follow-on to E11/E9** | **Borrow** UW's finding that off-the-shelf OCR mistakes Rashi-script Ladino for Hebrew. Keep native-script text, Latin transliteration and translation as distinct scoring targets. **Skip** importing the digitized Ladino press or the Solitreo teaching examples. An openly licensed, page-aligned diplomatic reference set for either hand or type was unverified. [UW Ladino press study](https://jewishstudies.washington.edu/sephardic-studies/ladino-sephardic-newspapers-using-machine-learning-photos-illustrations-ads/) · [UW Solitreo source guide](https://guides.lib.uw.edu/research/spanish/ladino) |
| **N26 · Coptic** | **Borrow** SCAM's same-manuscript, different-library result. In the 1002–1003 Sahidic codex, VAN scored **5.25% CER** with pooled training. The grayscale cross-library experiments scored **12.69%** Vatican→Naples and **17.96%** Naples→Vatican. **Skip** importing the scans. CC BY 4.0 covers the released annotations, Vatican images are separately hosted, and Naples images require a request. [SCAM paper and cross-library results](https://arxiv.org/html/2606.15987v2) · [Annotations and image sourcing](https://huggingface.co/datasets/blowing-up-groundhogs/scam) |
| **N15/L11 · African Ajami and Latin-script press** | **Borrow** the West African Ajami deposit's `manual` partition for Fulfulde, Hausa and Wolof (CC BY 4.0 deposit) when individual holding records grant reuse of the scan. **Skip** bulk intake because underlying records include noncommercial terms. For Swahili newspaper discovery use Tanzania Standard Newspapers' digital archive. No reviewed source offered a verified open page-text draw for *Mambo Leo* or equivalent Swahili, Yoruba or Zulu press. [Ajami, DOI 10.5281/zenodo.20392539](https://doi.org/10.5281/zenodo.20392539) · [Example holding-library terms](https://open.bu.edu/items/f7093007-3c78-4c99-a35d-8a4e1f60270e) · [Tanzanian archive](https://tsn.go.tz/e-service/digital_archive/) |
| **L16/N27 · Indigenous Americas** | **Borrow** the Cherokee Phoenix issue IDs from Chronicling America and the Cherokee Syllabary Working Group's DAILP manuscript views as reference leads. **Skip** using Western Carolina's transcriptions to score syllabary because they cover selected English articles. For the open full-page draw, hold until a matched Cherokee-script reference and reuse terms are verified. N27 already has 40 K’iche’ pages. **Skip** the Florentine Codex scans (CC BY-NC-ND 4.0) and Ticha’s CC BY-NC-SA 4.0 Zapotec line crops for N27 intake. [Phoenix issues](https://www.loc.gov/item/sn83020866) · [Hunter Library scope](https://www.wcu.edu/library/digitalcollections/cherokeephoenix/about.html) · [DAILP Cherokee collection](https://dailp.northeastern.edu/collections/cwkw/sovereignty/) · [Florentine Codex terms](https://florentinecodex.getty.edu/about/3_Citations_and_Permissions) · [Ticha licence](https://huggingface.co/datasets/maclenn77/ticha-htr-lines#licence) |
| **E12 · Republican Chinese newspapers** | **Borrow** Heidelberg ECPO's *Jing bao* ground-truth inventory for April 1920, 1930 and 1939 including ads. Confirm the scan and annotation terms before freeze. **Skip** treating the new Republican newspaper similarity deposit as 40 pages of reference text. Its independently hand-transcribed sample contains 767 characters and the bulk is OCR. [Heidelberg ECPO paired source lead](https://www.hcts.uni-heidelberg.de/en/research/heidelberg-research-architecture/ecpo-full-text?overlay=menu) · [Similarity deposit, DOI 10.5281/zenodo.22286183](https://doi.org/10.5281/zenodo.22286183) |
| **20th-century forms, correspondence and newspapers** | **Borrow** ADV-FORMS' separate labels for handwritten entries, stamps and selection marks. Its 1,200 early-1930s questionnaires carry CC BY-NC-ND 4.0, so **skip** importing them and use POPP first. For later handwriting, the Library of Congress's **December 10 By the People package** indexes over 400,000 reviewed pages and image URLs. Filter by date and form, then use holding records to verify scan reuse. The Rosa Parks papers provide a 1955–2000 discovery lead with item-level rights. For later newspapers, skip raw or refreshed Chronicling America OCR through 1963 as reference text, and skip the in-copyright KB Dutch set for intake despite its manual corrections. A 1950s–1990s newspaper draw with an open corrected reference is still pending. [ADV-FORMS, DOI 10.5281/zenodo.20682016](https://doi.org/10.5281/zenodo.20682016) · [LoC release](https://blogs.loc.gov/thesignal/2026/12/comprehensive-dataset/) · [Rosa Parks rights](https://www.loc.gov/collections/rosa-parks-papers/about-this-collection/rights-and-access/) · [Chronicling America OCR](https://guides.loc.gov/chronicling-america/download-and-view) · [KB terms](https://lab.kb.nl/dataset/historical-newspapers-ocr-ground-truth) |

### Late-2026 evidence for models that fit a personal computer

- **German historical hands, Kurrent Transcriber 1B (December). Borrow** the December 3 maintainer result for v1.1 on 53 sealed Kurrent Pages, **7.0% median normalized CER** and **85.7% median entity recall**. The card reports a **1.09 GB** GGUF weight file plus its vision projector and an **8.2 s/page** M1 Pro smoke result for v1.1. On December 13, v1.1.1 yielded parseable HTML tables on **15/60** historical table pages versus **0/60** for v1.1. The table references were unannotated, so this measures output structure availability. **Skip** carrying the v1.1 sealed score over to v1.1.1. Use names, completeness and column order as separate checks. [Model, CC BY-SA 4.0 weights and results](https://huggingface.co/13fragments/kurrent-transcriber-1b)
- **Ottoman-Print-OCR-Qwen4B (CC BY-NC 4.0 weights). Borrow** the specialist's supplied-region comparison for N18. The authors report **3.95% raw and 2.37% normalized CER** on 425 held-out crops. The external Naskh set of 376 lines yielded **14.59% raw CER**, versus the site's published **12.34%**. Keep raw Arabic-script scoring alongside normalized scoring and report whole-page layout separately. The held-out result used 16-bit weights, so **skip** quoting it as 4-bit laptop performance. [Model card and evaluation](https://huggingface.co/enesyila/Ottoman-Print-OCR-Qwen4B#evaluation-results) · [External comparator](https://osmanlica.com/test)
- **OCR Board historical v0 (November 9). Borrow** the relative result as a shortlisting signal. LightOnOCR-3-0.8B led the model-judged board on 338 pages. On the 60-page layout-flagged subset, tiled Unlimited-OCR-2 (**3.3B**, 58 completed pages) and dots.ocr (**3B**, 60 pages) ranked above it. **Skip** using those ratings as human-reference CER or extrapolating them to unrepresented scripts. The release contains scores only. [Method, page counts and rankings](https://huggingface.co/datasets/davanstrien/ocr-board-historical-v0)
- **DCC November German handwriting comparison. Borrow** its metric split as a cross-check for compact routes. On 10,854 supplied lines, GLM-OCR scored **7.5% raw CER** and **30% raw WER**, versus LightOnOCR-3-4B at **11.5% CER** and **22% WER**. DCC reports omissions and truncation from LightOnOCR-3 and shows that its Docling integration lost table structure that its native client preserved. **Skip** using the GPU timings as Mac estimates or the line scores as evidence for historical full-page performance. [DCC evaluation and input data](https://dcc-bs.github.io/documentation/evaluation/results.html#reading-handwriting)

This pass used public documentation and published results. It froze zero pages and used 0 Colab compute units, zero Colab calls, zero Mac-heavy-lock acquisitions, zero Gemini or Claude calls and $0 API spend.

## December 16, 2026 · Compare complete runs and keep evidence types visible

### Archived books and the Mac route

**Borrow FineBooks' all-page denominator and blank-page checks.** The
December results give PaddleOCR-VL 1.8 **2.36% all-page CER** on 2,165
BHL pages, compared with **4.76%** for 1.6. The 1.8 figure comes from a
two-stage pipeline that keeps footnotes and side notes. With the
pipeline's defaults, the same model scores **3.77%**. Its driver lacks
per-region token-cap records, and two blank leaves produced spurious
tables. Keep strict accuracy, capped reads, and inventions on blanks
visible together. Run an identical-crop comparison to isolate the
recognizer, then compare the complete pipelines for reading order,
footnotes and blank-page behavior. The local [910-page MLX replay](bench-corpus/ext-paddle-cached-mlx.md)
used whole pages and 1.6 weights. Its numbers measure a different job.
[FineBooks results and run settings](https://github.com/finebooks/bhl-ocr-eval/blob/main/RESULTS.md#one-row-added-2026-12-03) ·
[All-page scoring change](https://github.com/finebooks/bhl-ocr-eval/pull/18) ·
[OmniDocBench module evaluations](https://github.com/opendatalab/OmniDocBench#evaluation)

**Borrow a small books-and-tables slice from the BHL release for an
external comparison.** Use publisher `PageID` and volume IDs to separate
French, German and Latin print, tables and blank or sparse pages. Check
for IMPACT editions already in the corpus and exclude known training
volumes for any affected model. CC BY 3.0 covers the IMPACT transcription.
Use the BHL item rights for the images. **Skip wholesale import** from
OmniDocBench, whose pages are restricted to research use. **Borrow
Indra Tiny and OCRia-nano as CPU pilot candidates for Latin print.** The
December board added controlled CPU runs on the same books. Datalab
explicitly licenses Tiny weights under Apache 2.0. The full Indra weights
use modified OpenRAIL-M.
[BHL data and source rights](https://huggingface.co/datasets/finebooks/bhl-impact-gt#sources--license) ·
[CPU results](https://github.com/finebooks/bhl-ocr-eval/blob/main/RESULTS.md#three-cpu-onnx-rows-added-2026-12-15) ·
[Indra model licence](https://huggingface.co/datalab-to/indra-ocr#license) ·
[OmniDocBench terms](https://github.com/opendatalab/OmniDocBench#copyright-statement)

### Manuscripts and references

| Published source | Borrow or skip |
|---|---|
| **Paleo-Bench v2** | **Borrow scope labels and coverage reporting.** December v2 uses the same folios as v1 and prompts readers to focus on the main text. It keeps failed attempts and distinguishes saved Argon runs from Carbon. Label those score versions separately. **Skip scan import.** Confirm holder rights for any individual item and keep biblical recall controls outside OCR accuracy. [Versioned method and run notes](https://github.com/d-flood/paleo-bench#update-benchmark-results) |
| **Editio-Bench and Source Library** | **Borrow reference labels.** Distinguish diplomatic transcription, normalized edition comparison and model-judged review. The accessible Editio replication notes show how expanded abbreviations can give memorized text credit under loose scoring. Source Library reports 75 expert-transcribed pages from 52 manuscripts as a separate panel and clusters intervals by manuscript. **Skip normalized editions and model-judged outputs as ground truth.** Cite the older Editio replication on its own terms. The December v2.1 methods post was unavailable to recheck in this pass. [Editio provenance](https://kmpenner.github.io/dse-ai-benchmarks/resac2026/PROVENANCE/) · [Source Library methods](https://sourcelibrary.org/quality/handwriting#the-strongest-evidence-75-pages-transcribed-by-scholars) |
| **ICDAR medieval handwriting and HTR-United** | **Borrow the test split and manuscript IDs** for French/Latin/Spanish, unseen Occitan and cross-family Czech. The same PERO submission reports 10.27% CER and 52.44% word error on Czech. Preserve word errors with character scores when testing an unfamiliar language. Whole facsimiles and ALTO boundaries support separate layout and supplied-line tasks. **Skip claims of an independent CATMuS test** until model-specific manuscript IDs and training splits agree. Use the rights on each HTR-United deposit and holding record. [Official dataset](https://cmmhwr26.inria.fr/dataset/) · [Competition results](https://cmmhwr26.inria.fr/results/) · [HTR-United catalogue](https://htr-united.github.io/catalog.html) |
| **NDL Meiji-era print** | **Borrow the Part 2 inventory and annotation schema as a lead for N7.** The 3,997-image release pairs scans and directional line XML and carries a Public Domain Mark. NDLOCR trained on the release. Use its overlap inventory to exclude those pages from an independent NDLOCR test. The character mappings also fold some historical forms. **Skip the bulk NDL OCR text as a reference.** A fresh N7 draw still needs at least 20 full pages with independently verified human text and clear rights. [Part 2 data, schema and rights](https://github.com/ndl-lab/pdmocrdataset-part2#readme) · [NDL OCR-derived full-text collections](https://lab.ndl.go.jp/dl/) |

For ArchiveOCRBench, cite external results with the release, unit of
measurement, source rights and completed/attempted counts. Put external
CER beside the relevant local results as context. For the extension,
use the original publisher transcription or approved expert reference
and retain its source, edition and training-split provenance. Use
book- or manuscript-level intervals when the sample spans several works.

## December 16, 2026 · Compact BHL OCR routes

The `board-2026-12-15` release uses 2,165 pages from six books, including
428 sparse or blank pages. The table records the board's results. Sparse CER
can exceed 100% when predictions add more characters than the reference contains.
The sparse set includes plates and pages with legitimate small amounts of text,
so the aggregate measures excess character edits across that slice. It cannot
establish how often a genuinely empty page receives text.

| BHL route | All-page reading CER | Diplomatic CER | Sparse reading CER | Looped |
|---|---:|---:|---:|---:|
| PaddleOCR-VL-1.8 | 2.36% | 12.05% | 378.11% | 0/2,165 |
| Granite Docling V2 2B | 3.02% | 5.64% | 202.67% | 0/2,165 |
| OvisOCR2 | 3.25% | 5.70% | 279.40% | 55/2,165 |
| MiniCPM-OCR-1.0 | 3.33% | 6.04% | 228.89% | 0/2,165 |
| Kraken BLLA + PP-OCRv6 medium | 3.38% | 4.05% | 233.66% | 0/2,165 |
| LiteParse + OCRia-nano-1 | 4.62% | 7.65% | 227.36% | 0/2,165 |
| Indra OCR 1.2 | 5.13% | 10.66% | 226.86% | 0/2,165 |
| Indra Tiny | 5.37% | 11.26% | 234.79% | 0/2,165 |

Reading CER folds distinctions such as long s, case and ligatures. Diplomatic
CER preserves those distinctions. Observed OvisOCR2 reading CER on completed
outputs was 3.00%, while treating its 55 capped repetition loops as empty
raised it to 3.25%. Report both views with explicit counts for looping caps,
other caps, blank responses and producer errors. Retain page furniture in the
reference when measuring added text so faithful headers and folios do not count
as hallucinations. For blank pages, report the number receiving text and the
number of inserted characters separately. Resample whole volumes for uncertainty
when multiple pages share a source. The lowest reading CER in this group belongs
to PaddleOCR-VL-1.8, and the lowest diplomatic CER to Kraken + PP-OCRv6.
[Board release](https://github.com/finebooks/bhl-ocr-eval/releases/tag/board-2026-12-15) ·
[Scoring methodology](https://github.com/finebooks/bhl-ocr-eval/blob/main/DESIGN.md).

On the separate ArchiveOCRBench Mac pilot, OvisOCR2 returned text on ten of
twelve pages. Its two repetition stops lowered mean normalized edit
similarity from 86.83% on answered pages to 72.36% over all attempts. The
small pilot and the BHL release use different images, checkpoints and serving
settings. Their different loop rates motivate keeping failure-inclusive
scores visible alongside each route’s answered-page results.
[Mac benchmark and deployment evidence](indra-bhl-compact-20261216.md).

## December 16, 2026 · Diagnose reading order and overcorrection

**Borrow separate scores for recognition and reading order.** On the most
complex layout level in the National Diet Library's NDLOCR 2.0 evaluation,
the within-line score was 0.075 and the line-order score was 0.2111. The
two scores have different denominators. The library also traced weaker
results on older print to missed text regions and retrained the layout
detector for 2.1. For vertical or multicolumn pages, report detected-line
coverage and order errors alongside character error rate. This requires
published line geometry and order labels. **Skip using either NDL score as
whole-page CER or evidence for a fresh Meiji draw.**
[NDL evaluation and redevelopment report](https://lab.ndl.go.jp/data_set/r4ocr/r4_software/)

**Borrow the prewar portion of honmono-ocr-test as a supplied-line
comparison.** Its 8,768 NDL PDM crops are available under CC BY 4.0
according to the dataset card. Keep the attribution and disclose its
90-degree rotation of vertical crops and compatibility normalization
(NFKC). The publisher's 87.5% whole-line exact match for honmono v6-small
on that portion is a recognizer result with a crop already supplied.
**Skip importing the crops as full-page ground truth or claiming an
independent result for NDL-trained routes.** Trace crops back to their
source books and exclude known training overlaps for each route. The
ICDAR scene-text portion comes from public train and validation splits.
[Dataset, results and reuse terms](https://huggingface.co/datasets/eridgd/honmono-ocr-test)

**Borrow a compact Kurrent candidate and report its checked references
separately.** The LightOnOCR-3-1B historical German fine-tune (CC BY-SA
4.0) reports 4.74% CER and two runaway pages across 610 validation pages.
Only 530 references were checked. The split holds out page IDs within
sources. **Skip using that aggregate as an independent result on unseen
writers.** For extension intake, look for unmodified scholarly texts and
matched scans from a different collection, check both reuse terms, then
compare the candidate against the base reader on whole pages from writers
absent from its documented training sources.
[Model and evaluation](https://huggingface.co/b-straub/LightOnOCR-3-1B-Historic-German-Handwriting#evaluation) ·
[Training inventory and source rights](https://b-straub.github.io/historic-htr-ocr/data.html)

**Borrow HIPE-OCRepair's unchanged OCR baseline and per-unit comparison.**
Report how many units improve, tie or degrade, and show the breakdown by
initial OCR quality. The competition found gains strongest on noisier
inputs. Its normalized character match error rate gives a measure of
search-text recovery. **Skip using it to rank scan readers or measure
diplomatic fidelity.** The v0.9.5 references were manually revised after
organizers inspected top system outputs and have since been published.
Use that release for reproducibility and a fresh source-level holdout for
independence. Keep previously public Overproof and NZZ splits out of any
claim of a blind comparison, and use the original holding record for any
scan reuse.
[Scoring and split rules](https://hipe-eval.github.io/HIPE-OCRepair-2026/evaluation) ·
[Competition findings](https://arxiv.org/abs/2607.08143) ·
[Final data and reference changes](https://github.com/hipe-eval/HIPE-OCRepair-2026-data/releases/tag/v0.9.5)

## December 16, 2026 · Arabic memoirs and Hebrew press

**Borrow the NAKBA NLP 2026 line benchmark as external evidence for
mid-century Arabic handwriting.** On the Omar Al-Saleh memoirs
(1951–1965), Misraj AI led the official ranking at 7.9% character error
rate (CER), while Ketaba led the per-line ranking at 8.2% and had 9.4%
on the official metric. The 2,671-line test clips both measures at
100%. Report whether CER pools edits across all characters or averages
individual lines, since the choice changed the winner here. The
organizers list scans and expert DOCX transcriptions under CC BY 4.0,
with a Hugging Face sign-in and acceptance of access terms required.
For a future full-page draw, use that original release and require
stable page-to-text joins for at least 20 distinct pages. **Skip using the supplied line crops
as page references or using system submissions as truth.** Trace the
task crops to the original volumes before testing. Models trained on
the memoirs, including shared-task fine-tunes, lack an independent
comparison on this source. Exposure of general readers remains unverified.
[Shared-task paper and scoring protocol](https://aclanthology.org/2026.nakbanlp-1.7/) ·
[Publisher's page release](https://huggingface.co/datasets/U4RASD/omar-al-saleh-manuscripts-full) ·
[Publisher's line release](https://huggingface.co/datasets/U4RASD/omar-al-saleh-manuscripts-segments)

**Borrow HaZefira as a published Hebrew newspaper layout diagnostic.**
HebOCRBench locks 34 pages of mixed square and Rashi type. On this
material, Rivok's Docling comparison reports that 83–93% of side-by-side
blocks were ordered left first across four OCR routes, with the number
of block pairs changing by route. Score right-to-left order on the
same annotated block pairs for all readers and report coverage for
missed pairs. Preserve logical Unicode order for text scoring. **Skip
using this as a pure-Rashi result or an independent extension draw.**
HeOCR's partial training-roster check found exact line text matches on
four of the 34 pages. The benchmark's MIT license covers its code.
Before reusing any scans, confirm the terms for the exact OmiLab archive
and the National Library of Israel images.
[Benchmark and source notices](https://github.com/alexs88320/HebOCRBench/blob/main/THIRD_PARTY_NOTICES.md) ·
[Docling layout measurements](https://github.com/RivoksLab/docling-hebrew-ocr/blob/main/bench/RESULTS.md) ·
[HeOCR overlap disclosure](https://heocr.org/en/benchmarks.html) ·
[OmiLab source project](https://github.com/omilab/historical_press)

**Borrow MAKHZAN's annotation coverage field.** Its paper identifies
292 pages with complete text-region segmentation, including marginal
and interlinear elements, out of 1,497 page images. Use an explicit
coverage field when scoring layout so a reader that finds genuine prose
outside a main-text-only reference is scored against the intended scope.
Retain the upstream training, evaluation or research designation by
page and group any new split by document. **Skip importing the release
as an open-redistribution or model-independent test set.** The release
uses CC BY-NC-SA, and its training subset is documented as such.
[Dataset paper and metadata](https://reference-global.com/article/10.5334/johd.465?tab=article) ·
[Versioned dataset deposit](https://doi.org/10.5281/zenodo.19861912)

## December 16, 2026 · Vowel marks, writer splits and WildHandBench availability

**Borrow IRHAS's vowel-mark diagnostic for Aljamiado** (Ibero-Romance
written in Arabic script). The authors report 663 pages from 19
manuscripts. Corrected predictions received a second review. In
five-fold testing with manually corrected line masks, 57.30% of the
reported edit errors concerned vowel marks or other combining
diacritics. For ArchiveOCRBench, keep the mark-sensitive character score
and add a diagnostic for mark errors. Record whether readers received
full pages or corrected line crops. Preserve stable manuscript and
folio IDs and hold out entire manuscripts when comparing with a
fine-tune. Treat models trained on IRHAS extracts as exposed and general
model exposure as unknown. **Skip importing or redistributing the
bundle at this stage.** HTR-United lists CC BY-SA 4.0, while the data
paper lists CC BY-NC-SA 4.0 and separate image terms by holding
institution. The deposit could not be verified directly in this pass.
Before freezing an extension, confirm the exact deposited terms and
joins for at least 20 distinct eligible pages. Count folios after
resolving any spreads.
[Data paper and scoring protocol](https://reference-global.com/article/10.5334/johd.646?tab=article) ·
[HTR-United catalogue](https://htr-united.github.io/catalog.html) ·
[Deposit cited by the authors](https://doi.org/10.5281/zenodo.21824878)

**Borrow BullingerDB's two writer splits for local handwriting tests.**
Test on new letters from known writers and separately on letters from
writers absent from training. Group by letter so pages from a single
letter travel together. This measures whether gains on a familiar hand
carry over to new correspondents. **Skip the bulk release for the
extension's diplomatic page references.** The authors report
automatically refined alignment of semidiplomatic scholarly
transcriptions, including expanded abbreviations and added punctuation.
The authors measured 6.5% character error in those references against
50 manually annotated pages. The earlier writer-adaptation release
offers 1,878 human-corrected lines, whose paired crops could serve as a
line diagnostic once asset terms are confirmed. Keep this out of page
scores and check letter IDs against earlier Bullinger training releases
before calling a model comparison independent. Confirm the specific
images' and references' terms at the deposit before reuse.
[ICDAR paper, sections 3.2–3.3](https://arxiv.org/html/2605.30235v1) ·
[Bulk deposit](https://doi.org/10.5281/zenodo.19728926) ·
[Earlier corrected line set](https://tc11.cvc.uab.es/datasets/BullingerDB_1/gt_3_1)

**Borrow WildHandBench's independent review protocol and distinguish
error type from error frequency.** The authors describe a second
annotator verifying each reference. Their Prior-Driven Error measure
uses a reference language model to flag errors that substitute more
probable text and also flags insertions. Report it alongside the
overall error rate, with the reference model and task type named.
The paper reports about 63–79% for functioning readers, versus 49.27%
for the human baseline. Its wider
range includes a system with 9.46% overall performance. **Skip data
intake.** As of December 16, the paper and public searches for a linked
dataset did not surface a download pairing images with human-verified
references. The paper's historical-archives category has just 17
samples, below the extension minimum even if each were a distinct
page. On release, check for a larger eligible draw with stable source
IDs, image and annotation rights, and known model-training overlap.
Public web sourcing leaves possible pretraining exposure.
[Paper, Table 2 and Appendix A](https://arxiv.org/html/2608.22959v1) ·
[Hugging Face paper listing](https://huggingface.co/papers/2608.22959)

## December 16, 2026 · Colonial hands, typescripts, Tibetan and map sources

### Spanish, Portuguese and New France manuscripts

**Borrow the image-resolution result and hand classes from Unlocking
the Colonial Archive.** Expert palaeographers transcribed New Spain
documents literally, keeping spelling, punctuation and abbreviations,
and a second team member reviewed each transcription. On Procesal
Simple test pages, archive-website images of at most 1.24 megapixels
gave a median 26.04% character error rate (CER, n = 17). Phone captures
of 8.41 megapixels gave 14.53% (n = 18). The Itálica Cursiva model
scored a median 7.61% CER on 60 test pages from 12 documents dated
1554–1712. On one Archivo General de la Nación volume it scored
14.12–15.97%, against 20.16–23.70% for the general Coloso Español
model. For ArchiveOCRBench, record each page image's pixel dimensions
and report scores by resolution band. For colonial Spanish pages in L12
and L33, keep the hand class (Itálica, Procesal, Redonda) on each row.
Archive Processor's capture advice can cite the phone result: a
full-resolution capture read better than the archive's web image of the
same kind of hand. **Skip intake.** The article (CC BY-NC 4.0) promises
the models but releases no page images or transcriptions, and the images
come from the archives' websites. Its 5.25% Redonda figure rests on one
validation page.
[Article, Table 1 and sections 4–5](https://doi.org/10.1080/20548923.2025.2484828)

**Borrow the Montréal project's fresh-page check.** *Donner le goût de
l'archive* trained Transkribus models on 17th-century Montréal court and
notarial records. Its combined model, trained on 1,013 pages from nine
hands, scored 10.70% CER on its validation set and 7.17% on ten new
bailliage pages written by six different hands. Two single-clerk models
also scored lower on ten representative pages than on validation
(5.88% against 11.34%, and 5.04% against 8.15%). Harmonizing the
transcription protocol lowered one of them from 14.10% to 11.34%
validation CER, and pages from negative microfilm were removed from
training. For L25, quote specialist models on fresh pages rather than
their own validation sets, label each page's hand, record microfilm
polarity, and apply one transcription protocol to the reference before
scoring. **Skip intake.** The authors state that they had made none of
their models or datasets public, and the records are held by BAnQ.
[Project report, sections 2–4](https://jdmdh.episciences.org/12556/pdf)

**Hold the Portuguese grammars corpus as an L29 lead.** The January 2026
deposit is CC0 and pairs Biblioteca Nacional de Portugal facsimiles of
six first-edition grammars (1536–1864) with text from a Transkribus
model. For the 1536 Oliveira and 1540 Barros grammars, the authors
checked the model output against the facsimiles and the modern critical
editions. One annotator applied palaeographic normalization across the
corpus, so the text is not a diplomatic reference. The model's 2.58%
validation CER comes from the same six books. **Borrow** the two
16th-century grammars only for a normalized reading score, and only if
the normalization rules can be applied to both reference and output, as
the E1 long-s mapping is. **Skip** the later grammars, whose checking is
not described, and the in-domain model figure. Per-book page counts are
not stated, and CHURRO-DS Portuguese sources need checking against these
editions before any freeze.
[Data paper](https://doi.org/10.5334/johd.542) ·
[Deposit, DOI 10.5281/zenodo.18354169](https://doi.org/10.5281/zenodo.18354169)

**Borrow P.S. Post Scriptum as a discovery lead for Iberian letters.**
The project published palaeographic transcriptions of about 4,800
private letters (2,369 Portuguese and 2,446 Spanish, 1500 to the 1830s).
Use its letter IDs and archive shelfmarks to find L23, L28 and L29
manuscript candidates. **Skip intake.** The RIDE review found the TEI
downloads marked "Copyright 2013, CLUL" with restricted status and no
open licence, and each archive grants facsimile reuse separately.
[Project](https://www.clul.ulisboa.pt/en/projeto/ps-post-scriptum) ·
[RIDE review](https://ride.i-d-e.de/issues/issue-10/post-scriptum-digital-archive/)

### Failure labels for newspapers

**Borrow three failure labels from Beyene and Dancy's March 2026
survey** (CC BY 4.0). On *The Weekly Advocate* (1837), Tesseract read
across column rules and merged articles, Surya repeated character
sequences, and olmOCR 2 replaced names and other entities with more
probable text. Name these as column collapse, repetition loops and
corrective hallucination in ArchiveOCRBench failure notes beside CER,
and record "undisclosed" when a route publishes no training-data
inventory. **Skip** the survey's
secondary accuracy figures as benchmark evidence. Its single-page case
study is a diagnosis, not a score.
[Survey, sections 2–5](https://arxiv.org/abs/2603.25761)

### Late-20th-century typescripts

**Borrow the OCR Berrutti Dataset as a late-20th-century typescript
candidate.** The Universidad de la República (Uruguay) released 175
full pages from the Berrutti Archive microfilm. Most are typewritten
intelligence reports from the military dictatorship, many with
handwritten notes; the repository gives 1968–1985. Three independent
reviewers transcribed the full text by hand. Transcriptions are CC BY
4.0. Images are CC BY-NC-SA 4.0 and follow a registration form, terms
like those of the DUTI and Livingstone draws already in the active
manifest. Uruguay's national human rights institution (INDDHH) reviewed
each document under Uruguayan law and authorized its use. A November
2026 study scored 18 readers on all 175 pages with micro-averaged CER:
Surya-OCR 8.15%, Qwen 3.6 9.78%, PP-OCRv5 10.73%, PaddleOCR-VL 13.85%,
Chandra-OCR 14.62% and Tesseract 20.34%. Exact-match coverage of 5,209
annotated names, dates and identifiers reversed the top pair: Qwen 3.6
recovered 85.39% and Surya 67.19%. **Borrow** an entity-preservation
score with stated edit tolerances beside CER for typescripts, letters
and registers. For the extension, pin v3.0 and draw 40 of the 175 pages
as a South American late-20th-century typescript stratum, crediting the
university and INDDHH. Given the subject matter, publish scores and page
IDs rather than page images. The pages have been public since May 2025,
so general-model exposure is unknown. The entity labels are promised on
acceptance. **Skip** the study's starred second Qwen 3.6 row, whose
setting this pass did not establish.
[Dataset, versions and terms](https://github.com/camilomarino/ocr_berrutti_dataset) ·
[Image download](https://iie.fing.edu.uy/proyectos/berrutti-ocr/ocr-berrutti-dataset-v3/) ·
[Entity-aware evaluation, Table I](https://arxiv.org/abs/2610.33004)

**Skip Tapuscorpus as an independent typescript check.** The CC BY 4.0
HTR-United set pairs about 150 French typewritten pages (1896–1984) with
human-corrected PAGE XML. Only 26 pages carry dates from the 1960s or
1980s, and the CHURRO-DS paper cites it as a source.
[Tapuscorpus](https://github.com/HTR-United/tapuscorpus)

### Tibetan, Cyrillic and Central Asian sources

**Borrow the BDRC Tibetan OCR Benchmark for an N21 replacement draw.**
Its 472 public pages were hand-transcribed by Dharmaduta, main text box
only, with shorthand kept as written. Transcriptions are CC0. BDRC
claims no copyright over the scans and leaves the underlying works'
copyright to the user. BDRC withholds 598 more pages, 382 of them to
detect overfitting. The pages span manuscripts, blockprints, metal type,
typewriter and modern print in Uchen, Ume and cursive styles. On
November 7, BDRC regenerated the references for 47 synthetic
digital-font pages and 11 manuscript pages after manual review and a
model-agreement analysis. For N21, pin the revision and draw 40 Uchen
woodblock or manuscript pages, preferring local records and other
non-canonical works, since canonical Buddhist texts invite recall.
Exclude the synthetic pages and the 11 revised pages, and mark
marginalia and pagination as outside the reference's coverage. BDRC's
Yigdzin model held the benchmark pages out of training. Record other
routes' exposure to these works as unknown unless their cards say
otherwise. A third-party copy of the leaderboard (September 11) lists
all-styles CER of 0.015 for Yigdzin-v1 and 0.31 for Gemini 3 Pro. The
leaderboard itself did not load in this pass, so treat those figures as
provisional.
[Benchmark card, terms and changelog](https://huggingface.co/datasets/BDRC/tibetan-ocr-benchmark)

**Hold the Divergent Discourses Tibetan ground truth for a
late-20th-century draw.** Leipzig's December 2025 deposit has 1,533
pages and 161,482 words from the 18th to 20th centuries: legal
documents, books from the 1950s–1980s and newspapers from the
1950s–1960s. Human transcribers keyed every page in Transkribus and a
second annotator verified all of them. The record is CC BY 4.0 and does
not state image rights separately. It is the full training set of the
Tibetan Generic 0.1 model (3.58% CER) and has no held-out split, so
treat that model and its derivatives as exposed. Draw 1950s–1960s
newspaper pages once the newspapers' image rights are confirmed. The
deposit does not give page counts by period.
[Deposit, DOI 10.5281/zenodo.17802925](https://doi.org/10.5281/zenodo.17802925)

**Borrow the historical-letter error rate from Levchenko's
18th-century Russian study for E7.** The study used 1,029 pages from
428 civil-script books (1750–1800) in the National Library of Russia.
A TrOCR draft was fully reviewed by hand, and a second verifier's audit
found 98.6% exact line matches. In full-page reading, Gemini-2.5-Pro
scored 3.36% CER and 9.83% error on historical letters. Qwen-2.5-VL
scored 5.81% and 16.40%, and GPT-4o 9.23% and 20.70%. The readers also
inserted letters older than the print, such as ѧ for я, confused ѣ and
е, and dropped or swapped ъ. For E7, report historical-letter errors
separately and count both modernization and over-historicization. The
specialist baselines (Surya 45.96%, Transkribus PyLaia 26.93%) were
scored on a 100-page sample, so do not set them beside the full-page
table. **Skip intake for now.** The full references are promised on
publication, the public sample's data terms are unverified, and the
draft came from a model.
[Study, Tables 1–3](https://arxiv.org/abs/2510.06743)

**Skip Perestoroha-OCR as a model comparison, and borrow its warning.**
The CC BY 4.0 set has 430 index cards on which 20th-century scholars
copied a 1605–1606 Old Ukrainian polemic by hand. Claude Opus 4.7 and
4.6 drafted the references before human proofreading. The paper's best
scores went to those same models: 2.51% and 4.16% CER on 152 cards,
against 14.56% for Qwen3.6-27B. A reference drafted by one model family
cannot fairly rank that family. ArchiveOCRBench's ground-truth rule
already excludes such references.
[Dataset card](https://huggingface.co/datasets/lang-uk/perestoroha-ocr)

**Hold the Chagatai line set for N19.** The CC BY-SA 4.0 release pairs
2,531 manually annotated lines from 230 pages of Jarring Collection
manuscripts with the ATMO project's transcriptions. Lund University
Library reproduced the scans by permission. With a page-level
80/10/10 split, fine-tuned TrOCR-large scored 9.82% CER. **Borrow** the
page-level split and use the crops as a line diagnostic. Hold a
full-page draw until Lund's page terms and whole-page ATMO
transcriptions are confirmed.
[Line set and terms](https://huggingface.co/datasets/chagatai-htr/Chagatai-HTR-Snippets-v1.0) ·
[Benchmark paper](https://www.mdpi.com/2078-2489/17/11/1085)

No open page-level reference was found for traditional Mongolian. BDRC's
1718–1720 Beijing Mongolian Kanjur is open access but has no
transcriptions or copyright statement. A 2024 Inner Mongolia University set of
771 pages from 1947–1952 Mongolian movable-type newspapers has
unverified access and terms.
N43 stays pending.

### Maps and reading order

**Borrow ICDAR MapText's task split if maps become a stratum.** The
2024–2025 competitions score word detection, phrase linking and
recognition separately. Their main score combines recall, precision,
box tightness and character accuracy. Maps and plans would need
word-level scoring rather than page similarity. Two open sources could
supply such a draw. EPFL's Paris and Jerusalem City Maps Text Dataset
has 82 maps (BnF, the Bibliothèque historique de la Ville de Paris, the
National Library of Israel and Commons) with 7,528 words in English,
French and German. Two paid master's students transcribed them
diplomatically, and the images and labels are CC BY 4.0. IGN annotators
labelled 253 Napoleonic cadastre tiles from the Val-de-Marne archive
under CC BY-SA 4.0. **Skip** the competition test sets, whose labels
stay private for later submissions. No map item is queued.
[Scoring code](https://github.com/icdar-maptext/evaluation) ·
[Paris and Jerusalem maps](https://zenodo.org/records/14982663) ·
[IGN cadastre tiles](https://zenodo.org/records/14392548)

**Borrow NewsBench's reading-order gap.** It subtracts one minus CER
from an order-free bag-of-words F1. Text recognized but read in the
wrong order widens the gap. Its 19 Library of Congress pages
(1850s–1919, 15 scored) carry volunteer transcriptions corrected to a
diplomatic standard, with 269 listed corrections. That is too few
pages for a stratum. Report the gap on L9 and the newspaper extension
strata.
[NewsBench data, metric and errata](https://github.com/nealcaren/newsbench)

**Borrow the Berlin State Library's article-coherence pages for L9
order checks.** The December 1 release (CC BY 4.0) has 501 ZEFYS
newspaper pages (1746–1944, 48 titles, in runs of three consecutive
pages) plus 183 BnF and 200 National Library of Finland pages, with
manual article boundaries and reading order. Score article order and
boundaries apart from character accuracy. **Skip** it as a text
reference. Its PAGE-XML carries Eynollah and PERO OCR output, and its
Berlin pages need checking against the Europeana Newspapers deposits.
[Dataset, DOI 10.5281/zenodo.20265989](https://doi.org/10.5281/zenodo.20265989)

### WildHandBench, later check

Still no release. arXiv has only the August 24 version, with no code or
data link. The Hugging Face paper page links no dataset, model or
Space, and GitHub and Hugging Face searches found none. The paper's
method adds a detail: three multimodal models transcribed every
document as suggestions before the primary annotator wrote the
reference and a second annotator reviewed it. Model suggestions can
pull a reference toward probable text, the error that its Prior-Driven
Error measure counts. When the data appears, record that bias alongside
the release checks above.
[Paper, Section 3 and Appendix A](https://arxiv.org/html/2608.22959v1)

This pass used public documentation and published results, with three
Sonnet research subagents reading the web. It froze zero pages and used
no Colab compute, no Mac heavy lock, no OCR model calls and $0 API
spend.

## December 16, 2026 · Business records, manuscript follow-ons for frozen print strata

### Ledgers, price lists and company records

**No public benchmark pairs historical account books, ledgers, price
currents or exchange lists with a human-verified cell-level reference.**
Searches covered the Datini letters, Hudson's Bay Company, Barings,
Paris and Frankfurt bourse sheets, shipping and insurance registers, the
ICDAR 2025 competitions and the Correia–Luck balance-sheet method
(quipucamayoc, which publishes code and no reference set). The S3
ledger and form stratum therefore stays unfrozen under rule 5: no
published reference exists, and none may be made here. Record the gap
on ArchiveOCRBench as untested, not as a failure of any route. Modern
financial-report sets (LEDGER, FY2009–2024) are **skipped** as out of
period. [quipucamayoc paper](https://arxiv.org/abs/2204.00052) ·
[LEDGER](https://arxiv.org/abs/2606.13100)

**Borrow GLOBALISE for a Dutch company-handwriting stratum (E4).** The
Zenodo deposit holds about 6,000 manually transcribed, randomly selected
scans of 17th–18th-century VOC and WIC records and 19th-century
notarial deeds, under CC BY 4.0, beside about 3 million machine HTR
pages. Draw only from the hand-transcribed scans, never the HTR bulk,
and stratify by archive series so one clerk's hand does not fill the
40. The release gives only "more than 90% of characters" for its own
model, so there is no figure to cite. The VOC series is widely used for
Dutch HTR training, so note the contamination risk beside each score.
E4 currently has no Dutch handwriting.
[GLOBALISE ground truth and HTR, v7.1](https://zenodo.org/records/6414086)

**Reichsanzeiger-GT: record its provenance before the E5 draw.** The
2024 data paper says Tesseract (the Mannheim frak2021 model) drafted
the text, four transcribers corrected it twice in Transkribus and a
second transcriber verified it. That is independently published and
human-verified, and no LLM was used, so it passes rule 5, but the
measurement card should say the reference began as Tesseract output: a
reference corrected from OCR can keep that engine's spacing and
normalization choices and flatter similar routes. The 101 pages
include 412 table regions, so its market tables can supply a printed
table slice inside E5. Images carry the Public Domain Mark and
transcriptions CC BY 4.0.
[Data paper](https://pmc.ncbi.nlm.nih.gov/articles/PMC10980999/) ·
[Dataset, DOI 10.5281/zenodo.10144094](https://doi.org/10.5281/zenodo.10144094)

**Hold GloSAT for table structure only.** 500 images of 1830s–1970s
weather-station and ship-log tables carry table, header and cell boxes
but no text. CascadeTabNet found tables at F1 1.0, but cell-level
structure scored only 0.38 weighted F1 (rows 0.57, columns 0.92): row
separation, not column finding, is where ledger-style tables break.
Borrow that row/column split for any TEDS reporting. Hold the data: the
repository mentions a heuristic cell-candidate generator, so it is
unclear how much of the cell layer people drew.
[GloSAT tables](https://zenodo.org/records/5363457) ·
[Code and annotation notes](https://github.com/stuartemiddleton/glosat_table_dataset)

**Hold TIME US.** 248 Paris Prud'hommes register images (1858 and 1878)
in ALTO and PAGE under a repository-wide CC BY 4.0; who transcribed it
and whether a model pre-filled lines is unstated.
[HTR-United TIME US](https://github.com/HTR-United/timeuscorpus)

### Manuscripts and second editions for N11, N16, N20, N23 and N35

N11 Bengali, N16 Armenian, N20 Tamil and N23 Thai are frozen from print,
and N35 from Old Cyrillic manuscripts. These sources would add a second
period or medium.

- **N16 manuscript follow-on · borrow Dulaurier.** Calfa and the BnF
  Datalab published 42 full pages of medieval Armenian historiography
  from microfilm (1,467 lines, 54,294 characters), with named
  transcribers, under Apache 2.0. The README reports 98.56% mean
  character accuracy for Calfa's own models. Before the draw, confirm
  the image terms and that the lines were keyed by hand rather than
  corrected from model output. **Hold** nomikos-project's 34 pages of
  BnF Arménien 172: one hand, and a "nomikos-mixed" licence field with
  no stated terms.
  [Dulaurier](https://github.com/calfa-co/datalab-dulaurier) ·
  [nomikos Armenian HTR](https://huggingface.co/datasets/nomikos-project/armenian-manuscript-htr)
- **N20 second source · hold the 2025 Tamil OCR benchmark.** Sivashanth,
  Sarveswaran and Charles publish 164 printed pages, one sample per
  decade from 1850, with full-page transcriptions, lines and boxes,
  under CC BY 4.0. The abstract says experts verified the references
  and commercial systems led, without figures. Its pre-1980 slice is
  about 14 pages, below a stratum, so use it as a cross-period check on
  N20 routes once the repository says how the references were drafted.
  [ICTer 18(3), 2025](https://icter.sljol.info/articles/10.4038/icter.v18i3.7305)
- **N11 second source · borrow BL Bengali REID2019.** The British
  Library's Two Centuries of Indian Print release has 81 full Bengali
  pages (1713–1914, 400 dpi TIFF, PAGE XML) from the ICDAR 2019
  competition; the record states public-domain images and text. It
  reaches 60 years earlier than the frozen 1887–1894 draw. Confirm the
  terms on the record page (it rate-limited this pass) and use the
  "improved coordinates" version. A public competition set carries
  some training exposure.
  [BL record](https://bl.iro.bl.uk/entities/product/002cb2cd-461f-40a1-ae79-59419464709b)
- **N23 Lanna · skip Pappim as truth.** The Chiang Mai Tai Tham print
  release (1892–1964, 62,740 lines, CC BY 4.0) was transcribed by a
  vision-language-model ensemble with character voting. Only 373 lines
  across eight books were human-verified (3.68% diplomatic CER for the
  ensemble). Rule 5 excludes the bulk text; the scans remain a lead if
  a human edition of the same books appears.
  [Pappim, Zenodo 25132607](https://zenodo.org/records/25132607)
- **N35 follow-on · hold Glagolitic.** The 14th–15th-century Croatian
  Glagolitic model (Cod. Vind. Slav. 3 and the Second Beram Breviary)
  reports 5.33% CER on 1,361 validation lines, but only the model is
  public; the 31 validation pages are not. **Borrow** from the 2026
  Church Slavonic VLM study only its warning: on nine 18th-century
  Valamo pages Gemini 3 Flash scored about 6.1% CER and GPT-5 about
  18.6%, and Gemini reached about 22.3% on one 14th-century Gospel
  manuscript. Nine pages are far below a stratum, and liturgical text
  is heavily online.
  [Glagolitic model](https://huggingface.co/achimrabus/crnn-ctc-glagolitic) ·
  [Church Slavonic study](https://arxiv.org/html/2604.11724v1)

No public human-verified historical page set was found for Thai or Lao
manuscripts, Telugu or Kannada. Malayalam LeafOCR-Line and the Vedic
VedOCR set are **skipped**: the first has line masks without text, the
second one hand in line crops.

### WildHandBench

Not rechecked in depth this pass; the earlier pass today found no
release.

This pass used public documentation and published results, with two
Sonnet research subagents reading the web and two pages checked
directly. It froze zero pages and used no Colab compute, no Mac heavy
lock, no OCR model calls and $0 API spend.

## December 16, 2026 · English manuscripts, new November–December papers and prior-driven errors

### Early modern and 18th-century English hands

L1 to L3 already draw on By the People, the Washington Papers and
Bentham. This pass looked for a second source with page images that can
be downloaded and paired with a reviewed human transcription.

- **Papers of the War Department, 1784–1800 · lead.** About 42,880
  documents in American clerical and secretary hands. Volunteer
  transcriptions go through editorial approval and are published as
  markdown under CC BY 4.0 (the repository code is MIT). The same
  repository also holds AI transcriptions (`data/transcriptions_ai.json`),
  which must never be drawn. Before a draw, find the image licence, since
  the images are served from object storage rather than the repository,
  and count the approved pages. The text has been on GitHub, so treat it
  as possibly seen in training and report results from it separately.
  [repository](https://github.com/chnm/pwd) ·
  [project guide](https://wardepartmentpapers.org/pages/)
- **Folger Early Modern Manuscripts Online · lead, small.** 100 documents
  on 296 images, 16th–17th-century English hands, with diplomatic and
  regularised texts by Folger editors. The homepage gives no licence.
  Check the Folger terms and a TEI download first. Enough for one stratum
  at most. [EMMO](https://emmo.folger.edu/)
- **Shelley-Godwin Archive · hold.** Only the pages marked as vetted
  qualify (Frankenstein, Prometheus Unbound and a few more). Image terms
  vary by holding library, and the overall CC BY-NC-SA 2.0 needs checking
  item by item. The TEI has long been on GitHub.
  [about](https://shelleygodwinarchive.org/about/)
- **Skip:** Shakespeare's World (raw volunteer consensus with no edited
  reference, by its own dataset paper), MarineLives (images only on
  request, and one volume is a Claude reading), Trove and Papers Past
  (open, unreviewed line corrections chosen by volunteers, so no defined
  page set) and Founders Online (no manuscript images). The Newton and
  Darwin projects were not resolved: Newton's text appears to be
  CC BY-NC-ND, and Darwin's terms were not found.
  [Shakespeare's World data](https://openhumanitiesdata.metajnl.com/articles/10.5334/johd.237) ·
  [MarineLives HCA](https://github.com/Addaci/HCA) ·
  [Founders FAQ](https://founders.archives.gov/help/FAQ)

No Canadian or other colonial English source turned up; the search was
narrow, so this is a gap in the search, not evidence that none exists.

### Papers from November and December 2026

- **ATHAAR · lead for E6 manuscripts.** A medieval Arabic scientific
  manuscript set annotated by hand under guidelines drawn from textual
  criticism, with several witnesses of the same treatise, several hands
  and numerals (El Jamiy et al., 5 November 2026). The abstract gives no
  size, licence or data link. Borrow the idea of scoring several
  witnesses of one text: it separates a reader's knowledge of the text
  from what is on the page. [arXiv 2611.08091](https://arxiv.org/abs/2611.08091)
- **Agents in the Archive · borrow the finding.** Götz (20 November)
  tested a zoom-and-recheck loop (Mabillon) on 120 printed pages of
  gazettes and directories with six models. Only two of twelve
  comparisons improved: Claude Haiku 5.5 CER 0.137 to 0.077 in
  transcription, GPT-6.1 Sol F1 0.903 to 0.948 in extraction. The loop
  cost 1.97 to 9.35 times as much. Single calls scored 0.035 to 0.184
  CER against Tesseract's 0.216. For Archive Processor, a second
  checking pass should stay optional and be tested per model before it
  becomes a default. The reference text's origin is not stated, so the
  figures are not cited on ArchiveOCRBench.
  [arXiv 2612.11774](https://arxiv.org/abs/2612.11774)
- **Line-segmentation generalisation · borrow the argument.** A
  November comparison of Hi-SAM, YOLO and RT-DETR on nine historical
  sets argues that box mAP does not predict recognition, and reports
  per-page CER (2.48–6.50%) instead. This matches ArchiveOCRBench's
  practice of scoring segmentation through the text it yields.
  [arXiv 2611.24726](https://arxiv.org/abs/2611.24726)
- **Entity-aware evaluation · already borrowed.** The final version of
  the Berrutti paper (4 November) adds 5,209 hand-annotated entity
  mentions, to be released on acceptance. It confirms the earlier pass:
  the ranking changes when names and dates are scored.
  [arXiv 2610.33004](https://arxiv.org/abs/2610.33004)
- **Five-model agreement · hold.** A 10 December paper on the CM/1
  collection uses agreement among five VLMs to estimate how reliable an
  extraction is. Agreement may flag pages to look at, but under rule 5 it
  can never make or correct a reference.
  [arXiv 2612.16771](https://arxiv.org/abs/2612.16771)
- **Skip:** socOCRbench v3 (280 private pages, reference source not
  disclosed) and OmniHandwritingOCR (modern, August).
  [socOCRbench](https://noahdasanaike.github.io/posts/sococrbench.html)

No new release of Paleo-Bench, Editio-Bench, HTR-United, CATMuS or
CHURRO turned up in searches; their repositories were not opened.

### Prior-driven errors and memorisation probes

**Borrow WildHandBench's prior-driven error measure as a diagnostic.**
For each mismatched segment, a base language model (Qwen3-8B-Base in the
paper) scores the reader's text and the reference text. When the
reader's text is more probable, the error counts as prior-driven: the
reader wrote what language expects rather than what the page shows. The
paper reports 63–91% of model errors prior-driven against 49% for
people. It needs no new pages and fits beside the overcorrection
diagnosis of the reading-order pass. It would run on scored outputs
only, locally under the heavy lock.
[arXiv 2608.22959](https://arxiv.org/abs/2608.22959)

Two further leads, not yet read in full: Levchenko's 2025 historical OCR
evaluation (archaic insertion and historical character preservation
rates, with a contamination-control protocol;
[arXiv 2510.06743](https://arxiv.org/abs/2510.06743)) and an ICLR 2026
perturbation probe for multimodal contamination, which could be adapted
by altering words or dates in a page image and checking that the reading
follows the pixels ([OpenReview](https://openreview.net/pdf?id=gk6OC3XIZW)).
The adaptation is this survey's suggestion, not the paper's.

### WildHandBench

Still no public release. The arXiv abstract and HTML give no data link.
The set is mostly modern Chinese handwriting (333 of 500 documents
Simplified Chinese, 143 English), and annotators saw three models'
transcriptions before writing the reference, so it would not meet rule 5
even if released.

This pass used public documentation and published results, with two
Sonnet research subagents reading the web and three arXiv pages checked
directly. It froze zero pages and used no Colab compute, no Mac heavy
lock, no OCR model calls and $0 API spend.

## December 16, 2026 · Japanese and Korean second sources, and memorisation probes

### Japanese print and kuzushiji

N7 now holds 23 pages from Endō's 1905 *Kokkaron*, so it needs at least
17 more from an independent source. E13 holds 40 openings of one
handwritten earthquake chronicle.

- **N7 · borrow NDL pdmocrdataset-part2, with two checks.** 3,997 NDL
  page images from 1870–1960, filed by decade, with PAGE-style XML
  (blocks, lines, characters and their boxes). The NDL commissioned it
  from Morpho AI Solutions, and Toppan Printing built the dataset. NDL Lab
  describes the text as keyed by hand. Images and text carry the Public
  Domain Mark (expired-copyright items only). Before a draw:
  (1) the text already has character-variant consolidation (字種包摂) applied, with a published
  mapping table and `〓` for unreadable characters, so confirm that the
  table and our scoring normalisation agree, and drop pages with `〓`;
  (2) take only vertical Meiji print from the 1870s–1910s folders. The
  set has been public since 2022 and trained NDLOCR, so mark the pages as
  public training data and report them apart from the Endō pages.
  Part 1 (2,713 images, line-level, annotated by LINE Corp.) is
  **held**: use it only if whole pages can be rebuilt deterministically.
  [part 2](https://github.com/ndl-lab/pdmocrdataset-part2) ·
  [part 1](https://github.com/ndl-lab/pdmocrdataset-part1) ·
  [NDL Lab project](https://lab.ndl.go.jp/data_set/ocr/r3_software/)
- **E13 · hold the CODH Pre-modern Japanese Text dataset.** 700 works,
  about 160,000 images, CC BY-SA. Some works include transcriptions.
  Whether they align to pages, and how they were checked, could not be
  confirmed because the site refused automated fetches. It is the most
  promising second source for E13. Open one work's transcription by hand
  first. The character-box Kuzushiji Dataset (CC BY-SA 4.0) is also
  **held**: pages could be rebuilt from its boxes, but it was the Kaggle
  competition set and is heavily trained on.
  [PMJT](https://codh.rois.ac.jp/pmjt/) ·
  [Kuzushiji Dataset](https://codh.rois.ac.jp/char-shape/)
- **Skip:** Minna de Honkoku text (CC BY-SA, volunteer text the
  project says has not been checked by experts) and
  ndl-minhon-ocrdataset, which aligns that volunteer text to line
  images automatically and admits alignment errors. Also skip NDL-DocL
  (layout only), ocr-ndloneline (table-of-contents line crops) and
  DKDS (seal detection). Aozora Bunko paired with NDL scans stays
  unverified: Aozora usually keys a later edition, and no title was
  checked edition by edition.
  [ndl-minhon](https://github.com/ndl-lab/ndl-minhon-ocrdataset)

### Korean 20th-century press and letters (E14)

No source qualifies, so E14 stays open.

- AI Hub's historical document sets are limited to residents of Korea,
  with no transfer to third parties.
- KMMOCR (1920s–60s magazines, vertical mixed script) has generative-model
  labels with about 0.3% confirmed by people, and is CC BY-NC.
- The NIKH colonial magazine texts have no page images and are
  CC BY-NC-ND.
- The National Library of Korea's September 2026 AI release is OCR text
  under mixed licences. This was read through a secondary blog post.

Not yet checked: the NLK Korean Newspaper Archive and the Korea Press
Foundation's BIGKinds terms, for any human-keyed set.
[KMMOCR](https://github.com/ByeongjooLee/OCR) ·
[NIKH data paper](https://accesson.kr/kjdh/v.1/1/143/43510)

### Memorisation probes, read in full

- **Levchenko 2025 · borrow an archaic-insertion check.** 1,029 pages
  from 428 Russian Civil-font books (1752–1801), CC BY 4.0. Its
  references were drafted by a fine-tuned TrOCR and then fully reviewed
  in eScriptorium, so the set fails our rule 5 and is **skipped** as
  truth. The paper gives no formulas for its two glyph metrics. The
  Historical Character Preservation Rate covers period letters the page
  does have (ѣ, ъ, і). The Archaic Insertion Rate covers obsolete letters
  it does not have (ѧ, ѡ, ꙋ, ѿ). GPT-4o inserted such letters in 59% of
  files, in patterned places (ѧ in reflexive endings, ѡ in prefixes).
  Full-page CER was 3.36% for Gemini 2.5 Pro and 9.23% for GPT-4o.
  **Borrow** the idea as a per-stratum list of glyphs and spellings the
  page cannot contain, counted in each reader's output beside NES. It
  catches readers that write an older or a more modern form than the
  print shows. The paper's contamination control rests only on
  provenance (pages never published before) and was not tested.
  [arXiv 2510.06743](https://arxiv.org/abs/2510.06743)
- **ICLR 2026 multimodal perturbation probe · borrow the Δ test, not
  the method.** Park et al. regenerate a benchmark image with a
  diffusion model so that it supports a different answer. A clean model
  holds its accuracy on the altered set, and a contaminated model drops
  (−35 to −48 points after deliberate fine-tuning on the test set). The
  paper does not cover OCR, and diffusion models render text poorly.
  For ArchiveOCRBench the adaptation, which is our suggestion and not
  the paper's, would be a deterministic pixel edit: swap a date, name
  or word using glyphs from the same page, then count how often the
  reading reverts to the original text. Only the edited span is scored
  against its known change, so no reference text is written by a model.
  [arXiv 2511.03774](https://arxiv.org/abs/2511.03774)
- **Karamolegkou et al. 2026 · lead, closest to that adaptation.**
  *Reading or Guessing?* applies controlled character-level perturbations
  to Ancient Greek critical-edition pages. Its abstract reports that
  VLMs drift from the perturbed text while classic OCR stays faithful,
  and that specialist OCR models make fluent lexical errors with little
  dependence on the image. Only the abstract was read. Read the method
  before any probe is designed, and compare its Greek pages with N3 and
  E8 for overlap.
  [arXiv 2605.27750](https://arxiv.org/abs/2605.27750)

A probe would need no new pages. It would be its own small item, filed
only if the owner wants a memorisation check beyond the current
source-exposure notes, so none is queued here.

### WildHandBench

Not rechecked; the earlier passes today found no release.

This pass used public documentation and published results. Two Sonnet
research subagents read the web, and the NDL repository and one arXiv
abstract were checked directly. It froze zero pages and used no Colab
compute, no Mac heavy lock, no OCR model calls and $0 API spend.

## December 16, 2026 · African strata with no source yet

Wave 5A puts Africa first. This pass looked for second sources for the
open African rows: L30, L20, L32, L19, L18, L31, N41, N44, N46, N47, the
Swahili row and Amazigh for N40. The bar was the usual one: page images
paired with transcriptions that people made and published independently.
No row gained a source that clears it. The open rows need sources found
by hand, or a new public release.

### Leads held

- **N44 · hold TariMa.** 120 Maghrebi Arabic page images (BULAC, BnF,
  MMSH) with PAGE XML, transcribed by hand on Calfa Vision under the
  RASAM rules, without vowel marks. The transcriptions are Apache-2.0
  and the images stay under each library's terms. Three things stop a
  draw. It is regional, not Tunisian or Libyan, and no record gives the
  place of origin. It holds 30 documents, none with more than 17 pages,
  and some pages carry layout only. And CHURRO-DS lists it as a source,
  so it is known training data. Use it only to fill out a Maghreb print
  stratum, and only after checking each document's origin and leaving it
  out of reported scores.
  [TariMa](https://github.com/calfa-co/tarima) ·
  [Hugging Face, lines](https://huggingface.co/datasets/calfa-ai/tarima)
- **N46 · hold the Bamum script archive (EAP051).** The British Library's
  Endangered Archives copy of the Bamum palace archives at Foumban: about
  13,500 images in 2,714 files, c. 1896–1975. Search snippets describe it
  as images and catalogue records only. No transcription was found, and
  the project page did not load, so its terms are unread. It needs a
  scholarly edition aligned to pages before any draw.
  [EAP051](https://eap.bl.uk/project/EAP051)
- **L30 · hold the Bleek and Lloyd notebooks.** About 20,000 pages at
  UCT. Most are not transcribed. The crowdsourced Bossa transcriptions
  agreed with each other 80% of the time for |Xam and 95% for English, and
  parts of the notation cannot be written in Unicode, so they are not
  clean truth. A proof-of-concept transcription repository is AI-assisted
  and is skipped.
  [Bossa study](https://link.springer.com/article/10.1007/s00799-014-0112-4)

### Skipped and already in use

- **Skip as historical page truth:** ADOCR and *Fidel* for Amharic
  (modern or synthetic line images, and ADOCR is widely trained on);
  HHD-Ethiopic for N41 (word images, mostly Geʽez; already borrowed as a
  line comparison for N14); Niger-Volta Yoruba text (no images).
  [ADOCR](https://bdu-birhanu.github.io/amharic.html) ·
  [Fidel](https://link.springer.com/article/10.1007/s10032-026-00593-7)
- **Already in use:** the LREC 2026 Wolof Ajami set is N45's transcription
  protocol, and Muharaf is N1. Neither is a new source.
- **Not found:** Malagasy or Sorabe, Swahili (*Mambo Leo* or Ajami),
  Lingala, Kikongo, Tshiluba, Duala, Umbundu, Kimbundu, Bemba, Chichewa,
  Yoruba, Igbo, Twi, Ga, Ewe, Vai, N'Ko, Kikakui, Amazigh (Tifinagh or
  Tashelhiyt in Arabic script), Mahdist Sudanese, Somali and Luganda.
  The Basel Mission archive holds Twi and Ga items as scans, with no
  transcriptions seen. Durham's Sudan Archive catalogues Mahdist papers,
  also with none.

### Not yet checked

Proofread Page indexes on multilingual Wikisource (Sesotho shows 27
pages and Luganda 3; Malagasy was not counted), HTR-United and
Transkribus public models for African entries, and the full LREC 2026
Wolof paper for its model-drafted split. These are the next places to
look.

### WildHandBench

Rechecked. The August 2026 paper links no data. Its pages are mostly
Chinese and English, with 17 historical-archive pages, and its
references were drafted by three models before people reviewed them, so
it would fail our truth rule even if released.
[WildHandBench](https://arxiv.org/abs/2608.22959)

This pass used public documentation. Two Sonnet research subagents read
the web, and the TariMa repository was checked directly. It froze zero
pages and used no Colab compute, no Mac heavy lock, no OCR model calls
and $0 API spend.

## December 16, 2026 · South Asian gaps and the African leads left open

This pass looked for second sources for the open South Asian rows
(N20 Dravidian, which is open for replacement, plus Gurmukhi, Modi and
manuscript Malayalam and Devanagari). It also followed up the places
the African pass named as not yet checked. The bar was unchanged: page
images paired with transcriptions that people made and published,
under open terms.

### Telugu and Kannada for N20

- **N20 · borrow Kannada from the openkannada benchmark.** 235
  proofread Kannada Wikisource pages from 48 books printed 1848–2024,
  pinned to Wikisource revisions and scan SHA-256. The text is CC BY-SA
  4.0, and the scans are public domain or CC BY-SA. The truth is
  Wikisource's human proofreading, and the project kept these books out
  of its own Tesseract training. Draw the N20 Kannada pages from its
  pre-1950 books, re-pinned to our own revisions. Count that subset
  first: this pass did not. **Borrow its published CER:** Surya 2.5
  4.0%, dots.mocr 4.9%, the project's fine-tuned Tesseract 5.8%, stock
  Tesseract 8.4–8.5%, EasyOCR and IndicPhotoOCR about 13.7%. Kannada
  Wikisource also lists 45 indexes as validated, including Sanderson's
  *Katha Sangraha* (Bangalore, 1868).
  [openkannada benchmark](https://github.com/openkannada/kannada-ocr-benchmark) ·
  [Katha Sangraha index](https://kn.wikisource.org/wiki/ಪರಿವಿಡಿ:Katha_sangraha_or_Canarese_selections_prose_Part_VI_Proverbs.djvu)
- **N20 · borrow Telugu Wikisource validated indexes.** Telugu
  Wikisource lists 100 indexes as fully validated. Three were opened:
  *Andhrula Charitramu* Part 1 (1910, 435 pages; the Commons file is
  public domain in the US, from the Digital Library of India via the
  Internet Archive), *Aliya Rama Rayalu* (1931, about 251 pages) and
  *Krxshhiivaludu* (1924, about 43 pages). Take 20 body pages from each
  of the first two after checking the Commons terms of the second. The
  scans come from the Digital Library of India and the text is on the
  open web, so assume some training exposure.
  [Validated Telugu indexes](https://te.wikisource.org/wiki/వర్గం:సూచిక_ఆమోదించబడినది) ·
  [Andhrula Charitramu](https://te.wikisource.org/wiki/సూచిక:Andhrula_Charitramu_Part-1.pdf) ·
  [Aliya Rama Rayalu](https://te.wikisource.org/wiki/సూచిక:Aliya_Rama_Rayalu.pdf)
- **Hold IndicVisionBench as a cross-check.** Its OCR track uses 876
  Wikisource scans in 10 Indic languages, with every word reviewed by
  people. The licence and per-language counts were not read, and its
  pages may overlap the Wikisource draws above.
  [arXiv 2511.04727](https://arxiv.org/abs/2511.04727)

### Gurmukhi, Marathi, Malayalam and Modi

- **Hold Punjabi Wikisource.** It holds 21,580 validated pages, and
  several books are fully validated, but no publication year or Commons
  licence was confirmed. *Alochana* issues from 1955–1960 have unknown
  copyright.
- **Hold Marathi Wikisource for a second Devanagari period.** 34
  indexes are validated. The *Narayanrao Peshwe Bakhar* (1887) is
  validated but has only 22 pages. This is Devanagari print, not Modi.
- **Hold Malayalam Wikisource.** Only 2,018 validated pages, spread thin;
  the *Dharmaraja* (1913) index is still marked unfinished.
- **Skip for intake:** MoDeTrans for Modi (expert-checked
  transliterations, but the paper gives CC BY-NC-SA, images are cut to
  three or four lines, and the transcripts are Devanagari rather than
  Modi); MODI-HHDoc (no transcriptions, no redistribution); the
  Gurmukhi manuscript line set (line crops only, no licence, includes
  synthetic lines); a 769-page Gurmukhi set whose labels come from an
  OCR pipeline; MSPC Sanskrit (AI-assisted references); and the
  Malayalam palm-leaf sets HMPLMD, LeafOCR-Line and PALM-LAY (no text).
  **Hold** AnciDev's 3,000 ancient Devanagari lines (seen only in a
  search snippet) and Heidelberg's FID4SA-GT (the page did not load).
  [MoDeTrans](https://huggingface.co/datasets/historyHulk/MoDeTrans) ·
  [Gurmukhi manuscript lines](https://github.com/chaitanyasingla018-cloud/Gurmukhi-Manuscript-OCR)
- **Borrow UniLipi's figures for Modi's difficulty.** One model for 13
  Indic scripts (ICDAR 2026), trained on 50–600 real pages per script
  plus synthetic lines. CER: Kannada 5.5%, Gurmukhi 5.5%, Malayalam
  5.7%, Newar 5.1%, Sharada 5.2%, Modi 18.6%, Siddham 18.1%. The paper
  ties the errors to dense ligatures and few training lines. Its test
  data cannot be borrowed.
  [UniLipi, arXiv 2608.28195](https://arxiv.org/abs/2608.28195)

Modi and palm-leaf Malayalam still have no open, page-level,
human-checked source.

### The African leads left open

- **Hold the 2025 Hausa and Fulfulde Ajami release.** 400 pages from 29
  manuscripts, 6,132 lines, with diplomatic transcriptions made by
  hand in `manual` folders, CC BY 4.0. It could supply 20 Hausa pages,
  but only five Fulfulde manuscripts. The scans come from Boston
  University, Arewa House and HMML, and their reuse terms were not
  checked.
  [Zenodo 15691686](https://zenodo.org/records/15691686)
- **Hold the LREC 2026 Wolof set.** The paper says a philologist
  transcribed each manuscript and a second person reviewed it, and the
  model outputs sit in separate folders, so no split's reference text
  was drafted by a model. But the Zenodo record says CC BY 4.0 and the
  proceedings page says CC BY-NC 4.0. Settle that before a draw.
  [Paper](https://aclanthology.org/2026.lrec-1.253.pdf) ·
  [Zenodo 20392539](https://zenodo.org/records/20392539)
- **Skip HTR-United and Transkribus for African strata.** The HTR-United
  catalogue has no Ethiopic, Tifinagh, Afrikaans, Swahili or
  sub-Saharan Ajami entry; its nearest entry, IRHAS, is Spanish
  Aljamiado in Maghrebi script. Transkribus lists no public African
  dataset.
- **Still unchecked: Wikisource counts for African languages.** The
  multilingual Wikisource Luganda page lists three books, not three
  proofread pages. No Sesotho index was found by search. The per-index
  proofread counts need the Wikisource API, which this pass could not
  call.

This pass used public documentation. Two Sonnet research subagents read
the web. It froze zero pages and used no Colab compute, no Mac heavy
lock, no OCR model calls and $0 API spend.

## December 16, 2026 · Wikisource counts for African languages, and the first sources rechecked

The previous pass could not count proofread pages for African languages on
Wikisource. This pass read the counts through the MediaWiki API. It also
rechecked the benchmarks this survey started from.

### Wikisource, African languages

Multilingual Wikisource (`wikisource.org`) hosts the African-language
indexes. There is no Yoruba, Swahili, Afrikaans or Amharic subdomain among
the 59 language sites listed. The Proofread Page quality levels used below
are 3, proofread by one volunteer, and 4, validated by a second.

- **Hold the *Igbo Book of Enoch*.** 33 scan pages: 20 at level 4, 12 at
  level 3 and 1 at level 1, read from the API (`prop=proofread`, Page
  namespace 104). That is exactly 20 validated pages, the minimum for a
  stratum, all from one book. The index credits R. H. Charles as translator
  under 1917, which is probably his English edition. The Igbo edition's date
  and translator are not stated. The Commons file says "Free Gospel
  Tracts", taken from the Internet Archive, with PD-scan and Public Domain
  Mark tags but no US public-domain basis. Settle the edition's date and
  rights before a draw. It is also a religious translation, so its wording
  is more likely to sit in training data than an ordinary book's.
  [Index](https://wikisource.org/wiki/Index:Igbo_Book_of_Enoch.djvu) ·
  [File](https://wikisource.org/wiki/File:Igbo_Book_of_Enoch.djvu)
- **Hold *Ife dị n'Ọba* (David Nwofia Okeke, 1944, Igbo).** Of 224 scan
  pages, 150 are at level 3 and 0 at level 4 (pages 7–18, 20–146 and a few
  later ones). The other 73 have never been transcribed. The uploader marked
  the scan CC0 as "from the public domain", but gave no basis, and a 1944
  Nigerian book is public domain only if its author died long enough ago.
  Two gaps keep it from a draw: the rights, and the absence of a second
  check, since each page was proofread by one person only. Its index sits in
  "Index Not-Proofread", but the API shows the category is out of date.
  [Index](https://wikisource.org/wiki/Index:Ife_d%E1%BB%8B_n'%E1%BB%8Cba.pdf)
- **Skip the rest.** *Swahili Tales* (1870, about 500 pages) and the 1904
  English–Igbo–French dictionary are untranscribed. The 8-page Igbo
  Universal Declaration and a 4-page 2008 Afrikaans statute are too small
  and too modern. The listings read showed no Sesotho, Luganda, Malagasy,
  Zulu, Xhosa, Hausa, Shona, Somali, Tswana or Wolof index. The full index
  list was only partly read, so a small index there may have been missed.

The Igbo row in the African "not found" list now has two leads that are
held, not a source.

### The first sources, rechecked

- **Paleo-Bench: no new scores.** The page still reads "Benchmark v2 ·
  20 configs · 7 folios · 13 Dec 2026". The 14 December commits add
  line-by-line comparison pages, word-level difference overlays and
  trade-off charts. **Borrow** the word-level overlay as a later display
  idea for ArchiveOCRBench's side-by-side review, which this survey
  borrowed on 13 December. No item is filed for it. The results file
  was not compared, so a quiet data change is not ruled out.
  [Commits](https://github.com/d-flood/paleo-bench/commits/main)
- **Editio-Bench: not checked.** The blog post and the blog index both
  returned HTTP 403 to the fetcher.
- **OmniDocBench: no new version.** The README's newest entry is
  7 December (PaddleOCR-VL-1.8 leaderboard results, 97.43 overall). The
  current leaderboard is labelled v1.6_full. Earlier passes cite v1.5 for
  the benchmark's design, which v1.6 and v1.7 (April 2026) keep. Its
  research-only terms still keep its pages out of intake.
- **WildHandBench: no release.** arXiv still shows only v1 (24 August
  2026), with no data or code link. Hugging Face and GitHub searches
  returned nothing.

This pass read public documentation and the Wikisource API through two
Sonnet subagents. It froze zero pages and used no Colab compute, no Mac
heavy lock, no OCR model calls and $0 API spend.

## December 16, 2026 · The Americas: Andes, Brazil, Caribbean, syllabics, the West and Mesoamerica

This pass looked for second sources for the open Americas rows: L12
(Andes), L23 (Brazil), L24 (Caribbean), N42 (syllabics and Cherokee),
L26 (U.S. West, Alaska and the borderlands) and N27 (Mesoamerica, now
that the *Popol Wuj* sides are retired). The bar was unchanged: page
images paired with transcriptions that people made and published, under
open terms. No row gained an intake-ready source. One open Portuguese
set clears the bar but is not Brazilian.

### Brazil and Portuguese hands (L23)

- **Borrow TraPrInq for a Portuguese manuscript comparison; hold it for
  L23.** *Portuguese Handwriting 16th–19th c.* (Zenodo, October 2024,
  CC BY 4.0): 6,417 pages of Portuguese Inquisition trials from Lisbon,
  Coimbra and Évora, with JPG images and PAGE XML, in nine training sets
  and one validation set of about 8%. The record says the ground truth is
  "transcription made by the members of TraPrInq project" (January
  2023–July 2024) and ships the team's palaeographic criteria. The images
  come from the Portuguese National Archives (ANTT), whose reuse terms
  were not read separately. Brazilian universities contributed, but the
  documents are Portuguese, so they do not fill a Brazil stratum. The
  public Transkribus model of the same name was trained on this data, so
  only the validation split is a fair draw, and any score on it counts as
  exposed. **Borrow its figures:** the model's 6.84% CER and 25.41% WER.
  [Dataset, DOI 10.5281/zenodo.13986218](https://doi.org/10.5281/zenodo.13986218) ·
  [Model](https://zenodo.org/records/14538271)
- **Borrow the CER of Transkribus's Brazilian 19th-century model only.**
  5.62% CER, trained on 6,147 pages of church, civil-registry, notarial
  and legal records. The training data is not public.
  [Model page](https://www.transkribus.org/models/brazilian-19th-century-handwritten-documents)
- **Skip:** PaleographIA's Jundiaí lines (1657–1889; the reference is
  model-suggested lines that a person accepted, the data is unpublished
  and the images are non-commercial) and BRESSAY (modern student essays).
  PHPB, Tycho Brahe and the Hemeroteca Digital Brasileira were not opened,
  and Tupi, Guarani and Nheengatu print was not searched.

### Andes (L12) and Caribbean (L24)

- **No source found.** HTR-United showed no Peruvian, Bolivian, Quechua
  or Aymara entry, though the catalogue fetch returned only its header.
  Early Quechua prints such as the 1584 *Doctrina* exist as scans, with no
  open, page-aligned human transcription found. Quechua Wikisource was not
  checked directly.
- **Skip for L24:** Delpher's Antillean and Surinamese newspapers (the
  text is machine OCR, not a reference), the Duke Haiti Digital Library
  and dLOC (scan portals, and mostly French), and the Haitian Creole UD
  treebank (modern text, no images). Haitian and Papiamento Wikisource
  were not checked.

### Syllabics and Cherokee (N42)

- **Hold DAILP.** The site states its licence as CC BY-NC 4.0. Cherokee
  speakers and community members transcribe and translate the documents,
  so the text is human-made, but the non-commercial terms and unstated
  image rights keep it out of intake. A search snippet gives 87 syllabary
  documents in five genres; no page count was read. A 2026 article by
  Cushman sets out the project's opposition to data scraping, so any use
  would go through an agreement with the project.
  [DAILP terms](https://dailp.northeastern.edu/about/goals/) ·
  [Cushman 2026](https://journals.sagepub.com/doi/10.1177/07410883261440225)
- **Skip the usnewsmap *Cherokee Phoenix* line set as truth.** Its 2,160
  test lines on 29 pages are aligned to the 1860 Cherokee New Testament,
  not transcribed from the pages. Its figures (LoC OCR 8.4% CER and stock
  Tesseract 17.2% on 70 hand-checked lines) come from a pull request seen
  only in a search snippet, so they are not cited.
- **Gap:** Cree syllabic hymnals and Testaments on the Internet Archive
  and ITK's *Inuktitut* magazine issues are scans with no human text. No
  syllabics OCR paper from 2024–2026 and no public syllabics model was
  found.

### The West, Alaska and the borderlands (L26)

- **Borrow the By the People data package as the L26 discovery route.**
  The Library of Congress's December 2026 package covers 36 completed
  campaigns and over 400,000 pages, as CSV, JSON and Parquet with image
  links. Its documentation says a registered contributor must review each
  finished transcription and Library subject specialists spot-check
  campaigns. Rights are per campaign, in a `RightsAdvisory` field: "For
  certain campaigns, some of the contents of these fields may be subject
  to copyright protection." The campaign list was not read, so whether a
  completed campaign covers the Southwest, Alaska or Spanish documents
  (the *Herencia* campaign, or the 1849 Antrim journals across Mexico) is
  unconfirmed. Filter the package by campaign and `RightsAdvisory` before
  a draw. Its pages are public and already used for model training, so
  assume exposure.
  [Announcement](https://blogs.loc.gov/thesignal/2026/12/comprehensive-dataset/) ·
  [Package](https://libraryofcongress.github.io/btp-dataset/) ·
  [Review rules](https://raw.githubusercontent.com/LibraryOfCongress/btp-dataset/main/02_about.md)
- **Hold** the California State Library's *Early California* works on
  FromThePage (no licence stated; the largest, the 1910–11 Lininger
  border letters, is 15% transcribed) and the Alaska Native Language
  Archive's Aleut and Yupik manuscripts (licence and page pairing unread).
  **Skip for now** the LoC Yudin Russian-American Company scans, which
  have no transcription layer.

### Mesoamerica (N27)

- **Hold Princeton's Mesoamerican manuscripts.** A 2025 Princeton note
  says Indigenous scholars are transcribing 16th–18th-century K'iche' and
  Q'eqchi' manuscripts and the Chilam Balam of Kaua. The text is human,
  but the collection pages returned 403, so release and terms are
  unknown. Its "97% success rate" is not a defined CER and is not cited.
  [Collection](https://dpul.princeton.edu/mesoamerican)
- **Hold the Unlocking the Colonial Archive Nahuatl and Poqomchi models**
  (snippet only: 257 Nahuatl pages at 11.40% CER, 32 Poqomchi pages at
  17.70%). The white paper returned 403, so the data's release and terms
  are unread; a public 257-page Nahuatl set would serve L16 or N27.
- **Hold Mesolore** (site did not load). **Skip** Ticha's Hugging Face
  lines (CC BY-NC-SA, line crops), the Ixil Chilam Balam scan
  (CC BY-NC-ND) and Brinton's Gutenberg editions (translations, not page
  transcriptions).

### WildHandBench

Rechecked. arXiv still shows only the August 2026 version with no data
or code link, and its references were pre-annotated by three models, so
it fails our truth rule even if released.

This pass read public documentation through two Sonnet subagents, and
TraPrInq and the By the People documentation were checked directly. It
froze zero pages and used no Colab compute, no Mac heavy lock, no OCR
model calls and $0 API spend.

## December 16, 2026 · Southeast Asia: Thai, Burmese and Khmer, Chữ Nôm and the maritime scripts

This pass looked for second sources for the Southeast Asian rows: N23
(Thai, open for an independent replacement), N24 (Burmese and Khmer,
pending), the Chữ Nôm and Vietnamese manuscript gap left beside N12, and
N25 (Jawi, Javanese and the Philippines). The bar was unchanged: page
images paired with transcriptions that people made and published, under
open terms. No row gained an intake-ready source.

### Thai (N23)

- **Hold the Thai Wikisource Royal Gazette indexes.** Special:IndexPages
  lists *Ratchakitcha Ratchakan Thi Ha (1).pdf* (444 pages) and
  *Ratchakitcha Ratchakan Thi Si 2433.djvu* (247 pages), plus law
  volumes such as *Kot Mai* and *Prachum Phongsawadan*. The page does not
  show proofread or validated counts, and the per-level counts were not
  read. These are the same source family as the current N23 pages, so
  they would add Gazette print but not an independent source. Next step:
  count level-3 and level-4 pages per index through the API.
  [Index list](https://th.wikisource.org/wiki/Special:IndexPages)
- **Skip ThaiOCRBench (AACL 2025) as a source; borrow its split of
  tasks.** It has 2,808 samples in 13 tasks, 197 of them full-page OCR
  and 209 handwritten. The card is CC BY-SA 4.0 and lists no historical
  subset. The question–answer references were drafted by GPT-4o, Gemini
  2.5 Pro and Azure, then chosen or rewritten by annotators, which fails
  our truth rule. Its published full-page figure (Gemini 2.5 Pro 0.897
  on its own metric) is a modern-document number and not comparable with
  N23. [Paper](https://arxiv.org/abs/2511.04479) ·
  [Card](https://huggingface.co/datasets/typhoon-ai/ThaiOCRBench)
- **Skip:** the Thai–Mon palm-leaf projects EAP1123 and EAP1432 (images
  and catalogue only), OpenThai OCR (a model), and the commercial Thai
  sets. No samut khoi set with transcriptions was found.

### Burmese, Khmer, Lao and Tai Tham (N24)

- **Hold the SleukRith Set for Khmer palm leaf.** 657 pages (110 in the
  beta) with character, word and line annotations by volunteer students
  and professional ground-truthers. Neither the GitHub page nor the
  SEACrowd mirror states a licence, and the 2018 palm-leaf benchmark paper
  describes some Khmer annotation as semi-automatic. Before use: a licence
  from the authors and which subsets were keyed by hand. The ICFHR 2018
  palm-leaf competition used the same data, so it is not a second source.
  [Set](https://github.com/donavaly/SleukRith-Set) ·
  [Benchmark paper](https://www.mdpi.com/2313-433X/4/2/43)
- **Hold the EFEO and BDRC Khmer manuscript portals.** Images and
  catalogue records; no page-level transcriptions or reuse terms found.
- **Skip:** DREAMSEA (129,478 pages of images and metadata, no
  transcriptions), Fragile Palm Leaves EAP1150 and the Lao and Tai Tham
  surveys EAP1319 and EAP691 (images only), the synthetic Burmese line
  sets (myOCR and others) and BurmeseOCR-1.6K (source unstated). Burmese
  Wikisource (6,162 pages in all, six active users) is probably too
  small and was not counted by quality level. Khmer has no Wikisource of
  its own.

### Chữ Nôm and Vietnamese manuscripts

- **Hold NomNaOCR.** 2,953 Nôm woodblock pages from the Vietnamese Nôm
  Preservation Foundation's scans: *Lục Vân Tiên* (104 pages), *Truyện
  Kiều* in its 1866, 1871 and 1872 editions (399) and *Đại Việt Sử Ký
  Toàn Thư* (2,445). People typed the text, but boxes were first drawn by
  a detector in PPOCRLabel, and whether any text was pre-filled is
  unconfirmed. The licence is unsettled: MIT on GitHub, a reported
  CC BY-NC-SA on Kaggle, and no image terms from the Foundation, which
  closed in 2018. **Borrow its figures, as summarised and not read in
  the paper's table:** 84.6% character accuracy for its best recogniser
  on supplied patches, and end-to-end F 0.62.
  [Repository](https://github.com/ds4v/NomNaOCR)
- **Skip Columbia's nom-ocr-data.** 334 pages, CC BY 4.0, but the
  Kandianguji engine drafted every line before one person corrected it.
  [Card](https://huggingface.co/datasets/Aerbote88/nom-ocr-data)
- **Skip:** the Digitizing Việt Nam hub (a mirror with OCR tools) and
  Vietnamese Wikisource for Nôm (no Proofread Page Nôm index found). No
  Quốc ngữ manuscript set was found.

### Maritime Southeast Asia (N25)

- **Hold OpenITI MAKHZAN for Jawi.** 208 documents with human
  segmentation and transcription and a Malay-in-Arabic-script tag; the
  number of Jawi pages and whether OCR pre-filled any text are unread.
  [Data paper](https://openhumanitiesdata.metajnl.com/articles/10.5334/johd.465)
- **Hold:** AMADI_LontarSet (Balinese palm leaf, about 100 pages in 2016,
  "for scientific use", no licence; N37 already has a Balinese source),
  the FromThePage Jawi project on British Library Mss Malay B 9 (crowd
  pilot, completeness and text licence unread), Jawi-OCR-v1 (one 1930s
  newspaper, card closed to us, method unknown), and Javanese, Sundanese,
  Indonesian and Tagalog Wikisource, whose validated-page counts were not
  read.
- **Skip** Jawi Lens (pseudo-labels).
- **Not searched:** the Malay Concordance Project, KITLV and Leiden, the
  National Library of the Philippines, Baybayin, Batak and Lontara.

### WildHandBench

Rechecked. Search shows only the August 2026 arXiv paper; the data is
still unreleased.

This pass read public documentation through two Sonnet research
subagents and one Sonnet page fetcher. It froze zero pages and used no
Colab compute, no Mac heavy lock, no OCR model calls and $0 API spend.

## December 16, 2026 · Persian, Ottoman and Urdu manuscripts; Georgian, Armenian and Coptic

This pass looked for second, independent sources for N8 (Qajar Persian
print), N10 (Urdu Nastaliq print), N18 (Ottoman Turkish), N16 (Armenian
print), N17 (Georgian, no frozen source) and N26 (Sahidic Coptic print),
with manuscripts first. The bar was unchanged: page images paired with
transcriptions that people made, under open terms. One manuscript source
qualifies, pending a check of its image terms: SCAM for Coptic. The best
Persian and Ottoman manuscript sources are non-commercial (NC).

### Persian, Ottoman and Urdu (N8, N10, N18)

- **Hold OpenITI MAKHZAN (v2026.1.2, CC BY-NC-SA 4.0).** 1,497 page
  images with ALTO and a metadata TSV: 343 Persian manuscript pages, 241
  Ottoman manuscript pages and 74 Urdu print pages from eight
  hand-composed offset publications (1921–1990). People segmented and
  transcribed every page in eScriptorium, and a second team member
  reviewed it. The TSV marks single or double checking. It meets the
  method bar and would be the only independent manuscript source for
  Persian and Ottoman, and the only Urdu print source outside DUTI. It is
  NC, and the per-source image terms are in a release-notes PDF that was
  not read. Before use: read those notes, count pages per script (ruqʿa,
  naskh, nastaʿliq, shikasta) from the TSV, and keep only double-checked
  pages. The Jawi hold in the Southeast Asia pass is the same release.
  [Data paper](https://openhumanitiesdata.metajnl.com/articles/10.5334/johd.465) ·
  [Release](https://zenodo.org/records/19861912)
- **Hold HPMD, the Historical Persian Manuscript Dataset.** 223 pages
  (173 shikasta, 48 nastaʿliq, 2 naskh), 3,678 lines, from copies of
  Hafez, the Shahnameh and Majma al-Bayan. Eleven people transcribed the
  pages in Transkribus. The paper says the set "will be distributed"
  under CC BY-NC 4.0, and the library scan terms are unstated. Next
  step: check that the repository is live and has page images with line
  text. Its reported figures (line detection F1 0.892, word spotting
  F1 0.558) are not OCR figures.
  [Paper](https://arxiv.org/abs/2609.34490)
- **Hold Urdu Wikisource for a second Urdu print source.** The API shows
  30 indexes (among them *Ab-i Hayat*, *Bagh-o-Bahar*, a 1912 *Tareekh
  Awadh* and a 1922 *Diwan-e-Ghalib*), 149 validated pages and 548
  proofread pages. The text is CC BY-SA. It is the same Wikisource route
  as N8, not the same source. Before use: confirm the validated pages are
  Nastaliq print, read the page histories for pasted OCR, and check that
  none of the books are in DUTI.
- **Hold Ottoman pages on the multilingual Wikisource.** Osmanlıca
  VikiKaynak hosts pre-1923 Arabic-script texts on wikisource.org, but
  its validated-page count could not be read. The 3,485 validated pages
  on Turkish Wikisource look like Latin-script Turkish (inferred from a
  search with no Ottoman hits).
- **Skip as sources:** CHURRO-DS's Ottoman and Persian sets (research
  use only; they stay in the overlap check), gusta-bib/ottoman-htr
  (built from MAKHZAN and CHURRO, partly Gemini-drafted), and the modern
  volunteer handwriting sets DastKhat, MPHD, PHTD and NUST-UHWR. Persian
  Pixel is synthetic. HTR-United showed no Persian, Ottoman or Urdu entry.
- **Do not cite yet: Azra-1-Mini 0.8B** for Ottoman. The card reports
  80.23% character accuracy on naskh, against 82.82% for Gemini 3.1 Pro,
  and 67.08% on ruqʿa, against 58.46%. It does not say who made the
  references. [Card](https://huggingface.co/OttomanNLP/Azra-1-Mini-0.8b)

### Georgian (N17)

- **Hold DeLiCaTe.** The Zenodo record (CC BY 4.0) holds only the
  article: 292 manually transcribed pages and 3,812 aligned pages "not
  yet always corrected". No download link for images, text or models was
  found. Only the 292 keyed pages could qualify. Next step: read the
  article for a data repository, or ask the Hamburg authors.
  [Record](https://zenodo.org/records/17843241)
- **Skip Georgian Wikisource.** The API shows three pages in the Page
  namespace and two indexes. Also skipped: the modern Georgian character
  sets. No nuskhuri or asomtavruli transcription set was found.

### Armenian (N16)

- **Hold Calfa's Dulaurier ground truth (Apache-2.0 text).** 42 images,
  1,467 lines, from 14th–15th-century Armenian histories in four hands,
  as PageXML with IIIF links to BnF microfilm. Transcribed by hand on
  Calfa Vision; abbreviations are expanded in brackets, so scoring needs
  a rule for them. 42 pages reach the 40-page bar. Before use: the BnF
  image reuse terms, and whether a model drafted the lines first. Its
  reported 98.56% character accuracy is unread against the model and
  split. [Repository](https://github.com/calfa-co/datalab-dulaurier)
- **Hold nomikos-project/armenian-manuscript-htr.** 1,704 lines on about
  34 pages, from BnF Arménien 172 and a second manuscript. The licence is
  a custom "nomikos-mixed" term, and the method is unstated.
  [Card](https://huggingface.co/datasets/nomikos-project/armenian-manuscript-htr)
- **Not read:** Calfa's paper on Armenian HTR transcription guidelines,
  and an eight-manuscript bolorgir set reported at 5.42% CER with no
  data link found.

### Coptic (N26)

- **Borrow SCAM, Sahidic Coptic Ancient Manuscripts, for a Coptic
  manuscript stratum, pending one check.** (Superseded: the next pass
  moved SCAM to hold, as its images are not distributed.) 53 pages (27 leaves) of the
  11th-century manuscript CLM 359, in 3,240 lines: SCAM-A from
  professional scans and SCAM-B from camera photographs. "An expert
  Coptologist" wrote diplomatic transcriptions of every line. CC BY 4.0.
  It is one manuscript and one hand, and does not overlap N26, which is
  print. Before freezing: check that CC BY covers the images from both
  holding libraries. **Borrow its figures:** VAN 5.25% CER on the full
  test set (5.96% on A, 4.68% on B), and 14.44% and 19.94% CER across the
  scan and camera domains. The scan-versus-phone gap is the same contrast
  our camera pages raise.
  [Paper](https://arxiv.org/abs/2606.15987)
- **Hold KELLIA/CopticOCR (CC BY-SA 4.0)** as the only Bohairic lead:
  printed editions of the Apophthegmata Patrum, Besa and the Bohairic
  Minor Prophets. Page counts, images and how the ground truth was made
  were not read, and overlap with N26's Coptic Scriptorium source needs
  checking. [Repository](https://github.com/KELLIA/CopticOCR)
- **Skip CopticScriptorium/OCR** as a second source: it is N26's own
  source family.
- **Not searched:** Matenadaran sets, PAThs and Marcion, and Old Church
  Slavonic beyond a first search.

### WildHandBench

Not rechecked in this pass; the Southeast Asia pass earlier today found
it still unreleased.

This pass read public documentation through two Sonnet research
subagents. It froze zero pages and used no Colab compute, no Mac heavy
lock, no OCR model calls and $0 API spend.

## December 16, 2026 · Rechecking the Coptic, Armenian and Persian holds

This short pass read the primary records behind four entries in the
previous pass. Two of them change.

- **SCAM moves from borrow to hold.** The Hugging Face card
  (`blowing-up-groundhogs/scam`, CC BY 4.0, not gated) says the images
  are not in the repository "due to intellectual property restrictions".
  Only the XML and RTF transcriptions are there. It also counts 39 pages,
  not 53: 24 from the Biblioteca Apostolica Vaticana (SCAM-A) and 15 from
  the Biblioteca Nazionale di Napoli (SCAM-B). The Vatican images are on
  DigiVatLib, and the card says to "inquire with the library regarding
  the terms". Naples images "must be requested directly from the
  library". So the CC BY licence covers only the transcriptions. The 24
  Vatican pages are below the 40-page bar, and the camera half, which is
  the most useful contrast, needs a request to Naples. Keep it as a lead
  for a Coptic manuscript stratum and do not freeze it. The figures
  borrowed in the previous pass stand: they are published results and do
  not depend on our getting the images.
  [Card](https://huggingface.co/datasets/blowing-up-groundhogs/scam) ·
  [Project page](https://scam.silviacascianelli.com)
- **Skip KELLIA/CopticOCR.** The repository holds trained Ocropy models
  (`.pyrnn.gz`) and a few sample images. No ground-truth lines are in it.
  The Apophthegmata model was trained on human-keyed ground truth from
  Chaîne's 1960 edition, which may still be in copyright, and the
  Bohairic model on Tattam's 1836 Minor Prophets. A Bohairic lead would
  have to start from the Tattam scan and a keyed text, with no ground
  truth to borrow. [Repository](https://github.com/KELLIA/CopticOCR)
- **Calfa's Dulaurier set stays held, with two points settled.** The
  repository has no images, only BnF IIIF identifiers in
  `list-images.tsv`. The README says the annotations were made on Calfa
  Vision. It does not say whether a model drafted them first, and it does
  not state BnF reuse terms. Gallica refused the fetch of its terms page
  (403), so the BnF terms are still unread.
  [Repository](https://github.com/calfa-co/datalab-dulaurier)
- **OpenITI MAKHZAN: the release notes add no per-source image terms.**
  The record holds one 6.1 GB zip with the 1,497 page images, the
  metadata TSV and the notes. The notes put everything under the
  release's CC BY-NC-SA 4.0 and name no library-specific restriction. Two
  facts matter for selection. 270 pages have segmented lines that were
  never transcribed, so a page can be used only where Transcribed Lines
  Count equals Total Lines Count. And 292 pages are segmentation-complete,
  with marginalia and interlinear text included: the ACDC-Evaluation
  subset, the Urdu print and some research manuscripts. Those 292 are the
  pages to draw from if the NC hold is lifted. The NC licence is still the
  reason for the hold. [Release](https://zenodo.org/records/19861912)

### WildHandBench

Not rechecked in this pass.

This pass read public records directly, with no subagents. It froze zero
pages and used no Colab compute, no Mac heavy lock, no OCR model calls
and $0 API spend.

## December 16, 2026 · Oceania and Central Asia (L14, L22, N19, N43)

This pass surveyed external historical OCR/HTR benchmarks and open-license
sources for two untouched or lightly covered Wave 5A regions: **Oceania**
(`L14` Polynesia: Hawaiian *Nūpepa*, Māori *Niupepa*, Samoan, Tongan; `L22`
Melanesia & Micronesia: Fijian, Tok Pisin, non-scripture Chamorro) and
**Central Asia** (`N19` West & South: Chagatai, Uzbek, Kazakh, Tajik; `N43`
Mongolia & Eastern Steppe: Traditional vertical Mongolian, Cyrillic
Mongolian, Kyrgyz, Uyghur, Manchu). No region gained an intake-ready
full-page historical dataset clearing the human-truth and open-license bar,
but three benchmark results and metric ideas are directly borrowable.

### Oceania (L14, L22)

- **Hold NZETC (New Zealand Electronic Text Collection, now web-archived by
  the National Library of New Zealand) for `L14` and `L22`.** Out-of-copyright
  historical works were encoded in TEI-XML paired with page scans and
  generally distributed under CC BY-SA 3.0 NZ, spanning Māori texts (*Te
  Karere*, *niupepa*, non-scripture literature) and Pacific collections
  (Samoa, Fiji, Tonga). Item-level rights vary (third-party volumes such as
  Bishop Museum bulletins carry separate terms), and the live site moved to a
  static NLNZ web archive. Before use: pick one non-scripture,
  out-of-copyright work, confirm both the TEI-XML and page scans are archived
  under CC BY-SA, and verify the TEI was human-keyed rather than uncorrected
  OCR.
- **Hold the NZDL / Papers Past Māori *Niupepa* Collection (1842–1932) for
  `L14`.** Roughly 17,000–21,000 pages across 34–42 periodicals (~70% te reo
  Māori, 27% bilingual). The NZDL/University of Waikato layer started as
  FineReader OCR with a te reo Māori dictionary and received manual
  proofreading by fluent speakers; Papers Past adds crowdsourced corrections
  and METS/ALTO Open Data. Two holds block immediate freezing: mixed
  OCR/human provenance (only fully human-proofread pages qualify) and Crown
  Copyright / CC BY-NC non-commercial terms alongside Māori cultural
  stewardship protocols.
- **Skip Papakilo Database / Ulukau / Nupepa.org (Hawaiian *Nūpepa*,
  1834–1948) as an automated dataset intake.** Despite pairing historical
  microfilm scans with community-corrected ʻŌlelo Hawaiʻi lines, their terms
  explicitly prohibit commercial use, mass downloading/scraping, and
  mirroring without written permission.
- **Skip `L22` public ML repositories (none found).** No open-license
  historical OCR/HTR dataset with paired page images and human-verified
  non-scripture transcriptions was found on Hugging Face, Zenodo or GitHub
  for Fijian, Samoan, Tongan, Chamorro, Tok Pisin or Tahitian. Trove and the
  Internet Archive host historical Pacific gazettes and grammars, but only
  with uncorrected OCR.
- **Not checked via API:** per-language Wikisource Proofread Page counts for
  Hawaiian, Māori, Samoan, Fijian, Tongan and Chamorro (`curl` is denied in
  this sandbox; English-language `Index:` pages about Hawaiʻi/Aotearoa on
  `wikisource.org` do not satisfy the non-European-language rule).

### Central Asia (N19, N43)

- **Borrow the minority-codepoint survival metric from
  `altairzhambyl/kazakh-ocr` (Apache-2.0 code).** Standard and Russian-tuned
  Cyrillic OCR models silently substitute Kazakh-specific letters (*ә, ғ, қ,
  ң, ө, ұ, ү, һ, і*) with visually similar Russian Cyrillic codepoints while
  keeping aggregate CER deceptively low. Borrow tracking a dedicated
  language-specific character survival rate alongside NES/CER on Cyrillic,
  Perso-Arabic and diacritic-heavy Latin strata (`N19`, `N43`, `L10`, `N8`,
  `N10`, `N12`). **Skip** its FinePDFs-based corpus as historical ground
  truth (modern PDFs under ODC-BY 1.0 database terms, distributed as fetch
  scripts only). [Repository](https://github.com/altairzhambyl/kazakh-ocr)
- **Borrow published figures from CMLOCRBench (PaddleOCR-VL-1.8, 2,088 full
  pages across 8 minority languages, 6 scripts and 3 writing directions).**
  PaddleOCR-VL-1.8 reports **0.868 macro 1−CER** overall (vs. 0.703 prior
  strongest baseline), **0.916** on Tibetan, **0.809** on Liangshan Standard
  Yi (vs. 0.047 baseline), and **0.661** on Traditional Mongolian vertical
  script (vs. 0.175 baseline). Flag PaddleOCR-VL-1.8 as a priority candidate
  model for `N21` (Tibetan) and `N43` (Traditional Mongolian/Uyghur) once
  frozen. **Skip** dataset import: CMLOCRBench is an in-house PaddlePaddle
  evaluation suite with no verified public paired-image download.
  [Model card](https://huggingface.co/PaddlePaddle/PaddleOCR-VL-1.8) ·
  [Repository](https://github.com/PaddlePaddle/PaddleOCR)
- **Borrow the synthetic-to-real and multi-expert routing finding from the
  Manchu historical OCR series (`arXiv:2507.06761`, `arXiv:2607.14041`,
  `arXiv:2609.11495`, `ManchuAI-OCR`, CC BY 4.0 / Apache-2.0).** Fine-tuning
  compact open VLMs (Qwen2.5-VL, Llama-3.2-Vision) with synthetic-to-real
  transfer and routing across script hands (regular, running, chancery
  memorials) handles vertical Manchu hands. **Skip**
  `mic7ch/manchu-2025-0033` / `mic7ch/manchu_ocr_Sub2_test` and the National
  Library of China Science Data Bank release (24,000+ patches) as
  `ArchiveOCRBench` strata: they are word-level patches (plus 60,000
  synthetic training words), not full-page historical documents.
  [2025 paper](https://arxiv.org/abs/2507.06761) ·
  [Multi-expert paper](https://arxiv.org/abs/2607.14041) ·
  [Synthetic+real paper](https://arxiv.org/abs/2609.11495) ·
  [Code](https://github.com/mic7ch1/ManchuAI-OCR)
- **Hold `HKBUproject/historical-uyghur-chinese-corpus` (CC BY-SA 4.0,
  GitHub/Zenodo) as a provenance lead only — skip as an OCR source.** It
  contains 200+ late-Qing through PRC Uyghur–Chinese bilingual official
  documents (laws, proclamations, journals) with OCR plus manual cleanup,
  but distributes extracted text and alignments rather than paired page
  scans. [Repository](https://github.com/HKBUproject/historical-uyghur-chinese-corpus)
- **Keep `chagatai-htr/Chagatai-HTR-Snippets-v1.0` (CC BY-SA 4.0, Lund
  Jarring Collection) on hold** (line snippets, not full pages; already
  noted earlier). Also **hold `Darkhan04/chagatai-ner`** (*Shajara-i Turk*)
  to check whether it distributes full page scans with human-verified
  transcriptions rather than OCR text alone.
  [Chagatai snippets](https://huggingface.co/datasets/chagatai-htr/Chagatai-HTR-Snippets-v1.0) ·
  [Chagatai NER](https://huggingface.co/datasets/Darkhan04/chagatai-ner)
- **Skip modern, synthetic, canonical or NC Central Asian sets:**
  `henrygagnier/kazakh-ocr` (7,200+ synthetic multi-script samples),
  `issai/OCRBench-Kazakh` (441 modern digital/handwritten/chart QA pairs;
  [Card](https://huggingface.co/datasets/issai/OCRBench-Kazakh)),
  `KOHTD` (3,000 modern handwritten student exam papers, 140,335 line/word
  crops, non-commercial research by application;
  [Repository](https://github.com/abdoelsayed2016/KOHTD)),
  `Oyussi/mongolian_ocr_texts` and `tugstugi/mongolian-nlp` synthetic
  Mongolian generators, and the Old Uyghur *Altun Yaruk Sudur* LoRA
  benchmark (~5.46% CER with Llama-3.2-Vision: canonical Buddhist scripture,
  no verified public paired-page deposit).
- **Not checked via API:** per-index Wikisource Proofread Page counts for
  Uzbek, Kazakh, Kyrgyz, Tajik and Mongolian (`mn.wikisource.org` exists;
  `sah.wikisource.org` for Sakha uses ProofreadPage but is Siberian rather
  than Central Asian).

### WildHandBench

Rechecked on 2026-12-16: still no public release with paired page images and
human-verified reference annotations on GitHub or Hugging Face
(`arXiv:2608.22959` and its Prior-Driven Error metric remain referenced on
Hugging Face Daily Papers and awesome-lists only). Keep on watch.
[Paper](https://arxiv.org/abs/2608.22959)

This pass searched public documentation directly with no subagents. It froze
zero pages and used no Colab compute, no Mac heavy lock, no OCR model calls
and $0 API spend.

## December 16, 2026 · Nordic Countries and Iberian Peninsula (L27, L28, L29)

This pass surveyed external historical OCR/HTR benchmarks, specialist models,
and open-license datasets for Wave 5A Priority 6: **Nordic Countries** (`L27`:
Norway, Sweden, Finland, Iceland, Sámi — complementing `L15` Denmark and the
Helsinki Swedish print draw) and the **Iberian Peninsula** (`L28` Spain:
Spanish, Catalan, Basque, Galician; `L29` Portugal: Portuguese), plus the
standing WildHandBench watch. Two Nordic upstream Zenodo releases (Finnish
NewsEye newspapers and Norwegian NorHand v3) and one Portuguese release
(TraPrInq) clear the open-license and human-verified bar subject to CHURRO-DS
model exclusion; Icelandic Fraktur diagnostics and compact Nordic TrOCR/PyLaia
specialists are also borrowable.

### Nordic Countries (L27)

- **Borrow NewsEye / READ Finnish Newspapers (18th–early 20th c., CC BY 4.0)
  for a Finnish newspaper draw under `L27`, excluding CHURRO-3B.** The Zenodo
  release pairs **526 training + 8 validation full pages** (534 pages total)
  of National Library of Finland historical newspapers with human-corrected
  PAGE-XML ground truth. Pull directly from the upstream Zenodo archive (never
  from CHURRO-DS) and exclude CHURRO-3B and NewsEye-trained specialist models
  from independent scoring, since NewsEye is listed in CHURRO-DS.
  [Zenodo deposit, DOI 10.5281/zenodo.4599472](https://doi.org/10.5281/zenodo.4599472)
- **Borrow NorHand v3 (CC BY 4.0, National Library of Norway) for its
  published HTR baseline and as a Norwegian handwriting candidate for `L27`,
  excluding CHURRO-3B.** Curated by Yngvil Beyer and Per Erik Solberg,
  `norhand_v3.zip` (~11.7 GB; ~247,000 lines) covers 19th- and early
  20th-century Norwegian Bokmål letters and diaries. **Borrow** the published
  specialist line-recognition reference on `Teklia/pylaia-norhand-v3` (**7.52%
  CER / 22.99% WER** without LM, **6.36% CER / 18.11% WER** with a 6-gram
  character LM on 1,573 test lines) and note `Sprakbanken/TrOCR-norhand-v3` as
  a compact specialist candidate. Before freezing a 40-page `L27` draw, verify
  that `norhand_v3.zip` ships full page images paired with PAGE-XML (rather
  than line crops only, as in the `Teklia/NorHand-v3-line` Hugging Face
  mirror) and record CHURRO-3B and NorHand-trained models as excluded.
  [Zenodo deposit, DOI 10.5281/zenodo.10255840](https://doi.org/10.5281/zenodo.10255840) ·
  [PyLaia baseline](https://huggingface.co/Teklia/pylaia-norhand-v3) ·
  [TrOCR specialist](https://huggingface.co/Sprakbanken/TrOCR-norhand-v3)
- **Hold Riksarkivet (Swedish National Archives, `CC0-1.0`) Swedish Lion
  datasets for `L27` Swedish handwriting, and borrow its compact specialist
  models.** Riksarkivet publishes 17th–19th-century Swedish handwritten police
  and archival ground truth (including *Göteborgs poliskammare*) under CC0,
  along with **HTRflow** and open TrOCR/Kraken models
  (`swedish-lion-trocr-large-handwritten-char`, `swedish-lion-kraken`). Hold
  dataset intake until a full-page + PAGE-XML Zenodo export is verified (the
  Hugging Face *Göteborgs poliskammare* mirrors distribute cropped lines, and
  Riksarkivet material appears in CHURRO-DS, requiring CHURRO-3B and
  Swedish Lion exclusion).
  [Riksarkivet hub](https://huggingface.co/Riksarkivet) ·
  [Training & eval collection](https://huggingface.co/collections/Riksarkivet/swedish-lion-training-evaluation-datasets-674b882ac56ffc1f6b3b5550) ·
  [Swedish Lion models](https://huggingface.co/collections/Riksarkivet/swedish-lion-htr-ocr-models-66fd07cfd45a5a9b690fdcac)
- **Borrow National Archives of Finland (`Kansallisarkisto`) compact
  specialists; hold its training sets; skip *Häme Bailiffs' Records*.**
  `Kansallisarkisto/multicentury-htr-model` (Apache-2.0, TrOCR-large for
  16th–20th c. Finnish and Swedish hands) and `court-records-htr` (MIT, 19th-c.
  court records, plus Estonian/Latvian/Cyrillic siblings) are compact local
  specialist candidates. Hold `AIDA_ocr_training_data` and
  `ArchXAI_Cyrillic_htr_training_data` pending confirmation of full-page
  images and human-keyed provenance. **Skip** the Zenodo *Häme Bailiffs'
  Records (1539–1634)* dataset as ground truth (it is HTR-processed model
  output, not human-verified truth).
  [Kansallisarkisto hub](https://huggingface.co/Kansallisarkisto) ·
  [Multicentury HTR](https://huggingface.co/Kansallisarkisto/multicentury-htr-model)
- **Borrow the Icelandic Fraktur & special-character failure framing; hold
  `Sigurdur/19th-century-icelandic-letters`; skip `timarit-ocr`.** Sigurður
  Haukur Birgisson's *Seven Million Pages Nobody Can Read* and
  `Sigurdur/icelandic-ocr-leaderboard` document how Fraktur typefaces plus
  Icelandic letters (*þ/Þ, ð/Ð, æ/Æ* and accented vowels) defeat generic OCR
  (reinforcing the minority-codepoint survival metric borrowed in the Central
  Asia pass). Hold `Sigurdur/19th-century-icelandic-letters` until page
  counts, full-page scans and an explicit open data licence are confirmed.
  **Skip** `Sigurdur/timarit-ocr` / Tímarit.is bulk intake (terms restrict
  digital images primarily to personal browsing and legacy text is ABBYY
  FineReader OCR).
  [Icelandic leaderboard](https://huggingface.co/spaces/Sigurdur/icelandic-ocr-leaderboard) ·
  [Profile](https://huggingface.co/Sigurdur)
- **Skip GT-Sámi (National Library of Norway, Enstad et al. 2025) for dataset
  intake.** Although GT-Sámi pairs manually transcribed North, South, Lule and
  Inari Sámi book and newspaper pages, the paper states that the pages cannot
  be shared openly due to copyright on the underlying NLF scans. Note only the
  CC BY fine-tuned Sámi OCR models (Transkribus, Tesseract, TrOCR) published
  via Språkbanken (`nb.no`) as a reference lead.

### Iberian Peninsula (L28, L29)

- **Confirm TraPrInq (`SSamDav/portuguese-handwriting-16th-19th`, CC BY 4.0)
  as the primary intake-ready candidate for `L29` (Portugal).** Borrowed for
  Portuguese comparison in the Americas pass (where it was held for `L23`
  Brazil because its 6,417 pages come from the Lisbon, Coimbra and Évora
  Inquisition archives at ANTT, Torre do Tombo). For `L29`, draw a 40-page
  sample from its validation split once CHURRO-DS overlap and ANTT image reuse
  are pinned. **Skip** `LIACC/HistoricalPortugueseCorpora` (text-only corpus,
  no paired page scans).
  [Hugging Face mirror](https://huggingface.co/datasets/SSamDav/portuguese-handwriting-16th-19th)
- **Hold HTRomance: Medieval Spain (`10.5281/zenodo.8406145`, CC BY 4.0) for
  `L28` (Spain), excluding CHURRO-3B.** Human-transcribed PAGE/ALTO ground
  truth for 13th–14th-century Spanish and Latin manuscripts held at the BnF
  (*Fuero Juzgo*, Burgos hospital records, *Libro del caballero Zifar*, *Canon
  d'Avicenne*, *Légende dorée*, BnF esp. 65). The documented manuscript table
  totals ~31+ pages across 6 shelfmarks; hold until we confirm exact full-page
  count (clears 20-page minimum, check if >=40), verify BnF scan distribution
  terms inside the Zenodo deposit, and mark CHURRO-3B and HTRomance/CATMuS
  models as excluded (HTRomance is in CHURRO-DS).
  [Zenodo deposit, DOI 10.5281/zenodo.8406145](https://doi.org/10.5281/zenodo.8406145)
- **Hold `FONDUE-CA-PRINT-20` (20th-century Catalan prints, FoNDUE-HTR /
  HTR-United) for `L28`.** Annotations carry CC BY 4.0; hold pending
  verification of page count, bundled scan rights vs. external IIIF links, and
  overlap with CHURRO-DS / Party training pools.
- **Skip RODRIGO, Esposalles and metadata-only Iberian portals for open
  freeze.** **RODRIGO** (`10.5281/zenodo.1490009`, 1545 Spanish manuscript,
  ~15,010 line images) is distributed under **CC BY-NC-SA 4.0** (non-commercial
  research only) and as line crops. **Esposalles** (CVC/UPV historical
  Catalan/Spanish marriage licenses) requires gated institutional download
  rather than an open CC0/CC-BY redistribution deposit.
  `ferjorosa/bne-hemeroteca-publications` (CC0) is metadata and links only,
  not human-verified page ground truth.
  [RODRIGO deposit, DOI 10.5281/zenodo.1490009](https://doi.org/10.5281/zenodo.1490009)
- **Basque and Galician (`L28`) remain open gaps.** No open-license,
  human-verified full-page historical OCR/HTR dataset with paired scans was
  found on Zenodo or Hugging Face. HiTZ Basque/Spanish repositories are modern
  text/speech NLP, and `Nacryos/ancient-scripts-datasets` relies on parallel
  biblical text (excluded by Pre-Freeze Check 1).

### WildHandBench

Rechecked on 2026-12-16: still no public release with paired page images and
human-verified reference annotations on GitHub (`PaddlePaddle/PaddleOCR`) or
Hugging Face (`arXiv:2608.22959` remains paper-only). Keep on watch.
[Paper](https://arxiv.org/abs/2608.22959)

This pass searched public documentation directly with no subagents. It froze
zero pages and used no Colab compute, no Mac heavy lock, no OCR model calls
and $0 API spend.

---

## December 16, 2026 · Canada (L25), Caribbean manuscripts (L33) and Non-European languages in Europe (E19)

This pass surveyed the remaining Wave 5A Americas manuscript rows —
**Canada (`L25`)** and **Caribbean Archival Manuscripts (`L33`)** — alongside
the standing **Non-European Languages in Europe** sweep (`E19` Persian in
London and European metropolitan presses) and the standing **WildHandBench**
watch. Each candidate was checked against the Pre-Freeze Gate (human-verified
ground truth, open licence for scans and transcriptions, CHURRO-DS /
specialist training overlap, and the Check 4 standing European-language
threshold for non-European regions).

### Canada (L25)

- **Borrow compact specialist model leads from *Nouvelle-France numérique* and
  `pbel88/trocr-fr-cadastral-2026.05`; skip dataset intake.**
  *Nouvelle-France numérique* (UQAR, Université de Sherbrooke, BAnQ, UdeM,
  LAC, ANOM) trains public Transkribus models on 17th–18th-century colonial
  secretary and court hands (ANOM Series C11A, C13A, F3; Melzac Collection;
  BAnQ *Ordonnances d'intendants*; ~5% reported validation CER across
  hundreds of thousands of words) alongside *Actes des notaires de la
  Nouvelle-France* (*Les Gardenotes*). On Hugging Face,
  `pbel88/trocr-fr-cadastral-2026.05` (~0.6B TrOCR + PEFT/LoRA adapter,
  tagged `quebec`, `cadastre`, `gref`, `htr`) is a compact specialist
  candidate for Québec cadastral and land-registry handwriting once its model
  card licence and evaluation splits are checked. Neither project publishes a
  standalone open-license full-page + PAGE/ALTO ground-truth download, and
  Borealis (`borealisdata.ca`) hosts tabular censuses and BALSAC genealogical
  records rather than HTR page ground truth.
  [TrOCR Quebec cadastral model](https://huggingface.co/pbel88/trocr-fr-cadastral-2026.05) ·
  [Nouvelle-France numérique](https://www.nouvellefrancenumerique.info/) ·
  [Borealis](https://borealisdata.ca/)
- **Skip `banq-dcn/Copiste-d-un-jour` (BAnQ, 2024, CC BY 4.0) for `L25`
  historical intake.** Although Bibliothèque et Archives nationales du Québec
  releases paired page images and ALTO-XML line transcriptions under CC BY 4.0
  (indexed in HTR-United), the corpus records **contemporary** (2024)
  Québécois copyist handwriting rather than 17th–19th-century historical
  archival manuscripts. Keep only as a modern French handwriting reference.
  [GitHub deposit](https://github.com/banq-dcn/Copiste-d-un-jour)
- **Skip Canadiana / LAC / HBCA portals for direct intake; Indigenous
  Canadian Latin-script manuscripts remain an open gap.** Canadiana and
  Library and Archives Canada bulk print collections carry machine OCR rather
  than human-verified manuscript ground truth, and Hudson's Bay Company
  Archives (HBCA) post journals/ledgers have no open-license packaged HTR
  ground-truth deposit. Historical Indigenous Canadian Latin-script texts
  (Innu, Mi'kmaq, Mohawk, Huron-Wendat) remain open and should be prioritized
  because non-European-language sources bypass the Check 4 European-language
  cap.

### Caribbean Archival Manuscripts (L33)

- **Hold *Mémoire sur St Domingue par H ? M. Michel* (1797,
  `10.5281/zenodo.13784411`, CC0 1.0) as the primary `L33` candidate.**
  Produced via AI4Culture and Europeana Transcribathon (Story 12733), the
  deposit supplies **61 manually validated PAGE-XML pages** (out of a
  103-page 1797 manuscript on slavery in Saint-Domingue/Haiti) under CC0 1.0;
  files were aligned from flat-text human transcriptions using Transkribus /
  AI4Culture tools and then manually validated. Hold before freezing a
  40-page `L33` draw until we: (a) confirm whether full-resolution page scans
  are bundled in the Zenodo archive or linked externally from Europeana
  Transcribathon and verify scan reuse terms; (b) confirm the validated
  PAGE-XML reflects human transcription rather than unedited HTR (Check 5);
  (c) check CHURRO-DS and Kraken / PP-OCRv6 multilingual training inventories
  (literature notes this deposit entered multilingual HTR training pools, so
  exclude any trained specialist models per Check 2); and (d) verify the
  Check 4 standing European-language source cap for the Americas/Caribbean.
  [Zenodo deposit, DOI 10.5281/zenodo.13784411](https://doi.org/10.5281/zenodo.13784411) ·
  [Transcribathon Story 12733](https://europeana.transcribathon.eu/documents/story/?story=12733)
- **Skip Nationaal Archief *6000 ground truth of VOC and notarial deeds /
  3.000.000 HTR of VOC, WIC and notarial deeds* (`10.5281/zenodo.11209325`,
  CC BY 4.0) for `L33` Caribbean ground truth.** Although the archive
  contains Dutch West India Company (WIC) and *Notarissen Suriname tot 1828*
  inventories, the 3,000,000 WIC/Suriname pages are automated HTR output
  (Transkribus "IJsberg" / Loghi), excluded by Check 5; the 6,000
  human-verified ground-truth pages primarily cover VOC and Dutch provincial
  notarial deeds. Revisit only if ≥20 human-keyed WIC/Suriname/Curaçao pages
  are confirmed inside the 6,000-page ground-truth subset.
  [Zenodo deposit, DOI 10.5281/zenodo.11209325](https://doi.org/10.5281/zenodo.11209325)
- **Skip dLOC, Slave Societies Digital Archive (SSDA), Legacies of British
  Slavery (LBS) and Caribbean FromThePage/CRVS portals for immediate intake.**
  No standalone open-license (CC0/CC-BY) full-page manuscript ground-truth
  release with ≥20 human-verified pages for Jamaica, Barbados, Cuba or Puerto
  Rico was found on Zenodo, Hugging Face, FromThePage or By the People.

### Non-European Languages in Europe (E19 & Metropolitan Presses)

- **Hold `fa.wikisource.org` `فهرست:RouznamehQanoun.pdf` (*Qanun*, London,
  1890–1898) and *Kaveh* (`کاوه`, Berlin, 1916–1922) as `E19` replacement
  candidates.** The earlier `E19` London Persian draw was retired because
  `e19_london_qanun.py` paired excerpts with local text
  ([`gt-audit.md`](bench-corpus/gt-audit.md)). Persian Wikisource hosts an
  index page for Mirza Malkam Khan's London *Qanun* alongside indexed issues
  of Berlin's *Kaveh*. Hold pending a live Wikisource API count of proofread
  and validated (level 3–4) pages (must reach ≥20, 40 standard) and Wikimedia
  Commons scan-licence verification.
  [Persian Wikisource](https://fa.wikisource.org/)
- **Borrow London Bengali early-print indexes on `bn.wikisource.org`
  (`বিষয়শ্রেণী:লন্ডন হতে প্রকাশিত`) as intake-ready metropolitan-press
  leads.** Bengali Wikisource indexes two early-19th-century Bengali books
  attested as printed in London (CC BY-SA 4.0 proofread text; public-domain
  scans): `নির্ঘণ্ট:মহারাজ কৃষ্ণচন্দ্র রায়স্য চরিত্রং - রাজীবলোচন মুখোপাধ্যায়.pdf`
  (*Maharaj Krishnachandra Rayasya Charitram*, London, 1811 — among the
  earliest Bengali books printed in England) and `নির্ঘণ্ট:তোতা ইতিহাস.pdf`
  (*Tota Itihas*, trans. Chandi Charan Munshi, London, 1825). Verify
  proofread/validated page counts (≥40), confirm the London imprint on the
  Commons title-page scan (vs. Serampore reprints), and run the CHURRO-DS /
  duplicate-work check before freezing.
  [Bengali Wikisource](https://bn.wikisource.org/)
- **Hold Arabic European-press indexes on `ar.wikisource.org` (Leiden / Brill,
  Rome / Typographia Medicea, Paris).** Arabic Wikisource hosts scanned
  `فهرس:` editions printed in Leiden (E. J. Brill: Ibn Khordadbeh's
  *Al-Masalik wa'l-Mamalik*, Ibn Sa'd's *Al-Tabaqat al-Kabir*), Rome
  (Typographia Medicea: Nasir al-Din al-Tusi's 1594 *Tahrir al-Usul*,
  Avicenna's 1593 *Al-Qanun fi al-Tibb*) and Paris (*Muruj al-Dhahab*). Hold
  pending Check 1 canonical-text/memorisation screening (exclude heavily
  mirrored classics like Avicenna and Mas'udi in favour of rarer regional
  histories or catalogues) and proofread/validated page counts.
  [Arabic Wikisource](https://ar.wikisource.org/)

### WildHandBench

Rechecked on 2026-12-16 (`PaddlePaddle/PaddleOCR`, Hugging Face datasets,
Hugging Face Papers `2608.22959`): still no public dataset release with paired
page images and human-verified reference annotations. Keep on watch.
[Paper](https://arxiv.org/abs/2608.22959)

This pass searched public documentation directly with no subagents. It froze
zero pages and used no Colab compute, no Mac heavy lock, no OCR model calls
and $0 API spend.

---

## December 16, 2026 · Central/Eastern European Latin (L10), Pre-Reform & Modern Cyrillic (E7) and Polytonic/Modern Greek (E8)

This pass surveyed the three open European replacement strata that had not yet
received a dedicated source sweep — **Central and Eastern European Latin
(`L10`)**, **19th–20th-century Pre-Reform and Modern Cyrillic (`E7`)**, and
**19th–20th-century Polytonic and Modern Greek (`E8`)** — alongside the
standing **WildHandBench** watch. Each candidate was checked against the
Pre-Freeze Gate (Check 1 non-canonical source exposure, Check 2 upstream
training overlap and model exclusions, Check 3 duplicate-work checks, and
Check 5 human-verified full-page ground truth).

### Central and Eastern European Latin (L10)

- **Borrow `kgeorgii/wikisource-slavic-ocr` (CC BY-SA 4.0) `test` split as a
  primary intake-ready lead for `L10`.** The dataset pairs Wikisource
  *ProofreadPage* scans with volunteer-validated transcriptions across Slavic
  languages (`pl`, `cs`, `sk`, `hr`, `sl`, plus Cyrillic languages below),
  with book-level separation between `sft` (1,984 train / 114 validation) and
  `test` (326 pages; up to 30 per language, with Slovak `sk` and Macedonian
  `mk` test-only). For a 40-page `L10` draw (e.g. Polish + Czech or Slovak),
  filter out heavily mirrored literary/biblical classics (Check 1), verify
  individual Wikimedia Commons scan terms via `source_url`, and mark Halo /
  Mistral-OCR LoRA models trained on `sft` as excluded (Check 2).
  [Hugging Face dataset](https://huggingface.co/datasets/kgeorgii/wikisource-slavic-ocr)
- **Borrow `BUT-FIT/pero-ocr-eu-cz-print-newspapers` (BSD 3-Clause) and
  `valira-ai/slo-ocr-benchmark` (`slOCR`) as compact specialist and directional
  ranking leads.** Brno University of Technology's PERO OCR publishes compact
  open-license models for degraded Czech and Central European historical
  newspapers; `valira-ai/slo-ocr-benchmark` tracks CER/WER across modern and
  historical Slovenian print (skip bulk image import from `slOCR`, since
  underlying archive rights remain per-source).
  [PERO Czech newspapers](https://huggingface.co/BUT-FIT/pero-ocr-eu-cz-print-newspapers) ·
  [slOCR benchmark space](https://huggingface.co/spaces/valira-ai/slo-ocr-benchmark)
- **Hold `AnnoPage` (`10.5281/zenodo.12788419`, CC BY 4.0, 7,550 Czech/German
  pages, 1485–early 20th c.) and `TextBite` (Zenodo, CC BY 4.0, 8,449 Czech
  pages, 18th–20th c.) for layout/segmentation evaluation only; skip for `L10`
  OCR text ground truth.** Both provide librarian-annotated layout and logical
  segmentation, but their PAGE-XML text layers are PERO-OCR output rather than
  human-verified transcriptions (excluded as OCR ground truth by Check 5).
  [AnnoPage, DOI 10.5281/zenodo.12788419](https://doi.org/10.5281/zenodo.12788419)
- **Skip `Reading Order Article Coherence Dataset`
  (`10.5281/zenodo.20265989`, 501 ZEFYS newspaper pages, 1746–1944, including
  Polish and Russian), `Padeřov-Bible-handwriting-ground-truth`, and
  `AlhitawiMohammed22/lines_hu_*` for `L10` OCR intake.** The Reading Order
  dataset's PAGE-XML text is Eynollah/PERO OCR output (usable only as a
  multi-page article-continuation layout reference, not Check 5 OCR ground
  truth); *Padeřov Bible* (1432–1435) is scripture (excluded by Check 1); and
  `AlhitawiMohammed22/lines_hu_*` is synthetic rendered text (excluded by the
  real-documents rule). **Hungarian (`hu`) and Baltic (`lt`, `lv`, `et`)
  full-page human-verified historical print/manuscript draws remain open gaps.**
  [Reading Order dataset, DOI 10.5281/zenodo.20265989](https://doi.org/10.5281/zenodo.20265989)

### Pre-Reform and Modern Cyrillic (E7)

- **Borrow `bicolino34/uk-wikisource-OCR-full` (CC BY-SA 4.0) and the Cyrillic
  `test` slices (`ru-old`, `ru`, `uk`, `be`, `sr`, `mk`) of
  `kgeorgii/wikisource-slavic-ocr` (CC BY-SA 4.0) as primary intake-ready leads
  for `E7`.** Both pair digitized full-page scans with human-proofread
  Wikisource transcriptions, including pre-1918 Russian orthography (`ru-old`:
  *ѣ, і, ѳ*, word-final *ъ*) and historical Ukrainian orthographies. Before
  freezing a 40-page `E7` replacement, screen out canonical classics and
  scripture (Check 1), verify Commons scan terms, deduplicate against `S4`
  (*Nova Rada* 1918), `N2` and `N35` (Check 3), and exclude models trained on
  the `sft` split.
  [Ukrainian Wikisource OCR](https://huggingface.co/datasets/bicolino34/uk-wikisource-OCR-full) ·
  [Slavic Wikisource OCR](https://huggingface.co/datasets/kgeorgii/wikisource-slavic-ocr)
- **Borrow compact Cyrillic HTR specialist models from MultiHTR / University of
  Freiburg (`cyrillic-trocr/trocr-ukrainian-handwritten`, MIT;
  `achimrabus/crnn-ctc-russian`, `achimrabus/crnn-ctc-ukrainian`, and
  `achimrabus/polyscriptor`, MIT); hold MultiHTR dataset intake.** The Russian
  CRNN covers ~202,000+ 18th–20th c. lines including pre-reform *ѣ, і, ѳ, ъ*
  across diaries, parish registers and typescripts, and the Ukrainian TrOCR
  covers ~24,705 19th–20th c. lines across 773 pages (Vernadskyi, Holodomor
  Museum, Prozhito). Hold dataset intake until full-page vs. line-crop
  packaging and underlying archive scan-redistribution terms are confirmed.
  [Ukrainian TrOCR](https://huggingface.co/cyrillic-trocr/trocr-ukrainian-handwritten) ·
  [Russian CRNN](https://huggingface.co/achimrabus/crnn-ctc-russian) ·
  [Polyscriptor](https://github.com/achimrabus/polyscriptor)
- **Skip `AntiplagiatCompany/HWR200` (Apache-2.0), `Digital Peter` /
  `ai-forever/htr_datasets`, SHIFT Lab Kaggle crops, `PleIAs/Serbian-PD`, and
  `Sagicc/postocr-sr` for `E7` full-page intake.** `HWR200` (30,000+ crops,
  200 writers) is contemporary handwriting crops; `Digital Peter` (1709–1713,
  ~9,600–10,000 line crops) is 18th-century line-segmented material overlapping
  `N2`'s era; SHIFT Lab is web line crops; `PleIAs/Serbian-PD` is an OCR text
  corpus; and `Sagicc/postocr-sr` (SrpELTeC 1840–1920) pairs raw OCR with TEI
  text rather than page scans. **Bulgarian (`bg`) 19th–20th c. full-page
  human-verified ground truth remains an open gap.**
  [HWR200](https://huggingface.co/datasets/AntiplagiatCompany/HWR200) ·
  [Serbian-PD](https://huggingface.co/datasets/PleIAs/Serbian-PD) ·
  [SrpELTeC post-OCR](https://huggingface.co/datasets/Sagicc/postocr-sr)

### 19th–20th c. Polytonic and Modern Greek (E8)

- **Borrow the `CLLG` (*Corpus Liberatum Linguae Graecae*) Polytonic Greek OCR
  Benchmark (Zenodo, CC BY 4.0) editorial-complexity taxonomy and specialist
  model; hold dataset intake pending Check 1 canonical-text and copyright
  filtering.** CLLG annotates **450 pages** across 30 author–work pairs
  (1844–2017 scholarly printings across *Sources Chrétiennes*, Clarendon, Les
  Belles Lettres, *Patrologia Graeca*, GCS), quantifying critical-edition
  density (83.0% reference markers, 32.3% marginal notes, 30.7%
  titles/subtitles) and Unicode NFKD polytonic/ligature normalization. Hold
  for `E8` dataset intake because the 30 works span heavily mirrored ancient
  and patristic authors (Hippocrates through Cabasilas) and post-1928
  editions may remain in copyright; use CLLG as a diacritic/layout benchmark
  reference unless pre-1928 public-domain, non-canonical pages are isolated.
- **Borrow `fffoivos/greek-ocr` (`greek-ocr-toolkit`) as a compact
  monotonic/polytonic Greek specialist lead; hold `GT4HistComment`
  (`10.5281/zenodo.5526670`, CC BY 4.0) and `Pogretra`
  (`10.5281/zenodo.4774201`, ODbL v1.0) as line-level polytonic references
  rather than full-page `E8` intake.** `GT4HistComment` (five 19th-century
  classical commentaries on Sophocles' *Ajax* mixing polytonic Greek, Latin,
  German and English) and `Pogretra` distribute line-level ground truth.
  **Skip** `PleIAs/Greek-PD` (public-domain OCR text corpus without
  human-verified page ground truth) and `ilsp/greek-modern-history-qa`
  (downstream QA, no page scans). **A non-canonical 19th–20th c. Modern or
  Polytonic Greek newspaper or parliamentary full-page human-verified draw
  remains open for `E8`.**
  [greek-ocr](https://huggingface.co/fffoivos/greek-ocr) ·
  [GT4HistComment, DOI 10.5281/zenodo.5526670](https://doi.org/10.5281/zenodo.5526670) ·
  [Pogretra, DOI 10.5281/zenodo.4774201](https://doi.org/10.5281/zenodo.4774201) ·
  [Greek-PD](https://huggingface.co/datasets/PleIAs/Greek-PD)

### WildHandBench

Rechecked on 2026-12-16 (`PaddlePaddle/PaddleOCR`, Hugging Face Papers
`2608.22959`, `clh124/Awesome-Hard-OCR-LMM`): still no public dataset release
with paired page images and human-verified reference annotations. Keep on watch.
[Paper](https://arxiv.org/abs/2608.22959)

This pass searched public documentation directly with no subagents. It froze
zero pages and used no Colab compute, no Mac heavy lock, no OCR model calls
and $0 API spend.

---

## December 16, 2026 · Classical & Republican Chinese (E10, E12), Non-Scriptural Syriac (N13, N28) and Gothic Feasibility (N36)

This pass surveyed the remaining open replacement slots from the December 14
audit — **Classical Chinese vertical print (`E10`)**, **Republican and mid-20th-century
Chinese (`E12`)**, **non-scriptural Classical Syriac (`N13` Serto and `N28`
Estrangelo)**, and **non-Gospel Gothic (`N36`)** — alongside the standing
**WildHandBench** watch. Each candidate was screened against the Pre-Freeze Gate
(Check 1 non-canonical source exposure, Check 2 upstream training overlap and
model exclusions, Check 3 duplicate works, and Check 5 independently published,
human-verified full-page ground truth with a 20-page floor).

### Classical Chinese vertical print (E10 replacement)

- **Borrow `jzzh2004/TongGuOCR` (Apache-2.0; upstream GLM-OCR MIT; GGUF mirror
  `nakamura196/tonggu-ocr-gguf`) as a compact Classical Chinese vertical-print
  specialist model.** Built on GLM-OCR, it expands the vocabulary to 84,000+
  tokens for rare historical glyphs and adds spatial/transition tokens for
  vertical columns and interlinear notes, paired with an Apache-2.0 HDC
  text-line detection checkpoint (`layout/finetune_infer.pth`). Exclude
  `TongGuOCR` on any `E10` draw that overlaps its training corpora (Check 2).
  [TongGuOCR on Hugging Face](https://huggingface.co/jzzh2004/TongGuOCR) ·
  [GGUF mirror](https://huggingface.co/nakamura196/tonggu-ocr-gguf)
- **Hold `ByteDance/AncientDoc` (CC0-1.0, ~2,973 pages across ~100 books in 14
  categories, primarily Harvard Library scans) pending Check 5 and Check 1/2
  verification.** The CC0-1.0 license, full-page scans, and non-canonical
  categories (local gazetteers, astronomy, mathematics, medicine) make it a
  promising `E10` lead, but the project describes a hybrid annotation pipeline
  using `Qwen2.5-VL-72B` pre-annotation followed by manual proofreading. Before
  admitting any `E10` slice, verify whether the page-OCR ground truth is
  independently human-transcribed rather than LLM-pre-annotated (Check 5),
  exclude canonical classics (Check 1), and check Harvard Library volume IDs
  against `CHI-KNOW-PO` (Check 2).
  [AncientDoc on Hugging Face](https://huggingface.co/datasets/ByteDance/AncientDoc) ·
  [AncientDoc on GitHub](https://github.com/bytedance/AncientDoc)
- **Skip `MTHv2` / `MTH1200` (`HCIILAB/MTHv2_Datasets_Release`) and
  `SCUT-DLVCLab/Ancient_Bench` for `E10` intake.** `MTHv2` (~2,200–2,400 images
  of the *Tripitaka Koreana* and *Multiple Tripitaka in Han*) is non-commercial
  research-only and Buddhist scripture (fails Check 1 and license hygiene);
  `Ancient_Bench` (2,700 images) covers pre-Qin oracle bone and bronze artifact
  inscriptions rather than vertical woodblock print. **Deep-tail note:**
  `FlagRain/TangutOCR-Bench` (8,675 manually verified line/column pairs of
  Tangut and Tangut-Chinese vertical woodblock/concertina prints) is a useful
  line-level specialist reference for a future Wave 5+ Tangut (`Tang`) stratum,
  not full-page `E10` intake.
  [MTHv2 release](https://github.com/HCIILAB/MTHv2_Datasets_Release) ·
  [Ancient_Bench](https://github.com/SCUT-DLVCLab/Ancient_Bench) ·
  [TangutOCR-Bench](https://huggingface.co/datasets/FlagRain/TangutOCR-Bench)

### Republican and mid-20th-century Chinese (E12 replacement)

- **Borrow Heidelberg ECPO's *Jing bao* (`晶報`) ground truth (`hcts-hra/ecpo-data`,
  CC BY 4.0; HeiDATA metadata `10.11588/DATA/Z3J0DV`; text-block crops/masks
  `10.11588/data/PVYWKB`) as the primary intake-ready lead for `E12`.** The
  deposit provides blind double-keyed human text ground truth and semantic
  layout annotations (articles, advertisements, paratext) across April 1920,
  April 1930, and April 1939 issues of a Republican-era Shanghai entertainment
  newspaper (non-canonical Check 1 clean, blind double-keyed Check 5 clean).
  Before freezing a 40-page `E12` draw, verify full-page scan availability and
  open image terms via Heidelberg's HeidICON/IIIF service so the draw pairs
  complete newspaper pages with the double-keyed text rather than cropped blocks
  alone.
  [ecpo-data on GitHub](https://github.com/hcts-hra/ecpo-data) ·
  [ECPO Metadata, DOI 10.11588/DATA/Z3J0DV](https://doi.org/10.11588/data/z3j0dv) ·
  [ECPO fulltext paper, DOI 10.5281/zenodo.12807820](https://zenodo.org/records/12807820)
- **Borrow `ZihCiLin/trocr-traditional-chinese-baseline` and
  `ZihCiLin/trocr-traditional-chinese-historical-finetune` as compact TrOCR
  specialist leads for Traditional/Republican Chinese lines; hold
  `ZihCiLin/traditional-chinese-historical-ocr-lo-chia-luen` (CC BY-NC 4.0, 921
  manually annotated NCCU Lo Chia-Luen manuscript samples) as non-commercial.**
  The Lo Chia-Luen manuscripts are genuine Republican-era archival material with
  bounding boxes and reading order, but `CC BY-NC 4.0` blocks unrestricted
  intake without explicit NC clearance; **skip**
  `ZihCiLin/traditional-chinese-ocr-synthetic` (4.1M synthetic rendered lines,
  excluded by the real-documents rule).
  [Lo Chia-Luen dataset](https://huggingface.co/datasets/ZihCiLin/traditional-chinese-historical-ocr-lo-chia-luen) ·
  [TrOCR historical finetune](https://huggingface.co/ZihCiLin/trocr-traditional-chinese-historical-finetune)

### Non-scriptural Classical Syriac (N13 Serto and N28 Estrangelo replacements)

- **Borrow Beth Mardutho's `Qoruyo` (printed Syriac) and `Sophro Mhiro`
  (manuscript Syriac) Kraken/Transkribus models (CC BY 4.0, Zenodo DOIs
  `10.5281/zenodo.17406717`–`10.5281/zenodo.17406773`, guide at
  `JimmyIssa/Qoruyo-and-Sophro-Mhiro-Syriac-OCR-Guides`) as compact specialist
  routes covering Serto, Estrangelo, and East Syriac.**
  [Beth Mardutho OCR/ATR guides](https://github.com/JimmyIssa/Qoruyo-and-Sophro-Mhiro-Syriac-OCR-Guides) ·
  [Qoruyo/Sophro Mhiro Zenodo deposit](https://doi.org/10.5281/zenodo.17406717)
- **Hold `nomikos-project/syriac-manuscript-htr` (CC BY 4.0, LMU Munich NOMOS
  project — East Syriac *Alqosh MS 65*, Chaldean collection, PAGE-XML line
  polygons, baselines, and transcriptions).** Although non-scriptural
  (canon-law / normative-regime focus, Check 1 clean) and human-annotated under
  CC BY 4.0, the Hugging Face deposit **withholds raw page images** due to
  rights-holder restrictions (shipping only coordinate metadata for 2550×3300
  scans), and its hand is East Syriac rather than Serto (`N13`) or Estrangelo
  (`N28`).
  [NOMOS Syriac HTR dataset](https://huggingface.co/datasets/nomikos-project/syriac-manuscript-htr)
- **Open gap confirmed for `N13` and `N28`:** Both previously audited Vienna HTR
  Winter School CC BY 4.0 deposits (*ÖNB Cod. Syr. 1*, `10.5281/zenodo.14714089`,
  and *SMMJ 00036*, `10.5281/zenodo.18157525`) are New Testament/Gospel
  manuscripts retired under Check 1. No open-license, non-scriptural Serto or
  Estrangelo full-page dataset with paired public images and ≥20 human-verified
  pages was found in this sweep; both `N13` and `N28` remain open gaps.

### Non-Gospel Gothic (N36 replacement feasibility)

- **Flag `N36` as structurally unfillable at the ≥20-page Check 5 floor under
  the non-scripture rule.** Outside Wulfila's Bible translation (*Codex
  Argenteus*, retired under Check 1), the entire surviving Gothic manuscript
  corpus worldwide comprises only **8 palimpsest leaves of the *Skeireins***
  (Codex Ambrosianus E in Milan and 3 leaves in Vat. lat. 5750 in Rome — 16
  sides total, and itself a commentary on the Gospel of John), **~1 leaf of the
  Gothic Calendar** (Codex Ambrosianus A), **1 surviving papyrus deed** (Naples,
  551 AD, carrying only brief Gothic subscriptions; the Arezzo deed is lost),
  and isolated glosses/inscriptions. Even combining every surviving non-biblical
  Gothic leaf worldwide falls below the 20-page minimum, and the *Skeireins*
  palimpsests are heavily mirrored and under restricted repository terms. Keep
  `N36` recorded as a corpus-size boundary rather than an actionable 40-page
  replacement slot.

### WildHandBench

Rechecked on 2026-12-16 (`PaddlePaddle/PaddleOCR`, Hugging Face Papers
`2608.22959`): code and PDE evaluation metrics are tracked with
`PaddlePaddle/PaddleOCR`, but there is still no public dataset release with
paired page images and human-verified reference annotations. Keep on watch.
[Paper](https://arxiv.org/abs/2608.22959)

This pass searched public documentation directly with no subagents. It froze
zero pages and used no Colab compute, no Mac heavy lock, no OCR model calls
and $0 API spend.

---

## December 16, 2026 · Western European Press & Print (E2, E4, E5) and Decomposable OCR Metrics (COTe, CEV)

This pass surveyed the remaining Western European open replacement slots from
the December 14 audit — **English 18th–20th c. newspapers & letterpress (`E2`)**,
**French, Dutch, Spanish & Italian 18th–20th c. print, newspapers & archival
handwriting (`E4`)**, and **German 19th–20th c. newspapers, Antiqua print &
typescripts (`E5`)** — plus two 2026 decomposable page-level evaluation
frameworks (**COTe** and **CEV**) and the standing **WildHandBench** watch.
Every candidate was screened against the Pre-Freeze Gate (Check 1 non-canonical
exposure, Check 2 upstream training overlap and model exclusions, Check 3
duplicate works, and Check 5 independently published, human-verified full-page
ground truth with a ≥20-page floor).

### 2026 decomposable layout and OCR evaluation metrics

- **Borrow the `COTe` layout framework (`arXiv:2603.12718`) and the `Character
  Error Vector` (`CEV`, `arXiv:2604.06160`, implementation `JonnoB/SpACER`) for
  page-level newspaper and multi-column evaluation.** Developed by Jonathan
  Bourne et al. in March–April 2026, `COTe` decomposes document layout analysis
  failures into distinct structural dimensions, while `CEV` / `SpACER`
  decomposes page-level OCR error rather than collapsing reading-order,
  omission, and substitution errors into one aggregate CER/NES number. Both fit
  `ArchiveOCRBench`'s multi-column newspaper (`L9`, `E2`) and layout-vs-text
  diagnostics without importing external scans.
  [COTe paper (`arXiv:2603.12718`)](https://arxiv.org/abs/2603.12718) ·
  [CEV paper (`arXiv:2604.06160`)](https://arxiv.org/abs/2604.06160) ·
  [SpACER on GitHub](https://github.com/JonnoB/SpACER)

### English 18th–20th c. newspapers and letterpress (E2 replacement)

- **Hold `Jonnob/the-spiritualist-enriched` and
  `NationalLibraryOfScotland/Spiritualist_Newspaper` (*The Spiritualist*, 1869)
  pending explicit Check 5 human-verification and license confirmation.** The
  enriched release pairs 19th-century British newspaper scans from the National
  Library of Scotland Data Foundry with Semantic Structural Units (SSUs),
  character-level bounding boxes, and transcriptions associated with the
  Transkribus "Ghostwriter" workflow (`Model ID: 421381`). Before admitting any
  `E2` slice, confirm that the ground-truth pages are independently
  human-verified rather than model-generated (Check 5), verify the explicit
  dataset license tag on Hugging Face and ≥20 distinct verified pages, and
  exclude Transkribus "Ghostwriter" from independent scoring (Check 2).
  [the-spiritualist-enriched](https://huggingface.co/datasets/Jonnob/the-spiritualist-enriched) ·
  [NLS Spiritualist_Newspaper](https://huggingface.co/datasets/NationalLibraryOfScotland/Spiritualist_Newspaper)
- **Skip `JonnoB/reading_the_unreadable` / `NCSE v2.0` (`davanstrien/ncse-v2`,
  CC BY 4.0), `Living with Machines` METS/ALTO text extracts, and `Overproof` /
  raw `Trove` OCR exports for `E2` ground-truth intake.** `NCSE v2.0` builds
  its text layer with `Pixtral 12B` (VLM-generated text fails Check 5's
  zero-tolerance ban on LLM-authored ground truth); `Living with Machines`
  distributes raw METS/ALTO OCR text rather than independently human-verified
  page ground truth; and `Overproof` (`10.5281/zenodo.3611200`) / Trove
  user-corrected subsets are text-only post-OCR correction corpora rather than
  paired full-page image–reference benchmarks. **An independently human-verified
  18th–20th c. English newspaper full-page draw with paired public scans remains
  open for `E2`.**
  [reading_the_unreadable](https://github.com/JonnoB/reading_the_unreadable) ·
  [NCSE v2.0 mirror](https://huggingface.co/datasets/davanstrien/ncse-v2)

### French, Dutch, Spanish and Italian 18th–20th c. print, newspapers and handwriting (E4 replacement)

- **Borrow `NewsEye / READ OCR training dataset from French Newspapers (18th,
  19th, early 20th C.)` (`10.5281/zenodo.4293602`, CC BY 4.0, 127 train + 8
  validation BnF pages in PAGE-XML) as an intake-ready French newspaper lead,
  with mandatory Check 2 model exclusions.** The deposit pairs Bibliothèque
  nationale de France newspaper page scans with manually corrected PAGE-XML
  transcriptions across the 18th–early 20th centuries (Check 1 and Check 5
  clean). Because NewsEye is listed in CHURRO-DS, exclude CHURRO-3B and
  NewsEye-trained Transkribus/PyLaia models from independent scoring on any
  `E4` draw taken from this deposit, and deduplicate against the frozen 895.
  [NewsEye French Newspapers, DOI 10.5281/zenodo.4293602](https://doi.org/10.5281/zenodo.4293602)
- **Borrow `REPUBLIC PageXML ground truth handwritten resolutions States
  General` (`10.5281/zenodo.7695131`, CC BY 4.0, Huygens Institute / National
  Archives of the Netherlands) as a companion Dutch archival-handwriting lead
  alongside `GLOBALISE`.** Note its 17th-century date range (earlier than `E4`'s
  primary 18th–20th c. window), so label the era explicitly if drawn as a Dutch
  paleography contrast rather than a modern-era `E4` slice.
  [REPUBLIC PageXML, DOI 10.5281/zenodo.7695131](https://doi.org/10.5281/zenodo.7695131)
- **Hold `MarcoPerson/bnl-historical-newspaper-ocr` (CC BY 4.0 annotations;
  Bibliothèque nationale du Luxembourg 19th c. French, German and
  Luxembourgish newspapers) as a line/paragraph-crop reference rather than
  full-page `E4`/`E5` intake.** The `Lines` subset derives from the manually
  corrected BnL Ground Truth Pack (~99.95% reliability, mixed Antiqua/Fraktur),
  whereas the `Paragraphs` subset (BnL ML Starter Pack) was initialized with
  Gemini + Tesseract + PERO ROVER before manual correction (keep separate under
  Check 5), and the Hugging Face release packages cropped lines/paragraphs
  rather than full newspaper pages.
  [BnL Historical Newspaper OCR](https://huggingface.co/datasets/MarcoPerson/bnl-historical-newspaper-ocr)
- **Skip `PleIAs/Spanish-PD-Newspapers` and `PleIAs/Italian-PD` for `E4`
  intake.** Both are public-domain OCR text corpora without paired,
  independently human-verified page-level ground truth. **Open-license,
  human-verified 19th–20th c. Spanish and Italian full-page newspaper or print
  ground truth remains an open gap for `E4`.**
  [PleIAs Spanish-PD-Newspapers](https://huggingface.co/datasets/PleIAs/Spanish-PD-Newspapers)

### German 19th–20th c. newspapers, Antiqua print and typescripts (E5 replacement)

- **Borrow `NewsEye / READ OCR training dataset from Austrian Newspapers (19th
  C.)` (`10.5281/zenodo.3387369`, CC BY 4.0; OCR-D Level 2 revised edition at
  `UB-Mannheim/AustrianNewspapers`, primarily 1864–1911) alongside
  `Reichsanzeiger-GT` and Berlin Europeana Newspapers (`10.5281/zenodo.2583866`,
  CC0) as an intake-ready `E5` mixed Fraktur–Antiqua newspaper lead.** As with
  NewsEye French, flag CHURRO-DS overlap and exclude CHURRO-3B and
  NewsEye-trained specialist models from independent scoring (Check 2).
  [NewsEye Austrian Newspapers, DOI 10.5281/zenodo.3387369](https://doi.org/10.5281/zenodo.3387369) ·
  [UB-Mannheim/AustrianNewspapers](https://github.com/UB-Mannheim/AustrianNewspapers)
- **Hold `OCR-D/gt_structure_text` (CC BY-SA 4.0, DTA-derived historical prints
  adhering to OCR-D Level 2 long-`ſ` and hyphenation rules) and skip
  `GT4HistOCR` (`10.5281/zenodo.1344132`, CC BY 4.0) for full-page `E5`
  intake.** `GT4HistOCR` distributes line-image crops (15th–19th c., primarily
  Fraktur and Early Modern Latin) rather than full pages and is ubiquitous in
  open OCR training pools; `OCR-D/gt_structure_text` centers on 1500–1835
  prints (overlapping `L8`'s early Fraktur era) rather than 19th–20th c.
  Antiqua or typescripts. **A 20th-century German Antiqua book/periodical or
  typescript full-page human-verified draw remains an open gap for `E5`.**
  [OCR-D/gt_structure_text](https://github.com/OCR-D/gt_structure_text) ·
  [GT4HistOCR, DOI 10.5281/zenodo.1344132](https://doi.org/10.5281/zenodo.1344132)

### WildHandBench

Rechecked on 2026-12-16 (`arXiv:2608.22959`, Hugging Face Papers `2608.22959`,
GitHub): paper metadata and PDE metric references are tracked, but there is
still no public dataset release with paired page images and human-verified
reference annotations. Keep on watch.
[Paper](https://arxiv.org/abs/2608.22959)

This pass searched public documentation directly with no subagents. It froze
zero pages and used no Colab compute, no Mac heavy lock, no OCR model calls
and $0 API spend.

## December 16, 2026 · Hebrew-script print and handwriting (E9), Arabic print (E6) and Latin American press (L13)

This pass covered three replacement slots that earlier passes had barely
touched: **Hebrew and Yiddish 19th–20th c. print, newspapers and modern
cursive (`E9`)**, **19th–20th c. printed Arabic books and newspapers (`E6`)**
and **19th–20th c. Latin American press (`L13`)**. It also read one new
cross-dataset Arabic study and rechecked WildHandBench. Each candidate was
screened against the Pre-Freeze Gate: non-canonical exposure (Check 1),
upstream training overlap (Check 2), duplicate works (Check 3) and
independently published, human-verified full-page truth with at least 20
pages (Check 5). No source in this pass is ready for intake.

### Hebrew and Yiddish (E9)

- **Hold the Jochre 3 Yiddish OCR corpus as noncommercial (NC) and borrow
  its diacritics split.** It holds 658 full pages (554 train, 104 test) of
  printed Yiddish books from the Yiddish Book Center library, mostly
  1880–1960, annotated in ALTO 4 down to the glyph. Jochre 2 made the first
  draft. A three-person team then corrected each page, with one person
  annotating and a second reviewing. That passes Check 5: the text is human
  work, and no LLM wrote it. The paper licenses the corpus as Creative Commons
  BY-NC-SA without a version number. It does not say whether the GitLab
  repository includes the scans. Like MAKHZAN, the source is held rather than
  frozen. Before any local draw, confirm that the scans ship with the corpus
  and what the YBC terms allow, and keep Jochre 3 out of independent scoring
  (Check 2). The figure to borrow now: agreement between annotators was
  α = 0.977 with every diacritic counted and 0.992 with YIVO diacritics only.
  Yiddish scores should therefore be reported both ways, since about
  two-thirds of the disagreement comes from pointing alone. The corpus has no
  newspapers and no handwriting, so the press and cursive parts of `E9` stay
  open.
  [Paper (`arXiv:2501.08442`)](https://arxiv.org/abs/2501.08442) ·
  [Corpus repository](https://gitlab.com/jochre/corpora/jochre-yiddish-corpus)
- **Borrow the BGU Pinkas dataset as a lead for early-modern Hebrew cursive,
  labelled by era rather than as `E9`.** It has 30 pages of handwritten
  community records, c. 1500–1800, with JPG scans and human PAGE-XML at the
  word, line and page level (Zenodo `3569694`, CC BY 4.0). That clears the
  20-page floor, but only barely. The facts come second-hand from a HeOCR
  planning issue. Before a freeze, read the Zenodo record itself and confirm
  that the dataset pages are halves of NLI Ms. Heb. 4°662 canvases with public
  domain terms. Use the original PAGE-XML only: the `cyttic/pinkas-hebrew-lines`
  derivative changes both the geometry and the text. Hebrew HTR models trained
  on Pinkas since ICDAR 2019 count as exposed (Check 2).
  [Zenodo 3569694](https://doi.org/10.5281/zenodo.3569694) ·
  [HeOCR source note](https://github.com/HeOCR/hocrgen/issues/105)
- **Skip YidTakNL for `E9`. Record its Transkribus model as an exclusion for
  `E11`.** YidTakNL is the frozen `E11` source (1737 Amsterdam Vaybertaytsh,
  figshare `10.6084/m9.figshare.25422844`), so it is not a new draw. The
  `Vaybertaytsh.YidTakNL` Transkribus model was trained on this release. If
  that model or any fine-tune of it is ever scored on `E11`, the comparison is
  not independent.
- **Hold HASH (`HeOCR/hash`) as a selection pool only.** HASH is an image
  corpus of handwritten Hebrew-script notes, letters and drafts from the 18th
  century onward, with Yiddish in round script included. The repository is
  CC0 and every scan has its own rights label (for example, 229 carry NLI
  public-domain free use). Its README disagrees with itself about size: one
  place gives 198 scans and another 426. It does not say how many entries
  have transcriptions. The HeOCR project's planning is written by an agent, so
  each transcription must be traced to a named human or an independent
  edition. Any agent-authored text fails the zero-tolerance truth rule.
  [HASH repository](https://github.com/HeOCR/hash)
- **The DYBBUK Yiddish handwriting model has not been checked.** The In Geveb
  article returned HTTP 403, and nothing else read shows that its training
  truth is published.

### Printed Arabic (E6)

- **Borrow the findings of the Arabic cross-dataset study
  (`arXiv:2608.22366`, August 23, 2026; Farazi, Alam, Mubarak et al.).** It
  keeps eight datasets separate (more than 7,700 samples) and compares
  Tesseract, Qwen2.5-VL-7B, Fanar and QARI. Its main finding is that no
  single route wins everywhere:
  - Feeding Tesseract's output to a vision model as a draft helps on aged and
    clean print, but it hurts on Maghribi script and modern handwriting,
    where that draft misleads the model. The authors call this the
    "OCR-prior recoverability principle". On Muharaf, character error rate
    (CER) fell from 69.2% to 60.6%. Figures for the unpublished QNL aged-print
    set (33.1% to 15.5%) come only from a machine summary and are unverified.
  - Vision models pay a large diacritics penalty because they write tashkeel
    that Tesseract usually leaves out. Score `E6` with and without diacritics.
  - Binarisation, denoising and contrast enhancement made results worse.
  - Greedy decoding fell into repetition loops on about 28% of one set's
    pages. Count loops as their own failure, alongside hallucination.

  Its only aged-print source is QNL Books: 199 pages from 100 books, each
  transcribed verbatim by a trained linguist. That set is in-house and
  unpublished, so it cannot become a draw.
  [Paper](https://arxiv.org/abs/2608.22366)
- **Skip OpenITI `OCR_GS_Data` for full-page `E6`.** It provides
  human-checked line crops from printed editions of classical works, licensed
  CC BY-NC-SA 4.0, and the edition dates are not given. OpenITI's Kraken
  models train on it, so treat those models as exposed if a page from one of
  its editions is ever drawn.
  [Repository](https://github.com/OpenITI/OCR_GS_Data)
- **Skip the Arabic OCR-to-NLP pipeline (Zenodo `23626024`, CC BY 4.0 for
  transcriptions).** Its author checked each line by hand. The record covers
  about six pages of a c. 1900 Aleppo print and two modern pages, below the
  20-page floor, and it omits the print images. The c. 1900 Aleppo print it
  cites is held by QNL (QNL:00018580) and could be a selection pool for a
  future draw with a published edition.
  [Zenodo 23626024](https://zenodo.org/records/23626024)
- **Openly licensed, human-verified full-page truth for 19th–20th c. Arabic
  print or newspapers is still missing from `E6`.** No such source turned up
  on Zenodo, Hugging Face or in the HTR-United catalogue. MAKHZAN's print
  pages remain held as NC.

### Latin American press (L13)

- **Skip Historical Ink (`Flaglab/latam-xix`, MIT) as truth. Borrow its
  overcorrection count.** The release covers 197 titles, 1806–1899, from
  23,522 scanned pages (about half from Mexico, then Argentina, Colombia,
  Peru and Chile). It contains text only: Azure OCR, then GPT-4o-mini
  correction. It has no page images and no human-verified subset, so it
  fails Check 5. The useful number: of 830,951 edits the LLM proposed, the
  authors' own rules classed 77.96% as hallucinations and only 12.33% as
  OCR fixes. That supports scoring overcorrection separately (see "Diagnose
  reading order and overcorrection" above). Its title list can guide which
  papers to draw, but the pages themselves must come with an independent,
  human-verified transcription.
  [Paper (`arXiv:2407.12838`)](https://arxiv.org/abs/2407.12838) ·
  [Dataset](https://huggingface.co/datasets/Flaglab/latam-xix)
- **`L13` stays open.** This pass found no Spanish, Portuguese, French or
  Haitian Creole Latin American newspaper source with paired public scans
  and independent human page truth.

### WildHandBench

Rechecked on 2026-12-16 (`arXiv:2608.22959`, 500 documents): there is still
no public dataset release with paired page images and human-verified
reference annotations. Keep on watch.
[Paper](https://arxiv.org/abs/2608.22959)

Three web-reading subagents fetched and summarized the source pages for this
pass. Facts marked as second-hand or from a machine summary have not been
verified against the primary page. No pages were frozen. The pass used no
Colab compute, no Mac heavy lock, no OCR model calls and $0 in API spend.

## December 16, 2026 · Celtic and Baltic Europe, Romanian, Maltese and Hungarian; Odia, Assamese, Tamil and Bengali

This pass covered languages that no earlier pass had searched: **Irish,
Scottish Gaelic, Welsh and Breton**; **Lithuanian, Latvian and Estonian**
(the Baltic half of `L15`, whose frozen pages are Danish); **Romanian,
Albanian, Maltese and Hungarian**; and **Odia, Assamese, Tamil and Bengali**,
which the `E16+`/`L17+` rotation names among unrepresented scripts. It also
rechecked WildHandBench and looked for December 2026 dataset papers. Each
candidate was screened against the Pre-Freeze Gate: non-canonical exposure
(Check 1), upstream training overlap (Check 2), duplicate works (Check 3) and
independently published, human-verified full-page truth with at least 20
pages (Check 5). No source in this pass is ready for a freeze without a
further check.

### Irish, Welsh and the other Celtic languages

- **Borrow *An Gaodhal* (Brooklyn, 1881–1898, Irish and English in Cló
  Gaelach and roman type) as the first lead for a bilingual Irish stratum.**
  Read on the data paper: 2,290 full newspaper pages in ALTO XML, corrected
  "via single-person review by a native Irish speaker able to read Cló
  Gaelach script". No second reviewer is named, so the truth is human but
  only single-checked. Text is CC BY-SA 4.0; the images, from University of
  Galway Digital Collections, are CC BY-NC 4.0, so they can be scored locally
  but not redistributed. Two public Transkribus models (#61350 Irish and
  #501397 bilingual) were trained on 2,067 pages, with 229 held out for
  validation. Draw only from those 229 pages, after confirming the split
  manifest in the repository, and treat both Transkribus models as exposed
  (Check 2). The method to borrow: lenited consonants (ḃ, ċ, ḋ …) stay as
  dotted Unicode, not normalised to *bh*, *ch*, *dh*, so dotted letters
  should be scored separately from base letters. The paper's language split
  (about 381 mostly Irish, 896 mostly English and 1,019 mixed pages) comes
  from a search summary and is unverified; it would support reporting mixed
  pages as their own cell.
  [Data paper (JOHD)](https://openhumanitiesdata.metajnl.com/articles/10.5334/johd.621) ·
  [Repository](https://doi.org/10.58153/7s7n3-58a49)
- **Hold the Dúchas Schools' Collection (1930s Irish and English
  schoolchildren's handwriting).** Volunteers have transcribed more than
  450,000 pages under CC BY-NC 4.0, with an XML API (second-hand). A search
  summary says some volumes were pre-transcribed with the National Folklore
  Collection's own HTR, so a volunteer page may be a corrected model draft.
  Before any draw, find volumes transcribed from scratch and confirm bulk
  terms.
- **Skip `openai/welsh-texts` as truth.** Its 2,909 rows (1552–1907 Welsh
  books and letters, CC BY-SA 4.0) were transcribed by GPT-4o, which fails
  the zero-tolerance truth rule. No open human page truth turned up for
  Welsh newspapers, Scottish Gaelic or Breton.

### Baltic languages (L15)

- **Hold the Latvian Fraktur books repository
  (`just-a-book-archivist/latvian-fraktur-books`).** Eight books by Skalbe
  (1911–12) in the old orthography, one diplomatic text file per page with
  original line breaks; scans from the Internet Archive and the National
  Library of Latvia; text CC BY-SA 4.0. A Tesseract `frak2021` draft was
  proofread twice by humans, word by word against cut-outs and then line by
  line. The maintainer is anonymous and the page count is not stated. Before
  a draw, read the commit history for the proofreaders and count the pages.
  Its anomaly log (`anmerkungen.tsv`) is a pattern worth copying for
  diplomatic truth.
  [Repository](https://github.com/just-a-book-archivist/latvian-fraktur-books)
- **Hold the Estonian DIGAR crowdsourced corrections (Zenodo 13325713,
  CC BY 4.0, National Library of Estonia).** The release is a 12 MB table of
  article-level corrections by anonymous registered users. No page images
  or page alignment were seen, and one search summary mentions an LLM in a
  related use. Check page alignment and LLM involvement before it counts as
  truth. [Zenodo 13325713](https://zenodo.org/records/13325713)
- **Skip ArchXAI (Estonian, Latvian and Russian handwriting, late 19th and
  early 20th c.) for now.** Archive staff transcribed more than 13,000
  images, but only the HTR models are published. Record those models as
  exposed to Baltic archival hands (Check 2).
- **Lithuanian stays open.** No dataset turned up, and the Lithuanian
  Wikisource quality category could not be read through the API.

### Romanian, Maltese, Hungarian and Albanian

- **Hold the 19th-century Romanian Transitional Script set (Kaggle
  `mariuspenteliuc/rts-ocr`).** A search summary gives 156 pages, 1833–1864,
  from the university libraries of Timișoara, Iași and Cluj, packaged as
  Tesseract line files. The Kaggle page did not render, so the license, the
  transcriber and whether full pages are included are unconfirmed. Two
  Transkribus models with "Romanian Transitional Script" in their names
  probably trained on it.
- **Hold Miktub (Maltese manuscripts, LT4HALA 2026).** 35 pages transcribed
  by specialists, best CER 4.68% (VAN). The paper says the data will be
  released on acceptance; no repository was found.
  [Paper](https://aclanthology.org/2026.lt4hala-1.39/)
- **Skip Hungarian for now.** The Transkribus 19th–20th c. Hungarian
  handwriting model (1,265 training pages from the József Kiss
  correspondence, Petőfi Literary Museum) publishes no truth, so it is only
  an exposure note. Zenodo 18277764 is synthetic. No open Hungarian print
  truth turned up.
- **Albanian stays open.** Nothing was found.

### Odia, Assamese, Tamil and Bengali

- **Borrow the ORB-Indic recipe; hold the dataset.** `arXiv:2511.04161`
  (November 2025) builds about 30 full pages per language for 11 Indic
  languages, Bengali, Tamil, Odia and Assamese included, from Wikisource
  level-4 (validated) pages, cleaned by hand. No dataset link was found, and
  page dates are not given. The recipe matches the one this survey already
  uses for Cyrillic and Igbo Wikisource.
  [Paper](https://arxiv.org/abs/2511.04161)
- **Tamil, Bengali and Assamese Wikisource are leads, pending a per-book
  date filter.** Category sizes read through the MediaWiki API by a
  subagent, and not rechecked here, give roughly 80,900 validated Tamil
  pages, 14,200 Bengali and 45,200 Assamese. The Odia count found (1,116)
  may be the proofread rather than the validated category. Before a draw:
  list Index pages of pre-1930 books, keep level-4 pages only, check each
  scan's Commons terms, screen out scripture and canonical literature
  (Check 1), and remember that every large model has read Wikisource text.
  A volunteer may also have started from OCR, so a page's history should
  show human edits.
- **Skip THPLMD (Tamil palm-leaf, Mendeley `xz9rx5wfc5.1`, CC BY 4.0).** Its
  262 leaves have binarisation truth only, no transcription.
- **Hold the CICT Tirukkural palm-leaf corpus** (1,329 verified line
  transcriptions, from a search summary). It is line-level, canonical
  literature (fails Check 1 for a main stratum) and of unknown terms.
- **Not checked:** Project Madurai, BanglaWriting, Bengali.AI and the
  IIIT-Hyderabad historical sets.

### December 2026 papers

- **Skip Tanggv Tumen for truth (`arXiv:2612.08137`, December 1).** One
  million Manchu word images (30,091 forms) from 15 Staatsbibliothek zu
  Berlin titles, CC BY 4.0. Labels come from unanimous agreement of three
  recognizers, audited at 99.2%, so they are model-made and fail the truth
  rule. Its source titles and recognizers are worth noting for the Manchu
  routing above, and any page from those 15 titles counts as exposed.
- `arXiv:2612.24718` (Sicilian Greek and Latin inscriptions, 27 models) names
  no dataset release. The arXiv search did not filter by date, so other
  December papers may have been missed.

### WildHandBench

Rechecked on 2026-12-16 (`arXiv:2608.22959`): the abstract page still links
no dataset, code or Hugging Face release. Keep on watch.

Two web-reading subagents fetched and summarized the source pages. The *An
Gaodhal* data paper and the Tanggv Tumen abstract were reread directly; other
facts marked as second-hand or from a search summary have not been verified
against the primary page. No pages were frozen. The pass used no Colab
compute, no Mac heavy lock, no OCR model calls and $0 in API spend.

## December 16, 2026 · The Himalaya and the Indo-Iranian borderlands; Volga and Caucasus Turkic; the Genizah; shorthand

This pass covered sources no earlier pass had searched: **Nepali, Newar
(Pracalit, Ranjana) and Sanskrit manuscripts**, with Dzongkha, Lepcha and
Santali; **Pashto, Sindhi, Kurdish and Balochi**; **Tatar, Azerbaijani,
Crimean Tatar, Bashkir and Kumyk** in their Arabic, Latin and Cyrillic
alphabets; **Judeo-Arabic and the Cairo Genizah**, with Judeo-Persian,
Samaritan and Mandaic; and **historical shorthand**. Candidates were
screened against the same Pre-Freeze Gate checks as the previous pass.
No source here is ready for a freeze.

### Nepal, Newar and Sanskrit

- **Skip O'Neill's Pracalit ground truth (Zenodo 6967421) as an independent
  source.** Read on the record: CC BY 4.0, 2022, 441 training and 242
  validation pages from four Nepalese manuscripts (Berlin Hitopadeśa 1561 and
  Vetālapañcaviṃśati 1675, Cambridge Avalokiteśvaraguṇakāraṇḍavyūha 18th c.,
  RAS Madhyamasvayaṃbhūpurāṇa c. 1800). O'Neill transcribed it, drawing on
  Felix Otter's unpublished materials and published editions. CHURRO-DS
  already has a `pracalit` collection: the earlier CHURRO overlap audit in
  the [extension ledger](../../execution-plans/items/W52.bench-lang-script-expand.md)
  found a training example `pracalit/MS B Vetala 6414-0182`, the Berlin
  Vetāla manuscript (Check 2). The Hitopadeśa is also a famous text
  (Check 1). It remains a useful specialist figure: the paper reports
  PyLaia validation CER of 0.1%, which reflects same-manuscript splits and
  not new hands. [Record](https://zenodo.org/records/6967421) ·
  [Paper](https://openhumanitiesdata.metajnl.com/articles/10.5334/johd.90)
- **Sanskrit Wikisource is a large lead with a canon problem.** Read through
  the MediaWiki API: the validated (level 4) category `वर्ग:पुष्टितम्` has
  **13,795** pages and the proofread (level 3) category `वर्ग:परिष्कृतम्`
  has 31,947; the category names were confirmed from the
  `proofreadpage_quality*_category` messages. Much of it is Vedic, epic and
  Puranic text, which fails Check 1. A draw would have to start from
  non-canonical printed books (commentaries, grammars, periodicals), keep
  only level-4 pages and check each scan's Commons terms.
- **Hold Heidelberg FID4SA ground truth** (heiDATA dataverse `FID4SA-GT`).
  The subagent's fetch was blocked by a bot filter. N6 already uses
  heiDATA Naval Kishore Press material, so any new FID4SA deposit needs the
  duplicate-work check (Check 3) against N6.
- **Skip nepOCR (ACL 2026, `arXiv:2512.17111`).** About 155 pages of old
  Nepali manuscripts, best CER 4.9% (second-hand), but the repository README
  marks the manuscript data "Restricted / Not Publicly Available".
- Nepali, Pashto, Sindhi and Sorani Kurdish Wikisource redirect to the
  multilingual portal, so there is no per-language validated category to
  count. Nothing page-level turned up for Dzongkha, Lepcha, Santali or
  Balochi; the Ranjana and Prachalit Newa character sets are skipped as
  character-level, and the LREC 2026 Nepal-script inscription paper could
  not be read.

### Kurdish, Pashto and Sindhi

- **Hold the old Sorani print lines (Yaseen and Hassani, `arXiv:2404.06101`,
  `KurdishBLARK/OCR4OldTextsInSorani`).** 1,233 manually transcribed line
  images from five pre-1950 publications (1936–1947, Zheen Center,
  Sulaymaniyah); Tesseract fine-tuning reached 0.755% CER. Line-level, not
  page-level, and the licence is unclear: the abstract says CC BY-NC-ND 4.0,
  while the subagent read CC BY-NC-SA 4.0 and "partially public" on the
  repository. Usable only as a line-crop specialist reference.
- **Check the KAI Lab Kurdish index before any Kurdish draw.** It lists 53
  datasets, some described as historical OCR ground truth, under licences from
  CC BY to CC BY-NC-ND. A claimed 15,000 transcribed Kurdish manuscript images
  came only from a search summary and is unverified.
  [Index](https://kailab.org/datasets/)
- **Skip** the Pashto PsOCR set (one million synthetic images), a 300-line
  Pashto "gold" set (tiny, line-level, terms unknown), the Sindhi printed-text
  database (font-rendered) and Vettedlance's South Asian pages (paid vendor
  data; its blind-typing claim is unverified).

### Volga and Caucasus Turkic

- **Hold Old-tatar-OCR (`Shamighoul/Old-tatar-OCR`).** Read on the
  repository: 45 pages from three books, 1915–1927, in İske imla and Yaña
  imla; Commons images (public domain); text from pinned Wikisource
  revisions, labelled "silver_proofread" after a machine pre-annotation →
  human correction cycle. That cycle needs checking before the text counts
  as independent human truth, and 45 pages split over two orthographies may
  leave one below the 20-page minimum. Its early results are incomplete.
  The pinned-revision recipe is a lead for a Tatar Arabic-script stratum,
  drawn from the same Wikisource books but checked page by page for
  validated status.
- **Skip** the Tatar Yanalif Tesseract model's training data (8,184
  pseudo-labelled lines) and AzOCR-V2 (modern Latin Azerbaijani). Azerbaijani
  Wikisource carries 1920s Arabic- and Latin-script periodicals such as
  *Molla Nəsrəddin* (second-hand); its validated pages were not counted.
  Nothing turned up for Bashkir or Kumyk, and only modern text for Crimean
  Tatar.

### Judeo-Arabic, the Genizah and related scripts

- **Skip the MiDRASH Cairo Geniza transcriptions (Zenodo 17734473, CC BY
  4.0) as truth.** About 400,000 fragments read by kraken, which the record
  calls "very preliminary and imperfect". Record the MiDRASH Geniza HTR
  model (CC BY-NC-SA 4.0) as exposed to Genizah hands (Check 2); its
  scholar-made training transcriptions are not released, and a paper is in
  preparation. Watch for that release.
- **Hold the Princeton Geniza Project** (about 28,000 scholar-written
  entries; second-hand). It is mostly document-level metadata. Its
  *Cultural Analytics* dataset paper is where to check licence and image
  alignment. Tikkoun Sofrim's crowd-corrected Hebrew manuscript text has no
  release that was found.
- No open Judeo-Persian, Samaritan or Mandaic page truth turned up.

### Shorthand

- **Note LION (Melin shorthand, Astrid Lindgren's manuscripts;
  `arXiv:2308.07799`, *IJDAR* 2024)** as the only shorthand HTR benchmark
  found. It is line-level; trained recognizers reach 24.5–26% CER at best
  (29.81% baseline). Licence, size and transcriber were not confirmed.
  No published VLM evaluation on Gabelsberger, Pitman or Gregg turned up,
  so shorthand stays out of the intake routing until one exists. Gregg-1916
  is word images only.

### WildHandBench

Rechecked on 2026-12-16 (`arXiv:2608.22959`, v1 of August 24): the abstract
page links no code, dataset, Hugging Face or project page. A subagent's
reading of the paper found no release commitment, a model pre-annotation
step corrected by two humans, and only 17 historical-archive samples among
500 documents. Keep on watch.

Two web-reading subagents fetched and summarized the source pages. The
Pracalit Zenodo record, the Old-tatar-OCR repository, the Sanskrit
Wikisource category counts, the Kurdish abstract and the WildHandBench
abstract were reread directly; the CHURRO overlap comes from this
repository's own audit. Other facts marked second-hand have not been
verified against the primary page. No pages were frozen. The pass used no
Colab compute, no Mac heavy lock, no OCR model calls and $0 in API spend.

## December 18, 2026 · Daily watch: WildHandBench, OmniDocBench, socOCRbench

A short watch pass. No new intake-ready source; nothing here changes the
extension ledger.

- **WildHandBench: still no download.** The arXiv paper (`2608.22959`, v1)
  states CC BY 4.0, PNG page images and Markdown, HTML-table and LaTeX
  references, but gives no repository or Hugging Face link, and a web search
  for one found none. Keep watching; do not treat the stated licence as a
  release. Corpus is 94% Chinese and English, so it would feed only the
  handwriting/table rows, not a new stratum.
- **OmniDocBench** added Lingee-OCR (SoMark OXR-1.0) to its leaderboard on
  17 December. A modern-document parsing board, so it informs reader
  choice only. No size or open-weight status was read, so it is not fed to
  `W46.eval-new-models`.
- **socOCRbench v3** (about 280 pages, five regions, three periods, over 100
  models, top NES 0.636 for Gemini 3.1 Pro) remains a private benchmark with
  no stated ground-truth method. Skip as a data source. Its NES, chrF and
  TEDS triple is already in our metric set.
- **Historical-OCR evaluation survey (`arXiv:2603.25761`)** re-read: its
  case for layout-aware metrics beyond CER/WER matches the COTe/CEV decision
  already recorded. Nothing new to borrow.
- **BullingerDB** (ICDAR 2026): the Springer page returned 403; the writer
  splits were already borrowed in an earlier pass.

## December 19, 2026 · Daily watch: WildHandBench, OXR-1.0 specs, postwar Japanese Zenodo, UKTR Khmer, Editio-Bench

A concise daily watch pass focused on newly surfaced Southeast Asian / East Asian
datasets, open-weight OmniDocBench leaders, and the WildHandBench release watch.
All external details below come from search summaries (no direct HTTP fetch in
this session). No pages were frozen; $0 API spend, no Colab or heavy-lock use.

- **WildHandBench (`arXiv:2608.22959`): still no public download.** Search
  across GitHub and Hugging Face found only the arXiv paper, Hugging Face Papers
  mirror, and aggregator listings pointing at `PaddlePaddle/PaddleOCR` — no
  released dataset archive with paired page images and human-verified
  annotations. Keep on watch.
- **Lingee-OCR / SoMark `OXR-1.0` specs clarified (already tracked).** Resolves
  the open size/weights question from the December 18 note: Hugging Face
  [`SoMarkAI/OXR-1.0`](https://huggingface.co/SoMarkAI/OXR-1.0) is **1.3B**
  parameters (SigLIP2-NaViT encoder + Qwen3-0.6B decoder), open-weight under
  Apache-2.0 with additional commercial-revenue terms (already noted in
  [`model-sweep-20261128.md`](bench-corpus/model-sweep-20261128.md) as 3.07 GB,
  modified Apache terms, custom runtime). Sibling OmniDocBench open-weight
  leaders **TeleOCR** (`XingChen-AGI/TeleOCR`, ~1.2–1.4B, Apache-2.0),
  **OvisOCR2** (`ATH-MaaS/OvisOCR2`, ~0.85B on Qwen3.5-0.8B, Apache-2.0), and
  **PaddleOCR-VL-1.6** (`PaddlePaddle/PaddleOCR-VL-1.6`, ~0.9B, Apache-2.0) are
  all already logged in repo benchmark notes; no new `W46.eval-new-models` entry
  needed.
- **Lead — *Postwar Japanese Social Movement Documents: OCR/HTR and Lexical
  Retrieval Evaluation Dataset* (Zenodo, JINMONCOM).** Paired upstream reference
  transcriptions (`10.5281/zenodo.21798820`, v1.1.0), trained OCR/HTR models
  (`10.5281/zenodo.23291038`), page-level outputs, and retrieval queries on
  postwar Japanese pamphlets, periodicals, and activist archives. **Hold** pending
  direct Zenodo verification of exact licence, page counts, image availability,
  and CHURRO-DS check — potential future Japanese postwar print/mimeograph
  stratum.
- **Skip UKTR (*Towards Universal Khmer Text Recognition*, `arXiv:2603.00702`).**
  Multi-modality Khmer benchmark (handwritten, printed, scene), but the paper is
  CC BY-NC-ND 4.0 and the dataset repository is gated ("in review"). Revisit
  only if an open-licence public release lands.
- **Skip BHDD (Burmese Handwritten Digit Dataset, 2026)** — 87,561 isolated
  digit images (MNIST-style), not page-level historical text.
- **Skip Inksight benchmark (`inksight-app.com`)** as a new data source — its
  205-page board reuses public sets already tracked in this survey (`RASAM`,
  `Pinkas`, `EPARCHOS`) alongside internal pages.
- **Already covered / no change:** `HIPE-OCRepair-2026` (`arXiv:2607.08143`),
  `RUKOPYS` Ukrainian HTR (CC BY 4.0), and `MiDRASH` Cairo Geniza Zenodo
  deposits (`17734473`, `18732245`) are already documented in earlier passes.
- **Editio-Bench v2.1** (`hcommons.org`): December 2026 posts report adding
  Meta's `muse-ember-1.1` to the Codex Marchalianus leaderboard; no new task
  schema or benchmark version (v2.2/v3) observed. (`paleobench.com` in search
  results is an unrelated legacy-Unix benchmark, not `d-flood.github.io/paleo-bench/`.)
