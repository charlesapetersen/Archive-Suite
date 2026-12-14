import ArchiveCore
import ArchiveNotesCore
import Foundation

/// The local CLI entry point. Model callers use the scoped operation layer, separate from owner configuration.
public struct ReadService: Sendable {
    let storage: Storage
    let desktop: DesktopSelection?

    public init() { self.init(storage: .standard) }

    init(storage: Storage, desktop: DesktopSelection? = nil) {
        self.storage = storage
        self.desktop = desktop
    }

    package init(desktop: DesktopSelection) { self.init(storage: .standard, desktop: desktop) }

    package var hasDesktopSelection: Bool { desktop != nil }

    /// Test seam: runs between a replacement's scope snapshot and its lock acquisition.
    @TaskLocal static var afterScopeSnapshot: (@Sendable () -> Void)?

    public func showConfiguration() throws -> Data {
        try storage.withLock {
            let grants = try storage.load()?.grants ?? []
            return try Wire.encode(grants)
        }
    }

    public func replaceConfiguration(_ data: Data) throws {
        guard data.count <= Wire.requestLimit else { throw ReadFailure.tooLarge }
        guard let inputs = try? GrantInput.decode(data) else { throw ReadFailure.invalidRequest }
        var lockedScopes = Set(try storage.withLock { (try storage.load()?.grants ?? []).map(\.id) })
        Self.afterScopeSnapshot?()
        // The policy can gain grants between the snapshot and the scope locks (S-143). Replace only once every
        // grant of the policy actually being replaced is fenced; otherwise lock the larger set and look again.
        for _ in 0..<8 {
            let locks = try storage.acquireAllLocks(scopes: Array(lockedScopes))
            let replaced = try withExtendedLifetime(locks) { () throws -> Bool in
                let current = try storage.load() ?? .empty
                let predecessorScopes = Set(current.grants.map(\.id))
                guard predecessorScopes.isSubset(of: lockedScopes) else {
                    lockedScopes.formUnion(predecessorScopes)
                    return false
                }
                let replacement = try current.replacing(with: inputs, storage: storage)
                let extraScopes = Set(replacement.grants.map(\.id)).subtracting(lockedScopes)
                var allLocks = locks
                for scope in extraScopes.sorted(by: { $0.uuidString < $1.uuidString }) {
                    allLocks.append(try storage.acquireScopeLock(scope))
                }
                try withExtendedLifetime(allLocks) {
                    try storage.retireAll()
                    try storage.save(replacement)
                }
                return true
            }
            if replaced { return }
        }
        throw ReadFailure.unavailable
    }
}

extension ReadService {
    /// Encodes and delivers one response while the CLI's policy/cache lock still holds.
    public func publish(_ request: ReadRequest, format: ReadFormat = .json,
                        to sink: (Data) throws -> Void) throws {
        let response = try prepare(request, format: format)
        try withExtendedLifetime(response) { try sink(response.bytes) }
    }

    /// Keep the grant/cache lock until the transport finishes publishing the prepared response.
    package struct PreparedRead: Sendable {
        package let bytes: Data
        package let recoveryReference: String?
        let lock: FileHandle
        private let notesLease: OrganizationFile.Lease?

        init(bytes: Data, lock: FileHandle, recoveryReference: String? = nil,
             notesLease: OrganizationFile.Lease? = nil) {
            self.bytes = bytes
            self.lock = lock
            self.recoveryReference = recoveryReference
            self.notesLease = notesLease
        }
    }

    package func prepare(_ request: ReadRequest, format: ReadFormat,
                         fits: @escaping @Sendable (Data) throws -> Bool = Wire.fitsText) throws -> PreparedRead {
        let (scope, expectedKind) = request.target
        let lock = try storage.acquireScopeLock(scope)
        guard var configuration = try storage.withLock({ try storage.load() }) else { throw ReadFailure.notFound }
        configuration.desktop = desktop
        guard let kind = expectedKind ?? configuration.grants.first(where: { $0.id == scope })?.input.kind
        else { throw ReadFailure.notFound }
        let grant = try configuration.grant(scope, kind: kind)
        let result: Data
        do {
            let visibility = try Visibility(grant, in: configuration)
            result = try CorpusWalker.withDatalessMaterializationDisabled {
                try self.result(request, format: format, configuration: configuration, visibility: visibility,
                                fits: fits)
            }
        } catch {
            // An unstable or inaccessible source cannot leave a usable previous cache generation.
            if error as? ReadFailure != .invalidRequest, error as? ReadFailure != .staleCursor,
               error as? ReadFailure != .tooLarge {
                try storage.retire(scope: scope)
            }
            throw error
        }
        if kind == .archive {
            try fenceNotesScopes(configuration, except: scope)
        }
        return PreparedRead(bytes: result, lock: lock)
    }

    package func prepareDesktopScopes(fits: (Data) throws -> Bool) throws -> PreparedRead {
        guard let desktop else { throw ReadFailure.notFound }
        let lock = try storage.acquireLock()
        var configuration = try storage.load() ?? .empty
        configuration.desktop = desktop
        struct Scope: Encodable {
            let scope: UUID
            let kind: GrantInput.Kind
            let name: String?
        }
        let scopes = CorpusWalker.withDatalessMaterializationDisabled {
            configuration.grants.compactMap { grant -> Scope? in
                guard desktop.includes(grant), !grant.input.excluded,
                      let visibility = try? Visibility(grant, in: configuration) else { return nil }
                return Scope(scope: grant.id, kind: grant.input.kind,
                             name: URL(fileURLWithPath: visibility.root.path).lastPathComponent)
            }
        }
        let named = try Wire.encode(scopes)
        if try fits(named) { return PreparedRead(bytes: named, lock: lock) }
        let compact = try Wire.encode(scopes.map { Scope(scope: $0.scope, kind: $0.kind, name: nil) })
        guard try fits(compact) else { throw ReadFailure.tooLarge }
        return PreparedRead(bytes: compact, lock: lock)
    }

    private func result(_ request: ReadRequest, format: ReadFormat, configuration: Configuration,
                        visibility: Visibility, fits: @escaping @Sendable (Data) throws -> Bool) throws -> Data {
        switch request {
        case let .archiveSearch(_, query, tag, date, container, page, chronology, kind):
            return try ArchiveView(visibility, configuration: configuration, fits: fits, storage: storage)
                .search(query: query, tag: tag, date: date, container: container,
                        chronology: chronology, kind: kind, page: page, format: format, storage: storage)
        case let .archiveGet(_, ref, page, cursor):
            return try ArchiveView(visibility, configuration: configuration, fits: fits, storage: storage)
                .get(ref, page: page, cursor: cursor, format: format, storage: storage)
        case let .archiveFindInDoc(_, ref, query, page):
            return try ArchiveView(visibility, configuration: configuration, metadata: false, fits: fits)
                .findInDoc(ref, query: query, page: page, format: format, storage: storage)
        case let .renderPage(_, ref, page, maxPixels):
            return try ArchiveView(visibility, configuration: configuration, metadata: false)
                .render(ref, page: page, maxPixels: maxPixels, format: format, storage: storage)
        case let .archiveStats(_, breakdown, page):
            return try ArchiveView(visibility, configuration: configuration, fits: fits, storage: storage)
                .stats(breakdown: breakdown, page: page, format: format, storage: storage)
        case let .notesSearch(_, query, kind, folder, page, chronology, tag):
            return try NotesView(visibility, configuration: configuration, fits: fits)
                .search(query: query, kind: kind, folder: folder, chronology: chronology, tag: tag,
                        page: page, format: format, storage: storage)
        case let .notesGet(_, ref, cursor):
            return try NotesView(visibility, configuration: configuration, fits: fits)
                .get(ref: ref, cursor: cursor, format: format, storage: storage)
        case let .notesFolders(_, page):
            return try NotesView(visibility, configuration: configuration, fits: fits)
                .folders(page: page, format: format, storage: storage)
        case let .notesStats(_, breakdown, page):
            return try NotesView(visibility, configuration: configuration, fits: fits)
                .stats(breakdown: breakdown, page: page, format: format, storage: storage)
        case let .resolveLink(_, url):
            let link = try LinkResolution.parse(url)
            let resolution: LinkResolution
            switch (link, visibility.grant.input.kind) {
            case let (.readerReveal(root, path, page, _), .archive):
                resolution = try ArchiveView.resolve(root: root, relative: path, page: page,
                                                     visibility: visibility, configuration: configuration, storage: storage)
            case let (.notesOpen(id, block), .notes):
                resolution = try NotesView(visibility, configuration: configuration)
                    .resolve(id: id, block: block, storage: storage)
            default:
                resolution = .wrongScope
            }
            return try PageEncoder(format: format, key: configuration.key, binding: "", fits: fits)
                .single(resolution.fields)
        }
    }

    /// Fence only Notes scopes whose cached excerpts may reference a changed archive scope,
    /// avoiding full-corpus walks across unrelated archive scopes.
    private func fenceNotesScopes(_ configuration: Configuration, except scope: UUID) throws {
        try CorpusWalker.withDatalessMaterializationDisabled {
            for grant in configuration.grants where grant.id != scope && grant.input.kind == .notes && configuration.selects(grant) {
                let notesLock = try storage.acquireScopeLock(grant.id)
                try withExtendedLifetime(notesLock) {
                    try storage.fence(scope: grant.id) { index in
                        if try index.refs().isEmpty { return true }
                        guard !grant.input.excluded, let visibility = try? Visibility(grant, in: configuration),
                              let notes = try? NotesView(visibility, configuration: configuration) else { return false }
                        return try notes.cacheIsCurrent(index)
                    }
                }
            }
        }
    }
}

extension ReadRequest {
    fileprivate var target: (UUID, GrantInput.Kind?) {
        switch self {
        case let .archiveSearch(scope, _, _, _, _, _, _, _),
             let .archiveGet(scope, _, _, _),
             let .archiveFindInDoc(scope, _, _, _),
             let .renderPage(scope, _, _, _),
             let .archiveStats(scope, _, _): (scope, .archive)
        case let .notesSearch(scope, _, _, _, _, _, _),
             let .notesGet(scope, _, _),
             let .notesStats(scope, _, _),
             let .notesFolders(scope, _): (scope, .notes)
        case let .resolveLink(scope, _): (scope, nil)
        }
    }
}

public enum HandoffTarget: String, Sendable {
    case archive, notes

    public var applicationBundleID: String {
        switch self {
        case .archive: "com.archivelabapp.reader"
        case .notes: "com.archivelabapp.notebook"
        }
    }
}

extension ReadService {
    /// Only the owner command invokes the hand-off. Its destination comes from a fresh, scoped read.
    public func handoff(_ target: HandoffTarget, scope: UUID, ref: String, pageIndex: Int? = nil,
                        launch: (URL) throws -> Void) throws {
        let lock = try storage.acquireScopeLock(scope)
        try withExtendedLifetime(lock) {
            guard let configuration = try storage.withLock({ try storage.load() }) else { throw ReadFailure.notFound }
            let kind: GrantInput.Kind = target == .archive ? .archive : .notes
            let visibility = try Visibility(configuration.grant(scope, kind: kind), in: configuration)
            let link: URL
            switch target {
            case .archive:
                let archive = try ArchiveView(visibility, configuration: configuration, metadata: false)
                try archive.fence(storage)
                let occurrence = try archive.record(ref)
                let links = ReaderLinks(configuration)
                if let pageIndex {
                    guard pageIndex >= 0 else { throw ReadFailure.invalidRequest }
                    try archive.checkPage(pageIndex, in: occurrence)
                }
                guard let resolved = links.link(visibility, relative: occurrence.pdf.relative, pageIndex: pageIndex)
                else { throw ReadFailure.unavailable }
                try archive.verify(nil)
                try links.revalidate()
                link = resolved
            case .notes:
                guard pageIndex == nil else { throw ReadFailure.invalidRequest }
                link = try NotesView(visibility, configuration: configuration).openLink(ref, storage: storage)
            }
            try launch(link)
        }
    }
}
