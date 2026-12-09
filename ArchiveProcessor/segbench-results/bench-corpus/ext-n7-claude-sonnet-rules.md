# Claude Sonnet 5.5 on N7 with the reading rules in the prompt (W52.bench-lang-script-expand, 2026-12-09)

**Verdict.** Telling Sonnet 5.5 the N7 reference's reading rules (right leaf first, columns right to left, leave out
furigana, running titles and folio numbers, keep old character forms) moves it from 82.48% to 84.16% NES, but the
paired gain is +1.7 points (95% interval −2.2 to +7.1), a tie. Almost all of it is one spread: `837084/3`, where the
panel-prompt run read the left leaf first (4.1%) and this run read it in order (88.1%). That spread alone is worth
+2.1 points of the mean, so across the other 39 the rules prompt is level or slightly behind. It found two of the four
search terms against three: on `835181/4` it wrote `虎列剌` (the look-alike `剌`) for `虎列刺`. The prompt does help the
weakest volume, the 1878 hospital guide (80.7% against 73.3%), and the panel prompt stays the better choice for the
1877 notices and the 1884 household guide. Fable 5.1, whose ruby habit the rules line was written for, has not yet
been run with it.

| Reader | Setting | Spreads with text | NES | Word F1 | Characters read | Search terms found |
|---|---|---|---|---|---|---|
| Claude Sonnet 5.5 (subscription, `claude -p`) | Panel prompt + N7 reading rules, Read tool | 40 / 40 | 84.16% | 89.07% | 14,565 of 15,347 | 2 / 4 |
| Claude Sonnet 5.5 (subscription, `claude -p`) | Panel prompt, Read tool | 40 / 40 | 82.48% | 89.13% | 14,965 of 15,347 | 3 / 4 |
| Claude Fable 5.1 (subscription, `claude -p`) | Panel prompt, Read tool | 40 / 40 | 82.22% | 87.33% | 16,569 of 15,347 | 4 / 4 |
| PaddleOCR-VL 1.6 bf16 (Mac, MLX) | Card prompt `OCR:`, temperature 0 | 39 / 40 | 75.11% | 79.67% | 13,789 of 15,347 | 4 / 4 |

| Volume | Spreads | Sonnet, rules prompt | Sonnet, panel prompt | Fable, panel prompt |
|---|---|---|---|---|
| 1877 government notices (`835181`) | 14 | 84.3% | 85.3% | 89.6% |
| 1884 household guide and prevention song (`836957`) | 13 | 87.4% | 88.7% | 83.0% |
| 1878 hospital guide (`837084`) | 13 | 80.7% | 73.3% | 73.4% |

Per-page scores and speed: [`ext-n7-claude-sonnet-rules.json`](ext-n7-claude-sonnet-rules.json).

**Where the score moves.** Gains: `837084/3` (+84.0 points, leaf order), `837084/5` (+20.7), `836957/10` (+12.1),
`835181/9` (+6.6). Losses: `837084/7` (45.6% against 74.3%), where the reading starts at a column in the middle of the
leaf and returns to the first columns later; `835181/4` (67.8% against 83.6%), where a later notice's heading is
placed before the end of the one above it, besides the `剌` term; and `836957/19` and `836957/18` (−14.2 and −11.5). So
the rules fix one whole-leaf order error and trade a few column-order slips elsewhere; the run has no temperature
setting, so some of that trade may be run-to-run noise. The answers are shorter, as asked: 14,565 characters against
14,965, and no running heads.

## Measurement card

- **Truth.** The N7 freeze's published Minna de Honkoku volunteer transcriptions, main text in vertical reading order
  with scan-checked spot corrections (ledger, "N7 Meiji freeze"); ruby, running titles and folio numbers excluded. A
  full scholarly proofread is still pending, and the reference modernizes some character forms, so NES understates a
  faithful reading for every reader alike. No tested route drafted or touched the truth.
- **Selection.** The 40 frozen N7 spreads, drawn and frozen on 2026-12-06 before any reader saw them. The prompt
  variant was chosen from the Fable report's scope (its ruby and running heads), not from this run's output.
- **Comparison.** The same 40 original JPEGs, copied unchanged into a scratch folder, on the same route as the panel
  runs (`ocr_cloud_full.call_claude`, Claude Code's harness, the image opened with the Read tool). The only change is
  the prompt: the reading rules placed before the panel prompt, and the panel prompt's "including headers, footers,
  citations…" clause replaced with "within the rules above". The rules name no page, word or answer
  (`n7_claude.py`, `RULES`). Scored with the bench scorer (`ocr_panel_score.score`, `extension-v1` options).
- **Noise.** n = 40. A page bootstrap gives 81.0% to 86.9% for the 84.16% mean. Paired with the panel-prompt Sonnet
  run, +1.7 points (−2.2 to +7.1), a tie; with Fable, +1.9 (−2.0 to +6.2), a tie; with PaddleOCR-VL, +9.0 (+3.8 to
  +15.5). One run each; the route has no temperature setting, so a rerun may differ and no rerun floor is measured.
  Speed: median 16.2 s a spread, 11.0 minutes of reading three at a time, 66,578 output tokens.
- **Scope.** Sonnet and whole spreads only. Untested: Fable with the same rules (the case they were written for),
  leaf-by-leaf crops of the hospital guide, GPT and Gemini readers, a second run of either prompt to size the
  run-to-run spread, and a reference with old forms folded. Training overlap with NDL releases or Minna de Honkoku is
  unknown (freeze audit).

Reproduce: `ArchiveProcessor/scripts/segbench/corpus/n7_claude.py run --model sonnet --prompt rules`, then
`report --model sonnet --prompt rules` with the shared `segbench/torch-env.sh` Python. Replies are cached per page in
the bench cache under `extension-v1/routes/claude-sonnet5.5-rules`. API spend was $0 (Claude subscription), with no
Colab or Xcode build.
