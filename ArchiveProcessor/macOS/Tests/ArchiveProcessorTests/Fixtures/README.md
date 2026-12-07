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

### Facing spread photographs

Set `ARCHIVE_SPREAD_HOLDOUT` to a scratch directory containing these original downloads. The
photographs stay outside the checkout. `FacingSpreadTests.testPhotographedHoldout` also writes
three generated fixtures to the directory for the headless pipeline check
(`TEXTLAYER_SPREAD_FIXTURES` with `ArchiveProcessor/scripts/test-text-layer.sh`).
The five open bindings have independently inspected full-height cut corridors. The other five
should stay whole. The Wikimedia pages list their photo credits and licenses, and the museum
images are Cleveland Museum of Art Open Access.

| File | SHA-256 | Source |
| --- | --- | --- |
| `coke.jpg` | `3dcf853a0624f0d852440538e67181a1346758eff42f78c8e91d4edd85d0e7c6` | [Coke frontispiece and title page](https://commons.wikimedia.org/wiki/File:Edward_Coke,_The_Fourth_Part_of_the_Institutes_of_the_Laws_of_England_(2nd_ed,_1648,_frontispiece_and_title_page)_-_20131124.jpg) |
| `lusthof.jpg` | `697e075dd31b3e04196508be0fc0ae5b8a05a6d5bf93c243acd40f88046169c1` | [Friesche Lusthof](https://commons.wikimedia.org/wiki/File:Friesche_Lusthof_by_Jan_Jansz_Starter_double_page_1621.jpg) |
| `gutenberg.jpg` | `a3ceb7da9b17a4e9423ab05c4d3812a7b0e3da65d83b2f9b647f3ad87b06dca6` | [Gutenberg open](https://commons.wikimedia.org/wiki/File:Gutenberg_open.jpg) |
| `metz.jpg` | `28e1971878f2c763ad3ad3d3b90c8c8a7aa563182acdb8c8b7c2cff6815fb00c` | [Book of Hours (Use of Metz), open view](https://openaccess-cdn.clevelandart.org/1942.1514.26.b/1942.1514.26.b_alt0_web.jpg) |
| `rome.jpg` | `f50c54c8e393df64d48775707f45bca22abaf7cec58df581e167dadbae0a1d28` | [Printed Book of Hours (Use of Rome), open view](https://openaccess-cdn.clevelandart.org/2009.276/2009.276_alt0_web.jpg) |
| `korin.jpg` | `a100772ce8942485025e4a483318a184c93a3b93e5caf0c4fb588e4f0d24e6a9` | [Scene from The Kōrin Picture Book](https://openaccess-cdn.clevelandart.org/1991.118.1.g/1991.118.1.g_web.jpg) |
| `epistole.jpg` | `5443a99991359abfe96aeceee5301eacba94f17b0bd6eb7b9e42df7b9258f94a` | [Le epistole famig. di Cicerone](https://commons.wikimedia.org/wiki/File:Logio_Le_epistole_famig._di_Cicerone.jpg) |
| `flyleaf.jpg` | `10521f6d07b953e33f15c4791eb5931b131a257f25dddf654bde1ec138a95767` | [Front flyleaf](https://commons.wikimedia.org/wiki/File:Front_flyleaf.jpg) |
| `open-book.jpg` | `6265df9f97023c5f3b31e374bd7b239c670d6af6db8ebeb7125d4b117eacfdcd` | [OpenBook](https://commons.wikimedia.org/wiki/File:OpenBook.jpg) |
| `turning-leaf.jpg` | `aef99512d443555791bf04b104c0b39dd2d141c3ef1a5801695c5e8a87b05e8d` | [Maeve's Book Page Flipping](https://commons.wikimedia.org/wiki/File:Maeve%27s_Book_Page_Flipping_Pt_1.jpg) |
