import { spokenNumeral } from "@/shared/spoken";

const chineseLead = /^(?:教练[：:\s]*)?(?:请(?:问|你)?\s*)?(?:(?:你\s*)?(?:能不能|能否|可不可以|可以|能|麻烦你?)\s*)?(?:(?:帮我|给我|替我|为我|帮忙|重新|再|另外)\s*)*/u;
const chineseAction = /^(?:生成|制定|制订|定制|创建|设计|拟定|拟|编排|规划|安排|排|做|写|出|配)\s*/u;
const chineseDesire = /^我(?:想让你|想请你|想要|想|要|需要|希望你|希望)\s*/u;
const chineseReordered = /^把(.+?)(?:安排|编排|规划|排)(?:一下|出来|好)(?:吧|吗|嘛)?$/u;
const chineseRequestedNoun = /^(?:一?[个份套]|[上下本]周的?)/u;
const chinesePlan = /(?:计划|方案|安排|日程|训练表)/u;
const chineseTraining = /(?:训练|健身|锻炼|运动|增肌|力量|举铁|有氧|跑步|体能|塑形|减脂|上肢|下肢|上半身|下半身|全身|臀腿|核心|分化|推拉腿|减肥|瘦身|练[胸背肩腿臀腹]|卧推|深蹲|硬拉|引体|(?:每周|一周|周)\s*[一二两三四五六七1-7]\s*练)/u;
const genericPlan = /^(?:(?:一|这)?[个份套]|一下|(?:一|两|二|三|四|五|六|七|\d+)周的?|新的?)*\s*计划\s*(?:吧|嘛|吗|一下)?$/u;
const otherPlan = /(?:饮食|食谱|餐单|餐食|吃饭|膳食|营养|餐(?![前后])|菜单|吃什么|[早午晚]饭(?![前后])|旅行|旅游|学习|复习|备考|理财|预算|排班|工作计划)/u;
const chineseDiscussion = /^(?:不|别|先不|暂不|暂时不|无需|了|知道|看|问|分享|把|分析|讨论|解释|评估|评价|点评|改|优化|调整|比较|学习|说明|怎么|如何|怎样|取消|删掉|删除|去掉)|(?:是什么|什么意思|怎么样|有什么区别|需要注意什么|要注意什么|有什么建议)|(?:计划|方案)的?(?:分析|评价|建议|解释|模板|指南|原理)/u;
const chineseSessionRequest = /^(?:我)?(?:想|要|打算)?\s*(?:今天|今日|今晚|明天|后天)\s*(?:我)?(?:想|要|打算)?\s*(?:在家|在健身房|做)?\s*练\s*(?:(?:上半身|下半身|上肢|下肢|全身|手臂|胸|背|肩|腿|臀|核心|腹|[二三]头)肌?\s*(?:[和跟、+加]\s*)?)+(?:[\d\s分钟。]*|怎么安排)$/u;

function asksInChinese(clause: string) {
  const request = clause.replace(chineseLead, "");
  if (chineseSessionRequest.test(request)) return true;
  const desire = request.match(chineseDesire);
  const statement = desire ? request.slice(desire[0].length).replace(chineseLead, "") : request;
  const action = statement.match(chineseAction);
  const reordered = statement.match(chineseReordered);
  if (!action && !desire && !reordered && !(request !== clause && chineseRequestedNoun.test(request))) return false;

  const subject = reordered?.[1] ?? statement.slice(action?.[0].length ?? 0);
  if (otherPlan.test(subject) || chineseDiscussion.test(subject)) return false;
  if (genericPlan.test(subject)) return true;
  if (!chineseTraining.test(subject)) return false;
  return Boolean(reordered) || chinesePlan.test(subject) || Boolean(action && /^(?:编排|规划|安排|排)$/u.test(action[0].trim()));
}

const englishLead = /^(?:please\s+)?(?:(?:can|could|would|will)\s+you\s+)?(?:please\s+)?(?:help\s+me\s+)?/u;
const englishDesire = /^(?:i (?:want|need|would like|am looking for)|i'd like)\s+/u;
const englishAction = /^(?:make|create|build|design|draft|generate|write|prepare|put together|come up with|plan|arrange|schedule)\b\s*/u;
const englishTrainingPlan = /\b(?:workout|training|gym|lifting|weightlifting|strength|exercise|fitness|running|cardio|conditioning)\s+(?:(?:training|workout)\s+)?(?:plan|program(?:me)?|routine|schedule|split)\b/u;
const englishTraining = /\b(?:workouts?|training|exercises?|fitness|lifting|running|cardio)\b/u;
const englishDiscussion = /^(?:no|not|without|how|what|why|whether|know|learn|understand|review|critique|evaluate|revise|change|adjust|improve|explain)\b|^(?:me\s+)?(?:an?|the)\s+(?:review|critique|analysis|summary|explanation|evaluation|guide|comparison)\b/u;

function asksInEnglish(clause: string) {
  const request = clause.replace(englishLead, "");
  const desire = request.match(englishDesire);
  const statement = desire ? request.slice(desire[0].length).replace(/^(?:you\s+)?to\s+/u, "").replace(englishLead, "") : request;
  const action = statement.match(englishAction);
  if (!action && !desire) return false;

  const subject = statement.slice(action?.[0].length ?? 0);
  if (englishDiscussion.test(subject)) return false;
  return englishTrainingPlan.test(subject) ||
    Boolean(action && /^(?:plan|arrange|schedule)$/u.test(action[0].trim()) && englishTraining.test(subject));
}

export function asksForTrainingPlan(message: string) {
  return message.normalize("NFKC").toLowerCase().replace(/[’‘]/gu, "'")
    .split(/[，,。.!！？?；;\n]+/u)
    .some((part) => {
      const clause = part.trim();
      return asksInChinese(clause) || asksInEnglish(clause);
    });
}

const mealCancellation = /^(?:取消\s*(?:(?:这次|本次|刚才)的?)?(?:记餐|饮食记录|记录)?|算了|先不记了?|不记了?|不用(?:了|记(?:了)?)|不要(?:再)?记(?:了)?|别(?:再)?记(?:了)?|cancel(?: it)?)\s*[。！.!]*$/iu;
const noMealWrite = /(?:不用|不必|不要|不想|不需要|先不|暂不|别|不能)\s*(?:再\s*)?(?:(?:帮|给|替)我\s*)?(?:记|补记|添加|加[入进到上]|写入|放进|存入)|(?:已经|刚刚)记(?:过|了|录)|已经(?:加进|加到|保存)|\b(?:do not|don't|no need to|already)\s+(?:log|record|save|add)\b/iu;
const mealHypothetical = /如果|假设|假如|比如|例如|(?:打算|准备|计划|考虑|想)(?:要)?(?:吃|喝)|还没(?:吃|喝)|没吃过|并没(?:有)?(?:吃|喝)|怎么(?:记|加)|如何(?:记|加)|\b(?:if i (?:eat|drink)|hypothetically|for example|how (?:do i|can i) (?:log|record|add)|planning to eat|going to eat)\b/iu;
const otherPeopleMeal = /(?:^(?:帮(?:我)?(?:把)?|给|替|把)?\s*(?:他|她|他们|她们|我(?:女朋友|男朋友|对象|老婆|老公|妈妈|爸爸|家人|朋友|搭子)|(?:我)?(?:女朋友|男朋友|对象|老婆|老公|妈妈|爸爸|朋友|搭子))\s*(?:的|(?:今|昨)天|刚|吃|喝|[早午晚][餐饭])|(?:他|她|他们|她们|(?:我)?(?:女朋友|男朋友|对象|老婆|老公|妈妈|爸爸|朋友|搭子))的[早午晚][餐饭]|\b(?:he|she|they|my (?:wife|husband|partner|friend|kid)) (?:ate|drank|had)\b)/iu;
const mealNoun = /饮食|餐食|[早午晚]餐|加餐|[早午晚中]饭|夜宵|宵夜|下午茶|这(?:一)?顿|饭菜|食物|记餐|刚(?:吃|喝)|(?:吃|喝)(?:了|的)|\b(?:meal|food|calorie|breakfast|lunch|dinner|snack|food diary|nutrition log)\b/iu;
const mealAction = "补记|记(?:录|下|上|入|进|到|一下|餐)|添加|加(?:入|到|进|上)|(?:写|存|放)(?:入|进|到)";
const mealWrite = new RegExp(`(?:^|[，,。；;！!\\n]\\s*|帮我|替我|给我|请|麻烦(?:你)?|我(?:想|要|需要))\\s*(?:把[^。！？；;\\n]{1,80})?\\s*(?:${mealAction})`, "u");
const pastTime = "(?:大?前[天晚]|昨[天晚夜日]|今[天早晚日]|" + spokenNumeral + "\\s*天前|上?个?(?:周|星期|礼拜)[一二三四五六日天]|[12]\\d{3}[-年]\\d{1,2}[-月]\\d{1,2}[日号]?|(?:[去今]年)?" +
  spokenNumeral + "月" + spokenNumeral + "[日号]?|" + spokenNumeral + "号)";
const directMealWrite = new RegExp("(?:^|[，,。；;！!\\n]\\s*|帮我|替我|给我|请|我要|我想)\\s*记\\s*(?:(?:" + pastTime + "|刚才)的?\\s*)?(?:饮食|[早午晚]餐|加餐|[早午晚]饭|中饭|夜宵|宵夜|下午茶|这(?:一)?顿)", "u");
const englishMealWrite = /^(?:(?:please|(?:could|can|would) you|help me|i (?:want|need) (?:you )?to)\s+)*(?:log|record|save|add)\b/iu;
const politeMealWrite = /(?:帮我|替我|给我|麻烦(?:你)?|请)|^(?:please|could you|can you|would you)\b/iu;

export function cancelsMealLogging(text: string) {
  return mealCancellation.test(text.normalize("NFKC").trim());
}

export function asksToLogMeal(text: string) {
  const request = text.normalize("NFKC").trim();
  return !cancelsMealLogging(request) && !noMealWrite.test(request) && !mealHypothetical.test(request) && !otherPeopleMeal.test(request) &&
    !/^(?:取消|撤销|删除|怎样|怎么|如何|我该|我应该|你说|举例|查(?:看)?|看(?:看|一下)|\b(?:cancel|undo|delete|what|why|how)\b)/iu.test(request) &&
    !/(?:记过了吗|记了吗|加过了吗|加好了吗|记完了吗|记录在哪|\b(?:did you|did i|have you)\b)/iu.test(request) &&
    (!/[?？]|吗[。.!！]*$/u.test(request) || politeMealWrite.test(request)) &&
    mealNoun.test(request) && (mealWrite.test(request) || directMealWrite.test(request) || englishMealWrite.test(request));
}

// 在食堂, 和同事, 练完: where, with whom or after what. 去年, 在减脂期 and 和以前一样 are not one meal.
const mealSetting = "刚?(?:训?练|训练|运动|健身|下班|放学)(?:完|之?后)|回(?:到)?(?:家|公司|学校|宿舍|酒店)(?:后|里)?" +
  "|在(?![^,，。;；!！\\n吃喝]{0,7}(?:期|之前|以前|时候|那天|网上|视频|看|听))[^,，。;；!！\\n吃喝]{1,7}|去(?!年)[^,，。;；!！\\n吃喝前]{1,6}" +
  "|[和跟](?![^,，。;；!！\\n吃喝]{0,7}(?:以前|之前|往常|平时|一样|说|聊|吵|学))[^,，。;；!！\\n吃喝]{1,7}";
const reportTime = "(?:" + pastTime + "|现在|早上|上午|中午|下午|晚上|夜里|[早午晚][餐饭]|中饭|加餐|夜宵|宵夜|下午茶|" + mealSetting + ")";
const chineseMealReport = new RegExp(
  String.raw`^(?:我(?:自己)?\s*)?(?:(?:的?\s*${reportTime})\s*[,，]?\s*){0,5}(?:我(?:自己)?\s*)?(?:(?:只|又)\s*)?(?:(?:刚(?:才|刚)?|才)\s*[吃喝](?:完)?(?:了)?|(?:已经\s*)?[吃喝](?:完)?了)\s*(.+)$`,
  "su",
);
const chineseNamedMealReport = new RegExp(
  String.raw`^(?:(?:我(?:自己)?的?\s*)|(?:${reportTime})的?\s*[,，]?\s*){0,6}(?:早餐|早饭|午饭|午餐(?!肉)|晚餐|晚饭|加餐|中饭|夜宵|宵夜|下午茶)\s*(?:是|[:：])\s*(.+)$`,
  "su",
);
const englishMealReport = /^(?:(?:today|yesterday|this (?:morning|afternoon|evening)|last night)[,\s]+)?i\s+(?:just\s+)?(?:ate|drank)\s+([\s\S]+)$/iu;
const mealReportDiscussion = /[?？]|(?:能不能|可不可以|会不会|适不适合|有没有|怎么样|合不合适|该不该|怎么办|要不要|建议|该怎么|如何|热量多少|多少(?:热量|千卡|卡路里)|吗[。.!！\s]*$)|\b(?:should i|would it|is that|how (?:many|much)|what if|can i|will it)\b/iu;
// 吃了晚饭再去健身房 says when someone trains, not what was eaten. 吃了早饭还有一杯牛奶 does name the food.
const anyCount = "[一二两三四五六七八九十半\\d]+";
const foodAmount = "(?!\\s*(?:了|有)?\\s*" + anyCount + "\\s*(?:个?(?:小时|钟头)|分钟|点|会|直|起|定|般|样))\\s*[又要点加]?了?\\s*(?:有(?!时间|空|力气|事|课|点)|是|" + anyCount + ")";
const mealAsTime = new RegExp("^(?:个|顿|点)?(?:[早中午晚]?饭|[早午晚]餐)\\s*(?:以后|之后|后|去|有[点些]|感觉|觉得|再(?!(?:来|加)" + foodAmount + ")|" +
  "(?:来|还|也|才|就|没|要|不)(?!" + foodAmount + "))(?![^]*[吃喝])", "u");
const nonFoodObject = /^(?:(?:[零一二两三四五六七八九十百半\d.]+\s*)?(?:颗|粒|片|剂|个|口|次)\s*)?(?:药(?:物|片|丸|了|\s|[。.!！]|$)|维生素(?:片|软糖)|抗生素|止痛药|退烧药|亏|苦头|闭门羹|官司|哑巴亏|西北风|[“「『"‘'])/u;

export function reportsEatenMeal(text: string) {
  const report = text.normalize("NFKC").trim();
  if (cancelsMealLogging(report) || noMealWrite.test(report) || mealHypothetical.test(report) ||
      otherPeopleMeal.test(report) || mealReportDiscussion.test(report)) return false;
  const food = (report.match(chineseMealReport) ?? report.match(chineseNamedMealReport) ?? report.match(englishMealReport))?.[1];
  return Boolean(food && /\p{L}/u.test(food) && !nonFoodObject.test(food) && !mealAsTime.test(food));
}

const priorMealReference = /^(?:(?:请|麻烦(?:你)?)\s*)?(?:(?:帮|替|给)我\s*)?(?:把\s*(?:它|这个|这(?:一)?顿(?:饭)?|刚才那(?:一)?顿|刚才那(?:一)?餐)\s*)?(?:(?:添加|加|记|录|补记|记录)(?:进(?:去|到)?|入|到|上|下|一下)?\s*(?:(?:我(?:的)?\s*)?(?:饮食(?:日记|日志|记录)?|餐食(?:记录)?|日记|日志)(?:里|里面|中)?|这(?:一)?餐|刚才那(?:一)?顿|刚才那(?:一)?餐)?|(?:给|替)我记)(?:吧|一下)?[。.!！]*$/u;
const explicitMealReference = /进去|饮食|餐食|日记|日志|这(?:一)?餐|这(?:一)?顿|刚才|这(?:一)?个|它/u;
const englishMealReference = /^(?:(?:please|can you|could you|would you|help me)\s+)*(?:log|record|save|add)\s+(?:it|that|this meal|that meal|the last meal)(?:\s+(?:to|in)\s+(?:my |the )?(?:food diary|nutrition log|meal log))?[.!?]*$/iu;

const explicitMealLabels = /早餐|早饭|午饭|中饭|午餐(?!肉)|晚餐|晚饭|加餐|夜宵|宵夜|下午茶|\b(?:breakfast|lunch|dinner|supper|snack)\b/giu;
const namedMealReference = /^(?:(?:请|麻烦(?:你)?|帮我|替我|给我|把)\s*)*(?:(?:这(?:一)?(?:个|份|顿|餐)?|那个|刚才的?|上面(?:的|那(?:一)?顿)?|上一(?:餐|顿))(?:[早午晚][餐饭]|加餐|餐食|饭)?)(?:\s*也)?\s*(?:补记|记录|记|添加|加|录|写|存|放)(?:\s*(?:进(?:去|到)?|入|到|下|上|一下))?(?:\s*(?:我的?)?(?:饮食(?:记录|日记|日志)?|日记|日志)(?:里|里面|中)?)?(?:吧|一下)?$/u;
const supplementClause = /(?:再(?:加|补记|补上)|另外(?:再)?(?:加|补记|吃了|喝了)|顺便(?:加|补记)|还(?:吃了|喝了)|also (?:add|log|record|had|ate|drank))\s*(?:上|入)?\s*([\s\S]+)$/iu;

export function statedMealType(text: string): "早餐" | "午餐" | "晚餐" | "加餐" | undefined {
  // 晚饭吃了午饭剩下的鸡肉 is one dinner.
  const normalized = text.normalize("NFKC").toLowerCase();
  const labels = [...normalized.matchAll(explicitMealLabels)]
    .filter(({ 0: label, index }) => !/^(?:时)?(?:剩|没吃完|打包|多)[^,，。]{0,6}的/u.test(normalized.slice(index + label.length)));
  return labels.length ? mealTypeOf(labels[labels.length - 1][0]) : undefined;
}

const correction = /不对|不是|说错|记错|改成|应该是|更正/u;
const mealClause = new RegExp("^(?:然后|还有|再)?(?:我(?:自己)?)?(?:的)?(?:" + pastTime + "的?)?\\s*(早餐|早饭|午饭|中饭|午餐(?!肉)|晚餐|晚饭|加餐|夜宵|宵夜|下午茶)\\s*(?:我)?(?:是|:|就?[吃喝](?:了|的)?|\\s|[^,，。;；\\n]*[一二两三四五六七八九十半\\d])", "u");

/** The meals that one message reports with their own food, as in 早餐吃了鸡蛋，午饭吃了面. */
export function separateMeals(text: string) {
  const normalized = text.normalize("NFKC");
  if (correction.test(normalized)) return new Set<string>();
  return new Set(normalized.split(/[,，。;；!！\n]/u).flatMap((clause) => {
    const label = clause.trim().match(mealClause)?.[1];
    return label ? [mealTypeOf(label)] : [];
  }));
}

function mealTypeOf(label: string): "早餐" | "午餐" | "晚餐" | "加餐" {
  if (/早|breakfast/u.test(label)) return "早餐";
  if (/午[饭餐]|中饭|lunch/u.test(label)) return "午餐";
  if (/晚|dinner|supper/u.test(label)) return "晚餐";
  return "加餐";
}

function mealReference(text: string) {
  const reference = text.replace(/[，,。！.!\s]+$/u, "")
    .replace(/(?:[,，。\s]+)?(?:我\s*)?(?:(?:已经|早就|刚刚|刚才|确实)\s*)[吃喝](?:过|完)?了$/u, "")
    .replace(/[，,。！.!\s]+$/u, "");
  return englishMealReference.test(reference) || namedMealReference.test(reference) ||
    (explicitMealReference.test(reference) && priorMealReference.test(reference));
}

export function reportedMealSupplement(text: string) {
  const request = text.normalize("NFKC").trim();
  if (noMealWrite.test(request) || mealHypothetical.test(request) || otherPeopleMeal.test(request) || mealReportDiscussion.test(request)) return;
  const match = request.match(supplementClause);
  if (!match || !/\p{L}/u.test(match[1]) || nonFoodObject.test(match[1])) return;
  const lead = request.slice(0, match.index).replace(/[，,。！.!\s]+$/u, "");
  if (lead && lead !== "我" && !mealReference(lead)) return;
  return match[0];
}

export function asksToAddReportedMeal(text: string) {
  const request = text.normalize("NFKC").trim();
  if (noMealWrite.test(request) || mealHypothetical.test(request) || otherPeopleMeal.test(request)) return false;
  const supplement = reportedMealSupplement(request);
  return mealReference(supplement ? request.slice(0, -supplement.length) : request);
}

export function continuesMealLogging(text: string) {
  const reply = text.normalize("NFKC").trim();
  if (cancelsMealLogging(reply) || noMealWrite.test(reply) || mealHypothetical.test(reply) || otherPeopleMeal.test(reply) || /[?？]|(?:怎么|如何|建议|应该|能吃|适合吃|值不值|是什么|多少热量|热量多少|吗[。.!！]?$)/u.test(reply)) return false;
  if (!mealNoun.test(reply) && /(?:训练|体重|锻炼|运动|健身|卧推|深蹲|硬拉|心率|步数|跑步|\b(?:workout|exercise|weigh|training)\b)/iu.test(reply)) return false;
  return /^(?:就这些|就那两样|就这(?:些|两样)|只有这些|没(?:有)?别的(?:了)?|没(?:有)?其他(?:的)?(?:了)?|对(?:的)?|是的|嗯|好(?:的)?|确认|没错|对了|可以|按(?:常见|估算)|就按|that['’]s (?:all|it)|yes|correct)(?:[。.!！\s]|$)/iu.test(reply) ||
    /(?:[早午晚][餐饭]|加餐|中午|今早|上午|下午|晚上|昨[天晚]|前[天晚]|天前|(?:周|星期|礼拜)[一二三四五六日天]|今天|刚才|刚刚|吃(?:了|的)|喝(?:了|的)|\d{1,4}[年月日号\-/]|[一二两三四五六七八九十半\d]+\s*(?:个|枚|杯|碗|勺|份|块|包|克|毫升)|\b(?:breakfast|lunch|dinner|snack|today|yesterday|grams?|ml)\b)/iu.test(reply);
}
