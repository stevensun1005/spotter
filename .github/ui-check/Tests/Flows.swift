import XCTest

/// Temporary: taps through the riskier flows and checks the result on the screen and on the server.
final class Flows: SimulatorCase {
    func check(_ ok: Bool, _ what: String) {
        note((ok ? "OK " : "FAIL ") + what)
        if !ok { shot("fail-" + what.filter { $0.isLetter || $0.isNumber }.prefix(24), tree: true) }
    }

    func ask(_ request: [String: Any]) -> [String: Any] {
        let id = UUID().uuidString, box = "/tmp/ui-req/"
        guard let data = try? JSONSerialization.data(withJSONObject: request) else { return [:] }
        try? data.write(to: URL(fileURLWithPath: box + id + ".part"))
        try? FileManager.default.moveItem(atPath: box + id + ".part", toPath: box + id + ".json")
        for _ in 0..<150 {
            if let answer = try? Data(contentsOf: URL(fileURLWithPath: box + id + ".out")) {
                return (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] ?? [:]
            }
            usleep(200_000)
        }
        note("NO ANSWER \(request)")
        return [:]
    }

    func number(_ answer: [String: Any], _ key: String) -> Int { (answer[key] as? NSNumber)?.intValue ?? -99 }

    func shows(_ text: String, wait: TimeInterval = 4) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text)).firstMatch.waitForExistence(timeout: wait)
    }

    func leaveApp() { XCUIDevice.shared.press(.home); sleep(2) }

    func fill(_ label: String, _ text: String) {
        let field = app.textFields.matching(NSPredicate(format: "label == %@ OR placeholderValue == %@ OR identifier == %@", label, label, label)).firstMatch
        guard field.waitForExistence(timeout: 6) else {
            note("MISSING field \(label)"); shot("missing-field", tree: true)
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex.last
            if let row { row.coordinate(withNormalizedOffset: .init(dx: 0.95, dy: 0.5)).tap(); usleep(400_000); app.typeText(text) }
            return
        }
        if !field.isHittable { app.swipeUp(velocity: .slow) }
        field.tap(); usleep(400_000); field.typeText(text)
    }

    // 编辑途中退到后台，App 被系统结束，再打开接着编辑。
    func testAEditorRestore() {
        launch()
        tap("spotter-dock-tab-training"); sleep(2)
        top("新建计划"); sleep(2)
        fill("plan-editor-title", "Restored plan")
        leaveApp(); app.terminate(); sleep(1); launch()
        check(shows("已恢复上次没保存的编辑", wait: 12), "editor comes back after the app was ended")
        let title = app.textFields["plan-editor-title"]
        check((title.value as? String) == "Restored plan", "editor keeps the title: \(String(describing: title.exists ? title.value : nil))")
        shot("restored")
        tap("plan-editor-back"); sleep(1); shot("leave"); top("放弃"); sleep(1)
        leaveApp(); app.terminate(); sleep(1); launch()
        check(!shows("已恢复上次没保存的编辑", wait: 4), "a discarded edit does not come back")
    }

    // 训练中 App 被结束，另一台设备同时记了一组，最后保存的打卡两边都有。
    func testBWorkoutTwoDevices() {
        launch()
        let before = ask(["op": "training"])
        startStrength()
        tap("workout-set-done-0-0"); sleep(6)
        check(number(ask(["op": "training"]), "draft") == 1, "the first set reaches the server")
        app.terminate(); sleep(1); launch()
        if !tap("spotter-active-workout-strip") { tap("spotter-dock-play") }
        sleep(2); shot("after-relaunch")
        check(app.buttons["workout-set-done-0-0"].label.contains("未完成"), "the finished set is still there after a relaunch")
        // 这台设备先改，另一台设备在它保存之前也改了一组。
        check(number(ask(["op": "markSet", "move": 0, "row": 2]), "status") == 200, "the other device saves a set")
        tap("workout-set-done-0-1"); sleep(8)
        check(app.buttons["workout-set-done-0-2"].label.contains("未完成"), "the set of the other device appears here")
        check(number(ask(["op": "training"]), "draft") == 3, "the server has the sets of both devices")
        shot("merged")
        tap("workout-rest-skip", wait: 2)
        tap("workout-finish"); sleep(2); shot("finish")
        top("结束并保存"); sleep(5); shot("saved")
        let after = ask(["op": "training"])
        check(number(after, "logs") == number(before, "logs") + 1 && number(after, "last") == 3, "one record with three sets is saved: \(after["logs"] ?? "") \(after["last"] ?? "")")
        check(number(after, "draft") == -1, "no draft is left on the server")
    }

    // 粘贴中文计划，核对后保存。
    func testCImport() {
        launch()
        tap("spotter-dock-tab-training"); sleep(2)
        top("添加计划"); sleep(1); sleep(2); top("粘贴已有内容"); sleep(2); shot("paste")
        let editor = app.textViews.firstMatch
        _ = editor.waitForExistence(timeout: 5)
        editor.tap()
        editor.typeText("推日\n深蹲 100kg 5×5\n哑铃卧推（上斜，20kg）4×10\n俯卧撑 3×力竭")
        top("预览导入"); sleep(3); shot("preview")
        check(shows("俯卧撑 3×力竭"), "the unread line is listed")
        app.swipeUp(); sleep(1); top("保存到我的计划"); sleep(5); shot("import-saved")
        let plans = (ask(["op": "training"])["plans"] as? [String] ?? []).filter { $0.hasPrefix("推日") }
        check(plans.count == 1 && plans[0].contains("深蹲 5x5 100kg") && plans[0].contains("哑铃卧推（上斜） 4x10 20kg"), "the plan is saved as written: \(plans)")
    }

    // 第二次截图没拍到的页面。
    func testCScreens() {
        launch()
        tap("spotter-dock-tab-friends"); sleep(3); top("朋友圈"); sleep(2); shot("feed"); top("权限设置"); sleep(2); shot("privacy")
        top("联系人"); sleep(1); top("阿杰"); sleep(3); shot("friend"); down(2); shot("friend-lower")
        tap("friend-options"); sleep(1); shot("friend-menu")
        app.terminate(); launch()
        startStrength(); tap("workout-watch"); sleep(2); shot("watch-panel")
        top("关闭"); sleep(1); tap("workout-finish"); sleep(2); top("删除本次训练"); sleep(2)
        app.terminate(); launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        down(); shot("large-strip"); tap("spotter-dock-play"); sleep(2); shot("large-launcher")
    }

    func openLogger() {
        tap("spotter-dock-tab-today"); sleep(2)
        tap("home-nutrition-summary"); sleep(3)
        tap("nutrition-detail-log-meal"); sleep(3)
    }

    // 自定义食物：新建、加入、存为固定模版、改重量、删除。
    func testDFoods() {
        launch(); openLogger()
        fill("搜索食物", "synthetic oat bar"); sleep(3); shot("no-result")
        top("新建自定义食物"); sleep(2)
        fill("蛋白质（g）", "10"); fill("碳水（g）", "60"); fill("脂肪（g）", "12")
        shot("custom-food")
        app.swipeUp(); sleep(1); top("保存到我的食物"); sleep(4); shot("food-saved")
        let food = ask(["op": "get", "path": "/api/library"])["text"] as? String ?? ""
        check(food.contains("synthetic oat bar"), "the custom food is on the server")
        top("加入 synthetic oat bar", wait: 6); sleep(1); shot("in-basket")
        top("已选 1 份"); sleep(2); shot("basket")
        top("存为固定模版"); sleep(2); shot("template-name")
        check(app.alerts.firstMatch.waitForExistence(timeout: 4), "the name of the template is asked")
        let name = app.alerts.textFields.firstMatch
        if name.exists { name.typeText("Synthetic template"); app.alerts.buttons["保存"].tap() }
        sleep(2); shot("template-saved")
        // 删除自定义食物，用到新的服务端。
        app.staticTexts["synthetic oat bar"].firstMatch.tap(); sleep(2); shot("portion")
        tap("nutrition-food-edit"); sleep(2); app.swipeUp(); sleep(1)
        top("从「我的食物」删除"); sleep(1); shot("delete-food")
        app.alerts.buttons["删除"].tap(); sleep(4); shot("deleted")
        let after = ask(["op": "get", "path": "/api/library"])["text"] as? String ?? ""
        check(!after.isEmpty && !after.contains("synthetic oat bar"), "the custom food is gone from the server")
    }

    // 页面开着时点小组件。
    func testELinks() {
        launch()
        let day = { () -> String in let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = .init(identifier: "en_US_POSIX"); return f.string(from: .now) }()
        tap("home-nutrition-summary"); sleep(3); top("饮食设置"); sleep(2)
        app.open(URL(string: "spotter://widget/water?ml=250&day=\(day)")!); sleep(4); shot("water-over-settings")
        check(shows("饮水量"), "the water form opens over the settings")
        app.terminate(); launch()
        tap("spotter-dock-tab-friends"); sleep(3); top("阿杰"); sleep(3)
        app.open(URL(string: "spotter://widget/training-launch")!); sleep(4); shot("launch-over-friend")
        app.terminate(); launch()
        tap("spotter-dock-tab-training"); sleep(2); top("新建计划"); sleep(2); fill("plan-editor-title", "Keep me")
        app.open(URL(string: "spotter://widget/nutrition")!); sleep(3); shot("link-while-editing")
        check(app.textFields["plan-editor-title"].exists, "a link does not close the plan editor")
        tap("plan-editor-back"); sleep(1); top("放弃"); sleep(4); shot("after-editor")
        check(app.descendants(matching: .any)["nutrition-detail-log-meal"].waitForExistence(timeout: 5), "the link opens after the editor is closed")
    }

    // 网页设的减脂规划：写明并停用。
    func testFCut() {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = .init(identifier: "en_US_POSIX")
        let from = f.string(from: .now.addingTimeInterval(-86_400)), later = f.string(from: .now.addingTimeInterval(20 * 86_400))
        let saved = ask(["op": "post", "path": "/api/library", "body": ["action": "save", "data": ["kind": "nutrition-plan",
                         "cut": [["date": from, "calories": 1800], ["date": later, "calories": 1700]]] as [String: Any]] as [String: Any]])
        check(number(saved, "status") == 200, "the web saves a cut plan")
        launch()
        tap("home-nutrition-summary"); sleep(3); shot("summary-with-cut")
        top("饮食设置"); sleep(2); top("营养目标"); sleep(4); shot("goal-with-cut")
        check(shows("减脂规划正在生效"), "the cut plan is named")
        top("停用减脂规划"); sleep(1); shot("stop-cut")
        let confirm = app.buttons.matching(NSPredicate(format: "label == '停用'")).firstMatch
        if confirm.waitForExistence(timeout: 3) { confirm.tap() } else { note("MISSING 停用") }
        sleep(4); shot("cut-stopped")
        check(!shows("减脂规划正在生效", wait: 2), "the card is gone")
        let library = ask(["op": "get", "path": "/api/library"])["text"] as? String ?? ""
        check(!library.contains("\"cut\":[{"), "the stages are gone from the server")
    }

    // 解除搭子放最后，之后就没有搭子了。
    func testGUnpair() {
        launch()
        tap("spotter-dock-tab-friends"); sleep(3); top("阿杰"); sleep(3)
        tap("friend-options"); sleep(1); top("解除搭子"); sleep(1)
        shot("unpair-ask", tree: true); top("确认解除"); sleep(5); shot("unpaired")
        check((ask(["op": "room"])["partner"] as? String) == "", "the pair is gone from the server")
        check(!shows("阿杰", wait: 2), "the partner is no longer listed")
    }
}
