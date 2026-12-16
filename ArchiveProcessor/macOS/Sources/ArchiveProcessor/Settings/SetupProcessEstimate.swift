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

    func hours(readerHours: Double, mode: QuickStartChoice,
               tool: LocalAgentTool? = nil, answers: SettingsAnswers, table: SettingsRouteTable,
               models: Set<LocalAIPlan.Model>, visionShare: Double = 0) -> Double {
        let pages = Double(answers.pages)
        let documents = Double(answers.documentCount)
        let readSeconds = readerHours * 3600
        let visionRead = 1.065  // Includes orientation and image preparation in the Vision run.
        let visionOutput = 2.33
        let localReadCalibration = (1454.95 / 50) / 23.5  // LightOnOCR-3 app run / standalone panel
        let localOutput = (166.09 + 7.35 + 1.63) / 50
        var seconds: Double
        switch mode {
        case .fastFree:
            // Built-in Vision reads and files. Automatic AI subject tags need a capable reader.
            seconds = pages * (visionRead * visionTimeFactor + visionOutput)
        case .higherAccuracyMac:
            seconds = readSeconds * localReadCalibration + pages * (localOutput + visionShare * visionRead)
            if features.groupsDocuments, models.contains(.segmenter) {
                let windows = max(1, ceil(pages / 3))  // approximately a window every three pages
                if pages > 1 { seconds += windows * (288.02 / 18) }
            }
            if features.tagging.llmTags {
                seconds += documents * (709.33 / 17)  // tags, dates, supported fields and their writes
            } else if features.dating {
                // Separate local image dating measurement when the tags are switched off.
                seconds += documents * (table.stage("dating")?.route("qwen3-vl-8b-image-mac")?.secondsPerUnit ?? 12.05)
            }
            if features.naming, models.contains(.gemma) {
                // The full run checked all successful pages with Gemma. Today's fast detector can
                // avoid calls, so use this as a cautious allowance rather than promising a hit rate.
                seconds += pages * ((623.61 + 10.51) / 50)
            }
        case .subscription, .cloudAPI:
            // The comparison table uses three overlapping requests. The subscription CLI limits
            // in-flight OCR to two. Keep the local filing component separate from network time.
            seconds = (mode == .subscription ? readSeconds * 1.5 : readSeconds) + pages * visionOutput
            if features.groupsDocuments {
                // Use the measured gateway date path as a proxy for the document metadata pass.
                // Provider latency and which fields run will vary.
                let metadataSeconds = table.stage("dating")?.route("gemini3.7-flash-route")?.secondsPerUnit ?? 5.64
                seconds += documents * metadataSeconds / (mode == .subscription ? 2 : 3)
                if mode == .subscription, let tool, pages > 1 {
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
