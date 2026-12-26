import { tempoFromCue } from "@/features/exercises/tempo";
import { moveBlank, planMoveSchema, type Move } from "@/features/plans/model";

const by = "[×xX*]";
// 12,5kg is a decimal comma. Two digits after the comma are a second number, as in 休息90,60kg.
const weightText = "(\\d+(?:\\.\\d+|,\\d(?!\\d))?)\\s*(kg|lbs?|公斤|千克|磅)";
const range = "\\s*[-–~～至到]\\s*";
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
const distance = "(?:米|公里|km\\b|m\\b|met(?:er|re)s?\\b|yards?\\b|yds?\\b)";
// 3×40米 is a distance, which a set cannot hold.
const notWeight = "(?!\\d|\\.\\d|\\s*(?:kg|lb|公斤|千克|磅|" + distance + ")|" + range + "\\d{1,3}\\s*" + distance + ")";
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
const aboutWeight = /^(?:[+＋加]|(?:每|单)[手只侧边个](?:重量|负重|配重)?|[/／]?[手只侧边个]|负重|重量|配重|each(?: hand| side)?|per hand)?$/i;
// 组间120秒, 每组间隔2分钟 and 休90秒 name the rest too.
const restWord = "(?:休息|间歇|间隔|组间|休(?=\\s*\\d)|\\brest)";
const restTime = new RegExp(restWord + "[^\\d\\n]{0,6}(\\d{1,3}(?:\\.\\d)?)(?:" + range + "\\d{1,3}(?:\\.\\d)?)?\\s*(" + minuteUnit + "|" + secondUnit + ")(?:\\s*\\d{1,2}\\s*(?:秒|s\\b))?|(\\d{1,3}(?:\\.\\d)?)(?:" + range + "\\d{1,3})?\\s*(" + minuteUnit + "|" + secondUnit + ")\\s*(?:休息|间歇|rest)", "i");
// 休息 90 without a unit is seconds. A small number could be minutes.
const plainRest = new RegExp(restWord + "\\s*[：:]?\\s*([3-9]\\d|[1-5]\\d\\d)(?![\\d.]|\\s*(?:天|日|kg|lb|公斤|千克|磅|" + by + "))", "i");
// 每周+2.5kg, 热身20kg and 最大120kg are not the weight of the working sets.
const otherWeight = /(?:每[周月天]|每次(?=\s*(?:加|增|[+＋]))|逐[周次]|下[周次]|递增|热身|体重(?!\s*[+＋加])|最大|极限|上次|\bPR\b|warm[ -]?up)[^\d，,；;]{0,8}$/i;
const otherLoad = /(?:热身|最大|极限|上次|\bPR)\s*[：:]?\s*$/i;
const looksLikeSets = /\d\s*(?:组|sets?\b|次|reps?\b|[×xX*]\s*(?:\d|力竭|max\b|amrap\b)|kg|公斤|千克|lbs?\b|磅)/i;

// @8 or RPE 7.5 is the effort. @60kg is a weight, @6RM and @75-80% are loads, @2RIR counts what is left, and @3-1-1 is a tempo.
const effort = new RegExp("(?:(?<![\\d.])(?=(?:10|\\d(?:\\.5)?)\\s*RPE\\b)|RPE\\s*[：:]?\\s*|@\\s*)(10|\\d(?:\\.5)?)(?![\\d.]|\\s*[-–—/]\\s*\\d+\\s*[-–—/]\\s*[\\dx]|\\s*(?:kg|lb|公斤|千克|磅)|\\s*(?:" + range + "\\d+(?:\\.\\d+)?\\s*)?(?:[%％]|rm|rir))", "i");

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
const notAMove = /^(?:组数|次数|组次|第\s*[\d一二两三四五六七八九十]+\s*[周天]|增肌|减脂|塑形|力量期?|目标(?:次数)?|备注|注意|注：|新手|初学者?|进阶者?|(?:每个|每项|所有|全部|其他|其它|其余|以上|各个?)的?(?:动作|练习)?|第|动作|热身|正式组|训练)$|^(?:备注|注意)(?:事项)?(?:[：:，,\s]|$)/u;

// 共18组 and 6组动作 count the whole training.
const wholeAmount = /共\s*\d+\s*组|\d+\s*组动作/g;
const warmUp = /^(?:[动静]态|动感|户外|室内|训?练[前后]|最后的?|结束后?)?\s*(?:热身|拉伸|放松|有氧|跑步|慢跑|快跑|快走|步行|爬坡|爬楼|单车|骑行|椭圆机?|划船机|跳绳|游泳|warm|cool|stretch|cardio|treadmill|run|bike|jump rope)(?![\p{Script=Han}\s]{0,4}[+＋&])\D{0,12}\d/iu;

const asSeconds = (minutes: number, more = 0) => Math.round(minutes * 60) + more + "秒";
const minutesAndSeconds = new RegExp("(\\d{1,2})\\s*(?:分钟?|min(?:ute)?s?)\\s*(\\d{1,2})\\s*(?:" + secondUnit + ")", "gi");
const partMinutes = new RegExp("(?<![\\d.]|\\d" + range + ")(\\d{1,2}\\.\\d)\\s*(?:" + minuteUnit + ")", "gi");

// 4×8 – 90s is a rest after the dash. 平板支撑 3×20 - 40秒 holds for that long.
const holds = /支撑|侧平板|静态|静蹲|靠墙|悬垂(?!\p{Script=Han})|保持|plank|\bhold|wall sit|dead hang/iu;
const dashRest = new RegExp("((?:" + by + "|组|sets? of)\\s*\\d{1,2}(?:" + range + "\\d{1,2})?)\\s*(?:" + countUnit + ")?\\s+[-–—]\\s+(\\d{1,3}\\s*(?:" + minuteUnit + "|" + secondUnit + "))", "i");
// 20kg/手 and 20kg（每手） before the sets. The note about one hand is read from the line as it was written.
const oneHand = "(?:[/／]\\s*(?:每?只?手|side\\b|hand\\b)|[（(]\\s*(?:[/／]|每|一)[手只]\\s*[）)]|每只手|单只手?|每[手只]|一只|each(?: hand| side)?\\b|per hand\\b)";
const loadOfOneHand = new RegExp("(" + weightText + ")\\s*" + oneHand, "gi");

// 60-70kg starts at 60. In 4×8-60kg the first number is the repetitions, in RPE8 - 60kg the effort and in 休息 90 - 60kg the rest.
const weightRange = new RegExp("(?<![\\d.]|" + by + "\\s*|RPE\\s*[：:]?\\s*|" + restWord + "\\s*[：:]?\\s*)(\\d+(?:\\.\\d+)?)" + range + "\\d+(?:\\.\\d+)?\\s*(kg|lbs?|公斤|千克|磅)", "gi");

// 1-1.5分钟 and 1.5-2分钟 start at the first number.
const minuteRange = new RegExp("(?<![\\d.])(?:(\\d{1,2})" + range + "\\d{1,2}\\.\\d|(\\d{1,2}\\.\\d)" + range + "\\d{1,2}(?:\\.\\d)?)\\s*(?:" + minuteUnit + ")", "gi");

/** Writes 1分30秒 and 1.5分钟 as seconds, and the tempo 30X1 as 3-0-X-1, which would otherwise be 30 sets. */
const plainLine = (line: string) => line
  .replace(loadOfOneHand, "$1")
  .replace(weightRange, "$1$2")
  .replace(dashRest, (text, count, pause) => holds.test(line) ? text : count + "次 休息" + pause)
  .replace(minutesAndSeconds, (_, minute, second) => asSeconds(Number(minute), Number(second)))
  .replace(minuteRange, (_, whole, part) => asSeconds(Number(whole ?? part)))
  .replace(partMinutes, (_, minute) => asSeconds(Number(minute)))
  .replace(/((?:tempo|节奏|节拍)\s*[:：=]?\s*)(\d)(\d)x(\d)(?!\d)/gi, "$1$2-$3-X-$4");

// 4×12,10,8,6 and 4×8,3×12: more counts after the first. 4×8, 60 kg, 4×8, 3 min rest and 3×8, 8 RPE are not.
const moreCounts = new RegExp("^\\s*[,，、/+]\\s*\\d{1,3}(?:" + range + "\\d{1,3})?(?![\\d.]|,\\d\\s*(?:kg|lb|公斤|千克|磅)|" + range + "\\d|\\s*(?:kg|lb|公斤|千克|磅|秒|s\\b|sec|分|min|%|％|rm|rir|rpe|个|天|节奏|tempo))", "i");
// 60kg×10×2，80kg×8×2
const moreSets = new RegExp("(?:^|[\\s,，、;；+])(?:" + weightText + "\\s*" + by + "\\s*)?\\d{1,2}\\s*(?:组\\s*[×xX*，,、/]?\\s*(?:每组)?\\s*|" + by + "\\s*)\\d{1,3}(?![\\d.]|\\s*(?:kg|lb|公斤|千克|磅))", "i");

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
  const joined = Boolean(second && /\p{L}{2}/u.test(second.name.replace(new RegExp(weightText, "gi"), "")));
  const partly = joined || moreCounts.test(found.rest) || moreSets.test(found.rest);
  const rest = joined ? new RegExp("^[\\s，,、@]*(?:" + weightText + ")?", "i").exec(found.rest)?.[0] ?? "" : found.rest;
  let weight = found.weight ?? [...rest.matchAll(new RegExp(weightText, "gi"))].find(({ index }) => !otherWeight.test(rest.slice(0, index)))?.slice(1);
  const trailing = weight ? undefined : trailingWeight.exec(name);
  if (trailing && !otherLoad.test(trailing[1])) { name = trailing[1]; weight = [trailing[2], trailing[3]]; }
  const leading = weight ? undefined : leadingWeight.exec(name);
  if (leading) { name = leading[3]; weight = [leading[1], leading[2]]; }
  const inside = weight ? undefined : bracketWeight.exec(name);
  if (inside && !otherWeight.test(inside[2]) && !/以内|以上|以下/.test(inside[5])) {
    const note = (inside[2] + inside[5]).replace(/^[\s，,、：:]+|[\s，,、：:]+$/g, "");
    name = inside[1] + (aboutWeight.test(note) ? "" : "（" + note + "）");
    weight = [inside[3], inside[4]];
  }
  // 引体向上 +10kg and 引体向上 自重+10kg add the weight to the body.
  if (weight) name = name.replace(/\s*(?:自重|体重|(?<=\s)负重)?\s*[+＋]\s*$/, "") || name;
  // 卧推 目标60kg 4×8 plans 60 kg.
  if (weight) name = name.replace(/\s+目标(?:重量)?\s*[：:]?\s*$/, "") || name;
  // 每只20kg and 每侧20kg are about the weight, and sideCue keeps them.
  if (weight) name = name.replace(/\s*(?:每只手|单只手?|每[手只]|(?<=\s)(?:每侧|每边|单侧|单边))\s*$/, "") || name;
  // 深蹲 RPE8 4×8 names the effort before the sets.
  const early = effort.exec(name);
  if (early && early.index > 0 && /^[\s)）\-–—]*$/.test(name.slice(early.index + early[0].length))) name = name.slice(0, early.index).replace(/[\s(（，,、\-–—]+$/, "");
  const seconds = isMinutes(unit) ? Number(low) * 60 : isSeconds(unit) ? Number(low) : 0;
  const pause = restTime.exec(rest);
  const [length, lengthUnit] = pause?.[1] ? [pause[1], pause[2]] : pause ? [pause[3], pause[4]] : [plainRest.exec(rest)?.[1], "秒"];
  const restSeconds = length ? Math.round(Number(length) * (isMinutes(lengthUnit) ? 60 : 1)) : undefined;
  const cue = sideCue(joined ? line.slice(0, line.length - found.rest.length) + rest : written, name);
  const targetRpe = Number((effort.exec(rest) ?? early)?.[1] ?? 0);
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
  if (new RegExp(weightText + "\\s*(?:" + oneHand + "|单手)|(?:每手|单手|[每单]只手?)\\s*" + weightText, "i").test(line)) notes.push("每手重量");
  else if (new RegExp("每侧(?:重量|配重|负重)|(?:每侧|每边|单侧|单边)" + weightText, "i").test(line)) notes.push("每侧重量");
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
  const setCount = column(/^(?!.*(?:热身|warm)).*(?:组数|\bsets?\b)/i);
  const weight = column(/重量|负重|weight|load/i);
  // 动作类型 and 训练项目 may stand before the movement itself.
  const name = [/^\s*(?:训练|练习)?动作(?:名称|名)?\s*$|^\s*(?:exercise|movement|lift)s?(?:\s+name)?\s*$/i, /动作名|名称|exercise name/i, /动作|项目|练习|exercise|movement|lift/i]
    .map(column).find((index) => index >= 0) ?? -1;
  const rest = column(/休息|间歇|\brest/i);
  const table = { name, sets: setCount < 0 ? column(/^\s*组(?![别合间号])/) : setCount,
    reps: column(/次数|^\s*(?:组\s*[×xX*/]?\s*)?次|reps?\b/i), rest, restUnit: /分(?!组)|\bmin/i.test(cells[rest] ?? "") ? "分钟" : "秒", effort: column(/\bRPE\b/i), weight, unit: /kg|公斤|千克|lbs?\b|磅/i.exec(cells[weight] ?? "")?.[0] ?? "" };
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

// - 卧推, 1）卧推, ① 卧推, 1️⃣ 卧推, 一、卧推, 动作1：卧推 and ✅ 卧推
const listMark = /^(?:\[[ xX✓]?\](?=\s)|[\s#*>•·●○■□▪▫▸►▶◆◇★☆✅✔☑🔹🔸\ufe0f-]+|[（(]?\d{1,2}[.)）、](?!\d)\s*|\d\ufe0f?\u20e3\s*|[\u2460-\u2473]\s*|[（(]?[一二三四五六七八九十]{1,3}[）)、.]\s*|动作\s*[\d一二三四五六七八九十]{0,2}\s*[：:]\s*)+/u;

const plainRow = (row: string) => row.trim().replace(/\*\*/g, "").replace(listMark, "").replace(/^\||\|$/g, "").trim();
const field = /^(?:(组数|组次|sets?)|(次数|reps?)|(重量|负重|weight|load)|(组间休息|休息(?:时间)?|间歇|rest)|(RPE)|(节奏|tempo))\s*[：:]\s*(\S.*)$/i;

/** Puts 组数：4, 次数：8 and 重量：60kg, written under the name of a movement, on the line of that name. */
function joinFields(rows: string[]) {
  const lines: string[] = [];
  for (let index = 0; index < rows.length; index++) {
    const name = plainRow(rows[index]);
    const found: (string | undefined)[] = [];
    let next = index + 1;
    for (; next < rows.length; next++) {
      const written = field.exec(plainRow(rows[next]));
      if (!written) break;
      written.slice(1, 7).forEach((label, column) => { if (label) found[column] = written[7]; });
    }
    const [sets, reps, weight, rest, rpe, tempo] = found;
    const line = sets && /\p{L}/u.test(name) && !field.test(name) && [name, reps ? sets.replace(/\s*(?:组|sets?)$/i, "") + "组 × " + reps : sets, weight, rest && "休息" + rest, rpe && "RPE " + rpe, tempo && "节奏 " + tempo]
      .filter(Boolean).join(" ");
    if (line && readMove(line)) { lines.push(line); index = next - 1; } else lines.push(rows[index]);
  }
  return lines;
}

/** Reads a plan written as plain lines. `unread` holds the lines that did not, or only partly, become a movement, the title or the length. */
export function readPlanText(raw: string) {
  const exercises: Move[] = [];
  const others: string[] = [];
  const partlyRead: string[] = [];
  let table: Table | undefined;
  let before: number | undefined;
  for (const row of joinFields(plainDigits(raw).split("\n"))) {
    const line = plainRow(row);
    // A Markdown table also has a ruler and a header row.
    if (line.includes("|") && !/\d/.test(line.replace(/\d+\s*RM/gi, ""))) {
      const header = readHeader(line);
      // | 周二 | 休息 | - | - | and | 胸 | | | | stand between the rows of one table.
      if (header || /动作|组数|次数|exercise|\bsets?\b|\breps?\b/i.test(line)) table = header;
      continue;
    }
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
  const timed = others.filter((line) => line === heading || !warmUp.test(line) && (/时长|用时|时间|预计|约|全程|总|共|训练|duration|total|time|about|approx/i.test(line) || !/\p{L}/u.test(line.replace(/分钟|min(?:ute)?s?/gi, "")))).find((line) => {
    minutes = Number(/(\d{1,3})\s*(?:分钟|min(?:ute)?s?\b)/i.exec(line.replace(new RegExp(restTime, "gi"), ""))?.[1] ?? 0);
    return minutes > 0;
  });
  return { exercises, title: heading?.slice(0, 100), minutes: Math.min(720, minutes),
    unread: [...others.filter((line) => line !== heading && line !== timed), ...partlyRead] };
}
