import CoreGraphics
import Foundation

/// Adds the Suite identity to a derivative while checking the complete active PDF graph and rendered pages.
public enum CataloguePDFCopy {
    public typealias Run = (_ arguments: [String], _ pageCount: Int) throws -> Data

    private enum Failure: LocalizedError {
        case check(String)
        var errorDescription: String? {
            switch self { case .check(let reason): reason }
        }
    }

    /// Prepare a new derivative of a pre-OCRed PDF. Only the catalogue identity is added. The
    /// selected input stays untouched, and the candidate must preserve every active page and its
    /// rendering, document information, catalog and existing XMP before it can become a working PDF.
    public static func addingIdentity(to original: Data, identity: CataloguePDFIdentity, run: Run) throws -> Data {
        try withCatalogueMetadata(original, identity: identity, run: run) { existing in
            let packet = existing ?? Data("""
                <x:xmpmeta xmlns:x="adobe:ns:meta/">
                <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
                </rdf:RDF></x:xmpmeta>
                """.utf8)
            guard let xmp = identity.adding(to: packet) else {
                throw Failure.check("the source metadata could not safely carry a new identity")
            }
            return xmp
        }
    }

    /// Improve OCR's verified candidate as the file's next content generation (W49.proc-item-fields-rerun): the same
    /// pages and the same metadata with `identity` in place of `old`, checked the same way as `addingIdentity`. A full
    /// qpdf save, so the candidate no longer keeps the original's bytes as a prefix; Processor history keeps those.
    public static func replacingIdentity(in candidate: Data, replacing old: CataloguePDFIdentity,
                                         with identity: CataloguePDFIdentity, run: Run) throws -> Data {
        try withCatalogueMetadata(candidate, identity: identity, run: run) { existing in
            guard let existing, let xmp = identity.replacing(old, in: existing) else {
                throw Failure.check("the revised PDF's metadata could not safely carry its new content generation")
            }
            return xmp
        }
    }

    /// `original` with its catalog's XMP replaced by what `metadata` makes of the existing packet (nil: none), as a
    /// full qpdf save that keeps every stream as it is; refused unless the preservation check finds only that change
    /// and the result reads back `identity`.
    private static func withCatalogueMetadata(_ original: Data, identity: CataloguePDFIdentity, run: Run,
                                              metadata: (Data?) throws -> Data) throws -> Data {
        guard let originalDoc = ReOCRPreservationCheck.document(original), originalDoc.numberOfPages > 0,
              !originalDoc.isEncrypted, let catalog = originalDoc.catalog,
              !isSignedOrCertified(original) else {
            throw Failure.check("the source PDF cannot be copied safely")
        }
        var existing: Data?
        if CGPDFDictionaryGetObject(catalog, "Metadata", nil) {
            guard let packet = ReOCRPreservationCheck.metadata(of: originalDoc, requireKnownStreamKeys: true) else {
                throw Failure.check("the source metadata could not be read")
            }
            existing = packet
        }
        let xmp = try metadata(existing)

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ap-catalogue-copy-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        let input = dir.appendingPathComponent("original.pdf")
        let patch = dir.appendingPathComponent("catalogue.json")
        let output = dir.appendingPathComponent("derivative.pdf")
        try original.write(to: input, options: .withoutOverwriting)
        let shape = try jsonShape(try run(["--json=2", "--json-key=qpdf", input.path], originalDoc.numberOfPages))
        var newCatalog = shape.catalog
        let metadataObject = "\(shape.maxObject + 1) 0 R"
        newCatalog["/Metadata"] = metadataObject
        let update: [String: Any] = ["qpdf": [
            ["jsonversion": 2, "pushedinheritedpageresources": false, "calledgetallpages": false,
             "maxobjectid": shape.maxObject + 1],
            [
                "obj:\(shape.root)": ["value": newCatalog],
                "obj:\(metadataObject)": ["stream": [
                    "dict": ["/Type": "/Metadata", "/Subtype": "/XML"],
                    "data": xmp.base64EncodedString()
                ]]
            ]
        ]]
        let patchBytes = try JSONSerialization.data(withJSONObject: update, options: .withoutEscapingSlashes)
        try patchBytes.write(to: patch, options: .withoutOverwriting)
        _ = try run([input.path, "--update-from-json=" + patch.path, "--stream-data=preserve",
                     "--newline-before-endstream", output.path], originalDoc.numberOfPages)
        let candidate = try Data(contentsOf: output)
        let problems = ReOCRPreservationCheck.problems(original: original, candidate: candidate, replacing: [],
                                                       requiresOriginalPrefix: false, catalogueMetadata: xmp)
        guard problems.isEmpty, let written = ReOCRPreservationCheck.document(candidate),
              CataloguePDFIdentity.identity(in: written) == identity else {
            throw Failure.check(problems.first ?? "the copied catalogue identity could not be verified")
        }
        return candidate
    }

    private static func jsonShape(_ json: Data) throws -> (root: String, catalog: [String: Any], maxObject: Int) {
        guard let top = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let q = top["qpdf"] as? [Any], q.count == 2,
              let header = q[0] as? [String: Any], let maxObject = header["maxobjectid"] as? Int,
              let objects = q[1] as? [String: Any],
              let trailer = (objects["trailer"] as? [String: Any])?["value"] as? [String: Any],
              let root = trailer["/Root"] as? String,
              let catalog = (objects["obj:" + root] as? [String: Any])?["value"] as? [String: Any] else {
            throw Failure.check("its JSON could not be read")
        }
        return (root, catalog, maxObject)
    }

    /// PDFium's signature enumeration misses fields nested under another form field. Quartz can also see
    /// certification and usage-rights signatures stored in the catalog.
    public static func isSignedOrCertified(_ data: Data) -> Bool {
        guard let doc = ReOCRPreservationCheck.document(data) else { return false }
        defer { withExtendedLifetime(doc) {} }
        guard let catalog = doc.catalog else { return false }
        var perms: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(catalog, "Perms", &perms), let perms {
            for key in ["DocMDP", "UR", "UR3"] {
                var value: CGPDFObjectRef?
                if CGPDFDictionaryGetObject(perms, key, &value) { return true }
            }
        }
        var form: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(catalog, "AcroForm", &form), let form else { return false }
        var fields: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(form, "Fields", &fields), let fields else { return false }
        var visited = Set<CGPDFDictionaryRef>()
        var pending = [(fields, false)]
        while let (fields, inheritedSignatureType) = pending.popLast() {
            for index in 0..<CGPDFArrayGetCount(fields) {
                var field: CGPDFDictionaryRef?
                guard CGPDFArrayGetDictionary(fields, index, &field), let field,
                      visited.insert(field).inserted else { continue }
                var type: UnsafePointer<CChar>?
                let signatureType = CGPDFDictionaryGetName(field, "FT", &type)
                    ? type.map { String(cString: $0) == "Sig" } ?? false : inheritedSignatureType
                var value: CGPDFDictionaryRef?
                if signatureType && CGPDFDictionaryGetDictionary(field, "V", &value) { return true }
                var children: CGPDFArrayRef?
                if CGPDFDictionaryGetArray(field, "Kids", &children), let children {
                    pending.append((children, signatureType))
                }
            }
        }
        return false
    }

}
