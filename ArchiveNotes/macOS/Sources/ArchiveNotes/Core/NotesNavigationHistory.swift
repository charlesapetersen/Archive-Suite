import Foundation
import ArchiveNotesCore

/// The workspace has one history across Notes and Extracts. Each entry keeps the window and list context
/// that made the destination reachable, including the block of an opened source passage.
struct NotesNavigationLocation: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        case allNotes
        case folder(UUID)
        case smartFolder(UUID)
        case search(NotesAdvancedSearch)
    }

    var windowKind: Item.Kind
    var scope: Scope
    var paneMode: NotesNavigationModel.PaneMode
    var filter: NotesFilter
    var keyword: String
    var sort: [NoteSortDescriptor]
    var item: UUID?
    var block: Int?
}

struct NotesNavigationHistory {
    enum Direction { case back, forward }

    private var back: [NotesNavigationLocation] = []
    private var forward: [NotesNavigationLocation] = []
    private let limit = 100

    mutating func visit(from origin: NotesNavigationLocation, to destination: NotesNavigationLocation) {
        guard origin != destination else { return }
        append(origin, to: .back)
        forward.removeAll()
    }

    func destination(_ direction: Direction, from current: NotesNavigationLocation,
                     isAvailable: (NotesNavigationLocation) -> Bool) -> NotesNavigationLocation? {
        let entries = direction == .back ? back : forward
        return entries.last { $0 != current && isAvailable($0) }
    }

    mutating func travel(_ direction: Direction, from current: NotesNavigationLocation,
                         to destination: NotesNavigationLocation) {
        switch direction {
        case .back:
            guard let index = back.lastIndex(of: destination) else { return }
            back.removeSubrange(index...)
            append(current, to: .forward)
        case .forward:
            guard let index = forward.lastIndex(of: destination) else { return }
            forward.removeSubrange(index...)
            append(current, to: .back)
        }
    }

    private mutating func append(_ location: NotesNavigationLocation, to direction: Direction) {
        switch direction {
        case .back:
            if back.last != location { back.append(location) }
            if back.count > limit { back.removeFirst() }
        case .forward:
            if forward.last != location { forward.append(location) }
            if forward.count > limit { forward.removeFirst() }
        }
    }
}
