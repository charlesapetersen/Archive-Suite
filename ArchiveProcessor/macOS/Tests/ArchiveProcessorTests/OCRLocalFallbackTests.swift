import XCTest

final class OCRLocalFallbackTests: XCTestCase {
    private struct StubResult: Equatable, Sendable {
        let text: String?
        let errorCode: String?
    }

    func testShouldRetryRejectsSuccessAndNonReaderErrors() {
        XCTAssertFalse(OCRLocalFallback.shouldRetry(errorCode: nil, hasText: true))
        XCTAssertFalse(OCRLocalFallback.shouldRetry(errorCode: "source_missing", hasText: false))
        XCTAssertFalse(OCRLocalFallback.shouldRetry(errorCode: "pdf_render_failed", hasText: false))
        XCTAssertFalse(OCRLocalFallback.shouldRetry(errorCode: "not_a_pdf", hasText: false))

        XCTAssertTrue(OCRLocalFallback.shouldRetry(errorCode: nil, hasText: false))
        XCTAssertTrue(OCRLocalFallback.shouldRetry(errorCode: "length", hasText: false))
        XCTAssertTrue(OCRLocalFallback.shouldRetry(errorCode: "503", hasText: false))
    }

    func testRunSkipsFallbacksWhenPrimarySucceeds() async {
        var tried: [String] = []
        let primary = StubResult(text: "Hello archive", errorCode: nil)
        let result = await OCRLocalFallback.run(
            primary: primary,
            hasText: { $0.text != nil },
            errorCode: { $0.errorCode },
            fallbacks: ["second-local", "apple-vision"]
        ) { backend in
            tried.append(backend)
            return StubResult(text: "fallback", errorCode: nil)
        }
        XCTAssertEqual(result, primary)
        XCTAssertTrue(tried.isEmpty)
    }

    func testRunTriesFallbacksInOrderAndStopsAtFirstSuccess() async {
        var tried: [String] = []
        let primary = StubResult(text: nil, errorCode: "length")
        let result = await OCRLocalFallback.run(
            primary: primary,
            hasText: { $0.text != nil },
            errorCode: { $0.errorCode },
            fallbacks: ["gemma", "apple-vision", "unused"]
        ) { backend in
            tried.append(backend)
            if backend == "apple-vision" {
                return StubResult(text: "Recovered by Apple Vision", errorCode: nil)
            }
            return StubResult(text: nil, errorCode: "500")
        }
        XCTAssertEqual(result, StubResult(text: "Recovered by Apple Vision", errorCode: nil))
        XCTAssertEqual(tried, ["gemma", "apple-vision"])
    }

    func testRunPreservesPrimaryFailureWhenAllFallbacksFail() async {
        var tried: [String] = []
        let primary = StubResult(text: nil, errorCode: "length")
        let result = await OCRLocalFallback.run(
            primary: primary,
            hasText: { $0.text != nil },
            errorCode: { $0.errorCode },
            fallbacks: ["gemma", "apple-vision"]
        ) { backend in
            tried.append(backend)
            return StubResult(text: nil, errorCode: "500")
        }
        XCTAssertEqual(result, primary)
        XCTAssertEqual(tried, ["gemma", "apple-vision"])
    }

    func testRunSkipsFallbacksForSourceMissing() async {
        var tried: [String] = []
        let primary = StubResult(text: nil, errorCode: "source_missing")
        let result = await OCRLocalFallback.run(
            primary: primary,
            hasText: { $0.text != nil },
            errorCode: { $0.errorCode },
            fallbacks: ["apple-vision"]
        ) { backend in
            tried.append(backend)
            return StubResult(text: "should not run", errorCode: nil)
        }
        XCTAssertEqual(result, primary)
        XCTAssertTrue(tried.isEmpty)
    }

    func testRunStopsImmediatelyWhenTaskIsCancelled() async {
        let primary = StubResult(text: nil, errorCode: "length")
        let task = Task<([String], StubResult), Never> {
            var tried: [String] = []
            let result = await OCRLocalFallback.run(
                primary: primary,
                hasText: { $0.text != nil },
                errorCode: { $0.errorCode },
                fallbacks: ["first", "second"]
            ) { backend in
                tried.append(backend)
                return StubResult(text: nil, errorCode: "500")
            }
            return (tried, result)
        }
        task.cancel()
        let (tried, result) = await task.value
        XCTAssertEqual(result, primary)
        XCTAssertTrue(tried.count <= 1)
    }
}
