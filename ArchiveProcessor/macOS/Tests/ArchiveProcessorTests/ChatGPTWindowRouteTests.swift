import ProcessorCore
import XCTest

final class ChatGPTWindowRouteTests: XCTestCase {
    func testExplicitCodexUsesOnlyTheCLI() {
        let route = ChatGPTWindowRoute.codexCLI
        XCTAssertEqual(route.resolve(hasAPIKey: false, hasAppSignIn: false, hasCodexCLI: true), .codexCLI)
        XCTAssertEqual(route.resolve(hasAPIKey: true, hasAppSignIn: true, hasCodexCLI: true), .codexCLI)
        XCTAssertNil(route.resolve(hasAPIKey: true, hasAppSignIn: true, hasCodexCLI: false))
    }

    func testExistingPreferencesStillUseTheirOwnCredentials() {
        let key = ChatGPTWindowRoute.apiKey
        let plan = ChatGPTWindowRoute.plan
        XCTAssertEqual(key.resolve(hasAPIKey: true, hasAppSignIn: true, hasCodexCLI: true), .apiKey)
        XCTAssertEqual(key.resolve(hasAPIKey: false, hasAppSignIn: true, hasCodexCLI: true), .plan)
        XCTAssertNil(key.resolve(hasAPIKey: false, hasAppSignIn: false, hasCodexCLI: true))
        XCTAssertEqual(plan.resolve(hasAPIKey: true, hasAppSignIn: true, hasCodexCLI: true), .plan)
        XCTAssertNil(plan.resolve(hasAPIKey: true, hasAppSignIn: false, hasCodexCLI: true))
    }
}
