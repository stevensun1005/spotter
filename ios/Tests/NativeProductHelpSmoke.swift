import Foundation

@main
struct NativeProductHelpSmoke {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "cloudflare/shared/product-help.json"))
        let catalogue = try JSONDecoder().decode(NativeProductHelp.Catalogue.self, from: data)
        precondition(Set(catalogue.topics.map(\.id)).count == catalogue.topics.count)
        precondition(catalogue.topics.allSatisfy { !$0.ios.isEmpty && !$0.aliases.isEmpty })
        let help = NativeProductHelp.Index(catalogue)

        precondition(help.reply(to: "怎么用训练搭子？")?.contains("高亮按钮") == true)
        precondition(help.reply(to: "我在哪重新看引导？")?.contains("关于与更新") == true)
        precondition(help.reply(to: "训练中怎么开始动作倒计时？")?.contains("开始计时") == true)
        precondition(help.reply(to: "怎么切换专注训练界面？")?.contains("训练偏好 → 训练界面") == true)
        precondition(help.reply(to: "怎么调整组间休息？")?.contains("点「设置组间休息」") == true)
        precondition(help.reply(to: "怎么替换动作？")?.contains("动作旁的齿轮") == true)
        precondition(help.reply(to: "训练中怎么删除动作？")?.contains("点「删除」") == true)
        precondition(help.reply(to: "怎么添加训练计划？")?.contains("我的计划」→「新建计划") == true)
        precondition(help.reply(to: "我在网页上怎么添加训练计划？")?.contains("· 网页版") == true)
        precondition(help.reply(to: "从哪添加官方模板？")?.contains("功能模块") == true)
        precondition(help.reply(to: "那饮食呢？", previousQuestion: "怎么用训练搭子？")?.contains("再点「饮食」") == true)
        precondition(help.reply(to: "那网页版呢？", previousQuestion: "那饮食呢？")?.contains("· 网页版") == true)
        precondition(help.reply(to: "那饮食呢？") == nil)
        precondition(help.reply(to: "好友怎么加？")?.contains("联系人") == true)
        precondition(help.reply(to: "怎么给好友加备注？")?.contains("备注仅自己可见") == true)
        precondition(help.reply(to: "怎么移除搭子备注？")?.contains("移除备注") == true)
        precondition(help.reply(to: "怎么换搭子？")?.contains("解除搭子") == true)
        precondition(help.reply(to: "怎么拉黑好友？")?.contains("权限设置 → 黑名单") == true)
        precondition(help.reply(to: "在哪里举报用户？")?.contains("选「举报」或「拉黑」") == true)
        precondition(help.reply(to: "怎么提高平均心率？", previousQuestion: "官方模板在哪？") == nil)
        precondition(help.reply(to: "午餐该吃多少？", previousQuestion: "官方模板在哪？") == nil)
        precondition(help.reply(to: "如何连接自己的 ＡＩ Agent？")?.contains("新建 Agent 连接") == true)
        precondition(help.reply(to: "用自己的 AI 的教学在哪？")?.contains("使用教学") == true)
        precondition(help.reply(to: "外部 Agent 动作去重教程在哪？")?.contains("先查你的库并沿用同一动作") == true)
        precondition(help.reply(to: "怎么复制提示词？")?.contains("MCP、OpenAPI") == true)
        precondition(help.reply(to: "怎么删除个人模板？")?.contains("解除关联") == true)
        precondition(help.reply(to: "怎么退出训练？")?.contains("暂停训练并返回") == true)
        precondition(help.reply(to: "怎么删除本次训练？")?.contains("已排的计划会保留") == true)
        precondition(help.reply(to: "A1 和 A2 怎么轮换？")?.contains("做完两项的第 1 组") == true)
        precondition(help.reply(to: "怎么撤销上一组？")?.contains("「结束训练」左侧") == true)
        precondition(help.reply(to: "动作节奏在哪？")?.contains("三段节奏") == true)
        precondition(help.reply(to: "在哪里连接 Apple Watch？")?.contains("底栏「手表」") == true)
        precondition(help.reply(to: "手表离线训练怎么用？")?.contains("重新连接 iPhone") == true)
        precondition(help.reply(to: "怎么添加表盘小组件？")?.contains("「下一练」") == true)
        precondition(help.reply(to: "怎么添加桌面小组件？")?.contains("本周双环") == true)
        precondition(help.reply(to: "怎么用文字记餐？")?.contains("吃了一个蛋挞作加餐") == true)
        precondition(help.reply(to: "怎么删除常用餐？")?.contains("过去的饮食记录会保留") == true)
        precondition(help.reply(to: "怎么改个人模板的名字？")?.contains("… → 改名") == true)
        precondition(help.reply(to: "跟练链接在哪？")?.contains("待训练") == true)
        precondition(help.reply(to: "怎么用外部 Agent 改模板？")?.contains("当前版本") == true)
        precondition(help.reply(to: "怎么上传动作 GIF？")?.contains("768 KiB") == true)
        precondition(help.reply(to: "怎么更换头像？")?.contains("保存头像") == true)
        precondition(help.reply(to: "在哪里授权 Apple 健康？")?.contains("手表与健康") == true)
        precondition(help.reply(to: "怎么导入 Apple 健康历史体重？")?.contains("导入 Apple 健康历史") == true)
        precondition(help.reply(to: "体重体脂图表在哪里？")?.contains("统计 → 体重体脂") == true)
        precondition(help.reply(to: "怎么分享体脂趋势图？")?.contains("分享图片") == true)
        precondition(help.reply(to: "月均体重在哪里？")?.contains("自定日期") == true)
        precondition(help.reply(to: "怎么自动同步体重？")?.contains("自动同步新的体重和体脂率") == true)
        precondition(help.reply(to: "在哪里打开写入 Apple 健康？")?.contains("展开「写入 Apple 健康」") == true)
        precondition(help.reply(to: "怎么把饮食同步到苹果健康？")?.contains("展开「写入 Apple 健康」") == true)
        precondition(help.reply(to: "训练搭子里的航班预订入口在哪里？")?.contains("暂时没有") == true)
        precondition(help.reply(to: "营养目标在哪？")?.contains("目标方向 → 手动填写") == true)
        precondition(help.reply(to: "怎么删除账号？")?.contains("权限与隐私 → 删除账号") == true)
        precondition(help.reply(to: "怎么退出登录？")?.contains("退出当前账号") == true)
        precondition(help.reply(to: "怎么设置碳循环？")?.contains("固定克数") == true)
        // 常见的操作问题直接给步骤，动词放在后面也认得。
        for (question, step) in [("怎么改单位？", "单位与统计"), ("公斤和磅怎么切换", "单位与统计"), ("怎么把单位换成磅", "用 lb"),
                                 ("怎么关闭休息提示音？", "提示声音"), ("震动怎么关", "提示触感"), ("怎么让屏幕常亮", "训练时保持常亮"),
                                 ("提醒时间怎么改？", "每日训练提醒"), ("怎么补记昨天的训练？", "打卡日期"), ("昨天的训练忘了记，在哪补", "打卡日期"),
                                 ("怎么看个人纪录？", "动作表现"), ("版本号在哪看？", "App 版本"), ("怎么反馈问题", "应用支持"),
                                 ("动作怎么替换", "替换动作"), ("搭子怎么解除", "解除搭子"), ("没有收到通知怎么开", "允许 iPhone 通知"), ("怎么删一组", "移除最后一组")] {
            precondition(help.reply(to: question)?.contains(step) == true, "Expected steps for \(question)")
        }
        for question in ["怎么补充蛋白质", "怎么补水比较好", "标准引体怎么做", "没有杠铃怎么替换动作", "怎么提高 PR", "怎么联系教练", "和对手的区别在哪"] {
            precondition(help.reply(to: question) == nil, "Expected the coach for \(question)")
        }
        precondition(help.reply(to: "维持热量在哪看？")?.contains("按身体数据计算") == true)
        // Questions about logged or watch calories keep their own answers and are not sent to the target estimator.
        precondition(help.reply(to: "午餐的热量计算在哪？")?.contains("按身体数据计算") != true)
        precondition(help.reply(to: "苹果健康的每日热量怎么同步？")?.contains("按身体数据计算") != true)
        precondition(help.reply(to: "手表的活跃热量计算在哪里看？")?.contains("按身体数据计算") != true)

        for question in ["我午餐吃了两个汤圆，帮我记一下", "帮我记午餐，然后告诉我在哪里改昵称", "如何提高平均心率", "怎么增加体重", "怎么练跑步耐力", "给我做个训练计划", "帮我删除个人模板", "帮我删除动作"] {
            precondition(help.reply(to: question) == nil, "Expected coaching or record flow for \(question)")
        }
        // 例句与 cloudflare/tests/product-help.test.mjs 相同：提到了 App 里的东西，问的是训练、饮食和身体。
        for question in [
            "停练两周后怎么重新开始训练", "碳循环高碳日怎么吃", "胸背训练计划怎么轮换", "哪里有低卡早餐",
            "哪里都行，没有器械", "在家练，器械就一对哑铃，练哪里都行", "按我的训练计划，明天练哪里？", "今天该练哪里？看看我的训练计划",
            "这个训练计划哪里可以改进", "训练计划哪里有问题", "体重一直不掉问题出在哪", "体重卡在哪里", "有氧和力量的区别在哪", "超级组好在哪里",
            "怎么看待体重波动？", "体重怎么看才准", "午餐怎么样？", "我的训练计划怎么样", "蛋白粉怎么喝", "划船机怎么用", "怎么用哑铃练胸",
            "怎么加强核心", "卧推怎么加重", "怎么写训练计划", "我的训练计划怎么改比较好", "膝盖疼怎么替换动作", "新手怎么开始训练",
            "高碳日怎么吃", "加餐怎么选", "怎么坚持每天记录饮食", "怎么约束自己的饮食", "午餐吃了一碗牛肉面，在哪买的忘了",
            "午餐吃了入口即化的豆腐", "帮我改一下明天的训练计划，看哪里能加点背",
            "练哪里", "今天训练哪里", "怎么把训练改成四分化", "膝盖不舒服计划怎么改",
        ] {
            precondition(help.reply(to: question) == nil, "Expected the coach to answer \(question)")
        }
        for (question, step) in [
            ("怎么加计划", "新建计划"), ("怎么把这个计划删了", "删除计划"), ("官方模板在哪？我找不到", "功能模块"), ("哪里有官方模板", "功能模块"),
            ("在哪里修改昵称", "昵称"), ("怎么轮换超级组", "第 1 组"), ("超级组怎么轮换动作", "第 1 组"), ("怎么扫条码", "条码"), ("训练心得怎么写", "心得"), ("头像怎么换", "保存头像"), ("怎么恢复备份", "备份"),
            ("怎么约下次训练", "约"), ("怎么删好友", "删除好友"),
            ("AI教练在哪", "AI 教练"), ("自由训练在哪", "自由训练"),
        ] {
            precondition(help.reply(to: question)?.contains(step) == true, "Expected steps for \(question)")
        }
        // 例句与 cloudflare/tests/ai-coach-chat-intent.test.mjs 相同，再加几句容易误判的。
        for question in [
            "生成计划",
            "我今天想练上半身，只有30分钟",
            "帮我排30分钟的上半身",
            "我要排个训练计划",
            "帮我做个每周三练的增肌计划",
            "给我生成一个 4 周增肌计划，不要饮食",
            "我想排个四周计划",
            "能不能帮忙做一个训练计划",
            "你可以生成我的训练计划吗",
            "给我安排下周训练",
            "帮我把下周的训练排一下",
            "教练，能帮我定制一个健身方案吗？",
            "我想要一份适合初学者的力量训练计划",
            "给我一份增肌训练计划",
            "帮我做一份不需要器械的训练计划",
            "我每周可以练三天。请帮我排个训练计划！",
            "不要给我写饮食计划，帮我制定下周的训练计划",
            "Please create a workout plan.",
            "Can you make me a 4-week lifting plan?",
            "I'd like a beginner gym routine.",
            "I want you to put together a strength training program.",
            "I want you to help me plan my workouts.",
            "Could you plan my workouts for next week?",
            "Help me come up with a training plan.",
            "帮我排一个每周三练的增肌计划，家里只有哑铃",
            "给我一份四周增肌计划",
            "能帮我安排一周的训练吗",
            "帮我排一个新计划",
            "重新排一个计划",
            "帮我重新排一份增肌计划",
            "我想重新安排训练",
            "帮我做一个减肥计划", "帮我排一个推拉腿计划", "帮我排个一周四练的计划", "帮我排个练胸计划", "帮我写个卧推计划", "今天练背和二头",
        ] {
            precondition(NativeCoachPlanRequest.matches(question), "Expected a plan request for \(question)")
            precondition(help.reply(to: question) == nil, "Plan requests are not help questions: \(question)")
        }
        for question in [
            "怎么安排两天训练？",
            "训练计划需要热身吗？",
            "我想了解怎么生成训练计划",
            "帮我看看这个训练计划怎么样",
            "我想优化一下现有的训练计划",
            "我要看看现有的训练计划",
            "帮我把训练计划排一下顺序",
            "我想分享一个训练计划",
            "我想让你帮我看看训练计划",
            "生成一个训练计划的分析",
            "一份适合初学者的训练计划",
            "先不用生成计划，讲讲组间休息",
            "别给我做训练计划",
            "帮我做个增肌饮食计划",
            "帮我做个减肥食谱计划",
            "帮我制定学习计划",
            "帮我做个钢琴练习计划",
            "先练胸还是先练背？",
            "How can I make a training plan?",
            "Could you explain how to build a training plan?",
            "I want to know how to create a workout plan.",
            "Can you review my workout plan?",
            "Write a review of a training plan.",
            "Please don't make a workout plan.",
            "I'd like not to make a workout plan.",
            "Make me a meal plan for gym days.",
            "I did that workout yesterday.",
            "今天做完了计划里的力量训练，感觉有点累",
            "我按计划做了全身训练",
            "这份训练计划做起来太累了",
            "昨天的力量训练计划没做完",
            "我要记午餐",
            "午餐吃了面",
            "卧推怎么加重量？",
            "重新排了训练计划",
            "重新安排饮食计划",
        ] {
            precondition(!NativeCoachPlanRequest.matches(question), "Expected ordinary chat for \(question)")
        }
        for (note, answering) in [
            ("今天练腿，午餐吃了一碗牛肉面，帮我记一下", false), ("午餐吃了一碗牛肉面，帮我记一下", true),
            ("吃了两个鸡蛋", true), ("中午吃了一碗牛肉面", true), ("记录晚饭：米饭和鱼", true),
            ("今天中午吃了牛肉面", true), ("今天吃了两个包子", true), ("昨晚吃了烧烤", true), ("早餐是两个鸡蛋", true),
            ("午餐吃了牛肉面，之后喝了杯咖啡", true), ("吃了饭团", true), ("晚饭吃了饭和排骨", true),
            ("刚吃了早饭，两个包子一杯豆浆", true), ("吃了晚饭 牛肉面一碗", true), ("刚吃了早饭，包子两个，豆浆一杯", true),
            ("今天中午在食堂吃了面", true), ("夜宵吃了烧烤", true), ("和朋友吃了火锅", true), ("晚上回家吃了一碗面", true), ("记一下夜宵：烧烤", false),
        ] {
            precondition(NativeCoachPlanRequest.reportsMeal(note, answeringPlan: answering), "Expected a meal report for \(note)")
        }
        for note in ["帮我排一个增肌计划，记得避开晚饭时间", "给我排一个减脂计划，我晚饭吃得少", "晚饭吃了很多，帮我排个减脂计划",
                     "三天，吃完晚饭之后", "晚饭吃完再练，每周三天", "不要给我写饮食计划，帮我制定下周的训练计划", "三天，家里有哑铃",
                     "吃了晚饭再去健身房", "晚上吃了饭才有时间", "刚吃了饭，一小时后可以",
                     "今天吃了什么", "午餐吃了多少合适", "晚饭是练完再吃", "一周三天，早餐是固定时间", "晚餐是七点", "午餐是12点", "早餐是在公司吃",
                     "刚吃了饭，两个半小时后可以", "在减脂期间吃了很多鸡胸肉", "在网上看到有人只吃了鸡胸肉", "和以前一样吃了很多", "吃了晚饭，可以做五个动作", "吃了饭，有两只哑铃"] {
            precondition(!NativeCoachPlanRequest.reportsMeal(note, answeringPlan: !NativeCoachPlanRequest.matches(note)), "Expected a plan message for \(note)")
        }
        for (note, earlier, days) in [("帮我排一个四周的增肌计划", nil, 28), ("每周三天，下周一开始", 28, 28), ("给我安排下周训练", nil, 14),
                                      ("三天，家里有哑铃", 14, 14), ("12周", nil, 28),
                                      ("帮我制定一个月的训练计划", nil, 28), ("帮我排一个8周的训练计划", nil, 28)] as [(String, Int?, Int)] {
            precondition(NativeCoachPlanRequest.draftDays(in: note, earlier: earlier) == days, "Wrong draft range for \(note)")
        }
        for note in ["帮我排一个周一周三周五的力量训练计划", "周二周四", "礼拜三周五", "每两周一次", "停练了三个月，帮我排个计划"] {
            precondition(NativeCoachPlanRequest.draftDays(in: note, earlier: nil) == nil, "Weekdays are not a number of weeks: \(note)")
        }
        for note in ["喝了一杯蛋白粉", "帮我记一杯蛋白粉和两个鸡蛋", "记录蛋白粉，一包", "喝了蛋白粉，一个小时前", "帮我记一下，吃了一勺蛋白粉", "练完吃了饭，喝了一杯蛋白粉",
                     "吃过午饭喝了一杯蛋白粉", "没吃过早餐，只喝了一杯蛋白粉", "吃了晚饭，喝了一杯蛋白粉", "刚吃了药，喝了一杯蛋白粉",
                     "训练后喝了一杯蛋白粉，吃了根香蕉", "晚饭有点晚，喝了一杯蛋白粉", "早餐吃过了，记一杯蛋白粉", "drank 记一下 WHEY",
                     "今天的蛋白粉喝完了", "喝了别人送的蛋白粉一杯", "喝了一杯蛋白粉，深蹲做了五个",
                     "每天一杯蛋白粉，今天也喝了", "喝了一杯蛋白粉，上周买的", "喝了一杯以前买的蛋白粉", "练完喝了蛋白粉，不对，是两杯", "这个周末喝了一杯蛋白粉",
                     "没吃什么，喝了一杯蛋白粉", "最近没怎么练，今天喝了一杯蛋白粉", "训练以前喝了一杯蛋白粉", "像平时一样喝了一杯蛋白粉", "没什么胃口，喝了一杯蛋白粉",
                     "刚练完没多久，喝了一杯蛋白粉", "最近每天喝了一杯蛋白粉，今天也喝了一杯"] {
            precondition(NativeCoachDrinkRequest.matches(note, mealLogging: true), "Expected a saved shake for \(note)")
        }
        for note in ["喝了一杯蛋白粉和两个鸡蛋", "早上吃了两个鸡蛋，喝了一杯蛋白粉", "记录午餐：鸡胸肉沙拉和一杯蛋白粉", "吃了饭团，喝了一杯蛋白粉",
                     "前天吃了两个鸡蛋，喝了一杯蛋白粉", "刚吃了早饭，两个包子，喝了一杯蛋白粉", "今天早餐一杯蛋白粉和两个鸡蛋，帮我记一下",
                     "蛋白粉怎么喝？", "没喝蛋白粉", "喝了一杯牛奶", "把蛋白粉加入仓库",
                     "蛋白粉喝完了，要买新的", "不想记蛋白粉", "蛋白粉先不记", "查看蛋白粉记录", "取消蛋白粉记录", "撤销刚才记的蛋白粉",
                     "刚才的蛋白粉记错了，是两勺", "喝了一杯蛋白粉和香蕉", "记午餐：蛋白粉一杯、鸡蛋两个",
                     "这周喝了三次蛋白粉", "这周每天都喝了蛋白粉", "每次练完都喝了蛋白粉", "我以前喝了很多蛋白粉", "刚才记录的蛋白粉不对", "喝了蛋白粉，晚上吃什么",
                     "喝了半年蛋白粉没什么效果", "喝了蛋白粉没什么用", "最近每天喝了一杯蛋白粉"] {
            precondition(!NativeCoachDrinkRequest.matches(note, mealLogging: true), "Expected no saved shake for \(note)")
        }
        precondition(NativeCoachDrinkRequest.matches("喝了一杯蛋白粉和两个鸡蛋", mealLogging: false), "Without meal logging the shake is still saved")
        precondition(NativeCoachDrinkRequest.leavesOut("帮我记体重80kg，然后喝了一杯蛋白粉") && !NativeCoachDrinkRequest.leavesOut("吃了晚饭，喝了一杯蛋白粉"),
                     "A weight in the same message is named as not saved")
        for note in ["周五", "上周五", "昨晚", "三天前", "三号", "昨天练完", "昨天练完喝的", "是上周五。", "两勺", "用全脂牛奶", "2026-12-20"] {
            precondition(NativeCoachDrinkRequest.addsDetail(note), "Expected a detail of the shake for \(note)")
        }
        for note in ["周五练腿", "明天练什么", "今天的计划", "昨晚没睡好", "今天练后很累", "每周三天"] {
            precondition(!NativeCoachDrinkRequest.addsDetail(note), "Expected a new topic for \(note)")
        }
        // 例句与网页的 tests/weight-dialogue.test.mjs 相同，另加 App 里常见的说法。
        typealias Weight = NativeCoachWeight
        let asked = Weight.Pending(assumeKg: true)
        for (note, pending, kg, offset) in [
            ("80.5", asked, 80.5, nil), ("８０．５ｋｇ", asked, 80.5, nil), ("180磅", asked, 81.65, nil), ("150斤", asked, 75, nil), ("80.5kg。", asked, 80.5, nil),
            ("177 lbs", asked, 80.29, nil), ("80.5千克", asked, 80.5, nil), ("80,5 kg", asked, 80.5, nil), ("昨天 80", asked, 80, -1), ("我刚称了80kg", asked, 80, nil),
            ("帮我把今天的体重记录为 80.5 公斤", nil, 80.5, 0), ("Please log my weight of 180 pounds", nil, 81.65, nil), ("record today's weight 170 lb", nil, 77.11, 0),
            ("记体重80kg，比昨天轻了", nil, 80, nil), ("记录体重 80kg，跟上周一样", nil, 80, nil), ("记体重80kg，比上次轻", nil, 80, nil),
            ("记昨天的体重80kg", nil, 80, -1), ("记大前天的体重80kg", nil, 80, -3), ("记3天前的体重80kg", nil, 80, -3), ("记十二天前的体重80kg", nil, 80, -12),
            ("记录体重161斤", nil, 80.5, nil), ("记录体重 80kg 昨天", nil, 80, -1), ("记录昨天体重 80kg", nil, 80, -1), ("今天体重80kg，帮我记一下", nil, 80, 0),
            ("体重80kg，记一下", nil, 80, nil), ("帮我记录一下体重 80kg", nil, 80, nil), ("记录体重 80.5", nil, 80.5, nil), ("记今天的体重：80", nil, 80, 0),
            ("昨晚吃了火锅，今早体重81kg，帮我记一下", nil, 81, 0), ("昨天没称，今天80.2kg，记体重", nil, 80.2, 0), ("记体重80.2kg，昨天练了腿", nil, 80.2, nil),
            ("记体重80kg，明天开始减脂", nil, 80, nil), ("80.5kg，昨天吃多了", asked, 80.5, nil), ("记体重80kg，是昨天早上空腹称的", nil, 80, -1),
            ("记体重80kg，补昨天的", nil, 80, -1), ("帮我今天补记昨天的体重80kg", nil, 80, -1), ("记体重80kg，昨天练完称的", nil, 80, -1),
            ("空腹80.5kg", asked, 80.5, nil), ("早上80.5", asked, 80.5, nil), ("今天早上80.5", asked, 80.5, 0), ("刚称的80.5公斤", asked, 80.5, nil), ("我80.5", asked, 80.5, nil),
            ("体重80.5", asked, 80.5, nil), ("晚饭后 81kg", asked, 81, nil), ("昨晚睡前81", asked, 81, -1), ("80kg，跑步后称的", asked, 80, nil), ("80kg，早饭吃了2个鸡蛋", asked, 80, nil),
            ("72.4kg 昨天练了腿", asked, 72.4, nil), ("记体重 72.4kg 昨晚聚餐了", nil, 72.4, nil), ("记体重72.4kg，今天练了腿，昨天休息", nil, 72.4, nil),
            ("72.4kg 几个月没称了", asked, 72.4, nil), ("上秤72.4", asked, 72.4, nil), ("我刚上秤，72.4kg", asked, 72.4, nil), ("今天早上起来称的72.4", asked, 72.4, 0),
            ("电子秤显示72.4", asked, 72.4, nil), ("秤显示72.4", asked, 72.4, nil), ("应该是72.4", asked, 72.4, nil), ("i'm 72.4kg", asked, 72.4, nil), ("i am 160 lb", asked, 72.57, nil),
        ] as [(String, Weight.Pending?, Double, Int?)] {
            precondition(Weight.read(note, pending: pending) == .record(kg: kg, date: nil, dayOffset: offset), "Expected \(kg) kg for \(note), got \(Weight.read(note, pending: pending))")
        }
        // 今天是 2026-12-25，周五。
        for (note, pending, kg, date) in [
            ("记上周三的体重72.1kg", nil, 72.1, "2026-12-16"), ("记体重72.1kg，周三称的", nil, 72.1, "2026-12-23"), ("24号称的80.5kg，记体重", nil, 80.5, "2026-12-24"),
            ("记30号的体重80kg", nil, 80, "2026-11-30"), ("记体重 12月24日 72.1kg", nil, 72.1, "2026-12-24"), ("记体重 12 月 24 日 72.1kg", nil, 72.1, "2026-12-24"),
            ("记二十四号的体重80kg", nil, 80, "2026-12-24"), ("记去年12月24日体重72kg", nil, 72, "2025-12-24"), ("记2025年12月24日的体重72kg", nil, 72, "2025-12-24"),
            ("上周三 80.5kg", Weight.Pending(dateRequired: true), 80.5, "2026-12-16"), ("24号 80.5", asked, 80.5, "2026-12-24"),
            ("记体重80kg，周三练腿", nil, 80, nil), ("记体重72.1kg 周三练腿", nil, 72.1, nil), ("记体重80kg，比上周三轻了", nil, 80, nil),
        ] as [(String, Weight.Pending?, Double, String?)] {
            let reply = Weight.read(note, pending: pending, today: "2026-12-25")
            precondition(reply == .record(kg: kg, date: date, dayOffset: nil), "Expected \(kg) kg on \(date ?? "today") for \(note), got \(reply)")
        }
        guard case .record(_, let newYear, _) = Weight.read("记12月31日体重72kg", today: "2027-01-05") else { preconditionFailure("A day without its year is placed") }
        precondition(newYear == "2026-12-31", "Early in January 12月31日 is the one just past")
        for note in ["上周三", "上周三称的"] {
            guard case .ask(_, let day) = Weight.read(note, pending: Weight.Pending(dateRequired: true), today: "2026-12-25") else { preconditionFailure("Only the amount is missing") }
            precondition(day == Weight.Pending(date: "2026-12-16", assumeKg: true), "The day is kept for the next answer: \(note)")
        }
        guard case .ask(_, let morning) = Weight.read("前天早上", pending: Weight.Pending(dateRequired: true)) else { preconditionFailure("A day alone answers the question") }
        precondition(morning == Weight.Pending(dayOffset: -2, assumeKg: true))
        for note in ["记上周的体重80kg", "记上上周三的体重72kg", "记下周三的体重80kg", "记一下20号和21号的体重80kg", "记周一和周二的体重80kg", "记三十一号的体重80kg"] {
            guard case .ask(_, let day) = Weight.read(note, today: "2026-12-25") else { preconditionFailure("Expected a question about the day for \(note)") }
            precondition(day.dateRequired, "No day is guessed for \(note)")
        }
        for (note, offset) in [("记体重72.4kg 昨晚睡觉前", -1), ("记体重 72.4kg 昨天跑步后", -1), ("孩子3岁了，记体重72.4kg", nil), ("老公今天10点回家，记体重72.4kg", nil)] as [(String, Int?)] {
            let reply = Weight.read(note, today: "2026-12-25")
            if let offset { precondition(reply == .record(kg: 72.4, date: nil, dayOffset: offset), "Expected yesterday for \(note), got \(reply)") }
            else if case .cancel = reply { preconditionFailure("A number beside a family member is not a weight: \(note)") }
        }
        precondition(Weight.read("80.5kg", pending: Weight.Pending(dayOffset: -1)) == .record(kg: 80.5, date: nil, dayOffset: -1), "The day said earlier is kept")
        precondition(Weight.read("记一下 2026-11-23 体重 80.5kg") == .record(kg: 80.5, date: "2026-11-23", dayOffset: nil))
        precondition(Weight.read("2026-11-23 80.5kg", pending: Weight.Pending(dateRequired: true)) == .record(kg: 80.5, date: "2026-11-23", dayOffset: nil))
        guard case .ask(_, let yesterday) = Weight.read("记录昨天的体重") else { preconditionFailure("A weight without a number is asked for") }
        precondition(yesterday == Weight.Pending(dayOffset: -1, assumeKg: true))
        for (note, pending) in [("记体重", nil), ("我想记体重", nil), ("80", Weight.Pending()), ("80.5g", asked), ("80台斤", asked), ("80-82kg", asked), ("大约80kg", asked),
                                ("80kg或81kg", asked), ("-80kg", asked), ("900kg", asked), ("记前几天的体重80kg", nil), ("记20号的体重80kg", nil),
                                ("记一下上周体重80.5kg", nil), ("80.5kg", Weight.Pending(dateRequired: true)), ("记体重 2026-02-30 80.5kg", nil),
                                ("上周三", Weight.Pending(dateRequired: true)), ("上周三 80.5kg", Weight.Pending(dateRequired: true))] as [(String, Weight.Pending?)] {
            guard case .ask = Weight.read(note, pending: pending) else { preconditionFailure("Expected a question back for \(note), got \(Weight.read(note, pending: pending))") }
        }
        for note in ["算了", "先不用了", "不记了", "不要记录体重 80kg", "帮我记女朋友的体重60kg", "老婆今天52kg，记体重", "我老婆今天52kg，记体重", "record Alice's weight 170 lb", "帮小王记体重 75 kg"] {
            guard case .cancel = Weight.read(note, pending: asked) else { preconditionFailure("Expected nothing recorded for \(note)") }
        }
        for note in ["帮我生成明天的训练计划", "我想减到目标体重 75kg", "卧推80kg", "今天练什么", "如何记录体重", "昨天练了什么",
                     "100kg卧推5次", "100kg 5x5", "80公斤的人每天该吃多少蛋白", "75kg是不是太重了", "晚上8点练腿", "晚上7点有空，帮我排计划", "早上80分钟有氧",
                     "80kg能推几次", "应该80公斤起步", "i am 30 years old"] {
            precondition(Weight.read(note, pending: asked) == .pass(clearsPending: true), "Expected a new topic for \(note)")
        }
        for note in ["我的体重记录是80.5kg", "我体重是80.5kg", "如何记录体重", "体重怎么降不下来", "记录午餐：牛肉面"] {
            precondition(Weight.read(note) == .pass(clearsPending: false), "Expected ordinary chat for \(note)")
        }
        print("PASS native product help: shared catalogue, routed answers, short follow-ups and write intent isolation")
    }
}
