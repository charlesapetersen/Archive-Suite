# Gemini 3.7 Flash on the Mac segmentation teacher request

2026-12-06 · W47.wh-seg-kit-c3-teacher-v2

**Close the paid relabel investigation.** Gemini 3.7 Flash clears the teacher thresholds on
Sasha and the Illustrated Review. GPT-6.2 Sol already matched or exceeded Gemini's gap accuracy
on every box via the signed-in subscription at $0 in API charges. Gemini made fewer false
merges on Sasha and the Illustrated Review, with no clear paired advantage over Sol on either
box. Seed 47 remains the challenger for the planned blind evaluation. The Mac student's Sasha
shortfall is still open as an evaluation finding. A new training run would be needed to
establish whether using either stronger teacher improves the Mac student.

## Exact-request teacher check

| Box | Correct gaps | Gap accuracy | False splits | False merges | Pages in an exact group | Failed windows |
|---|---:|---:|---:|---:|---:|---:|
| Sasha | 170/175 | 97.14% | 4 | 1 | 85.06% | 0 |
| Illustrated Review | 140/146 | 95.89% | 6 | 0 | 91.16% | 0 |
| SC0122 | 187/188 | 99.47% | 0 | 1 | 97.21% | 0 |

Gemini answered all **179/179** windows with usable cues and reached **97.64%** pooled
gap accuracy. On these same inputs, Sol reached **98.23%** and the Qwen3.6 teacher reached
**91.94%**. Gemini cleared the 89.7% Sasha and 93.0% Illustrated Review targets. Sol reached
98.29%, 96.58% and 99.47% on Sasha, the Illustrated Review and SC0122 respectively.
[Qwen3.6 teacher check](seg-kit-c3-teacher.md) · [GPT-6.2 teacher check](seg-kit-c3-chatgpt.md).

The older Gemini Sasha result used the g1 request. The older Illustrated Review result used
g2. The new figures use the original local c3 request on all three boxes. The recent matched
GLM-5.3 Flash repeat lost 4.62 points in exact pages without review on the Stanton and RG165
test boxes. That comparison illustrates the risk of choosing a paid teacher on one run, and
measures a different route and panel. [Gemini g2](seg-magazine-rule.md) · [GLM repeat](seg-glm-c3-rerun.md).

| Gemini minus reference, paired 95% intervals in percentage points | Gap accuracy vs Qwen3.6 | Exact pages vs Qwen3.6 | Gap accuracy vs Sol | Exact pages vs Sol |
|---|---:|---:|---:|---:|
| Sasha | +4.86 to +15.64 | +16.85 to +59.66 | -3.41 to +1.12 | -4.07 to +11.30 |
| Illustrated Review | +1.37 to +11.64 | +3.38 to +28.77 | -2.74 to +1.37 | -10.20 to +1.36 |
| SC0122 | -1.05 to +3.19 | -5.78 to +24.28 | +0.00 to +0.00 | +0.00 to +0.00 |

**Spend.** The authenticated Stanford catalogue confirmed $0.75 per million input tokens and
$3.75 per million completion tokens before the run. All 179 successful calls had gateway price
headers and cost **$1.894436** on 2,193,690 input and 66,445 completion tokens.
Six proxy connection failures were retried once after their original request timeout, with all
six prior allowances retained. The ledger accounts for **$2.108027**
including those reserves, below the $6 run cap and $7 item ceiling.
[Stanford AI API Gateway](https://uit.stanford.edu/service/ai-api-gateway).

## Qwen3.6-distilled Mac 2B

| Screen | Seed 41 | Seed 47, selected | Reference |
|---|---:|---:|---|
| Sasha, correct gaps | 86.86% | 88.00% (154/175) | Shipped 2B 89.7% (157/175) |
| Sasha, pages in exact groups | 41.01% | 48.31% | Shipped 2B 37.4% |
| Illustrated Review, correct gaps | 88.36% | 86.99% | Shipped 2B 72.6%, Qwen3.6 teacher 89.7% |
| SC0122, correct gaps | 97.34% | 97.34% | Qwen3.6 teacher 98.4% |
| DEV, boxes at ≥98% exact after review | 2/3 | 2/3 | Leave-one-box-out, mean logit plus window disagreement |
| TEST, boxes at ≥98% exact after review | 2/2 | 2/2 | Stanton and RG165 both 100.0%, threshold frozen on DEV |
| TEST, checks per 100 pages | 46.0 | 43.3 | Shipped 2B 71.6–79.3 |
| Lincoln II public holdout, correct gaps | 79.51% | 83.61% | Seed 47 55.64% exact pages, seed 41 49.42% |
| Preliminary 93-gap Mac MLX pilot | 75.27% | 86.02% | Shipped 2B 88.17%, seed 47 zero false merges vs one shipped |

Seed 47 passed the original challenger screen and beat its teacher on Sasha. It missed the
separate 89.7% handwriting target by three gaps. Its selected calibration reached the 98%
per-box target on both test boxes and two of three development boxes. The screen reports Lincoln
II and the preliminary pilot. The 2,436 windows from 21 reserved training holdout collections
have no aggregate score in that screen. The broader blind evaluation is tracked by
`W46.seg-general-eval-ship`. [Student screen](seg-kit-c3-screen.md) · [Shipped 2B reference](seg-boxes-score-local.md).

## Relabel scope

- 6,000 frozen selected windows. The Qwen3.6 build kept 4,951, omitted 1,043 with more than two
  masked gaps and omitted six without usable c3 replies.
- 2,236 of the kept windows had at least one masked gap. Another 314 had a tag-disagreeing answer
  that was retained under the article-split exception. A window counted once even if multiple
  gaps qualified. Including all 1,049 omissions gives **3,599** windows for the tag-disagreement
  pass, or **3,285** for the mask-and-omission pass alone.
- A read-only Finder tag check on 30,085 distinct selected PDF paths found 19 pages tagged
  `Handwritten` in one collection, with no tag-read errors. Those page tags directly touch 11
  windows. Adding just those windows takes the tag-disagreement pass to **3,607**. Taking all
  443 selected windows from the tagged collection gives **3,895** unique windows after overlap.
  The Finder tag is a proxy for scope. Untagged handwriting can be present elsewhere.
- The current label builder uses a c1 reply from the **same teacher** to establish the
  article-split exception. A like-for-like run therefore needs two calls per window. A c3-only
  arm could keep previously accepted article exceptions and require separate evidence for new
  ones. Its cost is shown for comparison and its label rule would differ from the shipped recipe.

## Projected Gemini relabel costs

| Scope | Unique windows | c3-only calls | c3-only estimate | Same-teacher c1 + c3 calls | Paired estimate |
|---|---:|---:|---:|---:|---:|
| Masks and omissions | 3,285 | 3,285 | $32.95 | 6,570 | $65.67 |
| Tag disagreements and omissions | 3,599 | 3,599 | $36.13 | 7,198 | $72.01 |
| Disagreements, omissions and directly tagged handwriting | 3,607 | 3,607 | $36.21 | 7,214 | $72.16 |
| Disagreements, omissions and the tagged collection | 3,895 | 3,895 | $39.21 | 7,790 | $78.14 |
| Full selection | 6,000 | 6,000 | $60.18 | 12,000 | $119.93 |

The estimates apply the verified rates to each frozen request's image count and prompt byte length.
The input model fitted to the 179 billed c3 requests uses about 252 tokens of overhead, 1,162
tokens per image and 0.223 tokens per prompt byte, with a mean absolute fit error of 216 tokens.
Completion usage is estimated from image count with a mean absolute fit error of 24 tokens.
The estimate uses the c1 prompt's own byte length and assumes the same completion profile.
It excludes retries, price changes, retraining and the completed check. The paired estimate for
all 6,000 windows is about $120 and supersedes the earlier rough $67 estimate. The paired
3,895-window target is about $78. A gain at those prices is unproven, and Sol already qualifies
as a potential teacher at $0 in API charges. Subscription capacity for a larger relabel and
student gains would still need to be measured.

## Measurement card

- **Truth.** Sasha and the Illustrated Review use the locked owner-reviewed labels. SC0122 includes
  teacher-drafted truth and is an agreement diagnostic. The gap scores exclude unsure gaps and
  the exact-group scores use resolved document pages.
- **Selection.** The frozen W47 teacher-check pack contains 179 seven-page windows at stride
  three, with shorter windows at folder edges, spanning 527 photos across the three boxes.
- **Comparison.** Gemini received the same verbatim c3 text, cached Apple Vision OCR and 1024-pixel
  JPEGs in the same page order as Qwen3.6 and Sol. The gateway used temperature zero, low
  reasoning, JSON mode and a 4,096-token cap. Qwen3.6 used temperature zero with thinking off.
  Sol used low reasoning and provider-managed settings. The shared scorer combines overlapping
  votes. Sol's one twice-invalid SC0122 response uses the existing neutral vote. Gemini replies
  also passed the training target's non-empty cue check.
- **Noise.** Intervals resample documents in pairs for 4,000 draws per box, seed 46. There is no
  matched c3 rerun for Gemini or Sol. The sample intervals cover document mix uncertainty in
  these boxes.
- **Scope.** The result qualifies teachers on a small screen. The Illustrated Review informed
  the article rule. Transfer to a student, other handwriting collections and blindly judged
  grouping or review time remains unmeasured.

The private rehearsal cache under `W47.wh-seg-kit-c3-teacher-v2` retains the ledger, raw replies,
scoring and cost scripts, and aggregate replay inputs. The repository carries aggregate results.
