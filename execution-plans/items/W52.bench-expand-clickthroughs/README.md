# Bench-Expand Human Click-Through & Library Fetch Queue (Owner, 2026-12-17)

Standing ledger of promising OCR/HTR benchmark leads that pass all scope, hygiene, and continent-cap rules, but require a quick human browser/download step because they are:
1. **Blocked by WAF / bot-challenge / web-UI-only flows** (Cloudflare/AWS WAF, anti-scraper HTTP 403, or interactive-only portals),
2. **Behind institutional library or scholarly-database access / paywalls** (owner, 2026-12-17): licensed scholarly e-books, critical editions, journals, and human-transcribed databases accessible via Stanford Libraries or the owner's other scholarly database subscriptions (e.g., Brill, De Gruyter, Peeters, Harrassowitz, Cambridge, Oxford, Brepols, JSTOR, Project MUSE, or specialized epigraphic/papyrological/manuscript corpora), or
3. **Specific known digitized texts / scholarly & facing-page editions** (owner, 2026-12-17): any concrete work, critical edition, or facing-page edition/translation that fits the stratum/hygiene/cap requirements and is well known to have been digitized (pairing photographic plates/facsimiles with named-editor or human-verified original-script transcriptions, `≥20` distinct pages), even when the agent does not have a direct open download URL — specify the text clearly (title, editor, year, DOI/ISBN/edition details, expected plate count, and likely library/database host) so the owner can download it during the human pass.

**Vendor click-through terms (owner, 2026-12-17):** Do **not** be strict about vendor click-through or publisher TDM terms. `ArchiveOCRBench` keeps all raw scans and reference text strictly private (`publish_image: false`, never committed to Git or redistributed, no model training) and publishes only aggregate scores and pointers to the upstream edition/archive.

## Rotating 20-lead workflow

1. **Automated workers (`W52.bench-expand-strata-*`, `W52.bench-expand-revisit-tier2-leads`, `W52.bench-lang-script-expand`):**
   - When you hit a genuinely valuable lead blocked only by a bot challenge / WAF / anti-scraper 403 / web-UI-only flow, **do not** spend time fighting the block or retrying in a loop.
   - **Scholarly-library & known-digitized-text scouting (without SSO):** You may also actively scout public metadata (publisher catalogs for Brill/De Gruyter/OUP/CUP/Peeters/Harrassowitz, OpenAlex, WorldCat, `searchworks.stanford.edu` when reachable, and bibliographies) for **specific known digitized critical editions, monographs, or journal corpora that pair photographic plates/facsimiles with named-editor or human-verified original-script transcriptions (`≥20` distinct pages)** — especially for hard open gaps (`Pre-0 BCE`, `0–1000 CE`, Africa, Central Asia, Mesoamerica/Andes, Oceania, and obscure scripts). The owner has both Stanford Libraries and other scholarly database access, so do not limit leads strictly to what is confirmed in Stanford SearchWorks.
   - **Avoid raw-OCR traps:** Do **not** log commercial newspaper/archive databases (ProQuest, Readex, Gale, East View) unless they specifically provide **human-keyed or scholar-verified transcriptions**; raw machine OCR still fails Gate 5.
   - Add one small `<slug>.json` file in this directory (one file per lead keeps parallel workers conflict-free) and move on to the next source.
   - **Do NOT log:** IP rate-limits (`HTTP 429`, such as Wikimedia throttling — wait/pace instead), broken/dead domains, raw-OCR commercial databases, or sources already ruled out on content/hygiene/cap rules.
   - **Ingesting after a human session:** check for `"status": "downloaded"` entries in this directory; their saved files live under `~/Library/Caches/ArchiveSuiteRehearsal/clickthroughs/<id>/`. Verify the 5 pre-freeze checks, freeze the stratum, and update the JSON file's `"status"` to `"frozen"` (or `"dropped"` with a reason if verification fails).

2. **Automatic rotating alert at 20 pending leads:**
   - `ops/agent/arch-review.py upkeep` (run by `ops/agent/upkeep.sh`) counts `*.json` files here with `"status": "pending"`.
   - When pending leads reach **20** (and the owner has not already been alerted for this batch), it appends a `## Daemon Report` entry so Agent Manager surfaces a rotating interactive click-through session in **Needs you** and the next walkthrough.
   - Check status anytime with `python3 ops/agent/arch-review.py status`.

3. **Running a rotating interactive click-through session (owner + interactive agent):**
   - Open each `"status": "pending"` lead in the browser (using the debug Chrome profile signed into Stanford Libraries or the owner's other scholarly databases for `"library-database"` / `"known-digitized-text"` leads), complete the click-through / institutional download / provenance check, and save the PDF/scans + human transcript into `~/Library/Caches/ArchiveSuiteRehearsal/clickthroughs/<id>/`.
   - Flip each processed lead's `"status"` to `"downloaded"` (ready for regional `W52.bench-expand-strata-*` workers to verify and freeze) or `"dropped"` (if the site/edition turned out unsuitable).
   - Run `python3 ops/agent/arch-review.py clickthrough-done` to rearm the rotating alert for the next 20 leads.

## JSON schema (`<slug>.json`)

```json
{
  "id": "l14-nzetc-legal-maori",
  "stratum": "L14",
  "language_script": "Māori (Latin)",
  "title": "NZETC Legal Māori Archive",
  "url": "https://nzetc.victoria.ac.nz/",
  "access": "waf-clickthrough",
  "blocker": "NDHA web-archive interstitial / HTTP 403 on legalmaori.net and wgtn.ac.nz",
  "what_to_download": "Open in browser, verify provenance ('About this text'), and save ≥20 page scans + TEI/human transcripts to ~/Library/Caches/ArchiveSuiteRehearsal/clickthroughs/l14-nzetc-legal-maori/",
  "status": "pending",
  "added_by": "W52.bench-expand-strata-americas-oceania",
  "added_date": "2026-12-17",
  "notes": "Replacement lead for L14 Polynesia / Māori. For library/paywalled or known digitized texts, set access to 'library-database' or 'known-digitized-text' and include full citation (author/editor, year, DOI/ISBN/SearchWorks URL, expected plate count)."
}
```

Valid `status` values: `"pending"`, `"downloaded"`, `"frozen"`, `"dropped"`. Optional `access` values: `"waf-clickthrough"` (default), `"library-database"`, or `"known-digitized-text"`.
