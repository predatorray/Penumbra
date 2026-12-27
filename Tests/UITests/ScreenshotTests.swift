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
        // The looks are rendered one after the other.
        Thread.sleep(forTimeInterval: 8)
        keep("Home", app)
        app.swipeUp()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.buttons["Open a Photo"].firstMatch.waitForExistence(timeout: 5))
        keep("Get started", app)

        app.buttons["Device"].firstMatch.tap()
        let allow = app.buttons["Allow Access"].firstMatch
        if allow.waitForExistence(timeout: 5) {
            keep("Device before access", app)
            allow.tap()
            // The system asks from another process, and its wording changes between versions.
            let answers = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
            let yes = answers.matching(NSPredicate(format: "label BEGINSWITH 'Allow Full Access' OR label BEGINSWITH 'Allow Access to All'")).firstMatch
            if yes.waitForExistence(timeout: 10) { yes.tap() }
        }
        XCTAssertTrue(app.buttons["Favorites"].firstMatch.waitForExistence(timeout: 20), "filters show once access is given")
        Thread.sleep(forTimeInterval: 3)
        keep("Device", app)

        app.buttons["Studio"].firstMatch.tap()
        XCTAssertTrue(app.buttons["All Edits"].firstMatch.waitForExistence(timeout: 10))
        keep("Studio", app)
        // The Home tab has a button for the same photo, out of sight by now.
        guard let tile = app.buttons.matching(NSPredicate(format: "label == 'Demo'")).allElementsBoundByIndex.first(where: \.isHittable) else {
            return XCTFail("The demo photo is not in the Studio")
        }
        tile.tap()
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 20))
        for tool in ["Adjust", "Looks", "Crop", "Heal", "Mask"] {
            // The keyboard shortcuts are invisible buttons with the same names.
            guard let button = app.buttons.matching(NSPredicate(format: "label == %@", tool))
                .allElementsBoundByIndex.first(where: \.isHittable) else { XCTFail("No \(tool) button"); continue }
            if !button.isSelected { button.tap() }
            // Every look is rendered for its thumbnail, which is slow in the simulator.
            Thread.sleep(forTimeInterval: tool == "Looks" ? 15 : 1.5)
            keep(tool, app)
            if tool == "Looks" { describeALook(in: app) }
            if tool == "Adjust" || tool == "Crop" { hideControls(of: tool, in: app) }
        }
        lookBack(in: app)

        // The one in the top bar; masks have another. iOS 18 says a menu can't be hit, though a tap in its place opens it.
        guard let more = app.buttons.matching(NSPredicate(format: "label == 'More'")).allElementsBoundByIndex
            .filter({ !$0.frame.isEmpty }).min(by: { $0.frame.minY < $1.frame.minY }) else { return XCTFail("No More button") }
        more.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let info = app.buttons.matching(NSPredicate(format: "label == 'Photo Info'"))
        XCTAssertTrue(info.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        guard let item = info.allElementsBoundByIndex.first(where: \.isHittable) else { return XCTFail("No Photo Info in the menu") }
        item.tap()
        XCTAssertTrue(app.buttons["Add Location"].firstMatch.waitForExistence(timeout: 10))
        keep("Photo Info", app)
        app.buttons["Add Location"].firstMatch.tap()
        let field = app.textFields["Place, address or coordinates"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("48.8584, 2.2945\n")
        XCTAssertTrue(app.staticTexts["48.85840° N, 2.29450° E"].firstMatch.waitForExistence(timeout: 10))
        keep("Location", app)
    }

    /// A tap on the photo hides the controls, and another brings them back.
    @MainActor
    private func hideControls(of tool: String, in app: XCUIApplication) {
        let canvas = app.descendants(matching: .any)["canvas"].firstMatch
        guard canvas.waitForExistence(timeout: 5) else { return XCTFail("No canvas") }
        let before = canvas.frame
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertGreaterThan(canvas.frame.width * canvas.frame.height, before.width * before.height, "the photo gets the room in \(tool)")
        keep("\(tool), controls hidden", app)
        // Near the bottom, where the hidden tray of an iPhone was and must not catch the tap.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: tool == "Crop" ? 0.5 : 0.9)).tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(canvas.frame, before, "the controls of \(tool) are back")
    }

    /// The demo comes with a stand-in for the language model, which simulators don't have.
    @MainActor
    private func describeALook(in app: XCUIApplication) {
        let tile = app.buttons["Describe"].firstMatch
        guard tile.waitForExistence(timeout: 5) else { return XCTFail("No Describe tile") }
        tile.tap()
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Describe the edit'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Apply"].firstMatch.isEnabled, "nothing to apply yet")
        field.tap()
        field.typeText("a quiet evening, darker sky")
        Thread.sleep(forTimeInterval: 1)
        keep("Describe", app)
        app.buttons["Apply"].firstMatch.tap()
        let written = app.buttons["Quiet Evening"].firstMatch
        XCTAssertTrue(written.waitForExistence(timeout: 90), "the look takes the name it was given")
        Thread.sleep(forTimeInterval: 3)
        keep("Described", app)
    }

    /// Goes back to the original photo and then to the finished edit again.
    @MainActor
    private func lookBack(in app: XCUIApplication) {
        let history = app.buttons["Edit History"].firstMatch, original = app.buttons["Original"].firstMatch
        let latest = app.buttons["Show Latest"].firstMatch
        guard history.waitForExistence(timeout: 10) else { return XCTFail("No Edit History button") }
        history.tap()
        guard original.waitForExistence(timeout: 10) else { return XCTFail("The original is not in the list of steps") }
        Thread.sleep(forTimeInterval: 1.5)
        keep("History", app)
        // Tapping scrolls to it where the steps don't all fit.
        original.tap()
        guard latest.waitForExistence(timeout: 10) else { return XCTFail("No way back to the finished edit") }
        Thread.sleep(forTimeInterval: 1.5)
        keep("History, looking back", app)
        latest.tap()
        XCTAssertTrue(latest.waitForNonExistence(timeout: 10))
        history.tap()
    }

    @MainActor
    private func keep(_ name: String, _ app: XCUIApplication) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
