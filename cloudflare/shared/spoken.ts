import { offsetDate, weekdayIndex, weekdays } from "./dates";

const digits: Record<string, number> = { 零: 0, 一: 1, 二: 2, 两: 2, 三: 3, 四: 4, 五: 5, 六: 6, 七: 7, 八: 8, 九: 9 };

/** A regular expression source for the numbers `spokenNumber` reads. */
export const spokenNumeral = "(?:\\d+(?:\\.\\d+)?|[零一二两三四五六七八九十百]+|半)";

/** Reads 30, 三十, 二十五, 两百五十, 一百五 (150) and 半. */
export function spokenNumber(text: string) {
  if (/^\d/.test(text)) return Number(text);
  if (text === "半") return 0.5;
  let total = 0;
  let digit: number | undefined;
  for (const character of text) {
    if (character === "百" || character === "十") {
      total += (digit ?? 1) * (character === "百" ? 100 : 10);
      digit = undefined;
    } else digit = digits[character];
  }
  if (digit === undefined) return total;
  return total + digit * (/百[一二两三四五六七八九]$/u.test(text) ? 10 : 1);
}

/**
 * A month and day without a year. In the first weeks of a year, 12月31日 means the one just past.
 * Any other date after `today` stays in this year, so the caller can ask about it.
 */
export function monthDay(month: number, day: number, today: string) {
  const rest = "-" + String(month).padStart(2, "0") + "-" + String(day).padStart(2, "0");
  const thisYear = today.slice(0, 4) + rest;
  const lastYear = String(Number(today.slice(0, 4)) - 1) + rest;
  return thisYear > today && lastYear >= offsetDate(today, -90) ? lastYear : thisYear;
}

const count = "[0-9一二两三四五六七八九十]{1,3}";
// 24号中午, 24号，: a bare number names a day only where a sentence goes on about a day. 2号套餐 and 1号蛋白粉 are names.
const afterDay = "(?=\\s*(?:$|[\\s,，。.;；!！?？、~]|[和跟到在的我也就还又是早晚夜吃喝练训补记]|那天|当天|中午|上午|下午|午[餐饭]|傍晚|凌晨|睡前|运动|加餐))";
/**
 * Days that can be placed on the calendar: 大前天, 昨晚, 3天前, 上周五, 周三, 24号, 12月24日, 去年12月31日, 2026-12-24.
 * Use it with matchAll and pass each match to `spokenDay`.
 */
export const spokenDays = new RegExp([
  "(?<year>[12]\\d{3})\\s*[-年]\\s*(?<fullMonth>\\d{1,2})\\s*[-月]\\s*(?<fullDay>\\d{1,2})\\s*[日号]?",
  "(?<yearWord>[去今]年)?\\s*(?<month>" + count + ")\\s*月\\s*(?<day>" + count + ")\\s*[日号]?",
  "(?<daysAgo>" + count + ")\\s*天前",
  "(?<relative>大前|(?<![睡饭餐练训])前)[天晚]|(?<near>[昨今])[天日晚早夜]",
  "(?:(?<week>(?<!上)上|[这本])个?|(?<![每上下这本个" + "0-9一二两三四五六七八九十]))(?:周|星期|礼拜)(?<weekday>[一二三四五六日天])(?!福)",
  "(?<dayOfMonth>" + count + ")\\s*[号日]" + afterDay,
].join("|"), "gu");

/** Words for a day that nobody can place without asking. */
export const vagueDay = /前几天|前阵子|那天|周末|(?:上上|上|下)个?(?:周|星期|礼拜|月)(?![一二三四五六日天])|(?:上上|下)个?(?:周|星期|礼拜)/u;
export const futureDay = /大?后天|明[天日早晚]/u;

/** The date of one `spokenDays` match, for something that already happened. A day that cannot be right stays after `today`. */
export function spokenDay(match: RegExpMatchArray, today: string) {
  const { year, fullMonth, fullDay, yearWord, month, day, daysAgo, relative, near, week, weekday, dayOfMonth } = match.groups ?? {};
  const pad = (value: string | number) => String(value).padStart(2, "0");
  if (year) return year + "-" + pad(fullMonth) + "-" + pad(fullDay);
  if (month) {
    const date = monthDay(spokenNumber(month), spokenNumber(day), today);
    return yearWord ? Number(today.slice(0, 4)) - Number(yearWord === "去年") + date.slice(4) : date;
  }
  if (daysAgo) return offsetDate(today, -spokenNumber(daysAgo));
  if (weekday) {
    const index = weekdays.indexOf(weekday === "天" ? "日" : weekday);
    const behind = weekdayIndex(today) - index;
    // 周三 is the latest Wednesday that has come. 上周三 is the one of last calendar week.
    return offsetDate(today, week === "上" ? -behind - 7 : week ? -behind : -((behind + 7) % 7));
  }
  if (dayOfMonth) {
    const number = spokenNumber(dayOfMonth);
    if (number <= Number(today.slice(8))) return today.slice(0, 8) + pad(number);
    return offsetDate(today.slice(0, 8) + "01", -1).slice(0, 8) + pad(number);
  }
  return offsetDate(today, relative === "大前" ? -3 : relative ? -2 : near === "昨" ? -1 : 0);
}
