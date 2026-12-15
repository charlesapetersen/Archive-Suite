import Foundation
import ArchiveCore
import ProcessorCore

/// W49.proc-metadata-unified-apply: one call after OCR in place of the tagging, dating trace, names and item-field calls
/// (prompts.md §11). The prompt is the bench's lead request (`segbench/metadata_unified.lead_prompt`, which
/// `test_metadata_unified_app.py` compares with `template`): the document's text in the cloud window (all of it up to
/// 8,000 characters, else the first 6,000 and the last 2,000 around an omission marker, owner 2026-11-25), its
/// neighbours' openings, the dates a rule found in them, and the collection's numeric date order. On the measured route
/// (a remote gateway) it goes to Gemini 3.7 Flash with the page images, the first eight and the last two at 1,600 px,
/// the existing gateway configuration. Direct and OpenRouter runs use the selected model for text-only unified
/// metadata, with Gemini 4 Hydrogen as their Gemini default. The subscription pilot used images. A model on this Mac keeps the separate calls: the open-model row (Qwen3.6 27B, unified, no
/// images) lost the sender and the title against them (`segbench-results/metadata-unified.md`).
///
/// Every value the reply fills goes through the checks the separate calls' values went through: its date through
/// `DateRoute.decide` and `DateRoute.evidenceCheck` (as a trace reply, with the text this call sent as the context), its
/// names through `EntityExtractor.evidence` and `EntityRunPolicy`, its item fields through `ItemFieldPolicy`.
extension UnifiedMetadata {
    static let imageLongSide = ItemFieldExtractor.imageLongSide
    static let gatewayModel = DateRoute.gatewayModel
    /// Room for the JSON reply with its quotes after a reasoning model's thinking (the item-field call's cap).
    static let maxTokens = 8192
    static let timeout: TimeInterval = 180

    /// Marks a resume key as the one call's, so answers a journal kept from the separate calls are not reused for it.
    static let progressMark = "unified-metadata-v1"

    /// Whether a run on this backend makes the one call. A model on this Mac keeps the separate calls (above).
    static func applies(gateway: GatewayConfig?) -> Bool { gateway?.isLocalModel != true }

    // MARK: The call

    /// What one document needs for the call, gathered on the main actor.
    struct Input: Sendable {
        /// Every page's text, in order.
        let texts: [String]
        let near: [DateRoute.Neighbour]
        /// Every page's source image and the run's rotation correction, in order (the call sends `capped` of them).
        let pages: [(url: URL, rotation: Int)]
        var text: String { UnifiedMetadata.ownText(texts) }
    }

    struct Answer: Sendable {
        /// The reply's text; nil when the call failed.
        let raw: String?
        /// The measured route answered, with the page images.
        let measured: Bool
        /// Why the request failed or fell back to text, for the status line and the run log.
        let failure: String?
        /// Why the measured request could not be used, even if the text fallback also fails.
        var imageFailure: String? = nil
    }

    /// What one document's call settles, for Process Files and Live Capture alike: its tags, its date (the dating route
    /// on the reply's date, then the image pass where step 2 runs; `datingInput` nil when no date is routed), and,
    /// where the policies run them, its names and its gateway item fields. On the measured route the reply, read with the
    /// page images, supplies both; a reply the measured route did not give (its image call failed) supplies no item
    /// fields, so a resume asks again. Elsewhere the reply had no images: names keep their dedicated call, which measured
    /// better text only (`segbench-results/metadata-unified-lead.md`); a Mac item-field route is the caller's. `names`
    /// nil: no names are read. A failed image request still produces a warning when the text fallback answers.
    /// `proceed` is asked before each later call (the image pass, the dedicated names call): Live Capture's Clear ends
    /// a session the calls would otherwise still spend on.
    static func settle(_ input: Input, combinedText: String, backend: DateRoute.Backend, vocabulary: [String],
                       dayFirst: Bool, datingInput: DateRoute.Input?, imageEveryDocument: Bool,
                       datePolicy: ArchiveDatePolicy = ArchiveDatePolicy(),
                       datingEnabled: Bool = true,
                       gatewayItemFields: Bool, names base: EntityRunPolicy.Inputs?, localNameEligible: Bool,
                       proceed: @Sendable () async -> Bool = { true }) async
        -> (saved: SavedSegmentTags, failure: String?, usedTextFallback: Bool) {
        let answer = await DateRoute.$datePolicy.withValue(datePolicy) {
            await DateRoute.$dayFirst.withValue(dayFirst) {
                await ask(input, backend: backend, dayFirst: dayFirst, vocabulary: vocabulary, datingEnabled: datingEnabled)
            }
        }
        let reply = parse(answer.raw)
        let failure: String? = if reply == nil, answer.raw != nil {
            "the reply was not the tag JSON"
        } else {
            answer.failure
        }
        let usedTextFallback = reply != nil && answer.imageFailure != nil
        let parsedTags = DateRoute.$datePolicy.withValue(datePolicy) {
            reply.map { Self.tags($0, vocabulary: vocabulary) } ?? GeneratedTags(dateUncertain: true)
        }
        let tags = datingEnabled ? parsedTags : parsedTags.withoutInferredDate
        var dating: DateRoute.Decision? = nil
        if datingEnabled, let datingInput, !Task.isCancelled, await proceed() {
            // An unanswered call reads as an unparsed trace: the rule's explicit year stands (08-dating.md, "Fallback").
            let (reading, sent) = DateRoute.$datePolicy.withValue(datePolicy) {
                DateRoute.$dayFirst.withValue(dayFirst) {
                    (reply.map(trace) ?? DateRoute.Trace(), context(text: input.text, near: input.near))
                }
            }
            dating = await DateRoute.run(datingInput, trace: reading, measured: answer.measured, context: sent,
                                         backend: backend, imageEveryDocument: imageEveryDocument, dayFirst: dayFirst,
                                         policy: datePolicy, metadataImageFailure: answer.imageFailure)
        }
        var fields: ItemFieldResult? = nil
        if gatewayItemFields, !Task.isCancelled {
            let route = "Gateway · " + gatewayModel
            if let reply, answer.measured {
                fields = ItemFieldResult(route: route, outcome: .read(itemReading(reply)))
            } else {
                fields = ItemFieldResult(route: route, outcome: .failed(
                    answer.imageFailure ?? (answer.measured ? "the reply was not a JSON object" : "the image call failed")))
            }
        }
        let proposal = reply.flatMap { enclosure($0, text: input.text, near: input.near) }
        guard var inputs = base, !Task.isCancelled, await proceed() else {
            return (SavedSegmentTags(tags: tags, entities: nil, dating: dating, fields: fields, enclosure: proposal),
                    failure, usedTextFallback)
        }
        inputs.format = tags.format
        guard case .run(let run) = EntityRunPolicy.decide(inputs),
              !run.usesLocalFinder || (localNameEligible
                  && !combinedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else {
            return (SavedSegmentTags(tags: tags, entities: nil, dating: dating, fields: fields, enclosure: proposal),
                    failure, usedTextFallback)
        }
        let found: EntityResult
        if !run.usesLocalFinder, answer.measured, let reply {
            found = EntityResult(decision: run, outcome: .extracted(names(reply, text: input.text)))
        } else {
            found = await EntityExtractor.extract(text: combinedText, decision: run, provider: backend.provider,
                                                  model: backend.model, apiKey: backend.apiKey,
                                                  gatewayConfig: backend.gateway)
        }
        return (SavedSegmentTags(tags: tags, entities: found, dating: dating, fields: fields, enclosure: proposal),
                failure, usedTextFallback)
    }

    /// The measured request requires every selected page image. If encoding or the request fails, the backend's
    /// own model reads the text and the image failure is reported.
    static func ask(_ input: Input, backend: DateRoute.Backend, dayFirst: Bool, vocabulary: [String],
                    datingEnabled: Bool = true) async -> Answer {
        let prompt = prompt(text: input.text, near: input.near, dayFirst: dayFirst, vocabulary: vocabulary,
                            datingEnabled: datingEnabled)
        var imageFailure: String?
        if backend.measured, let gateway = backend.gateway {
            let selected = ItemFieldExtractor.capped(input.pages)
            let jpegs = selected.compactMap {
                ImageEncoding.uprightJPEG(url: $0.url, rotationDegrees: $0.rotation, longEdge: imageLongSide)
            }
            if selected.isEmpty {
                imageFailure = "the unified metadata image call was skipped because no page images were available"
            } else if jpegs.count != selected.count {
                imageFailure = "the unified metadata image call was skipped because a page image could not be encoded"
            } else {
                var content: [[String: Any]] = jpegs.map {
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + $0.base64EncodedString()]]
                }
                content.append(["type": "text", "text": prompt])
                if let raw = await DateRoute.gatewayChat(content: content, gateway: gateway, model: gatewayModel,
                                                         maxTokens: maxTokens, timeout: timeout) {
                    return Answer(raw: raw, measured: true, failure: nil)
                }
                imageFailure = "the unified metadata image call failed"
            }
        }
        do {
            let raw = try await LLMTextClient.complete(prompt: prompt, provider: backend.provider, model: backend.model,
                                                       thinkingLevel: nil, apiKey: backend.apiKey,
                                                       gatewayConfig: backend.gateway, localAgent: backend.localAgent,
                                                       maxTokens: maxTokens, timeout: timeout)
            return Answer(raw: raw, measured: false, failure: imageFailure, imageFailure: imageFailure)
        } catch {
            return Answer(raw: nil, measured: false, failure: TagGenerator.failureReason(error), imageFailure: imageFailure)
        }
    }
}
