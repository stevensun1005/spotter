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
            /// 去掉空白和标点，追问时整句比较。
            let plain: String
            /// 动词统一后的写法，见 `canonical`。
            let text: String
            let label: String
            /// 纯英文的别名按整词找，「use」不会从「muse」里找出来。
            let word: NSRegularExpression?
            let topic: Catalogue.Topic
        }

        private enum Match { case overview, topic(Catalogue.Topic), unknown }

        private let aliases: [Alias]
        private let overview: Set<String>
        private static let followUps = ["那", "还有", "以及", "接着", "另外", "and", "whatabout"]
        private static let web = ["网页版", "网页端", "网页上", "网站上", "浏览器", "cloudflare"]

        init(_ catalogue: Catalogue) {
            overview = Set(catalogue.overviewAliases.map(Self.plain))
            aliases = catalogue.topics.flatMap { topic in
                (topic.aliases + [topic.title]).map { alias in
                    let text = Question.normalize(alias)
                    let words = text.split { $0 == " " || $0 == "-" }.joined(separator: "[ -]+")
                    let word = text.range(of: #"^[a-z\d][a-z\d -]*[a-z\d]$"#, options: .regularExpression) == nil ? nil
                        : try? NSRegularExpression(pattern: "(?<![a-z\\d])\(words)(?![a-z\\d])")
                    return Alias(plain: Self.plain(alias), text: Question.canonical(text), label: Question.compact(text), word: word, topic: topic)
                }
            }.filter { !$0.text.isEmpty }.sorted { $0.text.count > $1.text.count }
        }

        func reply(to question: String, previousQuestion: String? = nil) -> String? {
            let current = Self.plain(question)
            guard !current.isEmpty, current.count <= 1000, !Question.asksForWork(question) else { return nil }
            var match = matchExplicit(question)
            if match == nil, let prior = previousQuestion,
               let previousMatch = matchExplicit(prior) ?? findTopic(in: prior).map(Match.topic),
               let subject = followUpSubject(current, question: question) {
                if let alias = aliases.first(where: { $0.plain == subject }) { match = .topic(alias.topic) }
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
                let prior = previousQuestion.map(Self.plain)
                let wantsWeb = Self.web.contains(where: current.contains) ||
                    (!Question.looksForScreen(question) && prior.map { prior in Self.web.contains(where: prior.contains) } == true)
                let webSteps = wantsWeb ? topic.web : nil
                let surface = webSteps == nil ? "iPhone App" : "网页版"
                let steps = (webSteps ?? topic.ios).enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
                return "\(topic.title) · \(surface)\n\n\(steps)"
            case .unknown:
                return "我暂时没有这个功能的操作步骤。你可以告诉我想完成什么，比如添加计划、拍照记餐或找搭子，我会给你对应的入口。"
            }
        }

        private func matchExplicit(_ question: String) -> Match? {
            if overview.contains(Self.plain(question)) || Question.asksForOverview(question) { return .overview }
            guard Question.looksForScreen(question) else { return nil }
            if let topic = findTopic(in: question) { return .topic(topic) }
            return Question.namesApp(question) ? .unknown : nil
        }

        private func findTopic(in question: String) -> Catalogue.Topic? {
            let subject = Question.subject(question)
            let text = Question.searchText(subject), typed = Question.compact(subject)
            let matches = aliases.filter { alias in
                if let word = alias.word { return Question.has(subject, word) }
                return text.contains(alias.text)
            }
            // 「加动作」和「新建动作」统一后一样长，按原话里的说法选。
            return (matches.first { $0.text.count == matches[0].text.count && typed.contains($0.label) } ?? matches.first)?.topic
        }

        private func followUpSubject(_ normalized: String, question: String) -> String? {
            guard normalized.count <= 28 else { return nil }
            let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = Self.followUps.first(where: normalized.hasPrefix)
            guard prefix != nil || normalized.hasSuffix("呢") || text.hasSuffix("？") || text.hasSuffix("?") else { return nil }
            let subject = normalized.dropFirst(prefix?.count ?? 0)
            return String(subject.hasSuffix("呢") ? subject.dropLast() : subject)
        }

        private static func plain(_ text: String) -> String {
            let characters = text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars
            return String(String.UnicodeScalarView(characters.filter { CharacterSet.alphanumerics.contains($0) }))
        }
    }

    /// 判断一句话是在找页面和按钮，还是在问训练、饮食和身体。规则和例句与网页的 `productHelpReply`（features/ai-coach/product-help.ts）相同，两边一起改。
    private enum Question {
        /// 对页面或记录做的事。「改善」「看待」「开始」「加重」说的是训练本身。
        private static let interfaceVerb = "打开(?!胸|髋|肩|背)|找|看(?!待|出|法|作|成|起来)|查|改(?!善|进|变)|修改|更改|更换|编辑|换|设|开(?!始|胸|肩|髋|背)|关(?!节|注)|进(?!步)|点|新建|创建|建(?!议)|添加|加(?!重|强|速|量|大|进)|"
            + "删|注销|移除|记(?!住)|补(?:记|录|打卡|昨天)|补(?=[啊呀呢吗]?\\s*(?:[?!.,，;]|$))|写(?!出|[^,，。;?!]{0,8}计划)|填(?!满|补)|标(?!准)|替换|搜索|置顶|更新|反馈|联系(?!紧)|输入|收藏|排序|调整动作|(?:开始|结束|暂停|继续)(?:今天的?|自由)?训练|导|倒入|粘贴|下载|上传|拍|扫|管理|操作|切换|绑|解绑|解除|连(?!续)|断开|登录|退出|保存|存|复制|分享|约(?!束)|邀请|接收|通过|举报|拉黑|隐藏|撤销|取消|恢复|备份|授权|同步|顺延|移动|请假|打卡|用(?=ai|模板)|买(?=会员)|重新(?=看|打开|显示|登录|连|绑|导|授权|设|下载)|有(?!低|高|改善|问题|不|毛病|错|差|进步|缺|漏|待|改进|可以|需要|点|些|没|疼|痛|伤|感觉|卖)"
        /// 「训练计划在哪」「在哪里改昵称」是找入口。「区别在哪」「哪里不合理」「练哪里」不是。
        private static let location = regex("(?<!(?:(?<!好友的)区别|不同|差别|差异|问题|原因|毛病|优势|好处|坏处|意义|关键|重点|(?<!偏)好|错|差|(?<![打享])卡|(?<![导退])出|(?<!教)练(?=哪)|(?<![教训])练|吃|住|痛|疼|酸|伤|弱|强|到)出?在?)哪(?:里|儿)?(?![个一种些天组])"
            + "\\s*(?:可以|才能|能够|能)?\\s*(?:(?:\(interfaceVerb))|[啊呀呢吗嘛]?\\s*(?:[?!.,，;]|$))"
            + "|使用引导|新手引导|怎么点|哪[个一]页|点哪个|哪个按钮|(?:入口|教程|路径)(?:在|是|呢|[?.!]|$)|搭子和好友有什么区别"
            + "|\(word("where|which button|walk me through|step by step"))")
        /// 「怎么样」是在问看法。
        private static let how = regex("怎么(?!样|办|回事)|如何|怎样(?!\\s*(?:[?!.]|$))|教我|\(word("how|show me how"))")
        private static let howToOperate = regex("(?:怎么(?!样|办|回事)|如何|怎样|教我)\\s*(?:才能|可以|能)?\\s*(?:把[^,，?。]{1,14}?)?(?:\(interfaceVerb))")
        /// 句子里提到了 App 里的东西，但问的是训练建议。
        private static let advice = regex("坚持|该怎么|新手|零基础|小白|没基础|初学|多久|几[次组天]|多少|合理|科学|正确|标准|有效|比较好|最好|更(?![换改新])|姿势|发力|高低|准[?。]*$|疼|痛|受伤|不适|没有[^,，。;?!]{0,6}(?:器械|器材|杠铃|哑铃|时间|力气|感觉|效果|基础)|区别|原因")
        /// 「划船机怎么用」问的是器械。
        private static let gymMachine = regex("(?:器械|划船机|椭圆机|跑步机|动感单车|史密斯|龙门架|蝴蝶机|哑铃|杠铃|壶铃|弹力带)[^,，?。]{0,4}(?:怎么|如何|怎样)(?:使)?用|(?:怎么|如何|怎样)(?:使)?用[^,，?。]{0,6}(?:器械|划船机|椭圆机|跑步机|动感单车|史密斯|龙门架|蝴蝶机|哑铃|杠铃|壶铃|弹力带)")
        /// 「膝盖不舒服，计划怎么改」「把训练改成四分化」问的是练什么。「计划怎么改日期」和单独一句「怎么改计划」是问步骤。
        private static let reshape = regex("(?:计划|训练|饮食|动作)[^,，。;?!]{0,4}(?:怎么|如何|怎样)(?:才能|可以|能)?(?:调整|改|换)|(?:怎么|如何|怎样)(?:才能|可以|能)?(?:把[^,，。;?!]{0,6}(?:计划|训练|饮食|动作)[^,，。;?!]{0,4}(?:调整|改|换)|(?:调整|改|换)[^,，。;?!]{0,6}(?:计划|训练|饮食|动作))")
        private static let appChange = regex("日期|时间|哪天|名字|名称|标题|昵称|头像|顺序|模板|删|顺延|移动|挪|改到|换到|改期|休息日|共享|备注|目标|记录|[记写填排输选]错")
        private static let otherShape = regex("(?:改|换)(?:成|为)")
        private static let plainWords = regex("计划|训练|饮食|动作|(?:今天|明天|昨天|本周|这周|下周)的?|我的?|自己|想|要|请问|请|麻烦|这个|那个|这份|一下|已经|保存|排好|的|了|呢|啊|呀|吗|[\\s,，。;?!.]")
        private static let appName = regex("训练搭子|这个\\s*(?:软件|应用|app)|应用里|软件里|app\\s*[里内上]|网页版|苹果手表版|\(word("spotter|(?:this|the) app|in app|the website"))")
        private static let action = regex("使用|打开|补记|补录|补打卡|屏幕常亮|锁屏|字体|字号|手表上开练|进入|切换|找到|查看|查询|添加|导入|导出|连接|绑定|同步|授权|设置|修改|更改|更换|分享|关闭|开启|删除|提醒|记录|记餐|记下|记(?:早餐|午餐|晚餐|饮食|体重|饭|水|训练)|取消|停用|管理|发给|编辑|新增|保存|退出|注销账号|手动填写营养目标|打卡|打气|拍照|查找|找(?:动作|搭子|好友|计划|入口)|看(?!待|出|法|作|成|起来)|加(?:好友|搭子|计划|食物|器械|备注)|(?:开|关)(?:通知|推送)|(?:改|换)(?:昵称|头像|名字|用户名|tag|日期|训练日期|备注)|复制\\s*(?:提示词|prompt|连接令牌)|改(?:个人)?模板|上传(?:动作\\s*)?gif|移除(?:动作\\s*gif|演示动图|备注)|(?:好友|搭子)备注|开始计时|动作倒计时|拉黑|举报|(?:a1|计划b|组合|超级组).{0,10}轮换|轮换.{0,4}(?:a1|组合|超级组)|撤销|碳循环.{0,4}设置"
            + "|动作齿轮|动作排序|替换动作|调整(?:组间|某个动作)休息|\(word("use|open|find|see|view|check|add|import|export|connect|link|sync|allow|change|edit|share|enable|disable|delete|log|record|save"))")
        private static let shortNavigation = regex("(?:怎么|如何|怎样)(?:找|点|加|删|改|设|开|关|用|进|记|看|弄)[啊呀吗呢]?[。.!?]*$")
        private static let coaching = regex("(?:如何|怎样|怎么)(?:给自己|为自己|科学地|合理地)?(?:安排|编排|制定|训练|练|增肌|增加|降低|减少|控制|减脂|减肥|改善|提高|选择|计算|评估)|\(word("how (?:to |(?:can|do|should) (?:i|we) )?(?:train|build muscle|lose weight|improve|calculate)"))")
        private static let overview = regex("^(?:(?:这个)?(?:app|应用|软件|训练搭子|spotter))?(?:怎么用|怎么使用|如何使用|怎样使用)(?:这个(?:app|应用|软件)|训练搭子|spotter)?$")
        private static let capabilities = regex("(?:有什么|有哪些|包含哪些|可以做什么|能做什么|支持什么)(?:功能)?|\(word("what (?:can|does) (?:this|the) app (?:do|support)"))")
        private static let productNamePrefix = regex("(?:训练搭子|spotter)(?=\\s*(?:网(?:页|站)|软件|应用|里面|里|[中内上]|的|app))")
        private static let directAction = regex("^(?:再|就|先|顺便|也|然后|并|还要)?\\s*(?:(?:帮|替|给)我|麻烦(?:你)?|请(?:你)?|我(?:要|想让你)|直接|please(?![a-z])|(?:can|could) you(?![a-z]))\\s*(?:直接\\s*)?(?:把|改|换|调整|安排|看看|看一下|分析|加|添加|补记|记|写入|保存|删|导入|修改|更改|生成|(?:create|record|log|save|add|delete|import)(?![a-z]))")
        private static let clauseBreak = regex("[。;!?，,\\n]+|(?=顺便|也帮我|并帮我|再帮我|然后帮我)")
        private static let extraWords = regex("(?:今天|明天|昨天|每天|每日|这周|下周|本周)的?|这个|那个|这份|这条|自己的|我的|一下|一个|一份|一条|掉")
        /// 「把计划删了」「计划怎么删」「计划在哪删」都是「删计划」。
        private static let objectFirst = regex("把([^,，。;?!]{1,14}?)(删|加|改|换|导出|导入|复制|分享|取消|打开|关闭|关|移动|顺延|解绑|绑定|存|保存|隐藏|恢复|备份)")
        private static let subjectFirst = regex("([^,，。;?!]{1,12}?)(?:怎么|如何|怎样|[在从]?哪(?:里|儿)?)(?:可以|能)?(替换|切换|解除|退出|置顶|收藏|搜索|扫描|删|加|改|看|查|换|导出|导入|复制|分享|取消|打开|关闭|关|开|记|写|填|移动|顺延|解绑|绑定|连接|连|存|保存|设置|调整|隐藏|恢复|备份)")

        static func looksForScreen(_ message: String) -> Bool {
            let question = normalize(message)
            guard navigates(question) else { return false }
            if namesApp(question) { return true }
            return !has(question, gymMachine) && (has(question, location)
                || !has(question, coaching) && !has(question, advice) && !reshapesTraining(question))
        }

        private static func reshapesTraining(_ question: String) -> Bool {
            has(question, reshape) && !has(question, appChange)
                && (has(question, otherShape) || replace(replace(question, reshape, with: ""), plainWords, with: "").count > 1)
        }

        /// 有一句是在让教练做事或报告吃了什么，就整句交给教练。
        static func asksForWork(_ message: String) -> Bool {
            let question = normalize(message)
            return replace(question, clauseBreak, with: "\n").split(separator: "\n").contains { part in
                let clause = part.trimmingCharacters(in: .whitespaces)
                return NativeCoachPlanRequest.matches(clause) || NativeCoachPlanRequest.reportsMeal(clause, answeringPlan: true)
                    || !navigates(clause) && has(clause, directAction)
            }
        }

        static func asksForOverview(_ message: String) -> Bool {
            let question = normalize(message)
            return has(compact(question).trimmingCharacters(in: CharacterSet(charactersIn: "?!.。")), overview)
                || namesApp(question) && has(question, capabilities)
        }

        static func namesApp(_ message: String) -> Bool { has(normalize(message), appName) }

        /// 「训练搭子里的计划在哪」去掉开头的 App 名，不当成在问搭子。
        static func subject(_ message: String) -> String { replace(normalize(message), productNamePrefix, with: "") }

        static func searchText(_ subject: String) -> String {
            let text = canonical(subject), short = replace(text, extraWords, with: "")
            return [text, short, replace(short, objectFirst, with: "$2$1"), replace(short, subjectFirst, with: "$2$1")].joined(separator: "\n")
        }

        /// 同一步骤的不同说法统一成一个动词。「删掉今天的训练计划」找得到「删除训练计划」。
        static func canonical(_ text: String) -> String {
            [("删除|删掉|移除|去掉", "删"), ("添加|新增|新建|创建|建立", "加"), ("修改|更改|编辑|更换", "改"),
             ("查看|查询", "看"), ("(?<!训练|饮食|体重|打卡|身体|运动)记录(?=[^,，。;?!在怎如哪])", "记")].reduce(compact(text)) {
                $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression)
            }
        }

        static func normalize(_ text: String) -> String {
            text.precomposedStringWithCompatibilityMapping.lowercased()
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        static func compact(_ text: String) -> String { text.filter { !$0.isWhitespace } }

        static func has(_ text: String, _ pattern: NSRegularExpression) -> Bool {
            pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }

        private static func navigates(_ part: String) -> Bool {
            has(part, location) || has(part, shortNavigation) || has(part, how) && has(part, action) || has(part, howToOperate)
        }

        private static func replace(_ text: String, _ pattern: NSRegularExpression, with template: String) -> String {
            pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
        }

        /// ICU 的 `\b` 把汉字也算成单词，英文紧挨着中文时会漏掉，所以自己写边界。
        private static func word(_ alternatives: String) -> String { "(?<![a-z\\d])(?:\(alternatives))(?![a-z\\d])" }

        private static func regex(_ pattern: String) -> NSRegularExpression {
            try! NSRegularExpression(pattern: pattern)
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
    private static let training = #"(?:训练|健身|锻炼|运动|增肌|力量|举铁|有氧|跑步|体能|塑形|减脂|上肢|下肢|上半身|下半身|全身|臀腿|核心|分化|推拉腿|三大项|卧推|深蹲|硬拉|引体|减肥|减重|瘦身|燃脂|胸肌|腹肌|练(?:胸|背|肩|腿|臀|腹|手臂)|在家练|[每一]周[一二两三四五六七1-7]\s*练)"#
    private static let genericPlan = #"^(?:(?:一|这)?[个份套]|一下|(?:一|两|二|三|四|五|六|七|\d+)周的?|新的?)*\s*计划\s*(?:吧|嘛|吗|一下)?$"#
    private static let otherPlan = #"(?:饮食|食谱|餐单|餐食|吃饭|膳食|营养|旅行|旅游|学习|复习|备考|理财|预算|排班|工作计划)"#
    private static let discussion = #"^(?:不|别|先不|暂不|暂时不|无需|了|知道|看|问|分享|把|分析|讨论|解释|评估|评价|点评|改|优化|调整|比较|学习|说明|怎么|如何|怎样)|(?:是什么|什么意思|怎么样|有什么区别|需要注意什么|要注意什么|有什么建议)|(?:计划|方案)的?(?:分析|评价|建议|解释|模板|指南|原理)"#
    private static let session = #"^(?:我)?(?:想|要|打算)?\s*(?:今天|今日|今晚|明天|后天)\s*(?:我)?(?:想|要|打算)?\s*(?:在家|在健身房|做)?\s*练\s*(?:(?:和|跟|加|、)?(?:上半身|下半身|上肢|下肢|全身|胸|背|肩|腿|臀|核心|手臂|二头|三头))+(?:[\d\s分钟。]*|怎么安排)$"#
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
        if has(note, "饮食|餐食|[早午晚中][餐饭]|加餐|夜宵|宵夜|下午茶|[吃喝][了的]"),
           has(note, #"(?:^|[,，。;!\n]\s*|帮我|替我|给我|请|麻烦你?)\s*(?:补记|记(?:录|下|上|入|进|到|一下|餐|(?:今天|昨天|刚才)?的?(?:饮食|[早午晚中][餐饭]|加餐|夜宵|宵夜|下午茶)))"#) { return true }
        // 「吃了晚饭再去健身房」「吃了饭才有时间」没说吃的是什么，是在回答什么时候练。
        return answeringPlan
            && !has(note, #"[练周]|(?<![今昨前])天|健身房|[吃喝]了(?:什么|多少)|吃了[^,。]{0,4}药|[吃喝]了(?:个|顿|点)?(?:[早中午晚]?饭|[早午晚]餐)(?![团盒肉奶饼包剩]|\s*[和加跟配与、:]|[,\s]*\p{Han}{0,8}?[一二两三四五六七八九十半\d]+\s*(?:个(?!半?小时|动作|月|星期|礼拜|人|哑铃|壶铃)|碗|杯|盘|份(?!计划|方案)|片|根|块|只(?!哑铃|壶铃)|笼|屉))"#)
            && has(note, #"^(?:我|自己|刚才|刚刚|刚|今天|昨天|前天|今早|昨晚|早上|中午|下午|晚上|[早午晚中][餐饭]|加餐|夜宵|宵夜|下午茶|(?:在(?![^,。;吃喝]{0,7}(?:期|之前|以前|时候|那天|网上|视频|看|听))|[和跟](?![^,。;吃喝]{0,7}(?:以前|之前|往常|平时|一样|说|聊|吵|学))|去(?!年)|回到?(?=家|公司|学校|宿舍|酒店))[^,。;吃喝前]{1,7}(?=去|[吃喝]了)|[的,\s])*(?:[吃喝]了|(?<=[餐饭])(?:是|:)(?!\s*(?:在|不|最|必须|家里|[\d一二两三四五六七八九十]{1,3}\s*[点:])))"#)
    }

    /// 说了几周或下周时放宽草稿的日期范围。「周一周三周五」和「每两周」不算几周。
    static func draftDays(in message: String, earlier: Int?) -> Int? {
        if has(message, #"(?<![周期拜每])[2-9二两三四五六七八九十]\s*(?:周|个星期)|[1-9一两二三]\s*个月的?\p{Han}{0,6}(?:计划|方案|安排)"#) { return 28 }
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
        let noLogging = "[？?]|要不要|是否|(?<![没不])怎么|如何|在哪|几杯|多少|(?<!没[吃喝练做有]?)什么(?![都也])|没有?什么(?:用|效|作用|变化|区别|好处|帮助|意义)|为啥|(?<!没过?)多久|哪[个款种]|是不是|可以吗|好吗|吗[。！!]?$|不想喝|没喝|不喝|别记|不要记|不用记|已经记|喝过了吗|仓库|入库"
        // 说平时或这周喝了几次、撤销、改正、不记，或整罐用完了，都不是又喝了一杯。
        let habit = "(?:每[天次周晚]|天天|(?<![像比跟和同按照])平时|一直(?!到)|(?:(?<![^,。;\\s我])|(?<=很久|好久|很早|不过|但是))以前|经常|总是)(?!一样)[^,。;]{0,10}喝了|[这本]个?(?:周|星期|礼拜|月)(?![一二三四五六日天末])[^,。;]{0,8}喝了[^,。;]{0,2}[二两三四五六七八九十几\\d]+\\s*[次回杯]"
        let notADrink = "记[^,。;]{0,12}(?:不对|是错的|有误)|撤销|撤回|取消|删|去掉|查看|记(?:错|重复)|改成|改为|不(?:想|要|用|必)?(?:再)?记|会不会|能不能|该不该|有没有|喝完了?[^,。;]{0,4}[桶罐袋]"
            + "|(?:蛋白粉|乳清)\\s*(?:都|快|刚好|已经|又)*要?喝完了?[\\s,。;]*(?:要|该|得|需要|准备|想|去|再|帮我|给我)*(?:买|换|囤|下单|补货|推荐)"
        // 「最近每天喝了一杯，今天也喝了一杯」：后半句是这一次。
        let clauses = command.split(whereSeparator: { ",，。;；\n".contains($0) }).map(String.init).filter { has($0, "喝(?:了|完了)") }
        let anotherToday = clauses.count > 1 && clauses.contains { has($0, "[今昨][天日早晚]|前天|刚") && !has($0, habit) }
        return !has(command, noLogging) && !has(command, notADrink) && (anotherToday || !has(command, habit)) && has(command, "喝(?:了|完了)|饮用(?:了)?|记(?:录|一下|入)?|帮我加") &&
            has(command, "(?i)蛋白粉|乳清|\\bwhey\\b")
    }

    /// 只记了这一杯时，句子里还有没记上的体重或别的吃的。
    static func leavesOut(_ message: String) -> Bool {
        has(message.precomposedStringWithCompatibilityMapping, otherFood + "|" + foodAfter + "|体重[^,。;]{0,6}\\d")
    }

    /// 对这一杯的补充只会是日期、份量、粉或牛奶种类。其他话不拼进去。
    static func addsDetail(_ message: String) -> Bool {
        let note = message.precomposedStringWithCompatibilityMapping
        // 「上周五」「昨晚」「三天前」「昨天练完喝的」：整句只回答了哪天喝的。
        if has(note, answeredDay) { return true }
        let otherTopic = "[?]|什么|怎么|如何|多少|吗[。!]?$|练|吃|体重|计划|每(?:周|天|日|个?(?:星期|礼拜))|帮我(?!记)"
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
    private static let foodAfter = "(?:蛋白粉|乳清|whey)\\s*(?:" + count + "[杯勺份])?\\s*(?:和|跟|加|、|,|还有|以及|外加)+\\s*(?:还?吃了)?(?:" + count
        + "(?:个(?!半?小时)|根|片|碗|块|只|颗|盘|串|条)|(?:香蕉|鸡蛋|蛋(?!白粉)|燕麦(?!奶)|面包|吐司|包子|米饭|饭团|面条|水果|苹果|坚果|红薯|玉米|鸡胸|牛肉|沙拉|酸奶|三明治|贝果))"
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

/// 教练里记体重的话。规则和例句与网页的 `weightDialogue`（features/ai-coach/weight-dialogue.ts）相同，两边一起改。
/// 只多认两种写法：「记录体重 80.5」没写单位时按 kg 记，「80,5 kg」的逗号当小数点。
enum NativeCoachWeight {
    /// 问过体重、还在等回答。说过的日期留到下一句。
    struct Pending: Equatable {
        var date: String?
        var dayOffset: Int?
        var dateRequired = false
        /// 刚问过「多少公斤」，只回数字就按 kg。
        var assumeKg = false
    }
    enum Reply: Equatable {
        case pass(clearsPending: Bool)
        case ask(String, Pending)
        case cancel(String)
        case record(kg: Double, date: String?, dayOffset: Int?)
    }

    static let datesFromNowOn = "体重记录需要实际测量的日期。请告诉我今天或之前的日期和体重。"

    /// `today` 是「2026-12-24」这样的日期。给了才把「上周三」「24号」「12月24日」换成日历上的那一天。
    static func read(_ message: String, pending: Pending? = nil, today: String? = nil) -> Reply {
        var text = message.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        text = removing(decimalComma, from: text, template: "$1.$2")
        let subject = has(text, weightSubject)
        let explicit = subject && (has(text, chineseWrite) || has(text, englishWrite))
        let answering = pending != nil
        if answering && has(text, shortCancel) || (answering || subject) && has(text, cancelRequest) {
            return .cancel("已取消这次体重记录。")
        }
        let othersWeight = has(text, otherPerson)
        if (answering || subject) && othersWeight && has(text, writes) { return .cancel("这次只记录你本人的体重。") }
        if !answering && !explicit || has(text, methodQuestion) { return .pass(clearsPending: answering) }

        var context = pending ?? Pending()
        context.assumeKg = false
        // 「比昨天轻了」是在比较，不是说哪天称的。
        let measured = removing(comparison, from: text)
        let named = weighingDay(in: measured, today: today)
        let date = named ?? context
        if othersWeight { return .cancel("这次只记录你本人的体重。请在你自己的体重记录里填写确认过的数值。") }
        if has(text, advice) {
            return explicit ? .ask("请单独发你实测的体重和单位，再记录这次体重。", date) : .pass(clearsPending: answering)
        }

        if answering, !subject, has(String(text.prefix { !",。;!\n".contains($0) }), otherTopic) { return .pass(clearsPending: true) }

        let undated = today == nil ? measured : removing(namedDay, from: measured)
        let reply = removing(dayWords, from: removing(daysAgo, from: undated, firstOnly: true))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let amounts = matches(amountWithUnit, in: reply)
        let bareKg = !amounts.isEmpty ? nil
            : (pending?.assumeKg == true ? matches(bareAmount, in: reply).first?[1] : nil)
                ?? (explicit ? matches(writtenAmount, in: reply).first?[1] : nil)
        let uncertain = has(reply, uncertainty)
        // 问过体重，只答「上周三」「前天早上」时记住这一天，接着问数值。
        let datesAmount = named != nil && (named?.dateRequired == true && !amounts.isEmpty || has(measured, onlyDay))
        if !explicit, !subject, !datesAmount, !has(reply, startsWithAmount), !has(reply, weighed), !reply.isEmpty || named == nil {
            return .pass(clearsPending: answering)
        }
        if date.dateRequired {
            return .ask("这次是哪一天称的？请写明日期和体重，例如 2026-11-24 80.5 kg。", Pending(dateRequired: true))
        }
        if bareKg == nil && amounts.count != 1 || uncertain {
            if amounts.count > 1 || uncertain { return .ask("请选择一个确定的实测体重，并带上单位。", date) }
            var next = date
            next.assumeKg = true
            return .ask("你称了多少公斤？可以直接回 80.5，用磅或斤时请标出单位。", next)
        }
        let unit = amounts.first?[2] ?? "kg"
        let scale = ["磅", "lb", "lbs", "pound", "pounds"].contains(unit) ? 0.45359237 : ["斤", "市斤"].contains(unit) ? 0.5 : 1
        guard let value = Double(amounts.first?[1] ?? bareKg ?? ""), (10...700).contains(value * scale) else {
            return .ask("请核对数值和单位，体重需要在 10 到 700 kg 之间。", date)
        }
        return .record(kg: (value * scale * 100).rounded() / 100, date: date.date, dayOffset: date.dayOffset)
    }

    /// 先看说体重或写了数值的分句，再看只补充日期的分句。「昨晚吃了火锅，今早体重81kg」是今天称的。
    private static func weighingDay(in text: String, today: String?) -> Pending? {
        // 「72.4kg 昨天练了腿」：数值后面空格隔开的是另一句。
        let clauses = text.replacingOccurrences(of: #"(?<=[\d斤克磅gs])\s+(?=(?:大?前|昨|今)[天日晚早]|[上这本]?个?(?:周|星期|礼拜)[一二三四五六日天]|\d{1,2}\s*[月号日])"#, with: ",", options: .regularExpression)
            .split(whereSeparator: { ",。;!\n".contains($0) }).map(String.init)
        let own = clauses.filter { has($0, weightSubject) || has($0, amountWithUnit) }.compactMap { day(in: placingDays(in: $0, today: today)) }
        // 「周三称的」「24号 80.5」说的是这次称重，「周三要比赛」不一定，仍然问清楚。
        let days = own.isEmpty ? clauses.filter { !has($0, otherEvent) }.compactMap {
            day(in: has($0, weighing) || has($0, onlyDay) || has(removing(namedDay, from: $0).trimmingCharacters(in: .whitespaces), bareAmount) ? placingDays(in: $0, today: today) : $0)
        } : own
        guard let first = days.first else { return nil }
        return days.allSatisfy { $0 == first } ? first : Pending(dateRequired: true)
    }

    /// 句子里说的是哪一天。没提日期时返回 nil，说了但定不下来时要求写明。
    private static func day(in text: String) -> Pending? {
        let written = matches(writtenDate, in: text)
        if written.count == 1, let year = Int(written[0][1]), let month = Int(written[0][2]), let day = Int(written[0][3]),
           DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day).isValidDate {
            return Pending(date: String(format: "%04d-%02d-%02d", year, month, day))
        }
        if !written.isEmpty { return Pending(dateRequired: true) }
        if let ago = matches(daysAgo, in: text).first { return Pending(dayOffset: -min(number(ago[1]), 36_500)) }
        if has(text, today), has(text, yesterday) || has(text, dayBefore), !has(text, recordingToday) { return Pending(dateRequired: true) }
        if text.contains("大前天") { return Pending(dayOffset: -3) }
        if has(text, dayBefore) { return Pending(dayOffset: -2) }
        if has(text, yesterday) { return Pending(dayOffset: -1) }
        if has(text, today) { return Pending(dayOffset: 0) }
        return has(text, unclearDay) ? Pending(dateRequired: true) : nil
    }

    /// 把「上周三」「周三」「24号」「12月24日」换成日期，都按已经过去的算：「周三」是最近的周三，「上周三」在上一个自然周。
    private static func placingDays(in text: String, today: String?) -> String {
        let parts = (today ?? "").split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let today, parts.count == 3,
              let now = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return text }
        func written(_ date: Date?) -> String {
            let day = calendar.dateComponents([.year, .month, .day], from: date ?? now)
            return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
        }
        return matches(namedDay, in: text).reduce(text) { text, found in
            var date = ""
            if !found[2].isEmpty {
                // 年初说「12月31日」是刚过去的那天。
                let rest = String(format: "-%02d-%02d", number(found[2]), number(found[3]))
                let earlier = String(format: "%04d", parts[0] - 1) + rest
                let recent = earlier >= written(calendar.date(byAdding: .day, value: -90, to: now))
                date = found[1] == "去" || found[1].isEmpty && String(today.prefix(4)) + rest > today && recent ? earlier
                    : (Int(found[1]) == nil ? String(today.prefix(4)) : found[1]) + rest
            } else if !found[5].isEmpty {
                let place = Array("一二三四五六日").firstIndex(of: found[5] == "天" ? "日" : Character(found[5])) ?? 0
                let behind = (calendar.component(.weekday, from: now) + 5) % 7 - place
                let back = found[4] == "上" ? behind + 7 : found[4].isEmpty ? (behind + 7) % 7 : behind
                date = written(calendar.date(byAdding: .day, value: -back, to: now))
            } else {
                // 比今天晚的「30号」在上个月。
                let day = number(found[6] + found[7])
                let month = day <= parts[2] ? now : calendar.date(byAdding: .month, value: -1, to: now)
                date = String(written(month).prefix(8)) + String(format: "%02d", day)
            }
            guard let place = text.range(of: found[0]) else { return text }
            return text.replacingCharacters(in: place, with: " \(date) ")
        }
    }

    /// 3、三、十二、二十五、一百。
    private static func number(_ text: String) -> Int {
        if let value = Int(text) { return value }
        var total = 0
        var digit: Int?
        for character in text {
            if character == "百" || character == "十" {
                total += (digit ?? 1) * (character == "百" ? 100 : 10)
                digit = nil
            } else { digit = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9][character] }
        }
        return total + (digit ?? 0)
    }

    private static let person = "(?:女朋友|男朋友|老公|老婆|媳妇|伴侣|朋友|搭子|同事|客户|儿子|女儿|孩子|爸爸?|妈妈?|父亲|母亲)"
    private static let decimalComma = regex(#"(\d),(\d)(?!\d)"#)
    private static let weightSubject = regex(#"体重|晨重|\b(?:body[ -]?)?weight\b"#)
    private static let writes = regex(#"记|录入|登记|\b(?:log|record|save)\b"#)
    private static let chineseWrite = regex(#"(?:^|[,。;\n:]\s*)(?:(?:教练|请问|请|麻烦你?|能不能|可不可以|可以|能|想|要|我想|我要|我需要|帮我|给我|替我|为我|帮忙)\s*)*(?:记(?!得|着|住)|登记|录入|存(?:下|一下)|保存|补记|写(?:下|入)|加[入上]|体重打卡|晨重打卡)|(?:帮我|给我|替我|为我|请把|麻烦把)[^,。;\n]{0,60}(?:记(?!得|着|住)|登记|录入|保存|补记|写(?:下|入))"#)
    private static let englishWrite = regex(#"(?:^|[,.!;\n]\s*)(?:(?:please|can you|could you|would you|help me|i want you to|i need you to|i'd like you to)\s+)*(?:log|record|save|add|track)\b"#)
    private static let cancelRequest = regex(#"(?:不要|别|暂不|先不|不用|不必|不想再?)\s*(?:记|录|存|写入)|取消\s*(?:记录|记|录|保存|体重)|\b(?:don't|do not|stop|never)\s+(?:log|record|save|track)\b"#)
    private static let shortCancel = regex(#"^(?:取消|算了|先不用了?|不用了?|先这样|放弃|取消吧|不记了?|不录了?|cancel|never mind|nevermind)[\s。!.]*$"#)
    private static let otherPerson = regex("(?:他|她)的?(?:体重|晨重|称重)|" + person + "的?(?:体重|晨重|称重)|(?:^|[,。;:!\\s]|我)" + person + #"(?:[今昨][天日早晚])?(?:早上|晚上)?(?:是|称了?)?\s*\d+(?:\.\d+)?\s*(?:公斤|千克|kg|磅|lb|pound|市?斤|[。!]?$)|"# + "(?:帮|给|替|为)(?:他|她|我?" + person + #")\s*(?:记|录|登记|称)|\b(?:his|her|their|someone else's|(?:my )?(?:partner|wife|husband|friend|parent|child)'s)\s+(?:body )?weight\b|\b(?!(?:today|yesterday|morning)'s\b)[a-z][a-z'-]{1,30}'s (?:body )?weight\b|(?:帮|替)(?!我|自己|本人|忙)\p{L}{1,8}(?:记|录入|登记)\s*(?:体重|晨重)"#)
    private static let methodQuestion = regex(#"(?:怎么|如何|怎样|在哪[儿里]?)\s*(?:才能?)?\s*(?:记|录|存|看)|\b(?:how|where|why|whether)\b[^?。]*\b(?:log|record|track|save)\b|为什么[^?。]*(?:记录|记)体重"#)
    private static let advice = regex(#"目标|理想|想(?:减|降|瘦|增|达到)|(?:正常|合适|健康)吗|算不算|给(?:点|些)?.?建议|如何|怎么|多少才|该吃|吃多少|制定|减肥计划|体重建议|\b(?:target|goal|ideal|advice|recommend|should|healthy|bmi)\b"#)
    private static let uncertainty = regex(#"大概|大约|差不多|也许|可能是|不确定|以上|以下|左右|约\s*\d|\d+(?:\.\d+)?\s*(?:到|至|或者?|[~–—-])\s*\d|\b(?:roughly|approximately|about|around|maybe|or)\b"#)
    /// 「100kg卧推5次」「80公斤的人每天该吃多少」不是在回答体重。只看数值所在的分句。
    private static let otherTopic = regex(#"吗[?!]*$|多少|怎么|是不是|的人|卧推|深蹲|硬拉|推举|划船|弯举|飞鸟|下拉|引体|哑铃|杠铃|能(?:[推举拉蹲]|几[次个])|[推举拉蹲做练]几|几组|\d\s*[x×*]\s*\d|\d\s*(?:组|次|个|片|碗|杯|点(?!\d)|分钟|小时|公里|步|岁|cm|厘米|ml|毫升)"#)
    /// 整句只说了哪一天。
    private static let onlyDay = regex(#"^\s*(?:就?是)?\s*(?:\d{4}-\d{1,2}-\d{1,2}|大?前[天晚]|[昨今][天日晚早]|(?:\d{1,5}|[零一二两三四五六七八九十百]+)\s*天(?:以)?前|[上这本]?个?(?:周|星期|礼拜)[一二三四五六日天]|(?:\d{1,2}\s*月\s*)?\d{1,2}\s*[号日])\s*(?:早上|早晨|上午|中午|下午|晚上|睡前|空腹)*(?:称|测|量)?的?[\s。!]*$"#)
    /// 「昨天练了腿」「昨天没称」「明天开始减脂」说的是别的事。「昨天练完称的」「昨天没吃早饭称的」说的是这次称重。
    private static let otherEvent = regex(#"没(?:有)?[称测量]|^(?!.*(?:[称测]|量[了的]|[前后]\s*$)).*(?:没|(?:吃|喝|练|跑|睡|玩)(?![完前后])|休息|开始|减脂|聚餐|熬夜|出差)"#)
    /// 「今天补记昨天的体重」里的今天是记的日子。
    private static let recordingToday = regex(#"今[天日](?:来|再|才|想|要|请|帮我|给我)*(?:补|记|录)"#)
    /// 「早上空腹80.5」「刚称的80.5」里数值前面的话。
    private static let lead = "我|体重|晨重|应该是|是|的|现在|目前|早上|早晨|上午|中午|下午|晚上|睡前|起床后?|起来|上秤|(?:电子|体重)?秤|[早午晚]?饭[前后]|训?练[前后完]|空腹|刚刚|刚才|刚|秤上|显示|[称测量](?:了|的|出来|一下)*|[:,]"
    private static let startsWithAmount = regex("^(?:(?:" + lead + #"|大概|大约|约|可能是|i weigh|it's|(?:i'm|i am|it was)(?=\s*[\d.]+\s*(?:kg|kilo|lb|pound))|[~≈])\s*)*[+-]?(?:\d|\.\d)"#)
    private static let weighed = regex(#"^(?:我(?:现在|刚才|今早|刚)?)?\s*(?:称(?:了|出来是|重是)|测(?:了|出来是))\s*[+-]?\d"#)
    private static let amountWithUnit = regex(#"(?<![\d.+-])(?<!\d,)([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*(公斤|千克|kg|kgs|kilogram|kilograms|磅|lbs?|pounds?|市斤|斤)(?![a-z])"#)
    private static let bareAmount = regex("^(?:(?:" + lead + #")\s*)*([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*(?:空腹|吧|了)?[\s。!]*$"#)
    private static let writtenAmount = regex(#"^(?:(?:帮我|我要|我想|请)\s*)*(?:记录|记下|记一下|记)\s*(?:我(?:的)?\s*)?的?\s*体重\s*(?:是|为|[:=])?\s*(\d+(?:\.\d+)?)[\s。!]*$"#)
    /// 说的是称重或补记的分句。
    private static let weighing = regex("[称测量补记]")
    /// 年、月、日；上或这、星期几；几号（数字或汉字）。
    private static let namedDay = regex(#"(?:(\d{4}|[去今])\s*年\s*)?(?<![\d一二三四五六七八九十])(\d{1,2}|[一二三四五六七八九十]{1,3})\s*月\s*((?:3[01]|[12]\d|0?[1-9])(?![\d.])|[一二三四五六七八九十]{1,3}(?=\s*[日号]))\s*[日号]?"#
        + #"|(?:((?<!上)上|[这本])个?|(?<![每上下这本个])(?<!(?<!周|星期|礼拜)[一二两三四五六七八九十\d]))(?:周|星期|礼拜)([一二三四五六日天])(?!福)"#
        + #"|(?:(?<![\d.第每续近这满月-])(3[01]|[12]\d|0?[1-9])\s*[号日]|(?<![第每续近这满月一二三四五六七八九十])((?:[二三]?十)?[一二三四五六七八九]|[二三]?十)\s*号)(?!常|\s*(?:平均|均值|套餐|食堂|窗口|线|楼|院|店|机))"#)
    private static let comparison = regex(#"(?:比|较|跟|和|与|同)\s*(?:大?前[天晚]|昨[天日晚早]|上(?:个?(?:周|星期|礼拜|月)|次)(?:[一二三四五六日天])?|之前|以前)的?(?:比|相比|一样|差不多)?|比\s*[这本]?个?(?:周|星期|礼拜)[一二三四五六日天]|\b(?:than|compared (?:to|with)) (?:yesterday|last (?:time|week|month))\b"#)
    private static let daysAgo = regex(#"(\d{1,5}|[零一二两三四五六七八九十百]+)\s*天(?:以)?前"#)
    private static let writtenDate = regex(#"\b(\d{4})-(\d{1,2})-(\d{1,2})\b"#)
    private static let dayWords = regex(#"\b\d{4}-\d{1,2}-\d{1,2}\b|大前天|前天|昨天|昨日|今日|今天|今早|今晚|昨早|昨晚|\b(?:day before yesterday|today|yesterday|this morning)\b"#)
    private static let dayBefore = regex(#"前[天晚]|\bday before yesterday\b"#)
    private static let yesterday = regex(#"昨[天日晚早]|\byesterday\b"#)
    private static let today = regex(#"今[天日早晚]|\btoday\b|\bthis morning\b"#)
    private static let unclearDay = regex(#"明天|明早|后天|上次|[上下这本](?:周|星期|月|年)|(?:周|星期)[一二三四五六日天]|前几天|那天|\d{1,2}\s*月\s*\d{1,2}|\d{1,2}\s*[号日](?!常)|\b(?:\d{4}[/.]\d{1,2}[/.]\d{1,2}|\d{1,2}/\d{1,2})(?=\s|$|的|体重)|\b(?:tomorrow|last (?:time|week|month)|next (?:week|month))\b"#)

    /// 系统的 `\b` 把汉字也算作单词，「体重kg」中间就没有边界。换成只看英文字母和数字，和网页一致。
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        let boundary = "(?:(?<![a-z0-9_])(?=[a-z0-9_])|(?<=[a-z0-9_])(?![a-z0-9_]))"
        return try? NSRegularExpression(pattern: pattern.replacingOccurrences(of: #"\b"#, with: boundary))
    }

    private static func has(_ text: String, _ regex: NSRegularExpression?) -> Bool {
        regex?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> [[String]] {
        (regex?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []).map { match in
            (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
    }

    private static func removing(_ regex: NSRegularExpression?, from text: String, firstOnly: Bool = false, template: String = "") -> String {
        guard let regex else { return text }
        var range = NSRange(text.startIndex..., in: text)
        if firstOnly {
            guard let first = regex.firstMatch(in: text, range: range) else { return text }
            range = first.range
        }
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}
