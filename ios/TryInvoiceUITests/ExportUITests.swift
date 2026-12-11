import XCTest

/// 导出关键路径 UI 测试：全部使用 DEBUG 合成桩，不触网、不含真实票据数据。
final class ExportUITests: XCTestCase {
    private let batchId = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"

    override func setUp() {
        continueAfterFailure = false
    }

    private func launchApp(stub: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-UITestAuthStub", "signedIn",
            "-UITestExportStub", stub,
        ]
        app.launch()
        return app
    }

    private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func openExport(_ app: XCUIApplication) {
        let review = app.buttons["home.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        review.tap()

        let batch = any(app, "review.batch.\(batchId)")
        XCTAssertTrue(batch.waitForExistence(timeout: 10))
        batch.tap()

        let export = app.buttons["review.export"]
        XCTAssertTrue(export.waitForExistence(timeout: 10))
        export.tap()

        XCTAssertTrue(app.buttons["export.start"].waitForExistence(timeout: 10))
    }

    private func startAndWaitReady(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["export.start"].tap()
        let ready = any(app, "export.ready")
        XCTAssertTrue(ready.waitForExistence(timeout: 20))
        return ready
    }

    /// 关闭系统分享面板；只点取消类按钮，避免任何真实分享副作用。
    private func cancelShareSheet(_ app: XCUIApplication) {
        let labels = ["Close", "关闭", "Cancel", "取消"]
        let cancel = app.buttons.matching(
            NSPredicate(format: "label IN %@", labels)
        ).firstMatch
        _ = cancel.waitForExistence(timeout: 10)
        for label in labels {
            let button = app.buttons[label].firstMatch
            if button.exists && button.isHittable {
                button.tap()
                return
            }
        }
        app.swipeDown()
    }

    func testExportPreviewAndShareCancelReturnToIdle() {
        let app = launchApp(stub: "success")
        openExport(app)
        let ready = startAndWaitReady(app)

        app.buttons["export.preview"].tap()
        let close = app.buttons["export.preview.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(ready.waitForExistence(timeout: 10))

        app.buttons["export.share"].tap()
        cancelShareSheet(app)
        XCTAssertTrue(app.buttons["export.start"].waitForExistence(timeout: 15))
        XCTAssertFalse(any(app, "export.ready").exists)
    }

    func testFailOnceThenRetrySucceeds() {
        let app = launchApp(stub: "failOnce")
        openExport(app)
        app.buttons["export.start"].tap()

        XCTAssertTrue(any(app, "export.error").waitForExistence(timeout: 10))
        app.buttons["export.retry"].tap()

        XCTAssertTrue(any(app, "export.ready").waitForExistence(timeout: 20))
    }

    func testAlwaysFailExitReturnsToReview() {
        let app = launchApp(stub: "alwaysFail")
        openExport(app)
        app.buttons["export.start"].tap()

        XCTAssertTrue(any(app, "export.error").waitForExistence(timeout: 10))
        app.buttons["export.exit"].tap()

        XCTAssertTrue(app.navigationBars["复核"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["review.export"].exists)
    }
}
