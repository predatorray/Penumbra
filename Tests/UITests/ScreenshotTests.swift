import XCTest

/// Walks through the tools on the demo photo and keeps a picture of each. The pictures are in the
/// test report, under the attachments of this test.
final class ScreenshotTests: XCTestCase {
    @MainActor
    func testEveryToolOpens() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()

        // It may already be gone by the time the app counts as launched.
        let opening = app.descendants(matching: .any)["Opening"].firstMatch
        if opening.exists { keep("Opening", app) }
        XCTAssertTrue(opening.waitForNonExistence(timeout: 20))

        let photo = app.buttons["Demo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 20))
        keep("Library", app)
        photo.tap()
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 20))
        for tool in ["Adjust", "Looks", "Crop", "Heal", "Mask"] {
            // The keyboard shortcuts are invisible buttons with the same names.
            guard let button = app.buttons.matching(NSPredicate(format: "label == %@", tool))
                .allElementsBoundByIndex.first(where: \.isHittable) else { XCTFail("No \(tool) button"); continue }
            if !button.isSelected { button.tap() }
            // Every look is rendered for its thumbnail, which is slow in the simulator.
            Thread.sleep(forTimeInterval: tool == "Looks" ? 15 : 1.5)
            keep(tool, app)
        }
    }

    @MainActor
    private func keep(_ name: String, _ app: XCUIApplication) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
