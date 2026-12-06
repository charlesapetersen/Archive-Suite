/// Orders the Processor's automatic setup prompts independently of AppKit and SwiftUI.
/// W52.ux-processor-calm: cold launch never stacks CloudDriveWarning or KeychainExplanationSheet;
/// it presents at most the 1-screen Quick Start (`generalInterview`) or the key wizard when needed.
public struct FirstLaunchOnboarding {
    public enum Sheet: Hashable, Identifiable {
        case generalInterview
        case keyWizard

        public var id: Self { self }
    }

    private var offeredSheets: Set<Sheet> = []
    // Clearing the SwiftUI sheet binding starts a dismissal. The slot stays occupied until onDismiss.
    private var isSheetInFlight = false

    public init() {}

    /// Call on appear, when a sheet dismisses, or when the user enters Process Files.
    public mutating func takeNextSheet(
        needsGeneralInterview: Bool,
        needsKeyWizard: @autoclosure () -> Bool
    ) -> Sheet? {
        guard !isSheetInFlight else { return nil }
        let next: Sheet
        if needsGeneralInterview && !offeredSheets.contains(.generalInterview) {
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
