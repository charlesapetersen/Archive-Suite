/// Only one window can offer setup, even while another sheet is dismissing.
public struct FirstLaunchOnboarding {
    public enum Sheet: String, Identifiable, Sendable {
        case generalInterview, keyWizard

        public var id: Self { self }

    }

    private var offeredSheets: Set<Sheet> = []
    private var isSheetInFlight = false

    public init() {}

    public mutating func takeNextSheet(
        needsGeneralInterview: Bool,
        needsKeyWizard: @autoclosure () -> Bool
    ) -> Sheet? {
        guard !isSheetInFlight else { return nil }
        let next: Sheet
        if needsGeneralInterview {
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
