# Gemini 4 Hydrogen Low on a 1932 handwritten Amharic chronicle from Gondar

December 17, 2026 PT · N41 · Horn of Africa / Gondar, Ethiopia (BnF Éthiopien 616 / Griaule 308, copied 5 September 1932)

Gemini 4 Hydrogen Low — the **first measured reader on N41** and the benchmark’s first Amharic (Ethiopic-script) manuscript score — returned Unicode Ethiopic-script text on all **40/40** frozen N41 folio sides (*The History of the Land of Gondar* / *Tārika za-mǝdra Gondar*, copied in Gondar by *ʾalaqā* Yohannes of Lǝdatā; *Beta maṣāḥǝft* scholarly TEI edition by Denis Nosnitsin et al.), scoring **69.76% strict NES** (95% CI **68.18%–71.24%**, median **70.30%**, range **54.12%–76.86%**), **0.00% strict word F1** (due to unspaced Ethiopic wordspace `፡` vs spaced `፡ ` in the TEI reference), and **30.24% CER**, using `$0` API spend, `0` Colab compute units, and zero Mac-heavy-lock acquisitions.

Normalized edit similarity (NES) measures character accuracy in sequence. Word F1 measures whitespace-delimited token overlap regardless of order. Character error rate (CER) measures edits per normalized reference grapheme.

| Reader | With text | Strict NES (95% interval) | Strict word F1 (95% interval) | CER |
| --- | ---: | ---: | ---: | ---: |
| Gemini 4 Hydrogen (Low, Antigravity subscription) | 40/40 | **69.76%** (68.18%–71.24%) | 0.00% (0.00%–0.00%) | 30.24% |

## Consistency & error diagnostics

- **Ethiopic wordspace spacing accounts for the entire strict word-F1 collapse and ~15.9 pp of NES:** Across all 40 pages, Hydrogen emitted traditional unspaced Ethiopic word separators (`፡` with no following ASCII space: `1,453` predicted vs `1,410` reference `፡`, and `103` predicted vs `144` reference full stops `።`), whereas the *Beta maṣāḥǝft* TEI reference inserts an ASCII space after every `፡` and `።`. Because `extension-v1` splits words on ASCII whitespace, unspaced `፡` collapses each folio side into a single token (**0.00% strict word F1**) and incurs one Levenshtein deletion per missing space. Normalizing Ethiopic punctuation spacing (`፡` → `፡ `, `።` → `። `) raises mean NES from **69.76% → 85.62%** (**+15.86 pp**) and word F1 from **0.00% → 57.76%** (**+57.76 pp**). Whitespace-stripped NES is **84.05%** (+14.29 pp) and Ethiopic-letters-only NES is **83.21%** (+13.45 pp).
- **Consistent folio-to-folio fidelity and zero noise leakage:** All **40/40** pages scored ≥ 50% strict NES (**37/40** ≥ 60%, **23/40** ≥ 70%; highest strict: `058r` at **76.86%** strict / **91.27%** space-normalized NES, `045v` at **76.72%** strict / **94.18%** space-normalized NES / **78.26%** space-normalized word F1; lowest strict: `068r` at **54.12%** strict / **70.94%** space-normalized NES). Non-whitespace character count closely matched the reference (`7,315` vs `7,278` chars, **+0.51%**), with **0** Latin-script leakage pages, **0** Western digit runs (cleanly omitting European corner foliation on every page), and **0** `[illegible]` markers.
- **Practical takeaway:** On clear 20th-century handwritten Amharic chronicles, Gemini 4 Hydrogen Low produces strong Ethiopic-script draft transcriptions (**85.62% space-normalized NES**, **83.21% letters-only NES**) — noticeably stronger on character accuracy than the earlier 1837–1839 Ge’ez manuscript `N14` (**72.28% strict NES**). For keyword search or downstream indexing in Archive Reader, normalize Ethiopic wordspace (`፡`) to a word boundary or insert a space after `፡` so whitespace-tokenized search does not treat a full page as one token.

## Comparator status

Gemini 4 Hydrogen Low is the first reader scored on `N41` (frozen earlier today in `5bbe33524`), establishing the initial cloud baseline (`best_cloud`) for Amharic manuscripts. Open-weight Colab readers and GPT-6.2 Sol have not yet been run on `N41`. [Aggregate data](ext-n41-hydrogen-20261217.json).

## Measurement card

- **Ground-truth tier (2026-12-17 Hybrid rule).** **Tier 1** (`external-human-verified`): *Beta maṣāḥǝft* scholarly TEI edition of BnF Éthiopien 616 (Griaule 308) by Denis Nosnitsin et al. (CC BY-SA 4.0, pinned commit `8fdcf955f9ba`, explicit `<pb n="..."/>` canvas alignment).
- **Truth and selection.** All 40 frozen N41 folio sides (`2r`–`93v`, full-resolution JPEGs from BnF’s official OpenAPI IIIF v3 endpoint). All 40 staged scan and reference text files in `~/Library/Caches/ArchiveSuiteRehearsal/bench-corpus/extension-v1/kept/N41/` matched their frozen SHA-256 digests in [`manifest-ext-v1.jsonl`](manifest-ext-v1.jsonl) before collection and again before scoring (`selected_manifest_sha256: 34aa6b3c12c536406d7a440e402fc26a0eed4860ea54f34aa4087fbded35e4ad`).
- **Reader and prompt.** Signed-in Antigravity CLI (`ops/autonomous/bin/agy`) reported exact `gemini-4-hydrogen-low` and exactly one completed `read_file` call on the staged page image for each of the 40 pages, using a self-contained Amharic Ethiopic prompt matching the N41 manifest convention verbatim (`prompt_sha256: 3251b9ba40aac80db7ba4b459a4699c7cfa417820e396923a5bd6a93251100e9`).
- **Scoring and intervals.** Scored with [`ocr_panel_score.py`](../../scripts/segbench/ocr_panel_score.py) under profile `extension-v1` (equal page weights). The 95% intervals use 10,000 bootstrap samples with seed 52. Repeat-run variability remains unmeasured. Model training exposure to BnF Gallica scans or *Beta maṣāḥǝft* TEI XML is unknown (CHURRO-DS pre-freeze audit found 0 Amharic/Ethiopic records and 0 passage hits across 99,491 records).
- **Collection and spend.** 40 OCR requests across 3 parallel workers, 0 transport retries, 0 image-read retries, median request time 13.8s (sum of request times 576.4s; 39-page batch elapsed 244.3s after the 16.2s pilot), 42,307 output tokens. Weekly quota remaining moved from 84.70% to 84.61% (−0.09 pp) and five-hour remaining moved from 99.03% to 98.67% (−0.36 pp) across 16 quota checks.

Private per-page checkpoints and replay records are stored at `~/Library/Caches/ArchiveSuiteRehearsal/W52.bench-expand-cloud-hydrogen-20261217-N41/`.
