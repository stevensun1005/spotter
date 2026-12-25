import { hasCompletedWorkout, sessionTotals } from "@/features/training/model";
import { dateSchema, offsetDate, weekdayIndex } from "@/shared/dates";
import type { TrainingEntry } from "@/shared/state";

const trainingTopic = /训练|锻炼|健身|运动|举铁|打卡|练(?:了|过|几|多久|多少)|\b(?:workouts?|training|exercise|lifting|check.in)\b/iu;
const statistics = /统计|汇总|记录|总结|回顾|练(?:了|过|几|多久|多少)|(?:几|多少)\s*(?:次|组|天)|多久|时长|容量|总组数|\b(?:stats|statistics|summary|totals?|logged|how (?:many|much|long))\b/iu;
const otherIntent = /搭子|朋友|家人|别人|他人|她的|他的|对比|比较|怎么办|怎么练|计划|应该|建议|适合|合适|推荐|导出|下(?:周|个月)|明天|还能|能练|可以(?!帮|看|查|告诉|给我|总结|统计|汇总)|需要(?!本|这|上|今|昨|看|查)|要练|该练|一般|通常|最好|怎样|如何|为什么|\b(?:friends?|partner|family|someone|their|his|her|compare|versus|should|recommend|plan|export|tomorrow|next (?:week|month))\b/iu;
// The totals of all training do not answer a question about one muscle, exercise or kind of training, or about an average.
const onePart = /胸|背|肩|腿|臀|手臂|二头|三头|腹|核心|斜方|前臂|上身|下身|上肢|下肢|卧推|推举|推胸|深蹲|硬拉|划船|飞鸟|弯举|引体|下拉|臂屈伸|俯卧撑|平板|平举|卷腹|弓步|动作|力量|有氧|跑|骑|单车|游泳|椭圆|爬坡|爬楼|瑜伽|拉伸|hiit|\b(?:chest|upper back|lower back|shoulders?|legs?|glutes?|arms?|biceps|triceps|abs|core|calves|bench|squats?|deadlifts?|rows?|press|pull.?ups?|push.?ups?|cardio|runs?|running|cycling|swim(?:ming)?|yoga)\b/iu;
const otherShape = /平均|每(?:周|个?月|天|次|日)|哪(?:天|次|周|个月)|最(?:多|少|长|短|重|大|高|好|久)|第一次|连续|\b(?:average|per (?:week|month|day|session)|each (?:week|month|day)|most|longest|heaviest|best|streak)\b/iu;
// Without a supported period, these ask about another one than this week.
const otherPeriod = /一共|总共|累计|历史|所有|全部|至今|以来|从来|半年|季度|(?:\d+|[一两二三四五六七八九十]+|几)\s*个?(?:周|星期|礼拜|月)(?![一二三四五六日天])|春节|国庆|圣诞|元旦|假期|暑假|寒假|\b(?:so far|ever|all.time|in total|quarter|half|since)\b/iu;
const counted = /(?:练|做|跑|骑|游|打卡|训练|锻炼|健身|运动)\s*(?:了|过)\s*(?:几|多少|多久)|了\s*(?:几|多少|多久)|平均|统计|汇总|容量|时长|总组数|\b(?:stats|statistics|totals?|summary|how (?:many|much|long) .*\b(?:did|have) i)\b/iu;
// 运动多久才有效 asks for advice. Without a period, only words like these ask for the records.
const ownRecords = /了|过|统计|汇总|记录|总结|回顾|\b(?:did|have|my|stats|statistics|summary|totals?|logged)\b/iu;
/** Shown instead of a number that answers another question. */
const onlyTotals = {
  zh: "这里只能按日期汇总全部训练，例如「本周训练统计」「上个月训练了多久」。单个动作、肌群和其他时间段，请到「统计」页查看。",
  en: "Here I can only total all training for a day, this or last week, this or last month, or the last days. For one exercise, a muscle or another period, open the 统计 page.",
};
const formatDate = (from: string, to: string, english: boolean) =>
  from === to ? from : `${from}${english ? " to " : " 至 "}${to}`;

function activityRange(message: string, today: string) {
  const dates = message.match(/\b\d{4}-\d{2}-\d{2}\b/g) ?? [];
  const [fromDate, toDate = fromDate] = dates;
  if (fromDate && toDate) {
    const from = fromDate;
    const to = toDate;
    if (dates.length > 2 || !dateSchema.safeParse(from).success || !dateSchema.safeParse(to).success ||
      from > to || Date.parse(to) - Date.parse(from) >= 366 * 86_400_000) return;
    return { from, to };
  }

  if (/上上(?:周|星期|个?月)|(?:本|这|上)(?:周|星期)(?:[二三四五六日天]|一(?!共))|\b(?:last|this) week(?: on)? (?:mon|tues|wednes|thurs|fri|satur|sun)day\b/iu.test(message)) return;
  const lastWeek = /上(?:周|星期)|\blast week\b/iu.test(message);
  const thisWeek = /(?:本|这)(?:一个?)?(?:周|星期)|\bthis week\b/iu.test(message);
  const lastMonth = /上个?月|\blast month\b/iu.test(message);
  const thisMonth = /(?:本|这个|这一个)月|\bthis month\b/iu.test(message);
  const yesterday = /昨天|昨日|\byesterday\b/iu.test(message);
  const recent = message.match(/(?:最近|过去|近)\s*(\d{1,3}|七|三十)\s*天|\b(?:last|past)\s+(\d{1,3})\s+days\b/iu);
  // 近一周 and 最近一个月 are the last days up to today, not the calendar week.
  const recentSpan = /(?:最近|过去|近)(?:这)?[一1]个?(?:周|星期|礼拜|月)/u.exec(message)?.[0];
  const named = /今天|今日|\btoday\b/iu.test(message);
  if ([lastWeek, thisWeek, lastMonth, thisMonth, yesterday, Boolean(recent), Boolean(recentSpan), named].filter(Boolean).length > 1) return;
  if (lastWeek || thisWeek) {
    const from = offsetDate(today, -weekdayIndex(today) - (lastWeek ? 7 : 0));
    return { from, to: lastWeek ? offsetDate(from, 6) : today };
  }
  if (lastMonth || thisMonth) {
    const start = today.slice(0, 7) + "-01";
    const to = lastMonth ? offsetDate(start, -1) : today;
    return { from: to.slice(0, 7) + "-01", to };
  }
  if (recent) {
    const days = recent[1] === "三十" ? 30 : recent[1] === "七" ? 7 : Number(recent[1] ?? recent[2]);
    if (days < 1 || days > 366) return;
    return { from: offsetDate(today, 1 - days), to: today };
  }
  if (recentSpan) return { from: offsetDate(today, recentSpan.endsWith("月") ? -29 : -6), to: today };
  if (yesterday) {
    const day = offsetDate(today, -1);
    return { from: day, to: day };
  }
  // 今天一共 is about today. 到今天一共 is about everything so far.
  if (named && !/[到至]\s*(?:今天|今日)|从|以来|历史|\b(?:since|until|up to)\b/iu.test(message)) return { from: today, to: today };
  if (otherPeriod.test(message)) return "other";
  // Keep unsupported date phrases out of the local lookup.
  if (/(?:\d{1,2}|[一二三四五六七八九十]+)(?:月|号|日)|(?:前天|去年|今年|过去|最近)|\b(?:year|weeks|months|days ago)\b/iu.test(message)) return;
  if (named || !ownRecords.test(message)) return;
  return { from: offsetDate(today, -weekdayIndex(today)), to: today };
}

export type ActivitySummary = {
  reply: string;
  from: string;
  to: string;
  english: boolean;
  totals: { sessions: number; days: number; minutes: number; sets: number; volume: number };
};

export function readActivitySummary(message: string, contextDate: string, records: readonly TrainingEntry[], owner: string): ActivitySummary | string | undefined {
  const question = message.normalize("NFKC");
  if (!owner || !trainingTopic.test(question) || !statistics.test(question) || otherIntent.test(question) ||
    !dateSchema.safeParse(contextDate).success) return;
  const range = activityRange(question, contextDate);
  const english = !/\p{Script=Han}/u.test(question);
  if (range === "other" || onePart.test(question) || otherShape.test(question)) {
    return counted.test(question) ? onlyTotals[english ? "en" : "zh"] : undefined;
  }
  if (!range) return;

  const { from, to } = range;
  const days = new Set<string>();
  let sessions = 0;
  let minutes = 0;
  let sets = 0;
  let volume = 0;
  for (const { kind, owner: recordOwner, data } of records) {
    if (kind !== "log" || recordOwner !== owner || data.date < from || data.date > to ||
      data.date > contextDate || !hasCompletedWorkout(data)) continue;
    const totals = sessionTotals(data);
    days.add(data.date);
    sessions++;
    minutes += data.minutes;
    sets += totals.sets;
    volume += totals.volume;
  }

  const period = formatDate(from, to, english);
  const load = new Intl.NumberFormat(english ? "en-CA" : "zh-CN", { maximumFractionDigits: 1 }).format(volume);
  const reply = english
    ? sessions ? `Completed training · ${period}\n${sessions} ${sessions === 1 ? "session" : "sessions"} across ${days.size} ${days.size === 1 ? "day" : "days"} · ${minutes} min · ${sets} ${sets === 1 ? "set" : "sets"} · ${load} kg volume`
      : `No completed workouts recorded for ${period}.`
    : sessions ? `${period} 的已完成训练\n${sessions} 次 · ${days.size} 天 · ${minutes} 分钟 · ${sets} 组 · 容量 ${load} kg`
      : `${period} 暂无已完成的训练记录。`;
  return { ...range, reply, english, totals: { sessions, days: days.size, minutes, sets, volume } };
}
