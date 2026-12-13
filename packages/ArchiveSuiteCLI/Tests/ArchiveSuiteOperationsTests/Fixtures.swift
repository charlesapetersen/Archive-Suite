import ArchiveCore
import ArchiveNotesCore
import CoreGraphics
import CoreText
import Darwin
import Foundation
import Testing
@testable import ArchiveSuiteOperations

final class Fixture {
    let dir: URL
    let archive: URL
    let notes: URL
    let cache: URL
    let service: ReadService

    init() throws {
        let parent = URL(fileURLWithPath: "/private/tmp")
        dir = parent.appendingPathComponent("ArchiveSuiteCLI-test-" + UUID().uuidString)
        archive = dir.appendingPathComponent("Archive")
        notes = dir.appendingPathComponent("Research.archivenotes")
        cache = dir.appendingPathComponent("Cache")
        service = ReadService(storage: .init(config: dir.appendingPathComponent("Config"), cache: cache))
        try makeDirectory(archive)
        try makeDirectory(notes.appendingPathComponent("items"))
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    func makeDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func configure(_ grants: [[String: Any]]) throws -> [UUID] {
        try service.replaceConfiguration(JSONSerialization.data(withJSONObject: grants))
        let result = try JSONSerialization.jsonObject(with: service.showConfiguration())
        let entries = try #require(result as? [[String: Any]])
        return try entries.map { try #require(UUID(uuidString: $0["id"] as? String ?? "")) }
    }

    func archiveGrant(mode: String = "legacy", excluded: [String] = []) -> [String: Any] {
        ["kind": "archive", "mode": mode, "path": archive.path, "excludePaths": excluded]
    }

    func notesGrant(excluded: [UUID] = []) -> [String: Any] {
        ["kind": "notes", "path": notes.path, "excludeFolders": excluded.map(\.uuidString)]
    }

    func marker(_ url: URL, kind: RootKind = .reader) throws -> UUID {
        let marker = RootMarker(guid: UUID(), name: "Scratch", kind: kind, createdAt: Date())
        try Wire.encode(marker).write(to: url.appendingPathComponent(RootMarker.filename))
        return marker.guid
    }

    func result(_ request: ReadRequest, format: ReadFormat = .json) throws -> Data {
        var data = Data()
        try service.publish(request, format: format) { data = $0 }
        return data
    }

    func json(_ request: ReadRequest) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: result(request)) as? [String: Any])
    }

    func rows(_ request: ReadRequest) throws -> [[String: Any]] {
        try #require(try json(request)["rows"] as? [[String: Any]])
    }

    func cacheContains(_ value: String) throws -> Bool {
        let files = try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)
        return try files.contains { try Data(contentsOf: $0).range(of: Data(value.utf8)) != nil }
    }

    func writePDF(_ path: String, text: String?, identity: CataloguePDFIdentity? = nil,
                  size: CGSize = .init(width: 200, height: 400), image: CGImage? = nil,
                  searchableHeader: String? = nil, pages: [String?]? = nil,
                  finderTags: [String] = ["Unread", "1914"],
                  userPassword: String? = nil) throws -> URL {
        let url = archive.appendingPathComponent(path)
        var box = CGRect(origin: .zero, size: size)
        let auxiliary: CFDictionary? = userPassword.map {
            [
                kCGPDFContextUserPassword as String: $0,
                kCGPDFContextOwnerPassword as String: $0 + "-owner",
            ] as CFDictionary
        }
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, auxiliary))
        if identity != nil || searchableHeader != nil {
            var packet = Data("""
                <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
                </rdf:RDF></x:xmpmeta>
                """.utf8)
            if let searchableHeader {
                packet = try #require(PDFHeaderCarrier.adding(pages: [searchableHeader], to: packet))
            }
            if let identity { packet = try #require(identity.adding(to: packet)) }
            context.addDocumentMetadata(packet as CFData)
        }
        for text in pages ?? [text] {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1))
            context.fill(box.insetBy(dx: 5, dy: 5))
            if let image { context.draw(image, in: box) }
            if let text {
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                let font = CTFontCreateWithName("Helvetica" as CFString, 8, nil)
                let attributed = NSAttributedString(string: text, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                ])
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: 10, y: 30)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        let tags = try PropertyListSerialization.data(fromPropertyList: finderTags.map { $0 + "\n0" },
                                                       format: .binary, options: 0)
        let code = tags.withUnsafeBytes {
            setxattr(url.path, "com.apple.metadata:_kMDItemUserTags", $0.baseAddress, $0.count, 0, 0)
        }
        #expect(code == 0)
        return url
    }

    func writeCompanion(for pdf: URL, identity: CataloguePDFIdentity, title: String,
                        owner: UUID? = nil, document: UUID = UUID(), fields: [String: Any] = [:]) throws {
        let ownerID = owner ?? identity.fileID
        var logicalDocument: [String: Any] = ["id": document.uuidString, "ownerFileID": ownerID.uuidString]
        if ownerID == identity.fileID {
            let defaults: [String: Any] = [
                "title": ["state": "value", "value": title, "fieldRevision": UUID().uuidString, "origin": "user"],
                "subjects": ["state": "value", "value": ["Letters"], "fieldRevision": UUID().uuidString, "origin": "user"],
            ]
            logicalDocument["fields"] = defaults.merging(fields) { _, new in new }
        }
        let catalogue: [String: Any] = [
            "schema": 1, "fileID": identity.fileID.uuidString, "contentRevision": identity.contentRevision.uuidString,
            "revision": UUID().uuidString, "parents": [], "fileFields": [:],
            "pages": [["id": UUID().uuidString, "physicalIndex": 0, "documentID": document.uuidString, "role": "page"]],
            "documents": [logicalDocument],
        ]
        let companion = pdf.deletingLastPathComponent().appendingPathComponent(pdf.lastPathComponent + CatalogueRecord.companionSuffix)
        try Wire.json(catalogue).write(to: companion)
    }

    func writeNote(_ title: String, body: String, id: UUID = UUID(), kind: String = "note",
                   metadata: String = "") throws -> UUID {
        let entry = NoteStore.itemDir(root: notes, id: id)
        try makeDirectory(entry)
        let markdown = """
            ---
            id: \(id.uuidString.lowercased())
            kind: \(kind)
            title: "\(title)"
            \(metadata)
            ---
            \(body)
            """
        try Data(markdown.utf8).write(to: entry.appendingPathComponent("Note.md"))
        return id
    }

    func graph(folders: [VFolder], membership: [(UUID, UUID)]) throws {
        try OrganizationFile.export(folders: folders, memberships: membership.map {
            Membership(itemId: $0.0, folderId: $0.1, addedAt: Date(timeIntervalSince1970: 0))
        }, assignments: [], to: notes)
    }
}

func sourceState(_ root: URL) throws -> [String: String] {
    let fm = FileManager.default
    let subpaths = try fm.subpathsOfDirectory(atPath: root.path)
    return try Dictionary(uniqueKeysWithValues: (["."] + subpaths).map { path in
        let absolute = path == "." ? root : root.appendingPathComponent(path)
        var info = stat()
        guard lstat(absolute.path, &info) == 0 else { throw ReadFailure.unavailable }
        let mode = info.st_mode & S_IFMT
        let bytes = mode == S_IFREG ? try Data(contentsOf: absolute) : Data()
        let count = listxattr(absolute.path, nil, 0, XATTR_NOFOLLOW)
        guard count >= 0 else { throw ReadFailure.unavailable }
        var names = [CChar](repeating: 0, count: count)
        guard listxattr(absolute.path, &names, count, XATTR_NOFOLLOW) == count else {
            throw ReadFailure.unavailable
        }
        let attributes = try names.split(separator: 0).map { name -> [String] in
            let name = String(decoding: name.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let size = getxattr(absolute.path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard size >= 0 else { throw ReadFailure.unavailable }
            var value = Data(count: size)
            let read = value.withUnsafeMutableBytes {
                getxattr(absolute.path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW)
            }
            guard read == size else { throw ReadFailure.unavailable }
            return [name, Wire.sha(value)]
        }.sorted { $0[0] < $1[0] }
        let fingerprint = Wire.sha(try Wire.encode(FileVersion(info)))
        return (path, fingerprint + Wire.sha(bytes) + Wire.sha(try Wire.encode(attributes)))
    })
}
