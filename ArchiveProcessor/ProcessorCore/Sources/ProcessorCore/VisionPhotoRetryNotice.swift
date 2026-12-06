/// Wording for an optional Ovis reread that left the original Vision text in place.
public enum VisionPhotoRetryNotice {
    public static func runSummarySuffix(failedPages: Int) -> String {
        guard failedPages > 0 else { return "" }
        let unit = failedPages == 1 ? "page" : "pages"
        return " Optional Ovis photo reread failed on \(failedPages) \(unit); kept Apple Vision text."
    }
}
