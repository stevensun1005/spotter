import Foundation

enum NativeProductHelp {
    struct Catalogue: Decodable {
        struct Topic: Decodable {
            let id: String
            let title: String
            let aliases: [String]
            let ios: [String]
            let web: [String]?
        }

        let overviewAliases: [String]
        let topics: [Topic]
    }

    struct Index {
        private struct Alias {
            let text: String
            let topic: Catalogue.Topic
        }

        private enum Match { case overview, topic(Catalogue.Topic), unknown }

        private let aliases: [Alias]
        private let overview: Set<String>
        private static let routePhrases = ["在哪", "哪里", "哪儿", "从哪", "入口", "教程", "怎么点", "点哪个", "哪个按钮", "底栏", "设置里", "搭子和好友有什么区别", "where", "whichbutton"]
        private static let questions = ["怎么", "如何", "怎样", "教我", "带我", "howto", "howdo"]
        private static let interfaceActions = ["打开", "记录", "记餐", "记饮食", "添加", "导入", "授权", "查看", "使用", "绑定", "连接", "设置", "开启", "关闭", "筛选", "保存", "开始训练", "删除计划", "改昵称", "改头像", "换头像", "更换头像", "改用户名", "加好友", "找搭子", "打气", "拍照", "同步", "排期", "操作", "怎么弄", "怎么记", "open", "add", "import", "record", "log", "connect", "enable", "use",
                                               "复制提示词", "复制prompt", "复制连接令牌", "编辑模板", "编辑个人模板", "修改模板", "修改个人模板",
                                               "改模板", "改个人模板", "删除模板", "删除个人模板", "上传动作gif", "上传gif", "移除动作gif", "移除演示动图",
                                               "加备注", "改备注", "编辑备注", "移除备注", "删除备注", "好友备注", "搭子备注",
                                               "约下次训练", "约搭子训练", "约训练", "训练邀约", "删除好友", "移除好友", "删好友", "解除搭子", "删除搭子", "取消搭子", "换搭子", "解除配对", "拉黑", "举报",
                                               "退出训练", "暂停训练", "结束训练", "重新开始训练", "删除本次训练", "删除训练草稿", "删除常用餐",
                                               "撤销上一组", "轮换", "写心得", "开始计时", "动作倒计时", "切换训练界面", "切换专注训练",
                                               "动作齿轮", "动作排序", "替换动作", "删除动作", "调整组间休息", "调整某个动作休息",
                                               "分享体重", "分享体脂",
                                               "退出账号", "退出登录", "删除账号", "注销账号", "碳循环", "手动填写营养目标"]
        private static let product = ["训练搭子", "spotter", "这个app", "这个应用", "这个软件", "app里", "应用里", "软件里"]
        private static let followUps = ["那", "还有", "以及", "接着", "另外", "and", "whatabout"]
        private static let shortRouteQuestions = ["怎么加", "怎么进", "怎么开", "怎么看", "怎么找", "怎么改", "怎么用"]
        private static let web = ["网页版", "网页端", "网页上", "网站上", "浏览器", "cloudflare"]
        private static let writeRequest = #"(?:^|然后|顺便|再)(?:请|先|麻烦)?(?:帮我|替我|给我|直接)(?:把|记|添加|保存|导入|写入|删除|修改)"#

        init(_ catalogue: Catalogue) {
            overview = Set(catalogue.overviewAliases.map(Self.normalize))
            aliases = catalogue.topics.flatMap { topic in
                (topic.aliases + [topic.title]).map { Alias(text: Self.normalize($0), topic: topic) }
            }.filter { !$0.text.isEmpty }.sorted { $0.text.count > $1.text.count }
        }

        func reply(to question: String, previousQuestion: String? = nil) -> String? {
            let current = Self.normalize(question)
            guard !current.isEmpty, current.count <= 1000,
                  current.range(of: Self.writeRequest, options: .regularExpression) == nil else { return nil }
            let prior = previousQuestion.map(Self.normalize)
            var match = matchExplicit(current)
            if match == nil, let prior, let previousMatch = matchExplicit(prior) ?? findTopic(in: prior).map(Match.topic),
               let subject = followUpSubject(current, question: question) {
                if let alias = aliases.first(where: { $0.text == subject }) { match = .topic(alias.topic) }
                else if Self.web.contains(subject), case .topic = previousMatch { match = previousMatch }
            }
            guard let match else { return nil }
            switch match {
            case .overview:
                return """
                想做什么？我可以告诉你从哪里进、点哪个按钮。可以问我：
                • 怎么添加训练计划或套用官方模板？
                • 怎么拍照记餐或设置常用餐？
                • 怎么按用户名找搭子？
                • 怎么连 Apple 健康或开启通知？
                • 怎么添加小组件或接入自己的 Agent？
                想跟着屏幕上的高亮按钮操作，打开「设置 → 关于与更新 → 重新查看使用引导」。
                """
            case .topic(let topic):
                let wantsWeb = Self.web.contains(where: current.contains) ||
                    (!matchIsExplicit(current) && prior.map { prior in Self.web.contains(where: prior.contains) } == true)
                let webSteps = wantsWeb ? topic.web : nil
                let surface = webSteps == nil ? "iPhone App" : "网页版"
                let steps = (webSteps ?? topic.ios).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                return "\(topic.title) · \(surface)\n\n\(steps)"
            case .unknown:
                return "我暂时没有这个功能的操作步骤。你可以告诉我想完成什么，比如添加计划、拍照记餐或找搭子，我会给你对应的入口。"
            }
        }

        private func matchExplicit(_ text: String) -> Match? {
            if overview.contains(text) { return .overview }
            guard matchIsExplicit(text) else { return nil }
            if let topic = findTopic(in: text) { return .topic(topic) }
            return Self.product.contains(where: text.contains) ? .unknown : nil
        }

        private func matchIsExplicit(_ text: String) -> Bool {
            Self.routePhrases.contains(where: text.contains) || Self.shortRouteQuestions.contains(where: text.hasSuffix) ||
                (Self.questions.contains(where: text.contains) &&
                (Self.interfaceActions.contains(where: text.contains) || Self.product.contains(where: text.contains)))
        }

        private func findTopic(in text: String) -> Catalogue.Topic? {
            let search = text.replacingOccurrences(of: "训练搭子里", with: "").replacingOccurrences(of: "spotter里", with: "")
            return aliases.first { search.contains($0.text) }?.topic
        }

        private func followUpSubject(_ normalized: String, question: String) -> String? {
            guard normalized.count <= 28 else { return nil }
            let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = Self.followUps.first(where: normalized.hasPrefix)
            guard prefix != nil || normalized.hasSuffix("呢") || text.hasSuffix("？") || text.hasSuffix("?") else { return nil }
            let subject = normalized.dropFirst(prefix?.count ?? 0)
            return String(subject.hasSuffix("呢") ? subject.dropLast() : subject)
        }

        private static func normalize(_ text: String) -> String {
            let characters = text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars
            return String(String.UnicodeScalarView(characters.filter { CharacterSet.alphanumerics.contains($0) }))
        }
    }

    private static let index: Index? = {
        guard let url = Bundle.main.url(forResource: "product-help", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalogue = try? JSONDecoder().decode(Catalogue.self, from: data) else { return nil }
        return Index(catalogue)
    }()

    static func reply(to question: String, previousQuestion: String? = nil) -> String? {
        index?.reply(to: question, previousQuestion: previousQuestion)
    }
}

/// 判断一句话是不是在要一份训练计划。规则和例句与网页的 `asksForTrainingPlan`（features/ai-coach/chat-intent.ts）相同，两边一起改。
enum NativeCoachPlanRequest {
    private static let lead = #"^(?:教练[：:\s]*)?(?:请(?:问|你)?\s*)?(?:(?:你\s*)?(?:能不能|能否|可不可以|可以|能|麻烦你?)\s*)?(?:(?:帮我|给我|替我|为我|帮忙|重新|再|另外)\s*)*"#
    private static let action = #"^(?:生成|制定|制订|定制|创建|设计|拟定|拟|编排|规划|安排|排|做|写|出|配)\s*"#
    private static let desire = #"^我(?:想让你|想请你|想要|想|要|需要|希望你|希望)\s*"#
    private static let reordered = #"^把(.+?)(?:安排|编排|规划|排)(?:一下|出来|好)(?:吧|吗|嘛)?$"#
    private static let requestedNoun = #"^(?:一?[个份套]|[上下本]周的?)"#
    private static let plan = #"(?:计划|方案|安排|日程|训练表)"#
    private static let training = #"(?:训练|健身|锻炼|运动|增肌|力量|举铁|有氧|跑步|体能|塑形|减脂|上肢|下肢|上半身|下半身|全身|臀腿|核心|分化|每周[一二两三四五六七1-7]\s*练)"#
    private static let genericPlan = #"^(?:(?:一|这)?[个份套]|一下|(?:一|两|二|三|四|五|六|七|\d+)周的?|新的?)*\s*计划\s*(?:吧|嘛|吗|一下)?$"#
    private static let otherPlan = #"(?:饮食|食谱|餐单|餐食|吃饭|膳食|营养|旅行|旅游|学习|复习|备考|理财|预算|排班|工作计划)"#
    private static let discussion = #"^(?:不|别|先不|暂不|暂时不|无需|了|知道|看|问|分享|把|分析|讨论|解释|评估|评价|点评|改|优化|调整|比较|学习|说明|怎么|如何|怎样)|(?:是什么|什么意思|怎么样|有什么区别|需要注意什么|要注意什么|有什么建议)|(?:计划|方案)的?(?:分析|评价|建议|解释|模板|指南|原理)"#
    private static let session = #"^(?:我)?(?:想|要|打算)?\s*(?:今天|今日|今晚|明天|后天)\s*(?:我)?(?:想|要|打算)?\s*(?:在家|在健身房|做)?\s*练\s*(?:上半身|下半身|上肢|下肢|全身|胸|背|肩|腿|臀|核心)(?:[\d\s分钟。]*|怎么安排)$"#
    private static let englishLead = #"^(?:please\s+)?(?:(?:can|could|would|will)\s+you\s+)?(?:please\s+)?(?:help\s+me\s+)?"#
    private static let englishDesire = #"^(?:i (?:want|need|would like|am looking for)|i'd like)\s+"#
    private static let englishAction = #"^(?:make|create|build|design|draft|generate|write|prepare|put together|come up with|plan|arrange|schedule)\b\s*"#
    private static let englishTrainingPlan = #"\b(?:workout|training|gym|lifting|weightlifting|strength|exercise|fitness|running|cardio|conditioning)\s+(?:(?:training|workout)\s+)?(?:plan|program(?:me)?|routine|schedule|split)\b"#
    private static let englishTraining = #"\b(?:workouts?|training|exercises?|fitness|lifting|running|cardio)\b"#
    private static let englishDiscussion = #"^(?:no|not|without|how|what|why|whether|know|learn|understand|review|critique|evaluate|revise|change|adjust|improve|explain)\b|^(?:me\s+)?(?:an?|the)\s+(?:review|critique|analysis|summary|explanation|evaluation|guide|comparison)\b"#

    static func matches(_ message: String) -> Bool {
        message.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "[’‘]", with: "'", options: .regularExpression)
            .split(whereSeparator: { "，,。.!！？?；;\n".contains($0) }).contains { part in
                let clause = part.trimmingCharacters(in: .whitespaces)
                return asksInChinese(clause) || asksInEnglish(clause)
            }
    }

    /// 排计划途中报的餐食照常记录。比服务器的 `asksToLogMeal`、`reportsEatenMeal` 窄，「晚饭吃完再练」仍算在回答计划。
    static func reportsMeal(_ message: String, answeringPlan: Bool) -> Bool {
        let note = message.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !has(note, #"[?]|吗[。!]*$|如果|假设|比如|例如|怎么|如何|还没|已经记|(?:不用|不要|不想|先不|暂不|别)(?:再|帮我)?记|(?:打算|准备|计划|考虑|想)要?[吃喝]"#) else { return false }
        if has(note, "饮食|餐食|[早午晚][餐饭]|加餐|[吃喝][了的]"),
           has(note, #"(?:^|[,，。;!\n]\s*|帮我|替我|给我|请|麻烦你?)\s*(?:补记|记(?:录|下|上|入|进|到|一下|餐|(?:今天|昨天|刚才)?的?(?:饮食|[早午晚][餐饭]|加餐)))"#) { return true }
        // 「吃了晚饭再去健身房」「吃了饭才有时间」没说吃的是什么，是在回答什么时候练。
        return answeringPlan
            && !has(note, #"[练天周]|健身房|[吃喝]了(?:个|顿|点)?(?:[早中午晚]?饭|[早午晚]餐)(?![团盒肉奶饼包剩]|\s*[和加跟配与、:]|[,\s]*\p{Han}{0,8}?[一二两三四五六七八九十半\d]+\s*(?:个(?!半?小时|动作|月|星期|礼拜|人|哑铃|壶铃)|碗|杯|盘|份(?!计划|方案)|片|根|块|只(?!哑铃|壶铃)|笼|屉))"#)
            && has(note, #"^(?:我|自己|刚才|刚刚|刚|今天|昨天|早上|中午|下午|晚上|[早午晚][餐饭]|加餐|[的,\s])*[吃喝]了"#)
    }

    /// 说了几周或下周时放宽草稿的日期范围。「周一周三周五」和「每两周」不算几周。
    static func draftDays(in message: String, earlier: Int?) -> Int? {
        if has(message, #"(?<![周期拜每])[2-4二两三四]\s*(?:周|个星期)"#) { return 28 }
        return earlier ?? (has(message, "下周|下个?星期") ? 14 : nil)
    }

    private static func asksInChinese(_ clause: String) -> Bool {
        let request = drop(clause, lead)
        if has(request, session) { return true }
        let wants = has(request, desire)
        let statement = wants ? drop(drop(request, desire), lead) : request
        let verb = first(statement, action)
        let moved = has(statement, reordered)
        guard verb != nil || wants || moved || request != clause && has(request, requestedNoun) else { return false }
        // 「把下周的训练排一下」：要排的内容在「把」和动词之间。
        let subject = moved ? statement.replacingOccurrences(of: reordered, with: "$1", options: .regularExpression)
            : String(statement.dropFirst(verb?.count ?? 0))
        if has(subject, otherPlan) || has(subject, discussion) { return false }
        if has(subject, genericPlan) { return true }
        guard has(subject, training) else { return false }
        return moved || has(subject, plan)
            || ["编排", "规划", "安排", "排"].contains(verb?.trimmingCharacters(in: .whitespaces) ?? "")
    }

    private static func asksInEnglish(_ clause: String) -> Bool {
        let request = drop(clause, englishLead)
        let wants = has(request, englishDesire)
        let statement = wants ? drop(drop(drop(request, englishDesire), "^(?:you\\s+)?to\\s+"), englishLead) : request
        let verb = first(statement, englishAction)
        guard verb != nil || wants else { return false }
        let subject = String(statement.dropFirst(verb?.count ?? 0))
        if has(subject, englishDiscussion) { return false }
        return has(subject, englishTrainingPlan)
            || ["plan", "arrange", "schedule"].contains(verb?.trimmingCharacters(in: .whitespaces) ?? "") && has(subject, englishTraining)
    }

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    private static func first(_ text: String, _ pattern: String) -> String? {
        text.range(of: pattern, options: .regularExpression).map { String(text[$0]) }
    }

    private static func drop(_ text: String, _ pattern: String) -> String {
        guard let match = text.range(of: pattern, options: .regularExpression) else { return text }
        return text.replacingCharacters(in: match, with: "")
    }
}

/// 教练里「喝了一杯蛋白粉」按仓库配方直接记。同一句还报了别的吃的，才交给整餐估算。
enum NativeCoachDrinkRequest {
    static func matches(_ message: String, mealLogging: Bool) -> Bool {
        let command = message.precomposedStringWithCompatibilityMapping
        // 认不出是整餐的句子仍按这一杯记，不然服务器不记，这一杯也丢了。
        if mealLogging, has(command, otherFood + "|" + foodAfter),
           has(command, reported) || NativeCoachPlanRequest.reportsMeal(command, answeringPlan: false) { return false }
        let noLogging = "[？?]|要不要|是否|怎么|如何|在哪|几杯|多少|可以吗|好吗|吗[。！!]?$|不想喝|没喝|不喝|别记|不要记|不用记|已经记|喝过了吗|仓库|入库"
        return !has(command, noLogging) && has(command, "喝(?:了|完了)|饮用(?:了)?|记(?:录|一下|入)?|帮我加") &&
            has(command, "(?i)蛋白粉|乳清|\\bwhey\\b")
    }

    /// 对这一杯的补充只会是日期、份量、粉或牛奶种类。其他话不拼进去。
    static func addsDetail(_ message: String) -> Bool {
        let note = message.precomposedStringWithCompatibilityMapping
        // 「上周五」「昨晚」「三天前」「昨天练完喝的」：整句只回答了哪天喝的。
        if has(note, answeredDay) { return true }
        let otherTopic = "[?]|什么|怎么|如何|多少|吗[。!]?$|练|吃|体重|计划|帮我(?!记)"
        let detail = "(?i)\\d|奶|水|粉|脂|杯|勺|克|毫升|今天|今日|昨天|昨日|前天|\\b(?:milk|water|whey)\\b"
        return note.utf16.count <= 60 && !has(note, otherTopic) && has(note, detail)
    }

    private static let count = "[一二两三四五六七八九十半几\\d.]+\\s*"
    /// 「吃了晚饭，喝了一杯蛋白粉」里的饭只说明时间。「吃了早饭，两个包子」写了吃的什么。
    private static let mealAsTime = "[早午中晚]?(?:餐|饭(?![团盒包]))(?!\\s*[和跟配、:]|[,\\s]*\\p{Han}{0,3}?" + count + "(?:个(?!半?小时|动作)|碗|盘|份|片|根|块|只|笼))"
    /// 「吃了一勺蛋白粉」仍按仓库配方记。「记录午餐：鸡胸肉沙拉和一杯蛋白粉」是餐次后面先写了别的。
    private static let otherFood = "(?i)(?<![没不好])吃(?:了|的|过)\\s*(?!" + mealAsTime
        + "|饱|完|点?东西|(?:" + count + "[颗粒片]\\s*)?(?:药|维生素)|[^,。;、和跟加喝]{0,16}(?:蛋白粉|乳清|whey))[^\\s,。;]"
        + "|(?:餐|饭|夜宵|宵夜)(?:是|有|:)\\s*(?:喝(?:了|完了)?\\s*)?(?![^,。;、和跟加喝]{0,16}(?:蛋白粉|乳清|whey))[^\\s,。;喝]"
    /// 「喝了一杯蛋白粉和两个鸡蛋」：别的写在后面。
    private static let foodAfter = "(?:蛋白粉|乳清|whey)\\s*(?:和|跟|加|、|,|还有|以及|外加)+\\s*(?:还?吃了)?" + count
        + "(?:个(?!半?小时)|根|片|碗|块|只|颗|盘|串|条)"
    private static let number = "(?:\\d+|[一二两三四五六七八九十]+)\\s*"
    private static let time = "大?前[天晚]|昨[天晚夜日]|今[天早晚日]|" + number + "天前|上?个?(?:周|星期|礼拜)[一二三四五六日天]"
        + "|\\d{4}[-年]\\d{1,2}[-月]\\d{1,2}[日号]?|" + number + "月\\s*" + number + "[日号]?|" + number + "号"
        + "|现在|早上|上午|中午|下午|晚上|夜里|[早午晚][餐饭]|加餐"
    /// 和服务器的 `reportsEatenMeal` 一样，只认以时间或餐次开头的「吃了」「喝了」。
    private static let reported = "^(?:我|自己|刚|才|已经|只|又|的|[,\\s]|" + time + ")*(?:[吃喝]完?了|(?<=[早午晚][餐饭]|加餐)\\s*(?:是|:))"
    private static let answeredDay = "^(?:就?是|应该是|大概)?\\s*(?:(?:上|这|本)?个?(?:周|星期|礼拜)[一二三四五六日天]|大?前[天晚]|[昨今][天日晚早夜]|"
        + number + "天前|" + number + "月\\s*" + number + "[号日]?|" + number + "[号日])\\s*的?(?:早上|早晨|上午|中午|下午|傍晚|晚上|睡前)?"
        + "(?:训?练[完后前]|运动[完后前])?喝?[的吧了呀啊]*[。.!\\s]*$"

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
}
