import Foundation

// MARK: - Collection Segment

struct CollectionSegment {
    let collectionName: String
    /// Source image URLs belonging to this collection, in order
    var fileURLs: [URL]
}

// MARK: - Collection Segmenter

@MainActor
class CollectionSegmenter {

    /// Segment files into collections based on box labels.
    ///
    /// 1. Identify box_label images and extract collection names via LLM.
    /// 2. Group consecutive images under the current collection.
    /// 3. Merge segments that share the same collection name (even if non-contiguous).
    func segment(
        files: [URL],
        classifications: [DocumentClassification?],
        texts: [String],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil,
        savedExtractions: [String: String] = [:],
        savedClusters: [String: [String: String]] = [:],
        onExtraction: ((String, String) -> Void)? = nil,
        onCluster: ((String, [String: String]) -> Void)? = nil,
        onStatus: @escaping (String) -> Void
    ) async -> [CollectionSegment] {
        guard !files.isEmpty else { return [] }

        // Step 1: Extract collection names for every box_label image
        var boxNames: [Int: String] = [:]  // index -> raw extracted name
        var boxIndices: [Int] = []

        for i in 0..<files.count {
            let cls = i < classifications.count ? classifications[i] : nil
            if cls == .boxLabel {
                boxIndices.append(i)
            }
        }

        if boxIndices.isEmpty {
            // No boxes found — put everything in a single unnamed collection
            return [CollectionSegment(collectionName: "Uncategorized", fileURLs: files)]
        }

        onStatus("Extracting collection names from \(boxIndices.count) box images…")

        for (attempt, idx) in boxIndices.enumerated() {
            let text = idx < texts.count ? texts[idx] : ""
            let key = OCRProcessor.collectionExtractionKey(text: text, provider: provider, model: model)
            let name: String
            if let cached = savedExtractions[key] {
                name = cached
            } else {
                let extracted = await extractCollectionName(
                    from: text, provider: provider, model: model,
                    thinkingLevel: thinkingLevel, apiKey: apiKey,
                    gatewayConfig: gatewayConfig, localAgent: localAgent
                )
                name = extracted.name
                if extracted.answered { onExtraction?(key, name) }
            }
            boxNames[idx] = name
            onStatus("Identified collection \(attempt + 1)/\(boxIndices.count): \(name)")
        }

        // Step 2: Normalize names — ask LLM to cluster if we have multiple unique names
        let uniqueRawNames = Array(Set(boxNames.values))
        let canonicalMap: [String: String]
        if uniqueRawNames.count > 1 {
            let clusterKey = OCRProcessor.collectionClusterKey(names: uniqueRawNames, provider: provider, model: model)
            if let cached = savedClusters[clusterKey] {
                canonicalMap = cached
            } else {
                onStatus("Resolving \(uniqueRawNames.count) collection names…")
                let clustered = await clusterCollectionNames(
                    uniqueRawNames, provider: provider, model: model,
                    thinkingLevel: thinkingLevel, apiKey: apiKey,
                    gatewayConfig: gatewayConfig, localAgent: localAgent
                )
                canonicalMap = clustered.map
                if clustered.answered { onCluster?(clusterKey, canonicalMap) }
            }
        } else {
            let single = uniqueRawNames.first ?? "Unknown"
            canonicalMap = [single: single]
        }

        // Map each box index to its canonical collection name
        for (idx, rawName) in boxNames {
            boxNames[idx] = canonicalMap[rawName] ?? rawName
        }

        // Step 3: Assign each file to a collection based on preceding box
        // Files before the first box go into the first box's collection
        var assignments: [(url: URL, collection: String)] = []
        var currentCollection = boxNames[boxIndices[0]] ?? "Unknown"

        for i in 0..<files.count {
            if let name = boxNames[i] {
                currentCollection = name
            }
            assignments.append((url: files[i], collection: currentCollection))
        }

        // Step 4: Merge into CollectionSegments, preserving file order within each collection
        var collectionOrder: [String] = []
        var collectionFiles: [String: [URL]] = [:]

        for assignment in assignments {
            if collectionFiles[assignment.collection] == nil {
                collectionOrder.append(assignment.collection)
                collectionFiles[assignment.collection] = []
            }
            collectionFiles[assignment.collection]!.append(assignment.url)
        }

        return collectionOrder.map { name in
            CollectionSegment(collectionName: name, fileURLs: collectionFiles[name] ?? [])
        }
    }

    /// Extract a collection/archive name from the OCR text of a box label image.
    private func extractCollectionName(
        from boxText: String,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil
    ) async -> (name: String, answered: Bool) {
        guard !boxText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ("Unknown", false)
        }

        let prompt = """
        You are analyzing the OCR text from a photograph of an archival storage box label.
        Extract ONLY the collection or archive name (the name of the person or organization whose papers are in this box).

        Do NOT include:
        - Library names (e.g. "Baker Library", "Hoover Institution")
        - Box numbers (e.g. "Box 104", "Box 5 of 12")
        - Accession numbers
        - Date ranges
        - Call numbers or MSS numbers
        - Words like "Special Collections" or "Archives"

        OCR text from box label:
        ---
        \(boxText.prefix(2000))
        ---

        FORMATTING RULES:
        - Use Title Case (capitalize each major word): "Joel Dean Papers" not "joel dean papers" or "JOEL DEAN PAPERS"
        - Replace ampersands with "and": "Deaver and Hannaford" not "Deaver & Hannaford"
        - Replace all special characters with words (e.g. "/" with "and", "#" with "Number")
        - Keep it clean and readable

        Respond with ONLY the collection name, nothing else. For example: "Joel Dean Papers" or "Deaver and Hannaford" or "Papers of Richard Herrnstein"
        """

        do {
            let response = try await callLLM(prompt: prompt, provider: provider, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey, gatewayConfig: gatewayConfig, localAgent: localAgent)
            let raw = response.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let name = Self.normalizeCollectionName(raw)
            return name.isEmpty ? ("Unknown", false) : (name, true)
        } catch {
            return ("Unknown", false)
        }
    }

    /// Given a list of raw extracted collection names, ask the LLM to cluster them
    /// into canonical names (handling variations like case, whitespace, abbreviations).
    private func clusterCollectionNames(
        _ names: [String],
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil
    ) async -> (map: [String: String], answered: Bool) {
        let nameList = names.enumerated().map { "\($0.offset + 1). \"\($0.element)\"" }.joined(separator: "\n")

        let prompt = """
        You have the following collection names extracted from archival box labels. Some may refer to the same collection but with slight variations (different casing, extra whitespace, abbreviations, etc.).

        \(nameList)

        Group these into unique collections. For each group, pick the best canonical name.

        FORMATTING RULES for canonical names:
        - Use Title Case (capitalize each major word)
        - Replace ampersands with "and"
        - Replace all special characters with words
        - Keep names clean and readable

        Respond with ONLY a valid JSON object mapping each input name to its canonical name. Example:
        {
          "Joel Dean Papers": "Joel Dean Papers",
          "joel dean papers": "Joel Dean Papers",
          "DEAVER & HANNAFORD": "Deaver and Hannaford",
          "Deaver & Hannaford": "Deaver and Hannaford"
        }

        If all names are already unique and distinct collections, map each to itself (with corrected formatting).
        Respond with ONLY the JSON object.
        """

        do {
            let response = try await callLLM(prompt: prompt, provider: provider, model: model, thinkingLevel: thinkingLevel, apiKey: apiKey, gatewayConfig: gatewayConfig, localAgent: localAgent)
            return parseClusterResponse(response, names: names)
        } catch {
            // Fallback: use trimmed, normalized names
            return (fallbackCluster(names), false)
        }
    }

    private func parseClusterResponse(_ raw: String, names: [String]) -> (map: [String: String], answered: Bool) {
        var jsonStr = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if jsonStr.hasPrefix("```") {
            let lines = jsonStr.components(separatedBy: .newlines)
            jsonStr = lines.dropFirst().dropLast().joined(separator: "\n")
        }
        if let start = jsonStr.firstIndex(of: "{"), let end = jsonStr.lastIndex(of: "}") {
            jsonStr = String(jsonStr[start...end])
        }

        guard let data = jsonStr.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
            return (fallbackCluster(names), false)
        }

        // Ensure every input name has a mapping, and normalize all canonical values
        var result: [String: String] = [:]
        for (key, value) in dict {
            result[key] = Self.normalizeCollectionName(value)
        }
        for name in names where result[name] == nil {
            result[name] = Self.normalizeCollectionName(name)
        }
        return (result, true)
    }

    /// Simple fallback clustering: trim whitespace, case-insensitive grouping.
    private func fallbackCluster(_ names: [String]) -> [String: String] {
        var groups: [String: String] = [:]  // lowercased-trimmed -> first normalized occurrence
        var result: [String: String] = [:]

        for name in names {
            let key = Self.normalizeCollectionName(name).lowercased()
            if let canonical = groups[key] {
                result[name] = canonical
            } else {
                let normalized = Self.normalizeCollectionName(name)
                groups[key] = normalized
                result[name] = normalized
            }
        }
        return result
    }

    // MARK: - Name Normalization

    /// Normalize a collection name: title case, replace special characters with words.
    static func normalizeCollectionName(_ name: String) -> String {
        var result = name.trimmingCharacters(in: .whitespacesAndNewlines)

        // Replace special characters with words
        result = result.replacingOccurrences(of: "&", with: "and")
        result = result.replacingOccurrences(of: "/", with: "and")
        result = result.replacingOccurrences(of: "#", with: "Number ")
        result = result.replacingOccurrences(of: "@", with: "at")

        // Collapse multiple spaces
        while result.contains("  ") {
            result = result.replacingOccurrences(of: "  ", with: " ")
        }

        // Title Case: capitalize first letter of each word, lowercase the rest,
        // but keep short words like "of", "the", "and", "in" lowercase (unless first word)
        let lowercaseWords: Set<String> = ["of", "the", "and", "in", "for", "to", "a", "an", "on", "at", "by"]
        let words = result.components(separatedBy: " ")
        let titleCased = words.enumerated().map { (index, word) -> String in
            guard !word.isEmpty else { return word }
            let lower = word.lowercased()
            if index > 0 && lowercaseWords.contains(lower) {
                return lower
            }
            return lower.prefix(1).uppercased() + lower.dropFirst()
        }
        result = titleCased.joined(separator: " ")

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A collection name is used both as a directory name and inside each numbered filename.
    static func isFilingName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let separators = CharacterSet(charactersIn: "/\\:")
        return !trimmed.isEmpty && trimmed != "." && trimmed != ".."
            && !name.unicodeScalars.contains { separators.contains($0) || $0.properties.generalCategory == .control }
    }

    // MARK: - Organize Output

    /// Create collection folders and move/rename output PDFs and JSONs into them.
    /// PDFs are renamed with sequential numbering: "000001 Collection Name.pdf"
    /// JSON files are similarly renamed: "000001 Collection Name.json"
    /// - Parameter exportedImageMap: source-URL → its per-page exported original image URL, captured
    ///   BEFORE document merging (which repoints `outputURLMap` to a single merged PDF and so loses the
    ///   per-page image names). Also carries collision-renamed images whose base no longer matches the PDF.
    /// - Returns: each moved output PDF's new place (old URL → new URL), so a later step can find it
    ///   (W47.ct-processor-capture: the container file names a box or folder label by its filed name).
    @discardableResult
    func organizeOutput(
        collections: [CollectionSegment],
        outputDirectory: URL,
        outputURLMap: [URL: URL],
        moveSiblingImages: Bool,
        exportedImageMap: [URL: URL] = [:],
        planMoves: ((URL, [OutputFileSafety.ArtifactMove]) -> Void)? = nil
    ) throws -> [URL: URL] {
        let fm = FileManager.default
        var movedPDFs: [URL: URL] = [:]
        var reservedNumbers: [URL: Int] = [:]
        func occupied(_ url: URL) -> Bool {
            func exists(_ path: String) -> Bool {
                fm.fileExists(atPath: path) || (try? fm.destinationOfSymbolicLink(atPath: path)) != nil
            }
            return exists(url.path)
                || (planMoves != nil && url.pathExtension == "pdf" && exists(url.appendingPathExtension("archivesuite.json").path))
        }
        func execute(_ artifacts: [OutputFileSafety.ArtifactMove], pdf: URL) throws {
            if let planMoves { planMoves(pdf, artifacts) }
            else { try OutputFileSafety.relocateArtifactSet(artifacts) }
        }

        // Check every collection before creating folders or moving the first output.
        let folders = try collections.map { collection -> URL in
            guard Self.isFilingName(collection.collectionName) else {
                throw CocoaError(.fileWriteInvalidFileName,
                                 userInfo: [NSLocalizedDescriptionKey: "A collection name must be a single folder name."])
            }
            return try filingDirectory(named: collection.collectionName, in: outputDirectory, fm: fm)
        }
        for (collection, folderURL) in zip(collections, folders) {
            if planMoves == nil { try fm.createDirectory(at: folderURL, withIntermediateDirectories: true) }

            // Move/rename PDFs and JSONs. A merged multi-page document has several source URLs that map
            // to the SAME output PDF; move it once and only advance the sequence number on an actual
            // move, so numbering stays contiguous (no gaps from the skipped duplicates).
            // Continue numbering from any existing numbered files (five or six digits) so re-running a
            // collection into an existing output folder APPENDS instead of restarting at 000001 and
            // deleting/overwriting the earlier run.
            var movedCount = max(reservedNumbers[folderURL, default: 0],
                                 CollectionNumbering.highestLeadingNumber(in: folderURL, fm: fm))
            var movedOutputs = Set<URL>()
            // Pre-build reverse map (output PDF → source URLs) to avoid O(n²) filter per merged doc.
            var pdfToSources = [URL: [URL]]()
            if moveSiblingImages {
                for src in collection.fileURLs {
                    if let pdf = outputURLMap[src] { pdfToSources[pdf, default: []].append(src) }
                }
            }
            for sourceURL in collection.fileURLs {
                guard let pdfURL = outputURLMap[sourceURL],
                      !movedOutputs.contains(pdfURL),
                      fm.fileExists(atPath: pdfURL.path) else { continue }
                movedOutputs.insert(pdfURL)

                // MERGED multi-page document + dual (image) output: several source pages map to this ONE
                // PDF, and each page also produced its own exported .jpg — named per PAGE (before merge
                // renamed the PDF), so they can't be found via the merged PDF's base name (that's why the
                // sibling-image search below misses them). Mirror `LiveCaptureProcessor.executePlans`'s
                // merged branch: number + move EACH page image, then give the single merged PDF the first
                // image's number. Threaded in via `exportedImageMap` because organizeOutput can't recover
                // the per-page names from the merged PDF alone. Moves only — never overwrites/deletes.
                if moveSiblingImages {
                    let pageSources = pdfToSources[pdfURL] ?? []
                    if pageSources.count > 1 {
                        let pageImages = try pageSources.map { source -> URL? in
                            guard let image = exportedImageMap[source], fm.fileExists(atPath: image.path) else {
                                if planMoves != nil { return nil }
                                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey:
                                    exportedImageMap[source]?.path ?? source.path])
                            }
                            return image
                        }
                        let mergedJSONName = pdfURL.deletingPathExtension().lastPathComponent + ".json"
                        let mergedJSONURL = (planMoves == nil ? outputDirectory : pdfURL.deletingLastPathComponent())
                            .appendingPathComponent(mergedJSONName)
                        let jsonFolder = fm.fileExists(atPath: mergedJSONURL.path)
                            ? try filingDirectory(named: "JSON Output", in: folderURL, fm: fm) : nil

                        // Reserve one contiguous range for every page image; the merged PDF/JSON share the
                        // first page's number. Preflight the full set so no old sidecar can be falsely paired.
                        var firstNumber = movedCount + 1
                        while true {
                            var taken = false
                            for (offset, image) in pageImages.enumerated() {
                                guard let image else { continue }
                                let number = firstNumber + offset
                                let base = "\(CollectionNumbering.format(number)) \(collection.collectionName)"
                                let ext = image.pathExtension.isEmpty ? "jpg" : image.pathExtension
                                if occupied(folderURL.appendingPathComponent(base + "." + ext)) {
                                    taken = true; break
                                }
                            }
                            let firstBase = "\(CollectionNumbering.format(firstNumber)) \(collection.collectionName)"
                            taken = taken || occupied(folderURL.appendingPathComponent(firstBase + ".pdf"))
                            if let jsonFolder {
                                taken = taken || occupied(jsonFolder.appendingPathComponent(firstBase + ".json"))
                            }
                            if !taken { break }
                            firstNumber += 1
                        }

                        var artifactMoves: [OutputFileSafety.ArtifactMove] = pageImages.enumerated().compactMap { offset, image in
                            guard let image else { return nil }
                            let number = firstNumber + offset
                            let base = "\(CollectionNumbering.format(number)) \(collection.collectionName)"
                            let ext = image.pathExtension.isEmpty ? "jpg" : image.pathExtension
                            return .init(source: image, destination: folderURL.appendingPathComponent(base + "." + ext))
                        }
                        let firstBase = "\(CollectionNumbering.format(firstNumber)) \(collection.collectionName)"
                        artifactMoves.append(.init(source: pdfURL,
                                                   destination: folderURL.appendingPathComponent(firstBase + ".pdf")))
                        if let jsonFolder {
                            artifactMoves.append(.init(source: mergedJSONURL,
                                destination: jsonFolder.appendingPathComponent(firstBase + ".json")))
                        }
                        try execute(artifactMoves, pdf: pdfURL)
                        movedPDFs[pdfURL] = folderURL.appendingPathComponent(firstBase + ".pdf")
                        movedCount = firstNumber + pageImages.count - 1
                        continue
                    }
                }

                // Locate the optional JSON and exported image BEFORE selecting a sequence number so every
                // destination can be preflighted together. `exportedImageMap` is authoritative when present:
                // collision-safe export may intentionally give the image a different base from the PDF.
                let jsonName = pdfURL.deletingPathExtension().lastPathComponent + ".json"
                let jsonURL = (planMoves == nil ? outputDirectory : pdfURL.deletingLastPathComponent()).appendingPathComponent(jsonName)
                let jsonFolder = fm.fileExists(atPath: jsonURL.path)
                    ? try filingDirectory(named: "JSON Output", in: folderURL, fm: fm) : nil
                var imageURL: URL?
                if moveSiblingImages {
                    if let tracked = exportedImageMap[sourceURL] {
                        if fm.fileExists(atPath: tracked.path) { imageURL = tracked }
                        else if planMoves == nil {
                            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: tracked.path])
                        }
                    } else {
                        let imgBase = pdfURL.deletingPathExtension().lastPathComponent
                        imageURL = ImageEncoding.acceptedImageExtensions.lazy
                            .map { pdfURL.deletingLastPathComponent().appendingPathComponent(imgBase + "." + $0) }
                            .first { fm.fileExists(atPath: $0.path) }
                    }
                }

                // Continue from the existing highest number, but also check every extension. A stale JSON
                // sidecar can occupy a number that is absent from the top-level folder; skip it rather than
                // deleting it. The same preflight closes races/partial-recovery collisions without overwrite.
                var sequence = movedCount + 1
                var newBaseName = ""
                var destPDF: URL
                var destJSON: URL?
                var destImage: URL?
                while true {
                    let seqNum = CollectionNumbering.format(sequence)
                    newBaseName = "\(seqNum) \(collection.collectionName)"
                    destPDF = folderURL.appendingPathComponent(newBaseName + ".pdf")
                    destJSON = jsonFolder?.appendingPathComponent(newBaseName + ".json")
                    destImage = imageURL.map {
                        let ext = $0.pathExtension.isEmpty ? "jpg" : $0.pathExtension
                        return folderURL.appendingPathComponent(newBaseName + "." + ext)
                    }
                    let taken = occupied(destPDF) || destJSON.map(occupied) == true || destImage.map(occupied) == true
                    if !taken { break }
                    sequence += 1
                }
                movedCount = sequence

                var artifactMoves = [OutputFileSafety.ArtifactMove(source: pdfURL, destination: destPDF)]
                if let destJSON {
                    artifactMoves.append(.init(source: jsonURL, destination: destJSON))
                }
                if let imageURL, let destImage {
                    artifactMoves.append(.init(source: imageURL, destination: destImage))
                }
                try execute(artifactMoves, pdf: pdfURL)
                movedPDFs[pdfURL] = destPDF
            }
            reservedNumbers[folderURL] = movedCount
        }
        return movedPDFs
    }

    /// Existing destination directories must be real children, including the optional JSON directory.
    private func filingDirectory(named name: String, in parent: URL, fm: FileManager) throws -> URL {
        let directory = parent.appendingPathComponent(name, isDirectory: true)
        var isDirectory: ObjCBool = false
        let exists = fm.fileExists(atPath: directory.path, isDirectory: &isDirectory)
        guard (try? fm.destinationOfSymbolicLink(atPath: directory.path)) == nil,
              !exists || isDirectory.boolValue else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [
                NSFilePathErrorKey: directory.path,
                NSLocalizedDescriptionKey: "The filing destination must be a regular folder inside the selected output folder."
            ])
        }
        return directory
    }

    // MARK: - LLM Calls

    // Segmentation uses maxTokens 256 / timeout 60 s (see LLMTextClient — the shared request path).
    private func callLLM(
        prompt: String,
        provider: LLMProvider,
        model: LLMModel,
        thinkingLevel: ThinkingLevel?,
        apiKey: String,
        gatewayConfig: GatewayConfig? = nil,
        localAgent: LocalAgentConfig? = nil
    ) async throws -> String {
        try await LLMTextClient.complete(prompt: prompt, provider: provider, model: model,
                                         thinkingLevel: thinkingLevel, apiKey: apiKey,
                                         gatewayConfig: gatewayConfig, localAgent: localAgent, maxTokens: 256, timeout: 60)
    }
}
