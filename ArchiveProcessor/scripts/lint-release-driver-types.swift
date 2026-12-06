import Foundation
import SwiftParser
import SwiftSyntax

// Recurse through conditional compilation at file scope, but never through a
// type or function body. SwiftParser handles comments, literals and modifiers.
func topLevelTypeNames(in statements: CodeBlockItemListSyntax) -> [String] {
    statements.flatMap { statement -> [String] in
        switch statement.item {
        case .decl(let declaration):
            if let conditional = declaration.as(IfConfigDeclSyntax.self) {
                return conditional.clauses.flatMap { clause -> [String] in
                    guard let body = clause.elements?.as(CodeBlockItemListSyntax.self) else { return [] }
                    return topLevelTypeNames(in: body)
                }
            }
            if let node = declaration.as(EnumDeclSyntax.self) { return [node.name.text] }
            if let node = declaration.as(StructDeclSyntax.self) { return [node.name.text] }
            if let node = declaration.as(ClassDeclSyntax.self),
               node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.final) }) {
                return [node.name.text]
            }
            return []
        default:
            return []
        }
    }
}

func lint(root: URL, manifest: URL) throws -> Bool {
    let rows = try String(contentsOf: manifest, encoding: .utf8).split(whereSeparator: \.isNewline)
    var allowedTypes: [String: [String]] = [:]
    for row in rows {
        let trimmed = row.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
        let columns = row.split(separator: "\t", omittingEmptySubsequences: false)
        guard columns.count == 2, !columns[0].isEmpty, !columns[1].isEmpty,
              allowedTypes[String(columns[0])] == nil else {
            print("✗ malformed or duplicate driver allowlist row: \(row)")
            return false
        }
        allowedTypes[String(columns[0])] = columns[1] == "-" ? []
            : columns[1].split(whereSeparator: \.isWhitespace).map(String.init)
    }

    let sourcePath = "macOS/Sources/ArchiveProcessor"
    let directory = root.appendingPathComponent(sourcePath)
    let suffixes = ["TestDriver", "ProofDriver", "Contract", "Tests", "Test", "Fixture", "Probe", "LiveDriver"]
    let paths = try FileManager.default.subpathsOfDirectory(atPath: directory.path)
    var checked = 0
    var failed = 0
    for path in paths.sorted() where path.hasSuffix(".swift") {
        let relative = "\(sourcePath)/\(path)"
        let source = try String(contentsOf: directory.appendingPathComponent(path), encoding: .utf8)
        let lines = source.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let basename = String(path.dropLast(".swift".count))
        guard allowedTypes[relative] != nil || suffixes.contains(where: basename.hasSuffix)
                || lines.first?.hasPrefix("#if DEBUG") == true else { continue }
        checked += 1

        let tree = Parser.parse(source: source)
        guard lines.first?.components(separatedBy: "//").first?.trimmingCharacters(in: .whitespaces) == "#if DEBUG",
              lines.last?.components(separatedBy: "//").first?.trimmingCharacters(in: .whitespaces) == "#endif",
              !tree.hasError, tree.statements.count == 1,
              let guardBlock = tree.statements.first?.item.as(IfConfigDeclSyntax.self),
              guardBlock.clauses.count == 1,
              guardBlock.clauses.first?.condition?.trimmedDescription == "DEBUG" else {
            print("✗ \(relative): expected one unbroken #if DEBUG block with no outer #else or #elseif")
            failed += 1
            continue
        }
        guard let pinned = allowedTypes[relative] else {
            print("✗ \(relative): new inline app-target test-only file; write tests in ArchiveProcessorTests")
            failed += 1
            continue
        }
        var remaining = pinned
        let additions = topLevelTypeNames(in: tree.statements).filter { name in
            guard let index = remaining.firstIndex(of: name) else { return true }
            remaining.remove(at: index)
            return false
        }
        if !additions.isEmpty {
            print("✗ \(relative): new top-level test types: \(additions.joined(separator: ", ")); write tests in ArchiveProcessorTests")
            failed += 1
        }
    }
    guard checked > 0 else {
        print("✗ found no Processor test-only files")
        return false
    }
    if failed == 0 { print("✓ all \(checked) Processor test-only files are Debug-only and match the allowlist") }
    return failed == 0
}

do {
    let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let manifest = URL(fileURLWithPath: CommandLine.arguments[2])
    exit(try lint(root: root, manifest: manifest) ? 0 : 1)
} catch {
    print("✗ release-driver lint: \(error.localizedDescription)")
    exit(2)
}
