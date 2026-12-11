import XCTest

final class ModelSetupUITests: XCTestCase {
    func testFirstLaunchSetupAndDismissal() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(); app.launch()
        let download = app.buttons["startModelDownload"]
        XCTAssertTrue(download.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["从 GitHub Releases 下载"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "first-run-model-setup"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["关闭"].tap()
        XCTAssertTrue(app.buttons["addPhoto"].waitForExistence(timeout: 10))
    }
    /// Explicit integration test: run only against a dedicated empty simulator and a published release.
    func testPublishedModelDownloadPauseResumeAndInstall() {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        let start = app.buttons["startModelDownload"]
        XCTAssertTrue(start.waitForExistence(timeout: 20)); start.tap()
        let pause = app.buttons["pauseModelDownload"]
        XCTAssertTrue(pause.waitForExistence(timeout: 20)); pause.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        XCTAssertEqual(start.label, "继续安装"); start.tap()
        let finish = app.buttons["finishModelSetup"]
        XCTAssertTrue(finish.waitForExistence(timeout: 1200)); finish.tap()
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["addPhoto"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["startModelDownload"].exists)
    }
    func testDocumentationPortrait() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(); app.launch()
        if app.buttons["startModelDownload"].waitForExistence(timeout: 3) { app.buttons["关闭"].tap() }
        XCTAssertTrue(app.buttons["enlargedBird"].waitForExistence(timeout: 20))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "documentation-portrait"; shot.lifetime = .keepAlways; add(shot)
    }
    func testDocumentationLandscape() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication(); app.launch()
        if app.buttons["startModelDownload"].waitForExistence(timeout: 3) { app.buttons["关闭"].tap() }
        XCTAssertTrue(app.buttons["enlargedBird"].waitForExistence(timeout: 20))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "documentation-landscape"; shot.lifetime = .keepAlways; add(shot)
    }
}
