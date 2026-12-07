import AppKit

/// Pasteboard payload for a local drag from the table to the folder tree. It carries item IDs and
/// the displayed source folder ID. All Notes and search scopes carry no source folder.
///
/// The canonical representation is the custom pasteboard type `com.archivenotes.item-ids`; the drag
/// source also writes the same JSON as `.string`; folder rows explicitly decode either bytes or text
/// through their drop delegate (see `NotesFolderTreeView`).
enum NotesItemDrag {
    static let folderTypeIdentifier = "com.archivenotes.folder-id"
    static let pasteboardType = NSPasteboard.PasteboardType("com.archivenotes.item-ids")
    private static let processID = UUID()

    struct Payload: Codable, Equatable {
        let ids: [UUID]
        let sourceFolderID: UUID?
        fileprivate let processID: UUID

        init(ids: [UUID], sourceFolderID: UUID?) {
            self.ids = ids
            self.sourceFolderID = sourceFolderID
            self.processID = NotesItemDrag.processID
        }
    }

    static func encode(_ payload: Payload) -> Data {
        (try? JSONEncoder().encode(payload)) ?? Data()
    }

    static func decode(_ data: Data) -> Payload? {
        // Only this process's drag payloads can name a placement to remove.
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.processID == processID else { return nil }
        return payload
    }

    static func decode(string: String) -> Payload? {
        decode(Data(string.utf8))
    }

    /// The drag operation implied by the modifier keys held at drop: **⌥ Option = replicate** (`.copy`,
    /// the DevonThink replicant — add-only, source untouched); anything else = **move** (`.move`).
    /// Kept pure so the MOVE-vs-REPLICATE decision is unit-testable without a live drag session.
    static func operation(optionHeld: Bool) -> NSDragOperation {
        optionHeld ? .copy : .move
    }

    /// Folder reparents always move; only item placements can replicate with Option.
    static func operation(isFolder: Bool, optionHeld: Bool) -> NSDragOperation {
        isFolder ? .move : operation(optionHeld: optionHeld)
    }

    /// What a drag in flight carries, as a folder row needs to know it while the pointer is still moving
    /// (W40.fix-notes-folder-drag). The item providers only load asynchronously, at the drop, so the row
    /// reads the drag pasteboard, which answers at once: note rows from the table, one folder, or
    /// something from outside the app.
    enum DragKind: Equatable { case items, folder(UUID), other }

    static func dragKind(on pasteboard: NSPasteboard) -> DragKind {
        let types = pasteboard.types ?? []
        if types.contains(pasteboardType) { return .items }
        // A SwiftUI folder drag lists the `.ownProcess` folder type but answers nil for its data (measured
        // in the VM), so the id is read from the text when the folder type gives nothing.
        let folderType = NSPasteboard.PasteboardType(folderTypeIdentifier)
        let candidates = [pasteboard.data(forType: folderType).flatMap { String(data: $0, encoding: .utf8) },
                          pasteboard.string(forType: .string)]
        for case let text? in candidates {
            if let id = UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines)) { return .folder(id) }
        }
        return .other
    }

    /// Where on a folder row a drop lands: beside it (`before` / `after`, a reorder) or `into` it. A folder
    /// on the top or bottom quarter of the row goes beside it (W9.e2-fu1); everything else, and anything
    /// over a row not yet measured, goes into it. The row's highlight and its drop both come from here.
    enum DropZone: Equatable { case before, into, after }

    static func dropZone(y: CGFloat, rowHeight: CGFloat, isFolder: Bool) -> DropZone {
        guard isFolder, rowHeight > 0 else { return .into }
        let band = rowHeight / 4
        if y <= band { return .before }
        if y >= rowHeight - band { return .after }
        return .into
    }

    @MainActor
    static func folderProvider(_ id: UUID) -> NSItemProvider {
        let provider = NSItemProvider(object: id.uuidString as NSString)
        let bytes = Data(id.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: folderTypeIdentifier, visibility: .ownProcess) { completion in
            completion(bytes, nil)
            return nil
        }
        return provider
    }
}
