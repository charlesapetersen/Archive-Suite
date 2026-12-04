import AppIntents
import ArchiveCore
import Foundation
import UniformTypeIdentifiers

extension Notification.Name {
    static let processorShortcutOpenURLs = Notification.Name("ProcessorShortcutOpenURLs")
}

@MainActor
enum ProcessorShortcutBridge {
    static var pendingURLs: [URL] = []
    static var handler: (([URL]) -> Void)?

    static func enqueueURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let handler {
            handler(urls)
        } else {
            pendingURLs = urls
        }
        NotificationCenter.default.post(name: .processorShortcutOpenURLs, object: nil)
    }

    static func attach(_ newHandler: @escaping ([URL]) -> Void) {
        handler = newHandler
        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs = []
            newHandler(urls)
        }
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
        ProcessorShortcutBridge.enqueueURLs(urls)
        let summary = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items"
        return .result(dialog: "Opened \(summary) in Archive Processor.")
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
        let urls = files.compactMap(\.fileURL)
        guard !urls.isEmpty else {
            return .result(dialog: "No readable PDF files were provided.")
        }
        var components = URLComponents()
        components.scheme = ImproveOCRRequest.scheme
        components.host = "improve-ocr"
        components.queryItems = urls.prefix(8).map { URLQueryItem(name: "file", value: $0.path) }
        if let url = components.url {
            ImproveOCRHandoff.pending = url
            NotificationCenter.default.post(name: .improveOCRHandoff, object: nil)
        }
        return .result(dialog: "Queued \(min(urls.count, 8)) PDF(s) for Improve OCR.")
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
