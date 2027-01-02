import XCTest

@MainActor
final class MapInteractionUITests: XCTestCase {
    func testPrepareSyntheticCapture() {
        let app = open("map")
        XCTAssertTrue(app.buttons["circle-menu"].waitForExistence(timeout: 10))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let prompt = springboard.alerts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Motion & Fitness")).firstMatch
        if prompt.waitForExistence(timeout: 5) {
            let decline = prompt.buttons.matching(NSPredicate(format: "label IN %@", ["Don’t Allow", "Don't Allow"])).firstMatch
            XCTAssertTrue(decline.exists)
            decline.tap()
            XCTAssertTrue(prompt.waitForNonExistence(timeout: 5))
        }
    }

    func testSwipeAcrossEveryHeight() {
        for (screen, y) in [("interaction-partial", 0.68), ("interaction-compact", 0.79), ("interaction-expanded", 0.48)] {
            let app = open(screen)
            let name = app.staticTexts["member-name"]
            XCTAssertTrue(name.waitForExistence(timeout: 8))
            XCTAssertEqual(name.label, "Nora")
            let rail = app.buttons["Directions"]
            XCTAssertTrue(rail.exists)
            let before = rail.frame
            drag(app, from: (0.79, y), to: (0.22, y))
            XCTAssertTrue(name.wait(for: \.label, toEqual: "Leon", timeout: 8))
            XCTAssertTrue(app.staticTexts["member-local-time"].exists)
            XCTAssertEqual(rail.frame.minY, before.minY, accuracy: 2)
            drag(app, from: (0.22, y), to: (0.79, y))
            XCTAssertTrue(name.wait(for: \.label, toEqual: "Nora", timeout: 8))
            app.terminate()
        }
    }

    func testMapPanAndEdgeAvatarSelection() {
        let app = open("interaction-map")
        let edge = app.buttons.matching(identifier: "edge-avatar").matching(NSPredicate(format: "label BEGINSWITH %@", "Leon")).firstMatch
        XCTAssertTrue(edge.waitForExistence(timeout: 12))
        let nora = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Nora,")).firstMatch
        XCTAssertTrue(nora.exists)
        drag(app, from: (0.7, 0.34), to: (0.25, 0.34))
        drag(app, from: (0.25, 0.34), to: (0.7, 0.34))
        XCTAssertTrue(edge.waitForExistence(timeout: 8))
        edge.tap()
        let name = app.staticTexts["member-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.label, "Leon")
        XCTAssertTrue(app.buttons["circle-menu"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["member-local-time"].exists)
        let arrived = app.buttons.matching(identifier: "map-avatar").matching(NSPredicate(format: "label BEGINSWITH %@", "Leon")).firstMatch
        XCTAssertTrue(arrived.waitForExistence(timeout: 8))
    }

    func testCircleAndSettingsOverTheSameMap() {
        let app = open("interaction-map")
        let circle = app.buttons["circle-menu"]
        XCTAssertTrue(circle.waitForExistence(timeout: 8))
        let groupLabel = circle.label
        circle.tap()
        XCTAssertTrue(app.buttons["Create group"].waitForExistence(timeout: 4))
        circle.tap()
        XCTAssertTrue(app.buttons["Create group"].waitForNonExistence(timeout: 4))
        circle.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Close Friends")).firstMatch.tap()
        XCTAssertTrue(circle.wait(for: \.label, toEqual: "Close Friends, choose a group", timeout: 5))
        XCTAssertTrue(app.buttons["Create group"].waitForNonExistence(timeout: 4))
        circle.tap()
        let selected = app.buttons["Close Friends, 4 members"]
        XCTAssertTrue(selected.waitForExistence(timeout: 4))
        XCTAssertTrue(selected.isSelected)
        circle.tap()
        XCTAssertTrue(app.buttons["Create group"].waitForNonExistence(timeout: 4))
        let newGroup = circle.label
        app.buttons["map-settings"].tap()
        XCTAssertTrue(app.staticTexts["settings-heading"].waitForExistence(timeout: 5))
        app.buttons["settings-close"].tap()
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        XCTAssertEqual(circle.label, newGroup)
        XCTAssertNotEqual(circle.label, groupLabel)
    }

    func testMemberEntryCameraComparison() async throws {
        for mode in ["centered", "flight", "flight", "centered"] {
            let app = open("interaction-entry-\(mode)")
            let pins = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Leon,"))
            let atStart = pins.matching(identifier: mode == "flight" ? "edge-avatar" : "map-avatar").firstMatch
            XCTAssertTrue(atStart.waitForExistence(timeout: 15))

            app.buttons["Leon"].tap()
            XCTAssertTrue(app.buttons["member-entry-settled"].waitForExistence(timeout: 12))
            XCTAssertEqual(app.staticTexts["member-name"].label, "Leon")
            XCTAssertTrue(app.buttons["circle-menu"].waitForNonExistence(timeout: 5))
            XCTAssertTrue(pins.matching(identifier: "map-avatar").firstMatch.waitForExistence(timeout: 8))
            try await Task.sleep(for: .milliseconds(500))
            app.terminate()
        }
    }

    private func open(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", screen, "-trace-camera", "YES"]
        app.launch()
        return app
    }

    private func drag(_ app: XCUIApplication, from: (CGFloat, CGFloat), to: (CGFloat, CGFloat)) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: from.0, dy: from.1))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: to.0, dy: to.1))
        start.press(forDuration: 0.06, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }
}
