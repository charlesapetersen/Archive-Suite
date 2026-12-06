import Foundation

extension ZoteroConnector {
    /// App entry point. An off-screen UI test can opt into an in-process HTTP fixture.
    public static func appConnector(port: Int = defaultPort) -> Self {
        #if DEBUG
        if let mode = UserDefaults.standard.string(forKey: "ArchiveUITestZoteroExport"),
           ["round-trip", "drift"].contains(mode) {
            return Self(port: port) { request in
                try await ZoteroExportFixture.shared.send(request, drift: mode == "drift")
            }
        }
        #endif
        return Self(port: port)
    }
}

#if DEBUG
private actor ZoteroExportFixture {
    static let shared = ZoteroExportFixture()
    private var saved: [Data] = []

    func send(_ request: URLRequest, drift: Bool) throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let status: Int
        let body: Data
        switch (request.httpMethod, url.path) {
        case ("GET", "/api/users/0/groups"):
            status = 200
            body = Data("[]".utf8)
        case ("GET", "/api/users/0/items"):
            let items = try saved.map { try JSONSerialization.jsonObject(with: $0) }
            status = 200
            body = try JSONSerialization.data(withJSONObject: items)
        case ("POST", "/connector/saveItems"):
            guard let bytes = request.httpBody,
                  let payload = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let items = payload["items"] as? [[String: Any]] else { throw URLError(.cannotParseResponse) }
            for var item in items {
                if drift {
                    item["title"] = "Earlier Zotero Title"
                    if let extra = item["extra"] as? String {
                        item["extra"] = extra.split(whereSeparator: \.isNewline)
                            .filter { !$0.hasPrefix("ArchiveSuite-Rev:") }.joined(separator: "\n")
                    }
                }
                let key = String(format: "%08d", saved.count + 1)
                saved.append(try JSONSerialization.data(withJSONObject: ["key": key, "data": item]))
            }
            status = 201
            body = Data()
        default:
            throw URLError(.unsupportedURL)
        }
        return (body, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}
#endif
