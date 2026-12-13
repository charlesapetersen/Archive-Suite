/// The Processor's page-kind identifiers, also stored in run records and settings.
public enum PageKindName: String, CaseIterable, Codable, Sendable {
    case handwritten, typewritten, printed, forms
    /// A whole newspaper page, detected from the shape of the reading.
    case newspapers
    /// One article cut to a page, identified by the user or a later layout classifier.
    case clippings
    /// Registers and ledgers, identified by the user.
    case registers
    /// A typed or printed page with handwriting on it, identified by the user.
    case mixed
}
