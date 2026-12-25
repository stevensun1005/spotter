import productHelp from "@/shared/product-help.json" with { type: "json" };
import { asksForTrainingPlan, asksToLogMeal, reportsEatenMeal } from "./chat-intent";

// What someone does with a screen or a record. 改善, 看待, 开始 and 加重 are about training itself.
const interfaceVerb = "打开(?!胸|髋|肩|背)|找|看(?!待|出|法|作|成|起来)|查|改(?!善|进|变)|修改|更改|更换|编辑|注销|重新(?=看|打开|登录|连接|绑|导入|授权)|换|设|开(?!始|胸|肩|髋|背)|关(?!节|注)|进(?!步)|点|新建|创建|建(?!议)|添加|加(?!重|强|速|量|大|进)|" +
  "删|移除|记(?!住)|写(?!出|[^,，。;?!]{0,8}计划)|填(?!满|补)|输入|收藏|排序|调整动作|(?:开始|结束|暂停|继续)(?:今天的?|自由)?训练|导|倒入|粘贴|下载|上传|拍|扫|管理|操作|切换|绑|解绑|解除|连(?!续)|断开|登录|退出|保存|存|复制|分享|约(?!束)|邀请|接收|接受(?=教练|计划|邀)|通过|举报|拉黑|隐藏|撤销|取消|恢复|备份|授权|同步|顺延|移动|请假|打卡|用(?=ai|模板)|买(?=会员)|补(?:记|录|打卡|昨天)|标(?!准)|替换|搜索|置顶|更新|反馈|联系(?!紧)";
// 训练计划在哪 and 在哪里改昵称 look for an entry. 区别在哪, 哪里不合理 and 练哪里 do not.
const location = new RegExp("(?<!(?:(?<!好友的)区别|不同|差别|差异|问题|原因|毛病|优势|好处|坏处|意义|关键|重点|(?<!偏)好|错|差|(?<![享打])卡|(?<![导退])出|放|吃|住|痛|疼|酸|伤|弱|强|到)在?|(?<!教)练)哪(?:里|儿)?(?![个一种些天组])" +
  `\\s*(?:可以|才能|能够|能)?\\s*(?:(?:${interfaceVerb})|[啊呀呢吗嘛]?\\s*(?:[?!.,，;]|$))` +
  // 哪里有官方模板 asks for a page. 哪里有问题 does not.
  "|哪(?:里|儿)有(?!问题|不|毛病|错|差|进步|缺|漏|待|改进|可以|需要|点|些|没|疼|痛|伤|感觉|卖|低|高|改善)" +
  "|使用引导|新手引导|怎么点|哪[个一]页|(?:入口|教程|路径)(?:在|是|呢|[?.!]|$)|\\b(?:where|walk me through|step by step)\\b", "u");
// 怎么样 asks for an opinion.
const how = /怎么(?!样|办|回事)|如何|怎样(?!\s*(?:[?!.]|$))|教我|\b(?:how|show me how)\b/u;
const howToOperate = new RegExp(`(?:怎么(?!样|办|回事)|如何|怎样|教我)\\s*(?:才能|可以|能)?\\s*(?:把[^,，?。]{1,14}?)?(?:${interfaceVerb})`, "u");
// Words that ask for training advice even when the sentence names something in the app.
const advice = /坚持|该怎么|新手|零基础|小白|没基础|初学|多久|几[次组天]|多少|合理|科学|正确|标准|有效|比较好|最好|更(?![换改新])|姿势|发力|高低|准[?。]*$|疼|痛|受伤|不适|没有[^,，。;?!]{0,6}(?:器械|器材|杠铃|哑铃|时间|力气|感觉|效果|基础)|区别|原因/u;
// 划船机怎么用 is about the machine.
const gymMachine = /(?:器械|划船机|椭圆机|跑步机|动感单车|史密斯|龙门架|蝴蝶机|哑铃|杠铃|壶铃|弹力带)[^,，?。]{0,4}(?:怎么|如何|怎样)(?:使)?用|(?:怎么|如何|怎样)(?:使)?用[^,，?。]{0,6}(?:器械|划船机|椭圆机|跑步机|动感单车|史密斯|龙门架|蝴蝶机|哑铃|杠铃|壶铃|弹力带)/u;
// 膝盖不舒服，计划怎么改 and 把训练改成四分化 ask what to train. 计划怎么改日期 and a plain 怎么改计划 ask for the steps.
const reshape = /(?:计划|训练|饮食|动作)[^,，。;?!]{0,4}(?:怎么|如何|怎样)(?:才能|可以|能)?(?:调整|改|换)|(?:怎么|如何|怎样)(?:才能|可以|能)?(?:把[^,，。;?!]{0,6}(?:计划|训练|饮食|动作)[^,，。;?!]{0,4}(?:调整|改|换)|(?:调整|改|换)[^,，。;?!]{0,6}(?:计划|训练|饮食|动作))/u;
const appChange = /日期|时间|哪天|名字|名称|标题|昵称|头像|顺序|模板|删|顺延|移动|挪|改到|换到|改期|休息日|共享|备注|目标|记录|[记写填排输选]错/u;
const plainWords = /(?:今天|明天|昨天|本周|这周|下周)的?|我的?|自己|想|要|请问|请|麻烦|这个|那个|这份|一下|已经|保存|排好|的|了|呢|啊|呀|吗|[\s,，。;?!.]/gu;
const reshapesTraining = (text: string) => reshape.test(text) && !appChange.test(text) &&
  (/(?:改|换)(?:成|为)/u.test(text) || text.replace(reshape, "").replace(/计划|训练|饮食|动作/gu, "").replace(plainWords, "").length > 1);
const appName = /(?:训练搭子|这个\s*(?:软件|应用|app)|应用里|软件里|app\s*[里内上]|网页版|苹果手表版)|\b(?:spotter|(?:this|the) app|in app|the website)\b/u;
const uiAction = /(?:使用|打开|进入|切换|找到|查看|查询|添加|导入|导出|连接|绑定|同步|授权|设置|修改|更改|分享|关闭|开启|删除|提醒|记录|记餐|记下|记(?:早餐|午餐|晚餐|饮食|体重|饭|水|训练)|补记|补录|补打卡|屏幕常亮|锁屏|字体|字号|取消|停用|管理|发给|编辑|新增|保存|退出|注销账号|手动填写营养目标|打卡|打气|拍照|查找|找(?:动作|搭子|好友|计划|入口)|看(?!待|出|法|作|成|起来)|加(?:好友|搭子|计划|食物|器械|备注)|(?:开|关)(?:通知|推送)|(?:改|换)(?:昵称|头像|名字|用户名|tag|日期|训练日期|备注)|复制\s*(?:提示词|prompt|连接令牌)|改(?:个人)?模板|上传(?:动作\s*)?gif|移除(?:动作\s*gif|演示动图|备注)|(?:好友|搭子)备注|开始计时|动作倒计时|拉黑|举报)|\b(?:use|open|find|see|view|check|add|import|export|connect|link|sync|allow|change|edit|share|enable|disable|delete|log|record|save)\b/u;
const shortNavigation = /(?:怎么|如何|怎样)(?:找|点|加|删|改|设|开|关|用|进|记|看)(?:[啊呀吗呢])?[。.!?]*$/u;
const workoutExerciseAction = /动作齿轮|动作排序|替换动作|(?:a1|计划b|组合|超级组|动作).{0,10}轮换|轮换.{0,4}(?:a1|组合|超级组|动作)|调整(?:组间|某个动作)休息/u;
const coachingQuestion = /(?:如何|怎样|怎么)(?:给自己|为自己|科学地|合理地)?(?:安排|编排|制定|训练|练|增肌|增加|降低|减少|控制|减脂|减肥|改善|提高|选择|计算|评估)|\bhow (?:to |(?:can|do|should) (?:i|we) )?(?:train|build muscle|lose weight|improve|calculate)\b/u;
const genericOverview = /^(?:(?:这个)?(?:app|应用|软件|训练搭子|spotter))?(?:怎么用|怎么使用|如何使用|怎样使用)(?:这个(?:app|应用|软件)|训练搭子|spotter)?$/u;
const appCapabilities = /(?:有什么|有哪些|包含哪些|可以做什么|能做什么|支持什么)(?:功能)?|\bwhat (?:can|does) (?:this|the) app (?:do|support)\b/u;
const productNamePrefix = /训练搭子(?=\s*(?:网(?:页|站)|软件|应用|里面|里|[中内上]|的|app))/gu;
const sentenceEnd = /[?!.。]+$/gu;
const directAction = /^(?:再|就|先|顺便|也|然后|并|还要)?\s*(?:(?:帮|替|给)我|麻烦(?:你)?|请(?:你)?|我(?:要|想让你)|please\b|(?:can|could) you\b)\s*(?:直接\s*)?(?:把|改|换|调整|安排|看看|看一下|分析|加|补记|记|保存|删|导入|修改|更改|生成|create\b|record\b|log\b|save\b|add\b|delete\b|import\b)/u;

function normalize(value: string) {
  return value.normalize("NFKC").toLowerCase().replace(/\s+/gu, " ").trim();
}

function compact(value: string) {
  return value.replace(/\s+/gu, "");
}

// People name the same step with different verbs and extra words. 删掉今天的训练计划 asks for 删除训练计划.
function canonical(value: string) {
  return compact(value).replace(/删除|删掉|移除|去掉/gu, "删").replace(/添加|新增|新建|创建|建立/gu, "加")
    .replace(/修改|更改|编辑|更换/gu, "改").replace(/查看|查询/gu, "看").replace(/扫描/gu, "扫");
}

const extraWords = /(?:今天|明天|昨天|每天|每日|这周|下周|本周)的?|这个|那个|这份|这条|自己的|我的|一下|一个|一份|一条|掉/gu;
// 把计划删了, 计划怎么删 and 计划在哪删 all mean 删计划.
const objectFirst = new RegExp("把([^,，。;?!]{1,14}?)(删|加|改|换|导出|导入|复制|分享|取消|打开|关闭|关|移动|顺延|解绑|绑定|存|保存|隐藏|恢复|备份)", "gu");
const subjectFirst = new RegExp("([^,，。;?!]{1,12}?)(?:怎么|如何|怎样|[在从]?哪(?:里|儿)?)(?:可以|能)?(替换|切换|解除|退出|置顶|收藏|搜索|扫|删|加|改|看|查|换|导出|导入|复制|分享|取消|打开|关闭|关|开|记|写|填|移动|顺延|解绑|绑定|连接|连|存|保存|设置|调整|隐藏|恢复|备份)", "gu");

function searchText(subject: string) {
  const text = canonical(subject);
  const short = text.replace(extraWords, "");
  return [text, short, short.replace(objectFirst, "$2$1"), short.replace(subjectFirst, "$2$1")].join("\n");
}

const topicsByAlias = productHelp.topics
  .flatMap((topic) => [topic.title, ...topic.aliases].map((label) => {
    const alias = normalize(label);
    const pattern = /^[a-z\d][a-z\d -]*[a-z\d]$/u.test(alias)
      ? new RegExp(`\\b${alias.replace(/[- ]+/gu, "[ -]+")}\\b`, "u")
      : undefined;
    return { topic, alias: canonical(alias), label: compact(alias), pattern };
  }))
  .filter(({ alias }) => alias.length > 0)
  .sort((a, b) => b.alias.length - a.alias.length);

const overviewAliases = new Set(productHelp.overviewAliases.map((alias) => compact(normalize(alias)).replace(sentenceEnd, "")));

/** The iPhone app answers most questions itself and asks the server about the rest, so those need its own steps. */
export function productHelpReply(message: string, surface: "web" | "ios" = "web") {
  const question = normalize(message);
  if (!question) return;
  const asksAboutApp = appName.test(question);
  const overviewQuestion = compact(question).replace(sentenceEnd, "");
  const overview = overviewAliases.has(overviewQuestion) || genericOverview.test(overviewQuestion) || asksAboutApp && appCapabilities.test(question);
  const hasNavigation = (part: string) => location.test(part) || shortNavigation.test(part) ||
    how.test(part) && (uiAction.test(part) || workoutExerciseAction.test(part)) || howToOperate.test(part);
  if (!overview && (!hasNavigation(question) || !asksAboutApp && (gymMachine.test(question) ||
    !location.test(question) && (coachingQuestion.test(question) || advice.test(question) || reshapesTraining(question))))) return;
  const clauses = question.split(/[。;!?，,\n]+|(?=顺便|也帮我|并帮我|再帮我|然后帮我)/u);
  if (clauses.some((part) => {
    const clause = part.trim();
    return asksToLogMeal(clause) || reportsEatenMeal(clause) || asksForTrainingPlan(clause) || !hasNavigation(clause) && directAction.test(clause);
  })) return;

  const subject = question.replace(productNamePrefix, "");
  const text = searchText(subject);
  const matches = overview ? [] : topicsByAlias.filter(({ alias, pattern }) => pattern ? pattern.test(subject) : text.includes(alias));
  // 加动作 and 新建动作 are the same length here, so the person's own word decides.
  const match = matches.find(({ alias, label }) => alias.length === matches[0].alias.length && compact(subject).includes(label)) ?? matches[0];
  if (match) {
    const web = match.topic.web?.length && (surface === "web" || /网[页站]|浏览器|\bwebsite\b/u.test(question)) ? match.topic.web : undefined;
    const steps = web ?? match.topic.ios;
    return `「${match.topic.title}」在${web ? "网页版" : "iPhone App"}这样用：\n` +
      steps.map((step, index) => `${index + 1}. ${step}`).join("\n");
  }

  if (!overview && !asksAboutApp) return;
  const examples = productHelp.topics.slice(0, 8).map(({ title }) => `「${title}」`).join("、");
  return overview ? `你可以问我训练搭子的使用方法，例如${examples}。想先了解哪个功能？`
    : `我还没找到这个功能的使用说明。你可以告诉我界面名称，或问我${examples}的入口。`;
}
