import ArchiveCoreUI
import Foundation
import Testing

@Suite("AppDiagnostics")
struct AppDiagnosticsTests {

    @Test
    func summaryTextIncludesAllBuildFields() {
        let info = AppDiagnosticsInfo(
            appName: "Archive Reader",
            bundleIdentifier: "com.archivelabapp.reader",
            version: "1.0",
            build: "42",
            gitSHA: "abc1234",
            macOSVersion: "Version 15.2 (Build 24C101)",
            hardwareModel: "Mac15,6"
        )
        let text = info.summaryText
        #expect(text.contains("Archive Reader (com.archivelabapp.reader)"))
        #expect(text.contains("Version: 1.0 (42)"))
        #expect(text.contains("Commit: abc1234"))
        #expect(text.contains("macOS: Version 15.2 (Build 24C101)"))
        #expect(text.contains("Hardware: Mac15,6"))
    }

    @Test(arguments: [
        ("1.0.0-beta.2", AppDiagnosticsBuildKind.beta),
        ("1.0.0-rc.1", AppDiagnosticsBuildKind.releaseCandidate),
        ("1.0.0", AppDiagnosticsBuildKind.publicRelease),
    ])
    func buildKindUsesMarketingVersion(
        version: String,
        expected: AppDiagnosticsBuildKind
    ) {
        let info = AppDiagnosticsInfo(
            appName: "Archive Reader",
            bundleIdentifier: "com.archivelabapp.reader",
            version: version,
            build: "42",
            gitSHA: "abc1234",
            macOSVersion: "Version 15.2",
            hardwareModel: "Mac15,6"
        )
        #expect(info.buildKind == expected)
        #expect(info.usesPrivateReportLink == (expected != .publicRelease))
    }

    @Test
    func bugReportURLPrefillsTitleAndDiagnosticsBody() throws {
        let info = AppDiagnosticsInfo(
            appName: "Archive Notes",
            bundleIdentifier: "com.archivelabapp.notebook",
            version: "1.0",
            build: "7",
            gitSHA: "deadbeef",
            macOSVersion: "Version 15.1",
            hardwareModel: "Mac15,6"
        )
        let url = try #require(info.bugReportURL())
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "https")
        #expect(components.host == "github.com")
        #expect(components.path.hasSuffix("/issues/new"))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query["title"] == "[Archive Notes] ")
        let body = try #require(query["body"])
        #expect(body.contains("Version: 1.0 (7)"))
        #expect(body.contains("Commit: deadbeef"))
        #expect(body.contains("Export Logs"))
    }

    @Test
    func collectRecentLogsIncludesDiagnosticsHeader() {
        let output = AppDiagnostics.collectRecentLogs(subsystem: "com.archivesuite.test")
        #expect(output.contains("=== Archive Lab Diagnostics Log ==="))
        #expect(output.contains("Version:"))
        #expect(output.contains("macOS:"))
    }

    @Test
    func quickStartURLTargetsQuickStartGuideNotReferenceMarkdown() throws {
        let base = try #require(AppDiagnosticsInfo.quickStartURL())
        #expect(base.absoluteString == "https://github.com/charlesapetersen/Archive-Lab/blob/main/docs/QUICK_START.md")
        #expect(!base.absoluteString.contains("REFERENCE.md"))

        for anchor in [
            DiagnosticsCommands.processorGuideAnchor,
            DiagnosticsCommands.readerGuideAnchor,
            DiagnosticsCommands.notesGuideAnchor,
        ] {
            let url = try #require(AppDiagnosticsInfo.quickStartURL(anchor: anchor))
            #expect(url.fragment == anchor)
            #expect(url.path.hasSuffix("/docs/QUICK_START.md"))
        }
    }

    @Test
    func quickStartAnchorsMatchHeadingsInQuickStartDoc() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // ArchiveCoreUITests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // ArchiveCore
            .deletingLastPathComponent() // packages
            .deletingLastPathComponent() // repo root
        let quickStart = try String(contentsOf: repoRoot.appendingPathComponent("docs/QUICK_START.md"), encoding: .utf8)
        let anchors = Set(quickStart
            .split(separator: "\n")
            .filter { $0.hasPrefix("## ") }
            .map { line -> String in
                let heading = line.dropFirst(3).lowercased()
                let cleaned = heading.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" }
                return String(String.UnicodeScalarView(cleaned))
                    .split(separator: " ")
                    .joined(separator: "-")
            })
        #expect(anchors.contains(DiagnosticsCommands.processorGuideAnchor))
        #expect(anchors.contains(DiagnosticsCommands.readerGuideAnchor))
        #expect(anchors.contains(DiagnosticsCommands.notesGuideAnchor))
    }
}
