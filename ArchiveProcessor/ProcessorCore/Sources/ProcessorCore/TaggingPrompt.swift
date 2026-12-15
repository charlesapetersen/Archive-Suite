public enum TaggingPrompt {
    /// Builds the §5 tagging prompt (used on local Mac models; W49.proc-metadata-unified-mac adds the collection's
    /// numeric date-order rule so ambiguous all-numeric dates follow `dayFirst`).
    public static func make(
        text: String,
        nearbyTexts: [String],
        vocabulary: [String] = [],
        dayFirst: Bool = false,
        datingEnabled: Bool = true
    ) -> String {
        let contextText = nearbyTexts
            .prefix(3)
            .map { $0.prefix(300) }
            .joined(separator: "\n---\n")
        let numericDateOrder = dayFirst ? "day before month (DD/MM/YYYY)" : "month before day (MM/DD/YYYY)"

        let nearDateContext = datingEnabled ? """
        Nearby documents for date estimation context (use only if this document's date is unclear):
        ---
        \(contextText.isEmpty ? "(none)" : contextText)
        ---
        """ + "\n\n" : ""
        let dateFields = datingEnabled ? """
          "year": "1987",
          "month": "03 March",
          "day": "Day 15",
          "date_uncertain": false,
        """ + "\n" : ""
        let dateRules = datingEnabled ? """
        - "year": 4-digit year string. ALWAYS provide a year — if not stated in the document, estimate from nearby documents or contextual clues. Never return null for year.
        - "month": format "MM MonthName" (e.g. "03 March"). Provide ONLY if the month is explicitly stated in THIS document. NEVER infer or estimate the month from context or nearby documents. Return null otherwise.
        - "day": format "Day D" (e.g. "Day 15", "Day 3"), or null if not determinable
        - "date_uncertain": true if year cannot be determined from the document itself (even if estimated from context)
        - For an ambiguous all-numeric date, this collection reads \(numericDateOrder). If only one number can be the month, use that number as the month.
        """ + "\n" : ""

        return """
        You are a metadata tagging assistant for a historical archive.

        Here is the OCR text of a document:
        ---
        \(text.prefix(3000))
        ---

        \(nearDateContext)Please respond with ONLY a valid JSON object in this exact format:
        {
        \(dateFields)  "subject_tags": ["Democratic Party", "elections", "legislation"],
          "format": "letter",
          "author_name": "John Smith",
          "recipient_name": "Jane Doe",
          "author_location": "Washington, D.C.",
          "recipient_location": "New York, NY",
          "publication_name": null
        }

        Rules:
        \(dateRules)- "subject_tags": \(vocabulary.isEmpty ? "2–6 general-but-specific subject tags (e.g. \"Democratic Party\", \"taxes\", \"education\", \"transportation\", \"business\", \"literature\", \"economics\", \"foreign policy\", \"civil rights\", \"military\", \"journalism\", \"science\", \"health care\", \"labor unions\"). Do NOT use overly broad terms like \"politics\" or \"history\"." : "2–6 tags chosen ONLY from this controlled vocabulary: [\(vocabulary.map { "\"\($0)\"" }.joined(separator: ", "))]. Use only tags from this list that are relevant to the document. Do not invent new tags.")
        - Never emit "OCR Poor": it is a person's assessment, not a subject inferred by the model.
        - "format": document type, e.g. "letter", "memo", "newspaper article", "magazine article", "report", "draft", "speech", "press release", "telegram", "photograph", or null if unclear
        - "author_name": author, sender, or writer name if identifiable, or null
        - "recipient_name": recipient or addressee name if identifiable, or null
        - "author_location": author's or sender's location if identifiable, or null
        - "recipient_location": recipient's location if identifiable, or null
        - "publication_name": newspaper, magazine, or publication name if applicable, or null
        - Respond with ONLY the JSON object. No commentary.
        """
    }

    // Tagging uses maxTokens 512 / timeout 120 s (see LLMTextClient — the shared request path).
}
