/// Which pages enter the dedicated rotation review.
public enum RotationReviewMode: String, Codable, CaseIterable, Sendable {
    case uncertainOnly
    case allPages
    case off

    public init(preference: String?, legacyEnabled: Bool) {
        self = preference.flatMap(Self.init(rawValue:)) ?? (legacyEnabled ? .uncertainOnly : .off)
    }

    public func includes(rotationUnsure: Bool?) -> Bool {
        switch self {
        case .uncertainOnly: return rotationUnsure == true
        case .allPages: return true
        case .off: return false
        }
    }
}
