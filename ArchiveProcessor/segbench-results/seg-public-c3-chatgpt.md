# GPT-6.2 Sol segmentation on CREST and the Lincoln Papers

GPT-6.2 Sol ran through the signed-in Codex CLI at low reasoning effort on 2026-12-12. The ChatGPT subscription run incurred $0 in additional charges.

| Box | Windows | Pages in exact documents | False splits | False merges | Boundaries found | PQ | Kappa | MNDD |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| CREST | 44 | 113/128 (88.3%) | 1 | 0 | 29/29 | 0.982 | 0.978 | 1 |
| Lincoln | 88 | 256/261 (98.1%) | 2 | 0 | 77/77 | 0.970 | 0.982 | 2 |

On Lincoln, Sol put 98.1% of pages in exact documents, compared with 90.4% for Claude Sonnet 5.5 c1. Their exactness on resolved pages was 99.2% and 91.2%, respectively. Sol's boundary F1 was 0.987 and its PQ was 0.970. Claude's boundary F1 was 0.987 and its PQ was 0.983.

## Collection

- **CREST.** 44 valid windows from 46 replies, including 2 invalid replies. Median time per valid reply was 9.5 seconds.
  Codex reported 1,845,550 input tokens (618,112 cached) and 16,851 output tokens on 46 replies. Input includes the CLI's own context.
- **Lincoln.** 88 valid windows from 91 replies, including 3 invalid replies. Median time per valid reply was 9.4 seconds.
  Codex reported 3,423,294 input tokens (1,455,104 cached) and 33,881 output tokens on 91 replies. Input includes the CLI's own context.

[Public box selection and audit](public-segmentation.md). [Other hosted runs](seg-lincoln-gateway.md).

## Measurement card

- **Truth.** The initial audit checked every supplied page against the ten document rules. The frozen manifests incorporate the owner's rulings on disputed gaps. Four unsure gaps on CREST and three on Lincoln are excluded from the boundary counts. Exact-document scores use each route's own call at those gaps.
- **Selection.** All 132 windows across the two frozen public boxes, covering 128 CREST pages and 261 Lincoln Papers pages. Seven-page windows at stride three with the existing short end windows.
- **Comparison.** Prompt c3 adds the article-within-issue rule to the established c1 request. Each request uses the backed-up 1600-pixel benchmark thumbnails in page order with cached Apple Vision text. Truth labels and catalogue counts stay with the scorer. It combines overlapping gap votes and uses the model's photo labels. Existing Claude and Gemini rows vary in prompt and route.
- **Noise.** One validated collection per window gives a single-run estimate. Response time is end-to-end CLI time for a successful reply.
- **Scope.** These two selections measure document segmentation on the supplied public pages.
