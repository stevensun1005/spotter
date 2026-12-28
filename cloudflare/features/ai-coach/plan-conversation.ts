import { dateSchema, offsetDate, weekdayIndex } from "@/shared/dates";
import type { Plan } from "@/features/plans/model";
import { spokenNumber } from "@/shared/spoken";

export type DraftWindow = { date: string; draftDays: number };

// 牛奶换成豆浆 and 昵称改成小林 are about something else than the draft.
const otherSubject = /[早午晚中][餐饭]|加餐|夜宵|宵夜|饮食|奶|豆浆|咖啡|麦片|米饭|蛋白粉|昵称|头像|名字|单位|提醒|体重|目标/u;

/** `mealSince`: a meal was logged after the draft, so 鸡蛋去掉 without 把 may be about that meal. */
export function asksToReviseDraft(message: string, mealSince = false) {
  const text = message.normalize("NFKC").trim().toLowerCase();
  if (/^(?:先不|暂时不|不|别|不用|为什么|怎么|如何|怎样|what|why|how)/u.test(text)) return false;
  if (!mealSince && !otherSubject.test(text) && /^(?!我|今天|昨天)[^,，。;；?？!！了]{1,10}?(?:挪到|移到|去掉|删掉|换成|改成)/u.test(text)) return true;
  return /^(?:请|能不能|可以|麻烦|帮我|给我|我想|我希望|想|把|将|这(?:次|个|份|套)(?:训练|计划|动作)?[，, ]?)*\s*(?:把.+?(?:换(?:成|为)|改(?:成|为|到)|替换|去掉|删掉|移到|挪到|放到)|(?:换成|改成|改一下|改到|调整|替换|取消|去掉|删掉|去除|加上|新增|增加|减掉|减少|缩短|延长|移到|挪到|简单一点|轻松一点|短一点|再(?:少|多|轻|短|长)一点)|change\b|swap\b|replace\b|remove\b|add\b|adjust\b|make it\b|move\b)/u.test(text);
}

const numeral = "[\\d一二两三四五六七八九十]{1,3}";
const range = numeral + "(?:\\s*(?:-|~|到|至|或)\\s*" + numeral + ")?";
const week = "(?:周|星期|礼拜)";
// 每周4天, 一周练3-4天 and 4 days a week say how often, not how long. 一周 itself still is a length.
const frequency = new RegExp(`每(?:个|一)?${week}[^,，。;；\\n]{0,8}?${range}\\s*(?:天|次|练|节|堂|回)?|` +
  `(?<=[一两1-4]\\s*个?${week}[^,，。;；\\n]{0,6}?)${range}\\s*(?:天|次|节|堂)|${range}\\s*天\\s*(?:每|一)${week}|` +
  `练\\s*${numeral}\\s*天?\\s*[,，]?\\s*(?:休|歇)(?:息)?\\s*${numeral}\\s*天?|(?:每隔?|隔)\\s*${numeral}\\s*天|每?隔(?:一)?天|` +
  "\\bevery\\s+\\d{1,2}\\s*days?\\b|\\b\\d{1,2}(?:\\s*(?:-|to|or)\\s*\\d{1,2})?[\\s-]*(?:days?|times|x|sessions?|workouts?)\\s*(?:a|per|each|every|\\/)\\s*week\\b", "gu");
// 第3天 names a session, 休息了10天 or 两周没练 is time that has gone by, and 还有八周比赛 or 10天后出差 is the time until something else.
const notLength = new RegExp(`第\\s*${numeral}\\s*(?:天|${week}|个${week}|次|节|堂|组)|\\b(?:day|week)\\s*\\d{1,2}\\b|` +
  `(?:了|过去|最近|近|没练|没动|没去|没训练)\\s*(?:快|大概|大约|将近|差不多|整整)?\\s*${numeral}\\s*(?:天|个?${week})(?:了|多)?|` +
  `(?:还有|还剩|距离?[^,，。;；\\n]{0,8}?|受伤|停练|已经)\\s*(?:了|快|大概|大约)?\\s*${numeral}\\s*(?:天|个?${week}|个月)(?:了|多)?|` +
  `${numeral}\\s*(?:天|个?${week})(?:以?前|没|不练|未)|${numeral}\\s*(?:天|个?${week}|个月)(?:之|以)?后`, "gu");
const starting = /(?:今天|明天|后天|\d\s*[日号]?|\d{4}-\d{2}-\d{2})\s*(?:开始|起(?!床))|(?:starting|from|beginning)\s+(?:on\s+)?(?:today|tomorrow|20\d{2})/u;

/** 1月5日, 1月5日到11日 and 28号, when the day is in the coming weeks. */
function spokenPlanDates(text: string, today: string) {
  const soon = (month: number, day: number) => [0, 1].map((later) => [Number(today.slice(0, 4)) + later, month, day]
    .map((part) => String(part).padStart(2, "0")).join("-"))
    .find((date) => dateSchema.safeParse(date).success && date >= today && date <= offsetDate(today, 90));
  const thisMonth = Number(today.slice(5, 7));
  return [...text.matchAll(/(?:(?<!\d)(\d{1,2})\s*月\s*)?(?<![\d第])(\d{1,2})\s*[日号](?:\s*(?:到|至|-|~)\s*(?:(\d{1,2})\s*月\s*)?(\d{1,2})\s*[日号])?/gu)]
    .flatMap(([, month, day, toMonth, toDay]) => {
      const from = month ? soon(Number(month), Number(day)) : soon(thisMonth, Number(day)) ?? soon(thisMonth % 12 + 1, Number(day));
      const to = from && toDay ? soon(Number(toMonth ?? from.slice(5, 7)), Number(toDay)) : undefined;
      return [from, to].filter((date) => date !== undefined);
    });
}

export function draftWindowFor(message: string, today: string, previous?: DraftWindow, priorPlans?: readonly Plan[]): DraftWindow {
  const said = message.normalize("NFKC").toLowerCase();
  const weekly = said.match(frequency) !== null;
  const text = said.replace(frequency, " ").replace(notLength, " ");
  const dates = [...(text.match(/(?<!\d)20\d{2}-\d{2}-\d{2}(?!\d)/g) ?? []).filter((date) => dateSchema.safeParse(date).success),
    ...spokenPlanDates(text, today)].sort();
  const nextWeek = /(?:下周|下星期|下礼拜|next week)/u.test(text);
  const relativeDay = /(?:后天|day after tomorrow)/u.test(text) ? 2
    : /(?:明天|tomorrow)/u.test(text) ? 1
    : !nextWeek && /(?:今天|今日|今晚|today|tonight)/u.test(text) ? 0 : undefined;
  const mentionedDate = dates[0] ?? (relativeDay === undefined
    ? nextWeek ? offsetDate(today, 7 - weekdayIndex(today)) : undefined
    : offsetDate(today, relativeDay));
  const weeks = text.match(/(?<![\d-])(\d{1,2})\s*(?:周|个星期|个礼拜|weeks?\b)|(?<![一二两三四五六七八九十周期拜])([一二两三四五六七八九十]{1,3})\s*(?:周|个星期|个礼拜)(?![一二三四五六日天])/u);
  // A draft holds four weeks at most.
  const months = /[1-9一两二三]\s*个月的?\p{Script=Han}{0,6}(?:计划|方案|安排)/u.test(text);
  const weekCount = months ? 4 : weeks ? Math.min(4, spokenNumber(weeks[1] ?? weeks[2])) : 0;
  // While a draft is discussed, 4天 usually means days of training. Only a stated length, or more days than a week has, changes the window then.
  const length = text.match(previous ? /(?:接下来|未来|往后|连续|缩短(?:到|成|为)|缩(?:到|成)|延长(?:到|成|为)|\bnext)\s*(\d{1,2})\s*(?:天|days?\b)|(?<![\d-])([89]|[1-9]\d)\s*(?:天|days?\b)/u
    : /(?<![\d-])(\d{1,2})\s*(?:天|days?\b)/u);
  const days = length?.[1] ?? length?.[2];
  const span = weekCount ? weekCount * 7 : days ? Math.max(1, Math.min(28, Number(days))) : undefined;
  const date = mentionedDate ?? previous?.date ?? today;
  const singleSession = !weekly && !starting.test(text) && (previous && !mentionedDate ? false
    : relativeDay !== undefined || dates.length === 1 || /(?:一堂|一次|一节|one session|one workout)/u.test(text));
  const draftDays = span ?? (singleSession ? 1 : nextWeek ? 7 : previous?.draftDays ?? 7);
  const canCarryOldDates = mentionedDate && priorPlans?.length && !/(?:全部|所有|整份|整套|entire|all sessions)/u.test(text);
  const candidates = [date, offsetDate(date, draftDays - 1), ...dates, ...(canCarryOldDates ? priorPlans.map((plan) => plan.date) : [])].sort();
  const start = candidates[0];
  const end = candidates[candidates.length - 1];
  if (end > offsetDate(start, 27)) return { date, draftDays };
  const difference = Math.round((Date.parse(end) - Date.parse(start)) / 86_400_000);
  return { date: start, draftDays: difference + 1 };
}
