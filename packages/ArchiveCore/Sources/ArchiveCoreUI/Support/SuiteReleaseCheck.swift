import Foundation

/// SemVer precedence for release tags and bundle versions. Bundle versions may omit the patch (Xcode's "1.0").
struct SuiteReleaseVersion: Comparable, Sendable {
    private let core: [Substring]
    private let prerelease: [Substring]
    var isPrerelease: Bool { !prerelease.isEmpty }

    init?(_ string: String, allowsOmittedPatch: Bool = false) {
        let build = string.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        if build.count == 2, Self.identifiers(build[1]) == nil { return nil }

        let version = build[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        var core = version[0].split(separator: ".", omittingEmptySubsequences: false)
        if allowsOmittedPatch, core.count == 2 { core.append("0") }
        guard core.count == 3, core.allSatisfy(Self.isCanonicalNumber) else { return nil }

        var prerelease: [Substring] = []
        if version.count == 2 {
            guard let identifiers = Self.identifiers(version[1]),
                  identifiers.allSatisfy({ !Self.isNumeric($0) || Self.isCanonicalNumber($0) })
            else { return nil }
            prerelease = identifiers
        }
        self.core = core
        self.prerelease = prerelease
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        for (left, right) in zip(lhs.core, rhs.core) where left != right {
            return numberLess(left, right)
        }
        if lhs.isPrerelease != rhs.isPrerelease { return lhs.isPrerelease }
        for (left, right) in zip(lhs.prerelease, rhs.prerelease) where left != right {
            switch (isNumeric(left), isNumeric(right)) {
            case (true, true): return numberLess(left, right)
            case (true, false): return true
            case (false, true): return false
            case (false, false): return left < right // Identifiers are ASCII.
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }

    private static func isNumeric(_ value: Substring) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func isCanonicalNumber(_ value: Substring) -> Bool {
        isNumeric(value) && (value == "0" || value.first != "0")
    }

    private static func numberLess(_ lhs: Substring, _ rhs: Substring) -> Bool {
        lhs.count == rhs.count ? lhs < rhs : lhs.count < rhs.count
    }

    private static func identifiers(_ value: Substring) -> [Substring]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ part in
            !part.isEmpty && part.utf8.allSatisfy {
                (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
            }
        }) else { return nil }
        return parts
    }
}

struct SuiteReleaseCheck {
    enum Result: Equatable {
        case update(version: String, page: URL)
        case current
        case noRelease
    }

    enum CheckError: Error {
        case invalidInstalledVersion
        case unavailable
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
        }

        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]

        var versionLabel: String? {
            for prefix in ["suite-v", "archive-suite-v"] where tag_name.hasPrefix(prefix) {
                return String(tag_name.dropFirst(prefix.count))
            }

            // The repo inherited Processor's vX.Y.Z tags. A bare tag identifies a Suite release
            // only when the release includes the combined Mac installer.
            guard assets.contains(where: { $0.name.hasPrefix("ArchiveSuite-") && $0.name.hasSuffix(".dmg") })
            else { return nil }
            return tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name
        }
    }

    // The release list includes published betas and RCs. GitHub's /latest endpoint excludes them.
    static let endpoint = URL(string: "https://api.github.com/repos/charlesapetersen/Archive-Suite/releases?per_page=100")!
    private static let releasePages = URL(string: "https://github.com/charlesapetersen/Archive-Suite/releases/tag/")!

    // A task delegate keeps this request on the fixed public endpoint, even on a redirect.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            nil
        }
    }

    static func check(
        installedVersion: String,
        configuration: URLSessionConfiguration = .ephemeral
    ) async throws -> Result {
        guard let installed = SuiteReleaseVersion(installedVersion, allowsOmittedPatch: true) else {
            throw CheckError.invalidInstalledVersion
        }

        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let releases = try await publishedReleases(session: session)
        let candidates = releases.compactMap { release -> (version: SuiteReleaseVersion, label: String, tag: String)? in
            guard !release.draft, let label = release.versionLabel, let version = SuiteReleaseVersion(label)
            else { return nil }
            guard installed.isPrerelease || (!release.prerelease && !version.isPrerelease) else { return nil }
            return (version, label, release.tag_name)
        }
        guard let newest = candidates.max(by: { $0.version < $1.version }) else { return .noRelease }
        guard newest.version > installed else { return .current }
        return .update(version: newest.label, page: releasePages.appendingPathComponent(newest.tag))
    }

    private static func publishedReleases(session: URLSession) async throws -> [Release] {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ArchiveSuite-UpdateCheck", forHTTPHeaderField: "User-Agent")
        let delegate = NoRedirects()
        var releases: [Release] = []
        var page = 1
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(15)
        while true {
            let (data, response) = try await session.data(for: request, delegate: delegate)
            guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
                throw CheckError.unavailable
            }
            releases += try JSONDecoder().decode([Release].self, from: data)
            let links = response.value(forHTTPHeaderField: "Link") ?? ""
            let hasNext = links.split(separator: ",").contains { $0.hasSuffix("; rel=\"next\"") }
            guard hasNext else { return releases }
            guard clock.now < deadline else { throw CheckError.unavailable }
            page += 1
            request.url = endpoint.appending(queryItems: [URLQueryItem(name: "page", value: String(page))])
        }
    }
}
