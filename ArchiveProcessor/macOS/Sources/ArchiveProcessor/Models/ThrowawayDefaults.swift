#if DEBUG
import Foundation

/// Throwaway `UserDefaults` domains for tests that leave nothing in `~/Library/Preferences`
/// (`W52.suite-test-userdefaults-cleanup`, owner 2026-12-14).
///
/// A suite named like `"Foo-\(UUID())"` lives in `~/Library/Preferences`, and
/// `removePersistentDomain(forName:)` does not delete it: `cfprefsd` writes the emptied domain back
/// out as a 42-byte `{}` plist when the process lets go of it, after any delete the test could do
/// (measured 2026-12-16: 80 of 80 suites came back). Test runs had left 5,611 of these, enough to
/// wedge `cfprefsd` with `EMFILE` and break other apps' preferences.
///
/// A suite name that is an absolute path keeps the domain in that file instead. Each name here sits
/// in its own fresh folder under the temporary directory, and `discard` deletes the folder, so a late
/// write from `cfprefsd` has nowhere to land (0 of 20 came back). A killed run, or a Swift Testing
/// suite with no teardown, leaves its folder in the temporary directory instead of in Preferences;
/// the first `name` call of each run deletes folders there older than six hours.
///
/// The same file is copied into each test target that needs it; `ops/test-prefs/lint.sh` keeps
/// tests on it. Keep the copies identical.
enum ThrowawayDefaults {
    /// The folder every throwaway suite lives under.
    static let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("archive-test-defaults", isDirectory: true)

    /// A fresh suite name for `UserDefaults(suiteName:)`: a path in a new folder of its own.
    static func name(_ label: String) -> String {
        _ = pruned
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = label.map { $0 == "/" || $0 == ":" ? "-" : $0 }
        return folder.appendingPathComponent(String(safe)).path
    }

    /// Deletes folders left by runs that ended at least six hours ago, once per process.
    private static let pruned: Void = {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-6 * 3600)
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders {
            let modified = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff { try? fm.removeItem(at: folder) }
        }
    }()

    /// A fresh throwaway suite and its name; pass the name to `discard` when done.
    static func make(_ label: String) -> (defaults: UserDefaults, name: String) {
        let name = name(label)
        return (UserDefaults(suiteName: name)!, name)
    }

    /// Empties the suite and deletes its folder. Safe to call more than once.
    static func discard(_ name: String) {
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        let folder = URL(fileURLWithPath: name).deletingLastPathComponent()
        // Only ever a folder this helper made.
        guard folder.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path
        else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
#endif
