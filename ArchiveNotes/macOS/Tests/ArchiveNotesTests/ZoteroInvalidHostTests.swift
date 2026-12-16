import Testing
import Foundation
@testable import ArchiveNotes
import ArchiveNotesCore

/// S-174 (W50.rc2-notes-s174-verify): a Host value from Settings that cannot form a URL must give a
/// configuration error before any request, never a crash; ordinary hosts and ports still reach the transport.
/// Settings come from a throwaway defaults domain, and requests go to a stub transport.
@Suite struct ZoteroInvalidHostTests {

    private func client(host: String, port: Int = 23119) -> (ZoteroClient, StubZoteroTransport) {
        let suite = ThrowawayDefaults.name("test.zotero.s174.\(UUID().uuidString)")
        let d = UserDefaults(suiteName: suite)!
        defer { ThrowawayDefaults.discard(suite) }
        d.set(host, forKey: ZoteroSettingsKey.host)
        d.set(port, forKey: ZoteroSettingsKey.port)
        let stub = StubZoteroTransport()
        return (ZoteroClient(transport: stub, config: ZoteroSettings(reading: d).clientConfig), stub)
    }

    private let ref = ZoteroRef(selectLink: "zotero://select/library/items/ABCD1234",
                                itemKey: "ABCD1234", library: .user)

    @Test func generatedHostsEitherKeepTheAddressOrRefuseBeforeTransport() async {
        let seed: UInt64 = 0x50C3_0520
        var rng = NoteFuzzRNG(seed: seed)
        for index in 0..<OutsideInputPropertyTests.iterations {
            let host = "zotero-\(index).test"
            let port = rng.int(1...65_535)
            let (valid, validStub) = client(host: " \(host) ", port: port)
            await validStub.enqueue(statusCode: 200, data: Data())
            #expect(await valid.availability() == .localAPI, "seed \(seed), case \(index), \(host):\(port)")
            #expect(await validStub.invocations.map { $0.request.url?.absoluteString } == ["http://\(host):\(port)/api/"])

            let malformed = "zotero\(rng.pick([" ", "/", "#", "?"]))\(index).test"
            let (invalid, invalidStub) = client(host: malformed, port: port)
            #expect(await invalid.availability() == .unavailable, "seed \(seed), case \(index), \(malformed)")
            #expect(await invalidStub.callCount == 0, "seed \(seed), case \(index), \(malformed)")
        }
    }

    @Test(arguments: ["bad host", "a/b", "::1", "x?y", "a#b", "a:b"])
    func probeWithInvalidHostSendsNothing(host: String) async {
        let (client, stub) = client(host: host)
        #expect(await client.availability() == .unavailable)
        #expect(await stub.callCount == 0)
    }

    @Test(arguments: ["bad host", "::1", "a/b"])
    func fetchesWithInvalidHostThrowAConfigurationError(host: String) async {
        let (client, stub) = client(host: host)
        await #expect(throws: ZoteroClient.ClientError.invalidAddress) { try await client.fetchCSL(ref) }
        await #expect(throws: ZoteroClient.ClientError.invalidAddress) { try await client.fetchCitation(ref) }
        await #expect(throws: ZoteroClient.ClientError.invalidAddress) {
            try await client.refreshCitation(ref, styleID: "apa")
        }
        await #expect(throws: ZoteroClient.ClientError.invalidAddress) { try await client.fetchScannableCite(ref) }
        #expect(await stub.callCount == 0)
    }

    @Test func invalidAddressSaysWhereToFixIt() {
        let text = ZoteroClient.ClientError.invalidAddress.errorDescription ?? ""
        #expect(text.contains("Settings"))
        #expect(!ZoteroClient.ClientError.invalidAddress.worthTryingBBT)
    }

    @Test(arguments: [
        ("127.0.0.1", 23119, "http://127.0.0.1:23119/api/"),
        ("  localhost ", 8080, "http://localhost:8080/api/"),
        ("[::1]", 23119, "http://[::1]:23119/api/"),
        ("zotero.local", 1, "http://zotero.local:1/api/"),
    ])
    func validHostsStillReachTheTransport(host: String, port: Int, expected: String) async {
        let (client, stub) = client(host: host, port: port)
        await stub.enqueue(statusCode: 200, data: Data("Nothing to see here.".utf8))
        #expect(await client.availability() == .localAPI)
        #expect(await stub.invocations.map { $0.request.url?.absoluteString } == [expected])
    }

    @Test func validHostCitationRequestKeepsItsAddressAndQuery() async throws {
        let (client, stub) = client(host: "localhost", port: 8080)
        await stub.enqueue(statusCode: 200, json: ["bib": "<div>Lovelace, 1843.</div>"])
        #expect(try await client.fetchCitation(ref, styleID: "apa") == "Lovelace, 1843.")
        let url = try #require(await stub.invocations.first?.request.url)
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.host == "localhost" && parts.port == 8080)
        #expect(parts.path == "/api/users/0/items/ABCD1234")
        #expect(parts.queryItems?.first { $0.name == "style" }?.value == "apa")
    }
}
