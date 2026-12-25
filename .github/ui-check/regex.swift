import Foundation
// Temporary: the same pattern gives another answer on macOS than on Linux.
let number = "(?:\\d+|[一二两三四五六七八九十]+)\\s*"
let day = "^(?:就?是|应该是|大概)?\\s*(?:(?:上|这|本)?个?(?:周|星期|礼拜)[一二三四五六日天]|大?前[天晚]|[昨今][天日晚早夜]|"
    + number + "天前|" + number + "月\\s*" + number + "[号日]?|" + number + "[号日])\\s*的?(?:早上|早晨|上午|中午|下午|傍晚|晚上|睡前)?"
    + "(?:训?练[完后前]|运动[完后前])?喝?[的吧了呀啊]*[。.!\\s]*$"
let detail = "(?i)\\d|奶|水|粉|脂|杯|勺|克|毫升|今天|今日|昨天|昨日|前天|\\b(?:milk|water|whey)\\b"
var patterns = ["day": day, "detail": detail]
for part in detail.dropFirst(4).components(separatedBy: "|") where !part.contains("(") && !part.contains(")") { patterns["i:" + part] = "(?i)" + part; patterns["c:" + part] = part }
patterns["detail without (?i)"] = String(detail.dropFirst(4))
patterns["words"] = "(?i)\\b(?:milk|water|whey)\\b"
for text in ["每周三天", "周三天", "三天", "每", "周", "三", "天", "昨晚没睡好", "蛋白", "今", "每周三"] {
    for (name, pattern) in patterns.sorted(by: { $0.key < $1.key }) {
        if let r = text.range(of: pattern, options: .regularExpression) { print("REGEX", text, "|", name, "| range(of:) matches", text[r]) }
        let e = try! NSRegularExpression(pattern: pattern)
        if let m = e.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) { print("REGEX", text, "|", name, "| NSRegularExpression matches", m.range) }
    }
}
print("REGEX done", ProcessInfo.processInfo.operatingSystemVersionString)
