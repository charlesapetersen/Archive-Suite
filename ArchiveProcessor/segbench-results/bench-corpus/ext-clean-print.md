# Cached OCR on six rebuilt print draws

On 14 December 2026 we rescored 208 images using independent human
transcriptions. All six draws clear the 20-page minimum. The
[audit](gt-audit.md#batch-1-rebuilt-draws) identifies the 32 pages
excluded before scoring. The [source record](README.md#six-rebuilt-print-draws)
describes extraction and attribution.

Normalized edit similarity (NES) measures how closely the sequence matches.
Word F1 measures overlap in word counts regardless of order. Each page
has equal weight. A reply with no usable text receives zero on both measures.
Both columns use the extension-v1 profile. Thai word boundaries are not
consistently marked by spaces, so word F1 is especially sensitive to spacing.

| Draw | Reader | With text | NES | Word F1 |
|---|---|---:|---:|---:|
| L13 | [GPT-6.2 Sol](ext-l13-gpt-6.2-sol.md) | 35/35 | 97.48% | 95.23% |
| L13 | Hydrogen | 34/35 | 94.61% | 92.58% |
| L14 | [GPT-6.2 Sol](ext-l14-gpt-6.2-sol.md) | 35/35 | 99.63% | 99.93% |
| N23 | [GPT-6.2 Sol](ext-n23-gpt-6.2-sol.md) | 37/37 | 95.80% | 43.04% |
| N23 | Hydrogen | 37/37 | 95.19% | 40.81% |
| E2 | [GPT-6.2 Sol](ext-e2-gpt-6.2-sol.md) | 39/39 | 98.12% | 99.48% |
| E4 | [GPT-6.2 Sol](ext-e4-gpt-6.2-sol.md) | 35/35 | 98.46% | 92.93% |
| E4 | Hydrogen | 35/35 | 98.81% | 94.90% |
| E4 | Vision, automatic | 35/35 | 98.10% | 91.87% |
| E5 | [GPT-6.2 Sol](ext-e5-gpt-6.2-sol.md) | 27/27 | 98.68% | 97.23% |
| E5 | Hydrogen | 27/27 | 98.67% | 97.20% |
| E5 | Vision, automatic | 27/27 | 94.89% | 93.31% |
| E5 | Vision, German | 27/27 | 94.89% | 93.31% |

## What the results cover

- **Ground-truth tier (2026-12-17 Hybrid rule).** N23 (37 proofread level-3 Thai Wikisource leaves) is **Tier 2** (`external-human-unreviewed`); E2, E4, E5, L13, and L14 are **Tier 1** (`external-human-verified`).
Every Sol receipt matched the image, model, effort and prompt. Sol used
the English letterpress and Hawaiian body prompts on E2 and L14 respectively
and the panel prompt elsewhere. The other E2 caches cover an earlier pair
of English books and have no matching ephemera images. The former scores
for those books remain withdrawn.

Hydrogen used the whole-page panel prompt. Its saved image and prompt
hashes matched. One L13 response could not be parsed and counts as a failed
read. Vision's job lists link each saved result to a source image whose
hash matched the rebuilt page. The two German settings use the same pages.
No reader ran during reconstruction. The duration and token totals in the
Sol files describe the original reads.

The German benchmark measures body text only. Headers in reader output
can reduce similarity. The French and Italian map entries share the
35-page E4 score. Public availability of these editions means that prior
model exposure cannot be ruled out. These scores describe the retained
pages and cannot isolate the effect of removing earlier amendments.

[Additional reader results](ext-clean-print.json) ·
[Offline scoring script](../../scripts/segbench/corpus/clean_print_scores.py)
