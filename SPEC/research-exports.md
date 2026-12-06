# Archive Reader research exports and Notes handoff

In Archive Reader, choose **Selection ▸ Export…**. **Finding Aid for Current List** exports the table in its displayed order, including the current Smart Folder and any filters applied to it. **Finding Aid for Selection** exports the selected rows in table order. In the document window the Selection menu exports the open document. The table's right-click **Export…** acts on the selection.

Reader offers finding aids as UTF-8 CSV, tab-separated text, and Markdown tables. A finding aid carries separate document and Sent With dates, the container, title, sender, recipient, subjects, page count, Read state, quality, filename, and a durable Reader link. The dates retain their precision and mark uncertainty when recorded. Blank fields mean Reader has no value. CSV and TSV quote cells containing their delimiter, quotation marks, or line breaks. A leading apostrophe protects formula-like metadata when it is opened in a spreadsheet. Markdown uses explicit archive links.

For a legacy PDF, Page Count is the number of pages in the file, including any OCR pages. When a catalogue PDF contains multiple documents, each document gets its own row and a link to its first page. Page Count gives that document's pages in the exported file. Read state and quality describe the file. Reader uses verified catalogue facts for adopted PDFs, and the PDF header and item-field corrections for legacy PDFs. It leaves page count blank when it cannot read a PDF or when the source is a non-PDF image.

**RIS…** and **BibTeX…** export structured references for import into reference managers. Common item kinds and fields map to the destination format. Notes fields retain archival location details, correspondence, date precision and uncertainty, and the filename when the reference format has no dedicated field. The reference manager formats citations from these files. Reference files can be exported before a durable Reader link is available. Finding aids require a linked archive.

Choose a destination folder outside the archive. Reader creates a new file and adds a number when that name is already taken. **Copy Archival Location** copies a plain breadcrumb for the repository, collection, box and folder, omitting missing levels. Multiple selected files can produce multiple distinct breadcrumbs, one per line.

Select one file and choose **New Note in Archive Notes** from Selection or the right-click menu. Notes opens a new Inbox note in the current library with a durable source block. Open or create a Notes library first if there is none.

## Handoff contract

Reader opens `archivenotes://new-note?token=<UUID>` in Archive Notes. The token points to a one-use, host-only named pasteboard `com.archivesuite.new-note.<lowercase UUID>` containing the corresponding `archivereader://reveal` URL. The general clipboard is independent of the handoff. Notes requires this local ticket before it will create a note. Notes takes the ticket before queueing the request and checks that it contains a Reader source with a relative archive path and an optional valid page. Reader expires unclaimed tickets after one minute. Notes waits for library startup before saving the note through its normal note store. The `archivenotes://open` route continues to open existing notes.
