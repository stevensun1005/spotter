import XCTest

/// Temporary: helpers for walking the simulator build with a synthetic account.
class SimulatorCase: XCTestCase {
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
        let access = app.descendants(matching: .any)["spotter-login-access-code"], dock = app.descendants(matching: .any)["spotter-dock-tab-today"]
        for _ in 0..<60 where !access.exists && !dock.exists { usleep(400_000) }
        if access.exists, tap("spotter-login-access-code") {
            let email = app.textFields["spotter-login-email"]
            _ = email.waitForExistence(timeout: 5)
            email.tap(); email.typeText("a@example.com")
            let code = app.secureTextFields["spotter-login-code"]
            code.tap(); code.typeText("synthetic-access-code-for-ui-check-0001")
            app.swipeUp(velocity: .slow)
            _ = tap("spotter-login-submit")
        }
        let began = Date()
        for _ in 0..<60 where !dock.exists { sleep(1) }
        note("DOCK after \(Int(Date().timeIntervalSince(began))) s")
        for label in ["稍后再说", "以后再说", "暂不", "稍后", "以后", "好", "不允许", "知道了"] {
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

    /// Taps the topmost hittable control with the text. Sheets come last in the tree.
    @discardableResult
    func top(_ text: String, wait: TimeInterval = 6) -> Bool {
        let query = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND (elementType == 9 OR elementType == 75 OR elementType == 48)", text))
        guard query.firstMatch.waitForExistence(timeout: wait) else { note("MISSING top \(text)"); return false }
        // A menu or sheet that is still moving has no point to tap yet.
        for _ in 0..<6 {
            for element in query.allElementsBoundByIndex.reversed() where element.exists && element.isHittable && element.isEnabled {
                sleep(1)
                if element.exists && element.isHittable { element.tap(); return true }
            }
            sleep(1)
        }
        note("NOT HITTABLE \(text)")
        return false
    }

    func type(_ text: String) { app.typeText(text) }
    func down(_ times: Int = 1) { for _ in 0..<times { app.swipeUp(); usleep(700_000) } }

    func startStrength() {
        tap("spotter-dock-play"); sleep(2)
        top("上肢力量训练"); sleep(3)
    }
}

/// Temporary: saves screenshots of the main pages.
final class Tour: SimulatorCase {
    func testStrength() {
        launch()
        startStrength(); shot("active")
        let weight = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '重量' AND label CONTAINS '组'")).firstMatch
        if weight.waitForExistence(timeout: 4) { weight.tap() } else { note("MISSING weight cell") }
        sleep(1); shot("keypad", tree: true)
        top("5"); top("完成"); sleep(1)
        tap("workout-set-done-0-0"); sleep(2); shot("rest")
        tap("workout-exercise-settings-0"); sleep(1); shot("move-menu")
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.08)).tap(); sleep(1)
        down(); shot("active-lower")
        tap("workout-watch"); sleep(2); shot("watch-sheet")
        app.swipeDown(velocity: .fast); sleep(1)
        tap("workout-finish"); sleep(2); shot("finish")
        top("结束并保存"); sleep(4); shot("saved"); down(); shot("saved-lower")
    }

    func testPlans() {
        launch()
        tap("spotter-dock-tab-training"); sleep(2)
        top("新建计划"); sleep(2)
        tap("plan-editor-add"); sleep(3); shot("picker")
        top("添加 "); sleep(1)
        tap("plan-picker-done"); sleep(1); shot("editor")
        tap("plan-editor-more"); sleep(1); shot("editor-more")
        top("完成"); sleep(1); tap("plan-editor-back"); sleep(1); shot("editor-leave")
        top("放弃"); sleep(1)
        top("添加计划"); sleep(1); shot("add-menu")
        top("粘贴已有内容"); sleep(2)
        let editor = app.textViews.firstMatch
        if editor.waitForExistence(timeout: 4) { editor.tap(); editor.typeText("Push\nBench 4x8 60kg; Fly 3x12 10kg\nRow 3x10 @8") }
        top("预览导入"); sleep(2); shot("import")
    }

    func testPrograms() {
        launch()
        press("设置"); sleep(2)
        top("计划与日程"); sleep(2); shot("schedule")
        top("训练周期"); sleep(3); shot("programs")
        top("新建周期"); sleep(2); shot("new-program")
        down(2); shot("new-program-lower")
    }

    func testFriendsAndGoals() {
        launch()
        tap("spotter-dock-tab-friends"); sleep(3)
        top("找搭子"); sleep(2); shot("find-buddy")
        tap("spotter-dock-tab-friends"); sleep(1)
        top("朋友圈"); sleep(2); shot("feed")
        top("权限设置"); sleep(2); shot("privacy")
        top("联系人"); sleep(1); top("阿杰"); sleep(3); down(2); shot("friend-lower")
        tap("friend-options"); sleep(1); shot("friend-menu")
        top("解除搭子"); sleep(1); shot("unpair"); top("取消"); sleep(1)
        tap("spotter-dock-tab-today"); sleep(2)
        tap("home-nutrition-summary"); sleep(3); top("饮食设置"); sleep(2); shot("food-settings")
        top("营养目标"); sleep(4); shot("goal"); down(2); shot("goal-lower")
    }

    func testBodyAndSettings() {
        launch()
        tap("spotter-dock-tab-stats"); sleep(2); top("打卡历史"); sleep(3); shot("history")
        top("体重体脂"); sleep(3); shot("body-trend")
        tap("spotter-dock-tab-today"); sleep(1)
        press("设置"); sleep(2)
        for page in ["训练偏好", "计时提醒", "通知", "单位与统计", "器械", "外观", "AI 教练", "手表与健康", "功能模块", "备份", "关于与更新"] {
            var tries = 0
            while tries < 3, !app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", page)).allElementsBoundByIndex.contains(where: \.isHittable) { app.swipeUp(); tries += 1 }
            guard top(page) else { continue }
            sleep(2); shot("settings-" + page.filter { $0.isLetter || $0.isNumber })
            app.navigationBars.buttons.firstMatch.exists ? app.navigationBars.buttons.firstMatch.tap() : note("no back")
            sleep(1)
        }
    }

    func testLargeText() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        top("稍后再说", wait: 8); sleep(2)
        shot("today"); down(); shot("today-lower")
        for tab in ["training", "stats", "friends"] { tap("spotter-dock-tab-" + tab); sleep(3); shot(tab) }
        top("阿杰"); sleep(3); shot("friend")
        tap("spotter-dock-tab-today"); sleep(1); tap("home-nutrition-summary"); sleep(3); shot("food"); down(); shot("food-lower")
        tap("nutrition-detail-log-meal"); sleep(3); shot("logger")
        app.swipeDown(velocity: .fast); sleep(1)
    }

    func testLargeWorkout() {
        launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        top("稍后再说", wait: 8); sleep(2)
        tap("spotter-dock-play"); sleep(2); shot("launch")
        top("上肢力量训练"); sleep(3); shot("active")
        tap("workout-exercise-settings-0"); sleep(1); shot("move-menu")
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.08)).tap(); sleep(1)
        tap("workout-finish"); sleep(2); shot("finish"); top("删除本次训练"); sleep(2)
    }

    func testDark() {
        launch(["-AppleInterfaceStyle", "Dark"])
        shot("today"); tap("spotter-dock-tab-training"); sleep(2); shot("training")
        tap("spotter-dock-tab-stats"); sleep(2); shot("stats")
        startStrength(); shot("active")
        tap("workout-finish"); sleep(2); top("删除本次训练"); sleep(2)
    }
}
