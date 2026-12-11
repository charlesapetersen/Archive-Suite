#if DEBUG // W40.a5: a test driver/contract, compiled out of Release
import AppKit
import Foundation
import os
import VisionOCRKit

/// Key-free, no-network contract for W46.post-read-quality-flag: the weighted confidence and its cut, the flag riding
/// on the result through a reclassification and a save, the run's summary and history naming the flagged pages, and
/// Apple Vision leaving a clean page unflagged. Every file is in one temporary directory.
///
/// Run via `scripts/test-read-quality-flag.sh`.
@MainActor
enum ReadQualityFlagTestDriver {
    nonisolated static let envKey = "READQUALITY_TEST"
    private static var didRun = false

    static func runIfRequested() {
        guard !didRun, ProcessInfo.processInfo.environment[envKey] == "1" else { return }
        didRun = true
        Task { await run() }
    }

    static func run() async {
        var results: [String] = []
        func check(_ name: String, _ condition: Bool) {
            results.append("\(condition ? "PASS" : "FAIL"): \(name)")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("APReadQuality-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 1. The weighted confidence and the cut.
        typealias F = ReadQualityFlag
        let sure = String(repeating: "a", count: 97), unsure = String(repeating: "b", count: 3)
        check("1 the confidence is weighted by characters",
              abs((F.weightedConfidence([(sure, 1), (unsure, 0.5)]) ?? 0) - 0.985) < 1e-9)
        check("1 no characters, no confidence", F.weightedConfidence([]) == nil && F.weightedConfidence([("", 0.3)]) == nil)
        check("1 the cut is the fitted one", F.flagBelow == 0.9815)
        check("1 a page read with confidence is not flagged", F.assess([(sure, 1), ("cc", 0.5)]) == nil)   // 0.98990
        let flagged = F.assess([(sure, 1), (String(repeating: "d", count: 5), 0.5)])                         // 0.97549
        check("1 a page with more unsure text is flagged",
              flagged != nil && abs((flagged?.visionConfidence ?? 0) - 0.975490) < 1e-5 && flagged?.disagreement == nil)
        check("1 just under the cut is flagged, at it is not",
              F.assess([("x", 0.9814)]) != nil && F.assess([("x", 0.9815)]) == nil)

        var fast = VisionOCRSettings.default; fast.usesFastRecognition = true
        var floor = VisionOCRSettings.default; floor.minimumConfidence = 0.5
        var german = VisionOCRSettings.default; german.languages = ["de-DE"]
        check("1 the cut applies under the settings it was fitted with", F.applies(to: .default))
        check("1 and not under fast recognition, a confidence floor or other languages",
              !F.applies(to: fast) && !F.applies(to: floor) && !F.applies(to: german))

        // 2. The flag on the result.
        let read = OCRResult(text: "t", classification: .documentStart, errorMessage: nil, errorCode: nil, readPoorly: flagged)
        check("2 the result carries it", read.readPoorly == flagged)
        check("2 it survives a reclassification and a turn",
              read.with(classification: .documentContinuation, rotationDegrees: 90).readPoorly == flagged)
        check("2 a failed result carries none",
              OCRResult(text: nil, classification: nil, errorMessage: "x", errorCode: "500", readPoorly: flagged).readPoorly == nil)
        let coded = try? JSONDecoder().decode(OCRResult.self, from: JSONEncoder().encode(read))
        check("2 it persists with the run's results", coded?.readPoorly == flagged)
        let legacy = #"{"text":"t","rotationDegrees":0}"#
        check("2 a result saved before it decodes as unflagged",
              (try? JSONDecoder().decode(OCRResult.self, from: Data(legacy.utf8)))?.readPoorly == nil)

        // 3. The run's summary and history.
        check("3 no jobs, no review targets", FlaggedOCRPage.pages(in: []).isEmpty)
        let processor = OCRProcessor()
        var good = OCRJob(sourceURL: root.appendingPathComponent("good.jpg"))
        good.status = .succeeded
        good.result = OCRResult(text: "t", classification: .documentStart, errorMessage: nil, errorCode: nil)
        var poor = OCRJob(sourceURL: root.appendingPathComponent("poor.jpg"))
        poor.status = .succeeded
        poor.result = read
        var unwritten = OCRJob(sourceURL: root.appendingPathComponent("unwritten.jpg"))
        unwritten.status = .failed
        unwritten.result = read
        var pdf = OCRJob(sourceURL: root.appendingPathComponent("book.pdf"))
        pdf.status = .succeeded
        pdf.result = read
        pdf.result?.flaggedPDFPages = FlaggedOCRPage.numbers(in: [good.result!, read, good.result!, read])
        processor.jobs = [good, poor, unwritten, pdf]
        let targets = FlaggedOCRPage.pages(in: processor.jobs)
        check("3 every flagged page of a succeeded file is named in source order",
              targets.map { $0.name() } == ["poor.jpg", "book.pdf, page 2", "book.pdf, page 4"])
        check("3 targets identify the job and page", targets.map(\.jobID) == [poor.id, pdf.id, pdf.id]
              && Set(targets.map(\.id)).count == 3)
        check("3 exact PDF page numbers survive a saved run",
              (try? JSONDecoder().decode(OCRResult.self, from: JSONEncoder().encode(pdf.result!)))?.flaggedPDFPages == [2, 4])
        check("3 the run status leaves flags to the review controls",
              processor.runDoneMessage(succeeded: 3, failed: 1) == "Done. 3 succeeded, 1 failed.")
        let snapshot = RunHistorySnapshot(
            startedAt: Date(), provider: .appleVision, gatewayConfig: nil, localAgent: nil, imageTokenProvider: nil,
            model: LLMModel.appleVisionModels[0], visionTextProvider: nil, visionTextModel: nil, batchMode: false,
            enableTagging: false, enableCollectionSegmentation: false, preOCRedInput: false, reOCRMultiPagePDF: false,
            mixedReOCR: false, sendPreviousImage: false, contextCharCount: 0, imageScale: 1, rotationMode: .agreement,
            fileCount: 3)
        check("3 the history counts them", snapshot.makeRun(succeeded: 3, readPoorly: 2).readPoorlyPages == 2)
        check("3 a run with none records none", snapshot.makeRun(succeeded: 3).readPoorlyPages == nil)

        // 4. Apple Vision on a clean page: read, and not flagged.
        if let page = makePage(at: root.appendingPathComponent("clean.jpg")) {
            let r = try? await VisionClient(settings: .default).ocr(imageURL: page)
            check("4 Vision reads the clean page", (r?.text?.count ?? 0) > 200)
            check("4 and does not flag it", r != nil && r?.readPoorly == nil)
        } else {
            check("4 the clean page was drawn", false)
        }

        // 5. W47.wh-read-flag-readers: another reader's disagreement with Vision.
        typealias D = ReadQualityDisagreement
        check("5 the bench's NES: the same text is 1, one letter in three is 2/3",
              D.similarity("abc", "abc") == 1 && abs(D.similarity("abc", "abd") - 2.0 / 3) < 1e-9 && D.similarity("", "") == 1)
        check("5 the edit distance is Levenshtein's", D.editDistance(Array("kitten"), Array("sitting")) == 3
              && D.editDistance([], Array("abc")) == 3 && D.editDistance(Array("ab"), []) == 2)
        check("5 typography, bullets and spacing are unified as the bench does",
              D.similarity("\u{201C}a\u{201D} \u{2013} b\n- item | x\u{2022}", "\"a\" - b * item   x*") == 1)
        check("5 a letter and its accent are one character either way", D.similarity("cafe\u{301}", "caf\u{E9}") == 1)
        check("5 the length is the longer text's", abs(D.similarity("abcd", "ab") - 0.5) < 1e-9)
        // Python works on code points: a mark after a space stays a word of its own, a quote under a mark is still
        // unified, and only a line feed opens a line for the bullet rule.
        check("5 a mark after a space is kept, as Python's split keeps it", D.normalized("a \u{301}b") == "a \u{301}b")
        check("5 a quote carrying a mark is still unified", D.normalized("\u{2019}\u{301}") == "'\u{301}")
        check("5 a dash opens a line only after a line feed",
              D.normalized("a\n- b") == "a * b" && D.normalized("a\u{2028}- b") == "a - b" && D.normalized("- b") == "* b")
        check("5 the four information separators split words, as in Python", D.normalized("a\u{1C}b") == "a b")

        func route(_ provider: LLMProvider, _ id: String, gateway: Bool = false, local: Bool = false) -> D.Route {
            D.Route(provider: provider, modelID: id, gateway: gateway, local: local)
        }
        check("5 LightOnOCR on this Mac has its rule, and not on a remote server or as a thinking variant",
              D.rule(for: route(.gemini, "lightonocr-3-4b-mlx8bit", gateway: true, local: true)) == D.lightOnOCR
                && D.rule(for: route(.gemini, "lightonocr-3", gateway: true)) == nil
                && D.rule(for: route(.gemini, "qwen/qwen3-vl-8b-thinking", gateway: true, local: true)) == nil)
        check("5 the Mac's Qwen3-VL 8B", D.rule(for: route(.gemini, "qwen/qwen3-vl-8b", gateway: true, local: true)) == D.qwenVL8Mac)
        check("5 a measured model through OpenRouter on its maker's endpoint has the model's rule",
              D.rule(for: route(.openrouter, "google/gemini-3.5-flash"))?.reader == "Gemini 3.5 Flash"
                && D.rule(for: route(.openrouter, "openai/gpt-5.4-mini"))?.reader == "GPT-5.4 mini"
                && D.rule(for: route(.openrouter, "anthropic/claude-sonnet-5.5")) == nil)
        let unflaggedRoutes = [
            route(.gemini, "gemini-3.8-flash"), route(.gemini, "gemini-3.1-pro"),
            route(.gemini, "gemini-3.5-flash-lite"), route(.openrouter, "google/gemini-3.8-flash"),
            route(.openrouter, "google/gemini-3.1-pro-preview"), route(.openrouter, "google/gemini-3.5-flash-lite"),
            route(.openrouter, "qwen/qwen3.8-flash"), route(.openrouter, "qwen/qwen3.6-27b"),
        ]
        check("5 owner call 24 removes the five cuts, including their maker aliases",
              unflaggedRoutes.allSatisfy { D.rule(for: $0) == nil })
        check("5 the four one-catch readers keep their cuts",
              D.rule(for: route(.gemini, "gemini-3.1-flash-lite"))?.flagAtOrAbove == 0.6978
                && D.rule(for: route(.openai, "gpt-5.4-mini"))?.flagAtOrAbove == 0.6721
                && D.rule(for: route(.openrouter, "qwen/qwen3.5-9b"))?.flagAtOrAbove == 0.6979
                && D.qwenVL8Mac.flagAtOrAbove == 0.7013)
        check("5 the Mac's Qwen3.5 9B under each server's name",
              ["mlx-community/Qwen3.5-9B-4bit", "qwen3.5:9b", "qwen/qwen3.5-9b"]
                .allSatisfy { D.rule(for: route(.gemini, $0, gateway: true, local: true)) == D.qwenMac })
        check("5 Gemini 3.7 Flash through a remote gateway, and not a local server of that name",
              D.rule(for: route(.gemini, "gemini-3.7-flash", gateway: true)) == D.gemini37Gateway
                && D.rule(for: route(.gemini, "gemini-3.7-flash", gateway: true, local: true)) == nil)
        check("5 a gateway model the bench did not read has no rule",
              D.rule(for: route(.gemini, "gw", gateway: true)) == nil
                && D.rule(for: route(.gemini, "qwen/qwen3.5-9b", gateway: true)) == nil)
        check("5 a direct route the bench did not read has no rule", D.rule(for: route(.openai, "gpt-5-nano")) == nil)
        for (provider, rules) in D.direct {
            for (id, rule) in rules {
                check("5 \(rule.reader) has its rule by its app id",
                      D.rule(for: route(provider, id)) == rule && D.rule(for: route(provider, id, gateway: true)) == nil)
            }
        }
        check("5 every cut is a disagreement between 0 and 1", D.all.allSatisfy { $0.flagAtOrAbove > 0 && $0.flagAtOrAbove <= 1 })

        let rule = D.lightOnOCR
        let base = String(repeating: "abcdefghij", count: 10)
        func text(differingIn n: Int) -> String { String(repeating: "z", count: n) + base.dropFirst(n) }
        let at = Int((rule.flagAtOrAbove * 100).rounded(.up)), under = at - 1
        check("5 a reading that disagrees at the cut is flagged, with its reader and what it was measured on",
              D.assess(readerText: text(differingIn: at), visionText: base, rule: rule)
                == ReadQualityFlag(visionConfidence: nil, disagreement: Double(at) / 100, reader: rule.reader,
                                   measuredOn: rule.measuredOn, measuredCatch: rule.measuredCatch))
        check("5 just under it is not", D.assess(readerText: text(differingIn: under), visionText: base, rule: rule) == nil)
        check("5 Vision reading nothing counts as total disagreement, as in the fit",
              D.assess(readerText: base, visionText: nil, rule: rule)?.disagreement == 1)

        let page = root.appendingPathComponent("page.jpg")
        D.visionOverride = { _, _ in .text(base) }
        defer { D.visionOverride = nil }
        let lightOn = route(.gemini, "lightonocr-3", gateway: true, local: true)
        func result(_ t: String?, secondReader: SecondReader? = nil, readPoorly: ReadQualityFlag? = nil) -> OCRResult {
            OCRResult(text: t, classification: .documentStart, errorMessage: t == nil ? "x" : nil, errorCode: nil,
                      secondReader: secondReader, readPoorly: readPoorly)
        }
        let far = text(differingIn: 90)
        check("5 the check flags a disagreeing page", await D.check(result(far), route: lightOn, imageURL: page)?.reader == rule.reader)
        check("5 and not an agreeing one", await D.check(result(base), route: lightOn, imageURL: page) == nil)
        let unruled = await D.check(result(far), route: route(.openai, "gpt-5-nano"), imageURL: page)
        let visionOwn = await D.check(result(far), route: route(.appleVision, "lightonocr"), imageURL: page)
        let agent = await D.check(result(far), route: nil, imageURL: page)
        check("5 nor a route with no rule, Vision's own, or the Local Agent", unruled == nil && visionOwn == nil && agent == nil)
        let failed = await D.check(result(nil), route: lightOn, imageURL: page)
        let already = await D.check(result(far, readPoorly: flagged), route: lightOn, imageURL: page)
        check("5 nor a failed page or one already flagged", failed == nil && already == nil)
        let second = SecondReader(provider: "Anthropic", model: "m", firstCode: "length", trigger: .failure)
        check("5 a second reader without a rule does not inherit the primary cut",
              await D.check(result(far, secondReader: second), route: lightOn, imageURL: page) == nil)
        let gpt = SecondReader(provider: "OpenAI", model: "GPT-5.4 mini", firstCode: "length", modelID: "gpt-5.4-mini")
        let gemini = route(.gemini, "gemini-3.5-flash")
        // 0.68 is above GPT's cut (0.6721) and below Gemini's (0.6847).
        let borderline = text(differingIn: 68)
        check("5 the fallback uses the second reader's cut",
              await D.check(result(borderline, secondReader: gpt), route: gemini, imageURL: page)?.reader == "GPT-5.4 mini")
        check("5 the same reading by the primary model stays below its cut",
              await D.check(result(borderline), route: gemini, imageURL: page) == nil)
        func imported(_ model: String, inRegions: Bool? = nil) -> OCRResult {
            OCRResult(text: far, classification: nil, errorMessage: nil, errorCode: nil,
                      imported: ImportedReading(source: "FarmShare", model: model, preset: "qwen3.6-27b",
                                                precision: nil, job: nil, kind: nil, readInRegions: inRegions))
        }
        check("5 an unmeasured cluster build does not inherit the preset or primary cut",
              await D.check(imported("Qwen/Qwen3.6-27B"), route: gemini, imageURL: page) == nil)
        check("5 the official FP8 import stays unflagged without the hosted reader's cut",
              await D.check(imported("Qwen/Qwen3.6-27B-FP8"), route: gemini, imageURL: page) == nil)
        check("5 a region-ordered import stays unflagged",
              await D.check(imported("Qwen/Qwen3.6-27B-FP8", inRegions: true), route: gemini, imageURL: page) == nil)
        var regions = result(far)
        regions.newspaperLayout = NewspaperLayoutRecord(regions: 3, requests: 3, coverage: 0.9, filled: true, fallback: nil)
        check("5 nor a newspaper page read in regions with no region comparison",
              await D.check(regions, route: lightOn, imageURL: page) == nil)
        // W49.proc-read-flag-newspaper-app: a page read in regions is compared with Vision on the same images, one cut.
        func inRegions(_ t: String, vision: String, comparedWith compared: String? = nil) -> OCRResult {
            var r = result(t)
            r.newspaperLayout = NewspaperLayoutRecord(regions: 3, requests: 4, coverage: 0.9, filled: true, fallback: nil,
                                                      visionCheck: .init(visionText: vision, readerText: compared ?? t))
            return r
        }
        let regionFlag = await D.check(inRegions(text(differingIn: 50), vision: base), route: nil, imageURL: page)
        check("5 a region reading far from Vision's crops is flagged at the one newspaper cut, whatever its route",
              regionFlag?.reader == "newspaper regions" && regionFlag?.measuredOn == nil && regionFlag?.measuredCatch == nil
                  && abs((regionFlag?.disagreement ?? 0) - 0.5) < 0.02)
        check("5 one under the cut is not",
              await D.check(inRegions(text(differingIn: 40), vision: base), route: route(.openai, "gpt-5-nano"), imageURL: page) == nil)
        check("5 nor one whose text a later reader replaced",
              await D.check(inRegions(far, vision: base, comparedWith: base), route: lightOn, imageURL: page) == nil)
        check("5 Vision reading none of the crops counts as total disagreement",
              await D.check(inRegions(base, vision: " \n"), route: lightOn, imageURL: page)?.disagreement == 1)
        check("5 the region check fires only at or above 0.45", D.assessRegions(disagreement: 0.45) != nil
              && D.assessRegions(disagreement: 0.4499) == nil && D.newspaperRegionCut == 0.45)
        let replaced = NewspaperLayoutRecord.combining(
            NewspaperLayoutRecord(regions: 2, requests: 2, coverage: 0.9, filled: false, fallback: nil),
            after: inRegions(far, vision: base).newspaperLayout)
        check("5 a second reader's layout never inherits the first reader's comparison", replaced?.visionCheck == nil)
        func newspaperReader(_ provider: LLMProvider, _ model: LLMModel) -> NewspaperPageReader? {
            (try? PageReaders.reader(provider: provider, model: model, apiKey: "k", thinkingLevel: nil)) as? NewspaperPageReader
        }
        check("5 every reader but Apple Vision compares its regions with Vision's",
              newspaperReader(.gemini, LLMModel.geminiModels[0])?.checksReading == true
                  && newspaperReader(.appleVision, LLMModel.appleVisionModels[0])?.checksReading == false)
        // W49.proc-s248-verify: Live Capture and Improve OCR never show the flag, so their readings take no Vision pass.
        let visionCalls = OSAllocatedUnfairLock(initialState: 0)
        D.visionOverride = { _, _ in visionCalls.withLock { $0 += 1 }; return .text(base) }
        let (offReader, offWhole, offRegions) = await D.$enabled.withValue(false) {
            (newspaperReader(.gemini, LLMModel.geminiModels[0])?.checksReading,
             await D.check(result(far), route: lightOn, imageURL: page),
             await D.check(inRegions(text(differingIn: 50), vision: base), route: nil, imageURL: page))
        }
        check("5 a route that never shows the flag builds no region comparison and runs no Vision check",
              offReader == false && offWhole == nil && offRegions == nil && visionCalls.withLock { $0 } == 0)
        D.visionOverride = { _, _ in .text(base) }
        var whole = result(far)   // every page the layout stage passes whole carries a record with no regions
        whole.newspaperLayout = NewspaperLayoutRecord(regions: 0, requests: 1, coverage: nil, filled: false, fallback: nil)
        check("5 but a page read whole is checked", await D.check(whole, route: lightOn, imageURL: page) != nil)
        // W49.proc-read-flag-newspaper-whole-app: a newspaper page read whole is compared with Vision on 3 x 3 tiles, by
        // NewsBench's bag-of-words F1, one cut. Expected figures are `ocr_scorers.newsbench(ref, hyp)['bowF1']`.
        let bowParity: [(String, String, Double)] = [
            ("The Daily News, 1912!", "the daily news 1912", 1.0), ("a a b", "a b b", 0.6666666666666666),
            ("", "", 1.0), ("", "x", 0.0), ("x", "", 0.0), ("Café ÉCOLE naïve", "cafe ecole naive", 0.0),
            ("Stra\u{DF}e \u{130}stanbul \u{FB01}ne \u{212A}elvin", "strasse istanbul fine kelvin", 0.2),
            ("WASHINGTON, Jan. 3.\u{2014}The Senate voted 52-41 to-day on the tariff bill; Mr. Smith (R., Ohio) objected.",
             "The Senate voted 52 41 today on the tariff bill. Mr Smith R Ohio objected WASHINGTON Jan 3", 0.918918918918919),
            ("price $1.25 per copy -- 10c Sunday", "Price 1 25 per cop 10 c Sunday sunday", 0.6250000000000001),
        ]
        check("5w bag-of-words F1 matches the bench's scorer",
              bowParity.allSatisfy { abs(D.bagOfWordsF1($0.0, $0.1) - $0.2) < 1e-12 })
        func boxes(_ w: Int, _ h: Int, _ g: Int) -> [[Int]] {
            D.tileBoxes(width: w, height: h, grid: g).map { [Int($0.minX), Int($0.minY), Int($0.maxX), Int($0.maxY)] }
        }
        check("5w the tiles are the bench's, edges rounded half to even",
              boxes(10, 7, 2) == [[0, 0, 5, 4], [5, 0, 10, 4], [0, 4, 5, 7], [5, 4, 10, 7]]
                  && boxes(5, 5, 2) == [[0, 0, 2, 2], [2, 0, 5, 2], [0, 2, 2, 5], [2, 2, 5, 5]]
                  && boxes(5297, 3528, 3)[1] == [1766, 0, 3531, 1176] && boxes(5297, 3528, 3)[8] == [3531, 2352, 5297, 3528]
                  && D.newspaperTileGrid == 3)
        check("5w the whole-page check fires only at or above 0.20",
              D.assessWhole(readerText: "a b c d e f g h", tileText: "a b c d e f x y")?.reader == "newspaper read whole"
                  && D.assessWhole(readerText: "a b c d e f g h i j", tileText: "a b c d e f g h i x") == nil
                  && D.assessWhole(readerText: "a", tileText: " \n")?.disagreement == 1 && D.newspaperWholeCut == 0.20)
        final class Seen: @unchecked Sendable {
            private let lock = NSLock()
            private var list: [String] = []
            var names: [String] { lock.withLock { list } }
            func add(_ name: String) { lock.withLock { list.append(name) } }
        }
        if let news = makePage(at: root.appendingPathComponent("news.jpg")) {
            let words = "the senate voted on the tariff bill to day and the house adjourned until monday next"
            let seen = Seen()
            D.visionOverride = { url, rotation in
                seen.add("\(url.lastPathComponent)@\(rotation)")
                return url.lastPathComponent == "tile-4.png" ? .text(words) : .nothing
            }
            var fellBack = result(words)
            fellBack.newspaperLayout = NewspaperLayoutRecord(regions: 0, requests: 1, coverage: nil, filled: false,
                                                             fallback: "the layout helper could not prepare the page")
            check("5w a newspaper page sent whole is compared with Vision's nine tiles in order, whatever its route",
                  await D.check(fellBack, route: nil, imageURL: news) == nil
                      && seen.names == (0..<9).map { "tile-\($0).png@0" })
            var marked = result(words + " " + String(repeating: "zz ", count: 10))
            marked.newspaperReadWhole = true
            let flag = await D.check(marked, route: route(.openai, "gpt-5-nano"), imageURL: news)
            check("5w one marked read whole is flagged past the cut, with no measured-on sentence",
                  flag?.reader == "newspaper read whole" && flag?.measuredOn == nil && flag?.measuredCatch == nil
                      && abs((flag?.disagreement ?? 0) - (1 - D.bagOfWordsF1(words, marked.text!))) < 1e-12)
            check("5w in place of the reader's own whole-page cut", await D.check(fellBack, route: lightOn, imageURL: news) == nil)
            check("5w but not Apple Vision's own reading", await D.check(marked, route: route(.appleVision, "macos-vision"),
                                                                       imageURL: news) == nil)
            var importedWhole = imported("Qwen/Qwen3.6-27B-FP8")
            importedWhole.newspaperReadWhole = true
            check("5w nor imported text", await D.check(importedWhole, route: nil, imageURL: news) == nil)
            D.visionOverride = { url, _ in url.lastPathComponent == "tile-7.png" ? .failed : .text(words) }
            check("5w a failed tile leaves no check", await D.check(marked, route: nil, imageURL: news) == nil)
            // A reading in another script keeps only its digits as words: a reader that wrote Korean over an English
            // scan (PaddleOCR-VL on one L9 page) is the poor reading the flag is for.
            var hangul = result("A. 보호농과 2회 창문 잡힙 1회 10회 10회")
            hangul.newspaperReadWhole = true
            D.visionOverride = { _, _ in .text(words) }
            check("5w a reading in another script over a Latin page is flagged",
                  await D.check(hangul, route: nil, imageURL: news)?.disagreement == 1)
            D.visionOverride = { _, _ in .nothing }
            check("5w Vision reading none of the tiles counts as total disagreement",
                  await D.check(fellBack, route: nil, imageURL: news)?.disagreement == 1)
            check("5w an image that cannot be cut leaves no check",
                  await D.check(marked, route: nil, imageURL: root.appendingPathComponent("missing.jpg")) == nil)
            // Real Vision on the tiles of a clean three-column page (the cuts in its gutters and between its lines, as
            // a newspaper's mostly are) keeps the words Vision reads on the whole page.
            D.visionOverride = nil
            let columns = makeColumnsPage(at: root.appendingPathComponent("columns.png"))
            let wholeVision = try? await VisionClient(settings: .default).ocr(imageURL: columns ?? news)
            let tiles = await D.tileVisionText(columns ?? news, rotationDegrees: 0)
            check("5w real Vision on the tiles keeps a clean column page's words (bag-of-words F1 over 0.9, not flagged)",
                  columns != nil && wholeVision?.text.map { D.bagOfWordsF1(tiles ?? "", $0) > 0.9 } == true
                      && D.assessWhole(readerText: wholeVision?.text ?? "", tileText: tiles ?? "") == nil)
            let leftover = (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path))?
                .filter { $0.hasPrefix("ap-newspaper-tiles-") } ?? []
            check("5w the tiles are removed", leftover.isEmpty)
            D.visionOverride = { _, _ in .text(base) }
        } else {
            check("5w the newspaper fixture page could be written", false)
        }
        var copied = result(base)
        copied.newspaperReadWhole = true
        let decoded = try? JSONDecoder().decode(OCRResult.self, from: JSONEncoder().encode(copied))
        check("5w the mark survives a turn, a save and a reload",
              copied.with(classification: .documentContinuation, rotationDegrees: 90).newspaperReadWhole == true
                  && decoded?.newspaperReadWhole == true && result(base).newspaperReadWhole == nil)
        let qwen27 = OpenRouterRoute.catalog.first { $0.model.id == "qwen/qwen3.6-27b" }?.model
        check("5w the reader that reads newspapers whole asks the page's kind to mark them",
              qwen27.map { (try? PageReaders.reader(provider: .openrouter, model: $0, apiKey: "k", thinkingLevel: nil))
                  is NewspaperWholeReader } == true
                  && qwen27.map { (try? PageReaders.reader(provider: .openrouter, model: $0, apiKey: "k", thinkingLevel: nil,
                                                          newspaperLayout: false)) is NewspaperWholeReader } == false)
        check("5 nor a blank reading", await D.check(result(" \n "), route: lightOn, imageURL: page) == nil)
        D.visionOverride = { _, _ in .nothing }
        check("5 Vision finding no text counts as total disagreement",
              await D.check(result(base), route: lightOn, imageURL: page)?.disagreement == 1)
        D.visionOverride = { _, _ in .failed }
        check("5 but Vision failing says nothing, so no flag", await D.check(result(far), route: lightOn, imageURL: page) == nil)
        D.visionOverride = { _, rotation in rotation == 90 ? .text(base) : .nothing }
        let turned = result(base).with(classification: .documentStart, rotationDegrees: 90)
        check("5 the Vision pass receives the run's clockwise correction",
              await D.check(turned, route: lightOn, imageURL: page) == nil)
        check("5 with no correction the same page disagrees",
              await D.check(result(base), route: lightOn, imageURL: page)?.disagreement == 1)
        D.visionOverride = nil

        // Real Vision on the clean page, against a reader that read it the same: not flagged.
        if let clean = makePage(at: root.appendingPathComponent("clean2.jpg")),
           let vision = try? await VisionClient(settings: .default).ocr(imageURL: clean), let same = vision.text {
            check("5 a reader that read the clean page as Vision did is not flagged",
                  await D.check(result(same), route: lightOn, imageURL: clean) == nil)
            check("5 one that read something else is",
                  await D.check(result(String(repeating: "Lorem ipsum dolor sit amet. ", count: 60)), route: lightOn,
                                imageURL: clean) != nil)
            let turnedURL = root.appendingPathComponent("sideways.png")
            if let image = ImageEncoding.orientedCGImage(url: clean),
               let sideways = ImageEncoding.rotate(image, byDegreesClockwise: 270),
               let png = NSBitmapImageRep(cgImage: sideways).representation(using: .png, properties: [:]),
               (try? png.write(to: turnedURL)) != nil {
                let corrected = result(same).with(classification: .documentStart, rotationDegrees: 90)
                check("5 Vision compares the corrected orientation and agrees",
                      await D.check(corrected, route: lightOn, imageURL: turnedURL) == nil)
                let different = result(far).with(classification: .documentStart, rotationDegrees: 90)
                check("5 a turned page still flags a truly different reading",
                      await D.check(different, route: lightOn, imageURL: turnedURL)?.reader == rule.reader)
            } else {
                check("5 the sideways fixture was written", false)
            }
        } else {
            check("5 Vision read the clean page", false)
        }

        // 6. Optional: parity with the bench's scorer on real readings. READQUALITY_PARITY names a JSON list of
        // {"vision", "reader", "nes"} the bench computed (`post_read_flag.py parity`); nothing is committed from it.
        if let path = ProcessInfo.processInfo.environment["READQUALITY_PARITY"],
           let data = FileManager.default.contents(atPath: path),
           let pairs = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            // W49.proc-read-flag-newspaper-whole-app: a pair with "bowf1" checks the bag-of-words F1 instead
            // (`post_read_flag_newspaper_whole_app.py parity`).
            let off = pairs.compactMap { p -> Double? in
                guard let v = p["vision"] as? String, let r = p["reader"] as? String else { return 1 }
                if let bow = p["bowf1"] as? Double { return abs(D.bagOfWordsF1(v, r) - bow) }
                guard let nes = p["nes"] as? Double else { return 1 }
                return abs(D.similarity(v, r) - nes)
            }
            check("6 the bench's scores on \(pairs.count) real readings, to 1e-6 (worst \(off.max() ?? -1))",
                  !pairs.isEmpty && off.allSatisfy { $0 < 1e-6 })
        }
        // 6b. Optional (W49.proc-read-flag-newspaper-whole-app): the app's own tile check on real pages. READQUALITY_TILES
        // names a file of image paths, one a line; READQUALITY_TILES_OUT receives Vision's joined tile text and the
        // seconds each page took, for `post_read_flag_newspaper_whole_app.py report`. Read-only on the images.
        if let path = ProcessInfo.processInfo.environment["READQUALITY_TILES"],
           let out = ProcessInfo.processInfo.environment["READQUALITY_TILES_OUT"],
           let list = try? String(contentsOfFile: path, encoding: .utf8) {
            D.visionOverride = nil
            var rows: [[String: Any]] = []
            for line in list.split(separator: "\n") where !line.isEmpty {
                let started = ContinuousClock.now
                let text = await D.tileVisionText(URL(fileURLWithPath: String(line)), rotationDegrees: 0)
                let took = started.duration(to: .now).components
                rows.append(["image": String(line), "text": text ?? NSNull(),
                             "seconds": Double(took.seconds) + Double(took.attoseconds) / 1e18])
            }
            let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
            check("6b the tile check read \(rows.count) pages", !rows.isEmpty
                  && rows.allSatisfy { !($0["text"] is NSNull) } && fm.createFile(atPath: out, contents: data))
        }

        // 7. W49.proc-vision-language-auto: no language chosen means Vision detects it.
        let suite = "APVisionLanguages-\(UUID().uuidString)"
        if let d = UserDefaults(suiteName: suite) {
            defer { d.removePersistentDomain(forName: suite) }
            check("7 an unset field is the default, en-US", VisionOCRSettings.fromDefaults(d).languages == ["en-US"])
            d.set("fr-FR, de-DE", forKey: DefaultsKeys.visionLanguages)
            check("7 named languages are kept in order", VisionOCRSettings.fromDefaults(d).languages == ["fr-FR", "de-DE"])
            d.set(" , ", forKey: DefaultsKeys.visionLanguages)
            check("7 separators without a language count as blank", VisionOCRSettings.fromDefaults(d).languages.isEmpty)
            d.set("", forKey: DefaultsKeys.visionLanguages)
            let none = VisionOCRSettings.fromDefaults(d)
            check("7 an emptied field is no language", none.languages.isEmpty)
            check("7 which is valid, and outside the read-poorly cut's fit", none.isValid && !F.applies(to: none))
            if let page = makePage(at: root.appendingPathComponent("french.jpg"),
                                   line: "Le comité s\u{2019}est réuni à Genève pour étudier le rapport, ligne") {
                let reader = try? PageReaders.reader(
                    provider: .appleVision, model: LLMModel.appleVisionModels[0],
                    apiKey: "", thinkingLevel: nil, visionSettings: none, newspaperLayout: false)
                let r = try? await reader?.read(PageReaderInput(imageURL: page))
                check("7 Vision with no language reads a French page with its accents",
                      (r?.text ?? "").contains("comité") && (r?.text ?? "").contains("Genève"))
            } else {
                check("7 the French page was drawn", false)
            }
        } else {
            check("7 a scratch defaults suite", false)
        }

        finish(results)
    }

    /// A page of dark text lines on white, upright.
    private static func makePage(
        at url: URL, line text: String = "The committee met on the fourth of March to consider the report, line"
    ) -> URL? {
        let size = NSSize(width: 850, height: 1100)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black]
        for line in 0..<30 {
            ("\(text) \(line)." as NSString)
                .draw(at: NSPoint(x: 60, y: 1040 - CGFloat(line) * 33), withAttributes: attrs)
        }
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return nil }
        try? data.write(to: url)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Three columns of short lines, none crossing the 3 x 3 grid's cuts (`ReadQualityDisagreement.tileBoxes`).
    private static func makeColumnsPage(at url: URL) -> URL? {
        let size = NSSize(width: 900, height: 1200)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill(); NSRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black]
        let words = ["senate", "tariff", "harbor", "council", "railway", "market", "weather", "mayor", "bridge", "school"]
        let cuts: [CGFloat] = [400, 800]
        for column in 0..<3 {
            for line in 0..<34 {
                let y = 1150 - CGFloat(line) * 33
                guard !cuts.contains(where: { $0 > y - 8 && $0 < y + 26 }) else { continue }
                let text = "\(words[(line + column) % 10]) \(words[(line * 3 + column) % 10]) \(line + 40 * column)"
                (text as NSString).draw(at: NSPoint(x: 30 + CGFloat(column) * 300, y: y), withAttributes: attrs)
            }
        }
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else { return nil }
        try? data.write(to: url)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func finish(_ results: [String]) {
        let passed = !results.contains { $0.hasPrefix("FAIL") }
        let report = (passed ? "ALL PASS\n" : "SOME FAILED\n") + results.joined(separator: "\n") + "\n"
        let output = ProcessInfo.processInfo.environment["READQUALITY_TEST_OUT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("archiveprocessor-read-quality.txt")
        try? Data(report.utf8).write(to: output, options: .atomic)
        NSLog("%@", report)
        exit(passed ? 0 : 1)
    }
}
#endif
