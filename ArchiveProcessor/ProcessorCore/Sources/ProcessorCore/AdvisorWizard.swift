import Foundation

/// The host owns presentation. Opening Advanced and returning must leave the
/// interview on the same question, with the same unsaved answers.
public struct AdvisorWizard: Equatable, Sendable {
    public enum Launch: Sendable { case standalone, firstLaunch }
    public enum Completion: Sendable {
        case cancelled, skipped, savedAnswers, applied
        /// The settings were saved, but the subscription check didn't switch the reader.
        case savedWithoutReader
    }

    public enum Step: Int, CaseIterable, Sendable {
        case writing, material, limits, review, connection, features

        /// The first step has two pages so the dates and materials questions are both visible.
        public var number: Int { max(1, rawValue) }
    }

    public enum AdvancedTab: String, CaseIterable, Identifiable, Sendable {
        case batch = "Batch", advisor = "Advisor", range = "Range"
        public var id: String { rawValue }
    }

    public private(set) var step = Step.writing
    public var advancedTab: AdvancedTab?
    public init() {}

    public var canFinish: Bool { advancedTab != nil || step == .features }
    public var canGoBack: Bool { advancedTab == nil && step != .writing }

    public mutating func next() {
        guard !canFinish, let next = Step(rawValue: step.rawValue + 1) else { return }
        step = next
    }

    public mutating func back() {
        guard canGoBack, let previous = Step(rawValue: step.rawValue - 1) else { return }
        step = previous
    }

    public static func dismissal(launch: Launch, alreadySaved: Bool) -> Completion {
        if alreadySaved { return .savedWithoutReader }
        return launch == .firstLaunch ? .skipped : .cancelled
    }

    // Parse before leaving Limits. Never silently interpret a typo as free or unlimited.
    public static func pages(_ input: String) -> Int? {
        let digits = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.allSatisfy(\.isNumber), let value = Int(digits), value > 0,
              value <= Int32.max else { return nil }
        return value
    }

    public static func hours(_ text: String, locale: Locale = .current) -> Double? {
        guard let hours = dollars(text, locale: locale), hours > 0, hours <= 8760 else { return nil }
        return hours
    }

    public static func subscriptionPercent(_ input: String, locale: Locale = .current) -> Double? {
        guard let percent = dollars(input, locale: locale), percent <= 100 else { return nil }
        return percent
    }

    public enum SampleSize: Equatable, Sendable {
        case pages(Int)
        case percent(Double)

        public func count(in total: Int) -> Int {
            guard total > 0 else { return 0 }
            switch self {
            case .pages(let count): return min(total, max(1, count))
            case .percent(let percent):
                return max(1, Int((Double(total) * min(100, max(0, percent)) / 100).rounded(.up)))
            }
        }
    }

    public static func dollars(_ input: String, locale: Locale = .current) -> Double? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.components(separatedBy: locale.decimalSeparator ?? ".")
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              parts.count == 1 || parts[1].count <= 2,
              let amount = Double(parts.joined(separator: ".")), amount.isFinite else { return nil }
        return amount
    }
}
