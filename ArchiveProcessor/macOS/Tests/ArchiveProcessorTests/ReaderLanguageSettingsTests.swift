#if DEBUG
import ProcessorCore
import XCTest

final class ReaderLanguageSettingsTests: XCTestCase {
    private let sampleVisionSupported = [
        "en-US", "fr-FR", "it-IT", "de-DE", "es-ES", "pt-BR",
        "zh-Hans", "zh-Hant", "yue-Hans", "yue-Hant", "ko-KR", "ja-JP",
        "ru-RU", "uk-UA", "th-TH", "vi-VT", "ar-SA", "ars-SA",
    ]

    func testJapaneseMapsToVisionTagAndPromptHint() {
        XCTAssertEqual(
            ReaderLanguageSettings.visionRecognitionLanguages(for: ["ja"], supported: sampleVisionSupported),
            ["ja-JP"]
        )
        XCTAssertEqual(
            ReaderLanguageSettings.visionDefaultsValue(for: ["ja"], supported: sampleVisionSupported),
            "ja-JP"
        )
        XCTAssertEqual(
            ReaderLanguageSettings.promptHint(for: ["ja"]),
            "Expected document language(s): Japanese."
        )
    }

    func testMultipleAndChineseLanguagesPreserveOrderAndExpandScripts() {
        XCTAssertEqual(
            ReaderLanguageSettings.visionRecognitionLanguages(for: ["fr", "de", "zh"], supported: sampleVisionSupported),
            ["fr-FR", "de-DE", "zh-Hant", "zh-Hans"]
        )
        XCTAssertEqual(
            ReaderLanguageSettings.visionDefaultsValue(for: ["fr", "de"], supported: sampleVisionSupported),
            "fr-FR, de-DE"
        )
    }

    func testHistoricalAndCustomLanguagesAutoDetectOnVisionButReachPromptReaders() {
        // Ottoman Turkish ("ota") and custom dialect are not in Vision's list -> "" (auto-detect, never en-US).
        XCTAssertEqual(
            ReaderLanguageSettings.visionDefaultsValue(for: ["ota", "custom-Port dialect"], supported: sampleVisionSupported),
            ""
        )
        XCTAssertEqual(
            ReaderLanguageSettings.displayNames(for: ["ota", "custom-Port dialect"]),
            ["Ottoman Turkish", "Port dialect"]
        )
        XCTAssertEqual(
            ReaderLanguageSettings.promptHint(for: ["ota", "custom-Port dialect"]),
            "Expected document language(s): Ottoman Turkish, Port dialect."
        )
    }

    func testEmptyLanguagesLeaveCustomPromptUnchanged() {
        XCTAssertNil(ReaderLanguageSettings.promptHint(for: []))
        XCTAssertEqual(
            ReaderLanguageSettings.effectiveCustomPrompt(userPrompt: "Keep marginalia.", languages: []),
            "Keep marginalia."
        )
        XCTAssertNil(ReaderLanguageSettings.effectiveCustomPrompt(userPrompt: nil, languages: []))
        XCTAssertEqual(
            ReaderLanguageSettings.effectiveCustomPrompt(userPrompt: "Keep marginalia.", languages: ["ja"]),
            "Expected document language(s): Japanese.\nKeep marginalia."
        )
    }
}
#endif
