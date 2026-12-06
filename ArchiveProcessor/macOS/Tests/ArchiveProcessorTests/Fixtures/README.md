# W52 printed navigation fixtures

[printed-navigation.json](printed-navigation.json) contains synthetic OCR text and geometry for seven short
cases. The fixture starts at the OCR output so the tests can replay it with no scans or model calls. Each
`box` gives normalized `[x, y, width, height]` with a top-left origin. Page indices are zero-based physical
pages. `folio` records the printed page label independently of the physical index.

`notes` links an inline marker ID to the first line of a footnote or endnote. `citations` links a body line
ID to a bibliography entry. Wrapped continuations, an unread page variant, and a place named Berlin alongside
an author named Berlin exercise the current link finders. A negative expectation is an empty link list.

`navigation` is the expected answer for `W52.proc-toc-index-links-core`. It identifies each section heading,
the lines belonging to each entry, and the target position for each printed folio. Range examples expand to
their included printed pages. `alternatives` records repeated printed folios for which the reader should
withhold a link. An index entry with `see` refers to another entry. An empty `navigation` says the page is
an ordinary table or prose. The fixture checks these answers against the annotated pages.
