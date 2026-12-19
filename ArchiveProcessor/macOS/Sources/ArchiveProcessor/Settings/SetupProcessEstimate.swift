import Foundation
import ProcessorCore

/// Batch planning for standard image runs. See segbench-results/processor-wizard-timing.md for the receipts.
/// Stage budgets are additive because these stages run in sequence in Process Files.
struct SetupProcessEstimate {
    var features = SetupFeatures()
    var visionWorkers = VisionClient.recommendedConcurrency
    var chip = MacInventory.thisChip

    var scalesVision: Bool { chip.hasPrefix("Apple M") && visionWorkers != 6 }

    // The reference used six Vision workers. Scale only the parallel read, using a bounded
    // worker-count proxy. The serial PDF pass also uses Vision and disk; a core ratio would mislead.
    var visionTimeFactor: Double {
        scalesVision ? min(2, max(0.5, 6.0 / Double(max(1, visionWorkers)))) : 1
    }

    static let visionReadSeconds = 1.065  // Includes orientation and image preparation in the Vision run.
    static let visionOutputSeconds = 2.33
    static let localReadCalibration = (1454.95 / 50) / 23.5  // LightOnOCR-3 app run / standalone panel
    static let localOutputSeconds = (166.09 + 7.35 + 1.63) / 50

    /// Full-batch Apple Vision estimate (reading, rotation, image prep, and PDF/catalogue output).
    func visionSeconds(pages: Int) -> Double {
        Double(max(0, pages)) * (Self.visionReadSeconds * visionTimeFactor + Self.visionOutputSeconds)
    }

    /// Full-batch local-reader estimate shared by the Setup Wizard, Settings › Processing, and Process Files (S-312).
    func localBatchSeconds(
        pages pageCount: Int,
        documents documentCount: Int? = nil,
        readSeconds: Double,
        table: SettingsRouteTable? = SettingsRouteTable.bundled,
        models: Set<LocalAIPlan.Model>,
        visionShare: Double = 0
    ) -> Double {
        let pages = Double(max(0, pageCount))
        guard pages > 0 else { return 0 }
        let documents = Double(documentCount ?? max(1, (pageCount + 2) / 3))
        var seconds = readSeconds * Self.localReadCalibration
            + pages * (Self.localOutputSeconds + visionShare * Self.visionReadSeconds)
        if features.groupsDocuments, models.contains(.segmenter) {
            let windows = max(1, ceil(pages / 3))  // approximately a window every three pages
            if pages > 1 { seconds += windows * (288.02 / 18) }
        }
        if features.tagging.llmTags {
            seconds += documents * (709.33 / 17)  // tags, dates, supported fields and their writes
        } else if features.dating {
            // Separate local image dating measurement when the tags are switched off.
            seconds += documents * (table?.stage("dating")?.route("qwen3-vl-8b-image-mac")?.secondsPerUnit ?? 12.05)
        }
        if features.naming, models.contains(.gemma) {
            // The full run checked all successful pages with Gemma. Today's fast detector can
            // avoid calls, so use this as a cautious allowance rather than promising a hit rate.
            seconds += pages * ((623.61 + 10.51) / 50)
        }
        return seconds
    }

    func hours(readerHours: Double, mode: QuickStartChoice,
               tool: LocalAgentTool? = nil, answers: SettingsAnswers, table: SettingsRouteTable,
               models: Set<LocalAIPlan.Model>, visionShare: Double = 0) -> Double {
        let pages = Double(answers.pages)
        let documents = Double(answers.documentCount)
        let readSeconds = readerHours * 3600
        var seconds: Double
        switch mode {
        case .fastFree:
            // Built-in Vision reads and files. Automatic AI subject tags need a capable reader.
            seconds = visionSeconds(pages: answers.pages)
        case .higherAccuracyMac:
            seconds = localBatchSeconds(pages: answers.pages, documents: answers.documentCount,
                                        readSeconds: readSeconds, table: table, models: models,
                                        visionShare: visionShare)
        case .subscription, .cloudAPI:
            // The comparison table uses three overlapping requests. The subscription CLI reads
            // `LocalAgentConfig.defaultConcurrencyCap` pages at a time (S-354). Keep the local filing
            // component separate from network time.
            let cliCalls = Double(LocalAgentConfig.defaultConcurrencyCap)
            seconds = (mode == .subscription ? readSeconds * 3 / cliCalls : readSeconds) + pages * Self.visionOutputSeconds
            if features.groupsDocuments {
                // Use the measured gateway date path as a proxy for the document metadata pass.
                // Provider latency and which fields run will vary.
                let metadataSeconds = table.stage("dating")?.route("gemini3.7-flash-route")?.secondsPerUnit ?? 5.64
                seconds += documents * metadataSeconds / (mode == .subscription ? cliCalls : 3)
                if mode == .subscription, let tool, pages > 1 {
                    // Gemini adds no grouping time: the app's Gemini grouping voter needs an API key
                    // (`RunSegmentation` route(for: .gemini)), so a plan reached only through `agy` proposes no groups
                    // remotely; `SegmentationApproach.preselect` falls back to manual, or to the local segmenter only
                    // when its weights are already installed (this subscription plan downloads none).
                    let segmenter: String? = switch tool {
                    case .claude: "claude-sonnet5.5"
                    case .codex: "chatgpt-gpt6.2-sol"
                    case .gemini: nil
                    }
                    if let segmenter, let pace = table.stage("segmentation")?.route(segmenter)?.secondsPerUnit {
                        seconds += pages * pace
                    }
                }
            }
            if features.naming { seconds += pages * (10.51 / 50) }  // collection-name allowance
        }
        return seconds / 3600
    }

    var note: String {
        let basis = "Estimates use Process Files timings on an M3 Pro (18 GB). They include rotation, reading, and writing PDFs, plus available automatic grouping, dates and tags. Apple Vision’s estimate covers reading and filing without those automatic features. Time spent reviewing, downloading, or waiting for subscription resets is separate."
        if scalesVision { return basis + " Apple Vision reading is extrapolated to this Mac’s OCR worker count." }
        if chip != "Apple M3 Pro" { return basis + " Local timings use the M3 Pro as a reference for this Mac." }
        return basis
    }
}
