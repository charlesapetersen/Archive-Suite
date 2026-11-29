import ProcessorCore
import XCTest

final class LocalAgentBinaryTests: XCTestCase {
    private let bundle = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"

    func testCodexFindsTheChatGPTBundleWithoutAStandaloneInstall() {
        XCTAssertEqual(resolve(executables: [bundle]), bundle)
        XCTAssertNil(resolve(executables: []))
        for other in ["claude", "gemini"] {
            XCTAssertNil(resolve(name: other, executables: [bundle]))
        }
    }

    func testStandaloneCodexKeepsItsPrecedence() {
        let standalone = "/opt/homebrew/bin/codex"
        XCTAssertEqual(resolve(executables: [bundle, standalone]), standalone)
    }

    func testAnExplicitOverrideRemainsAuthoritative() {
        let custom = "/custom tools/codex"
        XCTAssertEqual(resolve(override: " \(custom) ", executables: [bundle, custom]), custom)
        XCTAssertNil(resolve(override: custom, executables: [bundle]))
        XCTAssertNil(resolve(override: "bin/codex", executables: [bundle, "bin/codex"]))
    }

    private func resolve(name: String = "codex", override: String = "", executables: Set<String>) -> String? {
        LocalAgentBinary.resolve(name: name, override: override, home: "/Users/example",
                                 isExecutable: executables.contains)
    }
}
