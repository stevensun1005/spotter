import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + ".ts", root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(file)) return next(file.href, context);
  }
  return next(specifier, context);
} });
const { planAiPrompt, planPromptExample, agentPlanningGuide } = await import("../features/import/ai-instructions.ts");
const { parseImport, importPrompt, detectImportFormat, unreadImportLines } = await import("../features/import/parse.ts");
const { createAgentGuide } = await import("../features/agent/guide.ts");
const { agentPlanWrite } = await import("../features/agent/write-model.ts");
const today = "2026-11-24";
const profileRef = "spotter_" + "a".repeat(32);

test("chat and connected-agent instructions share valid private plan examples and separate authorization", () => {
  const example = planPromptExample(today);
  assert.equal(example.shared, false);
  assert.equal(example.exercises[0].weight, 0);
  assert.deepEqual(parseImport(JSON.stringify([example]), today), [example]);
  assert.equal(agentPlanWrite.parse({ profileRef, confirmed: true, plans: [example] }).plans[0].date, today);
  const draft = planAiPrompt(today, "create");
  const organize = planAiPrompt(today, "organize");
  assert.notEqual(draft, organize);
  assert.match(draft, /目标、每周可训练时间、器械和限制/);
  assert.match(organize, /保留原来的动作、顺序、组次和单位/);
  assert.equal(importPrompt(today), organize, "the old import entry must use the same instructions");
  for (const prompt of [draft, organize]) {
    assert.ok(prompt.includes(JSON.stringify([example])));
    assert.ok(prompt.includes(today));
    assert.ok(!prompt.includes(profileRef));
    assert.ok(!prompt.includes("Authorization:"));
    assert.ok(!prompt.includes("per100g") && !prompt.includes("read_spotter_records"));
    assert.match(prompt, /不能自行编造参考重量/);
    assert.match(prompt, /1–20/);
    assert.match(prompt, /不能.*截断/);
  }
});

test("legacy training guides reuse the staged workflow without changing data-category examples", () => {
  const origin = "https://synthetic.invalid";
  const guide = agentPlanningGuide(origin, profileRef);
  const training = createAgentGuide({ origin, profileRef, scope: "training" });
  assert.ok(training.startsWith(guide));
  assert.match(training, /stage_spotter_plans/);
  assert.match(training, /plans:write/);
  assert.match(training, /previewToken/);
  assert.match(training, /364/);
  assert.match(training, /账号说明编号只用于核对账号/);
  assert.ok(!training.includes('"per100g"'));
  for (const exerciseGuide of [training, ...["all", "templates"].map((scope) => createAgentGuide({ origin, profileRef, scope }))]) {
    assert.match(exerciseGuide, /read:context.*read_spotter_planning_context/u);
    assert.match(exerciseGuide, /标准目录 ID 一致.*规范化后完全相同的名称/u);
    assert.match(exerciseGuide, /相近变式各自保留/u);
    assert.equal(exerciseGuide.match(/## 核对动作库/gu)?.length, 1);
  }
  const food = createAgentGuide({ origin, profileRef, scope: "nutrition" });
  assert.match(food, /add_spotter_foods/);
  assert.match(food, /per100g/);
  assert.doesNotMatch(food, /## 核对动作库/u);
  assert.ok(!food.includes("## 同一条起草流程"), "other data guides must not duplicate the plan workflow");
});

test("ordinary plan import routes complete programs and backups without truncating their records", () => {
  const program = { id: crypto.randomUUID(), title: "合成完整周期", startDate: today, weeks: 4,
    phases: [], sessions: Array.from({ length: 24 }, () => ({ id: crypto.randomUUID() })) };
  const formats = [program, { format: "spotter-program", version: 1, program }];
  for (const value of formats) {
    const input = "\uFEFF```json\n" + JSON.stringify(value) + "\n```";
    assert.equal(detectImportFormat(input), "program");
    assert.throws(() => parseImport(input, today), /训练周期.*导入周期/);
    assert.equal(value.program?.sessions.length ?? value.sessions.length, 24);
  }
  const backup = JSON.stringify({ format: "spotter-backup", version: 1, training: [], library: [], heart: [] });
  assert.equal(detectImportFormat(backup), "backup");
  assert.throws(() => parseImport(backup, today), /恢复备份/);
  assert.equal(detectImportFormat("not json"), "plans");
  assert.throws(() => parseImport("[{", today), /JSON 格式有误/);
  const plans = Array.from({ length: 21 }, () => planPromptExample(today));
  assert.throws(() => parseImport(JSON.stringify(plans), today), /最多 20 堂.*21 堂/);
  assert.equal(parseImport(JSON.stringify(plans.slice(0, 20)), today).length, 20);
});

test("text and JSON inputs preserve the same prescription fields used by agent drafts", () => {
  const [text] = parseImport("上肢训练\n哑铃卧推 3×8-10次，12.5 kg · 节奏 3110", today);
  assert.equal(text.exercises[0].reps, 8);
  assert.equal(text.exercises[0].repsMax, 10);
  assert.equal(text.exercises[0].tempo, "3-1-1-0");
  const [timed] = parseImport("平板支撑 3×30-45秒", today);
  assert.equal(timed.exercises[0].seconds, 30);
  assert.equal(timed.exercises[0].repsMax, undefined, "seconds must not create a repetition range");
  const example = planPromptExample(today);
  example.exercises[0] = { ...example.exercises[0], catalogueId: "1234", block: "A", station: "哑铃区", targetRpe: 7.5,
    loadPercent: { percent: 75, reference: 100, unit: "lb" } };
  const [fromImport] = parseImport(JSON.stringify([example]), today);
  const [fromAgent] = agentPlanWrite.parse({ profileRef, confirmed: true, plans: [example] }).plans;
  assert.deepEqual(JSON.parse(JSON.stringify(fromImport)), JSON.parse(JSON.stringify(fromAgent)));
  assert.equal(fromImport.exercises[0].weight, 34.02);
  assert.equal(fromImport.exercises[0].targetRpe, 7.5);
  const explicitlyShared = { ...example, shared: true };
  assert.equal(parseImport(JSON.stringify([explicitlyShared]), today)[0].shared, true, "manual import preserves the explicit sharing choice for preview");
  assert.equal(agentPlanWrite.parse({ profileRef, confirmed: true, plans: [explicitlyShared] }).plans[0].shared, false, "an agent draft cannot inherit manual import sharing semantics");
  const [video] = parseImport("https://www.youtube.com/watch?v=synthetic", today);
  assert.deepEqual(video.exercises, []);
  assert.equal(video.minutes, 0);
  assert.equal(video.shared, false);
});

test("pasted lines keep the weight, the rest and the tempo in the ways people write them", () => {
  const read = (line) => {
    const [{ exercises: [item] }] = parseImport(line, today);
    return [item.name, item.sets, item.seconds ? item.seconds + "s" : item.reps, item.weight, item.repsMax, item.restSeconds, item.tempo, item.cue].filter((value) => value !== undefined);
  };
  for (const [line, ...expected] of [
    // A weight after a dash is not the upper end of the repetitions.
    ["卧推 4×8 - 60kg", "卧推", 4, 8, 60], ["Squat – 5 x 5 – 100kg", "Squat", 5, 5, 100], ["Bench Press 4x8-10. Rest 90 sec", "Bench Press", 4, 8, 0, 10, 90],
    // 30X1 is a tempo, not 30 sets.
    ["深蹲 5×5 100kg 休息90秒 节奏 30X1", "深蹲", 5, 5, 100, 90, "3-0-X-1"], ["深蹲 节奏30X1 5×5", "深蹲", 5, 5, 0, "3-0-X-1"],
    ["划船 3×10 rest 1min30s", "划船", 3, 10, 0, 90], ["划船 3×10 休息1-1.5分钟", "划船", 3, 10, 0, 60], ["平板支撑 3×1.5分钟", "平板支撑", 3, "90s", 0],
    ["卧推（60kg）4×8", "卧推", 4, 8, 60], ["哑铃卧推（每手20kg）4×10", "哑铃卧推", 4, 10, 20, "每手重量"], ["卧推（上斜，60kg）4×8", "卧推（上斜）", 4, 8, 60],
    ["深蹲 100公斤，5组×5次", "深蹲", 5, 5, 100], ["深蹲，4×8，60kg，休息90秒", "深蹲", 4, 8, 60, 90], ["卧推 4组/15次", "卧推", 4, 15, 0],
    ["杠铃深蹲 4×10 每侧重量20kg", "杠铃深蹲", 4, 10, 20, "每侧重量"], ["b2）飞鸟 3×12", "B2 飞鸟", 3, 12, 0],
  ]) assert.deepEqual(read(line), expected, line);
  for (const line of ["冲刺30秒，慢跑90秒，8组", "热身，2组15次", "每个动作，3组12次", "胸肌，每周2次，16组"]) assert.deepEqual(unreadImportLines(line), [line]);
});

test("a pasted line keeps every number in its place, or says that it was not read whole", () => {
  const read = (line) => {
    const [plan] = parseImport(line, today);
    const [{ name, sets, reps, repsMax, seconds, weight, restSeconds, cue }] = plan.exercises;
    return [name, sets, seconds ? seconds + "s" : repsMax ? reps + "-" + repsMax : reps, weight, restSeconds, cue].filter((value) => value !== undefined);
  };
  const cases = {
    "Bench Press – 4×8 – 90s": ["Bench Press", 4, 8, 0, 90],
    "Row 3x12 - 60s rest": ["Row", 3, 12, 0, 60],
    "平板支撑 3×20 - 40秒": ["平板支撑", 3, "20s", 0],
    "卧推 4×8, 3 min rest": ["卧推", 4, 8, 0, 180],
    "卧推 每组8到12次 4组": ["卧推", 4, "8-12", 0],
    "卧推 4×8 休息90到120秒": ["卧推", 4, 8, 0, 90],
    "哑铃卧推 每只20kg 4×10": ["哑铃卧推", 4, 10, 20, "每手重量"],
    "哑铃卧推 20kg/手 4×10": ["哑铃卧推", 4, 10, 20, "每手重量"],
    "哑铃卧推（每侧20kg）4×10": ["哑铃卧推", 4, 10, 20, "每侧重量"],
    "卧推 60-70kg 4×8": ["卧推", 4, 8, 60],
    "卧推 4×8-60kg": ["卧推", 4, 8, 60],
    "哑铃卧推 3×10，12,5kg": ["哑铃卧推", 3, 10, 12.5],
    // A warm-up, a record, body weight and the weekly step are not the working weight.
    "卧推（最大120kg）4×8": ["卧推（最大120kg）", 4, 8, 0],
    "引体向上（体重70kg）4×8": ["引体向上（体重70kg）", 4, 8, 0],
    "卧推 4×8 80kg，每周+2.5kg": ["卧推", 4, 8, 80],
    "卧推 4×8 每周加2.5kg": ["卧推", 4, 8, 0],
    "深蹲 5×5 上次100kg 今天102.5kg": ["深蹲", 5, 5, 102.5],
    "1）卧推 4×8": ["卧推", 4, 8, 0], "① 卧推 4×8": ["卧推", 4, 8, 0], "1️⃣ 卧推 4×8": ["卧推", 4, 8, 0],
    "✅ 卧推 4×8": ["卧推", 4, 8, 0], "**1. 卧推** 4×8": ["卧推", 4, 8, 0], "- [ ] 卧推 4×8": ["卧推", 4, 8, 0],
  };
  for (const [line, expected] of Object.entries(cases)) {
    assert.deepEqual(read(line), expected, line);
    assert.deepEqual(unreadImportLines(line), [], line);
  }
  for (const line of ["深蹲 60kg×10×2，80kg×8×2", "卧推 4×8,3×12", "卧推 4×12,10,8,6", "卧推 4×12/10/8/6"]) {
    assert.equal(parseImport(line, today)[0].exercises.length, 1, line);
    assert.deepEqual(unreadImportLines(line), [line], "only the first sets were read: " + line);
  }
  // A distance is not a number of repetitions, and a remark is not a movement.
  const others = ["推雪橇 3×40米", "农夫行走 3 x 40 meters", "第2周，4组×8次", "增肌，8-12次，3组", "备注：最后一组做到力竭，3×12", "进阶者，4组，每组8次", "动态拉伸 5分钟"];
  const [plan] = parseImport(["推日+有氧 60分钟", ...others, "划船 4×8"].join("\n"), today);
  assert.deepEqual([plan.title, plan.minutes, plan.exercises.map(({ name }) => name)], ["推日+有氧 60分钟", 60, ["划船"]]);
  assert.deepEqual(unreadImportLines(["推日+有氧 60分钟", ...others, "划船 4×8"].join("\n")), others);
  // A row without numbers does not replace the header.
  const rows = (text) => parseImport(text, today)[0].exercises.map(({ name, sets, reps, weight }) => [name, sets, reps, weight]);
  assert.deepEqual(rows("| 日期 | 动作 | 组×次 | 重量(kg) |\n|---|---|---|---|\n| 周一 | 卧推 | 4×8 | 60 |\n| 周二 | 休息 | - | - |\n| 周三 | 深蹲 | 5×5 | 100 |"),
    [["卧推", 4, 8, 60], ["深蹲", 5, 5, 100]]);
  assert.deepEqual(rows("| Exercise | Warm-up Sets | Working Sets | Reps | Load |\n|---|---|---|---|---|\n| Bench | 2 | 4 | 8 | 60kg |"), [["Bench", 4, 8, 60]]);
});

test("a JSON plan may leave optional fields empty and number its supersets", () => {
  const move = { name: "卧推", sets: 3, reps: 8, seconds: 0, weight: 60, unit: "kg" };
  const plan = { title: "推日", date: today, minutes: 40, category: "力量训练", video: "", exercises: [move] };
  const [read] = parseImport(JSON.stringify({ ...plan, templateId: null, exercises: [{ ...move, repsMax: null, restSeconds: null, cue: "", tempo: " ", fixedLoad: false, block: "a1" }] }), today);
  assert.equal(read.shared, false);
  assert.deepEqual(JSON.parse(JSON.stringify(read.exercises)), [{ ...move, sourceSlot: "A1", block: "A" }]);
  // An empty name or a missing number is still a mistake.
  for (const broken of [{ ...move, sets: null }, { ...move, reps: "" }]) assert.throws(() => parseImport(JSON.stringify({ ...plan, exercises: [broken] }), today), /不符合格式/);
});

test("pasted lines keep weights, minutes and rest, and unread lines are reported", () => {
  const move = (line) => {
    const [{ exercises: [item] }] = parseImport(line, today);
    return Object.fromEntries(["name", "sets", "reps", "repsMax", "seconds", "weight", "unit", "restSeconds"].flatMap((key) => item[key] === undefined ? [] : [[key, item[key]]]));
  };
  const kg = { unit: "kg", seconds: 0 };
  assert.deepEqual(move("深蹲 100kg 5x5"), { name: "深蹲", sets: 5, reps: 5, weight: 100, ...kg });
  assert.deepEqual(move("卧推 60公斤 4组8次"), { name: "卧推", sets: 4, reps: 8, weight: 60, ...kg });
  assert.deepEqual(move("卧推 60kg×10×4"), { name: "卧推", sets: 4, reps: 10, weight: 60, ...kg });
  assert.deepEqual(move("哑铃卧推 3×10，12 kg"), { name: "哑铃卧推", sets: 3, reps: 10, weight: 12, ...kg });
  assert.deepEqual(move("卧推 4组，每组 8-10 次，135 lb，休息 90 秒"), { name: "卧推", sets: 4, reps: 8, repsMax: 10, weight: 135, unit: "lb", seconds: 0, restSeconds: 90 });
  assert.deepEqual(move("哑铃卧推 3×10，12,5kg"), { name: "哑铃卧推", sets: 3, reps: 10, weight: 12.5, ...kg });
  assert.deepEqual(move("卧推 62,5kg×8×4"), { name: "卧推", sets: 4, reps: 8, weight: 62.5, ...kg });
  assert.deepEqual(move("深蹲 ５×５ １００kg"), { name: "深蹲", sets: 5, reps: 5, weight: 100, ...kg });
  assert.deepEqual(move("哑铃弯举 ３×１０ １２．５公斤"), { name: "哑铃弯举", sets: 3, reps: 10, weight: 12.5, ...kg });
  // A comma before two digits separates two numbers.
  for (const line of ["卧推 3×10 @8,60kg", "卧推 3×10 休息90,60kg", "卧推 3×10,60kg", "卧推 3×30,60kg"]) assert.equal(move(line).weight, 60, line);
  assert.deepEqual(move("Overhead Press 3 sets of 10"), { name: "Overhead Press", sets: 3, reps: 10, weight: 0, ...kg });
  assert.deepEqual(move("| 深蹲 | 4 | 8 | 100kg |"), { name: "深蹲", sets: 4, reps: 8, weight: 100, ...kg });
  for (const [line, seconds] of [["平板支撑 3×1分钟", 60], ["平板支撑 3组 每组1分钟", 60], ["平板支撑 3×1分30秒", 90], ["Plank 3x60s", 60], ["Plank 3 x 45 sec", 45]]) {
    const [plan] = parseImport(line, today);
    assert.equal(plan.exercises[0].seconds, seconds, line);
    assert.equal(plan.exercises[0].reps, 0, line);
    assert.equal(plan.minutes, 0, line + " is not the length of the workout");
  }
  // 20kg壶铃摆荡 carries its weight in the name, and 分腿 is not a minute.
  assert.deepEqual(move("20kg壶铃摆荡 3×15"), { name: "20kg壶铃摆荡", sets: 3, reps: 15, weight: 0, ...kg });
  assert.equal(move("深蹲 3×8 分腿站姿").reps, 8);

  // No space before the sets, repetitions before the sets, and the weight in front of the name.
  for (const line of ["卧推4×8 60kg", "1.卧推4组8次 60千克", "卧推 8次×4组 60kg", "卧推 60kg 每组8次 4组", "60kg 卧推 4×8"])
    assert.deepEqual(move(line), { name: "卧推", sets: 4, reps: 8, weight: 60, ...kg }, line);
  assert.deepEqual(move("A1卧推4×8"), { name: "A1卧推", sets: 4, reps: 8, weight: 0, ...kg });
  assert.deepEqual(move("平板支撑 1分30秒×3组"), { name: "平板支撑", sets: 3, reps: 0, weight: 0, unit: "kg", seconds: 90 });
  assert.equal(move("深蹲5×5 60kg 休息2分钟").restSeconds, 120);
  assert.equal(move("深蹲 5×5 间歇60秒").restSeconds, 60);
  // What decides the volume or the effort stays with the movement.
  const [{ exercises }] = parseImport("哑铃卧推 3×10 20kg/手\n弓步蹲 3组 每侧10次\n弓步蹲 3×10/侧\n深蹲 5×5 @8，100kg\n深蹲 5×5 @80%", today);
  assert.deepEqual(exercises.map(({ cue, targetRpe }) => [cue, targetRpe]),
    [["每手重量", undefined], ["每侧分别做", undefined], ["每侧分别做", undefined], [undefined, 8], [undefined, undefined]]);
  const [named] = parseImport("推日\n卧推12×4组 60kg", today);
  assert.deepEqual([named.exercises[0].name, named.exercises[0].sets, named.exercises[0].reps, named.exercises[0].weight], ["卧推", 4, 12, 60]);
  // Lines that name no movement or no repetitions are listed, and so is a line with a second movement.
  const loose = "推日\n卧推 4组，60秒休息\n每个动作3组12次\n热身2组15次\n卧推 60kg 4×8 飞鸟 10kg 3×12\n平板支撑 3组 60秒 休息30秒";
  assert.deepEqual(unreadImportLines(loose), ["卧推 4组，60秒休息", "每个动作3组12次", "热身2组15次", "卧推 60kg 4×8 飞鸟 10kg 3×12"]);
  assert.deepEqual(parseImport(loose, today)[0].exercises.map(({ name, sets, reps, seconds, weight, restSeconds }) => [name, sets, reps, seconds, weight, restSeconds]),
    [["卧推", 4, 8, 0, 60, undefined], ["平板支撑", 3, 0, 60, 0, 30]]);
  assert.deepEqual(unreadImportLines("推日\n俯卧撑 3×力竭\n组间休息 60秒 3组\n卧推4×8"), ["俯卧撑 3×力竭", "组间休息 60秒 3组"]);

  const text = "推日 60 分钟\n卧推 3×10\n引体向上 4组力竭\n深蹲 4组 100kg\nRest 2 min\n| 动作 | 组数 |\n| --- | --- |\n第二天\n划船 3×12\nhttps://www.youtube.com/watch?v=synthetic";
  const [plan] = parseImport(text, today);
  assert.equal(plan.title, "推日 60 分钟");
  assert.equal(plan.minutes, 60);
  assert.deepEqual(plan.exercises.map(({ name }) => name), ["卧推", "划船"]);
  assert.deepEqual(unreadImportLines(text), ["引体向上 4组力竭", "深蹲 4组 100kg", "Rest 2 min", "第二天"]);
  const missedFirst = "引体向上 4组力竭\n卧推 3×10";
  assert.equal(parseImport(missedFirst, today)[0].title, "导入的力量训练", "a missed exercise is not the title");
  assert.deepEqual(unreadImportLines(missedFirst), ["引体向上 4组力竭"]);
  assert.equal(parseImport("组间休息2分钟\n卧推 3×10", today)[0].minutes, 0);
  assert.deepEqual(unreadImportLines(JSON.stringify([planPromptExample(today)])), []);

  // The header of a table says which column holds the sets, the rest and the effort.
  const table = "| 序号 | 动作 | 次数 | 组数 | 重量(kg) | RPE | 组间休息 |\n|---|---|---|---|---|---|---|\n| 1 | 卧推 | 12 | 4 | 60 | 8 | 90秒 |\n| 2 | 平板支撑 | 60秒 | 3 | | | 45 |";
  assert.deepEqual(parseImport(table, today)[0].exercises.map(({ name, sets, reps, seconds, weight, targetRpe, restSeconds }) => [name, sets, reps, seconds, weight, targetRpe, restSeconds]),
    [["卧推", 4, 12, 0, 60, 8, 90], ["平板支撑", 3, 0, 60, 0, undefined, 45]]);
  assert.deepEqual(unreadImportLines("| 动作 | 组数×次数 | 重量 |\n|---|---|---|\n| 卧推 | 4×8 | 60 |\n| 飞鸟 | 3×12 | 10kg |"), ["卧推 | 4×8 | 60"], "60 of what");
  // Repetitions in reserve, a maximum, a tempo and a share of the maximum are not the effort.
  assert.deepEqual(["@8", "@7-8", "RPE 7.5", "@2RIR", "@6RM", "@3-1-1", "@75-80%", "@80%"].map((note) => move("卧推 4×6 " + note).name && parseImport("卧推 4×6 " + note, today)[0].exercises[0].targetRpe),
    [8, 7, 7.5, undefined, undefined, undefined, undefined, undefined]);
  const intervals = "推日\n冲刺30秒，慢跑90秒，8组\n胸肌 每周2次 16组\n卧推 4×8";
  assert.deepEqual(unreadImportLines(intervals), ["冲刺30秒，慢跑90秒，8组", "胸肌 每周2次 16组"]);
  // The 组 of 组间休息, 第1组 and 共18组 is not the number of sets of a movement.
  assert.deepEqual(["组间120秒", "每组间隔2分钟", "休90秒", "休息 90 - 60kg", "休息 2"].map((note) => parseImport("深蹲 4×8 " + note, today)[0].exercises[0].restSeconds),
    [120, 120, 90, 90, undefined]);
  assert.deepEqual(["深蹲 RPE8 - 60kg 4×8", "深蹲 4×8 RPE8 - 60kg", "深蹲 @8 60kg 4×8"].map((line) => { const { name, weight, targetRpe } = parseImport(line, today)[0].exercises[0]; return [name, weight, targetRpe]; }),
    [["深蹲", 60, 8], ["深蹲", 60, 8], ["深蹲", 60, 8]]);
  assert.deepEqual(["引体向上 +10kg 4×8", "引体向上 自重+10kg 4×8"].map((line) => { const { name, weight } = parseImport(line, today)[0].exercises[0]; return [name, weight]; }), [["引体向上", 10], ["引体向上", 10]]);
  assert.deepEqual(["目标重量60kg", "目标60kg", "体重+60kg", "每次60kg", "每次加2.5kg", "最大120kg"].map((note) => parseImport("卧推 4×8 " + note, today)[0].exercises[0].weight), [60, 60, 60, 60, 0, 0]);
  assert.deepEqual(["卧推 目标60kg 4×8", "卧推 目标重量：60kg 4×8"].map((line) => parseImport(line, today)[0].exercises[0]).map(({ name, weight }) => [name, weight]), [["卧推", 60], ["卧推", 60]]);
  assert.equal(parseImport("平板支撑 3×1-1.5分钟", today)[0].exercises[0].seconds, 60);
  // The details of a movement can stand on lines of their own.
  const listed = "推日\n1. **卧推**\n- 组数：4\n- 次数：8-12次\n- 重量：60kg\n- 组间休息：90秒\n\n深蹲\n组数：4组 × 8次";
  assert.deepEqual(parseImport(listed, today)[0].exercises.map(({ name, sets, reps, repsMax, weight, restSeconds }) => [name, sets, reps, repsMax, weight, restSeconds]),
    [["卧推", 4, 8, 12, 60, 90], ["深蹲", 4, 8, undefined, 0, undefined]]);
  assert.deepEqual(unreadImportLines(listed), []);
  assert.deepEqual(unreadImportLines("卧推 4×8\n深蹲\n组数：4"), ["深蹲", "组数：4"]);
  assert.deepEqual(["一、划船 4×8", "（二）划船 4×8", "动作1：划船 4×8", "二头弯举 4×8"].map((line) => move(line).name), ["划船", "划船", "划船", "二头弯举"]);
  for (const line of ["哑铃卧推 每只手10kg 4×10", "哑铃卧推 单只10kg 4×10"]) {
    const { name, weight, cue } = parseImport(line, today)[0].exercises[0];
    assert.deepEqual([name, weight, cue], ["哑铃卧推", 10, "每手重量"], line);
  }
  assert.deepEqual(move("深蹲 4×8 组间休息2分钟"), { name: "深蹲", sets: 4, reps: 8, weight: 0, ...kg, restSeconds: 120 });
  assert.deepEqual(move("12.5kg 哑铃弯举 3×12"), { name: "哑铃弯举", sets: 3, reps: 12, weight: 12.5, ...kg });
  assert.equal(move("平板支撑 1分钟 共3组").sets, 3);
  assert.deepEqual(unreadImportLines("深蹲\n第1组 12次 40kg\n第2组 10次 50kg"), ["第1组 12次 40kg", "第2组 10次 50kg"]);
  for (const title of ["胸背训练 60分钟 共18组", "推日 60分钟 6组动作"]) {
    const [plan] = parseImport(title + "\n卧推 4×8", today);
    assert.deepEqual([plan.title, plan.minutes, plan.exercises.length], [title, 60, 1]);
  }
  const tableMoves = (header, row) => parseImport(header + "\n|---|---|---|---|---|\n" + row, today)[0].exercises.map(({ name, restSeconds }) => [name, restSeconds]);
  assert.deepEqual(tableMoves("| 动作类型 | 动作 | 组数 | 次数 | 休息(分钟) |", "| 复合动作 | 卧推 | 4 | 8 | 2 |"), [["卧推", 120]]);
  assert.deepEqual(tableMoves("| 训练项目 | 动作名称 | 组数 | 次数 | 休息 |", "| 胸 | 飞鸟 | 4 | 8 | 90 |"), [["飞鸟", 90]]);
  assert.deepEqual(tableMoves("| Movement Pattern | Exercise | Sets | Reps | Rest (min) |", "| Horizontal Push | Bench Press | 4 | 8 | 3 |"), [["Bench Press", 180]]);
  const restIn = (header, cell) => parseImport("| 动作 | 组数 | 次数 | " + header + " |\n|---|---|---|---|\n| 卧推 | 4 | 8 | " + cell + " |", today)[0].exercises[0].restSeconds;
  assert.deepEqual([restIn("休息(分钟)", "1.5"), restIn("休息(分钟)", "2-3"), restIn("休息(秒)", "90-120"), restIn("休息", "1分30秒")], [90, 120, 90, 90]);
  assert.equal(parseImport("| 组别 | 动作 | 组数 | 次数 |\n|---|---|---|---|\n| 1 | 卧推 | 4 | 8 |", today)[0].exercises[0].sets, 4);
  // Cardio with its minutes is listed, and is neither the length nor the name of the training.
  const mixed = "热身 10分钟\n**划船** — 4×8\nA1. 卧推 4×8\n跑步机 20分钟\n预计时长：60分钟";
  const [day] = parseImport(mixed, today);
  assert.deepEqual([day.title, day.minutes, ...day.exercises.map(({ name }) => name)], ["导入的力量训练", 60, "划船", "A1 卧推"]);
  assert.deepEqual(unreadImportLines(mixed), ["热身 10分钟", "跑步机 20分钟"]);
});
