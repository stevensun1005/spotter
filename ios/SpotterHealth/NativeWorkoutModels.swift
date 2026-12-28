import Foundation

enum NativePreferenceKey {
    static let workoutPresentation = "spotter.native.workout.presentation"
    static let sets = "spotter.native.workout.sets"
    static let reps = "spotter.native.workout.reps"
    static let showNext = "spotter.native.workout.showNext"
    static let showTempo = "spotter.native.workout.showTempo"
    static let showEffort = "spotter.native.workout.showEffort"
    static let autoAdvance = "spotter.native.workout.autoAdvance"
    static let defaultRest = "spotter.native.workout.defaultRest"
    static let restSound = "spotter.native.workout.restSound"
    static let restHaptics = "spotter.native.workout.restHaptics"
    static let keepAwake = "spotter.native.workout.keepAwake"
    static let unit = "spotter.native.workout.unit"
    static let exerciseLanguage = "spotter.native.catalogue.language"
    static let oneRepMax = "spotter.native.stats.1rm"
    static let equipment = "spotter.native.catalogue.gear"
    static let reduceMotion = "spotter.native.appearance.reduceMotion"
    static let largerText = "spotter.native.appearance.largerText"
    static let friendsTab = "spotter.native.modules.friends"
    static let coachingEntry = "spotter.native.modules.coaching"
    static let nutritionModule = "spotter.native.modules.nutrition"
    static let weeklyCheckins = "spotter.native.modules.weeklyCheckins"
    static let planShortcut = "spotter.native.modules.planShortcut"
    static let officialTemplates = "spotter.native.modules.officialTemplates"
    static let reminderTitle = "到训练时间了，今天还有计划未完成。"

    static func reminderKey(_ owner: String, field: String) -> String {
        "spotter.native.reminder.\(field).\(owner)"
    }

    static var newMoveSets: Int { bounded(sets, default: 3, range: 1...30) }
    static var newMoveReps: Int { bounded(reps, default: 10, range: 1...100) }
    static var newMoveUnit: String { UserDefaults.standard.string(forKey: unit) == "lb" ? "lb" : "kg" }
    static var restSeconds: Int { bounded(defaultRest, default: 30, range: 0...600) }

    static func newMove(name: String, sets: Int = newMoveSets, reps: Int = newMoveReps, unit: String = newMoveUnit) -> NativeJSON {
        .object(["name": .string(name), "sets": .number(Double(sets)), "reps": .number(Double(reps)),
                 "weight": .number(0), "unit": .string(unit), "seconds": .number(0)])
    }

    private static func bounded(_ key: String, default initial: Int, range: ClosedRange<Int>) -> Int {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: key) != nil else { return initial }
        return min(range.upperBound, max(range.lowerBound, defaults.integer(forKey: key)))
    }
}

enum NativeWorkoutPresentation: String, CaseIterable, Identifiable {
    case classic, focused

    var id: Self { self }

    var title: String {
        switch self {
        case .classic: return "经典列表"
        case .focused: return "专注训练"
        }
    }

    func usesFocusedLayout(for session: NativeWorkoutSession) -> Bool {
        self == .focused && !session.plan.exercises.isEmpty && session.cardioActivity == nil
    }
}

/// Keeps optional fields from the current Cloudflare schema intact when editing native sets.
enum NativeJSON: Codable, Equatable, Sendable {
    case object([String: NativeJSON]), array([NativeJSON]), string(String), number(Double), bool(Bool), null

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let item = try? value.decode(Bool.self) { self = .bool(item) }
        else if let item = try? value.decode(String.self) { self = .string(item) }
        else if let item = try? value.decode(Double.self) { self = .number(item) }
        else if let item = try? value.decode([NativeJSON].self) { self = .array(item) }
        else { self = .object(try value.decode([String: NativeJSON].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .object(let item): try value.encode(item)
        case .array(let item): try value.encode(item)
        case .string(let item): try value.encode(item)
        case .number(let item): try value.encode(item)
        case .bool(let item): try value.encode(item)
        case .null: try value.encodeNil()
        }
    }
    var object: [String: NativeJSON] { if case .object(let value) = self { return value }; return [:] }
    var array: [NativeJSON] { if case .array(let value) = self { return value }; return [] }
    var string: String { if case .string(let value) = self { return value }; return "" }
    var number: Double {
        if case .number(let value) = self, value.isFinite, abs(value) <= 9_007_199_254_740_991 { return value }
        return 0
    }
    var bool: Bool { if case .bool(let value) = self { return value }; return false }
    subscript(_ key: String) -> NativeJSON {
        get { object[key] ?? .null }
        set { var copy = object; copy[key] = newValue; self = .object(copy) }
    }
}

struct NativePlan: Equatable, Sendable {
    var raw: NativeJSON
    var title: String { raw["title"].string }
    var displayTitle: String {
        guard raw["week"] != .null, raw["day"] != .null else { return title }
        return title.replacingOccurrences(of: #"^W\d{2} D\d\s*·\s*"#, with: "", options: .regularExpression)
    }
    var weekDay: String {
        // 周期里的 day 是这一周的第几天，单独填写的才是第几练。
        let unit = raw["programId"].string.isEmpty ? "练" : "天"
        return [raw["week"] == .null ? "" : "第 \(Int(raw["week"].number)) 周",
                raw["day"] == .null ? "" : "第 \(Int(raw["day"].number)) \(unit)"].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var date: String { raw["date"].string }
    var category: String { raw["category"].string }
    /// 减量的训练不建议加重，规则与网页的 adaptsWorkoutLoads 相同。
    var adaptsLoads: Bool {
        category == "力量训练" && !isDeload
    }
    var isDeload: Bool { raw["title"].string.range(of: "减量|减载|deload", options: [.regularExpression, .caseInsensitive]) != nil }
    var exercises: [NativeJSON] { raw["exercises"].array }
    var video: String { raw["video"].string }
}

struct NativeExerciseTempo {
    let value: String
    let prescribed: Bool
    private var explosive = false

    var label: String { prescribed ? "计划节奏" : "建议节奏" }
    var accessibilityDescription: String {
        "\(label) \(value)" + (explosive ? "，向心快速发力" : "")
    }

    private static let separators = CharacterSet(charactersIn: "-/／–—－")
    private static let notation = #"(?:[0-9]{1,2}\s*[-/／–—－]\s*){2}(?:[0-9]{1,2}|x)(?:\s*[-/／–—－]\s*[0-9]{1,2})?|[0-9]{2}[0-9x][0-9]?"#
    private static let valuePattern = try? NSRegularExpression(pattern: "^(?:\(notation))$", options: .caseInsensitive)
    private static let cuePattern = try? NSRegularExpression(
        pattern: #"(?:tempo|节奏|节拍)\s*[:：=]?\s*("# + notation + #")(?![0-9x]|\s*[-/／–—－]\s*[0-9x])"#,
        options: .caseInsensitive
    )

    static func fromCue(_ text: String) -> String? {
        guard !text.isEmpty, let match = cuePattern?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let value = Range(match.range(at: 1), in: text) else { return nil }
        return normalized(String(text[value]))
    }

    static func display(_ move: NativeJSON, category: String = "") -> Self? {
        let raw = move["tempo"].string.trimmingCharacters(in: .whitespacesAndNewlines)
        if let recorded = normalized(raw) ?? fromCue(move["cue"].string) ?? fromCue(move["name"].string) {
            let phases = recorded.split(separator: "-").prefix(3)
            return Self(value: phases.map { $0 == "X" ? "0" : String($0) }.joined(separator: "-"),
                        prescribed: true, explosive: phases.contains("X"))
        }
        guard raw.isEmpty, category == "力量训练", move["reps"].number > 0, move["seconds"].number == 0,
              !NativeExerciseLabel(move).warmup, NativeWorkoutSession.CardioActivity.fromPlannedMove(move) == nil else { return nil }
        return Self(value: "2-0-1", prescribed: false)
    }

    private static func normalized(_ value: String) -> String? {
        guard !value.isEmpty, valuePattern?.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil else { return nil }
        let parts = value.uppercased().components(separatedBy: separators)
        if parts.count == 1 { return value.uppercased().map(String.init).joined(separator: "-") }
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "-")
    }
}

/// A Spotter JSON backup picked for restoring. The server checks every field of a request, so a file above about 100 KB
/// is sent in small parts, as on the web.
struct NativeBackupFile {
    static let sizeLimit = 50_000_000
    let parts: [Data]
    let training: Int
    let library: Int
    let heart: Int

    init(_ data: Data, partLimit: Int = 100_000) throws {
        guard let file = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              file["format"] as? String == "spotter-backup", file["version"] as? Int == 1,
              let training = file["training"] as? [[String: Any]], let library = file["library"] as? [[String: Any]],
              let heart = file["heart"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
        self.training = training.count
        self.library = library.count
        self.heart = heart.count
        guard data.count > partLimit else { parts = [data]; return }

        let names = ["training", "library", "heart"]
        var parts: [Data] = []
        var rows: [[Data]] = [[], [], []]
        var used = 0
        func close() {
            guard used > 0 else { return }
            var text = Data(#"{"format":"spotter-backup","version":1"#.utf8)
            for (name, rows) in zip(names, rows) {
                text.append(Data(",\"\(name)\":[".utf8))
                for (index, row) in rows.enumerated() {
                    if index > 0 { text.append(Data(",".utf8)) }
                    text.append(row)
                }
                text.append(Data("]".utf8))
            }
            text.append(Data("}".utf8))
            parts.append(text)
            rows = [[], [], []]
            used = 0
        }
        func add(_ items: [(list: Int, row: [String: Any])]) throws {
            let encoded = try items.map { (list: $0.list, row: try JSONSerialization.data(withJSONObject: $0.row)) }
            let size = encoded.reduce(0) { $0 + $1.row.count + 1 }
            if used + size > partLimit { close() }
            for item in encoded { rows[item.list].append(item.row) }
            used += size
        }
        // The server skips heart rate whose workout is not in the same request, so the two travel together.
        var pulses: [String: [String: Any]] = [:]
        for row in heart { if let id = row["id"] as? String { pulses[id] = row } }
        for row in training {
            let pulse = row["kind"] as? String == "log" ? (row["id"] as? String).flatMap { pulses.removeValue(forKey: $0) } : nil
            try add([(0, row)] + (pulse.map { [(2, $0)] } ?? []))
        }
        for row in library { try add([(1, row)]) }
        for row in pulses.values { try add([(2, row)]) }
        close()
        self.parts = parts
    }
}

extension String {
    /// 服务器按 UTF-16 计长度，一个表情算两个或更多。
    func limited(toUTF16 maximum: Int) -> String {
        guard utf16.count > maximum else { return self }
        var result = String(prefix(maximum))
        while result.utf16.count > maximum { result.removeLast() }
        return result
    }
}

enum NativePlanImport {
    static let categories = ["力量训练", "有氧训练", "拉伸恢复", "跟练视频", "其他"]
    static let maximumBytes = 450_000
    private static let videoHosts: Set<String> = ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be",
        "bilibili.com", "www.bilibili.com", "m.bilibili.com", "b23.tv"]

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func parse(_ input: String, today: String) throws -> [NativeJSON] {
        guard input.utf8.count <= maximumBytes else { throw Problem("内容太大，请分批导入。") }
        let raw = cleaned(input)
        guard !raw.isEmpty else { throw Problem("请先粘贴训练内容或视频链接。") }
        let plans: [NativeJSON]
        if isJSON(raw) {
            guard let decoded = try? JSONDecoder().decode(NativeJSON.self, from: Data(raw.utf8)) else {
                throw Problem("JSON 格式有误，请检查内容是否完整。")
            }
            let program = decoded["program"].object.isEmpty ? decoded : decoded["program"]
            if decoded["format"].string == "spotter-program" || (!program["sessions"].array.isEmpty && !program["startDate"].string.isEmpty) {
                throw Problem("这份文件是完整训练周期，请到「训练周期 → 导入周期」预览。")
            }
            if decoded["format"].string == "spotter-backup" {
                throw Problem("这份文件是个人备份，请在「设置 → 数据导入与导出」恢复。")
            }
            let items = raw.first == "[" ? decoded.array : [decoded]
            plans = items.map { item in
                var row = tidied(item).object
                for (key, maximum) in [("week", 104.0), ("day", 7.0)] {
                    if let value = row[key], !number(value, in: 1...maximum, integer: true) { row.removeValue(forKey: key) }
                }
                for key in ["templateId", "ownExercises", "programId", "programSessionId", "phaseId"] { row.removeValue(forKey: key) }
                row["shared"] = .bool(false)
                return .object(row)
            }
        } else {
            plans = textPlans(raw, today: today)
        }
        guard !plans.isEmpty else { throw Problem("未找到训练计划。可用「哑铃卧推 3×10，12 kg」、视频链接或计划 JSON。") }
        guard plans.count <= 20 else { throw Problem("普通计划每批最多 20 堂，请拆分后预览。") }
        for plan in plans { try validate(plan) }
        return plans
    }

    static func validate(_ plan: NativeJSON) throws {
        let title = plan["title"].string.trimmingCharacters(in: .whitespacesAndNewlines)
        let date = plan["date"].string
        let video = plan["video"].string
        let moves = plan["exercises"].array
        let parts = date.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let validDate = parts.count == 3 && date.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil &&
            DateComponents(calendar: calendar, year: parts[0], month: parts[1], day: parts[2]).isValidDate
        guard (1...100).contains(title.utf16.count), validDate, categories.contains(plan["category"].string),
              number(plan["minutes"], in: 0...720, integer: true), moves.count <= 30,
              case .array = plan["exercises"], case .string = plan["video"],
              video.isEmpty || validVideo(video), !moves.isEmpty || !video.isEmpty else {
            throw Problem("请检查计划的名称、日期、时长、动作数和 B 站或 YouTube 链接。")
        }
        for move in moves {
            let name = move["name"].string.trimmingCharacters(in: .whitespacesAndNewlines)
            let maximum = move["repsMax"]
            guard (1...100).contains(name.utf16.count), number(move["sets"], in: 1...30, integer: true),
                  number(move["reps"], in: 0...999, integer: true), number(move["weight"], in: 0...2000),
                  number(move["seconds"], in: 0...18000, integer: true), ["kg", "lb"].contains(move["unit"].string),
                  maximum == .null || (number(maximum, in: 1...999, integer: true) && move["reps"].number > 0 && maximum.number >= move["reps"].number),
                  move["restSeconds"] == .null || number(move["restSeconds"], in: 0...600, integer: true) else {
                throw Problem("「\(name.isEmpty ? "未命名动作" : name)」的组数、次数、重量或时间超出范围。")
            }
            for (key, limit, label) in [("cue", 220, "动作备注"), ("station", 60, "器械站"), ("tempo", 80, "节奏"), ("sourceName", 100, "原动作名")]
            where move[key].string.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > limit {
                throw Problem("「\(name)」的\(label)最多 \(limit) 个字。")
            }
        }
    }

    /// 普通计划和训练周期的 JSON 都先这样整理，再核对。
    static func tidied(_ plan: NativeJSON) -> NativeJSON {
        var row = withoutBlanks(plan).object
        if let moves = row["exercises"], case .array(let list) = moves { row["exercises"] = .array(list.map(tidiedMove)) }
        return .object(row)
    }

    /// AI 写的 JSON 常带 null 和空字符串，服务器不收。没有填的选填项直接去掉。
    private static func withoutBlanks(_ value: NativeJSON) -> NativeJSON {
        let optional: Set<String> = ["cue", "station", "tempo", "block", "sourceSlot", "sourceName", "catalogueId"]
        switch value {
        case .object(let fields):
            return .object(fields.filter { key, item in
                item != .null && !(optional.contains(key) && item.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.mapValues(withoutBlanks))
        case .array(let items): return .array(items.map(withoutBlanks))
        default: return value
        }
    }

    private static func tidiedMove(_ value: NativeJSON) -> NativeJSON {
        var fields = value.object
        func matches(_ key: String, _ pattern: String) -> Bool {
            value[key].string.range(of: pattern, options: .regularExpression) != nil
        }
        if !matches("sourceSlot", "^[A-Z](?:[0-9]+|-warmup)?$") { fields.removeValue(forKey: "sourceSlot") }
        if !matches("catalogueId", "^[0-9]{4,6}$") { fields.removeValue(forKey: "catalogueId") }
        if !value["fixedLoad"].bool { fields.removeValue(forKey: "fixedLoad") }
        let block = value["block"].string.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if block.range(of: "^[A-Z][0-9]+$", options: .regularExpression) != nil {
            // 「A1」写进组别时，A 是组别，A1 是原顺序。
            fields["block"] = .string(String(block.prefix(1)))
            if fields["sourceSlot"] == nil { fields["sourceSlot"] = .string(block) }
        } else if !block.isEmpty { fields["block"] = .string(block) }
        return .object(fields)
    }

    private static func number(_ value: NativeJSON, in bounds: ClosedRange<Double>, integer: Bool = false) -> Bool {
        guard case .number(let exact) = value, bounds.contains(exact) else { return false }
        return !integer || exact.rounded() == exact
    }

    /// B 站「复制链接」会带上标题，只留下其中受支持的链接。没有时原样返回，由保存前的检查提示。
    static func videoLink(in input: String) -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !validVideo(text) else { return text }
        return captures(#"https://[^\s<>\"，。；）]+"#, in: text).map {
            $0[0].replacingOccurrences(of: #"[\])!?，。；,;]+$"#, with: "", options: .regularExpression)
        }.first(where: validVideo) ?? text
    }

    static func validVideo(_ value: String) -> Bool {
        guard value.utf16.count <= 1200, let url = URLComponents(string: value),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, let host = url.host?.lowercased() else { return false }
        return videoHosts.contains(host)
    }

    private static func isJSON(_ raw: String) -> Bool {
        raw.range(of: #"^(?:\{|\[\s*(?:[\[{"]|\]\s*$))"#, options: .regularExpression) != nil
    }

    private static func cleaned(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
            .replacingOccurrences(of: #"^```(?:json)?\s*|\s*```$"#, with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// 看起来写了组数、次数或重量，但没有识别成动作的行。预览时列出来，免得漏掉动作。
    static func unreadLines(_ input: String) -> [String] {
        let raw = cleaned(input)
        guard !raw.isEmpty, !isJSON(raw) else { return [] }
        let lines = textLines(raw)
        let firstMove = lines.firstIndex { prescribed($0) != nil }
        return lines.enumerated().filter { index, line in
            guard !line.contains("https://") else { return false }
            if let fields = prescribed(line) { return isPartlyRead(fields) }
            // 「跑步机 20分钟」没有组数，没进计划。第一个动作后面的「周三 拉」说明原文分了几天，这里合成了一堂。
            if isTimedPart(line) || (firstMove.map { index > $0 } ?? false) && isDayHeading(line) { return true }
            // 「卧推四组八次」「three sets of 12」「3×(8~10)」像组次，但没有读出来。
            if line.range(of: #"[一二两三四五六七八九十]\s*组[^。；;]{0,6}?[\d一二两三四五六七八九十]+\s*[次个下秒]|\bsets?\s+of\s+\d|\d\s*[×xX*]\s*[(（]\s*\d"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
            return line.rangeOfCharacter(from: .decimalDigits) != nil
                && line.range(of: #"组|次|[×xX*]\s*(?:\d|[做练至到]*力竭|max|amrap|failure)|\d\s*(?:kg|lbs?|公斤|千克|磅|秒|sets?|reps?)"#, options: [.regularExpression, .caseInsensitive]) != nil
        }.map(\.element)
    }

    private static func isTimedPart(_ line: String) -> Bool {
        // 「推日+有氧 60分钟」「有氧+核心 45分钟」是整场的标题，不算单独一段。
        line.range(of: #"^(?:[动静]态|动感|户外|室内|训?练[前后]|最后的?|结束后?)?\s*(?:热身|拉伸|放松|有氧|跑步|慢跑|快跑|快走|步行|爬坡|爬楼|单车|骑行|椭圆|划船机|跳绳|游泳|warm|cool|stretch|cardio|treadmill|run|bike|walk|jump rope|elliptical)(?![\p{Han}\s]{0,4}[+＋&])[^,，。；;]{0,24}?\d+\s*(?:分|min|秒|s\b|sec|km|公里|米)"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func isDayHeading(_ line: String) -> Bool {
        line.range(of: #"^[^\p{L}\p{N}]*(?:(?:周|星期|礼拜)[一二三四五六日天](?!次)|(?:w(?:eek)?\s*\d+[\s,，·:：–—-]*)?d(?:ay)?\s*(?:\d|(?:one|two|three|four|five|six|seven)(?![a-z]))|(?:第\s*[一二三四五六七八九十\d]+\s*周[\s,，·:：–—-]*)?第\s*[一二三四五六七\d]\s*[天日]|(?:workout|session|训练)\s*[a-d](?![a-z\d])|训练日|[推拉腿胸背肩臂][^，,。；;\d]{0,6}日|(?:mon|tues?|wed(?:nes)?|thu(?:rs)?|fri|sat(?:ur)?|sun)(?:day)?\b|(?:push|pull|legs?|upper|lower)(?:\s+(?:body|day))+)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func textLines(_ raw: String) -> [String] {
        // 中文键盘可能输入全角数字。
        let plain = String(raw.map { character -> Character in
            guard character.unicodeScalars.count == 1, let code = character.unicodeScalars.first?.value else { return character }
            if code == 0xFF0E { return "." }
            return (0xFF10...0xFF19).contains(code) ? Character(UnicodeScalar(UInt8(code - 0xFEE0))) : character
        })
        let lines = plain.components(separatedBy: .newlines).map {
            // 行首的「#」「✅」「●」先去掉，再去掉「1.」「1）」「①」「1️⃣」「[ ]」「一、」「（二）」「动作1：」这种编号。「12.5kg」是重量，「（上斜）」是名字。
            $0.replacingOccurrences(of: #"^[^\p{L}\p{N}|(（\[【「『+]+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"^(?:(?:\d\x{FE0F}?\x{20E3}|\[[ x✓✔]?\]|[一二三四五六七八九十]{1,2}[、.]|[(（][一二三四五六七八九十]{1,2}[)）]|动作\s*(?:\d{1,2}|[一二三四五六七八九十]{1,2})?\s*[:：.、]|[①-⑳]|[(（]\d{1,2}[)）]|\d+[.)）、](?!(?:5|25|75)\s*(?:kg|lbs?|公斤|千克|磅)))\s*){1,2}"#, with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "**", with: "")
                // 表格每行两头的竖线。空着的第一格要留下，后面几格才对得上表头。
                .replacingOccurrences(of: #"^\s*\|?\s*|\s*\|?\s*$"#, with: "", options: .regularExpression)
        }.filter { !$0.isEmpty }
        return joined(tableRows(lines))
    }

    /// AI 常把动作名单独写一行，下一行才是「组数：4组 × 8次」「4×8 60kg」，再下一行是「休息：90秒」。
    /// 也会把「组数：4」「次数：8-12次」「重量：60kg」各写一行。先合成一行再识别。
    private static func joined(_ lines: [String]) -> [String] {
        func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        let label = #"^(?:组数(?:\s*[×xX*/与和、]?\s*次数)?|组次|训练量|正式组|sets?(?:\s*[×x&/]\s*reps?)?)\s*[:：]\s*(?=\d)"#
        let extra = #"^(?:(?:组间)?(?:休息|间歇)(?:时间)?|(?:建议|起始|参考|使用)?(?:重量|负重)|rest(?: time)?|weight|load|(?:目标)?\s*rpe)\s*[:：]?\s*(?:约|大约|每只?手|每侧|单只)?\s*\d"#
        let setsOnly = #"^(?:(?:组数|正式组数?|sets?)\s*[:：]\s*(\d{1,2})(?:\s*[-–~～至到]\s*\d{1,2})?\s*(?:组|sets?)?|(\d{1,2})(?:\s*[-–~～至到]\s*\d{1,2})?\s*(?:组|sets?))$"#
        let repsOnly = #"^(?:(?:每组)?(?:次数|时间|时长|保持)|每组|reps?|time|hold|duration)\s*[:：]?\s*(?:每组\s*)?((?:(?:左右)?每[侧边腿]|左右各|单[侧边])?\s*\d{1,3}(?:\s*[-–~～至到]\s*\d{1,3})?)\s*(次|个|下|秒钟?|分钟?|reps?|s(?:ecs?|econds?)?|min(?:ute)?s?)?((?:\s*[/／(（]\s*(?:每?[侧边腿]|each side)\s*[)）]?)?)$"#
        let bare = #"^\d{1,2}\s*(?:组\s*[×xX*，,]?\s*(?:每组\s*)?|[×xX*]\s*|sets?\s*(?:of|[×x*])\s*)\d+(?:\s*[-–~～至到]\s*\d+)?\s*(?:次|个|秒|分钟?|reps?|s(?:ec)?|min)?\s*(?:$|[,，;；@＠(（]|\d|休|间|rest|rpe)"#
        var result: [String] = []
        // 还没读到组次的动作名，和刚合成的动作，各在第几行。
        var name: Int?, move: Int?
        // 分开写的组数、次数和其余几项。凑不齐时照原样放回，列在没识别的行里。
        var sets: String?, reps: String?, others: [String] = [], waiting: [String] = []
        func putBack() {
            result += waiting
            sets = nil; reps = nil; others = []; waiting = []
        }
        for text in lines {
            // 「动作：深蹲」只留动作名。
            let line = text.replacingOccurrences(of: #"^动作(?:名称?)?\s*[:：]\s*(?=\p{L})"#, with: "", options: .regularExpression)
                // 「组数：4，次数：8-12」写在同一行。
                .replacingOccurrences(of: #"(?:组数|\bsets?)\s*[:：]?\s*(\d{1,2})(?:\s*[-–~～至到]\s*\d{1,2})?\s*(?:组|sets?)?\s*[,，;；、|/·]?\s*(?:每组)?(?:次数|\breps?)\s*[:：]?\s*(?:每组\s*)?(?=\d)"#, with: "$1组×", options: [.regularExpression, .caseInsensitive])
            if let index = name {
                if let part = captures(setsOnly, in: line).first {
                    sets = part[1] + part[2]; waiting.append(line)
                } else if let part = captures(repsOnly, in: line).first {
                    reps = part[1] + (part[2].isEmpty || "个下".contains(part[2]) ? "次" : part[2]) + part[3]; waiting.append(line)
                } else if has(line, extra) {
                    others.append(line); waiting.append(line)
                }
                if waiting.last == line {
                    if let count = sets, let amount = reps {
                        result[index] = ([result[index].trimmingCharacters(in: CharacterSet(charactersIn: ":： ")) + " \(count)组×\(amount)"] + others).joined(separator: "，")
                        move = index; name = nil; waiting = []
                        putBack()
                    }
                    continue
                }
            }
            var amount = line.replacingOccurrences(of: label, with: "", options: [.regularExpression, .caseInsensitive])
            if has(amount, bare) {
                if let index = name {
                    // 「重量：60kg」写在「4×8」前面。
                    if sets == nil, reps == nil, !others.isEmpty {
                        amount += "，" + others.joined(separator: "，")
                        waiting = []
                    }
                    putBack()
                    result[index] = result[index].trimmingCharacters(in: CharacterSet(charactersIn: ":： ")) + " " + amount
                    move = index
                } else { result.append(amount); move = nil }
                name = nil
            } else if let index = move, has(line, extra) {
                result[index] += "，" + line
            } else {
                // 「A1. 划船」「45°腿举」里的数字不算。
                let words = line.replacingOccurrences(of: #"^[A-Ha-h]\d[.、)）：:\s]+|\d{1,3}\s*(?:°|度)"#, with: "", options: .regularExpression)
                // 「腿部训练」「周一 胸」是标题，「目标肌群：股四头肌」是说明，都不是动作名。
                if prescribed(line) != nil || isDayHeading(line) || isTimedPart(line) || has(line, "(?:训练|计划|课程|热身|放松|拉伸)$") {
                    putBack()
                    name = nil; move = nil
                } else if line.count <= 40, words.rangeOfCharacter(from: .decimalDigits) == nil, !has(words, #"[:：]\s*\S"#) {
                    putBack()
                    name = result.count; move = nil
                }
                result.append(line)
            }
        }
        putBack()
        return result
    }

    private static func column(_ pattern: String, in titles: [String]) -> Int? {
        titles.firstIndex { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// 动作、组数和次数在表格的第几列。「组×次」「Sets x Reps」写在同一列。有热身组和正式组两列时用正式组。
    private static func columns(_ titles: [String]) -> (name: Int, sets: Int, reps: Int)? {
        // 「动作类型」「训练项目」和「动作」同时出现时用「动作」。
        guard let name = column(#"^(?:训练|练习)?动作(?:名称?)?$|^(?:exercise|movement|lift)s?(?:\s+name)?$"#, in: titles)
                ?? column("(?:动作|练习)名|^名称$|exercise name", in: titles)
                ?? column("动作(?!类型|类别|分类|模式|要点|说明|节奏|备注)", in: titles) ?? column("动作|名称|项目|练习|exercise|movement|lift", in: titles),
              let sets = column(#"正式组(?!\s*(?:重量|负重|次数|休息|间歇|强度))|^work(?:ing)?\s+sets?$"#, in: titles) ?? column(#"^(?!.*热身).*组数|^组$|^sets?$"#, in: titles) ?? column(#"组\s*[×xX*/]?\s*次|\bsets?\b"#, in: titles),
              // 「周次」「次序」「每周次数」不是每组次数。「组×次」写在同一列时就用那一列。
              let reps = titles[sets].range(of: #"次|\breps?\b"#, options: [.regularExpression, .caseInsensitive]) != nil ? sets
                : column(#"^(?!.*周).*(?:次数|\breps?\b)"#, in: titles) ?? column(#"(?<![周频层])次(?!序)"#, in: titles) else { return nil }
        return (name, sets, reps)
    }

    /// AI 常把计划写成 Markdown 表格。按表头把每一行换成「动作 组×次 其余」，表头和分隔线不留下。
    private static func tableRows(_ lines: [String]) -> [String] {
        var header: [String]?
        return lines.compactMap { line in
            guard line.contains("|") else { header = nil; return line }
            let cells = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            // 「周二 | 休息 | -」这样没有数字的行不是表头，后面几行仍按原来的表头读。
            if let found = columns(cells), cells[found.sets].first?.isNumber != true { header = cells; return nil }
            if line.rangeOfCharacter(from: .decimalDigits) == nil { return nil }
            guard let titles = header, let (name, sets, reps) = columns(titles), max(name, sets, reps) < cells.count else { return line }
            let rest = column("休息|间歇|间隔|组间|^rest", in: titles), load = column("重量|负重|weight|load", in: titles), effort = column("^rpe$", in: titles)
            let others = cells.indices.filter { $0 > name && $0 != sets && $0 != reps && !cells[$0].isEmpty }.map { index -> String in
                let cell = cells[index]
                if index == rest {
                    guard let time = captures(#"^(\d+(?:\.\d+)?)(?:\s*[-–—~～至到]\s*\d+(?:\.\d+)?)?$"#, in: cell).first, let value = Double(time[1]) else { return "休息" + cell }
                    let inMinutes = titles[index].range(of: "分|min", options: [.regularExpression, .caseInsensitive]) != nil
                    return "休息\(Int(min(600, value * (inMinutes ? 60 : 1)).rounded()))秒"
                }
                if index == effort { return cell.first?.isNumber == true ? "RPE " + cell : cell }
                guard index == load, cell.range(of: #"^\d+(?:\.\d+)?(?:\s*[-–—~～至到]\s*\d+(?:\.\d+)?)?$"#, options: .regularExpression) != nil else { return cell }
                // 表头没写单位时用默认单位。写着「%1RM」的不是重量。
                return cell + (captures("lb|磅|kg|公斤|千克", in: titles[index]).first?[0]
                    ?? (titles[index].range(of: "%|％|rpe|rir|rm", options: [.regularExpression, .caseInsensitive]) == nil ? NativePreferenceKey.newMoveUnit : ""))
            }
            // 「组数×次数」写在同一列时，这一格已经是「4×8」。
            let amount = sets == reps ? cells[sets] : cells[sets].replacingOccurrences(of: "组", with: "") + "组×" + cells[reps]
            // 「组别」一列写着 A1、A2 时放回动作名前面，用来分组。
            let slot = cells.first { $0.range(of: "^[A-Ha-h][0-9]$", options: .regularExpression) != nil }.map { [$0.uppercased()] } ?? []
            let title = cells[name].replacingOccurrences(of: #"^(?:\d{1,2}[.)）、](?!\d)|[①-⑳])\s*"#, with: "", options: .regularExpression)
            return (slot + [title, amount] + others.filter { $0.uppercased() != slot.first }).joined(separator: " ")
        }
    }

    /// 「卧推4×8 60kg」「深蹲 100公斤，5组×5次」。次数后面跟着重量单位、距离单位或小数点时不算次数。
    private static let prescription = #"^(.+?)\s*(?:[：:|，,]\s*|\s+|(?<=[\p{Han})）])(?<!第)(?=\d))(\d{1,2})\s*(?:组\s*[×xX*，,、/]?\s*|[×xX*|]\s*)(?:每组\s*)?(?:(?:(?:左右)?每[侧边腿]|左右各)\s*)?(\d{1,3})(?!\d|\.\d|\s*(?:kg|lbs?|公斤|千克|磅)|\s*(?:[-–~～至到]\s*\d{1,3}\s*)?(?:米|公里|km\b|m\b|met(?:er|re)s?\b|yards?\b|yds?\b))(?:\s*[-–~～至到]\s*(\d{1,3})(?!\d|\.\d|\s*(?:kg|lbs?|公斤|千克|磅)))?\s*(分钟|分(?![两左右腿组开别次段])|mins?\b|minutes?\b|秒钟?|s\b|secs?\b|seconds?\b|次)?(.*)$"#

    /// 组数超过 30 的多半是「60×8×4」这种重量在前的写法，按没识别处理。
    private static func prescribed(_ line: String) -> [String]? {
        // 「3 sets of 10」和「60kg×10×4」（重量 × 次数 × 组数）先换成「3组10」「4组×10次 60kg」。
        // 「节奏 30X1」的「30X1」不是 30 组 1 次。
        let plain = [(#"((?:tempo|节奏|节拍)\s*[:：=]?\s*)([0-9])([0-9])x([0-9])(?![0-9])"#, "$1$2-$3-X-$4"),
                     (#"(\d)\s*sets?\b(?:\s+of\b)?"#, "$1组"), (#"(\d)\s*reps?\b"#, "$1次"),
                     // 「3-4组」「3-5×5」和次数、重量一样取低的一端。
                     (#"(?<![第\d.])([1-9])\s*[-–~～至到]\s*[1-9]\s*(?=组(?!间)|(?<![×xX*]\s?\d\s?[-–~～至到]\s?\d\s?)[×xX*]\s*\d{1,3}(?!\d|\.\d|\s*(?:kg|lbs?|公斤|千克|磅|[×xX*])))"#, "$1"),
                     (#"(\d+(?:\.\d+)?(?:\s*(?:kg|lbs?|公斤|千克|磅)?\s*[-–—~～至到→]\s*\d+(?:\.\d+)?)?\s*(?:kg|lbs?|公斤|千克|磅))\s*[×xX*]\s*(\d{1,3})\s*次?\s*[×xX*]\s*(\d{1,2})(?!\d)\s*组?"#, " $3组×$2次 $1 "),
                     // 「4×8 – 90s」破折号后面是休息，不是「8 到 90 秒」。静态动作的「20 - 40秒」仍是时间范围。
                     (#"^(?!.*(?:支撑|侧平板|静态|静蹲|靠墙|悬垂(?!\p{Han})|保持|plank|\bhold|wall sit|dead hang))(.*?(?:[×xX*]|组)\s*(?:\d|1\d|20)(?:\s*[-–~～至到]\s*\d{1,2})?)\s*次?\s+[-–—]\s+(\d{1,3}\s*(?:秒|s\b|secs?\b|seconds?\b|分|mins?\b|minutes?\b))"#, "$1次 休息$2")]
            .reduce(wholeSeconds(line)) {
                $0.replacingOccurrences(of: $1.0, with: $1.1, options: [.regularExpression, .caseInsensitive])
            }
        // 「卧推 每组8次 4组」「平板支撑 90秒×3组」：次数写在组数前面。
        let reordered = plain.replacingOccurrences(of: #"(?:每组\s*)?(?:(?:(?:左右)?每[侧边腿]|左右各|单[侧边])\s*)?(?<![\d×xX*.])(\d{1,3}(?:\s*[-–~～至到]\s*\d{1,3})?)\s*(次|秒|分钟(?=\s*[×xX*]))\s*[×xX*，,、]?\s*(\d{1,2})\s*组(?!间)"#,
                                                   with: " $3组×$1$2", options: .regularExpression)
        if let fields = captures(prescription, in: plain).first, readable(fields) { return fields }
        // 「10次，休息90秒，4组」「冲刺30秒，慢跑90秒，8组」：紧挨组数的是休息或另一段，按没识别处理。
        guard let fields = captures(prescription, in: reordered).first, readable(fields),
              fields[1].range(of: #"\d\s*(?:次|秒|分)|(?:休息|间歇|间隔|组间|歇)\s*[:：约]?\s*$|每[周天次]$"#,
                              options: .regularExpression) == nil else { return nil }
        return fields
    }

    /// 「12×4组」是次数在前，「4组，60秒休息」的秒数是休息，「每个动作3组12次」是说明。
    private static func readable(_ fields: [String]) -> Bool {
        guard (1...30).contains(Int(fields[2]) ?? 0) else { return false }
        let timed = !fields[5].isEmpty && fields[5] != "次"
        let misread = timed ? #"^\s*(?:组(?!间)|(?:组间)?(?:休息|间歇|歇)(?!息?(?:时间|时长)?\s*[:：]?\s*(?:大约|大概|约|不超过|至少|控制在|保持在?)?\s*\d))"# : #"^\s*组(?!间)"#
        return fields[6].range(of: misread, options: .regularExpression) == nil
            && fields[1].range(of: #"^(?:每个|以下|以上|所有|全部)动作|^热身$|(?<![颈胸体身头肩])前$"#, options: .regularExpression) == nil
            // 「第1周：4×8」「增肌：4×8-12」「备注：卧推 4×8 不要锁死」说的是安排，不是动作。
            && fields[1].range(of: #"^(?:第\s*[\d一二两三四五六七八九十]+\s*[周天]|增肌|减脂|塑形|力量期?|目标(?:次数)?|新手|初学者?|进阶者?|正式组|训练)[\s:：,，|]*$|^(?:备注|注意)(?:事项)?(?:[:：,，\s]|$)"#, options: .regularExpression) == nil
    }

    /// 只读出了一部分：后面还有别的动作，或次数是递减的。
    private static func isPartlyRead(_ fields: [String]) -> Bool {
        if let last = Int(fields[4]), last < Int(fields[3]) ?? 0 { return true }
        // 「4×12,10,8,6」「4×8,3×12」：逗号或斜杠后面还有次数。
        if fields[6].range(of: #"^\s*[,，、/+]\s*\d{1,3}+(?:\s*[-–~～至到]\s*\d{1,3}+)?+(?!\d|\.\d|\s*(?:kg|lbs?|公斤|千克|磅|秒|s\b|sec|分|min|%|％|rm|rir|rpe|个|天))"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        return fields[6].range(of: #"[\p{Han}A-Za-z)）][\s,，、;；+]*\d{1,2}\s*(?:组\s*[×xX*，,、/]?\s*(?:每组)?\s*|[×xX*]\s*)\d"#, options: .regularExpression) != nil
    }

    /// 「1分30秒」「1.5分钟」换成秒，组次和休息只认一个整数。
    private static func wholeSeconds(_ text: String) -> String {
        // 「1-1.5分钟」两头一起换成秒，不留下「1-90秒」。
        let line = captures(#"(?<![\d.])(\d{1,2}(?:\.\d)?)(\s*[-–~～至到]\s*)(\d{1,2}(?:\.\d)?)\s*(?:分钟?|min\b)"#, in: text)
            .filter { ($0[1] + $0[3]).contains(".") && (Double($0[1]) ?? 0) < (Double($0[3]) ?? 0) }.reduce(text) { text, part in
                let ends = [part[1], part[3]].map { String(Int(((Double($0) ?? 0) * 60).rounded())) }
                return text.replacingOccurrences(of: part[0], with: ends[0] + part[2] + ends[1] + "秒")
            }
        return captures(#"(\d{1,2})\s*(?:分钟?|min)\s*(\d{1,2})\s*(?:秒钟?|s\b)|(\d{1,2}\.\d)\s*(?:分钟?|min\b)"#, in: line).reduce(line) { text, part in
            let seconds = part[3].isEmpty ? (Double(part[1]) ?? 0) * 60 + (Double(part[2]) ?? 0) : (Double(part[3]) ?? 0) * 60
            return seconds < 1_000 ? text.replacingOccurrences(of: part[0], with: "\(Int(seconds.rounded()))秒") : text
        }
    }

    private static func textPlans(_ raw: String, today: String) -> [NativeJSON] {
        let lines = textLines(raw)
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "|：:,，@-–—"))
        var others: [String] = []
        let moves = lines.compactMap { line -> NativeJSON? in
            guard let fields = prescribed(line) else { others.append(line); return nil }
            var name = fields[1].trimmingCharacters(in: separators)
            let unitText = fields[5].lowercased()
            let minutesPerSet = unitText.hasPrefix("分") || unitText.hasPrefix("min")
            let timed = minutesPerSet || unitText.hasPrefix("秒") || unitText.hasPrefix("s")
            // 「深蹲 RPE8 - 60kg 4×8」「深蹲（RPE 8）4×8」：目标 RPE 写在组次前面。
            var earlyEffort = ""
            if let early = captures(#"^(.*?[^\s(（,，–—-])[\s(（,，–—-]*"# + effortPattern + #"(?:\s*[-–~～至到]\s*(?:10|[1-9](?:\.5)?)(?!\s*(?:kg|lbs?|公斤|千克|磅)|[\d.]))?[\s)）]*(?=$|[\s,，–—-])"#, in: name).first, name.hasPrefix(early[0]) {
                earlyEffort = early[2] + early[3]
                name = (early[1] + " " + name.dropFirst(early[0].count).trimmingCharacters(in: separators)).trimmingCharacters(in: separators)
            }
            var weight = workingWeight(in: fields[6])
            let weighedAfterSets = weight != nil
            // 「60-80kg」和次数一样取低的一端。「RPE 8 – 60kg」「@8 – 60kg」「休息 90 – 60kg」不是范围。
            if let high = weight, let range = captures(#"(?<![\d.,–-])(\d+(?:\.\d+)?)\s*[-–—~～至到→]\s*(\d+(?:\.\d+)?)\s*(?:kg|lbs?|公斤|千克|磅)"#, in: fields[6]).first,
               range[0].hasSuffix(high[0]), let low = Double(range[1]), let top = Double(range[2]), low < top, low * 3 >= top,
               fields[6].range(of: #"(?:rpe|rir|休息?|歇|间隔?|rest)\s*[:：]?\s*"# + NSRegularExpression.escapedPattern(for: range[0]), options: [.regularExpression, .caseInsensitive]) == nil {
                weight = [high[0], range[1], high[2]]
            }
            // 「深蹲 100kg 5×5」「深蹲 60-80kg 4×8」：重量写在组次前面。
            if weight == nil, let leading = captures(#"^(.*?\S)[\s,，@：:]*?(\d+(?:\.\d+|,\d)?)(?:\s*(?:kg|lbs?|公斤|千克|磅)?\s*[-–—~～至到→]\s*\d+(?:\.\d+)?)?\s*(kg|lbs?|公斤|千克|磅)$"#, in: name).first,
               leading[1].range(of: #"(?:热身|最大|极限|目标|上次|\bPR)\s*[:：]?\s*$"#, options: [.regularExpression, .caseInsensitive]) == nil {
                name = leading[1].trimmingCharacters(in: separators)
                weight = [leading[0], leading[2], leading[3]]
            }
            // 「哑铃卧推 每手20kg 4×10」「哑铃卧推 20kg/手 4×10」：每手写在组次前面，不留在动作名里。
            var hand = ""
            if weight == nil, let leading = captures(#"^(.*?\S)[\s,，@：:]*?(\d+(?:\.\d+|,\d)?)(?:\s*(?:kg|lbs?|公斤|千克|磅)?\s*[-–—~～至到→]\s*\d+(?:\.\d+)?)?\s*(kg|lbs?|公斤|千克|磅)\s*((?:[/／]\s*(?:每?只?手|hand)|每只手?|每手|单只手?|一只|each|per hand)|[(（]\s*(?:[/／]\s*(?:每?只?手|hand)|每只手?|每手|单只手?|一只|each|per hand)\s*[)）])$"#, in: name).first {
                name = leading[1].trimmingCharacters(in: separators)
                weight = [leading[0], leading[2], leading[3]]
                hand = " 每手"
            }
            if weight != nil, let label = captures(weighedAfterSets ? #"^(.*?\S)\s*(每手|每只手?|单只手?)$"# : #"^(.*?\S)\s*(每手|每只手?|单只手?|(?<=\s)[每单][侧边])$"#, in: name).first {
                name = label[1].trimmingCharacters(in: separators)
                // 「腿举 每侧40kg 4×10」说的是配重片，每侧都算进训练量。
                hand = label[2].hasSuffix("侧") || label[2].hasSuffix("边") ? " 每侧重量" : " 每手"
            }
            // 「20kg 哑铃弯举 3×12」：重量写在动作名前面。
            if weight == nil, let leading = captures(#"^(\d+(?:\.\d+|,\d)?)\s*(kg|lbs?|公斤|千克|磅)\s*(\D.*)$"#, in: name).first {
                name = leading[3].trimmingCharacters(in: separators)
                weight = [leading[0], leading[1], leading[2]]
            }
            var detail = fields[6] + hand
            // 「卧推（60kg）4×8」「哑铃卧推（每手20kg）4×10」：重量写在括号里。
            if weight == nil, let inside = captures(#"^(.*?\S)\s*[(（]([^()（）\d]*)(\d+(?:\.\d+|,\d)?)(?:\s*(?:kg|lbs?|公斤|千克|磅)?\s*[-–—~～至到→]\s*\d+(?:\.\d+)?)?\s*(kg|lbs?|公斤|千克|磅)([^()（）\d]*)[)）]$"#, in: name).first,
               !isOtherWeight(after: inside[2]), inside[5].range(of: "以内|以上|以下", options: .regularExpression) == nil {
                // 「（上斜，20kg）」里的「上斜」是另一个动作，留在名字里。
                let note = (inside[2] + inside[5]).replacingOccurrences(of: #"[/／]\s*(?:每?只?手|hand)"#, with: "", options: [.regularExpression, .caseInsensitive])
                    .trimmingCharacters(in: separators)
                let loadOnly = note.range(of: #"^(?:[+＋加]|(?:每|单)(?:只手|[手只侧边个])(?:重量|负重|配重)?|[/／]?[手只侧边个]|负重|重量|配重|each(?: hand| side)?|per hand)?$"#,
                                          options: [.regularExpression, .caseInsensitive]) != nil
                name = inside[1].trimmingCharacters(in: separators) + (loadOnly ? "" : "（\(note)）")
                weight = [inside[0], inside[3], inside[4]]
                detail += " " + inside[2] + inside[3] + inside[4] + inside[5]
            }
            // 「引体向上 +10kg 4×8」是加重 10 kg。
            if weight != nil { name = name.replacingOccurrences(of: #"(?<=\S)[\s(（]*[+＋]$"#, with: "", options: .regularExpression) }
            // 「A1. 划船」「b2）飞鸟」和「A1 划船」一样，编号用来分组。
            if let slot = captures(#"^([A-H]\d)[.、)：:]\s*(\S.*)$"#, in: name).first { name = slot[1].uppercased() + " " + slot[2] }
            let unit = weight?[2].lowercased() ?? NativePreferenceKey.newMoveUnit
            var move = NativePreferenceKey.newMove(name: name, sets: Int(fields[2]) ?? 0,
                                                    reps: timed ? 0 : Int(fields[3]) ?? 0,
                                                    unit: unit.hasPrefix("lb") || unit == "磅" ? "lb" : "kg")
            move["weight"] = .number(weight.flatMap { Double($0[1].replacingOccurrences(of: ",", with: ".")) } ?? 0)
            if timed { move["seconds"] = .number((Double(fields[3]) ?? 0) * (minutesPerSet ? 60 : 1)) }
            if !timed, let maximum = Double(fields[4]), maximum >= (Double(fields[3]) ?? 0) { move["repsMax"] = .number(maximum) }
            if let rest = captures(#"(?:休息|间歇|歇息?|rest)(?:时间|时长|\s+(?:time|period))?\s*[:：]?\s*(?:大约|大概|约|不超过|至少|控制在|保持在?)?\s*(\d{1,3})(?:\s*[-–~～至到]\s*\d{1,3})?\s*(秒|s(?:ec(?:ond)?s?)?\b|分|min)"#, in: fields[6]).first
                ?? captures(#"(\d{1,3})(?:\s*[-–~～至到]\s*\d{1,3})?\s*(秒|s|分|min)(?:钟|ec(?:ond)?s?|s|utes?)?\s*的?(?:组间)?(?:休息|间歇|rest)"#, in: fields[6]).first
                // 「组间120秒」「每组间隔2分钟」「休90秒」。「每次间隔3秒」「底部休2秒」不是组间休息。
                ?? captures(#"(?:组间(?:隔|休)?|(?<=组)休|(?<!\p{Han})(?:间隔|休))(?:时间|时长)?\s*[:：约]*\s*(\d{1,3})(?:\s*[-–~～至到]\s*\d{1,3})?\s*(秒|s(?:ec(?:ond)?s?)?\b|分|min)(?!钟?\s*(?:拉伸|放松))"#, in: fields[6]).first
                // 「休息 90」没写单位时按秒。小的数字可能是分钟，不猜。
                ?? captures(#"(?:休息|间歇|组间|\brest)\s*[:：]?\s*([3-9]\d|[1-5]\d\d)()(?![\d.]|\s*(?:天|日|kg|lb|公斤|千克|磅|[×xX*]))"#, in: fields[6]).first {
                let inMinutes = rest[2] == "分" || rest[2].lowercased() == "min"
                move["restSeconds"] = .number(min(600, (Double(rest[1]) ?? 0) * (inMinutes ? 60 : 1)))
            }
            // 「每手 20kg」决定训练量怎么算，留在备注里。「每侧 10 次」说的是次数，不算。
            if let side = captures(#"每手|单手|每侧(?:重量|配重|负重)|[/／]\s*(?:每?只?手|hand)|(?:kg|lbs?|公斤|千克|磅)\s*(?:每只|单只|一只|each\b|per hand)|(?:每只手?|单只手?)\s*(?:\d|$)|[每单][侧边]\s*\d+(?:\.\d+)?\s*(?:kg|lbs?|公斤|千克|磅)"#, in: detail).first {
                move["cue"] = .string(side[0].range(of: "[侧边]", options: .regularExpression) != nil ? "每侧重量" : "每手")
            } else if line.range(of: #"\d\s*(?:次|reps?)?\s*[/／]\s*(?:[单每]?[侧边腿]|side|leg)(?!\p{Han}|[a-z])|(?:每[侧边腿]|左右各|单[侧边](?=\s*\d)|(?<!kg|lb|bs|公斤|千克|磅)[/／][侧边])(?![平支卧桥蹲弓举拉绳压推向]|\s*(?:各|加|挂|配)?\s*\d+(?:\.\d+)?\s*(?:kg|lbs?|公斤|千克|磅))"#,
                                 options: [.regularExpression, .caseInsensitive]) != nil
                        // 「3x10 each leg」「3x30s (per side)」紧跟在次数后面。「60 per side」说的是配重片。
                        || fields[6].range(of: #"^\s*[(（,，]?\s*(?:per|each)\s+(?:side|leg|arm)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
                // 「60 per side」说的是配重片，「前平举/侧平举」是两个动作，都不是分侧做。
                move["cue"] = .string("每侧分别做")
            }
            // 「@8」「RPE 7」是目标 RPE，「@80%」「@60kg」「@2RIR」「@6RM」和节奏「@3-1-1」不是。
            if let effort = Double(captures(effortPattern, in: fields[6]).first.map { $0[1] + $0[2] } ?? earlyEffort) {
                move["targetRpe"] = .number(effort)
            }
            if let tempo = NativeExerciseTempo.fromCue(fields[6]) { move["tempo"] = .string(tempo) }
            return move
        }
        // 标题写在第一个动作之前。没识别的动作行不当标题。
        let headings = moves.isEmpty ? others : Array(lines.prefix { prescribed($0) == nil })
        let clauseMarks = CharacterSet(charactersIn: "，,。；;（）()")
        let title = headings.first { line in
            // 「推日（组间休息90秒）」「推日 5个动作 共18组」是标题，「每个动作组间休息90秒」不是。
            let lead = line.components(separatedBy: clauseMarks).first { !$0.isEmpty } ?? line
            return !line.contains("https://") && !line.contains("|") && !isTimedPart(line) && captures(prescription, in: line).isEmpty && lead.range(of: "组间|休息", options: .regularExpression) == nil &&
                line.range(of: #"(?<![共\d]|共\s)\d+\s*(?:组|kg|lbs?|公斤|千克|磅|[×xX*]\s*(?:[做练至到]*力竭|max|amrap|failure))"#, options: [.regularExpression, .caseInsensitive]) == nil
        }.map { $0.limited(toUTF16: 100) }
        // 只看动作以外的文字，「平板支撑 3×1 分钟」不是整场时长。写明「总时长」的优先，休息、热身和拉伸的分钟数不算。
        let other = others.filter { !isTimedPart($0) && $0.range(of: "^[^，,。；;（）()]*(?:组间|休息|间歇|热身|拉伸|放松)", options: .regularExpression) == nil }
            .flatMap { $0.components(separatedBy: clauseMarks) }
            .filter { $0.range(of: "休息|间歇|热身|拉伸|放松", options: .regularExpression) == nil }
        let minutes = (captures(#"(?:时长|用时|全程|共)\s*[:：约]*\s*(\d{1,3})\s*(?:分钟|min\b)"#, in: others.joined(separator: "\n")).first
            ?? captures(#"(\d{1,3})\s*(?:分钟|min\b)"#, in: other.joined(separator: "\n")).first).flatMap { Double($0[1]) } ?? 0
        var seen: Set<String> = []
        var links = captures(#"https://[^\s<>\"，。；）]+"#, in: raw).map {
            $0[0].replacingOccurrences(of: #"[\])!?，。；,;]+$"#, with: "", options: .regularExpression)
        }.filter { validVideo($0) && seen.insert($0).inserted }
        func plan(title: String, category: String, video: String, moves: [NativeJSON]) -> NativeJSON {
            .object(["title": .string(title), "date": .string(today), "category": .string(category), "minutes": .number(min(720, minutes)),
                     "shared": .bool(false), "video": .string(video), "exercises": .array(moves)])
        }
        var result: [NativeJSON] = []
        if !moves.isEmpty {
            result.append(plan(title: title ?? "导入的力量训练", category: "力量训练", video: links.isEmpty ? "" : links.removeFirst(), moves: moves))
        }
        for link in links {
            let host = URLComponents(string: link)?.host?.lowercased() ?? ""
            let platform = host.hasSuffix("bilibili.com") || host == "b23.tv" ? "B 站" : "YouTube"
            result.append(plan(title: title ?? "\(platform) 跟练", category: "跟练视频", video: link, moves: []))
        }
        return result
    }

    /// 「@8」「RPE 7.5」「8 RPE」。数字在第一组或第二组。
    private static let effortPattern = #"(?:(?:@|rpe\s*[:：]?)\s*(10|[1-9](?:\.5)?)(?![\d.]|\s*[-–—/]\s*\d+\s*[-–—/]\s*[\dx]|\s*(?:kg|lbs?|公斤|千克|磅)|\s*(?:[-–~～至]\s*\d+(?:\.\d+)?\s*)?(?:%|％|rm|rir))|(?<![\d.])(10|[1-9](?:\.5)?)\s*rpe(?!\s*[:：]?\s*\d))"#

    /// 「每周加2.5kg」「热身20kg」「最大120kg」不是正式组的重量，「热身后100kg」是。
    private static func isOtherWeight(after text: String) -> Bool {
        text.range(of: #"(?:每[周次月天]|逐[周次]|下[周次]|递增|热身(?!后)|体重|最大|极限|目标|上次|(?<![a-z])PR(?![a-z])|warm[ -]?up)[^\d，,；;]{0,8}$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// 组次后面写的重量。小数点写成逗号的「12,5kg」也认，两位以上当成分开的数字。
    private static func workingWeight(in text: String) -> [String]? {
        var before = text.startIndex
        for found in captures(#"(\d+(?:\.\d+|,\d)?)\s*(kg|lbs?|公斤|千克|磅)"#, in: text) {
            guard let place = text.range(of: found[0], range: before..<text.endIndex) else { continue }
            if !isOtherWeight(after: String(text[..<place.lowerBound])) { return found }
            before = place.upperBound
        }
        return nil
    }

    private static func captures(_ pattern: String, in text: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (0..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
            }
        }
    }
}

/// 训练键盘上的文字。只接受能存下的内容，屏幕上显示的数字和记录保持一致，规则与网页相同。
enum NativeSetNumberText {
    static func maximum(for key: String) -> Double {
        switch key {
        case "weight": return 2_000
        case "reps": return 999
        case "rpe": return 10
        default: return 18_000
        }
    }

    static func allowsDecimal(_ key: String) -> Bool { key == "weight" || key == "rpe" }

    /// 按下一个键后的新文字。这一键会超出范围或格式不对时返回 nil，原内容不变。
    static func pressing(_ key: String, text: String, pristine: Bool, field: String) -> String? {
        var next = key == "⌫" ? String(text.dropLast()) : (pristine ? "" : text) + key
        while next.count > 1, next.first == "0", next.dropFirst().first?.isNumber == true { next.removeFirst() }
        let parts = next.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= (allowsDecimal(field) ? 2 : 1), parts.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              (parts.first?.count ?? 0) <= 5, parts.count < 2 || parts[1].count <= 2,
              (number(in: next) ?? 0) <= maximum(for: field) else { return nil }
        // RPE 只记 1 到 10，每半分一档。
        if field == "rpe", next == "." || number(in: next).map({ $0 < 1 || ($0 * 2).rounded() != $0 * 2 }) == true { return nil }
        return next
    }

    /// 清空时重量、次数和秒数记为 0，RPE 没有数值。
    static func number(in text: String) -> Double? {
        guard text != "." else { return nil }
        let digits = text.hasPrefix(".") ? "0" + text : text
        return Double(digits.hasSuffix(".") ? String(digits.dropLast()) : digits)
    }
}

struct NativeWorkoutSession: Equatable, Sendable {
    enum CardioActivity: String, CaseIterable, Identifiable, Sendable {
        case running
        case treadmillRunning = "treadmill-running"
        case cycling
        case stationaryCycling = "stationary-cycling"
        case rowing, elliptical, walking
        case incline = "incline-walk"
        case stairClimbing = "stair-climbing"
        case swimming
        case jumpRope = "jump-rope"
        case hiit, cardio

        var id: String { rawValue }

        var title: String {
            switch self {
            case .running: "跑步"
            case .treadmillRunning: "跑步机"
            case .cycling: "户外骑行"
            case .stationaryCycling: "室内骑行"
            case .rowing: "划船机"
            case .elliptical: "椭圆机"
            case .walking: "步行"
            case .incline: "爬坡走"
            case .stairClimbing: "登阶机"
            case .swimming: "游泳"
            case .jumpRope: "跳绳"
            case .hiit: "HIIT 训练"
            case .cardio: "综合有氧"
            }
        }

        var initialTitle: String { self == .cardio ? "有氧训练" : title }

        var symbol: String {
            switch self {
            case .running: "figure.run"
            case .treadmillRunning: "figure.run.treadmill"
            case .cycling: "figure.outdoor.cycle"
            case .stationaryCycling: "figure.indoor.cycle"
            case .rowing: "figure.rower"
            case .elliptical: "figure.elliptical"
            case .walking: "figure.walk"
            case .incline: "figure.hiking"
            case .stairClimbing: "figure.stair.stepper"
            case .swimming: "figure.pool.swim"
            case .jumpRope: "figure.jumprope"
            case .hiit: "bolt"
            case .cardio: "waveform.path.ecg"
            }
        }

        var tracksDistance: Bool { self != .stairClimbing && self != .jumpRope }

        var maximumSpeedKmh: Double { self == .cycling || self == .stationaryCycling ? 120 : 50 }

        private var cataloguePreset: (id: String, seconds: Int)? {
            switch self {
            case .running: ("0685", 900)
            case .treadmillRunning: ("2197", 900)
            case .cycling: ("5214", 1_200)
            case .stationaryCycling: ("2138", 1_200)
            case .rowing: ("1161", 600)
            case .elliptical: ("2141", 900)
            case .walking: ("2258", 1_200)
            case .incline: ("3666", 900)
            case .stairClimbing: ("2311", 600)
            case .jumpRope: ("2612", 60)
            case .swimming, .hiit, .cardio: nil
            }
        }

        static var planPresets: [Self] { allCases.filter { $0.cataloguePreset != nil } }

        var planMove: NativeJSON? {
            guard let preset = cataloguePreset else { return nil }
            var move = NativePreferenceKey.newMove(name: title, sets: 1, reps: 0)
            move["catalogueId"] = .string(preset.id)
            move["seconds"] = .number(Double(preset.seconds))
            return move
        }

        private static let catalogueActivities: [String: Self] = {
            var activities: [String: Self] = [
                "3004": .walking, "2259": .walking, "2279": .stationaryCycling,
                "0798": .stationaryCycling, "2192": .elliptical, "4259": .elliptical,
            ]
            for activity in planPresets {
                if let preset = activity.cataloguePreset { activities[preset.id] = activity }
            }
            return activities
        }()

        static func fromPlannedMove(_ move: NativeJSON) -> Self? {
            catalogueActivities[move["catalogueId"].string]
        }
    }

    struct SetPosition: Codable, Hashable, Sendable { let move: Int; let row: Int }

    struct ExerciseEdit: Sendable {
        let selectedMove: Int?
        fileprivate let indexes: [Int: Int]
        fileprivate var replacedMove: Int? = nil

        func move(_ index: Int) -> Int? { indexes[index] }

        func position(_ position: SetPosition) -> SetPosition? {
            guard position.move != replacedMove, let index = move(position.move) else { return nil }
            return .init(move: index, row: position.row)
        }
    }

    struct SetCompletion: Codable, Equatable, Sendable {
        let position: SetPosition
        let previousPosition: SetPosition?
        let previousRest: NativeJSON
        let previousSeconds: NativeJSON?

        func remapped(by edit: ExerciseEdit) -> Self? {
            guard let position = edit.position(position) else { return nil }
            let previous = previousPosition.flatMap(edit.position)
            let rest = previousPosition != nil && previous == nil ? NativeJSON.null : previousRest
            return .init(position: position, previousPosition: previous, previousRest: rest, previousSeconds: previousSeconds)
        }
    }

    struct RestStatus: Equatable {
        let kind: String
        let remainingSeconds: Int
        let totalSeconds: Int
    }

    struct SetCountdown: Codable, Equatable, Sendable {
        let workoutID: String
        let position: SetPosition
        let startedAtElapsed: Int
        let targetSeconds: Int

        func matches(_ session: NativeWorkoutSession) -> Bool {
            (0...NativeWorkoutSession.maximumElapsedMilliseconds).contains(startedAtElapsed) &&
                session.countdownTarget(at: position) == targetSeconds
        }

        func remapped(by edit: ExerciseEdit) -> Self? {
            guard let position = edit.position(position) else { return nil }
            return .init(workoutID: workoutID, position: position, startedAtElapsed: startedAtElapsed, targetSeconds: targetSeconds)
        }

        func remaining(at elapsed: Int) -> Int {
            let milliseconds = max(0, targetSeconds * 1_000 - max(0, elapsed - startedAtElapsed))
            return (milliseconds + 999) / 1_000
        }

        func recordedSeconds(at elapsed: Int) -> Int {
            min(targetSeconds, (max(0, elapsed - startedAtElapsed) + 999) / 1_000)
        }
    }

    private static let maximumElapsedMilliseconds = 86_400_000
    /// 完成过组的训练超过三小时没有操作，就当作早已练完、忘了结束。
    static let idleLimit: Int64 = 3 * 3_600_000
    static let maximumRestSeconds = 600

    var raw: NativeJSON
    var plan: NativePlan { NativePlan(raw: raw["plan"]) }
    var rows: [[NativeJSON]] { raw["rows"].array.map(\.array) }

    /// 存成模板用的计划，组数、次数和重量按实际完成的写，规则与网页的 `performed-plan.ts` 相同。
    /// 按计划练时没做的动作保留原样，自由训练里没做的动作不带上。
    var performedPlan: NativePlan {
        let rows = self.rows, planned = !raw["planId"].string.isEmpty
        let exercises = plan.exercises.enumerated().compactMap { index, move in
            Self.performed(move, rows: rows.indices.contains(index) ? rows[index] : []) ?? (planned ? move : nil)
        }
        guard !exercises.isEmpty else { return plan }
        var performed = plan.raw
        performed["exercises"] = .array(exercises)
        return NativePlan(raw: performed)
    }

    private static func performed(_ move: NativeJSON, rows: [NativeJSON]) -> NativeJSON? {
        let done = rows.filter { $0["done"].bool }
        let work = done.filter { $0["kind"].string.isEmpty }
        let sets = work.isEmpty ? done : work
        let values = { (row: NativeJSON) in ["weight", "reps", "seconds"].map { row[$0].number } }
        let assisted = NativeExerciseHistory.recordsAssistance(move)
        // 重复最多的一组。一样多时取最重的，助力器械取最后一组。
        guard let first = sets.first else { return nil }
        let times = { (row: NativeJSON) in sets.filter { values($0) == values(row) }.count }
        let typical = sets.reduce(first) { best, row in
            times(row) > times(best) || times(row) == times(best) && (assisted || row["weight"].number >= best["weight"].number) ? row : best
        }
        let reps = typical["reps"].number, seconds = typical["seconds"].number, weight = typical["weight"].number
        var fields = move.object
        fields["sets"] = .number(Double(sets.count))
        fields["weight"] = .number(weight)
        if seconds > 0 {
            fields["seconds"] = .number(seconds); fields["reps"] = .number(0)
            fields.removeValue(forKey: "repsMax")
        } else if reps > 0, !(move["repsMax"].number > 0 && (move["reps"].number...max(move["reps"].number, move["repsMax"].number)).contains(reps)) {
            // 次数仍在计划的范围内时保留范围。
            fields["reps"] = .number(reps); fields["seconds"] = .number(0)
            fields.removeValue(forKey: "repsMax")
        }
        if weight != move["weight"].number { fields.removeValue(forKey: "loadPercent") }
        return .object(fields)
    }
    var started: Int64 { Int64(raw["started"].number) }
    var isRunning: Bool { if case .number = raw["clock"]["runningSince"] { return true }; return false }
    var totalSets: Int { rows.reduce(0) { $0 + $1.count } }
    var completedSets: Int { rows.flatMap { $0 }.filter { $0["done"].bool }.count }
    var cardioActivity: CardioActivity? { CardioActivity(rawValue: raw["cardio"]["activity"].string) }
    var watchCardioActivity: CardioActivity? {
        if let cardioActivity { return cardioActivity }
        guard plan.category == "有氧训练" else { return nil }
        let activities = Set(plan.exercises.lazy.filter { !NativeExerciseLabel($0).warmup }.compactMap(CardioActivity.fromPlannedMove))
        return activities.count == 1 ? activities.first : .cardio
    }
    var volumeKg: Double {
        let exercises = plan.exercises
        return rows.enumerated().reduce(0) { total, group in
            guard exercises.indices.contains(group.offset) else { return total }
            let move = exercises[group.offset]
            let perSide = Self.isPerSideLoad(move)
            return group.element.filter { $0["done"].bool }.reduce(total) { sum, line in
                sum + Self.setVolumeKg(line, move: move, perSide: perSide)
            }
        }
    }
    static func isPerSideLoad(_ move: NativeJSON) -> Bool {
        let description = move["name"].string + " " + move["cue"].string
        guard description.range(of: "总重|合计|总次数|(?:只做|仅做?)[左右]", options: .regularExpression) == nil else { return false }
        // 写明「每手」「每侧重量」时，名称和备注都算；「单臂」只看动作名，备注里可能只是在说支撑手。
        if description.range(of: "每手|单手|每侧(?:重量|配重|负重)", options: .regularExpression) != nil { return true }
        let oneArm = #"单臂|双(?:绳索|滑轮).*推胸|\b(?:single|one)[ -]arm\b"#
        guard move["name"].string.range(of: oneArm, options: [.regularExpression, .caseInsensitive]) != nil else { return false }
        return NativeExerciseLabel(move, preservingNameQualifiers: true).name.range(of: oneArm, options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func setVolumeKg(_ line: NativeJSON, move: NativeJSON, perSide: Bool) -> Double {
        // 改成计时的组可能还留着原来的次数，页面只显示秒数，容量也不算它。
        guard line["seconds"].number <= 0 else { return 0 }
        let left = line["weight"].number * line["reps"].number
        let right: Double
        if case .object = line["right"] { right = line["right"]["weight"].number * line["right"]["reps"].number }
        else { right = left > 0 && perSide ? left : 0 }
        return (left + right) * (move["unit"].string == "lb" ? 0.45359237 : 1)
    }
    func elapsedMilliseconds(at now: Int64 = Self.nowMilliseconds) -> Int {
        let clock = raw["clock"]
        let elapsed: Double
        if case .object = clock {
            let saved = clock["elapsed"].number.rounded(.towardZero)
            if case .number(let since) = clock["runningSince"], since.isFinite {
                elapsed = saved + max(0, Double(now) - since.rounded(.towardZero))
            } else {
                elapsed = saved
            }
        } else {
            elapsed = raw["minutes"].number * 60_000
        }
        return Int(min(Double(Self.maximumElapsedMilliseconds), max(0, elapsed)))
    }
    mutating func pause(at now: Int64 = Self.nowMilliseconds) {
        raw["clock"] = .object(["elapsed": .number(Double(elapsedMilliseconds(at: now))), "runningSince": .null])
    }
    mutating func resume(at now: Int64 = Self.nowMilliseconds) {
        guard !isRunning else { return }
        raw["clock"] = .object(["elapsed": .number(Double(elapsedMilliseconds(at: now))), "runningSince": .number(Double(now))])
    }

    /// 同一场训练在两台设备上继续过：任何一边完成的组都算完成。动作不同时整份保留完成组更多的一边，
    /// 一样多时保留动作更多的一边。规则和网页的 `merge-draft.ts` 相同。计时取较长的一边，是否在走以这台设备为准。
    func merged(with cloud: NativeWorkoutSession, at now: Int64 = Self.nowMilliseconds) -> NativeWorkoutSession {
        func moves(_ session: NativeWorkoutSession) -> [[String]] {
            session.plan.exercises.map { [$0["name"].string, $0["catalogueId"].string, NativeExerciseHistory.unit(of: $0)] }
        }
        var result = self
        if moves(self) == moves(cloud), rows.count == cloud.rows.count {
            let rows = zip(self.rows, cloud.rows).map { mine, theirs in
                (0..<max(mine.count, theirs.count)).map { index -> NativeJSON in
                    guard mine.indices.contains(index) else { return theirs[index] }
                    guard theirs.indices.contains(index), theirs[index]["done"].bool, !mine[index]["done"].bool else { return mine[index] }
                    return theirs[index]
                }
            }
            var fields = cloud.raw.object
            for (key, value) in raw.object { fields[key] = value }
            if raw["note"].string.isEmpty { fields["note"] = cloud.raw["note"] == .null ? raw["note"] : cloud.raw["note"] }
            result.raw = .object(fields)
            result.raw["rows"] = .array(rows.map(NativeJSON.array))
            var exercises = plan.exercises
            for index in exercises.indices where rows.indices.contains(index) { exercises[index]["sets"] = .number(Double(rows[index].count)) }
            result.raw["plan"]["exercises"] = .array(exercises)
        } else if cloud.completedSets > completedSets || (cloud.completedSets == completedSets && cloud.rows.count > rows.count) {
            result = cloud
        }
        result.keepClock(of: self, and: cloud, at: now)
        return result
    }

    /// 换成云端的进度，计时不倒退，也不改变这台设备是否在计时。
    func adopting(_ cloud: NativeWorkoutSession, at now: Int64 = Self.nowMilliseconds) -> NativeWorkoutSession {
        var result = cloud
        result.keepClock(of: self, and: cloud, at: now)
        return result
    }

    private mutating func keepClock(of local: NativeWorkoutSession, and cloud: NativeWorkoutSession, at now: Int64) {
        guard case .object = local.raw["clock"] else { return }
        raw["clock"] = .object(["elapsed": .number(Double(max(local.elapsedMilliseconds(at: now), cloud.elapsedMilliseconds(at: now)))),
                                "runningSince": local.isRunning ? .number(Double(now)) : .null])
    }

    var runningRestDeadlineMilliseconds: Int64? {
        guard case .number(let since) = raw["clock"]["runningSince"],
              let deadline = Self.restDeadline(raw["rest"]) else { return nil }
        return Int64(exactly: (since + deadline - raw["clock"]["elapsed"].number).rounded(.up))
    }

    func restStatus(at now: Int64 = Self.nowMilliseconds) -> RestStatus? {
        let rest = raw["rest"]
        guard let deadline = Self.restDeadline(rest) else { return nil }
        let remaining = max(0, deadline - Double(elapsedMilliseconds(at: now)))
        let kind = rest["kind"].string
        let seconds = Int(ceil(remaining / 1_000))
        let fallback = raw["defaultRestOverride"] != .null ? raw["defaultRestOverride"].number :
            plan.raw["defaultRestSeconds"] != .null ? plan.raw["defaultRestSeconds"].number : Double(NativePreferenceKey.restSeconds)
        let total = rest["duration"] == .null ? max(kind == "换站" ? 60 : 0, fallback) : rest["duration"].number
        return RestStatus(kind: kind, remainingSeconds: seconds,
                          totalSeconds: max(seconds, Int(min(Double(Self.maximumRestSeconds), max(1, total)).rounded(.up))))
    }

    @discardableResult
    mutating func adjustRest(by seconds: Int, at now: Int64 = Self.nowMilliseconds) -> Bool {
        guard seconds != 0, let deadline = Self.restDeadline(raw["rest"]) else { return false }
        let elapsed = Double(elapsedMilliseconds(at: now))
        guard seconds > 0 || deadline > elapsed else { return false }
        let limit = elapsed + Double(Self.maximumRestSeconds) * 1_000
        let adjusted = min(limit, max(elapsed, max(elapsed, deadline) + Double(seconds) * 1_000))
        guard adjusted != deadline else { return false }
        let original = Double(restStatus(at: now)?.totalSeconds ?? 0) * 1_000
        let duration = deadline > elapsed ? max(adjusted - elapsed, original + adjusted - deadline) : adjusted - elapsed
        raw["rest"]["until"] = .number(adjusted)
        raw["rest"]["duration"] = .number(ceil(duration / 1_000))
        return true
    }

    mutating func clearRest() {
        var fields = raw.object
        fields.removeValue(forKey: "rest")
        raw = .object(fields)
    }

    private static func restDeadline(_ rest: NativeJSON) -> Double? {
        guard case .number(let until) = rest["until"],
              (0...Double(Self.maximumElapsedMilliseconds + Self.maximumRestSeconds * 1_000)).contains(until) else { return nil }
        return until
    }
    static var nowMilliseconds: Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
    static func day(_ date: Date = Date()) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        // 首页一次刷新会算上百个日期，直接拼数字比 String(format:) 快几倍。
        let value = String((parts.year ?? 2000) * 10_000 + (parts.month ?? 1) * 100 + (parts.day ?? 1))
        let digits = String(repeating: "0", count: max(0, 8 - value.count)) + value
        return "\(digits.dropLast(4))-\(digits.suffix(4).prefix(2))-\(digits.suffix(2))"
    }
    static func start(plan: NativePlan, planId: String, now: Int64 = nowMilliseconds) -> NativeWorkoutSession {
        let rows = plan.exercises.map { move in
            NativeJSON.array((0..<max(1, min(30, Int(move["sets"].number)))).map { _ in .object([
                "weight": move["weight"], "reps": move["reps"], "seconds": move["seconds"], "done": .bool(false),
            ]) })
        }
        return NativeWorkoutSession(raw: .object([
            "plan": plan.raw, "planId": .string(planId), "date": .string(day()), "started": .number(Double(now)),
            "clock": .object(["elapsed": .number(0), "runningSince": .number(Double(now))]), "minutes": .number(0),
            "note": .string(""), "finishedVideo": .bool(false), "rows": .array(rows),
        ]))
    }
    static func free(cardio: CardioActivity? = nil, now: Int64 = nowMilliseconds) -> NativeWorkoutSession {
        var session = start(plan: NativePlan(raw: .object([
            "title": .string(cardio?.initialTitle ?? "自由训练"), "date": .string(day()),
            "category": .string(cardio == nil ? "力量训练" : "有氧训练"), "minutes": .number(0),
            "shared": .bool(false), "video": .string(""), "exercises": .array([]),
        ])), planId: "", now: now)
        if let cardio { session.raw["cardio"] = .object(["activity": .string(cardio.rawValue)]) }
        return session
    }
    func restarting(at now: Int64 = Self.nowMilliseconds) -> Self {
        var fresh = Self.start(plan: plan, planId: raw["planId"].string, now: now)
        if let cardioActivity { fresh.raw["cardio"] = .object(["activity": .string(cardioActivity.rawValue)]) }
        if raw["defaultRestOverride"] != .null { fresh.raw["defaultRestOverride"] = raw["defaultRestOverride"] }
        return fresh
    }

    func hasCheckinContent(at now: Int64 = Self.nowMilliseconds) -> Bool {
        if cardioActivity != nil {
            return raw["cardio"]["durationSeconds"].number >= 1 || elapsedMilliseconds(at: now) >= 1_000
        }
        return completedSets > 0 || raw["finishedVideo"].bool
    }

    mutating func addExercise(name: String) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines).limited(toUTF16: 100)
        addExercise(NativePreferenceKey.newMove(name: title))
    }
    mutating func addExercise(_ move: NativeJSON, previousSet: NativeJSON? = nil) {
        guard !move["name"].string.isEmpty, plan.exercises.count < 30, cardioActivity == nil else { return }
        var moves = plan.exercises
        moves.append(move)
        raw["plan"]["exercises"] = .array(moves)
        var initial: [String: NativeJSON] = [
            "weight": previousSet?["weight"] ?? move["weight"],
            "reps": previousSet?["reps"] ?? move["reps"],
            "seconds": previousSet?["seconds"] ?? move["seconds"],
            "done": .bool(false),
        ]
        if let previousSet, case .object = previousSet["right"] { initial["right"] = previousSet["right"] }
        var groups = raw["rows"].array
        groups.append(.array(Array(repeating: .object(initial), count: max(1, min(30, Int(move["sets"].number))))))
        raw["rows"] = .array(groups)
    }
    mutating func setLine(move: Int, row: Int, key: String, value: NativeJSON) {
        var groups = rows
        guard groups.indices.contains(move), groups[move].indices.contains(row) else { return }
        groups[move][row][key] = value
        raw["rows"] = .array(groups.map(NativeJSON.array))
    }

    func line(at position: SetPosition) -> NativeJSON? {
        let groups = rows
        guard groups.indices.contains(position.move), groups[position.move].indices.contains(position.row) else { return nil }
        return groups[position.move][position.row]
    }

    func countdownTarget(at position: SetPosition) -> Int? {
        guard let line = line(at: position), !line["done"].bool,
              plan.exercises.indices.contains(position.move),
              let seconds = Int(exactly: line["seconds"].number), (1...18_000).contains(seconds) else { return nil }
        return seconds
    }

    @discardableResult
    mutating func completeSet(at position: SetPosition, after previousPosition: SetPosition? = nil,
                              measuredSeconds: Int? = nil, now: Int64 = Self.nowMilliseconds) -> SetCompletion? {
        guard plan.exercises.indices.contains(position.move), let line = line(at: position), !line["done"].bool else { return nil }
        let completion = SetCompletion(position: position, previousPosition: previousPosition, previousRest: raw["rest"],
                                       previousSeconds: measuredSeconds == nil ? nil : line["seconds"])
        if let measuredSeconds {
            setLine(move: position.move, row: position.row, key: "seconds", value: .number(Double(measuredSeconds)))
        }
        setLine(move: position.move, row: position.row, key: "done", value: .bool(true))
        clearRest()
        if let next = nextSet(after: position) {
            let rest = restBetween(position, and: next)
            if rest.seconds > 0 {
                raw["rest"] = .object(["until": .number(Double(elapsedMilliseconds(at: now)) + rest.seconds * 1_000),
                                      "kind": .string(rest.kind), "duration": .number(rest.seconds)])
            }
        }
        return completion
    }

    @discardableResult
    mutating func undoSetCompletion(_ completion: SetCompletion, at now: Int64 = Self.nowMilliseconds) -> Bool {
        let position = completion.position
        guard line(at: position)?["done"].bool == true else { return false }
        setLine(move: position.move, row: position.row, key: "done", value: .bool(false))
        if let seconds = completion.previousSeconds { setLine(move: position.move, row: position.row, key: "seconds", value: seconds) }
        let previousSetStillDone = completion.previousPosition.map { line(at: $0)?["done"].bool == true } ?? true
        if previousSetStillDone, let deadline = Self.restDeadline(completion.previousRest),
           deadline > Double(elapsedMilliseconds(at: now)) {
            raw["rest"] = completion.previousRest
        } else {
            clearRest()
        }
        return true
    }
    mutating func addSet(move: Int) {
        var groups = rows
        guard groups.indices.contains(move), groups[move].count < 30 else { return }
        let previous = groups[move].last ?? .object(["weight": .number(0), "reps": .number(10), "seconds": .number(0)])
        // 只沿用重量、次数、时间和左右侧。热身、递减标记和 RPE 属于上一组，与网页一致不带到新组。
        var next = previous.object
        next["kind"] = nil
        next["rpe"] = nil
        next["done"] = .bool(false)
        groups[move].append(.object(next))
        raw["rows"] = .array(groups.map(NativeJSON.array))
        var moves = plan.exercises
        moves[move]["sets"] = .number(Double(groups[move].count))
        raw["plan"]["exercises"] = .array(moves)
    }

    /// 只能移除最后一组，而且这一组还没标记完成。每个动作至少留一组。
    func canRemoveLastSet(move: Int) -> Bool {
        let groups = rows
        guard groups.indices.contains(move), plan.exercises.indices.contains(move), groups[move].count > 1,
              let last = groups[move].last else { return false }
        return !last["done"].bool
    }

    mutating func removeLastSet(move: Int) {
        guard canRemoveLastSet(move: move) else { return }
        var groups = rows
        groups[move].removeLast()
        raw["rows"] = .array(groups.map(NativeJSON.array))
        var moves = plan.exercises
        moves[move]["sets"] = .number(Double(groups[move].count))
        raw["plan"]["exercises"] = .array(moves)
    }

    @discardableResult
    mutating func setExerciseRest(_ seconds: Int?, at index: Int) -> Bool {
        var moves = plan.exercises
        guard moves.indices.contains(index), seconds.map({ (0...Self.maximumRestSeconds).contains($0) }) ?? true else { return false }
        var fields = moves[index].object
        fields["restSeconds"] = seconds.map { .number(Double($0)) }
        moves[index] = .object(fields)
        raw["plan"]["exercises"] = .array(moves)
        return true
    }

    var exerciseOrderGroups: [[Int]] { exerciseBlocks().map { $0.sorted() } }

    mutating func reorderExercise(from source: Int, to destination: Int) -> ExerciseEdit? {
        // Whole supersets move together. Numeric slots still govern the order inside each group.
        var blocks = exerciseOrderGroups
        guard let sourceBlock = blocks.firstIndex(where: { $0.contains(source) }),
              let destinationBlock = blocks.firstIndex(where: { $0.contains(destination) }),
              sourceBlock != destinationBlock else { return nil }
        let block = blocks.remove(at: sourceBlock)
        blocks.insert(block, at: destinationBlock)
        let order = blocks.flatMap { $0 }
        var reordered = self
        guard let edit = reordered.applyExerciseOrder(order, selecting: order.firstIndex(of: source)),
              reordered.exerciseBlocks().count == blocks.count else { return nil }
        self = reordered
        return edit
    }

    func canReplaceExercise(at index: Int) -> Bool {
        let groups = rows
        return plan.exercises.indices.contains(index) && groups.indices.contains(index) &&
            !groups[index].contains(where: { $0["done"].bool })
    }

    mutating func replaceExercise(at index: Int, with replacement: NativeJSON) -> ExerciseEdit? {
        var moves = plan.exercises
        var groups = rows
        let name = replacement["name"].string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard moves.count == groups.count, canReplaceExercise(at: index), !name.isEmpty,
              (1...30).contains(groups[index].count) else { return nil }
        let previous = moves[index]
        let previousID = previous["catalogueId"].string
        let replacementID = replacement["catalogueId"].string
        let sameExercise = !previousID.isEmpty && previousID == replacementID ||
            previousID.isEmpty && replacementID.isEmpty &&
            NativeExerciseLabel(previous).name.caseInsensitiveCompare(name) == .orderedSame
        guard !sameExercise else { return nil }

        var fields = replacement.object
        fields["name"] = .string(name.limited(toUTF16: 100))
        for key in ["block", "station", "sourceSlot", "restSeconds"] {
            fields[key] = previous[key] == .null ? nil : previous[key]
        }
        let oldSlot = NativeExerciseLabel(previous).slot
        if fields["sourceSlot"] == nil, oldSlot.range(of: #"^[A-Z](?:\d+|-warmup)?$"#, options: .regularExpression) != nil {
            fields["sourceSlot"] = .string(oldSlot)
        }
        fields["sets"] = .number(Double(groups[index].count))
        fields["weight"] = .number(min(2_000, max(0, replacement["weight"].number)))
        fields["reps"] = .number(min(999, max(0, replacement["reps"].number.rounded())))
        fields["seconds"] = .number(min(18_000, max(0, replacement["seconds"].number.rounded())))
        fields["unit"] = ["kg", "lb"].contains(replacement["unit"].string)
            ? replacement["unit"] : previous["unit"]
        let move = NativeJSON.object(fields)
        let initial = NativeJSON.object(["weight": move["weight"], "reps": move["reps"], "seconds": move["seconds"], "done": .bool(false)])
        moves[index] = move
        groups[index] = Array(repeating: initial, count: groups[index].count)
        raw["plan"]["exercises"] = .array(moves)
        raw["rows"] = .array(groups.map(NativeJSON.array))
        let unchanged = Dictionary(uniqueKeysWithValues: moves.indices.map { ($0, $0) })
        return .init(selectedMove: index, indexes: unchanged, replacedMove: index)
    }

    func canRemoveExercise(at index: Int) -> Bool {
        let moves = plan.exercises
        return moves.indices.contains(index) && (moves.count > 1 || !plan.video.isEmpty || raw["planId"].string.isEmpty)
    }

    mutating func removeExercise(at index: Int) -> ExerciseEdit? {
        guard canRemoveExercise(at: index) else { return nil }
        let order = plan.exercises.indices.filter { $0 != index }
        let selection = order.isEmpty ? nil : min(index, order.count - 1)
        return applyExerciseOrder(order, selecting: selection)
    }

    private mutating func applyExerciseOrder(_ order: [Int], selecting index: Int?) -> ExerciseEdit? {
        let moves = plan.exercises
        let groups = rows
        guard moves.count == groups.count else { return nil }
        raw["plan"]["exercises"] = .array(order.map { moves[$0] })
        raw["rows"] = .array(order.map { .array(groups[$0]) })
        if order.isEmpty { clearRest() }
        let indexes = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        return .init(selectedMove: index, indexes: indexes)
    }

    private struct ExerciseBlockKey: Equatable {
        let id: String
        let station: String
        let warmup: Bool
    }

    private func exerciseBlocks() -> [[Int]] {
        let moves = plan.exercises
        let labels = moves.map { NativeExerciseLabel($0) }
        var blocks: [[Int]] = []
        var previousBlock: ExerciseBlockKey?
        for (index, move) in moves.enumerated() {
            let label = labels[index]
            let explicitBlock = move["block"].string
            let block = explicitBlock.isEmpty ? label.numberedSlot.map { String($0.phase) } ?? "" : explicitBlock
            let key = block.isEmpty ? nil : ExerciseBlockKey(id: block, station: move["station"].string, warmup: label.warmup)
            if let key, key == previousBlock {
                blocks[blocks.count - 1].append(index)
            } else {
                blocks.append([index])
            }
            previousBlock = key
        }
        return blocks.map { members in
            let numbered = members.compactMap { index in labels[index].numberedSlot.map { (index: index, order: $0.number) } }
            guard numbered.count == members.count else { return members }
            return numbered.sorted { ($0.order, $0.index) < ($1.order, $1.index) }.map(\.index)
        }
    }

    func isInSameGroup(_ first: Int, _ second: Int) -> Bool {
        exerciseBlocks().contains { $0.contains(first) && $0.contains(second) }
    }

    func nextSet(after completed: SetPosition? = nil) -> SetPosition? {
        let rows = self.rows
        let blocks = exerciseBlocks()
        let start = completed.flatMap { completed in blocks.firstIndex { $0.contains(completed.move) } } ?? 0
        for block in blocks.dropFirst(start) + blocks.prefix(start) {
            let rounds = block.map { rows.indices.contains($0) ? rows[$0].count : 0 }.max() ?? 0
            for row in 0..<rounds {
                if let move = block.first(where: {
                    rows.indices.contains($0) && rows[$0].indices.contains(row) && !rows[$0][row]["done"].bool
                }) {
                    return SetPosition(move: move, row: row)
                }
            }
        }
        return nil
    }

    func restBetween(_ completed: SetPosition, and next: SetPosition) -> (seconds: Double, kind: String) {
        let blocks = exerciseBlocks()
        let moves = plan.exercises
        let from = moves[completed.move]
        let destination = moves[next.move]
        let planDefault = plan.raw["defaultRestSeconds"]
        let override = raw["defaultRestOverride"]
        let fallback = override != .null ? override.number : planDefault != .null ? planDefault.number : Double(NativePreferenceKey.restSeconds)
        let fromBlock = blocks.first { $0.contains(completed.move) } ?? [completed.move]
        let sameBlock = fromBlock.contains(next.move)
        let rest = from["restSeconds"] == .null ? fallback : from["restSeconds"].number
        // 组间／轮间休息用在一轮做完以后；同一轮里换动作用默认休息，动作写了更短的（含 0）按更短的。
        if sameBlock && completed.row == next.row && completed.move != next.move { return (min(rest, fallback), "换动作") }
        if !sameBlock && from["station"] != .null && destination["station"] != .null && from["station"] != destination["station"] {
            return (max(60, fallback, rest), "换站")
        }
        if sameBlock, fromBlock.count > 1 {
            let longest = fromBlock.map { moves[$0]["restSeconds"] == .null ? fallback : moves[$0]["restSeconds"].number }.max() ?? rest
            return (longest, "轮间休息")
        }
        return (rest, "组间休息")
    }

    func finalizing(at now: Int64 = Self.nowMilliseconds) throws -> NativeWorkoutSession {
        let cardio = cardioActivity != nil
        let cardioDuration = raw["cardio"]["durationSeconds"].number > 0 ? Int(raw["cardio"]["durationSeconds"].number) : min(43_200, elapsedMilliseconds(at: now) / 1000)
        if cardio {
            guard (1...43_200).contains(cardioDuration), plan.exercises.isEmpty, plan.video.isEmpty else { throw NativeWorkoutProblem.invalidCardioDuration }
        } else if completedSets == 0 && !raw["finishedVideo"].bool { throw NativeWorkoutProblem.noCompletedSet }
        guard !raw["finishedVideo"].bool || !plan.video.isEmpty else { throw NativeWorkoutProblem.invalid }
        guard started > 0, rows.count == plan.exercises.count,
              rows.enumerated().allSatisfy({ index, lines in
                  lines.count == Int(plan.exercises[index]["sets"].number) && !lines.isEmpty && lines.count <= 30 && lines.allSatisfy { line in
                      let weight = line["weight"].number, reps = line["reps"].number, seconds = line["seconds"].number
                      let effort = line["rpe"] == .null || (line["rpe"].number >= 1 && line["rpe"].number <= 10 && (line["rpe"].number * 2).rounded() == line["rpe"].number * 2)
                      let right = line["right"] == .null || ((0...2000).contains(line["right"]["weight"].number) && (0...999).contains(line["right"]["reps"].number) && line["right"]["reps"].number.rounded() == line["right"]["reps"].number)
                      return weight.isFinite && (0...2000).contains(weight) && reps.rounded() == reps && (0...999).contains(reps) &&
                          seconds.rounded() == seconds && (0...18000).contains(seconds) && effort && right
                  }
              }) else { throw NativeWorkoutProblem.invalid }
        var result = self
        result.raw["note"] = .string(raw["note"].string.limited(toUTF16: 1500))
        result.pause(at: now)
        result.raw["date"] = .string(Self.day(Date(timeIntervalSince1970: Double(now) / 1000)))
        result.raw["ended"] = .number(Double(max(started, min(now, started + 86_400_000))))
        if cardio { result.raw["cardio"]["durationSeconds"] = .number(Double(cardioDuration)) }
        let supplied = Int(raw["minutes"].number)
        let minutes = cardio ? max(1, Int((Double(cardioDuration) / 60).rounded())) :
            supplied > 0 ? min(720, supplied) : min(720, max(1, Int((Double(elapsedMilliseconds(at: now)) / 60_000).rounded())))
        result.raw["minutes"] = .number(Double(minutes))
        return result
    }
}

struct NativeExerciseLabel {
    let name: String
    let slot: String
    let warmup: Bool

    fileprivate var numberedSlot: (phase: Character, number: Int)? {
        guard !warmup, let phase = slot.first, phase.isASCII, phase.isUppercase,
              let number = Int(slot.dropFirst()), number > 0,
              slot.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return (phase, number)
    }

    init(_ move: NativeJSON, preservingNameQualifiers: Bool = false) {
        let rawName = move["name"].string.trimmingCharacters(in: .whitespacesAndNewlines)
        var displayName = rawName
        var legacySlot = ""
        // 名称多半不以字母开头。先看首字，统计几百次训练时少跑很多次正则。
        if let first = rawName.unicodeScalars.first, ("A"..."Z").contains(first),
           let prefix = rawName.range(of: #"^(?:[A-Z]\d+\s+|[A-Z]\s+热身组\s*·\s*|E\s+(?![A-Za-z]))"#, options: .regularExpression) {
            let matched = rawName[prefix].trimmingCharacters(in: .whitespacesAndNewlines)
            legacySlot = matched.contains("热身组") ? String(matched.prefix(1)) + "-warmup" : matched
            let suffix = preservingNameQualifiers ? #"(?:\s*·\s*.+)?$"# : #"(?:（[^（）]+）)?(?:\s*·\s*.+)?$"#
            let trimmed = String(rawName[prefix.upperBound...])
                .replacingOccurrences(of: suffix, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { displayName = trimmed }
        }
        name = displayName
        let sourceSlot = move["sourceSlot"].string
        slot = sourceSlot.isEmpty ? legacySlot : sourceSlot
        warmup = move["warmup"].bool || move["block"].string.split(separator: "-").first == "W"
            || (slot.hasPrefix("W") || slot.hasSuffix("-warmup"))
            && slot.range(of: #"^(?:W\d*|[A-Z]-warmup)$"#, options: .regularExpression) != nil
    }
}

struct NativeExerciseHistory: Sendable {
    struct Identity: Hashable, Sendable {
        let catalogueID: String
        let names: Set<String>
        let personalOnly: Bool

        init(_ move: NativeJSON, catalogueID: String? = nil, alternateNames: [String] = [], personalOnly: Bool = false) {
            self.catalogueID = personalOnly ? "" : catalogueID ?? move["catalogueId"].string
            self.personalOnly = personalOnly
            let candidates = [move["name"].string, move["sourceName"].string] + alternateNames
            names = Set((personalOnly ? Array(candidates.prefix(1)) : candidates).compactMap { name in
                let normalized = NativeExerciseLabel(.object(["name": .string(name)]), preservingNameQualifiers: true).name
                    .precomposedStringWithCompatibilityMapping.lowercased()
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                return normalized.isEmpty ? nil : normalized
            })
        }
    }

    struct Record: Identifiable, Sendable {
        var id: String { workoutID + ":" + String(moveIndex) }
        let workoutID: String
        let day: String
        let started: Double
        let title: String
        let moveIndex: Int
        let move: NativeJSON
        let identity: Identity
        let rows: [NativeJSON]
        /// 减量的训练是有意练轻的，不用来建议加重。
        let strength: Bool
        let perSide: Bool
        let warmup: Bool

        var unit: String { NativeExerciseHistory.unit(of: move) }
        var isTimed: Bool { move["seconds"].number > 0 }
        var completedRows: [NativeJSON] { rows.filter { $0["done"].bool } }
        var volumeKg: Double {
            completedRows.reduce(0) { $0 + NativeWorkoutSession.setVolumeKg($1, move: move, perSide: perSide) }
        }
        var resultRows: [NativeJSON] {
            guard !warmup else { return [] }
            // 热身组不算纪录，递减组算，与「动作表现」和网页一致。
            return completedRows.filter { $0["kind"].string != "warmup" }
        }
        var greatestWeightKg: Double? { resultRows.compactMap(weightKg).max() }
        var longestSeconds: Double? {
            resultRows.map { $0["seconds"].number }.filter { $0 > 0 }.max()
        }

        func estimatedMaxKg(_ row: NativeJSON, formula: String) -> Double? {
            guard !isTimed, !warmup, row["done"].bool, row["kind"].string != "warmup",
                  row["seconds"].number <= 0 else { return nil }
            let factor = unit == "lb" ? 0.45359237 : 1
            return [row, row["right"]].compactMap { side -> Double? in
                let weight = side["weight"].number * factor
                let reps = side["reps"].number
                guard weight > 0, (1...10).contains(reps) else { return nil }
                if reps == 1 { return weight }
                return formula == "brzycki" ? weight * 36 / (37 - reps) : weight * (1 + reps / 30)
            }.max()
        }

        func weightKg(_ line: NativeJSON) -> Double? {
            guard !isTimed, line["seconds"].number <= 0, Self.reps(line) > 0 else { return nil }
            return NativeExerciseHistory.convert(max(line["weight"].number, line["right"]["weight"].number), from: unit, to: "kg")
        }

        func bestReps(at loadKg: Double) -> Double? {
            resultRows.compactMap { row -> Double? in
                guard let weight = repsLoadKg(row), abs(weight - loadKg) < 0.051 else { return nil }
                return Self.reps(row)
            }.max()
        }

        func repsLoadKg(_ row: NativeJSON) -> Double? {
            guard let weight = weightKg(row) else { return nil }
            if row["right"] != .null {
                let right = NativeExerciseHistory.convert(row["right"]["weight"].number, from: unit, to: "kg")
                let left = NativeExerciseHistory.convert(row["weight"].number, from: unit, to: "kg")
                guard abs(right - left) < 0.051 else { return nil }
            }
            return weight
        }

        static func reps(_ line: NativeJSON) -> Double {
            if line["right"] != .null { return min(line["reps"].number, line["right"]["reps"].number) }
            return line["reps"].number
        }
    }

    struct Increase: Equatable, Sendable {
        let weight: Double
        let rightWeight: Double?
    }

    private var records: [Record] = []
    private var byCatalogue: [String: [Int]] = [:]
    private var byName: [String: [Int]] = [:]

    init(logs: [NativeWorkoutEntry] = [], owner: String = "", identify: (NativeJSON) -> Identity = { Identity($0) }) {
        let ordered = logs.filter { $0.kind == "log" && $0.owner == owner }
            .sorted {
                if $0.day != $1.day { return $0.day > $1.day }
                if $0.data["started"].number != $1.data["started"].number {
                    return $0.data["started"].number > $1.data["started"].number
                }
                return $0.updated > $1.updated
            }
        var seen: Set<String> = []
        for entry in ordered where seen.insert(entry.id).inserted {
            guard let session = entry.session else { continue }
            let groups = session.rows
            for (index, move) in session.plan.exercises.enumerated() where groups.indices.contains(index) {
                let rows = groups[index]
                guard rows.contains(where: { $0["done"].bool }) else { continue }
                let identity = identify(move)
                let position = records.count
                records.append(Record(workoutID: entry.id, day: entry.day, started: entry.data["started"].number,
                                      title: entry.displayTitle, moveIndex: index, move: move, identity: identity,
                                      rows: rows, strength: session.plan.adaptsLoads,
                                      perSide: NativeWorkoutSession.isPerSideLoad(move),
                                      warmup: NativeExerciseLabel(move).warmup))
                if !identity.catalogueID.isEmpty { byCatalogue[identity.catalogueID, default: []].append(position) }
                for name in identity.names { byName[name, default: []].append(position) }
            }
        }
    }

    func matching(_ identity: Identity) -> [Record] {
        let named = Set(identity.names.flatMap { byName[$0] ?? [] })
        let identifiedNames = Set(named.map { records[$0].identity.catalogueID }.filter { !$0.isEmpty })
        let legacy = named.filter { records[$0].identity.catalogueID.isEmpty && !records[$0].identity.personalOnly }
        if identity.personalOnly {
            return named.sorted().compactMap {
                let record = records[$0]
                return record.identity.catalogueID.isEmpty ? record : nil
            }
        }
        if identity.catalogueID.isEmpty {
            let candidates = identifiedNames.count > 1 ? legacy : named.filter { !records[$0].identity.personalOnly }
            return candidates.sorted().map { records[$0] }
        }
        let byID = Set(byCatalogue[identity.catalogueID] ?? [])
        return (identifiedNames.subtracting([identity.catalogueID]).isEmpty ? byID.union(legacy) : byID)
            .sorted().map { records[$0] }
    }

    static func previousRows(for current: [NativeJSON], from previous: Record, move: NativeJSON) -> [NativeJSON?] {
        guard previous.isTimed == (move["seconds"].number > 0),
              NativeExerciseLabel(move).warmup == previous.warmup else {
            return Array(repeating: nil, count: current.count)
        }
        let source = Dictionary(grouping: previous.rows) { $0["kind"].string }
        var indexes: [String: Int] = [:]
        return current.map { row in
            let kind = row["kind"].string
            let index = indexes[kind, default: 0]
            indexes[kind, default: 0] += 1
            guard let candidates = source[kind], candidates.indices.contains(index), candidates[index]["done"].bool else { return nil }
            return candidates[index]
        }
    }

    static func copied(_ destination: NativeJSON, from previous: NativeJSON, record: Record, move: NativeJSON) -> NativeJSON {
        guard !destination["done"].bool, previous["done"].bool,
              destination["right"] == .null || previous["right"] != .null,
              record.perSide == NativeWorkoutSession.isPerSideLoad(move) || previous["right"] != .null else { return destination }
        var result = destination
        let destinationUnit = unit(of: move)
        let left = convert(previous["weight"].number, from: record.unit, to: destinationUnit)
        let right = convert(previous["right"]["weight"].number, from: record.unit, to: destinationUnit)
        guard max(left, right) <= 2000 else { return destination }
        result["weight"] = .number(left)
        result["reps"] = .number(previous["reps"].number)
        result["seconds"] = .number(previous["seconds"].number)
        if previous["right"] != .null {
            result["right"] = .object(["weight": .number(right), "reps": previous["right"]["reps"]])
        }
        return result
    }

    func increase(for move: NativeJSON) -> Increase? {
        guard move["seconds"].number <= 0, !move["fixedLoad"].bool, move["loadPercent"] == .null,
              move["reps"].number >= 2, !NativeExerciseLabel(move).warmup, !Self.recordsAssistance(move) else { return nil }
        let comparable = matching(Identity(move)).filter { $0.strength && !$0.isTimed && !$0.warmup }
        guard let latest = comparable.first, let earlier = comparable.first(where: { $0.workoutID != latest.workoutID }) else { return nil }
        let perSide = NativeWorkoutSession.isPerSideLoad(move)
        let destinationUnit = Self.unit(of: move)
        let sessions = comparable.filter { $0.workoutID == latest.workoutID || $0.workoutID == earlier.workoutID }
        let workingSets = sessions.map { record in record.rows.filter { $0["kind"].string.isEmpty } }
        guard workingSets.allSatisfy({ !$0.isEmpty }), workingSets.reduce(0, { $0 + $1.count }) >= 3 else { return nil }
        guard let baseline = workingSets.first?.first else { return nil }
        let base = Self.convert(baseline["weight"].number, from: latest.unit, to: destinationUnit)
        let split = baseline["right"] != .null
        let baseRight = split ? Self.convert(baseline["right"]["weight"].number, from: latest.unit, to: destinationUnit) : base
        let step = destinationUnit == "lb" ? 5.0 : 2.5
        guard min(base, baseRight) > 0, step <= 0.1 * min(base, baseRight), max(base, baseRight) + step <= 2_000 else { return nil }
        let effortLimit = move["targetRpe"].number > 0 ? min(8, move["targetRpe"].number) : 8
        let reachedTargets = zip(sessions, workingSets).allSatisfy { record, rows in
            let target = max(move["reps"].number, move["repsMax"].number, record.move["reps"].number, record.move["repsMax"].number)
            return (record.perSide == perSide || split) && rows.allSatisfy { row in
                guard row["done"].bool, Record.reps(row) >= target, (row["right"] != .null) == split,
                      row["rpe"] == .null || row["rpe"].number <= effortLimit else { return false }
                let weight = Self.convert(row["weight"].number, from: record.unit, to: destinationUnit)
                let right = split ? Self.convert(row["right"]["weight"].number, from: record.unit, to: destinationUnit) : weight
                return abs(weight - base) < 0.05 && abs(right - baseRight) < 0.05
            }
        }
        guard reachedTargets else { return nil }
        return Increase(weight: base + step, rightWeight: split ? baseRight + step : nil)
    }

    static func withIncrease(_ line: NativeJSON, suggestion: Increase) -> NativeJSON {
        guard !line["done"].bool, line["kind"].string.isEmpty, line["seconds"].number <= 0,
              line["weight"].number <= suggestion.weight,
              line["right"]["weight"].number <= (suggestion.rightWeight ?? 0),
              line["right"] == .null || suggestion.rightWeight != nil else { return line }
        var next = line
        next["weight"] = .number(suggestion.weight)
        if let right = suggestion.rightWeight {
            next["right"] = .object(["weight": .number(right), "reps": line["right"]["reps"] == .null ? line["reps"] : line["right"]["reps"]])
        }
        return next
    }

    static func unit(of move: NativeJSON) -> String { move["unit"].string == "lb" ? "lb" : "kg" }

    /// 助力器械上填的是减轻的重量，不能当负重估 1RM，也不是越大越好。
    static func recordsAssistance(_ move: NativeJSON) -> Bool {
        [move["name"].string, move["sourceName"].string].contains(where: recordsAssistance(named:))
    }

    static func recordsAssistance(named written: String) -> Bool {
        guard written.contains("助") || written.range(of: "assisted", options: .caseInsensitive) != nil else { return false }
        // 「助力带」「辅助绳」只是帮忙握住，「负重」写明了加重。
        let name = written.replacingOccurrences(of: "助力带|辅助绳", with: "", options: .regularExpression)
        if (name.contains("辅助") || name.contains("助力")) && !name.contains("负重") {
            // 「辅助引体机站姿单腿下踩」只是借用这台机器，填的是真实负重。
            return name.range(of: "(?:辅助|助力)(?!引体机.*(?:下踩|腿)).*(?:引体|臂屈伸)", options: .regularExpression) != nil
        }
        return name.range(of: "assisted", options: .caseInsensitive) != nil
            && name.range(of: #"(?i)\bassisted\b.*\b(?:pull[- ]?up|chin[- ]?up|dip)s?\b"#, options: .regularExpression) != nil
    }

    static func convert(_ value: Double, from: String, to: String) -> Double {
        guard value.isFinite, value >= 0 else { return 0 }
        guard from != to else { return (value * 100).rounded() / 100 }
        if from == "lb" { return (value * 0.45359237 * 100).rounded() / 100 }
        // 135 lb 存成 61.23 kg，直接换回是 134.99。差得很小时回到最近的 0.5 lb，和网页一样。
        let pounds = value / 0.45359237
        let plate = (pounds * 2).rounded() / 2
        return abs(pounds - plate) <= 0.0111 ? plate : (pounds * 100).rounded() / 100
    }

    static func amount(_ row: NativeJSON, unit: String, showEffort: Bool = true) -> String {
        func quantity(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
        let left = row["weight"].number > 0 ? quantity(row["weight"].number) + " " + unit + " × " : ""
        let leftReps = left + quantity(row["reps"].number) + " 次"
        let text: String
        if row["seconds"].number > 0 {
            text = quantity(row["seconds"].number) + " 秒" + (left.isEmpty ? "" : " · " + quantity(row["weight"].number) + " " + unit)
        } else if row["right"] != .null {
            let right = row["right"]
            text = "左 " + leftReps + " · 右 " + quantity(right["weight"].number) + " " + unit + " × " + quantity(right["reps"].number) + " 次"
        } else {
            text = leftReps
        }
        if showEffort, row["rpe"] != .null { return text + " · RPE " + quantity(row["rpe"].number) }
        return text
    }
}

enum NativeWorkoutProblem: LocalizedError {
    case noCompletedSet, invalidCardioDuration, invalid, accountChanged
    var errorDescription: String? {
        switch self {
        case .noCompletedSet: return "请至少完成一组动作，或标记视频跟练完成。"
        case .invalidCardioDuration: return "请记录实际有氧训练时长后再完成。"
        case .invalid: return "训练数据超出允许范围，请检查组数、重量、次数和时长。"
        case .accountChanged: return "登录账号已切换，请切回记录训练的账号后同步。"
        }
    }
}

struct NativeWorkoutEntry: Codable, Equatable, Identifiable, Sendable {
    struct Key: Hashable, Sendable { let owner: String; let id: String }
    var id: String
    var owner: String
    var kind: String
    var updated: String
    var data: NativeJSON
    var session: NativeWorkoutSession? { kind == "draft" || kind == "log" ? NativeWorkoutSession(raw: data) : nil }
    var title: String { kind == "plan" ? data["title"].string : data["plan"]["title"].string }
    var displayTitle: String { NativePlan(raw: kind == "plan" ? data : data["plan"]).displayTitle }
    var day: String { data["date"].string }
    var durationMinutes: Int { Int(data["minutes"].number) }
    var key: Key { Key(owner: owner, id: id) }
    /// 最后一次操作离现在超过三小时时，返回那次操作的时间，否则为空。
    /// 有氧和跟练中途本来就不用碰手机，不能当成忘了结束。结束时的提醒只看完成过组的训练，`needsSet` 为否时还没做第一组的力量训练也算。
    func idleSince(now: Int64 = NativeWorkoutSession.nowMilliseconds, needsSet: Bool = true) -> Int64? {
        guard kind == "draft", let session,
              session.completedSets > 0 || !needsSet && session.watchCardioActivity == nil && session.plan.video.isEmpty,
              let stamp = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(updated))
                  ?? (try? Date.ISO8601FormatStyle().parse(updated)) else { return nil }
        let last = max(Int64(stamp.timeIntervalSince1970 * 1_000), session.started, Int64(session.raw["clock"]["runningSince"].number))
        return now - last > NativeWorkoutSession.idleLimit ? last : nil
    }

    /// 忘了结束的训练把计时停在最后一次操作，隔夜的几个小时不算训练时长。`updated` 保持不变，结束时还能查到那个时间。
    mutating func settleIdleClock(now: Int64 = NativeWorkoutSession.nowMilliseconds) -> Bool {
        guard let last = idleSince(now: now, needsSet: false), var session, session.isRunning else { return false }
        session.pause(at: last)
        // 休息倒计时按训练计时推算，停表后不该接着昨天的休息倒数。
        session.clearRest()
        data = session.raw
        return true
    }

    /// 上传用的副本：把已经走的时间写进 `elapsed`，别的设备打开草稿时只认它。计时照走，本机的草稿不变。
    func checkpointedData(at now: Int64 = NativeWorkoutSession.nowMilliseconds) -> NativeJSON {
        guard kind == "draft", var session, session.isRunning else { return data }
        let stamp = idleSince(now: now, needsSet: false) ?? now
        session.pause(at: stamp)
        session.resume(at: stamp)
        return session.raw
    }

    /// 读取训练心率的时间段。中途停了两小时以上时，只取结束前与计时等长的一段，另留 30 分钟给短暂停顿。
    var heartWindow: (from: Int64, to: Int64)? {
        guard let window = workoutWindow else { return nil }
        let elapsed = max(Int64(data["clock"]["elapsed"].number), Int64(data["cardio"]["durationSeconds"].number) * 1000)
        guard elapsed > 0, window.to - window.from - elapsed > 2 * 3_600_000 else { return window }
        return (max(window.from, window.to - elapsed - 1_800_000), window.to)
    }

    var planKey: Key? {
        let planID = data["planId"].string
        return kind == "log" && !planID.isEmpty ? Key(owner: owner, id: planID) : nil
    }
    var startedAt: Date? { data["started"].number > 0 ? Date(timeIntervalSince1970: data["started"].number / 1000) : nil }
    var endedAt: Date? { workoutWindow.map { Date(timeIntervalSince1970: Double($0.to) / 1000) } }
    var workoutWindow: (from: Int64, to: Int64)? {
        let from = Int64(data["started"].number)
        guard from > 0 else { return nil }
        let saved = Int64(data["ended"].number)
        let fallbackMinutes = min(Int64(max(1, data["minutes"].number)), (Int64.max - from) / 60_000)
        let to = saved > from ? saved : from + fallbackMinutes * 60_000
        // 有氧可以跑完再补记，那时页面只开了一两分钟。按填写的时长往前算，规则与网页相同。
        return (min(from, to - Int64(data["cardio"]["durationSeconds"].number) * 1000), to)
    }
}

struct NativeWorkoutShareSummary {
    struct Move {
        let name: String
        let slot: String
        let sets: [String]
    }

    struct Workout: Identifiable {
        let id: String
        let title: String
        let moves: [Move]
    }

    let day: String
    let title: String
    let minutes: Int
    let sets: Int
    let volume: Double
    let workouts: [Workout]
    /// 只有一次有氧时显示时长、距离和速度，没有组数、容量和肌群图。
    let tiles: [Tile]
    let isCardio: Bool

    struct Tile { let label: String; let value: String }

    init(entry: NativeWorkoutEntry, logs: [NativeWorkoutEntry]) {
        day = entry.day
        title = logs.count > 1 ? "当天训练" : Self.title(entry)
        minutes = logs.reduce(0) { $0 + max(0, $1.durationMinutes) }
        sets = logs.reduce(0) { $0 + ($1.session?.completedSets ?? 0) }
        volume = logs.reduce(0) { $0 + ($1.session?.volumeKg ?? 0) }
        let single = logs.count == 1 ? logs[0].session : nil
        isCardio = single?.cardioActivity != nil
        let duration = Tile(label: "分钟 · 时长", value: String(minutes))
        tiles = isCardio
            ? [duration] + Self.cardioReadings(single?.raw["cardio"] ?? .null).prefix(2).map { Tile(label: $0.unit + " · " + $0.name, value: Self.number($0.value)) }
            : [duration, Tile(label: "组 · 已完成", value: String(sets)), Tile(label: "kg · 容量", value: Self.number(volume.rounded()))]
        workouts = logs.map { log in
            var moves: [Move] = []
            if let session = log.session {
                if let activity = session.cardioActivity {
                    let cardio = session.raw["cardio"]
                    let seconds = Int(cardio["durationSeconds"].number)
                    let time = [seconds >= 60 ? "\(seconds / 60) 分钟" : "", seconds % 60 > 0 ? "\(seconds % 60) 秒" : ""].filter { !$0.isEmpty }.joined(separator: " ")
                    let readings = Self.cardioReadings(cardio).map { "\($0.name) \(Self.number($0.value))\($0.unit == "%" ? "" : " ")\($0.unit)" }
                    moves.append(Move(name: activity.title, slot: "", sets: ([time] + readings).filter { !$0.isEmpty }))
                }
                let rows = session.rows
                var counters: [String: Int] = [:]
                for (index, move) in session.plan.exercises.enumerated() {
                    let label = NativeExerciseLabel(move)
                    let phase = move["block"].string.split(separator: "-").first.map(String.init)
                    let computed = phase.map { phase in
                        counters[phase, default: 0] += 1
                        return phase + String(counters[phase, default: 0])
                    }
                    guard rows.indices.contains(index) else { continue }
                    let completed = rows[index].filter { $0["done"].bool }
                    guard !completed.isEmpty else { continue }
                    let unit = move["unit"].string == "lb" ? "lb" : "kg"
                    let perSide = NativeWorkoutSession.isPerSideLoad(move)
                    let details = completed.map { Self.setText($0, unit: unit, warmup: label.warmup, perSide: perSide) }
                    moves.append(Move(name: label.name, slot: label.warmup ? "W" : computed ?? label.slot, sets: details))
                }
            }
            return Workout(id: log.id, title: Self.title(log), moves: moves)
        }
    }

    static func entries(for entry: NativeWorkoutEntry, among logs: [NativeWorkoutEntry], owner: String, merge: Bool) -> [NativeWorkoutEntry] {
        guard entry.kind == "log", !owner.isEmpty, entry.owner == owner else { return [] }
        guard merge, !entry.day.isEmpty else { return [entry] }
        var records: [String: NativeWorkoutEntry] = [:]
        for log in logs where log.kind == "log" && log.owner == owner && log.day == entry.day {
            records[log.id] = log
        }
        records[entry.id] = entry
        return records.values.sorted { left, right in
            let a = left.data["started"].number, b = right.data["started"].number
            return a == b ? left.id < right.id : a < b
        }
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    private static func cardioReadings(_ cardio: NativeJSON) -> [(name: String, value: Double, unit: String)] {
        var result: [(name: String, value: Double, unit: String)] = []
        if case .number(let value) = cardio["distanceKm"] { result.append(("距离", value, "km")) }
        if case .number(let value) = cardio["speedKmh"] { result.append(("速度", value, "km/h")) }
        if case .number(let value) = cardio["incline"]["value"] {
            let percent = cardio["incline"]["kind"].string == "percent"
            result.append((percent ? "坡度" : "跑步机", value, percent ? "%" : "档"))
        }
        return result
    }

    private static func title(_ entry: NativeWorkoutEntry) -> String { entry.title.isEmpty ? "训练记录" : entry.title }

    private static func setText(_ line: NativeJSON, unit: String, warmup: Bool, perSide: Bool) -> String {
        let kind = line["kind"].string
        let prefix = kind == "warmup" && !warmup ? "W · " : kind == "drop" ? "递减 · " : ""
        let weight = line["weight"].number
        let reps = Int(line["reps"].number)
        let seconds = Int(line["seconds"].number)
        let formattedWeight = number(weight) + " " + unit
        if seconds > 0 {
            return prefix + String(format: "%02d:%02d", seconds / 60, seconds % 60) + (weight > 0 ? " · " + formattedWeight : "")
        }
        let right = line["right"]
        if case .object = right {
            return prefix + "左 \(formattedWeight) × \(reps) · 右 \(number(right["weight"].number)) \(unit) × \(Int(right["reps"].number))"
        }
        return prefix + (weight > 0 ? formattedWeight + " × " : "") + String(reps) + (perSide && weight > 0 ? " 次／侧" : " 次")
    }
}

enum NativeAnatomyVariant: String, Codable, CaseIterable, Sendable {
    case male, female

    var title: String { self == .male ? "男性图" : "女性图" }
}

struct NativeWorkoutState: Decodable, Sendable {
    struct Viewer: Decodable, Sendable {
        var id: String
        var name: String?
        var anatomyVariant: String?
    }
    var me: Viewer
    var entries: [NativeWorkoutEntry]
    var room: NativeJSON?
    var historyFrom: String?
    var completedPlanIds: [String]?
    /// 教练发来、还没答复的计划份数。旧服务端不返回它。
    var coachPlans: Int?
}

struct NativeProteinRecipeEditor: Identifiable, Equatable {
    let id: String
    var original: NativeJSON
    var name = ""
    var scoop = ""
    var cup = ""
    var powder: [String: String] = [:]
    var liquid: [String: String] = [:]
    var mixerName = ""
    var usesMixer = false
    var perServing = false
    var servingGrams = ""
    var estimated = false
    var scoopEstimated = false
    var makeDefault = true
    var recognized = ""

    init(product: NativeJSON? = nil, makeDefault: Bool = true) {
        id = product?["id"].string ?? UUID().uuidString.lowercased()
        original = product ?? .object([:])
        self.makeDefault = makeDefault
        guard let product else { return }
        name = product["name"].string
        scoop = product["scoopGrams"].number.formatted(.number.grouping(.never))
        cup = product["cupMl"].number.formatted(.number.grouping(.never))
        estimated = product["powderEstimated"].bool; scoopEstimated = product["scoopEstimated"].bool
        for key in ["calories", "protein", "carbs", "fat"] {
            if case .number = product["powder"][key] { powder[key] = String(product["powder"][key].number) }
            if case .number = product["mixer"]["per100ml"][key] { liquid[key] = String(product["mixer"]["per100ml"][key].number) }
        }
        if case .object = product["mixer"] { usesMixer = true; mixerName = product["mixer"]["name"].string }
    }

    func product() throws -> NativeJSON {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf16.count <= 100,
              let grams = Self.number(scoop), (0.1...250).contains(grams), let ml = Self.number(cup), (1...2000).contains(ml) else {
            throw NativeProteinRecipeProblem.fields
        }
        let basis: Double
        if perServing { guard let value = Self.number(servingGrams), value > 0 else { throw NativeProteinRecipeProblem.fields }; basis = value }
        else { basis = 100 }
        var result = original.object
        result["id"] = .string(id); result["name"] = .string(name.trimmingCharacters(in: .whitespacesAndNewlines))
        result["scoopGrams"] = .number(grams); result["cupMl"] = .number(ml)
        result["powder"] = try nutrition(powder, multiplier: 100 / basis)
        if estimated { result["powderEstimated"] = .bool(true) } else { result.removeValue(forKey: "powderEstimated") }
        if scoopEstimated { result["scoopEstimated"] = .bool(true) } else { result.removeValue(forKey: "scoopEstimated") }
        if usesMixer {
            guard !mixerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, mixerName.utf16.count <= 60 else { throw NativeProteinRecipeProblem.fields }
            var mixer = original["mixer"].object
            mixer["name"] = .string(mixerName.trimmingCharacters(in: .whitespacesAndNewlines)); mixer["per100ml"] = try nutrition(liquid, multiplier: 1)
            result["mixer"] = .object(mixer)
        } else { result.removeValue(forKey: "mixer") }
        return .object(result)
    }

    private func nutrition(_ values: [String: String], multiplier: Double) throws -> NativeJSON {
        var result: [String: NativeJSON] = [:]
        for key in ["calories", "protein", "carbs", "fat"] {
            guard let value = Self.number(values[key] ?? ""), value >= 0, value * multiplier <= (key == "calories" ? 1000 : 100) else { throw NativeProteinRecipeProblem.fields }
            result[key] = .number((value * multiplier * 100).rounded() / 100)
        }
        return .object(result)
    }
    private static func number(_ value: String) -> Double? {
        guard let number = Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
        return number
    }
}

enum NativeProteinRecipeProblem: LocalizedError {
    case fields
    var errorDescription: String? { "请核对产品名、粉量、液体量和四项营养。每份数值需要填写该份克数，才能换算为每 100 克。" }
}

