/// Orders the Processor's automatic setup prompts independently of AppKit and SwiftUI.
public struct FirstLaunchOnboarding {
    public enum Sheet: Hashable, Identifiable {
        case keychainExplanation
        case generalInterview
        case keyWizard

        public var id: Self { self }
    }

    private enum LocalStorageNotice {
        case pending, presenting, finished
    }

    private var localStorageNotice = LocalStorageNotice.pending
    private var offeredSheets: Set<Sheet> = []
    // Clearing the SwiftUI sheet binding starts a dismissal. The slot stays occupied until onDismiss.
    private var isSheetInFlight = false

    public init() {}

    public mutating func beginLocalStorageNotice() -> Bool {
        guard localStorageNotice == .pending else { return false }
        localStorageNotice = .presenting
        return true
    }

    public mutating func localStorageNoticeDidFinish() {
        localStorageNotice = .finished
    }

    /// Call again when the alert finishes, a sheet dismisses, or the user enters Process Files.
    public mutating func takeNextSheet(
        needsKeychainExplanation: Bool,
        needsGeneralInterview: Bool,
        needsKeyWizard: @autoclosure () -> Bool
    ) -> Sheet? {
        guard localStorageNotice == .finished, !isSheetInFlight else { return nil }
        let next: Sheet
        if needsKeychainExplanation && !offeredSheets.contains(.keychainExplanation) {
            next = .keychainExplanation
        } else if needsGeneralInterview && !offeredSheets.contains(.generalInterview) {
            next = .generalInterview
        } else if !needsGeneralInterview && !offeredSheets.contains(.keyWizard) && needsKeyWizard() {
            next = .keyWizard
        } else {
            return nil
        }
        offeredSheets.insert(next)
        isSheetInFlight = true
        return next
    }

    public mutating func sheetDidDismiss() {
        isSheetInFlight = false
    }
}
