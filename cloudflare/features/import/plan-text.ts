import { tempoFromCue } from "@/features/exercises/tempo";
import { moveBlank, planMoveSchema, type Move } from "@/features/plans/model";

const by = "[×xX*]";
// 12,5kg is a decimal comma. Two digits after the comma are a second number, as in 休息90,60kg.
const weightText = "(\\d+(?:\\.\\d+|,\\d(?!\\d))?)\\s*(kg|lbs?|公斤|千克|磅)";
const range = "\\s*[-–~～至]\\s*";
const minuteUnit = "分钟|分(?![组腿])|min(?:ute)?s?\\b";
const secondUnit = "秒钟?|sec(?:ond)?s?\\b|s\\b";
const countUnit = "次|reps?\\b";
// 每侧10次 is ten repetitions, done on both sides.
const side = "(?:(?:左右)?(?:每侧|每边|每腿|每手|单侧|单边|各))";
// 卧推4×8 has no space, so the name ends at its last letter or bracket. A1卧推 keeps its number.
const gap = "\\s*(?:[：:|]\\s*|\\s+|(?<=[\\p{L}）)」】]))";
// 哑铃卧推 3×10 · 深蹲 4组 每组8次 · Overhead Press 3 sets of 10 · 平板支撑 3×1分钟 · 深蹲 | 4 | 8. A number with a weight unit is never the repetitions.
const setsFirst = new RegExp("^(.+?)" + gap + "(\\d{1,2})\\s*(?:(?:组|sets?\\b)\\s*[，,、|]?\\s*(?:" + by + "|每组|of\\b)?\\s*|" + by + "\\s*|\\|\\s*)(?:" + side + "\\s*)?" +
  "(\\d{1,3})(?![\\d.]|\\s*(?:kg|lb|公斤|千克|磅))(?:" + range + "(\\d{1,3}))?\\s*(" + minuteUnit + "|" + secondUnit + "|" + countUnit + ")?(.*)$", "iu");
// 卧推 每组8次 4组 · 卧推 8次×4组 · 平板支撑 60秒 3组. The units are required, because 8×4 alone means eight sets.
const repsFirst = new RegExp("^(.+?)" + gap + "(?:每组\\s*)?(?:" + side + "\\s*)?(\\d{1,3})(?:" + range + "(\\d{1,3}))?\\s*(" + minuteUnit + "|" + secondUnit + "|" + countUnit + ")(?:\\s*(\\d{1,2})\\s*秒)?" +
  "\\s*(?:" + by + "|[，,、])?\\s*(?:共|做)?\\s*(\\d{1,2})\\s*(?:组|sets?\\b)(.*)$", "iu");
// 卧推 12×4组 names its sets, so the other number is the repetitions.
const setsNamed = new RegExp("^(.+?)" + gap + "(\\d{1,3})(?:" + range + "(\\d{1,3}))?\\s*" + by + "\\s*(\\d{1,2})\\s*(?:组|sets?\\b)(.*)$", "iu");
// 卧推 60kg×10×4 is weight × repetitions × sets.
const weightFirst = new RegExp("^(.+?)\\s*[：:|]?\\s*" + weightText + "\\s*" + by + "\\s*(\\d{1,3})(?:" + range + "(\\d{1,3}))?\\s*(?:次|reps?)?\\s*" + by + "\\s*(\\d{1,2})(?!\\d)\\s*(?:组|sets?)?(.*)$", "i");
const trailingWeight = new RegExp("^(.*?[^\\s，,：:@|])[\\s，,：:@|]*" + weightText + "$", "i");
// 100kg 深蹲. Without the space, as in 20kg壶铃摆荡, the weight belongs to the name.
const leadingWeight = new RegExp("^" + weightText + "\\s+(.+)$", "i");
const restTime = new RegExp("(?:休息|间歇|\\brest)[^\\d\\n]{0,6}(\\d{1,3})(?:" + range + "\\d{1,3})?\\s*(" + minuteUnit + "|" + secondUnit + ")|\\d{1,3}\\s*(?:" + minuteUnit + "|" + secondUnit + ")\\s*(?:休息|间歇|rest)", "i");
const looksLikeSets = /\d\s*(?:组|sets?\b|次|reps?\b|[×xX*]\s*(?:\d|力竭|max\b|amrap\b)|kg|公斤|千克|lbs?\b|磅)/i;

// @8 or RPE 7.5 is the effort. @60kg is a weight.
const effort = /(?:RPE\s*[：:]?\s*|@\s*)(10|\d(?:\.5)?)(?![\d.%]|\s*(?:kg|lb|公斤|千克|磅))/i;

const isMinutes = (unit = "") => /^(?:分|min)/i.test(unit);
const isSeconds = (unit = "") => /^(?:秒|s)/i.test(unit);

function readSets(line: string) {
  const pressed = weightFirst.exec(line);
  if (pressed) {
    const [, name, weight, weightUnit, low, high, sets, rest] = pressed;
    return { name, sets, low, high, unit: "", rest, weight: [weight, weightUnit] };
  }
  const named = setsNamed.exec(line);
  if (named) {
    const [, name, low, high, sets, rest] = named;
    return { name, sets, low, high, unit: "", rest };
  }
  const written = setsFirst.exec(line);
  if (written) {
    const [, name, sets, low, high, unit, rest] = written;
    // 4组，60秒休息 gives the sets and the rest, but no repetitions.
    if (/^(?:分|min|秒|s)/i.test(unit ?? "") && /^\s*(?:休息|间歇|rest)(?!\D{0,6}\d)/i.test(rest)) return;
    return { name, sets, low, high, unit, rest };
  }
  const swapped = repsFirst.exec(line);
  if (!swapped || /(?:休息|间歇|rest)\s*[：:]?\s*$/i.test(swapped[1])) return;
  const [, name, low, high, unit, extra, sets, rest] = swapped;
  return { name, sets, low, high, unit, extra, rest };
}

// 每个动作3组12次 and 热身2组15次 describe the training without naming a movement.
const notAMove = /^(?:(?:每个|每项|所有|全部|其他|其它|其余|以上|各个?)的?(?:动作|练习)?|动作|热身|正式组|训练)$/u;

/** `partly` says that the line holds more than the movement that was read. */
function readMove(line: string): { move: Move; partly: boolean } | undefined {
  const found = readSets(line);
  if (!found) return;
  const { sets, low, high, unit } = found;
  let name = found.name.replace(/[|：:，,\s]+$/, "");
  if (notAMove.test(name.trim())) return;
  // A second movement on the line keeps its own weight and rest.
  const second = readSets(found.rest.replace(/^[\s，,、;；+＋]+/, ""));
  const partly = Boolean(second && /\p{L}{2}/u.test(second.name.replace(new RegExp(weightText, "gi"), "")));
  const rest = partly ? new RegExp("^[\\s，,、@]*(?:" + weightText + ")?", "i").exec(found.rest)?.[0] ?? "" : found.rest;
  let weight = found.weight ?? new RegExp(weightText, "i").exec(rest)?.slice(1);
  const trailing = weight ? undefined : trailingWeight.exec(name);
  if (trailing) { name = trailing[1]; weight = [trailing[2], trailing[3]]; }
  const leading = weight ? undefined : leadingWeight.exec(name);
  if (leading) { name = leading[3]; weight = [leading[1], leading[2]]; }
  // 1分30秒 is one duration.
  const extra = isMinutes(unit) ? Number(found.extra ?? /^\s*(\d{1,2})\s*秒/.exec(rest)?.[1] ?? 0) : 0;
  const seconds = isMinutes(unit) ? Number(low) * 60 + extra : isSeconds(unit) ? Number(low) : 0;
  const pause = restTime.exec(rest);
  const restSeconds = pause?.[1] ? Number(pause[1]) * (isMinutes(pause[2]) ? 60 : 1) : undefined;
  const cue = sideCue(partly ? line.slice(0, line.length - found.rest.length) + rest : line, name);
  const targetRpe = Number(effort.exec(rest)?.[1] ?? 0);
  const checked = planMoveSchema.safeParse({
    ...moveBlank(), name, sets: Number(sets), reps: seconds ? 0 : Number(low),
    ...(high && !seconds ? { repsMax: Number(high) } : {}),
    seconds, tempo: tempoFromCue(rest),
    ...(cue ? { cue } : {}),
    ...(targetRpe >= 1 ? { targetRpe } : {}),
    ...(restSeconds !== undefined && restSeconds <= 600 ? { restSeconds } : {}),
    weight: Number(weight?.[0].replace(",", ".") ?? 0), unit: /^(?:lb|磅)/i.test(weight?.[1] ?? "") ? "lb" : "kg",
  });
  return checked.success ? { move: checked.data, partly } : undefined;
}

/** 20kg/手 is the load of one hand and counts twice in the volume, so it stays with the movement. */
function sideCue(line: string, name: string) {
  const notes: string[] = [];
  if (new RegExp(weightText + "\\s*(?:[/／]\\s*(?:每?只?手|side|hand)|每[只手]|一只|单手|each\\b|per hand\\b)|(?:每手|单手|每只)\\s*" + weightText, "i").test(line)) notes.push("每手重量");
  const reps = new RegExp("(" + side + ")\\s*\\d{1,3}(?:" + range + "\\d{1,3})?\\s*(?!\\s*(?:\\d|kg|lb|公斤|千克|磅))", "u").exec(line);
  if (/\d\s*(?:次|reps?)?\s*(?:[/／]\s*(?:单?侧|每侧|边|腿)|(?:per|each) (?:side|leg)\b)/i.test(line)) notes.push("每侧分别做");
  else if (reps && !notes.length) notes.push(reps[1].replace("左右", "") === "各" ? "左右各做" : reps[1] + "分别做");
  return notes.filter((note) => !name.includes(note)).join("，");
}

// Digits typed with a Chinese keyboard in full-width mode: ３×１０, １２．５kg.
const plainDigits = (text: string) => text.replace(/[０-９．]/g, (digit) => String.fromCharCode(digit.charCodeAt(0) - 0xFEE0));

/** Reads a plan written as plain lines. `unread` holds the lines that did not, or only partly, become a movement, the title or the length. */
export function readPlanText(raw: string) {
  const exercises: Move[] = [];
  const others: string[] = [];
  const partlyRead: string[] = [];
  for (const row of plainDigits(raw).split("\n")) {
    const line = row.trim().replace(/^[\s#*>•-]+|^\d+[.)、]\s*/g, "").replace(/\*\*/g, "").replace(/^\||\|$/g, "").trim();
    // A Markdown table also has a ruler and a header row.
    if (!/[\p{L}\d]/u.test(line) || line.includes("https://") || line.includes("|") && !/\d/.test(line)) continue;
    const read = readMove(line);
    if (!read) { others.push(line); continue; }
    exercises.push(read.move);
    if (read.partly) partlyRead.push(line);
  }
  const heading = others.find((line) => !line.includes("|") && !looksLikeSets.test(line) && !restTime.test(line));
  let minutes = 0;
  const timed = others.find((line) => {
    minutes = Number(/(\d{1,3})\s*(?:分钟|min(?:ute)?s?\b)/i.exec(line.replace(new RegExp(restTime, "gi"), ""))?.[1] ?? 0);
    return minutes > 0;
  });
  return { exercises, title: heading?.slice(0, 100), minutes: Math.min(720, minutes),
    unread: [...others.filter((line) => line !== heading && line !== timed), ...partlyRead] };
}
