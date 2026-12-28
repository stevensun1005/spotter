import { z } from "zod";

export const dateSchema = z.string().date();

export function asDate(value: number | Date = Date.now(), timeZone?: string) {
  return new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).format(value);
}

export function offsetDate(date: string, offset: number) {
  const value = new Date(date + "T12:00:00Z");
  value.setUTCDate(value.getUTCDate() + offset);
  return value.toISOString().slice(0, 10);
}

export const weekdays = ["一", "二", "三", "四", "五", "六", "日"];
export const weekdayIndex = (date: string) => (new Date(date + "T12:00:00Z").getUTCDay() + 6) % 7;
/** A past moment as people say it: 今天 21:40, 昨天 21:40 or 12月24日 21:40. */
export function momentText(at: number, now = Date.now()) {
  const day = asDate(at);
  const today = asDate(now);
  const time = new Date(at).toLocaleTimeString("zh-CN", { hour: "2-digit", minute: "2-digit", hour12: false });
  return (day === today ? "今天" : day === offsetDate(today, -1) ? "昨天" : shortDate(day)) + " " + time;
}
export const shortDate = (date: string) => Number(date.slice(5, 7)) + "月" + Number(date.slice(8)) + "日";
/** A date in a list that can go back years. Within half a year the month alone is clear, also across New Year. */
export const datedLabel = (date: string, today: string) =>
  date.slice(0, 4) === today.slice(0, 4) || date > offsetDate(today, -183) && date < offsetDate(today, 183) ? shortDate(date) : date.slice(0, 4) + "年" + shortDate(date);
