import { tempoFromCue } from "@/features/exercises/tempo";
import { moveBlank, planMoveSchema, type Move } from "@/features/plans/model";

const by = "[×xX*]";
// 12,5kg is a decimal comma. Two digits after the comma are a second number, as in 休息90,60kg.
const weightText = "(\\d+(?:\\.\\d+|,\\d(?!\\d))?)\\s*(kg|lbs?|公斤|磅)";
const range = "\\s*[-–~～至]\\s*";
const minuteUnit = "分钟|分(?![组腿])|min(?:ute)?s?\\b";
const secondUnit = "秒钟?|sec(?:ond)?s?\\b|s\\b";
// 哑铃卧推 3×10 · 深蹲 4组 每组8次 · Overhead Press 3 sets of 10 · 平板支撑 3×1分钟 · 深蹲 | 4 | 8. A number with a weight unit is never the repetitions.
const setsFirst = new RegExp("^(.+?)\\s*(?:[：:|]\\s*|\\s+)(\\d{1,2})\\s*(?:(?:组|sets?\\b)\\s*[，,、|]?\\s*(?:" + by + "|每组|of\\b)?\\s*|" + by + "\\s*|\\|\\s*)" +
  "(\\d{1,3})(?![\\d.]|\\s*(?:kg|lb|公斤|磅))(?:" + range + "(\\d{1,3}))?\\s*(" + minuteUnit + "|" + secondUnit + "|次|reps?\\b)?(.*)$", "i");
// 卧推 60kg×10×4 is weight × repetitions × sets.
const weightFirst = new RegExp("^(.+?)\\s*[：:|]?\\s*" + weightText + "\\s*" + by + "\\s*(\\d{1,3})(?:" + range + "(\\d{1,3}))?\\s*(?:次|reps?)?\\s*" + by + "\\s*(\\d{1,2})(?!\\d)\\s*(?:组|sets?)?(.*)$", "i");
const trailingWeight = new RegExp("^(.*?[^\\s，,：:@|])[\\s，,：:@|]*" + weightText + "$", "i");
const restTime = new RegExp("(?:休息|间歇|\\brest)[^\\d\\n]{0,6}(\\d{1,3})(?:" + range + "\\d{1,3})?\\s*(" + minuteUnit + "|" + secondUnit + ")|\\d{1,3}\\s*(?:" + minuteUnit + "|" + secondUnit + ")\\s*(?:休息|间歇|rest)", "i");
const looksLikeSets = /\d\s*(?:组|sets?\b|次|reps?\b|[×xX*]\s*\d|kg|公斤|lbs?\b|磅)/i;

const isMinutes = (unit = "") => /^(?:分|min)/i.test(unit);
const isSeconds = (unit = "") => /^(?:秒|s)/i.test(unit);

function readMove(line: string): Move | undefined {
  const pressed = weightFirst.exec(line);
  const match = pressed ? undefined : setsFirst.exec(line);
  if (!pressed && !match) return;
  const [, rawName, sets, low, high, unit, rest] = pressed ? [pressed[0], pressed[1], pressed[6], pressed[4], pressed[5], undefined, pressed[7]] : match!;
  let name = rawName.replace(/[|：:，,\s]+$/, "");
  let weight = pressed ? [pressed[2], pressed[3]] : new RegExp(weightText, "i").exec(rest)?.slice(1);
  const leading = weight ? undefined : trailingWeight.exec(name);
  if (leading) { name = leading[1]; weight = [leading[2], leading[3]]; }
  // 1分30秒 is one duration.
  const extra = isMinutes(unit) ? Number(/^\s*(\d{1,2})\s*秒/.exec(rest)?.[1] ?? 0) : 0;
  const seconds = isMinutes(unit) ? Number(low) * 60 + extra : isSeconds(unit) ? Number(low) : 0;
  const pause = restTime.exec(rest);
  const restSeconds = pause?.[1] ? Number(pause[1]) * (isMinutes(pause[2]) ? 60 : 1) : undefined;
  const checked = planMoveSchema.safeParse({
    ...moveBlank(), name, sets: Number(sets), reps: seconds ? 0 : Number(low),
    ...(high && !seconds ? { repsMax: Number(high) } : {}),
    seconds, tempo: tempoFromCue(rest),
    ...(restSeconds !== undefined && restSeconds <= 600 ? { restSeconds } : {}),
    weight: Number(weight?.[0].replace(",", ".") ?? 0), unit: /^(?:lb|磅)/i.test(weight?.[1] ?? "") ? "lb" : "kg",
  });
  return checked.success ? checked.data : undefined;
}

// Digits typed with a Chinese keyboard in full-width mode: ３×１０, １２．５kg.
const plainDigits = (text: string) => text.replace(/[０-９．]/g, (digit) => String.fromCharCode(digit.charCodeAt(0) - 0xFEE0));

/** Reads a plan written as plain lines. `unread` holds the lines that did not become a movement, the title or the length. */
export function readPlanText(raw: string) {
  const exercises: Move[] = [];
  const others: string[] = [];
  for (const row of plainDigits(raw).split("\n")) {
    const line = row.trim().replace(/^[\s#*>•-]+|^\d+[.)、]\s*/g, "").replace(/\*\*/g, "").replace(/^\||\|$/g, "").trim();
    // A Markdown table also has a ruler and a header row.
    if (!/[\p{L}\d]/u.test(line) || line.includes("https://") || line.includes("|") && !/\d/.test(line)) continue;
    const move = readMove(line);
    if (move) exercises.push(move); else others.push(line);
  }
  const heading = others.find((line) => !line.includes("|") && !looksLikeSets.test(line) && !restTime.test(line));
  let minutes = 0;
  const timed = others.find((line) => {
    minutes = Number(/(\d{1,3})\s*(?:分钟|min(?:ute)?s?\b)/i.exec(line.replace(new RegExp(restTime, "gi"), ""))?.[1] ?? 0);
    return minutes > 0;
  });
  return { exercises, title: heading?.slice(0, 100), minutes: Math.min(720, minutes),
    unread: others.filter((line) => line !== heading && line !== timed) };
}
