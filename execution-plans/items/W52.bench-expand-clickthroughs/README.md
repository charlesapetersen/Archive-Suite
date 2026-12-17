# Bench-Expand Human Click-Through Queue (Owner, 2026-12-17)

Standing ledger of promising public OCR/HTR benchmark leads that pass all scope, hygiene, and continent-cap rules, but are blocked **solely** by Cloudflare/AWS WAF, a bot challenge, an anti-scraper HTTP 403, or a web-UI-only interactive flow where a quick human browser click-through would unblock them.

## Rotating 20-lead workflow

1. **Automated workers (`W52.bench-expand-strata-*`, `W52.bench-expand-revisit-tier2-leads`, `W52.bench-lang-script-expand`):**
   - When you hit a genuinely valuable lead blocked only by a bot challenge / WAF / anti-scraper 403 / web-UI-only flow, **do not** spend time fighting the block or retrying in a loop.
   - Add one small `<slug>.json` file in this directory (one file per lead keeps parallel workers conflict-free) and move on to the next source.
   - **Do NOT log:** IP rate-limits (`HTTP 429`, such as Wikimedia throttling — wait/pace instead), broken/dead domains, or sources already ruled out on content/hygiene/cap rules.
   - **Ingesting after a human session:** check for `"status": "downloaded"` entries in this directory; their saved files live under `~/Library/Caches/ArchiveSuiteRehearsal/clickthroughs/<id>/`. Verify the 5 pre-freeze checks, freeze the stratum, and update the JSON file's `"status"` to `"frozen"` (or `"dropped"` with a reason if verification fails).

2. **Automatic rotating alert at 20 pending leads:**
   - `ops/agent/arch-review.py upkeep` (run by `ops/agent/upkeep.sh`) counts `*.json` files here with `"status": "pending"`.
   - When pending leads reach **20** (and the owner has not already been alerted for this batch), it appends a `## Daemon Report` entry so Agent Manager surfaces a rotating interactive click-through session in **Needs you** and the next walkthrough.
   - Check status anytime with `python3 ops/agent/arch-review.py status`.

3. **Running a rotating interactive click-through session (owner + interactive agent):**
   - Open each `"status": "pending"` lead's URL in the browser, complete the click-through / provenance check, and save the scans + human transcript into `~/Library/Caches/ArchiveSuiteRehearsal/clickthroughs/<id>/`.
   - Flip each processed lead's `"status"` to `"downloaded"` (ready for regional `W52.bench-expand-strata-*` workers to verify and freeze) or `"dropped"` (if the site turned out unsuitable).
   - Run `python3 ops/agent/arch-review.py clickthrough-done` to rearm the rotating alert for the next 20 leads.

## JSON schema (`<slug>.json`)

```json
{
  "id": "l14-nzetc-legal-maori",
  "stratum": "L14",
  "language_script": "Māori (Latin)",
  "title": "NZETC Legal Māori Archive",
  "url": "https://nzetc.victoria.ac.nz/",
  "blocker": "NDHA web-archive interstitial / HTTP 403 on legalmaori.net and wgtn.ac.nz",
  "what_to_download": "Open in browser, verify provenance ('About this text'), and save ≥20 page scans + TEI/human transcripts to ~/Library/Caches/ArchiveSuiteRehearsal/clickthroughs/l14-nzetc-legal-maori/",
  "status": "pending",
  "added_by": "W52.bench-expand-strata-americas-oceania",
  "added_date": "2026-12-17",
  "notes": "Replacement lead for L14 Polynesia / Māori."
}
```

Valid `status` values: `"pending"`, `"downloaded"`, `"frozen"`, `"dropped"`.
