/// Actions a window can offer to the application's navigation menu.
public enum WindowNavigationAction: Hashable, Sendable {
    case showSection(Int)
    case previousSection, nextSection
    case previousItem, nextItem
    case extendPreviousItem, extendNextItem
    case preview, remove, find
    case escape
}
