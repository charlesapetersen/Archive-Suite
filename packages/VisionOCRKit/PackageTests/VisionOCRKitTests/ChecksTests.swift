import Foundation
import XCTest

final class ChecksTests: XCTestCase {
    /// The standalone checks use internal engine and app declarations in the same module.
    /// Run their existing optimized build, using the helper from this package build.
    func testVisionOCRSuite() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let helper = products.appendingPathComponent("visionocr-recognise")
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("visionocrkit-checks-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        var environment = ProcessInfo.processInfo.environment
        environment["VISIONOCR_TEST_HELPER"] = helper.path
        environment["VISIONOCR_TEST_BUILD_DIR"] = scratch.path
        environment["VISIONOCR_SECTION_TIMINGS"] = scratch.appendingPathComponent("sections.tsv").path
        environment["VISIONOCR_SUITE_STAMP"] = "off"
        if environment["VISIONOCR_TEST_CACHE"] == nil {
            environment["VISIONOCR_TEST_CACHE"] = "off"
        }

        let log = scratch.appendingPathComponent("checks.log")
        _ = FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["run_tests.sh"]
        process.currentDirectoryURL = root
        process.environment = environment
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        process.waitUntilExit()

        let output = try String(contentsOf: log, encoding: .utf8)
        let lines = output.components(separatedBy: "\n")
        let summary = lines.last { $0.hasSuffix(" passed") } ?? "no summary"
        print("visionocr-checks: \(summary)")
        let failures = lines.filter { $0.hasPrefix("  FAIL") || $0.contains("error:") }
        XCTAssertEqual(process.terminationStatus, 0,
                       (failures.isEmpty ? Array(lines.suffix(30)) : failures).joined(separator: "\n"))
    }
}
