import ArchiveCore
import Foundation

/// Container controls are read through the same scoped descriptor lookup as PDFs.
final class Containers {
    private struct Schema: Decodable { let schemaVersion: Int }
    private enum Control {
        case missing
        case invalid
        case data(Data)

        var digest: String {
            switch self {
            case .missing: "missing"
            case .invalid: "invalid"
            case .data(let data): Wire.sha(data)
            }
        }
    }

    private let visibility: Visibility
    private let main: String
    private let visiblePDFs: Set<Data>
    private var sources: [String: Control] = [:]
    private var contexts: [String: ([ContainerScope], ContainerNames?)] = [:]

    init(_ archive: ArchiveView) {
        visibility = archive.visibility
        visiblePDFs = Set(archive.occurrences.map { Data($0.pdf.relative.utf8) })
        // The CLI reads the archive exactly as the caller presented it. Adoption is responsible for
        // any legacy source-tree mapping before a derived archive reaches this path.
        main = ""
    }

    func shown(_ relative: String) -> [String: String] {
        var parts = relative.components(separatedBy: "/")
        if !main.isEmpty {
            guard parts.first == main else { return [:] }
            parts.removeFirst()
        }
        guard let name = parts.popLast() else { return [:] }
        let (scopes, names) = context(parts)
        let resolved = ContainerResolver.resolve(fileName: name, scopes: scopes,
                                                  fileFields: ContainerPatterns.fields(ofFileName: name))
        return Dictionary(uniqueKeysWithValues: ContainerDisplay.values(resolved, names: names).map {
            ($0.key.rawValue, $0.value.text)
        })
    }

    private func context(_ path: [String]) -> ([ContainerScope], ContainerNames?) {
        let key = path.joined(separator: "/")
        if let cached = contexts[key] { return cached }
        let prefixes = (0...path.count).map { depth in ([main].filter { !$0.isEmpty } + path.prefix(depth)) }
        let files: [ContainerFile?] = prefixes.map { prefix in
            let (document, _): (ContainerFile?, Bool) = decode(prefix, ContainerFile.fileName,
                                                              version: ContainerFile.schemaVersion)
            guard var document else { return nil }
            document.runs = document.runs.filter { run in
                !run.start.contains("/") && !run.start.contains("\0")
                    && visiblePDFs.contains(Data((prefix + [run.start]).joined(separator: "/").utf8))
            }
            return document
        }
        var map: (Int, ContainerLevelMap)?
        for depth in prefixes.indices.reversed() {
            let (value, present): (ContainerLevelMap?, Bool) = decode(prefixes[depth], ContainerLevelMap.fileName,
                                                                      version: ContainerLevelMap.schemaVersion)
            if let value { map = (depth, value) }
            if present { break }
        }
        var names: ContainerNames?
        for depth in prefixes.indices.reversed() {
            let (value, present): (ContainerNames?, Bool) = decode(prefixes[depth], ContainerNames.fileName,
                                                                  version: ContainerNames.schemaVersion)
            names = value
            if present { break }
        }
        let scopes: [ContainerScope]
        if let (depth, map) = map {
            scopes = map.scopes(for: Array(path[depth...]), files: Array(files[depth...]))
                + files[..<depth].reversed().map { ContainerScope(file: $0) }
        } else {
            scopes = files.reversed().map { ContainerScope(file: $0) }
        }
        contexts[key] = (scopes, names)
        return (scopes, names)
    }

    private func decode<D: Decodable>(_ path: [String], _ name: String, version: Int) -> (D?, Bool) {
        let relative = (path + [ContainerFile.folderName, name]).joined(separator: "/")
        let source = sources[relative] ?? read(relative)
        sources[relative] = source
        switch source {
        case .missing: return (nil, false)
        case .invalid: return (nil, true)
        case .data(let data):
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let schema = try? decoder.decode(Schema.self, from: data), (1...version).contains(schema.schemaVersion)
            else { return (nil, true) }
            return (try? decoder.decode(D.self, from: data), true)
        }
    }

    private func read(_ relative: String) -> Control {
        do {
            guard let bytes = try visibility.optionalData(relative, limit: ContainerFile.maxFileBytes)
            else { return .missing }
            return .data(bytes)
        } catch { return .invalid }
    }

    func revision() throws -> String {
        let stamps = sources.keys.sorted().map { relative in [relative, sources[relative]!.digest] }
        return Wire.sha(try Wire.encode(stamps))
    }

    func revalidate() throws {
        guard sources.allSatisfy({ relative, old in old.digest == read(relative).digest }) else {
            throw ReadFailure.unavailable
        }
    }
}
