import Foundation

/// A launch-argument-gated, in-process Zotero response source for the GUI harness. It never opens a
/// socket: all supported requests receive deterministic local JSON, while every normal launch continues
/// to use the production localhost client. This lets the VM prove the full confirmation/write path.
#if DEBUG
private actor ZoteroUITestTransport: ZoteroTransport {
    private var citationReads = 0

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let include = query.first(where: { $0.name == "include" })?.value
        let style = query.first(where: { $0.name == "style" })?.value ?? ""

        if url.path == "/better-bibtex/json-rpc" { return response(url, status: 404, object: [:]) }
        if query.contains(where: { $0.name == "limit" }) { return response(url, status: 200, object: [:]) }
        switch include {
        case "csljson":
            // Zotero's real shape: a string holding a CSL array, with the date parts as strings (W40.d10).
            return response(url, status: 200, object: ["csljson": """
                [{"title": "Analytical Engine Notes", "author": [{"family": "Lovelace", "given": "Ada"}], \
                "issued": {"date-parts": [["1843"]]}}]
                """])
        case "bib":
            if url.path.contains("FAIL1234") { throw URLError(.cannotConnectToHost) }
            if url.path.contains("NOTE1234") {
                try await Task.sleep(for: .seconds(8)) // G16 observes the real chip's loading state.
            }
            citationReads += 1
            let updated = UserDefaults.standard.bool(forKey: "ANUITestZoteroRefresh") && citationReads > 1
            let citation = updated ? "Updated citation for \(style)." : "Citation for \(style)."
            return response(url, status: 200, object: ["bib": "<div class=\"csl-entry\">\(citation)</div>"])
        case nil where url.path == "/api/users/0/items/ABCD1234":
            return response(url, status: 200, object: [
                "key": "ABCD1234",
                "library": ["type": "user", "id": 12345],
                "meta": ["creatorSummary": "Lovelace", "parsedDate": "1843"],
                "data": ["title": "Analytical Engine Notes", "date": "1843"],
            ])
        default:
            throw URLError(.resourceUnavailable)
        }
    }

    private func response(_ url: URL, status: Int, object: [String: Any]) -> (Data, HTTPURLResponse) {
        let data = try! JSONSerialization.data(withJSONObject: object)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        return (data, response)
    }
}
#endif

extension ZoteroClient {
    nonisolated static func appClient(config: Config) -> ZoteroClient {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "ANUITestZoteroStub") {
            return ZoteroClient(transport: ZoteroUITestTransport(), config: config)
        }
        #endif
        return ZoteroClient(config: config)
    }
}
