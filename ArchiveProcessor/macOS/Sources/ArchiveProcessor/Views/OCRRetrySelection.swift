/// The OCR retry sheet's reader pick. `nil` is "Original reader", which the user can choose on purpose, so a
/// later refresh of the offers (the login-shell scan landing) may fill in the default only before the user picks.
struct OCRRetrySelection: Equatable {
    private(set) var selectedID: String?
    private var userPicked = false

    /// A refreshed default: applied while the user has not picked a reader.
    mutating func offerDefault(_ id: String?) {
        if !userPicked { selectedID = id }
    }

    /// The user's own pick from the menu, "Original reader" (`nil`) included.
    mutating func pick(_ id: String?) {
        selectedID = id
        userPicked = true
    }
}
