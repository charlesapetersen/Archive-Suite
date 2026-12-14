# Reading Historical Sources with AI: A Practical Guide for Historians

*A plain-language introduction to how Archive Processor reads historical scans, what still goes wrong, and how to pick the right reader for your collection.*

> **Living guide & model-vintage note (updated 2026-12-13):** AI vision models improve quickly, and published academic benchmarks typically lag the current frontier by **6–18 months** (for example, 2025–mid-2026 studies below tested Gemini 2.5/3.1 and GPT-4/4.1-era models, whereas late-2026 frontier models such as Gemini 4, Claude 5.5, and GPT-6.2 are substantially stronger on many scripts and hands). Treat external benchmark percentages here as **illustrations of durable failure modes**—not permanent ceilings—and check [ArchiveOCRBench](../ArchiveOCRBench/README.md) for current measurements on today's Mac-local and cloud readers. This guide is updated regularly as new benchmark waves land.

For full benchmark tables and citations behind the numbers below, see [ArchiveOCRBench](../ArchiveOCRBench/README.md) and the [External Historical OCR Benchmark Survey](../ArchiveProcessor/segbench-results/external-benchmark-survey.md).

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
When a page has heavy water damage, faint pencil, bleed-through, or mostly blank margins, a VLM can either invent plausible-sounding sentences or get stuck repeating the same phrase until it hits its output limit.
- **Evidence:** Both **ArchiveOCRBench** and the **FineBooks BHL OCR Leaderboard** (2,165 pages of 18th–19th-century books, 2026) track empty/capped replies and repetition loops separately from character accuracy because a single looping page can silently corrupt a document.
- **What to do:** Pay attention to Archive Processor's **read-poorly flags** and check pages with very short, suspiciously repetitive, or unusually uniform text.

### 3. Multi-column reading order and newspaper splits
Historical newspapers, encyclopedias, and pamphlets rarely flow in a single column. A model may read every word accurately yet scramble which paragraph belongs to which article, drop marginalia, or merge running headers and footers into body text.
- **Evidence:** **ArchiveOCRBench** (L9 microfilm newspapers), **OmniDocBench v1.6**, and Allen AI's **olmOCR-bench** (7,000+ deterministic layout checks on old scans) all show that **text accuracy and reading order are separate problems**—a model can have low character error while still mis-ordering columns.
- On 40 Indonesian newspaper pages from 1960–1965, GPT-6.2 Sol Low recovered article text with **86.38% word F1**. Its **35.60% sequence similarity** also reflects the order of articles in the published reference. Check article order on the scans when it matters to your research. [ArchiveOCRBench E16, December 14, 2026](../ArchiveProcessor/segbench-results/bench-corpus/ext-e16-gpt-6.2-sol.md).
- **What to do:** For multi-column newspapers and clippings, use Archive Processor's newspaper layout mode or inspect the first few pages in Archive Reader's side-by-side scan/text view before running a whole reel.

### 4. Vertical scripts and lower-resource non-Latin scripts
Built-in Mac OCR and many general models are strongest on horizontal Latin-alphabet text and modern high-resource print. Accuracy drops sharply on vertical layouts and scripts with less training data.
- **Evidence:**
  - On **ArchiveOCRBench N7** (1877–1884 Japanese vertical print), Apple Vision scored **0.29% NES** (61 of 15,347 characters) and local PaddleOCR-VL reached **75.1%**. The December 13, 2026 subscription trial makes Gemini 4 Hydrogen Low a candidate for a sample of similar Meiji print. It scored **88.07%** with text on all 40 scans, compared with **82.70%** for GPT-6.2 Sol on the same scans. [Wave 1 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-wave1-hydrogen-20261213.md).
  - On **ArchiveOCRBench E13**, GPT-6.2 Sol Low scored **53.06% NES** on 40 openings of a handwritten Japanese earthquake chronicle, with text on every opening and passages marked illegible on 30. For similar kuzushiji, include both prose and tables in a pilot. Check whether damage counts stay with the correct districts when you read the OCR output. [December 14, 2026 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-e13-gpt-6.2-sol.md).
  - For **Aksara Jawa** print, check whether a reader returns Javanese letters in the pilot. GPT-6.2 Sol Low scored **5.89% NES** on 40 pages from 1922 and 1927 in **ArchiveOCRBench N25**. It returned text on all 40 scans, marked material illegible on every scan and produced Javanese letters on seven. [December 14, 2026 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n25-gpt-6.2-sol.md).
  - On 40 Ge’ez folio sides from a single manuscript copied in Gondar in 1837–1839, GPT-6.2 Sol Low scored **70.72% NES** and **67.75% word F1**. The model returned Ethiopic letters on 40/40 sides. Gemini 4 Hydrogen Low scored **72.28% NES** and **71.78% word F1** on the same scans, with parseable text on 39/40. [ArchiveOCRBench N14 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n14-gpt-6.2-sol.md) · [Wave 9 comparison](../ArchiveProcessor/segbench-results/bench-corpus/ext-wave9-hydrogen-20261214.md).
  - On 40 pages of Gujarati book print from 1923 and 1929, GPT-6.2 Sol Low returned body text on every page and scored **98.06% NES** and **95.10% word F1**. The draw covered two editions by Mahadevbhai Desai and omitted running heads and folios from its references. Gemini 4 Hydrogen Low scored **98.59% NES** and **96.84% word F1** on the same scans, with parseable text on 40/40. [ArchiveOCRBench N22 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-n22-gpt-6.2-sol.md) · [Wave 9 comparison](../ArchiveProcessor/segbench-results/bench-corpus/ext-wave9-hydrogen-20261214.md).
  - For Qajar Persian print, try Gemini 4 Hydrogen Low on a small sample. In the December 14, 2026 **ArchiveOCRBench N8** trial, it scored **92.10% NES**, compared with **87.32%** for GPT-6.2 Sol on the same 40 scans. The set contains 39 print pages and one handwritten firman. [Wave 3 measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-wave3-hydrogen-20261213.md).
  - Across **158 Unicode scripts**, **GlotOCR Bench** (`arXiv:2604.12978`, Apr 2026, testing early-2026 models such as Gemini 3.1 Flash-Lite and GPT-4.1) showed that most frontier and open-weight models handled **10 to 30 scripts** reliably and hallucinated unrelated characters on lower-resource scripts. Newer frontier models cover more scripts, but the long-tail drop-off still makes a 5-page pilot essential for uncommon historical scripts.
  - On Arabic documents with marginalia, calligraphy, and numerals (**KITAB-Bench**, ACL 2025, 8,809 samples, testing 2025-era VLMs), complex layout and PDF-to-Markdown conversion stalled around **~65%** even where newer models now score much higher on clean Arabic book print (`E6`: 95.1% NES for GPT-6.2 Sol).
  - In the whole-page KITAB-Bench retest, GPT-6.2 Sol Low and Gemini 4 Hydrogen Low scored **3.75%** and **1.68%** character error on 10 HistoricalBooks pages after Arabic normalization. Hydrogen declined to transcribe six of the 10 Hindawi pages. Track how often a route returns a transcription as well as the accuracy of the text it returns. [KITAB-Bench retest](../ArchiveProcessor/segbench-results/external-benchmark-retest.md#slice-2--kitab-bench-arabic-ocr-and-layout--2026-12-13)
- **What to do:** Do not use Apple Vision for vertical East Asian print, pre-modern non-Latin manuscripts, or lower-resource scripts. Use a capable cloud reader (or a verified local/specialist route) and test 3–5 sample pages first.

### 5. Tables, ledgers, census sheets, and printed forms
Standard OCR scores measure text as a flat stream of words, which hides broken column alignment. A ledger where every digit is right but shifted one column left is useless for quantitative history.
- **Evidence:** **WildHandBench** (2026) found roughly **40% structural mismatch** on handwritten tables, and **socOCRbench** (Harvard, 2026) explicitly pairs text accuracy with table-structure scoring (`TEDS`) for historical census sheets, logbooks, and administrative forms.
- In the December 14, 2026 **ArchiveOCRBench E15** trial, GPT-6.2 Sol Low scored **81.70% NES** on nine Pentagon Papers typescript pages with tables and **99.56%** on the other 31 pages. Word F1 stayed near **98%** in both groups. Check the order of the treaty passages and the association between labels and figures before citing a comparison or exporting a table. [Measurement card](../ArchiveProcessor/segbench-results/bench-corpus/ext-e15-gpt-6.2-sol.md).
- **What to do:** Treat automated extraction of dense ledgers and handwritten tables as a first pass. Verify column alignment on a sample before exporting or aggregating numbers.

### 6. Human disagreement and "diplomatic vs. normalized" ground truth
Even expert historians do not always agree character-for-character on difficult historical hands.
- **Evidence:** On 36 double-keyed German Kurrent pages in **Kurrent Pages** (2026), two human transcribers differed by **6.4% CER**. Likewise, **Editio-Bench v2.1** (2026) and **Paleo-Bench** (2026) score diplomatic readings separately from normalized or abbreviation-expanded readings.
- The ICDAR medieval retest measures recognition after the line boundaries are supplied. Use a whole-page pilot to check whether a reader can also find the lines and read them in the right order. [ICDAR retest](../ArchiveProcessor/segbench-results/external-benchmark-retest.md)
- **What to do:** Decide before a large batch whether you need **searchability** (finding names, dates, and themes in Archive Reader—where 85%–95% accuracy is already transformative) or **publication-grade transcription** (which always requires human verification against the scan).

---

## Choosing the right reader in Archive Processor

Archive Processor lets you choose between three main tiers in **Quick Start** and refine them per collection in **Settings ▸ Accuracy & Cost Advisor**:

| Your material | Best starting choice in Processor | Why & what to watch for |
|---|---|---|
| **Clean 19th–20th c. Latin-script print or crisp typescripts** (English, French, German Antiqua, Spanish, Italian, Polish) | **Fast & Free on this Mac** (Apple Vision) | Fast, free, private, and strong on clean modern print. Upgrade to local MLX or Cloud if pages are faded, skewed, or multi-column. |
| **Degraded print, Fraktur/blackletter, carbon typescripts, or modern cursive handwriting** (when pages must stay on your Mac) | **Higher Accuracy on this Mac** (`Qwen3.5 9B` or `LightOnOCR-3 4B`) | Runs privately on Apple silicon with zero API cost. Beats Apple Vision substantially on degraded pages and handwriting (91.95 vs. 83.07 NES on ArchiveOCRBench's 96-page panel). |
| **Multi-column newspapers, dense ledgers/tables, or mixed archival boxes** | **Cloud AI** (`Gemini`, `Claude`, or `GPT`) — or `Higher Accuracy on this Mac` if private | Cloud VLMs handle complex multi-column reading order, marginalia, and mixed layouts best. Check column order and table alignment on 5 sample pages first. |
| **Pre-1900 handwriting** (German Kurrent, English secretary hand, Dutch and Romance archival hands, medieval charters) | **Cloud AI** (`Gemini` or `GPT` / `Claude`); consider specialist HTR (Kraken / Transkribus) for large homogeneous corpora | On hard pre-1900 hands (ArchiveOCRBench L5/L6/L7, METATR, Kurrent Pages), cloud frontier models lead zero-shot, while corpus-trained specialist models still win on very large single-archive runs. |
| **Non-Latin print & manuscripts** (Arabic, Ottoman/Persian, Hebrew/Yiddish, Cyrillic, polytonic Greek, vertical Japanese/Chinese, Korean, Devanagari, Syriac) | **Cloud AI** (`Gemini` / `GPT` / `Claude`) | Apple Vision fails on vertical scripts (0.29% on Meiji Japanese) and many historical non-Latin hands. Check a 5-page sample for script accuracy and right-to-left / vertical order. |

**Danish parish registers.** On 40 Ål register openings from 1692–1720,
GPT-6.2 Sol returned text on every scan and averaged 69.91% character
sequence similarity and 65.89% word F1. Check names and dates against
the scans before using the readings in a family history or dataset.
[ArchiveOCRBench L15, measured 2026-12-14](../ArchiveProcessor/segbench-results/bench-corpus/ext-l15-gpt-6.2-sol.md).

**Hausa Ajami poetry.** On 40 photographed pages of Aliyu Namangi’s
*Infiraji 4*, GPT-6.2 Sol reached 9.42% character sequence similarity
and 0.28% word F1. Removing combining marks raised Sol’s similarity to
11.40%. Gemini 4 Hydrogen Low scored 21.40% similarity and 1.55% word F1
on the same scans. Use a manually checked sample before relying on keyword
search for similar material. [ArchiveOCRBench N15, measured 2026-12-14](../ArchiveProcessor/segbench-results/bench-corpus/ext-n15-gpt-6.2-sol.md) · [Wave 8 comparison](../ArchiveProcessor/segbench-results/bench-corpus/ext-wave8-hydrogen-20261214.md).

---

## A 4-step verification workflow for historians

1. **Pilot 5 representative pages first.** Pick one easy page, two typical pages, and two hard pages (faded ink, marginalia, or dense columns). Check the result in Archive Reader before running 500 pages.
2. **Keep untouched originals on.** Leave **Keep untouched originals** enabled in Processor so your preservation scans are never altered and you can always re-read a collection later as models improve.
3. **Audit high-stakes tokens, not every word.** When reading for research, verify **proper nouns, dates, monetary figures, and archaic terms** directly against the scan image—those are the exact tokens most affected by Prior-Driven Errors.
4. **Keep provenance linked.** Copy page links from Archive Reader into Archive Notebook so every quote or data point in your notes stays one click away from the original archival image.
