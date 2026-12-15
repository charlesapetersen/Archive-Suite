# 13. The solver's profile test cases

The plan's five user profiles (`00-plan.md` §"The user profiles") are not written up as recommendations; they are the
test cases the settings solver must pass when run on the app's table, `settings-routes-app.json` (only the rows the
Processor can run or use; every measured row stays in `settings-routes.json` and on ArchiveOCRBench, owner 2026-11-24,
`W49.proc-pipeline-prune-ok` 3), with each profile's interview answers
(owner, 2026-11-06). Each stage note's section 9 gives the per-stage expectations with the row and figure that decide
them; this file collects the cross-stage cases, applies the owner's calls of 2026-11-06 (`14-owner-calls.md`), and adds
the router cases the integration plan's stage 4 asked for. `W46.settings-solver` turns each case into a test; a case
marked "pending" names the item whose figure it waits for and is a skipped test until then.

Conventions: answers are the general and collection interviews' (`12-settings-design.md` §3.1-3.2); the mix is the
owner's 96 (typewritten 50, printed 28, handwritten 16) unless named; ceiling none, hours 8, preference "best
measured", priorities reading, finding documents, dates, names unless named; ties under each stage's `noise.tie` go to
the cheaper route, judged against the best feasible route only, faster wins among equal cost, no chaining (note 04 call
7.7). The tie is the practical floor alone (owner, 2026-11-24, `W49.proc-pipeline-prune-ok` 4): for reading the pair's
paired gap in `ocr-pair-matrix.json` under 0.5 NES points, for every route family, kind and set; for segmentation a
paired gap of test-box pages exact under 2.0 points. The paired interval is shown and makes no tie, so an underpowered
interval never hands a pick to the weaker route. (Before: reading 0.49 hosted, 0.00 between Mac routes, per kind 0.42,
0.24, 0.60, and the 895's stratum leader; segmentation the interval holding 0.) A pick names the row id in the stage note's section 4; a reading
pick also names its pair entry (W46.pairs-redecide).

## A. Skipped interviews (owner call 3)

Answers: none; the Mac's memory and the Keychain are read. Expected: the "Free, on this Mac" fill whatever keys are
detected; detected keys and plans listed on the sheet, none spent. Picks: as case B1 for the Mac's memory. Mixed
switch off; straighten on; the reading-copy and OCR-input rules of notes 01 and 02; no entity extraction on the Mac
until names are ranked.

Segmentation figures below were rescored by W46.seg-common-support on the same 325 of 330 document pages. Checking cost retains all 363 photographed pages and flagged unknown gaps; bounds on all document pages are separate in options.md. The profiles below keep their picks. Two untested profiles move, both on one 16-page gap: on the 325 pages text alone has 285 exact and GLM-5.3 Flash and the cluster 4B 269 each, 4.9 points against a 5.0 floor (twice g1's 8-page spread, rounded 2.5), where on 330 pages the same 16 pages read 4.85 against 4.8. So a Gemini plus OpenRouter key picked `glm5.3-flash` ($1.16) over `gemini3.8-flash-text` ($1.68), and a cluster plus a Gemini key picked `seg-qwen3.5-4b-cluster` ($0). The move followed the denominator and the owner's tie construction, not a measured change in either route. Since the 2-point floor (owner, 2026-11-24) neither stands: text alone is +4.9 over GLM ([−4.0, +14.4], seg-pair-ties.md), beyond the floor, so the Gemini plus OpenRouter key picks `gemini3.8-flash-text`; the cluster 4B is a bench row (the app runs no segmentation on a cluster), so the cluster plus a Gemini key picks `gemini3.8-flash-text` too. SettingsSolverTestDriver asserts both.

## B. A laptop only, open weights

**B1. 16 GB, no key, no plan, no cluster, downloads allowed.**
- Reading: `lightonocr-3-4b-mlx8` for typewritten, printed, and handwritten pages. It fits the 8-hour limit for 1,000
  pages. With Best accuracy, $0, and 40 hours, the typewritten and printed test batch picks `qwen3.5-9b-mlx4`.
  At $0 and one hour, `apple-vision` fits and the Advisor explains the additional time needed for Qwen3.5 9B.
  With downloads declined, handwriting is flagged "needs a download or a key".
- Cascade: `casc-free-fail` only once a Mac escalation stage exists (pending the cascade rows' Mac memory per tier,
  note 10 §8); until then it is a bench row, not in the app's table, and there is no cascade pick.
- Layout (note 03): `pp-doclayoutv3` regions on newspapers only (794 MB RSS); whole page elsewhere; never on
  handwriting or registers.
- Segmentation (note 07 §9): `manual` fits in the time remaining after reading. The measured `seg-qwen3.5-2b-8bit`
  route needs about 1.67 hours for 1,000 pages, which would take the batch past eight hours.
- Dating (note 08 §9): steps 1 and 4 `vision-rules-t3` (48.1 not in text, 85.7 in text), the route the app runs: the
  Vision 2B chooser `vision-2b-chooser-t3` (47.3, 89.9) is a bench row the app does not run (owner 2026-11-24, call 3).
  Every propagated year Date Uncertain with its source document; no step 2 (`qwen3-vl-8b-image-mac` is not offered automatically,
  only by its Advanced switch, W47.wh-date-8b-image: its quotes add no year on the traces, W46.date-route-pipeline-8b, nor on this route, W46.date-8b-local-baseline).
- Entities (note 09 §9, owner call 11): nothing unless names are ranked; when ranked, `qwen3-vl-8b-mac` on typed and
  printed correspondence over Vision text, sender hidden; `none` on handwriting and non-correspondence.
- Placement (note 05): Vision's own lines on print; on handwriting the text page, since the hand layer is an Advanced
  opt-in, off by default (owner 2026-11-24, `W49.proc-pipeline-prune-ok` 1; when on: kraken blla lines with alignment,
  gate 0.90, text page fallback); the hand route fits 16 GB (8.51 GB measured plus the headroom, `place-hands-cost.md`) and not 8 GB.
- Kit (note 12): no row.

**B2. 32 GB and 64 GB.** Identical picks to B1 until `W46.ocr-mac-27b`, `W46.date-mac-27b` and
`W46.ent-local-shipped-prompt` measure a 27B-class reader on a Mac; the solver must not borrow cluster rows' figures
for a Mac tier (note 08 §9).

**B3. 8 GB.** The downloadable readers exceed the available memory after reserving headroom. `apple-vision` reads
typed and printed pages and handwriting is flagged. Segmentation `manual`. Dating `vision-rules-t3` (48.1, 85.7).
Entities `none`.

**B4. B1 with "this batch stays on the Mac" on and a Gemini key present (owner call 2).** Every cloud and plan row
hollow with the reason "stays on the Mac"; picks as B1.

## C. An OpenRouter key, with Gemini and Claude excluded

- Reading: `gpt5.4-mini` ($5.55 per 1,000 pages, 95.32 answered) leads `qwen3.8-flash` by +0.65 [−1.25, +2.70]
  (n 91) and `qwen3.6-27b` by +0.53 [−0.61, +1.92] (n 93) on owner96/all/answered. Both gaps clear the 0.5-point floor.
  Its refusals go to `qwen3.6-27b`. With fallback off, the solver uses strict scores and picks `qwen3.6-27b` ($1.94),
  which ties GPT-5.4 Mini at −0.43 [−3.47, +2.71] (n 95) and costs less. The cheaper `qwen3-vl-235b` trails
  GPT-5.4 Mini by 0.84 points on the strict comparison. Handwritten: `qwen3.6-27b` (hands16 92.61);
  `mistral-large4`, which tied it (−0.42 [−1.45, +0.68], n 16,
  owner96/hands16/strict) at $2.69, is a bench row (no pinned OpenRouter route), and every other OpenRouter route
  without Gemini trails beyond the floor (note 04 §9 profile 2). Not pending: every OpenRouter route has a hands16 figure.
- Segmentation: `glm5.3-flash` (85.2% on c3, the mean of four matched runs; $1.17) on both 16 GB and 8 GB Macs: its
  2.46 points over the 2B (82.8%) clear the 2-point floor (+2.46 [−4.23, +9.21] paired, 07 §3), where the interval tied
  them and the free 2B won on a 16 GB Mac.
- Dating: steps 1 and 4 `gemini3.7-flash-trace-neigh` only if the key reaches Gemini, else the Mac route of B1 (no
  trace row for an OpenRouter-only model; pending `W46.date-route-pipeline`).
- Entities: `qwen3.6-27b` (sender 0.62) on correspondence, extracted always on a cloud route, shown when names rank;
  where the Mac's 8B fits (16 GB, downloads allowed) it ties the 27B (0.58, ENT-1) and is free, so the 8B
  (W46.settings-solver).

## D. Premium API or plans

**D1. A Gemini key.** Reading `gemini3.8-flash` ($3.22, batch $1.61, 96.76 answered) leads `gemini3.1-pro`
(96.51 answered, $21.92) on the paired pages by +0.25 [−0.58, +1.04] (n 93, owner96/all/answered) and costs less.
Handwritten `gemini3.8-flash` is labelled "conditional on the truth" (OCR-1). Segmentation
on both 16 GB and 8 GB Macs `gemini3.8-flash-text` (87.7%, $1.68): its 4.9-point lead over the free 2B's 82.8
on c3 clears the 2-point floor (+4.9 [−0.6, +10.9], seg-pair-ties.md). With an OpenRouter key as well, text alone stays: `glm5.3-flash`
(85.2% on c3, the mean of four matched runs, $1.17) trails it by 2.46 points, beyond the floor (on its first run alone
GLM tied and won on cost, W47.wh-seg-c3-settings). Text alone is ahead
of `gemini3.8-flash` (87.4%, 84.6-89.8% over three window offsets, $3.61; 25.3 checks per 100 pages, 25.3-29.2; 100.0%
after checking; prompt g2, every figure Gemini 3.7's g2 answers, W46.seg-magazine-rule-app, W46.seg-g2-offsets), which
the user may choose, with the card showing Gemini 3.7's figures labelled as 3.7's (owner call 8). Dating step 1 `gemini3.8-flash-oneshot`, step 2 `gemini3.7-flash-image`
on documents with no year in the text ($2.75 per 1,000, 5.3 s), step 4 `gemini3.7-flash-trace-neigh`. Entities
`gemini-entity-feature`, the entity feature's own prompt on the first 8,000 characters (owner calls 10 and 18; sender
0.81, $4.39 per 1,000, 5.9 s, `ent-8k-paired.md`), extracted always, shown when ranked; `gemini-tagging-place` is a bench row, not in the app's table. Cascade: picked only if a cascade row beats `gemini3.8-flash` within the limits (none does at this ceiling).

**D2. A Gemini key, ceiling $1 for 1,000 pages, hours 24 (batch prices).** Reading `gemini3.8-flash` at the batch price
($1.61) is over the ceiling; two Gemini rows fit, `gemini3.5-flash-lite` ($0.79 batch, 94.64 answered) and
`gemini3.1-flash-lite` ($0.58, 94.08). The best feasible is `gemini3.5-flash-lite`; `gemini3.1-flash-lite` minus it is
−0.54 [−2.74, +1.11] (n 92, owner96/all/answered; strict −1.54 [−4.64, +0.80], n 95), beyond the 0.5-point tie floor.
The card's "What a better figure would need" names `gemini3.8-flash` (96.76) and
the $0.61 shortfall. Segmentation the 2B or `manual`. Entities: `gemini-entity-feature` ($4.39) does not fit
what the ceiling leaves, so names fall to `qwen3-vl-8b-mac` on typed correspondence and `none` on handwriting.

**D3. The Claude plan only.** Reading `claude-sonnet5.5` (96.48, no money, the plan's window share by `usage.md`; read
by the Local Agent's `claude`, and "Read with this" switches the plan on, W41.app-claude-plan-reading);
handwritten 92.50 labelled a drafter family. Segmentation `claude-sonnet5.5` (88.9%, 10.2 checks). Dating and entities:
no plan rows (the Claude arms were dropped, owner 2026-10-30), so the Mac route of B1 with the card saying why.

**D4. The ChatGPT plan only.** Reading: no measured row; the sheet says so and falls to B1. Segmentation
`chatgpt-gpt6.2-sol` (88.6%, 67.8 checks). With both plans, `mix-claude-chatgpt` (92.3%, 10.5 checks) leads
Claude alone (88.9%, 10.2 checks) by 3.4 points, beyond the practical floor. With Anthropic, OpenAI and OpenRouter
keys and no Gemini key, `chatgpt-gpt6.2-sol`: it ties Claude under the 2-point floor and costs less ($15.77 against
$16.93 per 1,000 pages), and GLM-5.3 Flash (85.2%, the mean of four matched runs) trails it by 3.38 points, beyond the
floor. Anthropic and OpenRouter keys alone give Claude (GLM 3.69 behind).

GLM's figure in C, D1 and D4 is the mean of four matched c3 runs of the same windows, 88.0, 83.4, 88.6 and 80.9% of
pages exact (mean 85.2%, spread 7.7 points; owner, 2026-12-10 walkthrough, `W46.p22-glm-settings-figure-owner-ok`:
carry the mean). It keeps GLM in C and C-8 and moved two picks the owner had accepted on 2026-11-24 on the first run's
88.0%: D1 with an OpenRouter key to Gemini text and D4's keys to ChatGPT GPT-6.2 Sol. [Every matched GLM run](../../../ArchiveProcessor/segbench-results/seg-glm-c3-repeats.md).

**D5. A Claude plan and a Gemini key, preference "cheapest within a point".** Reading: `claude-sonnet5.5` on the
plan, at no money (W41.app-claude-plan-reading). Segmentation: `claude-sonnet5.5`
still wins on money. Claude's 88.9 and Gemini text's 87.7 tie (+1.2 [−4.8, +7.9] paired), as do Claude and the
image g2 route (+1.5 [−4.0, +7.7]).

## E. A cluster (Sherlock), no key

- Reading: `qwen3.6-27b-farmshare` (94.88, 1,054.7 pages an hour) ties `qwen3.5-27b-farmshare`
  (94.92, 1,025.6) at −0.03 [−0.68, +0.51] (n 95, owner96/all/answered) and wins on speed.
  `qwen3.5-9b-sherlock` trails Qwen3.5 27B by 0.75 points and Qwen3.6 27B by 0.69 (n 93), both beyond the floor.
  `qwen3.6-35b-a3b-farmshare` trails Qwen3.5 27B by 0.86 points (n 95). Handwritten `infinity-parser2-pro-sherlock`
  (L1-L3 89.3, two GPUs), the pooled L1-L3
  leader over every other cluster route (+3.09 to +13.37, n 240, public895/L1-L3/strict). Newspapers
  `qwen3.5-27b-farmshare` (L9 95.84, the leader of public895/L9; descriptive, 15 pages, P13-7) read on
  `pp-doclayoutv3` regions for small readers (kind rule), whole page for 27B-class readers. Forms
  `qwen3.5-27b-farmshare` (L4 69.98, the leader of public895/L4; its rivals' intervals hold 0, which makes no tie).
  L5-L8, N1, N3, N4 and N6 `churro-3b-farmshare` (note 04 §9 profile 4).
- Segmentation: `manual`. The app brings a cluster's reading in (the institutional computing import) but runs no
  segmentation or dating there, so the cluster rows (`seg-qwen3.5-2b-bf16-cluster` 79.4%, the 4B 82.8%, the teacher
  81.2%) are bench rows (owner 2026-11-24, call 3), and with nothing downloaded to the Mac the 2B is out too.
- Dating: steps 1 and 4 `vision-rules-t3`, no step 2; the cluster rows `qwen3.6-27b-trace-neigh-vision` (56.5 not in
  text, 93.3 in text) and `qwen3.6-27b-image` are bench rows for the same reason.
- Entities: `qwen3.6-27b` (sender 0.66 on Vision text, `ent-local-shipped.md`) on correspondence; never from Vision
  text on handwriting. With a Gemini or OpenRouter key as well, `gemini-entity-feature`: at 8,000 characters
  its 0.81 is 0.15 ahead on sender, outside the unpaired 0.05 tie rule, so the key buys it at $4.39 per 1,000 documents
  (note 09 §9 profile 4; W47.wh-ent-8k-apply; at 3,000 characters the 0.69 tied and the cluster's $0 won). With Gemini excluded, also `qwen3.6-27b`.
- Placement: the hand line detector is a bench row (`hand-ppocrv6-ctc`; the app has no cluster-side detector setting).

## F. Any profile plus a coding agent (fine-tuning answer)

- "No": no kit row anywhere.
- (Dropped 2026-11-17, 14-owner-calls.md call 7: no handwriting fine-tune; W46.kit-hands-retire removed the row.) "With a coding agent": the handwriting fine-tune `kit-hands-ppocrv6-ft` shown as an after-training point on the
  handwritten kind where the reading pick is kraken, hidden below 80 corrected lines, target 160 (+2.50 at 160 on one
  hand; owner call 7); `kit-seg-lora-mac` shown as not offered ("not measured to fit").
- "On a cluster": `kit-seg-student-tags` shown when the corpus has tags or per-document folders (Sasha 89.1% gap
  accuracy, the TABME++ caveat); `kit-seg-lora-continue` shown once 200 corrected gaps of one material exist (box 2
  errors 17.2 to 4.9 per 100 gaps, flagging kept on); neither selectable until a manifest past the gate sits beside the
  Mac build (`W46.kit-mac-build`); before that, "needs the Mac build step".

## G. The router cases from integration stage 4

1. **No key, nothing downloaded, 8 GB:** every stage has a free pick or `manual`, and no card is empty (B3).
2. **"Stays on the Mac" with keys present:** no network route is picked and each hollow row says why (B4).
3. **A ceiling that only partly fits:** the solver spends on the stage with the highest weight first and the card of
   each stage that gave way names the better route and the shortfall (D2).
4. **Hours that nothing meets** (a 10,000-page batch on a 16 GB Mac in 1 hour): the sheet falls back to the cheapest
   feasible per stage and says which limit to relax and by how much (the prototype's fallback; `12-settings-design.md`
   §3.3).
5. **A tie chain:** a Gemini and an OpenRouter key, the rows restricted to `gemini3.1-flash-lite` (94.08, $1.17),
   `qwen3-vl-235b` (93.48, $1.22) and `qwen3.5-9b` (92.86, $0.25), all answered. Gemini 3.1 Flash-Lite minus Qwen3-VL
   235B is +0.25 and Qwen3-VL 235B minus Qwen3.5 9B +0.44, both under the 0.5 floor, but Gemini 3.1 Flash-Lite minus
   Qwen3.5 9B is +0.90 (owner96/all/answered): judged against the best feasible route only, the pick is
   `gemini3.1-flash-lite` (the cheaper of its tie), never `qwen3.5-9b`. (The 2026-11-11 chain, `qwen3.5-397b` to
   `qwen3-vl-235b` to `qwen3.5-9b`, lost its head when the 397B, unpinned on OpenRouter, left the app's table.) (The earlier chain,
   Gemini 3.8 Flash through Qwen3.6 27B to Qwen3.8 Flash, is not a chain under the matrix: Gemini 3.8 Flash minus
   Qwen3.6 27B is +1.00 [−1.26, +2.95], and Qwen3.8 Flash minus Gemini 3.8 Flash −1.11 [−3.08, +1.13], both over the
   floor.)
6. **A kind with no figure for the chosen route** (forms on an OpenRouter-only key): the card shows "no figure" for that
   kind and the row's overall figure, never a borrowed one.

## Pending figures that skip tests

`W46.ocr-mac-27b` and `W46.date-mac-27b` (B2), the cascade rows' Mac
memory per tier (B1 cascade), `W46.date-route-pipeline` (C and D dating rows measured end to end). No
reading figure is pending: C's OpenRouter hands pick and E's Infinity-Parser2-Pro pair are decided (W46.pairs-redecide).
