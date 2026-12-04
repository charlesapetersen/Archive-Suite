# W49.note-link-train-next — 400-Page + 2-Up Half-Page Crop Local 3B VLM Round

Expanded training from **200 → 400 pages at 300 DPI** across the same **16 non-overlapping Zotero works** (`172` positive pages / `386` markers + `228` hard negatives, `0` failed, `$0` via `Gemini 4 Neon (Low)`), and added **automatic 2-up half-page cropping** (`width > height * 1.12` split into left `0..52%` and right `48..100%` half-pages at full `1024×1024` resolution, remapping `box_2d` back to full-page coordinates).

Fine-tuned `Qwen/Qwen2.5-VL-3B-Instruct` (LoRA `r=16`, 3 epochs, loss `0.2864 → 0.2170`, Colab L4 ~3.5 CU) and scored on the **5-work (81 blind frozen pages / 97 crops, 144 GT markers)** validation split through shipped `PrintedNoteLinks.find(in:)`. All holdouts in `.maintenance/zotero-printed-note-holdouts.json` and `.maintenance/zotero-citation-holdouts.json` remain sealed.

## Complete Learning Curve & Comparison (5 Validation Works, 81 Blind Frozen Pages)

| Model / Route | Marker recall | `SPCEX6ZG` (1-col endnotes) | `B78DWR9G` (2-up endnotes) | **Backmatter endnotes** | `4U98S3TL` (400pp footnotes) | `54JDZGRD` (14pp footnotes) | **Pooled (81 pp)** | **Wrong links** |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Shipped Apple Vision `.fast` | 47.9% | 17/45 (37.8%) | 19/39 (48.7%) | **36/84 (42.9%)** | 16/42 (38.1%) | 2/13 (15.4%) | **54/144 (37.5%)** | 0 |
| Local `Qwen2.5-VL-3B` zero-shot | 0.0% | 0/45 (0.0%) | 0/39 (0.0%) | **0/84 (0.0%)** | 0/42 (0.0%) | 0/13 (0.0%) | **0/144 (0.0%)** | 0 |
| Local `Qwen2.5-VL-3B` LoRA-100 | 94.4% | 42/45 (93.3%) | 18/39 (46.2%) | **60/84 (71.4%)** | 11/42 (26.2%) | 7/13 (53.8%) | **80/144 (55.6%)** | 2 |
| Local `Qwen2.5-VL-3B` LoRA-200 | 86.1% | 40/45 (88.9%) | 21/39 (53.8%) | **61/84 (72.6%)** | 20/42 (47.6%) | 8/13 (61.5%) | **90/144 (62.5%)** | 0 |
| **Local `Qwen2.5-VL-3B` LoRA-400 + 2-up crop** | **99.3% (143/144)** | **43/45 (95.6%)** | **30/39 (76.9%)** | **73/84 (86.9%)** | **21/42 (50.0%)** | **8/13 (61.5%)** | **104/144 (72.2%)** | **0** |
| Cloud VLM `Gemini 4 Neon (Low)` | 100.0% (144/144) | 44/45 (97.8%) | 30/39 (76.9%) | **74/84 (88.1%)** | 21/42 (50.0%) | 8/13 (61.5%) | **105/144 (72.9%)** | 0 |

## Verdict
- **Target achieved:** The offline 3B Mac-sized model (`~1.8 GB` 4-bit MLX, `$0`/book, zero recitation risk) matches frontier `Gemini 4 Neon` within **1 marker out of 144** (`99.3%` vs `100.0%` recall) and hits **86.9% (73/84)** on backmatter endnotes (**95.6%** on 1-col, **76.9%** on 2-up) with **0 wrong links** across all 81 blind pages.
- Saved adapter at `~/Library/Application Support/Archive Suite/ArchiveSuite-Colab/results/note-link-vlm-400/adapter_400`, ready for MLX 4-bit conversion and Mac integration into `LocalModelWorker.py` + `PrintedNoteLinks` before `W49.note-link-final-check` on the sealed holdout books.
