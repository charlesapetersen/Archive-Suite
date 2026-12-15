#!/usr/bin/env swift
import Foundation

// Use the same command, response and diagnostic code that Archive Processor builds.
let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("ProcessorCore")
let tests = Process()
tests.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
tests.arguments = ["test", "--package-path", package.path, "--filter", "LocalAgentVerificationTests"]
try tests.run()
tests.waitUntilExit()
exit(tests.terminationStatus)
