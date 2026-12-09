# Claude Sonnet 5.5 on N7, Meiji Japanese vertical print (W52.bench-lang-script-expand, 2026-12-09)

**Verdict.** Claude Sonnet 5.5, read through the Claude subscription (`claude -p`), is the best reader of N7 so far.
It returned text on all 40 spreads and scored 82.48% NES (95% interval 77.3–86.0%, word F1 89.13%), against 75.11% for
PaddleOCR-VL 1.6 ([report](ext-n7-paddleocr-vl.md)), 70.57% for Qwen3-VL 8B ([report](ext-n7-qwen3-vl-8b.md)) and
0.29% for Apple Vision ([report](ext-n7-apple-vision.md)). Paired with PaddleOCR-VL on all 40 spreads it is ahead by
7.4 points (95% interval +1.4 to +13.5). Most of the lead is the 1878 hospital guide, where the local readers struggle:
73.3% against 59.3%. On the other two volumes it is 3.7 and 4.7 points ahead. Paired with Qwen3-VL on the 35 spreads
Qwen finished, it is +2.7 points (−3.3 to +7.5), a tie. It found three of the four scan-checked search terms: on
`836957/16` it wrote `虎刺退治`, dropping the `列` of `虎列刺退治`. It took 10.4 minutes for the 40 spreads, three at a
time, with a median of 15.5 seconds each. For a scholar with Meiji print and a Claude subscription, it is the first
reader to try; PaddleOCR-VL remains the reader that runs on the Mac without a network.

| Reader | Setting | Spreads with text | NES | Word F1 | Characters read | Search terms found |
|---|---|---|---|---|---|---|
| Claude Sonnet 5.5 (subscription, `claude -p`) | Panel prompt, Read tool | 40 / 40 | 82.48% | 89.13% | 14,965 of 15,347 | 3 / 4 |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | Card prompt `OCR:`, temperature 0 | 39 / 40 | 75.11% | 79.67% | 13,789 of 15,347 | 4 / 4 |
| Qwen3-VL 8B 4-bit (Mac, MLX) | Panel prompt, temperature 0 | 35 / 40 | 70.57% | 75.70% | 12,943 of 15,347 | 3 / 4 |
| Apple Vision | Japanese named (`ja-JP`) | 23 / 40 | 0.29% | 0.37% | 61 of 15,347 | 0 / 4 |

| Volume | Spreads | Claude Sonnet 5.5 mean NES | PaddleOCR-VL 1.6 mean NES |
|---|---|---|---|
| 1877 government notices (`835181`) | 14 | 85.3% | 81.6% |
| 1884 household guide and prevention song (`836957`) | 13 | 88.7% | 83.9% |
| 1878 hospital guide (`837084`) | 13 | 73.3% | 59.3% |

Per-page scores and speed: [`ext-n7-claude-sonnet.json`](ext-n7-claude-sonnet.json).

**Where the score goes.** Like the local readers, Sonnet keeps the old character forms the print uses (`條`, `醫`,
`傳`, `豫`) where the reference partly modernizes them, so NES understates a faithful reading here too. One spread
accounts for much of the remaining loss: on `837084/3` (4.1% NES) it transcribed the left leaf before the right one, so
the text is largely right but in the wrong order, and an order-sensitive score counts it as nearly all wrong. Vertical
Japanese reads right to left, so this is a real error for a reader who wants running text, though a search would still
find its words. The next lowest spreads are `835181/12` (60.7%) and `837084/5` (62.0%).

## Measurement card

- **Truth.** The N7 freeze's published Minna de Honkoku volunteer transcriptions, main text in vertical reading order
  with scan-checked spot corrections (ledger, "N7 Meiji freeze"). A full scholarly proofread is still pending. The
  reference modernizes some character forms and normalizes variant kana, so NES understates a reading faithful to the
  print, for every reader alike. No tested route drafted or touched the truth.
- **Selection.** The 40 frozen N7 spreads, drawn and frozen on 2026-12-06 before any reader saw them, by source volume
  and document type, never by a route's output. Sonnet 5.5 was chosen as the leading cloud reader the ledger named
  next, on the one subscription with weekly room on 2026-12-09 (Codex at 100%, Gemini at 99%, Claude at 19%). It is
  also the highest of the October cloud panel on the owner's 96.
- **Comparison.** The same 40 original JPEGs (2400 pixels wide) the other readers read, each copied unchanged into a
  scratch folder. The route is the OCR panel's subscription route (`ocr_cloud_full.call_claude`): Claude Code's own
  harness, the panel prompt, the image opened with the Read tool (which may resize it), no temperature or effort
  setting. Its panel score on the owner's 96 is therefore on the same scale: 95.96% NES
  ([`../ocr-panel-cloud.md`](../ocr-panel-cloud.md)). The answer is scored in the order the model wrote it, with the
  bench scorer (`ocr_panel_score.score`, `extension-v1` options; each CJK character counts as a word). One reading per
  spread; no harness errors.
- **Noise.** n = 40. A page bootstrap gives a 95% interval of 77.3% to 86.0% for the 82.48% mean. Paired with
  PaddleOCR-VL on all 40, the difference is +7.4 points (+1.4 to +13.5); with Qwen3-VL on all 40, +11.9 (+3.3 to
  +21.1), and +2.7 (−3.3 to +7.5) on the 35 Qwen finished. The cloud route has no temperature setting, so a rerun may
  differ; none was made. Speed is one run, three spreads at a time.
- **Scope.** One cloud reader, one prompt, whole spreads. Untested: Claude Fable, GPT and Gemini readers (their weekly
  allowances were spent), leaf-by-leaf crops (which might fix `837084/3`'s leaf order), and a reference with old
  forms folded. Training overlap with NDL releases or Minna de Honkoku is unknown (freeze audit).

Reproduce: `ArchiveProcessor/scripts/segbench/corpus/n7_claude.py run`, then `report` with the shared
`segbench/torch-env.sh` Python. Replies are cached per page in the bench cache under
`extension-v1/routes/claude-sonnet5.5`. API spend was $0 (Claude subscription), with no Colab or Xcode build.
