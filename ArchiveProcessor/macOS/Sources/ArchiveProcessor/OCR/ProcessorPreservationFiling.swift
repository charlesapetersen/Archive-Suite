import ArchiveCore
import Darwin
import Foundation

/// Frozen source proof and page mapping. The original stays recoverable until this filing succeeds.
struct ProcessorPreservationFiling: Codable, Sendable {
    struct Intake: Codable, Sendable {
        let url: URL
        private let resolvedInput: URL?
        let source: PreservationCopy.Source

        init(url: URL, resolveSelectedLink: Bool = false) throws {
            guard let format = PreservationCopy.Format(extension: url.pathExtension) else {
                throw PreservationCopy.Failure.unverified
            }
            self.url = url
            resolvedInput = resolveSelectedLink ? url.resolvingSymlinksInPath() : nil
            let fingerprint = try Self.withInput(resolvedInput ?? url) { try PreservationCopy.Fingerprint(reading: $0) }
            guard fingerprint.byteCount > 0 else { throw PreservationCopy.Failure.unverified }
            source = .init(name: url.lastPathComponent, format: format, fingerprint: fingerprint)
        }

        init(capturedJPEG url: URL, fingerprint: PreservationCopy.Fingerprint) {
            self.url = url
            resolvedInput = nil
            source = .init(name: url.lastPathComponent, format: .jpeg, fingerprint: fingerprint)
        }

        func read<T>(_ operation: (Int32) throws -> T) throws -> T {
            if let resolvedInput, url.resolvingSymlinksInPath() != resolvedInput {
                throw PreservationCopy.Failure.unverified
            }
            return try Self.withInput(resolvedInput ?? url, operation)
        }

        static func withInput<T>(_ url: URL, _ operation: (Int32) throws -> T) throws -> T {
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { throw ProcessorPreservationFiling.ioError() }
            defer { close(fd) }
            var before = stat(), after = stat()
            guard fstat(fd, &before) == 0, before.st_mode & S_IFMT == S_IFREG else {
                throw PreservationCopy.Failure.unverified
            }
            let value = try operation(fd)
            guard fstat(fd, &after) == 0, before.st_size == after.st_size,
                  before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
                  before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
                throw PreservationCopy.Failure.unverified
            }
            return value
        }
    }

    struct LogicalPage {
        let source: Intake
        let originalPageIndex: Int
        let facingPage: PreservationCopy.FacingPage?

        init(source: Intake, originalPageIndex: Int, facingPage: PreservationCopy.FacingPage? = nil) {
            self.source = source
            self.originalPageIndex = originalPageIndex
            self.facingPage = facingPage
        }
    }

    let sources: [Intake]
    let manifest: PreservationCopy.Manifest

    init(fileID: UUID, pages: [ProcessorCatalogueRecord.SourcePage], inputs: [LogicalPage]) throws {
        guard pages.count == inputs.count else { throw PreservationCopy.Failure.unverified }
        var unique: [Intake] = []
        var indices: [URL: Int] = [:]
        let mappings = zip(pages, inputs).map { page, input in
            let index = indices[input.source.url] ?? unique.count
            if index == unique.count {
                unique.append(input.source)
                indices[input.source.url] = index
            }
            return PreservationCopy.Page(id: page.id, sourceIndex: index, originalPageIndex: input.originalPageIndex,
                                         facingPage: input.facingPage)
        }
        sources = unique
        manifest = .init(fileID: fileID, sources: sources.map(\.source), pages: mappings)
    }

    private init(sources: [Intake], manifest: PreservationCopy.Manifest) {
        self.sources = sources
        self.manifest = manifest
    }

    /// Freeze names from the assigned reading PDF before the pair is journaled.
    func named(for pdf: URL) -> Self {
        let stem = pdf.deletingPathExtension().lastPathComponent
        let visibleStem = stem.hasPrefix(".") ? "Original " + stem : stem
        var firstPages: [Int: Int] = [:]
        for (page, mapping) in manifest.pages.enumerated() where firstPages[mapping.sourceIndex] == nil {
            firstPages[mapping.sourceIndex] = page + 1
        }
        let names = sources.enumerated().map { index, input in
            let pageSuffix = sources.count > 1 ? " - page \(firstPages[index] ?? index + 1)" : ""
            let suffix = pageSuffix + "." + (input.source.name as NSString).pathExtension
            // Leave room for the suffix, including on volumes that decompose Unicode.
            var budget = Int(NAME_MAX) - suffix.utf8.count
            let prefix = visibleStem.prefix { character in
                budget -= String(character).decomposedStringWithCanonicalMapping.utf8.count
                return budget >= 0
            }
            return (prefix.isEmpty ? "Original" : String(prefix)) + suffix
        }
        return Self(sources: sources, manifest: .init(fileID: manifest.fileID, sources: manifest.sources,
                                                     pages: manifest.pages, storedNames: names))
    }

    /// Borrows the pinned destination parent under the existing catalogue lock.
    func file(in parent: Int32, record: CatalogueRecord) throws {
        guard sources.map(\.source) == manifest.sources else { throw PreservationCopy.Failure.unverified }
        try PreservationFiler.file(manifest, in: parent, record: record) { index, output in
            try sources[index].read { input in
                guard fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
                    throw Self.ioError()
                }
            }
        }
    }

    private static func ioError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
