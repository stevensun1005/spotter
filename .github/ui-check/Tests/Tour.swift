import XCTest

/// Temporary: walks the simulator build with a synthetic account and saves screenshots and accessibility findings.
final class Tour: XCTestCase {
    static let welcomeKey = "spotter.native.welcome.v3.5fbb76e31b038b26a11bdfc2a74c65cbd10a7dffbd6567c71c138858341f5176"
    var app: XCUIApplication!
    let shots = ProcessInfo.processInfo.environment["SHOTS"] ?? "/tmp/ui-shots"
    var index = 0

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true)
    }

    func launch(_ extra: [String] = []) {
        app = XCUIApplication(bundleIdentifier: "app.spotter.health")
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-" + Self.welcomeKey, "YES"] + extra
        app.launch()
        if tap("spotter-login-access-code", wait: 20) {
            let email = app.textFields["spotter-login-email"]
            _ = email.waitForExistence(timeout: 5)
            email.tap(); email.typeText("a@example.com")
            let code = app.secureTextFields["spotter-login-code"]
            code.tap(); code.typeText("synthetic-access-code-for-ui-check-0001")
            app.swipeUp(velocity: .slow)
            _ = tap("spotter-login-submit")
        }
        _ = app.descendants(matching: .any)["spotter-dock-tab-today"].waitForExistence(timeout: 30)
        for label in ["以后再说", "暂不", "稍后", "以后", "好", "不允许", "知道了"] {
            let button = app.buttons[label]
            if button.exists && button.isHittable { button.tap() }
        }
        sleep(2)
    }

    @discardableResult
    func tap(_ id: String, wait: TimeInterval = 5) -> Bool {
        let named = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ OR label == %@", id, id)).firstMatch
        guard named.waitForExistence(timeout: wait) else { note("MISSING \(id)"); return false }
        if named.isHittable { named.tap() } else { named.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap() }
        return true
    }

    func note(_ line: String) {
        print("UICHECK " + line)
        let url = URL(fileURLWithPath: shots + "/" + name.filter { $0.isLetter } + ".log")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) { handle.seekToEndOfFile(); handle.write(data); try? handle.close() }
        else { try? data.write(to: url) }
    }

    func shot(_ title: String, tree: Bool = false, audit: Bool = false) {
        index += 1
        let file = String(format: "%@/%@-%02d-%@", shots, name.filter { $0.isLetter }, index, title)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: file + ".png"))
        if tree { try? app.debugDescription.write(toFile: file + ".txt", atomically: true, encoding: .utf8) }
        if audit {
            try? app.performAccessibilityAudit { issue in
                self.note("AUDIT \(title) | \(issue.compactDescription) | \(issue.element?.debugDescription.split(separator: "\n").first(where: { $0.contains("label") || $0.contains("identifier") }) ?? "") | \(issue.detailedDescription.prefix(200))")
                return true
            }
        }
    }

    /// Taps the first control whose label contains the text.
    @discardableResult
    func press(_ text: String, wait: TimeInterval = 4, index: Int = 0) -> Bool {
        let query = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND (elementType == 9 OR elementType == 75 OR elementType == 48)", text))
        guard query.firstMatch.waitForExistence(timeout: wait), query.count > index else { note("MISSING text \(text)"); return false }
        let element = query.element(boundBy: index)
        if element.isHittable { element.tap() } else { element.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap() }
        return true
    }

    func testMainTabs() {
        launch()
        shot("today", audit: true)
        for tab in ["training", "stats", "friends"] {
            tap("spotter-dock-tab-" + tab); sleep(3)
            shot(tab, audit: true)
            app.swipeUp(); sleep(1)
            shot(tab + "-lower")
        }
        press("阿杰"); sleep(3); shot("friend")
    }

    func testNutrition() {
        launch()
        tap("home-nutrition-summary"); sleep(3)
        shot("detail", audit: true)
        tap("nutrition-detail-log-meal"); sleep(3)
        shot("logger")
        let field = app.textFields.firstMatch
        if field.waitForExistence(timeout: 5) { field.tap(); field.typeText("egg"); sleep(3); shot("search") }
        press("蛋", index: 1); sleep(2); shot("portion", audit: true)
        tap("关闭"); sleep(1)
        press("自定义"); sleep(2); shot("custom-tab")
        press("新建自定义食物"); sleep(2); shot("custom-editor", audit: true)
        tap("取消"); sleep(1)
        press("直接填写本餐"); sleep(2); shot("manual", audit: true)
    }

    func testWorkout() {
        launch()
        tap("spotter-dock-play"); sleep(2)
        shot("launch", audit: true)
        press("上肢力量训练"); sleep(3)
        shot("active", audit: true)
        press("重量"); sleep(1); shot("keypad", audit: true)
        press("5"); press("."); press("5"); sleep(1); shot("keypad-typed")
        tap("workout-set-done-0-0"); sleep(2); shot("rest")
        tap("workout-exercise-settings-0"); sleep(1); shot("move-menu")
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.1)).tap(); sleep(1)
        tap("workout-finish"); sleep(2); shot("finish")
    }

    func testPlansAndCoach() {
        launch()
        tap("spotter-quick-coach"); sleep(3); shot("coach", audit: true)
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.05)).tap(); sleep(2)
        tap("spotter-dock-tab-training"); sleep(2)
        press("新建计划"); sleep(2); shot("plan-editor", audit: true)
        tap("plan-editor-add"); sleep(3); shot("plan-picker", audit: true)
    }

    func testSettings() {
        launch()
        press("设置"); sleep(2); shot("settings", audit: true)
        press("账号"); sleep(2); shot("account", audit: true)
        app.swipeUp(); sleep(1); press("退出当前账号"); sleep(1); shot("sign-out")
    }

    func testLargeText() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        shot("large-today")
        for tab in ["training", "stats", "friends"] { tap("spotter-dock-tab-" + tab); sleep(3); shot("large-" + tab) }
        tap("spotter-dock-play"); sleep(2)
        press("上肢力量训练"); sleep(3); shot("large-active")
        press("重量"); sleep(1); shot("large-keypad")
    }
}
