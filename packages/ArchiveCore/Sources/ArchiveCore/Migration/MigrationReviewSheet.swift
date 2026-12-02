import Foundation

enum MigrationReviewSheet {
    static func html(_ manifest: MigrationManifest, inventory: MigrationInventory, sha256: String) -> String {
        let counts = MigrationReports.counts(manifest)
        let coverage = MigrationReports.coverage(manifest)
        var thumbnails: [String: String] = [:]
        for file in inventory.files where file.root == "primary" {
            if let data = file.thumbnail, data.utf8.count <= 2_000_000,
               let png = Data(base64Encoded: data), png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) {
                thumbnails[file.path] = png.base64EncodedString()
            }
        }
        let reasonOptions = counts.keys.sorted().map { "<option>\(escape($0))</option>" }.joined()
        let cards = manifest.entries.map { card($0, thumbnails: thumbnails) }.joined(separator: "\n")
        let coverageRows = coverage.map { row in
            let rule = row.rule
            let descriptions = ([rule.instruction] + [rule.rationale, rule.confidence.map { "Confidence · " + $0 }]
                .compactMap { $0 } + rule.questions).map { "<p>\(escape($0))</p>" }.joined()
            return "<tr><th scope='row'>\(escape(rule.id))</th><td>\(row.count)</td><td>\(descriptions)" +
                row.examples.map(escape).joined(separator: "<br>") + "</td></tr>"
        }.joined()
        let unused = manifest.unusedColumns.sorted(by: { $0.key < $1.key }).map {
            "\($0.key) · \($0.value.joined(separator: ", "))"
        }
        let orphanRows = manifest.orphans.map(MigrationReports.describe)
        let sourceIssues = manifest.inventoryIssues.map { "\($0.code) · \($0.detail)" }
        let unassigned = MigrationReports.unassignedMetadata(manifest, inventory: inventory).map(MigrationReports.describe)
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <title>Migration review · Archive Suite</title>
        <style>\(styles)</style>
        </head>
        <body data-manifest="\(sha256)">
        <main>
        <header>
          <p class="brand">Archive Suite</p>
          <h1>Migration review</h1>
          <p>Check the proposed fields and source evidence. Choose Accept, Skip, or Needs review for each item.
          Accept keeps the listed proposals. Unresolved metadata is omitted. Leave a note for any correction.</p>
          <p>Download your decisions, then apply the file using the Terminal command in the migration guide.</p>
        </header>
        <section class="toolbar" aria-label="Review filters">
          <label>Find an item <input type="search" id="search" placeholder="Source or output path"></label>
          <label>Decision <select id="status"><option value="">All decisions</option><option value="review">Needs review</option>
            <option value="accept">Accept</option><option value="skip">Skip</option></select></label>
          <label>Review reason <select id="reason"><option value="">All reasons</option>\(reasonOptions)</select></label>
          <button type="button" class="primary" id="download">Download decisions</button>
          <p class="count" id="count" role="status">\(manifest.entries.count) items</p>
        </section>
        <section aria-labelledby="audit-heading" class="audit">
          <h2 id="audit-heading">Mapping audit</h2>
          <details><summary>Rule coverage (\(coverage.count))</summary>
            <table><thead><tr><th scope="col">Rule</th><th scope="col">Items</th><th scope="col">Examples</th></tr></thead>
            <tbody>\(coverageRows)</tbody></table>
          </details>
          \(details("Unused table columns", unused))
          \(details("Unmatched metadata rows", orphanRows))
          \(details("Unassigned file metadata", unassigned))
          \(details("Inventory issues", sourceIssues))
        </section>
        <section aria-labelledby="items-heading">
          <h2 id="items-heading">Proposed items</h2>
          \(cards)
        </section>
        </main>
        <script>\(script)</script>
        </body></html>
        """
    }

    private static func card(_ entry: MigrationManifest.Entry, thumbnails: [String: String]) -> String {
        let status: [(MigrationManifest.Decision, String)] = [(.review, "Needs review"), (.accept, "Accept"), (.skip, "Skip")]
        let options = status.map { decision, label in
            "<option value='\(decision.rawValue)'\(entry.decision == decision ? " selected" : "")" +
            "\(decision == .accept && !entry.canAccept ? " disabled" : "")>\(label)</option>"
        }.joined()
        let proposed = MigrationReports.facts(entry).map { field, fact in
            let evidence = fact.evidence.map { "<li>\(escape(MigrationReports.describe($0)))</li>" }.joined()
            return """
            <div><dt>\(escape(field))</dt><dd>\(escape(fact.value.display))
              <details><summary>Evidence · \(escape(fact.rule))</summary><ul>\(evidence)</ul></details>
            </dd></div>
            """
        }.joined()
        let facts = proposed.isEmpty ? "<p>No catalogue fields proposed.</p>" : "<dl class='facts'>\(proposed)</dl>"
        let issues = entry.issues.map { "<li><strong>\(escape($0.code))</strong> · \(escape($0.detail))</li>" }.joined()
        let thumbnail = entry.sourcePaths.lazy.compactMap { path in thumbnails[path].map { (path, $0) } }.first.map { path, png in
            """
            <figure><img loading="lazy" alt="First page of \(escape(path))" src="data:image/png;base64,\(png)">
            <figcaption><span>\(escape(path))</span><button class="rotate" type="button">Turn preview</button></figcaption></figure>
            """
        } ?? ""
        let originals = entry.originals.isEmpty ? "" : "<p>Originals · \(escape(entry.originals.joined(separator: ", ")))</p>"
        return """
        <article data-item="\(entry.id)" data-decision="\(entry.decision.rawValue)"
            data-reasons="\(escape(entry.issues.map(\.code).joined(separator: " ")))"
            data-search="\(escape((entry.sourcePaths + [entry.target ?? ""]).joined(separator: " ")))">
          <h3>\(escape(MigrationReports.label(entry)))</h3>
          <p class="target">\(escape(mode(entry.mode))) · \(escape(entry.target ?? "No output path"))</p>
          \(originals)
          \(entry.issues.isEmpty ? "" : "<ul class='issues'>\(issues)</ul>")
          \(thumbnail)
          \(details("Source files", entry.sourcePaths))
          \(facts)
          \(details("Unmapped values", entry.unmapped.map(MigrationReports.describe)))
          <div class="answer">
            <label>Decision <select class="decision">\(options)</select></label>
            <label>Optional note <textarea class="note" rows="2" maxlength="4000">\("\n" + escape(entry.note ?? ""))</textarea></label>
          </div>
        </article>
        """
    }

    private static func mode(_ key: String) -> String {
        switch key {
        case "pdf": "PDF copy"
        case "wrap-image-pdf": "Image folder to PDF"
        case "stage-for-processor": "Processor staging folder"
        default: "Image route needed"
        }
    }

    private static func details(_ title: String, _ lines: [String]) -> String {
        guard !lines.isEmpty else { return "" }
        let rows = lines.map { "<li>\(escape($0))</li>" }.joined()
        return "<details><summary>\(escape(title)) (\(lines.count))</summary><ul>\(rows)</ul></details>"
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static let styles = """
    :root { color-scheme: light; --paper:#faf8f3; --card:#fffefa; --ink:#242820; --muted:#4f594c;
      --line:#dfdfd2; --accent:#285443; --warning:#6b4412; font:16px/1.55 system-ui,sans-serif; }
    * { box-sizing:border-box; }
    body { margin:0; background:var(--paper); color:var(--ink); }
    main { width:min(1080px, 100% - 2.5rem); margin:0 auto; padding:2.5rem 0 4rem; }
    header { max-width:70ch; margin-bottom:2rem; }
    .brand { color:var(--accent); font-weight:700; margin:0 0 .25rem; }
    h1,h2,h3,p { margin:0 0 .6rem; overflow-wrap:anywhere; }
    h1 { font:600 clamp(2.6rem,6vw,4.4rem)/1.08 Georgia,serif; letter-spacing:-.045em; }
    h2 { font:600 1.65rem/1.25 Georgia,serif; margin-top:1.5rem; }
    h3 { font-size:1.13rem; }
    label { display:flex; flex-direction:column; gap:.23rem; min-width:0; font-weight:650; }
    input,select,textarea,button { font:inherit; color:inherit; border:1px solid #92998d; border-radius:.4rem;
      padding:.45rem .65rem; background:white; min-width:0; }
    :focus-visible { outline:3px solid #3b735e; outline-offset:2px; }
    button { cursor:pointer; }
    .primary { background:var(--accent); color:white; border-color:var(--accent); font-weight:700; }
    .toolbar { display:grid; grid-template-columns:1.4fr 1fr 1fr auto; align-items:end; gap:.8rem; }
    .count { grid-column:1/-1; color:var(--muted); margin:0; }
    .audit { margin:1.5rem 0 2rem; padding:0 0 1rem; border-bottom:1px solid var(--line); }
    details { padding:.23rem 0; overflow-wrap:anywhere; }
    summary { cursor:pointer; color:var(--accent); font-weight:600; }
    table { width:100%; text-align:left; border-collapse:collapse; }
    th,td { padding:.35rem .65rem; border-bottom:1px solid var(--line); vertical-align:top; overflow-wrap:anywhere; }
    article { margin:.8rem 0; padding:1.1rem 1.3rem; background:var(--card); border:1px solid var(--line); border-radius:.55rem; }
    .target { color:var(--muted); }
    .issues { color:var(--warning); background:#faf1dd; padding:.6rem .75rem .6rem 2rem; border-radius:.35rem; }
    li { overflow-wrap:anywhere; }
    .facts { margin:.55rem 0; display:grid; grid-template-columns:repeat(auto-fit,minmax(min(100%,230px),1fr)); gap:.7rem; }
    .facts > div { border-top:1px solid var(--line); padding:.35rem 0; min-width:0; overflow-wrap:anywhere; }
    dt { color:var(--muted); font-weight:650; }
    dd { margin:0; white-space:pre-wrap; }
    figure { margin:.7rem 0; width:min(100%,320px); }
    .preview { display:grid; place-items:center; aspect-ratio:1; min-width:0; background:#f0eee7; overflow:hidden; }
    figure img { display:block; width:100%; height:100%; object-fit:contain; }
    figcaption { display:flex; justify-content:space-between; align-items:center; gap:.5rem; overflow-wrap:anywhere; }
    .answer { display:grid; grid-template-columns:minmax(140px,190px) 1fr; gap:.8rem; align-items:start; margin-top:.9rem; }
    textarea { resize:vertical; }
    @media (max-width:740px) { .toolbar { grid-template-columns:1fr 1fr; } }
    @media (max-width:440px) { .toolbar,.answer { grid-template-columns:1fr; } main { width:calc(100% - 1.4rem); } }
    """

    private static let script = """
    const cards = Array.from(document.querySelectorAll('[data-item]'));
    const search = document.getElementById('search');
    const status = document.getElementById('status');
    const reason = document.getElementById('reason');
    const count = document.getElementById('count');
    function filter() {
      let visible = 0;
      const query = search.value.trim().toLowerCase();
      for (const card of cards) {
        const decision = card.querySelector('.decision').value;
        card.hidden = !card.dataset.search.toLowerCase().includes(query)
          || Boolean(status.value && decision !== status.value)
          || Boolean(reason.value && !card.dataset.reasons.split(' ').includes(reason.value));
        if (!card.hidden) visible += 1;
      }
      count.textContent = visible + ' of ' + cards.length + ' items';
    }
    search.addEventListener('input', filter);
    status.addEventListener('change', filter);
    reason.addEventListener('change', filter);
    for (const card of cards) {
      card.querySelector('.decision').addEventListener('change', filter);
    }
    for (const button of document.querySelectorAll('.rotate')) {
      const image = button.closest('figure').querySelector('img');
      const frame = document.createElement('div');
      frame.className = 'preview';
      image.before(frame);
      frame.append(image);
      let degrees = 0;
      button.addEventListener('click', () => {
        degrees = (degrees + 90) % 360;
        image.style.transform = 'rotate(' + degrees + 'deg)';
      });
    }
    document.getElementById('download').addEventListener('click', () => {
      const decisions = Object.create(null);
      const notes = Object.create(null);
      for (const card of cards) {
        const decision = card.querySelector('.decision');
        const note = card.querySelector('.note');
        const id = card.dataset.item;
        if (decision.value !== card.dataset.decision) decisions[id] = decision.value;
        if (note.value !== note.defaultValue) notes[id] = note.value;
      }
      const payload = {schemaVersion: 1, manifestSHA256: document.body.dataset.manifest, decisions, _notes: notes};
      const url = URL.createObjectURL(new Blob([JSON.stringify(payload, null, 2)], {type:'application/json'}));
      const anchor = document.createElement('a');
      anchor.href = url;
      anchor.download = 'migration-decisions.json';
      document.body.append(anchor);
      anchor.click();
      anchor.remove();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    });
    """
}
