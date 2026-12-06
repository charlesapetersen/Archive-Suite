import Foundation
import ArchiveCore

/// W49.proc-metadata-unified-apply: one call after OCR in place of the tagging, dating trace, names and item-field calls
/// (prompts.md §11). The prompt is the bench's lead request (`segbench/metadata_unified.lead_prompt`, which
/// `test_metadata_unified_app.py` compares with `template`): the document's text in the cloud window (all of it up to
/// 8,000 characters, else the first 6,000 and the last 2,000 around an omission marker, owner 2026-11-25), its
/// neighbours' openings, the dates a rule found in them, and the collection's numeric date order. On the measured route
/// (a remote gateway) it goes to Gemini 3.7 Flash with the page images, the first eight and the last two at 1,600 px,
/// the arm that cleared the lead trial (`segbench-results/metadata-unified-lead.md`); elsewhere it goes text only to
/// the run's own text route. A model on this Mac keeps the separate calls: the open-model row (Qwen3.6 27B, unified, no
/// images) lost the sender and the title against them (`segbench-results/metadata-unified.md`).
///
/// Every value the reply fills goes through the checks the separate calls' values went through: its date through
/// `DateRoute.decide` and `DateRoute.evidenceCheck` (as a trace reply, with the text this call sent as the context), its
/// names through `EntityExtractor.evidence` and `EntityRunPolicy`, its item fields through `ItemFieldPolicy`.
enum UnifiedMetadata {
    /// The cloud window (`metadata_unified.cloud_text`), in Unicode scalars as the bench counts a Python string.
    static let windowChars = 8000
    static let headChars = 6000
    static let tailChars = 2000
    static let omission = "\n\n[... middle of document omitted ...]\n\n"
    /// Each neighbour's opening, and P1's longer one (the enclosure question reads it).
    static let nearChars = 600
    static let previousChars = 1500
    static let imageLongSide = ItemFieldExtractor.imageLongSide
    static let gatewayModel = DateRoute.gatewayModel
    /// Room for the JSON reply with its quotes after a reasoning model's thinking (the item-field call's cap).
    static let maxTokens = 8192
    static let timeout: TimeInterval = 180

    /// Marks a resume key as the one call's, so answers a journal kept from the separate calls are not reused for it.
    static let progressMark = "unified-metadata-v1"

    /// Whether a run on this backend makes the one call. A model on this Mac keeps the separate calls (above).
    static func applies(gateway: GatewayConfig?) -> Bool { gateway?.isLocalModel != true }

    // MARK: The prompt

    static func window(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard scalars.count > windowChars else { return text }
        return String(String.UnicodeScalarView(scalars.prefix(headChars))) + omission
            + String(String.UnicodeScalarView(scalars.suffix(tailChars)))
    }

    /// The document's own text as the bench joins it (`item_fields_retruth.doc_text(d, marks=False)`): every page,
    /// trimmed, a blank line between.
    static func ownText(_ texts: [String]) -> String {
        texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "\n\n")
    }

    /// The opening of a neighbour the call sends: P1's longer, the others' `nearChars`.
    static func opening(_ n: DateRoute.Neighbour) -> String {
        DateRoute.scalarPrefix(n.text.trimmingCharacters(in: .whitespacesAndNewlines),
                               n.label == "P1" ? previousChars : nearChars)
    }

    /// The rule's pick in a neighbour's first `nearChars` (`metadata_unified.rule_dates`).
    static func rulePick(_ n: DateRoute.Neighbour) -> DateRoute.Candidate? {
        DateRoute.rulePick(DateRoute.candidates(n.text, limit: nearChars))
    }

    /// Neighbours in folder order, P3 P2 P1 N1 N2 N3.
    static func ordered(_ near: [DateRoute.Neighbour]) -> [DateRoute.Neighbour] {
        near.enumerated().sorted { (-$0.element.dist, $0.offset) < (-$1.element.dist, $1.offset) }.map(\.element)
    }

    static func nearBlock(_ near: [DateRoute.Neighbour]) -> String {
        near.isEmpty ? "(none)\n" : ordered(near).map { "[\($0.label)]\n\(opening($0))\n---\n" }.joined()
    }

    static func ruleDates(_ near: [DateRoute.Neighbour]) -> String {
        let lines = ordered(near).compactMap { n -> String? in
            rulePick(n).map { "[\(n.label)] \($0.year) (\"\($0.line)\")" }
        }
        return lines.isEmpty ? "(none found)" : lines.joined(separator: "\n")
    }

    /// The subject rule the bench measured, and the one a collection's controlled vocabulary puts in its place.
    static let subjectRule = "- subject_tags: 2 to 6 subject tags naming what the document is about, specific enough to "
        + "find it again (a field, an issue, an institution's work, an event), in the document's own terms; not broad words "
        + "such as \"politics\" or \"history\", and not the document's kind, date or people."

    static func vocabularyRule(_ vocabulary: [String]) -> String {
        "- subject_tags: 2 to 6 tags chosen ONLY from this controlled vocabulary: ["
            + vocabulary.map { "\"\($0)\"" }.joined(separator: ", ")
            + "]. Use only tags from this list that are relevant to the document. Do not invent new tags."
    }

    /// The request: `template` with each slot filled once, so a document's text that holds a slot's name is never
    /// filled again.
    static func prompt(text: String, near: [DateRoute.Neighbour], dayFirst: Bool, vocabulary: [String] = []) -> String {
        var tpl = template
        if !vocabulary.isEmpty { tpl = tpl.replacingOccurrences(of: subjectRule, with: vocabularyRule(vocabulary)) }
        let slots = ["{text}": window(text), "{near}": nearBlock(near), "{rule_dates}": ruleDates(near),
                     "{order}": dayFirst ? "day before month" : "month before day"]
        var out = ""
        var rest = Substring(tpl)
        while let brace = rest.firstIndex(of: "{") {
            out += rest[..<brace]
            if let (key, value) = slots.first(where: { rest[brace...].hasPrefix($0.key) }) {
                out += value
                rest = rest[rest.index(brace, offsetBy: key.count)...]
            } else {
                out.append("{")
                rest = rest[rest.index(after: brace)...]
            }
        }
        return out + rest + DateRoute.policyPrompt
    }

    /// What the call gave the model, by the ids a date may cite: the date check reads its quote there
    /// (`DateRoute.evidenceCheck`), as the trace's check reads what the trace prompt sent.
    static func context(text: String, near: [DateRoute.Neighbour]) -> [String: String] {
        var ctx = ["self": window(text)]
        for n in near { ctx[n.label] = opening(n) + (rulePick(n).map { "\n" + $0.line } ?? "") }
        return ctx
    }

    /// `metadata_unified.lead_prompt`'s template, byte for byte, with four slots.
    static let template = """
        You are cataloguing one document from an archive for a researcher who will check every value against the \
        text. The text was read from photographs by machine OCR and may contain recognition errors. The document \
        may be in any language and from any country or period; do not assume a country, language, period or subject \
        that the text does not show.

        The document's OCR text (id "self"). When shortened, the omission marker separates two excerpts. Quote each \
        piece of text evidence from its own excerpt. Read the page images too if they are attached.
        ---
        {text}
        ---

        The documents next to it in the same folder, in folder order, each headed by its id (P1 is just before this \
        document, N1 just after; P1 is given at more length):
        {near}
        Dates a rule found printed in the nearby documents (id, year, the line):
        {rule_dates}

        Reply with JSON only, in this form:
        {"kind": one of "letter", "memo", "telegram", "newspaper article", "magazine article", "journal article", \
        "newsletter", "clipping", "report", "speech", "press release", "photograph", "other",
         "title": {"value": "...", "quote": "..."} or null,
         "byline": [{"name": "...", "quote": "..."}],
         "publication": {"value": "...", "quote": "..."} or null,
         "publication_date": {"value": "YYYY-MM-DD" or "YYYY-MM" or "YYYY", "quote": "..."} or null,
         "sender": [{"name": "...", "quote": "..."}],
         "recipient": [{"name": "...", "quote": "..."}],
         "sending_place": [{"name": "...", "quote": "..."}],
         "recipient_place": [{"name": "...", "quote": "..."}],
         "date": {"year": 4-digit number or null, "month": 1-12 or null, "day": 1-31 or null, "lo": year, "hi": \
        year,
                  "date_uncertain": true or false, "source": "self" or a neighbour's id, "quote": "..."},
         "subject_tags": ["...", ...],
         "enclosure": {"announces": true or false, "announces_quote": "..." or null,
                       "sent_with_previous": true or false, "sent_with_quote": "..." or null, "confidence": 0 to 1}}

        Definitions.
        - kind: what the document is. "clipping" is a printed cutting whose kind of periodical cannot be told.
        - title: the title or headline the document itself states, OCR errors corrected (a memo's subject line \
        counts; a report's title page). null for a letter, telegram or note, and when no title is printed. A \
        letterhead (the sender's organisation printed at the top) is not a title.
        - byline: the authors credited on a published piece or a report (an author line), without titles or \
        honorifics. A report, press release or speech that names no person as its author: the organisation that \
        issued it. An unsigned newspaper or magazine piece: []. [] for correspondence (its sender is not a byline).
        - publication: the newspaper, magazine, journal or newsletter the piece was printed in, as named in its \
        masthead, running head, or a note written on the clipping. null when not stated, or when the document was \
        not printed in one (a letterhead is not a publication; a column's or section's name is not the publication).
        - publication_date: the issue date printed with the piece (masthead, running head, or a note on the \
        clipping). null when not stated, and always null for a letter, memo or telegram (its own date is not a \
        publication date).
        - sender: for a letter, memo or telegram, the person who wrote or signed it (a signature, a typed name \
        under the closing, a "From" line); if no person is named as its writer, the organisation it comes from. \
        Typists' initials and enclosures are not senders. [] for other kinds.
        - recipient: for a letter, memo or telegram, the person or people it is addressed to (the inside address, a \
        "To" line, the salutation), each addressee listed. Copies are not recipients. [] for other kinds.
        - sending_place: for a letter, memo or telegram, where it was sent from, as the letterhead, dateline or \
        address writes it. recipient_place: where the addressee is, from the inside address, a "To" line or an \
        envelope. Give each place as its town or city followed by the larger place the document names with it (the \
        state or corresponding province, or the country if no state or province is written), and nothing the \
        document does not write: never a place inferred from an institution's name or from other documents. [] when \
        none is written or the document is not correspondence.
        - name (in byline, sender, recipient): the person's full name as the document gives it, without titles or \
        honorifics, OCR errors corrected; an organisation by its name.
        - date: when this document was written or sent. If it prints its own date, give that date, quote it from \
        "self", and set lo = hi = year and date_uncertain false. Otherwise estimate the year from the nearby \
        documents: quote the nearby text that carries the year, give that document's id as source, set lo and hi to \
        an interval you are 90% sure holds the year; month and day stay null unless this document prints them. \
        date_uncertain is true whenever the year does not come from this document's own text (source is not \
        "self"). If nothing supports any year, give year, lo, hi, source and quote as null. A date merely mentioned \
        in the text (an event, a reply to an earlier letter) is not the document's date. For an ambiguous \
        all-numeric date, this collection reads {order}. If only one number can be the month, use that number as \
        the month.
        - subject_tags: 2 to 6 subject tags naming what the document is about, specific enough to find it again (a \
        field, an issue, an institution's work, an event), in the document's own terms; not broad words such as \
        "politics" or "history", and not the document's kind, date or people.
        - enclosure: announces is true when this document says that it sends something with it (an enclosure, an \
        attachment, a copy sent along), with the words that say so. sent_with_previous is true when this document \
        was sent WITH P1, as its enclosure or attachment (a report, memo, list, clipping or someone else's letter \
        that P1's writer sent along); false when it is simply the next item in the folder, such as a reply, a later \
        letter or an unrelated paper. Most documents were not sent with the one before them: answer true only when \
        the words of P1 or of this document show it (P1 announcing an enclosure that this document is, or this \
        document saying it goes with P1); a shared subject, correspondent or date is not enough. sent_with_quote is \
        those words, copied from the text (not an id), or null. confidence is how sure you are that it was sent \
        with P1.
        - quote (every "quote" field): the words the value was read from, copied character for character from the \
        OCR text of the document it cites, recognition errors included; null when the value is not written there \
        (for example only a role is written and you know who held it). A date's quote must contain its year.
        - Use null or [] for a field the document does not let you fill. If attached images supply a value absent \
        from the OCR, leave its OCR quote null. Use only the supplied evidence, not general knowledge.
        """

    // MARK: The reply

    struct Valued: Equatable, Sendable, Codable {
        var value: String
        var quote: String?
    }

    struct Named: Equatable, Sendable, Codable {
        var name: String
        var quote: String?
    }

    /// The enclosure proposal as the reply gave it, with whether each quote is in the text it cites.
    struct Enclosure: Equatable, Sendable, Codable {
        var announces = false
        var announcesQuote: String?
        var sentWithPrevious = false
        var sentWithQuote: String?
        var confidence: Double?
        /// The announcing words are in the document's own text (the window sent).
        var announcesQuoted = false
        /// The sent-with words are in the document's text or P1's opening.
        var sentWithQuoted = false

        /// A relation to propose: sent with P1, in words the text holds.
        var proposesSentWithPrevious: Bool { sentWithPrevious && sentWithQuoted }
    }

    struct Reply {
        var kind: String?
        var title: Valued?
        var byline: [Named] = []
        var publication: Valued?
        var publicationDate: Valued?
        var sender: [Named] = []
        var recipient: [Named] = []
        var sendingPlace: [Named] = []
        var recipientPlace: [Named] = []
        /// The date object as JSON values, read through `DateRoute.parseTrace` (`trace`).
        var date: [String: Any]?
        var dateWasNull = false
        var subjectTags: [String] = []
        var enclosure: [String: Any]?
    }

    static let fields = ["kind", "title", "byline", "publication", "publication_date", "sender", "recipient",
                         "sending_place", "recipient_place", "date", "subject_tags", "enclosure"]

    /// The reply's JSON object (`metadata_unified.parse`): thinking blocks and a code fence dropped, nil when there is
    /// no object or it has none of the fields; a missing list reads as empty, an unknown kind as "other".
    static func parse(_ raw: String?) -> Reply? {
        guard let js = DateRoute.replyJSON(raw), fields.contains(where: { js[$0] != nil }) else { return nil }
        func valued(_ v: Any?) -> Valued? {
            guard let o = v as? [String: Any], let value = ItemFieldExtractor.clean(o["value"]) else { return nil }
            return Valued(value: value, quote: o["quote"] as? String)
        }
        func named(_ v: Any?) -> [Named] {
            var out: [Named] = []
            var seen: Set<String> = []
            for item in (v as? [Any]) ?? [] {
                var name: String?, quote: String?
                if let s = item as? String {
                    name = s
                } else if let o = item as? [String: Any] {
                    name = o["name"] as? String
                    quote = o["quote"] as? String
                }
                let n = (name ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                let key = n.lowercased()
                guard !["", "null", "none", "unknown", "n/a"].contains(key), !seen.contains(key) else { continue }
                seen.insert(key)
                out.append(Named(name: n, quote: quote))
            }
            return out
        }
        var r = Reply()
        if let k = ItemFieldExtractor.clean(js["kind"])?.lowercased() {
            r.kind = ItemFieldExtractor.kinds.contains(k) ? k : "other"
        }
        r.title = valued(js["title"])
        r.byline = named(js["byline"])
        r.publication = valued(js["publication"])
        r.publicationDate = valued(js["publication_date"])
        r.sender = named(js["sender"])
        r.recipient = named(js["recipient"])
        r.sendingPlace = named(js["sending_place"])
        r.recipientPlace = named(js["recipient_place"])
        r.date = js["date"] as? [String: Any]
        r.dateWasNull = js["date"] is NSNull
        r.subjectTags = ((js["subject_tags"] as? [Any]) ?? []).compactMap { $0 as? String }
        r.enclosure = js["enclosure"] as? [String: Any]
        return r
    }

    // MARK: What each part of the reply becomes

    /// An explicit null is an answered trace with no date, evidence or uncertainty flag. A missing or malformed date
    /// remains an unanswered trace so a resume can retry it.
    static func trace(_ r: Reply) -> DateRoute.Trace {
        if r.dateWasNull { return DateRoute.Trace(parsed: true, uncertain: false) }
        guard let d = r.date else { return DateRoute.Trace() }
        var js: [String: Any] = [:]
        for k in ["year", "lo", "hi", "date_uncertain"] { if let v = d[k], !(v is NSNull) { js[k] = v } }
        let source = (d["source"] as? String).map(DateRoute.strip).flatMap { $0.isEmpty ? nil : $0 }
        let quote = d["quote"] as? String
        if source != nil || quote != nil { js["evidence"] = ["neighbour": source ?? "self", "quote": quote ?? ""] }
        guard let data = try? JSONSerialization.data(withJSONObject: js) else { return DateRoute.Trace(parsed: true) }
        return DateRoute.parseTrace(String(data: data, encoding: .utf8))
    }

    /// The tags the tagging call gave, from the reply: date fields (the dating route replaces them), subjects held
    /// to the collection's vocabulary and never the person's `OCR Poor` flag, the kind as `format`, the names and
    /// places as one string each, the publication.
    static func tags(_ r: Reply, vocabulary: [String]) -> GeneratedTags {
        var t = GeneratedTags()
        func isPoorFlag(_ v: String) -> Bool {
            isSameTag(v.trimmingCharacters(in: .whitespacesAndNewlines), DocumentTags.poorOCRTag)
        }
        let d = r.date ?? [:]
        if let y = DateRoute.intValue(d["year"]), DateRoute.yearRange.contains(y) {
            t.year = String(y)
            if let m = DateRoute.intValue(d["month"]), let tag = GeneratedTags.monthTag(m) {
                t.month = tag
                if let day = DateRoute.intValue(d["day"]), (1...31).contains(day) { t.day = "Day \(day)" }
            }
        }
        t.dateUncertain = trace(r).uncertain || t.year == nil
        t.subjectTags = ControlledVocabulary.enforce(r.subjectTags.filter { !isPoorFlag($0) }, vocabulary: vocabulary)
            .filter { !isPoorFlag($0) }
        t.format = r.kind
        func joined(_ list: [Named]) -> String? { list.isEmpty ? nil : list.map(\.name).joined(separator: "; ") }
        t.authorName = joined(r.sender)
        t.recipientName = joined(r.recipient)
        t.authorLocation = joined(r.sendingPlace)
        t.recipientLocation = joined(r.recipientPlace)
        t.publicationName = r.publication?.value
        return t
    }

    /// The names, each checked against the window the call sent, as the names call's are against its text.
    static func names(_ r: Reply, text: String) -> EntityExtractor.Fields {
        let sent = window(text)
        let cap = sent.unicodeScalars.count
        func checked(_ list: [Named]) -> [EntityExtractor.Name] {
            list.map { EntityExtractor.Name(name: $0.name, quote: $0.quote,
                                            evidence: EntityExtractor.evidence(quote: $0.quote, in: sent, cap: cap)) }
        }
        return EntityExtractor.Fields(senders: checked(r.sender), recipients: checked(r.recipient),
                                      sendingPlaces: checked(r.sendingPlace))
    }

    /// The item fields as the item-field call's reading, with the label definitions applied
    /// (`ItemFieldExtractor.byDefinition`); `ItemFieldResult.filled` then applies the fill verdicts.
    static func itemReading(_ r: Reply) -> ItemFieldExtractor.Reading {
        var f = ItemFieldExtractor.Reading(kind: r.kind)
        f.title = r.title?.value
        f.byline = r.byline.map(\.name)
        f.publication = r.publication?.value
        f.publicationDate = r.publicationDate.flatMap { ItemFieldExtractor.date($0.value) }
        f.recipientPlace = r.recipientPlace.map(\.name)
        func quotes(_ list: [Named]) -> String? {
            let qs = list.compactMap { ItemFieldExtractor.clean($0.quote) }
            return qs.isEmpty ? nil : qs.joined(separator: " ")
        }
        let q: [String: String?] = ["title": ItemFieldExtractor.clean(r.title?.quote), "byline": quotes(r.byline),
                                    "publication": ItemFieldExtractor.clean(r.publication?.quote),
                                    "publication_date": ItemFieldExtractor.clean(r.publicationDate?.quote),
                                    "recipient_place": quotes(r.recipientPlace)]
        f.quotes = q.compactMapValues { $0 }
        return ItemFieldExtractor.byDefinition(f)
    }

    /// The enclosure proposal, each quote checked as a name's is: the announcing words in the document's window, the
    /// sent-with words there or in P1's opening. Nil when the reply has no enclosure object.
    static func enclosure(_ r: Reply, text: String, near: [DateRoute.Neighbour]) -> Enclosure? {
        guard let e = r.enclosure else { return nil }
        func flag(_ v: Any?) -> Bool {
            guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return false }
            return n.boolValue
        }
        func words(_ v: Any?) -> String? { (v as? String).flatMap { DateRoute.strip($0).isEmpty ? nil : $0 } }
        func found(_ q: String?, in t: String) -> Bool {
            guard let q, case .quoted = EntityExtractor.evidence(quote: q, in: t, cap: t.unicodeScalars.count) else {
                return false
            }
            return true
        }
        let own = window(text)
        let previous = near.first { $0.label == "P1" }.map(opening) ?? ""
        var out = Enclosure()
        out.announces = flag(e["announces"])
        out.announcesQuote = words(e["announces_quote"])
        out.sentWithPrevious = flag(e["sent_with_previous"])
        out.sentWithQuote = words(e["sent_with_quote"])
        if let c = e["confidence"] as? NSNumber, CFGetTypeID(c) != CFBooleanGetTypeID(), (0...1).contains(c.doubleValue) {
            out.confidence = c.doubleValue
        }
        out.announcesQuoted = out.announces && found(out.announcesQuote, in: own)
        out.sentWithQuoted = out.sentWithPrevious && !previous.isEmpty
            && (found(out.sentWithQuote, in: own) || found(out.sentWithQuote, in: previous))
        return out
    }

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
                       gatewayItemFields: Bool, names base: EntityRunPolicy.Inputs?, localNameEligible: Bool,
                       proceed: @Sendable () async -> Bool = { true }) async
        -> (saved: SavedSegmentTags, failure: String?, usedTextFallback: Bool) {
        let answer = await DateRoute.$datePolicy.withValue(datePolicy) {
            await DateRoute.$dayFirst.withValue(dayFirst) {
                await ask(input, backend: backend, dayFirst: dayFirst, vocabulary: vocabulary)
            }
        }
        let reply = parse(answer.raw)
        let failure: String? = if reply == nil, answer.raw != nil {
            "the reply was not the tag JSON"
        } else {
            answer.failure
        }
        let usedTextFallback = reply != nil && answer.imageFailure != nil
        let tags = DateRoute.$datePolicy.withValue(datePolicy) {
            reply.map { Self.tags($0, vocabulary: vocabulary) } ?? GeneratedTags(dateUncertain: true)
        }
        var dating: DateRoute.Decision? = nil
        if let datingInput, !Task.isCancelled, await proceed() {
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
    static func ask(_ input: Input, backend: DateRoute.Backend, dayFirst: Bool, vocabulary: [String]) async -> Answer {
        let prompt = prompt(text: input.text, near: input.near, dayFirst: dayFirst, vocabulary: vocabulary)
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
