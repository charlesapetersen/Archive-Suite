import CryptoKit
import Foundation

public enum ManualReviewError: LocalizedError, Equatable {
    case unavailableInput(String), changedInput(String), inputTooLarge(String)
    case inputChangedWhileReading, staleDraft, damagedDraft, invalidCommand, conflictingFields
    case invalidDate(String), invalidSubject(String), unfinishedCard

    public var errorDescription: String? {
        switch self {
        case .unavailableInput(let path): return "“\(path)” is unavailable locally or is a link."
        case .changedInput(let path): return "“\(path)” changed since this review began."
        case .inputTooLarge(let path): return "“\(path)” exceeds the size limit for this operation."
        case .inputChangedWhileReading: return "An input changed while it was being read."
        case .staleDraft: return "This review changed in another window. Reopen it to load the latest draft."
        case .damagedDraft: return "The saved review could not be read. Its draft file has been retained."
        case .invalidCommand: return "That change cannot be applied to the current pages."
        case .conflictingFields: return "Choose which document’s fields to keep."
        case .invalidDate(let hint): return hint
        case .invalidSubject(let subject): return "“\(subject)” is reserved for archive metadata."
        case .unfinishedCard: return "Finish or close the current card before changing the grouping."
        }
    }
}

public struct ManualReviewDraft: Identifiable, Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case photos, pdfs }

    public struct Page: Identifiable, Codable, Equatable, Sendable {
        public let id: UUID
        public let sourceID: UUID
        /// Zero-based indices in view order. A known scan and OCR companion are one review page.
        public let physicalIndices: [Int]
        public var rotation = 0
        public var disposition: Disposition = .unreviewed

        public init(id: UUID = UUID(), sourceID: UUID, physicalIndices: [Int]) {
            self.id = id
            self.sourceID = sourceID
            self.physicalIndices = physicalIndices
        }

        public enum Disposition: Codable, Equatable, Sendable {
            case unreviewed, document(UUID), box(String), folder(String), skipped
        }
    }

    public enum Field: String, CaseIterable, Codable, Sendable {
        case title, date, sentWith, publicationDate, author, recipient, documentType, notes
    }

    /// A missing key is untouched. An empty entry is a deliberate clear. The recorded page anchors
    /// manual evidence and lets a split avoid assigning evidence to a page it no longer contains.
    public struct Fields: Codable, Equatable, Sendable {
        public var entries: [Field: Entry] = [:]
        public var uncertain: Bool?
        public var addedSubjects: [String] = []
        public var removedSubjects: [String] = []

        public init() {}

        public struct Entry: Codable, Equatable, Sendable {
            public let value: String
            public var evidencePage: UUID?
            public init(value: String, evidencePage: UUID?) {
                self.value = value
                self.evidencePage = evidencePage
            }
        }

        /// A reviewed text field as filed: trimmed, with an empty result a deliberate clear. Nil when not reviewed.
        public func text(_ field: Field) -> String? {
            entries[field].map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }
        }

        /// A reviewed name list (author, recipient) as filed: split on semicolons, each name trimmed, blanks
        /// dropped, so an empty result is a deliberate clear. Nil when not reviewed. Reader and Processor share it.
        public func names(_ field: Field) -> [String]? {
            entries[field].map { Self.names($0.value) }
        }

        public static func names(_ text: String) -> [String] {
            text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }

        public static func date(_ text: String) throws -> ArchiveDate? {
            switch DateFieldEntry.parse(text) {
            case .empty: return nil
            case .historical(let date): return date
            case .unreadable(let hint): throw ManualReviewError.invalidDate(hint)
            case .date(let fields, let precision):
                let normalized = DateFieldEntry.text(fields, precision: precision, calendar: .standard)
                guard let date = ArchiveDate.parse(wireValue: normalized) else {
                    throw ManualReviewError.invalidDate("Enter a valid date, for example 12 March 1958.")
                }
                return date
            }
        }

        public mutating func subject(_ raw: String, add: Bool) throws {
            let subject = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !subject.isEmpty else { return }
            guard DocumentTags.parse(raw: [subject], labelNumber: nil).subjects == [subject] else {
                throw ManualReviewError.invalidSubject(subject)
            }
            let key = tagKey(subject)
            if add {
                removedSubjects.removeAll { tagKey($0) == key }
                if !addedSubjects.contains(where: { tagKey($0) == key }) { addedSubjects.append(subject) }
            } else {
                addedSubjects.removeAll { tagKey($0) == key }
                if !removedSubjects.contains(where: { tagKey($0) == key }) { removedSubjects.append(subject) }
            }
        }

        public func applyingSubjects(to existing: [String]) -> [String] {
            let removed = Set(removedSubjects.map(tagKey))
            var result = existing.filter { !removed.contains(tagKey($0)) }
            var keys = Set(result.map(tagKey))
            result += addedSubjects.filter { keys.insert(tagKey($0)).inserted }
            return result
        }
    }

    public struct Document: Identifiable, Codable, Equatable, Sendable {
        public let id: UUID
        public var fields = Fields()
        public var finished = false
    }

    public struct Card: Codable, Equatable, Sendable {
        public let documentID: UUID
        public let evidencePage: UUID?
        public var fields: Fields
        public var pendingSubject = ""
        public var dateText: [Field: String] = [:]
    }

    public struct Container: Equatable, Sendable {
        public var box: String?
        public var folder: String?
    }

    public struct State: Codable, Equatable, Sendable {
        public var pages: [Page]
        public var documents: [UUID: Document] = [:]
        public var cursor: UUID?
        public var activeDocument: UUID?
        public var card: Card?

        public var orderedDocuments: [Document] {
            var seen = Set<UUID>()
            return pages.compactMap {
                guard case .document(let id) = $0.disposition, seen.insert(id).inserted else { return nil }
                return documents[id]
            }
        }

        public func pages(in document: UUID) -> [Page] {
            pages.filter { $0.disposition == .document(document) }
        }

        public func container(at page: UUID) -> Container {
            var result = Container()
            for candidate in pages {
                switch candidate.disposition {
                case let .box(name): result = Container(box: name)
                case let .folder(name): result.folder = name
                default: break
                }
                if candidate.id == page { break }
            }
            return result
        }
    }

    public enum Command {
        case start(UUID), continueDocument(UUID), endDocument, reopen(UUID), saveCard, dismissCard
        case marker(UUID, isBox: Bool, name: String), skip(UUID), restore(UUID)
        case rotate(UUID), reorder(UUID, before: UUID), moveToDocument(UUID, document: UUID)
        case split(UUID, retainFieldsInNewDocument: Bool), join(UUID, UUID, retainingFieldsFrom: UUID?)
        case subjects(Set<UUID>, text: String, add: Bool)
    }

    public let id: UUID
    public let kind: Kind
    public private(set) var rootPath: String
    public let rootInstanceID: UUID?
    public let bookmark: Data?
    public let sources: [ManualReviewSource]
    public let skippedInputs: [String]
    public private(set) var inputObservations: [UUID: Data]?
    public let settings: Data?
    public private(set) var revision: UInt64 = 0
    public private(set) var state: State
    private var undoStates: [Change] = []
    private var redoStates: [Change] = []

    /// An inverse stores only the changed pages and documents. Keeping a copy of every page
    /// at each step would make checkpointing grow quadratically during an ordinary review.
    private struct Change: Codable, Equatable, Sendable {
        let pages: [Page]
        let order: [UUID]?
        let documents: [Document]
        let removedDocuments: [UUID]
        let cursor: UUID?
        let activeDocument: UUID?
        let card: Card?

        init(from before: State, to after: State) {
            let previousPages = Dictionary(before.pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            pages = after.pages.filter { previousPages[$0.id] != $0 }
            let newOrder = after.pages.map(\.id)
            order = newOrder == before.pages.map(\.id) ? nil : newOrder
            documents = after.documents.values.filter { before.documents[$0.id] != $0 }
                .sorted { $0.id.uuidString < $1.id.uuidString }
            removedDocuments = before.documents.keys.filter { after.documents[$0] == nil }
                .sorted { $0.uuidString < $1.uuidString }
            cursor = after.cursor
            activeDocument = after.activeDocument
            card = after.card
        }

        func applying(to state: State) -> State? {
            var next = state
            var byID = Dictionary(state.pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for page in pages {
                guard let old = byID[page.id], old.sourceID == page.sourceID,
                      old.physicalIndices == page.physicalIndices else { return nil }
                byID[page.id] = page
            }
            let ids = order ?? state.pages.map(\.id)
            let ordered = ids.compactMap { byID[$0] }
            guard ordered.count == byID.count, Set(ids).count == byID.count else { return nil }
            next.pages = ordered
            for document in documents { next.documents[document.id] = document }
            for id in removedDocuments { next.documents.removeValue(forKey: id) }
            next.cursor = cursor
            next.activeDocument = activeDocument
            next.card = card
            return next
        }
    }

    public init(kind: Kind, root: URL, rootInstanceID: UUID? = nil, bookmark: Data? = nil,
                sources: [ManualReviewSource], pages: [Page], skippedInputs: [String] = [],
                inputObservations: [UUID: Data]? = nil, settings: Data? = nil) {
        id = UUID()
        self.kind = kind
        rootPath = root.path
        self.rootInstanceID = rootInstanceID
        self.bookmark = bookmark
        self.sources = sources
        self.skippedInputs = skippedInputs
        self.inputObservations = inputObservations
        self.settings = settings
        state = State(pages: pages, cursor: pages.first?.id)
    }

    private struct PhysicalPage: Hashable {
        let source: UUID
        let index: Int
    }

    func isValid(checkHistory: Bool) -> Bool {
        let sourcesByID = Set(sources.map(\.id))
        let original = Dictionary(state.pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard sourcesByID.count == sources.count, original.count == state.pages.count,
              Self.valid(state, original: original, sources: sourcesByID) else { return false }
        var physical = Set<PhysicalPage>()
        for page in state.pages {
            for index in page.physicalIndices where !physical.insert(.init(source: page.sourceID, index: index)).inserted {
                return false
            }
        }
        guard checkHistory else { return true }
        for history in [undoStates, redoStates] {
            var snapshot = state
            for change in history.reversed() {
                guard let next = change.applying(to: snapshot),
                      Self.valid(next, original: original, sources: sourcesByID) else { return false }
                snapshot = next
            }
        }
        return true
    }

    private static func valid(_ snapshot: State, original: [UUID: Page], sources: Set<UUID>) -> Bool {
        guard snapshot.pages.count == original.count, Set(snapshot.pages.map(\.id)) == Set(original.keys),
              snapshot.cursor.map({ original[$0] != nil }) ?? true,
              snapshot.activeDocument.map({ snapshot.documents[$0]?.finished == false }) ?? true,
              snapshot.card.map({ snapshot.documents[$0.documentID] != nil }) ?? true,
              (try? Self.checkMembership(snapshot)) != nil else { return false }
        var groups = Set<UUID>()
        for page in snapshot.pages {
            guard let seed = original[page.id], sources.contains(page.sourceID),
                  page.sourceID == seed.sourceID, page.physicalIndices == seed.physicalIndices,
                  !page.physicalIndices.isEmpty, page.physicalIndices.allSatisfy({ $0 >= 0 }),
                  [0, 90, 180, 270].contains(page.rotation) else { return false }
            if case .document(let id) = page.disposition { groups.insert(id) }
        }
        return groups == Set(snapshot.documents.keys)
            && snapshot.documents.allSatisfy { $0.key == $0.value.id }
    }

    /// Equal when the same reviewed document would be exported, even after cursor movement,
    /// another document changing, or a card being opened and closed.
    public func filingKey(for id: UUID) throws -> Data {
        guard let document = state.documents[id], document.finished else { throw ManualReviewError.invalidCommand }
        let pages = state.pages(in: id)
        guard let first = pages.first else { throw ManualReviewError.invalidCommand }
        var box: Page?
        var folder: Page?
        for page in state.pages {
            if page.id == first.id { break }
            switch page.disposition {
            case .box: box = page; folder = nil
            case .folder: folder = page
            default: break
            }
        }
        let fields = document.fields
        let proposal = FilingKey(settings: settings, pages: pages, box: box, folder: folder,
                                 fields: fields.entries.sorted { $0.key.rawValue < $1.key.rawValue }
                                    .map { .init(field: $0.key, entry: $0.value) },
                                 uncertain: fields.uncertain, add: fields.addedSubjects, remove: fields.removedSubjects)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Data(SHA256.hash(data: try encoder.encode(proposal)))
    }

    private struct FilingKey: Encodable {
        let settings: Data?
        let pages: [Page]
        let box: Page?
        let folder: Page?
        let fields: [FieldValue]
        let uncertain: Bool?
        let add: [String]
        let remove: [String]

        struct FieldValue: Encodable {
            let field: Field
            let entry: Fields.Entry
        }
    }

    public var canUndo: Bool { !undoStates.isEmpty }
    public var canRedo: Bool { !redoStates.isEmpty }

    public mutating func locateGrant(_ root: URL) throws {
        guard let source = sources.first else { throw ManualReviewError.damagedDraft }
        try source.verifyGrant(in: root)
        if root.path.utf8.elementsEqual(rootPath.utf8) { return }
        rootPath = root.path
        revision += 1
    }

    public mutating func refreshInputObservations(_ replacements: [UUID: Data]) {
        var observations = inputObservations ?? [:]
        let sources = Set(sources.map(\.id))
        for (id, bytes) in replacements where sources.contains(id) { observations[id] = bytes }
        guard observations != inputObservations else { return }
        inputObservations = observations
        revision += 1
    }

    public mutating func select(_ page: UUID) {
        guard state.cursor != page, let selected = state.pages.first(where: { $0.id == page }),
              state.card.map({ selected.disposition == .document($0.documentID) }) ?? true else { return }
        state.cursor = page
        revision += 1
    }

    /// Typed text lives in the current checkpoint. Each keystroke is recoverable without adding
    /// separate undo commands. Completing the card records one undoable review decision.
    public mutating func editCard(_ body: (inout Card) throws -> Void) rethrows {
        guard var card = state.card else { return }
        try body(&card)
        guard card != state.card else { return }
        state.card = card
        redoStates.removeAll()
        revision += 1
    }

    public mutating func apply(_ command: Command) throws {
        var next = state
        try Self.apply(command, to: &next)
        try Self.checkMembership(next)
        guard next != state else { return }
        undoStates.append(Change(from: next, to: state))
        redoStates.removeAll()
        state = next
        revision += 1
    }

    public mutating func undo() {
        guard let change = undoStates.last, let previous = change.applying(to: state) else { return }
        undoStates.removeLast()
        redoStates.append(Change(from: previous, to: state))
        state = previous
        revision += 1
    }

    public mutating func redo() {
        guard let change = redoStates.last, let next = change.applying(to: state) else { return }
        redoStates.removeLast()
        undoStates.append(Change(from: next, to: state))
        state = next
        revision += 1
    }

    private static func apply(_ command: Command, to state: inout State) throws {
        if state.card != nil {
            switch command {
            case .saveCard, .dismissCard: break
            default: throw ManualReviewError.unfinishedCard
            }
        }
        switch command {
        case .start(let page):
            guard let index = index(page, in: state), state.pages[index].disposition == .unreviewed,
                  state.activeDocument == nil else { throw ManualReviewError.invalidCommand }
            let document = Document(id: UUID())
            state.documents[document.id] = document
            state.activeDocument = document.id
            state.pages[index].disposition = .document(document.id)
            advance(after: index, in: &state)
        case .continueDocument(let page):
            guard let index = index(page, in: state), index > 0, let id = state.activeDocument,
                  state.pages[index].disposition == .unreviewed,
                  state.pages[..<index].last(where: { $0.disposition != .skipped })?.disposition == .document(id) else {
                throw ManualReviewError.invalidCommand
            }
            state.pages[index].disposition = .document(id)
            advance(after: index, in: &state)
        case .endDocument:
            guard let id = state.activeDocument else { throw ManualReviewError.invalidCommand }
            try openCard(id, in: &state)
        case .reopen(let id):
            guard state.activeDocument == nil else { throw ManualReviewError.invalidCommand }
            try openCard(id, in: &state)
        case .saveCard:
            guard var card = state.card, var document = state.documents[card.documentID] else {
                throw ManualReviewError.invalidCommand
            }
            for (field, text) in card.dateText {
                let date = try Fields.date(text)
                card.fields.entries[field] = Fields.Entry(value: date?.wireValue ?? "", evidencePage: card.evidencePage)
            }
            try card.fields.subject(card.pendingSubject, add: true)
            document.fields = card.fields
            document.finished = true
            state.documents[document.id] = document
            state.card = nil
            if state.activeDocument == document.id {
                state.activeDocument = nil
                if let last = state.pages.lastIndex(where: { $0.disposition == .document(document.id) }) {
                    advance(after: last, in: &state)
                }
            }
        case .dismissCard:
            state.card = nil
        case .marker(let page, let isBox, let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let index = index(page, in: state), !trimmed.isEmpty, state.activeDocument == nil else {
                throw ManualReviewError.invalidCommand
            }
            if case .document = state.pages[index].disposition { throw ManualReviewError.invalidCommand }
            state.pages[index].disposition = isBox ? .box(trimmed) : .folder(trimmed)
            advance(after: index, in: &state)
        case .skip(let page):
            guard let index = index(page, in: state) else { throw ManualReviewError.invalidCommand }
            if case .document(let id) = state.pages[index].disposition {
                if state.pages(in: id).count == 1 {
                    state.documents.removeValue(forKey: id)
                    if state.activeDocument == id { state.activeDocument = nil }
                } else {
                    dropMovedEvidence(page, document: id, in: &state)
                }
            }
            state.pages[index].disposition = .skipped
            advance(after: index, in: &state)
        case .restore(let page):
            guard let index = index(page, in: state) else { throw ManualReviewError.invalidCommand }
            switch state.pages[index].disposition {
            case .skipped:
                let leading = state.pages[..<index].last(where: { $0.disposition != .skipped })?.disposition
                let trailing = state.pages.dropFirst(index + 1).first(where: { $0.disposition != .skipped })?.disposition
                if leading == trailing, case .document(let id) = leading {
                    state.pages[index].disposition = .document(id)
                } else {
                    state.pages[index].disposition = .unreviewed
                }
            case .box, .folder: state.pages[index].disposition = .unreviewed
            default: throw ManualReviewError.invalidCommand
            }
        case .rotate(let page):
            guard let index = index(page, in: state) else { throw ManualReviewError.invalidCommand }
            state.pages[index].rotation = (state.pages[index].rotation + 90) % 360
        case .reorder(let source, let target):
            guard source != target, let from = index(source, in: state), let to = index(target, in: state) else {
                throw ManualReviewError.invalidCommand
            }
            let page = state.pages.remove(at: from)
            state.pages.insert(page, at: from < to ? to - 1 : to)
        case .moveToDocument(let page, let target):
            guard let from = index(page, in: state), let last = state.pages.lastIndex(where: {
                $0.disposition == .document(target)
            }), state.activeDocument == nil else { throw ManualReviewError.invalidCommand }
            var moved = state.pages[from]
            guard moved.disposition != .document(target) else { return }
            switch moved.disposition {
            case .box, .folder: throw ManualReviewError.invalidCommand
            case .document(let old):
                guard state.pages(in: old).count > 1 else { throw ManualReviewError.invalidCommand }
                dropMovedEvidence(page, document: old, in: &state)
            case .unreviewed, .skipped: break
            }
            state.pages.remove(at: from)
            moved.disposition = .document(target)
            state.pages.insert(moved, at: from < last ? last : last + 1)
        case .split(let page, let retainNew):
            guard let start = index(page, in: state), start > 0, state.activeDocument == nil,
                  case .document(let oldID) = state.pages[start].disposition,
                  state.pages[..<start].last(where: { $0.disposition != .skipped })?.disposition == .document(oldID),
                  var old = state.documents[oldID] else { throw ManualReviewError.invalidCommand }
            var new = Document(id: UUID(), finished: true)
            for index in start..<state.pages.count {
                if state.pages[index].disposition == .skipped { continue }
                guard state.pages[index].disposition == .document(oldID) else { break }
                state.pages[index].disposition = .document(new.id)
            }
            if retainNew {
                new.fields = old.fields
                old.fields = Fields()
            }
            old.fields = restricted(old.fields, to: state.pages(in: oldID))
            new.fields = restricted(new.fields, to: state.pages(in: new.id))
            state.documents[oldID] = old
            state.documents[new.id] = new
        case .join(let first, let second, let retained):
            guard first != second, let left = state.documents[first], let right = state.documents[second],
                  state.activeDocument == nil else { throw ManualReviewError.invalidCommand }
            guard let leftEnd = state.pages.lastIndex(where: { $0.disposition == .document(first) }),
                  state.pages.dropFirst(leftEnd + 1).first(where: { $0.disposition != .skipped })?.disposition
                    == .document(second) else {
                throw ManualReviewError.invalidCommand
            }
            guard retained == nil || retained == first || retained == second else {
                throw ManualReviewError.conflictingFields
            }
            var document = left
            document.fields = try joinedFields(left.fields, right.fields,
                                               preferRight: retained.map { $0 == second })
            for index in state.pages.indices where state.pages[index].disposition == .document(second) {
                state.pages[index].disposition = .document(first)
            }
            state.documents[first] = document
            state.documents.removeValue(forKey: second)
        case .subjects(let ids, let text, let add):
            guard !ids.isEmpty else { throw ManualReviewError.invalidCommand }
            for id in ids {
                guard var document = state.documents[id], document.finished else {
                    throw ManualReviewError.invalidCommand
                }
                try document.fields.subject(text, add: add)
                state.documents[id] = document
            }
        }
    }

    private static func index(_ page: UUID, in state: State) -> Int? {
        state.pages.firstIndex { $0.id == page }
    }

    private static func advance(after index: Int, in state: inout State) {
        state.cursor = state.pages.dropFirst(index + 1).first(where: { $0.disposition == .unreviewed })?.id
            ?? state.pages.indices.suffix(from: index + 1).first.map { state.pages[$0].id }
            ?? state.pages[index].id
    }

    private static func openCard(_ id: UUID, in state: inout State) throws {
        guard let document = state.documents[id] else { throw ManualReviewError.invalidCommand }
        let pages = state.pages(in: id)
        let evidence = pages.contains(where: { $0.id == state.cursor }) ? state.cursor : pages.first?.id
        state.cursor = evidence
        state.card = Card(documentID: id, evidencePage: evidence, fields: document.fields)
    }

    private static func checkMembership(_ state: State) throws {
        var seen = Set<UUID>()
        var current: UUID?
        for page in state.pages {
            if case .document(let id) = page.disposition {
                if id != current, !seen.insert(id).inserted { throw ManualReviewError.invalidCommand }
                current = id
            } else if page.disposition != .skipped {
                current = nil
            }
        }
    }

    private static func joinedFields(_ left: Fields, _ right: Fields, preferRight: Bool?) throws -> Fields {
        var joined = left
        for (field, entry) in right.entries {
            if let existing = left.entries[field], existing != entry {
                guard let preferRight else { throw ManualReviewError.conflictingFields }
                if !preferRight { continue }
            }
            joined.entries[field] = entry
        }
        if let uncertain = right.uncertain {
            if let prior = left.uncertain, prior != uncertain {
                guard let preferRight else { throw ManualReviewError.conflictingFields }
                joined.uncertain = preferRight ? uncertain : prior
            } else {
                joined.uncertain = uncertain
            }
        }
        let changes = right.addedSubjects.map { ($0, true) } + right.removedSubjects.map { ($0, false) }
        let added = Set(left.addedSubjects.map(tagKey))
        let removed = Set(left.removedSubjects.map(tagKey))
        for (subject, add) in changes {
            let opposed = add ? removed : added
            if opposed.contains(tagKey(subject)) {
                guard let preferRight else { throw ManualReviewError.conflictingFields }
                if !preferRight { continue }
            }
            try joined.subject(subject, add: add)
        }
        return joined
    }

    private static func restricted(_ fields: Fields, to pages: [Page]) -> Fields {
        let ids = Set(pages.map(\.id))
        var result = fields
        for key in fields.entries.keys {
            if let page = fields.entries[key]?.evidencePage, !ids.contains(page) {
                result.entries[key]?.evidencePage = nil
            }
        }
        return result
    }

    private static func dropMovedEvidence(_ page: UUID, document: UUID, in state: inout State) {
        guard var old = state.documents[document] else { return }
        old.fields = restricted(old.fields, to: state.pages(in: document).filter { $0.id != page })
        state.documents[document] = old
    }
}
