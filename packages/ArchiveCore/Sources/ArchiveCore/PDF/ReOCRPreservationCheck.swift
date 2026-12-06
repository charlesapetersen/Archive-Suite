import CoreGraphics
import Foundation

// MARK: - Improve OCR: proving a candidate kept the original (W44.reocr-processor)

/// Checks a re-read candidate against the file it replaces, independently of whatever wrote it
/// (`SPEC/improve-ocr.md` §5). A candidate passes only when:
///
/// 1. an incremental candidate holds the entire original byte for byte as its prefix;
/// 2. both open, neither is encrypted, and they have the same number of pages;
/// 3. every page not being replaced has the same **active** object graph as before, read through Quartz with every
///    indirect reference resolved: the same dictionaries, arrays, names, numbers and strings, and every stream's
///    stored bytes and dictionary, with the page-tree link `/Parent` the only key left out. A later revision that
///    overrides an original object therefore fails even though the prefix is intact. Stream bytes are read from
///    each file as stored (`RawPDF`), so a recompressed image fails and nothing is decoded; a stream that cannot
///    be read that way is compared as Quartz decodes it;
/// 4. the same pages report the same boxes and rotation and render to the same pixels;
/// 5. the catalog is unchanged apart from its `/Pages` link, and the document information dictionary is unchanged
///    apart from `/Producer` naming the editor.
///
/// The pages being replaced are checked by the caller against the new text. Empty `problems` means the candidate
/// may go to review; any problem stops publication.
public enum ReOCRPreservationCheck {
    public static func problems(original: Data, candidate: Data, replacing: Set<Int>, editingLayers: Set<Int> = [],
                         requiresOriginalPrefix: Bool = true, catalogueMetadata: Data? = nil) -> [String] {
        var out: [String] = []
        if requiresOriginalPrefix && (candidate.count <= original.count || candidate.prefix(original.count) != original) {
            return ["the candidate does not begin with the original file byte for byte"]
        }
        guard let oldDoc = document(original), let newDoc = document(candidate) else {
            return ["the original or the candidate does not open as a PDF"]
        }
        defer { withExtendedLifetime((oldDoc, newDoc)) {} }
        if oldDoc.isEncrypted || newDoc.isEncrypted { return ["an encrypted PDF cannot be checked"] }
        guard oldDoc.numberOfPages == newDoc.numberOfPages else {
            return ["the page count changed from \(oldDoc.numberOfPages) to \(newDoc.numberOfPages)"]
        }
        // Each file's objects as stored, walked beside Quartz's to compare stream bytes without decoding them.
        let raw = RawPDF(original).flatMap { a in RawPDF(candidate).map { (a: a, b: $0) } }
        let rawTrailers = raw.map { (a: $0.a.trailer, b: $0.b.trailer) }
        func rawPair(_ key: String) -> GraphCompare.RawPair? {
            guard let a = rawTrailers?.a[key], let b = rawTrailers?.b[key] else { return nil }
            return (a, b)
        }
        let rawPages = raw.flatMap { r -> ([RawPDF.Value], [RawPDF.Value])? in
            guard let a = r.a.pages(limit: oldDoc.numberOfPages), let b = r.b.pages(limit: newDoc.numberOfPages),
                  a.count == oldDoc.numberOfPages, b.count == newDoc.numberOfPages else { return nil }
            return (a, b)
        }
        // An outline, link or annotation can lead back to an edited page. Give the same narrow exception there,
        // and only for the exact corresponding page dictionaries.
        let layerPages = editingLayers.compactMap { i -> [Int]? in
            guard let old = oldDoc.page(at: i + 1)?.dictionary, let new = newDoc.page(at: i + 1)?.dictionary else { return nil }
            return [unsafeBitCast(old, to: Int.self), unsafeBitCast(new, to: Int.self)]
        }
        let layerDictionaries = Set(layerPages)
        // Improve OCR may change the page tree. Preparing a catalogue derivative instead allows only
        // the verified XMP packet to change, and compares the complete active page tree.
        if let ca = oldDoc.catalog, let cb = newDoc.catalog {
            var compare = GraphCompare(layerPages: layerDictionaries, compareParentLinks: catalogueMetadata != nil,
                                       raw: raw)
            let skipped: Set<String> = catalogueMetadata == nil ? ["Pages"] : ["Metadata"]
            if let diff = compare.dictionaries(ca, cb, path: "catalog", skip: skipped, raw: rawPair("Root")) {
                out.append(diff)
            }
            if let catalogueMetadata, metadata(of: newDoc) != catalogueMetadata {
                out.append("catalog/Metadata: the intended XMP did not read back exactly")
            }
        } else {
            out.append("the catalog cannot be read")
        }
        // The document information dictionary (title, author, dates) is not the revision's to change either, with one
        // measured exception: PDFium's page import sets `/Producer` to "PDFium" whenever it adds a page (2026-11-12,
        // pdfium-lib 8046d), as an editor that saves a file does. That value, and only it, is allowed.
        switch (oldDoc.info, newDoc.info) {
        case (nil, nil): break
        case let (ia?, ib?):
            var compare = GraphCompare(layerPages: layerDictionaries, compareParentLinks: catalogueMetadata != nil,
                                       raw: raw)
            let skipped: Set<String> = catalogueMetadata == nil ? ["Producer"] : []
            if let diff = compare.dictionaries(ia, ib, path: "document information", skip: skipped,
                                               raw: rawPair("Info")) {
                out.append(diff)
            }
            let pa = Self.text(ia, "Producer"), pb = Self.text(ib, "Producer")
            if pa != pb && pb != Data(Self.editorProducer.utf8) {
                out.append("document information/Producer: changed to something other than \(Self.editorProducer)")
            }
        default: out.append("the document information dictionary was added or removed")
        }
        let count = oldDoc.numberOfPages
        if let bad = replacing.first(where: { $0 < 0 || $0 >= count }) {
            return ["page \(bad + 1) to replace is not in the file"]
        }
        for i in 0..<count where !replacing.contains(i) {
            guard let a = oldDoc.page(at: i + 1), let b = newDoc.page(at: i + 1),
                  let da = a.dictionary, let db = b.dictionary else {
                out.append("page \(i + 1) cannot be read")
                continue
            }
            var compare = GraphCompare(layerPages: layerDictionaries, raw: raw)
            let rawPage = rawPages.map { (a: $0.0[i], b: $0.1[i]) }
            if let diff = compare.dictionaries(da, db, path: "page \(i + 1)", raw: rawPage) {
                out.append(diff)
                continue
            }
            // `/Parent` is left out above, so what the page inherits through it is compared here: the nearest
            // ancestor's value for each inheritable key the page itself lacks.
            if let diff = compare.inherited(da, db, path: "page \(i + 1)", raw: rawPage) {
                out.append(diff)
                continue
            }
            if editingLayers.contains(i),
               let diff = compare.layerResources(da, db, path: "page \(i + 1)", raw: rawPage) {
                out.append(diff)
            }
            for box in [CGPDFBox.mediaBox, .cropBox, .bleedBox, .trimBox, .artBox]
            where !sameRect(a.getBoxRect(box), b.getBoxRect(box)) {
                out.append("page \(i + 1): its \(box) changed")
            }
            if a.rotationAngle != b.rotationAngle { out.append("page \(i + 1): its rotation changed") }
            if editingLayers.contains(i) {
                let boxes: [CGPDFBox] = a.getBoxRect(.cropBox) == a.getBoxRect(.mediaBox) ? [.cropBox] : [.cropBox, .mediaBox]
                for box in boxes {
                    if let before = render(a, box: box), before == render(b, box: box) { continue }
                    out.append("page \(i + 1): its \(box) could not be verified to render identically")
                }
            } else if catalogueMetadata != nil {
                if let before = render(a), before == render(b) { continue }
                out.append("page \(i + 1): it could not be verified to render identically")
            } else if render(a) != render(b) {
                out.append("page \(i + 1): it renders differently")
            }
        }
        return out
    }

    /// Whether `got` is the page `want`, moved: the same graph apart from the page-tree link, the same effective
    /// inheritable attributes wherever they are held, the same boxes, rotation and pixels. For a replaced page, which
    /// comes from another document; nil when it is the same.
    public static func samePage(_ want: CGPDFPage, _ got: CGPDFPage, path: String) -> String? {
        guard let da = want.dictionary, let db = got.dictionary else { return "\(path): cannot be read" }
        var compare = GraphCompare()
        if let diff = compare.dictionaries(da, db, path: path, skip: Set(GraphCompare.inheritable)) { return diff }
        if let diff = compare.effective(da, db, path: path) { return diff }
        for box in [CGPDFBox.mediaBox, .cropBox, .bleedBox, .trimBox, .artBox]
        where !sameRect(want.getBoxRect(box), got.getBoxRect(box)) {
            return "\(path): its \(box) differs"
        }
        if want.rotationAngle != got.rotationAngle { return "\(path): its rotation differs" }
        if render(want) != render(got) { return "\(path): it renders differently" }
        return nil
    }

    /// Compare the full graph and the original annotation prefixes. The caller verifies new annotations
    /// and, when requested, the first outline added to a document without one.
    public static func appendedNoteLinkProblems(original: CGPDFDocument, candidate: CGPDFDocument,
                                         additions: [Int: Int], addsOutline: Bool = false) -> String? {
        let count = original.numberOfPages
        guard count == candidate.numberOfPages, let before = original.catalog, let after = candidate.catalog else {
            return "the page count or catalog changed"
        }
        var correspondence: [CGPDFDictionaryRef: CGPDFDictionaryRef] = [:]
        var edited = Set<[Int]>()
        for index in 0..<count {
            guard let old = original.page(at: index + 1)?.dictionary,
                  let new = candidate.page(at: index + 1)?.dictionary else { return "a page could not be checked" }
            correspondence[old] = new
            if additions[index] != nil { edited.insert([unsafeBitCast(old, to: Int.self), unsafeBitCast(new, to: Int.self)]) }
        }
        var graph = GraphCompare(compareParentLinks: true, annotationPages: edited, correspondingPages: correspondence)
        if addsOutline && (CGPDFDictionaryGetObject(before, "Outlines", nil)
            || !CGPDFDictionaryGetDictionary(after, "Outlines", nil)) {
            return "the new outline did not read back"
        }
        if let problem = graph.dictionaries(before, after, path: "catalog", skip: addsOutline ? ["Outlines"] : []) {
            return problem
        }
        switch (original.info, candidate.info) {
        case (nil, nil): break
        case let (old?, new?):
            if let problem = graph.dictionaries(old, new, path: "document information") { return problem }
        default: return "document information was added or removed"
        }
        for (index, addition) in additions {
            guard let old = original.page(at: index + 1)?.dictionary, let new = correspondence[old] else {
                return "an annotated page was lost"
            }
            var oldArray: CGPDFArrayRef?, newArray: CGPDFArrayRef?
            if CGPDFDictionaryGetObject(old, "Annots", nil),
               !CGPDFDictionaryGetArray(old, "Annots", &oldArray) { return "the original annotations could not be checked" }
            guard CGPDFDictionaryGetArray(new, "Annots", &newArray), let newArray,
                  CGPDFArrayGetCount(newArray) == (oldArray.map(CGPDFArrayGetCount) ?? 0) + addition else {
                return "the annotation count did not read back"
            }
            if let oldArray {
                for i in 0..<CGPDFArrayGetCount(oldArray) {
                    var a: CGPDFObjectRef?, b: CGPDFObjectRef?
                    guard CGPDFArrayGetObject(oldArray, i, &a), CGPDFArrayGetObject(newArray, i, &b), let a, let b else {
                        return "an original annotation could not be checked"
                    }
                    if let problem = graph.objects(a, b, path: "page \(index + 1)/Annots[\(i)]", depth: 0) { return problem }
                }
            }
        }
        return nil
    }

    /// Whether two reals Quartz read are the same written number. Quartz reads one number to different doubles
    /// depending on the byte after it: `636.05]` and `636.05 ]` differ in the last bits, and qpdf writes arrays with
    /// spaces, so an unchanged box in a real archive PDF read as changed (W49.storage-pilot: 15 of 55). Values that
    /// agree to one part in 10^9 are that number; any edit a writer makes changes far more, and pixels are still compared.
    public static func sameReal(_ x: CGFloat, _ y: CGFloat) -> Bool {
        guard x.isFinite, y.isFinite else { return x == y }   // an infinite bound would accept any number
        return x == y || abs(x - y) <= 1e-9 * max(1, abs(x), abs(y))
    }

    public static func sameRect(_ a: CGRect, _ b: CGRect) -> Bool {
        sameReal(a.origin.x, b.origin.x) && sameReal(a.origin.y, b.origin.y)
            && sameReal(a.width, b.width) && sameReal(a.height, b.height)
    }

    /// The one value a revision may give the information dictionary's `/Producer` (see `problems`).
    static let editorProducer = "PDFium"

    public static func metadata(of document: CGPDFDocument, requireKnownStreamKeys: Bool = false) -> Data? {
        var stream: CGPDFStreamRef?
        guard let catalog = document.catalog,
              CGPDFDictionaryGetStream(catalog, "Metadata", &stream), let stream else { return nil }
        if requireKnownStreamKeys {
            guard let dictionary = CGPDFStreamGetDictionary(stream),
                  GraphCompare().keys(dictionary).isSubset(of: ["Type", "Subtype", "Length", "Filter", "DecodeParms"])
            else { return nil }
        }
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &format), format == .raw else { return nil }
        return data as Data
    }

    private static func text(_ d: CGPDFDictionaryRef, _ key: String) -> Data? {
        var s: CGPDFStringRef?
        guard CGPDFDictionaryGetString(d, key, &s), let s, let p = CGPDFStringGetBytePtr(s) else { return nil }
        return Data(bytes: p, count: CGPDFStringGetLength(s))
    }

    public static func document(_ data: Data) -> CGPDFDocument? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGPDFDocument(provider)
    }

    /// The page drawn into an RGBA bitmap at up to 600 px on its long side; nil when it cannot be drawn.
    public static func render(_ page: CGPDFPage) -> Data? { render(page, box: .cropBox) }

    public static func render(_ page: CGPDFPage, box: CGPDFBox) -> Data? {
        let rect = page.getBoxRect(box)
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else { return nil }
        let size = page.rotationAngle % 180 == 0 ? rect.size : CGSize(width: rect.height, height: rect.width)
        let scale = min(1, 600 / max(size.width, size.height))
        let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.concatenate(page.getDrawingTransform(box, rect: CGRect(origin: .zero, size: size), rotate: 0,
                                                 preserveAspectRatio: true))
        ctx.drawPDFPage(page)
        guard let bytes = ctx.data else { return nil }
        return Data(bytes: bytes, count: w * h * 4)
    }

    /// A walk over two object graphs at once. Pairs already being compared are taken as equal, which ends a cycle
    /// (an annotation's `/P` back to its page); a graph deeper than `maxDepth` is a problem, not a pass. `/Parent` is
    /// left out at every depth: it leads into the page tree, which is the one thing allowed to change, and every kept
    /// page is compared on its own (a destination or outline entry that names a page reaches it through here too).
    ///
    /// With `raw`, each file's stored objects are walked beside Quartz's, a `RawPair` for each pair of objects, so a
    /// stream's stored bytes can be compared. A raw side is followed only while it agrees with Quartz: the same kind
    /// of object and the same keys; for a stream also the same integer and name values (`/Length`, `/Filter`,
    /// `/Width` …), and where Quartz returns the stored bytes itself (no filter, JPEG, JPEG 2000) the same bytes.
    /// Where it does not, the walk goes on without it and that stream is compared as Quartz decodes it.
    struct GraphCompare {
        typealias RawPair = (a: RawPDF.Value, b: RawPDF.Value)
        static let maxDepth = 64
        static let pageTreeLink: Set<String> = ["Parent"]
        let layerPages: Set<[Int]>
        let compareParentLinks: Bool
        let annotationPages: Set<[Int]>
        let correspondingPages: [CGPDFDictionaryRef: CGPDFDictionaryRef]
        let raw: (a: RawPDF, b: RawPDF)?
        private var seen = Set<[Int]>()

        init(layerPages: Set<[Int]> = [], compareParentLinks: Bool = false, annotationPages: Set<[Int]> = [],
             correspondingPages: [CGPDFDictionaryRef: CGPDFDictionaryRef] = [:], raw: (a: RawPDF, b: RawPDF)? = nil) {
            self.layerPages = layerPages
            self.compareParentLinks = compareParentLinks
            self.annotationPages = annotationPages
            self.correspondingPages = correspondingPages
            self.raw = raw
        }

        /// Both sides with references followed, or nil.
        private func resolved(_ pair: RawPair?) -> RawPair? {
            guard let pair, let raw, let a = raw.a.resolve(pair.a), let b = raw.b.resolve(pair.b) else { return nil }
            return (a, b)
        }

        /// A raw dictionary, or a raw stream's dictionary when `stream` (Quartz's kind must match).
        private static func rawDictionary(_ value: RawPDF.Value, stream: Bool = false) -> [String: RawPDF.Value]? {
            switch value {
            case .dict(let d) where !stream: return d
            case .stream(_, let d) where stream: return d
            default: return nil
            }
        }

        /// Both raw dictionaries, when they hold exactly the keys Quartz reads in `a` and `b`.
        private func rawDictionaries(_ pair: RawPair?, _ a: CGPDFDictionaryRef, _ b: CGPDFDictionaryRef,
                                     stream: Bool = false) -> (a: [String: RawPDF.Value], b: [String: RawPDF.Value])? {
            guard let r = resolved(pair), let ra = Self.rawDictionary(r.a, stream: stream),
                  let rb = Self.rawDictionary(r.b, stream: stream),
                  Set(ra.keys) == keys(a), Set(rb.keys) == keys(b) else { return nil }
            return (ra, rb)
        }

        /// Whether a raw stream dictionary reads as Quartz's does: every integer, name, array and dictionary in it
        /// the same, followed to a few levels (a stream it names only has to be a stream).
        private static func scalarsAgree(_ raw: [String: RawPDF.Value], _ d: CGPDFDictionaryRef, in side: RawPDF) -> Bool {
            raw.allSatisfy { key, value in
                var q: CGPDFObjectRef?
                return CGPDFDictionaryGetObject(d, key, &q) && q.map { agrees(value, $0, in: side, depth: 0) } == true
            }
        }

        private static func agrees(_ raw: RawPDF.Value, _ q: CGPDFObjectRef, in side: RawPDF, depth: Int) -> Bool {
            guard depth < 8, let value = side.resolve(raw) else { return false }
            switch (CGPDFObjectGetType(q), value) {
            case (.integer, .int(let i)):
                var x: CGPDFInteger = 0
                return CGPDFObjectGetValue(q, .integer, &x) && x == i
            case (.name, .name(let n)):
                var x: UnsafePointer<CChar>?
                return CGPDFObjectGetValue(q, .name, &x) && x.map { String(cString: $0) == n } == true
            case (.array, .array(let items)):
                var x: CGPDFArrayRef?
                guard CGPDFObjectGetValue(q, .array, &x), let x, CGPDFArrayGetCount(x) == items.count else { return false }
                return items.indices.allSatisfy { i in
                    var e: CGPDFObjectRef?
                    return CGPDFArrayGetObject(x, i, &e) && e.map { agrees(items[i], $0, in: side, depth: depth + 1) } == true
                }
            case (.dictionary, .dict(let entries)):
                var x: CGPDFDictionaryRef?
                guard CGPDFObjectGetValue(q, .dictionary, &x), let x, entries.count == GraphCompare().keys(x).count else {
                    return false
                }
                return entries.allSatisfy { key, item in
                    var e: CGPDFObjectRef?
                    return CGPDFDictionaryGetObject(x, key, &e) && e.map { agrees(item, $0, in: side, depth: depth + 1) } == true
                }
            case (.stream, .stream): return true
            case (.null, .null), (.real, .other), (.string, .other), (.boolean, .other): return true
            default: return false
            }
        }

        /// Whether Quartz hands back this stream's stored bytes undecoded, and they are `stored`. Only called for a
        /// stream with no filter or a JPEG or JPEG 2000 filter, which Quartz returns without decoding.
        private static func quartzBytesAgree(_ x: CGPDFStreamRef, _ dict: [String: RawPDF.Value],
                                             _ stored: ArraySlice<UInt8>, in side: RawPDF) -> Bool {
            let filter = dict["Filter"].flatMap { side.resolve($0) }
            switch filter {
            case nil: break
            case .name(let n)? where ["DCTDecode", "JPXDecode", "DCT"].contains(n): break
            case .array(let list)? where list.count == 1:
                guard case .name(let n)? = side.resolve(list[0]), ["DCTDecode", "JPXDecode", "DCT"].contains(n) else {
                    return true
                }
            default: return true
            }
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(x, &format) as Data? else { return false }
            return data.count == stored.count && data.withUnsafeBytes { q in
                stored.withUnsafeBufferPointer { s in s.isEmpty || memcmp(q.baseAddress!, s.baseAddress!, s.count) == 0 }
            }
        }

        private static func child(_ dictionaries: (a: [String: RawPDF.Value], b: [String: RawPDF.Value])?,
                                  _ key: String) -> RawPair? {
            guard let a = dictionaries?.a[key], let b = dictionaries?.b[key] else { return nil }
            return (a, b)
        }

        /// The stored bytes of both streams, when both raw sides are streams that agree with Quartz's: the same keys
        /// and the same `/Length`.
        private func storedBytes(_ pair: RawPair?, _ x: CGPDFStreamRef, _ y: CGPDFStreamRef)
            -> (a: ArraySlice<UInt8>, b: ArraySlice<UInt8>)? {
            guard let raw, let r = resolved(pair), case .stream(let na, let da) = r.a, case .stream(let nb, let db) = r.b,
                  let sa = CGPDFStreamGetDictionary(x), let sb = CGPDFStreamGetDictionary(y),
                  Set(da.keys) == keys(sa), Set(db.keys) == keys(sb),
                  Self.scalarsAgree(da, sa, in: raw.a), Self.scalarsAgree(db, sb, in: raw.b),
                  let ba = raw.a.streamBytes(na), let bb = raw.b.streamBytes(nb) else { return nil }
            var la: CGPDFInteger = 0, lb: CGPDFInteger = 0
            guard CGPDFDictionaryGetInteger(sa, "Length", &la), CGPDFDictionaryGetInteger(sb, "Length", &lb),
                  la == ba.count, lb == bb.count,
                  Self.quartzBytesAgree(x, da, ba, in: raw.a), Self.quartzBytesAgree(y, db, bb, in: raw.b) else { return nil }
            return (ba, bb)
        }

        private static func same(_ a: ArraySlice<UInt8>, _ b: ArraySlice<UInt8>) -> Bool {
            a.count == b.count && a.withUnsafeBufferPointer { pa in
                b.withUnsafeBufferPointer { pb in pa.count == 0 || memcmp(pa.baseAddress!, pb.baseAddress!, pa.count) == 0 }
            }
        }

        mutating func dictionaries(_ a: CGPDFDictionaryRef, _ b: CGPDFDictionaryRef, path: String,
                                   skip: Set<String> = [], depth: Int = 0, raw rawPair: RawPair? = nil,
                                   stream: Bool = false) -> String? {
            if depth > Self.maxDepth { return "\(path): too deep to check" }
            if let expected = correspondingPages[a], expected != b { return "\(path): its page reference changed" }
            let pair = [unsafeBitCast(a, to: Int.self), unsafeBitCast(b, to: Int.self)]
            guard seen.insert(pair).inserted else { return nil }
            // PDFium writes geometry numbers without trailing decimal zeroes. The page loop compares all of the
            // effective boxes and the rotation independently of that storage representation.
            let excluded = layerPages.contains(pair)
                ? skip.union(["Contents", "Resources", "MediaBox", "CropBox", "BleedBox", "TrimBox", "ArtBox", "Rotate"])
                : skip
            var skipped = compareParentLinks ? excluded : excluded.union(Self.pageTreeLink)
            if annotationPages.contains(pair) { skipped.insert("Annots") }
            let ka = keys(a).subtracting(skipped)
            let kb = keys(b).subtracting(skipped)
            if ka != kb { return "\(path): its keys changed (\(ka.symmetricDifference(kb).sorted().joined(separator: ", ")))" }
            let rawDicts = rawDictionaries(rawPair, a, b, stream: stream)
            for key in ka.sorted() {
                var oa: CGPDFObjectRef?, ob: CGPDFObjectRef?
                guard CGPDFDictionaryGetObject(a, key, &oa), CGPDFDictionaryGetObject(b, key, &ob),
                      let oa, let ob else { return "\(path)/\(key): cannot be read" }
                if let d = objects(oa, ob, path: "\(path)/\(key)", depth: depth + 1, raw: Self.child(rawDicts, key)) {
                    return d
                }
            }
            return nil
        }

        mutating func objects(_ a: CGPDFObjectRef, _ b: CGPDFObjectRef, path: String, depth: Int,
                              raw pair: RawPair? = nil) -> String? {
            let ta = CGPDFObjectGetType(a), tb = CGPDFObjectGetType(b)
            guard ta == tb else { return "\(path): its type changed" }
            switch ta {
            case .null: return nil
            case .boolean:
                var x: CGPDFBoolean = 0, y: CGPDFBoolean = 0
                _ = CGPDFObjectGetValue(a, .boolean, &x); _ = CGPDFObjectGetValue(b, .boolean, &y)
                return x == y ? nil : "\(path): changed"
            case .integer:
                var x: CGPDFInteger = 0, y: CGPDFInteger = 0
                _ = CGPDFObjectGetValue(a, .integer, &x); _ = CGPDFObjectGetValue(b, .integer, &y)
                return x == y ? nil : "\(path): changed"
            case .real:
                var x: CGPDFReal = 0, y: CGPDFReal = 0
                _ = CGPDFObjectGetValue(a, .real, &x); _ = CGPDFObjectGetValue(b, .real, &y)
                return ReOCRPreservationCheck.sameReal(x, y) ? nil : "\(path): changed"
            case .name:
                var x: UnsafePointer<CChar>?, y: UnsafePointer<CChar>?
                _ = CGPDFObjectGetValue(a, .name, &x); _ = CGPDFObjectGetValue(b, .name, &y)
                guard let x, let y else { return "\(path): cannot be read" }
                return strcmp(x, y) == 0 ? nil : "\(path): changed"
            case .string:
                var x: CGPDFStringRef?, y: CGPDFStringRef?
                _ = CGPDFObjectGetValue(a, .string, &x); _ = CGPDFObjectGetValue(b, .string, &y)
                guard let x, let y else { return "\(path): cannot be read" }
                return bytes(x) == bytes(y) ? nil : "\(path): changed"
            case .array:
                var x: CGPDFArrayRef?, y: CGPDFArrayRef?
                _ = CGPDFObjectGetValue(a, .array, &x); _ = CGPDFObjectGetValue(b, .array, &y)
                guard let x, let y else { return "\(path): cannot be read" }
                if depth > Self.maxDepth { return "\(path): too deep to check" }
                guard CGPDFArrayGetCount(x) == CGPDFArrayGetCount(y) else { return "\(path): its length changed" }
                var rawItems: ([RawPDF.Value], [RawPDF.Value])?
                if let r = resolved(pair), case .array(let ia) = r.a, case .array(let ib) = r.b,
                   ia.count == CGPDFArrayGetCount(x), ib.count == CGPDFArrayGetCount(y) { rawItems = (ia, ib) }
                for i in 0..<CGPDFArrayGetCount(x) {
                    var ea: CGPDFObjectRef?, eb: CGPDFObjectRef?
                    guard CGPDFArrayGetObject(x, i, &ea), CGPDFArrayGetObject(y, i, &eb), let ea, let eb else {
                        return "\(path)[\(i)]: cannot be read"
                    }
                    if let d = objects(ea, eb, path: "\(path)[\(i)]", depth: depth + 1,
                                       raw: rawItems.map { ($0.0[i], $0.1[i]) }) { return d }
                }
                return nil
            case .dictionary:
                var x: CGPDFDictionaryRef?, y: CGPDFDictionaryRef?
                _ = CGPDFObjectGetValue(a, .dictionary, &x); _ = CGPDFObjectGetValue(b, .dictionary, &y)
                guard let x, let y else { return "\(path): cannot be read" }
                return dictionaries(x, y, path: path, depth: depth, raw: pair)
            case .stream:
                var x: CGPDFStreamRef?, y: CGPDFStreamRef?
                _ = CGPDFObjectGetValue(a, .stream, &x); _ = CGPDFObjectGetValue(b, .stream, &y)
                guard let x, let y else { return "\(path): cannot be read" }
                if let stored = storedBytes(pair, x, y) {
                    // The bytes as stored, without decoding: a recompressed image fails here.
                    if !Self.same(stored.a, stored.b) { return "\(path): its stream bytes changed" }
                } else {
                    // Not readable as stored: Quartz decodes every filter but JPEG and JPEG 2000, so this compares
                    // decoded data, and a re-encoding that decodes the same passes (the pixels are still compared).
                    var fa = CGPDFDataFormat.raw, fb = CGPDFDataFormat.raw
                    let ba = CGPDFStreamCopyData(x, &fa) as Data?, bb = CGPDFStreamCopyData(y, &fb) as Data?
                    guard let ba, let bb else { return "\(path): its stream cannot be read" }
                    if fa != fb || ba != bb { return "\(path): its stream bytes changed" }
                }
                guard let sa = CGPDFStreamGetDictionary(x), let sb = CGPDFStreamGetDictionary(y) else {
                    return "\(path): its stream dictionary cannot be read"
                }
                return dictionaries(sa, sb, path: path, depth: depth, raw: pair, stream: true)
            @unknown default:
                return "\(path): an object of an unknown type"
            }
        }

        static let inheritable = ["Resources", "MediaBox", "CropBox", "Rotate"]

        mutating func inherited(_ a: CGPDFDictionaryRef, _ b: CGPDFDictionaryRef, path: String,
                                raw pair: RawPair? = nil) -> String? {
            let rawPages = rawDictionaries(pair, a, b)
            for key in Self.inheritable where !keys(a).contains(key) {
                if layerPages.contains([unsafeBitCast(a, to: Int.self), unsafeBitCast(b, to: Int.self)]) { continue }
                let oa = ancestor(a, key), ob = ancestor(b, key)
                switch (oa, ob) {
                case (nil, nil): continue
                case let (x?, y?):
                    let r = rawAncestors(rawPages, key, depths: (x.depth, y.depth))
                    if let d = objects(x.value, y.value, path: "\(path) (inherited)/\(key)", depth: 1, raw: r) { return d }
                default: return "\(path): its inherited \(key) changed"
                }
            }
            return nil
        }

        /// Each inheritable key's effective value, the page's own or else its nearest ancestor's, compared whether it
        /// is held by the page or inherited: a page moved into another tree may carry what it used to inherit.
        mutating func effective(_ a: CGPDFDictionaryRef, _ b: CGPDFDictionaryRef, path: String) -> String? {
            for key in Self.inheritable {
                var own: CGPDFObjectRef?
                let oa = CGPDFDictionaryGetObject(a, key, &own) ? own : ancestorValue(a, key)
                let ob = CGPDFDictionaryGetObject(b, key, &own) ? own : ancestorValue(b, key)
                switch (oa, ob) {
                case (nil, nil): continue
                case let (x?, y?):
                    if let d = objects(x, y, path: "\(path)/\(key)", depth: 1) { return d }
                default: return "\(path): its \(key) changed"
                }
            }
            return nil
        }

        /// Layer edits may change fonts and form entries. Verify that original image streams and other appearance
        /// resources survive, independently of the bitmap comparison.
        mutating func layerResources(_ a: CGPDFDictionaryRef, _ b: CGPDFDictionaryRef, path: String,
                                     raw pair: RawPair? = nil) -> String? {
            let rawPages = rawDictionaries(pair, a, b)
            /// The page's own or inherited resources, and the raw value at the same place in `side`'s file.
            func resources(_ d: CGPDFDictionaryRef, _ rawPage: [String: RawPDF.Value]?, _ side: RawPDF?)
                -> (CGPDFDictionaryRef, RawPDF.Value?)? {
                var own: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(d, "Resources", &own), let own {
                    return (own, rawPage?["Resources"].flatMap { side?.resolve($0) })
                }
                guard let inherited = ancestor(d, "Resources"),
                      CGPDFObjectGetValue(inherited.value, .dictionary, &own), let own else { return nil }
                let r = rawPage.flatMap { page in side.flatMap { s in Self.rawAncestor(s, page, "Resources") } }
                return (own, r?.depth == inherited.depth ? r?.value : nil)
            }
            guard let after = resources(b, rawPages?.b, raw?.b) else { return "\(path): its updated resources cannot be read" }
            guard let before = resources(a, rawPages?.a, raw?.a) else {
                guard let newObjects = resourcesForLayerCheck(after.0, raw: after.1, side: raw?.b),
                      newObjects.images.isEmpty else {
                    return "\(path): its image resources changed"
                }
                return nil
            }
            let rawResources = before.1.flatMap { x in after.1.map { (a: x, b: $0) } }
            if let diff = dictionaries(before.0, after.0, path: "\(path)/Resources",
                                       skip: ["Font", "XObject", "ExtGState", "ProcSet"], raw: rawResources) {
                return diff
            }
            guard let oldObjects = resourcesForLayerCheck(before.0, raw: before.1, side: raw?.a),
                  let newObjects = resourcesForLayerCheck(after.0, raw: after.1, side: raw?.b) else {
                return "\(path): its image and font resources could not be checked"
            }
            if oldObjects.hasType3 {
                return "\(path): a Type 3 font can paint even in an invisible text object"
            }
            guard oldObjects.images.count == newObjects.images.count else { return "\(path): its image resources changed" }
            var remaining = newObjects.images
            for old in oldObjects.images {
                guard let index = remaining.firstIndex(where: { new in
                    var check = GraphCompare(raw: raw)
                    let r = old.raw.flatMap { x in new.raw.map { (a: x, b: $0) } }
                    return check.objects(old.object, new.object, path: path, depth: 0, raw: r) == nil
                }) else { return "\(path): an original image stream or its dictionary changed" }
                remaining.remove(at: index)
            }
            return nil
        }

        /// The image XObjects reachable from `resources`, each with its raw value in `side`'s file where the raw walk
        /// agrees with Quartz's (the same keys).
        private func resourcesForLayerCheck(_ resources: CGPDFDictionaryRef, raw rawResources: RawPDF.Value?,
                                            side: RawPDF?, depth: Int = 0)
            -> (images: [(object: CGPDFObjectRef, raw: RawPDF.Value?)], hasType3: Bool)? {
            func rawDictionary(_ value: RawPDF.Value?, _ d: CGPDFDictionaryRef,
                               stream: Bool = false) -> [String: RawPDF.Value]? {
                guard let value, let r = side?.resolve(value), let rd = Self.rawDictionary(r, stream: stream),
                      Set(rd.keys) == keys(d) else { return nil }
                return rd
            }
            let rawHere = rawDictionary(rawResources, resources)
            guard depth < Self.maxDepth else { return nil }
            var hasType3 = false
            var fonts: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(resources, "Font", &fonts), let fonts {
                for name in keys(fonts) {
                    var font: CGPDFDictionaryRef?
                    var subtype: UnsafePointer<CChar>?
                    guard CGPDFDictionaryGetDictionary(fonts, name, &font), let font,
                          CGPDFDictionaryGetName(font, "Subtype", &subtype), let subtype else { return nil }
                    if String(cString: subtype) == "Type3" { hasType3 = true }
                }
            }
            var xObjects: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(resources, "XObject", &xObjects), let xObjects else { return ([], hasType3) }
            let rawXObjects = rawDictionary(rawHere?["XObject"], xObjects)
            var result: [(object: CGPDFObjectRef, raw: RawPDF.Value?)] = []
            for name in keys(xObjects) {
                var object: CGPDFObjectRef?
                var stream: CGPDFStreamRef?
                var subtype: UnsafePointer<CChar>?
                guard CGPDFDictionaryGetObject(xObjects, name, &object), let object,
                      CGPDFObjectGetValue(object, .stream, &stream), let stream,
                      let dictionary = CGPDFStreamGetDictionary(stream),
                      CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return nil }
                let rawObject = rawXObjects?[name]
                if String(cString: subtype) == "Image" { result.append((object, rawObject)) }
                var nested: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(dictionary, "Resources", &nested), let nested {
                    let rawNested = rawDictionary(rawObject, dictionary, stream: true)?["Resources"]
                    guard let found = resourcesForLayerCheck(nested, raw: rawNested, side: side, depth: depth + 1) else {
                        return nil
                    }
                    result.append(contentsOf: found.images)
                    hasType3 = hasType3 || found.hasType3
                }
            }
            return (result, hasType3)
        }

        /// The nearest ancestor's `key`, following `/Parent` at most `maxDepth` times.
        private func ancestorValue(_ d: CGPDFDictionaryRef, _ key: String) -> CGPDFObjectRef? { ancestor(d, key)?.value }

        /// The nearest ancestor's `key` and how many `/Parent` links up it was found.
        private func ancestor(_ d: CGPDFDictionaryRef, _ key: String) -> (value: CGPDFObjectRef, depth: Int)? {
            var node = d
            for depth in 0..<Self.maxDepth {
                var parent: CGPDFDictionaryRef?
                guard CGPDFDictionaryGetDictionary(node, "Parent", &parent), let parent else { return nil }
                var o: CGPDFObjectRef?
                if CGPDFDictionaryGetObject(parent, key, &o), let o { return (o, depth) }
                node = parent
            }
            return nil
        }

        /// `ancestor` in a raw file.
        private static func rawAncestor(_ side: RawPDF, _ d: [String: RawPDF.Value], _ key: String)
            -> (value: RawPDF.Value, depth: Int)? {
            var node = d
            for depth in 0..<maxDepth {
                guard let link = node["Parent"], let resolved = side.resolve(link), case .dict(let parent) = resolved else {
                    return nil
                }
                if let value = parent[key] { return (value, depth) }
                node = parent
            }
            return nil
        }

        /// Both raw ancestors' `key`, when each was found as many links up as Quartz found its own.
        private func rawAncestors(_ pages: (a: [String: RawPDF.Value], b: [String: RawPDF.Value])?, _ key: String,
                                  depths: (Int, Int)) -> RawPair? {
            guard let pages, let raw, let a = Self.rawAncestor(raw.a, pages.a, key),
                  let b = Self.rawAncestor(raw.b, pages.b, key), a.depth == depths.0, b.depth == depths.1 else { return nil }
            return (a.value, b.value)
        }

        fileprivate func keys(_ d: CGPDFDictionaryRef) -> Set<String> {
            final class Box { var keys = Set<String>() }
            let box = Box()
            CGPDFDictionaryApplyBlock(d, { key, _, info in
                Unmanaged<Box>.fromOpaque(info!).takeUnretainedValue().keys.insert(String(cString: key))
                return true
            }, Unmanaged.passUnretained(box).toOpaque())
            return box.keys
        }

        private func bytes(_ s: CGPDFStringRef) -> Data {
            guard let p = CGPDFStringGetBytePtr(s) else { return Data() }
            return Data(bytes: p, count: CGPDFStringGetLength(s))
        }
    }
}
