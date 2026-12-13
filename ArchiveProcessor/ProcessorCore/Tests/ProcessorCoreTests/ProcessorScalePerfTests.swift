import Darwin
import Foundation
import ArchiveCore
import XCTest
@testable import ProcessorCore

/// W50.beta-scale-sweep — the Processor's intake and waiting queue at a few thousand pages.
///
/// This is intentionally an opt-in test: making 3,000 scratch files is useful for the beta measurement
/// but is unnecessary work in the ordinary ProcessorCore suite. It follows the same two pure components
/// the Mac app uses for a folder drop (`ContainerTree.files`) and for pages waiting behind a run
/// (`ProcessingRunQueue`). It never creates an app store or writes to a source outside the temporary folder.
final class ProcessorScalePerfTests: XCTestCase {
    private let pageCount = 3_000
    private let folderCount = 30

    private func footprintMiB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private func seconds(_ body: () throws -> Void) rethrows -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        try body()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
    }

    func testIntakeAndQueueStayBoundedAtThreeThousandScratchPages() throws {
        guard ProcessInfo.processInfo.environment["ARCHIVE_PROCESSOR_SCALE_ACCEPTANCE"] == "1" else {
            throw XCTSkip("opt-in: set ARCHIVE_PROCESSOR_SCALE_ACCEPTANCE=1")
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("archive-processor-scale-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        XCTAssertTrue(root.path.hasPrefix(FileManager.default.temporaryDirectory.path))

        var folders: [URL] = []
        for folderNumber in 0..<folderCount {
            let folder = root.appendingPathComponent("Box \(folderNumber)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            folders.append(folder)
        }
        for pageNumber in 0..<pageCount {
            let folder = folders[pageNumber % folderCount]
            let page = folder.appendingPathComponent(String(format: "page-%05d.jpg", pageNumber))
            try Data("scratch page \(pageNumber)".utf8).write(to: page, options: .withoutOverwriting)
        }

        let baseline = footprintMiB()
        var intake: [ContainerTree.Entry] = []
        let discoverySeconds = try seconds {
            intake = ContainerTree.files(in: root) { $0.pathExtension.lowercased() == "jpg" }
        }
        XCTAssertEqual(intake.count, pageCount)

        let urls = intake.map(\.url)
        let subfolders = Dictionary(uniqueKeysWithValues: intake.compactMap { entry -> (URL, String)? in
            guard let relative = ContainerTree.relativePath(entry.directory) else { return nil }
            return (entry.url, relative)
        })
        var queue = ProcessingRunQueue()
        let enqueueSeconds = try seconds {
            let result = queue.enqueue(urls: urls, subfolders: subfolders,
                                       identity: ProcessingRunQueue.pathIdentity)
            XCTAssertEqual(result.addedCount, pageCount)
            XCTAssertEqual(result.skippedDuplicateCount, 0)
        }
        let saveStart = DispatchTime.now().uptimeNanoseconds
        let saved = try XCTUnwrap(queue.savedData())
        let saveSeconds = Double(DispatchTime.now().uptimeNanoseconds - saveStart) / 1e9
        let restoreStart = DispatchTime.now().uptimeNanoseconds
        let restored = try XCTUnwrap(ProcessingRunQueue.restored(from: saved))
        let restoreSeconds = Double(DispatchTime.now().uptimeNanoseconds - restoreStart) / 1e9
        let peak = footprintMiB()

        XCTAssertEqual(restored.totalURLCount, pageCount)
        XCTAssertLessThan(discoverySeconds, 10, "scratch page discovery exceeded the 10 s budget")
        XCTAssertLessThan(enqueueSeconds, 5, "queue admission exceeded the 5 s budget")
        XCTAssertLessThan(saveSeconds, 5, "queue serialization exceeded the 5 s budget")
        XCTAssertLessThan(restoreSeconds, 5, "queue restore exceeded the 5 s budget")
        XCTAssertLessThan(peak, 1_024, "intake and queue exceeded the 1 GiB physical-footprint budget")

        print(String(format: "SCALE_PROCESSOR pages=%d folders=%d discovery=%.3fs enqueue=%.3fs save=%.3fs restore=%.3fs footprint=%.1f->%.1fMiB saved=%dB",
                     pageCount, folderCount, discoverySeconds, enqueueSeconds, saveSeconds, restoreSeconds,
                     baseline, peak, saved.count))
    }
}
