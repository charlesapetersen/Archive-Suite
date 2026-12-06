# Seed a library with DEVONthink tags

Open the prepared `.archivenotes` package with **File ▸ Open Library…**. Start typing in the Tags field of your first note to see suggestions. Choosing a suggestion adds a tag chip to that note. The seeded tags also appear in bulk editing, templates, and search.

## Build a fresh seed

Work offline in a separate DEVONthink session with disposable database copies in a local temporary directory. Copy each database package independently, preserving its files. If a copy carries `DEVONthink.lock` from the source, remove the lock from the **copy**. Open the copies one at a time because Finder duplicates can share a DEVONthink database ID. Keep the database copies and tag exports outside tracked files.

Launch the installed DEVONthink application in the offline session. macOS may ask to allow the script to control DEVONthink. From the repo root, run the extractor once per copy. Set `$scratch` to the temporary directory and `$private` to an existing private output directory. Substitute your copy names in the example.

```sh
(
set -e
umask 077
tools=ArchiveNotes/tools/devonthink-import
for database in Example Other; do
  osascript -l JavaScript "$tools/extract_tag_metadata.js" \
    "/Applications/DEVONthink 3.app" "$scratch/$database.dtBase2" > "$private/$database-tags.json"
done
python3 "$tools/seed_notes_tags.py" --out "$private/Phase 1.archivenotes" \
  "$private/Example-tags.json" "$private/Other-tags.json"
)
```

The extractor reads tag metadata and closes each scratch copy. The seeder keeps numbered subject tags, removes tags used only by trashed records and the three excerpt controls, and merges duplicates across the supplied databases. It creates a new library with an empty `items/` directory and a local `tag-seed.json` file. The command refuses to overwrite an existing package. The scratch copies and intermediate exports can be discarded after the library is prepared.
