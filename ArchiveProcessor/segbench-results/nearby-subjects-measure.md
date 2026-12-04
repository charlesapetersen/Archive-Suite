# W49.proc-nearby-subjects — Paired A/B Measurement of Neighbour Context for Subject Tagging (2026-12-03)

## Question

In `TagGenerator.swift`, the tagger currently receives up to three neighbouring documents in the same archival folder but restricts them to date estimation only. Does allowing the tagger to also use neighbouring documents for **subject tags** improve tagging quality without spreading one document's subjects onto its neighbours?

## Method

- **Sample:** 30 stratified archival documents drawn from the `metadata_unified` corpus (159 eligible documents with both Vision OCR text and non-empty neighbouring folder documents):
  - **15 brief documents** (`< 700` characters — the regime where nearby context is most likely to clarify terse/cryptic text).
  - **15 rich documents** (`>= 1,200` characters — control regime testing contamination resistance).
- **Paired Arms (`$0` via `Gemini 4 Neon (Low)`):**
  - **Arm A (Baseline / Current):** Neighbours explicitly restricted to date estimation only (`use ONLY if this document's date is unclear; ignore them for subject tags`).
  - **Arm B (Nearby Subjects):** Neighbours also permitted to clarify the broader subject of a brief/ambiguous document, with an explicit anti-spillover guardrail (`NEVER copy a neighbour's unrelated subject onto this document`).
- **Evaluation:** Every document where Arm A and Arm B differed was audited by a spillover judge classifying each added tag as `helpful` (clarifies the target document's own topic), `spillover` (copied from a neighbour's separate topic without support in the target document), or `neutral`, plus a pairwise preference (`A`, `B`, or `tie`). Raw texts and per-document replies stay strictly local in the bench cache.

## Results

| Slice | `n` | Arm B Better | Arm A Better | Tie | Helpful Tags Added | Spillover Tags Added | Docs with Spillover |
|---|---:|---:|---:|---:|---:|---:|---:|
| **Brief (`< 700` chars)** | 15 | 3 | **4** | 8 | 6 | **6** | **4/15 (26.7%)** |
| **Rich (`>= 1,200` chars)** | 15 | 2 | 0 | 13 | 4 | 0 | 0/15 (0.0%) |
| **All documents** | **30** | **5** | **4** | **21** | **10** | **6** | **4/30 (13.3%)** |

## Decision: Do Not Build

- Even with an explicit anti-spillover prompt guardrail, **26.7% of brief documents (`4/15`) suffered subject-tag contamination** from neighbouring documents — and Arm B lost overall on the exact brief-document slice it was intended to help (`3` wins vs. `4` losses).
- Pooled across all 30 documents, the net win rate was negligible (`5` vs. `4`, `21` ties) at a **13.3% spillover rate**, failing the acceptance gate (*"build only if it helps without spreading one document's subjects onto its neighbours"*).
- **Action:** Keep `TagGenerator.swift` unchanged (neighbours remain restricted to date estimation only).
