import XCTest

/// Use the dedicated documentation simulator seeded with make_screenshot_fixture.swift.
final class BirdShareUITests: XCTestCase {
    func testShareSelectionAndSaveBothLayouts() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(); app.launch()
        if app.buttons["startModelDownload"].waitForExistence(timeout: 2) { app.buttons["关闭"].tap() }
        XCTAssertTrue(app.buttons["shareDay"].waitForExistence(timeout: 20)); app.buttons["shareDay"].tap()
        let all = app.buttons["selectAllShareBatches"]
        XCTAssertTrue(all.waitForExistence(timeout: 5)); all.tap()
        XCTAssertFalse(app.buttons["shareJSON"].isEnabled)
        XCTAssertFalse(app.buttons["shareListImage"].isEnabled)
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shareBatch-")).firstMatch
        first.tap(); XCTAssertTrue(app.buttons["shareJSON"].isEnabled)
        XCTAssertTrue(app.staticTexts["shareSummary"].label.contains("1 批"))
        all.tap()
        let title = app.textFields["shareTitle"]
        title.tap(); title.typeText("河畔观鸟\n")
        attach(app, "share-composer")
        for (button, name) in [("shareListImage", "share-list-preview"), ("shareGridImage", "share-grid-preview")] {
            app.buttons[button].tap()
            XCTAssertTrue(app.images["shareImagePreview"].waitForExistence(timeout: 20))
            attach(app, name)
            app.buttons["saveShareImage"].tap()
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allow = system.buttons.matching(NSPredicate(format: "label IN %@", ["仅添加照片", "允许", "Allow Adding Photos", "Allow"])).firstMatch
            if allow.waitForExistence(timeout: 3) { allow.tap() }
            XCTAssertTrue(app.alerts["分享长图"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["长图已保存到系统相册，可以分享至社交媒体。"].exists)
            app.alerts["分享长图"].buttons["好"].tap()
            app.buttons["返回"].tap()
        }
        XCTAssertEqual(title.value as? String, "河畔观鸟")
        app.buttons["shareJSON"].tap()
        // System share sheet: allow saving/exporting the sole JSON file.
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["LP.CaptionBar.BottomCaption"].label.contains("JSON"))
        attach(app, "share-json-sheet")
    }
    private func attach(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = name; screenshot.lifetime = .keepAlways; add(screenshot)
    }
}
