import SwiftUI

/// Search Settings by control or topic. A result takes you to the existing controls in their home tab.
struct SettingsSearchDestination: Hashable {
    let tab: SettingsTab
    let title: String
    private let keywords: String

    private init(_ tab: SettingsTab, _ title: String, _ keywords: String) {
        self.tab = tab
        self.title = title
        self.keywords = keywords
    }

    static let keepPages = Self(.general, "Keep pages on this Mac", "privacy offline local stay cloud upload subscription")
    static let setup = Self(.general, "Setup Wizard", "setup questions interview preferences onboarding limits quick start feature choices advisor compare routes trade-offs cost estimate price speed time quality")
    static let presets = Self(.general, "Workflow presets", "fast and free local HD cloud cluster")
    static let scope = Self(.general, "Collection and project settings", "scope general defaults editing inherited override")
    static let reading = Self(.processing, "Reader", "OCR Apple Vision handwriting page languages cloud text-only judgment")
    static let tagging = Self(.processing, "Documents and tagging", "segmentation document breaks merge collection ID box labels item fields")
    static let dating = Self(.processing, "Dating", "automatic document date suggestions")
    static let dates = Self(.processing, "Numeric dates", "day month date order US International")
    static let historicalDates = Self(.advanced, "Historical dates", "year range Old Style dual years BCE CE")
    static let stampDates = Self(.advanced, "Stamp and image dates", "received stamp date search every document")

    static let jpeg = Self(.advanced, "Separate JPEG image", "export size target MB")

    static let appearance = Self(.general, "Appearance", "light dark mode system theme contrast")

    static let preservation = Self(.output, "Keep untouched originals", "preservation keep full-resolution originals copies backup")
    static let pdf = Self(.output, "PDF format", "searchable text page image size columns")
    static let printedNavigation = Self(.output, "Link printed contents and indexes", "table of contents ToC index bookmarks book chapters navigation folios")
    static let orientation = Self(.output, "Page orientation and cleanup", "straighten sloping rotate rotation review")
    static let filing = Self(.output, "Filing and subjects", "skip already processed tag vocabulary")

    static let capture = Self(.capture, "Live Capture", "stage later process live phone wired Wi-Fi")
    static let captureLabels = Self(.capture, "Read box and folder labels", "containers Gemma")
    static let relay = Self(.capture, "Google Drive relay", "cloud capture connect sign in client ID secret")

    static let models = Self(.models, "Local AI on this Mac", "storage GB space external drive folder weights download capabilities document breaks segmenter Qwen3.5 2B")
    static let readers = Self(.models, "Individual model downloads",
                             "download remove manage Apple Vision OCR "
                             + ManagedOCRModel.allCases.map(\.pick.displayName).joined(separator: " "))
    static let gemma = Self(.models, "Gemma 3 12B", "download box folder labels")
    static let itemModel = Self(.models, "Qwen3.5 4B", "download item publication dates")
    static let newspaperHelper = Self(.models, "Newspaper layout helper", "download columns")

    static let subscriptions = Self(.subscriptions, "Subscriptions", "Claude Code ChatGPT Gemini Antigravity CLI command-line agent sign in accounts")
    static let weeklyBudget = Self(.subscriptions, "Weekly subscription budget", "LLM plan percent usage limit")
    static let keys = Self(.apis, "API keys", "guided setup enter edit Keychain OpenRouter OpenAI Gateway Gemini Mistral Anthropic accounts")
    static let spending = Self(.apis, "Spending limit", "cost money ceiling per month batch")
    static let batchPricing = Self(.apis, "Overnight batch pricing", "half price discount")
    static let training = Self(.apis, "Exclude routes that may train on your pages", "privacy data use training rules")

    static let experimental = Self(.advanced, "Lower-scoring and experimental choices", "routes lower confidence on-device OCR post-correction")
    static let scannedNewspapers = Self(.advanced, "Scanned-newspaper detector", "newspapers columns DocLayout-YOLO scan")
    static let downloads = Self(.advanced, "Optional heavy downloads", "hand placer place handwritten text on page image")
    static let endpoints = Self(.advanced, "Custom endpoints, local servers and the CLI", "gateway model address cost LM Studio Ollama mlx-vlm agent path")
    static let customModels = Self(.advanced, "Manage custom models", "add edit provider model")
    static let customPrompt = Self(.advanced, "Custom OCR prompt", "text instructions")
    static let tuning = Self(.advanced, "Pipeline tuning", "thinking level")
    static let cascade = Self(.advanced, "Escalate failed pages", "OCR cascade re-read disagreement")
    static let visionTuning = Self(.advanced, "Apple Vision tuning", "fast recognition minimum confidence custom vocabulary")
    static let preOCRed = Self(.advanced, "PDFs that already have text", "pre-OCRed embedded text already OCRed")
    static let searchable = Self(.advanced, "Searchable pages by input format", "printed handwriting JPEG PNG PDF")
    static let imageSize = Self(.advanced, "Image send size", "resolution standard image size MB previous page")
    static let workers = Self(.advanced, "Parallel OCR workers", "concurrency throughput")
    static let log = Self(.advanced, "Processing log file", "diagnostics errors failed files")
    static let restoreAdvanced = Self(.advanced, "Restore Advanced Tuning Defaults", "reset all advanced settings")

    private static let all: [Self] = [
        keepPages, setup, presets, scope, reading, tagging, dating, dates, historicalDates, stampDates,
        appearance, preservation, pdf, printedNavigation, orientation, filing, capture, captureLabels, relay,
        models, readers,
    ] + (ManagedGemma.supportedArchitecture ? [gemma, itemModel, newspaperHelper] : []) + [
        subscriptions, weeklyBudget, keys, spending, batchPricing, training,
        jpeg, experimental, scannedNewspapers, downloads, endpoints, customModels, customPrompt, tuning, cascade,
        visionTuning, preOCRed, searchable, imageSize, workers, log, restoreAdvanced,
    ]

    static func matches(_ query: String) -> [Self] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let byTitle = all.filter { result in words.allSatisfy { result.title.localizedStandardContains($0) } }
        let byTopic = all.filter { result in
            !byTitle.contains(result)
                && words.allSatisfy { "\(result.title) \(result.tab.title) \(result.keywords)".localizedStandardContains($0) }
        }
        return byTitle + byTopic
    }
}

struct SettingsSearchResults: View {
    let results: [SettingsSearchDestination]
    let open: (SettingsSearchDestination) -> Void

    var body: some View {
        if results.isEmpty {
            ContentUnavailableView("No matching settings", systemImage: "magnifyingglass")
                .accessibilityIdentifier("ap.settings.search.empty")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(results, id: \.self) { result in
                        Button {
                            open(result)
                        } label: {
                            HStack {
                                Text(result.title).fontWeight(.medium)
                                Spacer()
                                if result.title != result.tab.title {
                                    Text(result.tab.title).foregroundStyle(.primary)
                                }
                                Image(systemName: "chevron.right").accessibilityHidden(true)
                            }
                            .padding(.vertical, 10)
                            .padding(.horizontal, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("ap.settings.search.result.\(result.tab.rawValue).\(result.title)")
                        Divider()
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .padding(16)
            }
        }
    }
}
