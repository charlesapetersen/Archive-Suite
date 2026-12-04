import Foundation
import ProcessorCore
import XCTest

final class ProcessingRunQueueTests: XCTestCase {
    func testFIFOEnqueueDequeueAndDeduplication() {
        var q = ProcessingRunQueue()
        let active = [URL(fileURLWithPath: "/tmp/box1/p1.jpg")]
        let b1 = [URL(fileURLWithPath: "/tmp/box1/p1.jpg"), URL(fileURLWithPath: "/tmp/box1/p2.jpg")]
        let b2 = [URL(fileURLWithPath: "/tmp/box1/p2.jpg"), URL(fileURLWithPath: "/tmp/box2/p1.jpg")]

        let r1 = q.enqueue(urls: b1, activeURLs: active)
        XCTAssertEqual(r1.addedCount, 1)
        XCTAssertEqual(r1.skippedDuplicateCount, 1)
        XCTAssertEqual(q.batchCount, 1)
        XCTAssertEqual(q.totalURLCount, 1)

        let r2 = q.enqueue(urls: b2, activeURLs: active)
        XCTAssertEqual(r2.addedCount, 1)
        XCTAssertEqual(r2.skippedDuplicateCount, 1)
        XCTAssertEqual(q.batchCount, 2)

        // All duplicates -> no empty batch added
        let r3 = q.enqueue(urls: [URL(fileURLWithPath: "/tmp/box2/p1.jpg")], activeURLs: active)
        XCTAssertNil(r3.batch)
        XCTAssertEqual(r3.addedCount, 0)
        XCTAssertEqual(q.batchCount, 2)

        // Pause prevents dequeue without losing items
        q.isPaused = true
        XCTAssertNil(q.dequeueNext())
        XCTAssertEqual(q.batchCount, 2)

        q.isPaused = false
        let first = q.dequeueNext()
        XCTAssertEqual(first?.urls.map(\.lastPathComponent), ["p2.jpg"])
        let second = q.dequeueNext()
        XCTAssertEqual(second?.urls.map(\.lastPathComponent), ["p1.jpg"])
        XCTAssertTrue(q.isEmpty)
    }

    func testReorderRemoveClearAndCodableRoundTrip() throws {
        var q = ProcessingRunQueue()
        let r1 = q.enqueue(urls: [URL(fileURLWithPath: "/tmp/a.pdf")], label: "Box A")
        let r2 = q.enqueue(urls: [URL(fileURLWithPath: "/tmp/b.pdf")], label: "Box B")
        let r3 = q.enqueue(urls: [URL(fileURLWithPath: "/tmp/c.pdf")], label: "Box C")
        let idA = try XCTUnwrap(r1.batch?.id)
        let idB = try XCTUnwrap(r2.batch?.id)
        let idC = try XCTUnwrap(r3.batch?.id)

        q.move(id: idC, to: 0)
        XCTAssertEqual(q.waiting.map(\.id), [idC, idA, idB])

        let data = try JSONEncoder().encode(q)
        let decoded = try JSONDecoder().decode(ProcessingRunQueue.self, from: data)
        XCTAssertEqual(decoded, q)

        XCTAssertTrue(q.remove(id: idA))
        XCTAssertEqual(q.waiting.map(\.id), [idC, idB])

        q.clearWaiting()
        XCTAssertTrue(q.isEmpty)
    }
}
