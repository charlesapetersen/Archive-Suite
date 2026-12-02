# W46.model-sweep — A04's own cell: Gemini 3.1 Flash-Lite on the whole TABME++ stream

`seg-tabme-gateway.md` left one question open. A04 reports boundary F1 0.863 for Gemini 3.1 Flash-Lite, zero-shot,
on text alone with K = 7 windows over TABME++'s test split. Does our harness (page order, OCR text, the gateway's g1
prompt, combine and assemble) reproduce that number? The Stanford relay still serves no 3.1 Flash-Lite for this
account (its December 1 catalogue), so the run went through OpenRouter. TABME++ is public, and the owner's rule for a
model the relay lacks is to use another supported route and not ask the relay for it.

Source: `seg-tabme-a04.json`, written by `scripts/segbench/model_sweep_a04.py score`. We ran the frozen request set
`model_sweep_relay.a04_requests` (verified November 30): 2,080 stride-three K = 7 text windows over 6,237 pages and
6,236 gaps, the g1 prompt and schema, temperature 0, reasoning low, JSON mode and 4,096 output tokens. The only
changes were the model ID and OpenRouter's routing fields. We pinned revision
`google/gemini-3.1-flash-lite-20260507`. The first 41 calls (the smoke and a 40-window costing sample) ran on Google
Vertex's standard tier. That sample projected $5.42 for the stream, more than the arm's $4.25 allocation, so the other
2,039 calls ran on Google AI Studio's Flex tier. It serves the same revision at half the price. 2,074 replies parsed
and 6 hit the output cap (each votes 0.5 on its gaps, as everywhere else). **$2.85** was charged against the
allocation. OpenRouter billed $2.836. The other $0.017 is one call whose connection failed: its reservation is kept as
its charge, and its window was sent once more.

## Results (the whole stream: 2,238 documents, 6,236 decisions)

| Route | Boundary F1 (95% interval) | Pages in exact document | Doc F1 | False splits | False merges |
|---|---|---|---|---|---|
| Gemini 3.1 Flash-Lite, text only (OpenRouter) | **0.860** (0.842-0.877) | 66.8% | 0.737 | 703 | 20 |
| Trained 4B, images and text | 0.820 (0.799-0.840) | 61.6% | 0.684 | 965 | 14 |
| Trained 2B, images and text | 0.814 (0.795-0.834) | 57.5% | 0.664 | 1,007 | 10 |
| 27B teacher, text only | 0.809 (0.788-0.830) | 59.8% | 0.666 | 1,037 | 12 |
| 27B teacher, images and text | 0.768 (0.745-0.791) | 54.9% | 0.615 | 1,341 | 7 |
| Every page a new document | 0.528 | 19.5% | 0.287 | 3,999 | 0 |
| A04, Gemini 3.1 Flash-Lite, text, K = 7 (published) | 0.863 | — | — | — | — |

Paired over the same 2,000 bootstrap draws over truth documents (seed 46), boundary F1 points against Flash-Lite:
4B −5.4 to −2.6, 2B −5.9 to −3.2, teacher text −6.4 to −3.8, teacher images −10.7 to −7.7.

**On the stream's first 504 pages (203 documents), matched to Gemini 3.7 Flash's text arm through the gateway:**
3.7 Flash 0.898 (0.852-0.940), Flash-Lite 0.857 (0.786-0.924), teacher text 0.848. Flash-Lite less 3.7 is −9.8 to
+0.4, a tie on this cut. The 3.7 replies were matched by their recorded window spans, because the staged OCR text
their request keys need has been cleared from the bench cache. The rebuilt 3.7 row reproduces
`seg-tabme-gateway.json` exactly (the scorer checks this).

## What it shows

1. **Our harness reproduces A04.** On A04's own setting we measure 0.860 against its published 0.863, well inside
   our interval (0.842-0.877). Our page order, OCR text and prompt do not explain why the open models trail on
   TABME++. `seg-tabme-gateway.md` finding 3 reached this by inference from a subset. This run measures it.
2. **The cheap cloud model leads every open model on clean typed scans, at 2.6 to 10.7 points.** All four paired
   intervals exclude zero and lie outside the 1.6-point open-model rerun floor. Most of the gap is false splits:
   703 for Flash-Lite against 965 to 1,341 for the open models. Flash-Lite trades this for more false merges (20
   against 7 to 14).
3. **Flash-Lite against 3.7 Flash is a tie on the subset this can be measured on.** 3.7 Flash leads by 4.1 points,
   but the interval reaches zero. This changes no route: the app's cloud segmentation voter stays where
   `seg-window-gateway.md` put it.
4. **Cost.** $1.37 per 1,000 windows on the Flex tier, measured. At the standard tier the measured tokens price at
   about $5.6 for the stream, which is $2.7 per 1,000. Reasoning at "low" was 47% of completion tokens.

## Measurement card

- **Truth.** TABME++'s own document ids (`bevaya/TABMEpp` at revision 46747c21). The dataset authors made them from
  the Truth Tobacco Industry Documents. No route under test drafted them. The owner checked nothing here, and the
  set is public.
- **Selection.** The whole test split, in the dataset's shard order, frozen on November 5 (stream SHA-256
  `241d4b23…`). No route chose any page.
- **Comparison.** The same 2,080 windows and the same text as the Sherlock arms' text-only pack. The prompt is the
  gateway's g1 rewrite, the same one Gemini 3.7's text arm used, with the same combine, assemble and scorer. Flash-Lite
  ran on two Google tiers of one pinned revision. The first 41 windows are standard-tier and the rest are Flex. The
  tiers differ in priority and price, not in model. Both OCR sets: this is a segmentation result on a public set, and
  the owner's 96 are OCR pages, so there is no owner-set half. The owner's boxes are scored separately
  (`seg-window-gateway.md`).
- **Noise.** n = 2,238 documents, paired bootstrap intervals as above. Gemini has no rerun floor on this set, and
  the open-model floor is 1.6 points on Lincoln. One run.
- **Scope.** This settles whether the harness agrees with A04. It does not show how Flash-Lite would do on the
  owner's photographed boxes, which was not run. It does not measure Flash-Lite with images. It does not measure
  Gemini 3.8 Flash, the dating or rotation comparisons (owner pages; see `W46.model-sweep-owner-gemini`), or
  standard-tier latency.
