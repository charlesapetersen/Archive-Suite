/// Inline Markdown formatting that is ignored by text search and passage matching.
public enum MarkdownSearchText {
    private static let strippingLiterals = ["<u>", "</u>", "<mark>", "</mark>"]

    /// Whether `chars` hold an underline or highlight tag at `i`, for search and passage matching.
    public static func tagLength(in chars: [Character], at i: Int) -> Int? {
        guard chars.indices.contains(i), chars[i] == "<" else { return nil }
        for tag in strippingLiterals {
            let end = i + tag.count
            if end <= chars.count, String(chars[i..<end]).lowercased() == tag { return tag.count }
        }
        return nil
    }

    /// `markdown` with the tags removed, for the search index. A `\`-escaped tag is typed text and stays.
    public static func strippingTags(_ markdown: String) -> String {
        guard markdown.contains("<") else { return markdown }
        let chars = Array(markdown)
        var out = ""
        out.reserveCapacity(chars.count)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 1 < chars.count {
                out.append(chars[i]); out.append(chars[i + 1]); i += 2
            } else if let length = tagLength(in: chars, at: i) {
                i += length
            } else {
                out.append(chars[i]); i += 1
            }
        }
        return out
    }
}
