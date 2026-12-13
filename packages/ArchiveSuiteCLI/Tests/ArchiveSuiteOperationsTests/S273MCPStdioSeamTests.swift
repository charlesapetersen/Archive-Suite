import Darwin
import Foundation
import MCP
import Testing
@testable import archivesuite
@testable import ArchiveSuiteOperations

struct S273MCPStdioSeamTests {
    // S-273: cancelling an unresponsive MCP request must release the stdio session slot so later requests succeed.
    @Test func cancelledUnresponsiveRequestReleasesSessionSlotForNextRequest() async throws {
        let clientToServer = Pipe()
        let serverToClient = Pipe()
        let transport = try MCPStdio(
            clientInput: clientToServer.fileHandleForReading,
            clientOutput: serverToClient.fileHandleForWriting,
            requestTimeout: .seconds(10),
            cancelTimeout: .milliseconds(200)
        )
        try await transport.connect()
        let incoming = await transport.receive()

        let hungReceived = AsyncStream<Void>.makeStream()
        let handlerTask = Task {
            do {
                for try await data in incoming {
                    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let method = object["method"] as? String else { continue }
                    let id = object["id"]
                    if method == "initialize", let id {
                        let reply = try JSONSerialization.data(withJSONObject: [
                            "jsonrpc": "2.0",
                            "id": id,
                            "result": [
                                "protocolVersion": "2025-11-25",
                                "capabilities": [:],
                                "serverInfo": ["name": "seam", "version": "1"],
                            ],
                        ])
                        try await transport.send(reply)
                    } else if method == "tools/list" {
                        // Deliberately unresponsive handler: receive request, never call transport.send.
                        hungReceived.continuation.yield(())
                    } else if method == "ping", let id {
                        let reply = try JSONSerialization.data(withJSONObject: [
                            "jsonrpc": "2.0",
                            "id": id,
                            "result": [:],
                        ])
                        try await transport.send(reply)
                    }
                }
            } catch {
                // Stream closed on disconnect.
            }
        }

        let writer = clientToServer.fileHandleForWriting
        let readerFD = serverToClient.fileHandleForReading.fileDescriptor
        var readBuffer = Data()

        func sendLine(_ object: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: object) + Data([10])
            try writer.write(contentsOf: data)
        }

        func readReply(timeoutSeconds: Double) -> [String: Any]? {
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(Int(timeoutSeconds * 1000)))
            while ContinuousClock.now < deadline {
                if let newline = readBuffer.firstIndex(of: 10) {
                    let line = Data(readBuffer[..<newline])
                    readBuffer = Data(readBuffer[(newline + 1)...])
                    return try? JSONSerialization.jsonObject(with: line) as? [String: Any]
                }
                var descriptor = pollfd(fd: readerFD, events: Int16(POLLIN), revents: 0)
                let ready = poll(&descriptor, 1, 50)
                if ready > 0 && (descriptor.revents & Int16(POLLIN)) != 0 {
                    var chunk = [UInt8](repeating: 0, count: 4096)
                    let count = Darwin.read(readerFD, &chunk, chunk.count)
                    if count <= 0 { break }
                    readBuffer.append(contentsOf: chunk.prefix(count))
                }
            }
            return nil
        }

        defer {
            try? writer.close()
            handlerTask.cancel()
        }

        // Control: normal initialize + ping reply works immediately.
        try sendLine([
            "jsonrpc": "2.0", "id": "init-1", "method": "initialize",
            "params": ["protocolVersion": "2025-11-25", "clientInfo": ["name": "seam", "version": "1"], "capabilities": [:]],
        ])
        let initReply = try #require(readReply(timeoutSeconds: 2.0))
        #expect(initReply["id"] as? String == "init-1")
        try sendLine(["jsonrpc": "2.0", "method": "notifications/initialized"])

        try sendLine(["jsonrpc": "2.0", "id": "ping-control", "method": "ping", "params": [:]])
        let controlReply = try #require(readReply(timeoutSeconds: 2.0))
        #expect(controlReply["id"] as? String == "ping-control")

        // Forward one unresponsive request, wait until handler receives it, cancel it, then send a harmless ping.
        try sendLine(["jsonrpc": "2.0", "id": "hung-1", "method": "tools/list", "params": [:]])
        for await _ in hungReceived.stream { break }

        try sendLine([
            "jsonrpc": "2.0",
            "method": "notifications/cancelled",
            "params": ["requestId": "hung-1", "reason": "client cancelled unresponsive request"],
        ])
        try sendLine(["jsonrpc": "2.0", "id": "ping-after-cancel", "method": "ping", "params": [:]])

        // Must receive a bounded reply to ping-after-cancel instead of hanging forever.
        let nextReply = readReply(timeoutSeconds: 2.0)
        #expect(nextReply?["id"] as? String == "ping-after-cancel")

        try? writer.close()
        await transport.disconnect()
    }

    // S-273: an uncancelled unresponsive request hits the request deadline with a bounded error and releases the slot.
    @Test func unresponsiveRequestHitsDeadlineAndReleasesSessionSlot() async throws {
        let clientToServer = Pipe()
        let serverToClient = Pipe()
        let transport = try MCPStdio(
            clientInput: clientToServer.fileHandleForReading,
            clientOutput: serverToClient.fileHandleForWriting,
            requestTimeout: .milliseconds(250),
            cancelTimeout: .milliseconds(100)
        )
        try await transport.connect()
        let incoming = await transport.receive()

        let hungReceived = AsyncStream<Void>.makeStream()
        let handlerTask = Task {
            do {
                for try await data in incoming {
                    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let method = object["method"] as? String else { continue }
                    let id = object["id"]
                    if method == "initialize", let id {
                        let reply = try JSONSerialization.data(withJSONObject: [
                            "jsonrpc": "2.0",
                            "id": id,
                            "result": [
                                "protocolVersion": "2025-11-25",
                                "capabilities": [:],
                                "serverInfo": ["name": "seam", "version": "1"],
                            ],
                        ])
                        try await transport.send(reply)
                    } else if method == "tools/list" {
                        hungReceived.continuation.yield(())
                    } else if method == "ping", let id {
                        let reply = try JSONSerialization.data(withJSONObject: [
                            "jsonrpc": "2.0",
                            "id": id,
                            "result": [:],
                        ])
                        try await transport.send(reply)
                    }
                }
            } catch {
                // Stream closed on disconnect.
            }
        }

        let writer = clientToServer.fileHandleForWriting
        let readerFD = serverToClient.fileHandleForReading.fileDescriptor
        var readBuffer = Data()

        func sendLine(_ object: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: object) + Data([10])
            try writer.write(contentsOf: data)
        }

        func readReply(timeoutSeconds: Double) -> [String: Any]? {
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(Int(timeoutSeconds * 1000)))
            while ContinuousClock.now < deadline {
                if let newline = readBuffer.firstIndex(of: 10) {
                    let line = Data(readBuffer[..<newline])
                    readBuffer = Data(readBuffer[(newline + 1)...])
                    return try? JSONSerialization.jsonObject(with: line) as? [String: Any]
                }
                var descriptor = pollfd(fd: readerFD, events: Int16(POLLIN), revents: 0)
                let ready = poll(&descriptor, 1, 50)
                if ready > 0 && (descriptor.revents & Int16(POLLIN)) != 0 {
                    var chunk = [UInt8](repeating: 0, count: 4096)
                    let count = Darwin.read(readerFD, &chunk, chunk.count)
                    if count <= 0 { break }
                    readBuffer.append(contentsOf: chunk.prefix(count))
                }
            }
            return nil
        }

        defer {
            try? writer.close()
            handlerTask.cancel()
        }

        try sendLine([
            "jsonrpc": "2.0", "id": "init-2", "method": "initialize",
            "params": ["protocolVersion": "2025-11-25", "clientInfo": ["name": "seam", "version": "1"], "capabilities": [:]],
        ])
        let initReply = try #require(readReply(timeoutSeconds: 2.0))
        #expect(initReply["id"] as? String == "init-2")
        try sendLine(["jsonrpc": "2.0", "method": "notifications/initialized"])

        try sendLine(["jsonrpc": "2.0", "id": "hung-deadline", "method": "tools/list", "params": [:]])
        for await _ in hungReceived.stream { break }
        try sendLine(["jsonrpc": "2.0", "id": "ping-after-deadline", "method": "ping", "params": [:]])

        let timeoutError = try #require(readReply(timeoutSeconds: 2.0))
        #expect(timeoutError["id"] as? String == "hung-deadline")
        let errorObj = try #require(timeoutError["error"] as? [String: Any])
        #expect(errorObj["code"] as? Int == -32603)
        #expect(errorObj["data"] as? String == "unavailable")

        let nextReply = try #require(readReply(timeoutSeconds: 2.0))
        #expect(nextReply["id"] as? String == "ping-after-deadline")

        try? writer.close()
        await transport.disconnect()
    }
}
