# W52 international containers and migration fixtures

All records, paths, references, and stand-in documents were made for tests. Repository prefixes and file formats model
familiar archival conventions.

## International containers

In [international-containers.json](international-containers.json), each tree is a separate archive root. Create its
folders by splitting the relative `path` entries. The corresponding `levels` are the intended Route B level roles
for that root, and `expect` gives the intended resolved fields by `ContainerField` raw value. The transcribed
marker `label` and its `reference` give the matching label evidence for the first file in each tree. Folios are
ordered scratch-file annotations. In `8v–9r`, the two labels mark the extent from the back of leaf 8 to the front of
leaf 9. The final `dates` cases retain their input wording and the intended year, month, and day precision.
`1741/2` assumes the optional Old Style interpretation. These are targets for `W52.intl-containers-pre1800-dates`.

## Migration

Copy [migration/source](migration/source) to a scratch directory to replay inventory and filing. Find the row and attachment expectations in [migration/expected.json](migration/expected.json).

- `zotero.csv` uses representative columns from Zotero's CSV translator. It puts two different PDFs with the same
  basename and one PNG in a semicolon-separated attachment cell, includes a missing PDF and a link-only item, and
  preserves partial and blank dates. A row with two available PDFs is expected to supply two PDF records.
  [Zotero CSV translator](https://github.com/zotero/translators/blob/master/CSV.js)
- `tropy.jsonld` uses a JSON-LD graph with nested photos, a language-tagged title and note, and a crop selection.
  The synthetic paths point to separately collected photos. The first item's order differs from filesystem
  order, and the second item uses one shared photo and one missing photo.
  [Tropy JSON-LD export documentation](https://docs.tropy.org/other-features/export)
- `register.xlsx` and `register.csv` carry the same historian register. It includes leading-zero IDs, partial
  and approximate dates, a pre-1900 date kept as text, one native Excel date, and notes with quotes and a line
  break. An exact relative path picks one PDF. A basename alone can name two PDFs and requires a decision.
  An empty candidate list marks a missing scan. `workbook-formats.xlsx` checks numeric year and month
  precision, leading-zero formatting, shared strings, and sparse worksheet row numbers.
- The `zotero-csl-*.json` files record the source fields, full CSL-JSON export, and the item fields read back by
  Zotero's importer. They cover Unicode creators, partial dates, archive fields and Extra, durable Reader URLs,
  and repeated filenames. The headless check uses the installed Zotero utilities and opens no library.

The legacy inventory tests replay the raw CSV and JSON-LD. Preset tests verify attachment splitting, ordered
photo groups, register previews, and join review. The CSL-JSON cases
exercise the current export and verify the Archive Suite identity and revision markers survive Zotero's importer.
