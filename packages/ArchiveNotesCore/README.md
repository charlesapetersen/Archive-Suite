# ArchiveNotesCore

Swift 6 library for macOS 14 and later. Archive Notes and headless clients use the
same Notes models, on-disk formats and search rules.

- `NoteStore` is the actor that reads and writes note Markdown and assets in an
  explicitly supplied library. Use `withItem` for read-modify-write edits within
  that store actor. Guarded cross-process writes are tracked in W51.agent-notes-write.
- `FrontMatterCodec` and `BlockParser` own the Markdown front matter and block
  format, including unknown fields and source provenance.
- `OrganizationFile` reads and exports the folder, membership and template graph.
- `NotesIndex` uses a caller-supplied SQLite URL. Reuse `NoteIndexRow` to project
  items and `NotesAdvancedSearch` to evaluate search rules.

The package links the UI-free `ArchiveCore` product. The app owns its bookmarks,
window and editor state, and index scheduling. Headless
clients supply their own authorized library paths and disposable index location.

Run from this directory with `swift test`. The package tests use temporary libraries.
