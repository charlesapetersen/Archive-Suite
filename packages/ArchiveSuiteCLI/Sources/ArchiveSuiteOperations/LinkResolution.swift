import ArchiveCore
import Foundation

enum LinkResolution {
    case resolved([String: Any])
    case missing
    case wrongScope

    var fields: [String: Any] {
        switch self {
        case .resolved(var fields):
            fields["status"] = "resolved"
            return fields
        case .missing: return ["status": "missing"]
        case .wrongScope: return ["status": "wrong_scope"]
        }
    }

    static func parse(_ raw: String) throws -> DurableLink {
        guard raw.utf8.count <= Wire.requestLimit else { throw ReadFailure.tooLarge }
        guard let url = URL(string: raw, encodingInvalidCharacters: false),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user == nil, components.password == nil, components.port == nil, components.path.isEmpty,
              let items = components.queryItems, items.allSatisfy({ $0.value != nil }),
              Set(items.map(\.name)).count == items.count,
              let link = DurableLink(url: url) else { throw ReadFailure.invalidRequest }
        let names = Set(items.map(\.name))
        switch link {
        case .readerReveal:
            guard names.isSubset(of: ["root", "rel", "jpeg", "page"]), components.fragment == nil
            else { throw ReadFailure.invalidRequest }
        case let .notesOpen(_, block):
            guard names == ["id"], components.fragment == nil || block != nil else { throw ReadFailure.invalidRequest }
        }
        return link
    }
}
