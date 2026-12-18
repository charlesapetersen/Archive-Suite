import Foundation
import ProcessorCore
import XCTest

final class LocalAgentVerificationTests: XCTestCase {
    func testSubscriptionCLIResolutionSearchesStandardAndAbsoluteLoginPaths() {
        let home = "/Users/example"
        let custom = "/custom Node/bin"
        let paths = [".", "", "relative/bin", custom]
        let installed = Set(["/opt/homebrew/bin/claude", "\(home)/.npm-global/bin/codex", "\(custom)/agy"])
        for (tool, expected) in [
            (LocalAgentTool.claude, "/opt/homebrew/bin/claude"),
            (.codex, "\(home)/.npm-global/bin/codex"),
            (.gemini, "\(custom)/agy"),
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
        let agy = """
            {"event":"init","init":{"tools":["view_file"]}}
            {"event":"step_update","step_update":{"text_delta":"not the answer"}}
            {"event":"result","result":{"status":"SUCCESS","response":"PROBE OK","num_turns":1}}
            """
        XCTAssertEqual(LocalAgentTool.gemini.headlessAnswer(stdout: agy), "PROBE OK")
        XCTAssertNil(LocalAgentTool.gemini.headlessAnswer(stdout: #"{"event":"result","result":{"status":"ERROR","response":"partial","error":"no answer"}}"#))
        XCTAssertNil(LocalAgentTool.gemini.headlessAnswer(stdout: #"{"response":"old Gemini CLI envelope"}"#))
    }

    func testAntigravityTakesItsPromptAsOneStreamMessageOnStdin() throws {
        XCTAssertEqual(LocalAgentTool.gemini.binaryName, "agy")
        XCTAssertEqual(LocalAgentTool.gemini.rawValue, "gemini")
        XCTAssertEqual(LocalAgentTool.gemini.arguments(model: "gemini-4-hydrogen-low", claudeSystemPrompt: "ignored"),
                       ["--input-format", "stream-json", "--output-format", "stream-json", "--disable-slash-commands",
                        "--settings", LocalAgentTool.antigravityReadOnlySettings,
                        "--model", "gemini-4-hydrogen-low", "-p", ""])
        let settings = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(LocalAgentTool.antigravityReadOnlySettings.utf8))
                                     as? [String: Any])
        let deny = try XCTUnwrap((settings["permissions"] as? [String: Any])?["deny"] as? [String])
        XCTAssertEqual(Set(deny), ["command(*)", "write_file(*)", "mcp(*)", "read_url(*)", "execute_url(*)"])
        XCTAssertFalse(deny.contains { $0.hasPrefix("read_file") }, "reading the page image must stay allowed")
        let prompt = "Read \"page\" at /tmp/x y/page.jpg\nline two"
        let line = LocalAgentTool.gemini.stdinPayload(prompt: prompt)
        XCTAssertTrue(line.hasSuffix("\n"))
        XCTAssertEqual(line.filter { $0 == "\n" }.count, 1, "one NDJSON line")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual(object["event"] as? String, "user")
        XCTAssertEqual((object["message"] as? [String: Any])?["content"] as? String, prompt)
        XCTAssertEqual(LocalAgentTool.claude.stdinPayload(prompt: prompt), prompt)
        XCTAssertEqual(LocalAgentTool.codex.stdinPayload(prompt: prompt), prompt)
    }

    func testAntigravityDiagnosticsSkipItsToolListAndKeepTheResultError() {
        let out = """
            {"event":"init","init":{"tools":["ask_permission","search_web","rate_limit_probe"]}}
            {"event":"result","result":{"status":"ERROR","error":"Not signed in. Run agy to sign in with Google."}}
            """
        let d = LocalAgentTool.gemini.diagnostics(stdout: out, stderr: "warning")
        XCTAssertFalse(d.contains("rate_limit_probe"))
        XCTAssertEqual(LocalAgentVerification(code: LocalAgentVerification.errorCode(diagnostics: d, exitCode: 1)), .cliNotLoggedIn)
        XCTAssertEqual(LocalAgentTool.codex.diagnostics(stdout: "o", stderr: "e"), "e\no")
        let plain = LocalAgentTool.gemini.diagnostics(stdout: "Error: Not signed in", stderr: "")
        XCTAssertEqual(LocalAgentVerification(code: LocalAgentVerification.errorCode(diagnostics: plain, exitCode: 1)), .cliNotLoggedIn)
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
        XCTAssertEqual(LocalAgentVerification(code: "cli_read_only_not_enforced"), .readOnlyNotEnforced)
        XCTAssertFalse(LocalAgentVerification.readOnlyNotEnforced.isUsable)
        XCTAssertTrue(LocalAgentVerification.rateLimited.isUsable)
        XCTAssertFalse(LocalAgentVerification.cliNotLoggedIn.isUsable)
    }

    func testMessagesUseTheToolNameOnceAndKeepRawDiagnosticsPrivate() {
        for tool in LocalAgentTool.allCases {
            for status in [LocalAgentVerification.works, .failed, .launchFailed, .cliNotLoggedIn, .runtimeMissing, .readOnlyNotEnforced] {
                let message = status.message(tool: tool)
                XCTAssertTrue(message.contains(tool.displayName))
                XCTAssertFalse(message.contains("CLI CLI"))
                XCTAssertFalse(message.contains("cli_exit"))
            }
            XCTAssertTrue(LocalAgentVerification.failed.message(tool: tool).contains("Terminal"))
        }
        XCTAssertTrue(LocalAgentVerification.cliNotLoggedIn.message(tool: .codex).contains("codex login"))
        XCTAssertTrue(LocalAgentVerification.cliNotLoggedIn.message(tool: .gemini).contains("Run agy in Terminal"))
        XCTAssertTrue(LocalAgentVerification.cliNotLoggedIn.message(tool: .claude).contains("claude auth login"))
    }

    /// W52.proc-agy-refusal-fallback: Gemini's recitation/copyright stop is read from `agy`'s result error only; the
    /// shared classifier never returns it, so no CLI's prompt echo or banner turns a failure into a refusal. A brief
    /// first-person copyright apology with no transcription header is one too; a page's own wording is not.
    func testAgyRecitationRefusalIsClassified() {
        let stdout = """
            {"event":"init","tools":["read_file"]}
            {"event":"result","result":{"status":"ERROR","error":"Model response stopped: RECITATION"}}
            """
        XCTAssertEqual(LocalAgentTool.gemini.resultErrors(stdout: stdout), ["Model response stopped: RECITATION"])
        XCTAssertEqual(LocalAgentTool.codex.resultErrors(stdout: stdout), [])
        for error in ["Model response stopped: RECITATION", "Response blocked: may contain copyrighted material"] {
            XCTAssertTrue(LocalAgentVerification.isAgyRecitation(resultError: error))
            XCTAssertNotEqual(LocalAgentVerification.errorCode(diagnostics: error, exitCode: 0),
                              LocalAgentVerification.recitationCode)
        }
        XCTAssertFalse(LocalAgentVerification.isAgyRecitation(resultError: "rate limit exceeded"))
        XCTAssertEqual(LocalAgentVerification.errorCode(diagnostics: "copyright lines\nrate limit exceeded", exitCode: 1),
                       "cli_rate_limited")
        let apology = "I'm sorry, but I can't transcribe this page because it reproduces copyrighted text."
        XCTAssertTrue(LocalAgentVerification.isRecitationRefusal(answer: apology, hasTranscriptionHeader: false))
        XCTAssertTrue(LocalAgentVerification.isRecitationRefusal(
            answer: "I can’t reproduce this text (recitation).", hasTranscriptionHeader: false))
        XCTAssertFalse(LocalAgentVerification.isRecitationRefusal(answer: apology, hasTranscriptionHeader: true))
        for page in ["Copyright 1923 by Scribner. All rights reserved. Reproduction is not permitted; it cannot be reproduced.",
                     "Dear Sir, I'm sorry I cannot attend the recitation on Friday.",
                     apology + String(repeating: " More transcribed page text.", count: 30)] {
            XCTAssertFalse(LocalAgentVerification.isRecitationRefusal(answer: page, hasTranscriptionHeader: false), page)
        }
    }
}
