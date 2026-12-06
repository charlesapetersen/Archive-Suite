import ArchiveSuiteOperations
import MCP

struct MCPReadTool: Sendable {
    private struct Field: Sendable {
        let key: String
        let flag: String
        let schema: Value
        let required: Bool

        init(_ key: String, flag: String? = nil, schema: Value, required: Bool = false) {
            self.key = key
            self.flag = flag ?? key
            self.schema = schema
            self.required = required
        }

        func argument(_ value: Value) throws -> String {
            switch (schema.objectValue?["type"], value) {
            case (.string("integer"), .int(let number)): String(number)
            case (.string("string"), .string(let text)): text
            default: throw ReadFailure.invalidRequest
            }
        }
    }

    private static let scope = Field("scope", schema: ["type": "string", "format": "uuid"], required: true)
    private static let ref = Field("ref", schema: ["type": "string", "minLength": 1], required: true)
    private static let cursor = Field("cursor", schema: ["type": "string", "maxLength": 128])
    private static let list = [Field("limit", schema: ["type": "integer", "minimum": 1, "maximum": 25]), cursor]
    private static let query = Field("query", schema: [
        "type": "string", "description": "Search text, up to 1,024 UTF-8 bytes.",
    ])
    private static let optionalPage = Field("pageIndex", flag: "page", schema: ["type": "integer", "minimum": 0])
    private static let requiredPage = Field("pageIndex", flag: "page",
                                            schema: optionalPage.schema, required: true)
    private static let chronology = [
        Field("dateFrom", flag: "date-from", schema: ["type": "string", "description": "Inclusive start date."]),
        Field("dateTo", flag: "date-to", schema: ["type": "string", "description": "Inclusive end date."]),
        Field("person", schema: ["type": "string", "description": "Name to find in saved people or citation metadata."]),
        Field("sort", schema: ["type": "string", "enum": ["relevance", "date_asc", "date_desc"]]),
    ]
    private static let tag = Field("tag", schema: ["type": "string"])

    static let all: [Self] = [
        .init("archive_search", ["archive", "search"], "Search existing archive text and facts.",
              [query, tag, .init("date", schema: ["type": "string"]), .init("kind", schema: ["type": "string"]),
               .init("container", schema: ["type": "string"])] + chronology + list),
        .init("archive_get", ["archive", "get"], "Read one PDF occurrence and optionally its stored page text.",
              [ref, optionalPage, cursor]),
        .init("archive_find_in_doc", ["archive", "find-in-doc"], "Find stored text within one PDF. Returns physical pages and snippets.",
              [ref, .init("query", schema: query.schema, required: true)] + list),
        .init("render_page", ["archive", "render-page"], "Render one physical PDF page as PNG.",
              [ref, requiredPage, .init("maxPixels", flag: "max-pixels",
                                        schema: ["type": "integer", "minimum": 1, "maximum": 1024])]),
        .init("archive_stats", ["archive", "stats"], "Summarize the visible archive inventory.",
              [.init("by", schema: ["type": "string", "enum": ["tags", "dates", "containers"]])] + list),
        .init("notes_search", ["notes", "search"], "Search visible notes and extracts.",
              [query, tag, .init("kind", schema: ["type": "string", "enum": ["note", "extract"]]),
               .init("folder", schema: ["type": "string"])] + chronology + list),
        .init("notes_get", ["notes", "get"], "Read one note or extract with its visible provenance.",
              [ref, cursor]),
        .init("notes_folders", ["notes", "folders"], "List visible placement folders.", list),
        .init("notes_stats", ["notes", "stats"], "Summarize visible notes, extracts and their metadata.",
              [.init("by", schema: ["type": "string", "enum": ["kinds", "tags", "dates", "folders"]])] + list),
        .init("resolve_link", ["link", "resolve"], "Resolve an Archive Reader or Archive Notes link in a granted scope.",
              [.init("url", schema: ["type": "string"], required: true)]),
    ]

    let name: String
    let definition: Tool
    private let command: [String]
    private let fields: [Field]

    private init(_ name: String, _ command: [String], _ description: String, _ fields: [Field]) {
        self.name = name
        self.command = command
        self.fields = [Self.scope] + fields
        definition = Tool(
            name: name, description: description, inputSchema: [
                "type": "object",
                "additionalProperties": false,
                "properties": .object(Dictionary(uniqueKeysWithValues: self.fields.map { ($0.key, $0.schema) })),
                "required": .array(self.fields.filter(\.required).map { .string($0.key) }),
            ], annotations: .init(readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false))
    }

    func request(_ arguments: [String: Value]) throws -> (ReadRequest, ReadFormat) {
        var arguments = arguments
        var command = self.command
        for field in fields {
            if let value = arguments.removeValue(forKey: field.key) {
                command += ["--" + field.flag, try field.argument(value)]
            } else if field.required {
                throw ReadFailure.invalidRequest
            }
        }
        guard arguments.isEmpty else { throw ReadFailure.invalidRequest }
        if name == "render_page" { command += ["--format", "png"] }
        return try Command.read(command)
    }
}

enum MCPWriteTools {
    private static let scope: Value = ["type": "string", "format": "uuid"]
    private static let token: Value = ["type": "string", "minLength": 43, "maxLength": 43]
    private static let index: Value = ["type": "integer", "minimum": 0]

    private static let string: Value = ["type": "string"]
    private static let content = array(object([
        "markdown": string,
        "source": object(["scope": scope, "ref": token, "pageIndex": index, "blockIndex": index],
                         required: ["scope", "ref"]),
    ], required: []))

    static let all: [Tool] = [
        tool("catalogue_propose", "Preview adopted catalogue edits. Apply only by supplying the preview token with the same base, page and edits.",
             properties: [
                "ref": token, "base": token, "pageIndex": index, "previewToken": token,
                "edits": array([
                    "oneOf": [
                        edit(["title", "documentKind", "itemType", "publication"], value: ["type": "string"]),
                        edit(["byline", "senders", "recipients", "sendingPlaces", "recipientPlaces", "subjects"],
                             value: ["type": "array", "minItems": 1, "items": ["type": "string"]]),
                        edit(["documentDate", "sentWith", "publicationDate"],
                             value: object(["date": ["type": "string"], "uncertain": ["type": "boolean"]],
                                           required: ["date", "uncertain"])),
                    ],
                ]),
             ], required: ["ref", "base", "edits"], destructive: true, idempotent: true),
        tool("stage_improve_ocr", "Stage a manifest for Processor review and return a link. Pair indices start at zero.",
             properties: [
                "entries": array(object([
                    "ref": token, "pairIndices": ["type": "array", "minItems": 1, "uniqueItems": true, "items": index],
                ], required: ["ref"])),
             ], required: ["entries"], destructive: false, idempotent: false),
        tool("notes_create", "Create a filed note or extract draft. Extract source blocks snapshot a verified block of a note in this library.",
             properties: [
                "kind": ["type": "string", "enum": ["note", "extract"]], "folder": token, "title": string,
                "date": string, "datePrecision": ["type": "string", "enum": ["decade", "year", "month", "day"]],
                "tags": ["type": "array", "maxItems": 25, "items": string], "blocks": content,
             ], required: ["kind", "folder", "title"], destructive: false, idempotent: false),
        tool("notes_append", "Append text or source blocks once against notesBase from notes_get.",
             properties: ["ref": token, "base": token, "blocks": content],
             required: ["ref", "base", "blocks"], destructive: false, idempotent: true),
        tool("notes_trash", "Move an exact note revision to recoverable library Trash.",
             properties: ["ref": token, "base": token],
             required: ["ref", "base"], destructive: true, idempotent: true),
    ]

    private static func tool(_ name: String, _ description: String, properties: [String: Value],
                             required: [String], destructive: Bool, idempotent: Bool) -> Tool {
        Tool(name: name, description: description,
             inputSchema: object(properties.merging(["scope": scope]) { _, new in new },
                                 required: ["scope"] + required),
             annotations: .init(readOnlyHint: false, destructiveHint: destructive,
                                idempotentHint: idempotent, openWorldHint: false))
    }

    private static func object(_ properties: [String: Value], required: [String]) -> Value {
        ["type": "object", "properties": .object(properties), "additionalProperties": false,
         "required": .array(required.map(Value.string))]
    }

    private static func array(_ element: Value) -> Value {
        ["type": "array", "minItems": 1, "maxItems": 8, "items": element]
    }

    private static func edit(_ fields: [String], value: Value) -> Value {
        object(["field": ["type": "string", "enum": .array(fields.map(Value.string))], "value": value],
               required: ["field", "value"])
    }
}
