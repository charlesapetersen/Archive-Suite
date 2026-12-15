/// A storage estimate for the selected folder, in decimal MB. The app supplies prices only
/// for models this Mac can install. Shared support software stays on the startup disk.
public struct LocalAIPlan: Equatable, Sendable {
    public enum Capability: String, CaseIterable, Sendable {
        case reading, newspapers, breaks, dates, labels, alternatives
    }

    public enum Model: CaseIterable, Sendable {
        case qwen9, qwenVL, lightOn, ovis, layout, segmenter, publication, gemma

        public var batchReader: Bool { self == .qwen9 || self == .qwenVL || self == .lightOn }
    }

    public let installedMB: Int
    public let downloadMB: Int
    public let downloads: [Model]
    public let selected: Set<Model>

    public init(budgetMB: Int, enabled: Set<Capability>, sizes: [Model: Int], installed: Set<Model>) {
        let existing = installed.reduce(0) { $0 + max(0, sizes[$1] ?? 0) }
        var remaining = max(0, max(0, budgetMB) - existing)
        var models = installed
        var queue: [Model] = []

        @discardableResult
        func include(_ model: Model) -> Bool {
            if models.contains(model) { return true }
            guard let size = sizes[model], size > 0, size <= remaining else { return false }
            remaining -= size
            models.insert(model)
            queue.append(model)
            return true
        }

        // See the Settings Handbook. Buy distinct capabilities before a second reader.
        // The 8B is both an image specialist and a batch reader. The 9B has no validated
        // item-field route. Ovis can only be chosen for individual photos.
        if enabled.contains(.newspapers) { include(.layout) }
        if enabled.contains(.dates) { include(.qwenVL) }
        if enabled.contains(.reading), !models.contains(where: \.batchReader) {
            for reader in [Model.qwen9, .qwenVL, .lightOn] {
                if include(reader) { break }
            }
        }
        if enabled.contains(.breaks) { include(.segmenter) }
        // The text pass decides its own document kind. It still supplies publication
        // dates when the image model is unavailable (ItemFieldPolicy.macFields).
        if enabled.contains(.dates) { include(.publication) }
        if enabled.contains(.labels) { include(.gemma) }
        if enabled.contains(.reading) {
            if !models.contains(where: \.batchReader) { include(.ovis) }
            else if enabled.contains(.alternatives) {
                for reader in [Model.ovis, .lightOn, .qwen9, .qwenVL] { include(reader) }
            }
        }
        installedMB = existing
        downloads = queue
        selected = models
        downloadMB = queue.reduce(0) { $0 + (sizes[$1] ?? 0) }
    }
}
