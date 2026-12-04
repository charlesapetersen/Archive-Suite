# W49.note-link-train-expand & W49.note-link-tuning-pilot — Local 3B VLM Fine-Tuning Pilot

Evaluates replacing Apple Vision `.fast` superscript detection with a fine-tuned local Mac-sized VLM (`Qwen/Qwen2.5-VL-3B-Instruct`, LoRA `r=16`, `MAX_PIXELS=1024×1024`, ~1.8 GB 4-bit MLX on Mac, `$0`/book, zero recitation risk) trained on 300-DPI pages across **16 non-overlapping Zotero works** (`80` positive pages / `153` markers + `120` hard negatives, `0` failed, labeled via `Gemini 4 Neon (Low)` `$0`).

All evaluations run on the **5-work (81 blind frozen pages, 144 GT markers)** validation split (`54JDZGRD`, `SPCEX6ZG`, `4U98S3TL`, `B78DWR9G`, `UBSMGH6J`), fed directly into shipped `PrintedNoteLinks.find(in:)`. All holdouts in `.maintenance/zotero-printed-note-holdouts.json` and `.maintenance/zotero-citation-holdouts.json` remain sealed.

## Head-to-Head Results (5 Validation Works, 81 Blind Frozen Pages)

| Model / Route | `SPCEX6ZG` (1-col endnotes) | `B78DWR9G` (2-up endnotes) | **Backmatter endnotes** | `4U98S3TL` (400pp footnotes) | `54JDZGRD` (14pp footnotes) | **Pooled (81 pp)** | **Wrong links** |
|---|---:|---:|---:|---:|---:|---:|---:|
| Shipped Apple Vision `.fast` | 17/45 (37.8%) | 19/39 (48.7%) | **36/84 (42.9%)** | 16/42 (38.1%) | 2/13 (15.4%) | **54/144 (37.5%)** | 0 |
| Local `Qwen2.5-VL-3B` zero-shot | 0/45 (0.0%) | 0/39 (0.0%) | **0/84 (0.0%)** | 0/42 (0.0%) | 0/13 (0.0%) | **0/144 (0.0%)** | 0 |
| Local `Qwen2.5-VL-3B` LoRA-100 | **42/45 (93.3%)** | 18/39 (46.2%) | **60/84 (71.4%)** | 11/42 (26.2%) | 7/13 (53.8%) | **80/144 (55.6%)** | 2 |
| Local `Qwen2.5-VL-3B` LoRA-200 | **40/45 (88.9%)** | **21/39 (53.8%)** | **61/84 (72.6%)** | **20/42 (47.6%)** | **8/13 (61.5%)** | **90/144 (62.5%)** | **0** |
| Cloud VLM `Gemini 4 Neon (Low)` | **44/45 (97.8%)** | **30/39 (76.9%)** | **74/84 (88.1%)** | **21/42 (50.0%)** | **8/13 (61.5%)** | **105/144 (72.9%)** | **0** |

## Training & Compute Summary
- **Colab GPU:** NVIDIA L4 (24 GB VRAM), ~3.5 CU total for zero-shot + LoRA-100 (3 epochs, loss `0.356→0.25`) + LoRA-200 (3 epochs, loss `0.356→0.229`).
- **Learning curve (100 → 200):** Pooled link coverage improved **+6.9 pp** (`55.6% → 62.5%`), wrong links dropped **2 → 0**, `4U98S3TL` jumped **26.2% → 47.6%**, `54JDZGRD` jumped **53.8% → 61.5%**, and `B78DWR9G` rose **46.2% → 53.8%**.
- **Bottleneck for `W49.note-link-train-next` (200 → 400):** `B78DWR9G` 2-up facing-page spreads were downscaled as a single wide image (`MAX_PIXELS = 1024×1024` -> ~512px per half-page). Splitting 2-up spreads into left/right half-pages before VLM inference + scaling 200 → 400 pages is justified and expected to push offline 3B backmatter endnote coverage from **72.6%** into the **80–85%+** target with **0 wrong links**.
