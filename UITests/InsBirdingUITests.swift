import XCTest

final class InsBirdingUITests: XCTestCase {
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
    private func waitForZoom(_ view: XCUIElement, above value: Double) {
        let predicate = NSPredicate { _, _ in
            let text = view.value as? String ?? "0"
            return (Double(text.replacingOccurrences(of: "×", with: "")) ?? 0) > value
        }
        expectation(for: predicate, evaluatedWith: view)
        waitForExpectations(timeout: 10)
    }
    func testAdaptiveReviewAndFullScreenGestures() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication(); app.launchArguments = ["--start-receiver"]; app.launch()
        let sample = app.buttons["batch-DSC01757-sig.jpg"]
        XCTAssertTrue(sample.waitForExistence(timeout: 20)); sample.tap()
        let photo = app.buttons["representativePhotoSelection"], species = app.buttons["candidate-Phoenicurus auroreus"]
        XCTAssertTrue(photo.isHittable); XCTAssertTrue(species.isHittable)
        XCTAssertFalse(app.staticTexts["DSC01757-sig.jpg"].exists)
        let strip = app.scrollViews["candidateStrip"]
        XCTAssertTrue(strip.exists)
        strip.swipeLeft(); strip.swipeRight()
        XCTAssertTrue(app.buttons["candidate-Phoenicurus auroreus"].isHittable)
        XCTAssertEqual(photo.label, "已设为代表照片"); XCTAssertEqual(species.value as? String, "已选中")
        XCTAssertTrue(app.staticTexts["09:58:03"].firstMatch.exists)
        attach(app, "landscape-review")

        XCUIDevice.shared.orientation = .portrait
        let batches = app.scrollViews["batchStrip"]
        XCTAssertTrue(batches.waitForExistence(timeout: 10))
        XCTAssertTrue(photo.isHittable); XCTAssertTrue(species.isHittable)
        XCTAssertFalse(app.scrollViews["photoStrip"].exists)
        let next = app.buttons["下一张"]
        XCTAssertGreaterThanOrEqual(next.frame.width, 44)
        XCTAssertGreaterThanOrEqual(next.frame.height, 44)
        XCTAssertLessThan(batches.frame.maxY, app.scrollViews["candidateStrip"].frame.minY)
        XCTAssertFalse(app.staticTexts["DSC01757-sig.jpg"].exists)
        attach(app, "portrait-review")

        let bird = app.buttons["enlargedBird"]
        XCTAssertTrue(bird.isHittable); bird.tap()
        let zoom = app.scrollViews["zoomableBird"]
        XCTAssertTrue(zoom.waitForExistence(timeout: 15))
        zoom.pinch(withScale: 2, velocity: 1)
        waitForZoom(zoom, above: 1.2)
        attach(app, "bird-pinched")
        zoom.swipeLeft()
        attach(app, "bird-panned")
        zoom.doubleTap()
        XCTAssertEqual(zoom.value as? String, "1.00×")
        zoom.doubleTap()
        waitForZoom(zoom, above: 2)
        XCUIDevice.shared.orientation = .landscapeLeft
        app.buttons["closeBirdFullScreen"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 10)); XCTAssertTrue(photo.isHittable)
        XCTAssertEqual(photo.label, "已设为代表照片"); XCTAssertEqual(species.value as? String, "已选中")
        XCTAssertFalse(app.staticTexts["InsBirding"].exists)

        // Navigate the real camera burst without changing either confirmed decision.
        let burst = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "batch-DSC030")).firstMatch
        XCTAssertTrue(burst.exists); burst.tap()
        let counter = app.staticTexts["photoCounter"]
        let before = counter.label
        if app.buttons["下一张"].isEnabled {
            app.buttons["下一张"].tap()
            XCTAssertNotEqual(counter.label, before)
            app.buttons["上一张"].tap()
            XCTAssertEqual(counter.label, before)
        }
        attach(app, "camera-burst-landscape")
        app.terminate(); app.launch()
        XCTAssertTrue(burst.waitForExistence(timeout: 10)); burst.tap()
        XCTAssertEqual(photo.label, "已设为代表照片"); XCTAssertEqual(species.value as? String, "已选中")
    }
    func testIdleFollowsOnlyNewBatchAfterTenSeconds() throws {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app=XCUIApplication();app.launchArguments=["--test-idle-follow"];app.launch()
        let first=app.buttons["batch-DSC03118.JPG"],second=app.buttons["batch-DSC03131.JPG"],third=app.buttons["batch-DSC03141.JPG"]
        XCTAssertTrue(first.waitForExistence(timeout:20));first.tap()
        XCTAssertTrue(second.waitForExistence(timeout:10))
        XCTAssertEqual(first.value as? String,"已选中");XCTAssertEqual(second.value as? String,"未选中")
        first.tap()
        XCTAssertTrue(third.waitForExistence(timeout:20))
        XCTAssertEqual(third.value as? String,"已选中");XCTAssertEqual(first.value as? String,"未选中")
        attach(app,"idle-new-batch-follow")
        app.terminate();app.launchArguments=["--start-receiver"];app.launch()
    }
    func testNoDevelopmentControlsInSettings() throws {
        let app=XCUIApplication();app.launchArguments=["--start-receiver"];app.launch()
        app.buttons["连接与设置"].tap()
        XCTAssertTrue(app.staticTexts["本地识别"].waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["运行 56 张本机分类对照"].exists)
        XCTAssertFalse(app.staticTexts["计算方式"].exists)
        XCTAssertFalse(app.textFields["http://Mac的IP:8765"].exists)
        XCTAssertTrue(app.buttons["重试待识别照片"].exists)
        attach(app,"local-model-settings")
        app.buttons["完成"].tap()
    }
    func testActualIPhoneReviewAfterCameraTransfer() throws {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.activate()
        let batches=app.scrollViews["batchStrip"]
        XCTAssertTrue(batches.waitForExistence(timeout:15))
        let batch=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","batch-")).firstMatch
        XCTAssertTrue(batch.waitForExistence(timeout:15));batch.tap()
        let bird=app.buttons["enlargedBird"]
        XCTAssertTrue(bird.waitForExistence(timeout:30))
        for id in ["representativePhotoSelection","enlargedBird"] {
            let button=app.buttons[id];XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.minX,app.frame.minX)
            XCTAssertLessThanOrEqual(button.frame.maxX,app.frame.maxX)
            XCTAssertLessThanOrEqual(button.frame.maxY,app.frame.maxY)
        }
        XCTAssertLessThan(batches.frame.maxY,app.scrollViews["candidateStrip"].frame.minY)
        XCTAssertFalse(app.scrollViews["photoStrip"].exists)
        attach(app,"iphone-native-review")
        bird.tap()
        let zoom=app.scrollViews["zoomableBird"];XCTAssertTrue(zoom.waitForExistence(timeout:10))
        zoom.pinch(withScale:1.8,velocity:1);waitForZoom(zoom,above:1.2)
        zoom.swipeLeft();attach(app,"iphone-native-bird-zoom")
        app.buttons["closeBirdFullScreen"].tap()
        app.scrollViews["candidateStrip"].swipeLeft();app.scrollViews["candidateStrip"].swipeRight()
        app.buttons["连接与设置"].tap()
        XCTAssertTrue(app.staticTexts["本地识别"].waitForExistence(timeout:10))
        XCTAssertFalse(app.staticTexts["计算方式"].exists)
        XCTAssertFalse(app.buttons["运行 56 张本机分类对照"].exists)
        attach(app,"iphone-native-settings")
        app.buttons["完成"].tap()
    }
    func testDateMenuUsesOnlyPhotoDates() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Requires the isolated UI date fixture.")
        #else
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launch()
        let menu=app.buttons["batchDateMenu"];XCTAssertTrue(menu.waitForExistence(timeout:15))
        XCTAssertTrue(menu.isHittable)
        XCTAssertTrue(app.buttons["addPhoto"].isHittable)
        XCTAssertTrue(app.buttons["导出当日记录"].isHittable)
        XCTAssertEqual(app.buttons["addPhoto"].frame.midY,menu.frame.midY,accuracy:3)
        XCTAssertEqual(menu.frame.midY,app.buttons["ftpRunState"].frame.midY,accuracy:3)
        XCTAssertLessThanOrEqual(menu.frame.maxY,app.scrollViews["batchStrip"].frame.minY)
        XCTAssertTrue(menu.staticTexts["12/11"].exists)
        attach(app,"phone-date-in-top-toolbar")
        menu.tap()
        XCTAssertFalse(app.datePickers.firstMatch.exists)
        XCTAssertTrue(app.buttons["date-option-2026-12-11"].exists)
        XCTAssertTrue(app.buttons["date-option-2026-12-10"].exists)
        XCTAssertFalse(app.buttons["date-option-2026-12-09"].exists)
        attach(app,"date-list-only-existing-days")
        app.buttons["date-option-2026-12-10"].tap()
        XCTAssertEqual(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","batch-")).count,1)
        menu.tap();app.buttons["date-option-2026-12-11"].tap()
        XCTAssertEqual(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","batch-")).count,2)
        #endif
    }
    func testDirectChoicesRestoreWithoutReordering() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Changes decisions only in the disposable simulator fixture.")
        #else
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launch()
        let batch=app.buttons["batch-DSC03152.JPG"];XCTAssertTrue(batch.waitForExistence(timeout:15));batch.tap()
        XCTAssertFalse(app.buttons["confirmPhoto"].exists);XCTAssertFalse(app.buttons["confirmSpecies"].exists)
        let strip=app.scrollViews["candidateStrip"],a=app.buttons["candidate-Calidris ptilocnemis"],b=app.buttons["candidate-Calidris alpina"]
        XCTAssertGreaterThanOrEqual(strip.frame.minY,app.buttons["enlargedBird"].frame.maxY)
        XCTAssertLessThanOrEqual(strip.frame.maxY,app.frame.maxY)
        XCTAssertEqual(a.value as? String,"已选中")
        strip.swipeLeft();XCTAssertEqual(a.value as? String,"已选中")
        b.tap();XCTAssertEqual(b.value as? String,"已选中")
        XCTAssertLessThan(a.frame.minX,b.frame.minX)
        app.buttons["下一批"].tap();app.buttons["上一批"].tap()
        XCTAssertEqual(b.value as? String,"已选中");XCTAssertTrue(b.isHittable)
        XCTAssertGreaterThanOrEqual(b.frame.minX,strip.frame.minX-1)
        XCTAssertLessThanOrEqual(b.frame.maxX,strip.frame.maxX+1)
        strip.swipeRight();a.tap();XCTAssertEqual(a.value as? String,"已选中")
        app.buttons["下一张"].tap()
        let photoSelection=app.buttons["representativePhotoSelection"]
        XCTAssertTrue(photoSelection.waitForExistence(timeout:10));XCTAssertEqual(photoSelection.value as? String,"未选中")
        attach(app,"representative-photo-unselected-ring")
        photoSelection.coordinate(withNormalizedOffset:CGVector(dx:0.2,dy:0.2)).tap()
        XCTAssertEqual(photoSelection.value as? String,"已选中")
        let counter=app.staticTexts["photoCounter"].label
        XCTAssertEqual(counter,"2 / 11")
        app.buttons["下一批"].tap();app.buttons["上一批"].tap()
        XCTAssertEqual(app.staticTexts["photoCounter"].label,counter)
        XCTAssertEqual(photoSelection.value as? String,"已选中")
        XCTAssertEqual(a.value as? String,"已选中")
        XCTAssertLessThan(b.frame.minX,a.frame.minX)
        XCTAssertGreaterThanOrEqual(a.frame.minX,strip.frame.minX-1)
        XCTAssertLessThanOrEqual(a.frame.maxX,strip.frame.maxX+1)
        attach(app,"direct-selection-restored-on-representative-photo")
        app.terminate();app.launch()
        let restored=app.buttons["batch-DSC03153.JPG"];XCTAssertTrue(restored.waitForExistence(timeout:15));restored.tap()
        XCTAssertEqual(app.staticTexts["photoCounter"].label,counter)
        XCTAssertEqual(photoSelection.value as? String,"已选中");XCTAssertEqual(a.value as? String,"已选中")
        #endif
    }
    func testFTPStatusTemporarilyShowsEndpoint() throws {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["--start-receiver"];app.launch()
        let status=app.buttons["ftpRunState"];XCTAssertTrue(status.waitForExistence(timeout:15))
        expectation(for:NSPredicate(format:"label CONTAINS %@","运行"),evaluatedWith:status);waitForExpectations(timeout:10)
        status.tap()
        let port=app.staticTexts["ftpEndpointPort"]
        XCTAssertTrue(port.waitForExistence(timeout:3));XCTAssertTrue(port.label.contains("2121"))
        XCTAssertFalse(app.staticTexts["ftpEndpointAddress"].label.isEmpty)
        attach(app,"ftp-endpoint-popover")
        expectation(for:NSPredicate(format:"exists == false"),evaluatedWith:port);waitForExpectations(timeout:7)
        XCTAssertTrue(status.label.contains("运行"))
    }
    func testLongPressDeletesUnselectedBatchWithConfirmation() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Deletion requires the disposable simulator fixture.")
        #else
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launch()
        let first=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND identifier != %@","batch-","batch-DSC03163.JPG")).firstMatch,target=app.buttons["batch-DSC03163.JPG"]
        XCTAssertTrue(first.waitForExistence(timeout:15));first.tap()
        XCTAssertEqual(target.value as? String,"未选中")
        target.press(forDuration:0.8);app.buttons["删除批次"].tap()
        XCTAssertTrue(app.buttons["删除本批照片与记录"].waitForExistence(timeout:5))
        attach(app,"long-press-delete-confirmation")
        XCTAssertTrue(app.alerts.buttons["取消"].waitForExistence(timeout:3))
        app.alerts.buttons["取消"].tap()
        expectation(for:NSPredicate(format:"exists == false"),evaluatedWith:app.buttons["删除本批照片与记录"]);waitForExpectations(timeout:3)
        XCTAssertTrue(target.exists);XCTAssertEqual(first.value as? String,"已选中")
        target.press(forDuration:0.8);app.buttons["删除批次"].tap();app.buttons["删除本批照片与记录"].tap()
        expectation(for:NSPredicate(format:"exists == false"),evaluatedWith:target);waitForExpectations(timeout:5)
        XCTAssertEqual(first.value as? String,"已选中")
        app.terminate();app.launch();XCTAssertTrue(first.waitForExistence(timeout:15));XCTAssertFalse(target.exists)
        #endif
    }
    func testUpdatedPhoneControlsAndPhotoSources() throws {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        let system=XCUIApplication(bundleIdentifier:"com.apple.springboard")
        if system.buttons["kTCCServicePhotosAdd-allow-button"].firstMatch.exists { system.buttons["kTCCServicePhotosAdd-allow-button"].firstMatch.tap() }
        let app=XCUIApplication();app.launchArguments=["--start-receiver"];app.launch()
        let batches=app.scrollViews["batchStrip"]
        XCTAssertTrue(batches.waitForExistence(timeout:15))
        app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","batch-")).firstMatch.tap()
        XCTAssertFalse(app.scrollViews["photoStrip"].exists)
        let previousBatch=app.buttons["上一批"],nextBatch=app.buttons["下一批"]
        XCTAssertLessThanOrEqual(previousBatch.frame.maxX,batches.frame.minX+1)
        XCTAssertGreaterThanOrEqual(nextBatch.frame.minX,batches.frame.maxX-1)
        XCTAssertEqual(previousBatch.frame.midY,batches.frame.midY,accuracy:2)
        XCTAssertFalse(previousBatch.isEnabled)
        nextBatch.tap();XCTAssertTrue(previousBatch.isEnabled);previousBatch.tap()
        XCTAssertFalse(previousBatch.isEnabled)
        XCTAssertTrue(app.buttons["saveBirdToPhotos"].isHittable)
        let image=app.images["fullPhotoBitmap"],previous=app.buttons["上一张"],next=app.buttons["下一张"]
        XCTAssertTrue(image.waitForExistence(timeout:10));XCTAssertTrue(next.isHittable)
        XCTAssertLessThanOrEqual(previous.frame.maxX,image.frame.minX+1)
        XCTAssertGreaterThanOrEqual(next.frame.minX,image.frame.maxX-1)
        let counter=app.staticTexts["photoCounter"].label;next.tap()
        XCTAssertNotEqual(app.staticTexts["photoCounter"].label,counter);previous.tap()
        XCTAssertTrue(app.buttons["ftpRunState"].label.contains("运行"))
        app.buttons["toggleFTP"].tap()
        let stopped=NSPredicate(format:"label CONTAINS %@","停止")
        expectation(for:stopped,evaluatedWith:app.buttons["ftpRunState"]);waitForExpectations(timeout:5)
        app.buttons["toggleFTP"].tap()
        expectation(for:NSPredicate(format:"label CONTAINS %@","运行"),evaluatedWith:app.buttons["ftpRunState"]);waitForExpectations(timeout:10)
        XCTAssertLessThan(app.buttons["toggleFTP"].frame.maxY,batches.frame.minY)
        attach(app,"phone-v2-focused-review")
        app.buttons["addPhoto"].tap()
        XCTAssertTrue(app.buttons["从相册选择"].waitForExistence(timeout:5));XCTAssertTrue(app.buttons["拍照"].exists)
        app.buttons["从相册选择"].tap()
        // Open only the system picker; never choose a private asset for an automated test.
        let cancel=app.buttons.matching(NSPredicate(format:"label IN %@",["取消","Cancel"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout:10));cancel.tap()
        XCTAssertTrue(app.buttons["saveBirdToPhotos"].waitForExistence(timeout:10))
        app.buttons["saveBirdToPhotos"].tap()
        let springboard=XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let allow=springboard.buttons.matching(NSPredicate(format:"label IN %@",["仅添加照片","允许","Allow Adding Photos","Allow"])).firstMatch
        if allow.waitForExistence(timeout:3) { allow.tap() }
        XCTAssertTrue(app.alerts["保存鸟图"].waitForExistence(timeout:15))
        XCTAssertTrue(app.staticTexts["鸟图已保存到系统相册。"].exists)
        app.alerts["保存鸟图"].buttons["好"].tap()
        app.buttons["enlargedBird"].tap()
        XCTAssertTrue(app.scrollViews["zoomableBird"].waitForExistence(timeout:10))
        let fullScreenSave=app.buttons["saveBirdFullScreen"]
        expectation(for:NSPredicate(format:"hittable == true"),evaluatedWith:fullScreenSave);waitForExpectations(timeout:5)
        fullScreenSave.tap()
        XCTAssertTrue(app.alerts["保存鸟图"].waitForExistence(timeout:10))
        XCTAssertTrue(app.staticTexts["鸟图已保存到系统相册。"].exists)
        app.alerts["保存鸟图"].buttons["好"].tap()
        attach(app,"phone-v2-fullscreen")
        app.scrollViews["zoomableBird"].pinch(withScale:1.8,velocity:1)
        waitForZoom(app.scrollViews["zoomableBird"],above:1.2)
        app.buttons["closeBirdFullScreen"].tap()
    }
    func testUpdatedTabletLayout() throws {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app=XCUIApplication();app.launchArguments=["--start-receiver"];app.launch()
        let batch=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","batch-")).firstMatch
        XCTAssertTrue(batch.waitForExistence(timeout:15));batch.tap()
        XCTAssertTrue(app.scrollViews["photoStrip"].waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["saveBirdToPhotos"].isHittable)
        XCTAssertFalse(app.buttons["confirmPhoto"].exists)
        XCTAssertFalse(app.buttons["confirmSpecies"].exists)
        XCTAssertTrue(app.buttons["representativePhotoSelection"].isHittable)
        XCTAssertTrue(app.buttons["batchDateMenu"].isHittable)
        XCTAssertEqual(app.buttons["batchDateMenu"].frame.midY,app.buttons["连接与设置"].frame.midY,accuracy:3)
        XCTAssertTrue(app.buttons["导出当日记录"].isHittable)
        XCTAssertTrue(app.buttons["addPhoto"].isHittable)
        XCTAssertLessThan(app.buttons["toggleFTP"].frame.midX,app.images["fullPhotoBitmap"].frame.minX)
        XCTAssertGreaterThan(app.buttons["toggleFTP"].frame.minY,batch.frame.maxY)
        XCTAssertGreaterThan(app.frame.width,app.frame.height)
        let crop=app.buttons["enlargedBird"]
        XCTAssertLessThanOrEqual(crop.frame.maxX,app.frame.maxX)
        XCTAssertLessThanOrEqual(crop.frame.maxY,app.frame.maxY)
        XCTAssertGreaterThanOrEqual(app.scrollViews["candidateStrip"].frame.minY,app.scrollViews["photoStrip"].frame.maxY)
        print("Landscape app bounds: \(app.frame), screen: \(XCUIScreen.main.screenshot().image.size)")
        let landscape=XCTAttachment(screenshot:XCUIScreen.main.screenshot());landscape.name="tablet-v3-landscape-screen";landscape.lifetime = .keepAlways;add(landscape)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.scrollViews["batchStrip"].waitForExistence(timeout:10))
        XCTAssertFalse(app.scrollViews["photoStrip"].exists)
        XCTAssertLessThan(app.buttons["toggleFTP"].frame.maxY,app.scrollViews["batchStrip"].frame.minY)
        attach(app,"tablet-v3-portrait")
    }
    func testDeleteBatchOnIsolatedSimulator() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Deletion UI test is limited to the disposable simulator fixture.")
        #else
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launch()
        let batches=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","batch-"))
        XCTAssertTrue(batches.firstMatch.waitForExistence(timeout:15))
        let count=batches.count;XCTAssertGreaterThan(count,1)
        let target=batches.firstMatch;let targetID=target.identifier;target.tap()
        app.buttons[targetID].press(forDuration:0.8);app.buttons["删除批次"].tap()
        XCTAssertTrue(app.buttons["删除本批照片与记录"].waitForExistence(timeout:5))
        attach(app,"delete-batch-confirmation")
        XCTAssertTrue(app.alerts.buttons["取消"].waitForExistence(timeout:3))
        app.alerts.buttons["取消"].tap()
        expectation(for:NSPredicate(format:"exists == false"),evaluatedWith:app.buttons["删除本批照片与记录"]);waitForExpectations(timeout:3)
        XCTAssertTrue(app.buttons[targetID].exists)
        app.buttons[targetID].press(forDuration:0.8);app.buttons["删除批次"].tap()
        app.buttons["删除本批照片与记录"].tap()
        expectation(for:NSPredicate(format:"exists == false"),evaluatedWith:app.buttons[targetID]);waitForExpectations(timeout:5)
        XCTAssertEqual(batches.count,count-1)
        app.terminate();app.launch()
        XCTAssertTrue(batches.firstMatch.waitForExistence(timeout:15))
        XCTAssertEqual(batches.count,count-1);XCTAssertFalse(app.buttons[targetID].exists)
        #endif
    }
    func testPhoneWidthLayout() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--start-receiver", "--phone-layout-preview"]; app.launch()
        let batches = app.scrollViews["batchStrip"]
        XCTAssertTrue(batches.waitForExistence(timeout: 15))
        XCTAssertEqual(batches.frame.width + 88, 393, accuracy: 1)
        for id in ["representativePhotoSelection", "enlargedBird"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.minX, batches.frame.minX - 44)
            XCTAssertLessThanOrEqual(button.frame.maxX, batches.frame.maxX + 44)
        }
        XCTAssertFalse(app.scrollViews["photoStrip"].exists)
        XCTAssertTrue(app.buttons["上一张"].isHittable)
        XCTAssertTrue(app.buttons["下一张"].isHittable)
        attach(app, "phone-width-preview-on-ipad")
        app.terminate(); app.launchArguments = ["--start-receiver"]; app.launch()
    }
    func testMultipleBirdsSwitchCropAndSpecies() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication(); app.launchArguments = ["--start-receiver"]; app.launch()
        let batch = app.buttons["batch-斑嘴鸭_DSC08888-sig.jpg"]
        XCTAssertTrue(batch.waitForExistence(timeout: 20)); batch.tap()
        let first = app.buttons["bird-box-bird-1"], second = app.buttons["bird-box-bird-2"]
        XCTAssertTrue(second.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "bird-box-")).count, 6)
        XCTAssertEqual(first.value as? String, "已选中")
        XCTAssertTrue(app.buttons["candidate-Anas zonorhyncha"].isHittable)
        second.tap()
        XCTAssertEqual(second.value as? String, "已选中")
        XCTAssertEqual(first.value as? String, "未选中")
        XCTAssertTrue(app.buttons["candidate-Anas platyrhynchos"].isHittable)
        XCTAssertTrue(app.staticTexts["birdSelection"].label.contains("2/6"))
        attach(app, "multi-bird-second-selected")
        app.buttons["enlargedBird"].tap()
        XCTAssertTrue(app.scrollViews["zoomableBird"].waitForExistence(timeout: 10))
        attach(app, "multi-bird-selected-crop-fullscreen")
        app.buttons["closeBirdFullScreen"].tap()
        XCTAssertEqual(second.value as? String, "已选中")
        // The entire bird box is tappable, not only its number badge.
        app.images["fullPhotoBitmap"].coordinate(withNormalizedOffset:CGVector(dx:0.532715,dy:0.378982)).tap()
        XCTAssertEqual(first.value as? String, "已选中")
        XCTAssertTrue(app.buttons["candidate-Anas zonorhyncha"].isHittable)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.scrollViews["batchStrip"].waitForExistence(timeout: 10))
        second.tap()
        XCTAssertEqual(second.value as? String, "已选中")
        XCTAssertTrue(app.buttons["candidate-Anas platyrhynchos"].isHittable)
        attach(app, "multi-bird-portrait")
    }
}
