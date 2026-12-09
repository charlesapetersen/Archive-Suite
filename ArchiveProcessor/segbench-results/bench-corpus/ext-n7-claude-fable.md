# Claude Fable 5.1 on N7, Meiji Japanese vertical print (W52.bench-lang-script-expand, 2026-12-09)

**Verdict.** Claude Fable 5.1, read through the Claude subscription (`claude -p`) on the same route and prompt as
Sonnet 5.5, ties Sonnet as scored: text on all 40 spreads, 82.22% NES (95% interval 76.9–86.7%, word F1 87.33%) against
82.48%, paired −0.3 points (−6.4 to +6.2). It is the first reader to find all four scan-checked search terms, and it read
`837084/3`'s leaves in the right order (82.9% where Sonnet scored 4.1%). The tie hides two different readings. On five
spreads Fable also wrote the furigana (ruby) beside each word in parentheses, `大酒(たいしゆ)`, which the reference leaves
out, so those spreads score 33–49%. With kana-only parentheses removed, a diagnostic and not the headline, Fable reaches
87.28%, +4.8 points paired over Sonnet (+1.6 to +9.6). It is much slower: a median of 239 seconds a spread against
15.5, and nine times Sonnet's output tokens. For a scholar who wants the most faithful reading and can wait, Fable is
the stronger reader once its ruby habit is asked away; for a quick pass, Sonnet gives the same score in a tenth of the
time.

| Reader | Setting | Spreads with text | NES | Word F1 | Characters read | Search terms found |
|---|---|---|---|---|---|---|
| Claude Fable 5.1 (subscription, `claude -p`) | Panel prompt, Read tool | 40 / 40 | 82.22% | 87.33% | 16,569 of 15,347 | 4 / 4 |
| Claude Sonnet 5.5 (subscription, `claude -p`) | Panel prompt, Read tool | 40 / 40 | 82.48% | 89.13% | 14,965 of 15,347 | 3 / 4 |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | Card prompt `OCR:`, temperature 0 | 39 / 40 | 75.11% | 79.67% | 13,789 of 15,347 | 4 / 4 |
| Qwen3-VL 8B 4-bit (Mac, MLX) | Panel prompt, temperature 0 | 35 / 40 | 70.57% | 75.70% | 12,943 of 15,347 | 3 / 4 |
| Apple Vision | Japanese named (`ja-JP`) | 23 / 40 | 0.29% | 0.37% | 61 of 15,347 | 0 / 4 |

| Volume | Spreads | Claude Fable 5.1 mean NES | Claude Sonnet 5.5 mean NES |
|---|---|---|---|
| 1877 government notices (`835181`) | 14 | 89.6% | 85.3% |
| 1884 household guide and prevention song (`836957`) | 13 | 83.0% | 88.7% |
| 1878 hospital guide (`837084`) | 13 | 73.4% | 73.3% |

Per-page scores and speed: [`ext-n7-claude-fable.json`](ext-n7-claude-fable.json).

**Where the score goes.** The five ruby spreads are `837084/7` (32.5%), `836957/17` (41.2%), `836957/19` (41.8%),
`837084/15` (45.2%) and `837084/11` (48.6%); Sonnet scored 74–90% on each. On them Fable read the main text well and
added the printed readings, sometimes two per word (`糞尿血汁(フンネウケツジウ/クソユバリチノシル)`), which is why it read
more characters than the reference holds. It also kept running heads and folio numbers (`傳染病豫防法`, `廿八`) that the
reference drops, and on the prevention song it wrote each verse's initial kana on its own line. Neither the ruby nor the
heads are misreadings; the panel prompt does not say to leave them out, and the reference rules (ledger, "N7 Meiji
freeze") do. Like the other readers, Fable keeps the old forms the print uses (`條`, `醫`, `傳`, `豫`). Its best gain
over Sonnet is `837084/3`, where it kept the right-to-left leaf order (+78.8 points), then `835181/12` (+26.1).

## Measurement card

- **Truth.** The N7 freeze's published Minna de Honkoku volunteer transcriptions, main text in vertical reading order
  with scan-checked spot corrections (ledger, "N7 Meiji freeze"); ruby, running titles and folio numbers excluded. A
  full scholarly proofread is still pending. The reference modernizes some character forms, so NES understates a reading
  faithful to the print, for every reader alike. No tested route drafted or touched the truth.
- **Selection.** The 40 frozen N7 spreads, drawn and frozen on 2026-12-06 before any reader saw them, never by a route's
  output. Fable 5.1 was the remaining untested Claude reader named in the Sonnet report's scope; the GPT and Gemini
  subscriptions had no weekly room.
- **Comparison.** The same 40 original JPEGs, copied unchanged into a scratch folder, on the same route as Sonnet
  (`ocr_cloud_full.call_claude`: Claude Code's harness, the panel prompt, the image opened with the Read tool, no
  temperature or effort setting). Scored in the order the model wrote it with the bench scorer
  (`ocr_panel_score.score`, `extension-v1` options). One reading per spread; no harness errors. The ruby-stripped figure
  removes only parenthesized runs of kana, slashes and spaces from both Claude readers' answers (Sonnet wrote none) and
  is reported as a diagnostic, not a score; it does not remove the running heads, so it still understates Fable a little.
- **Noise.** n = 40. A page bootstrap gives 76.9% to 86.7% for the 82.22% mean. Paired with Sonnet, −0.3 points (−6.4 to
  +6.2), a tie; with PaddleOCR-VL, +7.1 (+0.4 to +14.1); with Qwen3-VL on the 35 it finished, +2.9 (−2.4 to +7.4), a tie.
  Ruby-stripped against Sonnet, +4.8 (+1.6 to +9.6). The route has no temperature setting, so a rerun may differ; none was
  made. Speed is one run, three spreads at a time: 196 minutes of reading in all, 617,566 output tokens.
- **Scope.** Whole spreads and the panel prompt only. Untested: a prompt that says to leave out ruby, running heads and
  folio numbers (which would turn the diagnostic into a score), leaf-by-leaf crops, GPT and Gemini readers, and a
  reference with old forms folded. Training overlap with NDL releases or Minna de Honkoku is unknown (freeze audit).

Reproduce: `ArchiveProcessor/scripts/segbench/corpus/n7_claude.py run --model fable`, then `report --model fable` with
the shared `segbench/torch-env.sh` Python. Replies are cached per page in the bench cache under
`extension-v1/routes/claude-fable5.1`. API spend was $0 (Claude subscription), with no Colab or Xcode build.
