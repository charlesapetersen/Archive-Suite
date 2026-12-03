#if DEBUG // a test driver, compiled out of Release
import Foundation
import ArchiveCore

/// W49.proc-metadata-unified-apply — what the headless drivers' stand-in gateways answer the one metadata call with:
/// their fixtures still hold one reply per old call (tagging, dating trace, names, item fields), and this composes them
/// into the one reply, so a driver's expectations about what each part becomes still hold. A tagging reply that is not
/// the tag JSON (a refusal, an error body) is returned as it is, so the call fails as that tagging call did.
enum UnifiedMetadataStub {
    static let opening = "You are cataloguing one document"

    /// The request is the one metadata call: its text (a string, or the last part after the page images).
    static func isUnified(_ content: Any?) -> Bool { text(of: content)?.hasPrefix(opening) == true }

    static func text(of content: Any?) -> String? {
        if let s = content as? String { return s }
        return ((content as? [[String: Any]])?.last?["text"]) as? String
    }

    /// The page images the request carries.
    static func imageCount(_ content: Any?) -> Int {
        ((content as? [[String: Any]]) ?? []).filter { $0["image_url"] != nil }.count
    }

    private static func object(_ s: String?) -> [String: Any]? {
        guard let s, let data = s.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func named(_ v: Any?) -> [[String: Any]] {
        if let s = v as? String { return s.isEmpty ? [] : [["name": s, "quote": NSNull()]] }
        return ((v as? [Any]) ?? []).compactMap { item in
            if let s = item as? String { return ["name": s, "quote": NSNull()] }
            return item as? [String: Any]
        }
    }

    private static func valued(_ v: Any?, quote: Any?) -> Any {
        guard let v, !(v is NSNull) else { return NSNull() }
        return ["value": v, "quote": quote ?? NSNull()]
    }

    /// One reply from the old calls' replies (each nil when that call would not have been made or answered).
    static func compose(tagging: String?, trace: String? = nil, names: String? = nil, itemFields: String? = nil,
                        enclosure: [String: Any]? = nil) -> String {
        let tag = object(tagging)
        if let tagging, tag?["subject_tags"] == nil, tag?["year"] == nil { return tagging }
        let t = tag ?? [:]
        let tr = object(trace.map(DateRoute.stripReasoning))
        let n = object(names)
        let f = object(itemFields) ?? [:]
        let q = f["quotes"] as? [String: Any] ?? [:]
        var out: [String: Any] = [:]
        out["kind"] = f["kind"] ?? t["format"] ?? NSNull()
        out["title"] = valued(f["title"], quote: q["title"])
        out["byline"] = named(f["byline"]).enumerated().map { i, b -> [String: Any] in
            var b = b
            if i == 0, b["quote"] == nil || b["quote"] is NSNull { b["quote"] = q["byline"] ?? NSNull() }
            return b
        }
        out["publication"] = valued(f["publication"] ?? t["publication_name"], quote: q["publication"])
        out["publication_date"] = valued(f["publication_date"], quote: q["publication_date"])
        out["sender"] = n.map { named($0["sender"]) } ?? named(t["author_name"])
        out["recipient"] = n.map { named($0["recipient"]) } ?? named(t["recipient_name"])
        out["sending_place"] = n.map { named($0["sending_place"]) } ?? named(t["author_location"])
        out["recipient_place"] = f["recipient_place"].map(named) ?? named(t["recipient_location"])
        out["subject_tags"] = t["subject_tags"] ?? []
        if let tr {
            var d: [String: Any] = [:]
            for k in ["year", "lo", "hi", "date_uncertain"] { d[k] = tr[k] ?? NSNull() }
            let ev = tr["evidence"] as? [String: Any]
            d["source"] = ev?["neighbour"] ?? (ev?["quote"] != nil ? "self" : NSNull())
            d["quote"] = ev?["quote"] ?? ev?["region"] ?? NSNull()
            d["month"] = t["month"].flatMap { GeneratedTags.stringField($0) }.flatMap(GeneratedTags.monthNumber) ?? NSNull()
            d["day"] = t["day"].flatMap { GeneratedTags.stringField($0) }.flatMap(GeneratedTags.dayNumber) ?? NSNull()
            out["date"] = d
        }
        if let enclosure { out["enclosure"] = enclosure }
        let data = (try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
#endif
