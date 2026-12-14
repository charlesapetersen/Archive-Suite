# Note-link 6+1 blind Claude reference — aggregate summary

Non-private aggregate only: counts and SHA-256 receipts. No scans, page text, coordinates or labels.
The references are blind Claude Sonnet 5.5 readings of 7 books, frozen in the private rehearsal cache
(`~/Library/Caches/ArchiveSuiteRehearsal/W52.proc-note-link-def-and-router/numbered-endnotes/claude_refs/frozen/`).

## Validation (repo validator `note_link_fresh_ref_builder.validate_and_freeze_reference`)

- Disjointness audit: `DISJOINT_OK`, 7 fresh works, 0 collisions. Audit SHA-256 `02125969c3cc8b6f546610206488b560337fda70492cec379d295a29efab626b`.
- Every book: schema keys exact, scored pages equal the sampling plan, glyph boxes non-empty, inside the page and within the strict-box cap, note boxes non-empty and on valid target pages, labels non-empty.
- Every book: re-freezing reproduces the stored reference SHA-256 byte for byte, and the stored PDF SHA-256 and audit SHA-256 receipts match.
- Every book: oracle strict-box replay is exact for all references, with 0 wrong.

## Counts per book

| Book | Sampled pages | Control pages (no markers) | References | Reference SHA-256 |
|---|---:|---:|---:|---|
| ZPQRHR3N | 12 | 6 | 7 | `38e89885045ef9638535a3d93e1dd2afb502493e9851f5ee72676f2f77533416` |
| K4GHSJWZ | 12 | 9 | 5 | `3404749e5554dc067f1dd1db370e8afd5fbd9e67afb7c14c4f02c6488657cdb7` |
| 4FY94YXY | 12 | 11 | 1 | `3a13ca77a4aaab267541997e21e32996e2344ec3d0a42c10fa02690fbcb0f174` |
| U7HX5RUZ | 12 | 9 | 4 | `51751d61cdcc92c4c8adbd74f8d687e906ca99bbd3f02e093179a0bdc17a0e98` |
| 6IUPGATG | 12 | 2 | 49 | `354ddba1a3fea46ca868df7877364b67cb9c8afb370064815a80fe98076ecae9` |
| EUQ5K2X4 | 12 | 7 | 5 | `3b63b2dc05edd61dba86092d9f898df099d801cedb7dae09379509e9db5291fc` |
| LA7HK33N | 15 | 15 | 0 | `8ff7d441ec85ed6795f0880ffb347b5c739d7e91b7d6551e8c60eb1201fede56` |
| **Total** | **87** | **59** | **71** | |

## Combined frozen reference

`combined_reference.json` (private cache, not in the repo), SHA-256
`3fb3abc3a9fc3b5eb9eba5faa78adfc52e3ee46ca822f91cc59ee1006d2a78ea`.
