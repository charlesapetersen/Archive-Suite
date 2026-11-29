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

    static let all: [Self] = [
        .init("archive_search", ["archive", "search"], "Search existing archive text and facts.",
              [query, .init("tag", schema: ["type": "string"]), .init("date", schema: ["type": "string"]),
               .init("container", schema: ["type": "string"])] + list),
        .init("archive_get", ["archive", "get"], "Read one PDF occurrence and optionally its stored page text.",
              [ref, optionalPage, cursor]),
        .init("render_page", ["archive", "render-page"], "Render one physical PDF page as PNG.",
              [ref, requiredPage, .init("maxPixels", flag: "max-pixels",
                                        schema: ["type": "integer", "minimum": 1, "maximum": 1024])]),
        .init("archive_stats", ["archive", "stats"], "Summarize the visible archive inventory.",
              [.init("by", schema: ["type": "string", "enum": ["tags", "dates", "containers"]])] + list),
        .init("notes_search", ["notes", "search"], "Search visible notes and extracts.",
              [query, .init("kind", schema: ["type": "string", "enum": ["note", "extract"]]),
               .init("folder", schema: ["type": "string"])] + list),
        .init("notes_get", ["notes", "get"], "Read one note or extract with its visible provenance.",
              [ref, cursor]),
        .init("notes_folders", ["notes", "folders"], "List visible placement folders.", list),
    ]

    static let writeNames: Set<String> = [
        "catalogue_propose", "stage_improve_ocr", "notes_create", "notes_append", "notes_trash",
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
