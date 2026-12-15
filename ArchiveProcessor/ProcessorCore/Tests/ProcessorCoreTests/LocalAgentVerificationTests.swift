import Foundation
import ProcessorCore
import XCTest

final class LocalAgentVerificationTests: XCTestCase {
    func testSubscriptionCLIResolutionSearchesStandardAndAbsoluteLoginPaths() {
        let home = "/Users/example"
        let custom = "/custom Node/bin"
        let paths = [".", "", "relative/bin", custom]
        let installed = Set(["/opt/homebrew/bin/claude", "\(home)/.npm-global/bin/codex", "\(custom)/gemini"])
        for (tool, expected) in [
            (LocalAgentTool.claude, "/opt/homebrew/bin/claude"),
            (.codex, "\(home)/.npm-global/bin/codex"),
            (.gemini, "\(custom)/gemini"),
        ] {
            XCTAssertEqual(LocalAgentBinary.resolve(name: tool.binaryName, override: "", home: home,
                                                    searchDirectories: paths, isExecutable: installed.contains), expected)
        }
        XCTAssertNil(LocalAgentBinary.resolve(name: "gemini", override: "", home: home,
                                              searchDirectories: paths) { $0 == "relative/bin/gemini" })
    }

    func testNpmLauncherCanUseNodeFromLoginPath() {
        let node = "/custom Node/bin"
        let env = LocalAgentBinary.environment(["PATH": "/usr/bin"], binary: "/Users/example/.npm-global/bin/gemini",
            home: "/Users/example", removing: [], searchDirectories: [node, "relative", node])
        let path = env["PATH"]?.components(separatedBy: ":") ?? []
        XCTAssertEqual(Array(path.prefix(3)), ["/Users/example/.npm-global/bin", node, "/usr/bin"])
        XCTAssertEqual(path.filter { $0 == node }.count, 1)
        XCTAssertFalse(path.contains("relative"))
    }

    func testFinderPathCanFindNodeAndUVWithoutRequiringALoginShell() {
        let home = "/Users/example"
        let environment = LocalAgentBinary.environment(
            ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin::.", "CODEX_HOME": "/saved/codex",
             "CLAUDECODE": "1", "OPENAI_API_KEY": "fixture", "CODEX_API_KEY": "fixture"],
            binary: "/custom tools/bin/codex", home: home,
            removing: LocalAgentTool.codex.inheritedCredentialVariables)
        XCTAssertEqual(environment["PATH"],
            "/custom tools/bin:/usr/bin:/bin:/usr/sbin:/sbin:/Users/example/.local/bin:/opt/homebrew/bin:/usr/local/bin:/Users/example/.npm-global/bin")
        XCTAssertEqual(environment["HOME"], home)
        XCTAssertEqual(environment["CODEX_HOME"], "/saved/codex")
        XCTAssertNil(environment["CLAUDECODE"])
        XCTAssertNil(environment["OPENAI_API_KEY"])
        XCTAssertNil(environment["CODEX_API_KEY"])
    }

    func testCodexAllowsANonGitDirectoryInReadOnlyModeWithPromptOnStdin() {
        XCTAssertEqual(LocalAgentTool.codex.arguments(model: "configured-model", claudeSystemPrompt: ""),
                       ["-a", "never", "exec", "--skip-git-repo-check", "--sandbox", "read-only",
                        "--json", "--model", "configured-model", "-"])
    }

    func testHeadlessRepliesRequireAnAnswer() {
        let events = """
            {"type":"thread.started","thread_id":"fixture"}
            {"type":"item.completed","item":{"type":"reasoning","text":"not the answer"}}
            {"type":"item.completed","item":{"type":"agent_message","text":"PROBE OK"}}
            {"type":"turn.completed","usage":{}}
            """
        XCTAssertEqual(LocalAgentTool.codex.headlessAnswer(stdout: events), "PROBE OK")
        XCTAssertNil(LocalAgentTool.codex.headlessAnswer(stdout: #"{"type":"error","message":"no answer"}"#))
        XCTAssertEqual(LocalAgentTool.gemini.headlessAnswer(stdout: #"{"response":"PROBE OK","stats":{}}"#), "PROBE OK")
        XCTAssertNil(LocalAgentTool.gemini.headlessAnswer(stdout: #"{"error":{"message":"no answer"}}"#))
    }

    func testRealLaunchDiagnosticsMapToActionableStatuses() {
        let examples: [(String, LocalAgentVerification)] = [
            ("env: node: No such file or directory", .runtimeMissing),
            ("Please set an Auth method in your /Users/example/.gemini/settings.json or specify GEMINI_API_KEY", .cliNotLoggedIn),
            ("You've hit your weekly limit · resets Dec 15 at 6pm (America/Los_Angeles)", .rateLimited),
            ("Your account does not have access to this CLI.", .cliEntitlementMissing),
            ("Model not found", .modelUnavailable),
            ("error: unexpected argument", .unsupportedArguments),
            ("getaddrinfo ENOTFOUND", .offline),
            ("could not generate a response", .failed),
        ]
        for (diagnostic, expected) in examples {
            let code = LocalAgentVerification.errorCode(diagnostics: diagnostic, exitCode: 1)
            XCTAssertEqual(LocalAgentVerification(code: code), expected, diagnostic)
        }
        XCTAssertEqual(LocalAgentVerification(code: "cli_exit_1"), .failed)
        XCTAssertTrue(LocalAgentVerification.rateLimited.isUsable)
        XCTAssertFalse(LocalAgentVerification.cliNotLoggedIn.isUsable)
    }

    func testMessagesUseTheToolNameOnceAndKeepRawDiagnosticsPrivate() {
        for tool in LocalAgentTool.allCases {
            for status in [LocalAgentVerification.works, .failed, .launchFailed, .cliNotLoggedIn, .runtimeMissing] {
                let message = status.message(tool: tool)
                XCTAssertTrue(message.contains(tool.displayName))
                XCTAssertFalse(message.contains("CLI CLI"))
                XCTAssertFalse(message.contains("cli_exit"))
            }
            XCTAssertTrue(LocalAgentVerification.failed.message(tool: tool).contains("Terminal"))
        }
        XCTAssertTrue(LocalAgentVerification.cliNotLoggedIn.message(tool: .codex).contains("codex login"))
        XCTAssertTrue(LocalAgentVerification.cliNotLoggedIn.message(tool: .gemini).contains("Login with Google"))
        XCTAssertTrue(LocalAgentVerification.cliNotLoggedIn.message(tool: .claude).contains("claude auth login"))
    }
}
