import XCTest

/// Use the dedicated documentation simulator seeded with make_screenshot_fixture.swift.
final class BirdShareUITests: XCTestCase {
    #if targetEnvironment(simulator)
    private func launchFixture() -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(); app.launch()
        if app.buttons["startModelDownload"].waitForExistence(timeout: 2) { app.buttons["关闭"].tap() }
        let batch = app.buttons["batch-DEMO_3_1.jpg"]
        XCTAssertTrue(batch.waitForExistence(timeout: 15))
        if !batch.label.contains("白头鹎") {
            app.buttons["调整本批"].tap()
            app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "自动鸟名")).firstMatch.tap()
        }
        return app
    }
    func testCountsAndChecklistAssistant() {
        let app = launchFixture()
        app.buttons["summaryDay"].tap()
        let count = app.buttons["editCount-parus major"]
        XCTAssertTrue(count.waitForExistence(timeout: 8))
        if !count.label.contains("估") {
            count.tap()
            app.buttons["resetCount"].tap()
        }
        XCTAssertTrue(count.label.contains("1 只"))
        count.tap()
        app.buttons["增加一只"].tap()
        app.buttons["增加一只"].tap()
        attach(app, "observation-count")
        app.buttons["saveCount"].tap()
        XCTAssertTrue(count.label.contains("3 只"))
        app.navigationBars["当日汇总"].buttons["完成"].tap()
        app.buttons["summaryDay"].tap()
        XCTAssertTrue(count.waitForExistence(timeout: 8))
        XCTAssertTrue(count.label.contains("3 只"))
        attach(app, "count-grid")
        app.buttons["ebirdChecklist"].tap()
        let entry = app.buttons["copyEntry-parus major"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertEqual(entry.label, "复制 大山雀")
        entry.tap()
        XCTAssertEqual(entry.label, "已复制 大山雀")
        app.buttons["手机 · 数量 + 鸟名"].tap()
        XCTAssertEqual(entry.label, "复制 3 大山雀")
        entry.tap()
        XCTAssertEqual(entry.label, "已复制 3 大山雀")
        attach(app, "checklist-assistant")
        app.buttons["排除白头鹎"].tap()
        let copy = app.buttons["copyChecklist"]
        XCTAssertTrue(copy.label.contains("2 种"))
        copy.tap()
        XCTAssertTrue(copy.label.contains("已复制"))
        app.buttons["adjustCount-parus major"].tap()
        app.buttons["resetCount"].tap()
        app.navigationBars["eBird 补录"].buttons["完成"].tap()
        XCTAssertTrue(count.label.contains("估 1 只"))
        app.buttons["ebirdChecklist"].tap()
        app.buttons["shareChecklist"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 6))
    }
    func testEditSpeciesAndMergeWithDailyPick() {
        let app = launchFixture()
        let batch = app.buttons["batch-DEMO_3_1.jpg"]
        app.buttons["summaryDay"].tap()
        let destination = app.buttons["summarySpecies-parus major"]
        XCTAssertTrue(destination.waitForExistence(timeout: 10))
        destination.tap()
        app.buttons["chooseSummary-1"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let original = app.buttons["summarySpecies-pycnonotus sinensis"]
        original.tap()
        let edit = app.buttons["editSummaryName"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(edit.frame.midX, app.navigationBars.staticTexts["白头鹎"].frame.midX)
        edit.tap()
        let field = app.textFields["birdNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Demo Bird")
        app.buttons["saveBirdName"].tap()
        let custom = app.buttons["summarySpecies-manual:demo bird"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        XCTAssertFalse(original.exists)
        custom.tap()
        edit.tap()
        app.buttons["mergeSpecies-parus major"].tap()
        XCTAssertEqual(app.buttons["saveBirdName"].label, "合并")
        attach(app, "rename-species")
        app.buttons["saveBirdName"].tap()
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        XCTAssertFalse(custom.exists)
        XCTAssertTrue(destination.label.contains("12 张"))
        attach(app, "merged-species")
        app.buttons["完成"].tap()
        XCTAssertTrue(batch.label.contains("大山雀"))
        app.terminate()
        app.launch()
        if app.buttons["startModelDownload"].waitForExistence(timeout: 2) { app.buttons["关闭"].tap() }
        app.buttons["summaryDay"].tap()
        XCTAssertTrue(destination.waitForExistence(timeout: 10))
        XCTAssertTrue(destination.label.contains("12 张"))
        app.buttons["exportSummary"].tap()
        XCTAssertTrue(app.buttons["shareSpecies-parus major"].label.contains("DEMO_1_2.jpg"))
        XCTAssertTrue(app.staticTexts["shareSummary"].label.contains("2 种鸟"))
        app.navigationBars["导出当日汇总"].buttons["完成"].tap()
        app.navigationBars["当日汇总"].buttons["完成"].tap()
        app.buttons["调整本批"].tap()
        app.buttons["恢复本批全部自动鸟名"].tap()
        XCTAssertTrue(batch.label.contains("白头鹎"))
    }

    func testShareSelectionAndSaveBothLayouts() {
        let app = launchFixture()
        app.buttons["summaryDay"].tap()
        let species = app.buttons["summarySpecies-parus major"]
        XCTAssertTrue(species.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["saveSummary-parus major"].isHittable)
        attach(app, "species-grid")
        app.buttons["saveSummary-parus major"].tap()
        assertPhotoSaved(app)
        species.tap()
        let second = app.buttons["chooseSummary-1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.tap()
        XCTAssertEqual(second.value as? String, "已选中")
        attach(app, "species-photos")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["完成"].tap()
        app.buttons["summaryDay"].tap()
        XCTAssertTrue(species.waitForExistence(timeout: 10))
        species.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertEqual(second.value as? String, "已选中")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["exportSummary"].tap()
        let all = app.buttons["selectAllShareSpecies"]
        XCTAssertTrue(all.waitForExistence(timeout: 5)); all.tap()
        XCTAssertFalse(app.buttons["shareJSON"].isEnabled)
        XCTAssertFalse(app.buttons["shareListImage"].isEnabled)
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shareSpecies-")).firstMatch
        first.tap(); XCTAssertTrue(app.buttons["shareJSON"].isEnabled)
        XCTAssertTrue(app.staticTexts["shareSummary"].label.contains("1 种鸟"))
        all.tap()
        XCTAssertTrue(app.buttons["shareSpecies-parus major"].label.contains("DEMO_1_2.jpg"))
        let title = app.textFields["shareTitle"]
        title.tap(); title.typeText("河畔观鸟\n")
        attach(app, "share-composer")
        for (button, name) in [("shareListImage", "share-list-preview"), ("shareGridImage", "share-grid-preview")] {
            app.buttons[button].tap()
            XCTAssertTrue(app.images["shareImagePreview"].waitForExistence(timeout: 20))
            attach(app, name)
            app.buttons["saveShareImage"].tap()
            assertPhotoSaved(app)
            app.buttons["返回"].tap()
        }
        XCTAssertEqual(title.value as? String, "河畔观鸟")
        app.buttons["shareJSON"].tap()
        // System share sheet: allow saving/exporting the sole JSON file.
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 5))
        let json = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", "json")).firstMatch
        XCTAssertTrue(json.waitForExistence(timeout: 8))
        attach(app, "share-json-sheet")
    }
    /// Seed the empty simulator's LocalReceiverTest directory with the --multi fixture.
    func testFilteredSummaryReturnsToExactBox() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-receiver-test"]
        app.launch()
        if app.buttons["startModelDownload"].waitForExistence(timeout: 3) { app.buttons["关闭"].tap() }
        let batch = app.buttons["batch-DEMO_3_1.jpg"]
        XCTAssertTrue(batch.waitForExistence(timeout: 10))
        if batch.label.contains("红耳鹎") {
            app.buttons["调整本批"].tap()
            app.buttons["恢复自动鸟名"].tap()
        }
        XCTAssertTrue(batch.label.contains("白头鹎+白鹡鸰"))
        XCTAssertFalse(batch.label.contains("红耳鹎"))
        attach(app, "multi-title")
        app.buttons["summaryDay"].tap()
        let pending = app.buttons["pendingSpecies"]
        XCTAssertTrue(pending.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["summarySpecies-pycnonotus jocosus"].exists)
        attach(app, "filtered-summary")
        pending.tap()
        let suspect = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "红耳鹎", "鸟类检测分数低")).firstMatch
        XCTAssertTrue(suspect.waitForExistence(timeout: 5))
        suspect.tap()
        let row = app.buttons["reviewBird-DEMO_3_2.jpg"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        attach(app, "pending-review")
        row.tap()
        let third = app.buttons["bird-box-bird-3"]
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        XCTAssertEqual(third.value as? String, "已选中")
        XCTAssertEqual(app.staticTexts["photoCounter"].label, "2 / 5")
        app.buttons["candidate-Pycnonotus jocosus"].tap()
        XCTAssertTrue(batch.label.contains("红耳鹎+白头鹎+白鹡鸰"))
        app.buttons["summaryDay"].tap()
        XCTAssertTrue(app.buttons["summarySpecies-pycnonotus jocosus"].waitForExistence(timeout: 8))
        XCTAssertFalse(pending.exists)
        app.buttons["完成"].tap()
        app.buttons["调整本批"].tap()
        app.buttons["恢复自动鸟名"].tap()
    }
    func testNameAndFullPhoto() {
        let app = launchFixture()
        let image = app.images["fullPhotoBitmap"]
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        let name = app.scrollViews["candidateStrip"], crop = app.buttons["enlargedBird"]
        XCTAssertEqual(name.frame.midX, app.frame.midX, accuracy: 1)
        XCTAssertLessThan(name.frame.maxY, crop.frame.minY)
        XCTAssertLessThan(crop.frame.maxY, image.frame.minY)
        XCTAssertLessThan(image.frame.maxY, app.scrollViews["batchStrip"].frame.minY)
        attach(app, "review")
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        XCTAssertFalse(app.buttons["closeBirdFullScreen"].exists)
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.45)).tap()
        let zoom = app.scrollViews["zoomableBird"]
        XCTAssertTrue(zoom.waitForExistence(timeout: 10))
        zoom.doubleTap()
        XCTAssertTrue(app.buttons["saveOriginalFullScreen"].isHittable)
        XCTAssertNotEqual(zoom.value as? String, "1.00×")
        zoom.swipeLeft()
        attach(app, "full-photo")
        app.buttons["saveOriginalFullScreen"].tap()
        assertPhotoSaved(app)
        app.buttons["closeBirdFullScreen"].tap()
        app.buttons["saveFullPhoto"].tap()
        assertPhotoSaved(app)
        app.buttons["saveBirdToPhotos"].tap()
        assertPhotoSaved(app)
        app.buttons["enlargedBird"].tap()
        app.buttons["saveBirdFullScreen"].tap()
        assertPhotoSaved(app)
        app.buttons["closeBirdFullScreen"].tap()
        app.buttons["editBirdName"].tap()
        let field = app.textFields["birdNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Demo Bird")
        app.buttons["saveBirdName"].tap()
        let manual = app.buttons["candidate-manual:Demo Bird"]
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        XCTAssertEqual(manual.value as? String, "已选中")
        XCTAssertTrue(manual.isHittable)
        attach(app, "custom-name")
        app.buttons["调整本批"].tap()
        app.buttons["恢复自动鸟名"].tap()
        XCTAssertTrue(app.buttons["candidate-Pycnonotus sinensis"].waitForExistence(timeout: 5))
    }
    #endif
    private func attach(_ app: XCUIApplication, _ name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = name; screenshot.lifetime = .keepAlways; add(screenshot)
    }
}

extension XCTestCase {
    func assertPhotoSaved(_ app: XCUIApplication) {
        let toast = app.descendants(matching: .any).matching(identifier: "photoSavedToast").firstMatch
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["kTCCServicePhotosAdd-allow-button"]
        let deadline = Date().addingTimeInterval(8)
        // waitForExistence polls after a second and can miss a short-lived notification.
        while !toast.exists {
            if allow.exists { allow.tap() }
            if Date() > deadline { return XCTFail("未看到相册保存提示") }
            Thread.sleep(forTimeInterval: 0.08)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "saved-toast"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: toast)
        waitForExpectations(timeout: 5)
    }
}
