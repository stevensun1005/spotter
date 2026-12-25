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

    func testMainTabs() {
        launch()
        shot("today", tree: true, audit: true)
        for tab in ["training", "stats", "friends"] {
            tap("spotter-dock-tab-" + tab); sleep(3)
            shot(tab, tree: true, audit: true)
            app.swipeUp(); sleep(1)
            shot(tab + "-lower")
        }
    }

    func testNutrition() {
        launch()
        tap("home-nutrition-summary"); sleep(3)
        shot("detail", tree: true, audit: true)
        tap("nutrition-detail-log-meal"); sleep(3)
        shot("logger", tree: true, audit: true)
    }

    func testWorkout() {
        launch()
        tap("spotter-dock-play"); sleep(2)
        shot("launch", tree: true, audit: true)
    }
}
