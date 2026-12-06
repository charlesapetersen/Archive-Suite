import AppKit

/// File ▸ Export… and File ▸ Print… (W49.notes-export-print): the panels and alerts around `NoteExportWriter` and
/// `NoteExportRenderer`. Both first save every open editor, so what leaves the app is what the user sees.
@MainActor
enum NoteExportFlow {

    /// Ask for a folder, format and grouping, then write `ids` there. UI tests can supply those choices as
    /// launch arguments because the folder panel runs out of process.
    static func export(_ ids: [UUID], model: NotesModel, registry: EditorFlushRegistry, archiveRoots: [URL]) async {
        guard !ids.isEmpty else { NSSound.beep(); return }
        let window = NSApp.keyWindow
        _ = await registry.flushAll()
        let (sources, failed) = await model.exportSources(for: ids)
        guard !sources.isEmpty else {
            alert("The selected items could not be read, so nothing was exported.", detail: failed.joined(separator: ", "),
                  window: window)
            return
        }
        guard let (folder, format, grouping) = await chooseDestination(count: sources.count, window: window) else { return }
        UserDefaults.standard.set(format.rawValue, forKey: NoteExportFormat.defaultsKey)
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        do {
            let written = try NoteExportWriter.export(sources, as: format, into: folder,
                                                      storeRoot: model.storeRootURL, archiveRoots: archiveRoots,
                                                      grouping: grouping)
            let noun = sources.count == 1 ? "item" : "items"
            let combined = sources.count > written.count ? " together" : ""
            model.statusMessage = "Exported \(sources.count) \(noun)\(combined) as \(format.title) to “\(folder.lastPathComponent)”."
            if !failed.isEmpty {
                alert("Some items could not be read and were not exported.", detail: failed.joined(separator: ", "),
                      window: window)
            }
        } catch {
            alert("The export did not finish.", detail: error.localizedDescription, window: window)
        }
    }

    /// Print `ids` as one document, each item starting on a new page.
    static func print(_ ids: [UUID], model: NotesModel, registry: EditorFlushRegistry) async {
        guard !ids.isEmpty else { NSSound.beep(); return }
        let window = NSApp.keyWindow
        _ = await registry.flushAll()
        let (sources, failed) = await model.exportSources(for: ids)
        guard !sources.isEmpty else {
            alert("The selected items could not be read, so nothing was printed.", detail: failed.joined(separator: ", "),
                  window: window)
            return
        }
        let info = NoteExportRenderer.printInfo()
        let width = NoteExportRenderer.printableWidth(info)
        let view = NoteExportRenderer.printableView(
            NoteExportRenderer.attributed(sources, embedImages: true, imageWidth: width), width: width)
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = sources.count == 1 ? sources[0].displayTitle : "\(sources.count) Notes"
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.printPanel.options.formUnion([.showsPaperSize, .showsOrientation, .showsScaling, .showsPreview])
        if let window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    private static func chooseDestination(count: Int, window: NSWindow?) async
        -> (URL, NoteExportFormat, NoteExportGrouping)? {
#if DEBUG
        if let path = UserDefaults.standard.string(forKey: "ANUITestExportPath"), !path.isEmpty {
            let format = UserDefaults.standard.string(forKey: "ANUITestExportFormat")
                .flatMap(NoteExportFormat.init(rawValue:)) ?? NoteExportFormat.remembered()
            let grouping = UserDefaults.standard.string(forKey: "ANUITestExportGrouping")
                .flatMap(NoteExportGrouping.init(rawValue:)) ?? .separate
            return (URL(fileURLWithPath: path, isDirectory: true), format, grouping)
        }
#endif
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export"
        panel.title = "Export"
        panel.message = count == 1
            ? "Choose a folder for the exported item."
            : "Choose a folder for the \(count) exported items."
        let options = NoteExportOptions(count: count, initialFormat: NoteExportFormat.remembered())
        panel.accessoryView = options
        panel.isAccessoryViewDisclosed = true

        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }
        guard response == .OK, let url = panel.url else { return nil }
        return (url, options.format, options.grouping)
    }

    private static func alert(_ message: String, detail: String, window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.alertStyle = .warning
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}

/// The folder panel's accessory, with grouping controls only when multiple items can be combined.
final class NoteExportOptions: NSStackView {
    private let formatPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    let combine = NSButton(checkboxWithTitle: "Combine into one file", target: nil, action: nil)
    let order = NSPopUpButton(frame: .zero, pullsDown: false)

    var format: NoteExportFormat {
        (formatPicker.selectedItem?.representedObject as? String).flatMap(NoteExportFormat.init(rawValue:)) ?? .markdown
    }

    var grouping: NoteExportGrouping {
        guard combine.state == .on else { return .separate }
        return order.indexOfSelectedItem == 1 ? .chronological : .listOrder
    }

    init(count: Int, initialFormat: NoteExportFormat) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)

        for format in NoteExportFormat.allCases {
            formatPicker.addItem(withTitle: format.title)
            formatPicker.lastItem?.representedObject = format.rawValue
        }
        formatPicker.selectItem(at: NoteExportFormat.allCases.firstIndex(of: initialFormat) ?? 0)
        formatPicker.setAccessibilityIdentifier("an.export.format")
        addArrangedSubview(NSStackView(views: [NSTextField(labelWithString: "Format:"), formatPicker]))

        if count > 1 {
            combine.setAccessibilityIdentifier("an.export.combine")
            combine.target = self
            combine.action = #selector(updateOrder)
            order.addItems(withTitles: ["List Order", "Oldest First"])
            order.setAccessibilityLabel("Order of combined items")
            order.setAccessibilityIdentifier("an.export.order")
            updateOrder()
            addArrangedSubview(NSStackView(views: [combine, order]))
        }
        frame.size = fittingSize
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("Use init(count:initialFormat:)") }

    @objc private func updateOrder() {
        order.isEnabled = combine.state == .on
    }
}
