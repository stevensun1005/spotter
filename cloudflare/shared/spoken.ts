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

// 24号 is a day unless it names something: 2号套餐, 1号店, 1号蛋白粉, 喝了一杯1号, 第3号. 漏了24号的 and 补记一杯24号的 name the day.
// With 日 only digits count, because of 一日三餐.
const counted = "0-9一二两三四五六七八九十";
const oneOf = "套餐|便当|便利|食堂|窗口|餐(?!食|饮)|店(?!里)|线|楼|院|桶|罐|款|配方|机(?!场)|门(?!口)|桌|台|位|鲜";
const count = "[" + counted + "]{1,3}";
const product = "[吃喝点买叫](?:了|过|完)?(?:[" + counted + "半]+\\s*[个杯勺份碗])?(?=[1-9一二两三四五六七八九]\\s*号(?!\\s*的))";
const monthDays = "(?<![" + counted + "第每续近这满]|过去|" + product + ")(?<dayOfMonth>(?:3[01]|[12]\\d|0?[1-9])(?=\\s*[号日])|(?:[二三]?十)?[一二两三四五六七八九](?=\\s*号)|[二三]?十(?=\\s*号))\\s*[号日]" +
  "(?!\\s*(?:" + oneOf + "))(?<!(?<!\\d)[1-9一二两三四五六七八九]\\s*号(?=\\s*(?:蛋白粉|乳清|奶粉)))";
/**
 * Days that can be placed on the calendar: 大前天, 昨晚, 3天前, 上周五, 周三, 24号, 12月24日, 去年12月31日, 2026-12-24.
 * Use it with matchAll and pass each match to `spokenDay`.
 */
export const spokenDays = new RegExp([
  "(?<year>[12]\\d{3})\\s*[-年]\\s*(?<fullMonth>\\d{1,2})\\s*[-月]\\s*(?<fullDay>\\d{1,2})\\s*[日号]?",
  "(?<yearWord>[去今]年)?\\s*(?<month>" + count + ")\\s*月\\s*(?<day>" + count + ")\\s*[日号]?",
  "(?<daysAgo>" + count + ")\\s*天前",
  "(?<relative>大前|(?<![睡饭餐练训])前)[天晚]|(?<near>[昨今])[天日晚早夜]",
  // 一周三次 is a number of times. In 周一周三 the 一 belongs to the day before.
  // 上周一、周三和周五 are all last week, but the Monday of 上周日和周一 came after that Sunday.
  "(?:(?<week>(?<!上)上|[这本])个?|(?<=上个?(?:周|星期|礼拜)(?<firstDay>[一二三四五六日天])(?:\\s*[、,，和跟与]?\\s*(?:周|星期|礼拜)[一二三四五六日天])*\\s*[、,，和跟与]?\\s*)|(?<![每上下这本个])(?<!(?<!周|星期|礼拜)[" + counted + "]))(?:周|星期|礼拜)(?<weekday>[一二三四五六日天])(?!福)",
  monthDays,
].join("|"), "gu");

/** Words for a day that nobody can place without asking. */
export const vagueDay = /前几天|前阵子|那天|周末|(?:上上|上|下)个?(?:周|星期|礼拜|月)(?![一二三四五六日天])|(?:上上|下)个?(?:周|星期|礼拜)/u;
export const futureDay = /大?后天|明[天日早晚]/u;

/** The date of one `spokenDays` match, for something that already happened. A day that cannot be right stays after `today`. */
export function spokenDay(match: RegExpMatchArray, today: string) {
  const { year, fullMonth, fullDay, yearWord, month, day, daysAgo, relative, near, week, firstDay, weekday, dayOfMonth } = match.groups ?? {};
  const pad = (value: string | number) => String(value).padStart(2, "0");
  if (year) return year + "-" + pad(fullMonth) + "-" + pad(fullDay);
  if (month) {
    const date = monthDay(spokenNumber(month), spokenNumber(day), today);
    return yearWord ? Number(today.slice(0, 4)) - Number(yearWord === "去年") + date.slice(4) : date;
  }
  if (daysAgo) return offsetDate(today, -spokenNumber(daysAgo));
  if (weekday) {
    const place = (day: string) => weekdays.indexOf(day === "天" ? "日" : day);
    const behind = weekdayIndex(today) - place(weekday);
    const lastWeek = week === "上" || Boolean(firstDay) && place(firstDay) < place(weekday);
    // 周三 is the latest Wednesday that has come. 上周三 is the one of last calendar week.
    return offsetDate(today, lastWeek ? -behind - 7 : week ? -behind : -((behind + 7) % 7));
  }
  if (dayOfMonth) {
    const number = spokenNumber(dayOfMonth);
    if (number <= Number(today.slice(8))) return today.slice(0, 8) + pad(number);
    return offsetDate(today.slice(0, 8) + "01", -1).slice(0, 8) + pad(number);
  }
  return offsetDate(today, relative === "大前" ? -3 : relative ? -2 : near === "昨" ? -1 : 0);
}
