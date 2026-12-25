import { measurements } from "../body/measurements";
import { dateSchema } from "../../shared/dates";
import { spokenDay, spokenDays, spokenNumber, spokenNumeral } from "../../shared/spoken";

type WeightDay = { date?: string; dayOffset?: number };
/** `kg` is a number that came without a unit and waits for a yes. */
export type PendingWeight = WeightDay & { dateRequired?: boolean; assumeKg?: boolean; kg?: number };
export type WeightDialogueResult =
  | { kind: "pass"; clearPending: boolean }
  | ({ kind: "ask"; message: string } & PendingWeight)
  | { kind: "cancel"; message: string }
  | ({ kind: "record"; kg: number } & WeightDay);

const weightSubject = /体重|晨重|\b(?:body[ -]?)?weight\b/u;
const chineseWrite = /(?:^|[，,。；;\n:：]\s*)(?:(?:教练|请问|请|麻烦你?|能不能|可不可以|可以|能|想|要|我想|我要|我需要|帮我|给我|替我|为我|帮忙)\s*)*(?:记(?!得|着|住)|登记|录入|存(?:下|一下)|保存|补记|写(?:下|入)|加[入上]|体重打卡|晨重打卡)|(?:帮我|给我|替我|为我|请把|麻烦把)[^，,。；;\n]{0,60}(?:记(?!得|着|住)|登记|录入|保存|补记|写(?:下|入))/u;
const englishWrite = /(?:^|[,.!;\n]\s*)(?:(?:please|can you|could you|would you|help me|i want you to|i need you to|i'd like you to)\s+)*(?:log|record|save|add|track)\b/u;
const cancelRequest = /(?:(?:不要|别|暂不|先不|不用|不必|不想再?)\s*(?:记|录|存|写入)|取消\s*(?:记录|记|录|保存|体重)|\b(?:don't|do not|stop|never)\s+(?:log|record|save|track)\b)/u;
const shortCancel = /^(?:取消|算了|先不用了?|不用了?|先这样|放弃|取消吧|不记了?|不录了?|cancel|never mind|nevermind)[\s。!！.]*$/u;
const otherPerson = /(?:(?:他|她)的?(?:体重|晨重|称重)|(?:女朋友|男朋友|老公|老婆|媳妇|伴侣|朋友|搭子|同事|客户|儿子|女儿|孩子|爸爸?|妈妈?|父亲|母亲)的?(?:体重|晨重|称重)|(?:帮|给|替|为)(?:他|她|我?(?:女朋友|男朋友|老公|老婆|媳妇|伴侣|朋友|搭子|同事|客户|儿子|女儿|孩子|爸爸?|妈妈?|父亲|母亲))\s*(?:记|录|登记|称)|\b(?:his|her|their|someone else's|(?:my )?(?:partner|wife|husband|friend|parent|child)'s)\s+(?:body )?weight\b|\b(?!(?:today|yesterday|morning)'s\b)[a-z][a-z'-]{1,30}'s (?:body )?weight\b|(?:帮|替)(?!我|自己|本人|忙)[\p{L}]{1,8}(?:记|录入|登记)\s*(?:体重|晨重))/u;
// 老婆今天52kg gives her weight. 跟老婆一起称的，我80kg does not.
const otherAmount = /(?:女朋友|男朋友|老公|老婆|媳妇|对象|伴侣|朋友|搭子|同事|客户|室友|儿子|女儿|孩子|爸爸?|妈妈?|父亲|母亲|(?<!其)[他她])(?:[今昨][天日早晚]|刚才|刚刚|现在|早上|晚上|[也的是有刚才]|称(?:了|出来)?|\s)*\d+(?:\.\d+)?\s*(?:kg|公斤|千克|市?斤|磅|lb)/u;
const methodQuestion = /(?:怎么|如何|怎样|在哪[儿里]?)\s*(?:才能?)?\s*(?:记|录|存|看)|\b(?:how|where|why|whether)\b[^?。]*\b(?:log|record|track|save)\b|为什么[^?。]*(?:记录|记)体重/u;
const advice = /(?:该吃|吃多少|目标|理想|想(?:减|降|瘦|增|达到)|(?:正常|合适|健康)吗|算不算|给(?:点|些)?.?建议|如何|怎么|多少才|制定|减肥计划|体重建议|\b(?:target|goal|ideal|advice|recommend|should|healthy|bmi)\b)/u;
const uncertainty = /(?:大概|大约|差不多|也许|可能是|不确定|以上|以下|左右|约\s*\d|\d+(?:\.\d+)?\s*(?:到|至|或者?|[-~～–—])\s*\d|\b(?:roughly|approximately|about|around|maybe|or)\b)/u;
// What people say before the number: 早上空腹80.5, 刚称的80.5, 现在80.5kg.
const lead = "我|体重|晨重|应该|是|的|现在|目前|早上|早晨|上午|中午|下午|晚上|睡前|空腹|起床后?|起来后?|睡醒后?|醒来后?|刚刚|刚才|刚|上[秤称]|(?:电子|体重|体脂)?秤上?|显示|[称测量](?:了|的|出来|一下)*|重|[:,]";
const startsWithAmount = new RegExp("^(?:(?:" + lead + "|大概|大约|约|可能是|i weigh|i am|i'm|it's|[~≈])\\s*)*[+-]?(?:\\d|\\.\\d)", "u");
const bareAmount = new RegExp("^(?:(?:" + lead + ")\\s*)*([+-]?(?:\\d+(?:\\.\\d+)?|\\.\\d+))\\s*(?:空腹|吧|了)?[\\s。!]*$", "u");
// 100kg卧推5次 and 80公斤的人每天该吃多少 do not answer the question about a weight.
const otherTopic = /吗[?!]*$|多少|几[次组下遍]|能(?:推|举|拉|蹲|卧|做)|起步|怎么|是不是|的人|卧推|深蹲|硬拉|推举|划船|弯举|飞鸟|下拉|引体|哑铃|杠铃|\d\s*[x×*]\s*\d|\d\s*(?:点|组|次|个|片|碗|杯|分钟|小时|公里|步|岁|cm|厘米|ml|毫升)/u;
const pounds = new Set(["磅", "lb", "lbs", "pound", "pounds"]);
const jin = new Set(["斤", "市斤"]);
const amountWithUnit = /(?<![\d.+\-])(?<!\d,)([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*(公斤|千克|kg|kgs|kilogram|kilograms|磅|lbs?|pounds?|市斤|斤)(?![a-z])/gu;

const yes = /^(?:是的?|对的?|嗯+|恩|没错|好的?|可以|公斤|千克|kg|yes|yep|yeah|right|correct)[\s。!]*$/u;
// The only number of 记体重72.1 has no unit.
const amountWithoutUnit = /^[^\d]*?(?<![.\-])(\d+(?:\.\d+)?)\s*[了吧]?[\s。!]*$/u;

const weightQuestion = "你称了多少公斤？可以直接回 80.5，用磅或斤时请标出单位。";
const dateQuestion = "这次是哪一天称的？请写明日期和体重，例如 2026-11-24 80.5 kg。";
const cancelled = "已取消这次体重记录。";

// 比昨天轻了 compares two days. It does not say when this weight was measured.
const comparison = /(?:比|较|跟|和|与|同)\s*(?:大?前[天晚]|昨[天日晚早]|上(?:个?(?:周|星期|礼拜|月)|次)(?:[一二三四五六日天])?|之前|以前)(?:的)?(?:比|相比|一样|差不多)?|\b(?:than|compared (?:to|with)) (?:yesterday|last (?:time|week|month))\b/gu;
const daysAgo = new RegExp("(" + spokenNumeral + ")\\s*天(?:以)?前", "u");

const today = /今[天日早晚]|\b(?:today|this morning)\b/u;
const earlierDay = /大?前[天晚]|昨[天日晚早]|\byesterday\b/u;
// 今天补记昨天的体重 is about yesterday.
const recordingToday = /今[天日](?:来|再|才|想|要|请|帮我|给我)*(?:补|记|录)/u;
// 昨天练了腿, 昨天没称 and 明天开始减脂 are about something else. 昨天练完称的 is about this weight.
const otherEvent = /没(?:有)?[称测量]|^(?!.*(?:[称测]|量[了的])).*(?:没|(?:吃|喝|练|跑|睡|玩)(?![完前后])|开始|减脂|聚[餐会]|熬夜|出差|休息|加班|上班|旅[游行]|生病|感冒)/u;
const dayOnly = new RegExp("^\\s*(?:就?是)?\\s*(?:\\d{4}-\\d{1,2}-\\d{1,2}|大?前[天晚]|[昨今][天日晚早]|" + spokenNumeral + "\\s*天(?:以)?前|上?个?(?:周|星期)[一二三四五六日天]|" +
  "(?:\\d{1,2}\\s*月\\s*)?\\d{1,2}\\s*[号日])\\s*(?:早上|早晨|上午|中午|下午|晚上|睡前|空腹)*(?:称|测|量)?的?[\\s。!]*$", "u");

/** The day of the weighing. 昨晚吃了火锅，今早体重81kg names it next to the weight, 记体重80kg，是昨天称的 in a clause of its own. */
function weighingDay(text: string, now?: string) {
  // A space beside a Chinese word parts two things as well: 72.4kg 昨天练了腿. 12 月 24 日 stays one date.
  const clauses = text.replace(/(?<=\d)\s+(?=[年月日号天])|(?<=[年月])\s+(?=\d)/gu, "").split(/[,。;!\n]|(?<=\p{Script=Han})\s+|\s+(?=\p{Script=Han})/u);
  const own = clauses.filter((clause) => weightSubject.test(clause) || clause.search(amountWithUnit) >= 0).flatMap((clause) => dayIn(clause, now) ?? []);
  const days = own.length ? own : clauses.filter((clause) => !otherEvent.test(clause))
    .flatMap((clause) => dayIn(clause, /[称测量补记]/u.test(clause) || dayOnly.test(clause) ? now : undefined) ?? []);
  const same = days.every(({ date, dayOffset, dateRequired }) => date === days[0].date && dayOffset === days[0].dayOffset && dateRequired === days[0].dateRequired);
  return same ? days[0] : { dateRequired: true };
}

/** With `now`, 上周三, 24号 and 12月24日 are placed on the calendar too. */
function dayIn(words: string, now?: string): PendingWeight | undefined {
  const text = now ? words.replace(spokenDays, (...found) => {
    const groups = found.at(-1) as Record<string, string | undefined>;
    return groups.month || groups.weekday || groups.dayOfMonth || groups.year ? " " + spokenDay({ groups } as RegExpMatchArray, now) + " " : found[0] as string;
  }) : words;
  const tokens = [...text.matchAll(/\b\d{4}-\d{1,2}-\d{1,2}\b/gu)].map(([value]) => value);
  if (tokens.length === 1 && dateSchema.safeParse(tokens[0]).success) return { date: tokens[0] };
  if (tokens.length) return { dateRequired: true };
  const ago = text.match(daysAgo);
  if (ago) return { dayOffset: -spokenNumber(ago[1]) };
  if (today.test(text) && earlierDay.test(text) && !recordingToday.test(text)) return { dateRequired: true };
  if (/大前天/u.test(text)) return { dayOffset: -3 };
  if (/(?:前[天晚]|\bday before yesterday\b)/u.test(text)) return { dayOffset: -2 };
  if (/(?:昨天|昨日|昨晚|昨早|\byesterday\b)/u.test(text)) return { dayOffset: -1 };
  if (today.test(text)) return { dayOffset: 0 };
  if (/(?:明天|明早|后天|上次|(?:上|下|这|本)(?:周|星期|月|年)|(?:周|星期)[一二三四五六日天]|前几天|那天|\d{1,2}\s*月\s*\d{1,2}|\d{1,2}\s*[号日](?!常)|\b(?:\d{4}[/.]\d{1,2}[/.]\d{1,2}|\d{1,2}\/\d{1,2})(?=\s|$|的|体重)|\b(?:tomorrow|last (?:time|week|month)|next (?:week|month))\b)/u.test(text)) {
    return { dateRequired: true };
  }
}

/** `now` is the person's own date today. */
export function weightDialogue(message: string, pending: boolean | PendingWeight = false, now?: string): WeightDialogueResult {
  const text = message.normalize("NFKC").toLowerCase().replace(/[’‘]/gu, "'").trim();
  const subject = weightSubject.test(text);
  const explicit = subject && (chineseWrite.test(text) || englishWrite.test(text));
  if ((pending && shortCancel.test(text)) || ((pending || subject) && cancelRequest.test(text))) {
    return { kind: "cancel", message: cancelled };
  }
  if ((pending || subject) && otherPerson.test(text) && /记|录入|登记|\b(?:log|record|save)\b/u.test(text)) {
    return { kind: "cancel", message: "这次只记录你本人的体重。" };
  }
  if ((explicit || typeof pending === "object") && otherAmount.test(text)) return { kind: "cancel", message: "这次只记录你本人的体重。" };
  if (typeof pending === "object" && pending.kg !== undefined && yes.test(text)) {
    const { kg, date, dayOffset } = pending;
    return { kind: "record", kg, ...(date ? { date } : {}), ...(dayOffset === undefined ? {} : { dayOffset }) };
  }
  if ((!pending && !explicit) || methodQuestion.test(text)) return { kind: "pass", clearPending: Boolean(pending) };

  const context: PendingWeight = {};
  if (typeof pending === "object") {
    if (pending.date) context.date = pending.date;
    if (pending.dayOffset !== undefined) context.dayOffset = pending.dayOffset;
    if (pending.dateRequired) context.dateRequired = true;
  }
  const measured = text.replace(comparison, "");
  const named = weighingDay(measured, now);
  const date = named ?? context;
  if (otherPerson.test(text)) {
    return { kind: "cancel", message: "这次只记录你本人的体重。请在你自己的体重记录里填写确认过的数值。" };
  }
  if (advice.test(text)) {
    return explicit
      ? { kind: "ask", message: "请单独发你实测的体重和单位，再记录这次体重。", ...date }
      : { kind: "pass", clearPending: Boolean(pending) };
  }

  if (pending && !subject && otherTopic.test(text.split(/[,。;!\n]/u, 1)[0])) return { kind: "pass", clearPending: true };

  const reply = (now ? measured.replace(spokenDays, "") : measured).replace(daysAgo, "").replace(/\b\d{4}-\d{1,2}-\d{1,2}\b|大前天|前天|昨天|昨日|今日|今天|今早|今晚|昨早|昨晚|\b(?:day before yesterday|today|yesterday|this morning)\b/gu, "").trim();
  const amounts = [...reply.matchAll(amountWithUnit)];
  const bareKg = !amounts.length && typeof pending === "object" && pending.assumeKg
    ? reply.match(bareAmount)?.[1] : undefined;
  const uncertain = uncertainty.test(reply);
  const weighed = /^(?:我(?:现在|刚才|今早|刚)?)?\s*(?:称(?:了|出来是|重是)|测(?:了|出来是))\s*[+-]?\d/u.test(reply);
  const datesAmount = named && (named.dateRequired && amounts.length > 0 || dayOnly.test(measured));
  if (!explicit && !subject && !datesAmount && !startsWithAmount.test(reply) && !weighed && (reply !== "" || !named)) {
    return { kind: "pass", clearPending: Boolean(pending) };
  }
  if (date.dateRequired) return { kind: "ask", message: dateQuestion, dateRequired: true };
  if ((!bareKg && amounts.length !== 1) || uncertain) {
    if (amounts.length > 1 || uncertain) return { kind: "ask", message: "请选择一个确定的实测体重，并带上单位。", ...date };
    const kg = explicit ? Number(reply.match(amountWithoutUnit)?.[1]) : NaN;
    if (kg >= measurements.weight.min && kg <= measurements.weight.max) {
      return { kind: "ask", message: kg + " 是公斤吗？回「是」就记下。用斤或磅时，请连单位再发一次。", ...date, assumeKg: true, kg };
    }
    return { kind: "ask", message: weightQuestion, ...date, assumeKg: true };
  }

  const [, value, unit] = amounts[0] ?? ["", bareKg, "kg"];
  const kg = Number(value) * (pounds.has(unit) ? 0.45359237 : jin.has(unit) ? 0.5 : 1);
  const { min, max } = measurements.weight;
  if (!Number.isFinite(kg) || kg < min || kg > max) {
    return { kind: "ask", message: "请核对数值和单位，体重需要在 " + min + " 到 " + max + " kg 之间。", ...date };
  }
  return { kind: "record", kg: Math.round(kg * 100) / 100, ...date };
}
