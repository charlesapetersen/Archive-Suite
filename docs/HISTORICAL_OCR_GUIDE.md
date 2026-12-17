# Reading Historical Sources with AI: A Practical Guide for Historians

*A plain-language introduction to how Archive Processor reads historical scans, what still goes wrong, and how to pick the right reader for your collection.*

> **Last updated December 16, 2026.** Published studies document recurring errors in historical OCR. Use the dated ArchiveOCRBench results below to see how specific readers performed on archival material closer to yours.

For full benchmark tables and citations behind the numbers below, see [ArchiveOCRBench](../ArchiveOCRBench/README.md) and the [External Historical OCR Benchmark Survey](../ArchiveProcessor/segbench-results/external-benchmark-survey.md). Character similarity (NES) compares characters in sequence. Word F1 measures word overlap without accounting for order.

---

## Why historical pages behave differently from modern PDFs

Older OCR tools (such as classic Tesseract or built-in OS text recognition) read one line or letter shape at a time. They are fast, free, and predictable on clean 20th-century print—but they break down on faded ink, bleed-through, multi-column newspapers, vertical scripts, and historical handwriting.

Modern **Vision-Language Models (VLMs)**—both the local models Archive Processor can run on your Mac (`Qwen3.5 9B`, `LightOnOCR-3 4B`) and cloud models (`Gemini`, `Claude`, `GPT`)—look at the whole page image and use language knowledge to decipher damaged print and cursive handwriting. That makes them dramatically better on hard archival sources, **but it also introduces a new family of errors** that historians need to recognize.

---

## Six failure modes every historian should watch for

### 1. Silent modernization and "Prior-Driven Errors"
Because AI models are trained to produce fluent text, they often **guess what a word "should" be** instead of transcribing what is actually on the page.
- **Evidence:** On real-world handwriting (including historical archives), **WildHandBench** (`arXiv:2608.22959`, Aug 2026, testing mid-2026 models led by Gemini 3.1 Pro) found that **63% to 91% of AI model errors** were *Prior-Driven Errors*—fluent guesses driven by language expectations—compared with **49%** for human transcribers, even when the best tested model's overall score (71.9%) looked close to the human baseline (77.1%). Newer frontier models reduce total errors, but the tendency to guess fluent words on ambiguous ink remains a core structural risk to check for.
- **What it looks like in your sources:** Archaic spellings (`publick` → `public`, long `ſ` → `s`), unfamiliar surnames, place names, or non-standard punctuation get quietly "fixed" into modern English, French, or German. As practitioner studies (*Reading the Archive by Machine*, 2026; Mark Humphries' *Generative History*) show, a page can look clean and grammatical while hiding subtle orthographic changes.
- **What to do:** Never treat a smooth transcription of a pre-1850 document or a handwritten letter as a diplomatic edition without spot-checking proper nouns, dates, and archaic spellings against the scan in Archive Reader.

### 2. Fluent hallucination and repetition loops on blank or damaged pages
When a page has heavy water damage, faint pencil, bleed-through, dense multi-column layouts, or an unfamiliar script, a VLM can invent plausible-sounding sentences, repeat the same phrase, or run out of room before finishing. A reply that reaches the output limit may contain partial text.
- **Evidence:**
  - Both **ArchiveOCRBench** and the **FineBooks BHL OCR Leaderboard** (2,165 pages of 18th–19th-century books, 2026) track empty/capped replies and repetition loops separately from character accuracy because a single looping page can silently corrupt a document.
  - Across **910 active extension pages in 24 draws** scored on Mac-local **PaddleOCR-VL 1.6 (MLX)** ([December 16, 2026 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-paddle-cached-mlx.md)), the model provided usable text on **667/910** pages. The remaining **243** replies reached the output cap and scored zero, including every page in the draws of multi-column Indonesian newspapers (`E16`, 40/40 capped) and 1692–1720 Danish parish registers (`L15`, 40/40), and most pages in the draws for Ge’ez (`N14`, 37/40), Aksara Jawa (`N25`, 33/40), and Hausa Ajami (`N15`, 28/40). On rebuilt print batches, the same local checkpoint hit the output cap on 30/35 Hebrew pages (`E9`, [Batch 2](../ArchiveProcessor/segbench-results/bench-corpus/ext-clean-print-b2.md)), 18/37 Persian pages (`N8`), and 23/40 Korean pages (`N9`, [Batch 3](../ArchiveProcessor/segbench-results/bench-corpus/ext-clean-print-b3.md)).
  - In the 12-page difficult local pilot ([Indra & compact BHL comparison, December 16, 2026](../ArchiveProcessor/segbench-results/indra-bhl-compact-20261216.md)), **OvisOCR2 4-bit (MLX)** averaged **86.83% character similarity** on its 10 usable replies. The mean across all 12 attempts was **72.36%** after two handwriting pages that triggered the repetition stop scored zero.
- **What to do:** Check **completion rate** (the share of pages that returned usable text) alongside accuracy on a small pilot. Pay attention to Archive Processor's **read-poorly flags** and inspect pages with very short, suspiciously repetitive, or unusually uniform text.

### 3. Multi-column reading order and newspaper splits
Historical newspapers, encyclopedias, and pamphlets rarely flow in a single column. A model may read every word accurately yet scramble which paragraph belongs to which article, drop marginalia, or merge running headers and footers into body text.
- **Evidence:** **ArchiveOCRBench** (L9 microfilm newspapers), **OmniDocBench v1.6**, and Allen AI's **olmOCR-bench** (7,000+ deterministic layout checks on old scans) all show that **text accuracy and reading order are separate problems**—a model can have low character error while still mis-ordering columns.
- On 40 Indonesian newspaper pages from 1960–1965, GPT-6.2 Sol Low recovered article text with **86.38% word F1**. Its **35.60% sequence similarity** also reflects the order of articles in the published reference. Check article order on the scans when it matters to your research. [ArchiveOCRBench E16, December 14, 2026](../ArchiveProcessor/segbench-results/bench-corpus/ext-e16-gpt-6.2-sol.md).
- On 40 isiXhosa newspaper pages from Qonce (1884–1885), Apple Vision returned text on every page and averaged **8.80% exact-word F1**. The saved Sol readings averaged **57.74%**. For this newspaper, use the scans to check names and terms before relying on OCR search. [ArchiveOCRBench L17, December 16, 2026](../ArchiveProcessor/segbench-results/bench-corpus/ext-l17-apple-vision-20261216.md).
- **What to do:** For multi-column newspapers and clippings, use Archive Processor's newspaper layout mode or inspect the first few pages in Archive Reader's side-by-side scan/text view before running a whole reel.

### 4. Vertical scripts and lower-resource non-Latin scripts
Built-in Mac OCR and many general models are strongest on horizontal Latin-alphabet text and modern high-resource print. Accuracy drops sharply on vertical layouts and scripts with less training data.
- **Evidence:**
  - On **ArchiveOCRBench E13**, GPT-6.2 Sol Low scored **53.06% NES** on 40 openings of a handwritten Japanese earthquake chronicle, with text on every opening and passages marked illegible on 30. For similar kuzushiji, include both prose and tables in a pilot. Check whether damage counts stay with the correct districts when you read the OCR output. [December 14, 2026 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-e13-gpt-6.2-sol.md).
  - For **Aksara Jawa** print, check whether a reader returns Javanese letters in the pilot. GPT-6.2 Sol Low scored **5.89% NES** on 40 pages from 1922 and 1927 in **ArchiveOCRBench N25**. It returned text on all 40 scans, marked material illegible on every scan and produced Javanese letters on seven. No local reader measured so far reads the script either: Apple Vision (automatic language) rendered the pages in Thai letters and scored **2.20% NES**. Saved PaddleOCR-VL 1.6 on Mac returned text on only 7 pages (0.30%). [December 14, 2026 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n25-gpt-6.2-sol.md) · [Apple Vision on N25](../ArchiveProcessor/segbench-results/bench-corpus/ext-n25-apple-vision-20261216.md).
  - On 40 Ge’ez folio sides from a single manuscript copied in Gondar in 1837–1839, GPT-6.2 Sol Low scored **70.72% NES** and **67.75% word F1**. The model returned Ethiopic letters on 40/40 sides. Gemini 4 Hydrogen Low scored **72.28% NES** and **71.78% word F1** on the same scans, with parseable text on 39/40. [ArchiveOCRBench N14 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n14-gpt-6.2-sol.md) · [Wave 9 comparison](../ArchiveProcessor/segbench-results/bench-corpus/ext-wave9-hydrogen-20261214.md).
  - On 40 pages of Gujarati book print from 1923 and 1929, GPT-6.2 Sol Low returned body text on every page and scored **98.06% NES** and **95.10% word F1**. The draw covered two editions by Mahadevbhai Desai and omitted running heads and folios from its references. Gemini 4 Hydrogen Low scored **98.59% NES** and **96.84% word F1** on the same scans, with parseable text on 40/40. No local reader measured so far reads Gujarati script: Apple Vision (automatic language) rendered every page in Devanagari letter shapes and scored **26.43% NES / 0.08% word F1**, close to PaddleOCR-VL 1.6 on Mac (23.33%) and CHURRO-3B on Colab (26.21%). Use a cloud reader for Gujarati print. [ArchiveOCRBench N22 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n22-gpt-6.2-sol.md) · [Wave 9 comparison](../ArchiveProcessor/segbench-results/bench-corpus/ext-wave9-hydrogen-20261214.md) · [Apple Vision on N22](../ArchiveProcessor/segbench-results/bench-corpus/ext-n22-apple-vision-20261216.md).
  - On five **rebuilt non-Latin print draws**, **GPT-6.2 Sol Low** returned text on every page. It scored **87.28% NES** on Persian (`N8`, 37/37), **73.64% NES and 91.91% word F1** on Korean (`N9`, 40/40), **90.09% NES** on Armenian (`N16`, 40/40), **63.90% NES / 77.58% word F1** on Tamil–English (`N20`, 36/36), and **95.80% NES** on Thai (`N23`, 37/37). Thai word F1 was 43.04%. The scorer uses spaces to distinguish words, so Thai spacing can strongly affect this score. Check reading order when a reader recovers many words but scores poorly on character similarity, as it did on the Korean pages. [First print batch](../ArchiveProcessor/segbench-results/bench-corpus/ext-clean-print.md) · [Third print batch](../ArchiveProcessor/segbench-results/bench-corpus/ext-clean-print-b3.md)
  - **Local results varied by source.** Mac-local **PaddleOCR-VL 1.6 (MLX)** scored **90.04% NES** on Arabic print (`E6`), **91.40%** on Russian Cyrillic print (`E7`), **88.08%** on polytonic Greek print (`E8`), and **87.80%** on vertical Japanese dispatches printed in Paris (`E18`). Apple Vision did not read those vertical columns: **0.56% NES** with automatic language and **0.54%** with Japanese chosen ([December 16, 2026 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-e18-apple-vision-20261216.md)). It scored **32.94%** on the handwritten Japanese chronicle (`E13`), **30.01%** on handwritten Wiradjuri vocabulary (`L34`), and **15.03%** on the Wolof Ajami manuscripts and printed speeches (`N48`). [Cached Mac results](../ArchiveProcessor/segbench-results/bench-corpus/ext-paddle-cached-mlx.md) · [Second print batch](../ArchiveProcessor/segbench-results/bench-corpus/ext-clean-print-b2.md)
  - On the same 40 Wolof Ajami pages from Touba (`N48`), **Apple Vision** returned Arabic-script letters on every page but scored **29.50% NES** and **1.10% word F1**. Character similarity reached **35.39%** on the printed speeches and **26.97%** on the handwritten histories. Check word recovery on both media before relying on OCR for keyword search. [December 16, 2026 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n48-apple-vision-20261216.md)
  - On Colab L4, **LightOnOCR-3 4B** and **OvisOCR3** scored between **91.38% and 98.61% NES** across Arabic (`E6`), Russian (`E7`), and Polish (`L10`) print. LightOnOCR returned usable text on 29/30 Arabic pages. Both readers completed every Russian and Polish page, and OvisOCR3 completed all 30 Arabic pages. [Second print batch](../ArchiveProcessor/segbench-results/bench-corpus/ext-clean-print-b2.md)
  - On six harder extension strata on Colab L4 (`b1b-ch-20261216`, 237 pages), **CHURRO-3B** outperformed Mac-local Apple Vision and PaddleOCR-VL 1.6 on 1737 Western Yiddish Vaybertaytsh (`E11`, **53.90% NES** / 12.37% word F1 vs 1.12%–2.12% NES) and on handwritten Wiradjuri–English vocabulary (`L34`, **52.08% word F1**, 30.31% NES), and reached **77.16% NES** on non-capped Qajar Persian pages (`N8`, 42.27% word F1 overall). However, **47/237 pages (19.8%) hit the 8,192-token generation cap** and scored zero — concentrated in dense 1692–1720 Danish parish registers (`L15`, 25/40 capped, 22.78% NES overall vs 60.74% non-capped) and Qajar Persian (`N8`, 13/37 capped, 50.05% overall) — and it substituted Devanagari for Gujarati print (`N22`, 26.21% NES / 0.08% word F1) and standard Arabic for Touba Wolofal (`N48`, 20.97% NES / 0.94% word F1). [CHURRO-3B six-stratum card](../ArchiveProcessor/segbench-results/bench-corpus/ext-b1b-churro-3b-20261216.md)
  - On that same 40-leaf handwritten Wiradjuri–English vocabulary (`L34`), **Gemini 4 Hydrogen Low** (first cloud score on `L34`) returned parseable text on all 40/40 leaves and raised accuracy to **55.27% strict NES** and **75.46% word F1** — outperforming PaddleOCR-VL 1.6 on 40/40 leaves (+25.26 pp NES, +39.32 pp word F1) and beating CHURRO-3B (+23.38 pp word F1) and Apple Vision (+60.07 pp word F1). Remaining NES loss came largely from reading multi-column vocabulary tables column-wise rather than row-wise (e.g. folio `f156`: 82.49% word F1 vs 27.99% strict NES). Use a cloud reader for handwritten Indigenous-language vocabularies and verify row/gloss alignment. [Hydrogen L34 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-l34-hydrogen-20261217.md)
  - On 33 pages of 1688 handwritten colonial Spanish from Trinidad (`L33`, Archivo General de Indias; 9 prose letters and 24 register pages with marginal names and tallies), **Gemini 4 Hydrogen Low** (first cloud score on `L33`) returned text on all 33/33 pages and scored **79.71% strict NES** and **69.94% word F1** (**89.42% NES** on prose letters, **76.06% NES** on register pages — both lower bounds because the published reference expands colonial abbreviations). Paired leaf-for-leaf against Colab T4 open readers, Hydrogen beat Xiaomi-OCR-0 by **+8.48 pp NES** (28/33 pages) and **+28.34 pp word F1** (33/33 pages), and beat PaddleOCR-VL 1.6 by **+31.56 pp NES** and **+40.91 pp word F1** (33/33 pages; Paddle capped on 9/24 register pages). Use a cloud reader for early-modern Spanish manuscripts, and expect marginal-name/tally alignment checks on register sheets. [Hydrogen L33 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-l33-hydrogen-20261217.md)
  - On 21 pages of 1893 printed Dakota in historical Riggs orthography (`L26`, Santee Normal Training School, Nebraska; *Abraham Lincoln toni kin, qa Aesop tawoyake kin*), **Gemini 4 Hydrogen Low** (first measured reader on `L26`) returned text on all 21/21 pages and scored **99.17% strict NES** (median **99.65%**, 4/21 pages at 100.00%) and **98.78% word F1** (**0.83% CER**). Stripping combining marks changed mean NES by only **0.05 pp** (99.17% → 99.22%), showing reliable preservation of Riggs diacritics (`ś`, `ġ`, `ḣ`, `c̣`) on clean 19th-century Indigenous-language letterpress. [Hydrogen L26 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-l26-hydrogen-20261217.md)
  - On 23 pages of 1905 Meiji vertical Japanese book print (`N7`, Endō Ryūkichi’s *Kokkaron*), **Gemini 4 Hydrogen Low** (first cloud score on `N7`) returned text on all 23/23 pages and scored **95.22% strict NES** (median **95.30%**) and **98.67% word F1** (**4.96% CER**), beating Colab T4 **CHURRO-3B** (91.84% NES / 96.26% word F1) by **+3.38 pp strict NES** (22/23 pages) and **+2.41 pp word F1** (17/23 pages). Nearly all of the ~3.5 pp gap between strict NES and word F1 comes from vertical-column line breaks versus continuous unspaced Wikisource references (whitespace-stripped NES **98.66%** for Hydrogen, **95.54%** for CHURRO-3B), confirming strong kyūjitai kanji fidelity on Meiji vertical print. [Hydrogen N7 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n7-hydrogen-20261217.md)
  - On 24 pages of 1938 early Republican Latin-script Turkish print (`L36`, *Cümhuriyet Halk Partisi On Beşinci Yıl Kitabı*), **Gemini 4 Hydrogen Low** (first measured reader on `L36`) returned text on all 24/24 pages and scored **99.27% strict NES** (median **99.31%**, every page ≥ 98.17%) and **96.29% word F1** (**0.73% CER**). Stripping circumflex accents (`â`, `î`, `û`) raises mean NES to **99.57%** (+0.30 pp) and word F1 to **98.43%** (+2.14 pp), showing that circumflex placement on 1930s Ottoman-Turkish vocabulary accounts for most of the strict word-level misses. [Hydrogen L36 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-l36-hydrogen-20261217.md)
  - On 40 pages of 1914 bilingual Mapudungun and Chilean Spanish two-column print (`L35`, Manuel Manquilef’s *Comentarios del Pueblo Araucano II: La Jimnasia Nacional*), **Gemini 4 Hydrogen Low** (first measured reader on `L35`) returned text on all 40/40 pages and scored **99.44% strict NES** (median **99.53%**, 37/40 pages ≥ 99%) and **98.77% word F1** (**0.56% CER**). Folding the 1914 Mapudungun velar nasal (`ņ`/`ŋ` → `n`) changes mean NES by only **+0.015 pp** (99.44% → 99.46%), confirming reliable preservation of rare `ņ` (U+0146) diacritics and *ortografía de Bello* across parallel two-column layouts. [Hydrogen L35 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-l35-hydrogen-20261217.md)
  - On 40 pages of 1962 Benghazi Arabic poetry print (`N44`, Aḥmad Rafīq al-Mahdawī’s *Dīwān*), **Gemini 4 Hydrogen Low** (first cloud reader on `N44`) returned Arabic-script text on all 40/40 pages and scored **85.61% strict NES** (median **88.10%**) and **69.94% word F1** (**17.41% CER**), leading Colab T4 **Qari-OCR-v0.3-VL-2B** (35.90% strict NES / 37.30% word F1, 7/40 capped) by **+49.70 pp strict NES** and **+32.64 pp word F1**. Stripping Arabic vowel marks (*harakat*) and *tatweel* raises Hydrogen’s mean NES to **93.53%** (+7.92 pp) and word F1 to **89.52%** (+19.57 pp), showing strong base-letter recovery across two-hemistich verse layouts while vocalization differences drive most strict misses. [Hydrogen N44 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n44-hydrogen-20261217.md)
  - On 22 pages of 1931 Tunis Arabic lecture print (`N49`, Aḥmad Bayram’s *Ḥayāt al-lugha al-ʿArabiyya*, transcribed on Arabic Wikisource in December 2026), **Gemini 4 Hydrogen Low** (first measured reader on `N49`) returned Arabic-script text on all 22/22 pages and scored **99.43% strict NES** (median **99.51%**, every page ≥ 98.69%, `leaf028` 100.00%) and **98.01% word F1** (**0.57% CER**). Stripping *harakat* and *tatweel* changes mean NES by only **+0.16 pp** (99.43% → 99.59%), confirming near-exact cloud transcription of clean early-20th-century North African Arabic letterpress prose and quoted classical verse. [Hydrogen N49 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n49-hydrogen-20261217.md)
  - On 40 pages of 1903–1964 handwritten Cherokee syllabary manuscripts (`N42`, Yale Beinecke Kilpatrick Collection / DAILP; 9 civic records, 13 letters, 18 story-notebook pages), **Gemini 4 Hydrogen Low** (first measured reader on `N42`) returned Cherokee-script text on all 40/40 pages but scored only **41.18% strict NES** (median **41.88%**) and **10.38% word F1** (**74.78% CER**; civic records 44.99% NES / 20.33% word F1, letters 40.88% / 7.10%, story notebooks 39.50% / 7.78%). Even frontier cloud OCR is not yet usable for draft transcription or keyword search on handwritten low-resource non-Latin syllabaries; plan for human paleographic reading. [Hydrogen N42 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n42-hydrogen-20261217.md)
  - On 40 pages of 1885 printed French Guianese Creole prose (`L24`, Alfred Parépou’s *Atipa (roman guyanais)*), **Gemini 4 Hydrogen Low** (first measured reader on `L24`) returned Latin-script text on all 40/40 pages and scored **98.40% strict NES** (median **98.71%**, 37/40 pages ≥ 98%) and **98.95% word F1** (**1.63% CER**; words-only NES **99.44%**, median **99.79%**, with the gap driven mainly by repeated line-continuation `«` guillemets). Folding the distinctive Creole `ò`/`Ò` to `o`/`O` changes mean NES by **0.00 pp** (301 output `ò` vs 300 reference `ò`), and stripping all diacritics raises mean NES by only **+0.04 pp**, confirming reliable preservation of 19th-century Creole orthography without normalization into standard French. [Hydrogen L24 card](../ArchiveProcessor/segbench-results/bench-corpus/ext-l24-hydrogen-20261217.md)
  - On seven mostly printed strata on a Colab T4 (`b3-ch-20261216`, 238 pages), the same **CHURRO-3B** capped on only **2/238 pages (0.8%)**, against 19.8% on the handwritten strata above. On print it came close to the cloud readers: **98.66% NES** on 1904 French print (`E4`), **93.83% NES / 97.14% word F1** on degraded 1963 English typescripts (`E3`) and **95.88% NES** on 1899 polytonic Greek (`E8`, against 88.08% for PaddleOCR-VL 1.6 and 15.64% for Apple Vision). On 1887 Bengali verse (`N11`) it trailed PaddleOCR-VL 1.6 (**85.17%** against 91.10% NES). [CHURRO-3B print card](../ArchiveProcessor/segbench-results/bench-corpus/ext-b3-churro-3b-20261216.md)
  - Across **158 Unicode scripts**, **GlotOCR Bench** (`arXiv:2604.12978`, Apr 2026, testing early-2026 models such as Gemini 3.1 Flash-Lite and GPT-4.1) showed that most frontier and open-weight models handled **10 to 30 scripts** reliably and hallucinated unrelated characters on lower-resource scripts. Newer frontier models cover more scripts, but the long-tail drop-off still makes a 5-page pilot essential for uncommon historical scripts.
  - On Arabic documents with marginalia, calligraphy, and numerals (**KITAB-Bench**, ACL 2025, 8,809 samples, testing 2025-era VLMs), complex layout and PDF-to-Markdown conversion stalled around **~65%**.
  - In the whole-page KITAB-Bench retest, GPT-6.2 Sol Low and Gemini 4 Hydrogen Low scored **3.75%** and **1.68%** character error on 10 HistoricalBooks pages after Arabic normalization. Hydrogen declined to transcribe six of the 10 Hindawi pages. Track how often a route returns a transcription as well as the accuracy of the text it returns. [KITAB-Bench retest](../ArchiveProcessor/segbench-results/external-benchmark-retest.md#slice-2--kitab-bench-arabic-ocr-and-layout--2026-12-13)
- **What to do:** Pilot three to five representative pages with a cloud or local vision model. Check that it keeps the original script, finishes the page and reads columns in the correct order.

### 5. Tables, ledgers, census sheets, and printed forms
Standard OCR scores measure text as a flat stream of words, which hides broken column alignment. A ledger where every digit is right but shifted one column left is useless for quantitative history.
- **Evidence:** **WildHandBench** (2026) found roughly **40% structural mismatch** on handwritten tables, and **socOCRbench** (Harvard, 2026) explicitly pairs text accuracy with table-structure scoring (`TEDS`) for historical census sheets, logbooks, and administrative forms.
- In the December 14, 2026 **ArchiveOCRBench E15** trial, GPT-6.2 Sol Low scored **81.70% NES** on nine Pentagon Papers typescript pages with tables and **99.56%** on the other 31 pages. Word F1 stayed near **98%** in both groups. Check the order of the treaty passages and the association between labels and figures before citing a comparison or exporting a table. [Measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-e15-gpt-6.2-sol.md).
- In the **FineBooks BHL** retest, GPT-6.2 Sol Low and Gemini 4 Hydrogen Low had **2.84%** and **3.14%** character error on the 33 pages without table labels. On the seven table-labeled pages, both exceeded **56%** because the scorer counted extracted cell text as extra wherever the published reference omitted it. Compare OCR with the scan when you need the cell contents and their alignment. [FineBooks BHL retest](../ArchiveProcessor/segbench-results/external-benchmark-retest.md#slice-3--finebooks-bhl-printed-book-ocr--2026-12-13)
- **What to do:** Treat automated extraction of dense ledgers and handwritten tables as a first pass. Verify column alignment on a sample before exporting or aggregating numbers.

### 6. Human disagreement and "diplomatic vs. normalized" ground truth
Even expert historians do not always agree character-for-character on difficult historical hands.
- **Evidence:** On 36 double-keyed German Kurrent pages in **Kurrent Pages** (2026), two human transcribers differed by **6.4% CER**. Likewise, **Editio-Bench v2.1** (2026) and **Paleo-Bench** (2026) score diplomatic readings separately from normalized or abbreviation-expanded readings.
- The ICDAR medieval retest measures recognition after the line boundaries are supplied. Use a whole-page pilot to check whether a reader can also find the lines and read them in the right order. [ICDAR retest](../ArchiveProcessor/segbench-results/external-benchmark-retest.md)
- **What to do:** Decide before a large batch whether you need **searchability** (finding names, dates, and themes in Archive Reader—where 85%–95% accuracy is already transformative) or **publication-grade transcription** (which always requires human verification against the scan).

---

## Choosing the right reader in Archive Processor

Choose a reader in the **Setup Wizard** or pick a preset in **Settings ▸ General**.

| Your material | Best starting choice in Processor | Why & what to watch for |
|---|---|---|
| **Clean Latin-script print or crisp typescripts** | **Fast & Free** (Apple Vision) | A quick offline starting point. Apple Vision scored 98.10% character similarity on 35 French and Italian book pages and 94.89% on 27 German pages. On 40 leaves of Swahili print from 1870, it scored 97.07% character similarity and 92.28% word F1. [Rebuilt print results](../ArchiveProcessor/segbench-results/bench-corpus/ext-clean-print.md) · [Swahili comparison](../ArchiveProcessor/segbench-results/bench-corpus/ext-e17-apple-vision-20261216.md) |
| **Degraded print, Fraktur, carbon typescripts, or modern cursive** | **Local HD** (for example, Qwen3.5 9B or Qwen3-VL 8B) | Start with a representative sample that includes the faintest or messiest pages. |
| **Multi-column newspapers, dense ledgers or mixed archival boxes** | **Cloud**, or **Local HD** for local processing | Check column order and table alignment on five sample pages. |
| **Pre-1900 handwriting** (German Kurrent, English secretary hand, Dutch and Romance archival hands, medieval charters) | **Cloud** for a mixed collection. Consider a handwriting specialist such as Kraken or Transkribus for a large collection in one hand. | Include examples of different hands and check surnames, dates and abbreviations on the scans. |
| **Non-Latin print and manuscripts** | **Cloud**, or pilot a local vision reader on clean print | Check script accuracy, completion and reading order. The PaddleOCR-VL 1.6 results above show how much performance can vary across these sources. |

**Readers under evaluation, December 16, 2026.** On the separate 96-page owner panel, CPU Indra OCR 1.2 scored **84.76% NES** at a median **0.239 seconds per page**. Indra Tiny scored **78.82%** at **0.165 seconds per page**. On a 12-page pilot drawn from that panel, the Mac version of **PaddleOCR-VL 1.8 (8-bit)** scored **85.77%** at a median **4.40 seconds per page**, the highest similarity among the eight tested routes on those pages. These figures describe benchmark trials. The table above lists the options to start with in Processor. [Indra and compact-reader measurement card](../ArchiveProcessor/segbench-results/indra-bhl-compact-20261216.md).

**Western Yiddish Vaybertaytsh print.** On 40 pages of the 1737 Amsterdam
Ashkenazi community regulations (*Takkanot*), Apple Vision returned sparse
Latin/numeric fragments in 10.67 seconds with zero Hebrew-script letters
(1.12% character similarity, 0.10% exact-word F1), and PaddleOCR-VL 1.6 on Mac
also failed (2.12% character similarity). GPT-6.2 Sol scored 90.95% character
similarity (69.02% exact-word F1) and Gemini 4 Hydrogen Low scored 87.78% on
the same pages. Use a cloud reader (or a Hebrew/Yiddish HTR specialist) rather
than Apple Vision or PaddleOCR-VL 1.6 for historical Yiddish print.
[Measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-e11-apple-vision-20261216.md).

**Spanish periodical print with tables.** On 35 pages of the 1893 *Revista del
Jardín Zoológico de Buenos Ayres*, Apple Vision scored 89.89% character
similarity and 92.14% exact-word F1 in 10.40 seconds, ahead of PaddleOCR-VL 1.6
on Mac (87.94%). Its median page scored 97.1%; four inventory-table pages fell
to 30–47% because Vision's reading order does not follow the table's columns.
GPT-6.2 Sol scored 97.48% and Gemini 4 Hydrogen Low 94.61%. For running prose
Apple Vision is a fast local choice; check tables by eye or use a cloud reader.
[Measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-l13-apple-vision-20261216.md).

**Indonesian newspapers.** On 40 full broadsheet scans from 1960–1965
(*Bintang Timur*, *Duta Masjarakat* and *Indonesia Merdeka*), Apple Vision
returned text on every page in 20.58 seconds and averaged 21.77% exact-word F1
and 15.97% character similarity, capturing about a fifth of the reference
characters on the dense multi-column pages. PaddleOCR-VL 1.6 on Mac returned
empty text on all 40 pages, while GPT-6.2 Sol averaged 86.38% word F1. For
dense multi-column historical newspapers on Mac, crop articles or use a cloud
reader rather than relying on whole-page Apple Vision for keyword search.
[Measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-e16-apple-vision-20261216.md).

**Hawaiian print.** Apple Vision read all 35 pages of the 1916–1917
*Fornander Collection* sample in 8.36 seconds and scored 97.19% character
similarity and 98.63% exact-word F1. PaddleOCR-VL 1.6 on Mac scored 97.93%
and 97.87%. For similarly clear Hawaiian print, Vision is a fast offline
starting point for keyword search. Check names and diacritics against the
scans before quoting. [Measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-l14-apple-vision-20261216.md).

**Urdu Nastaliq print.** On 40 leaves from six publications of the 1860s and
1880s, Apple Vision returned Arabic-script letters on every page and scored
46.40% character similarity and 5.71% exact-word F1. GPT-6.2 Sol scored
90.05% and 74.11% on the same leaves. Try known names and terms on a sample
before relying on Apple Vision for keyword search in similar print.
[Measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n10-apple-vision-20261216.md).

**Danish parish registers.** On 40 Ål register openings from 1692–1720,
Apple Vision returned text on every scan in 8.18 seconds and averaged
14.70% character similarity and 4.83% word F1. GPT-6.2 Sol averaged 69.91%
and 65.89% on the same scans and scored higher on both measures on every
opening. For similar pages, check a manually read sample before relying
on Vision for keyword search. Verify names and dates against the scans
before using any OCR reading in a family history or dataset.
[Apple Vision measurement](../ArchiveProcessor/segbench-results/bench-corpus/ext-l15-apple-vision-20261216.md) ·
[Sol measurement](../ArchiveProcessor/segbench-results/bench-corpus/ext-l15-gpt-6.2-sol.md).

**Hausa Ajami poetry.** On 40 photographed pages of Aliyu Namangi’s
*Infiraji 4*, GPT-6.2 Sol reached 9.42% character sequence similarity
and 0.28% word F1. Removing combining marks raised Sol’s similarity to
11.40%. Gemini 4 Hydrogen Low scored 21.40% similarity and 1.55% word F1
on the same scans. Apple Vision reached 26.51% similarity on the Mac, but
scored 0.21% word F1 and recovered exact words on only five of 40 pages.
Use a manually checked sample before relying on keyword search for similar
material. [Sol measurement](../ArchiveProcessor/segbench-results/bench-corpus/ext-n15-gpt-6.2-sol.md) ·
[Hydrogen comparison](../ArchiveProcessor/segbench-results/bench-corpus/ext-wave8-hydrogen-20261214.md) ·
[Apple Vision measurement](../ArchiveProcessor/segbench-results/bench-corpus/ext-n15-apple-vision-20261216.md).

---

## A 4-step verification workflow for historians

1. **Pilot 5 representative pages first.** Pick one easy page, two typical pages, and two hard pages (faded ink, marginalia, or dense columns). Check the result in Archive Reader before running 500 pages.
2. **Keep untouched originals on.** Leave **Keep untouched originals** enabled in Processor so your preservation scans are never altered and you can always re-read a collection later as models improve.
3. **Audit high-stakes tokens, not every word.** When reading for research, verify **proper nouns, dates, monetary figures, and archaic terms** directly against the scan image—those are the exact tokens most affected by Prior-Driven Errors.
4. **Keep provenance linked.** Copy page links from Archive Reader into Archive Notebook so every quote or data point in your notes stays one click away from the original archival image.
