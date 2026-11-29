import PDFKit

/// The page layout and optional pair numbering used by Improve OCR hand-offs.
/// Processor separately verifies that the file can be edited.
public enum ImproveOCRPageLayout {
    public struct Pair: Equatable, Sendable {
        public let imageIndex: Int
        public let textIndex: Int
        public let header: PDFPageHeader?

        public var isSearchable: Bool { imageIndex == textIndex }

        public init(imageIndex: Int, textIndex: Int, header: PDFPageHeader?) {
            self.imageIndex = imageIndex
            self.textIndex = textIndex
            self.header = header
        }
    }

    public static func targets(in document: PDFDocument) -> [Pair]? {
        let count = document.pageCount
        guard !document.isEncrypted, !document.isLocked, count > 0 else { return nil }
        let carrier = document.documentRef.flatMap(PDFHeaderCarrier.pages(of:))
        let carried = carrier.flatMap { $0.count == count ? $0 : nil }
        let roles = PDFPageRole.roles(carried: carried ?? [], pageCount: count)
        var headers: [PDFPageHeader?] = []
        for index in 0..<count {
            guard let page = document.page(at: index) else { return nil }
            headers.append(PDFHeaderParser.parse(page).header)
        }

        let classifications: Set<String> = ["Box", "Folder", "Document Start", "Continuation"]
        let suiteLayout = roles.indices.allSatisfy { index in
            switch roles[index] {
            case .image: headers[index] == nil && index + 1 < count && roles[index + 1] == .text
            case .text:
                headers[index]?.rawProvenance != nil
                    && (headers[index]?.classification.map(classifications.contains) ?? true)
            case .searchable: true
            }
        }
        return roles.indices.compactMap { index in
            if suiteLayout {
                if roles[index] == .image { return nil }
                if roles[index] == .text {
                    return Pair(imageIndex: index - 1, textIndex: index, header: headers[index])
                }
            }
            let header = carried?[index].flatMap { PDFHeaderParser.parse($0).header }
            return Pair(imageIndex: index, textIndex: index, header: header)
        }
    }

    /// Explicit hand-offs number separate suite pairs. One suite searchable page also has slot zero.
    public static func numbered(_ pairs: [Pair]) -> [Pair] {
        if pairs.count == 1, pairs[0].header != nil { return pairs }
        return pairs.filter { !$0.isSearchable }
    }
}
