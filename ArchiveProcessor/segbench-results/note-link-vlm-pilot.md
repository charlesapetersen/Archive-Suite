# W49.note-link-vlm-pilot — Structured VLM Marker-Box Detection + Shipped Deterministic Linker

Evaluates replacing Apple Vision `.fast` superscript detection with a structured JSON VLM marker-box detector (`[{"label":"14","box_2d":[ymin,xmin,ymax,xmax]}]`, zero verbatim book text) fed directly into the shipped `PrintedNoteLinks.find(in:)` verifier across all **5 development works (81 blind frozen pages, 144 GT markers; all holdouts remain sealed)**.

## Results (`Gemini 4 Neon (Low)` via `agy`, independent of `Hydrogen` truth freeze)

| Work (layout) | GT markers | Vision `.fast` links | VLM marker recall | VLM + `PrintedNoteLinks.find` links | Wrong links | `RECITATION` blocks |
|---|---:|---:|---:|---:|---:|---:|
| **1-col endnotes (`SPCEX6ZG`)** | 45 | 17 / 45 (37.8%) | **45 / 45 (100.0%)** | **44 / 45 (97.8%)** | **0** | 0 / 19 |
| **2-up endnotes (`B78DWR9G`)** | 39 | 19 / 39 (48.7%) | **39 / 39 (100.0%)** | **30 / 39 (76.9%)** | **0** | 0 / 15 |
| 1-col footnotes (`54JDZGRD`) | 13 | 2 / 13 (15.4%) | **13 / 13 (100.0%)** | **8 / 13 (61.5%)** | **0** | 0 / 14 |
| whole-book footnotes (`4U98S3TL`) | 42 | 16 / 42 (38.1%) | **42 / 42 (100.0%)** | **21 / 42 (50.0%)** | **0** | 0 / 20 |
| control (`UBSMGH6J`) | 5 | 0 / 5 (0.0%) | **5 / 5 (100.0%)** | **2 / 5 (40.0%)** | **0** | 0 / 13 |
| **Backmatter endnotes (`SPCEX6ZG` + `B78DWR9G`)** | **84** | **36 / 84 (42.9%)** | **84 / 84 (100.0%)** | **74 / 84 (88.1%)** | **0** | **0 / 34** |
| **Pooled (81 blind pp)** | **144** | **54 / 144 (37.5%)** | **144 / 144 (100.0%)** | **105 / 144 (72.9%)** | **0** | **0 / 81** |

## Key Takeaways
1. **Owner's 80–90% backmatter endnote target is proven achievable:** Combining a VLM marker-box detector with shipped `PrintedNoteLinks.find(in:)` reaches **88.1% (74/84)** on backmatter endnotes (**97.8%** on 1-col, **76.9%** on 2-up) with **0 wrong links** across all 81 blind pages.
2. **Zero `RECITATION` blocks on published books (`0 / 81`):** Returning structured marker coordinates only (no verbatim book text) completely avoided Gemini recitation filtering.
3. **Direct path to offline `$0`/book local Mac model (`W49.note-link-train-expand` + `W49.note-link-tuning-pilot`):** Using this exact structured JSON schema, we are labeling 200 pages at 300 DPI across 16 non-overlapping works in `.maintenance/zotero-note-link-split.json` to fine-tune a local Qwen-VL 2B/3B model on Colab (comparing zero-shot vs. 100 vs. 200 examples on this 5-work / 81-page validation split).
