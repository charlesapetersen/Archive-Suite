import AppKit
import SwiftUI
import XCTest

@MainActor
final class ReviewWindowBehaviorTests: XCTestCase {

    // MARK: - S-307: Rotation-to-segmentation handoff preserves window identity and frame

    func testReviewWindowPresenterKeepsSameWindowAcrossTitleChange() {
        let coordinator = ReviewWindowPresenter<Text>.Coordinator()
        defer { coordinator.closeWindow() }
        let key = "S307UnitTest-\(UUID().uuidString)"
        let frameDefaultsKey = "NSWindow Frame Processor Review " + key
        defer { UserDefaults.standard.removeObject(forKey: frameDefaultsKey) }

        coordinator.sync(isPresented: true, title: "Review Rotation", autosaveKey: key,
                         initialSize: CGSize(width: 900, height: 650), screen: NSScreen.main) {
            Text("Rotation")
        }
        guard let initialWindow = coordinator.window else {
            return XCTFail("Expected review window to be created")
        }
        let customFrame = CGRect(x: 120, y: 140, width: 860, height: 610)
        initialWindow.setFrame(customFrame, display: false)
        let resizedFrame = initialWindow.frame

        // Handoff from Review Rotation -> Document Segmentation Review while isPresented stays true
        coordinator.sync(isPresented: true, title: "Document Segmentation Review", autosaveKey: key,
                         initialSize: CGSize(width: 900, height: 650), screen: NSScreen.main) {
            Text("Segmentation")
        }

        XCTAssertTrue(coordinator.window === initialWindow,
                      "S-307: title change must reuse the existing NSWindow instead of closing and recreating it")
        XCTAssertEqual(coordinator.window?.title, "Document Segmentation Review")
        XCTAssertEqual(coordinator.window?.frame, resizedFrame,
                       "S-307: user-resized frame must survive the title handoff")
    }

    // MARK: - S-328: Saved review-window frames clamped onto visible screen

    func testReviewWindowFrameClampClampsPartiallyOffScreenAndOversizedFrames() {
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)

        let offBottomRight = CGRect(x: 1200, y: -300, width: 900, height: 800)
        let clamped1 = ReviewWindowFrameClamp.clamped(offBottomRight, to: visible)
        XCTAssertTrue(visible.contains(clamped1), "clamped frame \(clamped1) must sit inside \(visible)")
        XCTAssertEqual(clamped1.size, CGSize(width: 900, height: 800))

        let oversized = CGRect(x: -400, y: -200, width: 2200, height: 1500)
        let clamped2 = ReviewWindowFrameClamp.clamped(oversized, to: visible)
        XCTAssertTrue(visible.contains(clamped2), "oversized frame \(clamped2) must shrink and clamp into \(visible)")
        XCTAssertEqual(clamped2, visible)
    }

    func testReviewWindowPresenterClampsRestoredPartiallyOffScreenSavedFrame() throws {
        guard let visible = NSScreen.main?.visibleFrame, !visible.isEmpty else {
            throw XCTSkip("No NSScreen.main available in this environment")
        }
        let coordinator = ReviewWindowPresenter<Text>.Coordinator()
        defer { coordinator.closeWindow() }
        let key = "S328UnitTest-\(UUID().uuidString)"
        let frameDefaultsKey = "NSWindow Frame Processor Review " + key
        defer { UserDefaults.standard.removeObject(forKey: frameDefaultsKey) }

        // Put the bottom 300pt (where Confirm/Next/Finish sits) below the screen while keeping the titlebar on-screen
        // so AppKit's default setFrameUsingName does NOT relocate it.
        let saved = "\(Int(visible.maxX - 200)) \(Int(visible.minY - 300)) 900 800 \(Int(visible.minX)) \(Int(visible.minY)) \(Int(visible.width)) \(Int(visible.height)) "
        UserDefaults.standard.set(saved, forKey: frameDefaultsKey)

        coordinator.sync(isPresented: true, title: "Document Segmentation Review", autosaveKey: key,
                         initialSize: nil, screen: NSScreen.main) {
            Text("Segmentation")
        }
        let window = try XCTUnwrap(coordinator.window)
        XCTAssertTrue(visible.contains(window.frame),
                      "S-328: restored frame \(window.frame) must be clamped inside visibleFrame \(visible)")
    }
}
