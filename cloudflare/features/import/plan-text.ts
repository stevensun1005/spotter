import { tempoFromCue } from "@/features/exercises/tempo";
import { moveBlank, planMoveSchema, type Move } from "@/features/plans/model";

const by = "[×xX*]";
// 12,5kg is a decimal comma. Two digits after the comma are a second number, as in 休息90,60kg.
const weightText = "(\\d+(?:\\.\\d+|,\\d(?!\\d))?)\\s*(kg|lbs?|公斤|千克|磅)";
const range = "\\s*[-–~～至]\\s*";
const minuteUnit = "分钟|分(?![组腿])|min(?:ute)?s?\\b";
const secondUnit = "秒钟?|sec(?:ond)?s?\\b|s\\b";
// The 组 of 组间休息 does not count sets.
const setUnit = "(?:组(?!间|休|歇)|sets?\\b(?!\\s*rest))";
const countUnit = "次|reps?\\b";
// 每侧10次 is ten repetitions, done on both sides.
const side = "(?:(?:左右)?(?:每侧|每边|每腿|每手|单侧|单边|各))";
// 卧推4×8 has no space, so the name ends at its last letter or bracket. A1卧推 keeps its number. 深蹲 60kg，4×8 has a comma.
const gap = "\\s*(?:[：:|，,]\\s*|\\s+|(?<=[\\p{L}）)」】]))";
// 哑铃卧推 3×10 · 深蹲 4组 每组8次 · Overhead Press 3 sets of 10 · 平板支撑 3×1分钟 · 深蹲 | 4 | 8. A number with a weight unit is never the repetitions.
const notWeight = "(?!\\d|\\.\\d|\\s*(?:kg|lb|公斤|千克|磅))";
const setsFirst = new RegExp("^(.+?)" + gap + "(\\d{1,2})\\s*(?:(?:组|sets?\\b)\\s*[，,、|/]?\\s*(?:" + by + "|每组|of\\b)?\\s*|" + by + "\\s*|\\|\\s*)(?:" + side + "\\s*)?" +
  "(\\d{1,3})" + notWeight + "(?:" + range + "(\\d{1,3})" + notWeight + ")?\\s*(" + minuteUnit + "|" + secondUnit + "|" + countUnit + ")?(.*)$", "iu");
// 卧推 每组8次 4组 · 卧推 8次×4组 · 平板支撑 60秒 3组. The units are required, because 8×4 alone means eight sets.
const repsFirst = new RegExp("^(.+?)" + gap + "(?:每组\\s*)?(?:" + side + "\\s*)?(\\d{1,3})(?:" + range + "(\\d{1,3}))?\\s*(" + minuteUnit + "|" + secondUnit + "|" + countUnit + ")" +
  "\\s*(?:" + by + "|[，,、])?\\s*(?:共|做)?\\s*(\\d{1,2})\\s*" + setUnit + "(.*)$", "iu");
// 卧推 12×4组 names its sets, so the other number is the repetitions.
const setsNamed = new RegExp("^(.+?)" + gap + "(\\d{1,3})(?:" + range + "(\\d{1,3}))?\\s*" + by + "\\s*(\\d{1,2})\\s*" + setUnit + "(.*)$", "iu");
// 卧推 60kg×10×4 is weight × repetitions × sets.
const weightFirst = new RegExp("^(.+?)\\s*[：:|]?\\s*" + weightText + "\\s*" + by + "\\s*(\\d{1,3})(?:" + range + "(\\d{1,3}))?\\s*(?:次|reps?)?\\s*" + by + "\\s*(\\d{1,2})(?!\\d)\\s*(?:组|sets?)?(.*)$", "i");
const trailingWeight = new RegExp("^(.*?[^\\s，,：:@|])[\\s，,：:@|]*" + weightText + "$", "i");
// 100kg 深蹲. Without the space, as in 20kg壶铃摆荡, the weight belongs to the name.
const leadingWeight = new RegExp("^" + weightText + "\\s+(.+)$", "i");
// 卧推（60kg）4×8, 哑铃卧推（每手20kg）4×10. In 卧推（上斜，60kg） the other words belong to the name.
const bracketWeight = new RegExp("^(.*?\\S)\\s*[（(]([^（）()\\d]*)" + weightText + "([^（）()\\d]*)[）)]$", "i");
const aboutWeight = /^(?:(?:每|单)[手只侧边个](?:重量|负重|配重)?|[/／]?[手只侧边个]|负重|重量|配重|each(?: hand| side)?|per hand)?$/i;
const restTime = new RegExp("(?:休息|间歇|\\brest)[^\\d\\n]{0,6}(\\d{1,3}(?:\\.\\d)?)(?:" + range + "\\d{1,3}(?:\\.\\d)?)?\\s*(" + minuteUnit + "|" + secondUnit + ")(?:\\s*\\d{1,2}\\s*(?:秒|s\\b))?|\\d{1,3}\\s*(?:" + minuteUnit + "|" + secondUnit + ")\\s*(?:休息|间歇|rest)", "i");
const looksLikeSets = /\d\s*(?:组|sets?\b|次|reps?\b|[×xX*]\s*(?:\d|力竭|max\b|amrap\b)|kg|公斤|千克|lbs?\b|磅)/i;

// @8 or RPE 7.5 is the effort. @60kg is a weight, @6RM and @75-80% are loads, @2RIR counts what is left, and @3-1-1 is a tempo.
const effort = new RegExp("(?:RPE\\s*[：:]?\\s*|@\\s*)(10|\\d(?:\\.5)?)(?![\\d.]|\\s*[-–—/]\\s*\\d+\\s*[-–—/]\\s*[\\dx]|\\s*(?:kg|lb|公斤|千克|磅)|\\s*(?:" + range + "\\d+(?:\\.\\d+)?\\s*)?(?:[%％]|rm|rir))", "i");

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
  // 胸背训练 60分钟 共18组 describes the whole training.
  if (isMinutes(swapped[4]) && Number(swapped[2]) >= 10 && (/共\s*\d+\s*组/.test(line) || /(?:训练|日|day)\s*$/i.test(swapped[1]))) return;
  const [, name, low, high, unit, sets, rest] = swapped;
  return { name, sets, low, high, unit, rest };
}

// 每个动作3组12次 and 热身2组15次 describe the training without naming a movement.
// 冲刺30秒，慢跑90秒，8组 alternates two efforts, and 胸肌 每周2次 16组 is a weekly amount.
const notAName = /\d\s*(?:秒|分钟|min(?:ute)?s?\b|sec(?:ond)?s?\b)|(?:每|一)(?:周|天|日|个?月)\s*$/i;
const notAMove = /^(?:(?:每个|每项|所有|全部|其他|其它|其余|以上|各个?)的?(?:动作|练习)?|第|动作|热身|正式组|训练)$/u;

// 共18组 and 6组动作 count the whole training.
const wholeAmount = /共\s*\d+\s*组|\d+\s*组动作/g;
const warmUp = /^(?:热身|拉伸|有氧|跑步|慢跑|快走|爬坡|单车|椭圆机|划船机|warm|cool|stretch|cardio|treadmill|run)\D{0,12}\d/i;

const asSeconds = (minutes: number, more = 0) => Math.round(minutes * 60) + more + "秒";
const minutesAndSeconds = new RegExp("(\\d{1,2})\\s*(?:分钟?|min(?:ute)?s?)\\s*(\\d{1,2})\\s*(?:" + secondUnit + ")", "gi");
const partMinutes = new RegExp("(?<![\\d.]|\\d" + range + ")(\\d{1,2}\\.\\d)\\s*(?:" + minuteUnit + ")", "gi");

/** Writes 1分30秒 and 1.5分钟 as seconds, and the tempo 30X1 as 3-0-X-1, which would otherwise be 30 sets. */
const plainLine = (line: string) => line
  .replace(minutesAndSeconds, (_, minute, second) => asSeconds(Number(minute), Number(second)))
  .replace(partMinutes, (_, minute) => asSeconds(Number(minute)))
  .replace(/((?:tempo|节奏|节拍)\s*[:：=]?\s*)(\d)(\d)x(\d)(?!\d)/gi, "$1$2-$3-X-$4");

/** `partly` says that the line holds more than the movement that was read. */
function readMove(written: string): { move: Move; partly: boolean } | undefined {
  const line = plainLine(written);
  const found = readSets(line);
  if (!found) return;
  const { sets, low, high, unit } = found;
  // A1. and B2) order the movements of a superset, like A1 without the mark.
  let name = found.name.replace(/[|：:，,\s–—-]+$/, "").replace(/^([A-Ha-h]\d)[.)）、：:]\s*/, (_, slot) => slot.toUpperCase() + " ");
  // 深蹲 节奏 3010 5×5
  const paced = tempoFromCue(name);
  if (paced) name = name.replace(/[\s，,、]*(?:tempo|节奏|节拍)\s*[:：=]?[\s\dx/／–-]*$/i, "");
  if (notAMove.test(name.trim()) || notAName.test(name)) return;
  // A second movement on the line keeps its own weight and rest.
  const second = readSets(found.rest.replace(/^[\s，,、;；+＋]+/, ""));
  const partly = Boolean(second && /\p{L}{2}/u.test(second.name.replace(new RegExp(weightText, "gi"), "")));
  const rest = partly ? new RegExp("^[\\s，,、@]*(?:" + weightText + ")?", "i").exec(found.rest)?.[0] ?? "" : found.rest;
  let weight = found.weight ?? new RegExp(weightText, "i").exec(rest)?.slice(1);
  const trailing = weight ? undefined : trailingWeight.exec(name);
  if (trailing) { name = trailing[1]; weight = [trailing[2], trailing[3]]; }
  const leading = weight ? undefined : leadingWeight.exec(name);
  if (leading) { name = leading[3]; weight = [leading[1], leading[2]]; }
  const inside = weight ? undefined : bracketWeight.exec(name);
  if (inside) {
    const note = (inside[2] + inside[5]).replace(/^[\s，,、：:]+|[\s，,、：:]+$/g, "");
    name = inside[1] + (aboutWeight.test(note) ? "" : "（" + note + "）");
    weight = [inside[3], inside[4]];
  }
  const seconds = isMinutes(unit) ? Number(low) * 60 : isSeconds(unit) ? Number(low) : 0;
  const pause = restTime.exec(rest);
  const restSeconds = pause?.[1] ? Math.round(Number(pause[1]) * (isMinutes(pause[2]) ? 60 : 1)) : undefined;
  const cue = sideCue(partly ? line.slice(0, line.length - found.rest.length) + rest : line, name);
  const targetRpe = Number(effort.exec(rest)?.[1] ?? 0);
  const checked = planMoveSchema.safeParse({
    ...moveBlank(), name, sets: Number(sets), reps: seconds ? 0 : Number(low),
    ...(high && !seconds ? { repsMax: Number(high) } : {}),
    seconds, tempo: tempoFromCue(rest) ?? paced,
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
  else if (/每侧(?:重量|配重|负重)/.test(line)) notes.push("每侧重量");
  const reps = new RegExp("(" + side + ")\\s*\\d{1,3}(?:" + range + "\\d{1,3})?\\s*(?!\\s*(?:\\d|kg|lb|公斤|千克|磅))", "u").exec(line);
  if (/\d\s*(?:次|reps?)?\s*(?:[/／]\s*(?:单?侧|每侧|边|腿)|(?:per|each) (?:side|leg)\b)/i.test(line)) notes.push("每侧分别做");
  else if (reps && !notes.length) notes.push(reps[1].replace("左右", "") === "各" ? "左右各做" : reps[1] + "分别做");
  return notes.filter((note) => !name.includes(note)).join("，");
}

// Digits typed with a Chinese keyboard in full-width mode: ３×１０, １２．５kg.
const plainDigits = (text: string) => text.replace(/[０-９．]/g, (digit) => String.fromCharCode(digit.charCodeAt(0) - 0xFEE0));

type Table = { name: number; sets: number; reps: number; rest: number; effort: number; weight: number; unit: string; restUnit: string };

/** The header of a Markdown table says what each column holds, as in 动作 | 组数 | 次数 | 休息. */
function readHeader(line: string): Table | undefined {
  const cells = line.split("|");
  const column = (pattern: RegExp) => cells.findIndex((cell) => pattern.test(cell));
  // 组别 and 组间休息 do not hold the number of sets.
  const setCount = column(/组数|\bsets?\b/i);
  const weight = column(/重量|负重|weight|load/i);
  // 动作类型 and 训练项目 may stand before the movement itself.
  const name = [/^\s*(?:训练|练习)?动作(?:名称|名)?\s*$|^\s*(?:exercise|movement|lift)s?(?:\s+name)?\s*$/i, /动作名|名称|exercise name/i, /动作|项目|练习|exercise|movement|lift/i]
    .map(column).find((index) => index >= 0) ?? -1;
  const rest = column(/休息|间歇|\brest/i);
  const table = { name, sets: setCount < 0 ? column(/^\s*组(?![别合间号])/) : setCount,
    reps: column(/次数|^\s*次|reps?\b/i), rest, restUnit: /分(?!组)|\bmin/i.test(cells[rest] ?? "") ? "分钟" : "秒", effort: column(/\bRPE\b/i), weight, unit: /kg|公斤|千克|lbs?\b|磅/i.exec(cells[weight] ?? "")?.[0] ?? "" };
  return table.name >= 0 && table.sets >= 0 && table.reps >= 0 ? table : undefined;
}

/** Puts one row in the order that a written line has: movement, sets, repetitions, the rest. */
function readRow(line: string, table: Table) {
  const cells = line.split("|").map((cell) => cell.trim());
  const first = [table.name, table.sets, table.reps].filter((column, index, all) => all.indexOf(column) === index);
  const plain = /^\d+(?:\.\d+)?$/;
  const plainRange = new RegExp("^\\d+(?:\\.\\d+)?(?:" + range + "\\d+(?:\\.\\d+)?)?$");
  return [...first.map((column) => cells[column] ?? ""), ...cells.flatMap((cell, column) => {
    if (!cell || first.includes(column) || column < table.name) return [];
    if (column === table.rest) return /^\d/.test(cell) ? ["休息" + (plainRange.test(cell) ? cell + table.restUnit : cell)] : [cell];
    if (column === table.effort) return /^\d/.test(cell) ? ["RPE " + cell] : [cell];
    return [column === table.weight && plain.test(cell) ? cell + table.unit : cell];
  })].join(" | ");
}

/** Reads a plan written as plain lines. `unread` holds the lines that did not, or only partly, become a movement, the title or the length. */
export function readPlanText(raw: string) {
  const exercises: Move[] = [];
  const others: string[] = [];
  const partlyRead: string[] = [];
  let table: Table | undefined;
  let before: number | undefined;
  for (const row of plainDigits(raw).split("\n")) {
    const line = row.trim().replace(/^[\s#*>•-]+|^\d+[.)、](?!\d)\s*/g, "").replace(/\*\*/g, "").replace(/^\||\|$/g, "").trim();
    // A Markdown table also has a ruler and a header row.
    if (line.includes("|") && !/\d/.test(line)) { if (/\p{L}/u.test(line)) table = readHeader(line); continue; }
    if (!/[\p{L}\d]/u.test(line) || line.includes("https://")) continue;
    if (!line.includes("|")) table = undefined;
    const read = readMove(table ? readRow(line, table) : line);
    if (!read) { others.push(line); continue; }
    before ??= others.length;
    exercises.push(read.move);
    // A weight column without kg or lb cannot be filled in.
    if (read.partly || table && !read.move.weight && !table.unit && /[1-9]/.test(line.split("|")[table.weight] ?? "")) partlyRead.push(line);
  }
  // The name of the training stands above its movements. 热身 10分钟 is not a name.
  const heading = others.slice(0, before).find((line) => !line.includes("|") && !warmUp.test(line) && !looksLikeSets.test(line.replace(wholeAmount, "")) && !restTime.test(line));
  let minutes = 0;
  // 跑步机 20分钟 is a part of the training that could not be read, not its length.
  const timed = others.filter((line) => line === heading || /时长|用时|时间|预计|约|全程|总|共|训练|duration|total|time|about|approx/i.test(line) || !/\p{L}/u.test(line.replace(/分钟|min(?:ute)?s?/gi, ""))).find((line) => {
    minutes = Number(/(\d{1,3})\s*(?:分钟|min(?:ute)?s?\b)/i.exec(line.replace(new RegExp(restTime, "gi"), ""))?.[1] ?? 0);
    return minutes > 0;
  });
  return { exercises, title: heading?.slice(0, 100), minutes: Math.min(720, minutes),
    unread: [...others.filter((line) => line !== heading && line !== timed), ...partlyRead] };
}
