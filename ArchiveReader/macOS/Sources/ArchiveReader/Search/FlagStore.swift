import Foundation
import Combine

/// App-side flags, persisted in UserDefaults (NOT in the files) so the archive is never written to —
/// the historian can bookmark documents while the corpus stays untouched. Keyed by file path
/// (a moved file loses its flag — a known limitation). Notes belong to Archive Notes, not here.
/// Paths are compared by their bytes (`UTF8Key`), as the library lists them: two spellings of one name are two
/// files, each with its own flag (S-243).
@MainActor
final class FlagStore: ObservableObject {
    @Published private(set) var flagged: Set<UTF8Key> = []

    private let defaults: UserDefaults
    private let key = "flaggedPaths"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    func isFlagged(_ path: String) -> Bool { flagged.contains(UTF8Key(path)) }

    func setFlag(_ isOn: Bool, for path: String) {
        if isOn { flagged.insert(UTF8Key(path)) } else { flagged.remove(UTF8Key(path)) }
        save()
    }
    /// Flag all given paths if any is currently unflagged; otherwise unflag all (group toggle).
    func toggleFlag(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        let keys = paths.map(UTF8Key.init)
        if keys.contains(where: { !flagged.contains($0) }) { flagged.formUnion(keys) } else { flagged.subtract(keys) }
        save()
    }

    private func load() {
        flagged = Set((defaults.stringArray(forKey: key) ?? []).map(UTF8Key.init))
    }
    private func save() {
        defaults.set(flagged.map(\.string).sorted(), forKey: key)
    }
}
