import Foundation
import os
import XCTest
@testable import ArchiveCoreUI

final class SuiteReleaseCheckTests: XCTestCase {
    func testSemanticVersionPrecedence() throws {
        let labels = [
            "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta",
            "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "1.10.0", "2.0.0",
        ]
        let versions = try labels.map { try XCTUnwrap(SuiteReleaseVersion($0)) }
        XCTAssertEqual(versions.reversed().sorted(), versions)
        XCTAssertEqual(SuiteReleaseVersion("1.0.0+build.001"), SuiteReleaseVersion("1.0", allowsOmittedPatch: true))
        XCTAssertEqual(SuiteReleaseVersion("1.0-rc.1", allowsOmittedPatch: true), SuiteReleaseVersion("1.0.0-rc.1"))
    }

    func testMalformedVersions() {
        for invalid in ["", "1", "1.0", "1.0.0.0", "01.0.0", "1.0.0-", "1.0.0+",
                        "1.0.0-beta.01", "1.0.0-beta..1", "1.0.0-β.1", "1.0.0\n", "1.0.0+one+two"] {
            XCTAssertNil(SuiteReleaseVersion(invalid), invalid)
        }
    }

    func testStableDoesNotOfferPrereleasesDraftsOrProcessorTags() async throws {
        let result = try await check(installed: "1.0", body: """
            [
                {"tag_name":"v3.8.2","draft":false,"prerelease":false,"assets":[]},
                {"tag_name":"suite-v2.0.0","draft":true,"prerelease":false,"assets":[]},
                {"tag_name":"suite-v1.4.0","draft":false,"prerelease":true,"assets":[]},
                {"tag_name":"suite-v1.3.0-beta.2","draft":false,"prerelease":false,"assets":[]},
                {"tag_name":"suite-v1.0.0","draft":false,"prerelease":false,"assets":[]}
            ]
            """)
        XCTAssertEqual(result, .current)
    }

    func testBetaGetsHighestVersionEvenWhenFeedIsOutOfOrder() async throws {
        let result = try await check(installed: "1.0.0-beta.2", body: """
            [
                {"tag_name":"suite-v1.0.0-rc.2","draft":false,"prerelease":true,"assets":[]},
                {"tag_name":"suite-v1.0.0-rc.10","draft":false,"prerelease":true,"assets":[]},
                {"tag_name":"suite-v1.0.0-beta.20","draft":false,"prerelease":true,"assets":[]}
            ]
            """)
        XCTAssertEqual(result, .update(version: "1.0.0-rc.10", page: releasePage("suite-v1.0.0-rc.10")))
    }

    func testFinalReleaseBeatsRCAndUsesOnlyTheOfficialReleasePage() async throws {
        let result = try await check(installed: "1.0.0-rc.10", body: """
            [
                {"tag_name":"v1.0.0","draft":false,"prerelease":false,
                 "html_url":"https://example.invalid", "assets":[{"name":"ArchiveSuite-1.0.0.dmg"}]},
                {"tag_name":"suite-v1.0.0-rc.11","draft":false,"prerelease":true,"assets":[]}
            ]
            """)
        XCTAssertEqual(result, .update(version: "1.0.0", page: releasePage("v1.0.0")))
    }

    func testEmptyReleaseList() async throws {
        let result = try await check(installed: "1.0.0", body: "[]")
        XCTAssertEqual(result, .noRelease)
    }

    func testStableCanFindAReleaseOnTheNextPage() async throws {
        let result = try await check(installed: "1.0.0", body: """
            [{"tag_name":"suite-v2.0.0-beta.1","draft":false,"prerelease":true,"assets":[]}]
            """, nextPage: """
            [{"tag_name":"archive-suite-v1.1.0","draft":false,"prerelease":false,"assets":[]}]
            """)
        XCTAssertEqual(result, .update(version: "1.1.0", page: releasePage("archive-suite-v1.1.0")))
    }

    func testHTTPErrorAndUnreadableJSONAreNotReportedAsCurrent() async throws {
        do {
            _ = try await check(installed: "1.0.0", body: "[]", status: 403)
            XCTFail("Expected a check failure")
        } catch SuiteReleaseCheck.CheckError.unavailable {}
        do {
            _ = try await check(installed: "1.0.0", body: "{}")
            XCTFail("Expected a JSON decoding failure")
        } catch is DecodingError {}
    }

    func testOfflineErrorReachesTheCaller() async throws {
        do {
            _ = try await check(installed: "1.0.0", body: "[]", offline: true)
            XCTFail("Expected an offline failure")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
    }

    private func releasePage(_ tag: String) -> URL {
        URL(string: "https://github.com/charlesapetersen/Archive-Suite/releases/tag/\(tag)")!
    }

    private func check(
        installed: String, body: String, status: Int = 200, offline: Bool = false, nextPage: String? = nil
    ) async throws -> SuiteReleaseCheck.Result {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseStub.self]
        ReleaseStub.response.withLock { $0 = (body, status, offline, nextPage) }
        return try await SuiteReleaseCheck.check(installedVersion: installed, configuration: configuration)
    }
}

private final class ReleaseStub: URLProtocol, @unchecked Sendable {
    // XCTest runs the methods in this test class serially within each process.
    static let response = OSAllocatedUnfairLock(initialState: ("", 200, false, nil as String?))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let (body, status, offline, nextPage) = Self.response.withLock { $0 }
        let isFirstPage = request.url == SuiteReleaseCheck.endpoint
        if !isFirstPage {
            XCTAssertNotNil(nextPage)
            let nextURL = SuiteReleaseCheck.endpoint.appending(queryItems: [URLQueryItem(name: "page", value: "2")])
            XCTAssertEqual(request.url, nextURL)
        }
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "ArchiveSuite-UpdateCheck")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.httpBody)
        if offline {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let headers = isFirstPage && nextPage != nil ? ["Link": "<https://example.invalid>; rel=\"next\""] : nil
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((isFirstPage ? body : nextPage ?? "[]").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
