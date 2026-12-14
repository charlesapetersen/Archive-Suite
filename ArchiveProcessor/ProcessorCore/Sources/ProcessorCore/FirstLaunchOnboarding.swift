/// Shared across windows. The next part is recorded by the sheet's completion
/// callback, but cannot be presented until SwiftUI finishes dismissing it.
public struct FirstLaunchOnboarding {
    public enum Sheet: String, Identifiable, Sendable {
        case generalInterview, advisor, features, keyWizard

        public var id: Self { self }

        public var next: Self? {
            switch self {
            case .generalInterview: .advisor
            case .advisor: .features
            case .features, .keyWizard: nil
            }
        }
    }

    private var offeredSheets: Set<Sheet> = []
    private var isSheetInFlight = false

    public init() {}

    public mutating func takeNextSheet(
        needsGeneralInterview: Bool,
        pending: Sheet? = nil,
        needsKeyWizard: @autoclosure () -> Bool
    ) -> Sheet? {
        guard !isSheetInFlight else { return nil }
        let next: Sheet
        if let pending, pending == .advisor || pending == .features {
            next = pending
        } else if needsGeneralInterview {
            next = .generalInterview
        } else if !offeredSheets.contains(.generalInterview), !offeredSheets.contains(.keyWizard), needsKeyWizard() {
            next = .keyWizard
        } else {
            return nil
        }
        guard offeredSheets.insert(next).inserted else { return nil }
        isSheetInFlight = true
        return next
    }

    public mutating func sheetDidDismiss() {
        isSheetInFlight = false
    }
}
