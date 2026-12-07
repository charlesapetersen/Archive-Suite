import AppIntents
import Foundation

extension Notification.Name {
    static let processorShortcutShowFiles = Notification.Name("ProcessorShortcutShowFiles")
}

@MainActor
enum ProcessorShortcutBridge {
    enum Request {
        case openFiles([URL])
        case openMigrationIntake([URL])
        case improveOCR([URL])
    }

    enum Admission: Sendable {
        case added(Int)
        case queued(Int)
        case awaitingFolderChoice
        case waitingForFilesTab
        case refused(String)

        var dialog: String {
            switch self {
            case .added(let count): "Added \(count) \(count == 1 ? "file" : "files") in Archive Processor."
            case .queued(let count): "Queued \(count) \(count == 1 ? "file" : "files") behind the current run."
            case .awaitingFolderChoice: "Choose which subfolders to include in Archive Processor."
            case .waitingForFilesTab: "Queued for Process Files in Archive Processor."
            case .refused(let reason): "Archive Processor refused the selection. \(reason)"
            }
        }
    }

    private typealias Receive = @MainActor (Request, Bool) async -> Admission
    private static var handler: (owner: UUID, receive: Receive)?
    private static var pending: [Request] = []
    private static var draining = false

    static func enqueueURLs(_ urls: [URL]) async -> Admission {
        await submit(.openFiles(urls))
    }

    static func enqueueMigrationIntake(_ folders: [URL]) async -> Admission {
        NotificationCenter.default.post(name: .processorShortcutShowFiles, object: nil)
        // If the Process Files window was just opened or is switching tabs, wait briefly for OCRView to attach.
        if handler == nil || draining {
            for _ in 0..<40 {
                if !draining, handler != nil { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        // The wizard needs the admission result so it can keep a refused handoff available for retry.
        guard !draining, let handler else {
            return .refused("Open Process Files, then try sending the staged migration again.")
        }
        return await handler.receive(.openMigrationIntake(folders), false)
    }

    static func submit(_ request: Request) async -> Admission {
        NotificationCenter.default.post(name: .processorShortcutShowFiles, object: nil)
        // From another tab or a cold launch the Files view has not mounted yet. Keep every selection
        // until that view can take it, in the same order the shortcuts sent them.
        guard !draining, let handler else {
            pending.append(request)
            return .waitingForFilesTab
        }
        return await handler.receive(request, false)
    }

    static func attach(owner: UUID, receive: @escaping @MainActor (Request, Bool) async -> Admission) {
        handler = (owner, receive)
        guard !pending.isEmpty, !draining else { return }
        draining = true
        Task {
            defer { draining = false }
            while let handler, !pending.isEmpty {
                _ = await handler.receive(pending.removeFirst(), true)
            }
        }
    }

    static func detach(owner: UUID) {
        if handler?.owner == owner { handler = nil }
    }
}

struct OpenFolderInProcessorIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Folder in Archive Processor"
    static let description = IntentDescription(
        "Opens a folder or scan files in Archive Processor ready for OCR and tagging."
    )
    static let openAppWhenRun: Bool = true

    @Parameter(title: "Folder or Files", supportedTypeIdentifiers: ["public.folder", "com.adobe.pdf", "public.image"])
    var items: [IntentFile]

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let urls = items.compactMap(\.fileURL)
        guard !urls.isEmpty else {
            return .result(dialog: "No readable local files or folders were provided.")
        }
        let admission = await ProcessorShortcutBridge.enqueueURLs(urls)
        return .result(dialog: "\(admission.dialog)")
    }
}

struct ImproveOCRFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Improve OCR in Archive Processor"
    static let description = IntentDescription(
        "Opens one or more searchable PDFs in Archive Processor's Improve OCR dialog."
    )
    static let openAppWhenRun: Bool = true

    @Parameter(title: "PDF Files", supportedTypeIdentifiers: ["com.adobe.pdf"])
    var files: [IntentFile]

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let summary = await Self.submit(files.compactMap(\.fileURL))
        return .result(dialog: "\(summary)")
    }

    @MainActor
    static func submit(_ urls: [URL]) async -> String {
        guard !urls.isEmpty else { return "No readable local PDFs were provided." }
        let limit = 8
        let result = await ProcessorShortcutBridge.submit(.improveOCR(Array(urls.prefix(limit))))
        let summary: String
        if case .added(let count) = result {
            summary = "Opened \(count) \(count == 1 ? "PDF" : "PDFs") for Improve OCR."
        } else {
            summary = result.dialog
        }
        guard urls.count > limit else { return summary }
        let skipped = urls.count - limit
        return summary + " The shortcut takes the first \(limit) PDFs. \(skipped) \(skipped == 1 ? "PDF was" : "PDFs were") left out."
    }
}

struct ProcessorAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenFolderInProcessorIntent(),
            phrases: [
                "Open folder in \(.applicationName)",
                "Process scans in \(.applicationName)",
            ],
            shortTitle: "Open Folder",
            systemImageName: "doc.text.viewfinder"
        )
        AppShortcut(
            intent: ImproveOCRFilesIntent(),
            phrases: [
                "Improve OCR in \(.applicationName)",
            ],
            shortTitle: "Improve OCR",
            systemImageName: "wand.and.stars"
        )
    }
}
