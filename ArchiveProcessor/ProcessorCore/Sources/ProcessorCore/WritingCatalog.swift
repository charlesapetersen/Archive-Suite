import Foundation

/// A collection describes its writing independently of any reader or benchmark.
public enum WritingCatalog: String, Sendable {
    case language, script

    public struct Entry: Identifiable, Sendable, Equatable {
        public let id: String
        public let name: String
        fileprivate let aliases: [String]

        fileprivate init(_ id: String, _ name: String, _ aliases: String...) {
            self.id = id
            self.name = name
            self.aliases = aliases
        }

        fileprivate func matches(_ query: String) -> Bool {
            query.isEmpty || id.caseInsensitiveCompare(query) == .orderedSame ||
                name.localizedStandardContains(query) || aliases.contains { $0.localizedStandardContains(query) }
        }
    }

    private static let english = Locale(identifier: "en")
    private static let languages: [Entry] = {
        let codes = Set(Locale.LanguageCode.isoLanguageCodes.map(\.identifier))
            .union(["akk", "ang", "arc", "cop", "egy", "enm", "frm", "fro", "gez", "goh", "grc",
                    "jpr", "lzh", "non", "ota", "pal", "peo", "phn", "pra", "sam", "sga", "sux", "syc"])
            .subtracting(["mis", "mul", "und", "zxx"])
        let aliases = ["fa": "Farsi", "lzh": "Classical Chinese", "ota": "Osmanlı", "gez": "Ge’ez",
                       "bn": "Bangla", "zh": "漢語 汉语"]
        let names = Dictionary(uniqueKeysWithValues: codes.compactMap { code in
            english.localizedString(forLanguageCode: code).map { (code, $0) }
        })
        // Some distinct codes have the same display name, for example gom and kok.
        let byName = Dictionary(grouping: names.values, by: { $0 })
        return names.map { code, name in
            let native = Locale(identifier: code).localizedString(forLanguageCode: code) ?? ""
            let label = byName[name]?.count == 1 ? name : "\(name) (\(code))"
            return Entry(code, label, native, aliases[code] ?? "")
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()

    /// Keep the identifiers of the measured samples. Additional scripts use ISO 15924 codes.
    private static let scripts: [Entry] = {
        let named = [
            Entry("latin", "Latin alphabet", "Latin", "Latn", "Roman"),
            Entry("kurrent", "German handwriting (Kurrent or secretary hand)", "Kurrent", "Secretary hand", "Sütterlin"),
            Entry("fraktur", "Blackletter or Fraktur print", "Fraktur", "Blackletter", "Gothic type"),
            Entry("greek", "Greek", "Grek", "Ελληνικά"), Entry("hebrew", "Hebrew", "Hebr", "עברית", "Yiddish"),
            Entry("arabic", "Arabic", "Arab", "العربية"), Entry("cyrillic", "Cyrillic", "Cyrl", "Кириллица"),
            Entry("chinese", "Chinese", "Hani", "Hanzi", "漢字", "汉字", "Traditional", "Simplified"),
            Entry("devanagari", "Devanagari", "Deva", "देवनागरी", "Hindi", "Sanskrit"),
            Entry("japanese", "Japanese (Kana / Kanji)", "Japanese", "Jpan", "Kana", "Kanji", "Kuzushiji", "Hiragana", "Katakana", "日本語"),
            Entry("korean", "Korean (Hangul / Hanja)", "Korean", "Kore", "Hangul", "Hanja", "한국어"),
            Entry("persianOttomanUrdu", "Persian / Ottoman / Urdu", "Persian", "Ottoman", "Urdu", "Nastaliq", "Farsi", "فارسی", "اردو"),
            Entry("Ethi", "Ethiopic (Ge’ez)", "Ethiopic", "Geez", "Amharic", "Tigrinya"),
            Entry("Cans", "Canadian Aboriginal syllabics", "Inuktitut", "Cree"),
            Entry("Beng", "Bengali / Assamese", "Bengali", "Assamese", "Bangla", "বাংলা"),
            Entry("Xsux", "Cuneiform", "Sumerian", "Akkadian"),
            Entry("otherHistorical", "Other historical script")
        ]
        let codes = """
        Adlm Aghb Ahom Armi Armn Avst Bali Bamu Bass Batk Bhks Bopo Brah Brai Bugi Buhd Cakm Cari Cham Cher
        Chrs Copt Cpmn Cprt Diak Dogr Dsrt Dupl Egyp Elba Elym Geor Glag Gong Gonm Goth Gran Gujr Guru
        Hano Hatr Hluw Hmng Hmnp Hung Ital Java Kali Kawi Khar Khmr Khoj Kits Knda Kthi Lana Laoo Lepc Limb
        Lina Linb Lisu Lyci Lydi Mahj Maka Mand Mani Marc Maya Medf Mend Merc Mero Mlym Modi Mong Mroo Mtei
        Mult Mymr Nagm Nand Narb Nbat Newa Nkoo Nshu Ogam Olck Orkh Orya Osge Osma Ougr Palm Pauc Perm Phag
        Phli Phlp Phnx Plrd Prti Rjng Rohg Runr Samr Sarb Saur Sgnw Shaw Shrd Sidd Sind Sinh Sogd Sogo Sora
        Soyo Sund Sylo Syrc Tagb Takr Tale Talu Taml Tang Tavt Telu Tfng Tglg Thaa Thai Tibt Tirh Toto Ugar
        Vaii Vith Wara Wcho Xpeo Yezi Yiii Zanb
        """
        let additional = codes.split(whereSeparator: \.isWhitespace).compactMap { token -> Entry? in
            let code = String(token)
            guard let name = english.localizedString(forScriptCode: code), name != code else { return nil }
            return Entry(code, name)
        }
        return (named + additional).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()

    /// SettingsInterviews.PublicStratum and the N7, N8, N9 and N25 pilot notes.
    /// A measured script doesn't imply a measurement for every language using it.
    public var measured: Set<String> {
        switch self {
        case .language: ["en", "de", "nl", "es", "pt", "ar", "ru", "grc", "he", "zh", "ja", "fa", "ko", "jv"]
        case .script: ["latin", "kurrent", "fraktur", "arabic", "cyrillic", "greek", "hebrew", "chinese",
                       "devanagari", "japanese", "persianOttomanUrdu", "korean", "Java"]
        }
    }

    public static func typicalScripts(for languages: [String]) -> Set<String> {
        let forms = ["Latn": "latin", "Arab": "arabic", "Cyrl": "cyrillic", "Grek": "greek",
                     "Hebr": "hebrew", "Hans": "chinese", "Hant": "chinese", "Hani": "chinese",
                     "Deva": "devanagari", "Jpan": "japanese", "Kore": "korean"]
        var ids = Set<String>()
        for language in languages where !language.hasPrefix("custom-") {
            switch language {
            case "de", "goh": ids.formUnion(["latin", "fraktur", "kurrent"])
            case "fa", "ota", "ur": ids.formUnion(["arabic", "persianOttomanUrdu"])
            case "tr": ids.formUnion(["latin", "persianOttomanUrdu"])
            case "grc": ids.insert("greek")
            case "lzh": ids.insert("chinese")
            case "jv": ids.formUnion(["Java", "latin"])
            case "sr": ids.formUnion(["cyrillic", "latin"])
            case "akk", "sux": ids.insert("Xsux")
            default:
                if let code = Locale.Language(identifier: language).maximalIdentifier.split(separator: "-")
                    .dropFirst().first.map(String.init) {
                    ids.insert(forms[code] ?? code)
                }
            }
        }
        return ids.intersection(scripts.map(\.id))
    }

    public var entries: [Entry] { self == .language ? Self.languages : Self.scripts }

    public func entry(_ id: String) -> Entry? {
        if id.hasPrefix("custom-") {
            let name = String(id.dropFirst("custom-".count))
            return name.isEmpty ? nil : Entry(id, name)
        }
        return entries.first { $0.id == id }
    }

    public func results(for query: String, selected: [String] = []) -> [Entry] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let picked = Set(selected)
        return selected.map { entry($0) ?? Entry($0, $0) }.filter { $0.matches(text) }
            + entries.filter { !picked.contains($0.id) && $0.matches(text) }
    }

    /// Return on a name or code reuses the existing choice. A new name stays distinct from stored codes.
    public func choice(for input: String, selected: [String] = []) -> Entry? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let matches = results(for: text, selected: selected)
        return matches.first { $0.name.caseInsensitiveCompare(text) == .orderedSame }
            ?? matches.first { $0.aliases.contains { $0.caseInsensitiveCompare(text) == .orderedSame } }
            ?? matches.first { $0.id.caseInsensitiveCompare(text) == .orderedSame }
            ?? Entry("custom-" + text, text)
    }
}
