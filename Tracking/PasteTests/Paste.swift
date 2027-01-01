import XCTest

@MainActor final class PasteTests: XCTestCase {
    func look(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    func testPaste() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "sign-in"]; app.launch(); sleep(4); look("sign-in")
        app.terminate()
        app.launchArguments = ["-demo", "code"]; app.launch(); sleep(4); look("code")
        let link = "https://fixture.example.invalid/auth/v1/verify?token=pkce_0123456789abcdef&type=magiclink&redirect_to=keepsake://sign-in"
        UIPasteboard.general.string = link
        sleep(2)
        let paste = app.buttons["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 10), app.debugDescription)
        paste.tap(); sleep(3); look("pasted")
        XCTAssertEqual(app.state, .runningForeground)
        let field = app.textFields.firstMatch
        XCTAssertEqual(field.value as? String, link)
        for (name, items) in [("url", [["public.url": URL(string: link)!]]), ("both", [["public.url": URL(string: link)!, "public.utf8-plain-text": link]]), ("text", [["public.utf8-plain-text": link]])] as [(String, [[String: Any]])] {
            app.buttons["Clear"].tap(); sleep(1)
            UIPasteboard.general.setItems(items); sleep(2)
            look("before-" + name); paste.tap(); sleep(3); look("after-" + name)
            XCTAssertEqual(field.value as? String, link, name)
        }
        app.buttons["Clear"].tap(); sleep(1)
        field.tap(); field.typeText("123456"); sleep(1); look("typed")
        XCTAssertEqual(field.value as? String, "123456")
    }
}
