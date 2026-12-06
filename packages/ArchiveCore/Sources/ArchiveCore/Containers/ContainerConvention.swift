import Foundation

/// The naming conventions a root uses to read its folder tree. Automatic also supports mixed trees.
public enum ContainerConvention: String, Sendable, CaseIterable, Codable {
    case automatic, unitedStates, ukTNA, french, german, spanish, italian, russian

    public var label: String {
        switch self {
        case .automatic: "Automatic (mixed conventions)"
        case .unitedStates: "US / Stanford"
        case .ukTNA: "UK National Archives"
        case .french: "French"
        case .german: "German"
        case .spanish: "Spanish"
        case .italian: "Italian"
        case .russian: "Russian"
        }
    }
}

/// Route B prefixes are anchored to the whole directory name. Matching a pack first lets its archival identifier
/// win over generic words in a title, such as "Fonds Library records".
enum InternationalContainerNames {
    private struct Rule: Sendable {
        let role: ContainerLevelRole
        let regex: NSRegularExpression
        let fields: @Sendable (String, [String]) -> [ContainerField: String]

        init(_ role: ContainerLevelRole, _ pattern: String,
             _ fields: @escaping @Sendable (String, [String]) -> [ContainerField: String]) {
            self.role = role
            self.regex = ContainerPatterns.regex("^" + pattern + "$")
            self.fields = fields
        }
    }

    private static let identifier = #"[0-9]+[\p{L}]?(?:[-–.][0-9]+[\p{L}]?)*"#
    private static let title = #"(?:\s*[,：:]\s*|\s+[-–—]\s*)(.+)"#

    private static func whole(_ role: ContainerLevelRole, _ prefix: String, _ value: String,
                              _ field: ContainerField) -> Rule {
        Rule(role, "(?:" + prefix + #")\.?\s+"# + value) { name, _ in [field: name] }
    }

    private static func numbered(_ role: ContainerLevelRole, _ prefix: String, id: String = identifier,
                                 canonicalPrefix: String? = nil) -> Rule {
        Rule(role, "(" + prefix + #")\.?\s+("# + id + ")(?:" + title + ")?") { _, parts in
            let prefix = canonicalPrefix ?? parts[1].prefix(1).uppercased() + parts[1].dropFirst().lowercased()
            let value = parts[2]
            let tail = parts[3]
            switch role {
            case .box:
                var fields: [ContainerField: String] = [.container: prefix + " " + value]
                if !tail.isEmpty { fields[.boxTitle] = tail }
                return fields
            case .folder:
                var fields: [ContainerField: String] = [.folder: ContainerPatterns.number(value)]
                if !tail.isEmpty { fields[.folderTitle] = tail }
                return fields
            case .series: return [.series: prefix + " " + value]
            default: return [.collectionNumber: prefix + " " + value]
            }
        }
    }

    private static let shelfmark = #"(?:[\p{L}]+[ .\-]?)?[0-9]+[\p{L}]?(?:[./ -][0-9]+[\p{L}]?)*"#
    // Carton is already handled by the shared legacy rules, including its canonical number.
    private static let packs: [(ContainerConvention, [Rule])] = [
        (.ukTNA, [
            whole(.series, "FO|CAB|PREM", identifier, .series),
            numbered(.box, "Piece"),
            numbered(.folder, "Item"),
        ]),
        (.french, [
            whole(.collection, "Fonds", #".+"#, .collectionTitle),
            whole(.series, "S[ée]rie", #".+"#, .series),
            numbered(.box, "Liasse"),
            numbered(.folder, "Dossier"),
            numbered(.folder, "Cote", id: shelfmark),
        ]),
        (.german, [
            whole(.collection, "Bestand", #".+"#, .collectionTitle),
            numbered(.box, "Band"),
            numbered(.folder, "Akte|Mappe"),
            numbered(.folder, "Signatur", id: shelfmark),
        ]),
        (.spanish, [
            numbered(.box, "Legajo|Caja"),
            numbered(.folder, "Expediente|Carpeta"),
        ]),
        (.italian, [
            whole(.collection, "Fondo", #".+"#, .collectionTitle),
            numbered(.box, "Busta"),
            numbered(.folder, "Fascicolo"),
        ]),
        (.russian, [
            numbered(.collection, "Fond|Фонд", canonicalPrefix: "Fond"),
            numbered(.series, "Opis[’']?|Опись", canonicalPrefix: "Opis"),
            numbered(.folder, "Delo|Дело"),
        ]),
    ]

    static func match(_ name: String, convention: ContainerConvention,
                      role: ContainerLevelRole? = nil) -> (role: ContainerLevelRole, fields: [ContainerField: String])? {
        for (pack, rules) in packs where convention == .automatic || convention == pack {
            for rule in rules where role == nil || rule.role == role {
                if let parts = ContainerPatterns.match(rule.regex, name) {
                    return (rule.role, rule.fields(name, parts))
                }
            }
        }
        return nil
    }
}
