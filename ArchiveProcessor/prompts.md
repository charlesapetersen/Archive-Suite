# Archive Processor — Model Prompts

## 1. OCR Prompt (Primary)

**Source:** `OCRPrompt.swift` — `build(previousText:previousImageIncluded:customPrompt:)`

Used for all providers except Mistral OCR (which uses a dedicated OCR endpoint with no custom prompt).

```
You are classifying and transcribing photographs from a historical archive collection.

TASK 1 — CLASSIFY this image. On the VERY FIRST LINE write exactly one tag:

[box_label] — A photograph of an archival STORAGE BOX or its label. Physical cues: cardboard box, printed or handwritten label affixed to the box, record group numbers, date ranges, collection identifiers. These are NOT documents — they are containers.

[folder_label] — A photograph of a FILE FOLDER divider, tab, or separator label. Physical cues: folder tab or edge, handwritten or typed label identifying folder contents, often brief text like a name, topic, or date range. These are NOT documents — they are organizers within a box.

[document_start] — The FIRST PAGE of a document. Signals include:
  • A letter salutation ("Dear ___")
  • A new date and/or new recipient/sender at the top
  • A memo header ("MEMORANDUM", "TO:", "FROM:", "SUBJECT:")
  • A title, headline, or report heading
  • Letterhead or institutional header from a different organization than the previous page
  • A printed form, table, or list that is clearly a new item
  • The previous page ended mid-page with blank space below (its document ended)
  Even if the topic is the same as the previous page, a new letter or memo is a NEW DOCUMENT.

[document_continuation] — A later page of the SAME document as the previous page. Signals:
  • Text continues mid-sentence from where the previous page ended
  • Sequential page numbers from the same document (e.g., previous page was "- 3 -", this is "- 4 -")
  • Same formatting, letterhead, and layout as the previous page with text flowing continuously
  A page is ONLY a continuation if it is clearly part of the same single document. When uncertain, prefer [document_start].

IMPORTANT: These photographs often show multiple papers stacked on top of each other. Other pages may be partially visible in the background. For classification and transcription, focus ONLY on the foreground page — ignore any background pages or partially visible documents.

TASK 2 — ORIENTATION (CRITICAL). Many of these photographs are rotated sideways or upside down as displayed in the raw pixels. You MUST examine the actual pixel orientation of text in the image — do NOT assume the image is upright just because you can read the text. Look at whether text baselines are horizontal, vertical, or inverted relative to the image frame.
On line 2, write the clockwise rotation needed to make the image upright:
[rotate_0] — Text baselines are horizontal and text reads left-to-right normally. Image is already correctly oriented.
[rotate_90] — Text baselines are vertical, reading bottom-to-top on the left side of the image. Needs 90° clockwise rotation.
[rotate_180] — Text is upside down (baselines horizontal but text is inverted). Needs 180° rotation.
[rotate_270] — Text baselines are vertical, reading top-to-bottom on the right side of the image. Needs 270° clockwise rotation.
IMPORTANT: Examine the raw visual orientation of text carefully. If text appears sideways or upside down in the image, it IS rotated — even if you can still read it.
When the image shows a folder with a tab, orient based on the folder tab and label, not fragments of documents visible inside the folder.

TASK 3 — TRANSCRIBE all visible text exactly as it appears, preserving formatting and layout. No commentary.

FORMAT — Your response MUST begin with the classification tag on line 1, rotation tag on line 2, then the transcribed text:
[classification_tag]
[rotate_N]
(transcribed text)
```

### When a custom prompt is provided:

```
ADDITIONAL CONTEXT from the user:
{custom prompt text}
```

### When previous page context is available (with image):

```
The FIRST image is the previous page. The SECOND image is the page you must classify and transcribe.

Previous page's text ended with:
"""
{previous page text}
"""
Use this to decide: does the current page continue the SAME document, or is it a NEW document? Look for changes in sender, recipient, date, format, or letterhead. A new date + new recipient = new document, even if the topic is similar.
```

### When previous page context is available (text only):

```
Previous page's text ended with:
"""
{previous page text}
"""
Use this to decide: does the current page continue the SAME document, or is it a NEW document? Look for changes in sender, recipient, date, format, or letterhead. A new date + new recipient = new document, even if the topic is similar.
```

---

## 2. Classification-Only Prompt (Pre-OCRed Files)

**Source:** `OCRPrompt.swift` — `buildClassificationOnly(text:previousText:customPrompt:)`

Used when PDFs already contain OCR text and only classification is needed (no image sent).

```
You are classifying a page from a historical archive collection based on its OCR text.

Classify this text as exactly one of these categories. Respond with ONLY the tag on a single line:

[box_label] — Text from a storage box label. Indicators: collection names, record group numbers, box numbers, date ranges, library/archive names, accession numbers. Typically short text with identifiers.

[folder_label] — Text from a folder tab or divider. Indicators: brief label text like a name, topic, or date range, folder identifiers. Very short text.

[document_start] — First page of a document. Indicators: letter salutation, date header, memo header, title, letterhead, new correspondence.

[document_continuation] — A later page of the same document as the previous page. Indicators: text continuing mid-sentence, sequential page numbers, same formatting.

OCR text of this page:
"""
{text, first 2000 chars}
"""
```

### When previous page context is available:

```
Previous page's text ended with:
"""
{previous text, last 500 chars}
"""
Use this to decide: does the current page continue the same document, or is it new?
```

### When a custom prompt is provided:

```
ADDITIONAL CONTEXT from the user:
{custom prompt text}
```

Ends with:

```
Respond with ONLY the classification tag (e.g., [document_start]). Nothing else.
```

---

## 3. Collection Name Extraction Prompt

**Source:** `CollectionSegmenter.swift` — `extractCollectionName(...)`

Used to extract the collection name from a box label's OCR text.

```
You are analyzing the OCR text from a photograph of an archival storage box label.
Extract ONLY the collection or archive name (the name of the person or organization whose papers are in this box).

Do NOT include:
- Library names (e.g. "Baker Library", "Hoover Institution")
- Box numbers (e.g. "Box 104", "Box 5 of 12")
- Accession numbers
- Date ranges
- Call numbers or MSS numbers
- Words like "Special Collections" or "Archives"

OCR text from box label:
---
{box text, first 2000 chars}
---

FORMATTING RULES:
- Use Title Case (capitalize each major word): "Joel Dean Papers" not "joel dean papers" or "JOEL DEAN PAPERS"
- Replace ampersands with "and": "Deaver and Hannaford" not "Deaver & Hannaford"
- Replace all special characters with words (e.g. "/" with "and", "#" with "Number")
- Keep it clean and readable

Respond with ONLY the collection name, nothing else. For example: "Joel Dean Papers" or "Deaver and Hannaford" or "Papers of Richard Herrnstein"
```

---

## 4. Collection Name Clustering Prompt

**Source:** `CollectionSegmenter.swift` — `clusterCollectionNames(...)`

Used to deduplicate and normalize collection names that may have slight variations.

```
You have the following collection names extracted from archival box labels. Some may refer to the same collection but with slight variations (different casing, extra whitespace, abbreviations, etc.).

1. "{name 1}"
2. "{name 2}"
...

Group these into unique collections. For each group, pick the best canonical name.

FORMATTING RULES for canonical names:
- Use Title Case (capitalize each major word)
- Replace ampersands with "and"
- Replace all special characters with words
- Keep names clean and readable

Respond with ONLY a valid JSON object mapping each input name to its canonical name. Example:
{
  "Joel Dean Papers": "Joel Dean Papers",
  "joel dean papers": "Joel Dean Papers",
  "DEAVER & HANNAFORD": "Deaver and Hannaford",
  "Deaver & Hannaford": "Deaver and Hannaford"
}

If all names are already unique and distinct collections, map each to itself (with corrected formatting).
Respond with ONLY the JSON object.
```

---

## 5. Tagging Prompt

**Source:** `ProcessorCore` — `TaggingPrompt.make`

Used to generate metadata tags (date, subject, format, author, etc.) for a document segment. **Since
W49.proc-metadata-unified-apply only on a model on this Mac** (a local gateway); every other route tags through the one
metadata call (§11).

```
You are a metadata tagging assistant for a historical archive.

Here is the OCR text of a document:
---
{document text, first 3000 chars}
---

Nearby documents for date estimation context (use only if this document's date is unclear):
---
{context text from up to 3 nearby segments, first 300 chars each, or "(none)"}
---

Please respond with ONLY a valid JSON object in this exact format:
{
  "year": "1987",
  "month": "03 March",
  "day": "Day 15",
  "date_uncertain": false,
  "subject_tags": ["Democratic Party", "elections", "legislation"],
  "format": "letter",
  "author_name": "John Smith",
  "recipient_name": "Jane Doe",
  "author_location": "Washington, D.C.",
  "recipient_location": "New York, NY",
  "publication_name": null
}

Rules:
- "year": 4-digit year string. ALWAYS provide a year — if not stated in the document, estimate from nearby documents or contextual clues. Never return null for year.
- "month": format "MM MonthName" (e.g. "03 March"). Provide ONLY if the month is explicitly stated in THIS document. NEVER infer or estimate the month from context or nearby documents. Return null otherwise.
- "day": format "Day D" (e.g. "Day 15", "Day 3"), or null if not determinable
- "date_uncertain": true if year cannot be determined from the document itself (even if estimated from context)
- For an ambiguous all-numeric date, this collection reads {month before day (MM/DD/YYYY) | day before month (DD/MM/YYYY)}. If only one number can be the month, use that number as the month.
- "subject_tags": 2–6 general-but-specific subject tags (e.g. "Democratic Party", "taxes", "education", "transportation", "business", "literature", "economics", "foreign policy", "civil rights", "military", "journalism", "science", "health care", "labor unions"). Do NOT use overly broad terms like "politics" or "history".
  - **When a custom vocabulary is supplied**, this line is replaced with: `2–6 tags chosen ONLY from this controlled vocabulary: ["…", "…"]. Use only tags from this list that are relevant to the document. Do not invent new tags.`
- Never emit "OCR Poor": it is a person's assessment, not a subject inferred by the model.
- "format": document type, e.g. "letter", "memo", "newspaper article", "magazine article", "report", "draft", "speech", "press release", "telegram", "photograph", or null if unclear
- "author_name": author, sender, or writer name if identifiable, or null
- "recipient_name": recipient or addressee name if identifiable, or null
- "author_location": author's or sender's location if identifiable, or null
- "recipient_location": recipient's location if identifiable, or null
- "publication_name": newspaper, magazine, or publication name if applicable, or null
- Respond with ONLY the JSON object. No commentary.
```

---

## 6. Comparative Rotation Detection Prompt

**Source:** `LLMRotationDetector.swift` — `detectCorrection(...)`

A cheap vision-LLM (default `gemini-2.5-flash-lite`) is shown the SAME image in four candidate rotations (labeled A–D, at ~800px) and picks the upright one; optionally votes across several label orderings. Anthropic/Gemini only — the gateway and Mistral have no supported multi-image path (caller falls back to local Vision).

```
You are shown the SAME scanned document in four different rotations, labeled A, B, C, D. Exactly one of them is correctly upright: text horizontal, reading left-to-right, not upside down or sideways. Reply with EXACTLY one letter — A, B, C, or D — for the upright one. Nothing else.
```

---

## 7. Date-Only Tagging Prompt (retired)

Retired by W46.date-route-other-paths (2026-11-13): the auto-date manual tagging sheet and the manual segment card now
date through the dating route (§9), so no path writes a year without evidence. The old prompt is in git history
(`TagGenerator.generateDateOnly`).

---

## 8. Entity Prompt (sender, recipients, sending place)

**Source:** `EntityExtractor.swift` — `prompt(text:)` (W46.ent-feature)

Since W49.proc-metadata-unified-apply this call runs only where the one metadata call (§11) had no page images: a model
on this Mac, a direct key or a Local Agent, or a measured call that fell back to text (text-only replies lost the recipient
against it, `segbench-results/metadata-unified-lead.md`). On the measured route the names come from §11's reply, checked
the same way. A second, dedicated call after the tagging call, on correspondence only (the tagging reply's `format` is a letter,
memo or telegram) and only where `EntityRunPolicy` allows it: on every route only when the collection ranks names
(owner, walkthrough 2026-11-13), on this Mac's model only when every page is typed or printed, never on handwriting read
by Apple Vision, and never the sender from Apple Vision text (where the call does not run, the sidecar leaves out the
tagging reply's `author_name` on Apple Vision text too). Only the document's own text is sent (no nearby documents). Each returned name is
checked against that text (`EntityExtractor.evidence`) and written to the sidecar's `entities` object as quoted or
inferred. Measured before it shipped: `segbench-results/ent-feature.md` (the bench copy is `segbench/ent_feature.py`,
which `test_ent_feature.py` compares with the Swift).

```
You are extracting correspondence metadata from one document in a historical archive: a letter, memo or telegram. The text below was read from a photograph by machine OCR and may contain recognition errors.

---
{document text, first 8,000 characters on a cloud route; first 3,000 on a model served on this Mac}
---

Respond with ONLY a JSON object of this shape:
{"sender": [{"name": "...", "quote": "..."}], "recipient": [{"name": "...", "quote": "..."}], "sending_place": [{"name": "...", "quote": "..."}]}

Rules:
- "sender": the person who wrote or signed the document (a signature, a typed name under the closing, a "From:" line). If no person is named as its writer, the organisation it comes from. Typist's initials and enclosures are not senders.
- "recipient": the person or people it is addressed to (the inside address, a "To:" line, the salutation). List each addressee. Copies ("cc") are not recipients.
- "sending_place": where it was sent from (the letterhead's or the dateline's city), as "City, State" or "City, Country". Only a place the document writes (a dateline, a letterhead or an address): an empty list when it writes none, never a place inferred from an institution's name, the collection or other documents.
- "name": the normalised name, as "Given Surname" without titles (no Mr., Dr., Professor, President); correct obvious OCR errors in it.
- "quote": the name exactly as it is written in the OCR text above, recognition errors included, copied character for character; null when the name is not written in the text (for example only a role is written, such as "Dear Mr. President", and you know who held it).
- Use an empty list for a field the document does not let you fill. Use only this document.
```

## 9. Dating Prompts (the trace call and the image pass)

**Source:** `DateRoute.swift` — `traceTemplate`, `tracePrompt(text:near:)`, `imagePrompt` (W46.date-route)

**The trace call, since W49.proc-metadata-unified-apply, only on a model on this Mac and on the manual auto-date paths**
(the tagging sheet's prefetch and the manual segment card); everywhere else the one metadata call (§11) gives the date,
read as a trace reply by the same route and evidence check, with what that call sent as the context. The image pass is
unchanged. A dedicated dating call after the tagging call, on every document with text (never a box or folder label, nor a
document whose Live Capture phone or Mac-card year wins), in Process Files, Live Capture's automatic tagging and the manual auto-date
(the tagging sheet's prefetch and the manual segment card, W46.date-route-other-paths). Its reply replaces the tagging call's date by the route of
`execution-plans/processing-review/13-stage-rules/08-dating.md` §3: a year a rule candidate in the document's own text
carries is explicit (no `Date Uncertain`, though the reply's own `date_uncertain` may add it, owner 2026-11-12); a year
taken from a neighbour is written only when its quote passes `DateRoute.evidenceCheck`, always with `Date Uncertain`;
otherwise no year. The image pass is sent only where the own text has no year candidate (or on every document with the
"Search the page image for dates on every document" switch on), and only through a remote gateway, as
`gemini-3.7-flash` (temperature 0, reasoning low, 4,096 tokens, the pages first at 2,400 px); its document date counts
when that year is written in a date it quoted, and stamp dates go to the sidecar as second-role dates. Both prompts are
the bench's own, byte for byte (`segbench/date_traceable.TRACE` "neigh", `segbench/date_image.PROMPT`), checked by
`scripts/test-date-route.sh` on the cases `segbench/date_route_cases.py` writes. Measured:
`segbench-results/date-route-pipeline.md`.
A collection whose numeric dates are day first (`numericDatesDayFirst`, owner 2026-11-24) gets one more line after the
image prompt, `Numeric dates on these pages are written day first (DD/MM/YYYY): 04/07/1962 is 4 July 1962.`
(`DateRoute.imagePromptForOrder`); the default prompt is unchanged.

Trace prompt:

```
You are dating a document from a historical archive for a scholar who will check your evidence.

The document's OCR text (id "self"):
---
{document text: its first four pages, first 3,000 characters}
---

Nearby documents from the same folder, in folder order (P1 is just before this document, N1 just after), each headed by its id:
{each neighbour, P3 P2 P1 N1 N2 N3: "[P1]", its first two pages' first 600 characters, "---"}

Dates a rule found printed in the nearby documents (id, year, the line):
{"[P1] 1947 (\"the line\")", one line a neighbour, or "(none found)"}

Give the year this document was written.
- If the document prints its own date, use that year and quote the date from "self".
- Otherwise estimate it from the nearby documents: quote the nearby text that carries the year and give that document's id.
- Give an interval lo to hi that you are 90% sure contains the year (lo = hi when the document prints its date).
- date_uncertain is true when this document does not print its own year.
- A quote must be copied exactly from the document you cite and must contain the year. If nothing supports any year, give "year": null.

Respond with ONLY a JSON object, for example:
{"year": 1947, "lo": 1946, "hi": 1948, "date_uncertain": true, "evidence": {"neighbour": "P1", "quote": "March 3, 1947"}}
```

Image pass (sent after the page images):

```
These are the first pages of one archival document, in order (page 1, then page 2 if given). Find every date written on them: full dates, a month and year, or a year alone, wherever it is (letterhead, dateline, body, signature, stamp, handwriting in a margin). Copy each exactly as it appears, and say where it is. Then give the date the document itself was written or sent, if the pages show it; a date merely mentioned in the text is not it.
Respond with ONLY a JSON object:
{"dates": [{"quote": "<exactly as on the page>", "page": 1, "where": "letterhead|dateline|body|signature|stamp|margin|other", "kind": "printed|typed|handwritten|stamped", "year": 1968, "month": 3}], "document_date": {"year": 1968, "month": 3, "quote": "<the quote it comes from>"}}
Use null for an unknown month or year, and "document_date": null if the pages do not show the document's own date.
```


## 10. Item-Field Prompt (kind, title, byline, publication, issue date, recipient place)

**Source:** `ItemFieldExtractor.swift` — `template`, `prompt(texts:)` (W47.item-fields-build)

Since W49.proc-metadata-unified-apply the gateway half of this call is the one metadata call (§11), which sends the same
page images; the Mac's two local calls below are unchanged (a Local Agent or local-gateway run). A dedicated call after the
tagging and dating calls, on every document with text (never a box or folder label, nor a
Mac-tagged or human-tagged segment), only on a remote gateway (the measured route: Gemini 3.7 Flash, temperature 0, low
reasoning, 8,192 tokens) and only with sidecars on. It sends every page's image (the first 8 and the last 2 of a longer
document, upright, 1,600 px on the long side; on this Mac, the first 4 and the last 2 at 1,280 px, with the prompt's
opening naming 4 and 2 — `W52.proc-mac-item-fields-six-page-cap`) and the pages' text, each under `[page i of n]`, cut at 16,000
characters, in `{text}`. The label definitions are applied to the reply (a letter, memo or telegram has no byline,
publication or publication date; a letter or telegram no title), then `ItemFieldPolicy` fills only what the bench
measured clearing the fill rule (`segbench-results/item-fields-score.md`): kind, title and publication on every kind,
byline and publication date on the published kinds, recipient place on correspondence (an all-capitals title in title
case on the page-2 header, as read in the sidecar). The
result goes to the sidecar's `item_fields` object and the page-2 header's item-field lines (SPEC §2-page PDF). The
bench copy is `segbench/item_fields_retruth.py` PROMPT, which `test_item_fields_app.py` compares with the Swift.

```
You are labelling catalogue fields for a test set built from a historical archive. You get images of the pages of one document (all of them, or for a long document the first 8 and the last 2) and the text machine OCR read from them, with page marks (it may be noisy). Read the images as well as the text.

Reply with JSON only, in this form:
{"kind": one of "letter", "memo", "telegram", "newspaper article", "magazine article", "journal article", "newsletter", "clipping", "report", "speech", "press release", "photograph", "other",
 "title": "..." or null,
 "byline": ["...", ...],
 "publication": "..." or null,
 "publication_date": "YYYY-MM-DD" or "YYYY-MM" or "YYYY" or null,
 "recipient_place": ["...", ...],
 "quotes": {"title": "...", "byline": "...", "publication": "...", "publication_date": "...", "recipient_place": "..."}}

Definitions.
- kind: what the document is. "clipping" is a printed cutting whose kind of periodical cannot be told.
- title: the title or headline the document itself states, OCR errors corrected (a memo's subject line counts; a report's title page). null for a letter, telegram or note, and when no title is printed. A letterhead (the sender's organisation printed at the top) is not a title.
- byline: the authors credited on a published piece or a report ("By ...", an author line), as "Given Surname" without titles. A report, press release or speech that names no person as its author: the organisation that issued it. An unsigned newspaper or magazine piece: []. [] for correspondence (its sender is not a byline).
- publication: the newspaper, magazine, journal or newsletter the piece was printed in, as named in its masthead, running head, or a note written on the clipping. null when not stated, or when the document was not printed in one (a letterhead is not a publication; a column's or section's name is not the publication).
- publication_date: the issue date printed with the piece (masthead, running head, or a note on the clipping). null when not stated, and always null for a letter, memo or telegram (its own date is not a publication date).
- recipient_place: where the addressee is, from the inside address, a "To:" line or an envelope, on any page, as "City, State" for the United States or "City, Country" elsewhere. [] when not written or not correspondence.
- quotes: for each field you filled, the words in the OCR text it was read from, copied exactly as the OCR text has them (errors included); null when it is not in the OCR text (read from the image only).
- Do not guess from general knowledge. Use only this document.

OCR text:
---
{text}
---
```

## 11. The One Metadata Call (tags, date, names, item fields, enclosure)

**Source:** `ProcessorCore` — `UnifiedMetadata.template` and `UnifiedMetadata.prompt`. The app calls them from `UnifiedMetadata+Run.swift`.

One call after OCR per document with text (never a box or folder label, nor a Mac-tagged or human-tagged segment), in
Process Files and Live Capture's automatic tagging, on every route but a model on this Mac (which keeps §5, §8, §9's trace
and §10). The bench's lead request (`segbench/metadata_unified.lead_prompt`; `test_metadata_unified_app.py` compares the
template, and `UnifiedMetadataTests` checks the rendered prompts byte for byte), measured GO with page images (`segbench-results/metadata-unified-lead.md`).
The [shipped gateway replay](segbench-results/metadata-gateway-replay.md) measures Gemini 3.7 Flash
on the same panel, including dates after evidence checking and propagation.

- **Text:** every page, trimmed, a blank line between; up to 8,000 characters whole, else the first 6,000 and the last
  2,000 around the omission marker `[... middle of document omitted ...]` (owner, 2026-11-25), so a long letter's
  signature is read.
- **Neighbours:** up to three documents either side (labels skipped), P3 P2 P1 N1 N2 N3, each its first two pages'
  opening: P1 1,500 characters (the enclosure question reads it), the others 600; below them the year a rule finds in
  each one's first 600 characters. Live Capture sends none.
- **Order:** `{order}` is "day before month" when the collection's numeric dates are day first (`numericDatesDayFirst`),
  else "month before day".
- **Vocabulary:** a collection's controlled vocabulary replaces the subject_tags rule with "2 to 6 tags chosen ONLY from
  this controlled vocabulary: [...]. Use only tags from this list that are relevant to the document. Do not invent new
  tags." (not measured; the reply is held to the list as before).
- **Route:** on a remote gateway (the measured route) Gemini 3.7 Flash, temperature 0, reasoning low, 8,192 tokens, with
  the page images first (all, or the first 8 and the last 2, upright, 1,600 px); if that call fails the same prompt goes
  text only to the gateway's own model. On a direct key or a Local Agent, text only on the run's own route.
- **The reply:** `kind` is the tags' format; the subjects are held to the vocabulary and never `OCR Poor`; the date is
  read as a trace reply (§9's route and `DateRoute.evidenceCheck`, against what this call sent), then the image pass
  where the text has no year; on the measured route the names (`EntityExtractor.evidence`, `EntityRunPolicy`) and the
  item fields (`ItemFieldPolicy`); elsewhere the names keep §8's call. A `sent_with_previous` answer whose quote is in the
  document's or P1's text becomes an enclosure relation as the OCR `[enclosure]` marker does (W37.dual-date), unless
  review already judged the page's relation.

```
You are cataloguing one document from an archive for a researcher who will check every value against the text. The text was read from photographs by machine OCR and may contain recognition errors. The document may be in any language and from any country or period; do not assume a country, language, period or subject that the text does not show.

The document's OCR text (id "self"). When shortened, the omission marker separates two excerpts. Quote each piece of text evidence from its own excerpt. Read the page images too if they are attached.
---
{text}
---

The documents next to it in the same folder, in folder order, each headed by its id (P1 is just before this document, N1 just after; P1 is given at more length):
{near}
Dates a rule found printed in the nearby documents (id, year, the line):
{rule_dates}

Reply with JSON only, in this form:
{"kind": one of "letter", "memo", "telegram", "newspaper article", "magazine article", "journal article", "newsletter", "clipping", "report", "speech", "press release", "photograph", "other",
 "title": {"value": "...", "quote": "..."} or null,
 "byline": [{"name": "...", "quote": "..."}],
 "publication": {"value": "...", "quote": "..."} or null,
 "publication_date": {"value": "YYYY-MM-DD" or "YYYY-MM" or "YYYY", "quote": "..."} or null,
 "sender": [{"name": "...", "quote": "..."}],
 "recipient": [{"name": "...", "quote": "..."}],
 "sending_place": [{"name": "...", "quote": "..."}],
 "recipient_place": [{"name": "...", "quote": "..."}],
 "date": {"year": 4-digit number or null, "month": 1-12 or null, "day": 1-31 or null, "lo": year, "hi": year,
          "date_uncertain": true or false, "source": "self" or a neighbour's id, "quote": "..."},
 "subject_tags": ["...", ...],
 "enclosure": {"announces": true or false, "announces_quote": "..." or null,
               "sent_with_previous": true or false, "sent_with_quote": "..." or null, "confidence": 0 to 1}}

Definitions.
- kind: what the document is. "clipping" is a printed cutting whose kind of periodical cannot be told.
- title: the title or headline the document itself states, OCR errors corrected (a memo's subject line counts; a report's title page). null for a letter, telegram or note, and when no title is printed. A letterhead (the sender's organisation printed at the top) is not a title.
- byline: the authors credited on a published piece or a report (an author line), without titles or honorifics. A report, press release or speech that names no person as its author: the organisation that issued it. An unsigned newspaper or magazine piece: []. [] for correspondence (its sender is not a byline).
- publication: the newspaper, magazine, journal or newsletter the piece was printed in, as named in its masthead, running head, or a note written on the clipping. null when not stated, or when the document was not printed in one (a letterhead is not a publication; a column's or section's name is not the publication).
- publication_date: the issue date printed with the piece (masthead, running head, or a note on the clipping). null when not stated, and always null for a letter, memo or telegram (its own date is not a publication date).
- sender: for a letter, memo or telegram, the person who wrote or signed it (a signature, a typed name under the closing, a "From" line); if no person is named as its writer, the organisation it comes from. Typists' initials and enclosures are not senders. [] for other kinds.
- recipient: for a letter, memo or telegram, the person or people it is addressed to (the inside address, a "To" line, the salutation), each addressee listed. Copies are not recipients. [] for other kinds.
- sending_place: for a letter, memo or telegram, where it was sent from, as the letterhead, dateline or address writes it. recipient_place: where the addressee is, from the inside address, a "To" line or an envelope. Give each place as its town or city followed by the larger place the document names with it (the state or corresponding province, or the country if no state or province is written), and nothing the document does not write: never a place inferred from an institution's name or from other documents. [] when none is written or the document is not correspondence.
- name (in byline, sender, recipient): the person's full name as the document gives it, without titles or honorifics, OCR errors corrected; an organisation by its name.
- date: when this document was written or sent. If it prints its own date, give that date, quote it from "self", and set lo = hi = year and date_uncertain false. Otherwise estimate the year from the nearby documents: quote the nearby text that carries the year, give that document's id as source, set lo and hi to an interval you are 90% sure holds the year; month and day stay null unless this document prints them. date_uncertain is true whenever the year does not come from this document's own text (source is not "self"). If nothing supports any year, give year, lo, hi, source and quote as null. A date merely mentioned in the text (an event, a reply to an earlier letter) is not the document's date. For an ambiguous all-numeric date, this collection reads {order}. If only one number can be the month, use that number as the month.
- subject_tags: 2 to 6 subject tags naming what the document is about, specific enough to find it again (a field, an issue, an institution's work, an event), in the document's own terms; not broad words such as "politics" or "history", and not the document's kind, date or people.
- enclosure: announces is true when this document says that it sends something with it (an enclosure, an attachment, a copy sent along), with the words that say so. sent_with_previous is true when this document was sent WITH P1, as its enclosure or attachment (a report, memo, list, clipping or someone else's letter that P1's writer sent along); false when it is simply the next item in the folder, such as a reply, a later letter or an unrelated paper. Most documents were not sent with the one before them: answer true only when the words of P1 or of this document show it (P1 announcing an enclosure that this document is, or this document saying it goes with P1); a shared subject, correspondent or date is not enough. sent_with_quote is those words, copied from the text (not an id), or null. confidence is how sure you are that it was sent with P1.
- quote (every "quote" field): the words the value was read from, copied character for character from the OCR text of the document it cites, recognition errors included; null when the value is not written there (for example only a role is written and you know who held it). A date's quote must contain its year.
- Use null or [] for a field the document does not let you fill. If attached images supply a value absent from the OCR, leave its OCR quote null. Use only the supplied evidence, not general knowledge.
```

---

## Notes

- **Mistral OCR** uses Mistral's dedicated OCR endpoint (`/v1/ocr`) and does not receive a custom prompt. It returns markdown-formatted text.
- The OCR prompt (1) is sent with the image to Anthropic and Gemini providers, and also through the **OpenAI-compatible gateway** (`OpenAICompatibleClient` reuses `OCRPrompt.build`). For Anthropic, the previous page image can also be included alongside the current page image.
- All prompts truncate input text to prevent excessive token usage (2000–3000 chars for document text, 500 chars for previous page context).
